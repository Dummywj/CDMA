function report = fx_report()
%FX_REPORT Return overflow statistics; display them when called without output.
report = fx_log('report');
if nargout == 0
    disp(report);
end
end
