#import "BPCrashAnalyzer.h"

static NSString *BPExtractProcessNameFromLogFile(NSString *fileName) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"^(.+?)-\\d{4}-\\d{2}-\\d{2}"
                                                                           options:0
                                                                             error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:fileName options:0 range:NSMakeRange(0, fileName.length)];
    if (match && match.numberOfRanges > 1) {
        return [fileName substringWithRange:[match rangeAtIndex:1]];
    }
    return [fileName stringByDeletingPathExtension];
}

static BOOL BPIsJailbreakDylibPath(NSString *path) {
    if (path.length == 0) return NO;
    return [path containsString:@"/var/jb/"]
        || [path containsString:@"/.jbroot/"]
        || [path containsString:@"DynamicLibraries/"]
        || [path containsString:@"TweakInject/"]
        || [path containsString:@"ellekit"]
        || [path containsString:@"MobileSubstrate"];
}

static NSString *BPCleanImageName(NSString *nameOrPath) {
    NSString *base = [[nameOrPath lastPathComponent] stringByDeletingPathExtension];
    NSString *trimmed = [base stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : base;
}

/// Parses an iOS 15/16 JSON-formatted `.ips` file (header JSON line + payload JSON object)
/// or legacy text crash log to extract exception reason, suspect tweaks on the crashed stack, and top frames.
static NSDictionary<NSString *, id> *BPParseCrashFileDetails(NSString *fullPath) {
    NSMutableDictionary<NSString *, id> *details = [NSMutableDictionary dictionary];
    details[@"exceptionType"] = @"";
    details[@"terminationReason"] = @"";
    details[@"suspectTweaks"] = @[];
    details[@"topFrames"] = @[];

    if (fullPath.length == 0) return details;

    // Limit read size to 1.5 MB so giant logs never slow down telemetry
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:fullPath];
    if (!fh) return details;
    NSData *rawData = [fh readDataOfLength:(1536 * 1024)];
    [fh closeFile];
    if (rawData.length == 0) return details;

    NSString *content = [[NSString alloc] initWithData:rawData encoding:NSUTF8StringEncoding];
    if (!content) {
        content = [[NSString alloc] initWithData:rawData encoding:NSISOLatin1StringEncoding];
    }
    if (content.length == 0) return details;

    // iOS 15/16 `.ips` format: line 1 is JSON metadata, rest is JSON crash payload
    NSRange firstNewline = [content rangeOfString:@"\n"];
    if (firstNewline.location != NSNotFound && [content hasPrefix:@"{"]) {
        NSString *bodyStr = [content substringFromIndex:(firstNewline.location + 1)];
        NSData *bodyData = [bodyStr dataUsingEncoding:NSUTF8StringEncoding];
        id parsed = bodyData ? [NSJSONSerialization JSONObjectWithData:bodyData options:0 error:nil] : nil;

        if ([parsed isKindOfClass:[NSDictionary class]]) {
            NSDictionary *ips = (NSDictionary *)parsed;

            // Exception info
            NSDictionary *exc = [ips[@"exception"] isKindOfClass:[NSDictionary class]] ? ips[@"exception"] : nil;
            if (exc) {
                NSString *type = [exc[@"type"] isKindOfClass:[NSString class]] ? exc[@"type"] : @"";
                NSString *signal = [exc[@"signal"] isKindOfClass:[NSString class]] ? exc[@"signal"] : @"";
                NSString *subtype = [exc[@"subtype"] isKindOfClass:[NSString class]] ? exc[@"subtype"] : @"";
                NSMutableArray *parts = [NSMutableArray array];
                if (type.length > 0) [parts addObject:type];
                if (signal.length > 0) [parts addObject:[NSString stringWithFormat:@"(%@)", signal]];
                if (subtype.length > 0) [parts addObject:subtype];
                details[@"exceptionType"] = [parts componentsJoinedByString:@" "];
            }

            // Termination reason
            NSDictionary *term = [ips[@"termination"] isKindOfClass:[NSDictionary class]] ? ips[@"termination"] : nil;
            if (term) {
                NSString *ns = [term[@"namespace"] isKindOfClass:[NSString class]] ? term[@"namespace"] : @"";
                NSString *ind = [term[@"indicator"] isKindOfClass:[NSString class]] ? term[@"indicator"] : @"";
                NSArray *reasons = [term[@"reasons"] isKindOfClass:[NSArray class]] ? term[@"reasons"] : nil;
                NSMutableArray *parts = [NSMutableArray array];
                if (ns.length > 0) [parts addObject:ns];
                if (ind.length > 0) [parts addObject:ind];
                if (reasons.count > 0 && [reasons.firstObject isKindOfClass:[NSString class]]) {
                    [parts addObject:reasons.firstObject];
                }
                details[@"terminationReason"] = [parts componentsJoinedByString:@" · "];
            } else if ([ips[@"asi"] isKindOfClass:[NSDictionary class]]) {
                // Application Specific Information fallback
                NSDictionary *asi = ips[@"asi"];
                for (NSString *k in asi) {
                    id v = asi[k];
                    if ([v isKindOfClass:[NSArray class]] && [(NSArray *)v count] > 0) {
                        details[@"terminationReason"] = [NSString stringWithFormat:@"%@: %@", k, [(NSArray *)v firstObject]];
                        break;
                    }
                }
            }

            // Extract usedImages and faulting thread frames
            NSArray *usedImages = [ips[@"usedImages"] isKindOfClass:[NSArray class]] ? ips[@"usedImages"] : @[];
            NSArray *threads = [ips[@"threads"] isKindOfClass:[NSArray class]] ? ips[@"threads"] : @[];
            NSInteger faultingIdx = [ips[@"faultingThread"] isKindOfClass:[NSNumber class]] ? [ips[@"faultingThread"] integerValue] : -1;

            NSMutableOrderedSet<NSString *> *suspectTweaks = [NSMutableOrderedSet orderedSet];
            NSMutableArray<NSString *> *topFrames = [NSMutableArray array];

            if (faultingIdx >= 0 && (NSUInteger)faultingIdx < threads.count) {
                NSDictionary *faultThread = [threads[(NSUInteger)faultingIdx] isKindOfClass:[NSDictionary class]] ? threads[(NSUInteger)faultingIdx] : nil;
                NSArray *frames = [faultThread[@"frames"] isKindOfClass:[NSArray class]] ? faultThread[@"frames"] : @[];

                for (NSUInteger i = 0; i < frames.count; i++) {
                    NSDictionary *f = [frames[i] isKindOfClass:[NSDictionary class]] ? frames[i] : nil;
                    if (!f) continue;

                    NSInteger imgIdx = [f[@"imageIndex"] isKindOfClass:[NSNumber class]] ? [f[@"imageIndex"] integerValue] : -1;
                    NSString *imgName = @"???";
                    NSString *imgPath = @"";

                    if (imgIdx >= 0 && (NSUInteger)imgIdx < usedImages.count) {
                        NSDictionary *img = [usedImages[(NSUInteger)imgIdx] isKindOfClass:[NSDictionary class]] ? usedImages[(NSUInteger)imgIdx] : nil;
                        if ([img[@"name"] isKindOfClass:[NSString class]]) imgName = img[@"name"];
                        if ([img[@"path"] isKindOfClass:[NSString class]]) imgPath = img[@"path"];
                    }

                    if (BPIsJailbreakDylibPath(imgPath)) {
                        [suspectTweaks addObject:BPCleanImageName(imgName.length > 0 ? imgName : imgPath)];
                    }

                    if (topFrames.count < 8) {
                        NSString *sym = [f[@"symbol"] isKindOfClass:[NSString class]] ? f[@"symbol"] : nil;
                        long long offset = [f[@"imageOffset"] isKindOfClass:[NSNumber class]] ? [f[@"imageOffset"] longLongValue] : 0;
                        NSString *frameLine = sym.length > 0
                            ? [NSString stringWithFormat:@"#%lu %@ — %@", (unsigned long)i, imgName, sym]
                            : [NSString stringWithFormat:@"#%lu %@ + 0x%llx", (unsigned long)i, imgName, offset];
                        [topFrames addObject:frameLine];
                    }
                }
            }

            // If faulting stack didn't directly mention a jb dylib, still list loaded jailbreak tweaks in that crashed process
            if (suspectTweaks.count == 0) {
                for (id item in usedImages) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    NSString *path = [item[@"path"] isKindOfClass:[NSString class]] ? item[@"path"] : @"";
                    if ([path containsString:@"DynamicLibraries/"] || [path containsString:@"TweakInject/"]) {
                        NSString *name = [item[@"name"] isKindOfClass:[NSString class]] ? item[@"name"] : path;
                        [suspectTweaks addObject:[NSString stringWithFormat:@"%@ (geladen)", BPCleanImageName(name)]];
                        if (suspectTweaks.count >= 6) break;
                    }
                }
            }

            details[@"suspectTweaks"] = [suspectTweaks array];
            details[@"topFrames"] = topFrames;
            return details;
        }
    }

    // Legacy / panic text fallback
    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableOrderedSet<NSString *> *suspectTweaks = [NSMutableOrderedSet orderedSet];
    NSMutableArray<NSString *> *topFrames = [NSMutableArray array];

    for (NSString *line in lines) {
        if ([line hasPrefix:@"Exception Type:"] && [details[@"exceptionType"] length] == 0) {
            details[@"exceptionType"] = [[line substringFromIndex:15] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        } else if ([line hasPrefix:@"Termination Reason:"] && [details[@"terminationReason"] length] == 0) {
            details[@"terminationReason"] = [[line substringFromIndex:19] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        } else if ([line containsString:@"panicString"] && [details[@"exceptionType"] length] == 0) {
            details[@"exceptionType"] = @"Kernel Panic / ResetCounter";
            NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            details[@"terminationReason"] = (trimmed.length > 140) ? [trimmed substringToIndex:140] : trimmed;
        }

        if (BPIsJailbreakDylibPath(line)) {
            NSRegularExpression *rx = [NSRegularExpression regularExpressionWithPattern:@"([^/\\s]+\\.dylib)" options:0 error:nil];
            NSTextCheckingResult *m = [rx firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
            if (m && m.numberOfRanges > 1) {
                [suspectTweaks addObject:BPCleanImageName([line substringWithRange:[m rangeAtIndex:1]])];
            }
        }
        if (topFrames.count < 8 && ([line hasPrefix:@"0   "] || [line hasPrefix:@"1   "] || [line hasPrefix:@"2   "] || [line hasPrefix:@"3   "])) {
            [topFrames addObject:[line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
        }
    }

    details[@"suspectTweaks"] = [suspectTweaks array];
    details[@"topFrames"] = topFrames;
    return details;
}

@implementation BPCrashAnalyzer

+ (NSDictionary<NSString *, id> *)analyzeRecentCrashes {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *dirs = @[
        @"/var/mobile/Library/Logs/CrashReporter",
        @"/var/log/CrashReporter"
    ];

    NSDate *now = [NSDate date];
    NSTimeInterval window24h = 24.0 * 3600.0;
    NSTimeInterval window1h  = 3600.0;

    NSMutableDictionary<NSString *, NSMutableDictionary *> *grouped = [NSMutableDictionary dictionary];
    NSUInteger totalCrashes24h = 0;
    NSUInteger jetsamEvents24h = 0;

    for (NSString *dir in dirs) {
        NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:dir error:nil];
        if (!entries) continue;

        for (NSString *file in entries) {
            if (![file hasSuffix:@".ips"] && ![file hasSuffix:@".crash"] && ![file hasSuffix:@".ips.synced"]) {
                continue;
            }
            if ([file hasPrefix:@"Analytics-"] ||
                [file hasPrefix:@"log-aggregated"] ||
                [file hasPrefix:@"General-"] ||
                [file hasPrefix:@"CoreTime-"] ||
                [file hasPrefix:@"DifferentialPrivacy-"] ||
                [file hasPrefix:@"ResetCounter-"] ||
                [file hasPrefix:@"LowBatteryLog-"] ||
                [file hasPrefix:@"SiriSearchFeedback-"]) {
                continue;
            }

            NSString *fullPath = [dir stringByAppendingPathComponent:file];
            NSDictionary *attrs = [fm attributesOfItemAtPath:fullPath error:nil];
            NSDate *modDate = attrs[NSFileModificationDate];
            if (!modDate) continue;

            NSTimeInterval age = [now timeIntervalSinceDate:modDate];
            if (age < 0 || age > window24h) continue;

            NSString *procName = BPExtractProcessNameFromLogFile(file);
            BOOL isJetsam = [procName hasPrefix:@"JetsamEvent"];
            if (isJetsam) {
                jetsamEvents24h++;
            } else {
                totalCrashes24h++;
            }

            NSMutableDictionary *entry = grouped[procName];
            if (!entry) {
                entry = [NSMutableDictionary dictionaryWithDictionary:@{
                    @"processName": procName,
                    @"count24h": @(0),
                    @"count1h": @(0),
                    @"isJetsam": isJetsam ? @YES : @NO,
                    @"latestTimestamp": @(0.0),
                    @"latestFile": file,
                    @"latestPath": fullPath
                }];
                grouped[procName] = entry;
            }

            entry[@"count24h"] = @([entry[@"count24h"] unsignedIntegerValue] + 1);
            if (age <= window1h) {
                entry[@"count1h"] = @([entry[@"count1h"] unsignedIntegerValue] + 1);
            }
            double ts = [modDate timeIntervalSince1970];
            if (ts > [entry[@"latestTimestamp"] doubleValue]) {
                entry[@"latestTimestamp"] = @(round(ts));
                entry[@"latestFile"] = file;
                entry[@"latestPath"] = fullPath;
            }
        }
    }

    NSMutableArray<NSMutableDictionary<NSString *, id> *> *items = [NSMutableArray array];
    NSUInteger crashLoopCount = 0;

    for (NSMutableDictionary *entry in grouped.allValues) {
        NSUInteger c24 = [entry[@"count24h"] unsignedIntegerValue];
        NSUInteger c1  = [entry[@"count1h"] unsignedIntegerValue];
        BOOL isJetsam = [entry[@"isJetsam"] boolValue];
        BOOL isCrashLoop = (!isJetsam && (c1 >= 2 || c24 >= 3));
        entry[@"isCrashLoop"] = isCrashLoop ? @YES : @NO;
        if (isCrashLoop) crashLoopCount++;
        [items addObject:entry];
    }

    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL la = [a[@"isCrashLoop"] boolValue];
        BOOL lb = [b[@"isCrashLoop"] boolValue];
        if (la != lb) return la ? NSOrderedAscending : NSOrderedDescending;

        NSUInteger ca = [a[@"count24h"] unsignedIntegerValue];
        NSUInteger cb = [b[@"count24h"] unsignedIntegerValue];
        if (ca != cb) return (cb > ca) ? NSOrderedDescending : NSOrderedAscending;

        double ta = [a[@"latestTimestamp"] doubleValue];
        double tb = [b[@"latestTimestamp"] doubleValue];
        return (tb > ta) ? NSOrderedDescending : NSOrderedAscending;
    }];

    // Deep-parse top 12 crash entries to extract exception reason, suspect tweaks, and top frames
    NSUInteger parseLimit = MIN(items.count, (NSUInteger)12);
    for (NSUInteger i = 0; i < parseLimit; i++) {
        NSMutableDictionary *entry = items[i];
        NSString *latestPath = entry[@"latestPath"];
        NSDictionary *details = BPParseCrashFileDetails(latestPath);
        entry[@"exceptionType"] = details[@"exceptionType"] ?: @"";
        entry[@"terminationReason"] = details[@"terminationReason"] ?: @"";
        entry[@"suspectTweaks"] = details[@"suspectTweaks"] ?: @[];
        entry[@"topFrames"] = details[@"topFrames"] ?: @[];
        [entry removeObjectForKey:@"latestPath"];
    }
    for (NSUInteger i = parseLimit; i < items.count; i++) {
        [items[i] removeObjectForKey:@"latestPath"];
    }

    return @{
        @"totalCrashes24h": @(totalCrashes24h),
        @"jetsamEvents24h": @(jetsamEvents24h),
        @"crashLoopProcesses": @(crashLoopCount),
        @"entries": items
    };
}

@end
