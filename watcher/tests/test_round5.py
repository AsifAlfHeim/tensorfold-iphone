"""Round 5: news prediction accuracy loop."""
import json
import time
from datetime import datetime, timezone, timedelta
import httpx
import pytest
import daemon

NOW = datetime(2026, 12, 22, 16, 0, tzinfo=timezone.utc)
iso = lambda mins: (NOW - timedelta(minutes=mins)).isoformat().replace('+00:00', 'Z')


@pytest.fixture(autouse=True)
def env(monkeypatch):
    for k in ('NTFY_URL', 'FINNHUB_API_KEY', 'SYMBOLS'):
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


def test_news_due_windows():
    assert daemon.news_due_windows({'published_at': iso(5)}, NOW) == []
    assert daemon.news_due_windows({'published_at': iso(20)}, NOW) == ['15m']
    assert daemon.news_due_windows({'published_at': iso(61)}, NOW) == ['15m', '60m']
    assert daemon.news_due_windows({'published_at': iso(61), 'evaluated_15m_at': 'x'}, NOW) == ['60m']
    assert daemon.news_due_windows({'published_at': 'garbage'}, NOW) == []
    assert daemon.news_due_windows({}, NOW) == []
    assert daemon.news_due_windows({'published_at': (NOW - timedelta(minutes=16)).timestamp()}, NOW) == ['15m']


async def test_evaluate_posts_due_windows_with_known_price():
    reqs = []
    pending = [{'id': 1, 'symbol': 'NVDA', 'published_at': iso(70), 'price_at_alert': '130'},
               {'id': 2, 'symbol': 'SPY', 'published_at': iso(3)},
               {'id': 3, 'symbol': None, 'published_at': iso(70)}]
    def h(r):
        if r.method == 'GET' and r.url.path == '/api/news/accuracy':
            assert r.headers['authorization'] == 'Bearer test-token'
            return httpx.Response(200, json={'summary': {}, 'pending': pending, 'recent': []})
        return httpx.Response(200, json={'ok': True})
    async with mk(h, reqs) as c:
        d = leader(daemon.Daemon(c))
        d.last_price['NVDA'] = 133.0
        out = await d.evaluate_news_accuracy(NOW)
    assert out == [(1, '15m'), (1, '60m')]
    posts = [json.loads(r.content) for r in reqs if r.method == 'POST']
    assert posts == [{'catalyst_id': 1, 'window': '15m', 'actual_price': 133.0, 'price_at_alert': 130.0},
                     {'catalyst_id': 1, 'window': '60m', 'actual_price': 133.0, 'price_at_alert': 130.0}]


async def test_evaluate_fetches_yahoo_quote_when_unknown():
    reqs = []
    chart = {'chart': {'result': [{'meta': {'regularMarketPrice': 42.5, 'chartPreviousClose': 40}}]}}
    def h(r):
        if 'yahoo' in r.url.host: return httpx.Response(200, json=chart)
        if r.method == 'GET': return httpx.Response(200, json={'pending': [{'id': 9, 'symbol': 'AMD', 'published_at': iso(16)}]})
        return httpx.Response(200, json={'ok': True})
    async with mk(h, reqs) as c:
        out = await leader(daemon.Daemon(c)).evaluate_news_accuracy(NOW)
    assert out == [(9, '15m')]
    body = json.loads([r for r in reqs if r.method == 'POST'][0].content)
    assert body['actual_price'] == 42.5 and 'price_at_alert' not in body


async def test_evaluate_tolerates_failures_and_inactive():
    reqs = []
    async with mk(lambda r: httpx.Response(500), reqs) as c:
        assert await leader(daemon.Daemon(c)).evaluate_news_accuracy(NOW) == []
        d = daemon.Daemon(c)  # not leader
        n = len(reqs)
        assert await d.evaluate_news_accuracy(NOW) == []
        assert len(reqs) == n
    def h(r):
        if r.method == 'GET': return httpx.Response(200, json={'pending': [{'id': 1, 'symbol': 'NVDA', 'published_at': iso(20)}]})
        return httpx.Response(503)
    async with mk(h, []) as c:
        d = leader(daemon.Daemon(c)); d.last_price['NVDA'] = 1.0
        assert await d.evaluate_news_accuracy(NOW) == []
