#!/usr/bin/env python3
"""Launch bounded MATLAB workers and retain per-process resource evidence."""
import argparse
import csv
import json
import os
from pathlib import Path
import subprocess
import time


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--root', required=True)
    p.add_argument('--output', required=True)
    p.add_argument('--workers', required=True, type=int, choices=range(1, 9))
    p.add_argument('--matlab', default='matlab')
    p.add_argument('--entry', choices=['fixed_sweep_worker', 'quantization_worker', 'quantization_validation_worker', 'quantization_soft_worker'], default='fixed_sweep_worker')
    a = p.parse_args()
    out = Path(a.output)
    logs = out / 'logs' / time.strftime('%Y%m%d-%H%M%S')
    logs.mkdir(parents=True, exist_ok=False)
    env = dict(os.environ, OMP_NUM_THREADS='1', OPENBLAS_NUM_THREADS='1', MKL_NUM_THREADS='1')
    # Pin each worker to one distinct physical core, including JVM startup threads.
    cores = {}
    for cpu_id in sorted(os.sched_getaffinity(0)):
        topology = Path(f'/sys/devices/system/cpu/cpu{cpu_id}/topology')
        key = ((topology / 'physical_package_id').read_text().strip(),
               (topology / 'core_id').read_text().strip())
        cores.setdefault(key, cpu_id)
    cpu_ids = list(cores.values())
    if len(cpu_ids) < a.workers:
        p.error('Not enough distinct physical cores available for requested workers')
    processes = []
    start = time.monotonic()
    for worker in range(1, a.workers + 1):
        log = logs / f'worker-{worker}.log'
        usage = logs / f'worker-{worker}.time'
        expression = "addpath('matlab/fixed');%s('%s',%d)" % (a.entry, str(out).replace("'", "''"), worker)
        with log.open('w') as stream:
            proc = subprocess.Popen(['/usr/bin/time', '-f', '%e,%U,%S,%M,%P', '-o', str(usage),
                                     'nice', '-n', '10', 'taskset', '-c', str(cpu_ids[worker-1]), a.matlab, '-singleCompThread', '-batch', expression],
                                    cwd=a.root, env=env, stdout=stream, stderr=subprocess.STDOUT,
                                    start_new_session=True)
        processes.append((worker, proc, log, usage))
    # /proc/stat measures all machine activity, including unrelated applications.
    def cpu():
        values = list(map(int, Path('/proc/stat').read_text().splitlines()[0].split()[1:9]))
        return sum(values), values[3] + values[4]
    previous = cpu()
    machine = []
    mhz_samples = []
    temperatures = []
    thermal = [p / 'temp1_input' for p in Path('/sys/class/hwmon').glob('hwmon*')
               if (p / 'name').read_text().strip() == 'k10temp']
    try:
        while any(proc.poll() is None for _, proc, _, _ in processes):
            time.sleep(1)
            current = cpu()
            total = current[0] - previous[0]
            busy = total - (current[1] - previous[1])
            machine.append(os.cpu_count() * busy / total if total else 0)
            previous = current
            frequencies = [float(line.split(':')[1]) for line in Path('/proc/cpuinfo').read_text().splitlines()
                           if line.startswith('cpu MHz')]
            mhz_samples.extend(frequencies[c] for c in cpu_ids[:a.workers])
            temperatures.extend(float(p.read_text()) / 1000 for p in thermal)
    except BaseException:
        import signal
        for _, proc, _, _ in processes:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)
        for _, proc, _, _ in processes:
            proc.wait()
        raise
    elapsed = time.monotonic() - start
    rows = []
    for worker, proc, log, usage in processes:
        values = usage.read_text().splitlines()[-1].split(',')
        wall, user, system, rss = map(float, values[:4])
        rows.append(dict(worker=worker, cpu_id=cpu_ids[worker-1], exit=proc.returncode, wall_s=wall, user_s=user,
                         system_s=system, peak_rss_kib=rss, cpu_pct=100*(user+system)/wall,
                         log=str(log)))
        if proc.returncode:
            print(f'FAILED worker {worker}: {log}', flush=True)
            print(log.read_text()[-4000:], flush=True)
    with (logs / 'workers.csv').open('w') as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    stats = dict(workers=a.workers, wall_s=elapsed, machine_mean_busy_cpus=sum(machine)/len(machine),
                 machine_peak_busy_cpus=max(machine), cpu_count=os.cpu_count(),
                 worker_cpu_equivalent=sum(r['user_s']+r['system_s'] for r in rows)/elapsed,
                 workers_detail=rows,
                 assigned_core_mhz_mean=sum(mhz_samples)/len(mhz_samples),
                 assigned_core_mhz_min=min(mhz_samples), assigned_core_mhz_max=max(mhz_samples),
                 temperature_mean_c=sum(temperatures)/len(temperatures) if temperatures else None,
                 temperature_max_c=max(temperatures) if temperatures else None)
    (logs / 'resources.json').write_text(json.dumps(stats, indent=2))
    (out / 'resources.json').write_text(json.dumps(stats, indent=2))
    print(json.dumps({k:v for k,v in stats.items() if k != 'workers_detail'}), flush=True)
    return int(any(proc.returncode for _, proc, _, _ in processes))


if __name__ == '__main__':
    raise SystemExit(main())
