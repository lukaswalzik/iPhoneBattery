#import "BPPowerlogReader.h"
#import <sqlite3.h>

static NSString *BPFindPowerlogPath(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *directCandidates = @[
        @"/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL",
        @"/var/containers/Shared/SystemGroup/systemgroup.com.apple.powerlog/Library/BatteryLife/CurrentPowerlog.PLSQL"
    ];
    for (NSString *path in directCandidates) {
        if ([fm isReadableFileAtPath:path]) {
            return path;
        }
    }

    // Scan SystemGroup GUID containers for Library/BatteryLife/CurrentPowerlog.PLSQL
    NSString *sysGroupRoot = @"/private/var/containers/Shared/SystemGroup";
    NSArray<NSString *> *dirs = [fm contentsOfDirectoryAtPath:sysGroupRoot error:nil];
    for (NSString *entry in dirs) {
        NSString *candidate = [[sysGroupRoot stringByAppendingPathComponent:entry]
                               stringByAppendingPathComponent:@"Library/BatteryLife/CurrentPowerlog.PLSQL"];
        if ([fm isReadableFileAtPath:candidate]) {
            return candidate;
        }
    }
    return nil;
}

static BOOL BPTableExists(sqlite3 *db, NSString *tableName) {
    const char *sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1;";
    sqlite3_stmt *stmt = NULL;
    BOOL found = NO;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK) {
        sqlite3_bind_text(stmt, 1, tableName.UTF8String, -1, SQLITE_TRANSIENT);
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            found = YES;
        }
        sqlite3_finalize(stmt);
    }
    return found;
}

static NSSet<NSString *> *BPColumnsForTable(sqlite3 *db, NSString *tableName) {
    NSMutableSet<NSString *> *cols = [NSMutableSet set];
    NSString *sql = [NSString stringWithFormat:@"PRAGMA table_info(\"%@\");", tableName];
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
        while (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *name = sqlite3_column_text(stmt, 1);
            if (name) {
                [cols addObject:[NSString stringWithUTF8String:(const char *)name]];
            }
        }
        sqlite3_finalize(stmt);
    }
    return cols;
}

static NSString *BPFriendlyRootNodeName(NSInteger rootNodeId, NSString *rawName) {
    if (rawName.length > 0 && ![rawName hasPrefix:@"__"]) {
        return rawName;
    }
    // Standard Apple Powerlog RootNodeID mapping (iOS 14-16)
    switch (rootNodeId) {
        case 1:  return @"CPU / AP";
        case 2:  return @"DRAM";
        case 3:  return @"SoC";
        case 4:  return @"GPU";
        case 5:  return @"Kamera / ISP";
        case 6:  return @"WLAN";
        case 7:  return @"Bluetooth";
        case 8:  return @"GPS / Ortung";
        case 9:  return @"Baseband / Mobilfunk";
        case 10: return @"Display / OLED";
        case 11: return @"Display Backlight";
        case 12: return @"Audio";
        case 13: return @"Zubehör / Lightning";
        case 14: return @"NFC / SecureElement";
        case 15: return @"UWB / UltraWideband";
        case 16: return @"Neural Engine / ANE";
        default:
            return rawName.length > 0 ? rawName : [NSString stringWithFormat:@"Subsystem #%ld", (long)rootNodeId];
    }
}

static NSString *BPFriendlySubsystemName(NSString *name, NSInteger nodeId) {
    if (name.length == 0) {
        return BPFriendlyRootNodeName(nodeId, @"");
    }
    NSString *lower = name.lowercaseString;
    if ([lower containsString:@"display"] || [lower containsString:@"oled"] || [lower containsString:@"backlight"]) {
        return @"Display / OLED";
    }
    if ([lower containsString:@"bb"] || [lower containsString:@"baseband"] || [lower containsString:@"cell"] || [lower containsString:@"lte"] || [lower containsString:@"5g"] || [lower containsString:@"nr"]) {
        return @"Mobilfunk / 5G";
    }
    if ([lower containsString:@"wifi"] || [lower containsString:@"wlan"]) {
        return @"WLAN";
    }
    if ([lower containsString:@"bt"] || [lower containsString:@"bluetooth"]) {
        return @"Bluetooth";
    }
    if ([lower containsString:@"gps"] || [lower containsString:@"location"]) {
        return @"GPS / Ortung";
    }
    if ([lower containsString:@"gpu"]) {
        return @"GPU";
    }
    if ([lower containsString:@"cpu"] || [lower containsString:@"ap"]) {
        return @"CPU / AP";
    }
    if ([lower containsString:@"dram"] || [lower containsString:@"mem"]) {
        return @"DRAM";
    }
    if ([lower containsString:@"soc"]) {
        return @"SoC";
    }
    if ([lower containsString:@"audio"] || [lower containsString:@"speaker"]) {
        return @"Audio";
    }
    if ([lower containsString:@"cam"] || [lower containsString:@"isp"] || [lower containsString:@"torch"]) {
        return @"Kamera";
    }
    if ([lower containsString:@"ane"] || [lower containsString:@"neural"]) {
        return @"Neural Engine";
    }
    return name;
}

static double BPMaxTimestampForTable(sqlite3 *db, NSString *tableName) {
    NSString *sql = [NSString stringWithFormat:@"SELECT MAX(timestamp) FROM \"%@\";", tableName];
    sqlite3_stmt *stmt = NULL;
    double maxTs = 0.0;
    if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            maxTs = sqlite3_column_double(stmt, 0);
        }
        sqlite3_finalize(stmt);
    }
    return maxTs;
}

@implementation BPPowerlogReader

+ (NSDictionary<NSString *, id> *)readPowerlogSummary {
    NSString *dbPath = BPFindPowerlogPath();
    if (!dbPath) {
        return @{
            @"available": @NO,
            @"error": @"CurrentPowerlog.PLSQL nicht gefunden"
        };
    }

    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(dbPath.UTF8String, &db, SQLITE_OPEN_READONLY, NULL);
    if (rc != SQLITE_OK || !db) {
        if (db) { sqlite3_close(db); db = NULL; }
        // Fallback: immutable URI open (never touches WAL lock)
        NSString *uri = [NSString stringWithFormat:@"file:%@?immutable=1", dbPath];
        rc = sqlite3_open_v2(uri.UTF8String, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, NULL);
    }

    if (rc != SQLITE_OK || !db) {
        NSString *errMsg = db ? [NSString stringWithUTF8String:sqlite3_errmsg(db)] : @"SQLite open failed";
        if (db) sqlite3_close(db);
        return @{
            @"available": @NO,
            @"path": dbPath,
            @"error": errMsg ?: @"Powerlog konnte nicht geöffnet werden"
        };
    }

    sqlite3_busy_timeout(db, 1200);
    sqlite3_exec(db, "PRAGMA query_only = ON;", NULL, NULL, NULL);

    // 1. Load node ID -> name dictionary from PLAccountingOperator_EventNone_Nodes
    NSMutableDictionary<NSNumber *, NSString *> *nodeNames = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *nodeIsRoot = [NSMutableDictionary dictionary];
    if (BPTableExists(db, @"PLAccountingOperator_EventNone_Nodes")) {
        NSSet *cols = BPColumnsForTable(db, @"PLAccountingOperator_EventNone_Nodes");
        BOOL hasIsRoot = [cols containsObject:@"IsPermanent"];
        NSString *sql = hasIsRoot
            ? @"SELECT ID, Name, IsPermanent FROM PLAccountingOperator_EventNone_Nodes;"
            : @"SELECT ID, Name FROM PLAccountingOperator_EventNone_Nodes;";
        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
            while (sqlite3_step(stmt) == SQLITE_ROW) {
                NSInteger nid = sqlite3_column_int64(stmt, 0);
                const unsigned char *cname = sqlite3_column_text(stmt, 1);
                if (cname) {
                    nodeNames[@(nid)] = [NSString stringWithUTF8String:(const char *)cname];
                }
                if (hasIsRoot) {
                    nodeIsRoot[@(nid)] = @(sqlite3_column_int(stmt, 2));
                }
            }
            sqlite3_finalize(stmt);
        }
    }

    // 2. Query 24h & 7d Energy from PLAccountingOperator_Aggregate_RootNodeEnergy
    NSMutableArray<NSDictionary<NSString *, id> *> *subsystems = [NSMutableArray array];
    NSMutableArray<NSDictionary<NSString *, id> *> *topNodes = [NSMutableArray array];
    NSMutableArray<NSDictionary<NSString *, id> *> *dailyTrend7d = [NSMutableArray array];
    NSMutableArray<NSDictionary<NSString *, id> *> *topNodes7d = [NSMutableArray array];
    double totalEnergy24h = 0.0;
    double spanDays = 0.0;

    NSString *energyTable = @"PLAccountingOperator_Aggregate_RootNodeEnergy";
    if (BPTableExists(db, energyTable)) {
        NSSet *cols = BPColumnsForTable(db, energyTable);
        NSString *energyCol = [cols containsObject:@"Energy"] ? @"Energy" : nil;
        NSString *rootCol = [cols containsObject:@"RootNodeID"] ? @"RootNodeID" : nil;
        NSString *nodeCol = [cols containsObject:@"NodeID"] ? @"NodeID" : nil;
        BOOL hasTs = [cols containsObject:@"timestamp"];

        if (energyCol && hasTs) {
            double maxTs = BPMaxTimestampForTable(db, energyTable);
            double cutoffTs = maxTs - 86400.0;
            double cutoff7d = maxTs - (7.0 * 86400.0);

            // Span of recorded energy data in days
            {
                NSString *minSql = [NSString stringWithFormat:@"SELECT MIN(timestamp) FROM \"%@\" WHERE %@ > 0;", energyTable, energyCol];
                sqlite3_stmt *stmt = NULL;
                if (sqlite3_prepare_v2(db, minSql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                    if (sqlite3_step(stmt) == SQLITE_ROW) {
                        double minTs = sqlite3_column_double(stmt, 0);
                        if (isfinite(minTs) && maxTs > minTs) {
                            spanDays = MIN(14.0, (maxTs - minTs) / 86400.0);
                        }
                    }
                    sqlite3_finalize(stmt);
                }
            }

            // 2a. Subsystem breakdown by RootNodeID (last 24h)
            if (rootCol) {
                NSString *subSql = [NSString stringWithFormat:
                    @"SELECT %@, SUM(%@) AS totalE FROM \"%@\" "
                    @"WHERE timestamp >= ? AND %@ > 0 "
                    @"GROUP BY %@ ORDER BY totalE DESC;",
                    rootCol, energyCol, energyTable, energyCol, rootCol];
                sqlite3_stmt *stmt = NULL;
                NSMutableDictionary<NSString *, NSNumber *> *mergedSubs = [NSMutableDictionary dictionary];
                if (sqlite3_prepare_v2(db, subSql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                    sqlite3_bind_double(stmt, 1, cutoffTs);
                    while (sqlite3_step(stmt) == SQLITE_ROW) {
                        NSInteger rid = sqlite3_column_int64(stmt, 0);
                        double e = sqlite3_column_double(stmt, 1);
                        if (!isfinite(e) || e <= 0) continue;
                        totalEnergy24h += e;
                        NSString *rawName = nodeNames[@(rid)] ?: @"";
                        NSString *friendly = BPFriendlySubsystemName(rawName, rid);
                        mergedSubs[friendly] = @([mergedSubs[friendly] doubleValue] + e);
                    }
                    sqlite3_finalize(stmt);
                }

                for (NSString *subName in mergedSubs) {
                    double e = [mergedSubs[subName] doubleValue];
                    double pct = (totalEnergy24h > 0.0) ? (e / totalEnergy24h) * 100.0 : 0.0;
                    [subsystems addObject:@{
                        @"name": subName,
                        @"energy": @(round(e * 10.0) / 10.0),
                        @"percent": @(round(pct * 10.0) / 10.0)
                    }];
                }
                [subsystems sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                    double ea = [a[@"energy"] doubleValue];
                    double eb = [b[@"energy"] doubleValue];
                    return (eb > ea) ? NSOrderedDescending : (ea > eb ? NSOrderedAscending : NSOrderedSame);
                }];
            }

            // 2b. Top 15 Apps & Daemons by NodeID over last 24h
            if (nodeCol) {
                NSString *nodeSql = [NSString stringWithFormat:
                    @"SELECT %@, SUM(%@) AS totalE FROM \"%@\" "
                    @"WHERE timestamp >= ? AND %@ > 0 "
                    @"GROUP BY %@ ORDER BY totalE DESC LIMIT 25;",
                    nodeCol, energyCol, energyTable, energyCol, nodeCol];
                sqlite3_stmt *stmt = NULL;
                double nodeSum = 0.0;
                NSMutableArray<NSMutableDictionary *> *rawNodes = [NSMutableArray array];
                if (sqlite3_prepare_v2(db, nodeSql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                    sqlite3_bind_double(stmt, 1, cutoffTs);
                    while (sqlite3_step(stmt) == SQLITE_ROW) {
                        NSInteger nid = sqlite3_column_int64(stmt, 0);
                        double e = sqlite3_column_double(stmt, 1);
                        if (!isfinite(e) || e <= 0) continue;
                        NSString *nName = nodeNames[@(nid)] ?: [NSString stringWithFormat:@"Node #%ld", (long)nid];
                        if ([nName isEqualToString:@"__Unaccounted__"] || [nName isEqualToString:@"Root"]) {
                            continue;
                        }
                        nodeSum += e;
                        [rawNodes addObject:[NSMutableDictionary dictionaryWithDictionary:@{
                            @"name": nName,
                            @"energy": @(round(e * 10.0) / 10.0)
                        }]];
                    }
                    sqlite3_finalize(stmt);
                }

                double denom = (totalEnergy24h > 0.0) ? totalEnergy24h : nodeSum;
                NSUInteger limit = MIN(rawNodes.count, (NSUInteger)15);
                for (NSUInteger i = 0; i < limit; i++) {
                    NSMutableDictionary *d = rawNodes[i];
                    double e = [d[@"energy"] doubleValue];
                    double pct = (denom > 0.0) ? (e / denom) * 100.0 : 0.0;
                    d[@"percent"] = @(round(pct * 10.0) / 10.0);
                    [topNodes addObject:d];
                }
            }

            // 2c. 7-day daily trend buckets (0 = last 24h, 1 = 24-48h ago, ..., 6 = 6d ago)
            NSMutableDictionary<NSNumber *, NSNumber *> *dayTotals = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSNumber *, NSMutableDictionary<NSString *, NSNumber *> *> *daySubMap = [NSMutableDictionary dictionary];
            if (rootCol) {
                NSString *daySubSql = [NSString stringWithFormat:
                    @"SELECT CAST((? - timestamp) / 86400.0 AS INTEGER) AS dayBucket, %@, SUM(%@) AS totalE "
                    @"FROM \"%@\" WHERE timestamp >= ? AND timestamp <= ? AND %@ > 0 "
                    @"GROUP BY dayBucket, %@;",
                    rootCol, energyCol, energyTable, energyCol, rootCol];
                sqlite3_stmt *stmt = NULL;
                if (sqlite3_prepare_v2(db, daySubSql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                    sqlite3_bind_double(stmt, 1, maxTs);
                    sqlite3_bind_double(stmt, 2, cutoff7d);
                    sqlite3_bind_double(stmt, 3, maxTs);
                    while (sqlite3_step(stmt) == SQLITE_ROW) {
                        NSInteger bucket = sqlite3_column_int(stmt, 0);
                        NSInteger rid = sqlite3_column_int64(stmt, 1);
                        double e = sqlite3_column_double(stmt, 2);
                        if (bucket < 0 || bucket > 6 || !isfinite(e) || e <= 0) continue;
                        NSNumber *bKey = @(bucket);
                        dayTotals[bKey] = @([dayTotals[bKey] doubleValue] + e);
                        NSMutableDictionary *subs = daySubMap[bKey];
                        if (!subs) {
                            subs = [NSMutableDictionary dictionary];
                            daySubMap[bKey] = subs;
                        }
                        NSString *friendly = BPFriendlySubsystemName(nodeNames[@(rid)] ?: @"", rid);
                        subs[friendly] = @([subs[friendly] doubleValue] + e);
                    }
                    sqlite3_finalize(stmt);
                }
            }

            NSMutableDictionary<NSNumber *, NSString *> *dayTopConsumer = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSNumber *, NSNumber *> *dayTopConsumerEnergy = [NSMutableDictionary dictionary];
            NSMutableDictionary<NSString *, NSNumber *> *agg7dNodes = [NSMutableDictionary dictionary];
            double totalEnergy7d = 0.0;
            for (NSNumber *val in dayTotals.allValues) {
                totalEnergy7d += [val doubleValue];
            }

            if (nodeCol) {
                NSString *dayNodeSql = [NSString stringWithFormat:
                    @"SELECT CAST((? - timestamp) / 86400.0 AS INTEGER) AS dayBucket, %@, SUM(%@) AS totalE "
                    @"FROM \"%@\" WHERE timestamp >= ? AND timestamp <= ? AND %@ > 0 "
                    @"GROUP BY dayBucket, %@;",
                    nodeCol, energyCol, energyTable, energyCol, nodeCol];
                sqlite3_stmt *stmt = NULL;
                if (sqlite3_prepare_v2(db, dayNodeSql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                    sqlite3_bind_double(stmt, 1, maxTs);
                    sqlite3_bind_double(stmt, 2, cutoff7d);
                    sqlite3_bind_double(stmt, 3, maxTs);
                    while (sqlite3_step(stmt) == SQLITE_ROW) {
                        NSInteger bucket = sqlite3_column_int(stmt, 0);
                        NSInteger nid = sqlite3_column_int64(stmt, 1);
                        double e = sqlite3_column_double(stmt, 2);
                        if (bucket < 0 || bucket > 6 || !isfinite(e) || e <= 0) continue;
                        NSString *nName = nodeNames[@(nid)] ?: [NSString stringWithFormat:@"Node #%ld", (long)nid];
                        if ([nName isEqualToString:@"__Unaccounted__"] || [nName isEqualToString:@"Root"]) {
                            continue;
                        }
                        NSNumber *bKey = @(bucket);
                        if (e > [dayTopConsumerEnergy[bKey] doubleValue]) {
                            dayTopConsumerEnergy[bKey] = @(e);
                            dayTopConsumer[bKey] = nName;
                        }
                        agg7dNodes[nName] = @([agg7dNodes[nName] doubleValue] + e);
                    }
                    sqlite3_finalize(stmt);
                }

                NSMutableArray<NSDictionary<NSString *, id> *> *sorted7d = [NSMutableArray array];
                double denom7d = totalEnergy7d > 0.0 ? totalEnergy7d : 1.0;
                for (NSString *nName in agg7dNodes) {
                    double e = [agg7dNodes[nName] doubleValue];
                    double pct = (e / denom7d) * 100.0;
                    [sorted7d addObject:@{
                        @"name": nName,
                        @"energy": @(round(e * 10.0) / 10.0),
                        @"percent": @(round(pct * 10.0) / 10.0)
                    }];
                }
                [sorted7d sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                    double ea = [a[@"energy"] doubleValue];
                    double eb = [b[@"energy"] doubleValue];
                    return (eb > ea) ? NSOrderedDescending : (ea > eb ? NSOrderedAscending : NSOrderedSame);
                }];
                NSUInteger limit7d = MIN(sorted7d.count, (NSUInteger)10);
                for (NSUInteger i = 0; i < limit7d; i++) {
                    [topNodes7d addObject:sorted7d[i]];
                }
            }

            // Build ordered daily trend (oldest -> newest among available days 0..6)
            for (NSInteger bucket = 6; bucket >= 0; bucket--) {
                NSNumber *bKey = @(bucket);
                double dayTotal = [dayTotals[bKey] doubleValue];
                if (dayTotal <= 0.0) continue;

                NSString *topSubName = @"";
                double topSubE = 0.0;
                NSDictionary *subs = daySubMap[bKey];
                for (NSString *sn in subs) {
                    double se = [subs[sn] doubleValue];
                    if (se > topSubE) {
                        topSubE = se;
                        topSubName = sn;
                    }
                }
                double topSubPct = (dayTotal > 0.0) ? (topSubE / dayTotal) * 100.0 : 0.0;

                NSString *topCons = dayTopConsumer[bKey] ?: @"";
                double topConsE = [dayTopConsumerEnergy[bKey] doubleValue];
                double topConsPct = (dayTotal > 0.0) ? (topConsE / dayTotal) * 100.0 : 0.0;

                [dailyTrend7d addObject:@{
                    @"daysAgo": @(bucket),
                    @"totalEnergy": @(round(dayTotal * 10.0) / 10.0),
                    @"topSubsystem": topSubName,
                    @"topSubsystemPercent": @(round(topSubPct * 10.0) / 10.0),
                    @"topConsumer": topCons,
                    @"topConsumerPercent": @(round(topConsPct * 10.0) / 10.0)
                }];
            }
        }
    }

    // 3. 24h Battery Level Curve (downsampled to <= 48 points)
    NSMutableArray<NSDictionary<NSString *, id> *> *batteryCurve = [NSMutableArray array];
    NSString *battTable = nil;
    if (BPTableExists(db, @"PLBatteryAgent_EventBackward_BatteryUI")) {
        battTable = @"PLBatteryAgent_EventBackward_BatteryUI";
    } else if (BPTableExists(db, @"PLBatteryAgent_EventBackward_Battery")) {
        battTable = @"PLBatteryAgent_EventBackward_Battery";
    }

    if (battTable) {
        NSSet *cols = BPColumnsForTable(db, battTable);
        NSString *levelCol = [cols containsObject:@"Level"] ? @"Level"
                           : ([cols containsObject:@"CurrentCapacity"] ? @"CurrentCapacity" : nil);
        NSString *chgCol = [cols containsObject:@"IsCharging"] ? @"IsCharging"
                         : ([cols containsObject:@"ExternalConnected"] ? @"ExternalConnected" : nil);

        if (levelCol && [cols containsObject:@"timestamp"]) {
            double maxTs = BPMaxTimestampForTable(db, battTable);
            double cutoffTs = maxTs - 86400.0;
            NSString *sql = chgCol
                ? [NSString stringWithFormat:@"SELECT timestamp, %@, %@ FROM \"%@\" WHERE timestamp >= ? ORDER BY timestamp ASC;", levelCol, chgCol, battTable]
                : [NSString stringWithFormat:@"SELECT timestamp, %@, 0 FROM \"%@\" WHERE timestamp >= ? ORDER BY timestamp ASC;", levelCol, battTable];

            NSMutableArray<NSDictionary *> *allPts = [NSMutableArray array];
            sqlite3_stmt *stmt = NULL;
            if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &stmt, NULL) == SQLITE_OK) {
                sqlite3_bind_double(stmt, 1, cutoffTs);
                while (sqlite3_step(stmt) == SQLITE_ROW) {
                    double ts = sqlite3_column_double(stmt, 0);
                    double lvl = sqlite3_column_double(stmt, 1);
                    BOOL chg = (sqlite3_column_int(stmt, 2) != 0);
                    if (!isfinite(ts) || !isfinite(lvl)) continue;
                    // Normalize relative hours ago (-24..0) so monotonic clock offsets never distort the X axis
                    double hoursAgo = (maxTs - ts) / 3600.0;
                    [allPts addObject:@{
                        @"hoursAgo": @(round(hoursAgo * 100.0) / 100.0),
                        @"level": @(round(lvl * 10.0) / 10.0),
                        @"charging": chg ? @YES : @NO
                    }];
                }
                sqlite3_finalize(stmt);
            }

            if (allPts.count <= 48) {
                [batteryCurve addObjectsFromArray:allPts];
            } else {
                double step = (double)(allPts.count - 1) / 47.0;
                for (NSUInteger i = 0; i < 48; i++) {
                    NSUInteger idx = MIN((NSUInteger)llround(i * step), allPts.count - 1);
                    [batteryCurve addObject:allPts[idx]];
                }
            }
        }
    }

    sqlite3_close(db);

    if (subsystems.count == 0 && topNodes.count == 0 && batteryCurve.count == 0) {
        return @{
            @"available": @NO,
            @"error": @"Keine auswertbaren Datensätze im unterstützten Powerlog-Schema"
        };
    }

    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:@{
        @"available": @YES,
        @"path": dbPath,
        @"totalEnergy24h": @(round(totalEnergy24h * 10.0) / 10.0),
        @"subsystems": subsystems,
        @"topNodes": topNodes,
        @"batteryCurve24h": batteryCurve
    }];
    if (spanDays > 0.0) {
        result[@"spanDays"] = @(round(spanDays * 10.0) / 10.0);
    }
    if (dailyTrend7d.count > 0) {
        result[@"dailyTrend7d"] = dailyTrend7d;
    }
    if (topNodes7d.count > 0) {
        result[@"topNodes7d"] = topNodes7d;
    }
    return result;
}

@end
