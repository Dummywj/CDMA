// Bit-exact FIR paths for the oversampled transmitter and narrow receiver.
#include "mex.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <vector>
#ifdef __AVX2__
#include <immintrin.h>
#endif

namespace {
double rounded(double x) {
    const double integer = std::floor(x);
    return integer + (x - integer >= 0.5);
}

struct Format {
    int fraction;
    double scale;
    double low;
    double high;

    Format(double width, double bits) : fraction(static_cast<int>(bits)),
        scale(std::ldexp(1., fraction)), low(-std::ldexp(1., static_cast<int>(width) - 1)),
        high(-low - 1.) {}

    double quantize(double code) const {
        return std::clamp(rounded(code), low, high);
    }
};

bool transmit(const std::vector<mxComplexDouble>& codes, const std::vector<double>& taps,
              const Format& input, const Format& coef, const Format& product,
              const Format& acc, const Format& output, mxComplexDouble* result) {
    if (product.fraction != input.fraction + coef.fraction || acc.fraction != product.fraction)
        return false;

    double max_sample = 0;
    for (const auto sample : codes)
        max_sample = std::max({max_sample, std::abs(sample.real), std::abs(sample.imag)});
    double sum_abs_taps = 0;
    double max_tap = 0;
    for (const double tap : taps) {
        sum_abs_taps += std::abs(tap);
        max_tap = std::max(max_tap, std::abs(tap));
    }
    if (max_sample * max_tap > product.high
            || max_sample * sum_abs_taps > std::min(acc.high, std::ldexp(1., 53) - 1.))
        return false;

    // The chip-rate transmitter inserts exact zeros between adjacent chips.
    // Each integer sum is below 2^53, so tap order does not affect rounding.
    const auto history = taps.size() - 1;
    std::vector<mxComplexDouble> accum(codes.size() + history);
    for (size_t i = 0; i < codes.size(); ++i) {
        const auto sample = codes[i];
        if (sample.real == 0 && sample.imag == 0) continue;
        for (size_t k = 0; k < taps.size(); ++k) {
            accum[i + k].real += sample.real * taps[k];
            accum[i + k].imag += sample.imag * taps[k];
        }
    }
    const double scale = std::ldexp(1., output.fraction - acc.fraction);
    for (size_t i = history; i < codes.size(); ++i) {
        result[i - history] = {
            output.quantize(accum[i].real * scale) / output.scale,
            output.quantize(accum[i].imag * scale) / output.scale,
        };
    }
    return true;
}

bool receive(const std::vector<mxComplexDouble>& codes, const std::vector<double>& coefficients,
             const Format& input, const Format& coef, const Format& product,
             const Format& acc, const Format& output, mxComplexDouble* result) {
#ifndef __AVX2__
    return false;
#else
    constexpr double int_limit = std::numeric_limits<int32_t>::max() / 2.;
    if (input.high - input.low >= 2048 || product.fraction > acc.fraction
            || acc.low < -int_limit || product.fraction < 0)
        return false;
    const auto code_count = static_cast<int>(input.high - input.low) + 1;
    const auto history = coefficients.size() - 1;
    const double product_scale = std::ldexp(1., product.fraction - input.fraction - coef.fraction);
    const double acc_scale = std::ldexp(1., acc.fraction - product.fraction);
    const double out_scale = std::ldexp(1., output.fraction - acc.fraction);
    std::vector<size_t> taps;
    std::vector<int32_t> contributions(code_count * coefficients.size());
    double peak = 0;
    for (size_t tap = 0; tap < coefficients.size(); ++tap) {
        if (coefficients[tap] == 0) continue;
        taps.push_back(tap);
        double largest = 0;
        for (int code = 0; code < code_count; ++code) {
            const double value = acc_scale * product.quantize(
                (code + input.low) * (coefficients[tap] * product_scale));
            if (std::abs(value) > int_limit) return false;
            contributions[tap * code_count + code] = static_cast<int32_t>(value);
            largest = std::max(largest, std::abs(value));
        }
        peak += largest;
    }

    std::vector<int32_t> interleaved(2 * codes.size());
    for (size_t i = 0; i < codes.size(); ++i) {
        interleaved[2 * i] = static_cast<int32_t>(codes[i].real - input.low);
        interleaved[2 * i + 1] = static_cast<int32_t>(codes[i].imag - input.low);
    }

    const __m256i low = _mm256_set1_epi32(static_cast<int32_t>(acc.low));
    const __m256i high = _mm256_set1_epi32(static_cast<int32_t>(acc.high));
    const bool clipped = peak > acc.high;
    size_t i = history;
    for (; i + 3 < codes.size(); i += 4) {
        __m256i sum = _mm256_setzero_si256();
        for (const size_t tap : taps) {
            const auto* samples = interleaved.data() + 2 * (i - tap);
            const auto indices = _mm256_loadu_si256(reinterpret_cast<const __m256i*>(samples));
            const auto* lookup = contributions.data() + tap * code_count;
            sum = _mm256_add_epi32(sum, _mm256_i32gather_epi32(lookup, indices, 4));
            if (clipped) sum = _mm256_min_epi32(high, _mm256_max_epi32(low, sum));
        }
        alignas(32) int32_t lanes[8];
        _mm256_store_si256(reinterpret_cast<__m256i*>(lanes), sum);
        for (size_t lane = 0; lane < 4; ++lane) {
            result[i - history + lane] = {
                output.quantize(lanes[2 * lane] * out_scale) / output.scale,
                output.quantize(lanes[2 * lane + 1] * out_scale) / output.scale,
            };
        }
    }
    for (; i < codes.size(); ++i) {
        double real = 0;
        double imag = 0;
        for (const size_t tap : taps) {
            const auto* lookup = contributions.data() + tap * code_count;
            real = std::clamp(real + lookup[interleaved[2 * (i - tap)]], acc.low, acc.high);
            imag = std::clamp(imag + lookup[interleaved[2 * (i - tap) + 1]], acc.low, acc.high);
        }
        result[i - history] = {output.quantize(real * out_scale) / output.scale,
                               output.quantize(imag * out_scale) / output.scale};
    }
    return true;
#endif
}
}

void mexFunction(int outputs, mxArray** out, int inputs, const mxArray** in) {
    if (outputs != 3 || inputs != 5 || !mxIsComplex(in[0]) || mxGetNumberOfElements(in[1]) != 10)
        mexErrMsgIdAndTxt("race:FIR", "Expected complex input, format, taps, history and transmitter flag.");
    const size_t samples = mxGetNumberOfElements(in[0]);
    const size_t tap_count = mxGetNumberOfElements(in[2]);
    if (!tap_count) mexErrMsgIdAndTxt("race:FIR", "No FIR taps.");
    const size_t history = tap_count - 1;
    const auto state_count = mxGetNumberOfElements(in[3]);
    if ((state_count && (!mxIsComplex(in[3]) || state_count != history)) || samples < history)
        mexErrMsgIdAndTxt("race:FIR", "Invalid complex FIR history.");

    const auto* spec = mxGetDoubles(in[1]);
    const Format input(spec[0], spec[1]), coef(spec[2], spec[3]),
        product(spec[4], spec[5]), acc(spec[6], spec[7]), output(spec[8], spec[9]);
    const auto* signal = mxGetComplexDoubles(in[0]);
    std::vector<mxComplexDouble> codes(samples + history);
    if (state_count)
        std::copy_n(mxGetComplexDoubles(in[3]), history, codes.begin());
    for (size_t i = 0; i < samples; ++i) {
        codes[i + history] = {input.quantize(signal[i].real * input.scale),
                              input.quantize(signal[i].imag * input.scale)};
    }
    const auto* taps = mxGetDoubles(in[2]);
    std::vector<double> coefficients(tap_count);
    for (size_t tap = 0; tap < tap_count; ++tap)
        coefficients[tap] = coef.quantize(taps[tap] * coef.scale);

    const bool transmitter = mxGetScalar(in[4]) != 0;
    out[0] = mxCreateDoubleMatrix(samples, 1, mxCOMPLEX);
    out[1] = mxCreateDoubleMatrix(history, 1, mxCOMPLEX);
    mxComplexDouble* result = mxGetComplexDoubles(out[0]);
    const bool handled = transmitter ?
        transmit(codes, coefficients, input, coef, product, acc, output, result) :
        receive(codes, coefficients, input, coef, product, acc, output, result);
    std::copy_n(codes.data() + samples, history, mxGetComplexDoubles(out[1]));
    out[2] = mxCreateLogicalScalar(handled);
}
