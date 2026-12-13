#import "ZonaAppleDataSync.h"
#import "ZonaApplePathRedirect.h"
#import "OutfitSystemIOS.h"
#import <UIKit/UIKit.h>
#import <CommonCrypto/CommonDigest.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <zlib.h>

static NSString * const ZAGitHubBrowserUA =
    @"Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1";

static NSString *ZAFormatMB(unsigned long long bytes) {
    return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
}

static NSString *ZAFormatETA(double seconds) {
    if (!isfinite(seconds) || seconds <= 0.0 || seconds > 86400.0) return @"";
    long s = (long)llround(seconds);
    if (s < 60) return [NSString stringWithFormat:@"%lds", s];
    long m = s / 60;
    long remS = s % 60;
    if (m < 60) return [NSString stringWithFormat:@"%ldm %02lds", m, remS];
    long h = m / 60;
    long remM = m % 60;
    return [NSString stringWithFormat:@"%ldh %02ldm", h, remM];
}

static unsigned long long ZAAvailableDiskBytes(NSURL *dirURL) {
    if (dirURL) {
        NSNumber *avail = nil;
        if ([dirURL getResourceValue:&avail forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil] && avail) {
            return [avail unsignedLongLongValue];
        }
        if ([dirURL getResourceValue:&avail forKey:NSURLVolumeAvailableCapacityKey error:nil] && avail) {
            return [avail unsignedLongLongValue];
        }
    }
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
    NSNumber *freeSize = attrs[NSFileSystemFreeSize];
    return freeSize ? [freeSize unsignedLongLongValue] : 0;
}

static BOOL ZAIsGitHubConfigURL(NSURL *url) {
    NSString *path = url.path.lowercaseString ?: @"";
    return [path hasSuffix:@".json"];
}

static inline uint16_t ZAU16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t ZAU32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline uint64_t ZAU64(const uint8_t *p) {
    return (uint64_t)ZAU32(p) | ((uint64_t)ZAU32(p + 4) << 32);
}

static BOOL ZABoolField(NSDictionary *dict, NSString *key, BOOL defaultVal) {
    id v = dict[key];
    if (!v || v == [NSNull null]) return defaultVal;
    if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return defaultVal;
}

static NSString *ZAStrField(NSDictionary *dict, NSString *key) {
    id v = dict[key];
    if ([v isKindOfClass:NSString.class]) {
        return [(NSString *)v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    if ([v isKindOfClass:NSNumber.class]) {
        return [(NSNumber *)v stringValue];
    }
    return @"";
}

static unsigned long long ZAU64Field(NSDictionary *dict, NSString *key) {
    id v = dict[key];
    if ([v respondsToSelector:@selector(unsignedLongLongValue)]) {
        return [v unsignedLongLongValue];
    }
    return 0;
}

static NSString *ZANormalizeZipEntryPath(NSString *rawPath) {
    if (!rawPath.length) return @"";
    NSString *p = [rawPath stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    while ([p hasPrefix:@"/"]) p = [p substringFromIndex:1];
    while ([p hasPrefix:@"./"]) p = [p substringFromIndex:2];
    if ([p hasPrefix:@"__MACOSX/"] || [p.lastPathComponent isEqualToString:@".DS_Store"]) return @"";

    // Strip optional top-level wrapper directories so archives zipped from GameData/ or files/
    // extract cleanly straight into Documents/GameData/.
    NSArray<NSString *> *wrappers = @[@"GameData/", @"gamedata/", @"files/", @"data-Iphone/", @"data-iphone/", @"RealLifeRoleplay.app/"];
    for (NSString *prefix in wrappers) {
        if ([p hasPrefix:prefix]) {
            p = [p substringFromIndex:prefix.length];
            break;
        }
    }
    return p;
}

@interface ZonaAppleDataSync () <NSURLSessionDownloadDelegate>
@property(nonatomic, strong) NSURLSession *downloadSession;
@property(nonatomic, strong) NSOperationQueue *downloadQueue;
@property(nonatomic, strong) NSURLSessionDownloadTask *activeTask;
@property(nonatomic, copy) ZADataProgress activeProgress;
@property(nonatomic, copy) ZADataCompletion activeCompletion;

// Manifest per-file mode
@property(nonatomic, strong) NSArray<NSDictionary *> *pendingFiles;
@property(nonatomic, assign) NSUInteger totalManifestFiles;
@property(nonatomic, assign) NSUInteger pendingIndex;
@property(nonatomic, assign) NSUInteger currentAttempt;
@property(nonatomic, strong) NSURL *syncRoot;
@property(nonatomic, copy) NSString *syncRevision;
@property(nonatomic, copy) NSString *syncModRevision;
@property(nonatomic, assign) unsigned long long totalBytesToDownload;
@property(nonatomic, assign) unsigned long long completedBytes;
@property(nonatomic, assign) unsigned long long currentFileExpectedBytes;
@property(nonatomic, copy) NSString *currentRelativePath;
@property(nonatomic, strong) NSURL *currentDestination;
@property(nonatomic, copy) NSString *currentExpectedSHA;

// GitHub app.json ZIP package mode (Android GameDataManager parity)
@property(nonatomic, assign) BOOL zipPackageMode;
@property(nonatomic, assign) BOOL forceRedownload;
@property(nonatomic, strong) NSArray<NSDictionary *> *pendingZipPackages;
@property(nonatomic, assign) NSUInteger pendingZipIndex;
@property(nonatomic, copy) NSString *activeZipKind;
@property(nonatomic, copy) NSString *activeZipVersion;
@property(nonatomic, copy) NSString *activeZipLabel;
@property(nonatomic, copy) NSString *activeZipSourceURL;
@property(nonatomic, copy) NSString *activeZipSHA;
@property(nonatomic, copy) NSString *activeZipSentinel;
@property(nonatomic, assign) unsigned long long activeZipExpectedSize;
@property(nonatomic, assign) BOOL activeZipUsedResume;

// Background task + speed/ETA tracking
@property(nonatomic, assign) UIBackgroundTaskIdentifier bgTaskId;
@property(nonatomic, assign) NSTimeInterval lastSpeedTimestamp;
@property(nonatomic, assign) unsigned long long lastSpeedBytes;
@property(nonatomic, assign) double smoothedBytesPerSec;

@property(nonatomic, assign) BOOL cancelled;
@property(nonatomic, assign) BOOL finished;
@property(nonatomic, assign) NSTimeInterval lastProgressEmit;
@end

@implementation ZonaAppleDataSync

+ (NSURL *)gameDataDirectory { return ZonaApplePathRedirect.gameDataDirectory; }
+ (BOOL)isGameDataReady { return ZonaApplePathRedirect.hasMinimumGameData; }
+ (NSString *)gameDataDiagnostic { return ZonaApplePathRedirect.diagnosticSummary; }

+ (NSDictionary *)installedMarkerDict {
    NSURL *markerURL = [self.gameDataDirectory URLByAppendingPathComponent:@".zonaapple_ready.json"];
    NSData *data = [NSData dataWithContentsOfURL:markerURL];
    if (!data) return @{};
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [json isKindOfClass:NSDictionary.class] ? (NSDictionary *)json : @{};
}

+ (nullable NSString *)installedRevision {
    NSDictionary *m = [self installedMarkerDict];
    NSString *rev = [m[@"revision"] isKindOfClass:NSString.class] ? m[@"revision"] : nil;
    return rev.length ? rev : nil;
}

+ (nullable NSString *)installedModRevision {
    NSDictionary *m = [self installedMarkerDict];
    NSString *rev = [m[@"mod_version"] isKindOfClass:NSString.class] ? m[@"mod_version"] : nil;
    return rev.length ? rev : nil;
}

+ (void)clearInstalledMarkers {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *root = self.gameDataDirectory;
    [fm removeItemAtURL:[root URLByAppendingPathComponent:@".zonaapple_ready.json"] error:nil];
    [fm removeItemAtURL:[root URLByAppendingPathComponent:@".za-resume-base.dat"] error:nil];
    [fm removeItemAtURL:[root URLByAppendingPathComponent:@".za-resume-base.meta"] error:nil];
    [fm removeItemAtURL:[root URLByAppendingPathComponent:@".za-resume-mod.dat"] error:nil];
    [fm removeItemAtURL:[root URLByAppendingPathComponent:@".za-resume-mod.meta"] error:nil];
}

+ (BOOL)hasNewerAppVersion:(NSString * _Nullable * _Nullable)outRemoteVersion
                    ipaURL:(NSURL * _Nullable * _Nullable)outURL
                 changelog:(NSString * _Nullable * _Nullable)outChangelog
               forceUpdate:(BOOL * _Nullable)outForce {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSString *remoteVer = [[ud stringForKey:@"RLRemoteIOSAppVersion"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *ipaUrlStr = [[ud stringForKey:@"RLRemoteIOSIpaURL"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!remoteVer.length || !ipaUrlStr.length) return NO;
    NSURL *ipaURL = [NSURL URLWithString:ipaUrlStr];
    if (!ipaURL) return NO;

    NSString *localVer = [[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] description];
    if (!localVer.length) {
        localVer = [[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] description] ?: @"0";
    }
    NSString *normLocal = [localVer hasPrefix:@"v"] || [localVer hasPrefix:@"V"] ? [localVer substringFromIndex:1] : localVer;
    NSString *normRemote = [remoteVer hasPrefix:@"v"] || [remoteVer hasPrefix:@"V"] ? [remoteVer substringFromIndex:1] : remoteVer;

    BOOL isNewer = ([normLocal compare:normRemote options:NSNumericSearch] == NSOrderedAscending);
    if (!isNewer) return NO;

    if (outRemoteVersion) *outRemoteVersion = remoteVer;
    if (outURL) *outURL = ipaURL;
    if (outChangelog) *outChangelog = [ud stringForKey:@"RLRemoteIOSChangelog"] ?: @"";
    if (outForce) *outForce = [ud boolForKey:@"RLRemoteIOSForceUpdate"];
    return YES;
}

#pragma mark - GitHub app.json Config Parsing (Android Parity)

+ (NSDictionary *)extractGitHubPackageInfo:(NSDictionary *)config {
    BOOL online = ZABoolField(config, @"status", YES)
               && ZABoolField(config, @"app_status", YES)
               && ZABoolField(config, @"app_server_status", YES);

    // Strictly use iOS-specific keys (never fall back to Android data_url, which has Android DXT/ETC
    // textures and is incompatible with GTA:SA iOS 2.2.21).
    NSString *dataUrl = ZAStrField(config, @"ios_data_url");
    NSString *dataVer = ZAStrField(config, @"ios_data_version");
    if (!dataVer.length) dataVer = @"1";
    unsigned long long dataSize = ZAU64Field(config, @"ios_data_size");
    NSString *dataSha = [ZAStrField(config, @"ios_data_sha256") lowercaseString];
    NSString *dataSentinel = ZAStrField(config, @"ios_data_sentinel");

    NSString *modUrl = ZAStrField(config, @"ios_mod_url");
    NSString *modVer = ZAStrField(config, @"ios_mod_version");
    if (modUrl.length && !modVer.length) modVer = @"1";
    unsigned long long modSize = ZAU64Field(config, @"ios_mod_size");
    NSString *modSha = [ZAStrField(config, @"ios_mod_sha256") lowercaseString];
    NSString *modSentinel = ZAStrField(config, @"ios_mod_sentinel");

    // Persist optional remote metadata (Discord invite + remote server endpoint + IPA update info) from app.json
    NSString *discord = ZAStrField(config, @"discord");
    if (discord.length) {
        [NSUserDefaults.standardUserDefaults setObject:discord forKey:@"RLRemoteDiscordURL"];
    }
    NSString *remoteHost = ZAStrField(config, @"ios_server_host");
    if (!remoteHost.length) remoteHost = ZAStrField(config, @"server_host");
    if (remoteHost.length) {
        [NSUserDefaults.standardUserDefaults setObject:remoteHost forKey:@"RLRemoteServerHost"];
    }
    unsigned long long remotePort = ZAU64Field(config, @"ios_server_port");
    if (remotePort == 0) remotePort = ZAU64Field(config, @"server_port");
    if (remotePort >= 1 && remotePort <= 65535) {
        [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)remotePort forKey:@"RLRemoteServerPort"];
    }

    // Optional iOS IPA update notification metadata (supports ios_app_version / ios_latest_version + ios_ipa_url / ios_update_url)
    NSString *iosAppVer = ZAStrField(config, @"ios_app_version");
    if (!iosAppVer.length) iosAppVer = ZAStrField(config, @"ios_latest_version");
    NSString *iosIpaUrl = ZAStrField(config, @"ios_ipa_url");
    if (!iosIpaUrl.length) iosIpaUrl = ZAStrField(config, @"ios_update_url");
    NSString *iosChangelog = ZAStrField(config, @"ios_app_changelog");
    BOOL iosForceUpdate = ZABoolField(config, @"ios_app_force_update", NO);
    if (iosAppVer.length && iosIpaUrl.length) {
        [NSUserDefaults.standardUserDefaults setObject:iosAppVer forKey:@"RLRemoteIOSAppVersion"];
        [NSUserDefaults.standardUserDefaults setObject:iosIpaUrl forKey:@"RLRemoteIOSIpaURL"];
        [NSUserDefaults.standardUserDefaults setObject:iosChangelog ?: @"" forKey:@"RLRemoteIOSChangelog"];
        [NSUserDefaults.standardUserDefaults setBool:iosForceUpdate forKey:@"RLRemoteIOSForceUpdate"];
    } else {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"RLRemoteIOSAppVersion"];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"RLRemoteIOSIpaURL"];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"RLRemoteIOSChangelog"];
        [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"RLRemoteIOSForceUpdate"];
    }

    return @{
        @"online": @(online),
        @"data_url": dataUrl ?: @"",
        @"data_version": dataVer ?: @"1",
        @"data_size": @(dataSize),
        @"data_sha256": dataSha ?: @"",
        @"data_sentinel": dataSentinel ?: @"",
        @"mod_url": modUrl ?: @"",
        @"mod_version": modVer ?: @"",
        @"mod_size": @(modSize),
        @"mod_sha256": modSha ?: @"",
        @"mod_sentinel": modSentinel ?: @"",
    };
}

- (void)checkUpdateAvailableFromAPI:(NSURL *)apiBaseURL completion:(ZAUpdateCheckCompletion)completion {
    if (!completion) return;
    [self inspectUpdateFromAPI:apiBaseURL completion:^(BOOL needsUpdate, unsigned long long downloadBytes, NSString * _Nullable remoteRevision, NSString *summary) {
        (void)downloadBytes;
        completion(needsUpdate, remoteRevision, summary);
    }];
}

- (void)inspectUpdateFromAPI:(NSURL *)apiBaseURL completion:(ZAUpdateInspectCompletion)completion {
    if (!completion) return;

    if (ZAIsGitHubConfigURL(apiBaseURL)) {
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:apiBaseURL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:10.0];
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
        [req setValue:ZAGitHubBrowserUA forHTTPHeaderField:@"User-Agent"];

        NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            if (error || !data) {
                BOOL ready = [ZonaAppleDataSync isGameDataReady];
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(!ready, 0, nil, ready ? @"Offline; using verified local game data." : @"Cannot reach GitHub app.json.");
                });
                return;
            }
            id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSDictionary *json = [parsed isKindOfClass:NSDictionary.class] ? (NSDictionary *)parsed : nil;
            if (!json) {
                BOOL ready = [ZonaAppleDataSync isGameDataReady];
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(!ready, 0, nil, ready ? @"Using verified local game data." : @"Invalid app.json format.");
                });
                return;
            }

            NSDictionary *info = [ZonaAppleDataSync extractGitHubPackageInfo:json];
            if (![info[@"online"] boolValue]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(YES, 0, nil, @"Maintenance: Server / launcher is undergoing maintenance.");
                });
                return;
            }

            NSString *remoteDataVer = info[@"data_version"];
            NSString *dataSentinel = info[@"data_sentinel"];
            unsigned long long dataSize = [info[@"data_size"] unsignedLongLongValue];
            NSString *remoteModUrl = info[@"mod_url"];
            NSString *remoteModVer = info[@"mod_version"];
            NSString *modSentinel = info[@"mod_sentinel"];
            unsigned long long modSize = [info[@"mod_size"] unsignedLongLongValue];

            BOOL hasData = [ZonaAppleDataSync isGameDataReady];
            if (hasData && dataSentinel.length && ![ZonaApplePathRedirect hasRelativeFile:dataSentinel]) {
                hasData = NO;
            }
            NSString *localDataVer = [ZonaAppleDataSync installedRevision] ?: @"";
            NSString *localModVer = [ZonaAppleDataSync installedModRevision] ?: @"";

            BOOL needsBase = !hasData || (localDataVer.length > 0 && ![localDataVer isEqualToString:remoteDataVer]);
            // If bundled/pasted game data is already ready on disk without a marker yet, adopt it
            // and only check whether an optional iOS mod pack needs updating (matching Android GameDataManager).
            if (hasData && localDataVer.length == 0) {
                needsBase = NO;
            }
            BOOL modSentinelMissing = (modSentinel.length > 0 && ![ZonaApplePathRedirect hasRelativeFile:modSentinel]);
            BOOL needsMod = (remoteModUrl.length > 0) && (![localModVer isEqualToString:remoteModVer] || modSentinelMissing);
            BOOL needsUpdate = needsBase || needsMod;

            unsigned long long dlBytes = (needsBase ? dataSize : 0) + (needsMod ? modSize : 0);
            NSString *msg = needsUpdate
                ? (needsBase ? [NSString stringWithFormat:@"iOS Game Data v%@ update required.", remoteDataVer]
                             : [NSString stringWithFormat:@"RealLife Mod Pack v%@ update available.", remoteModVer])
                : @"Game data is up to date.";
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(needsUpdate, dlBytes, remoteDataVer, msg);
            });
        }];
        [task resume];
        return;
    }

    if (![ZonaAppleDataSync isGameDataReady]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(YES, 0, nil, @"Game data not installed yet. Downloading from API...");
        });
        return;
    }

    NSString *localRev = [ZonaAppleDataSync installedRevision];
    NSURL *versionURL = [apiBaseURL URLByAppendingPathComponent:@"api/files/version"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:versionURL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:5.0];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, 0, nil, @"API unreachable; using verified local game data.");
            });
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, 0, nil, @"Using verified local game data.");
            });
            return;
        }
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary *json = [parsed isKindOfClass:NSDictionary.class] ? (NSDictionary *)parsed : nil;
        NSString *remoteRev = [json[@"revision"] isKindOfClass:NSString.class] ? json[@"revision"] : @"";
        BOOL dataReady = [json[@"data_ready"] respondsToSelector:@selector(boolValue)] ? [json[@"data_ready"] boolValue] : YES;
        if (!dataReady || remoteRev.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, 0, nil, @"Using verified local game data.");
            });
            return;
        }
        BOOL needsUpdate = (localRev.length == 0) || ![localRev isEqualToString:remoteRev];
        NSString *msg = needsUpdate ? @"Game data update available. Syncing changed files..." : @"Game data is up to date.";
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(needsUpdate, 0, remoteRev, msg);
        });
    }];
    [task resume];
}

- (void)beginSyncBackgroundTask {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.bgTaskId != UIBackgroundTaskInvalid && self.bgTaskId != 0) return;
        __weak ZonaAppleDataSync *weakSelf = self;
        self.bgTaskId = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"RealLifeDataSync" expirationHandler:^{
            ZonaAppleDataSync *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf endSyncBackgroundTask];
        }];
    });
}

- (void)endSyncBackgroundTask {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.bgTaskId != UIBackgroundTaskInvalid && self.bgTaskId != 0) {
            UIBackgroundTaskIdentifier tid = self.bgTaskId;
            self.bgTaskId = UIBackgroundTaskInvalid;
            [UIApplication.sharedApplication endBackgroundTask:tid];
        }
    });
}

- (NSURL *)resumeDataURLForKind:(NSString *)kind {
    NSString *tag = (kind.length ? kind : @"base");
    NSURL *root = self.syncRoot ?: ZonaAppleDataSync.gameDataDirectory;
    return [root URLByAppendingPathComponent:[NSString stringWithFormat:@".za-resume-%@.dat", tag]];
}

- (NSURL *)resumeMetaURLForKind:(NSString *)kind {
    NSString *tag = (kind.length ? kind : @"base");
    NSURL *root = self.syncRoot ?: ZonaAppleDataSync.gameDataDirectory;
    return [root URLByAppendingPathComponent:[NSString stringWithFormat:@".za-resume-%@.meta", tag]];
}

- (void)saveResumeData:(NSData *)resumeData forKind:(NSString *)kind sourceURL:(NSString *)sourceURL version:(NSString *)version {
    if (!resumeData.length || !kind.length) return;
    [resumeData writeToURL:[self resumeDataURLForKind:kind] atomically:YES];
    NSDictionary *meta = @{ @"url": sourceURL ?: @"", @"version": version ?: @"" };
    NSData *metaData = [NSJSONSerialization dataWithJSONObject:meta options:0 error:nil];
    if (metaData) [metaData writeToURL:[self resumeMetaURLForKind:kind] atomically:YES];
}

- (nullable NSData *)loadValidResumeDataForKind:(NSString *)kind sourceURL:(NSString *)sourceURL version:(NSString *)version {
    if (!kind.length) return nil;
    NSData *metaBytes = [NSData dataWithContentsOfURL:[self resumeMetaURLForKind:kind]];
    if (!metaBytes.length) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:metaBytes options:0 error:nil];
    NSDictionary *meta = [parsed isKindOfClass:NSDictionary.class] ? (NSDictionary *)parsed : nil;
    if (!meta) return nil;
    if (![(meta[@"url"] ?: @"") isEqualToString:(sourceURL ?: @"")] ||
        ![(meta[@"version"] ?: @"") isEqualToString:(version ?: @"")]) {
        [self clearResumeDataForKind:kind];
        return nil;
    }
    NSData *resume = [NSData dataWithContentsOfURL:[self resumeDataURLForKind:kind]];
    return resume.length ? resume : nil;
}

- (void)clearResumeDataForKind:(NSString *)kind {
    if (!kind.length) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtURL:[self resumeDataURLForKind:kind] error:nil];
    [fm removeItemAtURL:[self resumeMetaURLForKind:kind] error:nil];
}

- (void)commitMarkerFieldForKind:(NSString *)kind version:(NSString *)version {
    NSMutableDictionary *marker = [[ZonaAppleDataSync installedMarkerDict] mutableCopy];
    if ([kind isEqualToString:@"base"]) {
        marker[@"revision"] = version ?: @"";
    } else if ([kind isEqualToString:@"mod"]) {
        marker[@"mod_version"] = version ?: @"";
    }
    marker[@"files"] = @(self.totalManifestFiles);
    marker[@"verified_at"] = @((long long)[NSDate.date timeIntervalSince1970]);
    marker[@"runtime"] = @"RealLifeRoleplay-iOS";
    NSData *markerData = [NSJSONSerialization dataWithJSONObject:marker options:0 error:nil];
    if (markerData) {
        NSURL *root = self.syncRoot ?: ZonaAppleDataSync.gameDataDirectory;
        [markerData writeToURL:[root URLByAppendingPathComponent:@".zonaapple_ready.json"] options:NSDataWritingAtomic error:nil];
    }
}

- (void)cancelSync {
    self.cancelled = YES;
    NSURLSessionDownloadTask *task = self.activeTask;
    self.activeTask = nil;
    if (task && self.zipPackageMode && self.activeZipKind.length) {
        NSString *kind = [self.activeZipKind copy];
        NSString *srcUrl = [self.activeZipSourceURL copy];
        NSString *ver = [self.activeZipVersion copy];
        NSURLSession *sess = self.downloadSession;
        self.downloadSession = nil;
        self.downloadQueue = nil;
        [task cancelByProducingResumeData:^(NSData * _Nullable resumeData) {
            if (resumeData.length) {
                [self saveResumeData:resumeData forKind:kind sourceURL:srcUrl version:ver];
            }
            [sess invalidateAndCancel];
        }];
    } else {
        [self.downloadSession invalidateAndCancel];
        self.downloadSession = nil;
        self.downloadQueue = nil;
    }
    [self endSyncBackgroundTask];
}

- (void)syncFromAPI:(NSURL *)apiBaseURL progress:(ZADataProgress)progress completion:(ZADataCompletion)completion {
    [self syncFromAPI:apiBaseURL forceRedownload:NO progress:progress completion:completion];
}

- (void)syncFromAPI:(NSURL *)apiBaseURL forceRedownload:(BOOL)forceRedownload progress:(ZADataProgress)progress completion:(ZADataCompletion)completion {
    [self cancelSync];
    self.cancelled = NO;
    self.finished = NO;
    self.forceRedownload = forceRedownload;
    self.zipPackageMode = ZAIsGitHubConfigURL(apiBaseURL);
    self.activeProgress = progress;
    self.activeCompletion = completion;
    self.lastProgressEmit = 0;
    self.totalManifestFiles = 0;
    self.lastSpeedTimestamp = 0;
    self.lastSpeedBytes = 0;
    self.smoothedBytesPerSec = 0;
    [self beginSyncBackgroundTask];

    if (self.zipPackageMode) {
        [self emitProgress:0.02 message:@"Checking GitHub app.json configuration..."];
        [self fetchGitHubConfigFromURL:apiBaseURL];
        return;
    }

    [self emitProgress:0.0 message:@"Connecting to update API..."];
    [self fetchManifestFromAPI:apiBaseURL attempt:1];
}

#pragma mark - GitHub app.json ZIP Installer Flow

- (void)fetchGitHubConfigFromURL:(NSURL *)configURL {
    if (self.cancelled) {
        [self finishSyncOK:NO message:@"Sync cancelled."];
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:configURL
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:20.0];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [req setValue:ZAGitHubBrowserUA forHTTPHeaderField:@"User-Agent"];

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 20.0;
    cfg.timeoutIntervalForResource = 30.0;
    NSURLSession *s = [NSURLSession sessionWithConfiguration:cfg];

    NSURLSessionDataTask *task = [s dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        [s finishTasksAndInvalidate];
        if (self.cancelled) {
            [self finishSyncOK:NO message:@"Sync cancelled."];
            return;
        }
        if (error || !data) {
            [self finishSyncOK:NO message:[NSString stringWithFormat:@"Failed to load app.json: %@", error.localizedDescription ?: @"no response"]];
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            [self finishSyncOK:NO message:[NSString stringWithFormat:@"GitHub app.json returned HTTP %ld.", (long)http.statusCode]];
            return;
        }
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary *json = [parsed isKindOfClass:NSDictionary.class] ? (NSDictionary *)parsed : nil;
        if (!json) {
            [self finishSyncOK:NO message:@"Invalid JSON in GitHub app.json."];
            return;
        }

        NSDictionary *info = [ZonaAppleDataSync extractGitHubPackageInfo:json];
        if (![info[@"online"] boolValue]) {
            [self finishSyncOK:NO message:@"Maintenance: Real Life Roleplay is undergoing an update. Try again later."];
            return;
        }

        NSString *dataUrl = info[@"data_url"];
        NSString *dataVer = info[@"data_version"];
        NSNumber *dataSize = info[@"data_size"];
        NSString *dataSha = info[@"data_sha256"];
        NSString *dataSentinel = info[@"data_sentinel"];
        NSString *modUrl = info[@"mod_url"];
        NSString *modVer = info[@"mod_version"];
        NSNumber *modSize = info[@"mod_size"];
        NSString *modSha = info[@"mod_sha256"];
        NSString *modSentinel = info[@"mod_sentinel"];

        NSURL *root = ZonaAppleDataSync.gameDataDirectory;
        NSError *dirError = nil;
        [[NSFileManager defaultManager] createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&dirError];
        if (dirError) {
            [self finishSyncOK:NO message:dirError.localizedDescription];
            return;
        }
        [root setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];

        self.syncRoot = root;
        self.syncRevision = dataVer;
        self.syncModRevision = modVer;

        BOOL hasData = [ZonaAppleDataSync isGameDataReady];
        if (hasData && dataSentinel.length && ![ZonaApplePathRedirect hasRelativeFile:dataSentinel]) {
            hasData = NO;
        }
        NSString *localDataVer = [ZonaAppleDataSync installedRevision] ?: @"";
        NSString *localModVer = [ZonaAppleDataSync installedModRevision] ?: @"";

        BOOL needsBase = self.forceRedownload || !hasData || (localDataVer.length > 0 && ![localDataVer isEqualToString:dataVer]);
        if (!self.forceRedownload && hasData && localDataVer.length == 0) needsBase = NO;
        BOOL modSentinelMissing = (modSentinel.length > 0 && ![ZonaApplePathRedirect hasRelativeFile:modSentinel]);
        BOOL needsMod = (modUrl.length > 0) && (self.forceRedownload || ![localModVer isEqualToString:modVer] || modSentinelMissing);

        NSMutableArray<NSDictionary *> *pkgs = [NSMutableArray array];
        if (needsBase) {
            if (!dataUrl.length) {
                [self finishSyncOK:NO message:@"Add ios_data_url to GitHub app.json (or build with slim_ipa=false)."];
                return;
            }
            [pkgs addObject:@{
                @"kind": @"base",
                @"version": dataVer ?: @"1",
                @"label": [NSString stringWithFormat:@"iOS Game Data v%@", dataVer],
                @"url": dataUrl,
                @"size": dataSize ?: @(0),
                @"sha256": dataSha ?: @"",
                @"sentinel": dataSentinel ?: @""
            }];
        }
        if (needsMod) {
            [pkgs addObject:@{
                @"kind": @"mod",
                @"version": modVer ?: @"1",
                @"label": [NSString stringWithFormat:@"RealLife Mod Pack v%@", modVer],
                @"url": modUrl,
                @"size": modSize ?: @(0),
                @"sha256": modSha ?: @"",
                @"sentinel": modSentinel ?: @""
            }];
        }

        if (pkgs.count == 0) {
            [self finalizeSync];
            return;
        }

        self.pendingZipPackages = pkgs;
        self.pendingZipIndex = 0;
        self.currentAttempt = 1;

        NSURLSessionConfiguration *dlCfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        dlCfg.URLCache = nil;
        dlCfg.waitsForConnectivity = YES;
        dlCfg.allowsCellularAccess = YES;
        dlCfg.timeoutIntervalForRequest = 60.0;
        dlCfg.timeoutIntervalForResource = 3600.0;
        dlCfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        dlCfg.HTTPAdditionalHeaders = @{@"User-Agent": ZAGitHubBrowserUA};

        NSOperationQueue *queue = [NSOperationQueue new];
        queue.name = @"com.reallife.datasync.zip";
        queue.maxConcurrentOperationCount = 1;
        queue.qualityOfService = NSQualityOfServiceUserInitiated;
        self.downloadQueue = queue;
        self.downloadSession = [NSURLSession sessionWithConfiguration:dlCfg delegate:self delegateQueue:queue];

        [queue addOperationWithBlock:^{
            [self startNextZipPackage];
        }];
    }];
    [task resume];
}

- (void)startNextZipPackage {
    if (self.cancelled || self.finished) {
        if (self.cancelled) [self finishSyncOK:NO message:@"Sync cancelled."];
        return;
    }
    if (self.pendingZipIndex >= self.pendingZipPackages.count) {
        [self finalizeSync];
        return;
    }

    NSDictionary *pkg = self.pendingZipPackages[self.pendingZipIndex];
    self.activeZipKind = pkg[@"kind"] ?: @"base";
    self.activeZipVersion = pkg[@"version"] ?: @"1";
    self.activeZipLabel = pkg[@"label"] ?: @"Game Data";
    self.activeZipSourceURL = pkg[@"url"] ?: @"";
    self.activeZipExpectedSize = [pkg[@"size"] unsignedLongLongValue];
    self.activeZipSHA = [pkg[@"sha256"] isKindOfClass:NSString.class] ? pkg[@"sha256"] : @"";
    self.activeZipSentinel = [pkg[@"sentinel"] isKindOfClass:NSString.class] ? pkg[@"sentinel"] : @"";
    self.activeZipUsedResume = NO;
    self.lastSpeedTimestamp = 0;
    self.lastSpeedBytes = 0;
    self.smoothedBytesPerSec = 0;

    // Pre-check available disk space (~2x ZIP size + 64 MB headroom for safe extraction)
    if (self.activeZipExpectedSize > 0) {
        unsigned long long avail = ZAAvailableDiskBytes(self.syncRoot);
        unsigned long long required = self.activeZipExpectedSize * 2ULL + 64ULL * 1024ULL * 1024ULL;
        if (avail > 0 && avail < required) {
            [self finishSyncOK:NO message:[NSString stringWithFormat:@"Not enough free storage for %@ (need %@, available %@).",
                                           self.activeZipLabel, ZAFormatMB(required), ZAFormatMB(avail)]];
            return;
        }
    }

    // Resume from persisted NSURLSession resumeData if available for the same package + version
    if (!self.forceRedownload) {
        NSData *resumeData = [self loadValidResumeDataForKind:self.activeZipKind
                                                    sourceURL:self.activeZipSourceURL
                                                      version:self.activeZipVersion];
        if (resumeData.length && self.downloadSession) {
            self.activeZipUsedResume = YES;
            [self emitProgress:0.06 message:[NSString stringWithFormat:@"Resuming %@...", self.activeZipLabel]];
            NSURLSessionDownloadTask *task = [self.downloadSession downloadTaskWithResumeData:resumeData];
            self.activeTask = task;
            [task resume];
            return;
        }
    }

    [self emitProgress:0.04 message:[NSString stringWithFormat:@"Resolving %@...", self.activeZipLabel]];

    NSString *urlStr = self.activeZipSourceURL;
    if ([urlStr.lowercaseString containsString:@"mediafire.com/file/"]) {
        [self resolveMediaFirePageURL:urlStr completion:^(NSString * _Nullable directUrl, NSString * _Nullable errMsg) {
            if (self.cancelled || self.finished) return;
            if (!directUrl.length) {
                [self retryOrFailZipWithMessage:errMsg ?: @"Could not resolve MediaFire direct download link."];
                return;
            }
            [self beginZipDownloadFromDirectURL:directUrl];
        }];
    } else {
        [self beginZipDownloadFromDirectURL:urlStr];
    }
}

- (void)resolveMediaFirePageURL:(NSString *)pageUrl completion:(void (^)(NSString * _Nullable directUrl, NSString * _Nullable errMsg))completion {
    NSURL *u = [NSURL URLWithString:pageUrl];
    if (!u) { completion(nil, @"Invalid MediaFire URL in app.json."); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:20.0];
    [req setValue:ZAGitHubBrowserUA forHTTPHeaderField:@"User-Agent"];
    [req setValue:@"text/html,application/xhtml+xml" forHTTPHeaderField:@"Accept"];

    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        (void)response;
        if (error || !data) {
            completion(nil, [NSString stringWithFormat:@"MediaFire request failed: %@", error.localizedDescription ?: @"no data"]);
            return;
        }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                      ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        if (!html.length) {
            completion(nil, @"Empty MediaFire response.");
            return;
        }
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"https://download\\d*\\.mediafire\\.com/[^\\s\"'<>]+"
                                                                            options:0
                                                                              error:nil];
        NSTextCheckingResult *m = [re firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
        if (!m || m.range.location == NSNotFound) {
            completion(nil, @"Cannot find direct download link on MediaFire page.");
            return;
        }
        NSString *direct = [html substringWithRange:m.range];
        completion(direct, nil);
    }];
    [task resume];
}

- (void)beginZipDownloadFromDirectURL:(NSString *)directUrl {
    if (self.cancelled || self.finished || !self.downloadSession) return;
    NSURL *u = [NSURL URLWithString:directUrl];
    if (!u) {
        [self finishSyncOK:NO message:[NSString stringWithFormat:@"Invalid download URL for %@", self.activeZipLabel]];
        return;
    }
    [self emitProgress:0.06 message:[NSString stringWithFormat:@"Downloading %@...", self.activeZipLabel]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:120.0];
    [req setValue:ZAGitHubBrowserUA forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDownloadTask *task = [self.downloadSession downloadTaskWithRequest:req];
    self.activeTask = task;
    [task resume];
}

- (void)retryOrFailZipWithMessage:(NSString *)message {
    if (self.cancelled || self.finished) {
        if (self.cancelled) [self finishSyncOK:NO message:@"Sync cancelled."];
        return;
    }
    self.activeTask = nil;
    if (self.currentAttempt < 3) {
        self.currentAttempt += 1;
        [self emitProgress:0.05 message:[NSString stringWithFormat:@"Retrying %@ (%lu/3)...", self.activeZipLabel ?: @"package", (unsigned long)self.currentAttempt]];
        NSOperationQueue *queue = self.downloadQueue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            if (queue) {
                [queue addOperationWithBlock:^{ [self startNextZipPackage]; }];
            } else {
                [self startNextZipPackage];
            }
        });
        return;
    }
    [self finishSyncOK:NO message:message];
}

- (BOOL)extractZipAtPath:(NSString *)zipPath toRootURL:(NSURL *)rootURL extractedCount:(NSUInteger *)outCount errorMessage:(NSString * __strong *)outErr {
    FILE *fp = std::fopen(zipPath.fileSystemRepresentation, "rb");
    if (!fp) {
        if (outErr) *outErr = @"Could not open downloaded ZIP archive.";
        return NO;
    }

    if (fseeko(fp, 0, SEEK_END) != 0) {
        std::fclose(fp);
        if (outErr) *outErr = @"Failed seeking downloaded ZIP archive.";
        return NO;
    }
    off_t fsize = ftello(fp);
    if (fsize < 22) {
        std::fclose(fp);
        if (outErr) *outErr = @"Downloaded file is not a valid ZIP archive (too small).";
        return NO;
    }

    const uint64_t fileSize = (uint64_t)fsize;
    const size_t tailSize = (size_t)MIN((uint64_t)(65536 + 22), fileSize);
    const uint64_t tailStart = fileSize - tailSize;
    std::vector<uint8_t> tail(tailSize);
    if (fseeko(fp, (off_t)tailStart, SEEK_SET) != 0 || std::fread(tail.data(), 1, tailSize, fp) != tailSize) {
        std::fclose(fp);
        if (outErr) *outErr = @"Failed reading ZIP end-of-central-directory.";
        return NO;
    }

    size_t eocdRel = tailSize;
    for (size_t i = tailSize - 22;; --i) {
        if (tail[i] == 0x50 && tail[i + 1] == 0x4B && tail[i + 2] == 0x05 && tail[i + 3] == 0x06) {
            eocdRel = i;
            break;
        }
        if (i == 0) break;
    }
    if (eocdRel == tailSize) {
        std::fclose(fp);
        if (outErr) *outErr = @"Downloaded file is not a ZIP archive (missing EOCD signature).";
        return NO;
    }

    uint64_t eocdAbs = tailStart + eocdRel;
    uint64_t cdCount = ZAU16(tail.data() + eocdRel + 10);
    uint64_t cdSize = ZAU32(tail.data() + eocdRel + 12);
    uint64_t cdOffset = ZAU32(tail.data() + eocdRel + 16);

    // Handle ZIP64 archives (>4 GB or >65535 files)
    if (cdCount == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
        if (eocdAbs >= 20) {
            uint8_t loc[20];
            if (fseeko(fp, (off_t)(eocdAbs - 20), SEEK_SET) == 0 && std::fread(loc, 1, 20, fp) == 20 &&
                ZAU32(loc) == 0x07064b50u) {
                uint64_t z64Off = ZAU64(loc + 8);
                uint8_t z64[56];
                if (z64Off + 56 <= fileSize && fseeko(fp, (off_t)z64Off, SEEK_SET) == 0 &&
                    std::fread(z64, 1, 56, fp) == 56 && ZAU32(z64) == 0x06064b50u) {
                    cdCount = ZAU64(z64 + 32);
                    cdSize = ZAU64(z64 + 40);
                    cdOffset = ZAU64(z64 + 48);
                }
            }
        }
    }

    if (cdSize == 0 || cdSize > 64ULL * 1024ULL * 1024ULL || cdOffset + cdSize > fileSize) {
        std::fclose(fp);
        if (outErr) *outErr = @"ZIP central directory is invalid or corrupted.";
        return NO;
    }

    std::vector<uint8_t> cd((size_t)cdSize);
    if (fseeko(fp, (off_t)cdOffset, SEEK_SET) != 0 || std::fread(cd.data(), 1, (size_t)cdSize, fp) != (size_t)cdSize) {
        std::fclose(fp);
        if (outErr) *outErr = @"Failed reading ZIP central directory.";
        return NO;
    }

    const size_t kChunk = 64 * 1024;
    std::vector<uint8_t> inBuf(kChunk);
    std::vector<uint8_t> outBuf(kChunk);
    NSFileManager *fm = NSFileManager.defaultManager;

    size_t pos = 0;
    NSUInteger extracted = 0;
    NSTimeInterval lastEmit = 0;

    for (uint64_t idx = 0; idx < cdCount; ++idx) {
        if (self.cancelled) {
            std::fclose(fp);
            if (outErr) *outErr = @"Extraction cancelled.";
            return NO;
        }
        if (pos + 46 > cd.size() || ZAU32(cd.data() + pos) != 0x02014b50u) {
            std::fclose(fp);
            if (outErr) *outErr = @"Corrupted ZIP central directory entry.";
            return NO;
        }

        uint16_t method = ZAU16(cd.data() + pos + 10);
        uint64_t compSize = ZAU32(cd.data() + pos + 20);
        uint64_t uncompSize = ZAU32(cd.data() + pos + 24);
        uint16_t nameLen = ZAU16(cd.data() + pos + 28);
        uint16_t extraLen = ZAU16(cd.data() + pos + 30);
        uint16_t commentLen = ZAU16(cd.data() + pos + 32);
        uint64_t localOffset = ZAU32(cd.data() + pos + 42);
        if (pos + 46 + nameLen + extraLen + commentLen > cd.size()) {
            std::fclose(fp);
            if (outErr) *outErr = @"Truncated ZIP entry header.";
            return NO;
        }

        // Parse ZIP64 extra field (0x0001) if needed
        if (uncompSize == 0xFFFFFFFF || compSize == 0xFFFFFFFF || localOffset == 0xFFFFFFFF) {
            size_t ep = pos + 46 + nameLen;
            size_t eEnd = ep + extraLen;
            while (ep + 4 <= eEnd) {
                uint16_t hdrId = ZAU16(cd.data() + ep);
                uint16_t dataSz = ZAU16(cd.data() + ep + 2);
                ep += 4;
                if (ep + dataSz > eEnd) break;
                if (hdrId == 0x0001) {
                    size_t zp = ep;
                    if (uncompSize == 0xFFFFFFFF && zp + 8 <= ep + dataSz) { uncompSize = ZAU64(cd.data() + zp); zp += 8; }
                    if (compSize == 0xFFFFFFFF && zp + 8 <= ep + dataSz) { compSize = ZAU64(cd.data() + zp); zp += 8; }
                    if (localOffset == 0xFFFFFFFF && zp + 8 <= ep + dataSz) { localOffset = ZAU64(cd.data() + zp); zp += 8; }
                    break;
                }
                ep += dataSz;
            }
        }

        NSString *rawName = [[NSString alloc] initWithBytes:(cd.data() + pos + 46) length:nameLen encoding:NSUTF8StringEncoding]
                         ?: [[NSString alloc] initWithBytes:(cd.data() + pos + 46) length:nameLen encoding:NSISOLatin1StringEncoding];
        pos += 46 + nameLen + extraLen + commentLen;

        @autoreleasepool {
            NSString *rel = ZANormalizeZipEntryPath(rawName ?: @"");
            if (!rel.length) continue;

            BOOL isDir = [rel hasSuffix:@"/"];
            if (isDir) rel = [rel substringToIndex:rel.length - 1];
            if (!rel.length || ![self isSafeRelativePath:rel]) continue;

            NSURL *destURL = [rootURL URLByAppendingPathComponent:rel];
            if (isDir) {
                [fm createDirectoryAtURL:destURL withIntermediateDirectories:YES attributes:nil error:nil];
                continue;
            }

            if (method != 0 && method != 8) {
                std::fclose(fp);
                if (outErr) *outErr = [NSString stringWithFormat:@"Unsupported ZIP compression method %u for %@", method, rel];
                return NO;
            }

            if (localOffset + 30 > fileSize) {
                std::fclose(fp);
                if (outErr) *outErr = @"Invalid ZIP local header offset.";
                return NO;
            }
            uint8_t lhdr[30];
            if (fseeko(fp, (off_t)localOffset, SEEK_SET) != 0 || std::fread(lhdr, 1, 30, fp) != 30 ||
                ZAU32(lhdr) != 0x04034b50u) {
                std::fclose(fp);
                if (outErr) *outErr = @"Corrupted ZIP local header.";
                return NO;
            }
            uint16_t lNameLen = ZAU16(lhdr + 26);
            uint16_t lExtraLen = ZAU16(lhdr + 28);
            uint64_t dataStart = localOffset + 30 + lNameLen + lExtraLen;
            if (dataStart + compSize > fileSize) {
                std::fclose(fp);
                if (outErr) *outErr = @"Truncated ZIP entry data.";
                return NO;
            }

            [fm createDirectoryAtURL:destURL.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            FILE *outFp = std::fopen(destURL.fileSystemRepresentation, "wb");
            if (!outFp) {
                std::fclose(fp);
                if (outErr) *outErr = [NSString stringWithFormat:@"Cannot write %@", rel];
                return NO;
            }

            if (fseeko(fp, (off_t)dataStart, SEEK_SET) != 0) {
                std::fclose(outFp);
                std::fclose(fp);
                if (outErr) *outErr = @"Failed seeking ZIP entry payload.";
                return NO;
            }

            BOOL entryOK = YES;
            if (method == 0) {
                uint64_t rem = compSize;
                while (rem > 0) {
                    size_t take = (size_t)MIN((uint64_t)kChunk, rem);
                    if (std::fread(inBuf.data(), 1, take, fp) != take ||
                        std::fwrite(inBuf.data(), 1, take, outFp) != take) {
                        entryOK = NO;
                        break;
                    }
                    rem -= take;
                }
            } else {
                z_stream zs{};
                if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
                    entryOK = NO;
                } else {
                    uint64_t rem = compSize;
                    int zrc = Z_OK;
                    while (zrc != Z_STREAM_END) {
                        if (zs.avail_in == 0) {
                            if (rem == 0) {
                                // Drain any buffered decompressed bytes left in zlib
                                zs.next_out = outBuf.data();
                                zs.avail_out = (uInt)kChunk;
                                zrc = inflate(&zs, Z_FINISH);
                                if (zrc != Z_OK && zrc != Z_STREAM_END && zrc != Z_BUF_ERROR) {
                                    entryOK = NO;
                                    break;
                                }
                                size_t have = kChunk - zs.avail_out;
                                if (have > 0 && std::fwrite(outBuf.data(), 1, have, outFp) != have) {
                                    entryOK = NO;
                                    break;
                                }
                                if (zrc == Z_BUF_ERROR && have == 0) break;
                                continue;
                            }
                            size_t take = (size_t)MIN((uint64_t)kChunk, rem);
                            if (std::fread(inBuf.data(), 1, take, fp) != take) {
                                entryOK = NO;
                                break;
                            }
                            rem -= take;
                            zs.next_in = inBuf.data();
                            zs.avail_in = (uInt)take;
                        }
                        do {
                            zs.next_out = outBuf.data();
                            zs.avail_out = (uInt)kChunk;
                            zrc = inflate(&zs, Z_NO_FLUSH);
                            if (zrc != Z_OK && zrc != Z_STREAM_END && zrc != Z_BUF_ERROR) {
                                entryOK = NO;
                                break;
                            }
                            size_t have = kChunk - zs.avail_out;
                            if (have > 0 && std::fwrite(outBuf.data(), 1, have, outFp) != have) {
                                entryOK = NO;
                                break;
                            }
                        } while (zs.avail_out == 0 && zrc == Z_OK);
                        if (!entryOK) break;
                    }
                    inflateEnd(&zs);
                }
            }

            std::fclose(outFp);
            if (!entryOK) {
                std::fclose(fp);
                if (outErr) *outErr = [NSString stringWithFormat:@"Failed extracting %@", rel];
                return NO;
            }

            extracted++;
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (now - lastEmit >= 0.15 || idx + 1 == cdCount) {
                lastEmit = now;
                double frac = (double)(idx + 1) / (double)MAX((uint64_t)1, cdCount);
                [self emitProgress:(0.72 + 0.26 * frac)
                           message:[NSString stringWithFormat:@"Extracting %@ (%llu/%llu)...",
                                    self.activeZipLabel ?: @"Game Data",
                                    (unsigned long long)(idx + 1),
                                    (unsigned long long)cdCount]];
            }
        }
    }

    std::fclose(fp);
    if (outCount) *outCount = extracted;
    return YES;
}

#pragma mark - Legacy Per-File API Manifest Flow

- (void)fetchManifestFromAPI:(NSURL *)apiBaseURL attempt:(NSUInteger)attempt {
    if (self.cancelled) {
        [self finishSyncOK:NO message:@"Sync cancelled."];
        return;
    }

    NSURL *manifestURL = [apiBaseURL URLByAppendingPathComponent:@"api/files"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:manifestURL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60.0];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.waitsForConnectivity = NO;
    cfg.timeoutIntervalForRequest = 15.0;
    cfg.timeoutIntervalForResource = 30.0;
    NSURLSession *manifestSession = [NSURLSession sessionWithConfiguration:cfg];

    NSURLSessionDataTask *task = [manifestSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        [manifestSession finishTasksAndInvalidate];
        if (self.cancelled) {
            [self finishSyncOK:NO message:@"Sync cancelled."];
            return;
        }
        if (error || !data) {
            if (attempt < 4) {
                [self emitProgress:0.0 message:[NSString stringWithFormat:@"Waiting for Local Network / API (retry %lu/4)...", (unsigned long)(attempt + 1)]];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    [self fetchManifestFromAPI:apiBaseURL attempt:attempt + 1];
                });
                return;
            }
            [self finishSyncOK:NO message:[NSString stringWithFormat:@"Manifest request failed: %@", error.localizedDescription ?: @"no response"]];
            return;
        }
        NSError *jsonError = nil;
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        NSDictionary *json = [parsed isKindOfClass:NSDictionary.class] ? (NSDictionary *)parsed : nil;
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            NSString *serverMessage = [json[@"message"] isKindOfClass:NSString.class] ? json[@"message"] : @"";
            NSString *message = serverMessage.length
                ? [NSString stringWithFormat:@"%@ (HTTP %ld)", serverMessage, (long)http.statusCode]
                : [NSString stringWithFormat:@"Manifest returned HTTP %ld.", (long)http.statusCode];
            [self finishSyncOK:NO message:message];
            return;
        }
        NSArray *files = json ? json[@"files"] : nil;
        NSNumber *ready = json ? (json[@"data_ready"] ?: json[@"ok"]) : nil;
        NSString *revision = [json[@"revision"] isKindOfClass:NSString.class] ? json[@"revision"] : @"";
        if (jsonError || ![files isKindOfClass:NSArray.class] || (ready && !ready.boolValue)) {
            NSString *serverMessage = [json[@"message"] isKindOfClass:NSString.class] ? json[@"message"] : @"invalid manifest or game data unavailable";
            [self finishSyncOK:NO message:serverMessage];
            return;
        }
        if (files.count == 0) {
            [self finishSyncOK:NO message:@"API manifest is empty. Check DATA_DIR on the API server."];
            return;
        }

        NSURL *root = ZonaAppleDataSync.gameDataDirectory;
        NSError *dirError = nil;
        [[NSFileManager defaultManager] createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&dirError];
        if (dirError) {
            [self finishSyncOK:NO message:dirError.localizedDescription];
            return;
        }

        [root setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [self scanAndStartDownloads:files root:root revision:revision];
        });
    }];
    [task resume];
}

- (void)scanAndStartDownloads:(NSArray *)files root:(NSURL *)root revision:(NSString *)revision {
    NSMutableArray<NSDictionary *> *pending = [NSMutableArray array];
    unsigned long long pendingBytes = 0;
    NSUInteger totalCount = files.count;

    for (NSUInteger i = 0; i < totalCount; ++i) {
        if (self.cancelled) {
            [self finishSyncOK:NO message:@"Sync cancelled."];
            return;
        }
        BOOL abortSync = NO;
        NSString *abortMessage = nil;
        @autoreleasepool {
            NSDictionary *entry = [files[i] isKindOfClass:NSDictionary.class] ? files[i] : @{};
            NSString *relative = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : @"";
            NSString *remoteText = [entry[@"url"] isKindOfClass:NSString.class] ? entry[@"url"] : @"";
            unsigned long long expectedSize = [entry[@"size"] isKindOfClass:NSNumber.class] ? [entry[@"size"] unsignedLongLongValue] : 0;
            NSString *expectedSHA = [entry[@"sha256"] isKindOfClass:NSString.class] ? [entry[@"sha256"] lowercaseString] : @"";

            if (![self isSafeRelativePath:relative] || remoteText.length == 0) {
                abortSync = YES;
                abortMessage = [NSString stringWithFormat:@"Invalid/unsafe manifest entry: %@", relative];
            } else {
                NSURL *remote = [NSURL URLWithString:remoteText];
                NSString *scheme = remote.scheme.lowercaseString;
                if (!remote || (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"])) {
                    abortSync = YES;
                    abortMessage = [NSString stringWithFormat:@"Unsupported URL scheme in manifest: %@", remoteText];
                } else {
                    if (i % 15 == 0 || i + 1 == totalCount) {
                        double checkPct = 0.05 * ((double)(i + 1) / (double)MAX((NSUInteger)1, totalCount));
                        [self emitProgress:checkPct message:[NSString stringWithFormat:@"Checking files (%lu/%lu)...", (unsigned long)(i + 1), (unsigned long)totalCount]];
                    }

                    NSURL *destination = [root URLByAppendingPathComponent:relative];
                    if (![self localFile:destination matchesSize:expectedSize sha256:expectedSHA]) {
                        [pending addObject:entry];
                        pendingBytes += MAX((unsigned long long)1, expectedSize);
                    }
                }
            }
        }
        if (abortSync) {
            [self finishSyncOK:NO message:abortMessage ?: @"Invalid manifest entry."];
            return;
        }
    }

    self.syncRoot = root;
    self.syncRevision = revision;
    self.totalManifestFiles = totalCount;
    self.pendingFiles = pending;
    self.pendingIndex = 0;
    self.currentAttempt = 1;
    self.totalBytesToDownload = MAX((unsigned long long)1, pendingBytes);
    self.completedBytes = 0;

    if (pending.count == 0) {
        [self finalizeSync];
        return;
    }

    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.URLCache = nil;
    config.timeoutIntervalForRequest = 30.0;
    config.timeoutIntervalForResource = 600.0;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.waitsForConnectivity = NO;

    NSOperationQueue *queue = [NSOperationQueue new];
    queue.name = @"com.reallife.datasync.download";
    queue.maxConcurrentOperationCount = 1;
    queue.qualityOfService = NSQualityOfServiceUserInitiated;
    self.downloadQueue = queue;
    self.downloadSession = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:queue];

    [queue addOperationWithBlock:^{
        [self startNextDownload];
    }];
}

- (void)startNextDownload {
    if (self.cancelled || self.finished) {
        if (self.cancelled) [self finishSyncOK:NO message:@"Sync cancelled."];
        return;
    }
    if (self.pendingIndex >= self.pendingFiles.count) {
        [self finalizeSync];
        return;
    }

    NSDictionary *entry = self.pendingFiles[self.pendingIndex];
    NSString *relative = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : @"";
    NSString *remoteText = [entry[@"url"] isKindOfClass:NSString.class] ? entry[@"url"] : @"";
    unsigned long long expectedSize = [entry[@"size"] isKindOfClass:NSNumber.class] ? [entry[@"size"] unsignedLongLongValue] : 0;
    NSString *expectedSHA = [entry[@"sha256"] isKindOfClass:NSString.class] ? [entry[@"sha256"] lowercaseString] : @"";

    self.currentRelativePath = relative;
    self.currentDestination = [self.syncRoot URLByAppendingPathComponent:relative];
    self.currentFileExpectedBytes = expectedSize;
    self.currentExpectedSHA = expectedSHA;

    NSURL *remote = [NSURL URLWithString:remoteText];
    if (!remote || !self.downloadSession) {
        [self finishSyncOK:NO message:[NSString stringWithFormat:@"Invalid download URL for %@", relative]];
        return;
    }

    double overall = 0.05 + 0.95 * ((double)self.completedBytes / (double)self.totalBytesToDownload);
    NSString *msg = [NSString stringWithFormat:@"Downloading %@ (%lu/%lu) • %@ / %@",
                     relative.lastPathComponent,
                     (unsigned long)(self.pendingIndex + 1),
                     (unsigned long)self.pendingFiles.count,
                     ZAFormatMB(self.completedBytes),
                     ZAFormatMB(self.totalBytesToDownload)];
    [self emitProgress:overall message:msg];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:remote cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:120.0];
    NSURLSessionDownloadTask *task = [self.downloadSession downloadTaskWithRequest:request];
    self.activeTask = task;
    [task resume];
}

- (void)retryOrFailWithMessage:(NSString *)message {
    if (self.cancelled || self.finished) {
        if (self.cancelled) [self finishSyncOK:NO message:@"Sync cancelled."];
        return;
    }
    self.activeTask = nil;
    if (self.currentAttempt < 3) {
        self.currentAttempt += 1;
        NSString *retryMsg = [NSString stringWithFormat:@"Retrying %@ (%lu/3)...", self.currentRelativePath.lastPathComponent ?: @"file", (unsigned long)self.currentAttempt];
        double overall = 0.05 + 0.95 * ((double)self.completedBytes / (double)self.totalBytesToDownload);
        [self emitProgress:overall message:retryMsg];
        NSOperationQueue *queue = self.downloadQueue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            if (queue) {
                [queue addOperationWithBlock:^{
                    [self startNextDownload];
                }];
            } else {
                [self startNextDownload];
            }
        });
        return;
    }
    [self finishSyncOK:NO message:message];
}

#pragma mark - NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    (void)session;
    (void)bytesWritten;
    if (self.cancelled || self.finished || downloadTask != self.activeTask) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.lastProgressEmit < 0.12 && totalBytesWritten < totalBytesExpectedToWrite) return;
    self.lastProgressEmit = now;

    unsigned long long written = totalBytesWritten > 0 ? (unsigned long long)totalBytesWritten : 0;

    if (self.zipPackageMode) {
        unsigned long long expected = totalBytesExpectedToWrite > 0
            ? (unsigned long long)totalBytesExpectedToWrite
            : self.activeZipExpectedSize;

        // Smoothed download speed (bytes/sec) and ETA
        if (self.lastSpeedTimestamp > 0 && now > self.lastSpeedTimestamp && written >= self.lastSpeedBytes) {
            double dt = now - self.lastSpeedTimestamp;
            double instSpeed = (double)(written - self.lastSpeedBytes) / dt;
            if (self.smoothedBytesPerSec <= 0.0) self.smoothedBytesPerSec = instSpeed;
            else self.smoothedBytesPerSec = 0.72 * self.smoothedBytesPerSec + 0.28 * instSpeed;
        }
        self.lastSpeedTimestamp = now;
        self.lastSpeedBytes = written;

        double frac = expected > 0 ? MIN(1.0, (double)written / (double)expected) : 0.25;
        double overall = 0.06 + 0.66 * frac;

        NSMutableString *msg = [NSMutableString stringWithFormat:@"Downloading %@", self.activeZipLabel ?: @"Game Data"];
        if (expected > 0) {
            [msg appendFormat:@" • %@ / %@", ZAFormatMB(written), ZAFormatMB(expected)];
        } else {
            [msg appendFormat:@" • %@", ZAFormatMB(written)];
        }
        if (self.smoothedBytesPerSec >= 1024.0) {
            double mbps = self.smoothedBytesPerSec / (1024.0 * 1024.0);
            [msg appendFormat:@" • %.1f MB/s", mbps];
            if (expected > written) {
                NSString *eta = ZAFormatETA((double)(expected - written) / self.smoothedBytesPerSec);
                if (eta.length) [msg appendFormat:@" • ETA %@", eta];
            }
        }
        [self emitProgress:overall message:msg];
        return;
    }

    unsigned long long totalNow = MIN(self.totalBytesToDownload, self.completedBytes + written);
    double overall = 0.05 + 0.95 * ((double)totalNow / (double)self.totalBytesToDownload);
    NSString *msg = [NSString stringWithFormat:@"Downloading %@ (%lu/%lu) • %@ / %@",
                     self.currentRelativePath.lastPathComponent ?: @"file",
                     (unsigned long)(self.pendingIndex + 1),
                     (unsigned long)self.pendingFiles.count,
                     ZAFormatMB(totalNow),
                     ZAFormatMB(self.totalBytesToDownload)];
    [self emitProgress:overall message:msg];
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    (void)session;
    if (self.cancelled || self.finished || downloadTask != self.activeTask) return;

    @autoreleasepool {
        NSHTTPURLResponse *http = [downloadTask.response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)downloadTask.response : nil;
        if (self.zipPackageMode) {
            if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
                [self clearResumeDataForKind:self.activeZipKind];
                [self retryOrFailZipWithMessage:[NSString stringWithFormat:@"HTTP %ld downloading %@", (long)http.statusCode, self.activeZipLabel]];
                return;
            }
            if (!location) {
                [self clearResumeDataForKind:self.activeZipKind];
                [self retryOrFailZipWithMessage:@"Missing downloaded ZIP temp file."];
                return;
            }
            NSFileManager *fm = NSFileManager.defaultManager;
            NSURL *stagingZip = [self.syncRoot URLByAppendingPathComponent:@".za-package.zip"];
            [fm removeItemAtURL:stagingZip error:nil];
            NSError *mvErr = nil;
            [fm moveItemAtURL:location toURL:stagingZip error:&mvErr];
            if (mvErr) {
                [self retryOrFailZipWithMessage:[NSString stringWithFormat:@"Could not stage archive: %@", mvErr.localizedDescription]];
                return;
            }

            // Verify downloaded ZIP size and optional SHA-256 before extracting
            [self emitProgress:0.70 message:[NSString stringWithFormat:@"Verifying %@...", self.activeZipLabel ?: @"Game Data"]];
            if (self.activeZipExpectedSize > 0) {
                NSDictionary *attrs = [fm attributesOfItemAtPath:stagingZip.path error:nil];
                unsigned long long actualSize = [attrs[NSFileSize] unsignedLongLongValue];
                if (actualSize != self.activeZipExpectedSize) {
                    [fm removeItemAtURL:stagingZip error:nil];
                    [self clearResumeDataForKind:self.activeZipKind];
                    [self retryOrFailZipWithMessage:[NSString stringWithFormat:@"Size mismatch for %@ (got %@, expected %@).",
                                                     self.activeZipLabel, ZAFormatMB(actualSize), ZAFormatMB(self.activeZipExpectedSize)]];
                    return;
                }
            }
            if (self.activeZipSHA.length == 64) {
                NSString *actualSha = [[self sha256:stagingZip] lowercaseString];
                if (![actualSha isEqualToString:self.activeZipSHA]) {
                    [fm removeItemAtURL:stagingZip error:nil];
                    [self clearResumeDataForKind:self.activeZipKind];
                    [self retryOrFailZipWithMessage:[NSString stringWithFormat:@"SHA-256 verification failed for %@.", self.activeZipLabel]];
                    return;
                }
            }

            [self emitProgress:0.72 message:[NSString stringWithFormat:@"Extracting %@...", self.activeZipLabel ?: @"Game Data"]];
            NSUInteger extractedCount = 0;
            NSString *extractErr = nil;
            BOOL ok = [self extractZipAtPath:stagingZip.path toRootURL:self.syncRoot extractedCount:&extractedCount errorMessage:&extractErr];
            [fm removeItemAtURL:stagingZip error:nil];
            if (!ok) {
                [self clearResumeDataForKind:self.activeZipKind];
                [self retryOrFailZipWithMessage:extractErr ?: @"ZIP extraction failed."];
                return;
            }

            if (self.activeZipSentinel.length && ![ZonaApplePathRedirect hasRelativeFile:self.activeZipSentinel]) {
                [self clearResumeDataForKind:self.activeZipKind];
                [self retryOrFailZipWithMessage:[NSString stringWithFormat:@"%@ extracted, but expected file %@ is missing.",
                                                 self.activeZipLabel, self.activeZipSentinel]];
                return;
            }

            // Package succeeded: clear resume state, refresh gta.dat / outfit catalogs, and commit marker per package
            // so a subsequent mod failure never forces re-downloading the base package.
            [self clearResumeDataForKind:self.activeZipKind];
            self.totalManifestFiles += extractedCount;
            [ZonaApplePathRedirect refreshInstalledGameData];
            [self commitMarkerFieldForKind:self.activeZipKind version:self.activeZipVersion];

            self.activeTask = nil;
            self.pendingZipIndex += 1;
            self.currentAttempt = 1;
            [self startNextZipPackage];
            return;
        }

        if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            [self retryOrFailWithMessage:[NSString stringWithFormat:@"HTTP %ld on %@", (long)http.statusCode, self.currentRelativePath]];
            return;
        }

        if (!location || !self.currentDestination) {
            [self retryOrFailWithMessage:[NSString stringWithFormat:@"Missing temporary download file for %@", self.currentRelativePath]];
            return;
        }

        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *parentDir = self.currentDestination.URLByDeletingLastPathComponent;
        NSError *mkdirError = nil;
        [fm createDirectoryAtURL:parentDir withIntermediateDirectories:YES attributes:nil error:&mkdirError];
        if (mkdirError) {
            [self finishSyncOK:NO message:mkdirError.localizedDescription];
            return;
        }

        NSURL *staging = [parentDir URLByAppendingPathComponent:[self.currentDestination.lastPathComponent stringByAppendingString:@".za-download"]];
        [fm removeItemAtURL:staging error:nil];
        NSError *moveError = nil;
        [fm moveItemAtURL:location toURL:staging error:&moveError];
        if (moveError || ![self localFile:staging matchesSize:self.currentFileExpectedBytes sha256:self.currentExpectedSHA]) {
            [fm removeItemAtURL:staging error:nil];
            [self retryOrFailWithMessage:[NSString stringWithFormat:@"SHA-256/size verification failed on %@", self.currentRelativePath]];
            return;
        }

        [fm removeItemAtURL:self.currentDestination error:nil];
        NSError *commitError = nil;
        [fm moveItemAtURL:staging toURL:self.currentDestination error:&commitError];
        if (commitError) {
            [fm removeItemAtURL:staging error:nil];
            [self finishSyncOK:NO message:[NSString stringWithFormat:@"Failed installing %@: %@", self.currentRelativePath, commitError.localizedDescription]];
            return;
        }

        self.activeTask = nil;
        self.completedBytes += MAX((unsigned long long)1, self.currentFileExpectedBytes);
        self.pendingIndex += 1;
        self.currentAttempt = 1;
        [self startNextDownload];
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)session;
    if (!error || self.cancelled || self.finished || task != self.activeTask) return;
    if (self.zipPackageMode) {
        NSData *resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData];
        if (resumeData.length && self.activeZipKind.length) {
            [self saveResumeData:resumeData
                         forKind:self.activeZipKind
                       sourceURL:self.activeZipSourceURL
                         version:self.activeZipVersion];
        } else if (self.activeZipUsedResume) {
            // Stale resume link (e.g. expired MediaFire URL): discard so retry resolves a fresh URL.
            [self clearResumeDataForKind:self.activeZipKind];
        }
        [self retryOrFailZipWithMessage:[NSString stringWithFormat:@"Failed downloading %@: %@", self.activeZipLabel ?: @"package", error.localizedDescription]];
        return;
    }
    [self retryOrFailWithMessage:[NSString stringWithFormat:@"Failed downloading %@: %@", self.currentRelativePath, error.localizedDescription]];
}

#pragma mark - Finalize & Helpers

- (void)finalizeSync {
    [ZonaApplePathRedirect refreshInstalledGameData];
    dispatch_async(dispatch_get_main_queue(), ^{
        zonaapple::OutfitSystemIOS::shared().reloadCatalogs();
    });

    if (![ZonaAppleDataSync isGameDataReady]) {
        [self finishSyncOK:NO message:[NSString stringWithFormat:@"Download finished, but %@", ZonaAppleDataSync.gameDataDiagnostic]];
        return;
    }

    NSMutableDictionary *marker = [[ZonaAppleDataSync installedMarkerDict] mutableCopy];
    if (self.syncRevision.length) marker[@"revision"] = self.syncRevision;
    if (self.syncModRevision.length) marker[@"mod_version"] = self.syncModRevision;
    marker[@"files"] = @(self.totalManifestFiles);
    marker[@"verified_at"] = @((long long)[NSDate.date timeIntervalSince1970]);
    marker[@"runtime"] = @"RealLifeRoleplay-iOS";
    NSData *markerData = [NSJSONSerialization dataWithJSONObject:marker options:0 error:nil];
    if (markerData) {
        [markerData writeToURL:[self.syncRoot URLByAppendingPathComponent:@".zonaapple_ready.json"] options:NSDataWritingAtomic error:nil];
    }

    [self emitProgress:1.0 message:[NSString stringWithFormat:@"Game data ready (%lu files verified).", (unsigned long)self.totalManifestFiles]];
    [self finishSyncOK:YES message:[NSString stringWithFormat:@"GTA iOS + SA-MP data ready: %lu file(s).", (unsigned long)self.totalManifestFiles]];
}

- (BOOL)isSafeRelativePath:(NSString *)path {
    if (path.length == 0 || [path hasPrefix:@"/"] || [path containsString:@"\\"] || [path containsString:@"\0"]) return NO;
    for (NSString *part in path.pathComponents) if ([part isEqualToString:@".."] || [part isEqualToString:@"."]) return NO;
    return YES;
}

- (BOOL)localFile:(NSURL *)url matchesSize:(unsigned long long)size sha256:(NSString *)sha {
    if (!url.path.length) return NO;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:url.path error:nil];
    if (!attrs) return NO;
    if (size > 0 && [attrs[NSFileSize] unsignedLongLongValue] != size) return NO;
    if (sha.length == 64) return [[[self sha256:url] lowercaseString] isEqualToString:sha];
    return YES;
}

- (NSString *)sha256:(NSURL *)url {
    if (!url) return @"";
    NSInputStream *stream = [NSInputStream inputStreamWithURL:url];
    if (!stream) return @"";

    const NSUInteger bufferSize = 64 * 1024;
    uint8_t *buffer = (uint8_t *)malloc(bufferSize);
    if (!buffer) return @"";

    [stream open];
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    NSInteger count = 0;
    while ((count = [stream read:buffer maxLength:bufferSize]) > 0) {
        CC_SHA256_Update(&ctx, buffer, (CC_LONG)count);
    }
    [stream close];
    free(buffer);

    if (count < 0) return @"";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *result = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) [result appendFormat:@"%02x", digest[i]];
    return result;
}

- (void)emitProgress:(double)value message:(NSString *)message {
    ZADataProgress block = self.activeProgress;
    if (!block) return;
    double clamped = MAX(0.0, MIN(1.0, value));
    dispatch_async(dispatch_get_main_queue(), ^{ block(clamped, message); });
}

- (void)finishSyncOK:(BOOL)ok message:(NSString *)message {
    if (self.finished) return;
    self.finished = YES;
    self.activeTask = nil;
    [self.downloadSession finishTasksAndInvalidate];
    self.downloadSession = nil;
    self.downloadQueue = nil;
    [self endSyncBackgroundTask];
    ZADataCompletion block = self.activeCompletion;
    self.activeProgress = nil;
    self.activeCompletion = nil;
    if (!block) return;
    dispatch_async(dispatch_get_main_queue(), ^{ block(ok, message); });
}

@end
