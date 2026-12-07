#import "BPTweakManager.h"
#import "BPTelemetryTypes.h"
#import "BPLibProcCompat.h"
#import <spawn.h>
#import <unistd.h>
#import <signal.h>
#import <errno.h>
#import <sys/stat.h>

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

@end
