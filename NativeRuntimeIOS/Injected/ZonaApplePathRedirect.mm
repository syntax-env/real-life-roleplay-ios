#import "ZonaApplePathRedirect.h"

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <errno.h>
#import <fcntl.h>
#import <stdarg.h>
#import <stdio.h>
#import <string.h>
#import <sys/stat.h>
#import <unistd.h>

namespace {

// Zero-initialized in .bss before dyld runs; stays 0 until explicitly enabled
// after UIKit/Foundation init (and right before GTA boots in Slim IPA mode).
static volatile int gZARedirectReady = 0;
static thread_local bool gZAInRedirect = false;

// Small fixed-size ring buffer of recent file opens (async-signal-safe to read on crash).
static constexpr int kZARecentSlots = 10;
static constexpr int kZARecentLineLen = 140;
static char gZARecentOpens[kZARecentSlots][kZARecentLineLen];
static volatile int gZARecentIdx = 0;

// Game data directory path for C hooks (set once during activateRedirect)
static char gZAGameDataDirectoryPath[512] = {0};

static void ZARecordOpen(const char *tag, const char *rawPath, bool redirected, bool ok) {
    if (!rawPath || !*rawPath) return;
    int slot = __sync_fetch_and_add(&gZARecentIdx, 1) % kZARecentSlots;
    if (slot < 0) slot = -slot;
    // Store tail of path if long so the filename is always visible.
    size_t len = strlen(rawPath);
    const char *tail = (len > 100) ? (rawPath + (len - 100)) : rawPath;
    snprintf(gZARecentOpens[slot], kZARecentLineLen, "%s[%s/%s]: %s",
             tag, redirected ? "RD" : "OG", ok ? "OK" : "FAIL", tail);
}

struct ZAGuard {
    bool active;
    ZAGuard() : active(!gZAInRedirect) { if (active) gZAInRedirect = true; }
    ~ZAGuard() { if (active) gZAInRedirect = false; }
};

static bool ZAIsSystemPathFast(const char *path) {
    if (!path || !*path) return true;
    if (path[0] == '/') {
        if (strncmp(path, "/System/", 8) == 0 ||
            strncmp(path, "/usr/", 5) == 0 ||
            strncmp(path, "/dev/", 5) == 0 ||
            strncmp(path, "/private/var/db/", 16) == 0 ||
            strncmp(path, "/var/db/", 8) == 0 ||
            strncmp(path, "/private/var/preferences/", 25) == 0) {
            return true;
        }
        // Only absolute paths inside the .app bundle can be redirected.
        if (strstr(path, ".app/") == nullptr &&
            strstr(path, ".app\\") == nullptr &&
            strstr(path, ".APP/") == nullptr &&
            strstr(path, ".APP\\") == nullptr) {
            return true;
        }
    }
    return false;
}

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
        @"mainv1.scm": @"SAMP/main.scm",
        @"data/script/scriptv1.img": @"SAMP/script.img",
        @"scriptv1.img": @"SAMP/script.img",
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
        @"american.alp": @"text/american.alp",
        @"french.alp": @"text/french.alp",
        @"german.alp": @"text/german.alp",
        @"italian.alp": @"text/italian.alp",
        @"japanese.alp": @"text/japanese.alp",
        @"russian.alp": @"text/russian.alp",
        @"spanish.alp": @"text/spanish.alp",
        @"spc_ga.osw": @"audio/sfx/spc_ga.osw",
        @"spc_na.osw": @"audio/sfx/spc_na.osw",
        @"script.osw": @"audio/sfx/script.osw",
        @"cargrp.dat": @"data/cargrp.dat",
        @"pedgrp.dat": @"data/pedgrp.dat",
        @"popcycle.dat": @"data/popcycle.dat",
        @"shopuvs.dat": @"data/shopuvs.dat",
        @"pedevent.txt": @"data/decision/pedevent.txt",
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
        @"texdb", @"text", @"textures", @"samp", @"reallife", @"killstack", @"resource", @"outfit"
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
        @"texdb/samp/sampcol.img": @[@"texdb/SAMPCOL.img"],
        @"texdb/reallife.img": @[@"texdb/reallife/reallife.img", @"SAMP/reallife.img", @"reallife.img"],
        @"texdb/reallife/reallife.img": @[@"texdb/reallife.img", @"SAMP/reallife.img", @"reallife.img"],
        @"samp/reallife.ide": @[@"SAMP/reallife.ide", @"SAMP/REALLIFE.IDE", @"reallife.ide", @"data/reallife.ide"],
        @"samp/reallife.col": @[@"SAMP/reallife.col", @"SAMP/REALLIFE.COL"]
    };
    for (NSString *candidate in special[lower] ?: @[]) ZAAddCandidate(candidates, candidate);

    // Generic TEXDB flattening compatibility, e.g. texdb/gta3.pvr.dat <->
    // texdb/gta3/gta3.pvr.dat and equivalent gta_int/menu/mobile/player/txd/reallife.
    NSArray<NSString *> *texBases = @[@"gta3", @"gta_int", @"menu", @"mobile", @"player", @"playerhi", @"txd", @"samp", @"reallife", @"cutscene"];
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
    if (!gZARedirectReady || gZAInRedirect || ZAIsSystemPathFast(raw)) {
        return nil;
    }
    ZAGuard guard;
    @autoreleasepool {
        NSString *relative = ZANormalizedRelativePath(raw);
        if (!relative) return nil;

        // MUST check SA-MP script overrides BEFORE ZACandidatePaths, otherwise
        // gameDataDirectory/data/script/mainv1.scm (vanilla singleplayer 3.1MB script)
        // matches first and runs the singleplayer intro cutscene (locking controls,
        // hiding touch HUD, and playing intro audio + ambient NPC gunshots)!
        NSString *lower = relative.lowercaseString;
        if ([lower isEqualToString:@"data/script/mainv1.scm"] ||
            [lower isEqualToString:@"mainv1.scm"] ||
            [lower isEqualToString:@"data/script/main.scm"] ||
            [lower isEqualToString:@"main.scm"]) {
            NSString *extSamp = ZAResolveCaseInsensitive(ZonaApplePathRedirect.gameDataDirectory, @"SAMP/main.scm");
            if (extSamp) return extSamp;
            NSString *bundled = [NSBundle.mainBundle pathForResource:@"main" ofType:@"scm" inDirectory:@"RLAssets/SAMP"];
            if (bundled && [[NSFileManager defaultManager] fileExistsAtPath:bundled]) return bundled;
        } else if ([lower isEqualToString:@"data/script/scriptv1.img"] ||
                   [lower isEqualToString:@"scriptv1.img"] ||
                   [lower isEqualToString:@"data/script/script.img"] ||
                   [lower isEqualToString:@"script.img"]) {
            NSString *extSamp = ZAResolveCaseInsensitive(ZonaApplePathRedirect.gameDataDirectory, @"SAMP/script.img");
            if (extSamp) return extSamp;
            NSString *bundled = [NSBundle.mainBundle pathForResource:@"script" ofType:@"img" inDirectory:@"RLAssets/SAMP"];
            if (bundled && [[NSFileManager defaultManager] fileExistsAtPath:bundled]) return bundled;
        }

        for (NSString *candidate in ZACandidatePaths(relative)) {
            NSString *resolved = ZAResolveCaseInsensitive(ZonaApplePathRedirect.gameDataDirectory, candidate);
            if (resolved) return resolved;
        }
        return nil;
    }
}

// Note: With Apple dyld __DATA,__interpose, calls made directly from inside
// this interposing dylib bypass interposition and invoke the real libSystem
// implementations without needing dlsym(RTLD_NEXT, ...) during early dyld init.
static FILE *ZAFopen(const char *path, const char *mode) {
    if (!gZARedirectReady || gZAInRedirect || ZAIsSystemPathFast(path)) {
        return fopen(path, mode);
    }
    @autoreleasepool {
        NSString *redirect = ZAResolveRedirect(path);
        FILE *fp = fopen(redirect ? redirect.fileSystemRepresentation : path, mode);
        ZARecordOpen("fopen", path, redirect != nil, fp != nullptr);
        return fp;
    }
}

static int ZAOpen(const char *path, int flags, ...) {
    mode_t mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (!gZARedirectReady || gZAInRedirect || ZAIsSystemPathFast(path)) {
        return (flags & O_CREAT) ? open(path, flags, mode) : open(path, flags);
    }
    @autoreleasepool {
        NSString *redirect = ZAResolveRedirect(path);
        const char *target = redirect ? redirect.fileSystemRepresentation : path;
        int fd = (flags & O_CREAT) ? open(target, flags, mode) : open(target, flags);
        ZARecordOpen("open", path, redirect != nil, fd >= 0);
        return fd;
    }
}

static int ZAAccess(const char *path, int mode) {
    if (!gZARedirectReady || gZAInRedirect || ZAIsSystemPathFast(path)) {
        return access(path, mode);
    }
    @autoreleasepool {
        NSString *redirect = ZAResolveRedirect(path);
        return access(redirect ? redirect.fileSystemRepresentation : path, mode);
    }
}

static int ZAStat(const char *path, struct stat *buf) {
    if (!gZARedirectReady || gZAInRedirect || ZAIsSystemPathFast(path)) {
        return stat(path, buf);
    }
    @autoreleasepool {
        NSString *redirect = ZAResolveRedirect(path);
        int rc = stat(redirect ? redirect.fileSystemRepresentation : path, buf);
        ZARecordOpen("stat", path, redirect != nil, rc == 0);
        return rc;
    }
}

static int ZALstat(const char *path, struct stat *buf) {
    if (!gZARedirectReady || gZAInRedirect || ZAIsSystemPathFast(path)) {
        return lstat(path, buf);
    }
    @autoreleasepool {
        NSString *redirect = ZAResolveRedirect(path);
        return lstat(redirect ? redirect.fileSystemRepresentation : path, buf);
    }
}

typedef BOOL (*ZAFileExistsIMP)(id, SEL, NSString *);
typedef BOOL (*ZAFileExistsDirIMP)(id, SEL, NSString *, BOOL *);
static ZAFileExistsIMP gOrigFileExists = nullptr;
static ZAFileExistsDirIMP gOrigFileExistsDir = nullptr;

static BOOL ZAHookedFileExists(id self, SEL _cmd, NSString *path) {
    if (gZARedirectReady && !gZAInRedirect && path.length > 0) {
        const char *cpath = path.fileSystemRepresentation;
        if (!ZAIsSystemPathFast(cpath)) {
            NSString *redirect = ZAResolveRedirect(cpath);
            if (redirect) {
                ZAGuard guard;
                return gOrigFileExists(self, _cmd, redirect);
            }
        }
    }
    return gOrigFileExists(self, _cmd, path);
}

static BOOL ZAHookedFileExistsDir(id self, SEL _cmd, NSString *path, BOOL *isDir) {
    if (gZARedirectReady && !gZAInRedirect && path.length > 0) {
        const char *cpath = path.fileSystemRepresentation;
        if (!ZAIsSystemPathFast(cpath)) {
            NSString *redirect = ZAResolveRedirect(cpath);
            if (redirect) {
                ZAGuard guard;
                return gOrigFileExistsDir(self, _cmd, redirect, isDir);
            }
        }
    }
    return gOrigFileExistsDir(self, _cmd, path, isDir);
}

static void ZAInstallNSFileManagerSwizzles(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method m1 = class_getInstanceMethod(NSFileManager.class, @selector(fileExistsAtPath:));
        if (m1) {
            gOrigFileExists = (ZAFileExistsIMP)method_getImplementation(m1);
            method_setImplementation(m1, (IMP)ZAHookedFileExists);
        }
        Method m2 = class_getInstanceMethod(NSFileManager.class, @selector(fileExistsAtPath:isDirectory:));
        if (m2) {
            gOrigFileExistsDir = (ZAFileExistsDirIMP)method_getImplementation(m2);
            method_setImplementation(m2, (IMP)ZAHookedFileExistsDir);
        }
    });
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

extern "C" void ZACopyRecentFileLog(char *buf, size_t size) {
    if (!buf || size == 0) return;
    size_t pos = 0;
    int total = gZARecentIdx;
    int start = (total > kZARecentSlots) ? (total - kZARecentSlots) : 0;
    for (int i = start; i < total && pos + 2 < size; ++i) {
        int slot = i % kZARecentSlots;
        if (slot < 0) slot = -slot;
        const char *line = gZARecentOpens[slot];
        if (!line[0]) continue;
        size_t n = strlen(line);
        if (pos + n + 2 >= size) n = size - pos - 2;
        memcpy(buf + pos, line, n);
        pos += n;
        buf[pos++] = '\n';
    }
    buf[pos] = '\0';
}

@implementation ZonaApplePathRedirect

static void ZAEnsureReallifeEntriesInGtaDat(NSURL *root) {
    if (!root) return;
    NSString *gtaDatPath = ZAResolveCaseInsensitive(root, @"SAMP/gta.dat");
    if (!gtaDatPath) return;
    NSString *content = [NSString stringWithContentsOfFile:gtaDatPath encoding:NSUTF8StringEncoding error:nil];
    if (!content) return;
    BOOL changed = NO;

    // Strip any COLFILE line referencing reallife.col: GTA:SA Mobile's CFileLoader::LoadCollisionFile
    // crashes with SIGSEGV fault=0x18 (gtasa+0x14667c) on custom COLFILE entries in gta.dat.
    NSMutableArray<NSString *> *filteredLines = [NSMutableArray array];
    for (NSString *line in [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        if ([line.lowercaseString containsString:@"reallife.col"]) {
            changed = YES;
            continue;
        }
        [filteredLines addObject:line];
    }
    NSMutableString *updated = [[filteredLines componentsJoinedByString:@"\n"] mutableCopy];
    NSString *lower = updated.lowercaseString;

    BOOL hasImg = ZAResolveCaseInsensitive(root, @"texdb/reallife.img") != nil ||
                  ZAResolveCaseInsensitive(root, @"texdb/reallife/reallife.img") != nil;
    BOOL hasIde = ZAResolveCaseInsensitive(root, @"SAMP/reallife.ide") != nil ||
                  ZAResolveCaseInsensitive(root, @"reallife.ide") != nil;

    // Insert IMG/IDE before IPLs (right after IDE SAMP\samp.IDE if present) so CFileLoader
    // registers reallife.ide models in the IDE pass and mounts reallife.img before streaming.
    if (hasImg && ![lower containsString:@"reallife.img"]) {
        NSRange sampIde = [updated rangeOfString:@"samp.ide" options:NSCaseInsensitiveSearch];
        if (sampIde.location != NSNotFound) {
            NSRange lineEnd = [updated rangeOfString:@"\n" options:0 range:NSMakeRange(NSMaxRange(sampIde), updated.length - NSMaxRange(sampIde))];
            NSUInteger pos = (lineEnd.location != NSNotFound) ? NSMaxRange(lineEnd) : updated.length;
            [updated insertString:@"IMG TEXDB\\REALLIFE.IMG\n" atIndex:pos];
        } else {
            [updated appendString:@"\nIMG TEXDB\\REALLIFE.IMG\n"];
        }
        changed = YES;
        lower = updated.lowercaseString;
    }
    if (hasIde && ![lower containsString:@"reallife.ide"]) {
        NSRange sampIde = [updated rangeOfString:@"samp.ide" options:NSCaseInsensitiveSearch];
        if (sampIde.location != NSNotFound) {
            NSRange lineEnd = [updated rangeOfString:@"\n" options:0 range:NSMakeRange(NSMaxRange(sampIde), updated.length - NSMaxRange(sampIde))];
            NSUInteger pos = (lineEnd.location != NSNotFound) ? NSMaxRange(lineEnd) : updated.length;
            [updated insertString:@"IDE SAMP\\REALLIFE.IDE\n" atIndex:pos];
        } else {
            [updated appendString:@"\nIDE SAMP\\REALLIFE.IDE\n"];
        }
        changed = YES;
    }
    if (changed) {
        [updated writeToFile:gtaDatPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

+ (void)activateRedirect {
    // Prime cached directory while redirect is still disabled, then enable atomically.
    NSURL *root = [self gameDataDirectory];
    ZAEnsureReallifeEntriesInGtaDat(root);
    ZAInstallNSFileManagerSwizzles();
    // Cache game data directory path for C hooks (e.g. TryLoadReallifeCol)
    const char *cPath = root.fileSystemRepresentation;
    if (cPath) {
        std::strncpy(gZAGameDataDirectoryPath, cPath, sizeof(gZAGameDataDirectoryPath) - 1);
        gZAGameDataDirectoryPath[sizeof(gZAGameDataDirectoryPath) - 1] = '\0';
    }
    __sync_synchronize();
    gZARedirectReady = 1;
}

+ (NSURL *)gameDataDirectory {
    static NSURL *cachedDir = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ZAGuard guard;
        NSFileManager *fm = [NSFileManager defaultManager];
        // Visible in iOS Files app: On My iPhone -> Real Life Roleplay -> gamedata/
        NSURL *docs = [[fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
        NSURL *gamedata = [docs URLByAppendingPathComponent:@"gamedata" isDirectory:YES];

        // One-time seamless migration from legacy hidden Library/Application Support/ZonaApple/GameData
        NSURL *appSup = [[fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
        NSURL *legacy = [[appSup URLByAppendingPathComponent:@"ZonaApple" isDirectory:YES]
                         URLByAppendingPathComponent:@"GameData" isDirectory:YES];
        if (![fm fileExistsAtPath:gamedata.path] && [fm fileExistsAtPath:legacy.path]) {
            NSError *mvErr = nil;
            [fm moveItemAtURL:legacy toURL:gamedata error:&mvErr];
        }

        // Pre-create standard gamedata subfolders so users see them right away in the iOS Files app
        NSArray<NSString *> *dirs = @[
            @"", @"anim", @"audio", @"data", @"models", @"SAMP", @"texdb", @"texdb/reallife",
            @"text", @"reallife/outfit", @"killstack", @"resource/sounds"
        ];
        for (NSString *sub in dirs) {
            NSURL *u = sub.length ? [gamedata URLByAppendingPathComponent:sub isDirectory:YES] : gamedata;
            [fm createDirectoryAtURL:u withIntermediateDirectories:YES attributes:nil error:nil];
        }
        cachedDir = gamedata;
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

+ (BOOL)hasRelativeFile:(NSString *)relativePath {
    if (!relativePath.length) return NO;
    return ZAResolveCaseInsensitive(self.gameDataDirectory, relativePath) != nil;
}

+ (void)refreshInstalledGameData {
    ZAEnsureReallifeEntriesInGtaDat(self.gameDataDirectory);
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

#ifdef __cplusplus
extern "C" {
#endif
const char *ZAGetGameDataDirectoryPath(void) {
    return gZAGameDataDirectoryPath;
}
#ifdef __cplusplus
}
#endif
