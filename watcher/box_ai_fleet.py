#!/usr/bin/env python3
"""Box-side AI fleet collector (stdlib only) for the accounts whose credentials exist only on this machine.

Uses the same code paths as the watcher (ai_fleet.py must sit beside this file). It only reads free usage metadata,
never refreshes credentials, and never handles reauth requests.

  box_ai_fleet.py start | status | stop     detached background loop
  box_ai_fleet.py --once [--dry-run]        one collection; --dry-run prints the rows and never posts
"""
import argparse
import asyncio
import fcntl
import json
import os
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ai_fleet  # noqa: E402

BASE_URL = 'https://alena-mission-control-asif-alf-heim.vercel.app'
KEY_FILE = Path('/workspace/app-dev/alena-secrets/ingest-api-key.secret')
RUN_DIR = Path('/workspace/app-dev/alena-box-collector')
PID_FILE = RUN_DIR / 'box-ai-fleet.pid'
LOG_FILE = RUN_DIR / 'box-ai-fleet.log'
TICK_SECONDS = 5


def log(message):
    print(datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'), message, flush=True)


def safe_error(e):
    """Type and HTTP status only: messages can carry URLs, headers or bodies."""
    return f'{type(e).__name__} {e.code}' if isinstance(e, urllib.error.HTTPError) else type(e).__name__


def post(path, payload):
    req = urllib.request.Request(BASE_URL + path, data=json.dumps(payload).encode(), method='POST', headers={
        'Authorization': 'Bearer ' + KEY_FILE.read_text().strip(), 'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read() or b'{}')


def tick(state, now=None, poster=post):
    """One poll. The empty GET stub means sync and reauth requests are never seen here."""
    result = asyncio.run(ai_fleet.poll_and_push_ai_fleet(
        lambda path: {}, poster, ai_fleet.BOX_MACHINE, state, now=now,
        collect=lambda m, now=None: ai_fleet.collect_ai_fleet_snapshot(m, now, state=state)))
    return result


def acquire_lock(tries=5):
    """Hold an exclusive lock on the pidfile for the life of the process. The kernel drops it on any exit."""
    fh = open(PID_FILE, 'a+')
    for i in range(tries):
        try:
            fcntl.flock(fh, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            if i == tries - 1:
                fh.close()
                return None
            time.sleep(0.2)  # a status check may be holding it for an instant
    fh.seek(0); fh.truncate(); fh.write(str(os.getpid())); fh.flush()
    return fh


def running_pid():
    """Pid of the live collector, or None. A leftover pidfile without a lock is not a running instance."""
    try: fh = open(PID_FILE)
    except FileNotFoundError: return None
    with fh:
        try: fcntl.flock(fh, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except BlockingIOError:
            text = fh.read().strip()
            return int(text) if text.isdigit() else None
    return None


def run():
    lock = acquire_lock()
    if lock is None:
        log('already running; exiting')
        return 1
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    log(f'started pid {os.getpid()}')
    state, healthy = {}, False
    try:
        while True:
            try:
                state['notes'] = []
                pushed = tick(state)['pushed']
                if pushed and not healthy:
                    log('posting ok')
                    healthy = True
            except Exception as e:
                log(f'post failed: {safe_error(e)}')
                healthy = False
            for note in state.get('notes', []): log(note)
            time.sleep(TICK_SECONDS)
    finally:
        log('stopped')
        lock.close()


def start():
    pid = running_pid()
    if pid:
        print(f'already running (pid {pid})')
        return 0
    with open(LOG_FILE, 'a') as out:
        child = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), 'run'], stdin=subprocess.DEVNULL,
                                 stdout=out, stderr=out, start_new_session=True, cwd='/')
    for _ in range(50):
        if child.poll() is not None: break
        if PID_FILE.exists() and PID_FILE.read_text().strip() == str(child.pid):
            print(f'started (pid {child.pid}), log {LOG_FILE}')
            return 0
        time.sleep(0.1)
    print(f'failed to start, see {LOG_FILE}')
    return 1


def status():
    pid = running_pid()
    print(f'running (pid {pid}), log {LOG_FILE}' if pid else 'not running')
    return 0 if pid else 3


def stop():
    pid = running_pid()
    if not pid:
        print('not running')
        return 0
    os.kill(pid, signal.SIGTERM)
    for _ in range(300):  # an in-flight request may need to unwind
        if running_pid() != pid:
            print('stopped')
            return 0
        time.sleep(0.1)
    print(f'pid {pid} did not stop')
    return 1


def once(dry_run):
    if dry_run:
        state = {}
        print(json.dumps(ai_fleet.collect_ai_fleet_snapshot(ai_fleet.BOX_MACHINE, state=state), indent=2))
        for note in state['notes']: print(note, file=sys.stderr)
        return 0
    lock = acquire_lock()
    if lock is None:
        print('background collector is running; not posting twice')
        return 1
    with lock:
        state = {}
        try: rows = tick(state)['payload']['accounts']
        except Exception as e:
            print(f'post failed: {safe_error(e)}')
            return 1
        for note in state['notes']: print(note)
        print('posted ' + ', '.join(r['account_id'] for r in rows))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description='Box-side AI fleet collector')
    ap.add_argument('command', nargs='?', choices=('start', 'status', 'stop', 'run'))
    ap.add_argument('--once', action='store_true', help='collect and post once, then exit')
    ap.add_argument('--dry-run', action='store_true', help='collect once and print, without posting')
    args = ap.parse_args(argv)
    if args.command and (args.once or args.dry_run): ap.error('--once/--dry-run cannot be combined with a command')
    if args.once or args.dry_run: return once(args.dry_run)
    if not args.command: ap.error('choose start, status, stop, --once or --dry-run')
    return {'start': start, 'status': status, 'stop': stop, 'run': run}[args.command]()


if __name__ == '__main__':
    sys.exit(main())
