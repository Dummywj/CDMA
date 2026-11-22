# Receiver RTL front end

The four modules run on the 64× chip clock. An ADC sample arrives every 16 clocks and an aligned chip strobe arrives every 64 clocks. All resets are synchronous, active-high `rst`. The `clk` input is shared. I/Q ports are signed two's-complement codes whose binary points come from `link_width_pkg.svh`.

## Port and timing contract

| Module | Inputs in addition to `clk` and `rst` | Outputs | Sampling and latency |
| --- | --- | --- | --- |
| `rx_agc` | `sample_strobe`, `adc_i`, `adc_q` (`W_ADC_OUT`), `freeze` | `gain_idx` (signed 7 bits), `gain_valid` | Accepts each ADC sample on its strobe. Updates the index and pulses valid three clock edges after the last sample of every block, including a frozen block. |
| `rx_mf` | `sample_strobe`, `adc_i`, `adc_q` (`W_ADC_OUT`) | `sample_ready`, `mf_valid`, `mf_i`, `mf_q` (`W_MF_OUT`) | Accepts at a rising edge with strobe and ready. The corresponding output and valid appear after the edge 16 clocks later. That edge can also accept the next sample. |
| `rx_delay_buf` | `mf_valid`, `mf_i`, `mf_q` (`W_MF_OUT`), `search_age`, `finger_age` (unsigned 7 bits each) | `aligned_strobe`, `search_valid`, `search_i`, `search_q`, `finger_valid`, `finger_i`, `finger_q` (data `W_MF_OUT`) | Discards the first 47 valid MF results after reset. Writes each subsequent result on an edge with `mf_valid` and asserts `aligned_strobe` after that edge. Both reads are combinational. Age 0 selects the most recent committed write, including a write made on the current edge once signals settle. |
| `rx_pn_gen` | `cfg_load`, `cfg_init_sys_chip` (48 bits), `cfg_init_pn_phase`, `cfg_init_frame_offset` (15 bits each), `chip_strobe` | `ready`, `sys_chip_count` (48 bits), `pn_phase`, `frame_offset_chips` (15 bits each), `pn_i_neg`, `pn_q_neg`, `finger_pn_valid`, `finger_pn_i_neg`, `finger_pn_q_neg` | Current signs and timing state are stable before an accepted chip edge. The edge advances the counters and shifts the current signs into the four-chip Finger delay. A sign bit of 1 represents −1. |

### PN timing

Reset makes PN phase 0 ready. A `cfg_load` pulse takes priority over `chip_strobe` and loads the timing fields, clears the Finger pipeline, and starts a seek to `(cfg_init_pn_phase + cfg_init_frame_offset) mod 32768`. The seek takes at most 382 clocks after the load. The initializer uses fixed 256-step GF(2) transforms and ordinary single steps. Each LFSR holds its last raw state through the zero inserted at effective phase 32767.

The receiver issues its first logical chip strobe once the aligned samples it needs are available and PN is ready. After a logical chip enters the PN pipeline, its Finger signs become available immediately after the third subsequent chip strobe. A rising-edge consumer can sample that value on the fourth subsequent chip strobe. The sign bits and valid remain stable between chip strobes. `sys_chip_count` and `pn_phase` advance modulo their respective widths on each accepted chip. `frame_offset_chips` holds its configured value.

### AGC arithmetic and state

A block is 1024 samples at the wide table. The initial VGA index is zero. The loop latches `freeze` at the first sample of each block. The VGA uses the current index for that entire block and applies the decided index before the first sample of the next block. The index unit is 0.5 dB at the wide table.

The detector requantizes each component and reuses one signed multiplier across I and Q, then quantizes their exact squared sum to `agc.sq`. Every addition is quantized to `agc.acc`. Positive energy at or below the low threshold increments the index up to the maximum. Positive energy at or above the high threshold decrements it down to the minimum if the low-threshold condition did not fire. Zero energy and a frozen block retain the index. The comparator sign-extends each code and uses the shared accumulator and threshold fractional length.

### FIR and sample storage

The FIR uses six real multipliers for three complex-by-real products per clock. The accumulators apply round and saturation at each addition in the same order as `link_fx_fir`. The running result feeds the next group of three taps. The 47-sample I/Q history shifts only upon completing an output, and a separate register holds the current sample. Reset zeroes the history. There are no frame strobes on the FIR or AGC.

The 96-entry delay ring retains `96 × 2 × W_MF_OUT` data bits. Read validity checks the number of written entries, up to 96. An invalid read produces zero data. During integration, convert the desired absolute aligned sample index to an age using the newest aligned sample index. For chip `c` and sample offset `tau`, the requested index is `4*c + tau`. Recompute its age during a Searcher sweep if the newest sample advances. The upstream timing controller provides each consumer's lookahead and cadence.

## Reproduction

Run this command from the repository root.

```sh
hardware/link/tb/frontend/run.sh --narrow --crosscheck --area
```

The script defaults to the wide table and accepts explicit JSON paths. `--narrow` adds five tables from the shared `gen_random_widths.py` with seed 575679 and two tight tables. `--crosscheck` runs the short Icarus case with the wide table. `--area` runs the wide sky130 flow. The script writes vectors, model overflow counts, simulator logs, and the summary under `results/link-rtl/frontend/`. `FRONTEND_RUN_DIR` selects a different output directory.

An instrumented copy of `link_fx_run` in the results directory captures analog channel samples before the VGA. The vector exporter calls the canonical `link_fx_agc_step`, `link_fx_fir`, and `short_pn`. Verilator checks I/Q and valid timing for each MF result, both delay ages against a ring populated with expected samples, the applied and decided gain index for each block, and immediate and delayed PN signs. The negative test changes the first expected MF I code by one LSB and requires a mismatch at that sample.

## Verification results

Local host `cherry-lite` ran MATLAB R2025b with `-singleCompThread`, Verilator 5.020 and Icarus 12.0. Narrow runs used the shared width scripts from commits `6ef3bea` and `c7e65b8`. The full results are in [summary.tsv](../../results/link-rtl/frontend/canonical/summary.tsv).

| Width table and case | MF samples | Delay writes | AGC blocks | Result |
| --- | ---: | ---: | ---: | --- |
| Wide, AWGN 9600 at 2 dB with +10 and −10 dB received-power steps | 196,608 | 196,561 | 192 | Zero mismatches |
| Wide, quasi-static [2, 7] at 15 dB | 196,608 | 196,561 | 192 | Zero mismatches |
| Wide, directed silence, freeze and both gain rails | 155,648 | 155,601 | 152 | Zero mismatches |
| Five random narrow tables, AWGN, quasi-static and directed streams combined | 128,000 | 127,295 | 125 | Zero mismatches |
| Wide short AWGN, Icarus | 1,024 | 977 | 1 | Zero mismatches |

The PN comparison covered a complete period plus four chips and four runtime configurations of 65 chips each. The configurations tested a 1234-chip offset, initialization at the inserted zero, phase wrap during the configuration sum, and rollover of the 48-bit chip counter. The one-LSB negative case failed at MF sample 0 as expected. The wide streams recorded zero MATLAB overflow events. The five narrow tables recorded 35,609, 29,302, 4, 4 and 11,373 events respectively across front-end nodes. One table exercised FIR product saturation.

## Wide sky130 area

Yosys 0.33 and sky130 HD TT 25 °C at 1.80 V used `synth → dfflibmap → abc -fast → opt_clean → stat` on `cherry-lite`. The values include the logic and flip-flop-mapped storage in each standalone module. The run records [area/summary.tsv](../../results/link-rtl/frontend/canonical/area/summary.tsv).

| Module | Mapped area (µm²) |
| --- | ---: |
| `rx_pn_gen` | 10,485.0560 |
| `rx_agc` | 87,946.8480 |
| `rx_mf` | 459,802.2368 |
| `rx_delay_buf` | 354,163.4208 |
