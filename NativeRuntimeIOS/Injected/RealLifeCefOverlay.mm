#import "RealLifeCefOverlay.h"
#import <WebKit/WebKit.h>

@interface RealLifeCefOverlay () <WKScriptMessageHandler, WKNavigationDelegate>
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, WKWebView *> *browsers;
@property(nonatomic, copy) void (^eventHandler)(NSInteger browserId, NSString *eventName, NSArray *args);
@end

@implementation RealLifeCefOverlay

+ (instancetype)shared {
    static RealLifeCefOverlay *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [RealLifeCefOverlay new];
        instance.browsers = [NSMutableDictionary new];
    });
    return instance;
}

- (void)setEventHandler:(void (^)(NSInteger, NSString *, NSArray *))handler {
    _eventHandler = [handler copy];
}

- (BOOL)hasActiveBrowser {
    return self.browsers.count > 0;
}

- (NSString *)cefBridgeBootstrapJS:(NSInteger)browserId {
    return [NSString stringWithFormat:@"(function(){\n"
            "  if (window.cef && window.cef.__rlInit) return;\n"
            "  const listeners = {};\n"
            "  window.cef = {\n"
            "    __rlInit: true,\n"
            "    __browserId: %ld,\n"
            "    on: function(ev, cb) { (listeners[ev] = listeners[ev] || []).push(cb); },\n"
            "    off: function(ev, cb) { if (!listeners[ev]) return; listeners[ev] = cb ? listeners[ev].filter(f => f !== cb) : []; },\n"
            "    emit: function(ev) {\n"
            "      const args = Array.prototype.slice.call(arguments, 1);\n"
            "      try {\n"
            "        window.webkit.messageHandlers.rlCef.postMessage({ browserId: %ld, event: String(ev), args: args });\n"
            "      } catch(e) {}\n"
            "    },\n"
            "    __dispatch: function(ev, args) {\n"
            "      const list = listeners[ev] || [];\n"
            "      for (let i = 0; i < list.length; i++) { try { list[i].apply(null, args || []); } catch(e) {} }\n"
            "    }\n"
            "  };\n"
            "  window.gecko = window.cef;\n"
            "})();", (long)browserId, (long)browserId];
}

- (void)createBrowser:(NSInteger)browserId url:(NSString *)url focused:(BOOL)focused hidden:(BOOL)hidden inWindow:(UIWindow *)window {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self destroyBrowser:browserId];
        UIWindow *host = window;
        if (!host) {
            if (@available(iOS 13.0, *)) {
                for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                    if ([scene isKindOfClass:UIWindowScene.class]) {
                        UIWindowScene *ws = (UIWindowScene *)scene;
                        for (UIWindow *w in ws.windows) {
                            if (w.isKeyWindow) { host = w; break; }
                        }
                        if (!host && ws.windows.firstObject) host = ws.windows.firstObject;
                        if (host) break;
                    }
                }
            }
            if (!host) host = UIApplication.sharedApplication.keyWindow;
        }
        if (!host) return;

        WKWebViewConfiguration *cfg = [WKWebViewConfiguration new];
        cfg.allowsInlineMediaPlayback = YES;
        if (@available(iOS 10.0, *)) {
            cfg.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
        }
        WKUserContentController *ucc = [WKUserContentController new];
        [ucc addScriptMessageHandler:self name:@"rlCef"];
        WKUserScript *bootstrap = [[WKUserScript alloc] initWithSource:[self cefBridgeBootstrapJS:browserId]
                                                         injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                      forMainFrameOnly:NO];
        [ucc addUserScript:bootstrap];
        cfg.userContentController = ucc;

        WKWebView *wv = [[WKWebView alloc] initWithFrame:host.bounds configuration:cfg];
        wv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        wv.opaque = NO;
        wv.backgroundColor = UIColor.clearColor;
        wv.scrollView.backgroundColor = UIColor.clearColor;
        wv.scrollView.bounces = NO;
        wv.navigationDelegate = self;
        wv.hidden = hidden;
        wv.userInteractionEnabled = focused;
        wv.tag = 94000 + browserId;

        [host addSubview:wv];
        self.browsers[@(browserId)] = wv;

        NSURL *target = [NSURL URLWithString:url ?: @""];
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
    });
}

- (void)destroyBrowser:(NSInteger)browserId {
    dispatch_async(dispatch_get_main_queue(), ^{
        WKWebView *wv = self.browsers[@(browserId)];
        if (!wv) return;
        [wv.configuration.userContentController removeScriptMessageHandlerForName:@"rlCef"];
        [wv stopLoading];
        [wv removeFromSuperview];
        [self.browsers removeObjectForKey:@(browserId)];
    });
}

- (void)destroyAllBrowsers {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSArray<NSNumber *> *keys = self.browsers.allKeys.copy;
        for (NSNumber *k in keys) {
            [self destroyBrowser:k.integerValue];
        }
    });
}

- (void)setBrowserHidden:(NSInteger)browserId hidden:(BOOL)hidden {
    dispatch_async(dispatch_get_main_queue(), ^{
        WKWebView *wv = self.browsers[@(browserId)];
        if (wv) wv.hidden = hidden;
    });
}

- (void)setBrowserFocused:(NSInteger)browserId focused:(BOOL)focused {
    dispatch_async(dispatch_get_main_queue(), ^{
        WKWebView *wv = self.browsers[@(browserId)];
        if (wv) wv.userInteractionEnabled = focused;
    });
}

- (void)emitToBrowser:(NSInteger)browserId eventName:(NSString *)eventName argsJson:(NSString *)argsJson {
    NSString *safeArgs = (argsJson.length > 0) ? argsJson : @"[]";
    NSData *evData = [NSJSONSerialization dataWithJSONObject:@[eventName ?: @""] options:0 error:nil];
    NSString *evArr = evData ? [[NSString alloc] initWithData:evData encoding:NSUTF8StringEncoding] : @"[\"\"]";
    NSString *js = [NSString stringWithFormat:@"window.cef && window.cef.__dispatch((%@)[0], %@);", evArr, safeArgs];
    [self evalJS:browserId script:js];
}

- (void)evalJS:(NSInteger)browserId script:(NSString *)script {
    if (!script.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        WKWebView *wv = self.browsers[@(browserId)];
        if (wv) [wv evaluateJavaScript:script completionHandler:nil];
    });
}

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:@"rlCef"] || ![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary *dict = (NSDictionary *)message.body;
    NSInteger browserId = [dict[@"browserId"] integerValue];
    NSString *eventName = [dict[@"event"] isKindOfClass:NSString.class] ? dict[@"event"] : @"";
    NSArray *args = [dict[@"args"] isKindOfClass:NSArray.class] ? dict[@"args"] : @[];
    if (self.eventHandler && eventName.length) {
        self.eventHandler(browserId, eventName, args);
    }
}

@end
