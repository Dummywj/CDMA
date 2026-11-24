// Signed tap-by-tap MF accumulation for narrow MATLAB race profiles.
#include "mex.h"

#include <algorithm>
#include <cstdint>
#include <vector>

namespace {

using Code = std::int64_t;

struct Format {
    int frac;
    Code low;
    Code high;

    explicit Format(const double* wf)
        : frac(static_cast<int>(wf[1])),
          low(-(Code{1} << (static_cast<int>(wf[0]) - 1))),
          high(-low - 1) {}

    Code clip(Code value) const { return std::clamp(value, low, high); }
};

Code align(Code code, int delta) {
    if (delta >= 0) {
        return code * (Code{1} << delta);
    }
    return (code + (Code{1} << (-delta - 1))) >> -delta;
}

} // namespace

void mexFunction(int nOutputs, mxArray** output, int nInputs, const mxArray** input) {
    if (nOutputs != 1 || nInputs != 3) {
        mexErrMsgIdAndTxt("extreme:firArgs", "Expected input codes, tap codes, and four formats.");
    }
    const auto nExtended = mxGetNumberOfElements(input[0]);
    const auto nTaps = mxGetNumberOfElements(input[1]);
    const auto* wf = mxGetDoubles(input[2]);
    const auto* taps = mxGetDoubles(input[1]);
    const Format signal(wf), coef(wf + 2), product(wf + 4), acc(wf + 6);
    const auto nSamples = nExtended - nTaps + 1;
    const Code levels = signal.high - signal.low + 1;

    // For each tap, cache both rounding operations for every legal input code.
    // Adding a value on the accumulator's grid commutes with tie-up rounding.
    std::vector<Code> increments(nTaps * levels);
    for (mwIndex tap = 0; tap < nTaps; ++tap) {
        for (Code code = signal.low; code <= signal.high; ++code) {
            const Code aligned = align(code * static_cast<Code>(taps[tap]),
                                       product.frac - signal.frac - coef.frac);
            increments[tap * levels + code - signal.low] =
                align(product.clip(aligned), acc.frac - product.frac);
        }
    }

    const bool complex = mxIsComplex(input[0]);
    output[0] = mxCreateDoubleMatrix(nSamples, 1, complex ? mxCOMPLEX : mxREAL);
    if (complex) {
        const auto* samples = mxGetComplexDoubles(input[0]);
        auto* result = mxGetComplexDoubles(output[0]);
        for (mwIndex i = 0; i < nSamples; ++i) {
            Code re = 0, im = 0;
            for (mwIndex tap = 0; tap < nTaps; ++tap) {
                const auto sample = samples[i + nTaps - 1 - tap];
                const Code offset = tap * levels - signal.low;
                re = acc.clip(re + increments[offset + static_cast<Code>(sample.real)]);
                im = acc.clip(im + increments[offset + static_cast<Code>(sample.imag)]);
            }
            result[i] = {static_cast<double>(re), static_cast<double>(im)};
        }
    } else {
        const auto* samples = mxGetDoubles(input[0]);
        auto* result = mxGetDoubles(output[0]);
        for (mwIndex i = 0; i < nSamples; ++i) {
            Code re = 0;
            for (mwIndex tap = 0; tap < nTaps; ++tap) {
                const Code sample = samples[i + nTaps - 1 - tap];
                re = acc.clip(re + increments[tap * levels + sample - signal.low]);
            }
            result[i] = re;
        }
    }
}
