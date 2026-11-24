#!/usr/bin/env python3
"""Paired loss of cand_v2 full-run shards against the float reference shards.

The N3 manifest / refitted AWGN curve is not available, so paired_loss is
called with curve=None: the AWGN CI covers pairing/sampling only and excludes
the uncertainty of the AWGN reference curve itself.
"""
import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "hardware" / "link" / "noise"))

from gen_n3_jobs import SCENARIOS  # noqa: E402
from link_noise_model import _load_params  # noqa: E402
from summarize_n3 import paired_loss  # noqa: E402

SEARCH = ROOT / "results/link-search/claude_free"
FLOAT = ROOT / "results/link-verify/shards"


def read_dir(path):
    return {int(p.stem): json.loads(p.read_text()) for p in sorted(path.glob("*.json"))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--name", default="cand_v2",
                        help="candidate name; shards in <name>_full/shards/<name>_9600_<scenario>")
    parser.add_argument("--output", type=Path, default=None)
    args = parser.parse_args()
    cand = SEARCH / f"{args.name}_full" / "shards"
    if args.output is None:
        args.output = cand.parent / "summary.json"
    params = _load_params()
    rows = {}
    for scenario in SCENARIOS:
        new = read_dir(cand / f"{args.name}_9600_{scenario}")
        ref = read_dir(FLOAT / f"float_9600_{scenario}")
        missing = sorted(ref.keys() - new.keys())
        stats = paired_loss(new, ref, scenario, params, curve=None)
        rows[scenario] = dict(new_shards=len(new), ref_shards=len(ref),
                              missing=missing, **(stats or {}))
        if stats is None:
            print(f"{scenario:10s} no paired shards (new={len(new)} ref={len(ref)})")
            continue
        print(f"{scenario:10s} shards {stats['shards']:3d}/{len(ref):3d} "
              f"ref_ber {stats['ref_ber']:.3e} new_ber {stats['new_ber']:.3e} "
              f"loss {stats['measured_db']:+.4f} dB "
              f"CI [{stats['ci_lo']:+.4f}, {stats['ci_hi']:+.4f}] "
              f"(+/-{stats['ci_half_db']:.4f})")
    rows["_note"] = "curve=None: AWGN CI excludes reference-curve uncertainty"
    args.output.write_text(json.dumps(rows, indent=2, default=str) + "\n")
    out = args.output.resolve()
    print(f"wrote {out.relative_to(ROOT) if out.is_relative_to(ROOT) else out}")


if __name__ == "__main__":
    main()
