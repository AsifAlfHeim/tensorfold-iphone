import asyncio
import json
import os
from datetime import datetime, timezone
import websockets
from core import Tick

def normalize(provider, raw):
    rows = raw.get('data', []) if provider == 'finnhub' else raw if isinstance(raw, list) else [raw]
    for r in rows:
        if provider == 'finnhub':
            yield Tick(r['s'], float(r['p']), float(r['v']), datetime.fromtimestamp(r['t']/1000, timezone.utc))
        elif provider == 'alpaca' and r.get('T') == 't':
            yield Tick(r['S'], float(r['p']), float(r['s']), datetime.fromisoformat(r['t'].replace('Z','+00:00')))
        elif provider == 'tradier' and r.get('type') == 'trade':
            yield Tick(r['symbol'], float(r['price']), float(r['size']), datetime.fromtimestamp(float(r['date'])/1000, timezone.utc))

CORE_WATCHLIST = ('SPY', 'QQQ', 'VIX')


def parse_watchlist(data):
    """Symbols from a GET /api/watchlist body; core symbols always included, SPY/QQQ/VIX first."""
    raw = data.get('symbols') if isinstance(data, dict) else data if isinstance(data, list) else None
    if not isinstance(raw, list):
        raise ValueError('watchlist payload missing symbols')
    out = list(CORE_WATCHLIST)
    for x in raw:
        s = str(x.get('symbol') if isinstance(x, dict) else x).strip().upper()
        if s and s not in out:
            out.append(s)
    return out


async def fetch_watchlist(client, base, token, fallback=CORE_WATCHLIST):
    """GET {base}/api/watchlist; falls back to `fallback` (core SPY/QQQ/VIX) when unreachable or malformed."""
    try:
        r = await client.get(base.rstrip('/') + '/api/watchlist', headers={'Authorization': 'Bearer ' + token})
        r.raise_for_status()
        return parse_watchlist(r.json())
    except Exception:
        return list(fallback)


def resolve_symbols(symbols):
    """Return the current symbol list from a static list or a zero-arg callable."""
    current = symbols() if callable(symbols) else symbols
    return [s for s in dict.fromkeys(str(x).strip().upper() for x in current) if s]


async def feed(client, symbols, check_seconds=5.0):
    """Yield ticks. `symbols` may be a list or a callable; when the callable's set changes the
    stream reconnects and resubscribes."""
    provider = os.getenv('MARKET_PROVIDER', 'replay')
    if provider == 'replay':
        with open(os.environ['REPLAY_FILE']) as f:
            for line in f:
                r = json.loads(line)
                yield Tick(r['symbol'], r['price'], r['volume'], datetime.fromisoformat(r['timestamp']))
                await asyncio.sleep(0)
        return
    while True:
        subscribed = resolve_symbols(symbols)
        try:
            if provider == 'finnhub':
                url = 'wss://ws.finnhub.io?token='+os.environ['FINNHUB_API_KEY']
                messages = [dict(type='subscribe', symbol=s) for s in subscribed]
            elif provider == 'alpaca':
                url = 'wss://stream.data.alpaca.markets/v2/'+os.getenv('ALPACA_FEED','iex')
                messages = [dict(action='auth', key=os.environ['ALPACA_API_KEY'], secret=os.getenv('ALPACA_SECRET_KEY') or os.environ['ALPACA_API_SECRET']), dict(action='subscribe', trades=subscribed)]
            elif provider == 'tradier':
                response = await client.post('https://api.tradier.com/v1/markets/events/session', headers={'Authorization':'Bearer '+os.environ['TRADIER_TOKEN'], 'Accept':'application/json'})
                response.raise_for_status()
                url = 'wss://ws.tradier.com/v1/markets/events'
                messages = [dict(sessionid=response.json()['stream']['sessionid'], symbols=subscribed, linebreak=True)]
            else:
                raise ValueError('Unknown MARKET_PROVIDER')
            async with websockets.connect(url) as ws:
                for message in messages:
                    await ws.send(json.dumps(message))
                while True:
                    if callable(symbols) and set(resolve_symbols(symbols)) != set(subscribed):
                        break  # symbol set changed: reconnect and resubscribe
                    try:
                        message = await asyncio.wait_for(ws.recv(), timeout=check_seconds) if callable(symbols) else await ws.recv()
                    except asyncio.TimeoutError:
                        continue
                    for tick in normalize(provider, json.loads(message)):
                        yield tick
        except (OSError, websockets.WebSocketException):
            await asyncio.sleep(2)


# ---------------------------------------------------------------- Round 4: market internals
MARKET_INTERNALS = (('^VIX', 'VIX', 'macro'), ('^TNX', '10Y', 'macro'), ('DX-Y.NYB', 'DXY', 'macro'),
                    ('XLK', 'XLK', 'sector'), ('SMH', 'SMH', 'sector'), ('XLF', 'XLF', 'sector'), ('XLE', 'XLE', 'sector'))


def parse_internal_chart(data, symbol):
    """{symbol, price, change, change_pct} from Yahoo v8 chart JSON, or None."""
    try:
        meta = data['chart']['result'][0].get('meta') or {}
        price = float(meta['regularMarketPrice'])
    except (KeyError, IndexError, TypeError, ValueError):
        return None
    prev = meta.get('chartPreviousClose') or meta.get('previousClose')
    try:
        prev = float(prev) if prev else None
    except (TypeError, ValueError):
        prev = None
    return {'symbol': symbol, 'price': price,
            'change': round(price - prev, 4) if prev else None,
            'change_pct': round((price - prev) / prev * 100, 2) if prev else None}


async def fetch_market_internals(client):
    """Quote ^VIX, ^TNX, DX-Y.NYB and sector ETFs from Yahoo; skips symbols that fail (never raises)."""
    items = []
    for symbol, _label, _grp in MARKET_INTERNALS:
        try:
            r = await client.get(f'https://query1.finance.yahoo.com/v8/finance/chart/{symbol}',
                                 params={'range': '5d', 'interval': '1d'}, headers={'User-Agent': 'Mozilla/5.0'})
            r.raise_for_status()
            item = parse_internal_chart(r.json(), symbol)
        except Exception:
            item = None
        if item:
            items.append(item)
    return items
