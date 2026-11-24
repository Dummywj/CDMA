// Optional acceleration of three kernels in the MATLAB validation loop.
#include "mex.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <limits>
#include <vector>

namespace {

using Code = std::int64_t;

struct Format {
    int frac;
    Code low, high;

    explicit Format(const double* wf)
        : frac(static_cast<int>(wf[1])),
          low(-(Code{1} << (static_cast<int>(wf[0]) - 1))), high(-low - 1) {}

    Code round(double value) const {
        const double base = std::floor(value);
        return std::clamp(static_cast<Code>(base) + (value - base >= .5), low, high);
    }

    Code align(Code value, int inputFrac) const {
        const int delta = frac - inputFrac;
        if (delta >= 0) return std::clamp(value * (Code{1} << delta), low, high);
        // Right shift is floor division. Adding the half quantum rounds ties up.
        return std::clamp((value + (Code{1} << (-delta - 1))) >> -delta, low, high);
    }

    double decode(Code value) const { return std::ldexp(static_cast<double>(value), -frac); }
};

void agc(mxArray* output[], const mxArray* input[]) {
    const auto* signal = mxGetComplexDoubles(input[1]);
    const auto samples = mxGetNumberOfElements(input[1]);
    const auto* wf = mxGetDoubles(input[2]);
    const auto* gains = mxGetDoubles(input[3]);
    const Format adc(wf), det(wf+2), square(wf+4), acc(wf+6);
    const int block = mxGetScalar(input[4]);
    int gain = mxGetScalar(input[5]);
    const int gainCount = static_cast<int>(mxGetNumberOfElements(input[3]));
    const auto* threshold = mxGetDoubles(input[6]);
    const bool frozen = mxIsLogicalScalarTrue(input[7]);
    output[0] = mxCreateDoubleMatrix(samples, 1, mxCOMPLEX);
    output[1] = mxCreateDoubleMatrix(samples / block, 1, mxREAL);
    auto* values = mxGetComplexDoubles(output[0]);
    auto* trace = mxGetDoubles(output[1]);
    for (mwIndex start = 0; start < samples; start += block) {
        trace[start / block] = gain;
        const auto scale = std::ldexp(gains[gain], adc.frac);
        Code sum = 0;
        for (mwIndex j = start; j < start + block; ++j) {
            const Code i = adc.round(signal[j].real * scale);
            const Code q = adc.round(signal[j].imag * scale);
            values[j] = {adc.decode(i), adc.decode(q)};
            if (!frozen) {
                const Code re = det.align(i, adc.frac);
                const Code im = det.align(q, adc.frac);
                const Code power = square.align(re*re + im*im, 2*det.frac);
                // Each term adds an integer multiple of the accumulator quantum,
                // including the case where the nonnegative term rounds down.
                const Code increment = acc.align(power, square.frac);
                sum = std::min(sum + increment, acc.high);
            }
        }
        if (sum > 0) {
            if (sum <= threshold[0]) gain = std::min(gain + 1, gainCount - 1);
            else if (sum >= threshold[1]) gain = std::max(gain - 1, 0);
        }
    }
    output[2] = mxCreateDoubleScalar(gain);
}

void search(mxArray* output[], const mxArray* input[]) {
    const auto* x = mxGetComplexDoubles(input[1]);
    const auto samples = mxGetNumberOfElements(input[1]);
    const auto* pnI = mxGetDoubles(input[2]);
    const auto* pnQ = mxGetDoubles(input[3]);
    const auto* delays = mxGetDoubles(input[4]);
    const auto count = mxGetNumberOfElements(input[4]);
    const auto* wf = mxGetDoubles(input[5]);
    const auto* dims = mxGetDoubles(input[6]);
    const int osr = dims[0], coherent = dims[1], segments = dims[2], shift = dims[3];
    const Format des(wf), coh(wf+2), scl(wf+4), square(wf+6), inst(wf+8);
    const int inputFrac = mxGetScalar(input[7]);
    std::vector<Code> i(samples), q(samples);
    for (mwIndex j = 0; j < samples; ++j) {
        i[j] = x[j].real;
        q[j] = x[j].imag;
    }
    output[0] = mxCreateDoubleMatrix(count, 1, mxREAL);
    auto* values = mxGetDoubles(output[0]);
    for (mwIndex d = 0; d < count; ++d) {
        Code energy = 0;
        int index = delays[d];
        int chip = 0;
        for (int m = 0; m < segments; ++m) {
            Code re = 0;
            Code im = 0;
            for (int k = 0; k < coherent; ++k, ++chip, index += osr) {
                const Code a = pnI[chip], b = pnQ[chip];
                const Code u = des.align(i[index]*a + q[index]*b, inputFrac);
                const Code v = des.align(q[index]*a - i[index]*b, inputFrac);
                const int commonFrac = std::max(coh.frac, des.frac);
                const Code carry = Code{1} << (commonFrac - coh.frac);
                const Code term = Code{1} << (commonFrac - des.frac);
                re = coh.align(re*carry + u*term, commonFrac);
                im = coh.align(im*carry + v*term, commonFrac);
            }
            re = scl.align(re, coh.frac + shift);
            im = scl.align(im, coh.frac + shift);
            const Code power = square.align(re*re + im*im, 2*scl.frac);
            energy = std::min(energy + inst.align(power, square.frac), inst.high);
        }
        values[d] = energy;
    }
}

void decode(mxArray* output[], const mxArray* input[]) {
    const auto* branch = mxGetDoubles(input[1]);
    const int steps = mxGetN(input[1]);
    const auto* pred = mxGetDoubles(input[2]);
    const auto* edge = mxGetDoubles(input[3]);
    const int depth = mxGetScalar(input[4]);
    const auto ceiling = (Code{1} << static_cast<int>(mxGetScalar(input[5]))) - 1;
    const bool terminated = mxIsLogicalScalarTrue(input[6]);
    std::array<Code, 256> pm{}, next{};
    std::array<bool, 256> valid{}, nextValid{};
    std::array<int, 512> predecessors{}, edges{};
    for (int i = 0; i < 512; ++i) {
        predecessors[i] = pred[i] - 1;
        edges[i] = edge[i] - 1;
    }
    valid[0] = true;
    std::vector<std::array<bool, 256>> history(steps);
    output[0] = mxCreateDoubleMatrix(steps, 1, mxREAL);
    auto* decoded = mxGetDoubles(output[0]);
    int best = 0;
    Code spread = 0;
    double ties = 0;
    for (int k = 0; k < steps; ++k) {
        Code low = std::numeric_limits<Code>::max();
        Code high = 0;
        for (int state = 0; state < 256; ++state) {
            const int a = predecessors[state], b = predecessors[state + 256];
            const Code even = std::min(pm[a] + static_cast<Code>(branch[4*k + edges[state]]), ceiling);
            const Code odd = std::min(pm[b] + static_cast<Code>(branch[4*k + edges[state + 256]]), ceiling);
            const bool pick = valid[b] && (!valid[a] || odd < even);
            history[k][state] = pick;
            ties += (even == odd && valid[a] && valid[b]);
            next[state] = pick ? odd : even;
            nextValid[state] = valid[a] || valid[b];
            if (nextValid[state]) {
                high = std::max(high, next[state]);
                if (next[state] <= low) {
                    low = next[state];
                    best = state;
                }
            }
        }
        valid = nextValid;
        spread = std::max(spread, high - low);
        for (int state = 0; state < 256; ++state)
            pm[state] = valid[state] ? next[state] - low : 0;
        if (k + 1 > depth) {
            int state = terminated && k == steps - 1 ? 0 : best;
            for (int j = k; j > k - depth; --j)
                state = predecessors[state] + history[j][state];
            decoded[k - depth] = state >= 128;
        }
    }
    int state = terminated ? 0 : best;
    for (int j = steps - 1; j >= steps - depth; --j) {
        decoded[j] = state >= 128;
        state = predecessors[state] + history[j][state];
    }
    output[1] = mxCreateDoubleScalar(ties);
    output[2] = mxCreateDoubleScalar(spread);
}

} // namespace

void mexFunction(int, mxArray* outputs[], int, const mxArray* inputs[]) {
    char action[16];
    mxGetString(inputs[0], action, sizeof(action));
    if (std::strcmp(action, "agc") == 0) agc(outputs, inputs);
    else if (std::strcmp(action, "search") == 0) search(outputs, inputs);
    else if (std::strcmp(action, "decode") == 0) decode(outputs, inputs);
    else mexErrMsgIdAndTxt("heuristic:KernelAction", "Unknown kernel command.");
}
