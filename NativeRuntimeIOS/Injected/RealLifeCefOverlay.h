#pragma once
#import <UIKit/UIKit.h>
#include <functional>
#include <string>

// Native WKWebView overlay implementing aurora-mp/omp-cef JS bridge (window.cef.emit / on)
// for Real Life Roleplay web UIs (such as /binco) on iOS.
@interface RealLifeCefOverlay : NSObject

+ (instancetype)shared;

// Callback invoked when page JS calls `window.cef.emit(eventName, ...args)`
- (void)setEventHandler:(void (^)(NSInteger browserId, NSString *eventName, NSArray *args))handler;

// Open or update a browser overlay (supports http(s):// URLs and local file:// paths under Documents/GameData/cef/)
- (void)createBrowser:(NSInteger)browserId url:(NSString *)url focused:(BOOL)focused hidden:(BOOL)hidden inWindow:(UIWindow *)window;
- (void)destroyBrowser:(NSInteger)browserId;
- (void)destroyAllBrowsers;
- (void)setBrowserHidden:(NSInteger)browserId hidden:(BOOL)hidden;
- (void)setBrowserFocused:(NSInteger)browserId focused:(BOOL)focused;
- (void)emitToBrowser:(NSInteger)browserId eventName:(NSString *)eventName argsJson:(NSString *)argsJson;
- (void)evalJS:(NSInteger)browserId script:(NSString *)script;
- (BOOL)hasActiveBrowser;

@end
