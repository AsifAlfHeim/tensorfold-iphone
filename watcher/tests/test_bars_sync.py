import asyncio
from datetime import datetime, timezone, timedelta
import httpx, pytest
import bars
from core import Tick

def b(c, v=100, h=None, l=None):
    return {'ts': 'x', 'open': c, 'high': h or c, 'low': l or c, 'close': c, 'volume': v}

def test_vwap_cumulative():
    out = bars.vwap([b(10, 100, 11, 9), b(20, 300, 21, 19)])
    assert out[0] == pytest.approx(10) and out[1] == pytest.approx((1000 + 6000) / 400)

def test_ema():
    e = bars.ema([1, 2, 3], 9)
    assert e[0] == 1 and e[1] == pytest.approx(1.2) and e[2] == pytest.approx(1.2 * 0.8 + 0.6)
    assert bars.ema([5] * 30, 20)[-1] == pytest.approx(5)

def test_rsi():
    assert bars.rsi(list(range(10)))[-1] is None
    assert bars.rsi(list(range(20)))[-1] == 100.0
    assert bars.rsi(list(range(20, 0, -1)))[-1] == pytest.approx(0)
    r = bars.rsi([1, 2] * 15)
    assert 40 < r[-1] < 60 and r[13] is None and r[14] is not None

def test_with_indicators_keys():
    rows = bars.with_indicators([b(i + 1) for i in range(25)])
    assert set(rows[-1]) >= {'vwap', 'ema9', 'ema20', 'rsi14'} and rows[0]['rsi14'] is None

CHART = {'chart': {'result': [{'timestamp': [1735000000, 1735000300, 1735000600],
    'indicators': {'quote': [{'open': [1, None, 3], 'high': [2, 2, 4], 'low': [0.5, 1, 2], 'close': [1.5, 1, 3.5], 'volume': [10, 5, None]}]}}]}}

def test_parse_and_vix_mapping():
    rows = bars.parse_chart_bars(CHART)
    assert len(rows) == 2 and rows[1]['volume'] == 0 and rows[0]['ts'].endswith('+00:00')
    assert '/chart/%5EVIX' in bars.chart_url('vix', '1d', '5m') or '/chart/^VIX?range=1d&interval=5m' in bars.chart_url('vix', '1d', '5m')
    with pytest.raises(ValueError): bars.parse_chart_bars({})

def test_fetch_history_ok_and_network_error():
    seen = []
    def ok(req):
        seen.append(req); return httpx.Response(200, json=CHART)
    def boom(req): raise httpx.ConnectError('down')
    async def go(h):
        async with httpx.AsyncClient(transport=httpx.MockTransport(h)) as c:
            return await bars.fetch_history(c, 'VIX', '15m')
    rows = asyncio.run(go(ok))
    assert len(rows) == 2 and 'ema9' in rows[0]
    assert '^VIX' in str(seen[0].url) or '%5EVIX' in str(seen[0].url)
    assert 'range=5d' in str(seen[0].url) and 'Mozilla' in seen[0].headers['user-agent']
    assert asyncio.run(go(boom)) == []

def test_tick_aggregation():
    agg = bars.BarAggregator()
    t0 = datetime(2026, 12, 24, 14, 31, tzinfo=timezone.utc)
    for m, p in [(0, 10), (1, 12), (2, 9), (3, 11), (5, 20)]:
        agg.update(Tick('spy', p, 1, t0 + timedelta(minutes=m)))
    r = agg.bars['SPY']
    assert len(r) == 2
    assert r[0] == {'ts': '2026-12-24T14:30:00+00:00', 'open': 10, 'high': 12, 'low': 9, 'close': 11, 'volume': 4}
    assert r[1]['ts'] == '2026-12-24T14:35:00+00:00' and r[1]['open'] == 20
    assert agg.series('SPY')[-1]['vwap'] is not None

def test_payload_format():
    p = bars.bars_payload('spy', '5m', bars.with_indicators([b(1)]))
    assert p['symbol'] == 'SPY' and p['timeframe'] == '5m'
    assert list(p['bars'][0]) == ['ts', 'open', 'high', 'low', 'close', 'volume', 'vwap', 'ema9', 'ema20', 'rsi14']

def test_daemon_sync_posts_with_bearer(monkeypatch):
    import daemon
    monkeypatch.setenv('MACHINE_ID', 'proled'); monkeypatch.setenv('ALENA_URL', 'https://mc.example')
    monkeypatch.setenv('ALENA_TOKEN', 'k'); monkeypatch.setattr(daemon, 'gaming', lambda m: False)
    posts = []
    def h(req):
        if 'yahoo' in req.url.host: return httpx.Response(200, json=CHART)
        posts.append(req); return httpx.Response(200, json={})
    async def go():
        async with httpx.AsyncClient(transport=httpx.MockTransport(h)) as c:
            d = daemon.Daemon(c); d.deadline = float('inf'); d.core_symbols = {'SPY'}; d.watchlist = ['VIX']
            return await d.sync_bars_once()
    n = asyncio.run(go())
    assert n == len(posts) >= 6
    assert all(p.url.path == '/api/market/bars' and p.headers['authorization'] == 'Bearer k' for p in posts)
