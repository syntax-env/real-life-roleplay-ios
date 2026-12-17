#import <Foundation/Foundation.h>
#include <stddef.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif
// Async-signal-safe summary of the most recent game file opens/misses for crash diagnostics.
void ZACopyRecentFileLog(char *buf, size_t size);
// Game data directory path (Documents/gamedata/) for C hooks that can't call ObjC.
const char *ZAGetGameDataDirectoryPath(void);
#ifdef __cplusplus
}
#endif

@interface ZonaApplePathRedirect : NSObject
+ (void)activateRedirect;
+ (NSURL *)gameDataDirectory;
+ (nullable NSString *)redirectedPathForPath:(const char *)path;
+ (BOOL)hasMinimumGameData;
+ (BOOL)hasRelativeFile:(NSString *)relativePath;
+ (void)refreshInstalledGameData;
+ (NSString *)diagnosticSummary;
@end

NS_ASSUME_NONNULL_END
