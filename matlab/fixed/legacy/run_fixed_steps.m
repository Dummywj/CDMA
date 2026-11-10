function run_fixed_steps()
% Reproduce golden, identity, full ranges, and merged report serially.
addpath('matlab/fixed');addpath('matlab/syncrake');
verify_fx_lib;make_golden;make_golden;
for d=[7 7.5]
 for snr=[Inf 0 2]
  verify_fixed_integration(50,d,snr,sprintf('results/fixed/identity/d%g_snr%g',d,snr));
 end
end
threads=maxNumCompThreads(1);cleanup=onCleanup(@() maxNumCompThreads(threads));
for d=[7 7.5]
 for snr=[-4 0 2 4 6]
  collect_ranges(200,d,snr,sprintf('results/fixed/ranges/d%g_snr%g',d,snr));
 end
end
summarize_fixed;
end
