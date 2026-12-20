"""Generate the isolated capture path and decoder from the accepted receiver."""
from pathlib import Path
import subprocess
import os
import sys
import shlex
HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[3]
R=ROOT/'results/link-low-rate'
MODEL=R/'model'
OLD=ROOT/'results/link-8bit/model'
sys.path.insert(0,str(HERE.parent/'eight_bit'))
import dispatch as d
import remote
import experiment as exp
import slot
slot.SLOTS=R/'slots'
exp.LIMIT=R/'limit'


def generate():
    MODEL.mkdir(exist_ok=True,parents=True)
    src=(OLD/'eight_fingers.m').read_text().replace('eight_fingers(', 'lr_fingers(')
    src=src.replace('[walshOut, desMax, pilAccMax, rkAccMax] = eight_mex', '''
formats{9}=fx_fmt(2,0);
formats{10}=formats{8};
coefficients(2)=1;
[walshOut, desMax, pilAccMax, rkAccMax] = eight_mex''')
    (MODEL/'lr_fingers.m').write_text(src)
    src=(OLD/'eight_run.m').read_text().replace('eight_run(', 'lr_front(').replace('eight_fingers(', 'lr_fingers(')
    src=src.replace('out = race_searcher_run(cfg);',"error('Unexpected nonbinary Walsh or PN input');")
    i=src.index('% Optional probe')
    j=src.index('for txIdx =',i)
    src=src[:i]+'''recProbes=cfg.recordProbes;
recRanges=false;
probes=struct();
lrZ=complex(zeros(nSyms,maxF,cfg.measureFrames));
lrH=lrZ;
lrActive=false(1,cfg.measureFrames);
'''+src[j:]
    i=src.index('            % Unnormalised MRC')
    j=src.index('            readyCond =',i)
    src=src[:i]+'''            if decodedFrameIdx > cfg.startupFrames
                mi=decodedFrameIdx-cfg.startupFrames;
                lrZ(:,:,mi)=zFrame.*actFrame;
                lrH(:,:,mi)=hHat.*actFrame;
                lrActive(mi)=any(actFrame(:));
                if mi==1, probes.hHat=hHat; end
            end
'''+src[j:]
    i=src.index('elapsedSec = toc(tStart);')
    j=src.index('function [hHat, maBuf',i)
    src=src[:i]+'''idx=cfg.startupFrames+1:totalMeasureFrames;
out=struct('z',lrZ,'h',lrH,'active',lrActive,'tx',txBitsStore(:,idx), ...
    'probes',probes,'agcGainBlocksDb',agcTraceBlocks(:), ...
    'fingerDelaysTrace',fingerDelaysTrace,'fingerActiveTrace',fingerActiveTrace);
assert(isequal(lrActive,any(fingerActiveTrace(idx,:),2).'));
end

'''+src[j:]
    (MODEL/'lr_front.m').write_text(src)
    src=(ROOT/'hardware/link/noise/n3_vit_replay.cpp').read_text()
    src=src.replace('constexpr int steps = 192;','constexpr int maxSteps = 192;').replace('constexpr int payload = 184;','')
    src=src.replace('steps * states','maxSteps * states').replace('states * steps','states * maxSteps')
    src=src.replace('uint8_t* decoded) {','uint8_t* decoded, int steps) {\n    const int payload=steps-8;')
    (MODEL/'lr_vit.cpp').write_text('#include <vector>\n'+src+'\n'+(HERE/'lr_vit.cpp').read_text())


def build():
    generate()
    remote.sync([*HERE.glob('*.m'),*MODEL.glob('*.m'),MODEL/'lr_vit.cpp',
                 exp.m.WIDTHS/'search/qs015/bisect_best.json',exp.m.WIDTHS/'eight_bit/area40.json'])
    cmd="cd('results/link-low-rate/model');mex('-R2018a','CXXFLAGS=$CXXFLAGS -std=c++17 -O3 -march=native -ffp-contract=off','lr_vit.cpp')"
    with d.ThreadPoolExecutor(1) as pool:
        task=pool.submit(remote.ssh,'nice -n 10 matlab -singleCompThread -batch '+shlex.quote(cmd))
        slot.run(['matlab','-singleCompThread','-batch',cmd],cwd=ROOT,check=True)
        task.result()


if __name__=='__main__':
    build()
