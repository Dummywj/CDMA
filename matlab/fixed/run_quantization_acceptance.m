function run_quantization_acceptance()
% Final selection check on the common threshold grid, 1000 batches per point.
study_soft_range(200);
o=fixed_quant_config('selected');chosen=struct('q',o.viterbi.q,'scale',o.viterbi.scale,'F',o.fx.nodes.soft_out.F);
fid=fopen('results/fixed/quantization/chosen-soft.json','w');assert(fid>=0);
fprintf(fid,'%s\n',jsonencode(chosen));fclose(fid);
assert(system('python3 scripts/summarize_soft_range.py')==0);
assert(system('python3 scripts/summarize_quantization.py --phase combined-final')==0);
t=readtable('results/fixed/quantization/stage-budgets.csv');
soft=t(strcmp(t.Stage,'soft'),:);assert(height(soft)==2 && all(soft.IsolatedThresholdLoss_dB<=.06),'Soft candidate exceeds budget');
verify_selected_quantization;
run_quantization_validation('acceptance',1000,1.5:.25:2.5);
assert(system('python3 scripts/summarize_quantization.py --phase acceptance')==0);
t=readtable('results/fixed/quantization/acceptance-thresholds.csv');
assert(height(t)==2 && all(t.Loss95High_dB<.4) && all(t.ValidBootstrapReplicates>=2850), ...
 'Target not established by the paired loss interval');
summarize_quantization_logs('acceptance');plot_quantization('acceptance');
fprintf('Quantization selection acceptance PASS: 10000 paired batches on threshold grid\n');
end
