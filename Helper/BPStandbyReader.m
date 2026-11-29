#import "BPStandbyReader.h"
#import "BPTelemetryTypes.h"

@implementation BPStandbyReader

+ (NSDictionary<NSString *, id> *)readStandbySummary {
    NSString *path = BPStandbyLogPath();
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) {
        return @{
            @"sessionCount": @(0),
            @"totalStandbyMinutes": @(0.0),
            @"avgStandbyMA": @(0.0),
            @"avgPercentPerHour": @(0.0),
            @"sessions": @[]
        };
    }

    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSArray class]]) {
        return @{
            @"sessionCount": @(0),
            @"totalStandbyMinutes": @(0.0),
            @"avgStandbyMA": @(0.0),
            @"avgPercentPerHour": @(0.0),
            @"sessions": @[]
        };
    }

    NSArray *rawSessions = (NSArray *)parsed;
    NSMutableArray<NSDictionary<NSString *, id> *> *cleanSessions = [NSMutableArray array];

    double totalDurationSec = 0.0;
    double totalDeltaMAh = 0.0;
    double lpmDurationSec = 0.0, lpmDeltaMAh = 0.0;
    double normalDurationSec = 0.0, normalDeltaMAh = 0.0;

    for (id obj in rawSessions) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *s = (NSDictionary *)obj;
        double dur = [s[@"durationSec"] doubleValue];
        double dmah = [s[@"deltaMAh"] doubleValue];
        if (!isfinite(dur) || dur < 60.0 || !isfinite(dmah)) continue;

        BOOL usedLpm = [s[@"standbyLpmUsed"] boolValue];
        totalDurationSec += dur;
        totalDeltaMAh += dmah;

        if (usedLpm) {
            lpmDurationSec += dur;
            lpmDeltaMAh += dmah;
        } else {
            normalDurationSec += dur;
            normalDeltaMAh += dmah;
        }

        [cleanSessions addObject:@{
            @"startTimestamp": @([s[@"startTimestamp"] doubleValue]),
            @"endTimestamp": @([s[@"endTimestamp"] doubleValue]),
            @"durationSec": @(round(dur)),
            @"startPercent": @([s[@"startPercent"] integerValue]),
            @"endPercent": @([s[@"endPercent"] integerValue]),
            @"deltaPercent": @([s[@"deltaPercent"] integerValue]),
            @"deltaMAh": @(round(dmah)),
            @"avgStandbyMA": @([s[@"avgStandbyMA"] doubleValue]),
            @"percentPerHour": @([s[@"percentPerHour"] doubleValue]),
            @"startTempC": @([s[@"startTempC"] doubleValue]),
            @"endTempC": @([s[@"endTempC"] doubleValue]),
            @"standbyLpmUsed": usedLpm ? @YES : @NO
        }];
    }

    double avgMA = (totalDurationSec > 0.0) ? (totalDeltaMAh * 3600.0 / totalDurationSec) : 0.0;
    double avgPctPerHr = (totalDurationSec > 0.0) ? ((totalDeltaMAh / 3181.0) * 100.0 * (3600.0 / totalDurationSec)) : 0.0;

    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithDictionary:@{
        @"sessionCount": @(cleanSessions.count),
        @"totalStandbyMinutes": @(round((totalDurationSec / 60.0) * 10.0) / 10.0),
        @"avgStandbyMA": @(round(avgMA * 10.0) / 10.0),
        @"avgPercentPerHour": @(round(avgPctPerHr * 100.0) / 100.0),
        @"sessions": cleanSessions
    }];

    if (lpmDurationSec >= 60.0) {
        out[@"avgStandbyMALpm"] = @(round((lpmDeltaMAh * 3600.0 / lpmDurationSec) * 10.0) / 10.0);
    }
    if (normalDurationSec >= 60.0) {
        out[@"avgStandbyMANormal"] = @(round((normalDeltaMAh * 3600.0 / normalDurationSec) * 10.0) / 10.0);
    }

    return out;
}

@end
