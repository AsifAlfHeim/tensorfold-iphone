"""Lane 3 audit: public HTTPS ingest, failover order, no keep-awake hacks, heartbeat pacing."""
import asyncio
import re
from pathlib import Path

import pytest

import daemon
from core import Election, PRIORITY

ROOT = Path(__file__).resolve().parent.parent


def test_no_keep_awake_hacks_anywhere():
    for f in ROOT.glob('*.py'):
        src = f.read_text()
        for bad in ('caffeinate', 'SetThreadExecutionState', 'Keepalive('):
            assert bad not in src, f'{bad} found in {f.name}'
        # pmset is allowed only for the read-only battery query (`pmset -g batt`), never to alter sleep.
        for m in re.finditer(r'pmset', src):
            assert re.match(r"pmset'?,\s*'-g',\s*'batt'|pmset -g batt", src[m.start():m.start() + 30]) or \
                f.name == 'telemetry.py' and 'pmset' in src[max(0, m.start() - 40):m.start() + 40] and \
                not re.search(r'sleep|noidle|disablesleep|assertion', src[m.start():m.start() + 60]), \
                f'pmset keep-awake usage in {f.name}'
    assert not hasattr(daemon, 'Keepalive')


def test_failover_priority_order():
    assert sorted(PRIORITY, key=PRIORITY.get) == ['studio', 'rogster', 'proled']
    e = Election()
    for m in ('proled', 'rogster', 'studio'):
        e.heartbeat(m, 0)
    assert e.heartbeat('proled', 1)['leader'] == 'studio'
    assert e.heartbeat('studio', 2, paused=True)['leader'] == 'rogster'
    assert e.heartbeat('rogster', 3, paused=True)['leader'] == 'proled'
    with pytest.raises(ValueError):
        e.heartbeat('toaster', 4)


@pytest.mark.parametrize('url', ['http://alena.example.com', 'http://100.64.0.2:3000', 'alena.example.com'])
def test_rejects_non_https_ingest(monkeypatch, url):
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', url)
    with pytest.raises(ValueError):
        daemon.Daemon(None)


def test_rejects_unknown_machine(monkeypatch):
    monkeypatch.setenv('MACHINE_ID', 'laptop'); monkeypatch.setenv('ALENA_URL', 'https://a.example.com')
    with pytest.raises(ValueError):
        daemon.Daemon(None)


class Resp:
    def __init__(self, data): self.data = data
    def raise_for_status(self): pass
    def json(self): return self.data


class Client:
    def __init__(self, data): self.data = data; self.calls = []
    async def post(self, url, **kw):
        self.calls.append((url, kw)); return Resp(self.data)


def make(monkeypatch, machine, data, url='https://alena.example.com/'):
    monkeypatch.setenv('MACHINE_ID', machine); monkeypatch.setenv('ALENA_URL', url); monkeypatch.setenv('ALENA_TOKEN', 'tok')
    return daemon.Daemon(Client(data))


async def run_for(coro, seconds):
    task = asyncio.create_task(coro)
    await asyncio.sleep(seconds)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task


async def test_heartbeat_posts_public_https_with_bearer_and_takes_lease(monkeypatch):
    d = make(monkeypatch, 'studio', {'ok': True, 'failover': {'leader': 'studio'}})
    await run_for(d.heartbeat(), 0.3)
    url, kw = d.client.calls[0]
    assert url == 'https://alena.example.com/api/heartbeat'
    assert kw['headers']['Authorization'] == 'Bearer tok'
    assert kw['json']['machine_id'] == 'studio' and kw['json']['gaming_mode'] is False
    assert d.active()


async def test_standby_does_not_take_lease(monkeypatch):
    d = make(monkeypatch, 'proled', {'failover': {'leader': 'studio'}})
    await run_for(d.heartbeat(), 0.3)
    assert not d.active()
    assert await d.post('/api/market', {'symbol': 'SPY', 'price': 1}) is False


async def test_gaming_does_not_flood_heartbeats(monkeypatch, tmp_path):
    flag = tmp_path / 'GAMING.flag'; flag.touch()
    monkeypatch.setattr(daemon, 'GAMING', flag)
    d = make(monkeypatch, 'rogster', {'failover': {'leader': 'rogster'}})
    await run_for(d.heartbeat(), 0.6)
    assert len(d.client.calls) == 1, 'paused heartbeats must stay on the 2 s cadence'
    assert d.client.calls[0][1]['json']['gaming_mode'] is True
    assert not d.active()
