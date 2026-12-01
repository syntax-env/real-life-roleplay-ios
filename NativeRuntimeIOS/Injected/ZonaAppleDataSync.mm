#import "ZonaAppleDataSync.h"
#import "ZonaApplePathRedirect.h"
#import <CommonCrypto/CommonDigest.h>

@implementation ZonaAppleDataSync

+ (NSURL *)gameDataDirectory { return ZonaApplePathRedirect.gameDataDirectory; }
+ (BOOL)isGameDataReady { return ZonaApplePathRedirect.hasMinimumGameData; }
+ (NSString *)gameDataDiagnostic { return ZonaApplePathRedirect.diagnosticSummary; }

- (void)syncFromAPI:(NSURL *)apiBaseURL progress:(ZADataProgress)progress completion:(ZADataCompletion)completion {
    NSURL *manifestURL = [apiBaseURL URLByAppendingPathComponent:@"api/files"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:manifestURL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:180.0];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data) {
            [self finish:completion ok:NO message:[NSString stringWithFormat:@"Manifest request failed: %@", error.localizedDescription ?: @"no response"]];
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
            [self finish:completion ok:NO message:message];
            return;
        }
        NSArray *files = json ? json[@"files"] : nil;
        NSNumber *ready = json ? (json[@"data_ready"] ?: json[@"ok"]) : nil;
        NSString *revision = [json[@"revision"] isKindOfClass:NSString.class] ? json[@"revision"] : @"";
        if (jsonError || ![files isKindOfClass:NSArray.class] || (ready && !ready.boolValue)) {
            NSString *serverMessage = [json[@"message"] isKindOfClass:NSString.class] ? json[@"message"] : @"invalid manifest or game data unavailable";
            [self finish:completion ok:NO message:serverMessage];
            return;
        }
        if (files.count == 0) {
            [self finish:completion ok:NO message:@"API manifest is empty. Check DATA_DIR on the API server."];
            return;
        }

        NSURL *root = ZonaAppleDataSync.gameDataDirectory;
        NSError *dirError = nil;
        [[NSFileManager defaultManager] createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&dirError];
        if (dirError) {
            [self finish:completion ok:NO message:dirError.localizedDescription];
            return;
        }
        [self syncFiles:files index:0 root:root revision:revision progress:progress completion:completion];
    }];
    [task resume];
}

- (void)syncFiles:(NSArray *)files index:(NSUInteger)index root:(NSURL *)root revision:(NSString *)revision progress:(ZADataProgress)progress completion:(ZADataCompletion)completion {
    if (index >= files.count) {
        if (![ZonaAppleDataSync isGameDataReady]) {
            [self finish:completion ok:NO message:[NSString stringWithFormat:@"Download finished, but %@", ZonaAppleDataSync.gameDataDiagnostic]];
            return;
        }

        NSDictionary *marker = @{
            @"revision": revision ?: @"",
            @"files": @(files.count),
            @"verified_at": @((long long)[NSDate.date timeIntervalSince1970]),
            @"runtime": @"RealLifeRoleplay-iOS"
        };
        NSData *markerData = [NSJSONSerialization dataWithJSONObject:marker options:0 error:nil];
        if (markerData) [markerData writeToURL:[root URLByAppendingPathComponent:@".zonaapple_ready.json"] options:NSDataWritingAtomic error:nil];

        [self finish:completion ok:YES message:[NSString stringWithFormat:@"GTA iOS + SA-MP data ready: %lu file(s).", (unsigned long)files.count]];
        return;
    }

    NSDictionary *entry = [files[index] isKindOfClass:NSDictionary.class] ? files[index] : @{};
    NSString *relative = [entry[@"path"] isKindOfClass:NSString.class] ? entry[@"path"] : @"";
    NSString *remoteText = [entry[@"url"] isKindOfClass:NSString.class] ? entry[@"url"] : @"";
    NSNumber *expectedSize = [entry[@"size"] isKindOfClass:NSNumber.class] ? entry[@"size"] : @0;
    NSString *expectedSHA = [entry[@"sha256"] isKindOfClass:NSString.class] ? [entry[@"sha256"] lowercaseString] : @"";

    if (![self isSafeRelativePath:relative] || remoteText.length == 0) {
        [self finish:completion ok:NO message:[NSString stringWithFormat:@"Invalid/unsafe manifest entry: %@", relative]];
        return;
    }

    NSURL *destination = [root URLByAppendingPathComponent:relative];
    if ([self localFile:destination matchesSize:expectedSize.unsignedLongLongValue sha256:expectedSHA]) {
        [self emit:progress value:(double)(index + 1) / (double)files.count message:[NSString stringWithFormat:@"OK %@", relative]];
        [self syncFiles:files index:index + 1 root:root revision:revision progress:progress completion:completion];
        return;
    }

    NSURL *remote = [NSURL URLWithString:remoteText];
    NSString *scheme = remote.scheme.lowercaseString;
    if (!remote || (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"])) {
        [self finish:completion ok:NO message:[NSString stringWithFormat:@"Unsupported URL scheme in manifest: %@", remoteText]];
        return;
    }
    [self emit:progress value:(double)index / (double)files.count message:[NSString stringWithFormat:@"Downloading %@", relative]];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:remote cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:900.0];
    NSURLSessionDownloadTask *download = [[NSURLSession sharedSession] downloadTaskWithRequest:request completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        if (error || !location) {
            [self finish:completion ok:NO message:[NSString stringWithFormat:@"Failed downloading %@: %@", relative, error.localizedDescription ?: @"no file"]];
            return;
        }
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
            [self finish:completion ok:NO message:[NSString stringWithFormat:@"HTTP %ld on %@", (long)http.statusCode, relative]];
            return;
        }

        NSFileManager *fm = NSFileManager.defaultManager;
        NSError *mkdirError = nil;
        [fm createDirectoryAtURL:destination.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&mkdirError];
        if (mkdirError) { [self finish:completion ok:NO message:mkdirError.localizedDescription]; return; }

        NSURL *staging = [destination.URLByDeletingLastPathComponent URLByAppendingPathComponent:[destination.lastPathComponent stringByAppendingString:@".za-download"]];
        [fm removeItemAtURL:staging error:nil];
        NSError *moveError = nil;
        [fm moveItemAtURL:location toURL:staging error:&moveError];
        if (moveError || ![self localFile:staging matchesSize:expectedSize.unsignedLongLongValue sha256:expectedSHA]) {
            [fm removeItemAtURL:staging error:nil];
            [self finish:completion ok:NO message:[NSString stringWithFormat:@"SHA-256/size verification failed on %@", relative]];
            return;
        }

        [fm removeItemAtURL:destination error:nil];
        NSError *commitError = nil;
        [fm moveItemAtURL:staging toURL:destination error:&commitError];
        if (commitError) {
            [fm removeItemAtURL:staging error:nil];
            [self finish:completion ok:NO message:[NSString stringWithFormat:@"Failed installing %@: %@", relative, commitError.localizedDescription]];
            return;
        }

        [self emit:progress value:(double)(index + 1) / (double)files.count message:[NSString stringWithFormat:@"OK %@", relative]];
        [self syncFiles:files index:index + 1 root:root revision:revision progress:progress completion:completion];
    }];
    [download resume];
}

- (BOOL)isSafeRelativePath:(NSString *)path {
    if (path.length == 0 || [path hasPrefix:@"/"] || [path containsString:@"\\"] || [path containsString:@"\0"]) return NO;
    for (NSString *part in path.pathComponents) if ([part isEqualToString:@".."] || [part isEqualToString:@"."]) return NO;
    return YES;
}

- (BOOL)localFile:(NSURL *)url matchesSize:(unsigned long long)size sha256:(NSString *)sha {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:url.path error:nil];
    if (!attrs) return NO;
    if (size > 0 && [attrs[NSFileSize] unsignedLongLongValue] != size) return NO;
    if (sha.length == 64) return [[[self sha256:url] lowercaseString] isEqualToString:sha];
    return YES;
}

- (NSString *)sha256:(NSURL *)url {
    NSInputStream *stream = [NSInputStream inputStreamWithURL:url];
    if (!stream) return @"";
    [stream open];
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t buffer[1024 * 1024];
    NSInteger count = 0;
    while ((count = [stream read:buffer maxLength:sizeof(buffer)]) > 0) CC_SHA256_Update(&ctx, buffer, (CC_LONG)count);
    [stream close];
    if (count < 0) return @"";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    NSMutableString *result = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) [result appendFormat:@"%02x", digest[i]];
    return result;
}

- (void)emit:(ZADataProgress)block value:(double)value message:(NSString *)message {
    if (!block) return;
    dispatch_async(dispatch_get_main_queue(), ^{ block(value, message); });
}

- (void)finish:(ZADataCompletion)block ok:(BOOL)ok message:(NSString *)message {
    if (!block) return;
    dispatch_async(dispatch_get_main_queue(), ^{ block(ok, message); });
}

@end
