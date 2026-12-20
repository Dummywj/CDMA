#include "mex.h"

void mexFunction(int outputs, mxArray** out, int inputs, const mxArray** in) {
    if (inputs!=2 || outputs!=1 || mxGetNumberOfElements(in[1])!=5)
        mexErrMsgIdAndTxt("low:input","Expected soft values and five settings.");
    const int n=mxGetM(in[0])/2, frames=mxGetN(in[0]);
    const double* v=mxGetDoubles(in[1]);
    if ((n!=192 && n!=96 && n!=48) || v[0]<2 || v[0]>13 || v[2]<v[0]+1 ||
        v[2]>28 || v[3]<2 || v[3]>40 || v[4]<1)
        mexErrMsgIdAndTxt("low:settings","Invalid length or decoder configuration.");
    std::vector<uint8_t> bits(frames*(n-8));
    uint64_t peak;
    n3_vit_replay(mxGetDoubles(in[0]),nullptr,frames,v[0],v[1],v[2],v[3],
                  std::min(n,int(v[4])),0,nullptr,&peak,bits.data(),n);
    out[0]=mxCreateDoubleMatrix(n-8,frames,mxREAL);
    std::copy(bits.begin(),bits.end(),mxGetDoubles(out[0]));
}
