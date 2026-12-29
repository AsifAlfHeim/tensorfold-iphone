"""Round 8: zero-waste AI fleet collector. No network, no real CLIs."""
import json
import os
import subprocess
import urllib.request
from datetime import datetime, timezone
import pytest
import ai_fleet as af

NOW = datetime(2026, 12, 28, 15, 0, tzinfo=timezone.utc)  # 10:00 ET
TS = NOW.timestamp()


@pytest.fixture(autouse=True)
def no_network(monkeypatch, tmp_path):
    def boom(*a, **k): raise AssertionError('network/subprocess call in test')
    monkeypatch.setattr(urllib.request, 'urlopen', boom)
    monkeypatch.setattr(subprocess, 'run', boom)
    monkeypatch.setattr(subprocess, 'Popen', boom)
    monkeypatch.setenv('HOME', str(tmp_path))
    for k in ('NTFY_URL', 'DEEPSEEK_API_KEY', 'CODEX_HOME', 'CLAUDE_CONFIG_DIR'):
        monkeypatch.delenv(k, raising=False)


def test_cadence():
    assert af.ai_fleet_poll_interval_seconds(NOW) == 600
    assert af.ai_fleet_poll_interval_seconds(datetime(2026, 12, 28, 7, 0, tzinfo=timezone.utc)) == 2700  # 2 AM ET
    assert af.ai_fleet_poll_interval_seconds(datetime(2026, 12, 29, 4, 30, tzinfo=timezone.utc)) == 2700  # 11:30 PM ET


def test_perplexity_ok_low_reauth():
    s = {'signed_in': True, 'email': 'asif@example.com', 'plan': {'tier': 'pro'}}
    u = {'balance': {'credits': 120}, 'included': {'percent_left': 62, 'resets_at': '2027-01-01T00:00:00Z'}}
    r = af.parse_perplexity(s, u)
    assert (r['status'], r['email'], r['credits'], r['remaining_pct'], r['plan_tier']) == ('ok', 'a...@example.com', 120, 62, 'pro')
    assert r['resets_at'] == '2027-01-01T00:00:00Z' and r['is_primary']
    assert af.parse_perplexity(s, {'balance': {'credits': 0}, 'included': {'percent_left': 5}})['status'] == 'low'
    assert af.parse_perplexity({'signed_in': False}, {})['status'] == 'needs_reauth'


def test_perplexity_collect_uses_allowlisted_commands(monkeypatch):
    monkeypatch.setattr(af, 'find_binary', lambda n: '/bin/perplexity')
    calls = []
    def runner(b, args):
        calls.append(tuple(args))
        return 0, json.dumps({'signed_in': True, 'balance': {'credits': 5}, 'included': {'percent_left': 50}}), ''
    assert af.collect_perplexity(runner)['status'] == 'ok'
    assert calls == [('account', 'status', '--json'), ('computer', 'usage', '--json')]
    assert set(calls) <= af.ZERO_TOKEN_COMMANDS
    with pytest.raises(ValueError): af.run_zero_token('/bin/claude', ['-p', 'hello'])


def test_deepseek():
    ok = af.parse_deepseek(200, {'is_available': True, 'balance_infos': [{'currency': 'USD', 'total_balance': '123.20'}]})
    assert ok['status'] == 'ok' and ok['balance_usd'] == 123.2
    assert af.parse_deepseek(200, {'is_available': True, 'balance_infos': [{'total_balance': '3.50'}]})['status'] == 'low'
    assert af.parse_deepseek(401, None)['status'] == 'needs_reauth'
    assert af.parse_deepseek(403, None)['status'] == 'needs_reauth'


def test_deepseek_collect_is_get_balance_only(monkeypatch):
    monkeypatch.setenv('DEEPSEEK_API_KEY', 'sk-x')
    seen = []
    def get(url, headers, timeout=8):
        seen.append((url, headers)); return 200, {'is_available': True, 'balance_infos': [{'total_balance': '10'}]}
    assert af.collect_deepseek(get)['status'] == 'ok'
    assert seen[0][0] == 'https://api.deepseek.com/user/balance' and seen[0][1]['Authorization'] == 'Bearer sk-x'


AGY_TEXT = 'Weekly Limit Remaining\t74%\t2026-12-30T04:13:48Z\nFive Hour Limit Remaining\t100%\t2026-12-28T11:41:16Z\n'


def test_agy_text_and_structured():
    r = af.parse_agy(json.dumps({'response': AGY_TEXT}))
    assert r['status'] == 'ok' and r['remaining_pct'] == 74 and r['resets_at'] == '2026-12-30T04:13:48Z'  # weekly is tightest
    assert len(r['windows']) == 2
    assert af.parse_agy(AGY_TEXT)['remaining_pct'] == 74
    data = {'command': {'data': {'groups': [{'buckets': [
        {'window': 'weekly', 'remaining_fraction': 0.10, 'reset_time': '2026-12-30T04:13:48Z'},
        {'window': '5h', 'remaining_fraction': 1.0, 'reset_time': '2026-12-28T11:41:16Z'}]}]}}}
    low = af.parse_agy(json.dumps(data))
    assert low['status'] == 'low' and low['remaining_pct'] == 10
    assert af.parse_agy('Error: not logged in. Please log in')['status'] == 'needs_reauth'


def _rollout(home, used5, usedw, reset_offset=3600):
    d = home / 'sessions' / '2026' / '12' / '28'; d.mkdir(parents=True)
    rec = {'timestamp': '2026-12-28T14:59:00Z', 'type': 'event_msg', 'payload': {'type': 'token_count', 'rate_limits': {
        'primary': {'used_percent': used5, 'window_minutes': 300, 'resets_at': TS + reset_offset},
        'secondary': {'used_percent': usedw, 'window_minutes': 10080, 'resets_at': TS + 86400}}}}
    (d / 'rollout-1.jsonl').write_text('{"partial\n' + json.dumps({'type': 'session_meta'}) + '\n' + json.dumps(rec) + '\n')


def test_codex_rollout(tmp_path):
    home = tmp_path / '.codex'; _rollout(home, 30, 60); (home / 'auth.json').write_text('{}')
    r = af.collect_codex('codex_plus', NOW)
    assert r['status'] == 'ok' and r['remaining_pct'] == 40 and r['five_hour_used_pct'] == 30 and r['is_primary']
    b1 = tmp_path / '.codex-biz1'; _rollout(b1, 95, 20); (b1 / 'auth.json').write_text('{}')
    assert af.collect_codex('codex_biz1', NOW)['status'] == 'low'
    b2 = tmp_path / '.codex-biz2'; _rollout(b2, 90, 20, reset_offset=-60)  # expired 5h window: usage unknown, never guessed
    r2 = af.collect_codex('codex_biz2', NOW)
    assert r2['five_hour_used_pct'] is None and r2['remaining_pct'] == 80 and r2['status'] == 'needs_reauth' and r2['monthly_cost_usd'] == 30


def test_claude_local(tmp_path):
    root = tmp_path / '.claude'; root.mkdir()
    assert af.collect_claude(root, NOW)['status'] == 'unknown'
    (root / '.credentials.json').write_text(json.dumps({'claudeAiOauth': {'accessToken': 'x', 'expiresAt': (TS - 10) * 1000}}))
    assert af.collect_claude(root, NOW)['status'] == 'needs_reauth'
    (root / '.credentials.json').write_text(json.dumps({'claudeAiOauth': {'accessToken': 'x', 'refreshToken': 'r', 'expiresAt': (TS + 999) * 1000}}))
    assert af.collect_claude(root, NOW)['status'] == 'ok'
    (root / 'usage.log').write_text(f'2026-12-28 14:00 | 20 | {int(TS)+3600} | 90 | {int(TS)+86400} | event\n')
    r = af.collect_claude(root, NOW)
    assert r['status'] == 'low' and r['remaining_pct'] == 10 and r['auth'] is True


def test_xultra_and_local_models(tmp_path):
    assert af.collect_xultra([str(tmp_path / 'none.json')])['status'] == 'unknown'
    p = tmp_path / 'x.json'; p.write_text(json.dumps({'pctUsed': 40, 'asOf': '2026-12-28T10:00:00Z'}))
    x = af.collect_xultra([str(p)], NOW)
    assert (x['status'], x['source'], x['remaining_pct'], x['windows']) == ('unknown', 'manual', None, [])
    assert 'not live' in x['detail'] and '2026-12-28T10:00:00Z' in x['detail'] and x['last_synced_at'] == '2026-12-28T10:00:00Z'
    p.write_text('{"pctUsed": 40}'); os.utime(p, (TS - 60, TS - 60))
    assert af.collect_xultra([str(p)], NOW)['last_synced_at'] == '2026-12-28T14:59:00Z'  # mtime fallback
    off = af.collect_local_models(lambda *a: (_ for _ in ()).throw(OSError()))
    assert off['detail'] == 'Unloaded (RAM free)' and off['remaining_pct'] == 100
    on = af.collect_local_models(lambda *a: (200, {'models': [{'name': 'llama3:8b'}]}))
    assert on['models'] == ['llama3:8b']


def test_snapshot_covers_all_accounts():
    snap = af.collect_ai_fleet_snapshot('studio', NOW, runner=lambda *a: (1, '', ''), http_get=lambda *a: (None, None))
    assert [a['account_id'] for a in snap['accounts']] == [a for a in af.ACCOUNTS if a not in af.BOX_ACCOUNTS] and snap['zero_token'] is True
    assert snap['poll_interval_seconds'] == 600
    assert {a['collector_machine'] for a in snap['accounts']} == {'studio'}
    assert set(af.owned_accounts('box')) == set(af.BOX_ACCOUNTS)


def test_reauth_handler():
    r = af.handle_reauth_request({'id': 'r1', 'account_id': 'codex_biz1'}, NOW, device_code=lambda c, e: ('https://auth.openai.com/codex/device', 'ABCD-12345'))
    assert r['status'] == 'ready' and r['user_code'] == 'ABCD-12345' and r['expires_at']
    r = af.handle_reauth_request({'id': 'r2', 'account_id': 'agy'}, NOW, device_code=lambda c, e: (None, None))
    assert r['status'] == 'ready' and r['verification_url'].startswith('https://') and r['user_code'] is None
    r = af.handle_reauth_request({'id': 'r3', 'account_id': 'deepseek'}, NOW)
    assert r['status'] == 'unsupported_manual' and 'deepseek' in r['verification_url']


class Fake:
    def __init__(self, remote=None, resp=None):
        self.remote, self.resp, self.gets, self.posts, self.ntfy = remote or {}, resp or {}, [], [], []
    async def get(self, path): self.gets.append(path); return self.remote
    def post(self, path, payload): self.posts.append((path, payload)); return self.resp
    async def notify(self, url, msg): self.ntfy.append(msg)


def collect(m, now=None): return {'machine_id': m, 'accounts': []}


async def test_cadence_and_immediate_wake():
    f, st = Fake(), {}
    kw = dict(collect=collect, notify=f.notify)
    assert (await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS, **kw))['pushed']
    r = await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS + 20, **kw)
    assert r['checked'] and not r['pushed']
    r = await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS + 25, **kw)
    assert not r['checked']  # 15s fast check throttle
    f.remote = {'pending_sync_requested': True}
    assert (await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS + 40, **kw))['pushed']
    f.remote = {}
    assert (await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS + 41, force=True, **kw))['pushed']
    assert (await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS + 41 + 600, **kw))['pushed']


async def test_reauth_updates_pushed_once():
    f, st = Fake({'pending_reauth_requests': [{'id': 'q1', 'account_id': 'xultra'}]}), {'last_push': TS}
    r = await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS + 1, collect=collect)
    assert r['pushed'] and f.posts[-1][1]['reauth_updates'][0]['status'] == 'unsupported_manual'
    r = await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS + 20, collect=collect)
    assert not r['pushed']


async def test_ntfy_dedup(monkeypatch):
    monkeypatch.setenv('NTFY_URL', 'https://ntfy.example/t')
    f, st = Fake(resp={'alerts_fired': [{'account_id': 'deepseek', 'message': 'DeepSeek low'}]}), {}
    await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS, collect=collect, notify=f.notify)
    await af.poll_and_push_ai_fleet(f.get, f.post, 'studio', st, now=TS, force=True, collect=collect, notify=f.notify)
    assert f.ntfy == ['DeepSeek low']


def test_no_inference_prompts_constructed():
    src = open(af.__file__).read()
    for bad in ('/chat/completions', '/v1/messages', '/responses', '"messages"', "'messages'", 'prompt=', ' -p ', 'exec '):
        assert bad not in src
    assert all('usage' in c or 'status' in c for c in af.ZERO_TOKEN_COMMANDS)


async def test_daemon_wiring(monkeypatch):
    import httpx, daemon
    monkeypatch.setenv('MACHINE_ID', 'studio'); monkeypatch.setenv('ALENA_URL', 'https://alena.example'); monkeypatch.setenv('ALENA_TOKEN', 't')
    reqs = []
    def h(r):
        reqs.append(r)
        return httpx.Response(200, json={'pending_sync_requested': True} if r.method == 'GET' else {'ok': True})
    monkeypatch.setattr(af, 'collect_ai_fleet_snapshot', lambda m, now=None, state=None: {'machine_id': m, 'accounts': []})
    async with httpx.AsyncClient(transport=httpx.MockTransport(h)) as c:
        d = daemon.Daemon(c)
        assert d.ai_fleet_enabled()
        r = await d.ai_fleet_once()
    assert r['pushed'] and [x.url.path for x in reqs] == ['/api/ai-fleet', '/api/ai-fleet']
