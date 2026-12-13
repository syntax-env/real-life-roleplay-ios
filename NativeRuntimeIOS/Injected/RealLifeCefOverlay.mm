#import "RealLifeCefOverlay.h"
#import <WebKit/WebKit.h>

static NSString *RLMimeTypeForPath(NSString *path) {
    NSString *ext = path.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"html"] || [ext isEqualToString:@"htm"]) return @"text/html; charset=utf-8";
    if ([ext isEqualToString:@"js"] || [ext isEqualToString:@"mjs"]) return @"application/javascript; charset=utf-8";
    if ([ext isEqualToString:@"css"]) return @"text/css; charset=utf-8";
    if ([ext isEqualToString:@"json"]) return @"application/json; charset=utf-8";
    if ([ext isEqualToString:@"svg"]) return @"image/svg+xml";
    if ([ext isEqualToString:@"png"]) return @"image/png";
    if ([ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) return @"image/jpeg";
    if ([ext isEqualToString:@"webp"]) return @"image/webp";
    if ([ext isEqualToString:@"gif"]) return @"image/gif";
    if ([ext isEqualToString:@"ico"]) return @"image/x-icon";
    if ([ext isEqualToString:@"woff2"]) return @"font/woff2";
    if ([ext isEqualToString:@"woff"]) return @"font/woff";
    if ([ext isEqualToString:@"ttf"]) return @"font/ttf";
    if ([ext isEqualToString:@"otf"]) return @"font/otf";
    if ([ext isEqualToString:@"mp3"]) return @"audio/mpeg";
    if ([ext isEqualToString:@"ogg"]) return @"audio/ogg";
    if ([ext isEqualToString:@"wav"]) return @"audio/wav";
    if ([ext isEqualToString:@"mp4"]) return @"video/mp4";
    if ([ext isEqualToString:@"webm"]) return @"video/webm";
    if ([ext isEqualToString:@"xml"]) return @"application/xml; charset=utf-8";
    return @"application/octet-stream";
}

static NSString *RLRewriteCefUrl(NSString *rawUrl) {
    if (!rawUrl.length) return @"";
    if ([rawUrl.lowercaseString hasPrefix:@"http://cef/"]) {
        return [@"rlcef://" stringByAppendingString:[rawUrl substringFromIndex:11]];
    }
    if ([rawUrl.lowercaseString hasPrefix:@"https://cef/"]) {
        return [@"rlcef://" stringByAppendingString:[rawUrl substringFromIndex:12]];
    }
    if ([rawUrl.lowercaseString hasPrefix:@"cef://"]) {
        return [@"rlcef://" stringByAppendingString:[rawUrl substringFromIndex:6]];
    }
    return rawUrl;
}

@interface RLCefSchemeHandler : NSObject <WKURLSchemeHandler>
@property(nonatomic, copy, nullable) NSData * _Nullable (^vfsProvider)(NSString *resource, NSString *internalPath);
@end

@implementation RLCefSchemeHandler

- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
    (void)webView;
    NSURL *url = urlSchemeTask.request.URL;
    NSString *resource = url.host ?: @"";
    NSString *path = url.path ?: @"";
    while ([path hasPrefix:@"/"]) path = [path substringFromIndex:1];
    if (!path.length) path = @"index.html";

    NSData *data = self.vfsProvider ? self.vfsProvider(resource, path) : nil;
    if (!data) {
        NSHTTPURLResponse *resp = [[NSHTTPURLResponse alloc] initWithURL:url
                                                              statusCode:404
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:@{@"Content-Type": @"text/plain",
                                                                           @"Access-Control-Allow-Origin": @"*"}];
        [urlSchemeTask didReceiveResponse:resp];
        [urlSchemeTask didReceiveData:[NSData data]];
        [urlSchemeTask didFinish];
        return;
    }

    NSString *mime = RLMimeTypeForPath(path);
    // Rewrite any absolute http://cef/ references inside HTML/JS/CSS to rlcef:// so subresources load from VFS.
    if ([mime hasPrefix:@"text/"] || [mime hasPrefix:@"application/javascript"]) {
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (text && ([text containsString:@"http://cef/"] || [text containsString:@"https://cef/"])) {
            text = [text stringByReplacingOccurrencesOfString:@"http://cef/" withString:@"rlcef://"];
            text = [text stringByReplacingOccurrencesOfString:@"https://cef/" withString:@"rlcef://"];
            NSData *rewritten = [text dataUsingEncoding:NSUTF8StringEncoding];
            if (rewritten) data = rewritten;
        }
    }

    NSDictionary *headers = @{
        @"Content-Type": mime,
        @"Content-Length": [NSString stringWithFormat:@"%lu", (unsigned long)data.length],
        @"Access-Control-Allow-Origin": @"*",
        @"Cache-Control": @"no-cache"
    };
    NSHTTPURLResponse *resp = [[NSHTTPURLResponse alloc] initWithURL:url
                                                          statusCode:200
                                                         HTTPVersion:@"HTTP/1.1"
                                                        headerFields:headers];
    [urlSchemeTask didReceiveResponse:resp];
    [urlSchemeTask didReceiveData:data];
    [urlSchemeTask didFinish];
}

- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask {
    (void)webView;
    (void)urlSchemeTask;
}

@end

@interface RealLifeCefOverlay () <WKScriptMessageHandler, WKNavigationDelegate>
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, WKWebView *> *browsers;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *browserLayers;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *browserFocusOrder;
@property(nonatomic, assign) NSUInteger focusSequence;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *logicalHiddenBrowsers;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *logicalFocusedBrowsers;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSString *> *browserUrls;
@property(nonatomic, assign) BOOL allBrowsersSuppressed;
@property(nonatomic, assign) BOOL needsFullRebuildOnActive;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *loadedBrowsers;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSMutableArray<NSString *> *> *pendingScripts;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSMutableArray<NSString *> *> *lastEventOrder;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSMutableDictionary<NSString *, NSString *> *> *lastEventScripts;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *needsEventReplay;
@property(nonatomic, strong) RLCefSchemeHandler *schemeHandler;
@property(nonatomic, copy, nullable) void (^eventHandler)(NSInteger browserId, NSString *eventName, NSArray *args);
@property(nonatomic, copy, nullable) NSData * _Nullable (^vfsProvider)(NSString *resource, NSString *internalPath);
@end

@implementation RealLifeCefOverlay

+ (instancetype)shared {
    static RealLifeCefOverlay *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [RealLifeCefOverlay new];
        instance.browsers = [NSMutableDictionary new];
        instance.browserLayers = [NSMutableDictionary new];
        instance.browserFocusOrder = [NSMutableDictionary new];
        instance.focusSequence = 0;
        instance.logicalHiddenBrowsers = [NSMutableSet new];
        instance.logicalFocusedBrowsers = [NSMutableSet new];
        instance.browserUrls = [NSMutableDictionary new];
        [[NSNotificationCenter defaultCenter] addObserver:instance
                                                 selector:@selector(handleAppDidEnterBackground)
                                                     name:UIApplicationDidEnterBackgroundNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:instance
                                                 selector:@selector(handleAppDidBecomeActive)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
        instance.loadedBrowsers = [NSMutableSet new];
        instance.pendingScripts = [NSMutableDictionary new];
        instance.lastEventOrder = [NSMutableDictionary new];
        instance.lastEventScripts = [NSMutableDictionary new];
        instance.needsEventReplay = [NSMutableSet new];
        instance.schemeHandler = [RLCefSchemeHandler new];
    });
    return instance;
}

- (void)setEventHandler:(void (^)(NSInteger, NSString *, NSArray *))handler {
    _eventHandler = [handler copy];
}

- (void)setVfsProvider:(NSData * _Nullable (^)(NSString *, NSString *))provider {
    _vfsProvider = [provider copy];
    self.schemeHandler.vfsProvider = _vfsProvider;
}

- (BOOL)hasActiveBrowser {
    return self.browsers.count > 0;
}

- (UIWindow *)resolveHostWindow:(UIWindow *)window {
    if (window) return window;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:UIWindowScene.class]) {
                UIWindowScene *ws = (UIWindowScene *)scene;
                for (UIWindow *w in ws.windows) {
                    if (w.isKeyWindow) return w;
                }
                if (ws.windows.firstObject) return ws.windows.firstObject;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return UIApplication.sharedApplication.keyWindow;
#pragma clang diagnostic pop
}

- (NSString *)cefBridgeBootstrapJS:(NSInteger)browserId {
    return [NSString stringWithFormat:@"(function(){\n"
            "  if (window.cef && window.cef.__rlInit) return;\n"
            "  var handlers = {};\n"
            "  var pending = {};\n"
            "  function flush(ev) {\n"
            "    var q = pending[ev];\n"
            "    if (!q) return;\n"
            "    delete pending[ev];\n"
            "    var list = handlers[ev] || [];\n"
            "    for (var i = 0; i < q.length; i++) {\n"
            "      for (var j = 0; j < list.length; j++) { try { list[j].apply(null, q[i]); } catch(e) {} }\n"
            "    }\n"
            "  }\n"
            "  var api = {\n"
            "    __rlInit: true,\n"
            "    __sampMobile: true,\n"
            "    __browserId: %ld,\n"
            "    on: function(ev, cb) {\n"
            "      if (typeof ev !== 'string' || typeof cb !== 'function') return;\n"
            "      (handlers[ev] = handlers[ev] || []).push(cb);\n"
            "      flush(ev);\n"
            "    },\n"
            "    off: function(ev, cb) {\n"
            "      if (!handlers[ev]) return;\n"
            "      if (typeof cb !== 'function') { handlers[ev] = []; return; }\n"
            "      handlers[ev] = handlers[ev].filter(function(f){ return f !== cb; });\n"
            "    },\n"
            "    emit: function(ev) {\n"
            "      var args = Array.prototype.slice.call(arguments, 1);\n"
            "      try {\n"
            "        window.webkit.messageHandlers.rlCef.postMessage({ cmd: 'emit', browserId: %ld, event: String(ev), args: args });\n"
            "      } catch(e) {}\n"
            "    },\n"
            "    set_focus: function(focused) {\n"
            "      try {\n"
            "        window.webkit.messageHandlers.rlCef.postMessage({ cmd: 'focus', browserId: %ld, focused: !!focused });\n"
            "      } catch(e) {}\n"
            "    },\n"
            "    isChatInputOpen: function() { return false; },\n"
            "    exitGame: function() {},\n"
            "    __dispatch: function(ev, args) {\n"
            "      var list = handlers[ev] || [];\n"
            "      if (!list.length) { (pending[ev] = pending[ev] || []).push(args || []); return; }\n"
            "      for (var i = 0; i < list.length; i++) { try { list[i].apply(null, args || []); } catch(e) {} }\n"
            "    }\n"
            "  };\n"
            "  window.cef = api;\n"
            "  window.gecko = api;\n"
            "  window.__sampcef = {\n"
            "    dispatch: function(ev, argsJson) {\n"
            "      var args = [];\n"
            "      try { args = JSON.parse(argsJson || '[]'); if (!Array.isArray(args)) args = [args]; }\n"
            "      catch(e) { args = [argsJson]; }\n"
            "      api.__dispatch(ev, args);\n"
            "    }\n"
            "  };\n"
            "  // Match Android WebView 1:1 viewport so CEF pages never shrink to iOS's 980px default.\n"
            "  function ensureViewport() {\n"
            "    var head = document.head || document.documentElement;\n"
            "    if (!head) return;\n"
            "    var vp = document.querySelector('meta[name=\"viewport\"]');\n"
            "    if (!vp) {\n"
            "      vp = document.createElement('meta');\n"
            "      vp.name = 'viewport';\n"
            "      vp.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';\n"
            "      head.appendChild(vp);\n"
            "    }\n"
            "  }\n"
            "  if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', ensureViewport); }\n"
            "  else { ensureViewport(); }\n"
            "})();", (long)browserId, (long)browserId, (long)browserId];
}

- (void)loadUrlIntoWebView:(WKWebView *)wv rawUrl:(NSString *)url {
    NSString *rewritten = RLRewriteCefUrl(url ?: @"");
    NSURL *target = [NSURL URLWithString:rewritten];
    if (!target || !target.scheme.length) {
        NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: @"";
        NSString *localPath = [[docs stringByAppendingPathComponent:@"GameData/cef"] stringByAppendingPathComponent:(url ?: @"")];
        if ([NSFileManager.defaultManager fileExistsAtPath:localPath]) {
            NSURL *fileURL = [NSURL fileURLWithPath:localPath];
            NSURL *readRoot = [NSURL fileURLWithPath:[docs stringByAppendingPathComponent:@"GameData/cef"]];
            [wv loadFileURL:fileURL allowingReadAccessToURL:readRoot];
            return;
        }
    }
    if (target && target.isFileURL) {
        [wv loadFileURL:target allowingReadAccessToURL:target.URLByDeletingLastPathComponent];
    } else if (target) {
        [wv loadRequest:[NSURLRequest requestWithURL:target]];
    }
}

- (WKWebView *)attachFreshWebViewSync:(NSInteger)browserId url:(NSString *)url focused:(BOOL)focused hidden:(BOOL)hidden inWindow:(UIWindow *)host {
    WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
    cfg.allowsInlineMediaPlayback = YES;
    if (@available(iOS 10.0, *)) {
        cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    }
    if (@available(iOS 11.0, *)) {
        [cfg setURLSchemeHandler:self.schemeHandler forURLScheme:@"rlcef"];
    }
    if (@available(iOS 13.0, *)) {
        cfg.defaultWebpagePreferences.preferredContentMode = WKContentModeMobile;
    }

    WKUserContentController *ucc = [WKUserContentController new];
    [ucc addScriptMessageHandler:self name:@"rlCef"];
    WKUserScript *bootstrap = [[WKUserScript alloc] initWithSource:[self cefBridgeBootstrapJS:browserId]
                                                     injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                  forMainFrameOnly:NO];
    [ucc addUserScript:bootstrap];
    NSString *viewportJS =
        @"(function(){"
        @"var head=document.head||document.documentElement;if(!head)return;"
        @"var vp=document.querySelector('meta[name=\"viewport\"]');"
        @"if(!vp){vp=document.createElement('meta');vp.name='viewport';head.appendChild(vp);}"
        @"vp.content='width=device-width, initial-scale=1.0, minimum-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover';"
        @"document.documentElement.style.webkitTextSizeAdjust='100%';"
        @"})();";
    WKUserScript *vpScript = [[WKUserScript alloc] initWithSource:viewportJS
                                                    injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                 forMainFrameOnly:YES];
    [ucc addUserScript:vpScript];
    cfg.userContentController = ucc;

    WKWebView *wv = [[WKWebView alloc] initWithFrame:host.bounds configuration:cfg];
    wv.translatesAutoresizingMaskIntoConstraints = NO;
    wv.opaque = NO;
    wv.backgroundColor = UIColor.clearColor;
    wv.scrollView.backgroundColor = UIColor.clearColor;
    wv.scrollView.bounces = NO;
    wv.scrollView.scrollEnabled = NO;
    wv.scrollView.minimumZoomScale = 1.0;
    wv.scrollView.maximumZoomScale = 1.0;
    wv.scrollView.zoomScale = 1.0;
    if (@available(iOS 11.0, *)) {
        wv.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    }
    wv.navigationDelegate = self;
    wv.hidden = hidden;
    wv.alpha = 1.0;
    wv.userInteractionEnabled = focused && !hidden && !self.allBrowsersSuppressed;
    wv.tag = 94000 + browserId;

    [host addSubview:wv];
    [NSLayoutConstraint activateConstraints:@[
        [wv.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [wv.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [wv.topAnchor constraintEqualToAnchor:host.topAnchor],
        [wv.bottomAnchor constraintEqualToAnchor:host.bottomAnchor]
    ]];
    self.browsers[@(browserId)] = wv;
    [self restackAllBrowsersSync];
    [self.loadedBrowsers removeObject:@(browserId)];
    [self loadUrlIntoWebView:wv rawUrl:url];
    return wv;
}

- (void)createBrowser:(NSInteger)browserId url:(NSString *)url focused:(BOOL)focused hidden:(BOOL)hidden inWindow:(UIWindow *)window {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self destroyBrowserSync:browserId];
        UIWindow *host = [self resolveHostWindow:window];
        if (!host) return;

        if (hidden) [self.logicalHiddenBrowsers addObject:@(browserId)];
        else [self.logicalHiddenBrowsers removeObject:@(browserId)];
        if (focused) {
            [self.logicalFocusedBrowsers addObject:@(browserId)];
            self.browserFocusOrder[@(browserId)] = @(++self.focusSequence);
        } else {
            [self.logicalFocusedBrowsers removeObject:@(browserId)];
            [self.browserFocusOrder removeObjectForKey:@(browserId)];
        }
        self.browserUrls[@(browserId)] = url ?: @"";
        self.browserLayers[@(browserId)] = @(0);
        self.pendingScripts[@(browserId)] = [NSMutableArray new];
        self.lastEventOrder[@(browserId)] = [NSMutableArray new];
        self.lastEventScripts[@(browserId)] = [NSMutableDictionary new];
        [self.needsEventReplay removeObject:@(browserId)];

        [self attachFreshWebViewSync:browserId url:url focused:focused hidden:hidden inWindow:host];
    });
}

- (void)destroyBrowserSync:(NSInteger)browserId {
    WKWebView *wv = self.browsers[@(browserId)];
    if (!wv) return;
    [wv.configuration.userContentController removeScriptMessageHandlerForName:@"rlCef"];
    [wv stopLoading];
    [wv removeFromSuperview];
    [self.browsers removeObjectForKey:@(browserId)];
    [self.browserLayers removeObjectForKey:@(browserId)];
    [self.browserFocusOrder removeObjectForKey:@(browserId)];
    [self.logicalHiddenBrowsers removeObject:@(browserId)];
    [self.logicalFocusedBrowsers removeObject:@(browserId)];
    [self.browserUrls removeObjectForKey:@(browserId)];
    [self.loadedBrowsers removeObject:@(browserId)];
    [self.pendingScripts removeObjectForKey:@(browserId)];
    [self.lastEventOrder removeObjectForKey:@(browserId)];
    [self.lastEventScripts removeObjectForKey:@(browserId)];
    [self.needsEventReplay removeObject:@(browserId)];
}

- (void)destroyBrowser:(NSInteger)browserId {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self destroyBrowserSync:browserId];
    });
}

- (void)destroyAllBrowsers {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSArray<NSNumber *> *keys = self.browsers.allKeys.copy;
        for (NSNumber *k in keys) {
            [self destroyBrowserSync:k.integerValue];
        }
    });
}

- (void)restackAllBrowsersSync {
    if (self.browsers.count == 0) return;

    if (self.allBrowsersSuppressed) {
        // Hide visually behind GTA's opaque EAGLView via CALayer.zPosition while keeping
        // alpha=1.0, hidden=NO, and NEVER calling sendSubviewToBack: (reparenting a WKWebView
        // behind UIWindow.rootViewController.view breaks WKContentView hit-testing on iOS
        // when returning from the Map/Pause menu).
        for (NSNumber *key in self.browsers) {
            WKWebView *wv = self.browsers[key];
            if (!wv) continue;
            wv.userInteractionEnabled = NO;
            wv.layer.zPosition = -1000.0;
        }
        return;
    }

    // Sort deterministically: non-interactive (HUD) first, then interactive (Binco/Inventory/etc.)
    // sorted by (layer, focusOrder, browserId) so the topmost interactive CEF is always at the
    // very front of hostWindow.subviews for UIKit hitTest:withEvent:.
    NSArray<NSNumber *> *sortedKeys = [self.browsers.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        WKWebView *wa = self.browsers[a];
        WKWebView *wb = self.browsers[b];
        BOOL ia = (wa && !wa.hidden && wa.userInteractionEnabled);
        BOOL ib = (wb && !wb.hidden && wb.userInteractionEnabled);
        if (ia != ib) return ia ? NSOrderedDescending : NSOrderedAscending;
        NSInteger la = self.browserLayers[a].integerValue;
        NSInteger lb = self.browserLayers[b].integerValue;
        if (la != lb) return (la < lb) ? NSOrderedAscending : NSOrderedDescending;
        NSUInteger fa = self.browserFocusOrder[a].unsignedIntegerValue;
        NSUInteger fb = self.browserFocusOrder[b].unsignedIntegerValue;
        if (fa != fb) return (fa < fb) ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];

    for (NSNumber *key in sortedKeys) {
        WKWebView *wv = self.browsers[key];
        if (!wv) continue;
        NSInteger layer = self.browserLayers[key].integerValue;
        BOOL interactive = (!wv.hidden && wv.userInteractionEnabled);
        CGFloat base = interactive ? 10010.0 : 9985.0;
        CGFloat z = base + (CGFloat)layer;
        if (z > 19000.0) z = 19000.0;
        wv.layer.zPosition = z;
        // Only bring interactive browsers to front of UIWindow.subviews so non-interactive HUD
        // WebViews never get pushed in front of clickable CEFs or native HUD buttons.
        if (interactive && wv.superview) {
            wv.scrollView.userInteractionEnabled = YES;
            [wv.superview bringSubviewToFront:wv];
        }
    }
}

- (void)setBrowserHidden:(NSInteger)browserId hidden:(BOOL)hidden {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (hidden) [self.logicalHiddenBrowsers addObject:@(browserId)];
        else [self.logicalHiddenBrowsers removeObject:@(browserId)];
        WKWebView *wv = self.browsers[@(browserId)];
        if (wv) {
            wv.hidden = hidden;
            wv.alpha = 1.0;
            BOOL logicallyFocused = [self.logicalFocusedBrowsers containsObject:@(browserId)];
            wv.userInteractionEnabled = (!hidden && !self.allBrowsersSuppressed && logicallyFocused);
            [self restackAllBrowsersSync];
        }
    });
}

- (void)probeAndRecoverWebViewsOnMain {
    for (NSNumber *key in self.browsers.allKeys.copy) {
        WKWebView *wv = self.browsers[key];
        if (!wv) continue;
        NSString *savedUrl = self.browserUrls[key];
        [wv evaluateJavaScript:@"document.readyState" completionHandler:^(id _Nullable result, NSError * _Nullable error) {
            if (self.browsers[key] != wv) return;
            if (error || !result) {
                [self.loadedBrowsers removeObject:key];
                [self.needsEventReplay addObject:key];
                if (savedUrl.length > 0) {
                    [self loadUrlIntoWebView:wv rawUrl:savedUrl];
                } else {
                    [wv reload];
                }
            } else {
                // Force WebKit compositor to repaint any blank tiles after background/pause.
                [wv evaluateJavaScript:@"window.dispatchEvent(new Event('resize'));" completionHandler:nil];
            }
        }];
    }
}

- (void)applyAllBrowsersSuppressedOnMain:(BOOL)suppressed {
    if (_allBrowsersSuppressed == suppressed) return;
    _allBrowsersSuppressed = suppressed;
    for (NSNumber *key in self.browsers) {
        WKWebView *wv = self.browsers[key];
        if (!wv) continue;
        BOOL logicallyHidden = [self.logicalHiddenBrowsers containsObject:key];
        BOOL logicallyFocused = [self.logicalFocusedBrowsers containsObject:key];
        // Never set alpha=0 or hidden=YES during pause/map suppression (that causes iOS WebKit
        // to evict CALayerHost tiles and come back blank); restackAllBrowsersSync tucks
        // the WKWebView behind GTA's opaque EAGLView at zPosition=-1000 without sendSubviewToBack:.
        wv.hidden = logicallyHidden;
        wv.alpha = 1.0;
        wv.userInteractionEnabled = (!suppressed && !logicallyHidden && logicallyFocused);
        if (!suppressed && wv.superview) {
            [wv setNeedsLayout];
            [wv layoutIfNeeded];
        }
    }
    [self restackAllBrowsersSync];
    if (!suppressed && self.browsers.count > 0) {
        if (self.needsFullRebuildOnActive) {
            self.needsFullRebuildOnActive = NO;
            [self rebuildAllBrowsersAfterBackgroundOnMain];
        } else {
            [self probeAndRecoverWebViewsOnMain];
            // Re-assert subview stacking after GTA finishes its Map/Pause resume transition.
            __weak RealLifeCefOverlay *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                RealLifeCefOverlay *strongSelf = weakSelf;
                if (!strongSelf || strongSelf.allBrowsersSuppressed) return;
                [strongSelf restackAllBrowsersSync];
            });
        }
    }
}

- (void)setAllBrowsersSuppressed:(BOOL)suppressed {
    if ([NSThread isMainThread]) {
        [self applyAllBrowsersSuppressedOnMain:suppressed];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyAllBrowsersSuppressedOnMain:suppressed];
        });
    }
}

- (void)setBrowserFocused:(NSInteger)browserId focused:(BOOL)focused {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (focused) {
            [self.logicalFocusedBrowsers addObject:@(browserId)];
            self.browserFocusOrder[@(browserId)] = @(++self.focusSequence);
        } else {
            [self.logicalFocusedBrowsers removeObject:@(browserId)];
            [self.browserFocusOrder removeObjectForKey:@(browserId)];
        }
        WKWebView *wv = self.browsers[@(browserId)];
        if (wv) {
            wv.userInteractionEnabled = focused && !wv.hidden && !self.allBrowsersSuppressed;
            [self restackAllBrowsersSync];
        }
    });
}

- (void)setBrowserLayer:(NSInteger)browserId layer:(NSInteger)layer {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.browserLayers[@(browserId)] = @(layer);
        if (self.browsers[@(browserId)]) {
            [self restackAllBrowsersSync];
        }
    });
}

- (void)loadUrl:(NSInteger)browserId url:(NSString *)url {
    dispatch_async(dispatch_get_main_queue(), ^{
        WKWebView *wv = self.browsers[@(browserId)];
        if (!wv) return;
        self.browserUrls[@(browserId)] = url ?: @"";
        [self.loadedBrowsers removeObject:@(browserId)];
        [self loadUrlIntoWebView:wv rawUrl:url];
    });
}

- (void)handleAppDidEnterBackground {
    self.needsFullRebuildOnActive = YES;
}

- (void)rebuildAllBrowsersAfterBackgroundOnMain {
    UIWindow *fallbackHost = [self resolveHostWindow:nil];
    NSArray<NSNumber *> *keys = self.browsers.allKeys.copy;
    for (NSNumber *key in keys) {
        WKWebView *oldWv = self.browsers[key];
        NSString *savedUrl = self.browserUrls[key];
        if (!oldWv || !savedUrl.length) continue;
        // Never rebuild logically hidden (closed) browsers on resume — prevents old/closed UIs
        // from flashing or reloading when returning from another app or pause menu.
        BOOL hidden = [self.logicalHiddenBrowsers containsObject:key];
        if (hidden) continue;
        UIWindow *host = [oldWv.superview isKindOfClass:UIWindow.class] ? (UIWindow *)oldWv.superview : fallbackHost;
        if (!host) continue;
        // Detach evicted WKWebView (iOS purges CALayerHost IOSurfaces on backgrounding
        // even when document.readyState still returns "complete") and attach a fresh one
        // in the exact same host UIWindow while preserving active CEF state events.
        [oldWv.configuration.userContentController removeScriptMessageHandlerForName:@"rlCef"];
        oldWv.navigationDelegate = nil;
        [oldWv stopLoading];
        [oldWv removeFromSuperview];
        BOOL focused = [self.logicalFocusedBrowsers containsObject:key];
        [self.needsEventReplay addObject:key];
        [self attachFreshWebViewSync:key.integerValue url:savedUrl focused:focused hidden:NO inWindow:host];
    }
}

- (void)handleAppDidBecomeActive {
    if (self.needsFullRebuildOnActive) {
        // Wait briefly for GTA:SA's EAGLView resume & landscape rotation to finish.
        // If GTA opened the Pause Menu (allBrowsersSuppressed == YES), keep needsFullRebuildOnActive=YES
        // so the fresh WKWebView is created with alpha=1.0 the instant the user taps Resume
        // (creating a WKWebView while alpha=0.0 prevents WebKit from allocating a rendering surface).
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!self.needsFullRebuildOnActive) return;
            if (self.allBrowsersSuppressed) return;
            self.needsFullRebuildOnActive = NO;
            [self rebuildAllBrowsersAfterBackgroundOnMain];
        });
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSNumber *key in self.browsers) {
            WKWebView *wv = self.browsers[key];
            if (!wv) continue;
            if (wv.superview) {
                [wv setNeedsLayout];
                [wv layoutIfNeeded];
            }
            BOOL logicallyHidden = [self.logicalHiddenBrowsers containsObject:key];
            BOOL logicallyFocused = [self.logicalFocusedBrowsers containsObject:key];
            wv.hidden = logicallyHidden;
            wv.alpha = 1.0;
            wv.userInteractionEnabled = (!self.allBrowsersSuppressed && !logicallyHidden && logicallyFocused);
        }
        [self restackAllBrowsersSync];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self probeAndRecoverWebViewsOnMain];
    });
}

- (void)reloadBrowser:(NSInteger)browserId {
    dispatch_async(dispatch_get_main_queue(), ^{
        WKWebView *wv = self.browsers[@(browserId)];
        if (wv) [wv reload];
    });
}

- (void)emitToBrowser:(NSInteger)browserId eventName:(NSString *)eventName argsJson:(NSString *)argsJson {
    NSString *safeArgs = (argsJson.length > 0) ? argsJson : @"[]";
    NSString *evKey = eventName ?: @"";
    // Build a composite cache key (evKey + first string arg if present) so multiplexed
    // events like ("hud", ["show", true]) and ("hud", ["hp", 100]) never overwrite each other.
    NSString *cacheKey = evKey;
    if (safeArgs.length > 4 && [safeArgs hasPrefix:@"[\""]) {
        NSRange endQ = [safeArgs rangeOfString:@"\"" options:0 range:NSMakeRange(2, MIN((NSUInteger)36, safeArgs.length - 2))];
        if (endQ.location != NSNotFound && endQ.location > 2) {
            NSString *sub = [safeArgs substringWithRange:NSMakeRange(2, endQ.location - 2)];
            cacheKey = [NSString stringWithFormat:@"%@|%@", evKey, sub];
        }
    }
    NSData *evData = [NSJSONSerialization dataWithJSONObject:@[evKey] options:0 error:nil];
    NSString *evArr = evData ? [[NSString alloc] initWithData:evData encoding:NSUTF8StringEncoding] : @"[\"\"]";
    NSString *js = [NSString stringWithFormat:@"window.cef && window.cef.__dispatch((%@)[0], %@);", evArr, safeArgs];
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNumber *k = @(browserId);
        NSMutableDictionary<NSString *, NSString *> *map = self.lastEventScripts[k];
        NSMutableArray<NSString *> *order = self.lastEventOrder[k];
        if (map && order && cacheKey.length > 0) {
            NSString *lowerEv = evKey.lowercaseString;
            // Never cache one-shot notifications/toasts/sounds so returning from background never replays old popups.
            BOOL isTransient = ([lowerEv containsString:@"toast"] ||
                                [lowerEv containsString:@"notify"] ||
                                [lowerEv containsString:@"popup"] ||
                                [lowerEv containsString:@"x_new"] ||
                                [lowerEv containsString:@"x_error"] ||
                                [lowerEv containsString:@"smsrecv"] ||
                                [lowerEv containsString:@"sound"]);
            // When a UI closes/hides, purge any cached open/show/commit events for that browser
            // so returning from pause/another app never re-opens a closed UI!
            BOOL isCloseEvent = ([lowerEv hasSuffix:@":close"] || [lowerEv hasSuffix:@":hide"] ||
                                 [lowerEv isEqualToString:@"close"] || [lowerEv isEqualToString:@"hide"]);
            if (isCloseEvent) {
                NSMutableArray<NSString *> *toRemove = [NSMutableArray new];
                for (NSString *existing in order) {
                    NSString *le = existing.lowercaseString;
                    if ([le containsString:@":open"] || [le containsString:@":show"] ||
                        [le containsString:@":commit"] || [le isEqualToString:@"open"] ||
                        [le isEqualToString:@"show"]) {
                        [toRemove addObject:existing];
                    }
                }
                for (NSString *rem in toRemove) {
                    [order removeObject:rem];
                    [map removeObjectForKey:rem];
                }
            }
            if (!isTransient) {
                if (map[cacheKey]) {
                    // Move updated event to the end so chronological replay order is always accurate.
                    [order removeObject:cacheKey];
                } else if (order.count >= 128) {
                    NSString *oldest = order.firstObject;
                    [order removeObjectAtIndex:0];
                    if (oldest) [map removeObjectForKey:oldest];
                }
                [order addObject:cacheKey];
                map[cacheKey] = js;
            }
        }
    });
    [self evalJS:browserId script:js];
}

- (void)evalJS:(NSInteger)browserId script:(NSString *)script {
    if (!script.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        WKWebView *wv = self.browsers[@(browserId)];
        if (!wv) return;
        if (![self.loadedBrowsers containsObject:@(browserId)]) {
            NSMutableArray *q = self.pendingScripts[@(browserId)];
            if (q && q.count < 128) [q addObject:script];
            return;
        }
        [wv evaluateJavaScript:script completionHandler:nil];
    });
}

#pragma mark - WKNavigationDelegate

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    NSInteger browserId = webView.tag - 94000;
    NSNumber *k = @(browserId);
    NSString *savedUrl = self.browserUrls[k];
    [self.loadedBrowsers removeObject:k];
    [self.needsEventReplay addObject:k];
    if (savedUrl.length > 0) {
        [self loadUrlIntoWebView:webView rawUrl:savedUrl];
    } else {
        [webView reload];
    }
}

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    (void)navigation;
    if (webView.superview) {
        [webView setNeedsLayout];
        [webView layoutIfNeeded];
    }
    webView.scrollView.minimumZoomScale = 1.0;
    webView.scrollView.maximumZoomScale = 1.0;
    webView.scrollView.zoomScale = 1.0;
    NSInteger browserId = webView.tag - 94000;
    NSNumber *k = @(browserId);
    BOOL logicallyHidden = [self.logicalHiddenBrowsers containsObject:k];
    BOOL logicallyFocused = [self.logicalFocusedBrowsers containsObject:k];
    webView.hidden = logicallyHidden;
    webView.alpha = 1.0;
    webView.userInteractionEnabled = (!self.allBrowsersSuppressed && !logicallyHidden && logicallyFocused);
    [self restackAllBrowsersSync];
    [self.loadedBrowsers addObject:k];
    if ([self.needsEventReplay containsObject:k]) {
        [self.needsEventReplay removeObject:k];
        NSArray<NSString *> *order = [self.lastEventOrder[k] copy];
        NSDictionary<NSString *, NSString *> *map = [self.lastEventScripts[k] copy];
        for (NSString *evName in order) {
            NSString *js = map[evName];
            if (js.length > 0) {
                [webView evaluateJavaScript:js completionHandler:nil];
            }
        }
    }
    NSMutableArray<NSString *> *q = self.pendingScripts[k];
    if (q.count > 0) {
        NSArray<NSString *> *copy = [q copy];
        [q removeAllObjects];
        for (NSString *js in copy) {
            [webView evaluateJavaScript:js completionHandler:nil];
        }
    }
}

- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    (void)navigation;
    if (error.code == NSURLErrorCancelled) return;
    NSInteger browserId = webView.tag - 94000;
    NSNumber *k = @(browserId);
    NSString *savedUrl = self.browserUrls[k];
    if (!savedUrl.length) return;
    [self.loadedBrowsers removeObject:k];
    [self.needsEventReplay addObject:k];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.browsers[k] == webView) {
            [self loadUrlIntoWebView:webView rawUrl:savedUrl];
        }
    });
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self webView:webView didFailNavigation:navigation withError:error];
}

#pragma mark - WKScriptMessageHandler

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    (void)userContentController;
    if (![message.name isEqualToString:@"rlCef"] || ![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary *dict = (NSDictionary *)message.body;
    NSString *cmd = [dict[@"cmd"] isKindOfClass:NSString.class] ? dict[@"cmd"] : @"emit";
    NSInteger browserId = [dict[@"browserId"] integerValue];

    if ([cmd isEqualToString:@"focus"]) {
        BOOL focused = [dict[@"focused"] boolValue];
        [self setBrowserFocused:browserId focused:focused];
        return;
    }

    NSString *eventName = [dict[@"event"] isKindOfClass:NSString.class] ? dict[@"event"] : @"";
    NSArray *args = [dict[@"args"] isKindOfClass:NSArray.class] ? dict[@"args"] : @[];
    if (self.eventHandler && eventName.length) {
        self.eventHandler(browserId, eventName, args);
    }
}

@end
