"""Live machine telemetry. Pure stdlib + unprivileged OS commands (no psutil, no sudo, no powermetrics).

Unavailable metrics are reported as None, never faked as 0.
"""
import ctypes
import os
import re
import shutil
import subprocess
import sys
import threading
import time

_lock = threading.Lock()
_cpu_prev = None  # platform-specific previous counters for delta CPU %


def _round(v, nd=1):
    return None if v is None else round(float(v), nd)


def _clamp(v):
    return None if v is None else max(0.0, min(100.0, float(v)))


def _run(cmd, timeout=3.0):
    """Run a command and return stdout text, or None if missing/failing."""
    if not shutil.which(cmd[0]):
        return None
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return None
    return p.stdout if p.returncode == 0 else None


# ---------------------------------------------------------------- pure parsers

def parse_ioreg_gpu(text):
    """Max 'Device Utilization %' across IOAccelerator entries (fallback 'Renderer Utilization %')."""
    if not text:
        return None
    for key in ('Device Utilization %', 'Renderer Utilization %'):
        vals = [int(x) for x in re.findall(r'"%s"\s*=\s*(\d+)' % re.escape(key), text)]
        if vals:
            return _clamp(max(vals))
    return None


def parse_vm_stat(text, total_bytes):
    """Return (used_gb, total_gb, ram_pct) from vm_stat output and hw.memsize bytes."""
    if not text or not total_bytes:
        return None, None, None
    m = re.search(r'page size of (\d+) bytes', text)
    page = int(m.group(1)) if m else 4096
    pages = 0
    found = False
    for label in ('Pages active', 'Pages wired down', 'Pages occupied by compressor', 'Pages speculative'):
        m = re.search(r'^%s:\s+(\d+)' % re.escape(label), text, re.M)
        if m:
            pages += int(m.group(1))
            found = True
    if not found:
        return None, None, None
    total = float(total_bytes)
    used = min(pages * page, total)
    return used / 1024 ** 3, total / 1024 ** 3, _clamp(used / total * 100)


def parse_boottime(text, now=None):
    """Uptime seconds from `sysctl -n kern.boottime` ('{ sec = 1700000000, usec = 0 } ...')."""
    m = re.search(r'sec\s*=\s*(\d+)', text or '')
    if not m:
        return None
    now = time.time() if now is None else now
    return max(0, int(now - int(m.group(1))))


def parse_pmset_batt(text):
    """(power_state, battery_pct) from `pmset -g batt`."""
    text = text or ''
    state = 'AC' if 'AC Power' in text else 'Battery' if 'Battery Power' in text else 'Unknown'
    m = re.search(r'(\d+)%', text)
    return state, (float(m.group(1)) if m else None)


def parse_nvidia_smi(text):
    """First GPU line of utilization.gpu,memory.used,memory.total,temperature.gpu (csv,noheader,nounits)."""
    out = {'gpu_pct': None, 'vram_used_mb': None, 'vram_total_mb': None, 'temp_c': None}
    for line in (text or '').strip().splitlines():
        parts = [p.strip() for p in line.split(',')]
        if len(parts) < 4:
            continue

        def num(s):
            try:
                return float(s)
            except ValueError:  # "[N/A]" etc.
                return None
        out = {'gpu_pct': _clamp(num(parts[0])), 'vram_used_mb': num(parts[1]),
               'vram_total_mb': num(parts[2]), 'temp_c': num(parts[3])}
        break
    return out


def parse_proc_stat(text):
    """(idle, total) jiffies from the aggregate 'cpu' line of /proc/stat."""
    for line in (text or '').splitlines():
        if line.startswith('cpu '):
            vals = [int(x) for x in line.split()[1:]]
            idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
            return idle, sum(vals[:8])
    return None


def parse_meminfo(text):
    """(used_gb, total_gb, ram_pct) from /proc/meminfo."""
    kv = {}
    for line in (text or '').splitlines():
        m = re.match(r'(\w+):\s+(\d+)', line)
        if m:
            kv[m.group(1)] = int(m.group(2)) * 1024
    total = kv.get('MemTotal')
    avail = kv.get('MemAvailable', kv.get('MemFree'))
    if not total or avail is None:
        return None, None, None
    used = total - avail
    return used / 1024 ** 3, total / 1024 ** 3, _clamp(used / total * 100)


def cpu_pct_from_ps(text, ncpu):
    """Sum of `ps -A -o %cpu` divided by cpu count, clamped to [0, 100]."""
    total = 0.0
    for line in (text or '').splitlines()[1:]:
        try:
            total += float(line.strip().replace(',', '.'))
        except ValueError:
            pass
    return _clamp(total / max(1, ncpu or 1))


def _delta_pct(prev, cur):
    """CPU % from (idle, total) tuples."""
    if not prev or not cur:
        return None
    d_total = cur[1] - prev[1]
    if d_total <= 0:
        return None
    return _clamp((1 - (cur[0] - prev[0]) / d_total) * 100)


# ---------------------------------------------------------------- macOS

def _mac_cpu_ticks():
    """(idle, total) ticks summed over all CPUs via host_processor_info."""
    try:
        libc = ctypes.CDLL('/usr/lib/libSystem.dylib')
        host = libc.mach_host_self()
        count = ctypes.c_uint()
        info = ctypes.POINTER(ctypes.c_int)()
        info_cnt = ctypes.c_uint()
        PROCESSOR_CPU_LOAD_INFO = 2
        if libc.host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, ctypes.byref(count),
                                    ctypes.byref(info), ctypes.byref(info_cnt)) != 0:
            return None
        idle = total = 0
        for i in range(count.value):  # user, system, idle, nice
            u, s, idl, n = (info[i * 4 + k] & 0xFFFFFFFF for k in range(4))
            idle += idl
            total += u + s + idl + n
        try:
            libc.vm_deallocate(libc.mach_task_self(), ctypes.cast(info, ctypes.c_void_p),
                               ctypes.c_size_t(info_cnt.value * ctypes.sizeof(ctypes.c_int)))
        except Exception:
            pass
        return idle, total
    except Exception:
        return None


def _mac(out):
    global _cpu_prev
    cur = _mac_cpu_ticks()
    with _lock:
        cpu = _delta_pct(_cpu_prev, cur)
        if cur:
            _cpu_prev = cur
    if cpu is None:
        cpu = cpu_pct_from_ps(_run(['ps', '-A', '-o', '%cpu']), os.cpu_count())
    out['cpu_pct'] = cpu
    out['gpu_pct'] = parse_ioreg_gpu(_run(['ioreg', '-r', '-d', '1', '-w', '0', '-c', 'IOAccelerator']))
    mem = _run(['sysctl', '-n', 'hw.memsize'])
    try:
        total = int(mem.strip()) if mem else None
    except ValueError:
        total = None
    out['ram_used_gb'], out['ram_total_gb'], out['ram_pct'] = parse_vm_stat(_run(['vm_stat']), total)
    out['uptime_seconds'] = parse_boottime(_run(['sysctl', '-n', 'kern.boottime']))
    out['power_state'], out['battery_pct'] = parse_pmset_batt(_run(['pmset', '-g', 'batt']))


# ---------------------------------------------------------------- Windows

def _win_cpu_times():
    from ctypes import wintypes
    k32 = ctypes.windll.kernel32
    idle, kern, user = wintypes.FILETIME(), wintypes.FILETIME(), wintypes.FILETIME()
    if not k32.GetSystemTimes(ctypes.byref(idle), ctypes.byref(kern), ctypes.byref(user)):
        return None
    v = lambda f: (f.dwHighDateTime << 32) | f.dwLowDateTime
    return v(idle), v(kern) + v(user)  # kernel time includes idle


def _win(out):
    global _cpu_prev
    k32 = ctypes.windll.kernel32
    with _lock:
        prev = _cpu_prev
    if prev is None:
        prev = _win_cpu_times()
        time.sleep(0.12)
    cur = _win_cpu_times()
    with _lock:
        _cpu_prev = cur
    out['cpu_pct'] = _delta_pct(prev, cur)

    out.update(parse_nvidia_smi(_run(['nvidia-smi', '--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu',
                                      '--format=csv,noheader,nounits'])))

    class MEMORYSTATUSEX(ctypes.Structure):
        _fields_ = [('dwLength', ctypes.c_ulong), ('dwMemoryLoad', ctypes.c_ulong),
                    ('ullTotalPhys', ctypes.c_ulonglong), ('ullAvailPhys', ctypes.c_ulonglong),
                    ('ullTotalPageFile', ctypes.c_ulonglong), ('ullAvailPageFile', ctypes.c_ulonglong),
                    ('ullTotalVirtual', ctypes.c_ulonglong), ('ullAvailVirtual', ctypes.c_ulonglong),
                    ('ullAvailExtendedVirtual', ctypes.c_ulonglong)]
    ms = MEMORYSTATUSEX()
    ms.dwLength = ctypes.sizeof(ms)
    if k32.GlobalMemoryStatusEx(ctypes.byref(ms)) and ms.ullTotalPhys:
        out['ram_total_gb'] = ms.ullTotalPhys / 1024 ** 3
        out['ram_used_gb'] = (ms.ullTotalPhys - ms.ullAvailPhys) / 1024 ** 3
        out['ram_pct'] = _clamp((ms.ullTotalPhys - ms.ullAvailPhys) / ms.ullTotalPhys * 100)

    k32.GetTickCount64.restype = ctypes.c_ulonglong
    out['uptime_seconds'] = int(k32.GetTickCount64() // 1000)

    class SYSTEM_POWER_STATUS(ctypes.Structure):
        _fields_ = [('ACLineStatus', ctypes.c_ubyte), ('BatteryFlag', ctypes.c_ubyte),
                    ('BatteryLifePercent', ctypes.c_ubyte), ('SystemStatusFlag', ctypes.c_ubyte),
                    ('BatteryLifeTime', ctypes.c_ulong), ('BatteryFullLifeTime', ctypes.c_ulong)]
    ps = SYSTEM_POWER_STATUS()
    if k32.GetSystemPowerStatus(ctypes.byref(ps)):
        out['power_state'] = {1: 'AC', 0: 'Battery'}.get(ps.ACLineStatus, 'Unknown')
        if ps.BatteryLifePercent <= 100:
            out['battery_pct'] = float(ps.BatteryLifePercent)


# ---------------------------------------------------------------- Linux

def _read(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return None


def _linux(out):
    global _cpu_prev
    with _lock:
        prev = _cpu_prev
    if prev is None:
        prev = parse_proc_stat(_read('/proc/stat'))
        time.sleep(0.12)
    cur = parse_proc_stat(_read('/proc/stat'))
    with _lock:
        _cpu_prev = cur
    out['cpu_pct'] = _delta_pct(prev, cur)
    out['ram_used_gb'], out['ram_total_gb'], out['ram_pct'] = parse_meminfo(_read('/proc/meminfo'))
    up = _read('/proc/uptime')
    try:
        out['uptime_seconds'] = int(float(up.split()[0])) if up else None
    except (ValueError, IndexError):
        pass
    smi = _run(['nvidia-smi', '--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu',
                '--format=csv,noheader,nounits'])
    if smi:
        out.update(parse_nvidia_smi(smi))
    for supply in ('/sys/class/power_supply/AC/online', '/sys/class/power_supply/ACAD/online'):
        v = _read(supply)
        if v is not None:
            out['power_state'] = 'AC' if v.strip() == '1' else 'Battery'
            break
    cap = _read('/sys/class/power_supply/BAT0/capacity')
    if cap and cap.strip().isdigit():
        out['battery_pct'] = float(cap.strip())


# ---------------------------------------------------------------- public API

def empty_telemetry(gaming_mode=False):
    return {'cpu_pct': None, 'gpu_pct': None, 'ram_pct': None, 'temp_c': None, 'ram_used_gb': None,
            'ram_total_gb': None, 'uptime_seconds': None, 'power_state': 'Unknown', 'battery_pct': None,
            'vram_used_mb': None, 'vram_total_mb': None, 'gaming_mode': bool(gaming_mode)}


def collect_telemetry(machine: str, gaming_mode: bool = False) -> dict:
    """Collect a telemetry sample for this machine. Never raises; missing metrics are None."""
    out = empty_telemetry(gaming_mode)
    try:
        if sys.platform == 'darwin':
            _mac(out)
        elif sys.platform == 'win32':
            _win(out)
        else:
            _linux(out)
    except Exception:
        pass
    for k in ('cpu_pct', 'gpu_pct', 'ram_pct', 'temp_c', 'battery_pct'):
        out[k] = _round(out[k])
    for k in ('ram_used_gb', 'ram_total_gb'):
        out[k] = _round(out[k], 2)
    out['gaming_mode'] = bool(gaming_mode)
    return out
