function rx8_replay_codes()
% Replay each saved pre-combining stream through the real decoder and tap vit.soft.
root = fileparts(fileparts(fileparts(fileparts(fileparts(mfilename('fullpath'))))));
addpath(fullfile(root,'matlab','link_fx'));
widths = fullfile(root,'hardware','link','widths');
work = fullfile(root,'results','link-rx8','model','gold');
for entry = {'final_rx8','final_rx_lr','final_rx','wide_f1','bisect_best'}
    name = entry{1};
    table = fullfile(widths,[name '.json']);
    if strcmp(name,'bisect_best'), table = fullfile(widths,'search','qs015',[name '.json']); end
    for rate = [9600 4800 2400]
        cfg = link_fx_config(struct('widthTable',table,'allFixed',true,'trafficRate',rate));
        for k = 1:4
            saved = load(fullfile(work,name,sprintf('%d_%d.mat',rate,k)));
            data = saved.data;
            fx_log_reset();
            fx_trace('start');
            for frame = 1:size(data.pre,2)
                [bits,soft,info] = link_fx_decode_frame(data.pre(:,frame), ...
                    cfg.payloadPerFrame+cfg.tailBitCount,cfg.payloadPerFrame,cfg);
                assert(isequal(bits,data.bits(:,frame)) && isequal(soft,data.softAllStore(:,frame)));
            end
            fx_trace('record','expected',data.code);
            trace = fx_trace('report');
            fx_trace('stop');
            actual = trace(strcmp(trace(:,1),'vit.soft'),2:3);
            assert(isequal(actual,trace(strcmp(trace(:,1),'expected'),2:3)));
            fprintf('PASS,%s,%d,%d,%d,%d,%s\n',name,rate,k,info.config.depth,actual{:});
        end
    end
end
end
