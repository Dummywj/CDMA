function old=fx_strict(value)
%FX_STRICT Query/set dynamic-check mode; default false, persistent across runs.
persistent enabled
if isempty(enabled),enabled=false;end
old=enabled;
if nargin,validateattributes(value,{'logical'},{'scalar'});enabled=value;end
end
