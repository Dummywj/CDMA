"""Certified lower bound from the unchanged structural inventory."""

import inspect
from dataclasses import dataclass

import structural_inventory as inventory


@dataclass(frozen=True)
class Interval:
    lo: int
    hi: int

    def __add__(self, other):
        other = interval(other)
        return Interval(self.lo + other.lo, self.hi + other.hi)

    __radd__ = __add__

    def __sub__(self, other):
        other = interval(other)
        return Interval(self.lo - other.hi, self.hi - other.lo)

    def __rsub__(self, other):
        return interval(other) - self

    def __mul__(self, other):
        other = interval(other)
        products = (
            self.lo * other.lo, self.lo * other.hi, self.hi * other.lo, self.hi * other.hi
        )
        return Interval(min(products), max(products))

    __rmul__ = __mul__


def interval(value):
    return value if isinstance(value, Interval) else Interval(value, value)


def interval_min(*values):
    values = [interval(value) for value in values]
    return Interval(min(v.lo for v in values), min(v.hi for v in values))


def interval_max(*values):
    values = [interval(value) for value in values]
    return Interval(max(v.lo for v in values), max(v.hi for v in values))


def interval_inventory():
    # Run the source inventory over intervals. The sole width-dependent conditional
    # computes min(soft_frac, 0); the other conditionals use scalar inputs.
    source = inspect.getsource(inventory.build_inventory)
    old = "soft_frac if soft_frac < 0 else 0"
    if source.count(old) != 1:
        raise RuntimeError("Review the interval translation for this inventory revision")
    source = source.replace(old, "min(soft_frac, 0)")
    helpers = [inventory._w_eff, inventory._add_sum_w]
    context = {
        "int": lambda value: value,
        "min": interval_min,
        "max": interval_max,
        "_i": lambda cfg, node: cfg["integer_bits"][node],
        "_w": lambda cfg, node: cfg["nodes"][node][0],
        "_f": lambda cfg, node: cfg["nodes"][node][1],
    }
    for helper in helpers:
        exec(inspect.getsource(helper), context)
    exec(source, context)
    return context["build_inventory"]


class AreaBound:
    def __init__(self, model, nodes, vit_fields):
        self.model = model
        self.nodes = nodes
        self.vit_fields = vit_fields
        self.build = interval_inventory()

    def __call__(self, box):
        dims = [Interval(*ends) for ends in box]
        ints = dict(zip(self.nodes, dims[::2]))
        fracs = dict(zip(self.nodes, dims[1::2]))
        nodes = {}
        for node in self.nodes:
            # The interval may also include W outside the legal 1..53 range.
            width = interval_min(53, interval_max(1, ints[node] + fracs[node] + 1))
            nodes[node] = width, fracs[node]
        cfg = {
            "nodes": nodes,
            "integer_bits": ints,
            "vit": dict(zip(self.vit_fields, dims[2 * len(self.nodes):])),
        }
        wrap = {"unit_costs": self.model["unit_costs"]}
        area = 0.0
        for op in self.build(cfg):
            device = op["device_class"]
            if device == "control":
                cost = self.model["control_constants_um2"].get(op["module"], 0.0)
            else:
                p = op["params"]
                low = {k: value.lo if isinstance(value, Interval) else value for k, value in p.items()}
                if device == "quantiser":
                    # Rounding is unavoidable only when every input fractional
                    # width exceeds every output fractional width. The same
                    # principle gives an unconditional overshoot detection cost.
                    in_i = interval(p["in_w"]) - p["in_f"] - 1
                    out_i = interval(p["out_w"]) - p["out_f"] - 1
                    round_required = interval(p["in_f"]).lo > interval(p["out_f"]).hi
                    rounding_width = max(0, in_i.lo + interval(p["out_f"]).lo + 2) if round_required else 0
                    excess = in_i.lo - out_i.hi
                    detect_width = excess + 1 if excess > 0 or (round_required and excess == 0) else 0
                    rounding, output, detect = wrap["unit_costs"]["quantiser"]["coeffs"]
                    cost = op["count"] * (rounding * rounding_width + output * low["out_w"] + detect * detect_width)
                else:
                    cost = inventory.op_unit_area({**op, "params": low}, wrap)
            area += cost * self.model["class_scales"].get(device, 1.0)
        # The public model rounds area to cents and changes the sum order.
        return area - 0.010001
