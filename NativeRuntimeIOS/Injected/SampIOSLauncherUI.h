#pragma once

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Shared UserDefaults keys used by both the preboot launcher and in-game runtime UI.
extern NSString * const RLPrefNicknameKey;
extern NSString * const RLPrefServerAddrKey;
extern NSString * const RLPrefServerPassKey;
extern NSString * const RLPrefAPIURLKey;
extern NSString * const RLPrefShowFpsKey;
extern NSString * const RLPrefShowVKeysKey;
extern NSString * const RLPrefVoiceEnabledKey;
extern NSString * const RLPrefCefEnabledKey;
extern NSString * const RLPrefFpsLimitKey;
extern NSString * const RLPrefChatLinesKey;

// Runtime config & asset helpers (bundled from Assets/ into RLAssets/).
NSDictionary *RLLauncherRuntimeConfig(void);
NSString *RLLauncherDefaultAPIBase(void);
NSString *RLLauncherDefaultServerHost(void);
NSInteger RLLauncherDefaultServerPort(void);
NSString *RLLauncherResolvedServerHost(void);
NSInteger RLLauncherResolvedServerPort(void);
NSString *RLLauncherSavedNickname(void);
NSString *RLLauncherSavedPassword(void);

void RLRegisterBundledFonts(void);
UIImage * _Nullable RLAssetImage(NSString *subdir, NSString *filename);
UIFont *RLBrandFont(CGFloat size, UIFontWeight weight);
UIFont *RLDisplayFont(CGFloat size);
UIFont *RLChatFont(CGFloat size);

// Async SA-MP 0.3.7 UDP server query ('i' packet) for live player count & ping.
void RLQuerySampServerInfo(NSString *host,
                           NSInteger port,
                           void (^completion)(BOOL online,
                                              NSInteger players,
                                              NSInteger maxPlayers,
                                              NSInteger pingMs,
                                              NSString * _Nullable hostname,
                                              NSString * _Nullable gamemode));

// Animated striped loading screen overlay shown while GTA:SA boots into 3D Los Santos.
@interface RLLoadingOverlayView : UIView
- (void)setStatusText:(NSString *)text;
- (void)dismissAnimated;
@end

// Full-screen Newthings-inspired Real Life Roleplay preboot launcher:
// Phase 1: Splash + Auto-Updater (background_splash.jpg)
// Phase 2: Launcher Home + Live Player Count + Nickname + PLAY > + Right Utility Strip (background_main.jpg)
// Phase 3: Game Loading with animated diagonal barber-pole bar -> seamless handoff into 3D Los Santos
@interface RLLauncherViewController : UIViewController
@property(nonatomic, copy, nullable) NSURL *crashLogURL;
@property(nonatomic, copy, nullable) void (^onPlayRequested)(NSString *host,
                                                             NSInteger port,
                                                             NSString *nickname,
                                                             NSString *password);
@end

NS_ASSUME_NONNULL_END
