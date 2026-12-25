#import <Foundation/Foundation.h>
#import <unistd.h>
#import <sys/utsname.h>
#import "BPTelemetryTypes.h"
#import "BPBatteryReader.h"
#import "BPProcessMonitor.h"
#import "BPTweakInspector.h"
#import "BPTweakManager.h"
#import "BPLaunchDaemonInspector.h"
#import "BPCrashAnalyzer.h"
#import "BPPowerlogReader.h"
#import "BPStandbyReader.h"

static NSString *BPDeviceModelIdentifier(void) {
    struct utsname sysinfo;
    if (uname(&sysinfo) == 0) {
        return [NSString stringWithUTF8String:sysinfo.machine] ?: @"unknown";
    }
    return @"unknown";
}

static int BPWriteJSONAndExit(NSDictionary *dict) {
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:&err];
    if (!data) {
        fprintf(stderr, "{\"ok\":false,\"error\":\"JSON serialization failed\"}\n");
        return 1;
    }
    fwrite(data.bytes, 1, data.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
    return [dict[@"ok"] boolValue] ? 0 : 1;
}

static void BPPrintUsage(void) {
    fprintf(stderr,
            "BatteryPulse Root Telemetry Helper (battmon v%s)\n"
            "Usage:\n"
            "  battmon [options]\n\n"
            "Options:\n"
            "  --json              Output full telemetry snapshot as JSON (default when piped)\n"
            "  --pretty            Human-readable terminal summary\n"
            "  --battery           Show battery telemetry only\n"
            "  --processes         Show top battery-draining processes\n"
            "  --tweaks            Show Dopamine tweak injection report\n"
            "  --crashes           Show recent crashes, crash-loops & backtrace suspects\n"
            "  --standby           Show lock/unlock standby drain sessions\n"
            "  --powerlog          Show 24h & 7d Apple Powerlog subsystem & app breakdown\n"
            "  --skip-powerlog     Skip Powerlog SQLite query (fast live tick mode)\n"
            "  --sample-ms <ms>    Process sampling window in ms (default: 500, range: 100-5000)\n"
            "  --limit <n>         Max processes to include (default: 45)\n"
            "  --watch <sec>       Continuously refresh terminal output every N seconds\n"
            "  --toggle-tweak <f>  Toggle tweak fileName with --enable or --disable (reversible)\n"
            "  --restore-tweaks    Restore all tweaks modified by BatteryPulse\n"
            "  --tweak-changes     Print BatteryPulse-managed tweak changes journal as JSON\n"
            "  --kill-pid <pid>    Safely terminate a non-critical runaway process (SIGKILL)\n"
            "  --clear-standby     Clear stored standby sessions log to start fresh\n"
            "  --service-status <n>Check launchd/process status of allowlisted system service\n"
            "  --pause-service <n> Temporarily pause allowlisted service until resume/reboot\n"
            "  --resume-service <n>Resume paused allowlisted service\n"
            "  --respring          Trigger rootless-safe SpringBoard reload (sbreload)\n"
            "  --help              Show this help\n",
            [BP_VERSION_STRING UTF8String]);
}

static NSDictionary *BPCollectSnapshot(BOOL includeBattery,
                                       BOOL includeProcesses,
                                       BOOL includeTweaks,
                                       BOOL includeCrashes,
                                       BOOL includeStandby,
                                       BOOL includePowerlog,
                                       NSUInteger sampleMs,
                                       NSUInteger processLimit) {
    NSMutableDictionary *root = [NSMutableDictionary dictionary];
    root[@"version"] = BP_VERSION_STRING;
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
        root[@"launchDaemons"] = [BPLaunchDaemonInspector inspectLaunchDaemonsWithProcesses:allProcs];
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

    if (includeStandby) {
        root[@"standby"] = [BPStandbyReader readStandbySummary];
    }

    if (includePowerlog) {
        root[@"powerlog"] = [BPPowerlogReader readPowerlogSummary];
    }

    return root;
}

static void BPPrintHumanReadable(NSDictionary *snap) {
    printf("=== BatteryPulse Telemetry v%s (%s | root=%s) ===\n",
           [snap[@"version"] UTF8String],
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

    NSDictionary *standby = snap[@"standby"];
    if (standby && [standby[@"sessionCount"] integerValue] > 0) {
        printf("\n[Standby Drain (Screen-Off)]\n");
        long validCount = (long)[standby[@"validSessionCount"] integerValue];
        printf("  Eligible sessions: %ld / %ld\n", validCount, (long)[standby[@"sessionCount"] integerValue]);
        if (validCount > 0) {
            printf("  Avg discharge: %.1f mA over %.0f min (%.2f %% of design capacity/h)\n",
                   [standby[@"avgStandbyMA"] doubleValue],
                   [standby[@"totalStandbyMinutes"] doubleValue],
                   [standby[@"avgPercentPerHour"] doubleValue]);
        }
    }

    NSDictionary *pl = snap[@"powerlog"];
    if (pl && [pl[@"available"] boolValue]) {
        NSArray *subs = pl[@"subsystems"];
        NSArray *nodes = pl[@"topNodes"];
        printf("\n[Apple Powerlog - recorded energy shares]\n");
        for (NSUInteger i = 0; i < MIN(subs.count, (NSUInteger)6); i++) {
            NSDictionary *s = subs[i];
            printf("  Subsystem %-20s %5.1f%%\n", [s[@"name"] UTF8String], [s[@"percent"] doubleValue]);
        }
        if (nodes.count > 0) {
            printf("  Top Powerlog entries:\n");
            for (NSUInteger i = 0; i < MIN(nodes.count, (NSUInteger)8); i++) {
                NSDictionary *n = nodes[i];
                printf("    - %-28s %5.1f%%\n", [n[@"name"] UTF8String], [n[@"percent"] doubleValue]);
            }
        }
    }

    NSArray *procs = snap[@"processes"];
    if (procs.count > 0) {
        NSDictionary *sum = snap[@"processSummary"];
        printf("\n[Top Processes | total=%lu | cpu=%.1f%% | wakeups=%.1f/s]\n",
               (unsigned long)[sum[@"totalProcesses"] unsignedIntegerValue],
               [sum[@"totalCpuPercent"] doubleValue],
               [sum[@"totalWakeupsPerSec"] doubleValue]);
        printf("  %-6s %-24s %6s %8s %7s %6s  %s\n",
               "PID", "NAME", "CPU%", "WKUP/S", "RAM MB", "SCORE", "TWEAKS");
        NSUInteger maxShow = MIN(procs.count, (NSUInteger)18);
        for (NSUInteger i = 0; i < maxShow; i++) {
            NSDictionary *p = procs[i];
            NSArray *tw = p[@"injectedTweaks"];
            NSString *twStr = (tw.count > 0) ? [NSString stringWithFormat:@"%lu (%@)",
                                                (unsigned long)tw.count,
                                                [[tw subarrayWithRange:NSMakeRange(0, MIN(tw.count, (NSUInteger)3))] componentsJoinedByString:@", "]] : @"-";
            printf("  %-6d %-24.24s %5.1f%% %8.1f %7.1f %6.1f  %s\n",
                   [p[@"pid"] intValue],
                   [p[@"name"] UTF8String],
                   [p[@"cpuPercent"] doubleValue],
                   [p[@"wakeupsPerSec"] doubleValue],
                   [p[@"physFootprintMB"] doubleValue],
                   [p[@"drainScore"] doubleValue],
                   [twStr UTF8String]);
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
            NSString *exc = [e[@"exceptionType"] length] > 0 ? e[@"exceptionType"] : @"";
            NSArray *sus = e[@"suspectTweaks"];
            NSString *susStr = (sus.count > 0) ? [NSString stringWithFormat:@" | Suspects: %@", [sus componentsJoinedByString:@", "]] : @"";
            printf("  - %-22s 24h=%lu 1h=%lu %s %s%s\n",
                   [e[@"processName"] UTF8String],
                   (unsigned long)[e[@"count24h"] unsignedIntegerValue],
                   (unsigned long)[e[@"count1h"] unsignedIntegerValue],
                   [e[@"isCrashLoop"] boolValue] ? "[CRASH-LOOP]" : "",
                   [exc UTF8String],
                   [susStr UTF8String]);
        }
    }
    fflush(stdout);
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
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
        BOOL wantStandby = NO;
        BOOL wantPowerlog = NO;
        BOOL skipPowerlog = NO;
        NSUInteger sampleMs = 500;
        NSUInteger limit = 45;
        NSUInteger watchSec = 0;
        NSString *toggleTweakFile = nil;
        NSNumber *toggleTweakEnable = nil;
        BOOL wantRestoreTweaks = NO;
        BOOL wantTweakChanges = NO;
        BOOL wantRespring = NO;
        BOOL wantClearStandby = NO;
        pid_t killPid = 0;
        NSString *serviceStatusName = nil;
        NSString *pauseServiceName = nil;
        NSString *resumeServiceName = nil;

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
            } else if ([arg isEqualToString:@"--standby"]) {
                explicitSection = YES;
                wantStandby = YES;
            } else if ([arg isEqualToString:@"--powerlog"]) {
                explicitSection = YES;
                wantPowerlog = YES;
            } else if ([arg isEqualToString:@"--skip-powerlog"]) {
                skipPowerlog = YES;
            } else if ([arg isEqualToString:@"--sample-ms"] && i + 1 < argc) {
                sampleMs = (NSUInteger)strtoul(argv[++i], NULL, 10);
            } else if ([arg isEqualToString:@"--limit"] && i + 1 < argc) {
                limit = (NSUInteger)strtoul(argv[++i], NULL, 10);
            } else if ([arg isEqualToString:@"--watch"] && i + 1 < argc) {
                watchSec = (NSUInteger)strtoul(argv[++i], NULL, 10);
            } else if ([arg isEqualToString:@"--toggle-tweak"] && i + 1 < argc) {
                toggleTweakFile = [NSString stringWithUTF8String:argv[++i]];
            } else if ([arg isEqualToString:@"--enable"]) {
                toggleTweakEnable = @YES;
            } else if ([arg isEqualToString:@"--disable"]) {
                toggleTweakEnable = @NO;
            } else if ([arg isEqualToString:@"--restore-tweaks"]) {
                wantRestoreTweaks = YES;
            } else if ([arg isEqualToString:@"--tweak-changes"]) {
                wantTweakChanges = YES;
            } else if ([arg isEqualToString:@"--kill-pid"] && i + 1 < argc) {
                killPid = (pid_t)strtol(argv[++i], NULL, 10);
            } else if ([arg isEqualToString:@"--clear-standby"]) {
                wantClearStandby = YES;
            } else if ([arg isEqualToString:@"--service-status"] && i + 1 < argc) {
                serviceStatusName = [NSString stringWithUTF8String:argv[++i]];
            } else if ([arg isEqualToString:@"--pause-service"] && i + 1 < argc) {
                pauseServiceName = [NSString stringWithUTF8String:argv[++i]];
            } else if ([arg isEqualToString:@"--resume-service"] && i + 1 < argc) {
                resumeServiceName = [NSString stringWithUTF8String:argv[++i]];
            } else if ([arg isEqualToString:@"--respring"]) {
                wantRespring = YES;
            } else if ([arg isEqualToString:@"--help"] || [arg isEqualToString:@"-h"]) {
                BPPrintUsage();
                return 0;
            }
        }

        if (serviceStatusName != nil) {
            return BPWriteJSONAndExit([BPTweakManager systemDaemonStatus:serviceStatusName]);
        }

        if (pauseServiceName != nil) {
            return BPWriteJSONAndExit([BPTweakManager setSystemDaemon:pauseServiceName paused:YES]);
        }

        if (resumeServiceName != nil) {
            return BPWriteJSONAndExit([BPTweakManager setSystemDaemon:resumeServiceName paused:NO]);
        }

        if (killPid > 0) {
            return BPWriteJSONAndExit([BPTweakManager terminateProcessWithPID:killPid]);
        }

        if (wantClearStandby) {
            return BPWriteJSONAndExit([BPTweakManager clearStandbyLog]);
        }

        if (toggleTweakFile != nil) {
            if (toggleTweakEnable == nil) {
                return BPWriteJSONAndExit(@{
                    @"ok": @NO,
                    @"error": @"Bitte --enable oder --disable angeben."
                });
            }
            return BPWriteJSONAndExit([BPTweakManager toggleTweakFileName:toggleTweakFile
                                                                   enable:[toggleTweakEnable boolValue]]);
        }

        if (wantRestoreTweaks) {
            return BPWriteJSONAndExit([BPTweakManager restoreAllManagedTweaks]);
        }

        if (wantTweakChanges) {
            return BPWriteJSONAndExit([BPTweakManager readManagedChangesSummary]);
        }

        if (wantRespring) {
            if (geteuid() != 0) {
                return BPWriteJSONAndExit(@{
                    @"ok": @NO,
                    @"error": @"Root-Rechte (UID 0) für Respring erforderlich."
                });
            }
            NSString *method = nil;
            NSString *errMsg = nil;
            BOOL ok = [BPTweakManager executeRespringWithMethodOut:&method errorOut:&errMsg];
            if (ok) {
                return BPWriteJSONAndExit(@{
                    @"ok": @YES,
                    @"method": method ?: @"sbreload"
                });
            }
            return BPWriteJSONAndExit(@{
                @"ok": @NO,
                @"error": errMsg ?: @"Respring fehlgeschlagen."
            });
        }

        if (!explicitSection) {
            wantBattery = YES;
            wantProcesses = YES;
            wantTweaks = YES;
            wantCrashes = YES;
            wantStandby = YES;
            wantPowerlog = !skipPowerlog;
        }

        do {
            @autoreleasepool {
                NSDictionary *snap = BPCollectSnapshot(wantBattery,
                                                       wantProcesses,
                                                       wantTweaks,
                                                       wantCrashes,
                                                       wantStandby,
                                                       wantPowerlog,
                                                       sampleMs,
                                                       limit);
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
