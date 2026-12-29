"""Near-live AI fleet: per-source cadence, usage endpoints, ownership and the box collector. No network."""
import json
import os
import signal
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path
import pytest
import ai_fleet as af
import box_ai_fleet as box

NOW = datetime(2026, 12, 28, 15, 0, tzinfo=timezone.utc)  # 10:00 ET
TS = NOW.timestamp()
CLAUDE = {'five_hour': {'utilization': 30.0, 'resets_at': '2026-12-28T17:19:59.7+00:00'},
          'seven_day': {'utilization': 7.0, 'resets_at': '2026-12-31T19:00:00+00:00'}}


def codex_usage(used=20, weekly=50):
    sec = None if weekly is None else {'used_percent': weekly, 'limit_window_seconds': 604800, 'reset_at': TS + 86400}
    return {'rate_limit': {'primary_window': {'used_percent': used, 'limit_window_seconds': 18000, 'reset_at': TS + 7200}, 'secondary_window': sec}}


@pytest.fixture(autouse=True)
def home(monkeypatch, tmp_path):
    def boom(*a, **k): raise AssertionError('network/subprocess call in test')
    monkeypatch.setattr(urllib.request, 'urlopen', boom)
    monkeypatch.setattr(subprocess, 'run', boom)
    monkeypatch.setenv('HOME', str(tmp_path)); monkeypatch.setenv('PATH', '')
    for k in ('NTFY_URL', 'DEEPSEEK_API_KEY', 'CODEX_HOME', 'CLAUDE_CONFIG_DIR'): monkeypatch.delenv(k, raising=False)
    for d in ('.codex', '.codex-biz1', '.codex-biz2'):
        (tmp_path / d).mkdir()
        (tmp_path / d / 'auth.json').write_text(json.dumps({'tokens': {'access_token': f'tok{d}', 'account_id': f'acct{d}'}}))
    (tmp_path / '.claude').mkdir()
    write_claude(tmp_path)
    return tmp_path


def write_claude(home, token='tok', expires=TS + 7 * 86400):
    (home / '.claude' / '.credentials.json').write_text(json.dumps(
        {'claudeAiOauth': {'accessToken': token, 'refreshToken': 'r', 'expiresAt': expires * 1000}}))


def rollout(home, age, *windows, limit_id='codex', name='a'):
    d = home / 'sessions' / '2026'; d.mkdir(parents=True, exist_ok=True)
    keys = dict(zip(('primary', 'secondary'), [dict(zip(('used_percent', 'window_minutes', 'resets_at'), w)) for w in windows] + [None]))
    rec = {'timestamp': (NOW - timedelta(seconds=age)).isoformat(), 'payload': {'type': 'token_count', 'rate_limits': {'limit_id': limit_id, **keys}}}
    (d / f'{name}.jsonl').write_text(json.dumps(rec) + '\n')


class Api:
    """Fake usage endpoints: codes maps a url fragment to a status."""
    def __init__(self, codes=None, retry_after=None): self.calls, self.codes, self.retry_after = [], codes or {}, retry_after
    def __call__(self, url, headers=None, timeout=8):
        self.calls.append((url, headers))
        for part, code in self.codes.items():
            if part in url: return code, {'retry_after': self.retry_after} if code == 429 else None
        if url == af.CLAUDE_USAGE_URL: return 200, CLAUDE
        if url == af.CODEX_USAGE_URL: return 200, codex_usage()
        return None, None
    def count(self, url): return sum(u == url for u, _ in self.calls)


async def step(machine, state, api, offset, post=None, remote=None, **kw):
    posts = []
    def default(path, payload): posts.append(payload); return {'ok': True, 'alerts_fired': 1}
    r = await af.poll_and_push_ai_fleet(lambda p: remote or {}, post or default, machine, state, now=TS + offset,
                                        collect=lambda m, now=None: af.collect_ai_fleet_snapshot(m, now, http_get=api, state=state), **kw)
    return {a['account_id']: a for a in posts[0]['accounts']} if posts else r


def test_claude_usage_endpoint(home):
    api = Api()
    r = af.collect_claude(now=NOW, http_get=api)
    assert (r['status'], r['source'], r['remaining_pct'], r['primary_window'], r['resets_at']) == ('ok', 'api', 70, '5h', '2026-12-28T17:20:00Z')
    assert r['windows'] == [{'name': '5h', 'remaining_pct': 70, 'resets_at': '2026-12-28T17:20:00Z'},
                            {'name': 'weekly', 'remaining_pct': 93, 'resets_at': '2026-12-31T19:00:00Z'}]
    url, headers = api.calls[0]
    assert url == af.CLAUDE_USAGE_URL and headers['Authorization'] == 'Bearer tok' and headers['anthropic-beta'] == 'oauth-2025-04-20'
    write_claude(home, token='rotated')
    af.collect_claude(now=NOW, http_get=api)
    assert api.calls[1][1]['Authorization'] == 'Bearer rotated'
    write_claude(home, expires=TS - 5)
    with pytest.raises(af.SourceUnavailable): af.collect_claude(now=NOW, http_get=api)
    assert len(api.calls) == 2  # an expired token is never sent or refreshed


def test_codex_newest_observation_wins(home):
    c = home / '.codex'
    rollout(c, 3 * 86400, (90, 300, TS + 60), (90, 10080, TS + 86400))
    api = af.fetch_codex_usage('codex_plus', NOW, Api())
    r = af.collect_codex('codex_plus', NOW, api)
    assert (r['source'], r['remaining_pct'], r['primary_window'], r['last_synced_at']) == ('api', 50, 'weekly', '2026-12-28T15:00:00Z')
    old = af.collect_codex('codex_plus', NOW)
    assert old['source'] == 'local' and old['last_synced_at'] == '2026-12-25T15:00:00Z'  # not presented as fresh
    rollout(c, 0, (33, 300, TS + 60), (10, 10080, TS + 86400), name='b')
    r = af.collect_codex('codex_plus', NOW + timedelta(seconds=9), {**api, 'as_of': TS - 60})
    assert r['source'] == 'local' and r['remaining_pct'] == 67


def test_codex_single_window_premium_and_expiry(home):
    c = home / '.codex'
    rollout(c, 60, (25, 10080, TS + 500))
    rollout(c, 1, (99, 300, TS + 500), limit_id='premium', name='b')
    r = af.collect_codex('codex_plus', NOW)
    assert [w['name'] for w in r['windows']] == ['weekly'] and r['remaining_pct'] == 75 and r['weekly_used_pct'] == 25
    rollout(c, 60, (25, 300, TS - 5))
    r = af.collect_codex('codex_plus', NOW)
    assert r['status'] == 'unknown' and r['windows'] == [{'name': '5h', 'remaining_pct': None, 'resets_at': None}] and r['resets_at'] is None
    one = af.fetch_codex_usage('codex_plus', NOW, lambda *a: (200, codex_usage(weekly=None)))
    assert len(one['limits']) == 1
    assert [af.window_name(m) for m in (300, 1440, 10080, 43200, 90)] == ['5h', '1d', 'weekly', '30d', '90m']


def test_field_mapping():
    r = af.parse_perplexity({'signed_in': True}, {'balance': {'credits': 12}, 'included': {'percent_left': 62, 'resets_at': 'soon'}})
    assert r['display_name'] == r['name'] == 'Perplexity Pro' and r['credits_remaining'] == r['credits'] == 12
    assert r['windows'] == [{'name': 'included', 'remaining_pct': 62, 'resets_at': None}]
    bucket = lambda f: {'buckets': [{'window': 'weekly', 'remaining_fraction': f, 'reset_time': '2026-12-30T04:13:48Z'}]}
    one = af.parse_agy(json.dumps({'command': {'data': {'groups': [{'name': 'Gemini', **bucket(1)}]}}}))
    two = af.parse_agy(json.dumps({'command': {'data': {'groups': [{'name': 'Gemini', **bucket(1)}, {'name': 'Other', **bucket(.4)}]}}}))
    assert one['windows'][0]['name'] == one['windows'][0]['window'] == 'weekly'
    assert [w['name'] for w in two['windows']] == ['Gemini weekly', 'Other weekly'] and two['primary_window'] == 'Other weekly'
    ds = af.parse_deepseek(200, {'is_available': True, 'balance_infos': [{'total_balance': '9'}]})
    assert ds['remaining_pct'] is None and ds['windows'] == []


async def test_studio_cadence():
    st, api = {}, Api()
    first = await step('studio', st, api, 0)
    assert set(first) == set(af.ACCOUNTS) - set(af.BOX_ACCOUNTS) and api.count(af.CODEX_USAGE_URL) == 2
    assert not (await step('studio', st, api, 60))['pushed']
    second = await step('studio', st, api, 90)
    assert set(second) == set(first) and api.count(af.CODEX_USAGE_URL) == 2
    assert second['codex_plus']['last_synced_at'] != first['codex_plus']['last_synced_at']  # polled again
    assert second['codex_plus']['as_of'] == first['codex_plus']['as_of']  # same observation
    assert second['agy']['last_synced_at'] != first['agy']['last_synced_at']
    await step('studio', st, api, 600)
    assert api.count(af.CODEX_USAGE_URL) == 4
    await step('studio', st, api, 620, remote={'pending_sync_requested': True})
    assert api.count(af.CODEX_USAGE_URL) == 6
    assert api.count(af.CLAUDE_USAGE_URL) == 0


async def test_box_posts_only_what_was_collected():
    st, api = {}, Api()
    assert set(await step('box', st, api, 0)) == set(af.BOX_ACCOUNTS)
    assert set(await step('box', st, api, 90)) == {'codex_biz2'}
    assert api.count(af.CLAUDE_USAGE_URL) == 1
    night = (datetime(2026, 12, 29, 7, 0, tzinfo=timezone.utc) - NOW).total_seconds()  # 2 AM ET
    await step('box', st, api, night)
    assert set(await step('box', st, api, night + 600)) == {'codex_biz2'}
    assert 'claude' in await step('box', st, api, night + 2700)


async def test_429_backs_off_even_when_forced():
    st, api = {}, Api({'anthropic': 429})
    assert 'claude' not in await step('box', st, api, 0)  # last good row is left alone
    assert st['notes'] == ['claude: HTTP 429']
    await step('box', st, api, 600); await step('box', st, api, 700, force=True)
    assert api.count(af.CLAUDE_USAGE_URL) == 1
    await step('box', st, api, 1200)
    assert api.count(af.CLAUDE_USAGE_URL) == 2
    await step('box', st, api, 1200 + 2399)
    assert api.count(af.CLAUDE_USAGE_URL) == 2
    api.codes = {}
    assert 'claude' in await step('box', st, api, 1200 + 2400) and 'claude' not in st['backoff']
    st, api = {}, Api({'wham': 429}, retry_after=5000)
    assert 'codex_biz2' not in await step('box', st, api, 0)  # nothing observed yet, so nothing to claim
    assert st['backoff']['codex_biz2:api']['until'] == TS + 5000


async def test_failed_post_is_resent_with_original_time():
    st, api = {}, Api()
    def fail(*a): raise OSError()
    with pytest.raises(OSError): await step('box', st, api, 0, post=fail)
    assert not (await step('box', st, api, 5))['pushed']  # no retry storm
    rows = await step('box', st, api, 90)
    assert rows['claude']['last_synced_at'] == '2026-12-28T15:00:00Z' and api.count(af.CLAUDE_USAGE_URL) == 1
    assert 'claude' not in await step('box', st, api, 180)


# ------------------------------------------------------- box collector ---

@pytest.fixture
def run_dir(monkeypatch, tmp_path):
    monkeypatch.setattr(box, 'PID_FILE', tmp_path / 'c.pid'); monkeypatch.setattr(box, 'LOG_FILE', tmp_path / 'c.log')
    monkeypatch.setattr(box, 'KEY_FILE', tmp_path / 'key'); (tmp_path / 'key').write_text('sekret\n')
    return tmp_path


def test_box_dry_run_never_posts(run_dir, monkeypatch, capsys):
    snap = af.collect_ai_fleet_snapshot
    monkeypatch.setattr(af, 'collect_ai_fleet_snapshot', lambda m, now=None, state=None: snap(m, NOW, http_get=Api(), state=state))
    monkeypatch.setattr(box, 'post', lambda *a: pytest.fail('posted'))
    assert box.main(['--dry-run']) == 0
    out = capsys.readouterr().out
    assert {a['account_id'] for a in json.loads(out)['accounts']} == set(af.BOX_ACCOUNTS)
    assert 'tok' not in out.replace('zero_token', '') and 'sekret' not in out


def test_box_errors_are_type_and_status_only():
    e = urllib.error.HTTPError('https://x/?k=sekret', 503, 'sekret', {}, None)
    assert box.safe_error(e) == 'HTTPError 503' and box.safe_error(ValueError('sekret')) == 'ValueError'


def test_box_lock_and_stale_pidfile(run_dir):
    assert box.running_pid() is None
    box.PID_FILE.write_text('1')
    assert box.running_pid() is None  # a leftover pidfile never points stop at an unrelated process
    lock = box.acquire_lock()
    assert box.running_pid() == os.getpid() and box.acquire_lock(tries=1) is None
    lock.close()
    assert box.running_pid() is None


def test_box_start_status_stop(run_dir, monkeypatch, capsys):
    """Real detached process, with a stub in place of the network."""
    root = Path(box.__file__).parent
    stub = run_dir / 'stub.py'
    stub.write_text(f"""import sys
from pathlib import Path
sys.path.insert(0, {str(root)!r})
import box_ai_fleet as b
b.PID_FILE = Path({str(box.PID_FILE)!r})
def tick(state): raise ValueError('sekret')
b.tick = tick; b.TICK_SECONDS = 0.05
sys.exit(b.main())
""")
    monkeypatch.setattr(box, '__file__', str(stub))
    try:
        assert box.main(['start']) == 0 and box.main(['status']) == 0
        pid = box.running_pid()
        assert box.main(['start']) == 0 and box.running_pid() == pid
        assert 'already running' in capsys.readouterr().out
        assert box.main(['stop']) == 0 and box.main(['status']) == 3
    finally:
        if box.running_pid(): os.kill(box.running_pid(), signal.SIGKILL)
    log = box.LOG_FILE.read_text()
    assert 'post failed: ValueError' in log and 'stopped' in log and 'sekret' not in log
