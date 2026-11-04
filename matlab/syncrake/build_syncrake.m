function modelFile = build_syncrake()
%BUILD_SYNCRAKE Create the flat synchronization and two-path Rake model.
matlabDir = fileparts(mfilename('fullpath'));
model = 'syncrake';
modelFile = fullfile(matlabDir, [model '.slx']);
addpath(matlabDir);
init_syncrake();
if bdIsLoaded(model)
    if strcmp(get_param(model,'Dirty'),'on')
        error('CDMA:UnsavedModel', 'Save or close the modified syncrake model first.');
    end
    close_system(model,0);
end
load_system('simulink');
new_system(model);
set_param(model, ...
    'SolverType','Fixed-step', 'Solver','FixedStepDiscrete', ...
    'FixedStep','0.08', 'StartTime','0', 'StopTime','0.72', ...
    'SimulationMode','normal', 'ReturnWorkspaceOutputs','on', ...
    'SaveTime','on', 'TimeSaveName','tout', 'SaveOutput','off', ...
    'SignalLogging','off', 'LimitDataPoints','off', 'ScreenColor','white');
set_param(model,'InitFcn', ...
    ['addpath(fileparts(get_param(bdroot,''FileName''))); ' ...
     'init_syncrake;']);

% Width expressions are resolved from cfg on every compilation.
N = 'cfg.chipsPerBatch';
R = 'cfg.rxSamples';

add_block('simulink/Sources/Digital Clock',[model '/Clock'], ...
    'SampleTime','0.08','Position',[35 225 95 255]);
add_block('simulink/Signal Routing/Goto',[model '/BatchTimeTag'], ...
    'GotoTag','BatchTime','TagVisibility','local','Position',[35 275 115 300]);
add_line(model,'Clock/1','BatchTimeTag/1','autorouting','on');

stage('TrafficSource',768,'real',[170 130 295 175]);
stage('FramePack',768,'real',[355 130 480 175]);
stage('ConvEncode',1536,'real',[540 130 665 175]);
stage('Interleave',1536,'real',[725 130 850 175]);
stage('TrafficWalsh',N,'real',[910 130 1040 175]);
chain({'Clock','TrafficSource','FramePack','ConvEncode','Interleave','TrafficWalsh'});

stage('SyncSource',96,'real',[170 340 295 385]);
stage('SyncEncode',192,'real',[405 340 530 385]);
stage('SyncRepeatInterleave',384,'real',[630 340 800 385]);
stage('SyncWalsh',N,'real',[910 340 1040 385]);
chain({'Clock','SyncSource','SyncEncode','SyncRepeatInterleave','SyncWalsh'});

add_block('simulink/Sources/Constant',[model '/PilotAmplitude'], ...
    'Value','cfg.pilotAmplitude','SampleTime','0.08', ...
    'OutDataTypeStr','double','Position',[665 465 730 500]);
stage('PilotWalsh',N,'real',[910 460 1040 505]);
add_line(model,'PilotAmplitude/1','PilotWalsh/1','autorouting','on');
add_block('simulink/Signal Routing/Mux',[model '/ChannelMux'], ...
    'Inputs','[cfg.chipsPerBatch cfg.chipsPerBatch cfg.chipsPerBatch]', ...
    'Position',[1090 335 1100 390]);
stage('ChannelSum',N,'real',[1120 335 1240 390]);
add_line(model,'ChannelMux/1','ChannelSum/1','autorouting','on');
add_line(model,'TrafficWalsh/1','ChannelMux/1','autorouting','on');
add_line(model,'SyncWalsh/1','ChannelMux/2','autorouting','on');
add_line(model,'PilotWalsh/1','ChannelMux/3','autorouting','on');

stage('IQSpread','cfg.txSamples','complex',[1060 595 1190 640],'left');
add_line(model,'ChannelSum/1','IQSpread/1','autorouting','on');
add_block('simulink/Signal Routing/Mux',[model '/AWGNInput'], ...
    'Inputs','[cfg.txSamples 1]','Orientation','left','Position',[945 590 955 645]);
add_block('simulink/Signal Routing/From',[model '/NoiseBatchTime'], ...
    'GotoTag','BatchTime','Orientation','left','Position',[1000 700 1090 725]);
add_block('simulink/Math Operations/Real-Imag to Complex',[model '/ComplexTime'], ...
    'Input','Real','Orientation','left','Position',[925 700 955 730]);
add_line(model,'IQSpread/1','AWGNInput/1','autorouting','on');
add_line(model,'NoiseBatchTime/1','ComplexTime/1','autorouting','on');
add_line(model,'ComplexTime/1','AWGNInput/2','autorouting','on');
stage('TwoPathAWGN','cfg.channelSamples','complex',[745 595 875 640],'left');
stage('MatchFilter',R,'complex',[525 595 655 640],'left');
stage('SyncSearch',[R '+6'],'complex',[305 595 445 640],'left');
stage('PilotEstimate',[R '+8'],'complex',[80 595 220 640],'left');
add_line(model,'AWGNInput/1','TwoPathAWGN/1','autorouting','on');
add_line(model,'TwoPathAWGN/1','MatchFilter/1','autorouting','on');
add_line(model,'MatchFilter/1','SyncSearch/1','autorouting','on');
add_line(model,'SyncSearch/1','PilotEstimate/1','autorouting','on');
stage('SyncMetadata',6,'real',[305 700 445 745]);
add_line(model,'SyncSearch/1','SyncMetadata/1','autorouting','on');
stage('HEstimate',2,'complex',[80 700 220 745]);
add_line(model,'PilotEstimate/1','HEstimate/1','autorouting','on');
stage('RakeTraffic',1536,'real',[305 835 445 880]);
add_line(model,'PilotEstimate/1','RakeTraffic/1','autorouting','on');
stage('Deinterleave',1536,'real',[565 835 695 880]);
stage('Viterbi',768,'real',[815 835 945 880]);
stage('PayloadExtract',768,'real',[1065 835 1195 880]);
chain({'RakeTraffic','Deinterleave','Viterbi','PayloadExtract'});

add_block('simulink/Signal Routing/Goto',[model '/TxBitsTag'], ...
    'GotoTag','TxBits','TagVisibility','local','Position',[270 270 345 295]);
add_line(model,'TrafficSource/1','TxBitsTag/1','autorouting','on');
add_block('simulink/Signal Routing/From',[model '/TxBitsForCompare'], ...
    'GotoTag','TxBits','Position',[1270 775 1370 800]);
add_block('simulink/Signal Routing/Mux',[model '/CompareBits'], ...
    'Inputs','[768 768]','Position',[1300 835 1310 895]);
add_line(model,'TxBitsForCompare/1','CompareBits/1','autorouting','on');
add_line(model,'PayloadExtract/1','CompareBits/2','autorouting','on');
stage('BatchErrors',1,'real',[1370 830 1480 875]);
add_line(model,'CompareBits/1','BatchErrors/1','autorouting','on');
add_block('simulink/Sinks/Display',[model '/BER'],'Position',[1370 930 1505 995]);
add_line(model,'BatchErrors/1','BER/1','autorouting','on');

record('TrafficSource','txPayload',[180 215 290 245]);
record('ConvEncode','codedBits',[545 215 660 245]);
record('IQSpread','txIQ',[1090 665 1190 695]);
record('TwoPathAWGN','rxIQ',[760 690 860 720]);
record('MatchFilter','rxMatched',[540 690 650 720]);
record('SyncMetadata','syncMeta',[310 765 435 795]);
record('HEstimate','hEstimate',[85 765 215 795]);
record('RakeTraffic','rakeSoft',[315 905 435 935]);
record('Viterbi','decodedBits',[820 930 940 960]);
record('PayloadExtract','rxPayload',[1070 930 1190 960]);

note('同步与两径 Rake：公共匹配滤波 → 同步信道搜索 → 导频 H 估计 → 双 Finger → Rake', ...
    [35 25],15);
note('默认矩形 chip；cfg.shaping=true 启用 4 倍采样与 IS-95 FIR，各 Finger 独立选相位；每批 80 ms', ...
    [35 90],11);
note('接收链由右向左：两径 AWGN → 匹配滤波 → 同步搜索 → 导频估计 → Rake 业务解扩', ...
    [305 550],11);
set_param(model,'ZoomFactor','FitSystem');
save_system(model,modelFile);
fprintf('Created %s\n',modelFile);

    function stage(name,width,signalType,position,orientation)
        if nargin < 5, orientation='right'; end
        if isnumeric(width), width=num2str(width); end
        add_block('built-in/MATLABFcn',[model '/' name], ...
            'MATLABFcn',sprintf('syncrake_step(''%s'',u)',name), ...
            'OutputDimensions',width, ...
            'OutputSignalType',signalType,'Output1D','on', ...
            'SampleTime','-1','Position',position,'Orientation',orientation, ...
            'FontSize','10','BackgroundColor','white');
    end
    function chain(names)
        for k=1:numel(names)-1
            add_line(model,[names{k} '/1'],[names{k+1} '/1'],'autorouting','on');
        end
    end
    function record(source,variable,position)
        blockName=['Log_' variable];
        add_block('simulink/Sinks/To Workspace',[model '/' blockName], ...
            'VariableName',variable,'SaveFormat','Timeseries', ...
            'MaxDataPoints','inf','Decimation','1','SampleTime','-1', ...
            'Position',position,'ShowName','on','FontSize','9');
        add_line(model,[source '/1'],[blockName '/1'],'autorouting','on');
    end
    function note(text,position,fontSize)
        annotation=Simulink.Annotation(model,text);
        annotation.Position=position;
        annotation.FontSize=fontSize;
    end
end
