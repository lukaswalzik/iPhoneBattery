#import "BPBatteryReader.h"
#import <CoreFoundation/CoreFoundation.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <notify.h>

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

static int64_t BPSignedInt64(id obj, int64_t fallback) {
    if (![obj isKindOfClass:[NSNumber class]]) {
        return fallback;
    }
    return (int64_t)[(NSNumber *)obj unsignedLongLongValue];
}

static BOOL BPBoolValue(id obj) {
    if ([obj isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)obj boolValue];
    }
    return NO;
}

static double BPParseTemperatureC(id obj) {
    if (![obj isKindOfClass:[NSNumber class]]) {
        return 0.0;
    }
    double raw = [(NSNumber *)obj doubleValue];
    if (raw > 1000.0) {
        return raw / 100.0; // centi-degrees C (standard AppleSmartBattery)
    } else if (raw > 150.0) {
        return raw / 10.0;
    }
    return raw;
}

static NSString *BPThermalPressureString(uint64_t level) {
    switch (level) {
        case 0:  return @"nominal";
        case 10: return @"moderate";
        case 20: return @"heavy";
        case 30: return @"trapping";
        case 40: return @"sleeping";
        default:
            if (level < 10) return @"nominal";
            if (level < 20) return @"moderate";
            if (level < 30) return @"heavy";
            return @"critical";
    }
}

@implementation BPBatteryReader

+ (NSDictionary<NSString *, id> *)readRawIOKitProperties {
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
        return nil;
    }

    const char *serviceNames[] = { "AppleSmartBattery", "IOPMPowerSource" };
    for (size_t i = 0; i < 2; i++) {
        CFMutableDictionaryRef matching = fnMatching(serviceNames[i]);
        if (!matching) continue;

        // kIOMainPortDefault == MACH_PORT_NULL == 0 on iOS 15+
        bp_io_service_t service = fnGetService(0, matching);
        if (service) {
            CFMutableDictionaryRef cfProps = NULL;
            kern_return_t kr = fnCreateProps(service, &cfProps, kCFAllocatorDefault, 0);
            fnRelease(service);
            if (kr == KERN_SUCCESS && cfProps) {
                NSDictionary *result = CFBridgingRelease(cfProps);
                if ([result isKindOfClass:[NSDictionary class]] && result.count > 0) {
                    return result;
                }
            }
        }
    }
    return nil;
}

+ (uint64_t)readThermalPressureLevel {
    int token = 0;
    uint64_t state = 0;
    if (notify_register_check("com.apple.system.thermalpressurelevel", &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &state);
        notify_cancel(token);
    }
    return state;
}

+ (NSDictionary<NSString *, id> *)readBatteryTelemetry {
    NSDictionary *props = [self readRawIOKitProperties];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];

    BOOL available = (props != nil);
    out[@"available"] = available ? @YES : @NO;
    out[@"lowPowerMode"] = [NSProcessInfo processInfo].isLowPowerModeEnabled ? @YES : @NO;

    // Detect iPhone 14 Pro Always-On Display setting
    NSDictionary *sbPrefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.apple.springboard.plist"];
    if (sbPrefs[@"SBEnableAlwaysOn"] != nil) {
        out[@"alwaysOnDisplay"] = [sbPrefs[@"SBEnableAlwaysOn"] boolValue] ? @YES : @NO;
    }

    uint64_t thermalLevel = [self readThermalPressureLevel];
    out[@"thermalPressureLevel"] = @(thermalLevel);
    out[@"thermalPressure"] = BPThermalPressureString(thermalLevel);

    if (!available) {
        out[@"error"] = @"Unable to read AppleSmartBattery from IOKit registry";
        return out;
    }

    NSDictionary *batteryData = [props[@"BatteryData"] isKindOfClass:[NSDictionary class]] ? props[@"BatteryData"] : @{};
    NSDictionary *adapterDetails = [props[@"AdapterDetails"] isKindOfClass:[NSDictionary class]] ? props[@"AdapterDetails"] : @{};
    NSDictionary *lifetimeData = [batteryData[@"LifetimeData"] isKindOfClass:[NSDictionary class]] ? batteryData[@"LifetimeData"] : @{};

    int64_t currentPercent = BPSignedInt64(props[@"CurrentCapacity"], 0);
    int64_t voltageMV = BPSignedInt64(props[@"Voltage"], 0);
    int64_t bootVoltageMV = BPSignedInt64(props[@"BootVoltage"], 0);
    int64_t instantAmperageMA = BPSignedInt64(props[@"InstantAmperage"],
                                              BPSignedInt64(props[@"Amperage"], 0));
    int64_t averageAmperageMA = BPSignedInt64(props[@"Amperage"], instantAmperageMA);

    double powerWatts = ((double)voltageMV * (double)instantAmperageMA) / 1000000.0;
    double tempC = BPParseTemperatureC(props[@"Temperature"]);
    if (tempC <= 0.0 && props[@"VirtualTemperature"]) {
        tempC = BPParseTemperatureC(props[@"VirtualTemperature"]);
    }

    int64_t cycleCount = BPSignedInt64(props[@"CycleCount"],
                                       BPSignedInt64(batteryData[@"CycleCount"], 0));
    int64_t designCapacity = BPSignedInt64(props[@"DesignCapacity"],
                                           BPSignedInt64(batteryData[@"DesignCapacity"], 0));
    int64_t nominalCapacity = BPSignedInt64(props[@"NominalChargeCapacity"],
                                            BPSignedInt64(batteryData[@"NominalChargeCapacity"], 0));
    int64_t rawMaxCapacity = BPSignedInt64(props[@"AppleRawMaxCapacity"],
                                           BPSignedInt64(batteryData[@"AppleRawMaxCapacity"], 0));
    int64_t rawCurrentCapacity = BPSignedInt64(props[@"AppleRawCurrentCapacity"],
                                               BPSignedInt64(batteryData[@"AppleRawCurrentCapacity"], 0));

    double nominalHealthPct = (designCapacity > 0 && nominalCapacity > 0)
        ? ((double)nominalCapacity / (double)designCapacity) * 100.0 : 0.0;
    double rawHealthPct = (designCapacity > 0 && rawMaxCapacity > 0)
        ? ((double)rawMaxCapacity / (double)designCapacity) * 100.0 : 0.0;

    BOOL isCharging = BPBoolValue(props[@"IsCharging"]);
    BOOL externalConnected = BPBoolValue(props[@"ExternalConnected"]);
    BOOL fullyCharged = BPBoolValue(props[@"FullyCharged"]);
    BOOL atCriticalLevel = BPBoolValue(props[@"AtCriticalLevel"]);

    out[@"percent"] = @(currentPercent);
    out[@"voltageMV"] = @(voltageMV);
    out[@"bootVoltageMV"] = @(bootVoltageMV);
    out[@"instantAmperageMA"] = @(instantAmperageMA);
    out[@"averageAmperageMA"] = @(averageAmperageMA);
    out[@"powerWatts"] = @(round(powerWatts * 1000.0) / 1000.0);
    out[@"temperatureC"] = @(round(tempC * 100.0) / 100.0);
    out[@"cycleCount"] = @(cycleCount);
    out[@"designCapacityMAh"] = @(designCapacity);
    out[@"nominalCapacityMAh"] = @(nominalCapacity);
    out[@"rawMaxCapacityMAh"] = @(rawMaxCapacity);
    out[@"rawCurrentCapacityMAh"] = @(rawCurrentCapacity);
    out[@"nominalHealthPercent"] = @(round(nominalHealthPct * 10.0) / 10.0);
    out[@"rawHealthPercent"] = @(round(rawHealthPct * 10.0) / 10.0);
    out[@"isCharging"] = isCharging ? @YES : @NO;
    out[@"externalConnected"] = externalConnected ? @YES : @NO;
    out[@"fullyCharged"] = fullyCharged ? @YES : @NO;
    out[@"atCriticalLevel"] = atCriticalLevel ? @YES : @NO;

    // Optional Gas Gauge / Cell / Impedance Diagnostics
    if ([batteryData[@"CellVoltage"] isKindOfClass:[NSArray class]]) {
        NSMutableArray *cells = [NSMutableArray array];
        for (id c in batteryData[@"CellVoltage"]) {
            if ([c isKindOfClass:[NSNumber class]]) {
                [cells addObject:@(BPSignedInt64(c, 0))];
            }
        }
        out[@"cellVoltagesMV"] = cells;
    }

    id weightedRa = batteryData[@"WeightedRa"];
    if ([weightedRa isKindOfClass:[NSArray class]] && [(NSArray *)weightedRa count] > 0) {
        id first = [(NSArray *)weightedRa firstObject];
        if ([first isKindOfClass:[NSNumber class]]) {
            out[@"weightedRa"] = @([first integerValue]);
        }
    } else if ([weightedRa isKindOfClass:[NSNumber class]]) {
        out[@"weightedRa"] = @([weightedRa integerValue]);
    }

    id qmaxObj = batteryData[@"Qmax"];
    if ([qmaxObj isKindOfClass:[NSArray class]] && [(NSArray *)qmaxObj count] > 0) {
        id first = [(NSArray *)qmaxObj firstObject];
        if ([first isKindOfClass:[NSNumber class]]) {
            out[@"qmaxMAh"] = @([first integerValue]);
        }
    } else if ([qmaxObj isKindOfClass:[NSNumber class]]) {
        out[@"qmaxMAh"] = @([qmaxObj integerValue]);
    }

    if ([batteryData[@"Serial"] isKindOfClass:[NSString class]]) {
        out[@"serial"] = batteryData[@"Serial"];
    } else if ([props[@"Serial"] isKindOfClass:[NSString class]]) {
        out[@"serial"] = props[@"Serial"];
    }

    if ([batteryData[@"ChemID"] isKindOfClass:[NSNumber class]]) {
        out[@"chemID"] = [NSString stringWithFormat:@"0x%llX",
                          (unsigned long long)[batteryData[@"ChemID"] unsignedLongLongValue]];
    }

    // Adapter details when connected
    if (adapterDetails.count > 0) {
        NSMutableDictionary *adapter = [NSMutableDictionary dictionary];
        if ([adapterDetails[@"Watts"] isKindOfClass:[NSNumber class]])          adapter[@"watts"] = @([adapterDetails[@"Watts"] integerValue]);
        if ([adapterDetails[@"Current"] isKindOfClass:[NSNumber class]])        adapter[@"currentMA"] = @([adapterDetails[@"Current"] integerValue]);
        if ([adapterDetails[@"AdapterVoltage"] isKindOfClass:[NSNumber class]]) adapter[@"voltageMV"] = @([adapterDetails[@"AdapterVoltage"] integerValue]);
        if ([adapterDetails[@"Name"] isKindOfClass:[NSString class]]) {
            adapter[@"name"] = adapterDetails[@"Name"];
        }
        if ([adapterDetails[@"Description"] isKindOfClass:[NSString class]]) {
            adapter[@"description"] = adapterDetails[@"Description"];
        }
        if ([adapterDetails[@"IsWireless"] isKindOfClass:[NSNumber class]])     adapter[@"isWireless"] = BPBoolValue(adapterDetails[@"IsWireless"]) ? @YES : @NO;
        out[@"adapter"] = adapter;
    }

    // Lifetime diagnostics (useful to evaluate newly replaced battery!)
    if (lifetimeData.count > 0) {
        NSMutableDictionary *life = [NSMutableDictionary dictionary];
        if ([lifetimeData[@"MaximumTemperature"] isKindOfClass:[NSNumber class]])      life[@"maxTempRaw"] = @([lifetimeData[@"MaximumTemperature"] doubleValue]);
        if ([lifetimeData[@"MinimumTemperature"] isKindOfClass:[NSNumber class]])      life[@"minTempRaw"] = @([lifetimeData[@"MinimumTemperature"] doubleValue]);
        if ([lifetimeData[@"AverageTemperature"] isKindOfClass:[NSNumber class]])      life[@"avgTempRaw"] = @([lifetimeData[@"AverageTemperature"] doubleValue]);
        if ([lifetimeData[@"TotalOperatingTime"] isKindOfClass:[NSNumber class]])      life[@"totalOperatingHours"] = @([lifetimeData[@"TotalOperatingTime"] integerValue]);
        if ([lifetimeData[@"MaximumChargeCurrent"] isKindOfClass:[NSNumber class]])    life[@"maxChargeCurrentMA"] = @(BPSignedInt64(lifetimeData[@"MaximumChargeCurrent"], 0));
        if ([lifetimeData[@"MaximumDischargeCurrent"] isKindOfClass:[NSNumber class]]) life[@"maxDischargeCurrentMA"] = @(BPSignedInt64(lifetimeData[@"MaximumDischargeCurrent"], 0));
        if ([lifetimeData[@"MaximumPackVoltage"] isKindOfClass:[NSNumber class]])      life[@"maxPackVoltageMV"] = @([lifetimeData[@"MaximumPackVoltage"] integerValue]);
        if ([lifetimeData[@"MinimumPackVoltage"] isKindOfClass:[NSNumber class]])      life[@"minPackVoltageMV"] = @([lifetimeData[@"MinimumPackVoltage"] integerValue]);
        out[@"lifetime"] = life;
    }

    return out;
}

@end
