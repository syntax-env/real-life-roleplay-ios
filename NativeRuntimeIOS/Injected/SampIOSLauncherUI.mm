#import "SampIOSLauncherUI.h"
#import "ZonaAppleDataSync.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#if defined(RL_HAS_FLUTTER_HEADERS)
#import <Flutter/Flutter.h>
#endif

#include <arpa/inet.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include <chrono>
#include <cstdint>
#include <cstring>

NSString * const RLPrefNicknameKey   = @"RealLifeRP.nickname";
NSString * const RLPrefServerAddrKey = @"RealLifeRP.serverAddr";
NSString * const RLPrefServerPassKey = @"RealLifeRP.serverPass";
NSString * const RLPrefAPIURLKey     = @"RealLifeRP.apiBaseURL";
NSString * const RLPrefShowFpsKey      = @"RealLifeRP.showFps";
NSString * const RLPrefShowVKeysKey    = @"RealLifeRP.showVKeys";
NSString * const RLPrefVoiceEnabledKey = @"RealLifeRP.voiceEnabled";
NSString * const RLPrefCefEnabledKey   = @"RealLifeRP.cefEnabled";
NSString * const RLPrefFpsLimitKey     = @"RealLifeRP.fpsLimit";
NSString * const RLPrefChatLinesKey    = @"RealLifeRP.chatLines";

#pragma mark - Config, Assets & Fonts

NSDictionary *RLLauncherRuntimeConfig(void) {
    static NSDictionary *config;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:@"ZonaAppleRuntime" withExtension:@"json"];
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        config = [json isKindOfClass:NSDictionary.class] ? json : @{};
    });
    return config;
}

static NSString *RLConfigStr(NSString *key, NSString *fallback) {
    id v = RLLauncherRuntimeConfig()[key];
    return [v isKindOfClass:NSString.class] && [v length] ? v : fallback;
}

static NSInteger RLConfigInt(NSString *key, NSInteger fallback) {
    id v = RLLauncherRuntimeConfig()[key];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : fallback;
}

NSString *RLLauncherDefaultAPIBase(void) {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:RLPrefAPIURLKey];
    if (saved.length > 0) return saved;
    return RLConfigStr(@"api_base_url", @"https://raw.githubusercontent.com/syntax-env/hehehaha/refs/heads/main/app.json");
}

NSString *RLLauncherDefaultServerHost(void) {
    NSString *remote = [NSUserDefaults.standardUserDefaults stringForKey:@"RLRemoteServerHost"];
    if (remote.length > 0) return remote;
    return RLConfigStr(@"server_host", @"192.168.100.210");
}

NSInteger RLLauncherDefaultServerPort(void) {
    NSInteger remote = [NSUserDefaults.standardUserDefaults integerForKey:@"RLRemoteServerPort"];
    if (remote >= 1 && remote <= 65535) return remote;
    return RLConfigInt(@"server_port", 7777);
}

static void RLParseHostPort(NSString *raw, NSString * __strong *outHost, NSInteger *outPort) {
    NSString *host = RLLauncherDefaultServerHost();
    NSInteger port = RLLauncherDefaultServerPort();
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length > 0) {
        NSArray<NSString *> *parts = [trimmed componentsSeparatedByString:@":"];
        if (parts.firstObject.length > 0) host = parts.firstObject;
        if (parts.count >= 2) {
            NSInteger p = parts[1].integerValue;
            if (p > 0 && p <= 65535) port = p;
        }
    }
    if (outHost) *outHost = host;
    if (outPort) *outPort = port;
}

NSString *RLLauncherResolvedServerHost(void) {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:RLPrefServerAddrKey];
    NSString *host = nil;
    RLParseHostPort(saved ?: @"", &host, NULL);
    return host;
}

NSInteger RLLauncherResolvedServerPort(void) {
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:RLPrefServerAddrKey];
    NSInteger port = 7777;
    RLParseHostPort(saved ?: @"", NULL, &port);
    return port;
}

NSString *RLLauncherSavedNickname(void) {
    NSString *nick = [NSUserDefaults.standardUserDefaults stringForKey:RLPrefNicknameKey];
    return nick ?: @"";
}

NSString *RLLauncherSavedPassword(void) {
    return [NSUserDefaults.standardUserDefaults stringForKey:RLPrefServerPassKey] ?: @"";
}

void RLRegisterBundledFonts(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *fontsDir = [[NSBundle.mainBundle resourcePath] stringByAppendingPathComponent:@"RLAssets/Fonts"];
        NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:fontsDir error:nil];
        for (NSString *file in files) {
            if (![file.lowercaseString hasSuffix:@".ttf"] && ![file.lowercaseString hasSuffix:@".otf"]) continue;
            NSString *fullPath = [fontsDir stringByAppendingPathComponent:file];
            NSURL *url = [NSURL fileURLWithPath:fullPath];
            CFErrorRef err = NULL;
            CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &err);
            if (err) CFRelease(err);
        }
    });
}

UIImage * _Nullable RLAssetImage(NSString *subdir, NSString *filename) {
    if (!filename.length) return nil;
    NSString *resRoot = [NSBundle.mainBundle resourcePath];
    NSString *rel = subdir.length
        ? [NSString stringWithFormat:@"RLAssets/%@/%@", subdir, filename]
        : [NSString stringWithFormat:@"RLAssets/%@", filename];
    NSString *path = [resRoot stringByAppendingPathComponent:rel];
    return [UIImage imageWithContentsOfFile:path];
}

UIFont *RLBrandFont(CGFloat size, UIFontWeight weight) {
    RLRegisterBundledFonts();
    NSString *name = @"Kanit-Regular";
    if (weight >= UIFontWeightBold) name = @"Kanit-Bold";
    else if (weight >= UIFontWeightSemibold) name = @"Kanit-SemiBold";
    else if (weight >= UIFontWeightMedium) name = @"Kanit-Medium";
    UIFont *f = [UIFont fontWithName:name size:size];
    return f ?: [UIFont systemFontOfSize:size weight:weight];
}

UIFont *RLDisplayFont(CGFloat size) {
    RLRegisterBundledFonts();
    UIFont *f = [UIFont fontWithName:@"ChakraPetch-Bold" size:size];
    if (!f) f = [UIFont fontWithName:@"Kanit-Bold" size:size];
    return f ?: [UIFont systemFontOfSize:size weight:UIFontWeightBlack];
}

UIFont *RLChatFont(CGFloat size) {
    RLRegisterBundledFonts();
    UIFont *f = [UIFont fontWithName:@"Arial-BoldMT" size:size];
    if (!f) f = [UIFont fontWithName:@"Kanit-SemiBold" size:size];
    return f ?: [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
}

#pragma mark - SA-MP 0.3.7 UDP Server Query ('i')

void RLQuerySampServerInfo(NSString *host,
                           NSInteger port,
                           void (^completion)(BOOL online,
                                              NSInteger players,
                                              NSInteger maxPlayers,
                                              NSInteger pingMs,
                                              NSString * _Nullable hostname,
                                              NSString * _Nullable gamemode)) {
    if (!completion) return;
    NSString *hostCopy = [host copy] ?: @"";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        auto fail = ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, 0, 0, 0, nil, nil);
            });
        };
        if (!hostCopy.length || port <= 0 || port > 65535) { fail(); return; }

        struct addrinfo hints{};
        hints.ai_family = AF_INET;
        hints.ai_socktype = SOCK_DGRAM;
        struct addrinfo *res = nullptr;
        char portStr[16];
        std::snprintf(portStr, sizeof(portStr), "%ld", (long)port);
        if (getaddrinfo(hostCopy.UTF8String, portStr, &hints, &res) != 0 || !res) {
            fail();
            return;
        }
        struct sockaddr_in addr{};
        std::memcpy(&addr, res->ai_addr, sizeof(addr));
        freeaddrinfo(res);

        int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (fd < 0) { fail(); return; }

        struct timeval tv{};
        tv.tv_sec = 1;
        tv.tv_usec = 800000;
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        uint32_t ipNet = addr.sin_addr.s_addr;
        uint8_t pkt[11];
        pkt[0] = 'S'; pkt[1] = 'A'; pkt[2] = 'M'; pkt[3] = 'P';
        pkt[4] = (uint8_t)(ipNet & 0xFF);
        pkt[5] = (uint8_t)((ipNet >> 8) & 0xFF);
        pkt[6] = (uint8_t)((ipNet >> 16) & 0xFF);
        pkt[7] = (uint8_t)((ipNet >> 24) & 0xFF);
        pkt[8] = (uint8_t)(port & 0xFF);
        pkt[9] = (uint8_t)((port >> 8) & 0xFF);
        pkt[10] = 'i';

        auto t0 = std::chrono::steady_clock::now();
        ssize_t sent = sendto(fd, pkt, sizeof(pkt), 0, (struct sockaddr *)&addr, sizeof(addr));
        if (sent != (ssize_t)sizeof(pkt)) {
            close(fd);
            fail();
            return;
        }

        uint8_t buf[1024];
        struct sockaddr_in from{};
        socklen_t fromLen = sizeof(from);
        ssize_t n = recvfrom(fd, buf, sizeof(buf), 0, (struct sockaddr *)&from, &fromLen);
        auto t1 = std::chrono::steady_clock::now();
        close(fd);

        if (n < 16 || std::memcmp(buf, "SAMP", 4) != 0 || buf[10] != 'i') {
            fail();
            return;
        }

        NSInteger pingMs = (NSInteger)std::chrono::duration_cast<std::chrono::milliseconds>(t1 - t0).count();
        size_t pos = 11;
        // uint8 passworded, uint16 players, uint16 maxPlayers
        pos += 1;
        uint16_t players = 0, maxPlayers = 0;
        std::memcpy(&players, buf + pos, 2); pos += 2;
        std::memcpy(&maxPlayers, buf + pos, 2); pos += 2;

        auto readLenStr = [&]() -> NSString * {
            if (pos + 4 > (size_t)n) return nil;
            uint32_t slen = 0;
            std::memcpy(&slen, buf + pos, 4); pos += 4;
            if (slen > 256 || pos + slen > (size_t)n) { pos = (size_t)n; return nil; }
            NSString *s = [[NSString alloc] initWithBytes:buf + pos length:slen encoding:NSUTF8StringEncoding];
            if (!s) s = [[NSString alloc] initWithBytes:buf + pos length:slen encoding:NSWindowsCP1252StringEncoding];
            pos += slen;
            return s;
        };

        NSString *hostname = readLenStr();
        NSString *gamemode = readLenStr();

        dispatch_async(dispatch_get_main_queue(), ^{
            completion(YES, (NSInteger)players, (NSInteger)maxPlayers, pingMs, hostname, gamemode);
        });
    });
}

#pragma mark - Diagonal Striped Loading Bar (Matches TikTok Video 00:11)

@interface RLStripedLoadingBar : UIView
@property(nonatomic, strong) CALayer *stripeLayer;
- (void)startAnimating;
@end

@implementation RLStripedLoadingBar

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.65];
        self.layer.cornerRadius = 5;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
        self.clipsToBounds = YES;

        // Build repeating 24x24 diagonal barber-pole stripe pattern tile.
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(24, 24)];
        UIImage *tile = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [[UIColor colorWithRed:0.78 green:0.86 blue:0.96 alpha:0.25] setFill];
            CGContextFillRect(ctx.CGContext, CGRectMake(0, 0, 24, 24));
            [[UIColor colorWithWhite:1.0 alpha:0.92] setFill];
            UIBezierPath *p1 = [UIBezierPath bezierPath];
            [p1 moveToPoint:CGPointMake(-6, 24)];
            [p1 addLineToPoint:CGPointMake(6, 24)];
            [p1 addLineToPoint:CGPointMake(18, 0)];
            [p1 addLineToPoint:CGPointMake(6, 0)];
            [p1 closePath];
            [p1 fill];

            UIBezierPath *p2 = [UIBezierPath bezierPath];
            [p2 moveToPoint:CGPointMake(18, 24)];
            [p2 addLineToPoint:CGPointMake(30, 24)];
            [p2 addLineToPoint:CGPointMake(42, 0)];
            [p2 addLineToPoint:CGPointMake(30, 0)];
            [p2 closePath];
            [p2 fill];
        }];

        self.stripeLayer = [CALayer layer];
        self.stripeLayer.backgroundColor = [UIColor colorWithPatternImage:tile].CGColor;
        [self.layer addSublayer:self.stripeLayer];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.stripeLayer.frame = CGRectMake(-24, 0, self.bounds.size.width + 48, self.bounds.size.height);
    [self startAnimating];
}

- (void)startAnimating {
    if ([self.stripeLayer animationForKey:@"rl.stripes"]) return;
    CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    anim.fromValue = @(0);
    anim.toValue = @(24);
    anim.duration = 0.55;
    anim.repeatCount = HUGE_VALF;
    [self.stripeLayer addAnimation:anim forKey:@"rl.stripes"];
}

@end

#pragma mark - Game Boot Loading Overlay (Shown Over Game Window Until 3D World Ready)

@interface RLLoadingOverlayView ()
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) RLStripedLoadingBar *stripedBar;
@property(nonatomic, assign) BOOL dismissed;
@end

@implementation RLLoadingOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.03 green:0.07 blue:0.15 alpha:1.0];

        UIImageView *bg = [[UIImageView alloc] initWithImage:RLAssetImage(@"Launcher", @"background_main.jpg")];
        bg.contentMode = UIViewContentModeScaleAspectFill;
        bg.clipsToBounds = YES;
        bg.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:bg];

        UIView *scrim = [UIView new];
        scrim.backgroundColor = [UIColor colorWithRed:0.02 green:0.05 blue:0.12 alpha:0.35];
        scrim.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:scrim];

        UIImageView *logo = [[UIImageView alloc] initWithImage:RLAssetImage(@"Launcher", @"nt_logo.png")];
        logo.contentMode = UIViewContentModeScaleAspectFit;
        logo.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:logo];

        self.statusLabel = [UILabel new];
        self.statusLabel.text = @"Loading Real Life Roleplay...";
        self.statusLabel.textColor = UIColor.whiteColor;
        self.statusLabel.font = RLBrandFont(13, UIFontWeightSemibold);
        self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:self.statusLabel];

        self.stripedBar = [RLStripedLoadingBar new];
        self.stripedBar.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:self.stripedBar];

        UILabel *hint = [UILabel new];
        hint.text = @"Initializing GTA: San Andreas 3D Engine & SA-MP 0.3.7...";
        hint.textColor = [UIColor colorWithWhite:0.86 alpha:0.85];
        hint.font = RLBrandFont(10.5, UIFontWeightRegular);
        hint.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:hint];

        UILayoutGuide *safe = self.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [bg.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [bg.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [bg.topAnchor constraintEqualToAnchor:self.topAnchor],
            [bg.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [scrim.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [scrim.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [scrim.topAnchor constraintEqualToAnchor:self.topAnchor],
            [scrim.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

            [self.stripedBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:44],
            [self.stripedBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-44],
            [self.stripedBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-38],
            [self.stripedBar.heightAnchor constraintEqualToConstant:11],

            [logo.leadingAnchor constraintEqualToAnchor:self.stripedBar.leadingAnchor],
            [logo.bottomAnchor constraintEqualToAnchor:self.statusLabel.topAnchor constant:-6],
            [logo.widthAnchor constraintEqualToConstant:58],
            [logo.heightAnchor constraintEqualToConstant:40],

            [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.stripedBar.leadingAnchor],
            [self.statusLabel.bottomAnchor constraintEqualToAnchor:self.stripedBar.topAnchor constant:-6],

            [hint.leadingAnchor constraintEqualToAnchor:self.stripedBar.leadingAnchor],
            [hint.topAnchor constraintEqualToAnchor:self.stripedBar.bottomAnchor constant:6]
        ]];
    }
    return self;
}

- (void)setStatusText:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (text.length) self.statusLabel.text = text;
    });
}

- (void)dismissAnimated {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.dismissed) return;
        self.dismissed = YES;
        [UIView animateWithDuration:0.42 animations:^{
            self.alpha = 0.0;
        } completion:^(BOOL finished) {
            [self removeFromSuperview];
        }];
    });
}

@end

#pragma mark - Preboot Launcher ViewController

@interface RLLauncherViewController () <UITextFieldDelegate>
@property(nonatomic, strong) ZonaAppleDataSync *dataSync;

// Background layers
@property(nonatomic, strong) UIImageView *splashBgView;
@property(nonatomic, strong) UIImageView *mainBgView;
@property(nonatomic, strong) CAGradientLayer *bottomScrimLayer;

// Phase 1: Splash Updater UI (TikTok 00:03-00:06)
@property(nonatomic, strong) UIView *splashContainer;
@property(nonatomic, strong) UILabel *updaterStatusLabel;
@property(nonatomic, strong) UILabel *updaterPercentLabel;
@property(nonatomic, strong) UIView *progressTrack;
@property(nonatomic, strong) UIView *progressFill;
@property(nonatomic, strong) UIView *progressGlowDot;
@property(nonatomic, strong) NSLayoutConstraint *progressFillWidth;
@property(nonatomic, strong) UILabel *updaterHintLabel;
@property(nonatomic, strong) UIButton *updaterRetryButton;
@property(nonatomic, strong) UIButton *updaterCancelButton;
@property(nonatomic, strong) UIButton *updaterToolsButton;

// Phase 2: Launcher Home UI (Hybrid Cinematic + Glass Tabs)
@property(nonatomic, strong) UIView *homeContainer;
@property(nonatomic, strong) UIView *playTabView;
@property(nonatomic, strong) UIView *shopTabView;
@property(nonatomic, strong) UIView *settingsTabView;
@property(nonatomic, strong) UIButton *tabPlayBtn;
@property(nonatomic, strong) UIButton *tabShopBtn;
@property(nonatomic, strong) UIButton *tabSettingsBtn;
@property(nonatomic, assign) NSInteger activeTabIndex;
@property(nonatomic, strong) UILabel *brandSubLabel;
@property(nonatomic, strong) UIView *statusDot;
@property(nonatomic, strong) UILabel *serverStatusLabel;
@property(nonatomic, strong) UITextField *nicknameField;
@property(nonatomic, strong) UIButton *playButton;
@property(nonatomic, strong) UILabel *homeWarningLabel;
@property(nonatomic, strong) NSLayoutConstraint *homeColumnCenterY;

// Shop Tab state
@property(nonatomic, assign) NSInteger selectedWeaponIndex;
@property(nonatomic, strong) UILabel *shopRarityLabel;
@property(nonatomic, strong) UILabel *shopNameLabel;
@property(nonatomic, strong) UILabel *shopDescLabel;
@property(nonatomic, strong) UIProgressView *shopDmgBar;
@property(nonatomic, strong) UIProgressView *shopRateBar;
@property(nonatomic, strong) UIProgressView *shopAccBar;
@property(nonatomic, strong) UIButton *shopBuyBtn;
@property(nonatomic, strong) NSArray<UIButton *> *shopWeaponBtns;

// Settings Tab controls
@property(nonatomic, strong) UISwitch *setVoiceSwitch;
@property(nonatomic, strong) UISwitch *setCefSwitch;
@property(nonatomic, strong) UISwitch *setFpsSwitch;
@property(nonatomic, strong) UISegmentedControl *setFpsLimitSeg;
@property(nonatomic, strong) UISegmentedControl *setChatLinesSeg;
@property(nonatomic, strong) UITextField *setServerField;
@property(nonatomic, strong) UITextField *setPasswordField;
@property(nonatomic, strong) UITextField *setApiField;
@property(nonatomic, strong) UILabel *setDataLabel;

// Tools / Settings Modal
@property(nonatomic, strong) UIView *toolsBackdrop;
@property(nonatomic, strong) UIView *toolsCard;
@property(nonatomic, strong) NSLayoutConstraint *toolsCardCenterY;
@property(nonatomic, strong) UITextField *toolsServerField;
@property(nonatomic, strong) UITextField *toolsPasswordField;
@property(nonatomic, strong) UITextField *toolsApiField;
@property(nonatomic, strong) UILabel *toolsDataLabel;
@property(nonatomic, strong) UITextView *toolsCrashView;
@property(nonatomic, strong) UIButton *toolsCopyCrashBtn;

// State
@property(nonatomic, assign) BOOL startedFlow;
@property(nonatomic, assign) BOOL launchingGame;
@property(nonatomic, assign) BOOL requestedMicPrecheck;
@property(nonatomic, assign) BOOL checkedIpaUpdate;
@property(nonatomic, assign) BOOL usingFlutterLauncher;
@property(nonatomic, strong) NSTimer *queryTimer;
#if defined(RL_HAS_FLUTTER_HEADERS)
@property(nonatomic, strong, nullable) FlutterEngine *flutterEngine;
@property(nonatomic, strong, nullable) FlutterViewController *flutterVC;
@property(nonatomic, strong, nullable) FlutterMethodChannel *flutterChannel;
#endif
@end

@implementation RLLauncherViewController

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}

- (BOOL)shouldAutorotate { return YES; }
- (BOOL)prefersStatusBarHidden { return YES; }

- (void)dealloc {
    [self.queryTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RLRegisterBundledFonts();
    self.dataSync = [ZonaAppleDataSync new];
    self.view.backgroundColor = [UIColor colorWithRed:0.03 green:0.06 blue:0.12 alpha:1.0];

#if defined(RL_HAS_FLUTTER_HEADERS)
    if ([self tryAttachFlutterLauncherUI]) {
        self.usingFlutterLauncher = YES;
        return;
    }
#endif

    [self setupBackgrounds];
    [self setupSplashPhase];
    [self setupHomePhase];
    [self setupGlassTabBarAndSubTabs];
    [self setupToolsModal];

    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKeyboardIfNeeded)];
    dismissTap.cancelsTouchesInView = NO;
    [self.view addGestureRecognizer:dismissTap];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleKeyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleKeyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];

    self.splashContainer.hidden = NO;
    self.homeContainer.hidden = YES;
    self.homeContainer.alpha = 0.0;
    self.mainBgView.alpha = 0.0;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.bottomScrimLayer.frame = self.view.bounds;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.usingFlutterLauncher) return;
    if (self.startedFlow) return;
    self.startedFlow = YES;

    NSString *prevCrash = self.crashLogURL
        ? [NSString stringWithContentsOfURL:self.crashLogURL encoding:NSUTF8StringEncoding error:nil]
        : nil;
    if (prevCrash.length > 0) {
        self.toolsCrashView.text = prevCrash;
        self.toolsCrashView.hidden = NO;
        self.toolsCopyCrashBtn.hidden = NO;
        if ([ZonaAppleDataSync isGameDataReady]) {
            [self transitionToHomePhase];
            self.homeWarningLabel.text = @"Previous boot crashed — open Tools to view/copy crash log.";
            self.homeWarningLabel.hidden = NO;
            return;
        }
    }

    [self runUpdaterCheck];
}

#pragma mark - UI Construction

- (void)setupBackgrounds {
    self.splashBgView = [[UIImageView alloc] initWithImage:RLAssetImage(@"Launcher", @"background_splash.jpg")];
    self.splashBgView.contentMode = UIViewContentModeScaleAspectFill;
    self.splashBgView.clipsToBounds = YES;
    self.splashBgView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.splashBgView];

    self.mainBgView = [[UIImageView alloc] initWithImage:RLAssetImage(@"Launcher", @"background_main.jpg")];
    self.mainBgView.contentMode = UIViewContentModeScaleAspectFill;
    self.mainBgView.clipsToBounds = YES;
    self.mainBgView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.mainBgView];

    self.bottomScrimLayer = [CAGradientLayer layer];
    self.bottomScrimLayer.colors = @[
        (id)[UIColor colorWithRed:0.02 green:0.05 blue:0.12 alpha:0.15].CGColor,
        (id)[UIColor colorWithRed:0.02 green:0.05 blue:0.12 alpha:0.30].CGColor,
        (id)[UIColor colorWithRed:0.02 green:0.05 blue:0.12 alpha:0.78].CGColor
    ];
    self.bottomScrimLayer.locations = @[@0.0, @0.55, @1.0];
    [self.view.layer addSublayer:self.bottomScrimLayer];

    [NSLayoutConstraint activateConstraints:@[
        [self.splashBgView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.splashBgView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.splashBgView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.splashBgView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.mainBgView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.mainBgView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.mainBgView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.mainBgView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
}

- (void)setupSplashPhase {
    self.splashContainer = [UIView new];
    self.splashContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.splashContainer];

    self.updaterStatusLabel = [UILabel new];
    self.updaterStatusLabel.text = @"Checking game data...";
    self.updaterStatusLabel.textColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    self.updaterStatusLabel.font = RLBrandFont(12.5, UIFontWeightMedium);
    self.updaterStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.splashContainer addSubview:self.updaterStatusLabel];

    self.updaterPercentLabel = [UILabel new];
    self.updaterPercentLabel.text = @"0%";
    self.updaterPercentLabel.textColor = UIColor.whiteColor;
    self.updaterPercentLabel.font = RLDisplayFont(13);
    self.updaterPercentLabel.textAlignment = NSTextAlignmentRight;
    self.updaterPercentLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.splashContainer addSubview:self.updaterPercentLabel];

    self.progressTrack = [UIView new];
    self.progressTrack.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    self.progressTrack.layer.cornerRadius = 2.5;
    self.progressTrack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.splashContainer addSubview:self.progressTrack];

    self.progressFill = [UIView new];
    self.progressFill.backgroundColor = UIColor.whiteColor;
    self.progressFill.layer.cornerRadius = 2.5;
    self.progressFill.translatesAutoresizingMaskIntoConstraints = NO;
    [self.progressTrack addSubview:self.progressFill];

    self.progressGlowDot = [UIView new];
    self.progressGlowDot.backgroundColor = UIColor.whiteColor;
    self.progressGlowDot.layer.cornerRadius = 6;
    self.progressGlowDot.layer.shadowColor = [UIColor colorWithRed:0.35 green:0.75 blue:1.0 alpha:1.0].CGColor;
    self.progressGlowDot.layer.shadowRadius = 7;
    self.progressGlowDot.layer.shadowOpacity = 1.0;
    self.progressGlowDot.layer.shadowOffset = CGSizeZero;
    self.progressGlowDot.translatesAutoresizingMaskIntoConstraints = NO;
    [self.splashContainer addSubview:self.progressGlowDot];

    self.updaterHintLabel = [UILabel new];
    self.updaterHintLabel.text = @"Please wait and do not close the app until verification completes";
    self.updaterHintLabel.textColor = [UIColor colorWithWhite:0.86 alpha:0.86];
    self.updaterHintLabel.font = RLBrandFont(10.5, UIFontWeightRegular);
    self.updaterHintLabel.textAlignment = NSTextAlignmentCenter;
    self.updaterHintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.splashContainer addSubview:self.updaterHintLabel];

    self.updaterRetryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.updaterRetryButton setTitle:@"RESUME / RETRY" forState:UIControlStateNormal];
    [self.updaterRetryButton setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
    self.updaterRetryButton.titleLabel.font = RLDisplayFont(12.5);
    self.updaterRetryButton.backgroundColor = UIColor.whiteColor;
    self.updaterRetryButton.layer.cornerRadius = 16;
    self.updaterRetryButton.hidden = YES;
    self.updaterRetryButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.updaterRetryButton addTarget:self action:@selector(startDataDownload) forControlEvents:UIControlEventTouchUpInside];
    [self.splashContainer addSubview:self.updaterRetryButton];

    self.updaterCancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.updaterCancelButton setTitle:@"CANCEL" forState:UIControlStateNormal];
    [self.updaterCancelButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.updaterCancelButton.titleLabel.font = RLDisplayFont(12.0);
    self.updaterCancelButton.backgroundColor = [UIColor colorWithRed:0.74 green:0.16 blue:0.18 alpha:0.92];
    self.updaterCancelButton.layer.cornerRadius = 16;
    self.updaterCancelButton.hidden = YES;
    self.updaterCancelButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.updaterCancelButton addTarget:self action:@selector(cancelDataDownload) forControlEvents:UIControlEventTouchUpInside];
    [self.splashContainer addSubview:self.updaterCancelButton];

    self.updaterToolsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.updaterToolsButton setTitle:@"TOOLS" forState:UIControlStateNormal];
    [self.updaterToolsButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.updaterToolsButton.titleLabel.font = RLBrandFont(12, UIFontWeightSemibold);
    self.updaterToolsButton.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.75];
    self.updaterToolsButton.layer.cornerRadius = 16;
    self.updaterToolsButton.layer.borderWidth = 1;
    self.updaterToolsButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    self.updaterToolsButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.updaterToolsButton addTarget:self action:@selector(openToolsModal) forControlEvents:UIControlEventTouchUpInside];
    [self.splashContainer addSubview:self.updaterToolsButton];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.progressFillWidth = [self.progressFill.widthAnchor constraintEqualToConstant:12];

    [NSLayoutConstraint activateConstraints:@[
        [self.splashContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.splashContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.splashContainer.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.splashContainer.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [self.progressTrack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:44],
        [self.progressTrack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-44],
        [self.progressTrack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-42],
        [self.progressTrack.heightAnchor constraintEqualToConstant:5],

        [self.progressFill.leadingAnchor constraintEqualToAnchor:self.progressTrack.leadingAnchor],
        [self.progressFill.topAnchor constraintEqualToAnchor:self.progressTrack.topAnchor],
        [self.progressFill.bottomAnchor constraintEqualToAnchor:self.progressTrack.bottomAnchor],
        self.progressFillWidth,

        [self.progressGlowDot.centerXAnchor constraintEqualToAnchor:self.progressFill.trailingAnchor],
        [self.progressGlowDot.centerYAnchor constraintEqualToAnchor:self.progressTrack.centerYAnchor],
        [self.progressGlowDot.widthAnchor constraintEqualToConstant:12],
        [self.progressGlowDot.heightAnchor constraintEqualToConstant:12],

        [self.updaterStatusLabel.leadingAnchor constraintEqualToAnchor:self.progressTrack.leadingAnchor],
        [self.updaterStatusLabel.bottomAnchor constraintEqualToAnchor:self.progressTrack.topAnchor constant:-8],
        [self.updaterStatusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.updaterPercentLabel.leadingAnchor constant:-12],

        [self.updaterPercentLabel.trailingAnchor constraintEqualToAnchor:self.progressTrack.trailingAnchor],
        [self.updaterPercentLabel.centerYAnchor constraintEqualToAnchor:self.updaterStatusLabel.centerYAnchor],
        [self.updaterPercentLabel.widthAnchor constraintGreaterThanOrEqualToConstant:48],

        [self.updaterHintLabel.centerXAnchor constraintEqualToAnchor:self.progressTrack.centerXAnchor],
        [self.updaterHintLabel.topAnchor constraintEqualToAnchor:self.progressTrack.bottomAnchor constant:10],

        [self.updaterRetryButton.trailingAnchor constraintEqualToAnchor:self.progressTrack.trailingAnchor],
        [self.updaterRetryButton.bottomAnchor constraintEqualToAnchor:self.updaterPercentLabel.topAnchor constant:-10],
        [self.updaterRetryButton.widthAnchor constraintEqualToConstant:154],
        [self.updaterRetryButton.heightAnchor constraintEqualToConstant:34],

        [self.updaterCancelButton.trailingAnchor constraintEqualToAnchor:self.progressTrack.trailingAnchor],
        [self.updaterCancelButton.bottomAnchor constraintEqualToAnchor:self.updaterPercentLabel.topAnchor constant:-10],
        [self.updaterCancelButton.widthAnchor constraintEqualToConstant:110],
        [self.updaterCancelButton.heightAnchor constraintEqualToConstant:34],

        [self.updaterToolsButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-18],
        [self.updaterToolsButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:14],
        [self.updaterToolsButton.widthAnchor constraintEqualToConstant:74],
        [self.updaterToolsButton.heightAnchor constraintEqualToConstant:32]
    ]];
}

- (UIView *)utilityButtonWithSymbol:(NSString *)symbolName label:(NSString *)title action:(SEL)action {
    UIView *wrap = [UIView new];
    wrap.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold];
        [btn setImage:[UIImage systemImageNamed:symbolName withConfiguration:cfg] forState:UIControlStateNormal];
    } else {
        [btn setTitle:[title substringToIndex:1] forState:UIControlStateNormal];
    }
    btn.tintColor = UIColor.whiteColor;
    btn.backgroundColor = [UIColor colorWithRed:0.04 green:0.08 blue:0.16 alpha:0.65];
    btn.layer.cornerRadius = 17;
    btn.layer.borderWidth = 1;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [wrap addSubview:btn];

    UILabel *lbl = [UILabel new];
    lbl.text = title;
    lbl.textColor = [UIColor colorWithWhite:0.92 alpha:0.90];
    lbl.font = RLBrandFont(9.5, UIFontWeightMedium);
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [wrap addSubview:lbl];

    [NSLayoutConstraint activateConstraints:@[
        [btn.topAnchor constraintEqualToAnchor:wrap.topAnchor],
        [btn.centerXAnchor constraintEqualToAnchor:wrap.centerXAnchor],
        [btn.widthAnchor constraintEqualToConstant:34],
        [btn.heightAnchor constraintEqualToConstant:34],
        [lbl.topAnchor constraintEqualToAnchor:btn.bottomAnchor constant:3],
        [lbl.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor],
        [lbl.trailingAnchor constraintEqualToAnchor:wrap.trailingAnchor],
        [lbl.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor],
        [wrap.widthAnchor constraintEqualToConstant:58]
    ]];
    return wrap;
}

- (void)setupHomePhase {
    self.homeContainer = [UIView new];
    self.homeContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.homeContainer];

    self.playTabView = [UIView new];
    self.playTabView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.homeContainer addSubview:self.playTabView];

    // Center-right column (clear of character artwork on left)
    UIView *column = [UIView new];
    column.translatesAutoresizingMaskIntoConstraints = NO;
    [self.playTabView addSubview:column];

    // Brand Logo Header: [RL logo] REAL LIFE / ROLEPLAY
    UIView *brandRow = [UIView new];
    brandRow.translatesAutoresizingMaskIntoConstraints = NO;
    [column addSubview:brandRow];

    UIImageView *rlLogo = [[UIImageView alloc] initWithImage:RLAssetImage(@"Launcher", @"nt_logo.png")];
    rlLogo.contentMode = UIViewContentModeScaleAspectFit;
    rlLogo.translatesAutoresizingMaskIntoConstraints = NO;
    [brandRow addSubview:rlLogo];

    UILabel *brandTitle = [UILabel new];
    brandTitle.text = @"REAL LIFE";
    brandTitle.textColor = UIColor.whiteColor;
    brandTitle.font = RLDisplayFont(28);
    brandTitle.layer.shadowColor = [UIColor colorWithRed:0.15 green:0.55 blue:1.0 alpha:0.9].CGColor;
    brandTitle.layer.shadowRadius = 8;
    brandTitle.layer.shadowOpacity = 0.65;
    brandTitle.layer.shadowOffset = CGSizeZero;
    brandTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [brandRow addSubview:brandTitle];

    UILabel *brandSub = [UILabel new];
    brandSub.text = @"ROLEPLAY  •  SA-MP 0.3.7";
    brandSub.textColor = [UIColor colorWithRed:0.68 green:0.86 blue:1.0 alpha:0.95];
    brandSub.font = RLBrandFont(10.5, UIFontWeightSemibold);
    brandSub.lineBreakMode = NSLineBreakByTruncatingTail;
    brandSub.translatesAutoresizingMaskIntoConstraints = NO;
    [brandRow addSubview:brandSub];
    self.brandSubLabel = brandSub;

    // Live Online Status Pill (tappable to refresh query)
    UIView *statusPill = [UIView new];
    statusPill.backgroundColor = [UIColor colorWithRed:0.04 green:0.08 blue:0.16 alpha:0.78];
    statusPill.layer.cornerRadius = 15;
    statusPill.layer.borderWidth = 1;
    statusPill.layer.borderColor = [UIColor colorWithRed:0.25 green:0.62 blue:1.0 alpha:0.35].CGColor;
    statusPill.translatesAutoresizingMaskIntoConstraints = NO;
    [statusPill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(refreshServerQuery)]];
    [column addSubview:statusPill];

    self.statusDot = [UIView new];
    self.statusDot.backgroundColor = [UIColor colorWithRed:0.98 green:0.76 blue:0.20 alpha:1.0];
    self.statusDot.layer.cornerRadius = 4.5;
    self.statusDot.layer.shadowColor = self.statusDot.backgroundColor.CGColor;
    self.statusDot.layer.shadowRadius = 5;
    self.statusDot.layer.shadowOpacity = 0.9;
    self.statusDot.layer.shadowOffset = CGSizeZero;
    self.statusDot.translatesAutoresizingMaskIntoConstraints = NO;
    [statusPill addSubview:self.statusDot];

    self.serverStatusLabel = [UILabel new];
    self.serverStatusLabel.text = @"Checking server...";
    self.serverStatusLabel.textColor = [UIColor colorWithWhite:0.95 alpha:1.0];
    self.serverStatusLabel.font = RLBrandFont(12, UIFontWeightMedium);
    self.serverStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [statusPill addSubview:self.serverStatusLabel];

    // Nickname Input Container (dark translucent box + person icon + pencil icon)
    UIView *nickBox = [UIView new];
    nickBox.backgroundColor = [UIColor colorWithRed:0.04 green:0.07 blue:0.14 alpha:0.84];
    nickBox.layer.cornerRadius = 10;
    nickBox.layer.borderWidth = 1;
    nickBox.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    nickBox.translatesAutoresizingMaskIntoConstraints = NO;
    [column addSubview:nickBox];

    UIImageView *userIcon = [UIImageView new];
    if (@available(iOS 13.0, *)) {
        userIcon.image = [UIImage systemImageNamed:@"person.fill"];
    }
    userIcon.tintColor = [UIColor colorWithWhite:0.88 alpha:0.9];
    userIcon.contentMode = UIViewContentModeScaleAspectFit;
    userIcon.translatesAutoresizingMaskIntoConstraints = NO;
    [nickBox addSubview:userIcon];

    self.nicknameField = [UITextField new];
    self.nicknameField.text = RLLauncherSavedNickname();
    self.nicknameField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Enter Nickname (e.g. John_Doe)" attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.62 alpha:1.0]
    }];
    self.nicknameField.textColor = UIColor.whiteColor;
    self.nicknameField.font = RLBrandFont(14, UIFontWeightSemibold);
    self.nicknameField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.nicknameField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.nicknameField.returnKeyType = UIReturnKeyDone;
    self.nicknameField.delegate = self;
    self.nicknameField.translatesAutoresizingMaskIntoConstraints = NO;
    [nickBox addSubview:self.nicknameField];

    UIImageView *editIcon = [UIImageView new];
    if (@available(iOS 13.0, *)) {
        editIcon.image = [UIImage systemImageNamed:@"pencil"];
    }
    editIcon.tintColor = [UIColor colorWithWhite:0.70 alpha:0.85];
    editIcon.contentMode = UIViewContentModeScaleAspectFit;
    editIcon.translatesAutoresizingMaskIntoConstraints = NO;
    [nickBox addSubview:editIcon];

    // Primary Solid White PLAY > Button (exact signature CTA from TikTok 00:09)
    self.playButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.playButton setTitle:@"PLAY   >" forState:UIControlStateNormal];
    [self.playButton setTitleColor:[UIColor colorWithRed:0.05 green:0.07 blue:0.12 alpha:1.0] forState:UIControlStateNormal];
    self.playButton.titleLabel.font = RLDisplayFont(15.5);
    self.playButton.backgroundColor = UIColor.whiteColor;
    self.playButton.layer.cornerRadius = 10;
    self.playButton.layer.shadowColor = [UIColor colorWithRed:0.25 green:0.65 blue:1.0 alpha:0.6].CGColor;
    self.playButton.layer.shadowRadius = 12;
    self.playButton.layer.shadowOpacity = 0.5;
    self.playButton.layer.shadowOffset = CGSizeMake(0, 4);
    self.playButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.playButton addTarget:self action:@selector(handlePlayTap) forControlEvents:UIControlEventTouchUpInside];
    [column addSubview:self.playButton];

    self.homeWarningLabel = [UILabel new];
    self.homeWarningLabel.textColor = [UIColor colorWithRed:1.0 green:0.68 blue:0.42 alpha:1.0];
    self.homeWarningLabel.font = RLBrandFont(11, UIFontWeightMedium);
    self.homeWarningLabel.textAlignment = NSTextAlignmentCenter;
    self.homeWarningLabel.numberOfLines = 2;
    self.homeWarningLabel.hidden = YES;
    self.homeWarningLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [column addSubview:self.homeWarningLabel];

    // Far-right vertical utility strip (Facebook / Discord / Website at top, Tools at bottom)
    UIView *fbBtn = [self utilityButtonWithSymbol:@"person.2.fill" label:@"Community" action:@selector(openDiscordLink)];
    UIView *dcBtn = [self utilityButtonWithSymbol:@"bubble.left.and.bubble.right.fill" label:@"Discord" action:@selector(openDiscordLink)];
    UIView *webBtn = [self utilityButtonWithSymbol:@"globe" label:@"Server" action:@selector(refreshServerQuery)];
    UIStackView *topRightStrip = [[UIStackView alloc] initWithArrangedSubviews:@[fbBtn, dcBtn, webBtn]];
    topRightStrip.axis = UILayoutConstraintAxisVertical;
    topRightStrip.spacing = 12;
    topRightStrip.alignment = UIStackViewAlignmentCenter;
    topRightStrip.translatesAutoresizingMaskIntoConstraints = NO;
    [self.playTabView addSubview:topRightStrip];

    UIView *toolsBtn = [self utilityButtonWithSymbol:@"wrench.and.screwdriver.fill" label:@"Settings" action:@selector(selectSettingsTab)];
    [self.playTabView addSubview:toolsBtn];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.homeColumnCenterY = [column.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:12];
    [NSLayoutConstraint activateConstraints:@[
        [self.homeContainer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.homeContainer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.homeContainer.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.homeContainer.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [self.playTabView.leadingAnchor constraintEqualToAnchor:self.homeContainer.leadingAnchor],
        [self.playTabView.trailingAnchor constraintEqualToAnchor:self.homeContainer.trailingAnchor],
        [self.playTabView.topAnchor constraintEqualToAnchor:self.homeContainer.topAnchor],
        [self.playTabView.bottomAnchor constraintEqualToAnchor:self.homeContainer.bottomAnchor],

        // Place main column neatly in the center-right open space
        self.homeColumnCenterY,
        [column.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor constant:68],
        [column.widthAnchor constraintEqualToConstant:262],

        [brandRow.topAnchor constraintEqualToAnchor:column.topAnchor],
        [brandRow.centerXAnchor constraintEqualToAnchor:column.centerXAnchor],
        [brandRow.widthAnchor constraintLessThanOrEqualToConstant:262],
        [rlLogo.leadingAnchor constraintEqualToAnchor:brandRow.leadingAnchor],
        [rlLogo.centerYAnchor constraintEqualToAnchor:brandRow.centerYAnchor],
        [rlLogo.widthAnchor constraintEqualToConstant:58],
        [rlLogo.heightAnchor constraintEqualToConstant:44],
        [brandTitle.leadingAnchor constraintEqualToAnchor:rlLogo.trailingAnchor constant:8],
        [brandTitle.topAnchor constraintEqualToAnchor:brandRow.topAnchor],
        [brandTitle.trailingAnchor constraintLessThanOrEqualToAnchor:brandRow.trailingAnchor],
        [brandSub.leadingAnchor constraintEqualToAnchor:brandTitle.leadingAnchor],
        [brandSub.trailingAnchor constraintLessThanOrEqualToAnchor:brandRow.trailingAnchor],
        [brandSub.topAnchor constraintEqualToAnchor:brandTitle.bottomAnchor constant:-3],
        [brandSub.bottomAnchor constraintEqualToAnchor:brandRow.bottomAnchor],

        [statusPill.topAnchor constraintEqualToAnchor:brandRow.bottomAnchor constant:16],
        [statusPill.centerXAnchor constraintEqualToAnchor:column.centerXAnchor],
        [statusPill.heightAnchor constraintEqualToConstant:30],
        [self.statusDot.leadingAnchor constraintEqualToAnchor:statusPill.leadingAnchor constant:12],
        [self.statusDot.centerYAnchor constraintEqualToAnchor:statusPill.centerYAnchor],
        [self.statusDot.widthAnchor constraintEqualToConstant:9],
        [self.statusDot.heightAnchor constraintEqualToConstant:9],
        [self.serverStatusLabel.leadingAnchor constraintEqualToAnchor:self.statusDot.trailingAnchor constant:8],
        [self.serverStatusLabel.trailingAnchor constraintEqualToAnchor:statusPill.trailingAnchor constant:-14],
        [self.serverStatusLabel.centerYAnchor constraintEqualToAnchor:statusPill.centerYAnchor],

        [nickBox.topAnchor constraintEqualToAnchor:statusPill.bottomAnchor constant:12],
        [nickBox.leadingAnchor constraintEqualToAnchor:column.leadingAnchor],
        [nickBox.trailingAnchor constraintEqualToAnchor:column.trailingAnchor],
        [nickBox.heightAnchor constraintEqualToConstant:42],
        [userIcon.leadingAnchor constraintEqualToAnchor:nickBox.leadingAnchor constant:12],
        [userIcon.centerYAnchor constraintEqualToAnchor:nickBox.centerYAnchor],
        [userIcon.widthAnchor constraintEqualToConstant:16],
        [userIcon.heightAnchor constraintEqualToConstant:16],
        [self.nicknameField.leadingAnchor constraintEqualToAnchor:userIcon.trailingAnchor constant:10],
        [self.nicknameField.trailingAnchor constraintEqualToAnchor:editIcon.leadingAnchor constant:-8],
        [self.nicknameField.topAnchor constraintEqualToAnchor:nickBox.topAnchor],
        [self.nicknameField.bottomAnchor constraintEqualToAnchor:nickBox.bottomAnchor],
        [editIcon.trailingAnchor constraintEqualToAnchor:nickBox.trailingAnchor constant:-12],
        [editIcon.centerYAnchor constraintEqualToAnchor:nickBox.centerYAnchor],
        [editIcon.widthAnchor constraintEqualToConstant:14],
        [editIcon.heightAnchor constraintEqualToConstant:14],

        [self.playButton.topAnchor constraintEqualToAnchor:nickBox.bottomAnchor constant:12],
        [self.playButton.leadingAnchor constraintEqualToAnchor:column.leadingAnchor],
        [self.playButton.trailingAnchor constraintEqualToAnchor:column.trailingAnchor],
        [self.playButton.heightAnchor constraintEqualToConstant:42],

        [self.homeWarningLabel.topAnchor constraintEqualToAnchor:self.playButton.bottomAnchor constant:10],
        [self.homeWarningLabel.leadingAnchor constraintEqualToAnchor:column.leadingAnchor],
        [self.homeWarningLabel.trailingAnchor constraintEqualToAnchor:column.trailingAnchor],
        [self.homeWarningLabel.bottomAnchor constraintEqualToAnchor:column.bottomAnchor],

        [topRightStrip.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [topRightStrip.topAnchor constraintEqualToAnchor:safe.topAnchor constant:18],

        [toolsBtn.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [toolsBtn.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16]
    ]];
}

#pragma mark - Hybrid Glass Top Tab Bar (PLAY | SHOP | SETTINGS)

- (void)setupGlassTabBarAndSubTabs {
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;

    // 1. Floating Glass Top Tab Bar
    UIView *tabBar = [UIView new];
    tabBar.backgroundColor = [UIColor colorWithRed:0.03 green:0.06 blue:0.13 alpha:0.74];
    tabBar.layer.cornerRadius = 18;
    tabBar.layer.borderWidth = 1;
    tabBar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    tabBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.homeContainer addSubview:tabBar];

    auto makeTabBtn = ^UIButton *(NSString *title, SEL act) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
        b.titleLabel.font = RLDisplayFont(11.5);
        b.layer.cornerRadius = 14;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
        [b addTarget:self action:act forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    self.tabPlayBtn = makeTabBtn(@"PLAY", @selector(selectPlayTab));
    self.tabShopBtn = makeTabBtn(@"SHOP", @selector(selectShopTab));
    self.tabSettingsBtn = makeTabBtn(@"SETTINGS", @selector(selectSettingsTab));

    UIStackView *tabStack = [[UIStackView alloc] initWithArrangedSubviews:@[self.tabPlayBtn, self.tabShopBtn, self.tabSettingsBtn]];
    tabStack.axis = UILayoutConstraintAxisHorizontal;
    tabStack.spacing = 4;
    tabStack.translatesAutoresizingMaskIntoConstraints = NO;
    [tabBar addSubview:tabStack];

    // 2. Shop Showcase Tab (Glass Card)
    self.shopTabView = [UIView new];
    self.shopTabView.hidden = YES;
    self.shopTabView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.homeContainer addSubview:self.shopTabView];

    UIView *shopCard = [UIView new];
    shopCard.backgroundColor = [UIColor colorWithRed:0.04 green:0.07 blue:0.15 alpha:0.86];
    shopCard.layer.cornerRadius = 16;
    shopCard.layer.borderWidth = 1;
    shopCard.layer.borderColor = [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:0.35].CGColor;
    shopCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.shopTabView addSubview:shopCard];

    self.shopRarityLabel = [UILabel new];
    self.shopRarityLabel.font = RLDisplayFont(10.5);
    self.shopNameLabel = [UILabel new];
    self.shopNameLabel.font = RLDisplayFont(18);
    self.shopNameLabel.textColor = UIColor.whiteColor;
    self.shopDescLabel = [UILabel new];
    self.shopDescLabel.font = RLBrandFont(11.5, UIFontWeightRegular);
    self.shopDescLabel.textColor = [UIColor colorWithRed:0.74 green:0.82 blue:0.92 alpha:1.0];
    self.shopDescLabel.numberOfLines = 2;

    auto makeStatRow = ^UIView *(NSString *label, UIProgressView * __strong *outBar, UIColor *tint) {
        UIStackView *row = [UIStackView new];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.spacing = 8;
        row.alignment = UIStackViewAlignmentCenter;
        UILabel *l = [UILabel new];
        l.text = label;
        l.font = RLBrandFont(10.5, UIFontWeightSemibold);
        l.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
        [l.widthAnchor constraintEqualToConstant:66].active = YES;
        UIProgressView *pb = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        pb.progressTintColor = tint;
        pb.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        pb.layer.cornerRadius = 3;
        pb.clipsToBounds = YES;
        [row addArrangedSubview:l];
        [row addArrangedSubview:pb];
        *outBar = pb;
        return row;
    };
    UIView *dmgRow = makeStatRow(@"DAMAGE", &_shopDmgBar, [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0]);
    UIView *rateRow = makeStatRow(@"FIRE RATE", &_shopRateBar, [UIColor colorWithRed:0.96 green:0.62 blue:0.04 alpha:1.0]);
    UIView *accRow = makeStatRow(@"ACCURACY", &_shopAccBar, [UIColor colorWithRed:0.06 green:0.73 blue:0.51 alpha:1.0]);

    auto makeSkinBtn = ^UIButton *(NSString *t, NSInteger tag) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:t forState:UIControlStateNormal];
        b.titleLabel.font = RLBrandFont(11.5, UIFontWeightSemibold);
        b.layer.cornerRadius = 9;
        b.layer.borderWidth = 1;
        b.tag = tag;
        [b addTarget:self action:@selector(handleShopWeaponSelect:) forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    self.shopWeaponBtns = @[
        makeSkinBtn(@"Deagle • Cyber Ice", 0),
        makeSkinBtn(@"AK-47 • Obsidian Gold", 1),
        makeSkinBtn(@"M4A1 • Neon Phantom", 2)
    ];
    UIStackView *skinRow = [[UIStackView alloc] initWithArrangedSubviews:self.shopWeaponBtns];
    skinRow.axis = UILayoutConstraintAxisHorizontal;
    skinRow.spacing = 8;
    skinRow.distribution = UIStackViewDistributionFillEqually;

    self.shopBuyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.shopBuyBtn setTitleColor:[UIColor colorWithRed:0.05 green:0.07 blue:0.12 alpha:1.0] forState:UIControlStateNormal];
    self.shopBuyBtn.titleLabel.font = RLDisplayFont(13);
    self.shopBuyBtn.backgroundColor = UIColor.whiteColor;
    self.shopBuyBtn.layer.cornerRadius = 10;
    [self.shopBuyBtn addTarget:self action:@selector(handleShopBuyTap) forControlEvents:UIControlEventTouchUpInside];

    UILabel *vipHint = [UILabel new];
    vipHint.text = @"VIP Gold • VIP Platinum • Starter Cash — available in-game store";
    vipHint.font = RLBrandFont(10.5, UIFontWeightMedium);
    vipHint.textColor = [UIColor colorWithRed:0.58 green:0.66 blue:0.78 alpha:1.0];

    UIStackView *shopStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.shopRarityLabel, self.shopNameLabel, self.shopDescLabel,
        dmgRow, rateRow, accRow, skinRow, self.shopBuyBtn, vipHint
    ]];
    shopStack.axis = UILayoutConstraintAxisVertical;
    shopStack.spacing = 7;
    shopStack.translatesAutoresizingMaskIntoConstraints = NO;
    [shopCard addSubview:shopStack];

    // 3. Settings Tab (Full Two-Column Glass Panel)
    self.settingsTabView = [UIView new];
    self.settingsTabView.hidden = YES;
    self.settingsTabView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.homeContainer addSubview:self.settingsTabView];

    UIView *setCard = [UIView new];
    setCard.backgroundColor = [UIColor colorWithRed:0.04 green:0.07 blue:0.15 alpha:0.88];
    setCard.layer.cornerRadius = 16;
    setCard.layer.borderWidth = 1;
    setCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    setCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.settingsTabView addSubview:setCard];

    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    BOOL voiceOn = ([ud objectForKey:RLPrefVoiceEnabledKey] == nil) ? YES : [ud boolForKey:RLPrefVoiceEnabledKey];
    BOOL cefOn = ([ud objectForKey:RLPrefCefEnabledKey] == nil) ? YES : [ud boolForKey:RLPrefCefEnabledKey];
    BOOL fpsOn = ([ud objectForKey:RLPrefShowFpsKey] == nil) ? YES : [ud boolForKey:RLPrefShowFpsKey];
    NSInteger fpsLim = [ud integerForKey:RLPrefFpsLimitKey] ?: 60;
    NSInteger chatLines = [ud integerForKey:RLPrefChatLinesKey] ?: 8;

    auto makeToggleRow = ^UIView *(NSString *title, BOOL on, UISwitch * __strong *outSw) {
        UIStackView *r = [UIStackView new];
        r.axis = UILayoutConstraintAxisHorizontal;
        r.alignment = UIStackViewAlignmentCenter;
        UILabel *l = [UILabel new];
        l.text = title;
        l.font = RLBrandFont(12, UIFontWeightSemibold);
        l.textColor = UIColor.whiteColor;
        UISwitch *sw = [UISwitch new];
        sw.on = on;
        sw.onTintColor = [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0];
        sw.transform = CGAffineTransformMakeScale(0.82, 0.82);
        [sw addTarget:self action:@selector(handleSettingsControlChanged) forControlEvents:UIControlEventValueChanged];
        [r addArrangedSubview:l];
        [r addArrangedSubview:sw];
        *outSw = sw;
        return r;
    };

    UIView *rowVoice = makeToggleRow(@"Voice Chat (SampVoice)", voiceOn, &_setVoiceSwitch);
    UIView *rowCef = makeToggleRow(@"CEF WebView Overlay", cefOn, &_setCefSwitch);
    UIView *rowFps = makeToggleRow(@"Show FPS Counter", fpsOn, &_setFpsSwitch);

    self.setFpsLimitSeg = [[UISegmentedControl alloc] initWithItems:@[@"30 FPS", @"60 FPS", @"90 FPS", @"120 FPS"]];
    self.setFpsLimitSeg.selectedSegmentIndex = (fpsLim <= 30) ? 0 : (fpsLim <= 60 ? 1 : (fpsLim <= 90 ? 2 : 3));
    [self.setFpsLimitSeg addTarget:self action:@selector(handleSettingsControlChanged) forControlEvents:UIControlEventValueChanged];

    self.setChatLinesSeg = [[UISegmentedControl alloc] initWithItems:@[@"6 Lines", @"9 Lines", @"12 Lines", @"15 Lines"]];
    self.setChatLinesSeg.selectedSegmentIndex = (chatLines <= 6) ? 0 : (chatLines <= 9 ? 1 : (chatLines <= 12 ? 2 : 3));
    [self.setChatLinesSeg addTarget:self action:@selector(handleSettingsControlChanged) forControlEvents:UIControlEventValueChanged];

    UIStackView *leftCol = [[UIStackView alloc] initWithArrangedSubviews:@[
        rowVoice, rowCef, rowFps, self.setFpsLimitSeg, self.setChatLinesSeg
    ]];
    leftCol.axis = UILayoutConstraintAxisVertical;
    leftCol.spacing = 8;

    NSString *curSrv = [NSString stringWithFormat:@"%@:%ld", RLLauncherResolvedServerHost(), (long)RLLauncherResolvedServerPort()];
    self.setServerField = [self modalFieldWithPlaceholder:@"Server IP:Port" text:curSrv];
    self.setPasswordField = [self modalFieldWithPlaceholder:@"Server Password (optional)" text:RLLauncherSavedPassword()];
    self.setPasswordField.secureTextEntry = YES;
    self.setApiField = [self modalFieldWithPlaceholder:@"Data API URL" text:RLLauncherDefaultAPIBase()];

    self.setDataLabel = [UILabel new];
    self.setDataLabel.text = [ZonaAppleDataSync gameDataDiagnostic];
    self.setDataLabel.font = RLBrandFont(10.5, UIFontWeightRegular);
    self.setDataLabel.textColor = [UIColor colorWithRed:0.65 green:0.84 blue:1.0 alpha:1.0];
    self.setDataLabel.numberOfLines = 2;

    auto makeSetBtn = ^UIButton *(NSString *t, UIColor *bg, UIColor *fg, SEL act) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:t forState:UIControlStateNormal];
        [b setTitleColor:fg forState:UIControlStateNormal];
        b.titleLabel.font = RLBrandFont(11.5, UIFontWeightSemibold);
        b.backgroundColor = bg;
        b.layer.cornerRadius = 8;
        [b addTarget:self action:act forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    UIButton *sSave = makeSetBtn(@"Save", UIColor.whiteColor, UIColor.blackColor, @selector(saveSettingsTab));
    UIButton *sUpd = makeSetBtn(@"Update", [UIColor colorWithRed:0.12 green:0.46 blue:0.95 alpha:1.0], UIColor.whiteColor, @selector(updateDataFromSettingsTab));
    UIButton *sRep = makeSetBtn(@"Repair", [UIColor colorWithRed:0.80 green:0.46 blue:0.10 alpha:1.0], UIColor.whiteColor, @selector(confirmRepairDataFromTools));
    UIButton *sLog = makeSetBtn(@"Logs", [UIColor colorWithWhite:0.22 alpha:1.0], UIColor.whiteColor, @selector(shareOrCopyCrashLog));
    UIStackView *setBtnRow = [[UIStackView alloc] initWithArrangedSubviews:@[sSave, sUpd, sRep, sLog]];
    setBtnRow.axis = UILayoutConstraintAxisHorizontal;
    setBtnRow.spacing = 6;
    setBtnRow.distribution = UIStackViewDistributionFillEqually;

    UIStackView *rightCol = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.setServerField, self.setPasswordField, self.setApiField, self.setDataLabel, setBtnRow
    ]];
    rightCol.axis = UILayoutConstraintAxisVertical;
    rightCol.spacing = 8;

    UIStackView *cols = [[UIStackView alloc] initWithArrangedSubviews:@[leftCol, rightCol]];
    cols.axis = UILayoutConstraintAxisHorizontal;
    cols.spacing = 16;
    cols.distribution = UIStackViewDistributionFillEqually;
    cols.alignment = UIStackViewAlignmentTop;
    cols.translatesAutoresizingMaskIntoConstraints = NO;
    [setCard addSubview:cols];

    [NSLayoutConstraint activateConstraints:@[
        [tabBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [tabBar.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [tabBar.heightAnchor constraintEqualToConstant:36],
        [tabStack.leadingAnchor constraintEqualToAnchor:tabBar.leadingAnchor constant:4],
        [tabStack.trailingAnchor constraintEqualToAnchor:tabBar.trailingAnchor constant:-4],
        [tabStack.topAnchor constraintEqualToAnchor:tabBar.topAnchor constant:4],
        [tabStack.bottomAnchor constraintEqualToAnchor:tabBar.bottomAnchor constant:-4],

        [self.shopTabView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.shopTabView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.shopTabView.topAnchor constraintEqualToAnchor:tabBar.bottomAnchor constant:12],
        [self.shopTabView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [shopCard.centerXAnchor constraintEqualToAnchor:self.shopTabView.centerXAnchor],
        [shopCard.centerYAnchor constraintEqualToAnchor:self.shopTabView.centerYAnchor],
        [shopCard.widthAnchor constraintLessThanOrEqualToConstant:520],
        [shopCard.widthAnchor constraintEqualToAnchor:self.shopTabView.widthAnchor multiplier:0.92],
        [shopStack.leadingAnchor constraintEqualToAnchor:shopCard.leadingAnchor constant:16],
        [shopStack.trailingAnchor constraintEqualToAnchor:shopCard.trailingAnchor constant:-16],
        [shopStack.topAnchor constraintEqualToAnchor:shopCard.topAnchor constant:14],
        [shopStack.bottomAnchor constraintEqualToAnchor:shopCard.bottomAnchor constant:-14],
        [skinRow.heightAnchor constraintEqualToConstant:32],
        [self.shopBuyBtn.heightAnchor constraintEqualToConstant:36],

        [self.settingsTabView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.settingsTabView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.settingsTabView.topAnchor constraintEqualToAnchor:tabBar.bottomAnchor constant:12],
        [self.settingsTabView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [setCard.centerXAnchor constraintEqualToAnchor:self.settingsTabView.centerXAnchor],
        [setCard.centerYAnchor constraintEqualToAnchor:self.settingsTabView.centerYAnchor],
        [setCard.widthAnchor constraintLessThanOrEqualToConstant:580],
        [setCard.widthAnchor constraintEqualToAnchor:self.settingsTabView.widthAnchor multiplier:0.96],
        [cols.leadingAnchor constraintEqualToAnchor:setCard.leadingAnchor constant:16],
        [cols.trailingAnchor constraintEqualToAnchor:setCard.trailingAnchor constant:-16],
        [cols.topAnchor constraintEqualToAnchor:setCard.topAnchor constant:14],
        [cols.bottomAnchor constraintEqualToAnchor:setCard.bottomAnchor constant:-14],
        [self.setServerField.heightAnchor constraintEqualToConstant:32],
        [self.setPasswordField.heightAnchor constraintEqualToConstant:32],
        [self.setApiField.heightAnchor constraintEqualToConstant:32],
        [setBtnRow.heightAnchor constraintEqualToConstant:34]
    ]];

    [self.homeContainer bringSubviewToFront:tabBar];
    [self selectShopWeaponAtIndex:0];
    [self switchToTab:0];
}

- (void)selectPlayTab { [self switchToTab:0]; }
- (void)selectShopTab { [self switchToTab:1]; }
- (void)selectSettingsTab {
    self.setServerField.text = [NSString stringWithFormat:@"%@:%ld", RLLauncherResolvedServerHost(), (long)RLLauncherResolvedServerPort()];
    self.setPasswordField.text = RLLauncherSavedPassword();
    self.setApiField.text = RLLauncherDefaultAPIBase();
    self.setDataLabel.text = [ZonaAppleDataSync gameDataDiagnostic];
    [self switchToTab:2];
}

- (void)switchToTab:(NSInteger)index {
    self.activeTabIndex = index;
    [self.view endEditing:YES];
    self.playTabView.hidden = (index != 0);
    self.shopTabView.hidden = (index != 1);
    self.settingsTabView.hidden = (index != 2);

    NSArray<UIButton *> *btns = @[self.tabPlayBtn, self.tabShopBtn, self.tabSettingsBtn];
    for (NSInteger i = 0; i < (NSInteger)btns.count; ++i) {
        BOOL active = (i == index);
        btns[i].backgroundColor = active ? UIColor.whiteColor : UIColor.clearColor;
        [btns[i] setTitleColor:(active ? [UIColor colorWithRed:0.05 green:0.07 blue:0.12 alpha:1.0]
                                       : [UIColor colorWithWhite:0.86 alpha:0.90])
                      forState:UIControlStateNormal];
    }
}

- (void)handleShopWeaponSelect:(UIButton *)sender {
    [self selectShopWeaponAtIndex:sender.tag];
}

- (void)selectShopWeaponAtIndex:(NSInteger)idx {
    self.selectedWeaponIndex = idx;
    struct SkinInfo { NSString *rarity; UIColor *col; NSString *name; NSString *desc; NSString *price; float dmg, rate, acc; };
    SkinInfo skins[3] = {
        { @"EPIC", [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0], @"Desert Eagle — Cyber Ice", @"Custom 3D Model • Glowing Cyan Trim • Kill Feed Tag", @"$4.00", 0.92f, 0.68f, 0.86f },
        { @"LEGENDARY", [UIColor colorWithRed:0.96 green:0.62 blue:0.04 alpha:1.0], @"AK-47 — Obsidian Gold", @"Engraved Gold Receiver • Tactical Stock • VIP Sound", @"$6.00", 0.88f, 0.82f, 0.78f },
        { @"MYTHIC", [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0], @"M4A1 — Neon Phantom", @"Holographic Sight • Carbon Stock • Neon Glow Lines", @"$7.00", 0.84f, 0.91f, 0.93f }
    };
    if (idx < 0 || idx > 2) idx = 0;
    const SkinInfo &s = skins[idx];
    self.shopRarityLabel.text = s.rarity;
    self.shopRarityLabel.textColor = s.col;
    self.shopNameLabel.text = s.name;
    self.shopDescLabel.text = s.desc;
    [self.shopDmgBar setProgress:s.dmg animated:YES];
    [self.shopRateBar setProgress:s.rate animated:YES];
    [self.shopAccBar setProgress:s.acc animated:YES];
    [self.shopBuyBtn setTitle:[NSString stringWithFormat:@"BUY  %@", s.price] forState:UIControlStateNormal];
    for (NSInteger i = 0; i < (NSInteger)self.shopWeaponBtns.count; ++i) {
        BOOL sel = (i == idx);
        UIButton *b = self.shopWeaponBtns[i];
        b.backgroundColor = sel ? [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:0.22] : [UIColor colorWithWhite:1.0 alpha:0.06];
        b.layer.borderColor = sel ? [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:0.85].CGColor : [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        [b setTitleColor:sel ? UIColor.whiteColor : [UIColor colorWithWhite:0.78 alpha:1.0] forState:UIControlStateNormal];
    }
}

- (void)handleShopBuyTap {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"In-Game Store"
                                                               message:@"Connect to Real Life Roleplay to complete your store purchase."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)handleSettingsControlChanged {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setBool:self.setVoiceSwitch.on forKey:RLPrefVoiceEnabledKey];
    [ud setBool:self.setCefSwitch.on forKey:RLPrefCefEnabledKey];
    [ud setBool:self.setFpsSwitch.on forKey:RLPrefShowFpsKey];
    static const NSInteger kFpsVals[4] = {30, 60, 90, 120};
    static const NSInteger kChatVals[4] = {6, 9, 12, 15};
    NSInteger fi = MAX(0, MIN(3, self.setFpsLimitSeg.selectedSegmentIndex));
    NSInteger ci = MAX(0, MIN(3, self.setChatLinesSeg.selectedSegmentIndex));
    [ud setInteger:kFpsVals[fi] forKey:RLPrefFpsLimitKey];
    [ud setInteger:kChatVals[ci] forKey:RLPrefChatLinesKey];
    [ud synchronize];
}

- (void)saveSettingsTab {
    [self handleSettingsControlChanged];
    NSString *srv = [self.setServerField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *pass = self.setPasswordField.text ?: @"";
    NSString *api = [self.setApiField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (srv.length > 0) {
        NSString *host = nil; NSInteger port = 7777;
        RLParseHostPort(srv, &host, &port);
        [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithFormat:@"%@:%ld", host, (long)port] forKey:RLPrefServerAddrKey];
    }
    [NSUserDefaults.standardUserDefaults setObject:pass forKey:RLPrefServerPassKey];
    if (api.length > 0) [NSUserDefaults.standardUserDefaults setObject:api forKey:RLPrefAPIURLKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    [self.view endEditing:YES];
    [self refreshServerQuery];
    self.setDataLabel.text = @"Settings saved & server pinged!";
}

- (void)updateDataFromSettingsTab {
    [self saveSettingsTab];
    self.splashContainer.hidden = NO;
    self.splashContainer.alpha = 1.0;
    self.homeContainer.hidden = YES;
    self.homeContainer.alpha = 0.0;
    self.mainBgView.alpha = 0.0;
    [self startDataDownloadForce:NO];
}

- (void)shareOrCopyCrashLog {
    NSString *logText = self.crashLogURL ? [NSString stringWithContentsOfURL:self.crashLogURL encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!logText.length) {
        self.setDataLabel.text = @"No crash logs recorded.";
        return;
    }
    UIPasteboard.generalPasteboard.string = logText;
    self.setDataLabel.text = @"Crash log copied to clipboard!";
}

- (UITextField *)modalFieldWithPlaceholder:(NSString *)placeholder text:(NSString *)text {
    UITextField *f = [UITextField new];
    f.text = text;
    f.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.55 alpha:1.0]
    }];
    f.textColor = UIColor.whiteColor;
    f.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightMedium];
    f.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    f.layer.cornerRadius = 9;
    f.layer.borderWidth = 1;
    f.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.returnKeyType = UIReturnKeyDone;
    f.delegate = self;
    f.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    f.leftViewMode = UITextFieldViewModeAlways;
    return f;
}

- (void)setupToolsModal {
    self.toolsBackdrop = [UIView new];
    self.toolsBackdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.68];
    self.toolsBackdrop.hidden = YES;
    self.toolsBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.toolsBackdrop];

    UIView *card = [UIView new];
    card.backgroundColor = [UIColor colorWithRed:0.05 green:0.08 blue:0.15 alpha:0.97];
    card.layer.cornerRadius = 16;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [UIColor colorWithRed:0.22 green:0.58 blue:1.0 alpha:0.55].CGColor;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.toolsBackdrop addSubview:card];
    self.toolsCard = card;

    UILabel *title = [UILabel new];
    title.text = @"LAUNCHER TOOLS & SERVER SETTINGS";
    title.textColor = UIColor.whiteColor;
    title.font = RLDisplayFont(15);

    NSString *curServer = [NSString stringWithFormat:@"%@:%ld", RLLauncherResolvedServerHost(), (long)RLLauncherResolvedServerPort()];
    self.toolsServerField = [self modalFieldWithPlaceholder:@"Server IP:Port (e.g. 192.168.100.210:7777)" text:curServer];
    self.toolsPasswordField = [self modalFieldWithPlaceholder:@"Server Password (optional)" text:RLLauncherSavedPassword()];
    self.toolsPasswordField.secureTextEntry = YES;
    self.toolsApiField = [self modalFieldWithPlaceholder:@"Data API URL (http://...)" text:RLLauncherDefaultAPIBase()];

    self.toolsDataLabel = [UILabel new];
    self.toolsDataLabel.text = [ZonaAppleDataSync gameDataDiagnostic];
    self.toolsDataLabel.textColor = [UIColor colorWithRed:0.65 green:0.84 blue:1.0 alpha:1.0];
    self.toolsDataLabel.font = RLBrandFont(11, UIFontWeightRegular);
    self.toolsDataLabel.numberOfLines = 2;

    self.toolsCrashView = [UITextView new];
    self.toolsCrashView.backgroundColor = [UIColor colorWithRed:0.16 green:0.05 blue:0.06 alpha:1.0];
    self.toolsCrashView.textColor = [UIColor colorWithRed:1.0 green:0.82 blue:0.82 alpha:1.0];
    self.toolsCrashView.font = [UIFont monospacedSystemFontOfSize:9.5 weight:UIFontWeightRegular];
    self.toolsCrashView.editable = NO;
    self.toolsCrashView.layer.cornerRadius = 8;
    self.toolsCrashView.hidden = YES;

    auto makeBtn = ^UIButton *(NSString *t, UIColor *bg, UIColor *fg, SEL act) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:t forState:UIControlStateNormal];
        [b setTitleColor:fg forState:UIControlStateNormal];
        b.titleLabel.font = RLBrandFont(12.5, UIFontWeightSemibold);
        b.backgroundColor = bg;
        b.layer.cornerRadius = 9;
        [b addTarget:self action:act forControlEvents:UIControlEventTouchUpInside];
        return b;
    };

    UIButton *saveBtn = makeBtn(@"Save & Ping", UIColor.whiteColor, UIColor.blackColor, @selector(saveToolsSettings));
    UIButton *syncBtn = makeBtn(@"Update Data", [UIColor colorWithRed:0.12 green:0.46 blue:0.95 alpha:1.0], UIColor.whiteColor, @selector(resyncDataFromTools));
    UIButton *repairBtn = makeBtn(@"Repair Data", [UIColor colorWithRed:0.80 green:0.46 blue:0.10 alpha:1.0], UIColor.whiteColor, @selector(confirmRepairDataFromTools));
    self.toolsCopyCrashBtn = makeBtn(@"Copy Crash", [UIColor colorWithRed:0.75 green:0.20 blue:0.22 alpha:1.0], UIColor.whiteColor, @selector(copyCrashFromTools));
    self.toolsCopyCrashBtn.hidden = YES;
    UIButton *closeBtn = makeBtn(@"Close", [UIColor colorWithWhite:0.22 alpha:1.0], UIColor.whiteColor, @selector(closeToolsModal));

    UIStackView *btnRow = [[UIStackView alloc] initWithArrangedSubviews:@[saveBtn, syncBtn, repairBtn, self.toolsCopyCrashBtn, closeBtn]];
    btnRow.axis = UILayoutConstraintAxisHorizontal;
    btnRow.spacing = 8;
    btnRow.distribution = UIStackViewDistributionFillEqually;

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        title, self.toolsServerField, self.toolsPasswordField, self.toolsApiField,
        self.toolsDataLabel, self.toolsCrashView, btnRow
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.toolsCardCenterY = [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [self.toolsBackdrop.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.toolsBackdrop.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.toolsBackdrop.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.toolsBackdrop.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        self.toolsCardCenterY,
        [card.widthAnchor constraintLessThanOrEqualToConstant:480],
        [card.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.86],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        [self.toolsServerField.heightAnchor constraintEqualToConstant:34],
        [self.toolsPasswordField.heightAnchor constraintEqualToConstant:34],
        [self.toolsApiField.heightAnchor constraintEqualToConstant:34],
        [self.toolsCrashView.heightAnchor constraintEqualToConstant:88],
        [btnRow.heightAnchor constraintEqualToConstant:36]
    ]];
}

#pragma mark - Phase 1 -> Phase 2 Flow

- (void)setUpdaterProgress:(double)progress status:(NSString *)status {
    double clamped = MAX(0.0, MIN(1.0, progress));
    CGFloat trackW = self.progressTrack.bounds.size.width;
    if (trackW < 20) trackW = MAX(200, self.view.bounds.size.width - 88);
    self.progressFillWidth.constant = MAX(10.0, trackW * clamped);
    self.updaterPercentLabel.text = [NSString stringWithFormat:@"%d%%", (int)(clamped * 100.0 + 0.5)];
    if (status.length) self.updaterStatusLabel.text = status;
    [self.splashContainer layoutIfNeeded];
}

- (void)runUpdaterCheck {
    NSURL *apiURL = [NSURL URLWithString:RLLauncherDefaultAPIBase()];
    self.updaterRetryButton.hidden = YES;
    self.updaterCancelButton.hidden = YES;
    [self setUpdaterProgress:0.08 status:@"Checking game data..."];

    if (!apiURL) {
        if ([ZonaAppleDataSync isGameDataReady]) {
            [self transitionToHomePhase];
        } else {
            [self setUpdaterProgress:0.0 status:@"Invalid Data API URL — open Tools to configure."];
            self.updaterRetryButton.hidden = NO;
        }
        return;
    }

    __weak RLLauncherViewController *weakSelf = self;
    [self.dataSync inspectUpdateFromAPI:apiURL completion:^(BOOL needsUpdate, unsigned long long downloadBytes, NSString * _Nullable remoteRev, NSString *summary) {
        (void)remoteRev;
        RLLauncherViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (!needsUpdate && [ZonaAppleDataSync isGameDataReady]) {
            [strongSelf setUpdaterProgress:1.0 status:@"Game data verified!"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf transitionToHomePhase];
            });
            return;
        }
        if ([summary containsString:@"Maintenance"]) {
            [strongSelf setUpdaterProgress:0.0 status:summary];
            strongSelf.updaterRetryButton.hidden = NO;
            return;
        }
        // Prompt before downloading large packages (>= 25 MB) so users on cellular can confirm
        const unsigned long long kConfirmThreshold = 25ULL * 1024ULL * 1024ULL;
        if (downloadBytes >= kConfirmThreshold) {
            NSString *sizeStr = (downloadBytes >= 1024ULL * 1024ULL * 1024ULL)
                ? [NSString stringWithFormat:@"%.2f GB", (double)downloadBytes / (1024.0 * 1024.0 * 1024.0)]
                : [NSString stringWithFormat:@"%.1f MB", (double)downloadBytes / (1024.0 * 1024.0)];
            NSString *promptMsg = [NSString stringWithFormat:@"%@\n\nDownload size: %@\nWi-Fi is recommended. Downloads automatically resume if interrupted.", summary, sizeStr];
            [strongSelf setUpdaterProgress:0.10 status:[NSString stringWithFormat:@"Update ready (%@) — tap Download to continue.", sizeStr]];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Game Data Update"
                                                                           message:promptMsg
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"Download Now" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
                (void)action;
                [strongSelf startDataDownloadForce:NO];
            }]];
            if ([ZonaAppleDataSync isGameDataReady]) {
                [alert addAction:[UIAlertAction actionWithTitle:@"Skip for Now" style:UIAlertActionStyleCancel handler:^(UIAlertAction * _Nonnull action) {
                    (void)action;
                    [strongSelf transitionToHomePhase];
                }]];
            } else {
                [alert addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:^(UIAlertAction * _Nonnull action) {
                    (void)action;
                    strongSelf.updaterRetryButton.hidden = NO;
                }]];
            }
            [strongSelf presentViewController:alert animated:YES completion:nil];
            return;
        }
        [strongSelf startDataDownloadForce:NO];
    }];
}

- (void)cancelDataDownload {
    [self.dataSync cancelSync];
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    self.updaterCancelButton.hidden = YES;
    self.updaterRetryButton.hidden = NO;
    [self setUpdaterProgress:self.progressFillWidth.constant / MAX(1.0, self.progressTrack.bounds.size.width)
                      status:@"Download paused. Tap RESUME / RETRY to continue."];
}

- (void)startDataDownload {
    [self startDataDownloadForce:NO];
}

- (void)startDataDownloadForce:(BOOL)forceRedownload {
    NSURL *apiURL = [NSURL URLWithString:RLLauncherDefaultAPIBase()];
    if (!apiURL) {
        [self setUpdaterProgress:0.0 status:@"Invalid Data API URL. Open Tools to set it."];
        self.updaterRetryButton.hidden = NO;
        self.updaterCancelButton.hidden = YES;
        return;
    }
    self.updaterRetryButton.hidden = YES;
    self.updaterCancelButton.hidden = NO;
    UIApplication.sharedApplication.idleTimerDisabled = YES;

    __weak RLLauncherViewController *weakSelf = self;
    [self.dataSync syncFromAPI:apiURL forceRedownload:forceRedownload progress:^(double progress, NSString *message) {
        [weakSelf setUpdaterProgress:progress status:message];
    } completion:^(BOOL success, NSString *message) {
        RLLauncherViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        UIApplication.sharedApplication.idleTimerDisabled = NO;
        strongSelf.updaterCancelButton.hidden = YES;
        strongSelf.toolsDataLabel.text = [ZonaAppleDataSync gameDataDiagnostic];
        if (success && [ZonaAppleDataSync isGameDataReady]) {
            [strongSelf setUpdaterProgress:1.0 status:@"Update complete! Opening launcher..."];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf transitionToHomePhase];
            });
        } else if (![message containsString:@"Maintenance"] && ![message containsString:@"cancelled"] && [ZonaAppleDataSync isGameDataReady]) {
            // Allow playing offline/local if files are already on disk (unless remote maintenance gate is active)
            [strongSelf setUpdaterProgress:1.0 status:message];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [strongSelf transitionToHomePhase];
            });
        } else {
            [strongSelf setUpdaterProgress:0.0 status:message];
            strongSelf.updaterRetryButton.hidden = NO;
        }
    }];
}

- (void)transitionToHomePhase {
    self.homeContainer.hidden = NO;
    [UIView animateWithDuration:0.35 animations:^{
        self.mainBgView.alpha = 1.0;
        self.homeContainer.alpha = 1.0;
        self.splashContainer.alpha = 0.0;
    } completion:^(BOOL finished) {
        self.splashContainer.hidden = YES;
    }];

    [self refreshServerQuery];
    if (!self.queryTimer) {
        __weak RLLauncherViewController *weakSelf = self;
        self.queryTimer = [NSTimer scheduledTimerWithTimeInterval:8.0 repeats:YES block:^(NSTimer * _Nonnull t) {
            if (!weakSelf) { [t invalidate]; return; }
            [weakSelf refreshServerQuery];
        }];
    }

    [self checkForIPAUpdateIfNeeded];
    [self requestMicrophonePermissionPrecheckIfNeeded];
}

- (void)requestMicrophonePermissionPrecheckIfNeeded {
    if (self.requestedMicPrecheck) return;
    self.requestedMicPrecheck = YES;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    if (session.recordPermission == AVAudioSessionRecordPermissionUndetermined) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [session requestRecordPermission:^(BOOL granted) {
                (void)granted;
            }];
        });
    }
}

- (void)checkForIPAUpdateIfNeeded {
    if (self.checkedIpaUpdate) return;
    self.checkedIpaUpdate = YES;
    NSString *remoteVer = nil;
    NSURL *ipaURL = nil;
    NSString *changelog = nil;
    BOOL forceUpdate = NO;
    if (![ZonaAppleDataSync hasNewerAppVersion:&remoteVer ipaURL:&ipaURL changelog:&changelog forceUpdate:&forceUpdate]) {
        return;
    }
    NSString *localVer = [[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] description] ?: @"1.0";
    NSMutableString *msg = [NSMutableString stringWithFormat:@"A newer iOS build (v%@) is available.\nInstalled version: v%@", remoteVer, localVer];
    if (changelog.length > 0) {
        [msg appendFormat:@"\n\n%@", changelog];
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"App Update Available"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Download Update" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        if (ipaURL) {
            [UIApplication.sharedApplication openURL:ipaURL options:@{} completionHandler:nil];
        }
    }]];
    if (!forceUpdate) {
        [alert addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:nil]];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.presentedViewController) {
            [self presentViewController:alert animated:YES completion:nil];
        }
    });
}

- (void)refreshServerQuery {
    NSString *host = RLLauncherResolvedServerHost();
    NSInteger port = RLLauncherResolvedServerPort();
    __weak RLLauncherViewController *weakSelf = self;
    RLQuerySampServerInfo(host, port, ^(BOOL online, NSInteger players, NSInteger maxPlayers, NSInteger pingMs, NSString *hostname, NSString *gamemode) {
        RLLauncherViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (online) {
            UIColor *green = [UIColor colorWithRed:0.15 green:0.90 blue:0.50 alpha:1.0];
            strongSelf.statusDot.backgroundColor = green;
            strongSelf.statusDot.layer.shadowColor = green.CGColor;
            strongSelf.serverStatusLabel.text = [NSString stringWithFormat:@"Online • %ld/%ld Players • %ldms",
                                                 (long)players, (long)maxPlayers, (long)pingMs];
            NSString *cleanHost = [hostname stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            NSString *cleanMode = [gamemode stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (cleanHost.length > 0) {
                strongSelf.brandSubLabel.text = cleanMode.length > 0
                    ? [NSString stringWithFormat:@"%@  •  %@", cleanHost, cleanMode]
                    : cleanHost;
            }
        } else {
            UIColor *amber = [UIColor colorWithRed:0.98 green:0.44 blue:0.36 alpha:1.0];
            strongSelf.statusDot.backgroundColor = amber;
            strongSelf.statusDot.layer.shadowColor = amber.CGColor;
            strongSelf.serverStatusLabel.text = [NSString stringWithFormat:@"%@:%ld • Tap PLAY or Tools", host, (long)port];
            strongSelf.brandSubLabel.text = @"ROLEPLAY  •  SA-MP 0.3.7";
        }
    });
}

#pragma mark - Actions

- (void)handlePlayTap {
    if (self.launchingGame) return;
    [self.nicknameField resignFirstResponder];

    BOOL forceIpaUpdate = NO;
    if ([ZonaAppleDataSync hasNewerAppVersion:nil ipaURL:nil changelog:nil forceUpdate:&forceIpaUpdate] && forceIpaUpdate) {
        self.checkedIpaUpdate = NO;
        [self checkForIPAUpdateIfNeeded];
        return;
    }

    NSString *nick = [self.nicknameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (nick.length < 3 || nick.length > 24) {
        self.homeWarningLabel.text = @"Please enter a nickname between 3 and 24 characters.";
        self.homeWarningLabel.hidden = NO;
        return;
    }
    if (![ZonaAppleDataSync isGameDataReady]) {
        self.homeWarningLabel.text = @"Game data missing — opening updater...";
        self.homeWarningLabel.hidden = NO;
        [self resyncDataFromTools];
        return;
    }

    self.homeWarningLabel.hidden = YES;
    self.launchingGame = YES;
    [self.queryTimer invalidate];
    self.queryTimer = nil;

    [NSUserDefaults.standardUserDefaults setObject:nick forKey:RLPrefNicknameKey];
    [NSUserDefaults.standardUserDefaults synchronize];
    if (self.crashLogURL) {
        [[NSFileManager defaultManager] removeItemAtURL:self.crashLogURL error:nil];
    }

    // Brief tactile press animation before handoff to GTA:SA + Striped Loading Overlay
    [UIView animateWithDuration:0.12 animations:^{
        self.playButton.transform = CGAffineTransformMakeScale(0.96, 0.96);
    } completion:^(BOOL finished) {
        self.playButton.transform = CGAffineTransformIdentity;
        if (self.onPlayRequested) {
            void (^cb)(NSString *, NSInteger, NSString *, NSString *) = self.onPlayRequested;
            self.onPlayRequested = nil;
            cb(RLLauncherResolvedServerHost(), RLLauncherResolvedServerPort(), nick, RLLauncherSavedPassword());
        }
    }];
}

- (void)openDiscordLink {
    NSString *raw = [NSUserDefaults.standardUserDefaults stringForKey:@"RLRemoteDiscordURL"];
    if (!raw.length) raw = @"https://discord.gg/QUWwWhc7RQ";
    NSURL *u = [NSURL URLWithString:raw];
    if (u) {
        [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
    }
}

- (void)openToolsModal {
    [self.nicknameField resignFirstResponder];
    self.toolsServerField.text = [NSString stringWithFormat:@"%@:%ld", RLLauncherResolvedServerHost(), (long)RLLauncherResolvedServerPort()];
    self.toolsPasswordField.text = RLLauncherSavedPassword();
    self.toolsApiField.text = RLLauncherDefaultAPIBase();
    self.toolsDataLabel.text = [ZonaAppleDataSync gameDataDiagnostic];
    self.toolsBackdrop.hidden = NO;
    [self.view bringSubviewToFront:self.toolsBackdrop];
}

- (void)closeToolsModal {
    [self.toolsServerField resignFirstResponder];
    [self.toolsPasswordField resignFirstResponder];
    [self.toolsApiField resignFirstResponder];
    self.toolsBackdrop.hidden = YES;
}

- (void)saveToolsSettings {
    NSString *srv = [self.toolsServerField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *pass = self.toolsPasswordField.text ?: @"";
    NSString *api = [self.toolsApiField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (srv.length > 0) {
        NSString *host = nil;
        NSInteger port = 7777;
        RLParseHostPort(srv, &host, &port);
        [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithFormat:@"%@:%ld", host, (long)port] forKey:RLPrefServerAddrKey];
    }
    [NSUserDefaults.standardUserDefaults setObject:pass forKey:RLPrefServerPassKey];
    if (api.length > 0) {
        [NSUserDefaults.standardUserDefaults setObject:api forKey:RLPrefAPIURLKey];
    }
    [NSUserDefaults.standardUserDefaults synchronize];
    [self closeToolsModal];
    [self refreshServerQuery];
}

- (void)resyncDataFromTools {
    [self saveToolsSettings];
    self.splashContainer.hidden = NO;
    self.splashContainer.alpha = 1.0;
    self.homeContainer.hidden = YES;
    self.homeContainer.alpha = 0.0;
    self.mainBgView.alpha = 0.0;
    [self startDataDownloadForce:NO];
}

- (void)confirmRepairDataFromTools {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Repair / Re-download Data"
                                                                   message:@"This clears the installed version marker and re-downloads all iOS game data packages. Continue?"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak RLLauncherViewController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Repair Now" style:UIAlertActionStyleDestructive handler:^(UIAlertAction * _Nonnull action) {
        (void)action;
        RLLauncherViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [ZonaAppleDataSync clearInstalledMarkers];
        [strongSelf saveToolsSettings];
        strongSelf.splashContainer.hidden = NO;
        strongSelf.splashContainer.alpha = 1.0;
        strongSelf.homeContainer.hidden = YES;
        strongSelf.homeContainer.alpha = 0.0;
        strongSelf.mainBgView.alpha = 0.0;
        [strongSelf startDataDownloadForce:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)copyCrashFromTools {
    if (self.toolsCrashView.text.length > 0) {
        UIPasteboard.generalPasteboard.string = self.toolsCrashView.text;
        self.toolsDataLabel.text = @"Crash log copied to clipboard!";
    }
}

- (void)dismissKeyboardIfNeeded {
    [self.view endEditing:YES];
}

- (void)handleKeyboardWillShow:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    CGRect kbEnd = [info[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect kbInView = [self.view convertRect:kbEnd fromView:nil];
    NSTimeInterval duration = [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    if (duration <= 0.0) duration = 0.25;
    UIViewAnimationCurve curve = (UIViewAnimationCurve)[info[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    UIViewAnimationOptions opts = (UIViewAnimationOptions)(curve << 16);

    UIView *activeField = nil;
    if (self.nicknameField.isFirstResponder) activeField = self.nicknameField;
    else if (self.toolsServerField.isFirstResponder) activeField = self.toolsServerField;
    else if (self.toolsPasswordField.isFirstResponder) activeField = self.toolsPasswordField;
    else if (self.toolsApiField.isFirstResponder) activeField = self.toolsApiField;

    CGFloat curShift = !self.toolsBackdrop.hidden ? -self.toolsCardCenterY.constant : (6.0 - self.homeColumnCenterY.constant);
    CGFloat shift = curShift;
    if (activeField) {
        CGRect fieldRect = [activeField convertRect:activeField.bounds toView:self.view];
        CGFloat overlap = CGRectGetMaxY(fieldRect) + 14.0 - CGRectGetMinY(kbInView);
        if (overlap > 0.0) {
            shift = MIN(curShift + overlap, self.view.bounds.size.height * 0.42);
        }
    }

    if (!self.toolsBackdrop.hidden) {
        self.toolsCardCenterY.constant = -shift;
    } else {
        self.homeColumnCenterY.constant = 6.0 - shift;
    }

    [UIView animateWithDuration:duration delay:0 options:opts animations:^{
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)handleKeyboardWillHide:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    NSTimeInterval duration = [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    if (duration <= 0.0) duration = 0.25;
    UIViewAnimationCurve curve = (UIViewAnimationCurve)[info[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    UIViewAnimationOptions opts = (UIViewAnimationOptions)(curve << 16);

    self.homeColumnCenterY.constant = 6.0;
    self.toolsCardCenterY.constant = 0.0;
    [UIView animateWithDuration:duration delay:0 options:opts animations:^{
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

#if defined(RL_HAS_FLUTTER_HEADERS)
#pragma mark - Shared Flutter Launcher Bridge

- (BOOL)tryAttachFlutterLauncherUI {
    if (![FlutterEngine class] || ![FlutterViewController class]) {
        return NO;
    }

    self.flutterEngine = [[FlutterEngine alloc] initWithName:@"reallife_launcher_engine"];
    if (![self.flutterEngine run]) {
        self.flutterEngine = nil;
        return NO;
    }

    self.flutterVC = [[FlutterViewController alloc] initWithEngine:self.flutterEngine nibName:nil bundle:nil];
    [self addChildViewController:self.flutterVC];
    self.flutterVC.view.frame = self.view.bounds;
    self.flutterVC.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.flutterVC.view];
    [self.flutterVC didMoveToParentViewController:self];

    __weak RLLauncherViewController *weakSelf = self;
    self.flutterChannel = [FlutterMethodChannel methodChannelWithName:@"reallife.launcher/bridge"
                                                      binaryMessenger:self.flutterVC.binaryMessenger];
    [self.flutterChannel setMethodCallHandler:^(FlutterMethodCall *call, FlutterResult result) {
        [weakSelf handleFlutterBridgeCall:call result:result];
    }];

    [self startFlutterServerQueryLoop];
    return YES;
}

- (NSDictionary *)flutterInitialStateDict {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSString *nick = RLLauncherSavedNickname();
    NSString *host = RLLauncherResolvedServerHost();
    NSInteger port = RLLauncherResolvedServerPort();
    BOOL dataReady = [ZonaAppleDataSync isGameDataReady];
    NSString *appVer = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"2.0.0";
    NSInteger fps = [ud integerForKey:RLPrefFpsLimitKey];
    if (fps <= 0) fps = 60;
    BOOL voiceOn = ([ud objectForKey:RLPrefVoiceEnabledKey] != nil) ? [ud boolForKey:RLPrefVoiceEnabledKey] : YES;
    AVAudioSessionRecordPermission perm = AVAudioSession.sharedInstance.recordPermission;
    BOOL micGranted = (perm == AVAudioSessionRecordPermissionGranted);

    NSString *remoteVer = nil;
    NSURL *ipaURL = nil;
    NSString *changelog = nil;
    BOOL forceUpd = NO;
    BOOL hasUpdate = [ZonaAppleDataSync hasNewerAppVersion:&remoteVer ipaURL:&ipaURL changelog:&changelog forceUpdate:&forceUpd];

    NSString *prevCrash = self.crashLogURL
        ? [NSString stringWithContentsOfURL:self.crashLogURL encoding:NSUTF8StringEncoding error:nil]
        : nil;

    return @{
        @"platform": @"iOS",
        @"nickname": nick ?: @"",
        @"serverHost": host ?: @"192.168.100.210",
        @"serverPort": @(port),
        @"serverName": @"Real Life Roleplay",
        @"gamemode": @"RL-RP v2.6",
        @"dataReady": @(dataReady),
        @"isSyncing": @NO,
        @"syncProgress": @(dataReady ? 1.0 : 0.0),
        @"syncStatus": dataReady ? @"Game data verified" : @"Game data sync required",
        @"appVersion": appVer,
        @"updateAvailable": @(hasUpdate),
        @"updateVersion": remoteVer ?: @"",
        @"updateChangelog": changelog ?: @"",
        @"updateUrl": ipaURL.absoluteString ?: @"",
        @"fpsLimit": @(fps),
        @"graphicsQuality": [ud stringForKey:@"RealLifeRP.graphicsQuality"] ?: @"High",
        @"voiceEnabled": @(voiceOn),
        @"micPermissionGranted": @(micGranted),
        @"hasCrashLog": @(prevCrash.length > 0),
    };
}

- (void)handleFlutterBridgeCall:(FlutterMethodCall *)call result:(FlutterResult)result {
    NSString *method = call.method;
    NSDictionary *args = [call.arguments isKindOfClass:NSDictionary.class] ? call.arguments : @{};
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;

    if ([method isEqualToString:@"getInitialState"]) {
        result([self flutterInitialStateDict]);
        return;
    }

    if ([method isEqualToString:@"saveNickname"]) {
        NSString *nick = [args[@"nickname"] isKindOfClass:NSString.class] ? args[@"nickname"] : @"";
        if (nick.length > 0) {
            [ud setObject:nick forKey:RLPrefNicknameKey];
            [ud synchronize];
        }
        result(@YES);
        return;
    }

    if ([method isEqualToString:@"saveSettings"]) {
        NSString *host = [args[@"serverHost"] isKindOfClass:NSString.class] ? args[@"serverHost"] : nil;
        NSNumber *port = [args[@"serverPort"] isKindOfClass:NSNumber.class] ? args[@"serverPort"] : nil;
        NSNumber *fps = [args[@"fpsLimit"] isKindOfClass:NSNumber.class] ? args[@"fpsLimit"] : nil;
        NSString *quality = [args[@"graphicsQuality"] isKindOfClass:NSString.class] ? args[@"graphicsQuality"] : nil;
        NSNumber *voice = [args[@"voiceEnabled"] isKindOfClass:NSNumber.class] ? args[@"voiceEnabled"] : nil;
        if (host.length > 0 && port.integerValue > 0) {
            [ud setObject:[NSString stringWithFormat:@"%@:%ld", host, (long)port.integerValue] forKey:RLPrefServerAddrKey];
        }
        if (fps.integerValue > 0) [ud setInteger:fps.integerValue forKey:RLPrefFpsLimitKey];
        if (quality.length > 0) [ud setObject:quality forKey:@"RealLifeRP.graphicsQuality"];
        if (voice != nil) [ud setBool:voice.boolValue forKey:RLPrefVoiceEnabledKey];
        [ud synchronize];
        result(@YES);
        return;
    }

    if ([method isEqualToString:@"startPlay"]) {
        NSString *nick = [args[@"nickname"] isKindOfClass:NSString.class] ? args[@"nickname"] : RLLauncherSavedNickname();
        NSString *host = [args[@"serverHost"] isKindOfClass:NSString.class] ? args[@"serverHost"] : RLLauncherResolvedServerHost();
        NSInteger port = [args[@"serverPort"] isKindOfClass:NSNumber.class] ? [args[@"serverPort"] integerValue] : RLLauncherResolvedServerPort();
        if (nick.length > 0) {
            [ud setObject:nick forKey:RLPrefNicknameKey];
            [ud synchronize];
        }
        if (![ZonaAppleDataSync isGameDataReady]) {
            [self runFlutterDataSyncAndPlay:YES host:host port:port nickname:nick];
        } else {
            [self finishFlutterAndBootGameWithHost:host port:port nickname:nick];
        }
        result(@YES);
        return;
    }

    if ([method isEqualToString:@"syncGameData"]) {
        [self runFlutterDataSyncAndPlay:NO host:RLLauncherResolvedServerHost() port:RLLauncherResolvedServerPort() nickname:RLLauncherSavedNickname()];
        result(@YES);
        return;
    }

    if ([method isEqualToString:@"queryServerStatus"]) {
        NSString *host = RLLauncherResolvedServerHost();
        NSInteger port = RLLauncherResolvedServerPort();
        RLQuerySampServerInfo(host, port, ^(BOOL online, NSInteger players, NSInteger maxPlayers, NSInteger pingMs, NSString *hostname, NSString *gamemode) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSMutableDictionary *d = [@{
                    @"serverOnline": @(online),
                    @"onlinePlayers": @(players),
                    @"maxPlayers": @(maxPlayers),
                    @"pingMs": @(pingMs),
                } mutableCopy];
                if (hostname.length > 0) d[@"serverName"] = hostname;
                if (gamemode.length > 0) d[@"gamemode"] = gamemode;
                result(d);
            });
        });
        return;
    }

    if ([method isEqualToString:@"requestMicPermission"]) {
        [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {
            dispatch_async(dispatch_get_main_queue(), ^{
                result(@(granted));
            });
        }];
        return;
    }

    if ([method isEqualToString:@"clearCache"]) {
        [ZonaAppleDataSync clearInstalledMarkers];
        [self.flutterChannel invokeMethod:@"onSyncProgress" arguments:@{
            @"isSyncing": @NO,
            @"syncStatus": @"Cache markers cleared — tap Verify Data",
        }];
        result(@YES);
        return;
    }

    if ([method isEqualToString:@"openUrl"]) {
        NSString *urlStr = [args[@"url"] isKindOfClass:NSString.class] ? args[@"url"] : @"";
        NSURL *url = urlStr.length ? [NSURL URLWithString:urlStr] : nil;
        if (url) {
            [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
        }
        result(@YES);
        return;
    }

    if ([method isEqualToString:@"getCrashLog"]) {
        NSString *logText = self.crashLogURL
            ? [NSString stringWithContentsOfURL:self.crashLogURL encoding:NSUTF8StringEncoding error:nil]
            : nil;
        result(logText ?: @"");
        return;
    }

    if ([method isEqualToString:@"clearCrashLog"]) {
        if (self.crashLogURL) {
            [NSFileManager.defaultManager removeItemAtURL:self.crashLogURL error:nil];
        }
        result(@YES);
        return;
    }

    result(FlutterMethodNotImplemented);
}

- (void)runFlutterDataSyncAndPlay:(BOOL)playAfter host:(NSString *)host port:(NSInteger)port nickname:(NSString *)nick {
    NSURL *apiURL = [NSURL URLWithString:RLLauncherDefaultAPIBase()];
    if (!apiURL) return;
    __weak RLLauncherViewController *weakSelf = self;
    [self.dataSync syncFromAPI:apiURL progress:^(double progress, NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf.flutterChannel invokeMethod:@"onSyncProgress" arguments:@{
                @"isSyncing": @YES,
                @"syncProgress": @(progress),
                @"syncStatus": message ?: @"Syncing...",
            }];
        });
    } completion:^(BOOL success, NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL ready = [ZonaAppleDataSync isGameDataReady];
            [weakSelf.flutterChannel invokeMethod:@"onSyncProgress" arguments:@{
                @"isSyncing": @NO,
                @"dataReady": @(ready),
                @"syncProgress": @(ready ? 1.0 : 0.0),
                @"syncStatus": message ?: (ready ? @"Game data verified!" : @"Sync failed"),
            }];
            if (playAfter && ready) {
                [weakSelf finishFlutterAndBootGameWithHost:host port:port nickname:nick];
            }
        });
    }];
}

- (void)finishFlutterAndBootGameWithHost:(NSString *)host port:(NSInteger)port nickname:(NSString *)nick {
    if (self.launchingGame) return;
    self.launchingGame = YES;
    [self.queryTimer invalidate];
    self.queryTimer = nil;
    if (self.onPlayRequested) {
        self.onPlayRequested(host, port, nick, RLLauncherSavedPassword());
    }
}

- (void)startFlutterServerQueryLoop {
    [self.queryTimer invalidate];
    __weak RLLauncherViewController *weakSelf = self;
    void (^pollBlock)(void) = ^{
        __strong RLLauncherViewController *s = weakSelf;
        if (!s || s.launchingGame) return;
        RLQuerySampServerInfo(RLLauncherResolvedServerHost(), RLLauncherResolvedServerPort(),
            ^(BOOL online, NSInteger players, NSInteger maxPlayers, NSInteger pingMs, NSString *hostname, NSString *gamemode) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSMutableDictionary *d = [@{
                        @"serverOnline": @(online),
                        @"onlinePlayers": @(players),
                        @"maxPlayers": @(maxPlayers),
                        @"pingMs": @(pingMs),
                    } mutableCopy];
                    if (hostname.length > 0) d[@"serverName"] = hostname;
                    if (gamemode.length > 0) d[@"gamemode"] = gamemode;
                    [weakSelf.flutterChannel invokeMethod:@"onServerQuery" arguments:d];
                });
            });
    };
    pollBlock();
    self.queryTimer = [NSTimer scheduledTimerWithTimeInterval:4.0 repeats:YES block:^(__unused NSTimer *t) {
        pollBlock();
    }];
}
#endif

@end
