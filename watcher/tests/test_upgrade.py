"""Upgrade coverage: indicator states, dynamic symbols, MCP position monitoring, alert relay, REST quotes, news."""
import asyncio
import json
import time
from datetime import datetime, timezone
import httpx
import pytest
import daemon
import feeds
from core import Indicators, Tick, ET, intraday_regime

ORIG_KEYS = {'symbol', 'price', 'vwap', 'ema9', 'ema20', 'orb_high', 'orb_low', 'orb_ready', 'rvol', 'atr', 'volatility_regime'}
NEW_KEYS = {'orb_breakout', 'vwap_state', 'ema_trend', 'rvol_spike', 'regime'}


def et(h, m, day=28):  # 2026-12-28 is a Monday
    return datetime(2026, 12, day, h, m, tzinfo=ET)


def tk(price, h=10, m=0, vol=100, sym='SPY'):
    return Tick(sym, price, vol, et(h, m))


@pytest.fixture(autouse=True)
def clean_env(monkeypatch):
    for k in ('GROK_SIGNING_SECRET', 'GROK_TOKEN', 'ALENA_RELAY_ALERTS', 'NTFY_URL', 'APNS_WEBHOOK', 'PUSHOVER_TOKEN',
              'SYMBOLS', 'FINNHUB_API_KEY', 'BENZINGA_API_KEY', 'NEWS_URL', 'DEEPSEEK_API_KEY', 'MARKET_PROVIDER',
              'CREDIT_PROFIT_TARGET_PCT', 'DEBIT_PROFIT_TARGET_PCT', 'HOUSE_MONEY_GAIN_PCT', 'DEEPSEEK_OFFPEAK_UTC_HOURS'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('MACHINE_ID', 'studio')
    monkeypatch.setenv('ALENA_URL', 'https://alena.example')
    monkeypatch.setenv('ALENA_TOKEN', 'test-token')
    monkeypatch.setenv('NEWS_SCORE_INTERVAL', '0')


def client_for(handler, requests):
    def handle(request):
        requests.append(request)
        return handler(request)
    return httpx.AsyncClient(transport=httpx.MockTransport(handle))


def ok(_r):
    return httpx.Response(200, json={'ok': True})


def leader(d):
    d.deadline = time.monotonic() + 60
    d.epoch = 1
    return d


# ---------- core ----------

def test_indicator_keys_backward_compatible_and_extended():
    snap = Indicators().update(tk(100))
    assert ORIG_KEYS | NEW_KEYS <= set(snap)
    assert snap['orb_breakout'] is None and snap['ema_trend'] == 'neutral' and snap['regime'] == 'warming'
    assert snap['vwap_state'] == 'above'


def test_orb_breakout_high_and_low():
    ind = Indicators()
    ind.update(tk(100, 9, 31)); ind.update(tk(102, 9, 35)); ind.update(tk(99, 9, 40))
    assert ind.update(tk(103, 9, 50))['orb_breakout'] == 'high'
    assert ind.update(tk(98, 9, 51))['orb_breakout'] == 'low'
    assert ind.update(tk(100, 9, 52))['orb_breakout'] is None


def test_vwap_reclaim_reject_states():
    ind = Indicators()
    ind.update(tk(100, vol=1000))
    s = ind.update(tk(99, m=1, vol=1))       # prev 100 >= vwap 100, now below
    assert s['vwap_state'] == 'reject'
    s = ind.update(tk(98, m=2, vol=1))
    assert s['vwap_state'] == 'below'
    s = ind.update(tk(101, m=3, vol=1))      # prev below prev vwap, now above
    assert s['vwap_state'] == 'reclaim'
    assert ind.update(tk(102, m=4, vol=1))['vwap_state'] == 'above'


def test_ema_trend_and_rvol_spike():
    ind = Indicators(expected_volume_per_minute=1)
    ind.update(tk(100, vol=1))
    up = ind.update(tk(105, m=0, vol=100))
    assert up['ema_trend'] == 'bullish' and up['rvol_spike'] is True
    down = Indicators(expected_volume_per_minute=10_000)
    down.update(tk(100)); s = down.update(tk(95))
    assert s['ema_trend'] == 'bearish' and s['rvol_spike'] is False


def test_intraday_regime_classification():
    assert intraday_regime(100, 100, 1, 1, None, 0) == 'warming'
    assert intraday_regime(100, 100, 1, 1, 3, 0) == 'catalyst_vol'
    assert intraday_regime(100, 100, 1, 1, 1, 2.0) == 'catalyst_vol'
    assert intraday_regime(101, 100, 2, 1, 1, 1) == 'trend_up'
    assert intraday_regime(99, 100, 1, 2, 1, 1) == 'trend_down'
    assert intraday_regime(101, 100, 1, 2, 1, 1) == 'calm_range'


# ---------- feeds ----------

def test_resolve_symbols_list_and_callable():
    assert feeds.resolve_symbols(['spy', 'QQQ', 'spy']) == ['SPY', 'QQQ']
    assert feeds.resolve_symbols(lambda: ['vix']) == ['VIX']


class FakeWS:
    def __init__(self, msgs, sent): self.msgs, self.sent = list(msgs), sent
    async def __aenter__(self): return self
    async def __aexit__(self, *a): return False
    async def send(self, m): self.sent.append(json.loads(m))
    async def recv(self):
        if self.msgs: return self.msgs.pop(0)
        await asyncio.sleep(10)


async def test_feed_resubscribes_when_symbol_set_changes(monkeypatch):
    monkeypatch.setenv('MARKET_PROVIDER', 'finnhub'); monkeypatch.setenv('FINNHUB_API_KEY', 'k')
    sent, connects = [], []
    symbols = {'set': ['SPY']}
    msg = json.dumps({'data': [{'s': 'SPY', 'p': 1, 'v': 1, 't': 1_700_000_000_000}]})
    def connect(url):
        connects.append(url)
        return FakeWS([msg], sent)
    monkeypatch.setattr(feeds.websockets, 'connect', connect)
    gen = feeds.feed(None, lambda: symbols['set'], check_seconds=0.01)
    assert (await gen.__anext__()).symbol == 'SPY'
    symbols['set'] = ['SPY', 'AAPL']
    await gen.__anext__()
    await gen.aclose()
    assert len(connects) == 2
    assert {m['symbol'] for m in sent[1:]} == {'SPY', 'AAPL'}


# ---------- daemon: symbols & positions ----------

def test_default_symbols_and_dynamic_watch():
    d = daemon.Daemon(None)
    assert d.watched_symbols() == ['QQQ', 'SPY', 'VIX']
    d.remote_positions = [{'symbol': 'aapl'}]
    assert d.watched_symbols() == ['AAPL', 'QQQ', 'SPY', 'VIX']


def test_symbols_env_override(monkeypatch):
    monkeypatch.setenv('SYMBOLS', 'IWM')
    assert daemon.Daemon(None).watched_symbols() == ['IWM']


async def test_fetch_positions_uses_status_open_and_bearer():
    reqs = []
    def h(r): return httpx.Response(200, json={'positions': [{'symbol': 'TSLA', 'side': 'long', 'qty': 2, 'avg_entry': 1, 'status': 'open'}]})
    async with client_for(h, reqs) as c:
        d = daemon.Daemon(c)
        rows = await d.fetch_positions()
    assert reqs[0].url.path == '/api/positions' and reqs[0].url.params['status'] == 'open'
    assert reqs[0].headers['Authorization'] == 'Bearer test-token'
    assert rows[0]['symbol'] == 'TSLA' and 'TSLA' in d.watched_symbols()


async def test_poll_positions_respects_gaming(monkeypatch, tmp_path):
    flag = tmp_path / 'GAMING.flag'; flag.write_text('1')
    monkeypatch.setattr(daemon, 'GAMING', flag)
    monkeypatch.setenv('MACHINE_ID', 'rogster'); monkeypatch.setenv('POSITIONS_POLL_SECONDS', '0.01')
    reqs = []
    async with client_for(ok, reqs) as c:
        task = asyncio.create_task(daemon.Daemon(c).poll_positions())
        await asyncio.sleep(0.05); task.cancel()
    assert reqs == []


# ---------- evaluate_position_alerts ----------

NOON = et(12, 0)


def events(p, price, snap=None, now=NOON):
    return {a['event_type']: a for a in daemon.evaluate_position_alerts(p, price, snap, now)}


def test_explicit_target_and_stop():
    p = {'symbol': 'SPY', 'side': 'long', 'qty': 1, 'avg_entry': 100, 'target_price': 110, 'stop_price': 95, 'status': 'open'}
    assert 'profit_target' in events(p, 110) and 'stop_loss' not in events(p, 110)
    assert 'stop_loss' in events(p, 95)
    s = {**p, 'side': 'short', 'target_price': 90, 'stop_price': 105}
    assert 'profit_target' in events(s, 89) and 'stop_loss' in events(s, 106)


def test_trailing_stop():
    p = {'symbol': 'SPY', 'side': 'long', 'qty': 1, 'avg_entry': 100, 'trailing_stop': 104, 'status': 'open'}
    assert events(p, 103)['stop_loss']['stop_price'] == 104


def test_pct_profit_targets_credit_and_debit(monkeypatch):
    debit = {'symbol': 'X', 'side': 'long', 'qty': 1, 'avg_entry': 1.0, 'status': 'open'}
    assert 'profit_target' not in events(debit, 1.59)
    assert 'profit_target' in events(debit, 1.60)
    credit = {'symbol': 'X', 'side': 'short', 'qty': 1, 'avg_entry': 1.0, 'status': 'open'}
    assert 'profit_target' in events(credit, 0.45)
    assert 'profit_target' not in events(credit, 0.50)
    monkeypatch.setenv('CREDIT_PROFIT_TARGET_PCT', '0.4')
    assert 'profit_target' in events(credit, 0.59)


def test_house_money_scale_out():
    p = {'symbol': 'X', 'side': 'long', 'qty': 5, 'avg_entry': 1.0, 'status': 'open'}
    a = events(p, 2.0)['house_money_scale_out']
    assert a['recommended_trim_qty'] == 2
    assert 'house_money_scale_out' not in events({**p, 'qty': 1}, 2.0)
    assert 'house_money_scale_out' not in events(p, 1.5)
    assert events({**p, 'qty': 2, 'scale_out_price': 1.2}, 1.25)['house_money_scale_out']['recommended_trim_qty'] == 1


def test_vwap_break():
    p = {'symbol': 'SPY', 'side': 'long', 'qty': 1, 'avg_entry': 100, 'status': 'open'}
    assert 'vwap_break' in events(p, 99, {'vwap': 100, 'vwap_state': 'reject'})
    assert 'vwap_break' not in events(p, 99, {'vwap': 100, 'vwap_state': 'reclaim'})
    assert 'vwap_break' in events({**p, 'side': 'short'}, 101, {'vwap': 100, 'vwap_state': 'reclaim'})


def test_flat_closeout_window():
    p = {'symbol': 'SPY', 'side': 'long', 'qty': 1, 'avg_entry': 100, 'status': 'open'}
    assert 'flat_closeout_315pm' in events(p, 100, now=et(15, 15))
    assert 'flat_closeout_315pm' in events(p, 100, now=et(16, 14))
    assert 'flat_closeout_315pm' not in events(p, 100, now=et(15, 14))
    assert 'flat_closeout_315pm' not in events(p, 100, now=et(16, 15))
    assert 'flat_closeout_315pm' not in events(p, 100, now=et(15, 30, day=26))  # Saturday
    assert events({**p, 'status': 'closed'}, 100, now=et(15, 30)) == {}


def test_dedupe_key_shape():
    k = daemon.alert_dedupe_key('spy', 'Long', 'stop_loss', et(10, 0), 2.00001)
    assert k == ('SPY', 'long', 'stop_loss', '2026-12-28', 2.0)


async def test_position_alerts_dedupe_and_relay():
    reqs = []
    async with client_for(ok, reqs) as c:
        d = leader(daemon.Daemon(c))
        p = {'symbol': 'SPY', 'side': 'long', 'qty': 1, 'avg_entry': 100, 'stop_price': 95, 'status': 'open'}
        assert len(await d.position_alerts(p, 94, now=NOON)) == 1
        assert await d.position_alerts(p, 93, now=NOON) == []
        assert len(await d.position_alerts({**p, 'qty': 2}, 93, now=NOON)) == 1  # size change re-alerts
    relayed = [json.loads(r.content) for r in reqs if r.url.path == '/api/alerts']
    assert len(relayed) == 2 and relayed[0]['event_type'] == 'stop_loss' and 'dedupe_key' not in relayed[0]


async def test_closeout_safeguard_fires_without_ticks():
    reqs = []
    async with client_for(ok, reqs) as c:
        d = leader(daemon.Daemon(c))
        d.remote_positions = [{'symbol': 'QQQ', 'side': 'short', 'qty': 3, 'avg_entry': 500, 'status': 'open'}]
        assert await d.closeout_safeguard(et(12, 0)) == []
        sent = await d.closeout_safeguard(et(15, 16))
        assert [a['event_type'] for a in sent] == ['flat_closeout_315pm']
        assert await d.closeout_safeguard(et(15, 30)) == []
    assert sum(r.url.path == '/api/alerts' for r in reqs) == 1


async def test_publish_evaluates_remote_positions():
    reqs = []
    async with client_for(ok, reqs) as c:
        d = leader(daemon.Daemon(c))
        d.remote_positions = [{'symbol': 'SPY', 'side': 'long', 'qty': 1, 'avg_entry': 100, 'target_price': 101, 'status': 'open'}]
        t = tk(102)
        await d.ingest_tick(t)
        task = asyncio.create_task(d.publish()); await d.queue.join(); task.cancel()
    alerts = [json.loads(r.content) for r in reqs if r.url.path == '/api/alerts']
    assert any(a['event_type'] == 'profit_target' for a in alerts)
    assert d.last_price['SPY'] == 102


# ---------- alert relay ----------

async def test_alert_relays_to_alena_when_no_direct_grok():
    reqs = []
    async with client_for(ok, reqs) as c:
        await leader(daemon.Daemon(c)).alert({'event_type': 'test'})
    assert [r.url.host + r.url.path for r in reqs] == ['alena.example/api/alerts']
    assert reqs[0].headers['Authorization'] == 'Bearer test-token'


async def test_alert_direct_grok_skips_relay_unless_forced(monkeypatch):
    monkeypatch.setenv('GROK_TOKEN', 'g')
    reqs = []
    async with client_for(ok, reqs) as c:
        await leader(daemon.Daemon(c)).alert({'event_type': 'test'})
        assert [r.url.path for r in reqs] == [httpx.URL(daemon.GROK).path]
        monkeypatch.setenv('ALENA_RELAY_ALERTS', '1'); reqs.clear()
        await leader(daemon.Daemon(c)).alert({'event_type': 'test'})
        assert '/api/alerts' in [r.url.path for r in reqs]


async def test_alert_relay_disabled_and_inactive(monkeypatch):
    monkeypatch.setenv('ALENA_RELAY_ALERTS', '0')
    reqs = []
    async with client_for(ok, reqs) as c:
        await leader(daemon.Daemon(c)).alert({'event_type': 'test'})
        monkeypatch.delenv('ALENA_RELAY_ALERTS')
        await daemon.Daemon(c).alert({'event_type': 'test'})  # not leader
    assert reqs == []


async def test_alert_relay_failure_does_not_raise():
    reqs = []
    async with client_for(lambda r: httpx.Response(500), reqs) as c:
        await leader(daemon.Daemon(c)).alert({'event_type': 'test'})
    assert len(reqs) == 1


# ---------- REST quotes ----------

async def test_rest_quote_vix_fallback_and_monotonic(monkeypatch):
    monkeypatch.setenv('FINNHUB_API_KEY', 'fk')
    reqs = []
    def h(r):
        return httpx.Response(200, json={'c': 0 if r.url.params['symbol'] == '^VIX' else 17.5})
    async with client_for(h, reqs) as c:
        d = leader(daemon.Daemon(c))
        assert d.rest_quotes_enabled()
        t1 = await d.quote_once('VIX'); t2 = await d.quote_once('VIX')
    assert [r.url.params['symbol'] for r in reqs] == ['^VIX', 'VIXY', '^VIX', 'VIXY']
    assert reqs[0].headers['X-Finnhub-Token'] == 'fk' and 'token' not in reqs[0].url.params
    assert t1.price == 17.5 and t2.timestamp > t1.timestamp
    assert d.queue.qsize() == 2 and 'VIX' in d.indicators


async def test_rest_quote_prefers_caret_vix(monkeypatch):
    monkeypatch.setenv('FINNHUB_API_KEY', 'fk')
    reqs = []
    async with client_for(lambda r: httpx.Response(200, json={'c': 20.1}), reqs) as c:
        t = await leader(daemon.Daemon(c)).quote_once('VIX')
    assert len(reqs) == 1 and t.price == 20.1


def test_alpaca_stream_excludes_rest_index(monkeypatch):
    monkeypatch.setenv('MARKET_PROVIDER', 'alpaca'); monkeypatch.setenv('FINNHUB_API_KEY', 'fk')
    assert 'VIX' not in daemon.Daemon(None).stream_symbols()
    monkeypatch.delenv('FINNHUB_API_KEY')
    assert not daemon.Daemon(None).rest_quotes_enabled()


# ---------- news ----------

def test_normalize_news_sources():
    f = daemon.normalize_finnhub_news([{'id': 1, 'headline': 'H', 'url': 'u', 'datetime': 1_700_000_000, 'related': 'aapl,msft', 'source': 'Reuters'}, {'id': 2}])
    assert f == [{'id': 'finnhub:1', 'headline': 'H', 'url': 'u', 'published_at': '2023-11-14T22:13:20Z', 'source': 'Reuters', 'symbol': 'AAPL'}]
    b = daemon.normalize_benzinga_news([{'id': 9, 'title': 'B', 'url': 'v', 'created': 'Mon', 'stocks': [{'name': 'tsla'}]}])
    assert b[0]['id'] == 'benzinga:9' and b[0]['symbol'] == 'TSLA' and b[0]['source'] == 'benzinga'


def test_catalyst_payload_predicted_move():
    ser = {'packet': {'direction': 'up', 'confidence': 0.5, 'impact': 'x'}}
    item = {'headline': 'H'}
    assert daemon.catalyst_payload(item, ser, 'm', 1.25)['predicted_move_pct'] == 1.25
    assert 'predicted_move_pct' not in daemon.catalyst_payload(item, ser, 'm')
    assert daemon.catalyst_payload({**item, 'predicted_move_pct': '-2'}, ser, 'm')['predicted_move_pct'] == -2.0


def deepseek_handler(r):
    if r.url.host == 'api.deepseek.com':
        content = json.dumps({'direction': 'down', 'confidence': 0.7, 'predicted_move_pct': -1.5, 'impact': 'risk-off'})
        return httpx.Response(200, json={'choices': [{'message': {'content': content}}]})
    if r.url.host == 'finnhub.io':
        return httpx.Response(200, json=[{'id': 5, 'headline': 'Fed shock', 'url': 'https://n', 'datetime': 1_700_000_000, 'related': 'SPY'}])
    if r.url.host == 'api.benzinga.com':
        return httpx.Response(200, json=[{'id': 6, 'title': 'Benz', 'url': 'https://b', 'created': 'Mon, 28 Dec 2026', 'stocks': []}])
    return httpx.Response(200, json={'ok': True})


async def test_news_from_finnhub_and_benzinga_with_predicted_move(monkeypatch):
    monkeypatch.setenv('FINNHUB_API_KEY', 'fk'); monkeypatch.setenv('BENZINGA_API_KEY', 'bk'); monkeypatch.setenv('DEEPSEEK_API_KEY', 'dk')
    reqs = []
    async with client_for(deepseek_handler, reqs) as c:
        d = leader(daemon.Daemon(c))
        assert d.news_enabled()
        await d.news_once()
        await d.news_once()  # seen ids are not rescored
    finn = next(r for r in reqs if r.url.host == 'finnhub.io')
    assert finn.url.path == '/api/v1/news' and finn.url.params['category'] == 'general'
    bz = next(r for r in reqs if r.url.host == 'api.benzinga.com')
    assert bz.url.path == '/api/v2/news'
    prompt = json.loads(next(r for r in reqs if r.url.host == 'api.deepseek.com').content)['messages'][0]['content']
    assert 'predicted_move_pct' in prompt
    cats = [json.loads(r.content) for r in reqs if r.url.path == '/api/catalysts']
    assert len(cats) == 2 and all(c['predicted_move_pct'] == -1.5 for c in cats)
    assert {c['headline'] for c in cats} == {'Fed shock', 'Benz'}


async def test_news_url_takes_precedence(monkeypatch):
    monkeypatch.setenv('NEWS_URL', 'https://feed.example/news'); monkeypatch.setenv('FINNHUB_API_KEY', 'fk'); monkeypatch.setenv('DEEPSEEK_API_KEY', 'dk')
    def h(r):
        if r.url.host == 'feed.example':
            return httpx.Response(200, json=[{'id': 'a', 'headline': 'N', 'url': 'u', 'published_at': '2026-12-28T10:00:00Z'}])
        return deepseek_handler(r)
    reqs = []
    async with client_for(h, reqs) as c:
        await leader(daemon.Daemon(c)).news_once()
    assert not any(r.url.host in ('finnhub.io', 'api.benzinga.com') for r in reqs)
    assert any(r.url.path == '/api/catalysts' for r in reqs)


def test_news_disabled_without_sources():
    assert not daemon.Daemon(None).news_enabled()
