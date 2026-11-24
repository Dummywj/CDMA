// Accumulate eight chip contributions per vector while preserving saturation order.
#include "mex.h"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <vector>
#ifdef __AVX2__
#include <immintrin.h>

namespace {
struct Format {
    int fraction;
    double low;
    double high;

    Format(double width, double bits) : fraction(static_cast<int>(bits)),
        low(-std::ldexp(1., static_cast<int>(width) - 1)), high(-low - 1.) {}

    double quantize(double x) const {
        const double integral = std::floor(x);
        return std::clamp(integral + (x - integral >= 0.5), low, high);
    }
};

struct Scale {
    int amount;

    __m256i apply(__m256i x) const {
        if (amount >= 0) return _mm256_sllv_epi32(x, _mm256_set1_epi32(amount));
        const auto biased = _mm256_add_epi32(x, _mm256_set1_epi32(1 << (-amount - 1)));
        return _mm256_srav_epi32(biased, _mm256_set1_epi32(-amount));
    }
};

int32_t horizontal_sum(__m256i values) {
    const auto low = _mm256_castsi256_si128(values);
    const auto high = _mm256_extracti128_si256(values, 1);
    auto total = _mm_add_epi32(low, high);
    total = _mm_hadd_epi32(total, total);
    return _mm_cvtsi128_si32(_mm_hadd_epi32(total, total));
}

int32_t bounded_sum(int32_t acc, __m256i delta, int32_t safe_low, int32_t safe_high,
                    int32_t low, int32_t high) {
    if (acc >= safe_low && acc <= safe_high) return acc + horizontal_sum(delta);
    alignas(32) int32_t codes[8];
    _mm256_store_si256(reinterpret_cast<__m256i*>(codes), delta);
    for (int32_t step : codes)
        acc = std::clamp(acc + step, low, high);
    return acc;
}

mxArray* correlate(const mxArray* const* in) {
    const auto* spec = mxGetDoubles(in[1]);
    const Format input(spec[0], spec[1]), despread(spec[2], spec[3]),
        coherent(spec[4], spec[5]), scaled(spec[6], spec[7]), square(spec[8], spec[9]),
        energy(spec[10], spec[11]);
    const int des_shift = despread.fraction - input.fraction;
    const int coh_shift = coherent.fraction - despread.fraction;
    const double des_scale = std::ldexp(1., des_shift);
    const double coh_scale = std::ldexp(1., coh_shift);
    if (!mxIsComplex(in[0]) || input.low < -65536 || despread.low < -65536
            || coherent.low < -1048576 || std::abs(des_shift) > 12 || std::abs(coh_shift) > 12
            || -input.low * des_scale > 1048576 || -despread.low * coh_scale > 1048576)
        return nullptr;
    const auto* waveform = mxGetComplexDoubles(in[0]);
    const auto samples = mxGetNumberOfElements(in[0]);
    const auto chips = mxGetNumberOfElements(in[2]);
    const auto oversample = static_cast<size_t>(mxGetScalar(in[5]));
    const auto window = static_cast<size_t>(mxGetScalar(in[6]));
    if (!oversample || !window || chips % window || window % 8)
        return nullptr;

    std::vector<std::vector<int32_t>> real(oversample), imag(oversample);
    const double input_scale = std::ldexp(1., input.fraction);
    for (size_t phase = 0; phase < oversample; ++phase) {
        for (size_t i = phase; i < samples; i += oversample) {
            real[phase].push_back(static_cast<int32_t>(input.quantize(waveform[i].real * input_scale)));
            imag[phase].push_back(static_cast<int32_t>(input.quantize(waveform[i].imag * input_scale)));
        }
    }
    std::vector<int32_t> pni(chips), pnq(chips);
    for (size_t i = 0; i < chips; ++i) {
        const double a = mxGetDoubles(in[2])[i];
        const double b = mxGetDoubles(in[3])[i];
        if (std::abs(a) != 1. || std::abs(b) != 1.) return nullptr;
        pni[i] = static_cast<int32_t>(a);
        pnq[i] = static_cast<int32_t>(b);
    }

    const auto* delays = mxGetDoubles(in[4]);
    const auto hypotheses = mxGetNumberOfElements(in[4]);
    for (size_t h = 0; h < hypotheses; ++h) {
        const auto delay = static_cast<size_t>(delays[h]);
        if (delay / oversample + chips > real[delay % oversample].size()) return nullptr;
    }
    const auto des_low = _mm256_set1_epi32(static_cast<int32_t>(despread.low));
    const auto des_high = _mm256_set1_epi32(static_cast<int32_t>(despread.high));
    const auto co_low = static_cast<int32_t>(coherent.low);
    const auto co_high = static_cast<int32_t>(coherent.high);
    const auto peak_step = static_cast<int32_t>(std::ceil(-despread.low * coh_scale));
    const auto safe_low = co_low + 8 * peak_step;
    const auto safe_high = co_high - 8 * peak_step;
    const auto scaled_scale = std::ldexp(1., scaled.fraction - coherent.fraction) / window;
    const auto square_scale = std::ldexp(1., square.fraction - 2 * scaled.fraction);
    const auto energy_scale = std::ldexp(1., energy.fraction - square.fraction);

    auto* output = mxCreateDoubleMatrix(hypotheses, 1, mxREAL);
    auto* result = mxGetDoubles(output);
    for (size_t h = 0; h < hypotheses; ++h) {
        const auto delay = static_cast<size_t>(delays[h]);
        const auto* rr = real[delay % oversample].data() + delay / oversample;
        const auto* ii = imag[delay % oversample].data() + delay / oversample;
        double total = 0;
        for (size_t start = 0; start < chips; start += window) {
            int32_t sum_i = 0;
            int32_t sum_q = 0;
            for (size_t i = start; i < start + window; i += 8) {
                const auto r = _mm256_loadu_si256(reinterpret_cast<const __m256i*>(rr + i));
                const auto z = _mm256_loadu_si256(reinterpret_cast<const __m256i*>(ii + i));
                const auto p = _mm256_loadu_si256(reinterpret_cast<const __m256i*>(pni.data() + i));
                const auto q = _mm256_loadu_si256(reinterpret_cast<const __m256i*>(pnq.data() + i));
                const auto despread_i = _mm256_add_epi32(_mm256_sign_epi32(r, p), _mm256_sign_epi32(z, q));
                const auto despread_q = _mm256_sub_epi32(_mm256_sign_epi32(z, p), _mm256_sign_epi32(r, q));
                const auto into_coherent = [&](const __m256i delta) {
                    const auto rounded = Scale{des_shift}.apply(delta);
                    return Scale{coh_shift}.apply(_mm256_min_epi32(des_high, _mm256_max_epi32(des_low, rounded)));
                };
                sum_i = bounded_sum(sum_i, into_coherent(despread_i), safe_low, safe_high, co_low, co_high);
                sum_q = bounded_sum(sum_q, into_coherent(despread_q), safe_low, safe_high, co_low, co_high);
            }
            const double ri = scaled.quantize(sum_i * scaled_scale);
            const double qi = scaled.quantize(sum_q * scaled_scale);
            const double sq = square.quantize((ri * ri + qi * qi) * square_scale);
            total = energy.quantize(total + sq * energy_scale);
        }
        result[h] = total;
    }
    return output;
}
}
#endif

void mexFunction(int outputs, mxArray** out, int inputs, const mxArray** in) {
    if (outputs != 1 || inputs != 7 || mxGetNumberOfElements(in[1]) != 12)
        mexErrMsgIdAndTxt("race:Searcher", "Expected samples, formats, PN signs, delays and window.");
#ifdef __AVX2__
    out[0] = correlate(in);
    if (out[0]) return;
#endif
    out[0] = mxCreateDoubleMatrix(0, 0, mxREAL);
}
