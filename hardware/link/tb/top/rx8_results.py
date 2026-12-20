"""Cross-check counts and collect key metrics from the RX8 runs."""
import csv
import hashlib
import json
import re
import shutil

from regression import ROOT, RTL, LOW_CASES

WORK = ROOT / "results/link-rx8"
LOGS = WORK / "logs"


def load(path):
    return json.loads(path.read_text())


def store(name, data):
    (WORK / (name + ".json")).write_text(json.dumps(data, indent=2) + "\n")


def references():
    ref = WORK / "reference"
    ref.mkdir(exist_ok=True)
    for path in ("link-8bit/hardware/area40/synth/area.json", "link-8bit/hardware/area40/synth/stat.json",
                 "link-timing/s3/s2-place.log"):
        shutil.copy(ROOT / "results" / path, ref)
    hashes = {}
    for name, path in [("final_rx", "link-timing/s2"), ("wide_f1", "link-rtl/top/regression/wide_f1"),
                       ("bisect_best", "link-verify/round2/rtl/bisect_best")]:
        old = (ROOT / "results" / path / "link_width_pkg.svh").read_bytes()
        for mode in ("sram22", "dff"):
            assert old == (WORK / "reg" / mode / name / name / "link_width_pkg.svh").read_bytes()
        hashes[name] = hashlib.sha256(old).hexdigest()
    store("legacy_headers", hashes)


def compare_s2():
    old = ROOT / "results/link-timing/s2"
    new = WORK / "final_rx"
    assert load(old / "stat.json")["modules"] == load(new / "stat.json")["modules"]
    a, b = [load(path / "mapped.json")["modules"]["rx_top"] for path in (old, new)]
    assert a["ports"] == b["ports"]
    delta = {}
    for key in ["cells", "netnames"]:
        left, right = a[key], b[key]
        for item in [left, right]:
            for obj in item.values():
                obj.get("attributes", {}).pop("src", None)
        diff = set(left) ^ set(right)
        assert all(left[n] == right[n] for n in set(left) & set(right))
        delta[key] = dict(count=len(left), renamed=len(diff) // 2)
        # Yosys embeds source line numbers in function and temporary wire names.
        def normalized(item):
            return sorted(re.sub(r"\.sv:\d+\$", ".sv$", json.dumps([n, item[n]], sort_keys=True))
                          for n in diff if n in item)
        assert normalized(left) == normalized(right)
    assert delta["cells"]["renamed"] == 0
    store("s2_comparison", dict(stat_equal=True, ports_equal=True, excluding_src=delta))


def collect_area():
    report = {}
    for name in ("final_rx", "rx8_base", "final_rx_lr", "final_rx8", "no_pipe_final_rx_lr", "no_pipe_final_rx8"):
        folder = WORK / name
        manifest = load(folder / "manifest.json")
        if not name.startswith("no_pipe"):
            for fn, sha in manifest["rtl_sha256"].items():
                assert hashlib.sha256((RTL / fn).read_bytes()).hexdigest() == sha
        audit = load(folder / "netlist_audit.json")
        data = load(folder / "mapped.json")["modules"]["rx_top"]
        area = sum(entry["area_um2"] for entry in audit["macro_instances"].values())
        assert len(audit["macro_instances"]) == 2
        pipeline = {}
        for signal in ("u_mrc.held_q9", "u_mrc.held_valid", "u_mrc.bypass", "u_viterbi.low_rate"):
            if signal in data["netnames"]:
                pipeline[signal] = data["netnames"][signal]["bits"]
        ff = {cell["connections"]["Q"][0] for cell in data["cells"].values() if "dfxtp" in cell["type"]}
        assert all(set(bits) <= ff for bits in pipeline.values())
        timing = {}
        for row in csv.DictReader((folder / "electrical.tsv").read_text().splitlines(), delimiter="\t"):
            corner = row.pop("corner")
            with (folder / corner / "metrics.tsv").open() as stream:
                paths = list(csv.DictReader(stream, delimiter="\t"))
            timing[corner] = {p["type"]: float(p["wns_ns"]) for p in paths}
            timing[corner].update({k: int(v) for k, v in row.items()})
            if not name.startswith("no_pipe"):
                assert all(int(p["violating_endpoints"]) == 0 for p in paths)
                assert all(int(v) == 0 for v in row.values())
        report[name] = dict(cells=audit["cell_count"], ff=audit["cell_types"]["sky130_fd_sc_hd__dfxtp_1"],
                            standard=audit["standard_cell_area_um2"], macro=area, total=audit["total_area_um2"],
                            pipeline=pipeline, timing=timing)
    store("areas", report)


def step():
    data = {}
    for rate in (4800, 2400):
        cand, wide = [load(WORK / f"step_{t}_{rate}.json") for t in ("final_rx8", "wide_f1")]
        for channel, rec in cand.items():
            w = wide[channel]
            assert rec["locked_frames"] == w["locked_frames"] == 53
            error = [a - rec["baseline_gain_db"] + b for a, b in
                     zip(rec["settled_gain_db"], rec["transition_power_db"])]
            latency = [a-b for a, b in zip(rec["settling_ms"], w["settling_ms"])]
            assert len(error) == 4 and max(map(abs, error)) <= 1 and max(latency) <= 5
            paths = {}
            for name, run in [("final_rx8", rec), ("wide_f1", w)]:
                observed = [[delay for delay, on in zip(ds, flags) if on]
                            for ds, flags in zip(run["delays"], run["active"])]
                assert len(observed) == run["frames"] and all(observed)
                paths[name] = {str(d): observed.count(d) for d in observed}
            data[f"{rate}_{channel}"] = dict(error_db=error, latency_delta_ms=latency,
                                             active_delays=paths, passed=True)
    store("step_check", data)


def clipping():
    rows = []
    for table in ("final_rx8", "final_rx_lr"):
        for case in LOW_CASES:
            folder = WORK / "vectors" / table / case
            a = list(map(int, (folder / "mrc.txt").read_text().split()))
            b = [int(line.split()[0]) for line in (folder / "vit.txt").read_text().splitlines()]
            rep = 9600 // int(case.split("_")[1])
            assert len(a) == len(b)*rep == 5*384
            deint = [0]*len(a)
            for k, val in enumerate(a):
                col = int(format(k % 384 // 6, "06b")[::-1], 2)
                deint[384*(k//384) + 64*(k % 6) + col] = val
            raw = [(sum(deint[k:k+rep])*5 + 4)//8 for k in range(0, len(a), rep)]
            assert [max(-16, min(15, v)) for v in raw] == b
            clipped = sum(v < -16 or v > 15 for v in raw)
            assert clipped > 0
            rows.append([table, case, len(b), clipped, 192//rep - 45])
    with (WORK / "clipping.csv").open("w") as stream:
        writer = csv.writer(stream)
        writer.writerow(["table", "case", "combined", "clipped", "steps_beyond_depth"])
        writer.writerows(rows)


def regressions():
    report = {}
    for mode in ("sram22", "dff"):
        for name, count in [("final_rx", 15), ("final_rx8", 23), ("final_rx_lr", 8),
                            ("wide_f1", 1), ("bisect_best", 2)]:
            path = WORK / "reg" / mode / name
            with (path / "summary.csv").open() as stream:
                rows = list(csv.DictReader(stream))
            assert len(rows) == count and all(row["status"] == "PASS" for row in rows)
            positive = [row for row in rows if not row["case"].endswith("negative")]
            fields = ("max_decision_clocks", "max_pilot_cycles", "max_decoder_cycles", "max_decode_after_load")
            data = {field: max(int(row[field]) for row in positive) for field in fields}
            data["passed"] = len(rows)
            normal = [row for row in positive if row["simulator"] == "verilator"]
            for field in ("mf_samples", "energy_pairs", "vit_codes", "decoded_bits", "done_frames"):
                data[field] = sum(int(row[field]) for row in normal)
            for rate in (4800, 2400):
                low = [row for row in normal if row["case"].startswith(f"low_{rate}_")]
                if low:
                    assert len(low) == 4 and all(int(row["vit_rail_codes"]) > 0 for row in low)
                    data[str(rate)] = max(int(row["max_decoder_cycles"]) for row in low)
            report[f"{mode}_{name}"] = data
    store("regression", report)


def placement(name, folder):
    text = (LOGS / (name + ".log")).read_text()
    wns = list(map(float, re.findall(r"worst slack ([-.\d]+)", text)))
    areas = list(map(int, re.findall(r"Design area (\d+)", text)))
    assert len(wns) == 4 and len(areas) == 2
    results = {}
    for index, file in enumerate(["electrical.rpt", "repaired.rpt"]):
        counts = {"max slew": 0, "max capacitance": 0}
        for line in (WORK / folder / file).read_text().splitlines():
            if line in counts:
                kind = line
            if "VIOLATED" in line:
                counts[kind] += 1
        results[file] = dict(area=areas[index], setup=wns[2*index], hold=wns[2*index+1], pins=counts)
    return results


if __name__ == "__main__":
    references()
    compare_s2()
    step()
    clipping()
    collect_area()
    regressions()
    for name in ("frontend", "search", "rake", "vit"):
        assert (LOGS / f"unit-{name}.log").read_text().strip().endswith("PASSED")
    for name in ("final_rx8", "final_rx_lr", "wide_f1", "final_rx", "bisect_best"):
        for stage in ("gold", "check"):
            assert (LOGS / f"{stage}-{name}.log").read_text().count(f"PASS,{stage},{name},") == 12
    assert (LOGS / "replay-codes.log").read_text().count("PASS,") == 60
    assert (LOGS / "directed.log").read_text().count("PASS ") == 8
    assert (LOGS / "invalid-model.log").read_text().count("PASS,") == len(load(WORK / "width/invalid.json"))
    assert "PASS,AGC,Searcher" in (WORK / "agc-smoke/log").read_text()
    equiv = (LOGS / "equiv.log").read_text()
    assert "mapped netlist: Networks are equivalent" in equiv and equiv.count("NOT EQUIVALENT") >= 8
    store("layout", {name: placement(name, folder) for name, folder in
                     [("place", "placement"), ("margin10", "margin10")]})
    audit = WORK / "placement_audit"
    assert (audit / "placed.def").read_bytes() == (WORK / "placement/placed.def").read_bytes()
    store("layout_delay_rows", {stage: len(re.findall("^clk ", (audit / f"{stage}.rpt").read_text(), re.M))
                                for stage in ("before", "after")})
    print("PASS RX8 reports")
