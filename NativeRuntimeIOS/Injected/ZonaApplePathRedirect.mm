#import "ZonaApplePathRedirect.h"

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <stdarg.h>
#import <sys/stat.h>
#import <unistd.h>

namespace {

static thread_local bool gZAInRedirect = false;

struct ZAGuard {
    bool active;
    ZAGuard() : active(!gZAInRedirect) { if (active) gZAInRedirect = true; }
    ~ZAGuard() { if (active) gZAInRedirect = false; }
};

static NSArray<NSArray<NSString *> *> *ZARequiredAssetGroups(void) {
    return @[
        @[@"texdb/gta3/gta3.img", @"texdb/gta3.img", @"gta3.img"],
        @[@"data/default.dat"],
        @[@"data/gta.dat"],
        @[@"data/script/script.img"],
        @[@"anim/anim.img"],
        @[@"models/effects.fxp"],
        @[@"texdb/gta_int/gta_int.img", @"texdb/gta_int.img", @"models/gta_int.img"],
        @[@"audio/config/soundinf.dat", @"config/soundinf.dat"],
        @[@"audio/streams/cutscene.osw", @"streams/cutscene.osw"],
        @[@"audio/sfx/genrl.osw"],
        @[@"text/american.gxt"],
        @[@"SAMP/main.scm"],
        @[@"SAMP/gta.dat"],
        @[@"SAMP/script.img"],
        @[@"SAMP/peds.ide"],
        @[@"SAMP/TIMECYC.DAT"],
        @[@"SAMP/handling.cfg"],
        @[@"texdb/samp/samp.img", @"texdb/samp.img"],
        @[@"texdb/samp/SAMPCOL.img", @"texdb/SAMPCOL.img"]
    ];
}

static NSDictionary<NSString *, NSString *> *ZASampOverrides(void) {
    return @{
        // SA-MP overrides reproduced from the Android client's OS_FileOpen hook.
        @"data/script/mainv1.scm": @"SAMP/main.scm",
        @"data/script/scriptv1.img": @"SAMP/script.img",
        @"data/gta.dat": @"SAMP/gta.dat",
        @"data/peds.ide": @"SAMP/peds.ide",
        @"data/timecyc.dat": @"SAMP/TIMECYC.DAT",
        @"data/handling.cfg": @"SAMP/handling.cfg",
        @"handling.cfg": @"SAMP/handling.cfg",
        @"timecyc.dat": @"SAMP/TIMECYC.DAT"
    };
}

static NSDictionary<NSString *, NSString *> *ZASimpleAliases(void) {
    return @{
        @"american.gxt": @"text/american.gxt",
        @"french.gxt": @"text/french.gxt",
        @"german.gxt": @"text/german.gxt",
        @"italian.gxt": @"text/italian.gxt",
        @"japanese.gxt": @"text/japanese.gxt",
        @"russian.gxt": @"text/russian.gxt",
        @"spanish.gxt": @"text/spanish.gxt",
        @"spc_ga.osw": @"audio/sfx/spc_ga.osw",
        @"spc_na.osw": @"audio/sfx/spc_na.osw",
        @"script.osw": @"audio/sfx/script.osw",
        @"cargrp.dat": @"data/cargrp.dat",
        @"pedgrp.dat": @"data/pedgrp.dat",
        @"popcycle.dat": @"data/popcycle.dat",
        @"360default1280x720.cfg": @"data/360default1280x720.cfg",
        @"360default960x720.cfg": @"data/360default960x720.cfg",
        @"touchdefaultphone3x2.cfg": @"data/touchdefaultphone3x2.cfg",
        @"touchdefaultphonewidescreen.cfg": @"data/touchdefaultphonewidescreen.cfg",
        @"touchdefaulttablet4x3.cfg": @"data/touchdefaulttablet4x3.cfg",
        @"touchdefaulttabletwidescreen.cfg": @"data/touchdefaulttabletwidescreen.cfg"
    };
}

static NSSet<NSString *> *ZAAllowedRoots(void) {
    return [NSSet setWithArray:@[
        @"anim", @"audio", @"config", @"data", @"models", @"streams",
        @"texdb", @"text", @"textures", @"samp"
    ]];
}

static NSString *ZANormalizedRelativePath(const char *raw) {
    if (!raw || !*raw) return nil;
    NSString *value = [NSString stringWithUTF8String:raw];
    if (!value.length) return nil;
    value = [value stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];

    NSString *root = ZonaApplePathRedirect.gameDataDirectory.path;
    if ([value hasPrefix:root]) return nil;

    if ([value hasPrefix:@"/"]) {
        NSRange appRange = [value rangeOfString:@".app/" options:NSCaseInsensitiveSearch];
        if (appRange.location == NSNotFound) return nil;
        value = [value substringFromIndex:NSMaxRange(appRange)];
    }

    while ([value hasPrefix:@"./"]) value = [value substringFromIndex:2];
    while ([value hasPrefix:@"/"]) value = [value substringFromIndex:1];
    if (!value.length || [value containsString:@"../"] || [value isEqualToString:@".."]) return nil;

    NSString *first = value.pathComponents.firstObject.lowercaseString;
    if (![ZAAllowedRoots() containsObject:first] &&
        ![value.lowercaseString isEqualToString:@"gta3.img"] &&
        ![value.lowercaseString isEqualToString:@"stream.ini"] &&
        ![value.lowercaseString isEqualToString:@"spc_ga.osw"] &&
        ![value.lowercaseString isEqualToString:@"spc_na.osw"] &&
        !ZASampOverrides()[value.lowercaseString] &&
        !ZASimpleAliases()[value.lowercaseString]) {
        return nil;
    }
    return value;
}

static NSString *ZAResolveCaseInsensitive(NSURL *root, NSString *relative) {
    static NSCache<NSString *, NSString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSCache new];
        cache.countLimit = 4096;
    });

    NSString *key = relative.lowercaseString;
    NSString *cached = [cache objectForKey:key];
    if (cached && [[NSFileManager defaultManager] fileExistsAtPath:cached]) return cached;

    NSURL *current = root;
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *component in [relative componentsSeparatedByString:@"/"]) {
        if (!component.length || [component isEqualToString:@"."]) continue;
        if ([component isEqualToString:@".."]) return nil;

        NSURL *exact = [current URLByAppendingPathComponent:component];
        if ([fm fileExistsAtPath:exact.path]) {
            current = exact;
            continue;
        }

        NSArray<NSString *> *children = [fm contentsOfDirectoryAtPath:current.path error:nil];
        NSString *match = nil;
        for (NSString *child in children) {
            if ([child caseInsensitiveCompare:component] == NSOrderedSame) { match = child; break; }
        }
        if (!match) return nil;
        current = [current URLByAppendingPathComponent:match];
    }

    if (![fm fileExistsAtPath:current.path]) return nil;
    [cache setObject:current.path forKey:key];
    return current.path;
}

static void ZAAddCandidate(NSMutableOrderedSet<NSString *> *set, NSString *candidate) {
    if (candidate.length) [set addObject:candidate];
}

static NSArray<NSString *> *ZACandidatePaths(NSString *relative) {
    NSMutableOrderedSet<NSString *> *candidates = [NSMutableOrderedSet orderedSet];
    NSString *lower = relative.lowercaseString;

    // Multiplayer overrides must win over the stock GTA file whenever present.
    ZAAddCandidate(candidates, ZASampOverrides()[lower]);
    ZAAddCandidate(candidates, ZASimpleAliases()[lower]);

    // Canonical GTA iOS 2.2.21 data keeps audio config/streams under audio/.
    if ([lower hasPrefix:@"config/"]) {
        ZAAddCandidate(candidates, [@"audio/" stringByAppendingString:relative]);
    } else if ([lower hasPrefix:@"audio/config/"]) {
        ZAAddCandidate(candidates, [relative substringFromIndex:@"audio/".length]);
    }
    if ([lower hasPrefix:@"streams/"]) {
        ZAAddCandidate(candidates, [@"audio/" stringByAppendingString:relative]);
    } else if ([lower hasPrefix:@"audio/streams/"]) {
        ZAAddCandidate(candidates, [relative substringFromIndex:@"audio/".length]);
    }

    // GTA3/gta_int and the SA-MP texture databases are stored inside their
    // archive folders in the verified data, while older ports sometimes ask
    // for flattened TEXDB paths. Accept both forms in both directions.
    NSDictionary<NSString *, NSArray<NSString *> *> *special = @{
        @"gta3.img": @[@"texdb/gta3/gta3.img", @"texdb/gta3.img"],
        @"texdb/gta3.img": @[@"texdb/gta3/gta3.img", @"gta3.img"],
        @"texdb/gta3/gta3.img": @[@"texdb/gta3.img", @"gta3.img"],
        @"models/gta_int.img": @[@"texdb/gta_int/gta_int.img", @"texdb/gta_int.img"],
        @"texdb/gta_int.img": @[@"texdb/gta_int/gta_int.img", @"models/gta_int.img"],
        @"texdb/gta_int/gta_int.img": @[@"texdb/gta_int.img", @"models/gta_int.img"],
        @"texdb/samp.img": @[@"texdb/samp/samp.img"],
        @"texdb/samp/samp.img": @[@"texdb/samp.img"],
        @"texdb/sampcol.img": @[@"texdb/samp/SAMPCOL.img"],
        @"texdb/samp/sampcol.img": @[@"texdb/SAMPCOL.img"]
    };
    for (NSString *candidate in special[lower] ?: @[]) ZAAddCandidate(candidates, candidate);

    // Generic TEXDB flattening compatibility, e.g. texdb/gta3.pvr.dat <->
    // texdb/gta3/gta3.pvr.dat and equivalent gta_int/menu/mobile/player/txd.
    NSArray<NSString *> *texBases = @[@"gta3", @"gta_int", @"menu", @"mobile", @"player", @"playerhi", @"txd", @"samp", @"cutscene"];
    for (NSString *base in texBases) {
        NSString *flatPrefix = [NSString stringWithFormat:@"texdb/%@.", base];
        NSString *nestedPrefix = [NSString stringWithFormat:@"texdb/%@/%@.", base, base];
        if ([lower hasPrefix:flatPrefix]) {
            NSString *suffix = [relative substringFromIndex:flatPrefix.length];
            ZAAddCandidate(candidates, [NSString stringWithFormat:@"texdb/%@/%@.%@", base, base, suffix]);
        } else if ([lower hasPrefix:nestedPrefix]) {
            NSString *suffix = [relative substringFromIndex:nestedPrefix.length];
            ZAAddCandidate(candidates, [NSString stringWithFormat:@"texdb/%@.%@", base, suffix]);
        }
    }

    // Exact path remains a candidate so alternative/legacy layouts continue to work.
    ZAAddCandidate(candidates, relative);
    return candidates.array;
}

static NSString *ZAResolveRedirect(const char *raw) {
    if (!raw || !*raw || gZAInRedirect) return nil;
    ZAGuard guard;
    NSString *relative = ZANormalizedRelativePath(raw);
    if (!relative) return nil;
    for (NSString *candidate in ZACandidatePaths(relative)) {
        NSString *resolved = ZAResolveCaseInsensitive(ZonaApplePathRedirect.gameDataDirectory, candidate);
        if (resolved) return resolved;
    }
    return nil;
}


using fopen_fn = FILE *(*)(const char *, const char *);
using open_fn = int (*)(const char *, int, ...);
using access_fn = int (*)(const char *, int);
using stat_fn = int (*)(const char *, struct stat *);

static fopen_fn ZAOriginalFopen(void) {
    static fopen_fn fn = (fopen_fn)dlsym(RTLD_NEXT, "fopen");
    return fn;
}
static open_fn ZAOriginalOpen(void) {
    static open_fn fn = (open_fn)dlsym(RTLD_NEXT, "open");
    return fn;
}
static access_fn ZAOriginalAccess(void) {
    static access_fn fn = (access_fn)dlsym(RTLD_NEXT, "access");
    return fn;
}
static stat_fn ZAOriginalStat(void) {
    static stat_fn fn = (stat_fn)dlsym(RTLD_NEXT, "stat");
    return fn;
}
static stat_fn ZAOriginalLstat(void) {
    static stat_fn fn = (stat_fn)dlsym(RTLD_NEXT, "lstat");
    return fn;
}

static FILE *ZAFopen(const char *path, const char *mode) {
    NSString *redirect = ZAResolveRedirect(path);
    fopen_fn fn = ZAOriginalFopen();
    return fn ? fn(redirect ? redirect.fileSystemRepresentation : path, mode) : nullptr;
}

static int ZAOpen(const char *path, int flags, ...) {
    mode_t mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    NSString *redirect = ZAResolveRedirect(path);
    const char *target = redirect ? redirect.fileSystemRepresentation : path;
    open_fn fn = ZAOriginalOpen();
    if (!fn) return -1;
    return (flags & O_CREAT) ? fn(target, flags, mode) : fn(target, flags);
}

static int ZAAccess(const char *path, int mode) {
    NSString *redirect = ZAResolveRedirect(path);
    access_fn fn = ZAOriginalAccess();
    return fn ? fn(redirect ? redirect.fileSystemRepresentation : path, mode) : -1;
}

static int ZAStat(const char *path, struct stat *buf) {
    NSString *redirect = ZAResolveRedirect(path);
    stat_fn fn = ZAOriginalStat();
    return fn ? fn(redirect ? redirect.fileSystemRepresentation : path, buf) : -1;
}

static int ZALstat(const char *path, struct stat *buf) {
    NSString *redirect = ZAResolveRedirect(path);
    stat_fn fn = ZAOriginalLstat();
    return fn ? fn(redirect ? redirect.fileSystemRepresentation : path, buf) : -1;
}

#define ZA_INTERPOSE(_replacement, _replacee) \
    __attribute__((used)) static struct { const void *replacement; const void *replacee; } \
    _za_interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = { \
        (const void *)(uintptr_t)&_replacement, (const void *)(uintptr_t)&_replacee \
    }

ZA_INTERPOSE(ZAFopen, fopen);
ZA_INTERPOSE(ZAOpen, open);
ZA_INTERPOSE(ZAAccess, access);
ZA_INTERPOSE(ZAStat, stat);
ZA_INTERPOSE(ZALstat, lstat);

} // namespace

@implementation ZonaApplePathRedirect

+ (NSURL *)gameDataDirectory {
    static NSURL *cachedDir = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ZAGuard guard;
        NSURL *base = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
        cachedDir = [[base URLByAppendingPathComponent:@"ZonaApple" isDirectory:YES] URLByAppendingPathComponent:@"GameData" isDirectory:YES];
    });
    return cachedDir;
}

+ (NSString *)redirectedPathForPath:(const char *)path {
    return ZAResolveRedirect(path);
}

+ (BOOL)hasMinimumGameData {
    for (NSArray<NSString *> *alternatives in ZARequiredAssetGroups()) {
        BOOL found = NO;
        for (NSString *relative in alternatives) {
            if (ZAResolveCaseInsensitive(self.gameDataDirectory, relative)) { found = YES; break; }
        }
        if (!found) return NO;
    }
    return YES;
}

+ (NSString *)diagnosticSummary {
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSArray<NSString *> *alternatives in ZARequiredAssetGroups()) {
        BOOL found = NO;
        for (NSString *relative in alternatives) {
            if (ZAResolveCaseInsensitive(self.gameDataDirectory, relative)) { found = YES; break; }
        }
        if (!found && alternatives.firstObject.length) [missing addObject:alternatives.firstObject];
    }
    if (missing.count == 0) return @"GTA iOS 2.2.21 data + SA-MP overlay ready; filesystem redirection active.";
    NSUInteger shown = MIN((NSUInteger)5, missing.count);
    return [NSString stringWithFormat:@"Game data incomplete: missing %lu file(s). e.g.: %@", (unsigned long)missing.count,
            [[missing subarrayWithRange:NSMakeRange(0, shown)] componentsJoinedByString:@", "]];
}

@end
