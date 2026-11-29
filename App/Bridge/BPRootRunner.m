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

+ (nullable NSData *)fetchTelemetryJSONWithSampleMs:(NSUInteger)sampleMs
                                              limit:(NSUInteger)limit
                                    includePowerlog:(BOOL)includePowerlog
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

    NSString *sampleArg = [NSString stringWithFormat:@"%lu", (unsigned long)sampleMs];
    NSString *limitArg  = [NSString stringWithFormat:@"%lu", (unsigned long)limit];

    const char *argv[10];
    int argc = 0;
    argv[argc++] = helperPath.fileSystemRepresentation;
    argv[argc++] = "--json";
    argv[argc++] = "--sample-ms";
    argv[argc++] = sampleArg.UTF8String;
    argv[argc++] = "--limit";
    argv[argc++] = limitArg.UTF8String;
    if (!includePowerlog) {
        argv[argc++] = "--skip-powerlog";
    }
    argv[argc] = NULL;

    pid_t childPid = 0;
    int spawnRes = posix_spawn(&childPid,
                               helperPath.fileSystemRepresentation,
                               &actions,
                               NULL,
                               (char * const *)argv,
                               environ);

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

@end
