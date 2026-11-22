# Streaming RAKE RTL

The three modules consume one delay-selected MF sample per active finger per chip and produce signed soft codes for the Viterbi input. Widths and scale constants come from the generated `link_width_pkg.svh`. All three use rising-edge sampling and a synchronous active-high `rst`. One chip is 64 clocks, and one symbol is 4096 clocks. Packed finger vectors place finger 0 in the low slice and finger 1 in the high slice. Individual I/Q slices represent signed two's-complement codes.

## Interfaces and timing

| Module | Ports | Contract |
| --- | --- | --- |
| `rx_fingers` | `chip_strobe`, `pn_i_neg`, `pn_q_neg` | Strobe the chip with its aligned PN signs. A sign bit of 1 represents −1. Reset initializes the input chip position to the first chip of a symbol. |
| | `finger_active[1:0]`, `finger_segment[31:0]` | Sample on the first chip of every symbol. The top increments the 16-bit segment ID of a slot after a Searcher `fingerChanged` event, matching the MATLAB model. |
| | `mf_finger`, `mf_i`, `mf_q` | `mf_finger` selects the read age corresponding to that finger's assigned delay. The asynchronous delay-buffer read must provide the `W_MF_OUT` I/Q values on the next two rising edges after the chip strobe, first finger 0 and then finger 1. For logical chip (c) and delay (	au_f) in samples, request aligned sample (4c+	au_f). |
| | `cfg_pilot_walsh[127:0]`, `cfg_traffic_walsh[127:0]`, `cfg_rate_rep[2:0]` | Each 64-bit lane is indexed by the chip position, with 1 selecting −1. The reference fixed pilot uses Walsh 0 (all zero code bits). Traffic defaults to the configured MATLAB traffic Walsh. The RTL permits independent codes for both fingers and both channels. Coefficients use the nominal IS-98 amplitudes from the generated header with traffic repetition 1, 2, or 4. |
| | `sym_valid`, `sym_active`, `sym_segment`, `pilot_i/q`, `traffic_i/q` | One pulse 10 clocks after the strobe for chip 63. The shared PN datapath processes two fingers in two clocks. The shared multiplier then scales their four complex symbols in eight clocks. I/Q lane widths are `W_PIL_SYM` and `W_RK_SYM`. Inactive fingers produce zero symbols. |
| `rx_pilot_ma` | `sym_valid`, `sym_active`, `sym_segment`, `pilot_i/q`, `traffic_i/q` | Wire to the finger outputs. Each finger uses a 127-entry pilot and segment ring, a 63-entry traffic ring, and two running accumulators. |
| | `aligned_valid`, `aligned_active`, `hhat_i/q`, `aligned_i/q` | Pulse eight clocks after accepting a symbol, beginning with input symbol 63 (zero-based). Output refers to the symbol 63 positions earlier. The center segment determines the estimated channel, and an inactive center yields zero I/Q. Lane widths are `W_PIL_HHAT` and `W_RK_SYM`. |
| `rx_mrc_deint` | `aligned_valid`, `aligned_active`, `hhat_i/q`, `aligned_i/q`, `cfg_rate_rep[2:0]` | Wire to the pilot MA outputs. The first accepted aligned symbol starts the first 384-symbol frame. The combiner samples the rate at each aligned frame start. A top with per-frame rate changes must supply the rate corresponding to the delayed aligned frame here and the current input symbol's rate at the fingers. A shared rate is sufficient for a constant-rate call. |
| | `mrc_valid`, `mrc_soft` | Pulse five clocks after each accepted aligned symbol. The signed `W_RK_SOFT` code is the pre-deinterleave MRC soft value. Each finger's real product sum is rounded once before the saturating sum across fingers. |
| | `frame_start`, `frame_ready`, `frame_any_active` | Last MRC output opens the frame handshake. Transfer at a rising edge with both start and ready high. The activity flag covers all 384 aligned symbols. The top uses the flag for MATLAB's zero-payload policy on empty frames. |
| | `soft_valid`, `soft_ready`, `soft_out` | Transfer signed `W_RK_SOFT` codes to `rx_viterbi.soft_in` in trellis order when valid and ready are high. There are `384/R` transfers. Data stays stable during a stall. The deinterleaver reads one RAM entry per clock once the frame handshake completes, so a ready sink takes 384 clocks for any supported rate. With the single frame buffer, the previous drain must finish before the next aligned symbol arrives. |

The MA selects the center tag, promotes a matching next accumulator when the center segment changes, subtracts an outgoing sample only from its matching active segment, and adds the current sample to the appropriate accumulator. Each arithmetic update quantizes separately at `pilot.maAcc`. Each finger uses one clock to read the center location, one to read the oldest pilot and delayed traffic, and two clocks for arithmetic. The estimate always divides by 128, including startup and segment boundaries. Fill counts suppress uninitialized RAM entries. The upstream receiver supplies 63 tail symbols to obtain the final frame's aligned estimates, as in the fixed model.

The MRC shares one multiplier across real and imaginary components of two fingers. The two full-precision products are summed before `rake.weighted` quantization. The MRC and repetition sums share one adder with exact binary-point alignment and separate output quantizers. The deinterleaver writes at the zero-based address `64*(n % 6) + bitrev6(floor(n/6))`, then reads addresses 0 through 383. Repetition 1 bypasses `rake.repAcc`, while repetition 2 and 4 quantize each addition at that node and then quantize each group to `rake.soft`.

| Memory | Bits | Wide |
| --- | ---: | ---: |
| Pilot I/Q and segment tags | `254 * (2*W_PIL_SYM + 17)` | 23,622 |
| Delayed traffic I/Q and activity | `126 * (2*W_RK_SYM + 1)` | 9,702 |
| Deinterleaver | `384 * W_RK_SOFT` | 14,592 |

## Verification and area

`hardware/link/tb/rake/run.sh` generates vectors using a probe-only copy of the current `link_fx_run.m` under the results tree. The test uses actual MF outputs and canonical MATLAB fixed-point operations. AWGN uses the Searcher's assignments. QS uses two fixed paths at 2 and 7.5 chips and forces one finger to deactivate, reactivate, and change delay on separate frame boundaries. It also selects a different traffic Walsh code for that finger. Every run checks four frames, each of the finger and aligned I/Q lanes, activity, MRC output, and the repetition-combined soft stream. The sink adds stalls during frame start and soft transfers. The negative test changes one expected MRC LSB and requires detection at symbol zero.

| Width table | AWGN and QS cases | Result |
| --- | --- | --- |
| `wide_f1` | Both channels at 9600, 4800, 2400 bit/s | 6/6 passed, zero mismatches |
| `rake_narrow_1` through `rake_narrow_5` | Both channels per table, rotating through all three rates | 10/10 passed, zero mismatches |

The five random tables independently vary integer and fractional widths at `mf.out` and every RAKE node. The exporter loads them through the committed MATLAB width-table interface. Upstream node widths use the wide baseline, keeping this a module regression. The script also accepts explicit JSON paths.

Run `hardware/link/tb/rake/run.sh --area` for the wide-table mapping. The following Yosys 0.33 results use the sky130 HD TT 25 °C 1.80 V Liberty on `cherry-lite`. They include the memories mapped to flip-flops and multiplexers.

| Module | Area (µm²) |
| --- | ---: |
| `rx_fingers` | 116,130.128 |
| `rx_pilot_ma` | 1,402,547.654 |
| `rx_mrc_deint` | 662,042.451 |

Logs and CSV results are under `results/link-rtl/rake/`.
