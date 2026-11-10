function verify_quantization_float_preset()
% Float mode must also disable the selected fixed Viterbi configuration.
o=fixed_quant_config('selected');
job=struct('configs',{{struct(),o}},'ebno',2,'batches',2,'mode','float', ...
 'seedPolicy','legacy','outputDir','results/fixed/quantization/float-preset');
r=fixed_sweep(job,'workers',2,'shardSize',1);
for b=1:2
 a=r.records{b};z=r.records{b+2};
 assert(isequaln(a.decoded,z.decoded) && isequaln(a.decision,z.decision) ...
  && isequaln(a.overflow,z.overflow) && a.bitErrors==z.bitErrors);
end
fprintf('Float sweep disables selected arithmetic and Viterbi quantization PASS\n');
end
