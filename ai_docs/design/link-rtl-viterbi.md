# Receiver Viterbi RTL

`rx_viterbi` implements the K=9, rate-1/2 decoder with octal generators 753 and 561. It consumes post-repetition signed `rake.soft` samples and produces payload bits. One ACS evaluates one destination state per clock. The width defaults come from the generated `link_width_pkg.svh`.

## Interface

| Port | Direction | Timing and meaning |
| --- | --- | --- |
| `clk`, `rst_n` | Input | System clock at 64 clocks per chip. Active-low synchronous reset aborts the current frame. |
| `frame_start`, `frame_ready` | In, out | At a rising edge with both high, latch the frame configuration. The decoder is ready again when the current frame completes. |
| `cfg_n_total[7:0]` | Input | 1 to 192 trellis steps, including any tail bits. Standard traffic lengths are 192, 96, and 48. |
| `cfg_n_payload[7:0]` | Input | 0 to `cfg_n_total`. A zero-length payload completes without output transfers. |
| `cfg_terminated` | Input | Selects state zero as the final traceback anchor. Otherwise, use the highest state with the minimum final metric. |
| `soft_valid`, `soft_ready`, `soft_in` | In, out, in | Following the frame-start edge, transfer exactly `2*cfg_n_total` signed `W_RK_SOFT`-bit codes in trellis order. The first code of each pair corresponds to generator 753. Each code represents `soft_in * 2^(-F_RK_SOFT)`. |
| `soft_code_valid`, `soft_code` | Output | Combinational `vit.soft` probe. Valid on each input transfer. The code is unsigned `VIT_Q` bits, with zero the strongest encoded zero. |
| `bit_valid`, `bit_ready`, `bit_out` | Out, in, out | Transfer one payload bit at each rising edge with both handshake signals high, starting with payload bit zero. Data stays stable under backpressure. |
| `frame_done` | Output | One-cycle pulse after the last payload transfer or after traceback for an empty payload. |

The upstream interface holds each valid sample until it is accepted. `rx_mrc_deint.frame_start` and `soft_out` can drive the decoder's corresponding start and `soft_in`, with separate ready signals for the two transfers. The receiver top owns the `link_fx_run` policy that substitutes a zero payload for a frame with no active finger.

## Datapath and latency

The decoder uses the `vit_decode.m` soft-input convention with `scale=1`. For a scaled input `x`, MATLAB rounds `(2^q-1)/2 - x` to nearest, ties toward positive infinity, and clips to the unsigned code range. RTL implements this as `2^(q-1) + floor(-x)` with clipping. Very fine fractional formats also preserve the binary64 rounding at the midpoint subtraction. The branch path forms all four costs in four clocks from the input pair and its exact complements. Valid RTL tables have `2 <= VIT_Q <= 13`, `VIT_BW >= VIT_Q+1`, `2 <= VIT_MW <= 40`, `-52 <= VIT_SHIFT <= 52`, and a positive `VIT_TB_DEPTH`.

ACS clips each candidate path metric before comparing. It chooses the lower predecessor on ties. It scans states in ascending order, updating the best state on equal scores, and subtracts the minimum from all reachable states in a second 256-cycle sweep. The two path banks have fixed roles. The ACS writes the raw bank, and normalization writes the bank read by the next ACS. The normalized bank splits predecessor parity into two memories to provide both reads in the same cycle.

Effective traceback depth `D` is `min(VIT_TB_DEPTH, cfg_n_total)`. At each step past the window depth, traceback emits its oldest decision internally. At the final step, one traceback produces the trailing bits and the final window-edge decision from the same anchor. Decoded bits are buffered for forward-order output.

For `N = cfg_n_total`, branch, ACS and normalization take `516*N` cycles after the inputs arrive. Traceback adds `max(1, N-D)*(D+1)` cycles. The first payload transfer can occur at the next rising edge, and a ready sink accepts one bit per clock. The 192-step wide frame with 184 payload bits takes 99,449 cycles from the last soft transfer through the final bit with a ready sink. Across supported depths at 192 steps, the maximum with a 192-bit ready sink is 108,576 cycles after the input load. A complete frame remains below 7% of the 20 ms budget at the H0 clock.

| Storage | Organization | Wide bits |
| --- | --- | ---: |
| `vit_in_even`, `vit_in_odd` | 2 × 192 × `VIT_Q` | 4,992 |
| `pm_raw`, `pm_even`, `pm_odd` | (256 + 128 + 128) × `(VIT_MW+1)` | 10,752 |
| `surv_ram` | `min(VIT_TB_DEPTH,192)` rows × 256 bits, single-bit read and write | 49,152 |
| `dec_buf` | 192 × 1 | 192 |

## Reproduction

Run from the repository root. The first invocation runs wide and narrow regression cases, and the second measures standard-cell area. Explicit JSON paths may also be passed to run a selected set of tables.

```sh
hardware/link/tb/viterbi/run.sh
hardware/link/tb/viterbi/run.sh --synth
```

The MATLAB generator uses `link_fx_decode_frame` directly for directed vectors. Link-generated vectors use post-repetition `link_fx_run` soft probes and check `vit_decode` slices against the first recorded link payload. The wide cases use the all-fixed link. The module-level random sweep uses fixed Rake and Viterbi with floating-point upstream stages, exercising both module boundaries independently of upstream fixed-point acquisition. Each selected table gets a noise-enabled AWGN 9600 bps case at 2 dB and a quasi-static [2, 7.5] 2400 bps case at 15 dB. The bench compares every quantized code and payload bit while exercising input bubbles, output backpressure, runtime configuration changes, and successive frames without reset. Directed cases cover soft clipping, exact half ties, normal and terminated traceback, and an empty payload.

Wide link vectors cover three AWGN points at 9600 bps including a 20-frame sequence at 0.5 dB with bit errors, 4800 and 2400 bps at 2 dB, plus three static two-path gain settings under the quasi-static model with delays [2, 7] and [2, 7.5]. The strong 2400 bps case hit the `vit.soft` rails on all 96 soft symbols. The wide 1 LSB negative check changes the expected first `vit.soft` code and requires the simulation to identify that sample.

The bench writes vectors, tool logs, and CSV results to `results/link-rtl/viterbi/`. Results were produced on `cherry-lite`.

The wide table matched all 10,570 `vit.soft` codes and 5,034 payload bits across 34 frames in both Verilator 5.020 and Icarus. The longest wide frame took 99,495 cycles after the final soft transfer with the bench's output stalls. A supplemental precision case with `rake.soft=s(53,52)`, `VIT_Q=10`, and `VIT_SHIFT=-5` matched 96 codes and 48 payload bits around the MATLAB binary64 midpoint.

| Table | `rake.soft` W/F | `q / shift / BW / MW / depth` | Frames | Soft codes | Payload bits | Mismatches |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| `wide_f1` | 38/22 | 13 / 12 / 14 / 20 / 192 | 34 | 10,570 | 5,034 | 0 |
| `random_01` | 9/6 | 3 / 2 / 5 / 13 / 32 | 9 | 1,450 | 674 | 0 |
| `random_02` | 8/5 | 4 / 5 / 6 / 14 / 24 | 9 | 1,450 | 674 | 0 |
| `random_03` | 12/10 | 10 / 8 / 12 / 17 / 40 | 9 | 1,450 | 674 | 0 |
| `random_04` | 9/5 | 6 / 4 / 8 / 11 / 128 | 9 | 1,450 | 674 | 0 |
| `random_05` | 17/14 | 12 / 11 / 13 / 21 / 32 | 9 | 1,450 | 674 | 0 |

The five narrow tables use worker A's shared generator with seed 20261120 and two tight tables. Supplemental runs matched at survivor depth 1 and at a two-bit metric width. The all-fixed link also matched for `random_04`. The final default run is recorded in `results/link-rtl/viterbi/final/summary.csv`.

Yosys 0.33 mapped the wide design to **2,878,375.59 µm²** (2.878 mm²) with the sky130 HD TT 25 °C, 1.80 V liberty and the H0 synthesis flow. This includes flip-flop implementations of the memories and their read/write logic. The log is `results/link-rtl/viterbi/sky130_wide.log`.
