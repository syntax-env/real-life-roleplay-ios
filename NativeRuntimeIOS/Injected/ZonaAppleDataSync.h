#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^ZADataProgress)(double progress, NSString *message);
typedef void (^ZADataCompletion)(BOOL success, NSString *message);

@interface ZonaAppleDataSync : NSObject
+ (NSURL *)gameDataDirectory;
+ (BOOL)isGameDataReady;
+ (NSString *)gameDataDiagnostic;
- (void)syncFromAPI:(NSURL *)apiBaseURL progress:(ZADataProgress)progress completion:(ZADataCompletion)completion;
@end

NS_ASSUME_NONNULL_END
