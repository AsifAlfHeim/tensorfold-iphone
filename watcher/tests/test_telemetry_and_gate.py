import asyncio
import json
import os
import sys
from datetime import datetime
from zoneinfo import ZoneInfo

import httpx
import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import daemon  # noqa: E402
import telemetry  # noqa: E402

NY = ZoneInfo('America/New_York')


def et(y, mo, d, h, mi, s=0):
    return datetime(y, mo, d, h, mi, s, tzinfo=NY)


# ---------- parsers ----------

IOREG = '''+-o AGXAcceleratorG13X  <class AGXAcceleratorG13X>
    "PerformanceStatistics" = {"In use system memory"=123,"Device Utilization %"=37,"Renderer Utilization %"=30}
+-o AGXAcceleratorG13X  <class AGXAcceleratorG13X>
    "PerformanceStatistics" = {"Device Utilization %"=52,"Renderer Utilization %"=41}
'''


def test_parse_ioreg_gpu_max_and_fallback():
    assert telemetry.parse_ioreg_gpu(IOREG) == 52
    assert telemetry.parse_ioreg_gpu('"Renderer Utilization %"=12 "Renderer Utilization %"=8') == 12
    assert telemetry.parse_ioreg_gpu('') is None
    assert telemetry.parse_ioreg_gpu('nothing here') is None


VM_STAT = '''Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                               10000.
Pages active:                            200000.
Pages inactive:                          150000.
Pages speculative:                        10000.
Pages wired down:                        100000.
Pages occupied by compressor:             50000.
'''


def test_parse_vm_stat():
    total = 16 * 1024 ** 3
    used, tot, pct = telemetry.parse_vm_stat(VM_STAT, total)
    exp_used = 360000 * 16384
    assert tot == 16.0
    assert used == pytest.approx(exp_used / 1024 ** 3)
    assert pct == pytest.approx(exp_used / total * 100)
    assert telemetry.parse_vm_stat('', total) == (None, None, None)
    assert telemetry.parse_vm_stat(VM_STAT, None) == (None, None, None)


def test_parse_boottime():
    txt = '{ sec = 1700000000, usec = 123456 } Tue Nov 14 22:13:20 2023'
    assert telemetry.parse_boottime(txt, now=1700003600.7) == 3600
    assert telemetry.parse_boottime('garbage') is None


def test_parse_pmset_batt():
    ac = "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t87%; charging; 0:40 remaining present: true"
    bat = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t42%; discharging;"
    assert telemetry.parse_pmset_batt(ac) == ('AC', 87.0)
    assert telemetry.parse_pmset_batt(bat) == ('Battery', 42.0)
    assert telemetry.parse_pmset_batt("Now drawing from 'AC Power'") == ('AC', None)  # desktop Mac
    assert telemetry.parse_pmset_batt('') == ('Unknown', None)


def test_parse_nvidia_smi():
    out = telemetry.parse_nvidia_smi('63, 7123, 24564, 71\n')
    assert out == {'gpu_pct': 63.0, 'vram_used_mb': 7123.0, 'vram_total_mb': 24564.0, 'temp_c': 71.0}
    na = telemetry.parse_nvidia_smi('5, 100, 8192, [N/A]')
    assert na['temp_c'] is None and na['gpu_pct'] == 5.0
    assert telemetry.parse_nvidia_smi('')['gpu_pct'] is None


def test_linux_parsers_and_ps_fallback():
    a = telemetry.parse_proc_stat('cpu  100 0 100 800 0 0 0 0 0 0\ncpu0 1 2 3 4')
    b = telemetry.parse_proc_stat('cpu  200 0 200 900 0 0 0 0 0 0')
    assert telemetry._delta_pct(a, b) == pytest.approx(200 / 300 * 100)
    used, tot, pct = telemetry.parse_meminfo('MemTotal: 8388608 kB\nMemFree: 1 kB\nMemAvailable: 2097152 kB\n')
    assert tot == 8.0 and used == 6.0 and pct == 75.0
    assert telemetry.cpu_pct_from_ps(' %CPU\n 50.0\n 30.0\n 20,0\n', 4) == 25.0
    assert telemetry.cpu_pct_from_ps(' %CPU\n 900\n', 2) == 100.0


def test_collect_telemetry_shape_and_no_fake_temp():
    t = telemetry.collect_telemetry('studio', gaming_mode=True)
    assert set(t) == {'cpu_pct', 'gpu_pct', 'ram_pct', 'temp_c', 'ram_used_gb', 'ram_total_gb', 'uptime_seconds',
                      'power_state', 'battery_pct', 'vram_used_mb', 'vram_total_mb', 'thermal_state', 'gaming_mode'}
    assert t['gaming_mode'] is True
    assert t['power_state'] in ('AC', 'Battery', 'Unknown')
    assert t['temp_c'] != 0  # None when unavailable, never faked 0
    for k in ('cpu_pct', 'ram_pct'):
        assert t[k] is None or 0 <= t[k] <= 100


# ---------- heartbeat payload ----------

TEL = {'cpu_pct': 12.3, 'gpu_pct': 45.6, 'ram_pct': 67.8, 'temp_c': 55.0, 'ram_used_gb': 10.5, 'ram_total_gb': 32.0,
       'uptime_seconds': 3600, 'power_state': 'AC', 'battery_pct': None, 'vram_used_mb': 1024.0,
       'vram_total_mb': 8192.0, 'gaming_mode': False}


def test_heartbeat_payload_fields():
    p = daemon.heartbeat_payload('studio', False, True, TEL)
    for k in ('cpu_pct', 'gpu_pct', 'ram_pct', 'temp_c', 'uptime_seconds', 'power_state', 'battery_pct',
              'ram_used_gb', 'ram_total_gb'):
        assert p[k] == TEL[k]
    assert p['meta'] == {'ram_used_gb': 10.5, 'ram_total_gb': 32.0, 'uptime_seconds': 3600, 'power_state': 'AC',
                         'battery_pct': None, 'vram_used_mb': 1024.0, 'vram_total_mb': 8192.0, 'thermal_state': None, 'gaming_mode': False}
    assert p['machine_id'] == 'studio' and p['is_leader'] is True
    assert daemon.heartbeat_payload('studio', False, True, {**TEL, 'temp_c': None})['temp_c'] is None
    empty = daemon.heartbeat_payload('studio', True, False, None)
    assert empty['power_state'] == 'Unknown' and empty['meta']['gaming_mode'] is True and empty['temp_c'] is None


class Resp:
    def raise_for_status(self): pass
    def json(self): return {'failover': {'leader': 'studio'}}


class Client:
    def __init__(self): self.calls = []
    async def post(self, url, **kw):
        self.calls.append((url, kw)); return Resp()


async def test_heartbeat_loop_sends_cached_telemetry_without_stalling(monkeypatch):
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://a.example')
    monkeypatch.setenv('ALENA_TOKEN', 't')
    samples = []

    def fake(machine, gaming_mode=False):
        samples.append(machine)
        return dict(TEL)
    monkeypatch.setattr(telemetry, 'collect_telemetry', fake)
    monkeypatch.setattr(daemon, 'TELEMETRY_INTERVAL', 0.0)
    d = daemon.Daemon(Client())
    d._telemetry = dict(TEL)
    task = asyncio.create_task(d.heartbeat())
    await asyncio.sleep(0.3)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    body = d.client.calls[0][1]['json']
    assert body['cpu_pct'] == 12.3 and body['temp_c'] == 55.0 and body['meta']['vram_total_mb'] == 8192.0
    assert samples and d._telemetry == TEL


# ---------- market-hours gate ----------

@pytest.mark.parametrize('now,expected', [
    (et(2026, 12, 26, 12, 0), False),   # Saturday
    (et(2026, 12, 27, 12, 0), False),   # Sunday
    (et(2026, 12, 28, 9, 24), False),   # Mon 9:24
    (et(2026, 12, 28, 9, 25), True),    # Mon 9:25
    (et(2026, 12, 30, 12, 0), True),    # Wed noon
    (et(2027, 1, 1, 15, 30), True),     # Fri 3:30
    (et(2027, 1, 1, 15, 30, 59), True), # Fri 3:30:59
    (et(2027, 1, 1, 15, 31), False),    # Fri 3:31
])
def test_is_us_market_hours(now, expected):
    assert daemon.is_us_market_hours(now) is expected
    assert daemon.should_send_grok_webhook({'event_type': 'stop_loss'}, now) is expected


def test_market_hours_handles_utc_input():
    from datetime import timezone
    assert daemon.is_us_market_hours(datetime(2026, 12, 30, 17, 0, tzinfo=timezone.utc)) is True  # 12:00 ET


@pytest.mark.parametrize('now', [et(2026, 12, 26, 12, 0), et(2026, 12, 28, 3, 0), et(2026, 12, 28, 20, 0)])
def test_test_event_bypasses_gate(now):
    assert daemon.should_send_grok_webhook({'event_type': 'test'}, now) is True


@pytest.fixture
def env(monkeypatch):
    for k in ('GROK_SIGNING_SECRET', 'ALENA_RELAY_ALERTS', 'NTFY_URL', 'APNS_WEBHOOK', 'PUSHOVER_TOKEN'):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://alena.example')
    monkeypatch.setenv('ALENA_TOKEN', 't'); monkeypatch.setenv('GROK_TOKEN', 'g')
    monkeypatch.setenv('NTFY_URL', 'https://ntfy.example/topic')


async def _paths(payload, now):
    reqs = []

    def h(r):
        reqs.append(r); return httpx.Response(200, json={})
    async with httpx.AsyncClient(transport=httpx.MockTransport(h)) as c:
        d = daemon.Daemon(c); d.deadline = float('inf')
        await d.alert(payload, now=now)
    return [r.url.host + r.url.path for r in reqs]


async def test_alert_off_hours_skips_grok_but_relays_and_pushes(env):
    paths = await _paths({'event_type': 'stop_loss'}, et(2026, 12, 26, 12, 0))
    assert paths == ['alena.example/api/alerts', 'ntfy.example/topic']


async def test_alert_market_hours_sends_grok(env):
    grok = httpx.URL(daemon.GROK)
    paths = await _paths({'event_type': 'stop_loss'}, et(2026, 12, 30, 12, 0))
    assert paths == ['alena.example/api/alerts', grok.host + grok.path, 'ntfy.example/topic']


async def test_alert_test_event_sends_grok_on_weekend(env):
    grok = httpx.URL(daemon.GROK)
    assert grok.host + grok.path in await _paths({'event_type': 'test'}, et(2026, 12, 27, 3, 0))
