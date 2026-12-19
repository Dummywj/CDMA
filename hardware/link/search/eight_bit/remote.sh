#!/bin/bash
set -eu
export LC_ALL=C
host=cherry@192.168.0.100
out=/home/cherry/cdma-link-8bit
ssh "$host" "export LC_ALL=C; mkdir -p $out/{prefs,tmp,cache}"
rsync -aR matlab/link/{link_config,link_fading_init,link_fading_step,qs_strat_sample}.m \
  matlab/link_fx/link_fx*.m matlab/fixed/{private,fx_*.m,fixed_config.m,fixed_quant_config.m,fixed_fmt.m,vit_*.m} \
  matlab/syncrake/{init_syncrake,short_pn}.m matlab/link_noise/n3_{fast_*.m,format_matrix.m,frontend_mex.cpp,decoder_mex.cpp,prepare_fast.m} \
  matlab/link_verify/verify_prepare_fast.m hardware/link/noise/n3_vit_replay.cpp \
  hardware/link/search/bisect_extreme/race_{prepare.m,parity.m,tx_constellation.m,fast_fir.m,*mex.cpp} \
  hardware/link/search/eight_bit/eight_*.m \
  hardware/link/widths/{wide_f1,final_rx}.json "$host:$out/"
if [[ ${1-} != model ]]; then
  ssh "$host" "cd $out; export LC_ALL=C TMPDIR=$out/tmp MATLAB_PREFDIR=$out/prefs XDG_CACHE_HOME=$out/cache; nice -n 10 matlab -singleCompThread -batch \"addpath('hardware/link/search/bisect_extreme');race_prepare();\""
fi
if [[ ${1-} != prepare ]]; then
  rsync -aR results/link-8bit/model/{eight_*.m,*.cpp,race_worker.m,race_step.m} "$host:$out/"
  ssh "$host" "cd $out; export LC_ALL=C TMPDIR=$out/tmp MATLAB_PREFDIR=$out/prefs XDG_CACHE_HOME=$out/cache; nice -n 10 matlab -singleCompThread -batch \"cd('results/link-8bit/model');for s={'eight_mex.cpp','eight_fir_mex.cpp'},mex('-R2018a','CXXFLAGS=\\\$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off',s{1});end\""
fi
