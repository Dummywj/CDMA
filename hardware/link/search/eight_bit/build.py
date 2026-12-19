"""Build local fast and reference variants from the checked-out source."""
from experiment import *

MODEL=OUT/'model'
RACE=HERE.parent/'bisect_extreme'
FX=m.ROOT/'matlab/link_fx'
N3=m.ROOT/'matlab/link_noise'
FAST=slot.OUT/'fast'


def emit(source, name, changes):
    s=source.read_text()
    for left,right in changes:
        assert left in s,(source,left)
        s=s.replace(left,right)
    (MODEL/name).write_text(s)


def generate():
    MODEL.mkdir(exist_ok=True)
    root=[('root = fileparts(fileparts(fileparts(fileparts(here))));',
           "root = fileparts(fileparts(fileparts(here)));\naddpath(fullfile(root,'hardware/link/search/bisect_extreme'),fullfile(root,'hardware/link/search/eight_bit'));"),
          ('link_fx_config(opts)','eight_config(opts)')]
    emit(RACE/'race_worker.m','race_worker.m',root+[
         ('job = jsondecode','accelerated=@eight_run;\njob = jsondecode')])
    emit(RACE/'race_step.m','race_step.m',root+[
         ('wide = fullfile',"addpath(fullfile(root,'results/link-search/bisect_extreme/fast'));\nwide = fullfile"),
         ('n3_fast_run(cfg)','eight_run(cfg)')])
    emit(FAST/'race_constellation_run.m','eight_run.m',[
         ('race_constellation_run(','eight_run('),('n3_fast_agc(','eight_agc('),
         ('n3_fast_fingers(','eight_fingers('),('race_fast_fir(','eight_fir('),
         ('[decBits, softComb] = n3_fast_decode_frame(soft, nTotal, nBits, cfg);',
          '''if nTotal==192 && nBits==184
                    [decBits, softComb] = n3_fast_decode_frame(soft, nTotal, nBits, cfg);
                else
                    [decBits, softComb] = link_fx_decode_frame(soft, nTotal, nBits, cfg);
                end''')])
    emit(FX/'link_fx_run.m','eight_ref.m',[
         ('link_fx_run(','eight_ref('),('link_fx_agc_step(','eight_ref_agc('),
         ('link_fx_fir(','eight_ref_fir(')]+[
         (f"fx_acc({v}, fixed_fmt(cfg, '{a}.acc', cfg.fx.acc), '{a}.acc', 1, 'fast')",
          f"eight_sum({v}, fixed_fmt(cfg, '{a}.acc', cfg.fx.acc), '{a}.acc', cfg.exp.{a}Group, cfg)")
         for a,v in [('pilot','desFx'),('rake','wFx')]])
    scale=('block * cfg.agcTargetPower','block / cfg.detectorScale * cfg.agcTargetPower')
    emit(FX/'link_fx_agc_step.m','eight_ref_agc.m',[
        ('link_fx_agc_step(','eight_ref_agc('),scale,
        ("fx_acc(sqFx, fAcc, 'agc.acc', 1, 'fast')","eight_energy(sqFx,fAcc,cfg)"),
        ("if eBlkFx.q > 0","if eBlkFx.q > 0 || (cfg.exp.agcMode>=3 && any(sqFx.q>0))")])
    emit(N3/'n3_fast_agc.m','eight_agc.m',[
        ('n3_fast_agc(','eight_agc('),scale,('n3_frontend_mex','eight_mex'),
        ('double(frozen));','double(frozen),cfg.exp.agcMode);')])
    emit(N3/'n3_fast_fingers.m','eight_fingers.m',[
        ('n3_fast_fingers(','eight_fingers('),('n3_frontend_mex','eight_mex'),
        ('coefficients, osr);','coefficients, osr, [cfg.exp.pilotGroup cfg.exp.rakeGroup cfg.exp.partialF cfg.exp.convergent]);')])
    emit(N3/'n3_frontend_mex.cpp','eight_mex.cpp',[
        ('"agc") == 0 && inputs == 9','"agc") == 0 && inputs == 10'),
        ('"fingers") == 0 && inputs == 10','"fingers") == 0 && inputs == 11'),
        ('double energy = 0;', '''double energy = 0, partial=0;
        const int mode = int(mxGetScalar(in[8]));
        const int group=mode==4 ? 16 : 32;
        const Format stage(8,mode==4 ? 2 : 1);
        bool seen=false;'''),
        ('energy = acc.quant(energy + sq * accScale);','''seen |= sq>0;
                if (mode>=2) {
                    partial=stage.quant(partial+sq*stage.scale/square.scale);
                    if ((i-start+1)%group==0) {
                        energy=acc.quant(energy+acc.quant(partial*acc.scale/(16*stage.scale)));
                        partial=0;
                    }
                } else if (mode==0 || (i-start)%16==0) energy=acc.quant(energy+sq*accScale);'''),
        ('if (!frozen && energy > 0)', 'if (!frozen && (energy > 0 || (mode>=3 && seen)))'),
        ('const auto* format = spec + 4', '''const auto* options=real_data(in[9]);
            const int group=options[channel];
            const Format part(8,options[2]);
            const auto* format = spec + 4'''),
        ('for (mwIndex chip = 0; chip < chipsPerSymbol; ++chip) {','''double pr=0, pi=0;
                auto quant=[&](const Format& fmt, double v) {
                    return options[3] ? std::clamp(std::nearbyint(v),fmt.lower,fmt.upper) : fmt.quant(v);
                };
                for (mwIndex chip = 0; chip < chipsPerSymbol; ++chip) {'''),
        ('re += value.real * weight * accScale;', '''if (group) {
                        pr=quant(part,pr+value.real*weight*part.scale/des.scale);
                        pi=quant(part,pi+value.imag*weight*part.scale/des.scale);
                        if ((chip+1)%group==0) {
                            re=quant(acc,re+pr*acc.scale/part.scale);
                            im=quant(acc,im+pi*acc.scale/part.scale);
                            pr=pi=0;
                        }
                        continue;
                    }
                    re += value.real * weight * accScale;'''),
        ('re = acc.quant(re);','re = quant(acc,re);'),('im = acc.quant(im);','im = quant(acc,im);')])
    emit(FX/'link_fx_fir.m','eight_ref_fir.m',[
        ('link_fx_fir(','eight_ref_fir('),('for k = 1:L',"""order=1:L;
if cfg.exp.reverse && strcmp(name,'mf'), order=L:-1:1; end
for k = order""")])
    emit(RACE/'race_fast_fir.m','eight_fir.m',[
        ('race_fast_fir(','eight_fir('),('race_fir_mex(','eight_fir_mex('),
        ('taps, state, tx);','taps, state, tx,cfg.exp.reverse);'),
        (' && formats{3}.F <= formats{4}.F','')])
    emit(RACE/'race_fir_mex.cpp','eight_fir_mex.cpp',[
        ('inputs != 5','inputs != 6'),('product.fraction > acc.fraction','false'),
        ('const double value = acc_scale * product.quantize(', 'const double value = rounded(acc_scale * product.quantize('),
        ('(coefficients[tap] * product_scale));','(coefficients[tap] * product_scale)));'),
        ('bool receive(', 'bool receive(bool reverse, '),
        ('receive(codes,','receive(mxGetScalar(in[5]) != 0,codes,'),
        ('std::vector<int32_t> interleaved','if (reverse) std::reverse(taps.begin(), taps.end());\n    std::vector<int32_t> interleaved')])


if __name__=='__main__':
    generate()
    cmd="cd('%s');"%MODEL + ''.join(
        "mex('-R2018a','CXXFLAGS=$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off','"+src+".cpp');"
        for src in ['eight_mex','eight_fir_mex'])
    slot.run(['matlab','-singleCompThread','-batch',cmd],deadline=DEADLINE,check=True)
