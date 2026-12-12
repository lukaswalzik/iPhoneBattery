#import "BPRootRunner.h"
#import "BPTelemetryTypes.h"
#import <spawn.h>
#import <unistd.h>
#import <sys/wait.h>
#import <errno.h>
#import <notify.h>

extern char **environ;

@implementation BPRootRunner

+ (NSString *)preferencesFilePath {
    return BPPreferencesPath();
}

+ (NSString *)helperBinaryPath {
    return BPHelperBinaryPath();
}

+ (BOOL)isTweakInstalled {
    NSString *path = [BPTweaksDirectoryPath() stringByAppendingPathComponent:@"BatteryPulseTweak.dylib"];
    return [[NSFileManager defaultManager] fileExistsAtPath:path];
}

+ (void)postPreferencesChangedNotification {
    notify_post(BP_NOTIFY_PREFS_CHANGED);
}

+ (void)postPowerProfileChangedNotification {
    notify_post(BP_NOTIFY_POWER_PROFILE);
}

+ (nullable NSData *)runHelperWithArguments:(NSArray<NSString *> *)arguments
                                      error:(NSError * _Nullable * _Nullable)error {
    NSString *helperPath = [self helperBinaryPath];
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:helperPath]) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.lukaswalzik.batterypulse"
                                         code:404
                                     userInfo:@{
                                         NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Root-Helper nicht gefunden: %@", helperPath]
                                     }];
        }
        return nil;
    }

    int outPipe[2] = { -1, -1 };
    if (pipe(outPipe) != 0) {
        if (error) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        }
        return nil;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, outPipe[0]);
    posix_spawn_file_actions_adddup2(&actions, outPipe[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&actions, outPipe[1]);

    NSUInteger totalArgs = 1 + arguments.count;
    const char **argv = (const char **)calloc(totalArgs + 1, sizeof(const char *));
    if (!argv) {
        posix_spawn_file_actions_destroy(&actions);
        close(outPipe[0]);
        close(outPipe[1]);
        if (error) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOMEM userInfo:nil];
        }
        return nil;
    }

    argv[0] = helperPath.fileSystemRepresentation;
    for (NSUInteger i = 0; i < arguments.count; i++) {
        argv[i + 1] = arguments[i].UTF8String;
    }
    argv[totalArgs] = NULL;

    pid_t childPid = 0;
    int spawnRes = posix_spawn(&childPid,
                               helperPath.fileSystemRepresentation,
                               &actions,
                               NULL,
                               (char * const *)argv,
                               environ);

    free(argv);
    posix_spawn_file_actions_destroy(&actions);
    close(outPipe[1]);

    if (spawnRes != 0) {
        close(outPipe[0]);
        if (error) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain
                                         code:spawnRes
                                     userInfo:@{
                                         NSLocalizedDescriptionKey: [NSString stringWithFormat:@"posix_spawn fehlgeschlagen (%d)", spawnRes]
                                     }];
        }
        return nil;
    }

    NSMutableData *output = [NSMutableData dataWithCapacity:65536];
    uint8_t buffer[8192];
    ssize_t bytesRead = 0;
    while ((bytesRead = read(outPipe[0], buffer, sizeof(buffer))) > 0) {
        [output appendBytes:buffer length:(NSUInteger)bytesRead];
    }
    close(outPipe[0]);

    int status = 0;
    while (waitpid(childPid, &status, 0) < 0 && errno == EINTR) {}

    if (output.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.lukaswalzik.batterypulse"
                                         code:500
                                     userInfo:@{
                                         NSLocalizedDescriptionKey: [NSString stringWithFormat:@"battmon lieferte keine Daten (exit=%d)", status]
                                     }];
        }
        return nil;
    }

    return output;
}

+ (nullable NSData *)fetchTelemetryJSONWithSampleMs:(NSUInteger)sampleMs
                                              limit:(NSUInteger)limit
                                    includePowerlog:(BOOL)includePowerlog
                                              error:(NSError * _Nullable * _Nullable)error {
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithArray:@[
        @"--json",
        @"--sample-ms", [NSString stringWithFormat:@"%lu", (unsigned long)sampleMs],
        @"--limit", [NSString stringWithFormat:@"%lu", (unsigned long)limit]
    ]];
    if (!includePowerlog) {
        [args addObject:@"--skip-powerlog"];
    }
    return [self runHelperWithArguments:args error:error];
}

+ (nullable NSData *)toggleTweakFileName:(NSString *)fileName
                                  enable:(BOOL)enable
                                   error:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[
        @"--toggle-tweak", fileName,
        enable ? @"--enable" : @"--disable"
    ] error:error];
}

+ (nullable NSData *)restoreManagedTweaksWithError:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[@"--restore-tweaks"] error:error];
}

+ (nullable NSData *)fetchManagedTweakChangesWithError:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[@"--tweak-changes"] error:error];
}

+ (nullable NSData *)triggerRespringWithError:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[@"--respring"] error:error];
}

+ (nullable NSData *)terminateProcessWithPID:(int32_t)pid
                                       error:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[
        @"--kill-pid", [NSString stringWithFormat:@"%d", pid]
    ] error:error];
}

+ (nullable NSData *)clearStandbyLogWithError:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[@"--clear-standby"] error:error];
}

+ (nullable NSData *)fetchSystemServiceStatus:(NSString *)serviceName
                                        error:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[@"--service-status", serviceName] error:error];
}

+ (nullable NSData *)setSystemService:(NSString *)serviceName
                               paused:(BOOL)paused
                                error:(NSError * _Nullable * _Nullable)error {
    return [self runHelperWithArguments:@[
        paused ? @"--pause-service" : @"--resume-service",
        serviceName
    ] error:error];
}

@end
