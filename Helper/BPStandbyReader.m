#import "BPStandbyReader.h"
#import "BPTelemetryTypes.h"

static NSNumber *BPStandbyNumber(NSDictionary *session, NSString *key) {
    id value = session[key];
    return [value isKindOfClass:[NSNumber class]] ? value : nil;
}

@implementation BPStandbyReader

+ (NSDictionary<NSString *, id> *)readStandbySummary {
    NSString *path = BPStandbyLogPath();
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) {
        return @{
            @"sessionCount": @(0),
            @"validSessionCount": @(0),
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
            @"validSessionCount": @(0),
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
    double totalCapacityFraction = 0.0;
    NSUInteger validSessionCount = 0;
    double lpmDurationSec = 0.0, lpmDeltaMAh = 0.0;
    double normalDurationSec = 0.0, normalDeltaMAh = 0.0;

    for (id obj in rawSessions) {
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *s = (NSDictionary *)obj;
        double dur = [BPStandbyNumber(s, @"durationSec") doubleValue];
        double dmah = [BPStandbyNumber(s, @"deltaMAh") doubleValue];
        if (!isfinite(dur) || dur < 60.0 || !isfinite(dmah)) continue;

        NSInteger startPercent = [BPStandbyNumber(s, @"startPercent") integerValue];
        NSInteger endPercent = [BPStandbyNumber(s, @"endPercent") integerValue];
        double designMAh = [BPStandbyNumber(s, @"designCapacityMAh") doubleValue];
        if (!isfinite(designMAh) || designMAh <= 0) designMAh = 3181.0;

        NSString *quality = @"valid";
        if (![s[@"startRawMAh"] isKindOfClass:[NSNumber class]] ||
            ![s[@"endRawMAh"] isKindOfClass:[NSNumber class]] ||
            ![s[@"deltaMAh"] isKindOfClass:[NSNumber class]] ||
            [BPStandbyNumber(s, @"startRawMAh") doubleValue] <= 0 || [BPStandbyNumber(s, @"endRawMAh") doubleValue] <= 0) {
            quality = @"missingCapacity";
        } else if (startPercent < 30 || startPercent > 85 || endPercent < 30 || endPercent > 85) {
            quality = @"outsideChargeRange";
        } else if (dmah < 0.0 || endPercent > startPercent) {
            quality = @"capacityIncrease";
        } else if (dur < 300.0) {
            quality = @"underFiveMinutes";
        } else if (dur < 1800.0) {
            quality = @"underThirtyMinutes";
        }

        BOOL usedLpm = [BPStandbyNumber(s, @"standbyLpmUsed") boolValue];
        NSString *lpmState = [s[@"lpmState"] isKindOfClass:[NSString class]] ? s[@"lpmState"] : @"unknown";
        if ([quality isEqualToString:@"valid"]) {
            validSessionCount++;
            totalDurationSec += dur;
            totalDeltaMAh += dmah;
            totalCapacityFraction += dmah / designMAh;
            if ([lpmState isEqualToString:@"auto"]) {
                lpmDurationSec += dur;
                lpmDeltaMAh += dmah;
            } else if ([lpmState isEqualToString:@"offAtEndpoints"]) {
                normalDurationSec += dur;
                normalDeltaMAh += dmah;
            }
        }

        [cleanSessions addObject:@{
            @"startTimestamp": @([BPStandbyNumber(s, @"startTimestamp") doubleValue]),
            @"endTimestamp": @([BPStandbyNumber(s, @"endTimestamp") doubleValue]),
            @"durationSec": @(round(dur)),
            @"startPercent": @([BPStandbyNumber(s, @"startPercent") integerValue]),
            @"endPercent": @([BPStandbyNumber(s, @"endPercent") integerValue]),
            @"deltaPercent": @([BPStandbyNumber(s, @"deltaPercent") integerValue]),
            @"deltaMAh": @(round(dmah)),
            @"avgStandbyMA": @([BPStandbyNumber(s, @"avgStandbyMA") doubleValue]),
            @"percentPerHour": @([BPStandbyNumber(s, @"percentPerHour") doubleValue]),
            @"startTempC": @([BPStandbyNumber(s, @"startTempC") doubleValue]),
            @"endTempC": @([BPStandbyNumber(s, @"endTempC") doubleValue]),
            @"standbyLpmUsed": usedLpm ? @YES : @NO,
            @"lpmState": lpmState,
            @"quality": quality
        }];
    }

    double avgMA = (totalDurationSec > 0.0) ? (totalDeltaMAh * 3600.0 / totalDurationSec) : 0.0;
    double avgPctPerHr = (totalDurationSec > 0.0) ? (totalCapacityFraction * 100.0 * (3600.0 / totalDurationSec)) : 0.0;

    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithDictionary:@{
        @"sessionCount": @(cleanSessions.count),
        @"validSessionCount": @(validSessionCount),
        @"totalStandbyMinutes": @(round((totalDurationSec / 60.0) * 10.0) / 10.0),
        @"avgStandbyMA": @(round(avgMA * 10.0) / 10.0),
        @"avgPercentPerHour": @(round(avgPctPerHr * 100.0) / 100.0),
        @"sessions": cleanSessions
    }];

    if (lpmDurationSec >= 1800.0) {
        out[@"avgStandbyMALpm"] = @(round((lpmDeltaMAh * 3600.0 / lpmDurationSec) * 10.0) / 10.0);
    }
    if (normalDurationSec >= 1800.0) {
        out[@"avgStandbyMANormal"] = @(round((normalDeltaMAh * 3600.0 / normalDurationSec) * 10.0) / 10.0);
    }

    return out;
}

@end
