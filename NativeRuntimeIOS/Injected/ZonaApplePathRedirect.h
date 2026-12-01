#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ZonaApplePathRedirect : NSObject
+ (NSURL *)gameDataDirectory;
+ (nullable NSString *)redirectedPathForPath:(const char *)path;
+ (BOOL)hasMinimumGameData;
+ (NSString *)diagnosticSummary;
@end

NS_ASSUME_NONNULL_END
