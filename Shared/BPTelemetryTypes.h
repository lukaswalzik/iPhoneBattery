#ifndef BP_TELEMETRY_TYPES_H
#define BP_TELEMETRY_TYPES_H

#import <Foundation/Foundation.h>

// Package & Bundle Identifiers
#define BP_BUNDLE_ID            @"com.lukaswalzik.batterypulse"
#define BP_PREFS_DOMAIN         @"com.lukaswalzik.batterypulse"

// Darwin Notification Names (App <-> Tweak IPC)
#define BP_NOTIFY_PREFS_CHANGED "com.lukaswalzik.batterypulse.prefsChanged"
#define BP_NOTIFY_TOGGLE_HUD    "com.lukaswalzik.batterypulse.toggleHUD"
#define BP_NOTIFY_POWER_PROFILE "com.lukaswalzik.batterypulse.powerProfileChanged"

// Shared Preference Keys (used by App and Tweak)
#define BP_PREF_HUD_ENABLED             @"hudEnabled"
#define BP_PREF_HUD_INTERVAL_SEC        @"hudIntervalSec"
#define BP_PREF_HUD_COMPACT             @"hudCompact"
#define BP_PREF_POWER_PROFILE           @"powerProfile"        // "balanced", "eco" (v2), "ultra" (v2)
#define BP_PREF_ALERT_DRAIN_MA          @"alertDrainThresholdMA"
#define BP_PREF_ALERT_TEMP_C            @"alertTempThresholdC"

// Rootless / Rootful Path Resolution Helper
static inline NSString *BPRootPath(NSString *relativePath) {
    NSString *clean = [relativePath hasPrefix:@"/"] ? relativePath : [@"/" stringByAppendingString:relativePath];
    NSString *jbRootless = [@"/var/jb" stringByAppendingString:clean];
    if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb"]) {
        return jbRootless;
    }
    return clean;
}

static inline NSString *BPPreferencesPath(void) {
    return BPRootPath(@"/var/mobile/Library/Preferences/com.lukaswalzik.batterypulse.plist");
}

static inline NSString *BPHelperBinaryPath(void) {
    return BPRootPath(@"/usr/bin/battmon");
}

static inline NSString *BPTweaksDirectoryPath(void) {
    return BPRootPath(@"/Library/MobileSubstrate/DynamicLibraries");
}

#endif /* BP_TELEMETRY_TYPES_H */
