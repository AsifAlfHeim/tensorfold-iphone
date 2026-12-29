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
FAST_INTERVAL = 90         # local files, CLIs and cheap balance reads, all day
MAX_BACKOFF = 3600         # cap for repeated HTTP 429 without a longer Retry-After
CHECK_INTERVAL = 15        # fast GET for pending sync / reauth requests
CMD_TIMEOUT = 8
REAUTH_TIMEOUT = 5
DEEPSEEK_BALANCE_URL = 'https://api.deepseek.com/user/balance'
CLAUDE_USAGE_URL = 'https://api.anthropic.com/api/oauth/usage'
CODEX_USAGE_URL = 'https://chatgpt.com/backend-api/wham/usage'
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
# Only the Linux box holds these credentials/files (server mirror: BOX_OWNED_ACCOUNTS in mission-control/lib/aiFleet.ts).
BOX_MACHINE = 'box'
BOX_ACCOUNTS = ('claude', 'codex_biz2', 'xultra')
SLOW_SOURCES = ('claude', 'xultra')  # plus every '<codex seat>:api' source


class SourceUnavailable(Exception):
    """Transient failure: publish nothing, so the last good row ages honestly. Message is a safe type/status."""


class RateLimited(SourceUnavailable):
    def __init__(self, retry_after=None):
        super().__init__('HTTP 429'); self.retry_after = retry_after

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


def owned_accounts(machine_id):
    box = str(machine_id).strip().lower() == BOX_MACHINE
    return [a for a in ACCOUNTS if (a in BOX_ACCOUNTS) == box]


def source_interval_seconds(source, now=None):
    slow = source in SLOW_SOURCES or source.endswith(':api')
    return ai_fleet_poll_interval_seconds(now) if slow else FAST_INTERVAL


def due_sources(machine_id, state, now=None, force=False):
    """Sources to read this tick. A forced sync ignores cadence but never an active 429 backoff."""
    n = _now(now); ts = n.timestamp()
    owned = owned_accounts(machine_id)
    last, backoff = state.get('last', {}), state.get('backoff', {})
    due = [s for s in owned + [f'{a}:api' for a in owned if a in CODEX_HOMES]
           if ts >= backoff.get(s, {}).get('until', 0)
           and (force or ts - last.get(s, float('-inf')) >= source_interval_seconds(s, n))]
    return due + [s[:-4] for s in due if s.endswith(':api') and s[:-4] not in due]


def _back_off(state, source, error, now):
    fails = state.setdefault('backoff', {}).get(source, {}).get('fails', 0) + 1
    delay = max(min(source_interval_seconds(source, now) * 2 ** min(fails, 10), MAX_BACKOFF), error.retry_after or 0)
    state['backoff'][source] = {'fails': fails, 'until': _now(now).timestamp() + delay}


def _reset_iso(v):
    """Whole-second UTC ISO, or None: the server and iOS both reject free-form reset strings."""
    d = _parse_dt(v)
    return _iso(round(d.timestamp())) if d else None


def window_name(minutes):
    if minutes == 10080: return 'weekly'
    if minutes % 1440 == 0: return f'{minutes // 1440}d'
    return f'{minutes // 60}h' if minutes % 60 == 0 else f'{minutes}m'


def used_window(name, used, reset, now_ts):
    """An already-expired window has unknown usage and an unknown next reset; never guess either."""
    d = _parse_dt(reset)
    if d and d.timestamp() < now_ts: return {'name': name, 'remaining_pct': None, 'resets_at': None}
    return {'name': name, 'remaining_pct': round(min(100, max(0, 100 - used)), 2), 'resets_at': _reset_iso(reset)}


def quota_fields(windows):
    """Headline fields all describe the same window: the tightest one (soonest reset on a tie)."""
    known = [w for w in windows if w['remaining_pct'] is not None]
    w = min(known, key=lambda w: (w['remaining_pct'], w['resets_at'] or '9'), default={})
    return {'windows': windows, 'remaining_pct': w.get('remaining_pct'), 'primary_window': w.get('name'), 'resets_at': w.get('resets_at')}


def _used(w):
    return None if w is None or w['remaining_pct'] is None else round(100 - w['remaining_pct'], 2)


def _pct(v):
    return '?' if v is None else f'{v:g}%'


def redact_email(email):
    if not email or '@' not in str(email): return None
    user, domain = str(email).split('@', 1)
    return f'{user[:1]}...@{domain}'


def account_row(account_id, status='unknown', source='local', detail=None, **extra):
    row = {'account_id': account_id, **ACCOUNTS[account_id], 'models': list(ACCOUNTS[account_id]['models']),
           'display_name': ACCOUNTS[account_id]['name'], 'status': status, 'source': source, 'detail': detail,
           'remaining_pct': None, 'credits_remaining': None, 'primary_window': None, 'windows': [], 'resets_at': None}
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
                       credits=credits, credits_remaining=credits,
                       **quota_fields([] if pct is None else [{'name': 'included', 'remaining_pct': pct, 'resets_at': _reset_iso(included.get('resets_at'))}]))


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
        return e.code, {'retry_after': _f(e.headers.get('Retry-After'))} if e.code == 429 else None


def _get_usage(http_get, url, headers):
    """Read a free usage endpoint; any failure becomes SourceUnavailable carrying only a type or status."""
    try: code, data = http_get(url, headers)
    except Exception as e: raise SourceUnavailable(type(e).__name__) from None
    if code == 429: raise RateLimited((data or {}).get('retry_after'))
    if code != 200 or not isinstance(data, dict): raise SourceUnavailable(f'HTTP {code}')
    return data


def collect_deepseek(http_get=_http_get_json):
    key = os.getenv('DEEPSEEK_API_KEY')
    if not key: return account_row('deepseek', 'unknown', 'api', 'DEEPSEEK_API_KEY not set')
    try: code, data = http_get(DEEPSEEK_BALANCE_URL, {'Authorization': 'Bearer ' + key, 'Accept': 'application/json'})
    except Exception as e: return account_row('deepseek', 'error', 'api', type(e).__name__)
    if code == 429: raise RateLimited((data or {}).get('retry_after'))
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
                    name = b.get('window') or b.get('name') or 'window'
                    if len(groups) > 1 and g.get('name'): name = f"{g['name']} {name}"
                    windows.append({'name': name, 'window': b.get('window'), 'remaining_pct': round(min(1, max(0, frac)) * 100, 2), 'resets_at': _reset_iso(b.get('reset_time'))})
        for k in ('response', 'text', 'output'):
            if isinstance(data.get(k), str): texts.append(data[k])
    if not windows:
        for t in texts:
            for name, pct, reset in AGY_LINE.findall(t):
                key = name.strip().lower().replace(' limit', '').replace(' ', '_')
                windows.append({'name': key.replace('five_hour', '5h'), 'window': key, 'remaining_pct': float(pct), 'resets_at': _reset_iso(reset)})
    if not windows:
        if AUTH_ERR.search(' '.join(texts)): return account_row('agy', 'needs_reauth', 'cli', 'agy login required')
        return account_row('agy', 'unknown', 'cli', 'no agy quota windows')
    quota = quota_fields(windows); rem = quota['remaining_pct']
    return account_row('agy', 'low' if rem < LOW_PCT else 'ok', 'cli', f'{rem:g}% left', **quota)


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


def fetch_claude_usage(token, now, http_get):
    data = _get_usage(http_get, CLAUDE_USAGE_URL, {
        'Authorization': 'Bearer ' + token, 'anthropic-beta': 'oauth-2025-04-20', 'User-Agent': 'claude-code/2.0'})
    windows = []
    for key, name in (('five_hour', '5h'), ('seven_day', 'weekly')):
        w = data.get(key) if isinstance(data.get(key), dict) else {}
        used = _f(w.get('utilization'))
        if used is not None: windows.append(used_window(name, used, w.get('resets_at'), _now(now).timestamp()))
    if not windows: raise SourceUnavailable('no usage windows')
    return windows


def claude_row(windows, source, **extra):
    by = {w['name']: _used(w) for w in windows}
    quota = quota_fields(windows); rem = quota['remaining_pct']
    st = 'unknown' if rem is None else 'low' if rem < LOW_PCT else 'ok'
    return account_row('claude', st, source, ' / '.join(f'{k} {_pct(v)}' for k, v in by.items()).replace('weekly', 'wk') + ' used',
                       five_hour_used_pct=by.get('5h'), weekly_used_pct=by.get('weekly'), **quota, **extra)


def collect_claude(home=None, now=None, http_get=None):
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
    if http_get and oauth.get('accessToken'):
        # The CLI rotates this token; it is re-read every poll and never refreshed here.
        if exp and exp < now_ts: raise SourceUnavailable('access token expired; waiting for the Claude CLI to refresh it')
        return claude_row(fetch_claude_usage(oauth['accessToken'], now, http_get), 'api', auth=True)
    usage, seen = None, None
    for pattern in (str(root / 'usage.log'), os.path.expanduser('~/.alena/claude-usage.log')):
        for p in globmod.glob(pattern):
            hit = parse_claude_usage_log(_tail(p))
            if hit: usage, seen = hit, os.path.getmtime(p)
    if usage is None:
        logs = sorted(globmod.glob(str(root / 'projects' / '**' / '*.jsonl'), recursive=True), key=lambda p: os.path.getmtime(p))[-8:]
        for p in logs:
            hits = CLAUDE_EVENT_PAT.findall(_tail(p))
            if hits: usage = (float(hits[-1][0]) * 100, int(hits[-1][1]), float(hits[-1][2]) * 100, int(hits[-1][3])); seen = os.path.getmtime(p)
    if usage:
        five, r5, week, r7 = usage
        return claude_row([used_window('5h', five, r5, now_ts), used_window('weekly', week, r7, now_ts)], 'local',
                          auth=has_auth, last_synced_at=_iso(min(seen, now_ts)))
    if has_auth: return account_row('claude', 'ok', 'local', 'Signed in; no local usage log', auth=True)
    return account_row('claude', 'unknown', 'local', 'No local Claude auth found', auth=False)


# ---------------------------------------------------------------- codex ---

def _codex_limits(rec):
    """[(used_percent, window_minutes, resets_at)] for the main Codex limit; one or two windows."""
    p = rec.get('payload') if isinstance(rec.get('payload'), dict) else {}
    lim = p.get('rate_limits')
    if p.get('type') != 'token_count' or not isinstance(lim, dict): return None
    if lim.get('limit_id') not in (None, 'codex'): return None  # e.g. 'premium' is a separate quota
    try: return [(float(b['used_percent']), int(b['window_minutes']), float(b['resets_at']))
                 for b in (lim.get('primary'), lim.get('secondary')) if isinstance(b, dict)] or None
    except (KeyError, TypeError, ValueError): return None


def parse_codex_home(home, now=None, scan_files=4):
    """Newest rate-limit observation in the local session logs: {'limits', 'as_of' (unix), 'source'} or None."""
    files = sorted(Path(home).glob('sessions/**/*.jsonl'), key=lambda p: p.stat().st_mtime, reverse=True)[:scan_files]
    best = None
    for path in files:
        for line in reversed(_tail(path, 262144).splitlines()):
            line = line.strip()
            if not line.startswith('{'): continue
            try: rec = json.loads(line)
            except ValueError: continue
            got = _codex_limits(rec) if isinstance(rec, dict) else None
            if not got: continue
            seen = _parse_dt(rec.get('timestamp'))
            as_of = min(seen.timestamp() if seen else path.stat().st_mtime, _now(now).timestamp())
            if best is None or as_of > best['as_of']: best = {'limits': got, 'as_of': as_of, 'source': 'local'}
            break
    return best


def codex_home(seat):
    return Path(os.path.expanduser(os.getenv('CODEX_HOME') if seat == 'codex_plus' and os.getenv('CODEX_HOME') else CODEX_HOMES[seat]))


def fetch_codex_usage(seat, now, http_get):
    """Authoritative usage observation from the free usage endpoint, or None when the seat has no OAuth token here."""
    tokens = (_loads(_tail(codex_home(seat) / 'auth.json')) or {}).get('tokens') or {}
    if not tokens.get('access_token'): return None
    data = _get_usage(http_get, CODEX_USAGE_URL, {'Authorization': 'Bearer ' + tokens['access_token'],
                                                  'ChatGPT-Account-Id': tokens.get('account_id') or '', 'User-Agent': 'codex-cli'})
    lim = data.get('rate_limit') if isinstance(data.get('rate_limit'), dict) else {}
    try: limits = [(float(b['used_percent']), int(b['limit_window_seconds']) // 60, float(b['reset_at']))
                   for b in (lim.get('primary_window'), lim.get('secondary_window')) if isinstance(b, dict)]
    except (KeyError, TypeError, ValueError): limits = []
    if not limits: raise SourceUnavailable('no usage windows')
    return {'limits': limits, 'as_of': _now(now).timestamp(), 'source': 'api'}


def collect_codex(seat, now=None, api=None):
    """Publish whichever is newer: the local session log or `api`, the last usage-endpoint observation."""
    home = codex_home(seat)
    auth = (home / 'auth.json').exists()
    if not home.exists(): return account_row(seat, 'unknown', 'local', f'{home} not found', auth=False)
    found = [o for o in (api, parse_codex_home(home, now)) if o]
    if not found:
        return account_row(seat, 'ok' if auth else 'needs_reauth', 'local', 'No rate_limits yet' if auth else 'auth.json missing', auth=auth)
    obs = max(found, key=lambda o: o['as_of'])
    windows = [used_window(window_name(m), used, reset, _now(now).timestamp()) for used, m, reset in obs['limits']]
    by = {w['name']: _used(w) for w in windows}
    quota = quota_fields(windows); rem = quota['remaining_pct']
    st = 'needs_reauth' if not auth else 'unknown' if rem is None else 'low' if rem < LOW_PCT else 'ok'
    as_of = _iso(obs['as_of'])
    # last_synced_at is the observation time, so re-reading an old log never looks like fresh data.
    return account_row(seat, st, obs['source'], ' / '.join(f'{k} {_pct(v)}' for k, v in by.items()).replace('weekly', 'wk') + ' used',
                       auth=auth, five_hour_used_pct=by.get('5h'), weekly_used_pct=by.get('weekly'), as_of=as_of, last_synced_at=as_of, **quota)


# --------------------------------------------------------- xultra/local ---

def collect_xultra(paths=None, now=None):
    for p in paths or (os.path.expanduser('~/.alena/xultra.json'), '/workspace/app-dev/plans/fleet/xultra.json'):
        if not os.path.exists(p): continue
        data = _loads(_tail(p))
        if not data: return account_row('xultra', 'error', 'manual', 'xultra.json parse error')
        seen = _parse_dt(data.get('asOf')) or _parse_dt(os.path.getmtime(p))
        as_of = _iso(min(seen, _now(now)).timestamp())
        return account_row('xultra', 'unknown', 'manual', f'Manual snapshot, not live; as of {as_of}', as_of=as_of, last_synced_at=as_of)
    return account_row('xultra', 'unknown', 'manual', 'No observation')


def collect_local_models(http_get=_http_get_json):
    try: code, data = http_get(OLLAMA_TAGS_URL, None, 1.5)
    except Exception: code, data = None, None
    if code == 200 and isinstance(data, dict):
        models = [m.get('name') for m in data.get('models') or [] if isinstance(m, dict) and m.get('name')]
        return account_row('local_models', 'ok', 'local', f'Ollama running ({len(models)} models)', remaining_pct=100, models=models)
    return account_row('local_models', 'ok', 'local', 'Unloaded (RAM free)', remaining_pct=100)


# ------------------------------------------------------------ snapshot ---

def collect_ai_fleet_snapshot(machine_id, now=None, runner=run_zero_token, http_get=_http_get_json, state=None):
    """Collect this machine's accounts. With `state`, only the sources listed in state['due'] are read."""
    n = _now(now)
    state = {} if state is None else state
    due = state.pop('due', None)
    if due is None: due = due_sources(machine_id, state, n, force=True)
    api, notes = state.setdefault('codex_api', {}), []

    def attempt(source, job):
        try: got = job()
        except SourceUnavailable as e:
            if isinstance(e, RateLimited): _back_off(state, source, e, n)
            notes.append(f'{source}: {e}')
            return None
        state.get('backoff', {}).pop(source, None)
        return got

    def codex(seat):
        errors = len(notes)
        if f'{seat}:api' in due:
            got = attempt(f'{seat}:api', lambda: fetch_codex_usage(seat, n, http_get))
            if got: api[seat] = got
        row = collect_codex(seat, n, api.get(seat))
        if len(notes) > errors and row.get('auth') and not row['windows']: raise SourceUnavailable('no usage observation')
        return row

    jobs = {'perplexity_pro': lambda: collect_perplexity(runner), 'deepseek': lambda: collect_deepseek(http_get),
            'agy': lambda: collect_agy(runner), 'claude': lambda: collect_claude(now=n, http_get=http_get),
            **{s: (lambda s=s: codex(s)) for s in CODEX_HOMES},
            'xultra': lambda: collect_xultra(now=n), 'local_models': lambda: collect_local_models(http_get)}
    accounts = []
    for aid in ACCOUNTS:
        if aid not in due: continue
        try: row = attempt(aid, jobs[aid])
        except Exception as e: row = account_row(aid, 'error', 'local', type(e).__name__)
        if row and aid in CODEX_HOMES and row.get('as_of'):
            # Codex is polled every 90 s. last_synced_at records that successful poll while the detail keeps the
            # observation time. Leave the older time if the underlying usage data itself is stale.
            observed = _parse_dt(row['as_of'])
            stale_after = max(2 * ai_fleet_poll_interval_seconds(n), 1200)
            if observed:
                if n.timestamp() - observed.timestamp() > 120:
                    row = {**row, 'detail': f"{row.get('detail') or ''}; usage as of {row['as_of']}"}
                if n.timestamp() - observed.timestamp() <= stale_after:
                    row = {**row, 'last_synced_at': _iso(n.timestamp())}
        if row: accounts.append({'last_synced_at': _iso(n.timestamp()), **row, 'collector_machine': machine_id})
    state['notes'] = notes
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
    sync = force or bool(remote.get('pending_sync_requested'))
    due = due_sources(machine_id, state, n, force=sync)
    if not (sync or due or updates): return out
    # Marked before collecting, so a failed read or post waits for the next interval instead of retrying every tick.
    state.setdefault('last', {}).update((s, ts) for s in due)
    state['due'] = due
    payload = await _maybe(collect(machine_id, now=n))
    # Rows from a failed post go out with the next one, still carrying their original last_synced_at.
    unsent = {**state.get('unsent', {}), **{r['account_id']: r for r in payload.get('accounts') or []}}
    state['unsent'] = unsent
    payload['accounts'] = list(unsent.values())
    if updates: payload['reauth_updates'] = updates
    resp = _json(await _maybe(client_post('/api/ai-fleet', payload)))
    state['last_push'], state['unsent'] = ts, {}
    out.update(pushed=True, reauth_updates=updates, payload=payload)
    alerts = resp.get('alerts_fired')
    if not isinstance(alerts, list): alerts = []  # the deployed server returns a count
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
