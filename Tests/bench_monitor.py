#!/usr/bin/env python3
"""Synthetic hook-only benchmark; never opens a real home or client database."""
import argparse
import hashlib
import json
from pathlib import Path
import resource
import statistics
import subprocess
import sys
import tempfile
import time
from unittest.mock import patch


def measure(source, size):
    sys.path.insert(0, str(source.resolve()))
    import providers as p
    with tempfile.TemporaryDirectory(prefix='buddy-bench-') as root:
        home, data = Path(root) / 'home', Path(root) / 'data'
        home.mkdir()
        events = data / 'events'; events.mkdir(parents=True)
        now = time.time()
        for i in range(size):
            p.atomic_json(events / f'{i}.json', dict(id=f'cursor:s{i}', provider='cursor', session=f's{i}',
                         source='Cursor', turn='one', title=f'task {i:06}', status='running', updated=now))
        p.NATIVE.clear()  # Isolate aggregation, not installed application discovery or vendor IO.
        p.UnifiedMonitor.discover = lambda self: None
        monitor = p.UnifiedMonitor(data, home=home)
        counts = dict(stat=0, parse=0)
        stat, loads = Path.stat, json.loads
        def counted_stat(path, *args, **kwargs):
            counts['stat'] += 1
            return stat(path, *args, **kwargs)
        def counted_loads(*args, **kwargs):
            counts['parse'] += 1
            return loads(*args, **kwargs)
        with patch.object(Path, 'stat', counted_stat), patch.object(json, 'loads', counted_loads):
            begin = time.perf_counter(); monitor.tick(); cold = (time.perf_counter()-begin)*1000
            cold_counts = dict(counts)
            times = []
            counts.update(stat=0, parse=0)
            for _ in range(11):
                begin = time.perf_counter(); monitor.tick(); times.append((time.perf_counter()-begin)*1000)
            warm_counts = dict(counts)
        output = p.read_json(data / 'snapshot.json')
        semantic = [[{k: item[k] for k in ('id', 'turn', 'title', 'status')} for item in output.get(key, [])] for key in ('tasks', 'history')]
        peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        return dict(size=size, cold_ms=round(cold,3), warm_p50_ms=round(statistics.median(times),3),
                    warm_p95_ms=round(sorted(times)[-1],3), cold_counts=cold_counts,
                    warm_counts_per_tick={k:round(v/11,2) for k,v in warm_counts.items()},
                    rss_peak_mib=round(peak/(1024*1024) if sys.platform=='darwin' else peak/1024,2),
                    semantic_sha256=hashlib.sha256(json.dumps(semantic,sort_keys=True).encode()).hexdigest())


def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--source-dir',type=Path,default=Path(__file__).resolve().parents[1]/'Sources')
    parser.add_argument('--one-size',type=int)
    args=parser.parse_args()
    if args.one_size is not None:
        print(json.dumps(measure(args.source_dir,args.one_size))); return
    for size in (100,1000,10000):
        run=subprocess.run([sys.executable,'-B',str(Path(__file__).resolve()),'--source-dir',str(args.source_dir.resolve()),'--one-size',str(size)],check=True,capture_output=True,text=True)
        print(run.stdout.strip(),flush=True)


if __name__=='__main__':
    main()
