"""OHLCV bar indicators, Yahoo historical fetch, live 5m aggregation, and /api/market/bars payloads."""
from datetime import datetime, timezone

YAHOO_SYMBOLS = {'VIX': '^VIX'}
RANGES = {'5m': ('1d', '5m'), '15m': ('5d', '15m'), '1d': ('1mo', '1d')}  # timeframe -> (yahoo range, interval)
UA = {'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36'}


def yahoo_symbol(symbol):
    s = str(symbol).strip().upper()
    return YAHOO_SYMBOLS.get(s, s)


def chart_url(symbol, rng, interval):
    return f'https://query1.finance.yahoo.com/v8/finance/chart/{yahoo_symbol(symbol)}?range={rng}&interval={interval}'


def ema(values, period):
    out, k, prev = [], 2 / (period + 1), None
    for v in values:
        prev = v if prev is None else v * k + prev * (1 - k)
        out.append(prev)
    return out


def rsi(values, period=14):
    out = [None] * len(values)
    if len(values) <= period:
        return out
    gains = [max(values[i] - values[i - 1], 0) for i in range(1, len(values))]
    losses = [max(values[i - 1] - values[i], 0) for i in range(1, len(values))]
    ag, al = sum(gains[:period]) / period, sum(losses[:period]) / period
    def val(g, l): return 100.0 if l == 0 else 100 - 100 / (1 + g / l)
    out[period] = val(ag, al)
    for i in range(period, len(gains)):
        ag = (ag * (period - 1) + gains[i]) / period
        al = (al * (period - 1) + losses[i]) / period
        out[i + 1] = val(ag, al)
    return out


def vwap(bars):
    out, pv, vol = [], 0.0, 0.0
    for b in bars:
        tp = (b['high'] + b['low'] + b['close']) / 3
        pv += tp * b['volume']; vol += b['volume']
        out.append(pv / vol if vol else tp)
    return out


def with_indicators(bars):
    closes = [b['close'] for b in bars]
    rows = zip(bars, vwap(bars), ema(closes, 9), ema(closes, 20), rsi(closes, 14))
    r = lambda x, n=4: None if x is None else round(x, n)
    return [{**b, 'vwap': r(v), 'ema9': r(e9), 'ema20': r(e20), 'rsi14': r(rs, 2)} for b, v, e9, e20, rs in rows]


def parse_chart_bars(data):
    """Yahoo chart JSON -> OHLCV bars (ISO ts), skipping null rows. Raises ValueError on malformed."""
    try:
        res = data['chart']['result'][0]
        q = res['indicators']['quote'][0]
        ts = res.get('timestamp') or []
    except (KeyError, IndexError, TypeError) as e:
        raise ValueError('bad chart payload') from e
    out = []
    for i, t in enumerate(ts):
        try:
            o, h, l, c = (q[k][i] for k in ('open', 'high', 'low', 'close'))
            v = (q.get('volume') or [None] * len(ts))[i] or 0
        except (KeyError, IndexError):
            continue
        if None in (o, h, l, c):
            continue
        out.append({'ts': datetime.fromtimestamp(t, timezone.utc).isoformat(), 'open': float(o), 'high': float(h),
                    'low': float(l), 'close': float(c), 'volume': float(v)})
    return out


async def fetch_history(client, symbol, timeframe='5m'):
    """Real bars for a timeframe with indicators; [] on any network/parse error."""
    rng, interval = RANGES[timeframe]
    try:
        r = await client.get(chart_url(symbol, rng, interval), headers=UA)
        r.raise_for_status()
        return with_indicators(parse_chart_bars(r.json()))
    except Exception:
        return []


def bars_payload(symbol, timeframe, bars):
    keys = ('ts', 'open', 'high', 'low', 'close', 'volume', 'vwap', 'ema9', 'ema20', 'rsi14')
    return {'symbol': str(symbol).upper(), 'timeframe': timeframe, 'bars': [{k: b.get(k) for k in keys} for b in bars]}


class BarAggregator:
    """Live tick -> 5m OHLCV bars per symbol."""
    def __init__(self, minutes=5, keep=500):
        self.seconds, self.keep, self.bars = minutes * 60, keep, {}

    def update(self, tick):
        t = tick.timestamp if tick.timestamp.tzinfo else tick.timestamp.replace(tzinfo=timezone.utc)
        start = datetime.fromtimestamp(int(t.timestamp()) // self.seconds * self.seconds, timezone.utc).isoformat()
        rows = self.bars.setdefault(tick.symbol.upper(), [])
        if rows and rows[-1]['ts'] == start:
            b = rows[-1]
            b['high'] = max(b['high'], tick.price); b['low'] = min(b['low'], tick.price)
            b['close'] = tick.price; b['volume'] += tick.volume
        else:
            rows.append({'ts': start, 'open': tick.price, 'high': tick.price, 'low': tick.price, 'close': tick.price, 'volume': float(tick.volume)})
            del rows[:-self.keep]
        return rows[-1]

    def series(self, symbol):
        return with_indicators([dict(b) for b in self.bars.get(symbol.upper(), [])])
