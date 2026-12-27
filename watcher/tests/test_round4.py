"""Round 4: market internals push and price-alert evaluation."""
import json
import time
import httpx
import pytest
import daemon
import feeds

CHART = lambda p, prev: {'chart': {'result': [{'meta': {'regularMarketPrice': p, 'chartPreviousClose': prev}}]}}


@pytest.fixture(autouse=True)
def env(monkeypatch):
    for k in ('NTFY_URL', 'FINNHUB_API_KEY', 'GROK_SIGNING_SECRET', 'GROK_TOKEN', 'SYMBOLS'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('MACHINE_ID', 'studio')
    monkeypatch.setenv('ALENA_URL', 'https://alena.example')
    monkeypatch.setenv('ALENA_TOKEN', 'test-token')
    monkeypatch.setattr(daemon, 'gaming', lambda m: False)


def mk(handler, reqs):
    def h(r):
        reqs.append(r)
        return handler(r)
    return httpx.AsyncClient(transport=httpx.MockTransport(h))


def leader(d):
    d.deadline = time.monotonic() + 60
    d.epoch = 1
    return d


def test_parse_internal_chart():
    assert feeds.parse_internal_chart(CHART(110, 100), 'XLK') == {'symbol': 'XLK', 'price': 110.0, 'change': 10.0, 'change_pct': 10.0}
    assert feeds.parse_internal_chart({}, 'XLK') is None
    assert feeds.parse_internal_chart(CHART(5, None), '^TNX')['change_pct'] is None


async def test_fetch_market_internals_skips_failures():
    reqs = []
    def h(r):
        return httpx.Response(429) if 'XLE' in str(r.url) else httpx.Response(200, json=CHART(20, 19))
    async with mk(h, reqs) as c:
        items = await feeds.fetch_market_internals(c)
    assert [i['symbol'] for i in items] == ['^VIX', '^TNX', 'DX-Y.NYB', 'XLK', 'SMH', 'XLF']
    assert len(reqs) == 7


async def test_internals_once_posts_to_mission_control():
    reqs = []
    def h(r):
        if r.url.host == 'alena.example': return httpx.Response(200, json={'ok': True})
        return httpx.Response(200, json=CHART(15, 16))
    async with mk(h, reqs) as c:
        assert await leader(daemon.Daemon(c)).internals_once() is True
    post = [r for r in reqs if r.url.path == '/api/market/internals'][0]
    body = json.loads(post.content)
    assert len(body['items']) == 7 and body['items'][0]['symbol'] == '^VIX'
    assert post.headers['authorization'] == 'Bearer test-token'


async def test_internals_once_inactive_noop():
    reqs = []
    async with mk(lambda r: httpx.Response(200, json=CHART(1, 1)), reqs) as c:
        d = daemon.Daemon(c)
        assert await d.internals_once() is False
    assert not any(r.url.path == '/api/market/internals' for r in reqs)


def test_crossed_rules():
    assert daemon.price_alert_crossed('above', 100, 100)
    assert not daemon.price_alert_crossed('above', 100, 99.9)
    assert daemon.price_alert_crossed('below', 100, 99)
    assert not daemon.price_alert_crossed('sideways', 100, 100)
    assert 'crossed above 600' in daemon.price_alert_message({'symbol': 'spy', 'direction': 'above', 'target_price': 600, 'label': 'ATH'}, 601)


ALERTS = [
    {'id': 'a', 'symbol': 'SPY', 'target_price': 600, 'direction': 'above', 'active': True, 'label': 'ATH'},
    {'id': 'b', 'symbol': 'QQQ', 'target_price': 500, 'direction': 'below', 'active': True},
    {'id': 'c', 'symbol': 'NVDA', 'target_price': 100, 'direction': 'below', 'active': True},
]


async def test_price_alerts_trigger_and_ntfy(monkeypatch):
    monkeypatch.setenv('NTFY_URL', 'https://ntfy.sh/alena')
    reqs = []
    def h(r):
        if r.url.path == '/api/price-alerts' and r.method == 'GET': return httpx.Response(200, json={'alerts': ALERTS})
        if r.url.path == '/api/price-alerts': return httpx.Response(200, json={'ok': True})
        if 'NVDA' in str(r.url): return httpx.Response(200, json=CHART(95, 99))  # quote fallback
        return httpx.Response(200, text='ok')
    async with mk(h, reqs) as c:
        d = leader(daemon.Daemon(c))
        d.last_price.update({'SPY': 601.5, 'QQQ': 510})
        fired = await d.price_alerts_once()
    assert fired == ['a', 'c']
    get = [r for r in reqs if r.method == 'GET' and r.url.path == '/api/price-alerts'][0]
    assert get.url.params['active'] == 'true'
    posts = [json.loads(r.content) for r in reqs if r.method == 'POST' and r.url.path == '/api/price-alerts']
    assert posts == [{'id': 'a', 'mark_triggered': True, 'triggered_price': 601.5}, {'id': 'c', 'mark_triggered': True, 'triggered_price': 95.0}]
    ntfy = [r for r in reqs if r.url.host == 'ntfy.sh']
    assert len(ntfy) == 2 and b'SPY crossed above 600' in ntfy[0].content


async def test_price_alerts_no_ntfy_and_failures_tolerated():
    reqs = []
    def h(r):
        if r.method == 'GET': return httpx.Response(200, json={'alerts': ALERTS[:1]})
        return httpx.Response(500)
    async with mk(h, reqs) as c:
        d = leader(daemon.Daemon(c))
        d.last_price['SPY'] = 700
        assert await d.price_alerts_once() == []
    assert not any(r.url.host == 'ntfy.sh' for r in reqs)


async def test_price_alerts_unreachable_api():
    async with mk(lambda r: httpx.Response(503), []) as c:
        assert await leader(daemon.Daemon(c)).price_alerts_once() == []


def test_no_sudo_or_caffeinate():
    import pathlib
    for f in ('daemon.py', 'feeds.py'):
        src = (pathlib.Path(__file__).parent.parent / f).read_text()
        assert 'sudo' not in src and 'caffeinate' not in src
