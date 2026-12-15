#import "Audio.h"
#include <assert.h>

int main(void) {
    assert(levelGain(100, true)==0 && levelGain(0, false)==0);
    assert(levelGain(101,false)==1 && levelGain(-1,false)==0);
    for(int i=0; i<100; i++) assert(levelGain(i,false)<levelGain(i+1,false));
    float input[] = {1,-1,.5,-.5,.125,-.125,.75,-.75};
    float out[8]={}, left[4]={}, right[4]={};
    AudioBufferList source = {1,{{2,sizeof(input),input}}};
    AudioBufferList dest = {1,{{2,sizeof(out),out}}};
    struct {UInt32 count; AudioBuffer data[2];} planar = {2,{{1,sizeof(left),left},{1,sizeof(right),right}}};
    AudioBufferList *planes = (AudioBufferList*)&planar;
    GainState gain = {.target=1, .rampFrames=4};
    assert(scaleStereo(&gain, &source, &dest));
    for(int i=0;i<8;i++) assert(out[i]==input[i]*(i/2+1)/4.0f);
    gain.target=levelGain(50,false);
    assert(scaleStereo(&gain, &source, planes));
    assert(scaleStereo(&gain, &source, planes));
    for(int i=0;i<4;i++) assert(left[i]==input[2*i]/4 && right[i]==input[2*i+1]/4);
    assert(scaleStereo(&gain, planes, &dest));
    for(int i=0;i<8;i++) assert(out[i]==input[i]/16);
    gain.target=0;
    gain.rampFrames=8;
    for(int i=0;i<3;i++) assert(scaleStereo(&gain, &source, &dest));
    for(int i=0;i<8;i++) assert(out[i]==0);
    assert(gain.silentBlocks==1 && gain.attenuatedBlocks>0);
    source.mBuffers[0].mDataByteSize-=8;
    out[4]=42;
    assert(!scaleStereo(&gain, &source, &dest));
    assert(gain.badBuffers==1 && out[4]==0);
    assert(!scaleStereo(&gain, NULL, NULL));
    puts("PASS  stereo layouts, gain, limits, mute, ramp, invalid and changing buffers");
}
