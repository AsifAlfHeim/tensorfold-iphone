"""HID thermal parsing, SPY/QQQ seeding, VIX shadow exclusion, and /api/focus payloads."""
import asyncio
import json
from datetime import datetime, timezone

import httpx
import pytest

import daemon
import telemetry
from core import Indicators, Shadow, Tick, shadow_allowed


# ---------- Apple Silicon HID thermal ----------

def test_select_die_temp_excludes_tcal_and_bogus():
    readings = [('PMU tdie1', 48.0), ('PMU tdie2', 52.0), ('PMU tcal', 51.2), ('PMU tdev1', -9200.0),
                ('SOC MTR Temp Sensor0', 50.0), ('NAND CH0 temp', 35.0), ('pACC MTR Temp Sensor2', 200.0)]
    assert telemetry.select_die_temp(readings) == 50.0


def test_select_die_temp_matches_eacc_pacc():
    assert telemetry.select_die_temp([('eACC MTR Temp Sensor0', 40.04), ('pACC MTR Temp Sensor3', 60.0)]) == 50.0


def test_select_die_temp_falls_back_to_other_sane_sensors():
    assert telemetry.select_die_temp([('NAND CH0 temp', 30.0), ('gas gauge battery', 34.0), ('PMU tcal', 99.0),
                                      ('PMU tdev2', -9200.0)]) == 32.0


def test_select_die_temp_none_when_unreadable():
    assert telemetry.select_die_temp([]) is None
    assert telemetry.select_die_temp(None) is None
    assert telemetry.select_die_temp([('PMU tcal', 50.0), ('PMU tdev1', -9200.0), ('x', float('nan')), ('y', 'n/a')]) is None
    assert telemetry.select_die_temp([('PMU tdie1', 9.9), ('PMU tdie2', 125.1)]) is None


def test_mac_die_temp_returns_none_on_reader_failure():
    def boom(): raise OSError('no IOKit')
    assert telemetry.mac_die_temp(boom) is None
    assert telemetry.mac_die_temp(lambda: []) is None
    assert telemetry.mac_die_temp(lambda: [('PMU tdie0', 44.44)]) == 44.4


def test_hid_reader_is_safe_off_macos():
    assert isinstance(telemetry._hid_temperature_readings(), list)


def test_parse_thermal_state():
    assert telemetry.parse_thermal_state(0) == 'nominal'
    assert telemetry.parse_thermal_state(3) == 'critical'
    assert telemetry.parse_thermal_state(7) is None
    assert telemetry.parse_thermal_state(None) is None
    assert telemetry.parse_thermal_state('CPU_Speed_Limit \t= 100') == 'nominal'
    assert telemetry.parse_thermal_state('CPU_Speed_Limit = 40') == 'critical'
    assert telemetry.parse_thermal_state('Note: No thermal warning level has been recorded') is None


def test_heartbeat_payload_null_temp_and_thermal_state():
    tel = {**telemetry.empty_telemetry(), 'thermal_state': 'fair'}
    p = daemon.heartbeat_payload('studio', False, True, tel)
    assert p['temp_c'] is None and p['thermal_state'] == 'fair' and p['meta']['thermal_state'] == 'fair'
    assert daemon.heartbeat_payload('studio', False, True, {**tel, 'thermal_state': 'hot'})['thermal_state'] is None
    assert daemon.heartbeat_payload('studio', False, True, {**tel, 'temp_c': 47.3})['temp_c'] == 47.3


# ---------- SPY / QQQ seeding ----------

def test_symbols_always_seed_spy_qqq_first(monkeypatch):
    assert daemon.order_symbols(['vix']) == ['SPY', 'QQQ', 'VIX']
    assert daemon.order_symbols(['NVDA', 'qqq', 'AAPL']) == ['SPY', 'QQQ', 'AAPL', 'NVDA']
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://a.example')
    monkeypatch.setenv('SYMBOLS', 'VIX')
    assert daemon.Daemon(None).watched_symbols()[:2] == ['SPY', 'QQQ']


YAHOO = {'chart': {'result': [{'meta': {'regularMarketPrice': 600.0, 'chartPreviousClose': 590.0},
                               'indicators': {'quote': [{'close': [590.0, 594.0, 600.0], 'high': [592, 597.5, 601],
                                                         'low': [585, 589.25, 595]}]}}]}}


def test_parse_yahoo_last_close():
    q = daemon.parse_yahoo_chart(YAHOO, 'SPY')
    assert q['price'] == 600.0 and q['prev_close'] == 594.0 and q['change_pct'] == 1.01
    assert q['prior_high'] == 597.5 and q['prior_low'] == 589.25
    assert daemon.parse_yahoo_chart({'chart': {'result': []}}, 'SPY') is None
    assert daemon.parse_yahoo_chart({}, 'SPY') is None


def test_parse_finnhub_quote():
    q = daemon.parse_finnhub_quote({'c': 500.5, 'pc': 495.0, 'dp': 1.111, 'h': 501, 'l': 494}, 'QQQ')
    assert q['price'] == 500.5 and q['change_pct'] == 1.11
    assert daemon.parse_finnhub_quote({'c': 0}, 'QQQ') is None


@pytest.mark.asyncio
async def test_seed_quotes_publishes_spy_qqq_when_closed(monkeypatch):
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://a.example')
    monkeypatch.setenv('ALENA_TOKEN', 't'); monkeypatch.delenv('FINNHUB_API_KEY', raising=False)
    monkeypatch.setattr(daemon, 'gaming', lambda m: False)
    sent = []

    def handler(r):
        if 'yahoo' in r.url.host:
            return httpx.Response(200, json=YAHOO)
        sent.append(json.loads(r.content))
        return httpx.Response(200, json={'ok': True})
    async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as c:
        d = daemon.Daemon(c); d.deadline = float('inf')
        await d.seed_quotes_once()
    assert [b['symbol'] for b in sent] == ['SPY', 'QQQ', 'VIX']  # every watched symbol gets a last-close seed
    assert all(b['price'] == 600.0 and b['vwap'] is None and b['regime'] == 'closed' for b in sent)


# ---------- VIX exclusion from shadow ----------

def test_shadow_runs_on_spy_qqq_only():
    assert shadow_allowed('spy') and shadow_allowed('QQQ') and not shadow_allowed('VIX')
    sh, ind = Shadow(), Indicators()
    t = datetime(2026, 12, 22, 15, 0, tzinfo=timezone.utc)
    snap = ind.update(Tick('VIX', 17.0, 10, t))
    assert sh.update(snap) == []
    spy = Indicators().update(Tick('SPY', 600.0, 10, t))
    assert {r['strategy'] for r in sh.update(spy)} == {'orb', 'vwap', 'ema'}
    with pytest.raises(ValueError):
        daemon.shadow_strategy_payload('orb', 'VIX')
    with pytest.raises(ValueError):
        daemon.shadow_trade_payload('ema', 'VIX', 17.0)


@pytest.mark.asyncio
async def test_publish_shadow_skips_vix(monkeypatch):
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://a.example')
    monkeypatch.setenv('ALENA_TOKEN', 't'); monkeypatch.setattr(daemon, 'gaming', lambda m: False)
    sent = []
    async with httpx.AsyncClient(transport=httpx.MockTransport(lambda r: sent.append(json.loads(r.content)) or httpx.Response(200, json={}))) as c:
        d = daemon.Daemon(c); d.deadline = float('inf')
        await d.publish_shadow([{'symbol': 'VIX', 'strategy': 'orb', 'entry': 17.0}], 17.0)
        assert sent == []
        await d.publish_shadow([{'symbol': 'QQQ', 'strategy': 'orb', 'entry': 500.0}], 500.0)
    assert 'vix' not in json.dumps(sent).lower() and sent[0]['strategy']['id'] == 'orb:qqq'


# ---------- /api/focus payload ----------

NOW = datetime(2026, 12, 22, 16, 0, tzinfo=timezone.utc)


def test_focus_payload_always_spy_qqq_and_catalysts():
    quotes = {'SPY': daemon.parse_yahoo_chart(YAHOO, 'SPY'), 'NVDA': {'price': 140.0, 'prev_close': 135.0}}
    snaps = {'QQQ': {'symbol': 'QQQ', 'price': 510.0, 'vwap': 505.0, 'orb_high': 508.0, 'orb_low': 502.0,
                     'orb_ready': True, 'orb_breakout': 'high', 'ema_trend': 'bullish', 'vwap_state': 'above',
                     'regime': 'trend_up', 'rvol': 1.4}}
    cats = {'NVDA': {'headline': 'NVDA beats', 'direction': 'up', 'confidence': 0.72, 'impact': 'AI demand'},
            'VIX': {'headline': 'vol spike', 'direction': 'up', 'confidence': 0.5}}
    p = daemon.focus_payload(quotes, snaps, cats, NOW)
    assert p['replace_source'] == 'watcher' and p['clear_stale'] is True
    assert [i['symbol'] for i in p['items']] == ['SPY', 'QQQ', 'NVDA']
    spy, qqq, nvda = p['items']
    assert spy['price'] == 600.0 and spy['change_pct'] == 1.01 and spy['levels']['support'] == 589.25
    assert spy['levels']['vwap'] is None and spy['confidence'] is None and spy['day_type_fit'] == 'Mixed'
    assert qqq['predicted_direction'] == 'bullish' and qqq['day_type_fit'] == 'Trend/Catalyst'
    assert qqq['playbook_strategy'] == 'ORB' and qqq['levels'] == {'vwap': 505.0, 'orb_high': 508.0, 'orb_low': 502.0,
                                                                  'support': None, 'resistance': None}
    assert qqq['change_pct'] is None  # no prior close known: never faked
    assert nvda['catalyst'] == 'NVDA beats' and nvda['confidence'] == 72.0 and nvda['predicted_direction'] == 'bullish'
    assert nvda['change_pct'] == 3.7
    for i in p['items']:
        assert i['source'] == 'watcher' and i['predicted_direction'] in daemon.FOCUS_DIRECTIONS
        assert i['day_type_fit'] in daemon.FOCUS_DAY_TYPES and i['updated_at'] == '2026-12-22T16:00:00Z'


def test_focus_item_calm_range_and_volatile():
    calm = daemon.focus_item('SPY', snapshot={'price': 600.0, 'regime': 'calm_range', 'vwap': 600.1})
    assert calm['day_type_fit'] == 'Calm/Range' and calm['playbook_strategy'] == 'VWAP Reclaim'
    vol = daemon.focus_item('QQQ', snapshot={'price': 500.0, 'regime': 'catalyst_vol'})
    assert vol['predicted_direction'] == 'volatile'
    empty = daemon.focus_item('SPY')
    assert empty['price'] is None and empty['change_pct'] is None and empty['predicted_direction'] == 'neutral'


def test_remember_catalyst_ignores_vix(monkeypatch):
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://a.example')
    d = daemon.Daemon(None)
    d.remember_catalyst({'symbol': 'VIX', 'headline': 'x'}, {'direction': 'up', 'confidence': .5})
    d.remember_catalyst({'symbol': 'amd', 'headline': 'AMD deal'}, {'direction': 'down', 'confidence': .6})
    assert list(d.catalysts) == ['AMD']
