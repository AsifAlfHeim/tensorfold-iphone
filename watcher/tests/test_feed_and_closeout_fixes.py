"""Regression tests: 3-DTE spreads must not trigger 3:15 PM 0DTE closeout; WS error/stall reconnect;
REST fallback for stale equities; Focus never serves stale snapshot prices."""
import asyncio
import json
import time
from datetime import datetime, timezone, timedelta
import httpx
import pytest
import daemon
import feeds
from core import ET, Tick


@pytest.fixture(autouse=True)
def clean_env(monkeypatch):
    for k in ('FINNHUB_API_KEY', 'MARKET_PROVIDER', 'SYMBOLS', 'GROK_SIGNING_SECRET', 'GROK_TOKEN', 'ALENA_RELAY_ALERTS',
              'NTFY_URL', 'APNS_WEBHOOK', 'PUSHOVER_TOKEN', 'WS_STALL_SECONDS', 'WS_STALE_FALLBACK_SECONDS'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('MACHINE_ID', 'studio')
    monkeypatch.setenv('ALENA_URL', 'https://alena.example')
    monkeypatch.setenv('ALENA_TOKEN', 'test-token')


def et(h, m, day=28):  # 2026-12-28 is a Monday
    return datetime(2026, 12, day, h, m, tzinfo=ET)


CLOSE = et(15, 15)


def leader(d):
    d.deadline = time.monotonic() + 60
    d.epoch = 1
    return d


def spread(sym):
    return {'symbol': f'{sym} 2026-12-31 75/76 CALL CREDIT SPREAD', 'side': 'short', 'qty': 1, 'avg_entry': 0.4,
            'status': 'open', 'dte': 3, 'strategy': 'call credit spread',
            'legs': [{'expiry': '2026-12-31', 'strike': 75, 'type': 'call'}, {'expiry': '2026-12-31', 'strike': 76, 'type': 'call'}]}


ZERO = {'symbol': 'SPY 2026-12-28 738C', 'side': 'long', 'qty': 1, 'avg_entry': 2.0, 'status': 'open',
        'dte': 0, 'expiry': '2026-12-28'}


def kinds(p, now=CLOSE):
    return [a['event_type'] for a in daemon.evaluate_position_alerts(p, p['avg_entry'], None, now)]


# ---------- Bug 2: 0DTE closeout scope ----------

@pytest.mark.parametrize('sym', ['HOOD', 'MSTR'])
def test_three_dte_spreads_do_not_fire_closeout(sym):
    p = spread(sym)
    assert daemon.is_zero_dte_position(p, CLOSE) is False
    assert 'flat_closeout_315pm' not in kinds(p)
    # even without dte, the leg expiry alone keeps it out
    q = {k: v for k, v in p.items() if k != 'dte'}
    assert daemon.is_zero_dte_position(q, CLOSE) is False
    assert 'flat_closeout_315pm' not in kinds(q)
    # symbol-only ISO date
    assert daemon.is_zero_dte_position({'symbol': p['symbol']}, CLOSE) is False


def test_zero_dte_fires_closeout():
    assert daemon.is_zero_dte_position(ZERO, CLOSE)
    assert 'flat_closeout_315pm' in kinds(ZERO)
    assert 'flat_closeout_315pm' in kinds({**{k: v for k, v in ZERO.items() if k != 'dte'}})
    assert 'flat_closeout_315pm' in kinds({'symbol': 'SPY 2026-12-28 738C', 'side': 'long', 'qty': 1, 'avg_entry': 2.0})
    assert 'flat_closeout_315pm' not in kinds(ZERO, et(15, 14))


def test_is_zero_dte_variants():
    z = daemon.is_zero_dte_position
    assert z({'dte': '0'}, CLOSE) and z({'dte': 0.0}, CLOSE) and not z({'dte': 1}, CLOSE)
    assert z({'expiration_date': '2026-12-28'}, CLOSE)
    assert z({'legs': [{'expiration': '2026-12-28'}, {'expiration': '2027-01-02'}]}, CLOSE)  # nearest leg today
    assert z({'symbol': 'SPY261228C00738000'}, CLOSE)
    assert not z({'symbol': 'SPY261231C00738000'}, CLOSE)
    assert z({'symbol': 'SPX', 'strategy': '0DTE iron condor'}, CLOSE)
    assert not z({'symbol': 'SPY', 'strategy_name': 'non-0dte swing'}, CLOSE)
    for plain in ({'symbol': 'SPY'}, {'symbol': 'NVDA', 'side': 'long'}, {'symbol': 'BTC-USD'}, {}):
        assert not z(plain, CLOSE)
    # 20:30 UTC on 12-28 is still 12-28 ET
    assert z({'expiry': '2026-12-28'}, datetime(2026, 12, 28, 20, 30, tzinfo=timezone.utc))


async def test_closeout_safeguard_skips_multi_dte():
    async with httpx.AsyncClient(transport=httpx.MockTransport(lambda r: httpx.Response(200, json={}))) as c:
        d = leader(daemon.Daemon(c))
        d.remote_positions = [spread('HOOD'), spread('MSTR'), ZERO]
        sent = await d.closeout_safeguard(et(15, 16))
    assert [a['symbol'] for a in sent] == ['SPY 2026-12-28 738C']


# ---------- Bug 1a: feed error frames & stall watchdog ----------

def test_detect_feed_error():
    assert '406' in feeds.detect_feed_error('alpaca', [{'T': 'error', 'code': 406, 'msg': 'connection limit exceeded'}])
    assert '401' in feeds.detect_feed_error('alpaca', [{'T': 'error', 'code': 401, 'msg': 'not authenticated'}])
    assert feeds.detect_feed_error('finnhub', {'type': 'error', 'msg': 'Invalid token'})
    assert feeds.detect_feed_error('alpaca', [{'T': 'success', 'msg': 'authenticated'}]) is None
    assert feeds.detect_feed_error('alpaca', [{'T': 't', 'S': 'SPY', 'p': 1, 's': 1, 't': '2026-12-28T15:00:00Z'}]) is None
    assert feeds.detect_feed_error('finnhub', {'type': 'trade', 'data': []}) is None


class FakeWS:
    def __init__(self, msgs): self.msgs, self.closed = list(msgs), False
    async def __aenter__(self): return self
    async def __aexit__(self, *a): return False
    async def send(self, m): pass
    async def close(self): self.closed = True
    async def recv(self):
        if self.msgs: return self.msgs.pop(0)
        await asyncio.sleep(10)


TRADE = json.dumps([{'T': 't', 'S': 'SPY', 'p': 600.5, 's': 10, 't': '2026-12-28T15:00:00Z'}])


def alpaca_env(monkeypatch):
    monkeypatch.setenv('MARKET_PROVIDER', 'alpaca')
    monkeypatch.setenv('ALPACA_API_KEY', 'k'); monkeypatch.setenv('ALPACA_SECRET_KEY', 's')


async def test_feed_reconnects_on_error_frame_with_backoff(monkeypatch, capsys):
    alpaca_env(monkeypatch)
    scripts = [[json.dumps([{'T': 'error', 'code': 406, 'msg': 'connection limit exceeded'}])],
               [json.dumps([{'T': 'error', 'code': 401, 'msg': 'not authenticated'}])],
               [TRADE]]
    socks, sleeps = [], []
    def connect(url):
        socks.append(FakeWS(scripts[len(socks)])); return socks[-1]
    async def fake_sleep(s): sleeps.append(s)
    monkeypatch.setattr(feeds.websockets, 'connect', connect)
    gen = feeds.feed(None, ['SPY'], stall_seconds=0, sleep=fake_sleep)
    tick = await gen.__anext__()
    await gen.aclose()
    assert tick.symbol == 'SPY' and tick.price == 600.5
    assert len(socks) == 3 and socks[0].closed and socks[1].closed
    assert sleeps == [2, 5]
    out = capsys.readouterr().out
    assert '406' in out and '401' in out


async def test_feed_stall_watchdog_reconnects(monkeypatch, capsys):
    alpaca_env(monkeypatch)
    scripts = [[], [TRADE]]  # first socket is silent forever
    socks, sleeps = [], []
    def connect(url):
        socks.append(FakeWS(scripts[len(socks)])); return socks[-1]
    async def fake_sleep(s): sleeps.append(s)
    monkeypatch.setattr(feeds.websockets, 'connect', connect)
    gen = feeds.feed(None, ['SPY'], stall_seconds=0.05, market_hours_fn=lambda: True, sleep=fake_sleep)
    tick = await asyncio.wait_for(gen.__anext__(), 2)
    await gen.aclose()
    assert tick.symbol == 'SPY' and len(socks) == 2 and sleeps == [2]
    assert 'stalled' in capsys.readouterr().out


async def test_feed_stall_watchdog_idle_outside_market_hours(monkeypatch):
    alpaca_env(monkeypatch)
    socks = []
    def connect(url):
        socks.append(FakeWS([])); return socks[-1]
    monkeypatch.setattr(feeds.websockets, 'connect', connect)
    gen = feeds.feed(None, ['SPY'], stall_seconds=0.02, market_hours_fn=lambda: False)
    with pytest.raises(asyncio.TimeoutError):
        await asyncio.wait_for(gen.__anext__(), 0.2)
    assert len(socks) == 1


# ---------- Bug 1b: REST fallback & Focus staleness ----------

def quote_handler(prices, calls):
    def handle(r):
        calls.append(r)
        if 'finnhub.io' in r.url.host:
            sym = r.url.params['symbol']
            return httpx.Response(200, json={'c': prices.get(sym, 0), 'pc': 1, 'h': 2, 'l': 0.5, 'dp': 0.1})
        if 'yahoo' in r.url.host:
            sym = r.url.path.rsplit('/', 1)[-1]
            return httpx.Response(200, json={'chart': {'result': [{'meta': {'regularMarketPrice': prices.get(sym, 0) or None,
                                                                             'chartPreviousClose': 1}}]}})
        return httpx.Response(200, json={'ok': True})
    return handle


MARKET = et(14, 0)


async def test_rest_fallback_quotes_stale_equities(monkeypatch):
    monkeypatch.setenv('FINNHUB_API_KEY', 'k')
    prices = {'SPY': 690.1, 'QQQ': 620.2, 'NVDA': 190.3, '^VIX': 14.0}
    calls = []
    async with httpx.AsyncClient(transport=httpx.MockTransport(quote_handler(prices, calls))) as c:
        d = leader(daemon.Daemon(c))
        monkeypatch.setattr(d, 'watched_symbols', lambda: ['SPY', 'QQQ', 'VIX', 'NVDA'])
        monkeypatch.setattr(d, 'rest_quotes_enabled', lambda: True)
        stale = MARKET - timedelta(hours=4, minutes=45)
        d.last_tick_at = {'SPY': stale, 'QQQ': stale, 'NVDA': MARKET - timedelta(seconds=46)}
        done = await d.rest_quotes_once(MARKET)
        assert set(done) == {'VIX', 'SPY', 'QQQ', 'NVDA'}
        assert d.last_price['SPY'] == 690.1 and d.last_price['NVDA'] == 190.3
        # fresh WS ticks -> no fallback
        d.last_tick_at = {s: MARKET - timedelta(seconds=5) for s in ('SPY', 'QQQ', 'NVDA')}
        assert d.stale_stream_symbols(MARKET) == []
        # outside market hours -> no fallback
        d.last_tick_at = {}
        assert d.stale_stream_symbols(et(18, 0)) == []
        assert set(d.stale_stream_symbols(MARKET)) == {'SPY', 'QQQ', 'NVDA'}


async def test_rest_fallback_uses_yahoo_when_finnhub_empty(monkeypatch):
    monkeypatch.setenv('FINNHUB_API_KEY', 'k')
    calls = []
    def handle(r):
        calls.append(r)
        if 'finnhub.io' in r.url.host:
            return httpx.Response(200, json={'c': 0})
        return httpx.Response(200, json={'chart': {'result': [{'meta': {'regularMarketPrice': 191.5, 'chartPreviousClose': 190}}]}})
    async with httpx.AsyncClient(transport=httpx.MockTransport(handle)) as c:
        d = leader(daemon.Daemon(c))
        tick = await d.rest_fallback_quote('NVDA')
    assert tick.price == 191.5 and d.last_price['NVDA'] == 191.5


async def test_focus_does_not_serve_stale_snapshot(monkeypatch):
    monkeypatch.delenv('FINNHUB_API_KEY', raising=False)
    prices = {'SPY': 690.1, 'QQQ': 620.2}
    posted, calls = [], []
    base = quote_handler(prices, calls)
    def handle(r):
        if r.url.path == '/api/focus': posted.append(json.loads(r.content))
        return base(r)
    async with httpx.AsyncClient(transport=httpx.MockTransport(handle)) as c:
        d = leader(daemon.Daemon(c))
        old = datetime.now(timezone.utc) - timedelta(hours=4, minutes=45)
        d.last_snapshot = {'SPY': {'symbol': 'SPY', 'price': 600.0, 'regime': 'calm_range'},
                           'QQQ': {'symbol': 'QQQ', 'price': 500.0}}
        d.last_snapshot_at = {'SPY': old, 'QQQ': old}
        monkeypatch.setattr(daemon, 'is_us_market_hours', lambda now=None: True)
        await d.focus_once(datetime.now(timezone.utc))
    items = {i['symbol']: i for i in posted[-1]['items']}
    assert items['SPY']['price'] == 690.1 and items['QQQ']['price'] == 620.2
    assert items['SPY']['quote_as_of'] and items['SPY']['playbook_strategy'] != 'VWAP Reclaim'


async def test_focus_uses_fresh_snapshot(monkeypatch):
    posted = []
    def handle(r):
        if r.url.path == '/api/focus': posted.append(json.loads(r.content))
        return httpx.Response(200, json={'ok': True})
    async with httpx.AsyncClient(transport=httpx.MockTransport(handle)) as c:
        d = leader(daemon.Daemon(c))
        now = datetime.now(timezone.utc)
        d.last_snapshot = {'SPY': {'symbol': 'SPY', 'price': 690.0}, 'QQQ': {'symbol': 'QQQ', 'price': 620.0}}
        d.last_snapshot_at = {'SPY': now - timedelta(seconds=5), 'QQQ': now - timedelta(seconds=5)}
        monkeypatch.setattr(daemon, 'is_us_market_hours', lambda now=None: True)
        await d.focus_once(now)
    items = {i['symbol']: i for i in posted[-1]['items']}
    assert items['SPY']['price'] == 690.0 and items['SPY']['quote_as_of']


def test_focus_item_quote_as_of():
    item = daemon.focus_item('SPY', {'price': 1.0, 'as_of': '2026-12-28T19:00:00Z'})
    assert item['quote_as_of'] == '2026-12-28T19:00:00Z'
