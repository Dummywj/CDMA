#!/usr/bin/env python3
"""Summarize paired N3 results, including completion and acceptance gates."""
import argparse
import bisect
import csv
import json
import math
from functools import partial
from statistics import mean, variance

from gen_n3_jobs import N3, ROOT, SCENARIOS
from link_noise_model import _load_params, evaluate_noise_model
from n3_pair_stats import combine, interactions, samples


def read_shards(identifier):
    return {int(path.stem): json.loads(path.read_text())
            for path in sorted((N3 / "shards" / identifier).glob("*.json"))}


def awgn_inverse(ber, params):
    """Return the interpolated reference Eb/N0 and derivative with respect to BER."""
    curve = params["awgn_ber_curve"]
    log_ber = math.log(max(1e-9, ber))
    neg_log = [-value for value in params["_log_ber"]]
    ebno = curve["ebno_db"]
    pos = bisect.bisect_right(neg_log, -log_ber)
    if pos == 0:
        return ebno[0], 0
    if pos == len(ebno):
        gradient = 1 / curve["hi_slope"]
    else:
        gradient = (ebno[pos] - ebno[pos - 1]) / (neg_log[pos] - neg_log[pos - 1])
    return ebno[pos - 1] + gradient * (-log_ber - neg_log[pos - 1]), -gradient / max(1e-9, ber)


def paired_loss(new, reference, scenario, params, curve=None):
    indices = sorted(new.keys() & reference.keys())
    if not indices:
        return None
    awgn = scenario == SCENARIOS[0]
    strata = [[] for _ in range(1 if awgn else 8)]
    for index in indices:
        point = new[index]
        ref = reference[index]
        assert point["bits"] == ref["bits"], (scenario, index)
        if awgn:
            # Runs use independent seeds, while frames in a run share receiver state.
            bits = sum(ref["bits"])
            strata[0].append((sum(ref["errors"]) / bits, sum(point["errors"]) / bits))
        else:
            assert point["stratum"] == ref["stratum"], (scenario, index)
            assert point["weights"] == ref["weights"], (scenario, index)
            for group, n, r, bits in zip(ref["stratum"], point["errors"],
                                          ref["errors"], ref["bits"], strict=True):
                strata[group - 1].append((r / bits, n / bits))

    weights = [1] if awgn else reference[indices[0]]["weights"]
    r_ber, n_ber = [sum(weight * mean(pair[k] for pair in pairs)
                        for weight, pairs in zip(weights, strata, strict=True))
                    for k in range(2)]
    if awgn:
        r_db, r_deriv = awgn_inverse(r_ber, params)
        n_db, n_deriv = awgn_inverse(n_ber, params)
        loss = r_db - n_db
    else:
        slope = params["operating_points"]["qs_slope_per_db"]
        loss = math.log(max(n_ber, 1e-9) / max(r_ber, 1e-9)) / slope
        r_deriv = -1 / (max(r_ber, 1e-9) * slope)
        n_deriv = -1 / (max(n_ber, 1e-9) * slope)
    # The paired influence scores keep cross-table covariance in the CI.
    if all(len(pairs) >= 2 for pairs in strata) and min(r_ber, n_ber) > 0:
        ci_var = sum(weight ** 2 * variance(r_deriv * r - n_deriv * n for r, n in pairs)
                     / len(pairs) for weight, pairs in zip(weights, strata, strict=True))
        half_width = 1.95996398454 * math.sqrt(ci_var)
    else:
        half_width = math.inf
    full_half_width = half_width
    curve_half_width = 0.0
    if awgn and curve is not None and math.isfinite(half_width):
        count = len(indices)
        denominator = math.sqrt(count * (count - 1))
        influences = {index: (r_deriv * (r - r_ber) - n_deriv * (n - n_ber)) / denominator
                      for index, (r, n) in zip(indices, strata[0], strict=True)}
        curve_scores = {}
        for lower, upper, scores, step in curve:
            up = awgn_inverse(r_ber, upper)[0] - awgn_inverse(n_ber, upper)[0]
            down = awgn_inverse(r_ber, lower)[0] - awgn_inverse(n_ber, lower)[0]
            derivative = (up - down) / (2 * step)
            for index, score in scores.items():
                curve_scores[index] = curve_scores.get(index, 0) + derivative * score
        for index, score in curve_scores.items():
            influences[index] = influences.get(index, 0) + score
        curve_half_width = 1.95996398454 * math.sqrt(sum(score ** 2 for score in curve_scores.values()))
        full_half_width = 1.95996398454 * math.sqrt(sum(score ** 2 for score in influences.values()))
    report_shards = len(indices)
    size = report_shards * len(reference[indices[0]]["bits"])
    return dict(size=size, shards=report_shards, ref_ber=r_ber, new_ber=n_ber,
                measured_db=loss, ci_lo=loss - full_half_width, ci_hi=loss + full_half_width,
                ci_half_db=full_half_width, ci_half_fixed_curve_db=half_width,
                ci_half_curve_only_db=curve_half_width)


def fitted_row(job, result, table):
    if result is None:
        return None
    stats = evaluate_noise_model(table)
    pred = stats["scenarios"][job["scenario"]]["total_loss_db"]
    signed = pred - result["measured_db"]
    tolerance = max(0.05, 0.25 * result["measured_db"])
    return dict(id=job["id"], group=job["group"], scenario=job["scenario"],
                target_shards=job["shards"], **result, predicted_db=pred,
                signed_error_db=signed, tolerance_db=tolerance,
                passes=abs(signed) <= tolerance,
                precise=result["ci_half_db"] <= 0.05,
                feasible=stats["feasible"])


def summarize_reference_curve(manifest, refs):
    rows = []
    paired = {}
    for job in manifest["jobs"]:
        if job["group"] not in ("ref", "curve") or job["scenario"] != SCENARIOS[0]:
            continue
        data = refs[SCENARIOS[0]] if job["group"] == "ref" else read_shards(job["id"])
        if not data:
            continue
        if job["group"] == "curve":
            paired[job["ebno_db"]] = {index: sum(shard["errors"]) / sum(shard["bits"])
                                     for index, shard in data.items()}
        errors = sum(sum(shard["errors"]) for shard in data.values())
        bits = sum(sum(shard["bits"]) for shard in data.values())
        rows.append(dict(ebno_db=job["ebno_db"], shards=len(data), target_shards=job["shards"],
                         bits=bits, errors=errors, ber=errors / bits))
    if rows:
        rows.sort(key=lambda row: row["ebno_db"])
        with (N3 / "awgn_reference_curve.csv").open("w") as file:
            writer = csv.DictWriter(file, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
    return rows, paired


def with_n3_awgn_curve(params, curve_rows):
    """Replace the crossing neighborhood with the wide N3 measurements."""
    anchors = [row for row in curve_rows if row["ebno_db"] != 2.512]
    if len(anchors) != 3 or any(row["shards"] < 24 for row in anchors):
        raise ValueError("The N3 wide AWGN curve requires the first 24 shards at all three side points")
    curve = params["awgn_ber_curve"]
    old_db = curve["ebno_db"]
    old_log = params["_log_ber"]
    first, last = anchors[0], anchors[-1]

    def offset(ref):
        db = ref["ebno_db"]
        i = bisect.bisect_right(old_db, db) - 1
        fraction = (db - old_db[i]) / (old_db[i + 1] - old_db[i])
        old_anchor = (1 - fraction) * old_log[i] + fraction * old_log[i + 1]
        return math.log(ref["ber"]) - old_anchor

    low_offset = offset(first)
    high_offset = offset(last)
    points = [(db, min(math.log(0.5), log_ber + low_offset))
              for db, log_ber in zip(old_db, old_log, strict=True) if db < first["ebno_db"]]
    points.extend((ref["ebno_db"], math.log(ref["ber"])) for ref in anchors)
    points.extend((db, log_ber + high_offset)
                  for db, log_ber in zip(old_db, old_log, strict=True) if db > last["ebno_db"])
    db, log_ber = map(list, zip(*points, strict=True))
    return params | {"awgn_ber_curve": curve | {"ebno_db": db}, "_log_ber": log_ber}


def awgn_curve_influences(params, rows, paired):
    """Differentiate the interpolant and retain the overlap of receiver seeds."""
    derivatives = []
    for index, row in enumerate(rows):
        if row["ebno_db"] not in paired:
            continue
        ber = row["ber"]
        step = ber * 0.001
        lower = with_n3_awgn_curve(params, rows[:index] + [row | {"ber": ber - step}] + rows[index + 1:])
        upper = with_n3_awgn_curve(params, rows[:index] + [row | {"ber": ber + step}] + rows[index + 1:])
        data = paired[row["ebno_db"]]
        count = len(data)
        denominator = math.sqrt(count * (count - 1))
        scores = {shard: (sample - ber) / denominator for shard, sample in data.items()}
        derivatives.append((lower, upper, scores, step))
    return derivatives


def qs_inverse(ber, slope):
    return -math.log(ber) / slope, -1 / (ber * slope)


def summarize_pairs(manifest, refs, params, derivatives):
    by_id = {job["id"]: job for job in manifest["jobs"]}
    awgn_at_ber = partial(awgn_inverse, params=params)
    qs_at_ber = partial(qs_inverse, slope=params["operating_points"]["qs_slope_per_db"])
    curve = [(partial(awgn_inverse, params=lo), partial(awgn_inverse, params=hi), scores, step)
             for lo, hi, scores, step in derivatives or ()]
    rows = []
    for pair in manifest.get("pairs", ()):
        a, b = pair["legs"]
        legs = [by_id[key] for key in (a, b, pair["id"])]
        scenario = legs[-1]["scenario"]
        awgn = scenario == SCENARIOS[0]
        data = [refs[scenario]]
        for leg in legs:
            key = f"vit_{scenario}_{leg['id']}" if leg["replay"] else leg["id"]
            data.append(read_shards(key))
        count, groups, weights = samples(data, awgn)
        result = interactions(groups, weights, awgn_at_ber if awgn else qs_at_ber,
                              curve if awgn else ())
        if result is None:
            continue
        pred_a, pred_b, pred_joint = [
            evaluate_noise_model(ROOT / leg["table_path"])["scenarios"][scenario]["total_loss_db"]
            for leg in legs]
        precise = max(result[key] for key in ("a_half_db", "b_half_db", "joint_half_db",
                                              "add_interaction_half_db")) <= 0.05
        rows.append(dict(id=pair["id"], category=pair["category"], scenario=scenario,
                         leg_a=a, leg_b=b, shards=count, target_shards=legs[-1]["shards"], **result,
                         predicted_a_db=pred_a, predicted_b_db=pred_b, predicted_joint_db=pred_joint,
                         model_interaction_db=pred_joint - combine(pred_a, pred_b),
                         interaction_db=result["joint_db"] - pred_joint, precise=precise))
    return rows


def summarize(awgn_reference):
    params = _load_params()
    manifest = json.loads((N3 / "manifest.json").read_text())
    refs = {scenario: read_shards(f"n3_ref_{scenario}") for scenario in SCENARIOS}
    curve, paired = summarize_reference_curve(manifest, refs)
    derivatives = None
    if awgn_reference == "n3":
        derivatives = awgn_curve_influences(params, curve, paired)
        params = with_n3_awgn_curve(params, curve)
    base = json.loads((ROOT / "hardware/link/widths/wide_f1.json").read_text())
    rows = []
    probes = []
    for job in manifest["jobs"]:
        if job["group"] in ("ref", "vit", "curve", "pair_single", "pair_joint"):
            continue
        scenario = job["scenario"]
        data = read_shards(job["id"])
        if job["group"] == "probe":
            result = paired_loss(read_shards(job["pair_id"]), data, scenario, params, derivatives)
            if result:
                nominal = next(point for point in manifest["jobs"] if point["id"] == job["pair_id"])
                predictions = [evaluate_noise_model(ROOT / point["table_path"])["scenarios"][scenario]["total_loss_db"]
                               for point in (nominal, job)]
                probes.append(dict(id=job["id"], scenario=scenario, **result,
                                   predicted_db=predictions[0] - predictions[1]))
            continue
        reference = refs[scenario]
        if job["replay"]:
            data = read_shards(f"vit_{scenario}_{job['id']}")
        result = paired_loss(data, reference, scenario, params, derivatives)
        row = fitted_row(job, result, ROOT / job["table_path"])
        if row:
            rows.append(row)

    for scenario in SCENARIOS[:2]:
        for key, vit in manifest["vit"].items():
            if key.startswith("nonlin_vit_"):
                continue
            identifier = f"vit_{scenario}_{key}"
            data = read_shards(identifier)
            result = paired_loss(data, refs[scenario], scenario, params, derivatives)
            job = dict(id=identifier, group="vit", scenario=scenario,
                       shards=max((j["shards"] for j in manifest["jobs"]
                                   if j["group"] == "vit" and j["scenario"] == scenario)))
            row = fitted_row(job, result, base | {"vit": vit})
            if row:
                rows.append(row)
    if probes:
        with (N3 / "pilot_correlation_probes.csv").open("w") as output:
            writer = csv.DictWriter(output, fieldnames=probes[0])
            writer.writeheader()
            writer.writerows(probes)
    return rows, summarize_pairs(manifest, refs, params, derivatives)


def plot_operating_region(rows):
    import matplotlib.pyplot as plt

    fig, axes = plt.subplots(1, 3, figsize=(12, 4), sharex=True, sharey=True, layout="constrained")
    xs = [index * 0.01 for index in range(71)]
    tolerances = [max(0.05, 0.25 * x) for x in xs]
    for axis, scenario in zip(axes, SCENARIOS, strict=True):
        axis.fill_between(xs, [x - tol for x, tol in zip(xs, tolerances)],
                         [x + tol for x, tol in zip(xs, tolerances)], color="#e2eef7")
        axis.plot(xs, xs, "--", color="#3c4955")
        axis.plot(xs, [x - 0.08 for x in xs], ":", color="#a53a28")
        for row in rows:
            if row["scenario"] != scenario:
                continue
            axis.errorbar(row["measured_db"], row["predicted_db"], xerr=row["ci_half_db"],
                          fmt="o", color="#0b608c" if row["precise"] else "#8f6a27")
        axis.set(xlabel="Measured loss (dB)", title=scenario, xlim=(0, 0.7), ylim=(0, 0.7))
        axis.set_aspect("equal")
    axes[0].set_ylabel("Predicted loss (dB)")
    fig.savefig(N3 / "additivity.png", dpi=160)
    plt.close(fig)


def plot_viterbi(rows):
    import matplotlib.pyplot as plt

    vit = {row["id"]: row for row in rows if row["group"] == "vit"}
    if not vit:
        return
    figure, axes = plt.subplots(2, 2, figsize=(10, 7), layout="constrained")

    def show(axis, points, label=None, color="#0b608c"):
        samples = [(x, vit[name]) for x, name in points if name in vit]
        if not samples:
            return
        xs, data = zip(*samples, strict=True)
        axis.plot(xs, [row["predicted_db"] for row in data], "--", color=color)
        axis.errorbar(xs, [row["measured_db"] for row in data],
                      yerr=[row["ci_half_db"] for row in data],
                      color=color, fmt="o-", capsize=2, label=label)

    for (soft_axis, depth_axis), scenario in zip(axes, SCENARIOS[:2], strict=True):
        prefix = f"vit_{scenario}_"
        for q, color in zip((3, 4, 5), ("#a53a28", "#0b608c", "#457747"), strict=True):
            show(soft_axis, [(s, f"{prefix}q{q}_s{s}") for s in range(6, 10)], f"q={q}", color)
        show(depth_axis, [(d, f"{prefix}depth_{d}") for d in (32, 48, 64, 96)])
        soft_axis.set(title=scenario, xlabel="Viterbi shift", ylabel="Equivalent loss (dB)",
                      xticks=(6, 7, 8, 9))
        soft_axis.legend()
        depth_axis.set(title=scenario, xlabel="Traceback depth", ylabel="Equivalent loss (dB)",
                       xticks=(32, 48, 64, 96))
    figure.suptitle("Measured loss and 95% CI (solid) with model estimates (dashed)")
    figure.savefig(N3 / "viterbi_loss.png", dpi=160)
    plt.close(figure)


def plot_interactions(rows):
    import matplotlib.pyplot as plt

    figure, axes = plt.subplots(1, 2, figsize=(10, 5.5), sharey=True, layout="constrained")
    for axis, value, half, title in zip(
        axes,
        ("interaction_db", "add_interaction_db"),
        ("joint_half_db", "add_interaction_half_db"),
        ("Joint model error", "Departure from independent addition"),
        strict=True,
    ):
        axis.axvline(0, color="#3c4955", linewidth=0.8)
        axis.axvspan(-0.05, 0.05, color="#e2eef7")
        for index, row in enumerate(rows):
            axis.errorbar(row[value], index, xerr=row[half], fmt="o",
                          color="#0b608c" if row["precise"] else "#8f6a27")
        axis.set(title=title, xlabel="Equivalent loss difference (dB)")
    axes[0].set_yticks(range(len(rows)), [row["id"].removeprefix("n3_pair_") for row in rows])
    axes[0].set_ylabel("Node pair")
    axes[0].invert_yaxis()
    figure.savefig(N3 / "pair_interactions.png", dpi=160)
    plt.close(figure)


def extend_job_targets(rows, pairs):
    """Plan a new fixed checkpoint for completed points with wide intervals."""
    path = N3 / "manifest.json"
    manifest = json.loads(path.read_text())
    by_id = {row["id"]: row for row in rows}
    for job in manifest["jobs"]:
        if job["group"] in ("ref", "curve", "probe", "pair_single", "pair_joint"):
            continue
        scenario = job["scenario"]
        if job["group"] == "vit":
            prefix = f"vit_{scenario}_"
            candidates = [row for row in rows if row["group"] == "vit"
                          and row["scenario"] == scenario
                          and (row["id"].startswith(prefix + "depth_")
                               or len(row["id"].removeprefix(prefix).split("_")) == 2)]
        else:
            candidates = [by_id[job["id"]]] if job["id"] in by_id else []
            if job["group"] == "pilot":
                candidates = [row for row in candidates if any(
                    0.03 <= row[key] <= 0.6 for key in ("predicted_db", "measured_db"))]
        if not candidates or any(row["shards"] < job["shards"] for row in candidates):
            continue
        target = job["shards"]
        for row in candidates:
            half = row["ci_half_db"]
            if half <= 0.05:
                continue
            curve_var = row["ci_half_curve_only_db"] ** 2
            scale = (half / 0.05) ** 2
            if 0 < curve_var < 0.05 ** 2:
                scale = max(scale, (half ** 2 - curve_var) / (0.05 ** 2 - curve_var))
            extra_target = (math.ceil(1.10 * row["shards"] * scale)
                            if math.isfinite(scale) else 2 * row["shards"])
            target = max(target, extra_target)
        if target > job["shards"]:
            print(f"Extend {job['id']}: {job['shards']} -> {target} shards")
            job["shards"] = target

    jobs_by_id = {job["id"]: job for job in manifest["jobs"]}
    for row in pairs:
        if row["precise"] or row["shards"] < row["target_shards"]:
            continue
        half = max(row[key] for key in ("a_half_db", "b_half_db", "joint_half_db",
                                       "add_interaction_half_db"))
        target = math.ceil(1.10 * row["shards"] * (half / 0.05) ** 2)
        print(f"Extend {row['id']}: {row['target_shards']} -> {target} matched shards")
        for key in ("id", "leg_a", "leg_b"):
            job = jobs_by_id[row[key]]
            job["shards"] = max(job["shards"], target)

    for scenario in SCENARIOS:
        for job in manifest["jobs"]:
            if job["group"] == "ref" and job["scenario"] == scenario:
                job["shards"] = max(other["shards"] for other in manifest["jobs"]
                                    if other["scenario"] == scenario and other["group"] != "curve")
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(manifest, indent=2) + "\n")
    temp.replace(path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plot", action="store_true")
    parser.add_argument("--awgn-reference", choices=("n3", "f1"), default="n3")
    parser.add_argument("--extend", action="store_true", help="Extend completed points with wide CIs")
    args = parser.parse_args()
    rows, pairs = summarize(args.awgn_reference)
    if rows:
        name = "summary.csv" if args.awgn_reference == "n3" else "summary_f1.csv"
        with (N3 / name).open("w") as outfile:
            writer = csv.DictWriter(outfile, fieldnames=rows[0])
            writer.writeheader()
            writer.writerows(rows)
    if pairs:
        name = "pair_summary.csv" if args.awgn_reference == "n3" else "pair_summary_f1.csv"
        with (N3 / name).open("w") as outfile:
            writer = csv.DictWriter(outfile, fieldnames=pairs[0])
            writer.writeheader()
            writer.writerows(pairs)
    add = [row for row in rows if row["group"] == "add"]
    for scenario in (*SCENARIOS, "all"):
        subset = [row for row in add if scenario in (row["scenario"], "all")]
        if subset:
            signed = [row["signed_error_db"] for row in subset]
            print(f"{scenario}: pass {sum(r['passes'] for r in subset)}/{len(subset)}, "
                  f"precise {sum(r['precise'] for r in subset)}/{len(subset)}, "
                  f"mean signed {mean(signed):+.4f} dB, "
                  f"max under-prediction {max(0, -min(signed)):.4f} dB")
    print(f"Rows: {len(rows)}, within CI target: {sum(row['precise'] for row in rows)}")
    if pairs:
        print(f"Pairs: {len(pairs)}, within CI target: {sum(row['precise'] for row in pairs)}")
    if add and args.plot:
        plot_operating_region([row for row in add if math.isfinite(row["ci_half_db"])])
        plot_viterbi(rows)
    if pairs and args.plot:
        plot_interactions(pairs)
    if args.extend:
        if args.awgn_reference != "n3":
            parser.error("--extend requires the N3 measurement curve")
        extend_job_targets(rows, pairs)


if __name__ == "__main__":
    main()
