"""Outbound watcher payloads must match the Mission Control ingest schemas."""
import asyncio
import json
import time
import httpx
import pytest
import daemon
from core import Indicators, Shadow, Packet
from test_watcher import tick


def make_daemon(monkeypatch, requests, status=200):
    monkeypatch.setenv('MACHINE_ID', 'studio')
    monkeypatch.setenv('ALENA_URL', 'https://alena.example')
    monkeypatch.setenv('ALENA_TOKEN', 'test-token')

    def handle(request):
        requests.append(request)
        return httpx.Response(status, json={'ok': status < 400})
    return httpx.AsyncClient(transport=httpx.MockTransport(handle))


def body(request):
    return json.loads(request.content)


def test_position_payload_maps_file_fields():
    p = {'id': 'a1', 'symbol': 'spy', 'entry': 100.0, 'quantity': 3, 'target': 110, 'stop': 95}
    payload, event = daemon.position_payload(p, 105)
    assert payload == {'symbol': 'SPY', 'side': 'long', 'qty': 3, 'avg_entry': 100.0,
                       'target_price': 110, 'stop_price': 95, 'status': 'open'}
    assert event is None
    assert daemon.position_payload(p, 111)[0]['status'] == 'target_hit'
    assert daemon.position_payload(p, 111)[1] == 'target'
    assert daemon.position_payload(p, 94)[0]['status'] == 'stopped'
    short = dict(p, side='short')
    assert daemon.position_payload(short, 111)[0]['status'] == 'stopped'
    assert daemon.position_payload(short, 94)[0]['status'] == 'target_hit'
    native = {'symbol': 'QQQ', 'side': 'long', 'qty': 2, 'avg_entry': 50, 'trailing_stop': 48}
    payload, event = daemon.position_payload(native, 51)
    assert payload['qty'] == 2 and payload['avg_entry'] == 50 and payload['trailing_stop'] == 48 and event is None


def test_shadow_payloads_match_schema():
    s = daemon.shadow_strategy_payload('orb', 'SPY')
    assert set(s) == {'strategy'} and s['strategy']['id'] == 'orb:spy' and s['strategy']['name']
    opened = daemon.shadow_trade_payload('ema', 'SPY', 100.0)
    assert opened == {'trade': {'strategy_id': 'ema:spy', 'symbol': 'SPY', 'side': 'long', 'qty': 1, 'entry_price': 100.0}}
    closed = daemon.shadow_trade_payload('ema', 'SPY', 100.0, 104.0)
    assert closed['trade']['exit_price'] == 104.0


def test_packet_and_catalyst_payloads_match_schema():
    serialized = Packet('1', 'Headline', 'https://example.com', '2026-12-24T12:00:00Z', 'down', 0.8, 'high', 'deepseek-flash').serialize()
    pk = daemon.packet_payload(serialized, 'spy')
    assert pk['title'] == 'Headline' and pk['symbol'] == 'SPY'
    assert pk['packet_json']['confidence'] == 0.8 and pk['packet_md'].startswith('# Headline')
    item = {'id': '1', 'headline': 'Headline', 'url': 'https://example.com', 'published_at': '2026-12-24T12:00:00Z', 'symbol': 'SPY'}
    c = daemon.catalyst_payload(item, serialized, 'deepseek-flash')
    assert c['headline'] == 'Headline' and c['symbol'] == 'SPY' and c['source'] == 'watcher'
    assert c['score'] == pytest.approx(-0.8) and c['confidence'] == 0.8 and c['scored_by'] == 'deepseek-flash'
    assert c['published_at'] == '2026-12-24T12:00:00Z'


async def test_publish_sends_flat_positions_and_shadow_transitions(monkeypatch, tmp_path):
    requests = []
    positions = tmp_path / 'positions.json'
    positions.write_text(json.dumps([{'id': 'p1', 'symbol': 'SPY', 'entry': 100, 'quantity': 2, 'target': 130, 'stop': 90}]))
    monkeypatch.setenv('POSITIONS_FILE', str(positions))
    async with make_daemon(monkeypatch, requests) as client:
        d = daemon.Daemon(client)
        d.deadline = time.monotonic() + 30
        d.epoch = 1
        shadow, ind = Shadow(), Indicators()
        for i, price in enumerate((100, 110, 120, 70)):
            t = tick(price, minutes=i)
            snap = ind.update(t)
            await d.queue.put((1, t, snap, shadow.update(snap)))
        task = asyncio.create_task(d.publish())
        await d.queue.join()
        task.cancel()
    paths = [r.url.path for r in requests]
    assert paths.count('/api/market') == 4
    pos = [body(r) for r in requests if r.url.path == '/api/positions']
    assert len(pos) == 4
    for b in pos:
        assert 'position' not in b
        assert b['symbol'] == 'SPY' and b['side'] == 'long' and b['qty'] == 2 and b['avg_entry'] == 100
        assert b['target_price'] == 130 and b['stop_price'] == 90
    assert [b['status'] for b in pos] == ['open', 'open', 'open', 'stopped']
    shadow_bodies = [body(r) for r in requests if r.url.path == '/api/shadow']
    assert shadow_bodies and all('strategies' not in b for b in shadow_bodies)
    strategies = [b['strategy']['id'] for b in shadow_bodies if 'strategy' in b]
    assert sorted(strategies) == ['ema:spy', 'orb:spy', 'vwap:spy']  # registered once each
    trades = [b['trade'] for b in shadow_bodies if 'trade' in b]
    assert trades
    for t in trades:
        assert t['strategy_id'] in strategies and t['side'] == 'long' and 'entry_price' in t
    ema = [t for t in trades if t['strategy_id'] == 'ema:spy']
    assert any('exit_price' in t for t in ema)  # ema round trip  closed on the drop to 70


async def test_shadow_registration_retries_when_not_delivered(monkeypatch):
    requests = []
    async with make_daemon(monkeypatch, requests) as client:
        d = daemon.Daemon(client)
        rows = [{'symbol': 'SPY', 'strategy': 'ema', 'entry': 100.0}]
        await d.publish_shadow(rows, 100.0)  # inactive: nothing sent, nothing remembered
        assert not requests and not d.shadow_registered and not d.shadow_prev
        d.deadline = time.monotonic() + 30
        await d.publish_shadow(rows, 100.0)
        assert [sorted(set(body(r)) - {'machine_id', 'epoch'}) for r in requests] == [['strategy'], ['trade']]
        await d.publish_shadow(rows, 101.0)  # still open: no duplicate trade
        assert len(requests) == 2
