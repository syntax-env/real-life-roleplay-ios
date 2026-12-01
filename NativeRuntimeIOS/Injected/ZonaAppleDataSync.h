#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^ZADataProgress)(double progress, NSString *message);
typedef void (^ZADataCompletion)(BOOL success, NSString *message);
typedef void (^ZAUpdateCheckCompletion)(BOOL needsUpdate, NSString * _Nullable remoteRevision, NSString *summary);

@interface ZonaAppleDataSync : NSObject
+ (NSURL *)gameDataDirectory;
+ (BOOL)isGameDataReady;
+ (NSString *)gameDataDiagnostic;
+ (nullable NSString *)installedRevision;
- (void)checkUpdateAvailableFromAPI:(NSURL *)apiBaseURL completion:(ZAUpdateCheckCompletion)completion;
- (void)syncFromAPI:(NSURL *)apiBaseURL progress:(ZADataProgress)progress completion:(ZADataCompletion)completion;
- (void)cancelSync;
@end

NS_ASSUME_NONNULL_END
