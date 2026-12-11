#!/usr/bin/env python3
"""LAB-2999 · the Mac's state during a test run, so a slowdown that comes from the machine (disk pressure, Spotlight,
load, swap) is on record next to the numbers it bent (2.1.8's gate failed on one and nothing recorded it).

    machine_context.py snapshot                  one sample as JSON (run-app.sh writes it as <run>/env.json)
    machine_context.py start <out> [--every 30]  sample now and every N s into <out>/machine-context.jsonl (background)
    machine_context.py stop <out>                stop the sampler; print the summary JSON (oneroof-test puts it in env.json)
    machine_context.py summary <out>             the summary without stopping
    machine_context.py flags <summary.json>      the lines the report shows when the machine was busy

A sample: free disk (GB), disk I/O (MB/s over 1 s, iostat), load average, process count, mdworker count, Spotlight CPU
(mds, mds_stores, mdworker*), swap used (MB), memory pressure level.
"""
import json, os, re, signal, subprocess, sys, time

# A run is flagged "machine busy" past any of these (the report shows them next to a regression).
LIMITS = dict(disk_free_gb_min=20, disk_io_mb_s=150, load1=20, mdworker=6, spotlight_cpu=80, swap_used_mb=6144)


def sh(cmd, timeout=10):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout
    except Exception:
        return ''


def sample():
    s = {'at': time.strftime('%Y-%m-%dT%H:%M:%S%z')}
    st = os.statvfs('/')
    s['disk_free_gb'] = round(st.f_bavail * st.f_frsize / 1e9, 1)
    # iostat: the second report is the rate over the last second (the first is since boot). MB/s per disk, summed.
    out = sh(['iostat', '-d', '-c', '2', '-w', '1'], timeout=5).strip().splitlines()
    if out:
        nums = [float(x) for x in out[-1].split() if re.match(r'^[\d.]+$', x)]
        s['disk_io_mb_s'] = round(sum(nums[2::3]), 1) if nums else None   # KB/t, tps, MB/s per disk
    la = sh(['sysctl', '-n', 'vm.loadavg']).strip('{} \n').split()
    if len(la) >= 3:
        s['load1'], s['load5'], s['load15'] = (float(x) for x in la[:3])
    ps = sh(['ps', '-axo', 'pcpu=,comm=']).splitlines()
    s['procs'] = len(ps)
    s['mdworker'] = sum(1 for l in ps if 'mdworker' in l)
    s['spotlight_cpu'] = round(sum(float(l.split(None, 1)[0]) for l in ps
                                   if l.strip() and re.search(r'/(mds|mds_stores|mdworker[^/]*)$', l.split(None, 1)[1] if len(l.split(None, 1)) > 1 else '')), 1)
    m = re.search(r'used = ([\d.]+)M', sh(['sysctl', '-n', 'vm.swapusage']))
    s['swap_used_mb'] = round(float(m.group(1))) if m else None
    lvl = sh(['sysctl', '-n', 'kern.memorystatus_vm_pressure_level']).strip()
    s['memory_pressure'] = {'1': 'normal', '2': 'warn', '4': 'critical'}.get(lvl, lvl or None)
    return s


def paths(out):
    return os.path.join(out, 'machine-context.jsonl'), os.path.join(out, 'machine-context.pid')


def start(out, every):
    os.makedirs(out, exist_ok=True)
    log, pidf = paths(out)
    with open(log, 'a') as f:
        f.write(json.dumps(sample()) + '\n')
    pid = os.fork()
    if pid:
        open(pidf, 'w').write(str(pid))
        return
    os.setsid()
    signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
    for fd in (0, 1, 2):
        try: os.close(fd)
        except OSError: pass
    while True:
        time.sleep(every)
        try:
            with open(log, 'a') as f:
                f.write(json.dumps(sample()) + '\n')
        except Exception:
            pass


def summary(out):
    log, _ = paths(out)
    rows = []
    if os.path.exists(log):
        for l in open(log):
            try: rows.append(json.loads(l))
            except Exception: pass
    if not rows:
        return {'samples': 0}

    def peak(k, fn=max):
        v = [r[k] for r in rows if r.get(k) is not None]
        return fn(v) if v else None
    s = dict(samples=len(rows), start=rows[0], end=rows[-1],
             min_disk_free_gb=peak('disk_free_gb', min), max_disk_io_mb_s=peak('disk_io_mb_s'), max_load1=peak('load1'),
             max_procs=peak('procs'), max_mdworker=peak('mdworker'), max_spotlight_cpu=peak('spotlight_cpu'),
             max_swap_used_mb=peak('swap_used_mb'))
    s['busy'] = flags(s)
    return s


def flags(s):
    """Human lines for each limit a run crossed (empty: the machine was quiet)."""
    out = []
    if (s.get('min_disk_free_gb') or 1e9) < LIMITS['disk_free_gb_min']: out.append(f"disk nearly full: {s['min_disk_free_gb']} GB free at the lowest")
    if (s.get('max_disk_io_mb_s') or 0) > LIMITS['disk_io_mb_s']: out.append(f"heavy disk I/O: up to {s['max_disk_io_mb_s']} MB/s")
    if (s.get('max_load1') or 0) > LIMITS['load1']: out.append(f"high load: up to {s['max_load1']}")
    if (s.get('max_mdworker') or 0) > LIMITS['mdworker']: out.append(f"Spotlight indexing: up to {s['max_mdworker']} mdworkers")
    if (s.get('max_spotlight_cpu') or 0) > LIMITS['spotlight_cpu']: out.append(f"Spotlight CPU up to {s['max_spotlight_cpu']} %")
    if (s.get('max_swap_used_mb') or 0) > LIMITS['swap_used_mb']: out.append(f"swap in use: up to {round(s['max_swap_used_mb'] / 1024, 1)} GB")
    return out


def stop(out):
    _, pidf = paths(out)
    if os.path.exists(pidf):
        try: os.kill(int(open(pidf).read().strip()), signal.SIGTERM)
        except Exception: pass
        os.remove(pidf)
    log, _ = paths(out)
    with open(log, 'a') as f:
        f.write(json.dumps(sample()) + '\n')
    return summary(out)


def main(a):
    if not a or a[0] == 'snapshot':
        print(json.dumps(sample(), indent=1)); return 0
    cmd, out = a[0], a[1] if len(a) > 1 else '.'
    if cmd == 'start':
        every = int(a[a.index('--every') + 1]) if '--every' in a else 30
        start(out, every); return 0
    if cmd == 'stop':
        print(json.dumps(stop(out))); return 0
    if cmd == 'summary':
        print(json.dumps(summary(out))); return 0
    if cmd == 'flags':
        print('\n'.join(flags(json.load(open(out))))); return 0
    print(__doc__); return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
