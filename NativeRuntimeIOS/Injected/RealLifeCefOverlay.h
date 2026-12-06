#pragma once
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Native WKWebView overlay implementing aurora-mp/omp-cef JS bridge (window.cef.emit / on / set_focus)
// and custom rlcef:// WKURLSchemeHandler serving unpacked .pak VFS resources.
@interface RealLifeCefOverlay : NSObject

+ (instancetype)shared;

// Callback invoked when page JS calls `window.cef.emit(eventName, ...args)`.
- (void)setEventHandler:(nullable void (^)(NSInteger browserId, NSString *eventName, NSArray *args))handler;

// VFS lookup callback for http://cef/<resource>/<internalPath> (rewritten to rlcef://).
- (void)setVfsProvider:(nullable NSData * _Nullable (^)(NSString *resource, NSString *internalPath))provider;

// Open or replace a browser overlay (supports http://cef/..., http(s)://..., and local files).
- (void)createBrowser:(NSInteger)browserId url:(NSString *)url focused:(BOOL)focused hidden:(BOOL)hidden inWindow:(nullable UIWindow *)window;
- (void)destroyBrowser:(NSInteger)browserId;
- (void)destroyAllBrowsers;
- (void)setBrowserHidden:(NSInteger)browserId hidden:(BOOL)hidden;
- (void)setAllBrowsersSuppressed:(BOOL)suppressed;
- (void)setBrowserFocused:(NSInteger)browserId focused:(BOOL)focused;
- (void)setBrowserLayer:(NSInteger)browserId layer:(NSInteger)layer;
- (void)loadUrl:(NSInteger)browserId url:(NSString *)url;
- (void)reloadBrowser:(NSInteger)browserId;
- (void)emitToBrowser:(NSInteger)browserId eventName:(NSString *)eventName argsJson:(NSString *)argsJson;
- (void)evalJS:(NSInteger)browserId script:(NSString *)script;
- (BOOL)hasActiveBrowser;

@end

NS_ASSUME_NONNULL_END
