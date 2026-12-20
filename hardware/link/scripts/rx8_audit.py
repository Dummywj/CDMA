"""Check the elaborated RX8 datapaths and record unrounded arithmetic separately."""
import copy
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET

from gen_width_pkg import generate_svh

LINK = Path(__file__).resolve().parents[1]
RTL = LINK / "rtl"
OUT = LINK.parents[1] / "results/link-rx8/width"

# One representative per node, with hierarchical names after elaboration.
NODES = {
    "adc.out": "adc_i",
    "agc.detector": "u_agc.adc_det_i", "agc.sq": "u_agc.power", "agc.acc": "u_agc.energy",
    "agc.threshLo": "u_agc.THRESH_LO", "agc.threshHi": "u_agc.THRESH_HI",
    "mf.input": "u_mf.input_i", "mf.coef": "u_mf.coef", "mf.product": "u_mf.product_i",
    "mf.acc": "u_mf.acc_i", "mf.out": "u_mf.result_i",
    "search.input": "u_search.input_re", "search.despread": "u_search.des_re",
    "search.cohAcc": "u_search.coh_re_ram", "search.cohScaled": "u_search.scl_re",
    "search.sq": "u_search.sq_value", "search.instEnergy": "u_search.inst_energy",
    "search.iirDiff": "u_search.iir_diff", "search.iirStep": "u_search.iir_step",
    "search.avgEnergy": "u_search.avg_energy", "search.floorSum": "u_search.floor_sum",
    "finger.input": "u_fingers.in_i", "finger.despread": "u_fingers.des_i",
    "pilot.acc": "u_fingers.pil_sum_i", "pilot.shift": "u_fingers.pil_shift",
    "pilot.scaleCoef": "u_fingers.mul_coef", "pilot.sym": "u_fingers.pil_scaled",
    "pilot.maAcc": "u_ma.sum_i", "pilot.hHat": "u_ma.scaled_i",
    "rake.acc": "u_fingers.rk_sum_i", "rake.shift": "u_fingers.rk_shift",
    "rake.scaleCoef": "u_fingers.rk_coef", "rake.sym": "u_fingers.rk_scaled",
    "rake.weighted": "u_mrc.weighted", "rake.mrc": "u_mrc.mrc_acc",
    "rake.repAcc": "u_mrc.rep_acc", "rake.soft": "u_mrc.soft_out",
}


def audit(cfg, sram):
    out = OUT / ("sram22" if sram else "dff")
    out.mkdir(parents=True, exist_ok=True)
    header = generate_svh(cfg)
    (out / "link_width_pkg.svh").write_text(header)
    xml = out / "widths.xml"
    subprocess.run(["verilator", "--xml-only", "--xml-output", xml, "--Mdir", out / "obj",
                    "--top-module", "rx_top", *(["-DLINK_SRAM22"] if sram else []),
                    f"-I{out}", f"-I{RTL}", *sorted(RTL.glob("*.sv"))], check=True)
    tree = ET.parse(xml)
    types = {v.get("id"): v for v in tree.find(".//typetable")}
    modules = {m.get("name"): m for m in tree.iter("module")}
    widths, params, wide, quant = {}, {}, {}, {}
    for cell in tree.iter("cell"):
        prefix = cell.get("hier").removeprefix("rx_top").lstrip(".")
        module = modules[cell.get("submodname")]
        for var in module.iter("var"):
            key = (prefix + "." if prefix else "") + var.get("name")
            if var.get("name").startswith("__"):
                continue
            dtype = types[var.get("dtype_id")]
            while "sub_dtype_id" in dtype.attrib:
                dtype = types[dtype.get("sub_dtype_id")]
            w = 1 + int(dtype.get("left", 0)) - int(dtype.get("right", 0))
            widths[key] = w
            if var.get("param") or var.get("localparam"):
                value = var.find("const")
                if value is not None and re.search("h[0-9a-f]+$", value.get("name")):
                    params[key] = int(value.get("name").split("h")[-1], 16)
            elif w > 8 and dtype.get("signed") and not var.get("dir"):
                wide[key] = w
        if cell.get("submodname").startswith("fx_quant_s"):
            quant[prefix] = {key: params[prefix + "." + key] for key in
                             ("IN_W", "IN_F", "OUT_W", "OUT_F", "RAW_W")}
    assert cfg["nodes"].keys() == NODES.keys() and len(NODES) == 37
    nodes = {}
    for name, key in NODES.items():
        width = widths[key]
        assert width == cfg["nodes"][name][0] <= 8, (key, width)
        nodes[name] = dict(width=width, signal=key)
    v = "u_viterbi."
    vit = {name: widths[v + name] for name in (
        "soft_code neg_soft centered signed_code symbol_a symbol_b bm_next branch_metric "
        "cost_even cost_odd stored_even stored_odd min_metric compare_metric sum_even sum_odd "
        "metric_even metric_odd acs_metric raw_metric normalized_metric depth trace_left"
    ).split()}
    assert max(vit.values()) <= 8
    for field, name in [("q", "soft_code"), ("branchWidth", "branch_metric"), ("metricWidth", "acs_metric")]:
        assert vit[name] == cfg["vit"][field]
    assert vit["sum_even"] == params[v + "PATH_SUM_W"]
    assert params[v + "USE_UNIFIED_SRAM"] == int(sram)
    assert params[v + "PHYSICAL_ROWS"] == cfg["receiver"]["lowRateDepth"]
    if not sram:
        dtype = types[modules["rx_viterbi"].find(".//var[@name='surv_ram']").get("dtype_id")]
        hi = int(dtype.find("range")[-1].get("name").split("h")[-1], 16)
        assert hi + 1 == params[v + "PHYSICAL_ROWS"] * 256
    prefix = "u_agc.u_segment."
    extra = {prefix + name: widths[prefix + name] for name in ("partial", "next_partial", "increment")}
    for name in ("rep_next", "sum_q9", "held_q9", "mix_q10", "combined_soft"):
        extra["u_mrc." + name] = widths["u_mrc." + name]
    assert max(extra.values()) <= 8
    subset = {k: val for k, val in params.items() if k.startswith((v, "u_agc.", "u_search."))
              and k.count(".") == 1}
    data = dict(nodes=nodes, vit=vit, extra=extra, constants=subset, wide_signed=wide, quantizers=quant)
    (out / "audit.json").write_text(json.dumps(data, indent=2) + "\n")
    print("PASS", out.name, len(nodes), "nodes", len(quant), "quantizers")


def check_rejections(cfg):
    errors = {}
    bad_dir = OUT / "invalid"
    bad_dir.mkdir(exist_ok=True)
    for section, field, value in [
            ("receiver", "lowRateDepth", 46), ("receiver", "agcSegmentSamples", 3),
            ("receiver", "searchCoherentChips", 96), ("receiver", "searchSegments", 193),
            ("receiver", "fingerRoundEven", 1), ("receiver", "unknown", True),
            ("nodes", "rake.repAcc", [8, 11]), ("nodes", "rake.soft", [5, 8]),
            ("agc", "blockSamples", 0), ("vit", "depth", 41), ("vit", "q", 5), ("vit", "metricWidth", 8)]:
        bad = copy.deepcopy(cfg)
        bad[section][field] = value
        try:
            generate_svh(bad)
        except ValueError as exc:
            errors[field] = str(exc)
            (bad_dir / f"{field}.json").write_text(json.dumps(bad) + "\n")
        else:
            raise AssertionError(field)
    (OUT / "invalid.json").write_text(json.dumps(errors, indent=2) + "\n")
    print("PASS", len(errors), "invalid options rejected")


if __name__ == "__main__":
    table = json.loads((LINK / "widths/final_rx8.json").read_text())
    for mode in (True, False):
        audit(table, mode)
    check_rejections(table)
