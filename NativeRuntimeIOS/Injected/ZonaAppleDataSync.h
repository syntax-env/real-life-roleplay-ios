#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^ZADataProgress)(double progress, NSString *message);
typedef void (^ZADataCompletion)(BOOL success, NSString *message);
typedef void (^ZAUpdateCheckCompletion)(BOOL needsUpdate, NSString * _Nullable remoteRevision, NSString *summary);
typedef void (^ZAUpdateInspectCompletion)(BOOL needsUpdate, unsigned long long downloadBytes, NSString * _Nullable remoteRevision, NSString *summary);

@interface ZonaAppleDataSync : NSObject
+ (NSURL *)gameDataDirectory;
+ (BOOL)isGameDataReady;
+ (NSString *)gameDataDiagnostic;
+ (nullable NSString *)installedRevision;
+ (nullable NSString *)installedModRevision;
+ (void)clearInstalledMarkers;
+ (BOOL)hasNewerAppVersion:(NSString * _Nullable * _Nullable)outRemoteVersion
                    ipaURL:(NSURL * _Nullable * _Nullable)outURL
                 changelog:(NSString * _Nullable * _Nullable)outChangelog
               forceUpdate:(BOOL * _Nullable)outForce;
- (void)checkUpdateAvailableFromAPI:(NSURL *)apiBaseURL completion:(ZAUpdateCheckCompletion)completion;
- (void)inspectUpdateFromAPI:(NSURL *)apiBaseURL completion:(ZAUpdateInspectCompletion)completion;
- (void)syncFromAPI:(NSURL *)apiBaseURL progress:(ZADataProgress)progress completion:(ZADataCompletion)completion;
- (void)syncFromAPI:(NSURL *)apiBaseURL forceRedownload:(BOOL)forceRedownload progress:(ZADataProgress)progress completion:(ZADataCompletion)completion;
- (void)cancelSync;
@end

NS_ASSUME_NONNULL_END
