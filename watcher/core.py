"""Pure market calculations and server-side lease reference contract."""
from dataclasses import dataclass, asdict
from datetime import datetime, time
from zoneinfo import ZoneInfo
from collections import deque
import json

ET = ZoneInfo('America/New_York')
PRIORITY = {'studio': 1, 'rogster': 2, 'proled': 3}

def market_hours(now):
    local = now.astimezone(ET)
    return local.weekday() < 5 and time(9) <= local.time() < time(16, 15)

class Election:
    """Reference for atomic /api/heartbeat implementation; never elected locally."""
    def __init__(self):
        self.nodes = {}
        self.epoch = 0
        self.leader = None

    def heartbeat(self, machine, now, paused=False):
        if machine not in PRIORITY:
            raise ValueError('Unknown machine')
        self.nodes[machine] = (now + 12, paused)
        eligible = [n for n, (expiry, pause) in self.nodes.items() if expiry > now and not pause]
        leader = min(eligible, key=PRIORITY.get, default=None)
        if leader != self.leader:
            self.epoch += 1
            self.leader = leader
        return {'leader': leader, 'epoch': self.epoch, 'lease_seconds': 6}

@dataclass
class Tick:
    symbol: str
    price: float
    volume: float
    timestamp: datetime

class Indicators:
    """Tick VWAP/EMA; ATR from completed one-minute bars, Wilder smoothing."""
    def __init__(self, expected_volume_per_minute=1000):
        self.expected = expected_volume_per_minute
        self.day = None
        self.last = None
        self.prev_price = self.prev_vwap = None
        self.reset()

    def reset(self):
        self.pv = self.volume = 0.
        self.ema9 = self.ema20 = None
        self.high = self.low = None
        self.bar = None
        self.previous_close = None
        self.trs = deque(maxlen=14)
        self.atr = None

    def update(self, tick):
        t = tick.timestamp.astimezone(ET)
        if tick.price <= 0 or tick.volume < 0:
            raise ValueError('Invalid tick')
        if self.last and tick.timestamp < self.last:
            raise ValueError('Out of order tick')
        self.last = tick.timestamp
        if self.day != t.date():
            self.reset()
            self.day = t.date()
        p = tick.price
        self.pv += p * tick.volume
        self.volume += tick.volume
        self.ema9 = p if self.ema9 is None else self.ema9 + .2 * (p-self.ema9)
        self.ema20 = p if self.ema20 is None else self.ema20 + 2/21 * (p-self.ema20)
        if time(9,30) <= t.time() < time(9,45):
            self.high = max(self.high or p, p)
            self.low = min(self.low or p, p)
        minute = t.replace(second=0, microsecond=0)
        if self.bar and self.bar[0] != minute:
            _, h, l, c = self.bar
            tr = max(h-l, abs(h-(self.previous_close or c)), abs(l-(self.previous_close or c)))
            self.trs.append(tr)
            self.atr = ((self.atr * 13 + tr)/14 if self.atr is not None else (sum(self.trs)/14 if len(self.trs)==14 else None))
            self.previous_close = c
            self.bar = None
        self.bar = [minute, max(self.bar[1], p), min(self.bar[2], p), p] if self.bar else [minute,p,p,p]
        elapsed = max(1, (t.hour*60+t.minute)-570+1)
        ratio = (self.atr or 0)/p
        vwap = self.pv/self.volume if self.volume else p
        rvol = self.volume/(self.expected*elapsed)
        orb_ready = t.time() >= time(9,45)
        snap = dict(symbol=tick.symbol, price=p, vwap=vwap,
                    ema9=self.ema9, ema20=self.ema20, orb_high=self.high, orb_low=self.low,
                    orb_ready=orb_ready, rvol=rvol,
                    atr=self.atr, volatility_regime='warming' if self.atr is None else 'high' if ratio>.02 else 'normal' if ratio>.005 else 'low')
        snap['orb_breakout'] = ('high' if orb_ready and self.high is not None and p > self.high
                                else 'low' if orb_ready and self.low is not None and p < self.low else None)
        pp, pv = self.prev_price, self.prev_vwap
        if pp is not None and pv is not None and pp <= pv and p > vwap:
            vwap_state = 'reclaim'
        elif pp is not None and pv is not None and pp >= pv and p < vwap:
            vwap_state = 'reject'
        else:
            vwap_state = 'above' if p >= vwap else 'below'
        snap['vwap_state'] = vwap_state
        snap['ema_trend'] = 'bullish' if self.ema9 > self.ema20 else 'bearish' if self.ema9 < self.ema20 else 'neutral'
        snap['rvol_spike'] = bool(rvol >= 1.5)
        snap['regime'] = intraday_regime(p, vwap, self.ema9, self.ema20, self.atr, rvol)
        self.prev_price, self.prev_vwap = p, vwap
        return snap


def intraday_regime(price, vwap, ema9, ema20, atr, rvol):
    """Classify the intraday regime from one snapshot's fields."""
    if atr is None:
        return 'warming'
    if atr/price > .02 or rvol >= 2.0:
        return 'catalyst_vol'
    if ema9 > ema20 and price > vwap:
        return 'trend_up'
    if ema9 < ema20 and price < vwap:
        return 'trend_down'
    return 'calm_range'

SHADOW_SYMBOLS = ('SPY', 'QQQ')  # paper strategies run on these only; VIX is never traded


def shadow_allowed(symbol):
    return str(symbol or '').upper() in SHADOW_SYMBOLS


class Shadow:
    def __init__(self):
        self.states = {}
        self.previous = {}

    def update(self, s):
        if not shadow_allowed(s.get('symbol')):
            return []
        old = self.previous.get(s['symbol'], s)
        signals = {'orb': s['orb_ready'] and s['orb_high'] is not None and s['price']>s['orb_high'],
                   'vwap': s['price']>s['vwap'], 'ema': s['ema9']>s['ema20']}
        result = []
        for name, signal in signals.items():
            key = (s['symbol'], name)
            state = self.states.setdefault(key, dict(entry=None, realized=0., trades=0, wins=0, peak=0., max_drawdown=0.))
            if state['entry'] is None and signal:
                if name != 'vwap' or old['price'] <= old['vwap']:
                    state['entry'] = s['price']
            elif state['entry'] is not None and not signal:
                pnl = s['price']-state['entry']
                state['realized'] += pnl
                state['trades'] += 1
                state['wins'] += pnl > 0
                state['entry'] = None
            equity = state['realized'] + (s['price']-state['entry'] if state['entry'] is not None else 0)
            state['peak'] = max(state['peak'], equity)
            state['max_drawdown'] = max(state['max_drawdown'], state['peak']-equity)
            result.append(dict(symbol=s['symbol'], strategy=name, pnl=equity, win_rate=state['wins']/state['trades'] if state['trades'] else 0, **state))
        self.previous[s['symbol']] = s.copy()
        return result

@dataclass
class Packet:
    id: str
    headline: str
    source_url: str
    published_at: str
    direction: str
    confidence: float
    impact: str
    model: str

    def serialize(self):
        if self.direction not in ('up','down','neutral') or not 0 <= self.confidence <= 1:
            raise ValueError('Invalid prediction')
        return {'packet': asdict(self), 'markdown': f'# {self.headline}\n\n{self.direction} ({self.confidence:.0%}) — {self.impact}\n\nSource: {self.source_url}\n\nModel: {self.model}; speculative, not a guarantee.'}


# ---------------------------------------------------------------- rich daily-bar indicators
# Computed only from real OHLCV bars. Any indicator lacking enough history is None (never faked as 0).

def _ema_series(values, period):
    if len(values) < period:
        return []
    k = 2 / (period + 1)
    out = [sum(values[:period]) / period]
    for v in values[period:]:
        out.append(out[-1] + k * (v - out[-1]))
    return out  # out[i] aligns with values[period - 1 + i]


def rsi_wilder(closes, period=14):
    """Wilder-smoothed RSI. Needs period+1 closes."""
    if len(closes) < period + 1:
        return None
    deltas = [b - a for a, b in zip(closes, closes[1:])]
    gain = sum(max(d, 0) for d in deltas[:period]) / period
    loss = sum(max(-d, 0) for d in deltas[:period]) / period
    for d in deltas[period:]:
        gain = (gain * (period - 1) + max(d, 0)) / period
        loss = (loss * (period - 1) + max(-d, 0)) / period
    if loss == 0:
        return 100.0 if gain > 0 else 50.0
    return round(100 - 100 / (1 + gain / loss), 2)


def macd(closes, fast=12, slow=26, signal=9):
    """{line, signal, histogram} for 12/26/9 MACD. Needs slow+signal-1 closes."""
    ef, es = _ema_series(closes, fast), _ema_series(closes, slow)
    if not es:
        return None
    line = [f - s for f, s in zip(ef[slow - fast:], es)]
    sig = _ema_series(line, signal)
    if not sig:
        return None
    return {'line': round(line[-1], 4), 'signal': round(sig[-1], 4), 'histogram': round(line[-1] - sig[-1], 4)}


def trend_strength(highs, lows, closes, period=14):
    """Wilder ADX (0..100) from daily bars. Needs 2*period+1 bars."""
    n = len(closes)
    if n < 2 * period + 1 or len(highs) != n or len(lows) != n:
        return None
    trs, pdm, ndm = [], [], []
    for i in range(1, n):
        up, dn = highs[i] - highs[i - 1], lows[i - 1] - lows[i]
        pdm.append(up if up > dn and up > 0 else 0.0)
        ndm.append(dn if dn > up and dn > 0 else 0.0)
        trs.append(max(highs[i] - lows[i], abs(highs[i] - closes[i - 1]), abs(lows[i] - closes[i - 1])))
    atr, p, m = sum(trs[:period]), sum(pdm[:period]), sum(ndm[:period])
    dxs = []
    for i in range(period, len(trs) + 1):
        if i > period:
            atr = atr - atr / period + trs[i - 1]
            p = p - p / period + pdm[i - 1]
            m = m - m / period + ndm[i - 1]
        pdi = 100 * p / atr if atr else 0.0
        ndi = 100 * m / atr if atr else 0.0
        dxs.append(100 * abs(pdi - ndi) / (pdi + ndi) if pdi + ndi else 0.0)
    adx = sum(dxs[:period]) / period
    for dx in dxs[period:]:
        adx = (adx * (period - 1) + dx) / period
    return round(max(0.0, min(100.0, adx)), 2)


def key_levels(highs, lows, price, window=2, max_levels=3):
    """Swing-pivot support (below price) and resistance (above price), nearest first."""
    if price is None or len(highs) < 2 * window + 1:
        return None
    sup, res = set(), set()
    for i in range(window, len(highs) - window):
        if highs[i] == max(highs[i - window:i + window + 1]) and highs[i] > price:
            res.add(round(highs[i], 2))
        if lows[i] == min(lows[i - window:i + window + 1]) and lows[i] < price:
            sup.add(round(lows[i], 2))
    return {'support': sorted(sup, reverse=True)[:max_levels], 'resistance': sorted(res)[:max_levels]}


def rich_indicators(bars, price=None):
    """Rich /api/market fields from daily OHLCV bars (oldest first; last = latest/last regular session).
    `price` overrides the last close for live day_change. Fields without enough history are None."""
    bars = [b for b in bars or [] if b and b.get('close') is not None and b.get('high') is not None and b.get('low') is not None]
    if not bars:
        return {}
    closes = [float(b['close']) for b in bars]
    highs = [float(b['high']) for b in bars]
    lows = [float(b['low']) for b in bars]
    last = bars[-1]
    px = float(price) if price is not None else closes[-1]
    prev = closes[-2] if len(closes) >= 2 else None
    calc = closes[:-1] + [px]
    chg = round(px - prev, 4) if prev else None
    return {
        'day_change': chg,
        'day_change_pct': round(chg / prev * 100, 3) if prev else None,
        'day_high': round(max(highs[-1], px), 4),
        'day_low': round(min(lows[-1], px), 4),
        'volume': int(last['volume']) if last.get('volume') is not None else None,
        'rsi_14': rsi_wilder(calc),
        'macd': macd(calc),
        'trend_strength': trend_strength(highs, lows, calc),
        'key_levels': key_levels(highs[:-1], lows[:-1], px),
    }
