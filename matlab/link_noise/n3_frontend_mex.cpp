// Narrowly scoped bit-exact hot loops for the N3 simulation.
#include "mex.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {
double round_integer(double value) {
    const double integer = std::floor(value);
    return integer + (value - integer >= 0.5);
}

struct Format {
    const int fraction;
    const double scale;
    const double lower;
    const double upper;

    Format(double width, double fractionBits)
        : fraction(static_cast<int>(fractionBits)), scale(std::ldexp(1.0, fraction)),
          lower(-std::ldexp(1.0, static_cast<int>(width) - 1)), upper(-lower - 1) {}

    double quant(double scaled) const {
        return std::clamp(round_integer(scaled), lower, upper);
    }
};

const double* real_data(const mxArray* a) {
    return mxGetDoubles(a);
}

double* real_data(mxArray* a) {
    return mxGetDoubles(a);
}

struct ComplexInput {
    const mxComplexDouble* complex;
    const double* real;

    explicit ComplexInput(const mxArray* a)
        : complex(mxIsComplex(a) ? mxGetComplexDoubles(a) : nullptr),
          real(mxIsComplex(a) ? nullptr : real_data(a)) {}

    mxComplexDouble at(mwIndex i) const {
        return complex ? complex[i] : mxComplexDouble{real[i], 0};
    }
};

void fir(mxArray** out, const mxArray* const* in) {
    const auto length = mxGetNumberOfElements(in[0]);
    const auto* spec = real_data(in[1]);
    const Format input(spec[0], spec[1]), coefficient(spec[2], spec[3]),
        product(spec[4], spec[5]), acc(spec[6], spec[7]), output(spec[8], spec[9]);
    const auto* tap = real_data(in[2]);
    const auto taps = mxGetNumberOfElements(in[2]);
    const auto history = taps - 1;
    const ComplexInput samples(in[0]), initial(in[3]);
    std::vector<mxComplexDouble> q(length + history);
    for (mwIndex i = 0; i < history && i < mxGetNumberOfElements(in[3]); ++i) {
        q[i] = initial.at(i);
    }
    for (mwIndex i = 0; i < length; ++i) {
        const auto sample = samples.at(i);
        q[i + history] = {input.quant(sample.real * input.scale), input.quant(sample.imag * input.scale)};
    }
    const double productScale = std::ldexp(1.0, product.fraction - input.fraction - coefficient.fraction);
    const double accScale = std::ldexp(1.0, acc.fraction - product.fraction);
    const double outputScale = std::ldexp(1.0, output.fraction - acc.fraction);
    std::vector<double> coefficients(taps);
    std::vector<mwIndex> activeTaps;
    for (mwIndex t = 0; t < taps; ++t) {
        coefficients[t] = coefficient.quant(tap[t] * coefficient.scale) * productScale;
        if (coefficients[t] != 0) activeTaps.push_back(t);
    }
    const auto contribution = [&](mwIndex t, double x) {
        return round_integer(accScale * product.quant(x * coefficients[t]));
    };

    out[0] = mxCreateDoubleMatrix(length, 1, mxCOMPLEX);
    out[1] = mxCreateDoubleMatrix(history, 1, mxCOMPLEX);
    auto* y = mxGetComplexDoubles(out[0]);
    // Rounded products have an integral representation at the accumulator
    // binary point. Integer translates commute with round-half-to-positive.
    // Narrow inputs can reuse the exact contribution for every tap and code.
    if (input.upper - input.lower < 2048 && product.fraction <= acc.fraction) {
        const auto codes = static_cast<mwSize>(input.upper - input.lower) + 1;
        std::vector<double> lookup(taps * codes);
        double prefixBound = 0;
        for (const auto t : activeTaps) {
            double tapBound = 0;
            for (mwIndex code = 0; code < codes; ++code) {
                const double value = contribution(t, static_cast<double>(code) + input.lower);
                lookup[t * codes + code] = value;
                tapBound = std::max(tapBound, std::abs(value));
            }
            prefixBound += tapBound;
        }
        const bool exactSum = prefixBound <= acc.upper && prefixBound < std::ldexp(1.0, 53);
        for (mwIndex i = 0; i < length; ++i) {
            double re = 0;
            double im = 0;
            for (const auto t : activeTaps) {
                const auto x = q[i + history - t];
                const auto* row = lookup.data() + t * codes;
                re += row[static_cast<mwIndex>(x.real - input.lower)];
                im += row[static_cast<mwIndex>(x.imag - input.lower)];
                if (!exactSum) {
                    re = std::clamp(re, acc.lower, acc.upper);
                    im = std::clamp(im, acc.lower, acc.upper);
                }
            }
            y[i] = {output.quant(re * outputScale) / output.scale,
                    output.quant(im * outputScale) / output.scale};
        }
    } else {
        for (mwIndex i = 0; i < length; ++i) {
            double re = 0;
            double im = 0;
            for (const auto t : activeTaps) {
                const auto x = q[i + history - t];
                re = acc.quant(re + accScale * product.quant(x.real * coefficients[t]));
                im = acc.quant(im + accScale * product.quant(x.imag * coefficients[t]));
            }
            y[i] = {output.quant(re * outputScale) / output.scale,
                    output.quant(im * outputScale) / output.scale};
        }
    }
    std::copy_n(q.data() + length, history, mxGetComplexDoubles(out[1]));
}

void agc(mxArray** out, const mxArray* const* in) {
    const ComplexInput samples(in[0]);
    const auto count = mxGetNumberOfElements(in[0]);
    const auto* spec = real_data(in[1]);
    const Format adc(spec[0], spec[1]), detector(spec[2], spec[3]),
        square(spec[4], spec[5]), acc(spec[6], spec[7]);
    const auto* gains = real_data(in[2]);
    const auto maxIndex = static_cast<int>(mxGetNumberOfElements(in[2])) - 1;
    auto index = static_cast<int>(mxGetScalar(in[3]));
    const auto block = static_cast<mwSize>(mxGetScalar(in[4]));
    const auto lo = mxGetScalar(in[5]);
    const auto hi = mxGetScalar(in[6]);
    const bool frozen = mxGetScalar(in[7]) != 0;
    const double detectorScale = std::ldexp(1.0, detector.fraction - adc.fraction);
    const double squareScale = std::ldexp(1.0, square.fraction - 2 * detector.fraction);
    const double accScale = std::ldexp(1.0, acc.fraction - square.fraction);

    out[0] = mxCreateDoubleMatrix(count, 1, mxCOMPLEX);
    out[1] = mxCreateDoubleMatrix(count / block, 1, mxREAL);
    auto* y = mxGetComplexDoubles(out[0]);
    auto* blockIndices = real_data(out[1]);
    for (mwIndex start = 0; start < count; start += block) {
        blockIndices[start / block] = index;
        const double gain = gains[index];
        double energy = 0;
        for (mwIndex i = start; i < start + block; ++i) {
            const auto x = samples.at(i);
            const double re = adc.quant(gain * x.real * adc.scale);
            const double im = adc.quant(gain * x.imag * adc.scale);
            y[i] = {re / adc.scale, im / adc.scale};
            if (!frozen) {
                const double dRe = detector.quant(re * detectorScale);
                const double dIm = detector.quant(im * detectorScale);
                const double sq = square.quant((dRe * dRe + dIm * dIm) * squareScale);
                energy = acc.quant(energy + sq * accScale);
            }
        }
        if (!frozen && energy > 0) {
            if (energy <= lo) index = std::min(index + 1, maxIndex);
            else if (energy >= hi) index = std::max(index - 1, 0);
        }
    }
    out[2] = mxCreateDoubleScalar(index);
}

void search(mxArray** out, const mxArray* const* in) {
    const ComplexInput signal(in[0]);
    const auto* spec = real_data(in[1]);
    const Format input(spec[0], spec[1]), despread(spec[2], spec[3]),
        coherent(spec[4], spec[5]), scaled(spec[6], spec[7]), square(spec[8], spec[9]),
        energy(spec[10], spec[11]);
    const auto count = mxGetNumberOfElements(in[0]);
    const auto* pnI = real_data(in[2]);
    const auto* pnQ = real_data(in[3]);
    const auto* delays = real_data(in[4]);
    const auto hypotheses = mxGetNumberOfElements(in[4]);
    const auto osr = static_cast<mwSize>(mxGetScalar(in[5]));
    const auto window = static_cast<mwSize>(mxGetScalar(in[6]));
    const auto chips = mxGetNumberOfElements(in[2]);
    const double desScale = std::ldexp(1.0, despread.fraction - input.fraction);
    const double cohScale = std::ldexp(1.0, coherent.fraction - despread.fraction);
    const double outScale = std::ldexp(1.0, scaled.fraction - coherent.fraction) / window;
    const double squareScale = std::ldexp(1.0, square.fraction - 2 * scaled.fraction);
    const double energyScale = std::ldexp(1.0, energy.fraction - square.fraction);
    std::vector<mxComplexDouble> q(count);
    for (mwIndex i = 0; i < count; ++i) {
        const auto s = signal.at(i);
        q[i] = {input.quant(s.real * input.scale), input.quant(s.imag * input.scale)};
    }
    const bool wideAccumulator = coherent.fraction >= despread.fraction
        && window * std::max(-despread.lower, despread.upper) * cohScale <= coherent.upper;

    out[0] = mxCreateDoubleMatrix(hypotheses, 1, mxREAL);
    auto* inst = real_data(out[0]);
    for (mwIndex h = 0; h < hypotheses; ++h) {
        const auto delay = static_cast<mwIndex>(delays[h]);
        double total = 0;
        for (mwIndex start = 0; start < chips; start += window) {
            double re = 0;
            double im = 0;
            for (mwIndex i = start; i < start + window; ++i) {
                const auto sample = q[delay + i * osr];
                const double desRe = despread.quant((sample.real * pnI[i] + sample.imag * pnQ[i]) * desScale);
                const double desIm = despread.quant((sample.imag * pnI[i] - sample.real * pnQ[i]) * desScale);
                re += desRe * cohScale;
                im += desIm * cohScale;
                if (!wideAccumulator) {
                    re = coherent.quant(re);
                    im = coherent.quant(im);
                }
            }
            re = scaled.quant(re * outScale);
            im = scaled.quant(im * outScale);
            const double sq = square.quant((re * re + im * im) * squareScale);
            total = energy.quant(total + sq * energyScale);
        }
        inst[h] = total;
    }
}

void fingers(mxArray** out, const mxArray* const* in) {
    constexpr mwSize chipsPerSymbol = 64;
    const ComplexInput signal(in[0]);
    const auto* spec = real_data(in[1]);
    const Format input(spec[0], spec[1]), des(spec[2], spec[3]);
    const auto* pnI = real_data(in[2]);
    const auto* pnQ = real_data(in[3]);
    const auto* delays = real_data(in[4]);
    const auto* active = real_data(in[5]);
    const auto* walsh = real_data(in[6]);
    const auto* coefficients = real_data(in[7]);
    const auto osr = static_cast<mwSize>(mxGetScalar(in[8]));
    const auto symbols = mxGetNumberOfElements(in[2]) / chipsPerSymbol;
    const auto fingers = mxGetNumberOfElements(in[4]);
    const mwSize dimensions[] = {symbols, fingers, 2};
    const double desScale = std::ldexp(1.0, des.fraction - input.fraction);
    out[0] = mxCreateNumericArray(3, dimensions, mxDOUBLE_CLASS, mxCOMPLEX);
    auto* output = mxGetComplexDoubles(out[0]);
    double desPeak = 0;
    double accPeak[2] = {0, 0};

    for (mwIndex f = 0; f < fingers; ++f) {
        if (!active[f]) continue;
        std::vector<mxComplexDouble> despread(symbols * chipsPerSymbol);
        const auto delay = static_cast<mwIndex>(delays[f]);
        for (mwIndex i = 0; i < despread.size(); ++i) {
            const auto value = signal.at(delay + i * osr);
            const auto re = input.quant(value.real * input.scale);
            const auto im = input.quant(value.imag * input.scale);
            const auto dRe = des.quant((re * pnI[i] + im * pnQ[i]) * desScale);
            const auto dIm = des.quant((im * pnI[i] - re * pnQ[i]) * desScale);
            despread[i] = {dRe, dIm};
            desPeak = std::max({desPeak, std::abs(dRe), std::abs(dIm)});
        }
        for (mwIndex channel = 0; channel < 2; ++channel) {
            const auto* format = spec + 4 + channel * 8;
            const Format acc(format[0], format[1]), shift(format[2], format[3]),
                coef(format[4], format[5]), symbol(format[6], format[7]);
            const double accScale = std::ldexp(1.0, acc.fraction - des.fraction);
            const double shiftScale = std::ldexp(1.0, shift.fraction - acc.fraction - 6);
            const double gain = coef.quant(coefficients[channel] * coef.scale)
                * std::ldexp(1.0, symbol.fraction - shift.fraction - coef.fraction);
            const bool exact = acc.fraction >= des.fraction
                && chipsPerSymbol * desPeak * accScale <= acc.upper;
            for (mwIndex s = 0; s < symbols; ++s) {
                double re = 0;
                double im = 0;
                for (mwIndex chip = 0; chip < chipsPerSymbol; ++chip) {
                    const auto value = despread[s * chipsPerSymbol + chip];
                    const double weight = channel ? walsh[chip] : 1;
                    re += value.real * weight * accScale;
                    im += value.imag * weight * accScale;
                    if (!exact) {
                        re = acc.quant(re);
                        im = acc.quant(im);
                    }
                }
                accPeak[channel] = std::max({accPeak[channel], std::abs(re) / acc.scale,
                                            std::abs(im) / acc.scale});
                output[s + f * symbols + channel * symbols * fingers] = {
                    symbol.quant(shift.quant(re * shiftScale) * gain) / symbol.scale,
                    symbol.quant(shift.quant(im * shiftScale) * gain) / symbol.scale};
            }
        }
    }
    out[1] = mxCreateDoubleScalar(desPeak / des.scale);
    out[2] = mxCreateDoubleScalar(accPeak[0]);
    out[3] = mxCreateDoubleScalar(accPeak[1]);
}

void pilot(mxArray** out, const mxArray* const* in) {
    const ComplexInput samples(in[0]);
    const auto rows = mxGetM(in[0]);
    const auto fingers = mxGetN(in[0]);
    const auto* segments = real_data(in[1]);
    const auto* active = real_data(in[2]);
    const auto* spec = real_data(in[4]);
    const auto window = static_cast<mwSize>(mxGetScalar(in[5]));
    const auto middle = window / 2;
    const Format symbol(spec[0], spec[1]), acc(spec[2], spec[3]), result(spec[4], spec[5]);
    const double accScale = std::ldexp(1.0, acc.fraction - symbol.fraction);
    const double outputScale = std::ldexp(1.0, result.fraction - acc.fraction)
        / std::ldexp(1.0, std::ceil(std::log2(window)));
    out[1] = mxDuplicateArray(in[3]);
    auto* state = out[1];
    auto get = [&](const char* name) { return mxGetField(state, 0, name); };
    auto* bufSamples = mxGetComplexDoubles(get("samples"));
    auto* bufSegments = real_data(get("segments"));
    auto* activeSeg = real_data(get("activeSeg"));
    auto* nextSeg = real_data(get("nextSeg"));
    auto* activeQ = mxGetComplexDoubles(get("activeQ"));
    auto* nextQ = mxGetComplexDoubles(get("nextQ"));
    auto* filled = real_data(get("filled"));
    const auto start = static_cast<mwIndex>(*filled);
    const auto skip = start < middle ? std::min(rows, middle - start) : 0;
    const auto count = rows - skip;
    out[0] = mxCreateDoubleMatrix(count, fingers, mxCOMPLEX);
    auto* output = mxGetComplexDoubles(out[0]);
    double peak = 0;
    const auto update = [&](mxComplexDouble& sum, mxComplexDouble sample, double sign) {
        sum.real = acc.quant(sum.real + sign * sample.real * accScale);
        sum.imag = acc.quant(sum.imag + sign * sample.imag * accScale);
    };

    for (mwIndex f = 0; f < fingers; ++f) {
        for (mwIndex i = 0; i < rows; ++i) {
            const auto ring = (start + i) % window + f * window;
            const auto before = bufSamples[ring];
            const auto beforeSeg = bufSegments[ring];
            const auto frameIndex = i + f * rows;
            mxComplexDouble incoming{0, 0};
            double seg = -1;
            if (active[frameIndex]) {
                const auto sample = samples.at(frameIndex);
                incoming = {symbol.quant(sample.real * symbol.scale),
                            symbol.quant(sample.imag * symbol.scale)};
                seg = segments[frameIndex];
            }
            bufSamples[ring] = incoming;
            bufSegments[ring] = seg;
            const auto center = (start + i + 1 + middle) % window + f * window;
            const auto centerSeg = bufSegments[center];
            if (centerSeg != activeSeg[f]) {
                activeQ[f] = centerSeg >= 0 && centerSeg == nextSeg[f]
                    ? nextQ[f] : mxComplexDouble{0, 0};
                activeSeg[f] = centerSeg;
                nextSeg[f] = -1;
                nextQ[f] = {0, 0};
            }
            if (activeSeg[f] >= 0 && beforeSeg == activeSeg[f]) {
                update(activeQ[f], before, -1);
            }
            if (seg >= 0) {
                if (seg == activeSeg[f]) {
                    update(activeQ[f], incoming, 1);
                } else {
                    if (seg != nextSeg[f]) {
                        nextSeg[f] = seg;
                        nextQ[f] = {0, 0};
                    }
                    update(nextQ[f], incoming, 1);
                }
            }
            if (i >= skip && activeSeg[f] >= 0) {
                peak = std::max({peak, std::abs(activeQ[f].real), std::abs(activeQ[f].imag)});
                output[i - skip + f * count] = {
                    result.quant(activeQ[f].real * outputScale) / result.scale,
                    result.quant(activeQ[f].imag * outputScale) / result.scale};
            }
        }
    }
    *filled = start + rows;
    out[2] = mxCreateDoubleScalar(peak / acc.scale);
}
}

void mexFunction(int outputs, mxArray** out, int inputs, const mxArray** in) {
    char mode[8];
    if (!inputs || mxGetString(in[0], mode, sizeof(mode)) != 0) {
        mexErrMsgIdAndTxt("n3:Frontend", "Expected a mode string.");
    }
    if (std::strcmp(mode, "fir") == 0 && inputs == 5 && outputs == 2) return fir(out, in + 1);
    if (std::strcmp(mode, "agc") == 0 && inputs == 9 && outputs == 3) return agc(out, in + 1);
    if (std::strcmp(mode, "search") == 0 && inputs == 8 && outputs == 1) return search(out, in + 1);
    if (std::strcmp(mode, "fingers") == 0 && inputs == 10 && outputs == 4) return fingers(out, in + 1);
    if (std::strcmp(mode, "pilot") == 0 && inputs == 7 && outputs == 3) return pilot(out, in + 1);
    mexErrMsgIdAndTxt("n3:Frontend", "Invalid mode or number of arguments.");
}
