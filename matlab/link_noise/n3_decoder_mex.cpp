// MATLAB entry point for the same bit-true fixed decoder used by N3 replay.
#include "mex.h"
#include <array>
#include <cstdint>

extern "C" void n3_vit_replay(const double*, const double*, int, int, int,
                              int, int, int, int, uint16_t*, uint64_t*, uint8_t*);

void mexFunction(int outputs, mxArray** out, int inputs, const mxArray** in) {
    constexpr int payload = 184;
    if (inputs != 6 || outputs != 1 || mxGetNumberOfElements(in[0]) != 384) {
        mexErrMsgIdAndTxt("n3:Decoder", "Expected a 192-step frame and five decoder settings.");
    }
    std::array<int, 5> config;
    for (int field = 0; field < 5; ++field) {
        config[field] = static_cast<int>(mxGetScalar(in[field + 1]));
    }
    std::array<uint8_t, payload> decoded;
    uint64_t maxCandidate;
    n3_vit_replay(mxGetDoubles(in[0]), nullptr, 1, config[0], config[1],
                 config[2], config[3], config[4], 0, nullptr, &maxCandidate, decoded.data());
    out[0] = mxCreateDoubleMatrix(payload, 1, mxREAL);
    auto* result = mxGetDoubles(out[0]);
    for (int bit = 0; bit < payload; ++bit) result[bit] = decoded[bit];
}
