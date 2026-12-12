#import "BPTweakManager.h"
#import "BPTelemetryTypes.h"
#import "BPLibProcCompat.h"
#import <spawn.h>
#import <unistd.h>
#import <signal.h>
#import <errno.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <sys/wait.h>

extern char **environ;

static NSString *BPBaseNameFromFileName(NSString *fileName) {
    NSString *base = fileName;
    if ([base hasSuffix:@".disabled"]) {
        base = [base stringByDeletingPathExtension];
    }
    if ([base hasSuffix:@".dylib"]) {
        base = [base stringByDeletingPathExtension];
    }
    return base;
}

static NSString *BPTrimmedDisplayName(NSString *baseName) {
    NSString *trimmed = [baseName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : baseName;
}

static BOOL BPIsValidTweakFileName(NSString *fileName) {
    if (fileName.length == 0 || fileName.length > 255) return NO;
    if ([fileName containsString:@"/"] || [fileName containsString:@"\\"] || [fileName containsString:@".."]) return NO;
    if ([fileName rangeOfString:@"\0"].location != NSNotFound) return NO;
    return ([fileName hasSuffix:@".dylib"] || [fileName hasSuffix:@".disabled"]);
}

static NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *BPLoadChangesJournal(void) {
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *map = [NSMutableDictionary dictionary];
    NSData *data = [NSData dataWithContentsOfFile:BPTweakChangesLogPath()];
    if (data.length == 0) return map;

    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if ([parsed isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)parsed;
        NSDictionary *items = [dict[@"changes"] isKindOfClass:[NSDictionary class]] ? dict[@"changes"] : nil;
        if (items) {
            for (id key in items) {
                if ([key isKindOfClass:[NSString class]] && [items[key] isKindOfClass:[NSDictionary class]]) {
                    map[key] = items[key];
                }
            }
        }
    }
    return map;
}

static BOOL BPSaveChangesJournal(NSDictionary<NSString *, NSDictionary<NSString *, id> *> *map, NSError **errorOut) {
    NSString *path = BPTweakChangesLogPath();
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

    NSDictionary *payload = @{
        @"version": @(1),
        @"updatedAt": @(round([[NSDate date] timeIntervalSince1970])),
        @"changes": map ?: @{}
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:errorOut];
    if (!json) return NO;

    BOOL ok = [json writeToFile:path options:NSDataWritingAtomic error:errorOut];
    if (ok) {
        chmod(path.fileSystemRepresentation, 0644);
    }
    return ok;
}

static NSArray<NSDictionary<NSString *, id> *> *BPJournalEntriesArray(NSDictionary<NSString *, NSDictionary<NSString *, id> *> *map) {
    NSMutableArray<NSDictionary<NSString *, id> *> *list = [NSMutableArray array];
    for (NSString *key in map) {
        NSDictionary *entry = map[key];
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        [list addObject:@{
            @"key": key,
            @"name": entry[@"name"] ?: key,
            @"originalFileName": entry[@"originalFileName"] ?: @"",
            @"currentFileName": entry[@"currentFileName"] ?: @"",
            @"originalEnabled": [entry[@"originalEnabled"] boolValue] ? @YES : @NO,
            @"currentEnabled": [entry[@"currentEnabled"] boolValue] ? @YES : @NO,
            @"updatedAt": entry[@"updatedAt"] ?: @(0)
        }];
    }
    [list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] caseInsensitiveCompare:b[@"name"]];
    }];
    return list;
}

@implementation BPTweakManager

+ (BOOL)isProtectedTweakName:(NSString *)displayName {
    if (displayName.length == 0) return YES;
    NSString *lower = [[displayName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    static NSSet<NSString *> *protectedExact = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        protectedExact = [NSSet setWithArray:@[
            @"batterypulsetweak",
            @"choicy",
            @"choicysb",
            @"choicyloader",
            @"ellekit",
            @"libellekit",
            @"mobilesubstrate",
            @"substrate",
            @"substitute",
            @"libhooker",
            @"systemhook",
            @"dopamine",
            @"oldabi",
            @"preferenceloader",
            @"rocketbootstrap"
        ]];
    });
    if ([protectedExact containsObject:lower]) {
        return YES;
    }
    if ([lower hasPrefix:@"ellekit"] || [lower hasPrefix:@"choicy"] || [lower hasPrefix:@"batterypulse"]) {
        return YES;
    }
    return NO;
}

+ (NSDictionary<NSString *, id> *)readManagedChangesSummary {
    NSDictionary *map = BPLoadChangesJournal();
    NSArray *entries = BPJournalEntriesArray(map);
    return @{
        @"ok": @YES,
        @"count": @(entries.count),
        @"changes": entries
    };
}

+ (NSDictionary<NSString *, id> *)toggleTweakFileName:(NSString *)fileName enable:(BOOL)enable {
    if (geteuid() != 0) {
        return @{
            @"ok": @NO,
            @"error": @"Root-Rechte (UID 0) erforderlich, um Tweaks umzuschalten."
        };
    }

    if (!BPIsValidTweakFileName(fileName)) {
        return @{
            @"ok": @NO,
            @"error": @"Ungültiger Tweak-Dateiname."
        };
    }

    NSString *tweaksDir = BPTweaksDirectoryPath();
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *srcPath = [tweaksDir stringByAppendingPathComponent:fileName];

    BOOL isDir = NO;
    if (![fm fileExistsAtPath:srcPath isDirectory:&isDir] || isDir) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"Tweak-Datei nicht gefunden: %@", fileName]
        };
    }

    NSString *baseName = BPBaseNameFromFileName(fileName);
    NSString *displayName = BPTrimmedDisplayName(baseName);
    BOOL currentlyEnabled = [fileName hasSuffix:@".dylib"];

    if (!enable && [self isProtectedTweakName:displayName]) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"%@ ist eine geschützte System-/Jailbreak-Komponente und kann nicht deaktiviert werden.", displayName]
        };
    }

    if (currentlyEnabled == enable) {
        NSDictionary *journal = BPLoadChangesJournal();
        return @{
            @"ok": @YES,
            @"changed": @NO,
            @"name": displayName,
            @"fileName": fileName,
            @"enabled": enable ? @YES : @NO,
            @"respringRequired": @NO,
            @"managedChangesCount": @(journal.count)
        };
    }

    NSString *targetFileName = nil;
    if (enable) {
        NSString *stripped = [fileName stringByDeletingPathExtension]; // removes .disabled
        targetFileName = [stripped hasSuffix:@".dylib"] ? stripped : [stripped stringByAppendingString:@".dylib"];
    } else {
        targetFileName = [fileName stringByAppendingString:@".disabled"];
    }

    NSString *dstPath = [tweaksDir stringByAppendingPathComponent:targetFileName];
    if ([fm fileExistsAtPath:dstPath]) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"Zieldatei existiert bereits: %@", targetFileName]
        };
    }

    // Persist backup entry BEFORE moving file so the change is always reversible
    NSMutableDictionary *journal = BPLoadChangesJournal();
    NSString *journalKey = [displayName lowercaseString];
    NSDictionary *existing = journal[journalKey];

    NSString *originalFileName = existing[@"originalFileName"] ?: fileName;
    BOOL originalEnabled = existing ? [existing[@"originalEnabled"] boolValue] : currentlyEnabled;

    NSMutableDictionary *updatedJournal = [journal mutableCopy];
    if (enable == originalEnabled && [targetFileName isEqualToString:originalFileName]) {
        [updatedJournal removeObjectForKey:journalKey];
    } else {
        updatedJournal[journalKey] = @{
            @"name": displayName,
            @"originalFileName": originalFileName,
            @"currentFileName": targetFileName,
            @"originalEnabled": originalEnabled ? @YES : @NO,
            @"currentEnabled": enable ? @YES : @NO,
            @"updatedAt": @(round([[NSDate date] timeIntervalSince1970]))
        };
    }

    NSError *journalErr = nil;
    if (!BPSaveChangesJournal(updatedJournal, &journalErr)) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"Backup-Journal konnte nicht geschrieben werden: %@", journalErr.localizedDescription ?: @"Unbekannt"]
        };
    }

    NSError *moveErr = nil;
    if (![fm moveItemAtPath:srcPath toPath:dstPath error:&moveErr]) {
        // Revert journal write on move failure
        BPSaveChangesJournal(journal, nil);
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"Umbenennen fehlgeschlagen: %@", moveErr.localizedDescription ?: @"Unbekannt"]
        };
    }

    return @{
        @"ok": @YES,
        @"changed": @YES,
        @"name": displayName,
        @"fileName": targetFileName,
        @"enabled": enable ? @YES : @NO,
        @"respringRequired": @YES,
        @"managedChangesCount": @(updatedJournal.count),
        @"changes": BPJournalEntriesArray(updatedJournal)
    };
}

+ (NSDictionary<NSString *, id> *)restoreAllManagedTweaks {
    if (geteuid() != 0) {
        return @{
            @"ok": @NO,
            @"error": @"Root-Rechte (UID 0) erforderlich, um Tweaks wiederherzustellen."
        };
    }

    NSMutableDictionary *journal = BPLoadChangesJournal();
    if (journal.count == 0) {
        return @{
            @"ok": @YES,
            @"restoredCount": @(0),
            @"remainingCount": @(0),
            @"failed": @[],
            @"respringRequired": @NO
        };
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *tweaksDir = BPTweaksDirectoryPath();
    NSMutableArray<NSString *> *keysToRemove = [NSMutableArray array];
    NSMutableArray<NSString *> *failed = [NSMutableArray array];
    NSUInteger restoredCount = 0;

    for (NSString *key in [journal allKeys]) {
        NSDictionary *entry = journal[key];
        NSString *currentFile = entry[@"currentFileName"];
        NSString *originalFile = entry[@"originalFileName"];
        NSString *name = entry[@"name"] ?: key;

        if (!BPIsValidTweakFileName(currentFile) || !BPIsValidTweakFileName(originalFile)) {
            [failed addObject:[NSString stringWithFormat:@"%@: ungültiger Journal-Eintrag", name]];
            continue;
        }

        NSString *curPath = [tweaksDir stringByAppendingPathComponent:currentFile];
        NSString *origPath = [tweaksDir stringByAppendingPathComponent:originalFile];

        if ([fm fileExistsAtPath:origPath] && ![fm fileExistsAtPath:curPath]) {
            // Already back at original location
            [keysToRemove addObject:key];
            continue;
        }

        if (![fm fileExistsAtPath:curPath]) {
            // Tweak was uninstalled or manually moved
            [keysToRemove addObject:key];
            continue;
        }

        if ([fm fileExistsAtPath:origPath]) {
            [failed addObject:[NSString stringWithFormat:@"%@: Originaldatei existiert bereits", name]];
            continue;
        }

        NSError *moveErr = nil;
        if ([fm moveItemAtPath:curPath toPath:origPath error:&moveErr]) {
            [keysToRemove addObject:key];
            restoredCount++;
        } else {
            [failed addObject:[NSString stringWithFormat:@"%@: %@", name, moveErr.localizedDescription ?: @"Fehler"]];
        }
    }

    [journal removeObjectsForKeys:keysToRemove];
    BPSaveChangesJournal(journal, nil);

    return @{
        @"ok": (failed.count == 0) ? @YES : @NO,
        @"restoredCount": @(restoredCount),
        @"remainingCount": @(journal.count),
        @"failed": failed,
        @"respringRequired": (restoredCount > 0) ? @YES : @NO,
        @"changes": BPJournalEntriesArray(journal)
    };
}

+ (BOOL)executeRespringWithMethodOut:(NSString * _Nullable * _Nullable)methodOut
                            errorOut:(NSString * _Nullable * _Nullable)errorOut {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *sbreloadCandidates = @[
        BPRootPath(@"/usr/bin/sbreload"),
        @"/var/jb/usr/bin/sbreload",
        @"/usr/bin/sbreload"
    ];

    for (NSString *path in sbreloadCandidates) {
        if ([fm isExecutableFileAtPath:path]) {
            const char *argv[] = { path.fileSystemRepresentation, NULL };
            pid_t pid = 0;
            int res = posix_spawn(&pid, path.fileSystemRepresentation, NULL, NULL, (char * const *)argv, environ);
            if (res == 0) {
                if (methodOut) *methodOut = @"sbreload";
                return YES;
            }
        }
    }

    NSArray<NSString *> *killallCandidates = @[
        BPRootPath(@"/usr/bin/killall"),
        @"/var/jb/usr/bin/killall",
        @"/usr/bin/killall"
    ];
    for (NSString *path in killallCandidates) {
        if ([fm isExecutableFileAtPath:path]) {
            const char *argv[] = { path.fileSystemRepresentation, "-9", "SpringBoard", NULL };
            pid_t pid = 0;
            int res = posix_spawn(&pid, path.fileSystemRepresentation, NULL, NULL, (char * const *)argv, environ);
            if (res == 0) {
                if (methodOut) *methodOut = @"killall";
                return YES;
            }
        }
    }

    if (errorOut) {
        *errorOut = @"Weder sbreload noch killall wurde im Jailbreak-Pfad gefunden.";
    }
    return NO;
}

+ (BOOL)isProtectedProcessName:(NSString *)processName {
    if (processName.length == 0) return YES;
    NSString *lower = [[processName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    static NSSet<NSString *> *protectedProcs = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        protectedProcs = [NSSet setWithArray:@[
            @"kernel_task",
            @"launchd",
            @"springboard",
            @"backboardd",
            @"runningboardd",
            @"windowserver",
            @"securityd",
            @"powerd",
            @"usereventagent",
            @"fseventsd",
            @"notifyd",
            @"cfprefsd",
            @"configd",
            @"watchdogd",
            @"thermalmonitord",
            @"trustd",
            @"amfid",
            @"batterypulse",
            @"battmon"
        ]];
    });
    return [protectedProcs containsObject:lower];
}

+ (NSDictionary<NSString *, id> *)terminateProcessWithPID:(pid_t)pid {
    if (geteuid() != 0) {
        return @{
            @"ok": @NO,
            @"error": @"Root-Rechte (UID 0) erforderlich, um Prozesse zu beenden."
        };
    }

    if (pid <= 1 || pid == getpid()) {
        return @{
            @"ok": @NO,
            @"error": @"Ungültige oder geschützte PID."
        };
    }

    NSString *procName = @"";
    NSString *procPath = @"";
    bp_proc_pidpath_fn fnPidPath = bp_resolve_proc_pidpath();
    if (fnPidPath) {
        char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
        memset(pathBuf, 0, sizeof(pathBuf));
        if (fnPidPath((int)pid, pathBuf, sizeof(pathBuf)) > 0) {
            procPath = [NSString stringWithUTF8String:pathBuf] ?: @"";
            procName = [procPath lastPathComponent] ?: @"";
        }
    }

    if (procName.length > 0 && [self isProtectedProcessName:procName]) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"%@ ist ein geschützter Systemprozess und kann nicht direkt beendet werden.", procName]
        };
    }

    if (kill(pid, 0) != 0 && errno == ESRCH) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"Prozess PID %d läuft nicht mehr.", (int)pid]
        };
    }

    if (kill(pid, SIGKILL) != 0) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"SIGKILL fehlgeschlagen (errno=%d).", errno]
        };
    }

    return @{
        @"ok": @YES,
        @"pid": @((int)pid),
        @"name": procName.length > 0 ? procName : [NSString stringWithFormat:@"PID %d", (int)pid],
        @"signal": @"SIGKILL"
    };
}

+ (NSDictionary<NSString *, id> *)clearStandbyLog {
    NSString *path = BPStandbyLogPath();
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

    NSData *empty = [@"[]" dataUsingEncoding:NSUTF8StringEncoding];
    NSError *err = nil;
    BOOL ok = [empty writeToFile:path options:NSDataWritingAtomic error:&err];
    if (!ok) {
        return @{
            @"ok": @NO,
            @"error": [NSString stringWithFormat:@"Standby-Verlauf konnte nicht geleert werden: %@", err.localizedDescription ?: @"Unbekannt"]
        };
    }
    chmod(path.fileSystemRepresentation, 0644);
    return @{
        @"ok": @YES,
        @"cleared": @YES
    };
}

static BOOL BPIsAllowedPauseableSystemDaemon(NSString *name) {
    if (name.length == 0) return NO;
    NSString *lower = [[name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    return [lower isEqualToString:@"nanotimekitcompaniond"];
}

static NSString * _Nullable BPFindLaunchctlPath(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[
        BPRootPath(@"/bin/launchctl"),
        BPRootPath(@"/usr/bin/launchctl"),
        @"/var/jb/bin/launchctl",
        @"/var/jb/usr/bin/launchctl",
        @"/bin/launchctl",
        @"/usr/bin/launchctl"
    ];
    for (NSString *path in candidates) {
        if ([fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    return nil;
}

static NSString *BPRunCommandCapture(NSString *execPath, NSArray<NSString *> *args, int *exitCodeOut) {
    if (exitCodeOut) *exitCodeOut = -1;
    if (execPath.length == 0) return @"";

    int pipefd[2] = { -1, -1 };
    if (pipe(pipefd) != 0) {
        return @"";
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, pipefd[0]);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipefd[1]);

    NSUInteger count = 1 + args.count;
    const char **argv = (const char **)calloc(count + 1, sizeof(const char *));
    if (!argv) {
        posix_spawn_file_actions_destroy(&actions);
        close(pipefd[0]);
        close(pipefd[1]);
        return @"";
    }

    argv[0] = execPath.fileSystemRepresentation;
    for (NSUInteger i = 0; i < args.count; i++) {
        argv[i + 1] = args[i].UTF8String;
    }
    argv[count] = NULL;

    pid_t child = 0;
    int spawnRes = posix_spawn(&child, execPath.fileSystemRepresentation, &actions, NULL, (char * const *)argv, environ);
    free(argv);
    posix_spawn_file_actions_destroy(&actions);
    close(pipefd[1]);

    if (spawnRes != 0) {
        close(pipefd[0]);
        return @"";
    }

    NSMutableData *buf = [NSMutableData data];
    uint8_t chunk[2048];
    ssize_t n = 0;
    while ((n = read(pipefd[0], chunk, sizeof(chunk))) > 0) {
        if (buf.length < 32768) {
            [buf appendBytes:chunk length:(NSUInteger)n];
        }
    }
    close(pipefd[0]);

    int status = 0;
    while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
    if (exitCodeOut) {
        *exitCodeOut = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    }

    NSString *outStr = [[NSString alloc] initWithData:buf encoding:NSUTF8StringEncoding] ?: @"";
    return [outStr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static pid_t BPFindRunningPIDForExecutable(NSString *execName) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len == 0) {
        return 0;
    }
    len += len / 8;
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(len);
    if (!procs) return 0;

    pid_t matchedPid = 0;
    if (sysctl(mib, 4, procs, &len, NULL, 0) == 0) {
        size_t count = len / sizeof(struct kinfo_proc);
        bp_proc_pidpath_fn fnPidPath = bp_resolve_proc_pidpath();
        char pathBuf[PROC_PIDPATHINFO_MAXSIZE];
        for (size_t i = 0; i < count; i++) {
            pid_t pid = procs[i].kp_proc.p_pid;
            if (pid <= 1) continue;
            if (fnPidPath) {
                memset(pathBuf, 0, sizeof(pathBuf));
                if (fnPidPath((int)pid, pathBuf, sizeof(pathBuf)) > 0) {
                    NSString *p = [NSString stringWithUTF8String:pathBuf];
                    if (p && [[p lastPathComponent] caseInsensitiveCompare:execName] == NSOrderedSame) {
                        matchedPid = pid;
                        break;
                    }
                }
            }
            NSString *comm = [NSString stringWithUTF8String:procs[i].kp_proc.p_comm];
            if (comm.length >= 10 && [[execName lowercaseString] hasPrefix:[comm lowercaseString]]) {
                matchedPid = pid;
                break;
            }
        }
    }
    free(procs);
    return matchedPid;
}

static BOOL BPDaemonDictMatchesName(NSDictionary *dict, NSString *nameLower) {
    if (![dict isKindOfClass:[NSDictionary class]]) return NO;
    NSString *label = [dict[@"Label"] isKindOfClass:[NSString class]] ? dict[@"Label"] : @"";
    if ([[label lowercaseString] containsString:nameLower]) return YES;

    NSString *prog = [dict[@"Program"] isKindOfClass:[NSString class]] ? dict[@"Program"] : @"";
    if ([[[prog lastPathComponent] lowercaseString] isEqualToString:nameLower]) return YES;

    NSArray *progArgs = [dict[@"ProgramArguments"] isKindOfClass:[NSArray class]] ? dict[@"ProgramArguments"] : nil;
    if (progArgs.count > 0 && [progArgs[0] isKindOfClass:[NSString class]]) {
        if ([[[progArgs[0] lastPathComponent] lowercaseString] isEqualToString:nameLower]) return YES;
    }
    return NO;
}

static NSDictionary<NSString *, id> *BPResolveSystemDaemonSpec(NSString *name) {
    NSString *nameLower = [name lowercaseString];
    NSFileManager *fm = [NSFileManager defaultManager];

    // 1. Scan standalone plists in /System/Library/LaunchDaemons
    NSString *sysDir = @"/System/Library/LaunchDaemons";
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:sysDir error:nil];
    for (NSString *file in files) {
        if (![file hasSuffix:@".plist"]) continue;
        NSString *fullPath = [sysDir stringByAppendingPathComponent:file];
        BOOL quickMatch = [[file lowercaseString] containsString:nameLower];
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:fullPath];
        if (dict && (quickMatch || BPDaemonDictMatchesName(dict, nameLower))) {
            if (BPDaemonDictMatchesName(dict, nameLower)) {
                NSString *label = [dict[@"Label"] isKindOfClass:[NSString class]] ? dict[@"Label"] : [file stringByDeletingPathExtension];
                return @{
                    @"label": label,
                    @"plistPath": fullPath,
                    @"plistDict": dict
                };
            }
        }
    }

    // 2. On iOS 16+, system daemon plists are consolidated into /System/Library/xpc/launchd.plist
    NSDictionary *cacheRoot = [NSDictionary dictionaryWithContentsOfFile:@"/System/Library/xpc/launchd.plist"];
    NSDictionary *cachedDaemons = [cacheRoot[@"LaunchDaemons"] isKindOfClass:[NSDictionary class]] ? cacheRoot[@"LaunchDaemons"] : nil;
    for (id key in cachedDaemons) {
        if (![key isKindOfClass:[NSString class]]) continue;
        NSDictionary *dict = cachedDaemons[key];
        if (![dict isKindOfClass:[NSDictionary class]]) continue;
        if ([[(NSString *)key lowercaseString] containsString:nameLower] || BPDaemonDictMatchesName(dict, nameLower)) {
            if (BPDaemonDictMatchesName(dict, nameLower)) {
                NSString *label = [dict[@"Label"] isKindOfClass:[NSString class]] ? dict[@"Label"] : @"com.apple.nanotimekitcompaniond";
                return @{
                    @"label": label,
                    @"plistPath": @"",
                    @"plistDict": dict
                };
            }
        }
    }

    return @{
        @"label": @"com.apple.nanotimekitcompaniond",
        @"plistPath": @""
    };
}

+ (NSDictionary<NSString *, id> *)systemDaemonStatus:(NSString *)name {
    if (!BPIsAllowedPauseableSystemDaemon(name)) {
        return @{
            @"ok": @NO,
            @"error": @"Dieser Systemdienst ist aus Sicherheitsgründen nicht für den Pause-Test freigegeben."
        };
    }

    NSDictionary *spec = BPResolveSystemDaemonSpec(name);
    NSString *label = spec[@"label"] ?: @"com.apple.nanotimekitcompaniond";
    NSString *plistPath = spec[@"plistPath"] ?: @"";
    NSString *launchctl = BPFindLaunchctlPath();
    pid_t pid = BPFindRunningPIDForExecutable(@"nanotimekitcompaniond");

    BOOL loaded = NO;
    if (launchctl != nil) {
        int rc = -1;
        BPRunCommandCapture(launchctl, @[@"print", [NSString stringWithFormat:@"system/%@", label]], &rc);
        loaded = (rc == 0);
    }

    BOOL paused = (launchctl != nil) ? (!loaded && pid <= 0) : NO;
    return @{
        @"ok": @YES,
        @"name": @"nanotimekitcompaniond",
        @"label": label,
        @"plistPath": plistPath,
        @"launchctlAvailable": (launchctl != nil) ? @YES : @NO,
        @"loaded": loaded ? @YES : @NO,
        @"running": (pid > 0) ? @YES : @NO,
        @"paused": paused ? @YES : @NO,
        @"pid": @((int)pid)
    };
}

+ (NSDictionary<NSString *, id> *)setSystemDaemon:(NSString *)name paused:(BOOL)paused {
    if (geteuid() != 0) {
        return @{
            @"ok": @NO,
            @"error": @"Root-Rechte (UID 0) erforderlich."
        };
    }

    if (!BPIsAllowedPauseableSystemDaemon(name)) {
        return @{
            @"ok": @NO,
            @"error": @"Dieser Systemdienst ist aus Sicherheitsgründen nicht für den Pause-Test freigegeben."
        };
    }

    NSString *launchctl = BPFindLaunchctlPath();
    if (launchctl == nil) {
        return @{
            @"ok": @NO,
            @"launchctlAvailable": @NO,
            @"error": @"launchctl wurde im Jailbreak-Pfad nicht gefunden."
        };
    }

    NSDictionary *spec = BPResolveSystemDaemonSpec(name);
    NSString *label = spec[@"label"] ?: @"com.apple.nanotimekitcompaniond";
    NSString *plistPath = spec[@"plistPath"] ?: @"";
    NSDictionary *plistDict = [spec[@"plistDict"] isKindOfClass:[NSDictionary class]] ? spec[@"plistDict"] : nil;
    NSString *domainTarget = [NSString stringWithFormat:@"system/%@", label];

    if (paused) {
        int rc = -1;
        NSString *outStr = BPRunCommandCapture(launchctl, @[@"bootout", domainTarget], &rc);
        usleep(150000);

        int printRc = -1;
        BPRunCommandCapture(launchctl, @[@"print", domainTarget], &printRc);
        BOOL stillLoaded = (printRc == 0);

        if (!stillLoaded) {
            pid_t pid = BPFindRunningPIDForExecutable(@"nanotimekitcompaniond");
            if (pid > 1) {
                kill(pid, SIGKILL);
                usleep(100000);
                pid = BPFindRunningPIDForExecutable(@"nanotimekitcompaniond");
            }
            return @{
                @"ok": @YES,
                @"name": @"nanotimekitcompaniond",
                @"label": label,
                @"plistPath": plistPath,
                @"launchctlAvailable": @YES,
                @"loaded": @NO,
                @"running": (pid > 0) ? @YES : @NO,
                @"paused": @YES,
                @"pid": @((int)pid)
            };
        }

        return @{
            @"ok": @NO,
            @"name": @"nanotimekitcompaniond",
            @"label": label,
            @"launchctlAvailable": @YES,
            @"loaded": @YES,
            @"paused": @NO,
            @"error": [NSString stringWithFormat:@"launchctl bootout fehlgeschlagen (exit=%d)%@",
                       rc, outStr.length > 0 ? [NSString stringWithFormat:@": %@", outStr] : @""]
        };
    } else {
        int printRc = -1;
        BPRunCommandCapture(launchctl, @[@"print", domainTarget], &printRc);
        BOOL alreadyLoaded = (printRc == 0);

        NSString *bootstrapErr = @"";
        if (!alreadyLoaded) {
            NSFileManager *fm = [NSFileManager defaultManager];
            NSString *targetPlist = nil;
            if (plistPath.length > 0 && [fm fileExistsAtPath:plistPath]) {
                targetPlist = plistPath;
            } else if (plistDict != nil) {
                NSString *tmpDir = BPRootPath(@"/tmp");
                [fm createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil];
                NSString *tmpPlist = [tmpDir stringByAppendingPathComponent:[NSString stringWithFormat:@"bp_restore_%@.plist", label]];
                NSData *xml = [NSPropertyListSerialization dataWithPropertyList:plistDict
                                                                         format:NSPropertyListBinaryFormat_v1_0
                                                                        options:0
                                                                          error:nil];
                if (xml && [xml writeToFile:tmpPlist options:NSDataWritingAtomic error:nil]) {
                    chmod(tmpPlist.fileSystemRepresentation, 0644);
                    chown(tmpPlist.fileSystemRepresentation, 0, 0);
                    targetPlist = tmpPlist;
                }
            }

            if (targetPlist != nil) {
                int bootRc = -1;
                bootstrapErr = BPRunCommandCapture(launchctl, @[@"bootstrap", @"system", targetPlist], &bootRc);
                usleep(150000);
            }
        }

        BPRunCommandCapture(launchctl, @[@"print", domainTarget], &printRc);
        BOOL loadedNow = (printRc == 0);
        if (loadedNow) {
            int kickRc = -1;
            BPRunCommandCapture(launchctl, @[@"kickstart", domainTarget], &kickRc);
            usleep(120000);
            pid_t pid = BPFindRunningPIDForExecutable(@"nanotimekitcompaniond");
            return @{
                @"ok": @YES,
                @"name": @"nanotimekitcompaniond",
                @"label": label,
                @"plistPath": plistPath,
                @"launchctlAvailable": @YES,
                @"loaded": @YES,
                @"running": (pid > 0) ? @YES : @NO,
                @"paused": @NO,
                @"pid": @((int)pid)
            };
        }

        NSString *errText = @"Sofort-Neustart aus dem iOS-launchd-Cache wurde von launchd abgewiesen. Ein normaler iPhone-Neustart (Reboot) startet den Dienst automatisch wieder vollständig.";
        if (bootstrapErr.length > 0) {
            errText = [NSString stringWithFormat:@"%@ (%@)", errText, bootstrapErr];
        }
        return @{
            @"ok": @NO,
            @"name": @"nanotimekitcompaniond",
            @"label": label,
            @"launchctlAvailable": @YES,
            @"loaded": @NO,
            @"paused": @YES,
            @"error": errText
        };
    }
}

@end
