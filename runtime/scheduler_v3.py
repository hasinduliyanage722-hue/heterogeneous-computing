#!/usr/bin/env python3
"""Project 2: benchmark-driven backend selection with explicit FPGA simulation scenarios with execution dispatch."""
import argparse
import csv
import math
import re
import sys
import random
import subprocess
import tempfile
import time
import os
from pathlib import Path

FIELDS = ['backend', 'implementation', 'matrix_size', 'threads', 'runs',
          'kernel_ms', 'latency_ms', 'evidence', 'correctness', 'first_result']


def row(backend, name, n, threads, runs, kernel, latency, evidence, status, first):
    n, latency = int(n), float(latency)
    if n < 1 or not math.isfinite(latency) or latency < 0:
        raise ValueError('Invalid matrix size or latency')
    if kernel != '':
        kernel = float(kernel)
        if not math.isfinite(kernel) or kernel < 0:
            raise ValueError('Invalid kernel time')
    return dict(zip(FIELDS, [backend, name, n, threads, runs, kernel, latency,
                             evidence, status, int(first)]))


def value(pattern, block):
    match = re.search(pattern, block, re.MULTILINE)
    if not match:
        raise ValueError(f'Missing field: {pattern}')
    return match.group(1)


def build(root):
    rows = []
    with (root/'benchmarks/cpu/cpu_results_v2.csv').open(newline='') as f:
        for r in csv.DictReader(f):
            status = r['Correctness'].strip()
            if r['First result'] != r['Expected result']:
                status = 'FAIL'
            rows.append(row('CPU', r['Implementation'], r['Matrix size'],
                            r['Requested threads'], r['Runs'], '',
                            r['Median time (ms)'], 'measured_cpu', status, r['First result']))
    gpu = (root/'benchmarks/gpu/gpu_results.txt').read_text()
    parts = re.split(r'^===== (NAIVE|TILED) GPU: (\d+) =====\s*$', gpu, flags=re.M)
    if len(parts) == 1:
        raise ValueError('No GPU benchmark sections found')
    for i in range(1, len(parts), 3):
        mode, n, b = parts[i:i+3]
        size = value(r'^Matrix size: (\d+) x \d+', b)
        if int(size) != int(n):
            raise ValueError('GPU size mismatch')
        first = value(r'^GPU first result: (-?\d+)', b)
        status = value(r'^Correctness: (PASS|FAIL)', b)
        if first != value(r'^CPU first result: (-?\d+)', b):
            status = 'FAIL'
        rows.append(row('GPU', mode.lower(), n, '',
                        value(r'^Benchmark runs: (\d+)', b),
                        value(r'^Median kernel time: ([\d.eE+-]+) ms', b),
                        value(r'^Median end-to-end time: ([\d.eE+-]+) ms', b),
                        'measured_gpu_end_to_end', status, first))
    fpga = (root/'benchmarks/fpga_axi/tiled_results.txt').read_text()
    parts = re.split(r'^Matrix size: (\d+) x \d+\s*$', fpga, flags=re.M)
    if len(parts) == 1:
        raise ValueError('No FPGA benchmark sections found')
    for i in range(1, len(parts), 2):
        n, b = parts[i:i+2]
        first = value(r'^FPGA first result: (-?\d+)', b)
        status = value(r'^Correctness: (PASS|FAIL)', b)
        if first != value(r'^CPU first result: (-?\d+)', b):
            status = 'FAIL'
        cycles = int(value(r'^Total simulated AXI cycles: (\d+)', b))
        latency = float(value(r'^Estimated AXI time at 100 MHz: ([\d.eE+-]+) ms', b))
        if not math.isclose(latency, cycles / 100000.0, abs_tol=0.00000051):
            raise ValueError('FPGA cycle/latency mismatch')
        rows.append(row('FPGA', 'systolic_4x4_tiled', n, '', '', '', latency,
                        'estimated_axi_100mhz', status, first))
    keys = set()
    firsts = {}
    for r in rows:
        key = (r['backend'], r['implementation'], r['matrix_size'])
        if key in keys:
            raise ValueError(f'Duplicate benchmark: {key}')
        keys.add(key)
        if r['correctness'] == 'PASS':
            n = r['matrix_size']
            if n in firsts and firsts[n] != r['first_result']:
                raise ValueError(f'Cross-backend first-result mismatch at N={n}')
            firsts[n] = r['first_result']
    dest = root/'benchmarks/performance_profiles.csv'
    with dest.open('w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(sorted(rows, key=lambda r: (r['matrix_size'], r['backend'], r['implementation'])))
    print(f'Saved {len(rows)} profiles to {dest.relative_to(root)}')
    for backend in ('CPU', 'GPU', 'FPGA'):
        print(f'{backend}: {sum(r["backend"] == backend for r in rows)} profiles')
    print('FPGA estimates are eligible only in explicit simulation scenarios, not live selection.')


def select(root, n, policy='latency', return_profile=False):
    if n < 1:
        raise ValueError('Matrix size must be positive')
    with (root/'benchmarks/performance_profiles.csv').open(newline='') as f:
        rows = [r for r in csv.DictReader(f) if int(r['matrix_size']) == n]
    valid = [r for r in rows if r['correctness'] == 'PASS']
    measured = [r for r in valid if (r['backend'], r['evidence']) in
                {('CPU', 'measured_cpu'), ('GPU', 'measured_gpu_end_to_end')}]
    fpga = [r for r in valid if (r['backend'], r['evidence']) ==
            ('FPGA', 'estimated_axi_100mhz')]
    if policy == 'latency':
        eligible = measured
    elif policy == 'simulation':
        eligible = measured + fpga
    elif policy == 'streaming':
        # Scenario: a native 4x4 workload with an FPGA-local AXI source/sink.
        # Selection is driven by placement, not a claim of superior CPU latency.
        eligible = fpga if n == 4 else []
    elif policy == 'offload':
        # CPU compute is reserved; CPU orchestration is still required.
        eligible = [r for r in measured if r['backend'] == 'GPU'] + fpga
    else:
        raise ValueError('Unknown policy')
    print(f'Matrix size: {n} x {n}')
    print(f'Policy: {policy}')
    for r in sorted(valid, key=lambda r: (r['backend'], float(r['latency_ms']))):
        latency = float(r['latency_ms'])
        timing = 'below timer resolution' if latency == 0 else f'{latency:.9f} ms'
        label = ' (simulated AXI estimate)' if r['backend'] == 'FPGA' else ''
        if r not in eligible:
            label += ' [ineligible for policy]'
        print(f'  {r["backend"]:4} {r["implementation"]:22} {timing}{label}')
    if policy != 'latency':
        print('Scenario only: FPGA latency excludes host packing, accumulation and physical link overhead.')
        print('Measured CPU/GPU and estimated FPGA times are not equivalent end-to-end measurements.')
    if not eligible:
        if policy == 'streaming' and n != 4:
            print('Streaming policy requires a native 4x4 workload; no selection.')
        else:
            print('No eligible exact-size profile. Benchmark this size first.')
        return None if return_profile else 2
    unresolved = [r for r in eligible if float(r['latency_ms']) == 0]
    if unresolved:
        best = min(unresolved, key=lambda r: (r['threads'] != '1', r['implementation'] != 'baseline_avx2', r['implementation']))
        reason = 'Provisional choice: timing is below timer resolution.'
    else:
        best = min(eligible, key=lambda r: float(r['latency_ms']))
        reason = 'Lowest recorded median among eligible exact-size profiles.'
        if policy == 'streaming':
            reason = 'Native 4x4 FPGA-local streaming scenario; selection is based on data placement, not a latency win.'
        elif policy in ('simulation', 'offload'):
            reason = 'Lowest eligible profile value in this scenario; mixed measured and estimated timings are exploratory.'
    print(f'Selected backend: {best["backend"]}')
    print(f'Selected implementation: {best["implementation"]}')
    if best['threads']:
        print(f'Requested threads: {best["threads"]}')
    if float(best['latency_ms']) > 0:
        print(f'Profile latency: {float(best["latency_ms"]):.9f} ms')
    else:
        print('Profile latency: unresolved')
    print(reason)
    required = {'CPU', 'GPU'} if policy == 'latency' else ({'CPU', 'GPU', 'FPGA'} if policy == 'simulation' else ({'GPU', 'FPGA'} if policy == 'offload' else {'FPGA'}))
    if not required.issubset({r['backend'] for r in eligible}):
        print('Incomplete benchmark coverage at this size; selection is provisional.')
    if best['backend'] == 'FPGA':
        print('FPGA execution target: Verilator simulation only; physical hardware not verified.')
    if return_profile:
        return best
    print('Decision only: no matrix multiplication dispatched.')
    return 0


def run_workload(root, n, policy, input_path=None, output_path=None):
    if not 1 <= n <= 2048:
        raise ValueError('Matrix size must be 1-2048')
    chosen = select(root, n, policy, return_profile=True)
    if chosen is None:
        return 2
    backend, impl = chosen['backend'], chosen['implementation']
    folder = root / 'build/runtime'
    if backend == 'CPU':
        command = [str(folder / 'cpu_dispatch'), impl]
    elif backend == 'GPU' and impl in ('naive', 'tiled'):
        command = [str(folder / f'gpu_{impl}_dispatch')]
    elif backend == 'FPGA' and impl == 'systolic_4x4_tiled':
        command = [str(folder / 'fpga_obj_dir/Vaxi_matrix_accelerator')]
    else:
        raise ValueError('Unsupported backend implementation')
    if not Path(command[0]).is_file() or not os.access(command[0], os.X_OK):
        raise ValueError('Selected executable unavailable; run bash runtime/build_backends.sh')
    output = Path(output_path).resolve() if output_path else root / 'runtime/results' / f'result_{n}_{policy}.txt'
    if input_path and Path(input_path).resolve() == output.resolve():
        raise ValueError('Input and output must be different files')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='matrix_job_', dir=output.parent) as tmp:
        inp = Path(tmp) / 'input.txt'
        out = Path(tmp) / 'result.txt'
        if input_path:
            inp = Path(input_path).resolve()
            with inp.open() as f:
                first = f.readline().split()
            if not first or int(first[0]) != n:
                raise ValueError('Input size must match requested size')
        else:
            rng = random.Random(42)
            with inp.open('w') as f:
                f.write(f'{n}\n')
                for _ in range(2*n):
                    f.write(' '.join(str(rng.randint(-128,127)) for _ in range(n))+'\n')
        print('\nDispatching selected backend...', flush=True)
        start = time.perf_counter()
        completed = subprocess.run(command + [str(inp), str(out)], cwd=root)
        elapsed = (time.perf_counter() - start)*1000
        if completed.returncode:
            print('Execution failed; no new result published.', file=sys.stderr)
            return 1
        if not out.is_file():
            raise ValueError('Backend did not produce a result')
        os.replace(out, output)
        print(f'Process wall time (startup, I/O and validation included): {elapsed:.3f} ms')
        print(f'Result matrix saved to: {output}')
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parent.parent)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('build', help='Import the existing CPU, GPU and FPGA benchmarks')
    choose = commands.add_parser('select', help='Select using exact-size profiles')
    choose.add_argument('size', type=int)
    choose.add_argument('--policy', choices=['latency', 'simulation', 'streaming', 'offload'], default='latency',
                        help='latency: measured CPU/GPU; simulation: include FPGA estimates; streaming: native 4x4 FPGA-local; offload: CPU compute reserved')
    execute = commands.add_parser('run', help='Select, execute and save a verified result matrix')
    execute.add_argument('size', type=int)
    execute.add_argument('--policy', choices=['latency','simulation','streaming','offload'], default='latency')
    execute.add_argument('--input', type=Path, help='Text file: N, then A and B in row-major order')
    execute.add_argument('--output', type=Path, help='Output file: N, then matrix C')
    args = parser.parse_args()
    try:
        if args.command == 'build':
            build(args.root)
            return 0
        if args.command == 'run':
            return run_workload(args.root.resolve(), args.size, args.policy, args.input, args.output)
        return select(args.root, args.size, args.policy)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print(f'ERROR: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
