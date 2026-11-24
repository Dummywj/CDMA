// Streaming component-magnitude distributions for the MATLAB receiver.
#include "mex.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>

namespace {

const char* nodeNames[] = {
#include "hist_names.h"
};
constexpr int nodes = sizeof(nodeNames) / sizeof(nodeNames[0]);
constexpr int subdivisions = 64;
constexpr int minExponent = -52;
constexpr int maxExponent = 22;
constexpr int bins = 1 + subdivisions * (maxExponent - minExponent + 1);

struct Distribution {
    double maximum = 0;
    long double sumSquares = 0;
    std::array<std::uint64_t, bins> count{};

    void add(double value) {
        const double magnitude = std::abs(value);
        maximum = std::max(maximum, magnitude);
        sumSquares += value * value;
        if (magnitude == 0) {
            ++count[0];
            return;
        }
        int exponent;
        const double normalized = std::frexp(magnitude, &exponent) * 2;
        const int slice = static_cast<int>((normalized - 1) * subdivisions);
        const int index = 1 + (exponent - 1 - minExponent) * subdivisions + slice;
        ++count[std::clamp(index, 1, bins - 1)];
    }
};

std::array<Distribution, nodes> distributions;

int nodeIndex(std::string name) {
    if (name.size() >= 3 &&
        (name.compare(name.size()-3, 3, ".re") == 0 || name.compare(name.size()-3, 3, ".im") == 0)) {
        name.resize(name.size()-3);
    }
    for (int node = 0; node < nodes; ++node) {
        if (name == nodeNames[node]) return node;
    }
    return -1;
}

void record(const mxArray* array, double scale, Distribution& distribution) {
    const auto count = mxGetNumberOfElements(array);
    if (mxIsComplex(array)) {
        const auto* values = mxGetComplexDoubles(array);
        for (mwIndex i = 0; i < count; ++i) {
            distribution.add(scale * values[i].real);
            distribution.add(scale * values[i].imag);
        }
    } else {
        const auto* values = mxGetDoubles(array);
        for (mwIndex i = 0; i < count; ++i) distribution.add(scale * values[i]);
    }
}

void fir(const mxArray* input, const mxArray* taps, double scale) {
    auto& products = distributions[nodeIndex("mf.product")];
    auto& prefixes = distributions[nodeIndex("mf.acc")];
    const auto numTaps = mxGetNumberOfElements(taps);
    const auto* h = mxGetDoubles(taps);
    const auto* x = mxGetDoubles(input);
    const auto numSamples = mxGetNumberOfElements(input);
    // Match direct-form tap order, including the partial running sums.
    for (mwIndex i = numTaps - 1; i < numSamples; ++i) {
        double acc = 0;
        for (mwIndex k = 0; k < numTaps; ++k) {
            const double product = x[i-k] * h[k];
            acc += product;
            products.add(scale * product);
            prefixes.add(scale * acc);
        }
    }
}

} // namespace

void mexFunction(int, mxArray* output[], int, const mxArray* input[]) {
    char action[16];
    mxGetString(input[0], action, sizeof(action));
    if (std::strcmp(action, "record") == 0) {
        char name[96];
        mxGetString(input[1], name, sizeof(name));
        const int node = nodeIndex(name);
        if (node >= 0) record(input[2], std::exp2(-mxGetScalar(input[3])), distributions[node]);
    } else if (std::strcmp(action, "fir") == 0) {
        const double scale = std::exp2(-mxGetScalar(input[4]));
        fir(input[1], input[3], scale);
        fir(input[2], input[3], scale);
    } else if (std::strcmp(action, "reset") == 0) {
        distributions = {};
    } else if (std::strcmp(action, "report") == 0) {
        output[0] = mxCreateDoubleMatrix(nodes, 2, mxREAL);
        output[1] = mxCreateDoubleMatrix(nodes, bins, mxREAL);
        auto* moments = mxGetDoubles(output[0]);
        auto* histogram = mxGetDoubles(output[1]);
        for (int node = 0; node < nodes; ++node) {
            moments[node] = distributions[node].maximum;
            moments[node + nodes] = static_cast<double>(distributions[node].sumSquares);
            for (int bin = 0; bin < bins; ++bin) {
                histogram[node + nodes * bin] = static_cast<double>(distributions[node].count[bin]);
            }
        }
    } else {
        mexErrMsgIdAndTxt("heuristic:HistAction", "Unknown histogram command.");
    }
}
