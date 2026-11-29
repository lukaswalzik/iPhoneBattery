#import <Foundation/Foundation.h>
#import <unistd.h>
#import <sys/utsname.h>
#import "BPTelemetryTypes.h"
#import "BPBatteryReader.h"
#import "BPProcessMonitor.h"
#import "BPTweakInspector.h"
#import "BPCrashAnalyzer.h"

static NSString *BPDeviceModelIdentifier(void) {
    struct utsname sysinfo;
    if (uname(&sysinfo) == 0) {
        return [NSString stringWithUTF8String:sysinfo.machine] ?: @"unknown";
    }
    return @"unknown";
}

static void BPPrintUsage(void) {
    fprintf(stderr,
            "BatteryPulse Root Telemetry Helper (battmon v0.1.0)\n"
            "Usage:\n"
            "  battmon [options]\n\n"
            "Options:\n"
            "  --json              Output full telemetry snapshot as JSON (default when piped)\n"
            "  --battery           Show battery telemetry only\n"
            "  --processes         Show top battery-draining processes\n"
            "  --tweaks            Show Dopamine tweak injection report\n"
            "  --crashes           Show recent crashes & crash-looping daemons (24h)\n"
            "  --sample-ms <ms>    Process sampling window in ms (default: 500, range: 100-5000)\n"
            "  --limit <n>         Max processes to include (default: 40)\n"
            "  --watch <sec>       Continuously refresh terminal output every N seconds\n"
            "  --help              Show this help\n");
}

static NSDictionary *BPCollectSnapshot(BOOL includeBattery,
                                       BOOL includeProcesses,
                                       BOOL includeTweaks,
                                       BOOL includeCrashes,
                                       NSUInteger sampleMs,
                                       NSUInteger processLimit) {
    NSMutableDictionary *root = [NSMutableDictionary dictionary];
    root[@"version"] = @"0.1.1";
    root[@"timestamp"] = @(round([[NSDate date] timeIntervalSince1970]));
    root[@"deviceModel"] = BPDeviceModelIdentifier();
    root[@"osVersion"] = [[NSProcessInfo processInfo] operatingSystemVersionString] ?: @"";
    root[@"runningAsRoot"] = (geteuid() == 0) ? @YES : @NO;
    root[@"rootlessPrefix"] = BPRootPath(@"/");

    if (includeBattery) {
        root[@"battery"] = [BPBatteryReader readBatteryTelemetry];
    }

    NSMutableArray<NSMutableDictionary<NSString *, id> *> *allProcs = [NSMutableArray array];
    if (includeProcesses || includeTweaks) {
        NSDictionary *procSummary = nil;
        allProcs = [BPProcessMonitor sampleProcessesWithDurationMs:sampleMs summaryOut:&procSummary];
        if (procSummary) {
            root[@"processSummary"] = procSummary;
        }
    }

    if (includeTweaks) {
        root[@"tweaks"] = [BPTweakInspector inspectTweaksWithProcesses:allProcs];
    }

    if (includeProcesses) {
        if (processLimit > 0 && allProcs.count > processLimit) {
            root[@"processes"] = [allProcs subarrayWithRange:NSMakeRange(0, processLimit)];
        } else {
            root[@"processes"] = allProcs;
        }
    }

    if (includeCrashes) {
        root[@"crashes"] = [BPCrashAnalyzer analyzeRecentCrashes];
    }

    return root;
}

static void BPPrintHumanReadable(NSDictionary *snap) {
    printf("=== BatteryPulse Telemetry (%s | root=%s) ===\n",
           [snap[@"deviceModel"] UTF8String],
           [snap[@"runningAsRoot"] boolValue] ? "yes" : "no");

    NSDictionary *bat = snap[@"battery"];
    if (bat) {
        if ([bat[@"available"] boolValue]) {
            printf("\n[Battery Hardware]\n");
            printf("  Level:      %lld%% (%s%s)\n",
                   [bat[@"percent"] longLongValue],
                   [bat[@"isCharging"] boolValue] ? "Charging" : "Discharging",
                   [bat[@"lowPowerMode"] boolValue] ? ", Low Power Mode" : "");
            printf("  Live Flow:  %+lld mA  |  %.2f W  |  %.3f V\n",
                   [bat[@"instantAmperageMA"] longLongValue],
                   [bat[@"powerWatts"] doubleValue],
                   [bat[@"voltageMV"] doubleValue] / 1000.0);
            printf("  Temp:       %.1f C  |  Thermal Pressure: %s\n",
                   [bat[@"temperatureC"] doubleValue],
                   [bat[@"thermalPressure"] UTF8String]);
            printf("  Health:     Nominal %.1f%% (%lld/%lld mAh) | RawMax %.1f%% (%lld mAh) | Cycles: %lld\n",
                   [bat[@"nominalHealthPercent"] doubleValue],
                   [bat[@"nominalCapacityMAh"] longLongValue],
                   [bat[@"designCapacityMAh"] longLongValue],
                   [bat[@"rawHealthPercent"] doubleValue],
                   [bat[@"rawMaxCapacityMAh"] longLongValue],
                   [bat[@"cycleCount"] longLongValue]);
            if (bat[@"weightedRa"]) {
                printf("  Impedance:  WeightedRa=%ld | RawNow=%lld mAh\n",
                       (long)[bat[@"weightedRa"] integerValue],
                       [bat[@"rawCurrentCapacityMAh"] longLongValue]);
            }
        } else {
            printf("\n[Battery Hardware] Unavailable: %s\n", [bat[@"error"] UTF8String]);
        }
    }

    NSArray *procs = snap[@"processes"];
    if (procs.count > 0) {
        NSDictionary *sum = snap[@"processSummary"];
        printf("\n[Top Processes | total=%lu | cpu=%.1f%% | wakeups=%.1f/s | energy=%.0f mW]\n",
               (unsigned long)[sum[@"totalProcesses"] unsignedIntegerValue],
               [sum[@"totalCpuPercent"] doubleValue],
               [sum[@"totalWakeupsPerSec"] doubleValue],
               [sum[@"totalEnergyMw"] doubleValue]);
        printf("  %-6s %-24s %6s %8s %7s %7s %6s  %s\n",
               "PID", "NAME", "CPU%", "WKUP/S", "mW", "RAM MB", "SCORE", "TWEAKS");
        NSUInteger maxShow = MIN(procs.count, (NSUInteger)20);
        for (NSUInteger i = 0; i < maxShow; i++) {
            NSDictionary *p = procs[i];
            NSArray *tw = p[@"injectedTweaks"];
            NSString *twStr = (tw.count > 0) ? [NSString stringWithFormat:@"%lu (%@)",
                                                (unsigned long)tw.count,
                                                [[tw subarrayWithRange:NSMakeRange(0, MIN(tw.count, (NSUInteger)2))] componentsJoinedByString:@","]] : @"-";
            printf("  %-6d %-24.24s %5.1f%% %8.1f %7.1f %7.1f %6.1f  %s\n",
                   [p[@"pid"] intValue],
                   [p[@"name"] UTF8String],
                   [p[@"cpuPercent"] doubleValue],
                   [p[@"wakeupsPerSec"] doubleValue],
                   [p[@"energyMw"] doubleValue],
                   [p[@"physFootprintMB"] doubleValue],
                   [p[@"drainScore"] doubleValue],
                   [twStr UTF8String]);
        }
    }

    NSArray *tweaks = snap[@"tweaks"];
    if (tweaks.count > 0) {
        printf("\n[Dopamine Tweaks (%lu found)]\n", (unsigned long)tweaks.count);
        NSUInteger maxShow = MIN(tweaks.count, (NSUInteger)15);
        for (NSUInteger i = 0; i < maxShow; i++) {
            NSDictionary *t = tweaks[i];
            printf("  %-26.26s [%s] scope=%-16s impact=%-8s procs=%lu maxScore=%.1f\n",
                   [t[@"name"] UTF8String],
                   [t[@"enabled"] boolValue] ? "ON " : "OFF",
                   [t[@"scope"] UTF8String],
                   [t[@"impactLevel"] UTF8String],
                   (unsigned long)[t[@"matchedProcessCount"] unsignedIntegerValue],
                   [t[@"maxProcessDrainScore"] doubleValue]);
        }
    }

    NSDictionary *crashes = snap[@"crashes"];
    if (crashes) {
        printf("\n[Crash & Crash-Loop Check (24h)]\n");
        printf("  Crashes: %lu | Jetsam: %lu | Crash-Looping Daemons: %lu\n",
               (unsigned long)[crashes[@"totalCrashes24h"] unsignedIntegerValue],
               (unsigned long)[crashes[@"jetsamEvents24h"] unsignedIntegerValue],
               (unsigned long)[crashes[@"crashLoopProcesses"] unsignedIntegerValue]);
        NSArray *entries = crashes[@"entries"];
        for (NSUInteger i = 0; i < MIN(entries.count, (NSUInteger)8); i++) {
            NSDictionary *e = entries[i];
            printf("  - %-26s 24h=%lu  1h=%lu %s\n",
                   [e[@"processName"] UTF8String],
                   (unsigned long)[e[@"count24h"] unsignedIntegerValue],
                   (unsigned long)[e[@"count1h"] unsignedIntegerValue],
                   [e[@"isCrashLoop"] boolValue] ? "!! CRASH-LOOP !!" : "");
        }
    }
    fflush(stdout);
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        // Elevate to root when installed with setuid bit (chmod 4755 root:wheel)
        if (geteuid() == 0) {
            setuid(0);
            setgid(0);
        }

        BOOL jsonMode = !isatty(STDOUT_FILENO);
        BOOL explicitSection = NO;
        BOOL wantBattery = NO;
        BOOL wantProcesses = NO;
        BOOL wantTweaks = NO;
        BOOL wantCrashes = NO;
        NSUInteger sampleMs = 500;
        NSUInteger limit = 45;
        NSUInteger watchSec = 0;

        for (int i = 1; i < argc; i++) {
            NSString *arg = [NSString stringWithUTF8String:argv[i]];
            if ([arg isEqualToString:@"--json"]) {
                jsonMode = YES;
            } else if ([arg isEqualToString:@"--pretty"] || [arg isEqualToString:@"--text"]) {
                jsonMode = NO;
            } else if ([arg isEqualToString:@"--battery"]) {
                explicitSection = YES;
                wantBattery = YES;
            } else if ([arg isEqualToString:@"--processes"]) {
                explicitSection = YES;
                wantProcesses = YES;
            } else if ([arg isEqualToString:@"--tweaks"]) {
                explicitSection = YES;
                wantTweaks = YES;
            } else if ([arg isEqualToString:@"--crashes"]) {
                explicitSection = YES;
                wantCrashes = YES;
            } else if ([arg isEqualToString:@"--sample-ms"] && i + 1 < argc) {
                sampleMs = (NSUInteger)strtoul(argv[++i], NULL, 10);
            } else if ([arg isEqualToString:@"--limit"] && i + 1 < argc) {
                limit = (NSUInteger)strtoul(argv[++i], NULL, 10);
            } else if ([arg isEqualToString:@"--watch"] && i + 1 < argc) {
                watchSec = (NSUInteger)strtoul(argv[++i], NULL, 10);
            } else if ([arg isEqualToString:@"--help"] || [arg isEqualToString:@"-h"]) {
                BPPrintUsage();
                return 0;
            }
        }

        if (!explicitSection) {
            wantBattery = YES;
            wantProcesses = YES;
            wantTweaks = YES;
            wantCrashes = YES;
        }

        do {
            @autoreleasepool {
                NSDictionary *snap = BPCollectSnapshot(wantBattery, wantProcesses, wantTweaks, wantCrashes, sampleMs, limit);
                if (jsonMode) {
                    NSError *jsonErr = nil;
                    NSData *data = [NSJSONSerialization dataWithJSONObject:snap options:0 error:&jsonErr];
                    if (data) {
                        fwrite(data.bytes, 1, data.length, stdout);
                        fputc('\n', stdout);
                        fflush(stdout);
                    } else {
                        fprintf(stderr, "{\"error\":\"JSON serialization failed\"}\n");
                        return 1;
                    }
                } else {
                    if (watchSec > 0) {
                        printf("\033[2J\033[H");
                    }
                    BPPrintHumanReadable(snap);
                }
            }
            if (watchSec > 0) {
                sleep((unsigned int)watchSec);
            }
        } while (watchSec > 0);
    }
    return 0;
}
