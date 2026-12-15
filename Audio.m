#import "Audio.h"
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#import <unistd.h>

static OSStatus readValue(AudioObjectID object, UInt32 selector, UInt32 scope,
                          void *value, UInt32 size) {
    AudioObjectPropertyAddress address = {selector, scope, kAudioObjectPropertyElementMain};
    return AudioObjectGetPropertyData(object, &address, 0, NULL, &size, value);
}

static UInt32 number(AudioObjectID device, UInt32 selector) {
    UInt32 value = 0;
    readValue(device, selector, kAudioObjectPropertyScopeGlobal, &value, sizeof(value));
    return value;
}

static NSString *stringValue(AudioObjectID device, UInt32 selector) {
    CFStringRef value = NULL;
    if (readValue(device, selector, kAudioObjectPropertyScopeGlobal, &value, sizeof(value))) return nil;
    return CFBridgingRelease(value);
}

AudioDeviceID defaultOutput(void) {
    return number(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice);
}

NSString *deviceName(AudioDeviceID device) {
    return stringValue(device, kAudioObjectPropertyName);
}

NSString *deviceUID(AudioDeviceID device) {
    return stringValue(device, kAudioDevicePropertyDeviceUID);
}

BOOL isHDMI(AudioDeviceID device) {
    return device && number(device, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeHDMI
        && number(device, kAudioDevicePropertyDeviceIsAlive);
}

AudioDeviceID firstHDMI(void) {
    AudioObjectPropertyAddress address = {kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, 0};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &address, 0, NULL, &size) || !size)
        return 0;
    NSMutableData *storage = [NSMutableData dataWithLength:size];
    AudioDeviceID *ids = storage.mutableBytes;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, ids)) return 0;
    for (UInt32 i = 0; i < size / sizeof(*ids); i++) if (isHDMI(ids[i])) return ids[i];
    return 0;
}

BOOL chooseHDMI(AudioDeviceID device) {
    if (!isHDMI(device)) return NO;
    AudioObjectPropertyAddress address = {kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0};
    return AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, sizeof(device), &device) == noErr;
}

// A channel may be interleaved or planar. Refuse mismatched frame counts rather than
// reading beyond a Core Audio buffer during hot-plug or sample rate changes.
typedef struct {
    float *left, *right;
    UInt32 frames, stride;
} Stereo;

static BOOL stereoView(const AudioBufferList *list, Stereo *view) {
    if (!list || (list->mNumberBuffers != 1 && list->mNumberBuffers != 2)) return NO;
    const AudioBuffer *b = list->mBuffers;
    UInt32 stride = list->mNumberBuffers == 1 ? 2 : 1;
    if (b->mNumberChannels != stride || !b->mData || b->mDataByteSize % (sizeof(float) * stride))
        return NO;
    if (stride == 1 && (b[1].mNumberChannels != 1 || !b[1].mData ||
                        b[1].mDataByteSize != b[0].mDataByteSize)) return NO;
    view->left = b->mData;
    view->right = stride == 2 ? view->left + 1 : b[1].mData;
    view->frames = b->mDataByteSize / (sizeof(float) * stride);
    view->stride = stride;
    return YES;
}

BOOL scaleStereo(GainState *g, const AudioBufferList *input, AudioBufferList *output) {
    Stereo src, dst;
    if (!stereoView(input, &src) || !stereoView(output, &dst) || src.frames != dst.frames) {
        if (output) for (UInt32 i = 0; i < output->mNumberBuffers; i++) {
            AudioBuffer b = output->mBuffers[i];
            if (b.mData) memset(b.mData, 0, b.mDataByteSize);
        }
        atomic_fetch_add_explicit(&g->badBuffers, 1, memory_order_relaxed);
        return NO;
    }
    float requested = atomic_load_explicit(&g->target, memory_order_relaxed);
    if (requested != g->destination) {
        g->destination = requested;
        g->remaining = MAX(1u, g->rampFrames);
        g->step = (requested - g->current) / g->remaining;
    }
    float peakIn = 0, peakOut = 0;
    for (UInt32 i = 0; i < src.frames; ++i) {
        if (g->remaining) {
            g->current += g->step;
            if (--g->remaining == 0) g->current = g->destination;
        }
        float l = src.left[i * src.stride], r = src.right[i * src.stride];
        dst.left[i * dst.stride] = l * g->current;
        dst.right[i * dst.stride] = r * g->current;
        float peak = fmaxf(fabsf(l), fabsf(r));
        peakIn = fmaxf(peak, peakIn);
        peakOut = fmaxf(peak * g->current, peakOut);
    }
    if (peakIn > 0) {
        atomic_fetch_add_explicit(&g->inputBlocks, 1, memory_order_relaxed);
        if (peakOut == 0) atomic_fetch_add_explicit(&g->silentBlocks, 1, memory_order_relaxed);
        else if (peakOut < peakIn) atomic_fetch_add_explicit(&g->attenuatedBlocks, 1, memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&g->callbacks, 1, memory_order_relaxed);
    return YES;
}

static OSStatus render(AudioObjectID device, const AudioTimeStamp *now,
                       const AudioBufferList *input, const AudioTimeStamp *inputTime,
                       AudioBufferList *output, const AudioTimeStamp *outputTime, void *ctx) {
    scaleStereo(ctx, input, output);
    return noErr;
}

static BOOL stereoFloat(AudioStreamBasicDescription fmt) {
    return fmt.mFormatID == kAudioFormatLinearPCM && (fmt.mFormatFlags & kAudioFormatFlagIsFloat)
        && fmt.mChannelsPerFrame == 2 && fmt.mBitsPerChannel == 32 && fmt.mSampleRate > 0;
}

@implementation VolumeEngine {
    AudioObjectID _tap, _bridge;
    AudioDeviceIOProcID _proc;
    GainState _gain;
}

- (void)setVolume:(int)value muted:(BOOL)muted {
    atomic_store_explicit(&_gain.target, levelGain(value, muted), memory_order_relaxed);
}

- (BOOL)fail:(NSString *)reason code:(OSStatus)error {
    _failure = error ? [NSString stringWithFormat:@"%@ (%d)", reason, error] : reason;
    [self stop];
    return NO;
}

- (BOOL)start:(AudioDeviceID)device {
    [self stop];
    _failure = nil;
    NSString *uid = deviceUID(device);
    if (!uid.length || !isHDMI(device))
        return [self fail:@"请重新连接显示器" code:0];
    AudioStreamBasicDescription physical = {};
    if (readValue(device, kAudioDevicePropertyStreamFormat, kAudioDevicePropertyScopeOutput,
                  &physical, sizeof(physical)) || !stereoFloat(physical))
        return [self fail:@"请将 HDMI 设为双声道" code:0];

    // Exclude this process so the returned audio cannot feed back into the tap.
    AudioObjectPropertyAddress lookup = {kAudioHardwarePropertyTranslatePIDToProcessObject,
                                         kAudioObjectPropertyScopeGlobal, 0};
    pid_t pid = getpid();
    AudioObjectID ownProcess = 0;
    UInt32 size = sizeof(ownProcess);
    OSStatus result = AudioObjectGetPropertyData(kAudioObjectSystemObject, &lookup, sizeof(pid),
                                                 &pid, &size, &ownProcess);
    if (result || !ownProcess) return [self fail:@"音频进程初始化失败" code:result];
    CATapDescription *desc = [[CATapDescription alloc] initExcludingProcesses:@[@(ownProcess)]
                                                                 andDeviceUID:uid withStream:0];
    desc.name = @"HDMI 音量";
    desc.privateTap = YES;
    desc.muteBehavior = CATapMutedWhenTapped;
    result = AudioHardwareCreateProcessTap(desc, &_tap);
    if (result || !_tap) return [self fail:@"请检查系统音频权限" code:result];

    NSString *tapUID = stringValue(_tap, kAudioTapPropertyUID);
    if (!tapUID.length) return [self fail:@"读取音频通道失败" code:0];
    NSDictionary *spec = @{
        @kAudioAggregateDeviceNameKey: @"HDMI 音量 · 本地处理",
        @kAudioAggregateDeviceUIDKey: NSUUID.UUID.UUIDString,
        @kAudioAggregateDeviceIsPrivateKey: @YES,
        @kAudioAggregateDeviceIsStackedKey: @NO,
        @kAudioAggregateDeviceTapAutoStartKey: @NO,
        @kAudioAggregateDeviceMainSubDeviceKey: uid,
        @kAudioAggregateDeviceSubDeviceListKey: @[@{@kAudioSubDeviceUIDKey: uid}],
        @kAudioAggregateDeviceTapListKey: @[@{@kAudioSubTapUIDKey: tapUID,
                                                @kAudioSubTapDriftCompensationKey: @YES}]
    };
    result = AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)spec, &_bridge);
    if (result || !_bridge) return [self fail:@"创建音频通道失败" code:result];

    BOOL ready = NO;
    for (int i = 0; i < 20 && !ready; i++) {
        AudioStreamBasicDescription src = {}, dst = {};
        ready = !readValue(_bridge, kAudioDevicePropertyStreamFormat, kAudioDevicePropertyScopeInput, &src, sizeof(src))
            && !readValue(_bridge, kAudioDevicePropertyStreamFormat, kAudioDevicePropertyScopeOutput, &dst, sizeof(dst))
            && stereoFloat(src) && stereoFloat(dst) && src.mSampleRate == dst.mSampleRate;
        if (!ready) usleep(25000);
    }
    if (!ready) return [self fail:@"请检查 HDMI 的双声道格式" code:0];

    float target = atomic_load(&_gain.target);
    _gain = (GainState){ .target = target, .rampFrames = (UInt32)(physical.mSampleRate * 0.008) };
    result = AudioDeviceCreateIOProcID(_bridge, render, &_gain, &_proc);
    if (result) return [self fail:@"无法连接 HDMI" code:result];
    result = AudioDeviceStart(_bridge, _proc);
    if (result) return [self fail:@"请允许录制系统音频" code:result];
    _device = device;
    _running = YES;
    return YES;
}

- (BOOL)healthy {
    return _running && atomic_load(&_gain.callbacks) > 0 && atomic_load(&_gain.badBuffers) < 10;
}

- (void)report {
    fprintf(stderr, "HDMI ready=%d callbacks=%u invalid=%u nonzero=%u reduced=%u silenced=%u gain=%.4f\n",
            _running, atomic_load(&_gain.callbacks), atomic_load(&_gain.badBuffers),
            atomic_load(&_gain.inputBlocks), atomic_load(&_gain.attenuatedBlocks),
            atomic_load(&_gain.silentBlocks), atomic_load(&_gain.target));
}

- (void)stop {
    if (_proc) {
        if (_running) AudioDeviceStop(_bridge, _proc);
        AudioDeviceDestroyIOProcID(_bridge, _proc);
        _proc = NULL;
    }
    if (_bridge) { AudioHardwareDestroyAggregateDevice(_bridge); _bridge = 0; }
    if (_tap) { AudioHardwareDestroyProcessTap(_tap); _tap = 0; }
    _device = 0;
    _running = NO;
}

- (void)dealloc { [self stop]; }
@end
