classdef fx_value
%FX_VALUE Internal integer payload; public stage boundaries remain doubles.
 properties (SetAccess=private)
  q
  fmt
  bound
 end
 methods
  function x=fx_value(q,fmt,bound)
   if nargin==0,return;end
   x.q=q;x.fmt=fmt;
   if nargin<3
    bound=max(abs(real(q)),[],'all');
    if ~isreal(q),bound=max(bound,max(abs(imag(q)),[],'all'));end
    if isempty(bound),bound=0;end
   end
   x.bound=bound;
  end
  function y=double(x)
   y=real(x.q)*2^-x.fmt.F;
   if ~isreal(x.q),y=complex(y,imag(x.q)*2^-x.fmt.F);end
  end
  function y=isreal(x),y=isreal(x.q);end
  function y=numel(x,varargin),y=numel(x.q,varargin{:});end
  function varargout=size(x,varargin),[varargout{1:nargout}]=size(x.q,varargin{:});end
  function y=end(x,k,n),s=size(x.q);if k<n,y=s(k);else,y=prod(s(k:end));end;end
  function y=real(x),y=fx_value(real(x.q),x.fmt,x.bound);end
  function y=imag(x),y=fx_value(imag(x.q),x.fmt,x.bound);end
  function y=conj(x),y=fx_value(conj(x.q),x.fmt,x.bound);end
  function y=transpose(x),y=fx_value(x.q.',x.fmt,x.bound);end
  function y=ctranspose(x),y=fx_value(x.q',x.fmt,x.bound);end
  function y=reshape(x,varargin),y=fx_value(reshape(x.q,varargin{:}),x.fmt,x.bound);end
  function n=numArgumentsFromSubscript(~,~,~),n=1;end
  function y=subsref(x,s)
   if strcmp(s(1).type,'()')
    y=fx_value(x.q(s(1).subs{:}),x.fmt,x.bound);
    if numel(s)>1,y=subsref(y,s(2:end));end
   else,y=builtin('subsref',x,s);end
  end
 end
end
