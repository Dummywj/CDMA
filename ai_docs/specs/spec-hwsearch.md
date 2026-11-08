# Task: hardware-friendly Searcher (floating point) for shaped syncrake + comparison with current Searcher

Repo /home/yuweijie/projects/cdma. Read AGENTS.md (docs Chinese; code comments/commits English). Do NOT commit. Do NOT edit docs/README.md (coordinator updates the index). Another worker is creating matlab/fixed/ in parallel — do not touch that folder.
Read: docs/tutorial/quant.md section 3.12 (the algorithm to implement, written by coordinator), docs/decisions/03-fixed-point-scope.md, docs/design/syncrake-shaping.md (current shaped results C/D/D-int, Searcher timing tables, coherent sidelobe peak-bias finding), matlab/syncrake/syncrake_step.m case 'SyncSearch' and run_syncrake_shaping.m.

## Implement (floating point only; this becomes the new float reference for fixed-point work)
1. Add cfg.searcherMode = 'legacy' (default, must stay bit-exact with current results; verify_syncrake, verify_syncrake_shaping, verify_syncrake_integer_timing must still pass) | 'hw'.
2. 'hw' algorithm per quant.md 3.12:
   - reference = pilot short PN only (pilot is Walsh 0, no data); NO use of known sync message;
   - for each candidate delay (4 phases x chip delays, same search window as now): coherent accumulation over Nc chips -> complex Y_m; energy E_m = Re^2+Im^2 (no sqrt); non-coherent sum over M segments;
   - noise floor = mean energy over off-peak candidates, using a power-of-two count (or document the exact rule if not possible);
   - lock test E_peak >= T * floor with T a power of two (or sum of two powers); no division/sqrt anywhere in the decision path;
   - two peaks with min separation, same single-Finger fallback semantics as legacy;
   - Nc should be a multiple of 64 so traffic/sync Walsh channels stay orthogonal to the pilot at the correct delay — explain this in the doc.
3. Parameter study (shaped mode, case C channel [2;7] chips and case D [2;7.5]): try Nc in {256,512,1024,2048} and M so that Nc*M spans e.g. 4096..98304 chips, and T options; measure lock rate, false lock, exact / within-1/4-chip delay rate, MAE at Eb/N0 in {-4,-2,0,2,4} with >=200 batches. Pick a recommended (Nc, M, T) balancing performance and hardware cost (accumulator width, total chips), justify it.
4. Full BER sweeps with the recommended setting, same grid/seeds/1000 batches as syncrake-shaping: C-hw and D-hw. Run as parallel matlab processes. Compare against existing C and D (results/syncrake-shaping/) — Eb/N0 at BER=1e-3, BER table, timing tables. State clearly whether hw Searcher costs performance and how much.
5. Add verify_syncrake_hwsearch.m: noiseless C and D channels give correct delays and 0 bit errors with 'hw'; assert no use of sync data in hw mode (e.g. run with randomised sync payload and show identical Searcher output); legacy mode unchanged.
6. Chinese doc docs/design/searcher-hw.md: algorithm with diagrams/formulas, parameter study table, chosen parameters, bit-growth estimate per stage (input -> coherent acc -> energy -> noncoherent acc), BER/timing comparison, limitations. Results under results/searcher-hw/, figure SVG copy in docs/pic/.

## Rules / done
Keep going until everything is done; failed edits/tests are to be fixed and retried; wait for long MATLAB runs (poll logs, do not end your turn). worker_done only when finished (paste key tables + all verify outputs) or truly blocked (use `ask` for design ambiguity, e.g. if no (Nc,M) setting gets close to legacy performance).
