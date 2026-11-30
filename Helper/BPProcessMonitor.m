#import "BPProcessMonitor.h"
#import "BPLibProcCompat.h"
#import <sys/sysctl.h>
#import <mach/mach_time.h>
#import <unistd.h>
#import <time.h>

typedef struct {
    pid_t pid;
    pid_t ppid;
    uid_t uid;
    double startEpoch;
    char comm[MAXCOMLEN + 1];
    BOOL hasRusage;
    struct rusage_info_v4 ru;
} BPProcSnapshot;

static mach_timebase_info_data_t BPGetTimebase(void) {
    static mach_timebase_info_data_t tb;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        mach_timebase_info(&tb);
        if (tb.denom == 0) {
            tb.numer = 1;
            tb.denom = 1;
        }
    });
    return tb;
}

static inline double BPTicksToNanoseconds(uint64_t ticks) {
    mach_timebase_info_data_t tb = BPGetTimebase();
    return ((double)ticks * (double)tb.numer) / (double)tb.denom;
}

static NSString *BPExtractBundleIDForPath(NSString *execPath) {
    if (execPath.length == 0) return @"";
    NSRange appRange = [execPath rangeOfString:@".app/"];
    if (appRange.location == NSNotFound) return @"";

    NSString *appDir = [execPath substringToIndex:(appRange.location + 4)];
    static NSMutableDictionary<NSString *, NSString *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });

    NSString *cached = cache[appDir];
    if (cached) return cached;

    NSString *infoPath = [appDir stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    NSString *bid = [info[@"CFBundleIdentifier"] isKindOfClass:[NSString class]] ? info[@"CFBundleIdentifier"] : @"";
    cache[appDir] = bid;
    return bid;
}

static NSString *BPClassifyProcess(NSString *name, NSString *path, NSString *bundleId) {
    if ([name isEqualToString:@"SpringBoard"] || [name isEqualToString:@"backboardd"]) {
        return @"springboard";
    }
    if ([path containsString:@"/var/jb/"] || [path containsString:@"/.jbroot/"]) {
        return @"jailbreak";
    }
    if (bundleId.length > 0 && ![path hasPrefix:@"/System/Library/CoreServices/"]) {
        return @"app";
    }
    if ([path containsString:@".app/"]) {
        return @"app";
    }
    return @"daemon";
}

static NSMutableDictionary<NSNumber *, NSValue *> *BPCaptureProcessSnapshots(NSUInteger *deniedCountOut) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) {
        return [NSMutableDictionary dictionary];
    }

    // Add headroom in case new processes spawn between the two sysctl calls
    size += size / 4 + sizeof(struct kinfo_proc) * 16;
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(size);
    if (!procs) {
        return [NSMutableDictionary dictionary];
    }

    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) {
        free(procs);
        return [NSMutableDictionary dictionary];
    }

    size_t count = size / sizeof(struct kinfo_proc);
    bp_proc_pid_rusage_fn fnRusage = bp_resolve_proc_pid_rusage();
    NSMutableDictionary<NSNumber *, NSValue *> *map = [NSMutableDictionary dictionaryWithCapacity:count];
    NSUInteger denied = 0;

    for (size_t i = 0; i < count; i++) {
        pid_t pid = procs[i].kp_proc.p_pid;
        if (pid <= 0) continue;

        BPProcSnapshot snap;
        memset(&snap, 0, sizeof(snap));
        snap.pid = pid;
        snap.ppid = procs[i].kp_eproc.e_ppid;
        snap.uid = procs[i].kp_eproc.e_ucred.cr_uid;
        snap.startEpoch = (double)procs[i].kp_proc.p_starttime.tv_sec +
                          ((double)procs[i].kp_proc.p_starttime.tv_usec / 1e6);
        strlcpy(snap.comm, procs[i].kp_proc.p_comm, sizeof(snap.comm));

        if (fnRusage) {
            int ret = fnRusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&snap.ru);
            if (ret == 0) {
                snap.hasRusage = YES;
            } else {
                denied++;
            }
        }

        map[@(pid)] = [NSValue valueWithBytes:&snap objCType:@encode(BPProcSnapshot)];
    }

    free(procs);
    if (deniedCountOut) *deniedCountOut = denied;
    return map;
}

@implementation BPProcessMonitor

+ (NSMutableArray<NSMutableDictionary<NSString *, id> *> *)sampleProcessesWithDurationMs:(NSUInteger)sampleMs
                                                                              summaryOut:(NSDictionary<NSString *, id> * _Nullable * _Nullable)summaryOut {
    if (sampleMs < 100) sampleMs = 100;
    if (sampleMs > 5000) sampleMs = 5000;

    NSUInteger denied1 = 0, denied2 = 0;
    uint64_t t1 = mach_absolute_time();
    NSDictionary<NSNumber *, NSValue *> *snap1 = BPCaptureProcessSnapshots(&denied1);

    usleep((useconds_t)(sampleMs * 1000));

    uint64_t t2 = mach_absolute_time();
    NSDictionary<NSNumber *, NSValue *> *snap2 = BPCaptureProcessSnapshots(&denied2);

    double dtNs = BPTicksToNanoseconds(t2 - t1);
    if (dtNs <= 0.0) dtNs = (double)sampleMs * 1e6;
    double dtSec = dtNs / 1e9;
    double nowEpoch = [[NSDate date] timeIntervalSince1970];

    bp_proc_pidpath_fn fnPidPath = bp_resolve_proc_pidpath();
    pid_t selfPid = getpid();

    NSMutableArray<NSMutableDictionary<NSString *, id> *> *results = [NSMutableArray arrayWithCapacity:snap2.count];
    double totalCpuPct = 0.0;
    double totalWakeupsPerSec = 0.0;
    double totalEnergyMw = 0.0;
    NSUInteger highWakeupCount = 0;

    for (NSNumber *pidKey in snap2) {
        BPProcSnapshot s2;
        [snap2[pidKey] getValue:&s2];
        if (s2.pid == selfPid) continue; // Exclude battmon itself from drain list

        BPProcSnapshot s1;
        BOOL hasPrev = NO;
        NSValue *v1 = snap1[pidKey];
        if (v1) {
            [v1 getValue:&s1];
            hasPrev = (s1.hasRusage && s2.hasRusage &&
                       s1.ru.ri_proc_start_abstime == s2.ru.ri_proc_start_abstime);
        }

        // Resolve full executable path
        NSString *execPath = @"";
        if (fnPidPath) {
            char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
            memset(pathBuf, 0, sizeof(pathBuf));
            if (fnPidPath(s2.pid, pathBuf, sizeof(pathBuf)) > 0) {
                execPath = [NSString stringWithUTF8String:pathBuf] ?: @"";
            }
        }

        NSString *name = execPath.length > 0
            ? [execPath lastPathComponent]
            : ([NSString stringWithUTF8String:s2.comm] ?: @"unknown");

        NSString *bundleId = BPExtractBundleIDForPath(execPath);
        NSString *category = BPClassifyProcess(name, execPath, bundleId);

        double userCpuPct = 0.0;
        double sysCpuPct = 0.0;
        double bgCpuPct = 0.0;
        double idleWkupsPerSec = 0.0;
        double intWkupsPerSec = 0.0;
        double energyMw = 0.0;
        double diskReadKBPerSec = 0.0;
        double diskWriteKBPerSec = 0.0;
        double physFootprintMB = 0.0;
        double totalCpuSec = 0.0;

        if (s2.hasRusage) {
            physFootprintMB = (double)s2.ru.ri_phys_footprint / (1024.0 * 1024.0);
            totalCpuSec = BPTicksToNanoseconds(s2.ru.ri_user_time + s2.ru.ri_system_time) / 1e9;
        }

        if (hasPrev) {
            uint64_t dUser = (s2.ru.ri_user_time >= s1.ru.ri_user_time) ? (s2.ru.ri_user_time - s1.ru.ri_user_time) : 0;
            uint64_t dSys  = (s2.ru.ri_system_time >= s1.ru.ri_system_time) ? (s2.ru.ri_system_time - s1.ru.ri_system_time) : 0;
            uint64_t dBg   = (s2.ru.ri_cpu_time_qos_background >= s1.ru.ri_cpu_time_qos_background)
                ? (s2.ru.ri_cpu_time_qos_background - s1.ru.ri_cpu_time_qos_background) : 0;
            uint64_t dMaint = (s2.ru.ri_cpu_time_qos_maintenance >= s1.ru.ri_cpu_time_qos_maintenance)
                ? (s2.ru.ri_cpu_time_qos_maintenance - s1.ru.ri_cpu_time_qos_maintenance) : 0;

            userCpuPct = (BPTicksToNanoseconds(dUser) / dtNs) * 100.0;
            sysCpuPct  = (BPTicksToNanoseconds(dSys) / dtNs) * 100.0;
            bgCpuPct   = (BPTicksToNanoseconds(dBg + dMaint) / dtNs) * 100.0;

            uint64_t dIdleWk = (s2.ru.ri_pkg_idle_wkups >= s1.ru.ri_pkg_idle_wkups)
                ? (s2.ru.ri_pkg_idle_wkups - s1.ru.ri_pkg_idle_wkups) : 0;
            uint64_t dIntWk  = (s2.ru.ri_interrupt_wkups >= s1.ru.ri_interrupt_wkups)
                ? (s2.ru.ri_interrupt_wkups - s1.ru.ri_interrupt_wkups) : 0;

            idleWkupsPerSec = (double)dIdleWk / dtSec;
            intWkupsPerSec  = (double)dIntWk / dtSec;

            uint64_t e1 = s1.ru.ri_billed_energy + s1.ru.ri_serviced_energy;
            uint64_t e2 = s2.ru.ri_billed_energy + s2.ru.ri_serviced_energy;
            uint64_t dEnergyNJ = (e2 >= e1) ? (e2 - e1) : 0;
            energyMw = ((double)dEnergyNJ / dtSec) / 1e6;

            uint64_t dRead  = (s2.ru.ri_diskio_bytesread >= s1.ru.ri_diskio_bytesread)
                ? (s2.ru.ri_diskio_bytesread - s1.ru.ri_diskio_bytesread) : 0;
            uint64_t dWrite = (s2.ru.ri_diskio_byteswritten >= s1.ru.ri_diskio_byteswritten)
                ? (s2.ru.ri_diskio_byteswritten - s1.ru.ri_diskio_byteswritten) : 0;
            diskReadKBPerSec  = ((double)dRead / 1024.0) / dtSec;
            diskWriteKBPerSec = ((double)dWrite / 1024.0) / dtSec;
        }

        double cpuPct = userCpuPct + sysCpuPct;
        double wakeupsPerSec = idleWkupsPerSec + intWkupsPerSec;
        double uptimeSec = MAX(0.0, nowEpoch - s2.startEpoch);

        // Composite battery drain score weighting CPU, SoC wakeups, direct energy, and disk writes
        double drainScore = (cpuPct * 1.25)
                          + (wakeupsPerSec * 0.25)
                          + (energyMw * 0.08)
                          + (diskWriteKBPerSec * 0.02);

        totalCpuPct += cpuPct;
        totalWakeupsPerSec += wakeupsPerSec;
        totalEnergyMw += energyMw;
        if (wakeupsPerSec >= 30.0) {
            highWakeupCount++;
        }

        NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithDictionary:@{
            @"pid": @(s2.pid),
            @"ppid": @(s2.ppid),
            @"uid": @(s2.uid),
            @"name": name,
            @"path": execPath,
            @"bundleId": bundleId,
            @"category": category,
            @"cpuPercent": @(round(cpuPct * 100.0) / 100.0),
            @"userCpuPercent": @(round(userCpuPct * 100.0) / 100.0),
            @"systemCpuPercent": @(round(sysCpuPct * 100.0) / 100.0),
            @"bgCpuPercent": @(round(bgCpuPct * 100.0) / 100.0),
            @"wakeupsPerSec": @(round(wakeupsPerSec * 10.0) / 10.0),
            @"idleWakeupsPerSec": @(round(idleWkupsPerSec * 10.0) / 10.0),
            @"interruptWakeupsPerSec": @(round(intWkupsPerSec * 10.0) / 10.0),
            @"energyMw": @(round(energyMw * 10.0) / 10.0),
            @"diskReadKBPerSec": @(round(diskReadKBPerSec * 10.0) / 10.0),
            @"diskWriteKBPerSec": @(round(diskWriteKBPerSec * 10.0) / 10.0),
            @"physFootprintMB": @(round(physFootprintMB * 10.0) / 10.0),
            @"totalCpuSec": @(round(totalCpuSec * 10.0) / 10.0),
            @"processStartEpoch": @(s2.startEpoch),
            @"rusageAvailable": s2.hasRusage ? @YES : @NO,
            @"uptimeSec": @(round(uptimeSec)),
            @"drainScore": @(round(drainScore * 100.0) / 100.0),
            @"injectedTweaks": [NSMutableArray array]
        }];

        [results addObject:entry];
    }

    // Sort by drainScore descending, then totalCpuSec descending
    [results sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double da = [a[@"drainScore"] doubleValue];
        double db = [b[@"drainScore"] doubleValue];
        if (da != db) return (db > da) ? NSOrderedDescending : NSOrderedAscending;

        double ta = [a[@"totalCpuSec"] doubleValue];
        double tb = [b[@"totalCpuSec"] doubleValue];
        if (ta != tb) return (tb > ta) ? NSOrderedDescending : NSOrderedAscending;

        return [a[@"name"] compare:b[@"name"]];
    }];

    if (summaryOut) {
        *summaryOut = @{
            @"totalProcesses": @(results.count),
            @"sampleDurationMs": @(isfinite(dtSec) ? round(dtSec * 1000.0) : 0.0),
            @"totalCpuPercent": @(isfinite(totalCpuPct) ? round(totalCpuPct * 10.0) / 10.0 : 0.0),
            @"totalWakeupsPerSec": @(isfinite(totalWakeupsPerSec) ? round(totalWakeupsPerSec * 10.0) / 10.0 : 0.0),
            @"totalEnergyMw": @(isfinite(totalEnergyMw) ? round(totalEnergyMw * 10.0) / 10.0 : 0.0),
            @"highWakeupProcesses": @(highWakeupCount),
            @"rusageDeniedCount": @(denied2),
            @"runningAsRoot": (geteuid() == 0) ? @YES : @NO
        };
    }

    return results;
}

@end
