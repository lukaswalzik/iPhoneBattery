#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <dlfcn.h>
#import <notify.h>
#import "BPTelemetryTypes.h"

#pragma mark - Private Framework Declarations (Dynamically Resolved)

@interface _CDBatterySaver : NSObject
+ (instancetype)batterySaver;
- (long long)getPowerMode;
- (BOOL)setPowerMode:(long long)mode error:(NSError **)error;
@end

@interface _PMLowPowerMode : NSObject
+ (instancetype)sharedInstance;
- (long long)getPowerMode;
- (BOOL)setPowerMode:(long long)mode fromSource:(NSString *)source;
@end

@interface PCPersistentTimer : NSObject
- (instancetype)initWithTimeInterval:(NSTimeInterval)timeInterval
                   serviceIdentifier:(NSString *)serviceIdentifier
                              target:(id)target
                            selector:(SEL)selector
                            userInfo:(id)userInfo;
@property (nonatomic, assign) BOOL minimumEarlyFireProportion;
- (void)scheduleInRunLoop:(NSRunLoop *)runLoop;
- (void)invalidate;
@end

typedef void (*bp_AXSSetReduceMotionEnabled_fn)(Boolean enabled);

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
    int64_t voltageMV;
    int64_t rawCurrentMAh;
    int64_t designCapacityMAh;
    BOOL charging;
    BOOL externalConnected;
    BOOL hasExternalState;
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

    NSDictionary *batteryData = [props[@"BatteryData"] isKindOfClass:[NSDictionary class]] ? props[@"BatteryData"] : @{};

    id ampObj = props[@"InstantAmperage"] ?: props[@"Amperage"];
    if ([ampObj isKindOfClass:[NSNumber class]]) {
        sample.instantMA = (int64_t)[(NSNumber *)ampObj unsignedLongLongValue];
    }
    if ([props[@"Voltage"] isKindOfClass:[NSNumber class]]) {
        sample.voltageMV = [props[@"Voltage"] longLongValue];
    }
    sample.powerWatts = ((double)sample.voltageMV * (double)sample.instantMA) / 1000000.0;

    if ([props[@"Temperature"] isKindOfClass:[NSNumber class]]) {
        double rawTemp = [props[@"Temperature"] doubleValue];
        sample.tempC = (rawTemp > 1000.0) ? (rawTemp / 100.0) : rawTemp;
    }
    if ([props[@"CurrentCapacity"] isKindOfClass:[NSNumber class]]) {
        sample.percent = [props[@"CurrentCapacity"] longLongValue];
    }
    id rawCurrObj = props[@"AppleRawCurrentCapacity"] ?: batteryData[@"AppleRawCurrentCapacity"];
    if ([rawCurrObj isKindOfClass:[NSNumber class]]) {
        sample.rawCurrentMAh = [rawCurrObj longLongValue];
    }
    id designObj = props[@"DesignCapacity"] ?: batteryData[@"DesignCapacity"];
    if ([designObj isKindOfClass:[NSNumber class]]) {
        sample.designCapacityMAh = [designObj longLongValue];
    }
    if ([props[@"IsCharging"] isKindOfClass:[NSNumber class]]) {
        sample.charging = [props[@"IsCharging"] boolValue];
    }
    if ([props[@"ExternalConnected"] isKindOfClass:[NSNumber class]]) {
        sample.externalConnected = [props[@"ExternalConnected"] boolValue];
        sample.hasExternalState = YES;
    }

    sample.valid = YES;
    return sample;
}

#pragma mark - System Power Controls (LowPowerMode / CoreDuet LPM & Accessibility)

static _PMLowPowerMode *BPGetPMLowPowerMode(void) {
    static Class pmClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/LowPowerMode.framework/LowPowerMode", RTLD_LAZY);
        pmClass = NSClassFromString(@"_PMLowPowerMode");
    });
    if (pmClass && [pmClass respondsToSelector:@selector(sharedInstance)]) {
        return [pmClass sharedInstance];
    }
    return nil;
}

static _CDBatterySaver *BPGetBatterySaver(void) {
    static Class saverClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreDuet.framework/CoreDuet", RTLD_LAZY);
        saverClass = NSClassFromString(@"_CDBatterySaver");
    });
    if (saverClass && [saverClass respondsToSelector:@selector(batterySaver)]) {
        return [saverClass batterySaver];
    }
    return nil;
}

static BOOL BPIsLowPowerModeActive(void) {
    _PMLowPowerMode *pm = BPGetPMLowPowerMode();
    if (pm && [pm respondsToSelector:@selector(getPowerMode)]) {
        return ([pm getPowerMode] == 1);
    }
    _CDBatterySaver *saver = BPGetBatterySaver();
    if (saver && [saver respondsToSelector:@selector(getPowerMode)]) {
        return ([saver getPowerMode] == 1);
    }
    return [NSProcessInfo processInfo].isLowPowerModeEnabled;
}

static BOOL BPSetLowPowerMode(BOOL enabled) {
    long long targetMode = enabled ? 1 : 0;
    _PMLowPowerMode *pm = BPGetPMLowPowerMode();
    if (pm && [pm respondsToSelector:@selector(setPowerMode:fromSource:)]) {
        if ([pm setPowerMode:targetMode fromSource:@"SpringBoard"]) {
            return YES;
        }
    }
    _CDBatterySaver *saver = BPGetBatterySaver();
    if (saver && [saver respondsToSelector:@selector(setPowerMode:error:)]) {
        NSError *err = nil;
        if ([saver setPowerMode:targetMode error:&err]) {
            return YES;
        }
    }
    return NO;
}

static void BPApplyReduceMotion(BOOL enabled) {
    static bp_AXSSetReduceMotionEnabled_fn fnSetReduceMotion = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY);
        if (handle) {
            fnSetReduceMotion = (bp_AXSSetReduceMotionEnabled_fn)dlsym(handle, "_AXSSetReduceMotionEnabled");
        }
    });
    if (fnSetReduceMotion) {
        fnSetReduceMotion(enabled ? 1 : 0);
    }
}

typedef void (*bp_AXSSetLimitFrameRate_fn)(Boolean enabled);

static BOOL BPApplyLimitFrameRate(BOOL enabled) {
    static bp_AXSSetLimitFrameRate_fn fnSetLimit = NULL;
    static Class axSettingsClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY);
        if (handle) {
            fnSetLimit = (bp_AXSSetLimitFrameRate_fn)dlsym(handle, "_AXSSetLimitFrameRateEnabled");
        }
        dlopen("/System/Library/PrivateFrameworks/AccessibilityUtilities.framework/AccessibilityUtilities", RTLD_LAZY);
        axSettingsClass = NSClassFromString(@"AXSettings");
    });

    if (fnSetLimit) {
        fnSetLimit(enabled ? 1 : 0);
        return YES;
    }

    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    SEL setSel = NSSelectorFromString(@"setLimitFrameRateEnabled:");
    if (axSettingsClass && [axSettingsClass respondsToSelector:sharedSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id shared = [axSettingsClass performSelector:sharedSel];
#pragma clang diagnostic pop
        if (shared && [shared respondsToSelector:setSel]) {
            NSMethodSignature *sig = [shared methodSignatureForSelector:setSel];
            if (sig && sig.numberOfArguments >= 3) {
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                [inv setTarget:shared];
                [inv setSelector:setSel];
                BOOL flag = enabled;
                [inv setArgument:&flag atIndex:2];
                [inv invoke];
                return YES;
            }
        }
    }
    return NO;
}

static BOOL BPIsWithinNightWindow(NSInteger startHour, NSInteger endHour) {
    NSInteger s = ((startHour % 24) + 24) % 24;
    NSInteger e = ((endHour % 24) + 24) % 24;
    if (s == e) return YES;
    NSInteger currentHour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
    if (s > e) {
        // Wraps midnight (e.g. 22:00 -> 07:00)
        return (currentHour >= s || currentHour < e);
    }
    return (currentHour >= s && currentHour < e);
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
        return nil;
    }
    return hit;
}

@end

#pragma mark - Tweak Controller (HUD + Standby Logger + Power-Saving Engine)

@interface BPTweakController : NSObject
@property (nonatomic, assign) BOOL hudEnabled;
@property (nonatomic, assign) BOOL hudCompact;
@property (nonatomic, assign) NSTimeInterval hudInterval;
@property (nonatomic, copy)   NSString *powerProfile;
@property (nonatomic, assign) BOOL autoLpmOnLock;
@property (nonatomic, assign) NSInteger autoLpmDelaySec;
@property (nonatomic, assign) BOOL autoLpmNightOnly;
@property (nonatomic, assign) NSInteger autoLpmNightStartHour;
@property (nonatomic, assign) NSInteger autoLpmNightEndHour;
@property (nonatomic, assign) NSInteger autoLpmMaxPercent;
@property (nonatomic, assign) NSInteger autoLpmThreshold;
@property (nonatomic, assign) BOOL reduceMotionEnabled;
@property (nonatomic, assign) BOOL limitFrameRate60Hz;
@property (nonatomic, assign) BOOL standbyTrackingEnabled;
@property (nonatomic, assign) BOOL deviceLocked;

// Lock-session state (zero-overhead standby measurement + LPM restore)
@property (nonatomic, assign) BOOL hasLockSnapshot;
@property (nonatomic, assign) NSTimeInterval lockTimestamp;
@property (nonatomic, assign) uint64_t lockUptime;
@property (nonatomic, strong) NSTimer *autoLpmTimer;
@property (nonatomic, strong) id autoLpmPersistentTimer;
@property (nonatomic, assign) BPLiveBatterySample lockSample;
@property (nonatomic, assign) BOOL lpmWasEnabledBeforeLock;
@property (nonatomic, assign) BOOL lpmManagedByStandby;
@property (nonatomic, assign) BOOL lpmManagedByThreshold;
@property (nonatomic, assign) BOOL thresholdOverrideByUser;
@property (nonatomic, assign) NSTimeInterval ignoreManualLpmOffUntil;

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
        _autoLpmOnLock = NO;
        _autoLpmDelaySec = 120;
        _autoLpmNightOnly = NO;
        _autoLpmNightStartHour = 22;
        _autoLpmNightEndHour = 7;
        _autoLpmMaxPercent = 0;
        _autoLpmThreshold = 0;
        _reduceMotionEnabled = NO;
        _limitFrameRate60Hz = NO;
        _standbyTrackingEnabled = YES;
        _deviceLocked = NO;
        _thresholdOverrideByUser = NO;
        _ignoreManualLpmOffUntil = 0.0;
    }
    return self;
}

- (void)start {
    [self reloadPreferences];
    [self registerNotifications];
}

- (BOOL)setLowPowerModeInternally:(BOOL)enabled {
    if (!enabled) {
        self.ignoreManualLpmOffUntil = [[NSProcessInfo processInfo] systemUptime] + 2.0;
    }
    return BPSetLowPowerMode(enabled);
}

- (void)handleSystemPowerStateChanged:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL lpmNow = BPIsLowPowerModeActive();
        NSTimeInterval nowUptime = [[NSProcessInfo processInfo] systemUptime];
        BPLiveBatterySample sample = BPReadQuickBatterySample();

        if (!lpmNow) {
            // Ignore BatteryPulse's own programmatic LPM-off transitions
            if (nowUptime < self.ignoreManualLpmOffUntil) {
                return;
            }
            if (self.lpmManagedByStandby) {
                self.lpmManagedByStandby = NO;
            }
            // User manually turned LPM OFF while below threshold -> respect until recharged above threshold
            if (self.autoLpmThreshold > 0 && sample.valid &&
                !sample.externalConnected && sample.percent > 0 &&
                sample.percent <= self.autoLpmThreshold) {
                self.thresholdOverrideByUser = YES;
                self.lpmManagedByThreshold = NO;
            }
        } else {
            // If user manually re-enables LPM while unlocked, clear any previous OFF override
            if (!self.deviceLocked && self.thresholdOverrideByUser && !self.lpmManagedByStandby) {
                self.thresholdOverrideByUser = NO;
            }
        }
    });
}

- (void)registerNotifications {
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSystemPowerStateChanged:)
                                                 name:NSProcessInfoPowerStateDidChangeNotification
                                               object:nil];

    int prefsToken = 0;
    notify_register_dispatch(BP_NOTIFY_PREFS_CHANGED, &prefsToken, dispatch_get_main_queue(), ^(int token) {
        [self reloadPreferences];
    });

    int profileToken = 0;
    notify_register_dispatch(BP_NOTIFY_POWER_PROFILE, &profileToken, dispatch_get_main_queue(), ^(int token) {
        [self reloadPreferences];
        [self applyPowerProfileHooks];
    });

    // Single lockstate observer handles:
    // 1. Pausing HUD polling while locked (0 standby wakeups)
    // 2. Zero-overhead Standby-Drain measurement (lock vs unlock raw mAh)
    // 3. Auto-LPM on lock & clean restore on unlock
    int lockToken = 0;
    notify_register_dispatch("com.apple.springboard.lockstate", &lockToken, dispatch_get_main_queue(), ^(int token) {
        uint64_t state = 0;
        notify_get_state(token, &state);
        BOOL nowLocked = (state != 0);
        if (nowLocked != self.deviceLocked) {
            self.deviceLocked = nowLocked;
            if (nowLocked) {
                [self handleDeviceLocked];
            } else {
                [self handleDeviceUnlocked];
            }
            [self updateHUDLifecycle];
        }
    });

    // Observe battery percentage & power-source changes so threshold Auto-LPM activates immediately
    int pctToken = 0;
    notify_register_dispatch("com.apple.system.powersources.percent", &pctToken, dispatch_get_main_queue(), ^(int token) {
        if (!self.deviceLocked && self.autoLpmThreshold > 0) {
            [self evaluateThresholdLPMWithSample:BPReadQuickBatterySample()];
        }
    });

    int srcToken = 0;
    notify_register_dispatch("com.apple.system.powersources.source", &srcToken, dispatch_get_main_queue(), ^(int token) {
        BPLiveBatterySample sample = BPReadQuickBatterySample();
        if (sample.valid && sample.hasExternalState && sample.externalConnected) {
            [self cancelAutoLpmTimers];
        }
        if (!self.deviceLocked && self.autoLpmThreshold > 0) {
            [self evaluateThresholdLPMWithSample:sample];
        }
    });
}

- (void)cancelAutoLpmTimers {
    [self.autoLpmTimer invalidate];
    self.autoLpmTimer = nil;
    if (self.autoLpmPersistentTimer && [self.autoLpmPersistentTimer respondsToSelector:@selector(invalidate)]) {
        [self.autoLpmPersistentTimer invalidate];
    }
    self.autoLpmPersistentTimer = nil;
}

- (void)reloadPreferences {
    NSInteger oldThreshold = self.autoLpmThreshold;
    NSString *oldProfile = [self.powerProfile copy];

    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:BPPreferencesPath()];
    self.hudEnabled = [prefs[BP_PREF_HUD_ENABLED] boolValue];
    self.hudCompact = [prefs[BP_PREF_HUD_COMPACT] boolValue];

    double interval = [prefs[BP_PREF_HUD_INTERVAL_SEC] doubleValue];
    self.hudInterval = (interval >= 1.0 && interval <= 30.0) ? interval : 3.0;

    NSString *profile = [prefs[BP_PREF_POWER_PROFILE] isKindOfClass:[NSString class]] ? prefs[BP_PREF_POWER_PROFILE] : @"balanced";
    self.powerProfile = profile;

    self.autoLpmOnLock = [prefs[BP_PREF_AUTO_LPM_ON_LOCK] boolValue];
    if (prefs[BP_PREF_AUTO_LPM_DELAY_SEC] != nil) {
        NSInteger delay = [prefs[BP_PREF_AUTO_LPM_DELAY_SEC] integerValue];
        self.autoLpmDelaySec = MAX(0, MIN(1800, delay));
    } else {
        self.autoLpmDelaySec = 120;
    }
    self.autoLpmNightOnly = [prefs[BP_PREF_AUTO_LPM_NIGHT_ONLY] boolValue];
    self.autoLpmNightStartHour = (prefs[BP_PREF_AUTO_LPM_NIGHT_START] != nil)
        ? [prefs[BP_PREF_AUTO_LPM_NIGHT_START] integerValue] : 22;
    self.autoLpmNightEndHour = (prefs[BP_PREF_AUTO_LPM_NIGHT_END] != nil)
        ? [prefs[BP_PREF_AUTO_LPM_NIGHT_END] integerValue] : 7;
    self.autoLpmMaxPercent = [prefs[BP_PREF_AUTO_LPM_MAX_PERCENT] integerValue];

    if (!self.autoLpmOnLock) {
        [self cancelAutoLpmTimers];
    }
    self.autoLpmThreshold = [prefs[BP_PREF_AUTO_LPM_THRESHOLD] integerValue];

    // Only reset a manual LPM-off override if the user explicitly changed the threshold or power profile
    if (self.autoLpmThreshold != oldThreshold || (oldProfile && ![self.powerProfile isEqualToString:oldProfile])) {
        self.thresholdOverrideByUser = NO;
    }

    self.reduceMotionEnabled = [prefs[BP_PREF_REDUCE_MOTION] boolValue];
    self.limitFrameRate60Hz = [prefs[BP_PREF_LIMIT_FRAME_RATE] boolValue];

    if (prefs[BP_PREF_STANDBY_TRACKING] != nil) {
        self.standbyTrackingEnabled = [prefs[BP_PREF_STANDBY_TRACKING] boolValue];
    } else {
        self.standbyTrackingEnabled = YES;
    }

    [self updateHUDLifecycle];
    [self applyPowerProfileHooks];
}

- (void)applyPowerProfileHooks {
    // Apply Reduce Motion and 60Hz Limit preferences immediately if set
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:BPPreferencesPath()];
    if (prefs[BP_PREF_REDUCE_MOTION] != nil) {
        BPApplyReduceMotion(self.reduceMotionEnabled);
    }
    if (prefs[BP_PREF_LIMIT_FRAME_RATE] != nil) {
        BPApplyLimitFrameRate(self.limitFrameRate60Hz);
    }

    // Check battery threshold Auto-LPM when unlocked
    if (!self.deviceLocked) {
        [self evaluateThresholdLPMWithSample:BPReadQuickBatterySample()];
    }
}

#pragma mark - Lock / Unlock Standby Tracker & Auto-LPM

- (BOOL)shouldEngageStandbyLPMForSample:(BPLiveBatterySample)sample {
    if (!self.autoLpmOnLock || !sample.valid || !sample.hasExternalState || sample.externalConnected) {
        return NO;
    }
    if (self.autoLpmMaxPercent > 0 && sample.percent > self.autoLpmMaxPercent) {
        return NO;
    }
    if (self.autoLpmNightOnly && !BPIsWithinNightWindow(self.autoLpmNightStartHour, self.autoLpmNightEndHour)) {
        return NO;
    }
    return YES;
}

- (void)scheduleSleepSafeStandbyLPMTimerWithDelay:(NSTimeInterval)delay {
    [self cancelAutoLpmTimers];

    static Class pcTimerClass = Nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dlopen("/System/Library/PrivateFrameworks/PersistentConnection.framework/PersistentConnection", RTLD_LAZY);
        pcTimerClass = NSClassFromString(@"PCPersistentTimer");
    });

    if (pcTimerClass && [pcTimerClass instancesRespondToSelector:@selector(initWithTimeInterval:serviceIdentifier:target:selector:userInfo:)]) {
        PCPersistentTimer *pt = [[pcTimerClass alloc] initWithTimeInterval:delay
                                                         serviceIdentifier:@"com.lukaswalzik.batterypulse.standbylpm"
                                                                    target:self
                                                                  selector:@selector(enableStandbyLPM:)
                                                                  userInfo:nil];
        if (pt && [pt respondsToSelector:@selector(scheduleInRunLoop:)]) {
            [pt scheduleInRunLoop:[NSRunLoop mainRunLoop]];
            self.autoLpmPersistentTimer = pt;
            return;
        }
    }

    self.autoLpmTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                         target:self
                                                       selector:@selector(enableStandbyLPM:)
                                                       userInfo:nil
                                                        repeats:NO];
}

- (void)handleDeviceLocked {
    BPLiveBatterySample sample = BPReadQuickBatterySample();
    self.lockSample = sample;
    self.lockTimestamp = [[NSDate date] timeIntervalSince1970];
    self.lockUptime = mach_continuous_time();
    self.hasLockSnapshot = sample.valid && sample.hasExternalState && !sample.externalConnected;
    self.lpmWasEnabledBeforeLock = BPIsLowPowerModeActive();
    self.lpmManagedByStandby = NO;

    // Detect if user manually turned off threshold LPM before locking
    if (!self.lpmWasEnabledBeforeLock && self.lpmManagedByThreshold &&
        sample.valid && !sample.externalConnected &&
        sample.percent > 0 && sample.percent <= self.autoLpmThreshold) {
        self.lpmManagedByThreshold = NO;
        self.thresholdOverrideByUser = YES;
    }

    [self cancelAutoLpmTimers];
    if (self.hasLockSnapshot && !self.lpmWasEnabledBeforeLock && [self shouldEngageStandbyLPMForSample:sample]) {
        if (self.autoLpmDelaySec <= 0) {
            self.lpmManagedByStandby = [self setLowPowerModeInternally:YES];
        } else {
            [self scheduleSleepSafeStandbyLPMTimerWithDelay:(NSTimeInterval)self.autoLpmDelaySec];
        }
    }
}

- (void)enableStandbyLPM:(id)timer {
    if (timer != self.autoLpmTimer && timer != self.autoLpmPersistentTimer) return;
    [self cancelAutoLpmTimers];
    if (!self.deviceLocked || !self.autoLpmOnLock || BPIsLowPowerModeActive()) return;

    BPLiveBatterySample sample = BPReadQuickBatterySample();
    if ([self shouldEngageStandbyLPMForSample:sample]) {
        self.lpmManagedByStandby = [self setLowPowerModeInternally:YES];
    }
}

- (void)handleDeviceUnlocked {
    [self cancelAutoLpmTimers];

    BPLiveBatterySample unlockSample = BPReadQuickBatterySample();
    NSTimeInterval unlockTimestamp = [[NSDate date] timeIntervalSince1970];
    BOOL lpmAtUnlock = BPIsLowPowerModeActive();
    NSString *lpmState = @"mixedOrManual";
    if (self.lpmManagedByStandby && lpmAtUnlock) {
        lpmState = @"auto";
    } else if (!self.lpmManagedByStandby && !self.lpmWasEnabledBeforeLock && !lpmAtUnlock) {
        lpmState = @"offAtEndpoints";
    }

    if (self.standbyTrackingEnabled && self.hasLockSnapshot &&
        unlockSample.valid && unlockSample.hasExternalState && !unlockSample.externalConnected) {
        mach_timebase_info_data_t timebase = {0};
        if (mach_timebase_info(&timebase) == KERN_SUCCESS && timebase.denom != 0) {
            double durationSec = (double)(mach_continuous_time() - self.lockUptime)
                               * (double)timebase.numer / (double)timebase.denom / 1e9;
            if (durationSec >= 60.0) {
                [self appendStandbySessionFrom:self.lockSample
                                     lockTime:self.lockTimestamp
                                           to:unlockSample
                                   unlockTime:unlockTimestamp
                                  durationSec:durationSec
                               standbyLpmUsed:self.lpmManagedByStandby
                                    lpmState:lpmState];
            }
        }
    }
    self.hasLockSnapshot = NO;

    if (self.lpmManagedByStandby) {
        self.lpmManagedByStandby = NO;
        BOOL shouldStayOnForThreshold = (!self.thresholdOverrideByUser &&
                                         self.autoLpmThreshold > 0 &&
                                         unlockSample.valid && unlockSample.hasExternalState &&
                                         !unlockSample.externalConnected && unlockSample.percent > 0 &&
                                         unlockSample.percent <= self.autoLpmThreshold);
        if (!self.lpmWasEnabledBeforeLock && lpmAtUnlock) {
            if (shouldStayOnForThreshold) {
                self.lpmManagedByThreshold = YES;
            } else {
                [self setLowPowerModeInternally:NO];
            }
        }
    }

    // Evaluate threshold-based Auto-LPM
    if (unlockSample.valid) {
        [self evaluateThresholdLPMWithSample:unlockSample];
    }
}

- (void)evaluateThresholdLPMWithSample:(BPLiveBatterySample)sample {
    if (!sample.valid) return;
    if (self.autoLpmThreshold <= 0) {
        self.lpmManagedByThreshold = NO;
        self.thresholdOverrideByUser = NO;
        return;
    }

    // Re-arm threshold Auto-LPM once battery has charged back above the configured threshold
    if (sample.percent > self.autoLpmThreshold) {
        self.thresholdOverrideByUser = NO;
    }

    if (!sample.externalConnected && sample.percent > 0 && sample.percent <= self.autoLpmThreshold) {
        BOOL lpmActive = BPIsLowPowerModeActive();
        if (!lpmActive) {
            // If we previously enabled threshold LPM and it is now OFF, the user turned it off manually
            if (self.lpmManagedByThreshold) {
                self.lpmManagedByThreshold = NO;
                self.thresholdOverrideByUser = YES;
                return;
            }
            if (self.thresholdOverrideByUser) {
                return;
            }
            self.lpmManagedByThreshold = [self setLowPowerModeInternally:YES];
        }
    } else if (self.lpmManagedByThreshold && (sample.externalConnected || sample.percent >= self.autoLpmThreshold + 5)) {
        [self setLowPowerModeInternally:NO];
        self.lpmManagedByThreshold = NO;
    }
}

- (void)appendStandbySessionFrom:(BPLiveBatterySample)lockS
                        lockTime:(NSTimeInterval)lockT
                              to:(BPLiveBatterySample)unlockS
                      unlockTime:(NSTimeInterval)unlockT
                     durationSec:(NSTimeInterval)durationSec
                  standbyLpmUsed:(BOOL)standbyLpmUsed
                         lpmState:(NSString *)lpmState {
    int64_t deltaMAh = lockS.rawCurrentMAh - unlockS.rawCurrentMAh;
    int64_t deltaPercent = lockS.percent - unlockS.percent;
    double avgStandbyMA = ((double)deltaMAh * 3600.0) / durationSec;
    double designMAh = (double)(lockS.designCapacityMAh > 0 ? lockS.designCapacityMAh : 3181);
    double pctPerHour = ((double)deltaMAh / designMAh) * 100.0 * (3600.0 / durationSec);

     NSDictionary *session = @{
        @"startTimestamp": @(round(lockT)),
        @"endTimestamp": @(round(unlockT)),
        @"durationSec": @(round(durationSec)),
        @"startPercent": @(lockS.percent),
        @"endPercent": @(unlockS.percent),
        @"deltaPercent": @(deltaPercent),
        @"startRawMAh": @(lockS.rawCurrentMAh),
        @"endRawMAh": @(unlockS.rawCurrentMAh),
        @"deltaMAh": @(deltaMAh),
        @"avgStandbyMA": @(round(avgStandbyMA * 10.0) / 10.0),
        @"percentPerHour": @(round(pctPerHour * 100.0) / 100.0),
        @"startTempC": @(round(lockS.tempC * 10.0) / 10.0),
        @"endTempC": @(round(unlockS.tempC * 10.0) / 10.0),
        @"designCapacityMAh": @(designMAh),
        @"standbyLpmUsed": standbyLpmUsed ? @YES : @NO,
        @"lpmState": lpmState
    };

    static dispatch_queue_t logQueue;
    static dispatch_once_t queueToken;
    dispatch_once(&queueToken, ^{
        logQueue = dispatch_queue_create("com.lukaswalzik.batterypulse.standby", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(logQueue, ^{
        NSString *logPath = BPStandbyLogPath();
        NSString *dir = [logPath stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

        NSMutableArray *sessions = [NSMutableArray array];
        NSData *existing = [NSData dataWithContentsOfFile:logPath];
        if (existing.length > 0) {
            id parsed = [NSJSONSerialization JSONObjectWithData:existing options:0 error:nil];
            if ([parsed isKindOfClass:[NSArray class]]) {
                [sessions addObjectsFromArray:parsed];
            }
        }

        [sessions insertObject:session atIndex:0];
        if (sessions.count > 500) {
            [sessions removeObjectsInRange:NSMakeRange(500, sessions.count - 500)];
        }

        NSData *outData = [NSJSONSerialization dataWithJSONObject:sessions options:0 error:nil];
        if (outData) {
            [outData writeToFile:logPath atomically:YES];
        }
    });
}

#pragma mark - HUD Window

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

    if (s.charging || s.instantMA >= 0) {
        self.pillLabel.textColor = [UIColor colorWithRed:0.32 green:0.86 blue:1.0 alpha:1.0];
    } else if (s.instantMA <= -700) {
        self.pillLabel.textColor = [UIColor colorWithRed:1.0 green:0.36 blue:0.36 alpha:1.0];
    } else if (s.instantMA <= -350) {
        self.pillLabel.textColor = [UIColor colorWithRed:1.0 green:0.75 blue:0.25 alpha:1.0];
    } else {
        self.pillLabel.textColor = [UIColor colorWithRed:0.32 green:0.92 blue:0.55 alpha:1.0];
    }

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
