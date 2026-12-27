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


# ---------------------------------------------------------------- Apple Silicon thermal (IOKit HID, unprivileged)

TEMP_MIN_C, TEMP_MAX_C = 10.0, 125.0
_DIE_PATTERNS = ('pmu tdie', 'soc mtr temp sensor', 'eacc', 'pacc')
THERMAL_STATES = ('nominal', 'fair', 'serious', 'critical')


def _sane_temp(v):
    try:
        f = float(v)
    except (TypeError, ValueError):
        return None
    return f if f == f and TEMP_MIN_C <= f <= TEMP_MAX_C else None


def select_die_temp(readings):
    """Pick a CPU/SoC temperature from [(sensor_name, celsius), ...].

    Excludes `tcal` calibration sensors and anything outside [10, 125] C (some `tdev` sensors report -9200).
    Mean of matched die sensors (PMU tdie / SOC MTR Temp Sensor / eACC / pACC); else mean of other sane
    non-tcal sensors; else None. Never 0 on failure."""
    die, other = [], []
    for name, value in readings or []:
        n = str(name or '').lower()
        if 'tcal' in n:
            continue
        v = _sane_temp(value)
        if v is None:
            continue
        (die if any(p in n for p in _DIE_PATTERNS) else other).append(v)
    pool = die or other
    return round(sum(pool) / len(pool), 1) if pool else None


def _hid_temperature_readings():
    """[(name, celsius)] via IOHIDEventSystemClient (PrimaryUsagePage 0xff00, PrimaryUsage 5). [] on failure."""
    try:
        cf = ctypes.CDLL('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation')
        iokit = ctypes.CDLL('/System/Library/Frameworks/IOKit.framework/IOKit')
    except OSError:
        return []
    vp, c_long, c_int = ctypes.c_void_p, ctypes.c_long, ctypes.c_int
    kCFStringEncodingUTF8, kCFNumberSInt32Type = 0x08000100, 3
    kIOHIDEventTypeTemperature = 15
    field = kIOHIDEventTypeTemperature << 16
    cf.CFStringCreateWithCString.restype = vp
    cf.CFStringCreateWithCString.argtypes = [vp, ctypes.c_char_p, ctypes.c_uint32]
    cf.CFNumberCreate.restype = vp
    cf.CFNumberCreate.argtypes = [vp, c_long, vp]
    cf.CFDictionaryCreate.restype = vp
    cf.CFDictionaryCreate.argtypes = [vp, ctypes.POINTER(vp), ctypes.POINTER(vp), c_long, vp, vp]
    cf.CFArrayGetCount.restype = c_long
    cf.CFArrayGetCount.argtypes = [vp]
    cf.CFArrayGetValueAtIndex.restype = vp
    cf.CFArrayGetValueAtIndex.argtypes = [vp, c_long]
    cf.CFStringGetCString.restype = ctypes.c_bool
    cf.CFStringGetCString.argtypes = [vp, ctypes.c_char_p, c_long, ctypes.c_uint32]
    cf.CFRelease.argtypes = [vp]
    iokit.IOHIDEventSystemClientCreate.restype = vp
    iokit.IOHIDEventSystemClientCreate.argtypes = [vp]
    iokit.IOHIDEventSystemClientSetMatching.argtypes = [vp, vp]
    iokit.IOHIDEventSystemClientCopyServices.restype = vp
    iokit.IOHIDEventSystemClientCopyServices.argtypes = [vp]
    iokit.IOHIDServiceClientCopyProperty.restype = vp
    iokit.IOHIDServiceClientCopyProperty.argtypes = [vp, vp]
    iokit.IOHIDServiceClientCopyEvent.restype = vp
    iokit.IOHIDServiceClientCopyEvent.argtypes = [vp, ctypes.c_int64, c_int, ctypes.c_int64]
    iokit.IOHIDEventGetFloatValue.restype = ctypes.c_double
    iokit.IOHIDEventGetFloatValue.argtypes = [vp, c_int]
    s = lambda t: cf.CFStringCreateWithCString(None, t.encode(), kCFStringEncodingUTF8)
    out, owned = [], []
    try:
        page, usage = c_int(0xff00), c_int(5)
        keys = (vp * 2)(s('PrimaryUsagePage'), s('PrimaryUsage'))
        vals = (vp * 2)(cf.CFNumberCreate(None, kCFNumberSInt32Type, ctypes.byref(page)),
                        cf.CFNumberCreate(None, kCFNumberSInt32Type, ctypes.byref(usage)))
        owned += list(keys) + list(vals)
        kcb = vp.in_dll(cf, 'kCFTypeDictionaryKeyCallBacks')
        vcb = vp.in_dll(cf, 'kCFTypeDictionaryValueCallBacks')
        matching = cf.CFDictionaryCreate(None, keys, vals, 2, ctypes.addressof(kcb), ctypes.addressof(vcb))
        client = iokit.IOHIDEventSystemClientCreate(None)
        if not client or not matching:
            return []
        owned += [matching, client]
        iokit.IOHIDEventSystemClientSetMatching(client, matching)
        services = iokit.IOHIDEventSystemClientCopyServices(client)
        if not services:
            return []
        owned.append(services)
        product = s('Product')
        owned.append(product)
        buf = ctypes.create_string_buffer(256)
        for i in range(cf.CFArrayGetCount(services)):
            svc = cf.CFArrayGetValueAtIndex(services, i)
            name_ref = iokit.IOHIDServiceClientCopyProperty(svc, product)
            name = ''
            if name_ref:
                if cf.CFStringGetCString(name_ref, buf, 256, kCFStringEncodingUTF8):
                    name = buf.value.decode('utf-8', 'replace')
                cf.CFRelease(name_ref)
            event = iokit.IOHIDServiceClientCopyEvent(svc, kIOHIDEventTypeTemperature, 0, 0)
            if event:
                out.append((name, iokit.IOHIDEventGetFloatValue(event, field)))
                cf.CFRelease(event)
    except Exception:
        return out
    finally:
        for ref in owned:
            try:
                if ref:
                    cf.CFRelease(ref)
            except Exception:
                pass
    return out


def mac_die_temp(reader=None):
    """Mean Apple Silicon die temperature (C) or None."""
    try:
        return select_die_temp((reader or _hid_temperature_readings)())
    except Exception:
        return None


def parse_thermal_state(value):
    """Normalize NSProcessInfo thermalState (0..3) or pmset/text output to nominal|fair|serious|critical|None."""
    if value is None:
        return None
    if isinstance(value, int) and not isinstance(value, bool):
        return THERMAL_STATES[value] if 0 <= value < 4 else None
    text = str(value).lower()
    for st in THERMAL_STATES:
        if st in text:
            return st
    m = re.search(r'cpu_speed_limit\s*=\s*(\d+)', text)
    if m:
        lim = int(m.group(1))
        return 'nominal' if lim >= 100 else 'fair' if lim >= 80 else 'serious' if lim >= 50 else 'critical'
    return None


def mac_thermal_state():
    """NSProcessInfo.processInfo.thermalState via the ObjC runtime; falls back to `pmset -g therm`."""
    try:
        objc = ctypes.CDLL('/usr/lib/libobjc.A.dylib')
        ctypes.CDLL('/System/Library/Frameworks/Foundation.framework/Foundation')
        objc.objc_getClass.restype = ctypes.c_void_p
        objc.objc_getClass.argtypes = [ctypes.c_char_p]
        objc.sel_registerName.restype = ctypes.c_void_p
        objc.sel_registerName.argtypes = [ctypes.c_char_p]
        send = ctypes.cast(objc.objc_msgSend, ctypes.CFUNCTYPE(ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p))
        info = send(objc.objc_getClass(b'NSProcessInfo'), objc.sel_registerName(b'processInfo'))
        if info:
            send_l = ctypes.cast(objc.objc_msgSend, ctypes.CFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p))
            st = parse_thermal_state(int(send_l(info, objc.sel_registerName(b'thermalState'))))
            if st:
                return st
    except Exception:
        pass
    return parse_thermal_state(_run(['pmset', '-g', 'therm']))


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
    out['temp_c'] = mac_die_temp()
    out['thermal_state'] = mac_thermal_state()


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
            'vram_used_mb': None, 'vram_total_mb': None, 'thermal_state': None, 'gaming_mode': bool(gaming_mode)}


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
