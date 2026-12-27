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
