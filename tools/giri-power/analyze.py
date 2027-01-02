#!/usr/bin/env python3
"""Parse giri-power key=value result, compute derived metrics, write JSON, print summary."""
import argparse, json, os, sys, time

def parse_kv(path):
    d = {}
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or '=' not in line:
                continue
            k, v = line.split('=', 1)
            d[k.strip()] = v.strip()
    return d

def num(d, key, default=0):
    try:
        return int(float(d.get(key, default)))
    except Exception:
        return default

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--input', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--mode', required=True)
    ap.add_argument('--label', default='')
    ap.add_argument('--threshold-w', type=float, default=0.0)
    ap.add_argument('--warn-w', type=float, default=0.0)
    ap.add_argument('--min-s0-ratio', type=float, default=0.98)
    ap.add_argument('--metadata', default='{}')
    args = ap.parse_args()
    raw = parse_kv(args.input)
    meta = {}
    try: meta = json.loads(args.metadata)
    except Exception: meta = {}
    dt = num(raw, 't1') - num(raw, 't0')
    de_wh = (num(raw, 'pre_energy_uwh') - num(raw, 'post_energy_uwh')) / 1e6
    avg_w = (de_wh * 3600.0 / dt) if dt > 0 else 0.0
    ds0 = num(raw, 'post_s0_us') - num(raw, 'pre_s0_us')
    dpc10 = num(raw, 'post_pc10_us') - num(raw, 'pre_pc10_us')
    s0_ratio = (ds0 / 1e6 / dt) if dt > 0 else 0.0
    pc10_ratio = (dpc10 / 1e6 / dt) if dt > 0 else 0.0
    rapl_w = None
    if 'pre_rapl_uj' in raw and 'post_rapl_uj' in raw:
        dr = num(raw, 'post_rapl_uj') - num(raw, 'pre_rapl_uj')
        if dr < 0: dr += 65536
        rapl_w = (dr / 1e6 / dt) if dt > 0 else 0.0
    derived = {
        'dt_s': dt,
        'delta_wh': round(de_wh, 5),
        'avg_w': round(avg_w, 4),
        'slp_s0_s': round(ds0 / 1e6, 3),
        'slp_s0_ratio': round(s0_ratio, 5),
        'pc10_s': round(dpc10 / 1e6, 3),
        'pc10_ratio': round(pc10_ratio, 5),
        'rapl_w': round(rapl_w, 4) if rapl_w is not None else None,
        'projected_7d_retained_pct': (round(100.0 - avg_w * 168.0 / 52.36 * 100.0, 1) if args.mode == 'sleep' and dt >= 300 else None),
        'capacity_start': raw.get('pre_capacity'),
        'capacity_end': raw.get('post_capacity'),
    }
    checks = {}
    warnings = []
    if args.mode == 'sleep':
        dur = num(raw, 'duration')
        if dur < 300:
            checks['s0ix_asserted'] = (ds0 > 0 and s0_ratio >= 0.5)
            checks['ac_restored'] = (raw.get('ac_restored') == '1' or raw.get('post_restore_ac') == '1')
            checks['capacity_safe'] = (num(raw, 'post_capacity') >= 20)
        else:
            checks['s0ix_ratio'] = (s0_ratio >= args.min_s0_ratio)
            checks['avg_power'] = (avg_w <= (args.threshold_w or 0.249))
            checks['ac_restored'] = (raw.get('ac_restored') == '1')
            checks['capacity_safe'] = (num(raw, 'post_capacity') >= 20)
    else:
        if args.threshold_w > 0:
            checks['avg_power'] = (avg_w <= args.threshold_w)
        if args.warn_w > 0 and avg_w > args.warn_w:
            warnings.append(f"avg power {avg_w:.2f}W above target {args.warn_w:.1f}W")
        for k in ('expect_width',):
            if k in meta:
                checks['video_width'] = (str(meta.get('video_width')) == str(meta[k]))
        if 'dropped_frames' in meta:
            checks['no_dropped_frames'] = (int(meta['dropped_frames']) == 0)
    passed = all(bool(v) for v in checks.values())
    result = {
        'tool': 'giri-power',
        'timestamp': time.strftime('%Y-%m-%dT%H:%M:%S%z'),
        'mode': args.mode,
        'label': args.label,
        'passed': passed,
        'raw': raw,
        'derived': derived,
        'checks': {k: bool(v) for k, v in checks.items()},
        'warnings': warnings,
        'metadata': meta,
    }
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, 'w') as f:
        json.dump(result, f, indent=2, sort_keys=True)
    print(f"RESULT {args.label or args.mode}: {'PASS' if passed else 'FAIL'}")
    print(f"  dt={dt}s delta_wh={de_wh:.3f} avg={avg_w:.3f}W rapl={derived['rapl_w']} slp_s0={derived['slp_s0_s']}s ({s0_ratio*100:.2f}%) pc10={derived['pc10_s']}s ({pc10_ratio*100:.2f}%) cap={derived['capacity_start']}->{derived['capacity_end']}")
    if args.mode == 'sleep':
        if derived['projected_7d_retained_pct'] is not None:
            print(f"  7d_projection_retained={derived['projected_7d_retained_pct']}%")
        print(f"  checks={checks}")
    for w in warnings:
        print(f"  WARN: {w}")
    print(f"  saved: {args.out}")
    sys.exit(0 if passed else 1)

if __name__ == '__main__':
    main()
