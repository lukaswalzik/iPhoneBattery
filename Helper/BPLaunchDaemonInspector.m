#import "BPLaunchDaemonInspector.h"
#import "BPTelemetryTypes.h"

@implementation BPLaunchDaemonInspector

+ (NSArray<NSDictionary<NSString *, id> *> *)inspectLaunchDaemonsWithProcesses:(NSArray<NSDictionary<NSString *, id> *> *)processes {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = BPLaunchDaemonsDirectoryPath();
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:nil];
    if (!files || files.count == 0) {
        return @[];
    }

    // Index running processes by executable basename (lowercased) and by full path
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *procByName = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSDictionary<NSString *, id> *> *procByPath = [NSMutableDictionary dictionary];
    for (NSDictionary *p in processes) {
        NSString *name = [p[@"name"] isKindOfClass:[NSString class]] ? p[@"name"] : @"";
        NSString *path = [p[@"path"] isKindOfClass:[NSString class]] ? p[@"path"] : @"";
        if (name.length > 0) {
            NSString *key = [name lowercaseString];
            NSDictionary *existing = procByName[key];
            if (!existing || [p[@"cpuPercent"] doubleValue] > [existing[@"cpuPercent"] doubleValue]) {
                procByName[key] = p;
            }
        }
        if (path.length > 0) {
            procByPath[path] = p;
        }
    }

    NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];

    for (NSString *file in files) {
        BOOL enabled = NO;
        if ([file hasSuffix:@".plist"]) {
            enabled = YES;
        } else if ([file hasSuffix:@".disabled"]) {
            enabled = NO;
        } else {
            continue;
        }

        NSString *fullPath = [dir stringByAppendingPathComponent:file];
        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:fullPath];
        if (![plist isKindOfClass:[NSDictionary class]]) {
            continue;
        }

        NSString *label = [plist[@"Label"] isKindOfClass:[NSString class]] ? plist[@"Label"] : [file stringByDeletingPathExtension];
        NSString *program = @"";
        if ([plist[@"Program"] isKindOfClass:[NSString class]]) {
            program = plist[@"Program"];
        } else if ([plist[@"ProgramArguments"] isKindOfClass:[NSArray class]]) {
            NSArray *args = plist[@"ProgramArguments"];
            if (args.count > 0 && [args[0] isKindOfClass:[NSString class]]) {
                program = args[0];
            }
        }

        NSString *execName = program.length > 0 ? [program lastPathComponent] : [label lastPathComponent];
        BOOL runAtLoad = [plist[@"RunAtLoad"] boolValue];
        BOOL keepAlive = NO;
        id ka = plist[@"KeepAlive"];
        if ([ka isKindOfClass:[NSNumber class]]) {
            keepAlive = [ka boolValue];
        } else if ([ka isKindOfClass:[NSDictionary class]]) {
            keepAlive = YES;
        }

        // Match against running process
        NSDictionary *matchedProc = nil;
        if (program.length > 0) {
            matchedProc = procByPath[program];
            if (!matchedProc && ![program hasPrefix:@"/var/jb"]) {
                matchedProc = procByPath[BPRootPath(program)];
            }
        }
        if (!matchedProc && execName.length > 0) {
            matchedProc = procByName[[execName lowercaseString]];
        }

        BOOL running = (matchedProc != nil);
        [results addObject:@{
            @"label": label ?: file,
            @"fileName": file,
            @"program": program ?: @"",
            @"execName": execName ?: @"",
            @"enabled": enabled ? @YES : @NO,
            @"runAtLoad": runAtLoad ? @YES : @NO,
            @"keepAlive": keepAlive ? @YES : @NO,
            @"running": running ? @YES : @NO,
            @"pid": running ? (matchedProc[@"pid"] ?: @(0)) : @(0),
            @"cpuPercent": running ? (matchedProc[@"cpuPercent"] ?: @(0.0)) : @(0.0),
            @"systemCpuPercent": running ? (matchedProc[@"systemCpuPercent"] ?: @(0.0)) : @(0.0),
            @"totalCpuSec": running ? (matchedProc[@"totalCpuSec"] ?: @(0.0)) : @(0.0),
            @"uptimeSec": running ? (matchedProc[@"uptimeSec"] ?: @(0.0)) : @(0.0),
            @"physFootprintMB": running ? (matchedProc[@"physFootprintMB"] ?: @(0.0)) : @(0.0)
        }];
    }

    // Sort: running first, then highest live CPU, then highest totalCpuSec, then label
    [results sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL ra = [a[@"running"] boolValue];
        BOOL rb = [b[@"running"] boolValue];
        if (ra != rb) return ra ? NSOrderedAscending : NSOrderedDescending;

        double ca = [a[@"cpuPercent"] doubleValue];
        double cb = [b[@"cpuPercent"] doubleValue];
        if (fabs(ca - cb) > 0.1) return (cb > ca) ? NSOrderedDescending : NSOrderedAscending;

        double ta = [a[@"totalCpuSec"] doubleValue];
        double tb = [b[@"totalCpuSec"] doubleValue];
        if (fabs(ta - tb) > 1.0) return (tb > ta) ? NSOrderedDescending : NSOrderedAscending;

        return [a[@"label"] caseInsensitiveCompare:b[@"label"]];
    }];

    return results;
}

@end
