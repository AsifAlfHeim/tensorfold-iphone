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

async def feed(client, symbols):
    provider = os.getenv('MARKET_PROVIDER', 'replay')
    if provider == 'replay':
        with open(os.environ['REPLAY_FILE']) as f:
            for line in f:
                r = json.loads(line)
                yield Tick(r['symbol'], r['price'], r['volume'], datetime.fromisoformat(r['timestamp']))
                await asyncio.sleep(0)
        return
    while True:
        try:
            if provider == 'finnhub':
                url = 'wss://ws.finnhub.io?token='+os.environ['FINNHUB_API_KEY']
                messages = [dict(type='subscribe', symbol=s) for s in symbols]
            elif provider == 'alpaca':
                url = 'wss://stream.data.alpaca.markets/v2/'+os.getenv('ALPACA_FEED','iex')
                messages = [dict(action='auth', key=os.environ['ALPACA_API_KEY'], secret=os.getenv('ALPACA_SECRET_KEY') or os.environ['ALPACA_API_SECRET']), dict(action='subscribe', trades=symbols)]
            elif provider == 'tradier':
                response = await client.post('https://api.tradier.com/v1/markets/events/session', headers={'Authorization':'Bearer '+os.environ['TRADIER_TOKEN'], 'Accept':'application/json'})
                response.raise_for_status()
                url = 'wss://ws.tradier.com/v1/markets/events'
                messages = [dict(sessionid=response.json()['stream']['sessionid'], symbols=symbols, linebreak=True)]
            else:
                raise ValueError('Unknown MARKET_PROVIDER')
            async with websockets.connect(url) as ws:
                for message in messages:
                    await ws.send(json.dumps(message))
                async for message in ws:
                    for tick in normalize(provider, json.loads(message)):
                        yield tick
        except (OSError, websockets.WebSocketException):
            await asyncio.sleep(2)
