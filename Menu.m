#import <Cocoa/Cocoa.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import "Audio.h"

typedef NS_ENUM(int, Phase) { Waiting, Connecting, Ready, Failed };

static AudioObjectPropertyAddress outputAddress = {kAudioHardwarePropertyDefaultOutputDevice,
                                                   kAudioObjectPropertyScopeGlobal, 0};
static AudioObjectPropertyAddress deviceAddress = {kAudioHardwarePropertyDevices,
                                                   kAudioObjectPropertyScopeGlobal, 0};

@interface MenuController : NSObject <NSApplicationDelegate, NSMenuDelegate>
@end

@implementation MenuController {
    VolumeEngine *_engine;
    dispatch_queue_t _queue;
    NSStatusItem *_status;
    NSMenuItem *_heading, *_connect, *_mute, *_sliderRow, *_retry, *_permission, *_hint;
    NSSlider *_slider;
    NSTextField *_percent;
    NSButton *_speaker;
    id _globalEvents, _localEvents;
    AudioObjectPropertyListenerBlock _routeListener;
    AudioDeviceID _candidate, _active;
    Phase _phase;
    NSString *_name, *_error, *_saveKey;
    int _volume, _restore;
    BOOL _muted, _sleeping, _diagnose, _quitting;
    int _reports;
    NSUInteger _generation, _routeChange;
}

- (NSMenuItem *)item:(NSString *)title action:(SEL)action {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
    item.target = self;
    item.enabled = action != NULL;
    [_status.menu addItem:item];
    return item;
}

static NSImage *symbol(NSString *name, NSString *label) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:label];
    img.template = YES;
    return img;
}

- (void)makeMenu {
    _status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"HDMI 音量"];
    menu.autoenablesItems = NO;
    menu.delegate = self;
    _status.menu = menu;
    _status.button.imagePosition = NSImageLeft;
    _status.button.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    _heading = [self item:@"HDMI 音量" action:NULL];
    _heading.image = symbol(@"display", @"显示器");
    _sliderRow = [self item:@"" action:NULL];
    _sliderRow.enabled = YES;
    NSView *row = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 268, 40)];
    _speaker = [NSButton buttonWithImage:symbol(@"speaker.wave.2.fill", @"静音") target:self action:@selector(toggle:)];
    _speaker.frame = NSMakeRect(11, 5, 32, 30);
    _speaker.bordered = NO;
    _speaker.contentTintColor = NSColor.labelColor;
    [row addSubview:_speaker];
    _slider = [NSSlider sliderWithValue:35 minValue:0 maxValue:100 target:self action:@selector(slide:)];
    _slider.frame = NSMakeRect(49, 7, 154, 26);
    _slider.continuous = YES;
    [_slider setAccessibilityLabel:@"HDMI 音量"];
    [row addSubview:_slider];
    _percent = [NSTextField labelWithString:@"35%"];
    _percent.frame = NSMakeRect(204, 10, 48, 19);
    _percent.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium];
    _percent.alignment = NSTextAlignmentRight;
    [row addSubview:_percent];
    _sliderRow.view = row;
    _mute = [self item:@"静音" action:@selector(toggle:)];
    _connect = [self item:@"切换声音输出" action:@selector(connect:)];
    _hint = [self item:@"" action:NULL];
    _retry = [self item:@"重新连接" action:@selector(retry:)];
    _permission = [self item:@"打开系统音频录制权限" action:@selector(privacy:)];
    [menu addItem:NSMenuItem.separatorItem];
    [self item:@"退出 HDMI 音量" action:@selector(quit:)];
}

- (void)refresh {
    BOOL ready = _phase == Ready;
    BOOL inactive = _phase == Waiting;
    int level = _muted ? 0 : _volume;
    NSString *value = [NSString stringWithFormat:@"%d%%", level];
    NSString *icon = !level ? @"speaker.slash.fill" : level < 34 ? @"speaker.wave.1.fill" :
                     level < 67 ? @"speaker.wave.2.fill" : @"speaker.wave.3.fill";
    _status.button.image = symbol(ready ? icon : @"display", @"HDMI 音量");
    _status.button.title = ready ? [@" " stringByAppendingString:value] : @"";
    _status.button.appearsDisabled = inactive && !_candidate;
    _sliderRow.hidden = _mute.hidden = !ready;
    _slider.intValue = level;
    _percent.stringValue = value;
    _speaker.image = symbol(icon, level ? @"静音" : @"恢复音量");
    _speaker.toolTip = _mute.title = level ? @"静音" : @"恢复音量";
    _connect.hidden = !inactive || !_candidate;
    _hint.hidden = ready;
    _retry.hidden = _phase == Connecting;
    _permission.hidden = _phase != Failed;
    _heading.title = _name.length ? [NSString stringWithFormat:@"%@  ·  HDMI",_name] : @"HDMI 音量";
    if (inactive) {
        _hint.title = _candidate ? @"当前声音由其他设备播放" : @"等待连接 HDMI 显示器";
        _connect.title = [NSString stringWithFormat:@"将声音切换到 %@",_name ?: @"HDMI"];
    } else if (_phase == Connecting) {
        _hint.title = @"正在连接系统音频…";
    } else if (_phase == Failed) {
        _hint.title = _error ?: @"连接失败，请重新连接";
    }
    _status.button.toolTip = [NSString stringWithFormat:@"%@  ·  %@",_heading.title,ready ? value : _hint.title];
}

- (void)apply {
    if (_phase != Ready) return;
    [_engine setVolume:_volume muted:_muted];
    [NSUserDefaults.standardUserDefaults setObject:@{@"level":@(_volume), @"muted":@(_muted),
                                                 @"restore":@(_restore)} forKey:_saveKey];
    [self refresh];
}

- (void)change:(int)level {
    if (_phase != Ready) return;
    if (_volume > 0) _restore = _volume;
    _volume = MAX(0, MIN(100, level));
    _muted = NO;
    [self apply];
}

- (void)slide:(NSSlider *)sender { [self change:(int)lround(sender.doubleValue)]; }

- (void)toggle:(id)sender {
    if (_phase != Ready) return;
    if (!_volume) { [self change:_restore]; return; }
    _muted = !_muted;
    [self apply];
}

// Observe only system-defined media events. Text input never reaches this handler.
- (void)media:(NSEvent *)event {
    if (_phase != Ready || event.type != NSEventTypeSystemDefined || event.subtype != 8) return;
    NSInteger data = event.data1;
    if (((data >> 8) & 0xff) != 0x0a) return;
    NSInteger key = (data >> 16) & 0xffff;
    int delta = (event.modifierFlags & NSEventModifierFlagShift) ? 1 : 5;
    if (key == NX_KEYTYPE_MUTE && !(data & 1)) [self toggle:nil];
    if (key == NX_KEYTYPE_SOUND_UP) [self change:(_muted ? 0 : _volume) + delta];
    if (key == NX_KEYTYPE_SOUND_DOWN && !_muted) [self change:_volume - delta];
}

- (void)listen:(BOOL)active {
    if (active && !_globalEvents) {
        __weak MenuController *weakSelf = self;
        _globalEvents = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskSystemDefined handler:^(NSEvent *event) {
            [weakSelf media:event];
        }];
        _localEvents = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskSystemDefined handler:^NSEvent *(NSEvent *event) {
            [weakSelf media:event];
            return event;
        }];
    } else if (!active) {
        if (_globalEvents) [NSEvent removeMonitor:_globalEvents];
        if (_localEvents) [NSEvent removeMonitor:_localEvents];
        _globalEvents = _localEvents = nil;
    }
}

- (void)disconnect {
    _generation++;
    _active = 0;
    [self listen:NO];
    _phase = Waiting;
    dispatch_async(_queue, ^{ [self->_engine stop]; });
}

- (void)startDevice:(AudioDeviceID)device switchOutput:(BOOL)shouldSwitch {
    if (!isHDMI(device) || _sleeping || _quitting) return;
    [self disconnect];
    _phase = Connecting;
    _active = device;
    _name = deviceName(device);
    _saveKey = [@"Volume." stringByAppendingString:deviceUID(device) ?: _name ?: @"HDMI"];
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:_saveKey];
    _volume = saved ? MAX(0, MIN(100, [saved[@"level"] intValue])) : 35;
    _restore = [saved[@"restore"] intValue] ?: 35;
    _muted = [saved[@"muted"] boolValue];
    [self refresh];
    NSUInteger token = _generation;
    AudioDeviceID original = defaultOutput();
    int value = _volume;
    BOOL muted = _muted;
    dispatch_async(_queue, ^{
        VolumeEngine *engine = self->_engine;
        [engine setVolume:value muted:muted];
        BOOL ok = [engine start:device];
        NSString *failure = engine.failure;
        if (ok) {
            for (int i=0; i<40 && !engine.healthy; ++i) usleep(50000);
            if (!engine.healthy) {
                [engine stop];
                ok = NO;
                failure = @"请允许系统音频录制后重试";
            }
        }
        if (self->_diagnose) {
            [engine report];
            if (failure) fprintf(stderr, "%s\n", failure.UTF8String);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_generation != token) return;
            BOOL started = ok;
            NSString *reason = failure;
            if (started && shouldSwitch && defaultOutput() == original && original != device) {
                if (!chooseHDMI(device)) { started = NO; reason = @"请在系统声音设置中选择 HDMI"; }
            }
            if (!started) {
                [self disconnect];
                self->_phase = Failed;
                self->_error = reason;
            } else {
                self->_phase = Ready;
                [self listen:YES];
                [self routeChanged];
                if (self->_diagnose) [self scheduleReport:token];
            }
            [self refresh];
        });
    });
}

- (void)scheduleReport:(NSUInteger)token {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (token != self->_generation || !self->_diagnose || self->_reports++ >= 36) return;
        dispatch_async(self->_queue, ^{ [self->_engine report]; });
        [self scheduleReport:token];
    });
}

- (void)reconcile:(BOOL)force {
    if (_sleeping || _quitting) return;
    AudioDeviceID output = defaultOutput();
    BOOL selected = isHDMI(output);
    AudioDeviceID next = selected ? output : firstHDMI();
    BOOL changed = next != _candidate;
    _candidate = next;
    if (_phase == Connecting && !force && isHDMI(_active)) return;
    if (!force && _phase == Failed && !changed) return;
    if (selected) {
        if (force || _active != output) [self startDevice:output switchOutput:NO];
    } else {
        if (_active || _phase != Waiting) [self disconnect];
        _name = next ? deviceName(next) : nil;
        [self refresh];
    }
}

- (void)routeChanged {
    NSUInteger change = ++_routeChange;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 280 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (self->_routeChange == change) [self reconcile:NO];
    });
}

- (void)menuWillOpen:(NSMenu *)menu { [self reconcile:NO]; }
- (void)connect:(id)sender { [self startDevice:_candidate switchOutput:YES]; }
- (void)retry:(id)sender {
    if (_phase == Failed && isHDMI(_candidate)) [self startDevice:_candidate switchOutput:YES];
    else [self reconcile:YES];
}
- (void)privacy:(id)sender {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
}
- (void)sleep:(NSNotification *)note { _sleeping = YES; [self disconnect]; [self refresh]; }
- (void)wake:(NSNotification *)note { _sleeping = NO; [self routeChanged]; }
- (void)quit:(id)sender {
    if (_phase == Ready && (_muted || _volume < 100)) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"退出后，HDMI 将恢复原始音量";
        alert.informativeText = @"播放中的声音可能变大。可以先暂停播放或调低音响音量。";
        [alert addButtonWithTitle:@"取消"];
        [alert addButtonWithTitle:@"退出"];
        if ([alert runModal] != NSAlertSecondButtonReturn) return;
    }
    [NSApp terminate:nil];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _queue = dispatch_queue_create("local.hdmi.volume.audio", DISPATCH_QUEUE_SERIAL);
    _engine = [VolumeEngine new];
    [self makeMenu];
    __weak MenuController *weakSelf = self;
    _routeListener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) {
        [weakSelf routeChanged];
    };
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &outputAddress, dispatch_get_main_queue(), _routeListener);
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &deviceAddress, dispatch_get_main_queue(), _routeListener);
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    [center addObserver:self selector:@selector(sleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [center addObserver:self selector:@selector(wake:) name:NSWorkspaceDidWakeNotification object:nil];
    NSArray *args = NSProcessInfo.processInfo.arguments;
    _diagnose = [args containsObject:@"--diagnose"];
    _candidate = firstHDMI();
    if ([args containsObject:@"--connect-H24T7"] && _candidate &&
        [deviceName(_candidate) isEqualToString:@"H24T7"]) [self connect:nil];
    else [self reconcile:YES];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [_status.button performClick:nil];
    return NO;
}

- (void)applicationWillTerminate:(NSNotification *)note {
    _quitting = YES;
    [self listen:NO];
    AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &outputAddress, dispatch_get_main_queue(), _routeListener);
    AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &deviceAddress, dispatch_get_main_queue(), _routeListener);
    dispatch_sync(_queue, ^{ [self->_engine stop]; });
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        __attribute__((objc_precise_lifetime)) MenuController *delegate = [MenuController new];
        app.delegate = delegate;
        [app run];
        (void)delegate;
    }
    return 0;
}
