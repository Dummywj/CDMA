# Streaming receiver integration and H1 verification

## Interface and timing

| Port group | Contract |
| --- | --- |
| `clk`, `rst` | 64 clocks per chip. Synchronous active-high reset aborts the stream. |
| `sample_strobe`, `sample_ready`, `adc_i/q` | Wait for startup readiness, then transfer one signed ADC I/Q sample every 16 clocks. A transfer occurs at a rising edge with strobe and ready high. |
| `agc_freeze`, `gain_idx`, `gain_valid` | Freeze is sampled on the first ADC sample of each 1024-sample block. The signed 7-bit index starts at zero. Each decision applies to the entire next block at the external VGA. |
| `cfg_init_sys_chip`, `cfg_init_pn_phase`, `cfg_init_frame_offset` | Sampled on the first edge out of reset. The timing outputs report a 48-bit system chip count, a 15-bit PN phase, and the 15-bit frame offset. The PN effective phase is the sum of the latter two fields modulo 32768. The first logical chip belongs to frame zero irrespective of the initial system chip count. |
| `search_enable`, `cfg_search_win_start/len`, `window_error` | Sampled on the Searcher frame boundary. Offsets and length are in 4× ADC samples, with the last offset at most 63. Each enabled window must contain a noise-floor sample after peak exclusion. The default sweep period is one frame. Reconfiguring the window starts a fresh IIR and finger-manager decision while retaining the previous published assignment until the new result. |
| `cfg_pilot_walsh`, `cfg_traffic_walsh` | Two packed 64-bit Walsh lanes per port, with finger 0 in the low lane and bit 0 applied to the first chip. A set bit selects −1. Sampled on the Searcher frame boundary. |
| `cfg_rate_rep`, `cfg_n_total`, `cfg_n_payload`, `cfg_terminated` | Sampled on the same frame boundary and carried to the corresponding frame at the fingers, MRC, and decoder. For the IS-95 traffic frame use repetition 1/2/4 and respective trellis lengths 192/96/48. |
| `bit_valid`, `bit_ready`, `bit_out`, `frame_done` | Transfer payload in forward order on rising edges with both handshake signals high. Finish draining a frame before the next decoder start handshake is due. The single deinterleaver must complete its next frame handoff and drain before accepting the subsequent aligned symbol. |

The MF outputs its first sample 16 clocks after the first ADC transfer. The delay buffer trims the first 47 outputs once. At logical chip `c`, the Searcher strobe occurs when aligned sample `4*c+63` has just been committed. The Searcher increments its read-age baseline as new samples arrive during the scan. The four-chip delayed Finger strobe occurs when aligned sample `4*c+79` is available, so its two sample ages are `79-delay_0` and `79-delay_1`. Both Finger reads occur before the next sample advances the buffer.

The top applies Searcher decisions to fingers at the next delayed Finger frame boundary. Pending assignments can arrive while the preceding frame still has chips in flight. A 16-bit segment counter for each slot increments on that slot's change indication. The 63-symbol pilot MA latency requires 63 extra input symbols to finish the last requested frame. At MRC frame handoff, the top saves `frame_any_active` and forces the transferred payload bits to zero for an empty frame, while comparing the actual Viterbi midpoint codes for its zero soft input.

## Reproduction

```sh
hardware/link/tb/top/run_regression.sh
hardware/link/tb/top/run_area.sh
```

The first command writes `results/link-rtl/top/regression/summary.csv` and exits nonzero if any case fails. The reference exporter instruments a copy of `link_fx_run.m` to record each boundary. Tx timing follows the configured PN phase in the sync-hook case, and only finger 1 uses the alternate Walsh code. The window-change reference applies the published Searcher reconfiguration semantics to the canonical `link_fx_searcher_step`.

The comparator checks applied and newly decided gain indices for every complete ADC block, MF I/Q, Searcher instantaneous and IIR energies, both peaks, noise floor, decisions and actual frame-boundary assignments, both hHat lanes, pre-deinterleave MRC soft, the repetition-combined soft values and Viterbi input codes, and every payload bit. It checks event counts, sequential timing state, frame activity and the Searcher decision deadline. The negative case adds one LSB to the first expected MF I code and requires the comparator to stop at sample zero.

The wide calls use the stock 49-sample window except for the hooks case, which starts with offset 2 and 49 samples and changes to offset 0 and 64 samples in the third sweep. The hooks also exercise the 48-bit counter rollover, PN phase wrap, a 1234-chip frame offset, and Walsh 5 on an active second finger. The QS draws use the project sampler with path powers 1 and 0.36, nominal Eb/N0 of 15 dB, and strata 1, 4 and 8 for both delay geometries. The strongest stratum uses the greatest total gain of 128 seeded draws and 2400 bit/s to exercise Viterbi clipping. The power profile steps from 0 dB to +10 dB and back, then to −10 dB and back, with the VGA loop enabled throughout.

## Regression results

MATLAB R2025b generated the wide vectors and random tables 01–07 on `cherry-lite` and the vectors for tables 08–25 on `cherry-server`. All RTL comparisons ran on `cherry-lite` using Verilator 5.020 or Icarus 12.0. The final case-by-case table is `results/link-rtl/top/final/summary.csv`.

| Configuration | Cases | Frames | MF samples | AGC blocks | Searcher decisions | hHat and MRC symbols each | Viterbi codes | Payload bits | Mismatches |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Wide, Verilator | 13 | 77 | 7,780,671 | 7,587 | 77 | 29,568 | 26,400 | 12,584 | 0 |
| Random widths, Verilator | 50 | 150 | 15,558,150 | 15,150 | 150 | 57,600 | 57,600 | 27,600 | 0 |
| Wide short AWGN, Icarus | 1 | 2 | 212,859 | 207 | 2 | 768 | 768 | 368 | 0 |

| Wide coverage | Cases | Result |
| --- | ---: | --- |
| AWGN 9600 at 0.5, 2 and 3.5 dB | 3 | Bit-exact at all boundaries. The 0.5 dB call had 423 reference bit errors over 20 measured frames. |
| AWGN 4800 and 2400 at 2 dB | 2 | Bit-exact at all boundaries. |
| QS [2, 7] and [2, 7.5] | 6 | Bit-exact in strata 1, 4 and 8 for each geometry. The strong 2400 bit/s calls produced 180 and 161 clipped Viterbi soft codes, respectively. |
| Received-power steps | 1 | Bit-exact through 22 frames, including 1,124 changes in VGA gain index. |
| Synchronization and runtime window reconfiguration | 1 | Bit-exact through five frames. The observed Searcher decision bound was 200 clocks with 64 hypotheses and 155 clocks with 49. |
| MF comparator with a 1 LSB reference change | 1 | Detected sample zero I code `−219934` against perturbed expected code `−219933`. |

The 25 tables are the shared `rand_01` through `rand_25` generated with seed 20261120. Both integer and fractional widths vary across the sweep at all 37 nodes. The minimum ADC and MF coefficient widths are 5 and 7 bits. Traceback depths span 24 to 192. Each table replays a 9600 bit/s AWGN call at 2 dB and a QS [2, 7.5] call from stratum 4. As examples, the reference logged 76,411 receiver saturation events for table 04 on AWGN and 287,497 for table 10 on QS.

## Wide sky130 area

Yosys 0.33 on `cherry-lite` used the H0 synthesis flow with sky130 HD TT at 25 °C and 1.80 V. The synthesis retained module hierarchy and mapped memories to flip-flop arrays. The table includes each module's instantiated arithmetic primitives. The top's own area covers integration control and interface logic. Raw tool logs, JSON and CSV are in `results/link-rtl/top/area/`.

| Module | Area (µm²) |
| --- | ---: |
| PN generator | 10,485.0560 |
| AGC | 88,132.0256 |
| Matched FIR | 459,831.0144 |
| Delay buffer | 349,131.0944 |
| Searcher | 731,355.1776 |
| Fingers | 121,830.5952 |
| Pilot MA | 1,413,496.9056 |
| MRC and deinterleaver | 707,683.7248 |
| Viterbi | 2,878,413.1264 |
| Top control | 25,749.6960 |
| **Full receiver** | **6,786,108.4160** |
