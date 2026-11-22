// Bit-true K=9 Viterbi replay for N3 diagnostic sweeps on measured soft values.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>

namespace {
constexpr int states = 256;
constexpr int steps = 192;
constexpr int payload = 184;

int evenOutput(unsigned state) {
    const unsigned reg = state << 1;
    return 2 * __builtin_parity(reg & 0753) + __builtin_parity(reg & 0561);
}

int code(double sample, int shift, int largestCode) {
    const double input = largestCode * 0.5 - std::ldexp(sample, shift);
    const double floorInput = std::floor(input);
    return static_cast<int>(std::clamp(floorInput + (input - floorInput >= 0.5),
                                       0.0, static_cast<double>(largestCode)));
}

int predecessor(const std::array<uint8_t, steps * states>& history, int step, int state) {
    return ((state & 127) << 1) + history[step * states + state];
}
}

extern "C" void n3_vit_replay(const double* soft, const double* bits, int frames,
                              int q, int shift, int branchWidth, int metricWidth,
                              int depth, int skipZero, uint16_t* errors, uint64_t* maxCandidate,
                              uint8_t* decoded) {
    const int largestCode = (1 << q) - 1;
    const unsigned branchMask = (1u << branchWidth) - 1;
    const uint64_t limit = (uint64_t{1} << metricWidth) - 1;
    constexpr uint64_t invalid = std::numeric_limits<uint64_t>::max();
    std::array<int, states> outputs{};
    for (unsigned s = 0; s < states; ++s) {
        outputs[s] = evenOutput(s);
    }
    *maxCandidate = 0;

    for (int frame = 0; frame < frames; ++frame) {
        const double* symbols = soft + frame * 2 * steps;
        uint8_t* rx = decoded + frame * payload;
        std::fill_n(rx, payload, 0);
        if (!skipZero || std::any_of(symbols, symbols + 2 * steps, [](double x) { return x != 0; })) {
            std::array<uint64_t, states> current, next;
            current.fill(invalid);
            current[0] = 0;
            std::array<uint8_t, states * steps> history;
            for (int step = 0; step < steps; ++step) {
                const int a = code(symbols[2 * step], shift, largestCode);
                const int b = code(symbols[2 * step + 1], shift, largestCode);
                const unsigned branch[] = {
                    (a + b) & branchMask, (a + largestCode - b) & branchMask,
                    (largestCode - a + b) & branchMask, (2 * largestCode - a - b) & branchMask};
                uint64_t minimum = invalid;
                int best = 0;
                for (int s = 0; s < states; ++s) {
                    const int prev = (s & 127) << 1;
                    uint64_t c0 = current[prev];
                    uint64_t c1 = current[prev + 1];
                    if (c0 != invalid) {
                        c0 += branch[outputs[s]];
                        *maxCandidate = std::max(*maxCandidate, c0);
                        c0 = std::min(c0, limit);
                    }
                    if (c1 != invalid) {
                        c1 += branch[outputs[s] ^ 3];
                        *maxCandidate = std::max(*maxCandidate, c1);
                        c1 = std::min(c1, limit);
                    }
                    const bool pickOdd = c1 < c0;
                    history[step * states + s] = pickOdd;
                    next[s] = pickOdd ? c1 : c0;
                    if (next[s] <= minimum) {
                        minimum = next[s];
                        best = s;
                    }
                }
                for (int s = 0; s < states; ++s) {
                    current[s] = next[s] == invalid ? invalid : next[s] - minimum;
                }
                if (step >= depth && step - depth < payload) {
                    int state = step == steps - 1 ? 0 : best;
                    for (int previous = step; previous > step - depth; --previous) {
                        state = predecessor(history, previous, state);
                    }
                    rx[step - depth] = state >> 7;
                }
            }
            int state = 0;
            for (int step = steps - 1; step >= steps - depth; --step) {
                if (step < payload) {
                    rx[step] = state >> 7;
                }
                state = predecessor(history, step, state);
            }
        }
        if (bits) {
            const double* tx = bits + frame * payload;
            errors[frame] = 0;
            for (int bit = 0; bit < payload; ++bit) {
                errors[frame] += rx[bit] != tx[bit];
            }
        }
    }
}
