#!/usr/bin/env python3
"""Append N3 pairwise coupling experiments to an existing run."""
import copy
import json

from gen_n3_jobs import N3, OUT_DIR, ROOT, SCENARIOS

PAIRS = (
    ("same_path", "frac_awgn_mf_input_F1", "frac_awgn_mf_product_F4"),
    ("same_path", "frac_awgn_finger_input_F1", "frac_awgn_finger_despread_F1"),
    ("same_path", "frac_qs27_rake_acc_F1", "frac_qs27_rake_shift_F4"),
    ("same_path", "frac_qs27_mf_out_F1", "frac_qs27_finger_despread_F1"),
    ("pilot_traffic", "frac_qs27_pilot_hHat_F5", "frac_qs27_rake_sym_F4"),
    ("pilot_traffic", "frac_qs27_pilot_hHat_F5", "frac_qs27_rake_soft_F8"),
    ("front_back", "nonlin_adc_W3_F1_P1p0", "frac_awgn_mf_out_F1"),
    ("front_back", "nonlin_adc_W4_F2_P2p0", "frac_awgn_rake_soft_F7"),
    ("front_back", "nonlin_vit_q4_sh7_mw14", "frac_awgn_rake_soft_F7"),
    ("decision_datapath", "dec_srch_tight_qs27", "frac_qs27_mf_out_F1"),
    ("decision_datapath", "dec_agc_tight_awgn", "nonlin_adc_W4_F1_P1p0"),
)


def add_pairs(manifest):
    if "pairs" in manifest:
        return
    jobs = manifest["jobs"]
    by_id = {job["id"]: job for job in jobs}
    base = json.loads((ROOT / "hardware/link/widths/wide_f1.json").read_text())
    old = json.loads((OUT_DIR / "n2_manifest.json").read_text())
    old_jobs = {job["id"]: job for job in old["jobs"]}
    references = {job["scenario"]: job for job in jobs if job["group"] == "ref"}
    pairs = []
    for i, (category, a, b) in enumerate(PAIRS, 1):
        scenario = old_jobs[a]["scenario"]
        assert scenario == old_jobs[b]["scenario"]
        ref = references[scenario]
        target = 55 if scenario == SCENARIOS[0] else 14
        jointly_narrowed = copy.deepcopy(base)
        for case in (a, b):
            if case not in by_id:
                source = old_jobs[case]
                job = dict(id=case, group="pair_single", scenario=scenario, replay=False,
                           table_path=source["table_path"], shards=target, ebno_db=ref["ebno_db"])
                by_id[case] = job
                jobs.append(job)
            job = by_id[case]
            job["shards"] = max(job["shards"], target)
            width = json.loads((ROOT / job["table_path"]).read_text())
            for section in ("nodes", "agc", "vit"):
                for key, value in width[section].items():
                    if value != base[section][key]:
                        assert jointly_narrowed[section][key] == base[section][key], (a, b, section, key)
                        jointly_narrowed[section][key] = value
        name = f"n3_pair_{i:02d}"
        jointly_narrowed["name"] = name
        jointly_narrowed["description"] = f"N3 paired narrowing of {a} and {b}"
        path = N3 / "tables" / f"{name}.json"
        path.write_text(json.dumps(jointly_narrowed, indent=2) + "\n")
        jobs.append(dict(id=name, group="pair_joint", scenario=scenario, replay=False,
                         table_path=str(path.relative_to(ROOT)), shards=target, ebno_db=ref["ebno_db"]))
        ref["shards"] = max(ref["shards"], target)
        pairs.append(dict(id=name, category=category, legs=[a, b]))
    manifest["pairs"] = pairs


def add_soft_diagnostics(manifest):
    """Reverse one pilot setting to locate the residual on the AWGN holdout."""
    jobs = manifest["jobs"]
    by_id = {job["id"]: job for job in jobs}
    base = json.loads((ROOT / "hardware/link/widths/wide_f1.json").read_text())
    for design, node in ((6, "pilot.hHat"), (6, "pilot.sym"), (12, "pilot.hHat")):
        pair_id = f"n3_add_{design:02d}_{SCENARIOS[0]}"
        identifier = f"n3_probe_awgn_{node.replace('.', '_')}_{design:02d}"
        if identifier in by_id:
            continue
        nominal = by_id[pair_id]
        table = json.loads((ROOT / nominal["table_path"]).read_text())
        table["name"] = identifier
        if node == "pilot.sym":
            for staged_node in ("pilot.sym", "pilot.maAcc"):
                width, fraction = table["nodes"][staged_node]
                table["nodes"][staged_node] = [width + 4 - fraction, 4]
        else:
            table["nodes"][node] = base["nodes"][node]
        path = N3 / "tables" / f"{identifier}.json"
        path.write_text(json.dumps(table, indent=2) + "\n")
        jobs.append(dict(id=identifier, group="probe", scenario=SCENARIOS[0], replay=False,
                         table_path=str(path.relative_to(ROOT)), shards=5,
                         ebno_db=nominal["ebno_db"], pair_id=pair_id))


def main():
    path = N3 / "manifest.json"
    manifest = json.loads(path.read_text())
    add_pairs(manifest)
    add_soft_diagnostics(manifest)
    temp = path.with_suffix(".pairs.tmp")
    temp.write_text(json.dumps(manifest, indent=2) + "\n")
    temp.replace(path)
    print(f"{len(manifest['pairs'])} N3 coupling pairs registered")


if __name__ == "__main__":
    main()
