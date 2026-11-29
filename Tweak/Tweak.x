#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <notify.h>
#import "BPTelemetryTypes.h"

#pragma mark - Lightweight IOKit Live Reader (Zero-Dependency)

typedef mach_port_t bp_io_object_t;
typedef bp_io_object_t bp_io_registry_entry_t;
typedef bp_io_object_t bp_io_service_t;
typedef CFMutableDictionaryRef (*bp_IOServiceMatching_fn)(const char *name);
typedef bp_io_service_t (*bp_IOServiceGetMatchingService_fn)(mach_port_t mainPort, CFDictionaryRef matching);
typedef kern_return_t (*bp_IORegistryEntryCreateCFProperties_fn)(bp_io_registry_entry_t entry,
                                                                 CFMutableDictionaryRef *properties,
                                                                 CFAllocatorRef allocator,
                                                                 uint32_t options);
typedef kern_return_t (*bp_IOObjectRelease_fn)(bp_io_object_t object);

typedef struct {
    BOOL valid;
    int64_t instantMA;
    double powerWatts;
    double tempC;
    int64_t percent;
    BOOL charging;
} BPLiveBatterySample;

static BPLiveBatterySample BPReadQuickBatterySample(void) {
    BPLiveBatterySample sample;
    memset(&sample, 0, sizeof(sample));

    static void *iokitHandle = NULL;
    static bp_IOServiceMatching_fn fnMatching = NULL;
    static bp_IOServiceGetMatchingService_fn fnGetService = NULL;
    static bp_IORegistryEntryCreateCFProperties_fn fnCreateProps = NULL;
    static bp_IOObjectRelease_fn fnRelease = NULL;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        iokitHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (iokitHandle) {
            fnMatching = (bp_IOServiceMatching_fn)dlsym(iokitHandle, "IOServiceMatching");
            fnGetService = (bp_IOServiceGetMatchingService_fn)dlsym(iokitHandle, "IOServiceGetMatchingService");
            fnCreateProps = (bp_IORegistryEntryCreateCFProperties_fn)dlsym(iokitHandle, "IORegistryEntryCreateCFProperties");
            fnRelease = (bp_IOObjectRelease_fn)dlsym(iokitHandle, "IOObjectRelease");
        }
    });

    if (!fnMatching || !fnGetService || !fnCreateProps || !fnRelease) {
        return sample;
    }

    CFMutableDictionaryRef matching = fnMatching("AppleSmartBattery");
    if (!matching) return sample;

    bp_io_service_t service = fnGetService(0, matching);
    if (!service) return sample;

    CFMutableDictionaryRef cfProps = NULL;
    kern_return_t kr = fnCreateProps(service, &cfProps, kCFAllocatorDefault, 0);
    fnRelease(service);

    if (kr != KERN_SUCCESS || !cfProps) return sample;
    NSDictionary *props = CFBridgingRelease(cfProps);
    if (![props isKindOfClass:[NSDictionary class]]) return sample;

    id ampObj = props[@"InstantAmperage"] ?: props[@"Amperage"];
    if ([ampObj isKindOfClass:[NSNumber class]]) {
        sample.instantMA = (int64_t)[(NSNumber *)ampObj unsignedLongLongValue];
    }
    int64_t voltageMV = [props[@"Voltage"] isKindOfClass:[NSNumber class]] ? [props[@"Voltage"] longLongValue] : 0;
    sample.powerWatts = ((double)voltageMV * (double)sample.instantMA) / 1000000.0;

    if ([props[@"Temperature"] isKindOfClass:[NSNumber class]]) {
        double rawTemp = [props[@"Temperature"] doubleValue];
        sample.tempC = (rawTemp > 1000.0) ? (rawTemp / 100.0) : rawTemp;
    }
    if ([props[@"CurrentCapacity"] isKindOfClass:[NSNumber class]]) {
        sample.percent = [props[@"CurrentCapacity"] longLongValue];
    }
    if ([props[@"IsCharging"] isKindOfClass:[NSNumber class]]) {
        sample.charging = [props[@"IsCharging"] boolValue];
    }
    sample.valid = YES;
    return sample;
}

#pragma mark - Pass-Through Overlay Window & Draggable Pill HUD

@interface BPHUDWindow : UIWindow
@property (nonatomic, weak) UIView *pillView;
@end

@implementation BPHUDWindow

- (BOOL)_canShowWhileLocked {
    return NO;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == self.rootViewController.view) {
        return nil; // Pass all touches outside the pill directly through to iOS
    }
    return hit;
}

@end

#pragma mark - Tweak Controller (HUD + Future v2 Power-Saving Profile Hook Point)

@interface BPTweakController : NSObject
@property (nonatomic, assign) BOOL hudEnabled;
@property (nonatomic, assign) BOOL hudCompact;
@property (nonatomic, assign) NSTimeInterval hudInterval;
@property (nonatomic, copy)   NSString *powerProfile;
@property (nonatomic, assign) BOOL deviceLocked;
@property (nonatomic, strong) BPHUDWindow *hudWindow;
@property (nonatomic, strong) UIView *pillContainer;
@property (nonatomic, strong) UILabel *pillLabel;
@property (nonatomic, strong) NSTimer *pollTimer;
+ (instancetype)sharedController;
- (void)start;
- (void)reloadPreferences;
@end

@implementation BPTweakController

+ (instancetype)sharedController {
    static BPTweakController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[BPTweakController alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _hudEnabled = NO;
        _hudCompact = NO;
        _hudInterval = 3.0;
        _powerProfile = @"balanced";
        _deviceLocked = NO;
    }
    return self;
}

- (void)start {
    [self reloadPreferences];
    [self registerNotifications];
}

- (void)registerNotifications {
    int prefsToken = 0;
    notify_register_dispatch(BP_NOTIFY_PREFS_CHANGED, &prefsToken, dispatch_get_main_queue(), ^(int token) {
        [self reloadPreferences];
    });

    int profileToken = 0;
    notify_register_dispatch(BP_NOTIFY_POWER_PROFILE, &profileToken, dispatch_get_main_queue(), ^(int token) {
        [self reloadPreferences];
        [self applyPowerProfileHooks];
    });

    // Pause HUD polling completely when device is locked to guarantee 0 standby wakeups
    int lockToken = 0;
    notify_register_dispatch("com.apple.springboard.lockstate", &lockToken, dispatch_get_main_queue(), ^(int token) {
        uint64_t state = 0;
        notify_get_state(token, &state);
        self.deviceLocked = (state != 0);
        [self updateHUDLifecycle];
    });
}

- (void)reloadPreferences {
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:BPPreferencesPath()];
    self.hudEnabled = [prefs[BP_PREF_HUD_ENABLED] boolValue];
    self.hudCompact = [prefs[BP_PREF_HUD_COMPACT] boolValue];

    double interval = [prefs[BP_PREF_HUD_INTERVAL_SEC] doubleValue];
    self.hudInterval = (interval >= 1.0 && interval <= 30.0) ? interval : 3.0;

    NSString *profile = [prefs[BP_PREF_POWER_PROFILE] isKindOfClass:[NSString class]] ? prefs[BP_PREF_POWER_PROFILE] : @"balanced";
    self.powerProfile = profile;

    [self updateHUDLifecycle];
    [self applyPowerProfileHooks];
}

- (void)applyPowerProfileHooks {
    // Extensible hook point for v2 power-saving modules:
    // - "balanced": diagnostics only (default in v1)
    // - "eco" (planned v2): ProMotion 60Hz cap, background daemon throttle rules
    // - "ultra" (planned v2): aggressive AOD/animation/wakeups reduction
}

- (UIWindowScene *)activeWindowScene {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] &&
            (scene.activationState == UISceneActivationStateForegroundActive ||
             scene.activationState == UISceneActivationStateForegroundInactive)) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

- (void)ensureHUDWindow {
    if (self.hudWindow) return;

    UIWindowScene *scene = [self activeWindowScene];
    CGRect bounds = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;

    BPHUDWindow *window = scene ? [[BPHUDWindow alloc] initWithWindowScene:scene] : [[BPHUDWindow alloc] initWithFrame:bounds];
    window.frame = bounds;
    window.windowLevel = UIWindowLevelStatusBar + 200.0;
    window.backgroundColor = [UIColor clearColor];
    window.hidden = YES;

    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = vc;

    // Position neatly below the Dynamic Island on iPhone 14 Pro
    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(bounds.size.width / 2.0 - 92.0, 58.0, 184.0, 26.0)];
    pill.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.78];
    pill.layer.cornerRadius = 13.0;
    pill.layer.borderWidth = 0.75;
    pill.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.18].CGColor;
    pill.layer.masksToBounds = YES;

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(pill.bounds, 10.0, 2.0)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    label.font = [UIFont monospacedDigitSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
    label.textColor = [UIColor colorWithRed:0.30 green:0.92 blue:0.55 alpha:1.0];
    label.textAlignment = NSTextAlignmentCenter;
    label.text = @"-- mA";
    [pill addSubview:label];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [pill addGestureRecognizer:pan];

    [vc.view addSubview:pill];
    window.pillView = pill;

    self.hudWindow = window;
    self.pillContainer = pill;
    self.pillLabel = label;
}

- (void)handlePan:(UIPanGestureRecognizer *)gr {
    if (!self.pillContainer || !self.hudWindow) return;
    CGPoint delta = [gr translationInView:self.hudWindow];
    CGPoint center = self.pillContainer.center;
    CGRect bounds = self.hudWindow.bounds;
    CGFloat halfW = self.pillContainer.bounds.size.width / 2.0;
    CGFloat halfH = self.pillContainer.bounds.size.height / 2.0;
    center.x = MIN(MAX(center.x + delta.x, halfW + 8.0), bounds.size.width - halfW - 8.0);
    center.y = MIN(MAX(center.y + delta.y, halfH + 46.0), bounds.size.height - halfH - 24.0);
    self.pillContainer.center = center;
    [gr setTranslation:CGPointZero inView:self.hudWindow];
}

- (void)updateHUDLifecycle {
    [self.pollTimer invalidate];
    self.pollTimer = nil;

    if (!self.hudEnabled || self.deviceLocked) {
        self.hudWindow.hidden = YES;
        return;
    }

    [self ensureHUDWindow];
    self.hudWindow.hidden = NO;
    [self refreshHUDReading];

    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:self.hudInterval
                                                      target:self
                                                    selector:@selector(refreshHUDReading)
                                                    userInfo:nil
                                                     repeats:YES];
}

- (void)refreshHUDReading {
    BPLiveBatterySample s = BPReadQuickBatterySample();
    if (!s.valid) {
        self.pillLabel.text = @"IOKit N/A";
        return;
    }

    if (self.hudCompact) {
        self.pillLabel.text = [NSString stringWithFormat:@"%+lld mA", s.instantMA];
    } else {
        self.pillLabel.text = [NSString stringWithFormat:@"%+lld mA · %.1fW · %.0f°C",
                               s.instantMA, fabs(s.powerWatts), s.tempC];
    }

    // Color-code discharge severity
    if (s.charging || s.instantMA >= 0) {
        self.pillLabel.textColor = [UIColor colorWithRed:0.32 green:0.86 blue:1.0 alpha:1.0];
    } else if (s.instantMA <= -700) {
        self.pillLabel.textColor = [UIColor colorWithRed:1.0 green:0.36 blue:0.36 alpha:1.0];
    } else if (s.instantMA <= -350) {
        self.pillLabel.textColor = [UIColor colorWithRed:1.0 green:0.75 blue:0.25 alpha:1.0];
    } else {
        self.pillLabel.textColor = [UIColor colorWithRed:0.32 green:0.92 blue:0.55 alpha:1.0];
    }

    // Auto-size pill cleanly to fit text
    [self.pillLabel sizeToFit];
    CGFloat targetW = MAX(82.0, self.pillLabel.bounds.size.width + 22.0);
    CGRect frame = self.pillContainer.frame;
    CGFloat centerX = CGRectGetMidX(frame);
    frame.size.width = targetW;
    frame.origin.x = centerX - targetW / 2.0;
    self.pillContainer.frame = frame;
    self.pillLabel.frame = CGRectInset(self.pillContainer.bounds, 10.0, 2.0);
}

@end

#pragma mark - SpringBoard Hooks

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[BPTweakController sharedController] start];
    });
}

%end
