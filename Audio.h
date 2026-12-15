#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <stdatomic.h>
#import <math.h>

// Only the target crosses from the control queue to the render thread.
typedef struct {
    _Atomic(float) target;
    float current, step, destination;
    UInt32 rampFrames, remaining;
    atomic_uint callbacks, badBuffers;
    atomic_uint inputBlocks, attenuatedBlocks, silentBlocks;
} GainState;

static inline float levelGain(int volume, bool muted) {
    if (muted || volume <= 0) return 0;
    float v = MIN(volume, 100) / 100.0f;
    return v * v;
}

BOOL scaleStereo(GainState *gain, const AudioBufferList *input, AudioBufferList *output);
AudioDeviceID defaultOutput(void);
AudioDeviceID firstHDMI(void);
BOOL isHDMI(AudioDeviceID device);
NSString *deviceName(AudioDeviceID device);
NSString *deviceUID(AudioDeviceID device);
BOOL chooseHDMI(AudioDeviceID device);

@interface VolumeEngine : NSObject
@property (readonly) BOOL running;
@property (readonly) AudioDeviceID device;
@property (readonly) NSString *failure;
- (void)setVolume:(int)value muted:(BOOL)muted;
- (BOOL)start:(AudioDeviceID)device;
- (void)stop;
- (BOOL)healthy;
- (void)report;
@end
