"""Rich daily-bar indicators, dynamic watchlist fetch, and shadow SPY/QQQ-only guarantees."""
import json
import math

import httpx
import pytest

import daemon
from core import Shadow, key_levels, macd, rich_indicators, rsi_wilder, shadow_allowed, trend_strength
from feeds import CORE_WATCHLIST, fetch_watchlist, parse_watchlist


def bars_from(closes, spread=1.0, vol=1000):
    return [{'open': c, 'high': c + spread, 'low': c - spread, 'close': c, 'volume': vol + i} for i, c in enumerate(closes)]


WAVE = [100 + 5 * math.sin(i / 3) + i * 0.2 for i in range(80)]


# ---------- pure indicator math ----------

def test_rsi_wilder_known_values():
    assert rsi_wilder(list(range(1, 20))) == 100.0           # only gains
    assert rsi_wilder(list(range(20, 1, -1))) == 0.0         # only losses
    assert rsi_wilder([1.0] * 20) == 50.0                    # flat
    assert rsi_wilder([1.0] * 14) is None                    # needs period + 1
    # Classic Wilder textbook series (Wilder 1978 / StockCharts): first RSI ~= 70.53
    closes = [44.34, 44.09, 44.15, 43.61, 44.33, 44.83, 45.10, 45.42, 45.84, 46.08, 45.89, 46.03, 45.61, 46.28, 46.28]
    assert rsi_wilder(closes) == pytest.approx(70.5, abs=0.1)  # 70.53 with rounded averages


def test_macd_line_signal_histogram():
    assert macd(list(range(30))) is None                     # < 26 + 9 - 1
    m = macd([float(i) for i in range(1, 61)])
    assert set(m) == {'line', 'signal', 'histogram'}
    assert m['line'] == pytest.approx(7.0, abs=0.01)         # linear ramp: EMA12-EMA26 -> (26-12)/2
    assert m['histogram'] == pytest.approx(m['line'] - m['signal'], abs=1e-3)
    down = macd([float(100 - i) for i in range(60)])
    assert down['line'] < 0


def test_trend_strength_bounds():
    up = [100 + i for i in range(40)]
    strong = trend_strength([c + 1 for c in up], [c - 1 for c in up], up)
    chop = [100 + (1 if i % 2 else -1) for i in range(40)]
    weak = trend_strength([c + 1 for c in chop], [c - 1 for c in chop], chop)
    assert 0 <= weak < strong <= 100 and strong > 50
    assert trend_strength([1] * 10, [1] * 10, [1] * 10) is None


def test_key_levels_support_below_resistance_above():
    b = bars_from(WAVE)
    lv = key_levels([x['high'] for x in b], [x['low'] for x in b], 110.0)
    assert lv['support'] and lv['resistance']
    assert all(s < 110 for s in lv['support']) and all(r > 110 for r in lv['resistance'])
    assert lv['support'] == sorted(lv['support'], reverse=True) and lv['resistance'] == sorted(lv['resistance'])
    assert key_levels([1, 2], [1, 2], 1.5) is None


def test_rich_indicators_from_real_bars_and_live_price():
    b = bars_from(WAVE)
    r = rich_indicators(b)
    prev, last = WAVE[-2], WAVE[-1]
    assert r['day_change'] == pytest.approx(last - prev, abs=1e-4)
    assert r['day_change_pct'] == pytest.approx((last - prev) / prev * 100, abs=1e-3)
    assert r['day_high'] == pytest.approx(last + 1) and r['day_low'] == pytest.approx(last - 1)
    assert r['volume'] == 1079 and isinstance(r['volume'], int)
    assert 0 <= r['rsi_14'] <= 100 and 0 <= r['trend_strength'] <= 100
    assert set(r['macd']) == {'line', 'signal', 'histogram'} and set(r['key_levels']) == {'support', 'resistance'}
    live = rich_indicators(b, price=last + 5)                 # live tick above the session high
    assert live['day_change'] == pytest.approx(last + 5 - prev, abs=1e-4) and live['day_high'] == pytest.approx(last + 5)
    json.dumps(r)                                            # serializable for /api/market


def test_rich_indicators_never_fakes_with_short_history():
    r = rich_indicators(bars_from([100.0, 101.0]))
    assert r['day_change'] == 1.0 and r['rsi_14'] is None and r['macd'] is None and r['trend_strength'] is None and r['key_levels'] is None
    assert rich_indicators([]) == {}


def test_quote_snapshot_merges_rich_without_nulls():
    q = {'symbol': 'NVDA', 'price': 150.0}
    s = daemon.quote_snapshot(q, {'rsi_14': 55.0, 'macd': None, 'volume': 10})
    assert s['rsi_14'] == 55.0 and s['volume'] == 10 and 'macd' not in s and s['regime'] == 'closed'
    assert daemon.quote_snapshot(q) == {'symbol': 'NVDA', 'price': 150.0, 'vwap': None, 'orb_high': None, 'orb_low': None,
                                        'ema9': None, 'ema20': None, 'rvol': None, 'atr': None, 'regime': 'closed'}


def test_parse_yahoo_bars_skips_incomplete_rows():
    data = {'chart': {'result': [{'timestamp': [1, 2, 3], 'indicators': {'quote': [{
        'open': [1, 2, 3], 'high': [2, None, 4], 'low': [0.5, 1, 2], 'close': [1.5, 2, 3.5], 'volume': [10, 20, 30]}]}}]}}
    bars = daemon.parse_yahoo_bars(data)
    assert [b['close'] for b in bars] == [1.5, 3.5] and bars[1]['volume'] == 30
    assert daemon.parse_yahoo_bars({}) == []


# ---------- watchlist ----------

def test_parse_watchlist_core_first_and_dedup():
    assert parse_watchlist({'symbols': ['nvda', 'SPY', 'aapl', 'NVDA']}) == ['SPY', 'QQQ', 'VIX', 'NVDA', 'AAPL']
    assert parse_watchlist({'symbols': [{'symbol': 'tsla'}]}) == ['SPY', 'QQQ', 'VIX', 'TSLA']
    with pytest.raises(ValueError):
        parse_watchlist({'nope': 1})


async def test_fetch_watchlist_ok_and_fallback():
    seen = []
    def ok(r):
        seen.append(r)
        return httpx.Response(200, json={'symbols': ['SPY', 'QQQ', 'VIX', 'NVDA'], 'core_symbols': ['SPY', 'QQQ', 'VIX']})
    async with httpx.AsyncClient(transport=httpx.MockTransport(ok)) as c:
        assert await fetch_watchlist(c, 'https://a.example/', 'tok') == ['SPY', 'QQQ', 'VIX', 'NVDA']
    assert seen[0].url.path == '/api/watchlist' and seen[0].headers['Authorization'] == 'Bearer tok'
    async with httpx.AsyncClient(transport=httpx.MockTransport(lambda r: httpx.Response(503))) as c:
        assert await fetch_watchlist(c, 'https://a.example', 'tok') == list(CORE_WATCHLIST)
    def boom(r): raise httpx.ConnectError('down')
    async with httpx.AsyncClient(transport=httpx.MockTransport(boom)) as c:
        assert await fetch_watchlist(c, 'https://a.example', 'tok') == ['SPY', 'QQQ', 'VIX']


@pytest.fixture
def env(monkeypatch):
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://a.example')
    monkeypatch.setenv('ALENA_TOKEN', 't'); monkeypatch.delenv('FINNHUB_API_KEY', raising=False)
    monkeypatch.delenv('SYMBOLS', raising=False)
    monkeypatch.setattr(daemon, 'gaming', lambda m: False)


async def test_daemon_polls_custom_watchlist_and_keeps_last_good(env):
    state = {'up': True}
    def h(r):
        if not state['up']: return httpx.Response(500)
        return httpx.Response(200, json={'symbols': ['SPY', 'QQQ', 'VIX', 'NVDA', 'AMD']})
    async with httpx.AsyncClient(transport=httpx.MockTransport(h)) as c:
        d = daemon.Daemon(c)
        await d.refresh_watchlist()
        assert d.watched_symbols() == ['SPY', 'QQQ', 'AMD', 'NVDA', 'VIX']
        assert 'NVDA' in d.stream_symbols()
        state['up'] = False
        await d.refresh_watchlist()
        assert 'NVDA' in d.watched_symbols()                   # last good list survives an outage


async def test_daemon_fallback_core_when_unreachable_on_startup(env):
    async with httpx.AsyncClient(transport=httpx.MockTransport(lambda r: httpx.Response(502))) as c:
        d = daemon.Daemon(c)
        assert await d.refresh_watchlist() == ['SPY', 'QQQ', 'VIX']


async def test_seed_publishes_rich_indicators_for_custom_ticker(env):
    closes = WAVE
    chart = {'chart': {'result': [{'meta': {'regularMarketPrice': closes[-1]}, 'timestamp': list(range(len(closes))),
             'indicators': {'quote': [{'open': closes, 'high': [c + 1 for c in closes], 'low': [c - 1 for c in closes],
                                       'close': closes, 'volume': [5000] * len(closes)}]}}]}}
    sent = []
    def h(r):
        if 'yahoo' in r.url.host: return httpx.Response(200, json=chart)
        if r.url.path == '/api/watchlist': return httpx.Response(200, json={'symbols': ['SPY', 'QQQ', 'VIX', 'NVDA']})
        sent.append(json.loads(r.content)); return httpx.Response(200, json={'ok': True})
    async with httpx.AsyncClient(transport=httpx.MockTransport(h)) as c:
        d = daemon.Daemon(c); d.deadline = float('inf')
        await d.refresh_watchlist()
        await d.seed_quotes_once()
    nv = next(s for s in sent if s['symbol'] == 'NVDA')
    assert nv['volume'] == 5000 and nv['day_change'] == pytest.approx(closes[-1] - closes[-2], abs=1e-4)
    assert 0 <= nv['rsi_14'] <= 100 and set(nv['macd']) == {'line', 'signal', 'histogram'}
    assert 0 <= nv['trend_strength'] <= 100 and 'support' in nv['key_levels']
    assert {s['symbol'] for s in sent} == {'SPY', 'QQQ', 'VIX', 'NVDA'}


def test_shadow_never_trades_custom_or_vix():
    assert not shadow_allowed('NVDA') and not shadow_allowed('VIX') and shadow_allowed('SPY') and shadow_allowed('QQQ')
    assert Shadow().update({'symbol': 'NVDA', 'price': 1, 'vwap': 1, 'ema9': 1, 'ema20': 1, 'orb_ready': True, 'orb_high': 0}) == []


def test_no_sudo_or_caffeinate_added():
    import pathlib
    for f in ('core.py', 'feeds.py', 'daemon.py'):
        src = pathlib.Path(__file__).resolve().parent.parent.joinpath(f).read_text()
        assert 'sudo' not in src and 'caffeinate' not in src
