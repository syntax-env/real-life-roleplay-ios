#import "ZonaAppleDataSync.h"
#import "ZonaApplePathRedirect.h"
#import <CommonCrypto/CommonDigest.h>
#include <stdlib.h>

static NSString *ZAFormatMB(unsigned long long bytes) {
    return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
}

@interface ZonaAppleDataSync () <NSURLSessionDownloadDelegate>
@property(nonatomic, strong) NSURLSession *downloadSession;
@property(nonatomic, strong) NSOperationQueue *downloadQueue;
@property(nonatomic, strong) NSURLSessionDownloadTask *activeTask;
@property(nonatomic, copy) ZADataProgress activeProgress;
@property(nonatomic, copy) ZADataCompletion activeCompletion;
@property(nonatomic, strong) NSArray<NSDictionary *> *pendingFiles;
@property(nonatomic, assign) NSUInteger totalManifestFiles;
@property(nonatomic, assign) NSUInteger pendingIndex;
@property(nonatomic, assign) NSUInteger currentAttempt;
@property(nonatomic, strong) NSURL *syncRoot;
@property(nonatomic, copy) NSString *syncRevision;
@property(nonatomic, assign) unsigned long long totalBytesToDownload;
@property(nonatomic, assign) unsigned long long completedBytes;
@property(nonatomic, assign) unsigned long long currentFileExpectedBytes;
@property(nonatomic, copy) NSString *currentRelativePath;
@property(nonatomic, strong) NSURL *currentDestination;
@property(nonatomic, copy) NSString *currentExpectedSHA;
@property(nonatomic, assign) BOOL cancelled;
@property(nonatomic, assign) BOOL finished;
@property(nonatomic, assign) NSTimeInterval lastProgressEmit;
@end

@implementation ZonaAppleDataSync

+ (NSURL *)gameDataDirectory { return ZonaApplePathRedirect.gameDataDirectory; }
+ (BOOL)isGameDataReady { return ZonaApplePathRedirect.hasMinimumGameData; }
+ (NSString *)gameDataDiagnostic { return ZonaApplePathRedirect.diagnosticSummary; }

+ (nullable NSString *)installedRevision {
    NSURL *markerURL = [self.gameDataDirectory URLByAppendingPathComponent:@".zonaapple_ready.json"];
    NSData *data = [NSData dataWithContentsOfURL:markerURL];
    if (!data) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:NSDictionary.class]) return nil;
    NSString *rev = [json[@"revision"] isKindOfClass:NSString.class] ? json[@"revision"] : nil;
    return rev.length ? rev : nil;
}

- (void)checkUpdateAvailableFromAPI:(NSURL *)apiBaseURL completion:(ZAUpdateCheckCompletion)completion {
    if (!completion) return;
    if (![ZonaAppleDataSync isGameDataReady]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(YES, nil, @"Game data not installed yet. Downloading from API...");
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
                completion(NO, nil, @"API unreachable; using verified local game data.");
            });
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, nil, @"Using verified local game data.");
            });
            return;
        }
        id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary *json = [parsed isKindOfClass:NSDictionary.class] ? (NSDictionary *)parsed : nil;
        NSString *remoteRev = [json[@"revision"] isKindOfClass:NSString.class] ? json[@"revision"] : @"";
        BOOL dataReady = [json[@"data_ready"] respondsToSelector:@selector(boolValue)] ? [json[@"data_ready"] boolValue] : YES;
        if (!dataReady || remoteRev.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, nil, @"Using verified local game data.");
            });
            return;
        }
        BOOL needsUpdate = (localRev.length == 0) || ![localRev isEqualToString:remoteRev];
        NSString *msg = needsUpdate ? @"Game data update available. Syncing changed files..." : @"Game data is up to date.";
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(needsUpdate, remoteRev, msg);
        });
    }];
    [task resume];
}

- (void)cancelSync {
    self.cancelled = YES;
    self.activeTask = nil;
    [self.downloadSession invalidateAndCancel];
    self.downloadSession = nil;
    self.downloadQueue = nil;
}

- (void)syncFromAPI:(NSURL *)apiBaseURL progress:(ZADataProgress)progress completion:(ZADataCompletion)completion {
    [self cancelSync];
    self.cancelled = NO;
    self.finished = NO;
    self.activeProgress = progress;
    self.activeCompletion = completion;
    self.lastProgressEmit = 0;

    [self emitProgress:0.0 message:@"Connecting to update API..."];
    [self fetchManifestFromAPI:apiBaseURL attempt:1];
}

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
            // On iOS 14+, the first LAN request triggers the Local Network permission prompt and
            // immediately fails with CannotConnectToHost / EHOSTUNREACH until the user taps Allow.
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

        // Exclude downloaded game data from iCloud backup.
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
    if (self.cancelled || self.finished || downloadTask != self.activeTask) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.lastProgressEmit < 0.12 && totalBytesWritten < totalBytesExpectedToWrite) return;
    self.lastProgressEmit = now;

    unsigned long long currentWritten = totalBytesWritten > 0 ? (unsigned long long)totalBytesWritten : 0;
    unsigned long long totalNow = MIN(self.totalBytesToDownload, self.completedBytes + currentWritten);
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
    if (self.cancelled || self.finished || downloadTask != self.activeTask) return;

    @autoreleasepool {
        NSHTTPURLResponse *http = [downloadTask.response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)downloadTask.response : nil;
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
    if (!error || self.cancelled || self.finished || task != self.activeTask) return;
    [self retryOrFailWithMessage:[NSString stringWithFormat:@"Failed downloading %@: %@", self.currentRelativePath, error.localizedDescription]];
}

#pragma mark - Finalize & Helpers

- (void)finalizeSync {
    if (![ZonaAppleDataSync isGameDataReady]) {
        [self finishSyncOK:NO message:[NSString stringWithFormat:@"Download finished, but %@", ZonaAppleDataSync.gameDataDiagnostic]];
        return;
    }

    NSDictionary *marker = @{
        @"revision": self.syncRevision ?: @"",
        @"files": @(self.totalManifestFiles),
        @"verified_at": @((long long)[NSDate.date timeIntervalSince1970]),
        @"runtime": @"RealLifeRoleplay-iOS"
    };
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

    // Heap-allocate a 64 KB buffer: iOS background/NSURLSession threads only have a 512 KB stack,
    // so a 1 MB stack array causes an instant EXC_BAD_ACCESS stack overflow on the first file.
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
    ZADataCompletion block = self.activeCompletion;
    self.activeProgress = nil;
    self.activeCompletion = nil;
    if (!block) return;
    dispatch_async(dispatch_get_main_queue(), ^{ block(ok, message); });
}

@end
