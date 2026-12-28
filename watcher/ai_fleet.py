"""Round 8: zero-waste AI fleet background collector.

INVARIANT: this module never sends an inference prompt to any provider. It only
reads free billing/balance/usage metadata endpoints, local CLI auth/quota
files, zero-token CLI status commands, and rate_limits headers piggybacked
into local session logs by real runs.
"""
import glob as globmod
import inspect
import json
import os
import re
import shutil
import subprocess
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

ET = ZoneInfo('America/New_York')
ACTIVE_INTERVAL = 600      # 10 min, 07:00-23:00 ET
OVERNIGHT_INTERVAL = 2700  # 45 min, 23:00-07:00 ET
CHECK_INTERVAL = 15        # fast GET for pending sync / reauth requests
CMD_TIMEOUT = 8
REAUTH_TIMEOUT = 5
DEEPSEEK_BALANCE_URL = 'https://api.deepseek.com/user/balance'
OLLAMA_TAGS_URL = 'http://127.0.0.1:11434/api/tags'
LOW_PCT = 15.0
DEEPSEEK_LOW_USD = 5.0

# Allow-listed zero-token commands. Nothing else is ever executed.
ZERO_TOKEN_COMMANDS = {
    ('account', 'status', '--json'), ('computer', 'usage', '--json'), ('usage', '--json'),
}

ACCOUNTS = {
    'perplexity_pro': dict(name='Perplexity Pro', provider='perplexity', billing_mode='promo_credits', monthly_cost_usd=20.0, models=['sonar-pro', 'computer-cli'], is_primary=True),
    'deepseek': dict(name='DeepSeek API', provider='deepseek', billing_mode='paid_api', monthly_cost_usd=0.0, models=['deepseek-chat', 'deepseek-reasoner'], is_primary=True),
    'agy': dict(name='Antigravity (agy)', provider='google_agy', billing_mode='flat', monthly_cost_usd=0.0, models=['gemini-2.5-pro', 'gemini-3-flash'], is_primary=True),
    'claude': dict(name='Claude Code', provider='anthropic', billing_mode='flat', monthly_cost_usd=200.0, models=['claude-opus-4.6', 'claude-sonnet-4.6'], is_primary=True),
    'codex_plus': dict(name='Codex Plus', provider='openai', billing_mode='flat', monthly_cost_usd=20.0, models=['gpt-5.3-codex'], is_primary=True),
    'codex_biz1': dict(name='Codex Biz 1', provider='openai', billing_mode='flat', monthly_cost_usd=30.0, models=['gpt-5.3-codex'], is_primary=False),
    'codex_biz2': dict(name='Codex Biz 2', provider='openai', billing_mode='flat', monthly_cost_usd=30.0, models=['gpt-5.3-codex'], is_primary=False),
    'xultra': dict(name='Grok / X Ultra', provider='xai', billing_mode='flat', monthly_cost_usd=40.0, models=['grok-4.7'], is_primary=False),
    'local_models': dict(name='Local Models', provider='local', billing_mode='local', monthly_cost_usd=0.0, models=[], is_primary=False),
}
CODEX_HOMES = {'codex_plus': '~/.codex', 'codex_biz1': '~/.codex-biz1', 'codex_biz2': '~/.codex-biz2'}

REAUTH = {
    'perplexity_pro': dict(cmd=('perplexity', 'auth', 'login', '--device-code'), url='https://www.perplexity.ai/settings/account', hint='Sign in to Perplexity, then run `perplexity auth login` on the host if prompted.'),
    'agy': dict(cmd=('agy', 'login', '--no-browser'), url='https://accounts.google.com/', hint='Sign in with the Google account linked to Antigravity.'),
    'claude': dict(cmd=None, url='https://claude.ai/login', hint='Sign in to Claude, then run `claude /login` on the host.'),
    'codex_plus': dict(cmd=('codex', 'login', '--device-auth'), url='https://auth.openai.com/codex/device', hint='Open the URL and enter the code.'),
    'codex_biz1': dict(cmd=('codex', 'login', '--device-auth'), url='https://auth.openai.com/codex/device', hint='Open the URL and enter the code.', home='~/.codex-biz1'),
    'codex_biz2': dict(cmd=('codex', 'login', '--device-auth'), url='https://auth.openai.com/codex/device', hint='Open the URL and enter the code.', home='~/.codex-biz2'),
}
MANUAL_PORTALS = {
    'deepseek': 'https://platform.deepseek.com/api_keys',
    'xultra': 'https://x.com/i/grok',
    'local_models': 'http://127.0.0.1:11434',
}


def _now(now=None):
    if now is None: return datetime.now(timezone.utc)
    if isinstance(now, (int, float)): return datetime.fromtimestamp(now, timezone.utc)
    return now if now.tzinfo else now.replace(tzinfo=timezone.utc)


def _iso(v):
    if v is None: return None
    if isinstance(v, (int, float)):
        if v > 1e12: v /= 1000
        return datetime.fromtimestamp(v, timezone.utc).isoformat().replace('+00:00', 'Z')
    return str(v)


def _parse_dt(v):
    if v is None: return None
    if isinstance(v, (int, float)): return datetime.fromtimestamp(v / 1000 if v > 1e12 else v, timezone.utc)
    try: d = datetime.fromisoformat(str(v).strip().replace('Z', '+00:00'))
    except ValueError: return None
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)


def _f(v):
    try: return float(v)
    except (TypeError, ValueError): return None


def ai_fleet_poll_interval_seconds(now=None):
    h = _now(now).astimezone(ET).hour
    return ACTIVE_INTERVAL if 7 <= h < 23 else OVERNIGHT_INTERVAL


def redact_email(email):
    if not email or '@' not in str(email): return None
    user, domain = str(email).split('@', 1)
    return f'{user[:1]}...@{domain}'


def account_row(account_id, status='unknown', source='local', detail=None, **extra):
    row = {'account_id': account_id, **ACCOUNTS[account_id], 'models': list(ACCOUNTS[account_id]['models']),
           'status': status, 'source': source, 'detail': detail, 'remaining_pct': None, 'resets_at': None}
    row.update(extra)
    return row


def find_binary(name):
    p = shutil.which(name)
    if p: return p
    local = Path.home() / '.local' / 'bin' / name
    return str(local) if local.exists() else None


def run_zero_token(binary, args, timeout=CMD_TIMEOUT):
    """Run an allow-listed status command. Returns (rc, stdout, stderr)."""
    if tuple(args) not in ZERO_TOKEN_COMMANDS: raise ValueError('command not allow-listed as zero-token')
    p = subprocess.run([binary, *args], capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
    return p.returncode, p.stdout, p.stderr


def _loads(text):
    try:
        v = json.loads(text or 'null')
        return v if isinstance(v, dict) else None
    except ValueError: return None


# ----------------------------------------------------------- perplexity ---

def parse_perplexity(status, usage):
    status, usage = status or {}, usage or {}
    if status.get('signed_in') is False or usage.get('signed_in') is False:
        return account_row('perplexity_pro', 'needs_reauth', 'cli', 'Not signed in', email=redact_email(status.get('email')))
    plan = status.get('plan') or usage.get('plan') or {}
    balance = usage.get('balance') or status.get('balance') or {}
    included = usage.get('included') or status.get('included') or {}
    credits, pct = _f(balance.get('credits')), _f(included.get('percent_left'))
    if credits is None and pct is None:
        st = 'unknown' if not status.get('signed_in') else 'ok'
    else:
        st = 'low' if (pct is not None and pct < LOW_PCT and (credits or 0) <= 0) else 'ok'
    return account_row('perplexity_pro', st, 'cli', f"{plan.get('tier') or 'pro'} plan",
                       email=redact_email(status.get('email')), plan_tier=plan.get('tier'),
                       credits=credits, remaining_pct=pct, resets_at=_iso(included.get('resets_at')))


def collect_perplexity(runner=run_zero_token):
    b = find_binary('perplexity')
    if not b: return account_row('perplexity_pro', 'unknown', 'cli', 'perplexity CLI not found')
    try:
        _, s, _ = runner(b, ['account', 'status', '--json'])
        _, u, _ = runner(b, ['computer', 'usage', '--json'])
    except Exception as e:
        return account_row('perplexity_pro', 'error', 'cli', type(e).__name__)
    return parse_perplexity(_loads(s), _loads(u))


# ------------------------------------------------------------- deepseek ---

def parse_deepseek(http_status, data):
    if http_status in (401, 403): return account_row('deepseek', 'needs_reauth', 'api', f'HTTP {http_status}')
    if http_status != 200 or not isinstance(data, dict):
        return account_row('deepseek', 'error', 'api', f'HTTP {http_status}')
    infos = data.get('balance_infos') or [{}]
    bal = _f(infos[0].get('total_balance'))
    avail = bool(data.get('is_available'))
    st = 'unknown' if bal is None else ('low' if bal < DEEPSEEK_LOW_USD or not avail else 'ok')
    return account_row('deepseek', st, 'api', f'${bal:.2f} {infos[0].get("currency", "USD")}' if bal is not None else 'no balance',
                       balance_usd=bal, is_available=avail)


def _http_get_json(url, headers=None, timeout=CMD_TIMEOUT):
    req = urllib.request.Request(url, headers=headers or {}, method='GET')
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, json.loads(r.read() or b'null')
    except urllib.error.HTTPError as e:
        return e.code, None


def collect_deepseek(http_get=_http_get_json):
    key = os.getenv('DEEPSEEK_API_KEY')
    if not key: return account_row('deepseek', 'unknown', 'api', 'DEEPSEEK_API_KEY not set')
    try: code, data = http_get(DEEPSEEK_BALANCE_URL, {'Authorization': 'Bearer ' + key, 'Accept': 'application/json'})
    except Exception as e: return account_row('deepseek', 'error', 'api', type(e).__name__)
    return parse_deepseek(code, data)


# ------------------------------------------------------------------ agy ---

AGY_LINE = re.compile(r'^\s*(.+?Limit)\s+Remaining\s+(\d+(?:\.\d+)?)%\s+(\S+)', re.M)
AUTH_ERR = re.compile(r'not (logged|signed) in|login required|unauthori[sz]ed|unauthenticated|re-?auth|expired token|please (log|sign) in', re.I)


def parse_agy(text):
    windows = []
    data = _loads(text)
    texts = [text or '']
    if data:
        groups = (((data.get('command') or {}).get('data') or {}).get('groups')) or []
        for g in groups:
            for b in g.get('buckets', []) or []:
                frac = _f(b.get('remaining_fraction'))
                if frac is not None:
                    windows.append({'window': b.get('window'), 'remaining_pct': round(min(1, max(0, frac)) * 100, 2), 'resets_at': b.get('reset_time')})
        for k in ('response', 'text', 'output'):
            if isinstance(data.get(k), str): texts.append(data[k])
    if not windows:
        for t in texts:
            for name, pct, reset in AGY_LINE.findall(t):
                windows.append({'window': name.strip().lower().replace(' limit', '').replace(' ', '_'), 'remaining_pct': float(pct), 'resets_at': reset})
    if not windows:
        if AUTH_ERR.search(' '.join(texts)): return account_row('agy', 'needs_reauth', 'cli', 'agy login required')
        return account_row('agy', 'unknown', 'cli', 'no agy quota windows')
    rem = min(w['remaining_pct'] for w in windows)
    resets = [d for d in (_parse_dt(w['resets_at']) for w in windows) if d]
    soon = min(resets) if resets else None
    return account_row('agy', 'low' if rem < LOW_PCT else 'ok', 'cli', f'{rem:g}% left', remaining_pct=rem,
                       resets_at=_iso(soon.timestamp()) if soon else None, windows=windows)


def collect_agy(runner=run_zero_token):
    b = find_binary('agy')
    if not b: return account_row('agy', 'unknown', 'cli', 'agy CLI not found')
    try: rc, out, err = runner(b, ['usage', '--json'])
    except Exception as e: return account_row('agy', 'error', 'cli', type(e).__name__)
    row = parse_agy((out or '') + ('\n' + err if rc != 0 and err else ''))
    if rc != 0 and row['status'] == 'unknown':
        row['status'], row['detail'] = 'error', f'agy usage rc={rc}'
    return row


# --------------------------------------------------------------- claude ---

CLAUDE_EVENT_PAT = re.compile(
    r'"unifiedWindows":\{"five_hour":\{"utilization":([\d.]+),"resetsAt":(\d+)'
    r'.*?"seven_day":\{"utilization":([\d.]+),"resetsAt":(\d+)')


def _tail(path, limit=524288):
    try:
        with open(path, 'rb') as fh:
            fh.seek(0, 2); size = fh.tell(); fh.seek(max(0, size - limit))
            return fh.read().decode('utf-8', 'replace')
    except OSError: return ''


def parse_claude_usage_log(text):
    for line in reversed((text or '').splitlines()):
        c = [x.strip() for x in line.split('|')]
        if len(c) >= 5 and c[0][:2] == '20':
            try: return float(c[1]), int(c[2]), float(c[3]), int(c[4])
            except ValueError: continue
    return None


def collect_claude(home=None, now=None):
    now_ts = _now(now).timestamp()
    root = Path(home or os.getenv('CLAUDE_CONFIG_DIR') or Path.home() / '.claude')
    creds = _loads(_tail(root / '.credentials.json')) or {}
    oauth = creds.get('claudeAiOauth') or {}
    has_auth = bool(oauth or creds.get('apiKey')) or (root / 'settings.json').exists() and bool((_loads(_tail(root / 'settings.json')) or {}).get('apiKeyHelper'))
    exp = _f(oauth.get('expiresAt'))
    if exp and exp > 1e12: exp /= 1000
    # OAuth access tokens auto-refresh; only an expired token with no refresh token needs a human.
    if exp and exp < now_ts and not oauth.get('refreshToken'):
        return account_row('claude', 'needs_reauth', 'local', 'OAuth token expired', auth=True)
    usage = None
    for pattern in (str(root / 'usage.log'), os.path.expanduser('~/.alena/claude-usage.log')):
        for p in globmod.glob(pattern):
            usage = parse_claude_usage_log(_tail(p)) or usage
    if usage is None:
        logs = sorted(globmod.glob(str(root / 'projects' / '**' / '*.jsonl'), recursive=True), key=lambda p: os.path.getmtime(p))[-8:]
        for p in logs:
            hits = CLAUDE_EVENT_PAT.findall(_tail(p))
            if hits: usage = (float(hits[-1][0]) * 100, int(hits[-1][1]), float(hits[-1][2]) * 100, int(hits[-1][3]))
    if usage:
        five, r5, week, r7 = usage
        if r5 < now_ts: five = 0.0
        if r7 < now_ts: week = 0.0
        rem = round(100 - max(five, week), 2)
        nxt = min(r for r in (r5, r7) if r >= now_ts) if any(r >= now_ts for r in (r5, r7)) else None
        return account_row('claude', 'low' if rem < LOW_PCT else 'ok', 'local', f'5h {five:g}% / wk {week:g}% used',
                           auth=has_auth, remaining_pct=rem, resets_at=_iso(nxt), five_hour_used_pct=five, weekly_used_pct=week)
    if has_auth: return account_row('claude', 'ok', 'local', 'Signed in; no local usage log', auth=True)
    return account_row('claude', 'unknown', 'local', 'No local Claude auth found', auth=False)


# ---------------------------------------------------------------- codex ---

def _codex_limits(rec, now_ts):
    p = rec.get('payload') if isinstance(rec.get('payload'), dict) else {}
    if p.get('type') != 'token_count' or not isinstance(p.get('rate_limits'), dict): return None
    lim = p['rate_limits']; pri, sec = lim.get('primary'), lim.get('secondary')
    if not isinstance(pri, dict) or not isinstance(sec, dict): return None
    try:
        out = []
        for b in (pri, sec):
            used, win, reset = float(b['used_percent']), int(b['window_minutes']), float(b['resets_at'])
            if reset < now_ts:
                used = 0.0
                while win > 0 and reset < now_ts: reset += win * 60
            out.append((used, win, reset))
    except (KeyError, TypeError, ValueError): return None
    return out


def parse_codex_home(home, now=None, scan_files=4):
    now_ts = _now(now).timestamp()
    files = sorted(Path(home).glob('sessions/**/*.jsonl'), key=lambda p: p.stat().st_mtime, reverse=True)[:scan_files]
    for path in files:
        for line in reversed(_tail(path, 262144).splitlines()):
            line = line.strip()
            if not line.startswith('{'): continue
            try: rec = json.loads(line)
            except ValueError: continue
            got = _codex_limits(rec, now_ts) if isinstance(rec, dict) else None
            if got: return {'five_hour': got[0], 'weekly': got[1], 'as_of': rec.get('timestamp')}
    return None


def collect_codex(seat, now=None):
    home = Path(os.path.expanduser(os.getenv('CODEX_HOME') if seat == 'codex_plus' and os.getenv('CODEX_HOME') else CODEX_HOMES[seat]))
    auth = (home / 'auth.json').exists()
    if not home.exists(): return account_row(seat, 'unknown', 'local', f'{home} not found', auth=False)
    parsed = parse_codex_home(home, now)
    if not parsed:
        return account_row(seat, 'ok' if auth else 'needs_reauth', 'local', 'No rate_limits yet' if auth else 'auth.json missing', auth=auth)
    (p, _, pr), (s, _, sr) = parsed['five_hour'], parsed['weekly']
    rem = round(100 - max(p, s), 2)
    st = 'low' if rem < LOW_PCT else 'ok'
    if not auth: st = 'needs_reauth'
    return account_row(seat, st, 'local', f'5h {p:g}% / wk {s:g}% used', auth=auth, remaining_pct=rem,
                       resets_at=_iso(min(pr, sr)), five_hour_used_pct=p, weekly_used_pct=s, as_of=parsed['as_of'])


# --------------------------------------------------------- xultra/local ---

def collect_xultra(paths=None, now=None):
    for p in paths or (os.path.expanduser('~/.alena/xultra.json'), '/workspace/app-dev/plans/fleet/xultra.json'):
        if not os.path.exists(p): continue
        data = _loads(_tail(p))
        if not data: return account_row('xultra', 'error', 'manual', 'xultra.json parse error')
        used = _f(data.get('pctUsed'))
        rem = None if used is None else round(100 - used, 2)
        return account_row('xultra', 'unknown' if rem is None else ('low' if rem < LOW_PCT else 'ok'), 'manual',
                           'manual observation', remaining_pct=rem, resets_at=data.get('resetsAt'), as_of=data.get('asOf'))
    return account_row('xultra', 'unknown', 'manual', 'No observation')


def collect_local_models(http_get=_http_get_json):
    try: code, data = http_get(OLLAMA_TAGS_URL, None, 1.5)
    except Exception: code, data = None, None
    if code == 200 and isinstance(data, dict):
        models = [m.get('name') for m in data.get('models') or [] if isinstance(m, dict) and m.get('name')]
        return account_row('local_models', 'ok', 'local', f'Ollama running ({len(models)} models)', remaining_pct=100, models=models)
    return account_row('local_models', 'ok', 'local', 'Unloaded (RAM free)', remaining_pct=100)


# ------------------------------------------------------------ snapshot ---

def collect_ai_fleet_snapshot(machine_id, now=None, runner=run_zero_token, http_get=_http_get_json):
    n = _now(now)
    jobs = [lambda: collect_perplexity(runner), lambda: collect_deepseek(http_get), lambda: collect_agy(runner),
            lambda: collect_claude(now=n), *[(lambda s=s: collect_codex(s, n)) for s in CODEX_HOMES],
            lambda: collect_xultra(now=n), lambda: collect_local_models(http_get)]
    order = list(ACCOUNTS)
    accounts = []
    for i, job in enumerate(jobs):
        try: accounts.append(job())
        except Exception as e: accounts.append(account_row(order[i], 'error', 'local', type(e).__name__))
    return {'machine_id': machine_id, 'collected_at': _iso(n.timestamp()), 'zero_token': True,
            'poll_interval_seconds': ai_fleet_poll_interval_seconds(n), 'accounts': accounts}


# --------------------------------------------------------------- reauth ---

URL_PAT = re.compile(r'https?://\S+')
CODE_PAT = re.compile(r'\b([A-Z0-9]{4}-[A-Z0-9]{4,5})\b')


def _device_code(cmd, env, timeout=REAUTH_TIMEOUT):
    """Start a device-code login in the background; read stdout for at most `timeout` s. Never blocks longer."""
    b = find_binary(cmd[0])
    if not b: return None, None
    try:
        proc = subprocess.Popen([b, *cmd[1:]], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                                text=True, env=env, start_new_session=True)
    except OSError: return None, None
    os.set_blocking(proc.stdout.fileno(), False)
    buf, end = '', time.monotonic() + timeout
    while time.monotonic() < end:
        try: buf += proc.stdout.read() or ''
        except (OSError, TypeError): pass
        url, code = URL_PAT.search(buf), CODE_PAT.search(buf)
        if url and code: return url.group(0).rstrip('.,)'), code.group(1)  # leave the process polling for approval
        if proc.poll() is not None: break
        time.sleep(0.1)
    if proc.poll() is None: proc.kill()
    url = URL_PAT.search(buf)
    return (url.group(0).rstrip('.,)') if url else None), None


def handle_reauth_request(session_dict, now=None, device_code=_device_code):
    n = _now(now)
    rid, aid = session_dict.get('id'), session_dict.get('account_id')
    exp = _iso(n.timestamp() + 900)
    if aid in REAUTH:
        spec = REAUTH[aid]
        url, code = None, None
        if spec.get('cmd'):
            env = dict(os.environ)
            if spec.get('home'): env['CODEX_HOME'] = os.path.expanduser(spec['home'])
            try: url, code = device_code(spec['cmd'], env)
            except Exception: url, code = None, None
        return {'id': rid, 'account_id': aid, 'status': 'ready', 'verification_url': url or spec['url'],
                'user_code': code, 'instructions': 'Open the URL and enter the code.' if code else spec['hint'], 'expires_at': exp}
    return {'id': rid, 'account_id': aid, 'status': 'unsupported_manual', 'verification_url': MANUAL_PORTALS.get(aid),
            'user_code': None, 'instructions': 'Re-authenticate manually in the provider portal.', 'expires_at': exp}


# ---------------------------------------------------------- sync + poll ---

async def _maybe(v):
    return await v if inspect.isawaitable(v) else v


def _json(r):
    if r is None: return {}
    if isinstance(r, dict): return r
    try: return r.json() or {}
    except Exception: return {}


async def poll_and_push_ai_fleet(client_get, client_post, machine_id, state, now=None, force=False,
                                 collect=None, reauth=handle_reauth_request, notify=None):
    """One tick. `state` is a mutable dict kept across calls. Returns dict of what happened."""
    n = _now(now); ts = n.timestamp()
    collect = collect or collect_ai_fleet_snapshot
    out = {'checked': False, 'pushed': False, 'reauth_updates': [], 'notified': False}
    remote = {}
    if force or ts - state.get('last_check', float('-inf')) >= CHECK_INTERVAL:
        state['last_check'] = ts
        try: remote = _json(await _maybe(client_get('/api/ai-fleet'))); out['checked'] = True
        except Exception: remote = {}
    done = state.setdefault('reauth_done', set())
    updates = []
    for req in remote.get('pending_reauth_requests') or []:
        if isinstance(req, dict) and req.get('id') not in done:
            try: updates.append(await _maybe(reauth(req, now=n)))
            except Exception: updates.append({'id': req.get('id'), 'account_id': req.get('account_id'), 'status': 'error'})
            done.add(req.get('id'))
    due = ts - state.get('last_push', float('-inf')) >= ai_fleet_poll_interval_seconds(n)
    if not (force or due or remote.get('pending_sync_requested') or updates): return out
    payload = await _maybe(collect(machine_id, now=n))
    if updates: payload['reauth_updates'] = updates
    resp = _json(await _maybe(client_post('/api/ai-fleet', payload)))
    state['last_push'] = ts
    out.update(pushed=True, reauth_updates=updates, payload=payload)
    alerts = resp.get('alerts_fired') or []
    sent = state.setdefault('ntfy_sent', set())
    fresh = [a for a in alerts if json.dumps(a, sort_keys=True, default=str) not in sent]
    if fresh and os.getenv('NTFY_URL') and notify:
        msg = '\n'.join(str(a.get('message') or f"{a.get('account_id')}: {a.get('status')}") if isinstance(a, dict) else str(a) for a in fresh)
        try:
            await _maybe(notify(os.environ['NTFY_URL'], msg))
            sent.update(json.dumps(a, sort_keys=True, default=str) for a in fresh)
            out['notified'] = True
        except Exception: pass
    return out
