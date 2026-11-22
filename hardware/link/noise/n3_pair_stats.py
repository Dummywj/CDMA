"""Four-way paired estimates with covariance through both interaction contrasts."""
import math
from statistics import mean

Z95 = 1.95996398454
DB_LOG = math.log(10.0) / 10.0


def combine(a, b):
    """Combine two dB losses by adding their excess noise in linear units."""
    return math.log(math.exp(DB_LOG * a) + math.exp(DB_LOG * b) - 1.0) / DB_LOG


def interactions(grouped, weights, db_at_ber, curve=()):
    # Samples are (independent-seed key, four BERs in order ref, A, B, AB).
    if any(len(group) < 2 for group in grouped):
        return None
    means = [sum(w * mean(bits[j] for _, bits in group)
                 for w, group in zip(weights, grouped, strict=True))
             for j in range(4)]
    if min(means) <= 0:
        return None
    db, slopes = zip(*(db_at_ber(ber) for ber in means), strict=True)
    losses = [db[0] - point for point in db[1:]]
    curves = [{}, {}, {}]
    for group, weight in zip(grouped, weights, strict=True):
        count = len(group)
        normalization = weight / math.sqrt(count * (count - 1))
        centers = [mean(r[j] for _, r in group) for j in range(4)]
        for key, row in group:
            shared_ref = slopes[0] * (row[0] - centers[0])
            for j, ledger in enumerate(curves, 1):
                ledger[key] = normalization * (shared_ref - slopes[j] * (row[j] - centers[j]))

    for low, high, coefficients, step in curve:
        db0 = [low(ber)[0] for ber in means]
        db1 = [high(ber)[0] for ber in means]
        for j, ledger in enumerate(curves, 1):
            derivative = ((db1[0] - db1[j]) - (db0[0] - db0[j])) / (2 * step)
            for key, score in coefficients.items():
                ledger[key] = ledger.get(key, 0.0) + derivative * score

    a, b, joint = losses
    combined = combine(a, b)
    ratio_a = math.exp(DB_LOG * (a - combined))
    ratio_b = math.exp(DB_LOG * (b - combined))
    keys = curves[0].keys() | curves[1].keys() | curves[2].keys()

    def half(indices):
        return Z95 * math.sqrt(sum(value**2 for value in indices))

    return dict(a_db=a, b_db=b, joint_db=joint, combined_db=combined, add_interaction_db=joint - combined,
                a_half_db=half(curves[0].values()), b_half_db=half(curves[1].values()),
                joint_half_db=half(curves[2].values()),
                add_interaction_half_db=half(curves[2].get(key, 0) - ratio_a * curves[0].get(key, 0)
                                             - ratio_b * curves[1].get(key, 0) for key in keys))


def samples(sources, awgn):
    matched = sorted(set(sources[0]).intersection(*sources[1:]))
    groups = [[] for _ in range(1 if awgn else 8)]
    weights = [1.0]
    for index in matched:
        reference, *others = [source[index] for source in sources]
        assert all(reference["bits"] == other["bits"] for other in others)
        if awgn:
            bits = sum(reference["bits"])
            bers = tuple(sum(item["errors"]) / bits for item in [reference, *others])
            groups[0].append((index, bers))
            continue
        weights = reference["weights"]
        assert all(reference["stratum"] == other["stratum"] and weights == other["weights"] for other in others)
        for call, (stratum, bits) in enumerate(zip(reference["stratum"], reference["bits"], strict=True)):
            bers = tuple(item["errors"][call] / bits for item in [reference, *others])
            groups[stratum - 1].append(((index, call), bers))
    return len(matched), groups, weights
