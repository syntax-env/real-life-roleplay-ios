#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#include <dlfcn.h>
#include <execinfo.h>
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <memory>
#include <string>
#include <unordered_set>
#include <vector>

#import "ZonaAppleDataSync.h"
#import "ZonaApplePathRedirect.h"
#import "RealLifeCefOverlay.h"
#import "OmpCefClient.h"
#import "SampIOSLauncherUI.h"
#include "SampIOSSession.h"
#include "SampVoiceIOS.h"
#include "RealLifeEffectsIOS.h"
#include "GTAIOSBridge.h"
#include "GTAIOSMappedEngine.h"

static const NSUInteger kMaxChatLines = 80;
static volatile const char *gRLBootStage = "preboot";

static NSString *RLDecodeSampString(const std::string& raw) {
    if (raw.empty()) return @"";
    NSString *utf8 = [[NSString alloc] initWithBytes:raw.data() length:raw.size() encoding:NSUTF8StringEncoding];
    if (utf8) return utf8;
    NSString *cp1252 = [[NSString alloc] initWithBytes:raw.data() length:raw.size() encoding:NSWindowsCP1252StringEncoding];
    return cp1252 ?: @"";
}

static UIColor *RLColorFromRGBA(uint32_t rgba) {
    CGFloat r = ((rgba >> 24) & 0xFF) / 255.0;
    CGFloat g = ((rgba >> 16) & 0xFF) / 255.0;
    CGFloat b = ((rgba >> 8) & 0xFF) / 255.0;
    CGFloat a = (rgba & 0xFF) / 255.0;
    if (a < 0.15) a = 1.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

static UIColor *RLColorFromABGR(uint32_t abgr) {
    CGFloat r = (abgr & 0xFF) / 255.0;
    CGFloat g = ((abgr >> 8) & 0xFF) / 255.0;
    CGFloat b = ((abgr >> 16) & 0xFF) / 255.0;
    CGFloat a = ((abgr >> 24) & 0xFF) / 255.0;
    if (a < 0.05) a = 0.85;
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

static BOOL RLParseHexColor(NSString *hex, UIColor **outColor) {
    if (hex.length != 6) return NO;
    unsigned int rgb = 0;
    for (NSUInteger i = 0; i < 6; ++i) {
        unichar c = [hex characterAtIndex:i];
        unsigned int v = 0;
        if (c >= '0' && c <= '9') v = (unsigned int)(c - '0');
        else if (c >= 'a' && c <= 'f') v = (unsigned int)(10 + c - 'a');
        else if (c >= 'A' && c <= 'F') v = (unsigned int)(10 + c - 'A');
        else return NO;
        rgb = (rgb << 4) | v;
    }
    if (outColor) {
        *outColor = [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                                    green:((rgb >> 8) & 0xFF) / 255.0
                                     blue:(rgb & 0xFF) / 255.0
                                    alpha:1.0];
    }
    return YES;
}

static NSString *RLStripGtaTildeCodes(NSString *rawText) {
    if (!rawText.length) return @"";
    NSMutableString *clean = [NSMutableString stringWithCapacity:rawText.length];
    NSUInteger len = rawText.length;
    for (NSUInteger i = 0; i < len; ++i) {
        unichar c = [rawText characterAtIndex:i];
        if (c == '~' && i + 2 < len && [rawText characterAtIndex:i + 2] == '~') {
            unichar code = [rawText characterAtIndex:i + 1];
            if (code == 'n' || code == 'N') [clean appendString:@"\n"];
            i += 2;
            continue;
        }
        [clean appendFormat:@"%C", c];
    }
    return clean;
}

static NSAttributedString *RLAttributedSampText(NSString *text, UIColor *defaultColor, UIFont *font, BOOL withShadow) {
    NSMutableAttributedString *result = [NSMutableAttributedString new];
    if (!text.length) return result;

    NSShadow *shadow = nil;
    if (withShadow) {
        shadow = [NSShadow new];
        shadow.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.95];
        shadow.shadowOffset = CGSizeMake(1.0, 1.0);
        shadow.shadowBlurRadius = 1.6;
    }

    UIColor *currentColor = defaultColor ?: UIColor.whiteColor;
    NSUInteger len = text.length;
    NSUInteger i = 0;
    NSUInteger chunkStart = 0;

    auto flushChunk = [&](NSUInteger end) {
        if (end <= chunkStart) return;
        NSString *piece = [text substringWithRange:NSMakeRange(chunkStart, end - chunkStart)];
        NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithDictionary:@{
            NSForegroundColorAttributeName: currentColor,
            NSFontAttributeName: font
        }];
        if (shadow) attrs[NSShadowAttributeName] = shadow;
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:piece attributes:attrs]];
    };

    while (i < len) {
        if ([text characterAtIndex:i] == '{' && i + 7 < len && [text characterAtIndex:i + 7] == '}') {
            NSString *hex = [text substringWithRange:NSMakeRange(i + 1, 6)];
            UIColor *parsed = nil;
            if (RLParseHexColor(hex, &parsed)) {
                flushChunk(i);
                currentColor = parsed;
                i += 8;
                chunkStart = i;
                continue;
            }
        }
        ++i;
    }
    flushChunk(len);
    return result;
}

static NSString *RLStripSampColors(NSString *text) {
    if (!text.length) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:text.length];
    NSUInteger len = text.length;
    NSUInteger i = 0;
    while (i < len) {
        if ([text characterAtIndex:i] == '{' && i + 7 < len && [text characterAtIndex:i + 7] == '}') {
            NSString *hex = [text substringWithRange:NSMakeRange(i + 1, 6)];
            if (RLParseHexColor(hex, NULL)) {
                i += 8;
                continue;
            }
        }
        [out appendFormat:@"%C", [text characterAtIndex:i]];
        ++i;
    }
    return out;
}

static BOOL RLIsBikeModel(int modelId) {
    switch (modelId) {
        case 448: case 461: case 462: case 463: case 468: case 471:
        case 481: case 509: case 510: case 521: case 522: case 523:
        case 581: case 586:
            return YES;
        default:
            return NO;
    }
}

#pragma mark - Passthrough Container View (Only Intercepts Touches on Interactive Subviews)

@interface RLPassthroughView : UIView
@end

@implementation RLPassthroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return (hit == self) ? nil : hit;
}
@end

#pragma mark - Calibrated Obsidian & Burnished Amber Design Tokens (In-Game HUD)

static inline UIColor *RLHudObsidian(CGFloat alpha) {
    return [UIColor colorWithRed:11.0/255.0 green:13.0/255.0 blue:19.0/255.0 alpha:alpha];
}
static inline UIColor *RLHudSurfaceElevated(CGFloat alpha) {
    return [UIColor colorWithRed:20.0/255.0 green:24.0/255.0 blue:35.0/255.0 alpha:alpha];
}
static inline UIColor *RLHudAmber(CGFloat alpha) {
    return [UIColor colorWithRed:224.0/255.0 green:164.0/255.0 blue:62.0/255.0 alpha:alpha];
}
static inline UIColor *RLHudOnline(CGFloat alpha) {
    return [UIColor colorWithRed:52.0/255.0 green:179.0/255.0 blue:122.0/255.0 alpha:alpha];
}
static inline UIColor *RLHudDanger(CGFloat alpha) {
    return [UIColor colorWithRed:217.0/255.0 green:83.0/255.0 blue:83.0/255.0 alpha:alpha];
}
static inline UIColor *RLHudCtaLight(void) {
    return [UIColor colorWithRed:244.0/255.0 green:245.0/255.0 blue:247.0/255.0 alpha:1.0];
}
static inline UIColor *RLHudInkDark(void) {
    return [UIColor colorWithRed:10.0/255.0 green:11.0/255.0 blue:15.0/255.0 alpha:1.0];
}
static inline UIColor *RLHudInkPrimary(void) {
    return [UIColor colorWithRed:245.0/255.0 green:246.0/255.0 blue:248.0/255.0 alpha:1.0];
}
static inline void RLTriggerLightHaptic(void) {
    if (@available(iOS 10.0, *)) {
        static UIImpactFeedbackGenerator *gen = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        });
        [gen impactOccurred];
    }
}

#pragma mark - Tactile Obsidian Action Button (UI/UX Pro Max)

@interface RLTactileButton : UIButton
@property(nonatomic, strong) CAGradientLayer *topSheenLayer;
@end

@implementation RLTactileButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = YES;
        self.layer.cornerRadius = 9.0;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        _topSheenLayer = [CAGradientLayer layer];
        _topSheenLayer.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:0.10].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
        ];
        _topSheenLayer.locations = @[@0.0, @0.45];
        _topSheenLayer.startPoint = CGPointMake(0.5, 0.0);
        _topSheenLayer.endPoint = CGPointMake(0.5, 1.0);
        [self.layer insertSublayer:_topSheenLayer atIndex:0];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.topSheenLayer.frame = self.bounds;
}

- (void)setHighlighted:(BOOL)highlighted {
    BOOL changed = (self.highlighted != highlighted);
    [super setHighlighted:highlighted];
    if (changed && highlighted) {
        RLTriggerLightHaptic();
    }
    [UIView animateWithDuration:0.11 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.96, 0.96) : CGAffineTransformIdentity;
        self.alpha = highlighted ? 0.86 : 1.0;
    } completion:nil];
}

@end

#pragma mark - Refractive Obsidian Circular HUD Button (UI/UX Pro Max)

@interface RLGlowGlassButton : UIButton
@property(nonatomic, assign) BOOL activeGlow;
@property(nonatomic, assign) BOOL showsThreeDots;
@property(nonatomic, strong) UIView *glassClipView;
@property(nonatomic, strong) UIVisualEffectView *blurView;
@property(nonatomic, strong) UIView *tintOverlay;
@property(nonatomic, strong) CAGradientLayer *sheenLayer;
@property(nonatomic, strong) CAShapeLayer *outerRingLayer;
@property(nonatomic, strong) CAShapeLayer *dotsLayer;
@end

@implementation RLGlowGlassButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = NO;
        self.backgroundColor = UIColor.clearColor;
        // Subtle dark elevation shadow (no neon white outer glow)
        self.layer.shadowColor = [UIColor colorWithRed:4.0/255.0 green:5.0/255.0 blue:9.0/255.0 alpha:1.0].CGColor;
        self.layer.shadowOffset = CGSizeMake(0, 4.0);
        self.layer.shadowRadius = 10.0;
        self.layer.shadowOpacity = 0.45;

        _outerRingLayer = [CAShapeLayer layer];
        _outerRingLayer.fillColor = UIColor.clearColor.CGColor;
        _outerRingLayer.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        _outerRingLayer.lineWidth = 1.0;
        [self.layer addSublayer:_outerRingLayer];

        _glassClipView = [[UIView alloc] initWithFrame:self.bounds];
        _glassClipView.clipsToBounds = YES;
        _glassClipView.userInteractionEnabled = NO;
        _glassClipView.layer.borderWidth = 1.1;
        _glassClipView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
        [self addSubview:_glassClipView];

        UIBlurEffectStyle blurStyle = UIBlurEffectStyleDark;
        if (@available(iOS 13.0, *)) {
            blurStyle = UIBlurEffectStyleSystemUltraThinMaterialDark;
        }
        _blurView = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:blurStyle]];
        _blurView.alpha = 0.85;
        _blurView.userInteractionEnabled = NO;
        [_glassClipView addSubview:_blurView];

        _tintOverlay = [[UIView alloc] initWithFrame:self.bounds];
        _tintOverlay.backgroundColor = RLHudObsidian(0.68);
        _tintOverlay.userInteractionEnabled = NO;
        [_glassClipView addSubview:_tintOverlay];

        _sheenLayer = [CAGradientLayer layer];
        _sheenLayer.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:0.16].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
        ];
        _sheenLayer.locations = @[@0.0, @0.42];
        _sheenLayer.startPoint = CGPointMake(0.5, 0.0);
        _sheenLayer.endPoint = CGPointMake(0.5, 1.0);
        [_glassClipView.layer addSublayer:_sheenLayer];

        _dotsLayer = [CAShapeLayer layer];
        _dotsLayer.fillColor = RLHudInkPrimary().CGColor;
        _dotsLayer.hidden = YES;
        [self.layer addSublayer:_dotsLayer];

        [self setTitleColor:RLHudInkPrimary() forState:UIControlStateNormal];
    }
    return self;
}

// Expand hit area to at least 44x44pt without bloating visual HUD footprint
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat dx = MIN(0.0, (self.bounds.size.width - 44.0) * 0.5);
    CGFloat dy = MIN(0.0, (self.bounds.size.height - 44.0) * 0.5);
    return CGRectContainsPoint(CGRectInset(self.bounds, dx, dy), point);
}

- (void)setActiveGlow:(BOOL)activeGlow {
    if (_activeGlow == activeGlow) return;
    _activeGlow = activeGlow;
    [self refreshGlowAppearance];
}

- (void)setShowsThreeDots:(BOOL)showsThreeDots {
    _showsThreeDots = showsThreeDots;
    self.dotsLayer.hidden = !showsThreeDots;
}

- (void)refreshGlowAppearance {
    if (self.activeGlow) {
        self.tintOverlay.backgroundColor = [UIColor colorWithRed:32.0/255.0 green:26.0/255.0 blue:16.0/255.0 alpha:0.84];
        self.glassClipView.layer.borderColor = RLHudAmber(0.82).CGColor;
        self.outerRingLayer.strokeColor = RLHudAmber(0.32).CGColor;
        self.dotsLayer.fillColor = RLHudAmber(1.0).CGColor;
        [self setTitleColor:RLHudAmber(1.0) forState:UIControlStateNormal];
    } else {
        self.tintOverlay.backgroundColor = RLHudObsidian(0.68);
        self.glassClipView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
        self.outerRingLayer.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
        self.dotsLayer.fillColor = RLHudInkPrimary().CGColor;
        [self setTitleColor:RLHudInkPrimary() forState:UIControlStateNormal];
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    BOOL changed = (self.highlighted != highlighted);
    [super setHighlighted:highlighted];
    if (changed && highlighted) {
        RLTriggerLightHaptic();
    }
    [UIView animateWithDuration:0.11 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
        if (highlighted) {
            self.glassClipView.layer.borderColor = RLHudAmber(0.92).CGColor;
        } else {
            self.glassClipView.layer.borderColor = (self.activeGlow ? RLHudAmber(0.82) : [UIColor colorWithWhite:1.0 alpha:0.24]).CGColor;
        }
    } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (CGRectIsEmpty(b)) return;
    CGFloat radius = MIN(b.size.width, b.size.height) * 0.5;
    self.glassClipView.frame = b;
    self.glassClipView.layer.cornerRadius = radius;
    self.blurView.frame = b;
    self.tintOverlay.frame = b;
    self.sheenLayer.frame = b;

    CGRect outerRect = CGRectInset(b, -3.5, -3.5);
    self.outerRingLayer.frame = b;
    self.outerRingLayer.path = [UIBezierPath bezierPathWithOvalInRect:outerRect].CGPath;
    self.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:b].CGPath;

    self.dotsLayer.frame = b;
    UIBezierPath *dotsPath = [UIBezierPath bezierPath];
    CGFloat cx = CGRectGetMidX(b);
    CGFloat cy = CGRectGetMidY(b);
    CGFloat dotR = 2.2;
    CGFloat spacing = 7.4;
    for (int i = -1; i <= 1; ++i) {
        CGRect dotRect = CGRectMake(cx + i * spacing - dotR, cy - dotR, dotR * 2.0, dotR * 2.0);
        [dotsPath appendPath:[UIBezierPath bezierPathWithOvalInRect:dotRect]];
    }
    self.dotsLayer.path = dotsPath.CGPath;
    if (self.titleLabel) {
        [self bringSubviewToFront:self.titleLabel];
    }
}

@end

#pragma mark - Refractive Obsidian Circular Weapon Switcher Button

@interface RLGtaWeaponSwitchButton : UIButton
@property(nonatomic, strong) CAGradientLayer *sheenLayer;
@property(nonatomic, strong) CAShapeLayer *gunLayer;
@property(nonatomic, strong) CAShapeLayer *arrowsOutlineLayer;
@property(nonatomic, strong) CAShapeLayer *arrowsFillLayer;
@end

@implementation RLGtaWeaponSwitchButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = RLHudObsidian(0.74);
        self.layer.borderWidth = 1.25;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
        self.clipsToBounds = YES;

        _sheenLayer = [CAGradientLayer layer];
        _sheenLayer.colors = @[
            (id)[UIColor colorWithWhite:1.0 alpha:0.14].CGColor,
            (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
        ];
        _sheenLayer.locations = @[@0.0, @0.45];
        _sheenLayer.startPoint = CGPointMake(0.5, 0.0);
        _sheenLayer.endPoint = CGPointMake(0.5, 1.0);
        [self.layer addSublayer:_sheenLayer];

        _gunLayer = [CAShapeLayer layer];
        _gunLayer.fillColor = RLHudInkPrimary().CGColor;
        _gunLayer.strokeColor = RLHudObsidian(0.92).CGColor;
        _gunLayer.lineWidth = 1.2;
        _gunLayer.lineJoin = kCALineJoinRound;
        [self.layer addSublayer:_gunLayer];

        _arrowsOutlineLayer = [CAShapeLayer layer];
        _arrowsOutlineLayer.fillColor = UIColor.clearColor.CGColor;
        _arrowsOutlineLayer.strokeColor = RLHudObsidian(0.92).CGColor;
        _arrowsOutlineLayer.lineWidth = 4.6;
        _arrowsOutlineLayer.lineCap = kCALineCapRound;
        _arrowsOutlineLayer.lineJoin = kCALineJoinRound;
        [self.layer addSublayer:_arrowsOutlineLayer];

        _arrowsFillLayer = [CAShapeLayer layer];
        _arrowsFillLayer.fillColor = UIColor.clearColor.CGColor;
        _arrowsFillLayer.strokeColor = RLHudAmber(0.95).CGColor;
        _arrowsFillLayer.lineWidth = 2.2;
        _arrowsFillLayer.lineCap = kCALineCapRound;
        _arrowsFillLayer.lineJoin = kCALineJoinRound;
        [self.layer addSublayer:_arrowsFillLayer];
    }
    return self;
}

- (void)setHighlighted:(BOOL)highlighted {
    BOOL changed = (self.highlighted != highlighted);
    [super setHighlighted:highlighted];
    if (changed && highlighted) {
        RLTriggerLightHaptic();
    }
    UIColor *fill = highlighted ? RLHudAmber(1.0) : RLHudInkPrimary();
    self.gunLayer.fillColor = fill.CGColor;
    self.arrowsFillLayer.strokeColor = highlighted ? RLHudInkPrimary().CGColor : RLHudAmber(0.95).CGColor;
    self.layer.borderColor = (highlighted ? RLHudAmber(0.9) : [UIColor colorWithWhite:1.0 alpha:0.24]).CGColor;
    [UIView animateWithDuration:0.10 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.transform = highlighted ? CGAffineTransformMakeScale(0.92, 0.92) : CGAffineTransformIdentity;
    } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    if (CGRectIsEmpty(b)) return;
    CGFloat s = MIN(b.size.width, b.size.height);
    self.layer.cornerRadius = s * 0.5;
    self.sheenLayer.frame = b;
    CGFloat cx = CGRectGetMidX(b);
    CGFloat cy = CGRectGetMidY(b);

    // Bold GTA-style pistol silhouette (upper half)
    UIBezierPath *gun = [UIBezierPath bezierPath];
    CGFloat gx = cx - s * 0.24;
    CGFloat gy = cy - s * 0.28;
    [gun moveToPoint:CGPointMake(gx, gy)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.43, gy)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.45, gy - s * 0.035)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.48, gy)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.48, gy + s * 0.125)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.24, gy + s * 0.125)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.20, gy + s * 0.19)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.135, gy + s * 0.19)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.11, gy + s * 0.285)];
    [gun addLineToPoint:CGPointMake(gx - s * 0.02, gy + s * 0.285)];
    [gun addLineToPoint:CGPointMake(gx + s * 0.025, gy + s * 0.125)];
    [gun addLineToPoint:CGPointMake(gx, gy + s * 0.125)];
    [gun closePath];
    self.gunLayer.frame = b;
    self.gunLayer.path = gun.CGPath;

    // Bold twin curved swap arrows (lower half)
    CGFloat ay = cy + s * 0.18;
    CGFloat ar = s * 0.13;
    UIBezierPath *arrows = [UIBezierPath bezierPath];

    UIBezierPath *topArc = [UIBezierPath bezierPathWithArcCenter:CGPointMake(cx, ay)
                                                          radius:ar
                                                      startAngle:(CGFloat)(M_PI * 1.12)
                                                        endAngle:(CGFloat)(M_PI * 1.90)
                                                       clockwise:YES];
    CGPoint ta = CGPointMake(cx + ar * cos(M_PI * 1.90), ay + ar * sin(M_PI * 1.90));
    [topArc moveToPoint:CGPointMake(ta.x - s * 0.075, ta.y - s * 0.01)];
    [topArc addLineToPoint:ta];
    [topArc addLineToPoint:CGPointMake(ta.x + s * 0.005, ta.y - s * 0.08)];

    UIBezierPath *botArc = [UIBezierPath bezierPathWithArcCenter:CGPointMake(cx, ay)
                                                          radius:ar
                                                      startAngle:(CGFloat)(M_PI * 0.12)
                                                        endAngle:(CGFloat)(M_PI * 0.90)
                                                       clockwise:YES];
    CGPoint ba = CGPointMake(cx + ar * cos(M_PI * 0.90), ay + ar * sin(M_PI * 0.90));
    [botArc moveToPoint:CGPointMake(ba.x + s * 0.075, ba.y + s * 0.01)];
    [botArc addLineToPoint:ba];
    [botArc addLineToPoint:CGPointMake(ba.x - s * 0.005, ba.y + s * 0.08)];

    [arrows appendPath:topArc];
    [arrows appendPath:botArc];
    self.arrowsOutlineLayer.frame = b;
    self.arrowsOutlineLayer.path = arrows.CGPath;
    self.arrowsFillLayer.frame = b;
    self.arrowsFillLayer.path = arrows.CGPath;
}

@end

#pragma mark - In-Game SA-MP Overlay & Session Controller

@interface ZonaAppleRuntimeUI : NSObject <UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, weak) UIWindow *hostWindow;
@property(nonatomic, strong) RLLoadingOverlayView *bootLoadingOverlay;

// Pending auto-connect params passed from RLLauncherViewController
@property(nonatomic, copy) NSString *pendingAutoHost;
@property(nonatomic, assign) NSInteger pendingAutoPort;
@property(nonatomic, copy) NSString *pendingAutoNickname;
@property(nonatomic, copy) NSString *pendingAutoPassword;
@property(nonatomic, assign) BOOL autoConnectPending;

// Top-left transparent SA-MP Chat + Chat Input Bar
@property(nonatomic, strong) UIView *chatContainer;
@property(nonatomic, strong) UITextView *chatTextView;
@property(nonatomic, strong) NSMutableArray<NSAttributedString *> *chatLines;
@property(nonatomic, strong) UIView *chatInputBar;
@property(nonatomic, strong) UITextField *chatInputField;
@property(nonatomic, strong) NSLayoutConstraint *chatInputBottomConstraint;

// Mid-left floating (...) glow-glass toggle + Virtual Keys strip (TAB/ALT/F/H/Y/N/C) + FPS label
@property(nonatomic, strong) RLGlowGlassButton *dotsToggleButton;
@property(nonatomic, strong) UIView *virtualKeysBackdrop;
@property(nonatomic, strong) UIStackView *virtualKeysStrip;
@property(nonatomic, strong) UILabel *fpsLabel;
@property(nonatomic, assign) BOOL virtualKeysExpanded;
@property(nonatomic, assign) BOOL pauseMenuHiddenActive;

// Top-right frosted glass HUD: money pill, 4-icon glass capsule (+ collapse chevron), and N + Settings pill.
@property(nonatomic, strong) UIView *moneyPill;
@property(nonatomic, strong) UILabel *moneyLabel;
@property(nonatomic, strong) UIView *topRightCapsule;
@property(nonatomic, strong) UIButton *capsuleCollapseButton;
@property(nonatomic, strong) NSArray<UIButton *> *capsuleCollapsibleButtons;
@property(nonatomic, strong) NSLayoutConstraint *topRightCapsuleWidthConstraint;
@property(nonatomic, assign) BOOL topRightCapsuleCollapsed;
@property(nonatomic, strong) UIView *actionSettingsPill;
@property(nonatomic, strong) UIButton *micButton;
@property(nonatomic, assign) NSInteger lastMicVisualState;
@property(nonatomic, assign) BOOL micEditMode;
@property(nonatomic, assign) BOOL adjustableHudWasOpen;
@property(nonatomic, assign) NSInteger editSelectedTarget; // 0=Mic, 1=WeaponSwitch
@property(nonatomic, assign) CGFloat micButtonSize;
@property(nonatomic, strong) NSLayoutConstraint *micWidthConstraint;
@property(nonatomic, strong) NSLayoutConstraint *micHeightConstraint;
@property(nonatomic, strong) NSLayoutConstraint *micTrailingConstraint;
@property(nonatomic, strong) NSLayoutConstraint *micCenterYConstraint;
@property(nonatomic, strong) UIPanGestureRecognizer *micPanGesture;
@property(nonatomic, strong) UIPinchGestureRecognizer *micPinchGesture;
@property(nonatomic, assign) CGFloat weaponButtonSize;
@property(nonatomic, strong) NSLayoutConstraint *weaponWidthConstraint;
@property(nonatomic, strong) NSLayoutConstraint *weaponHeightConstraint;
@property(nonatomic, strong) NSLayoutConstraint *weaponTrailingConstraint;
@property(nonatomic, strong) NSLayoutConstraint *weaponCenterYConstraint;
@property(nonatomic, strong) UIPanGestureRecognizer *weaponPanGesture;
@property(nonatomic, strong) UIPinchGestureRecognizer *weaponPinchGesture;
@property(nonatomic, strong) UIView *micEditBar;
@property(nonatomic, strong) UIButton *micEditTargetBtn;
@property(nonatomic, strong) UISlider *micSizeSlider;
@property(nonatomic, strong) UILabel *micSizeValueLabel;
@property(nonatomic, strong) UIButton *editVoiceButton;
@property(nonatomic, strong) UIButton *editChatButton;
@property(nonatomic, strong) RLGtaWeaponSwitchButton *weaponSwitchButton;


// Quick Connection / Settings Modal
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, strong) UITextField *serverField;
@property(nonatomic, strong) UITextField *nicknameField;
@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UIProgressView *progressView;
@property(nonatomic, strong) UIButton *connectButton;
@property(nonatomic, strong) UIButton *syncButton;
@property(nonatomic, strong) ZonaAppleDataSync *dataSync;

// SA-MP TAB Scoreboard Modal
@property(nonatomic, strong) UIView *scoreboardBackdrop;
@property(nonatomic, strong) UILabel *scoreboardTitleLabel;
@property(nonatomic, strong) UILabel *scoreboardCountLabel;
@property(nonatomic, strong) UITableView *scoreboardTableView;
@property(nonatomic, strong) NSTimer *scoreboardRefreshTimer;

// SA-MP Dialog Modal (all 6 styles)
@property(nonatomic, strong) UIView *dialogBackdrop;
@property(nonatomic, strong) UIView *dialogCard;
@property(nonatomic, strong) UILabel *dialogTitleLabel;
@property(nonatomic, strong) UILabel *dialogHeaderLabel;
@property(nonatomic, strong) UITextView *dialogMessageView;
@property(nonatomic, strong) UITableView *dialogTableView;
@property(nonatomic, strong) UITextField *dialogInputField;
@property(nonatomic, strong) UIButton *dialogButton1;
@property(nonatomic, strong) UIButton *dialogButton2;
@property(nonatomic, strong) NSLayoutConstraint *dialogCardCenterYConstraint;

@property(nonatomic, assign) int16_t activeDialogId;
@property(nonatomic, assign) uint8_t activeDialogStyle;
@property(nonatomic, strong) NSArray<NSString *> *dialogListRows;
@property(nonatomic, assign) NSInteger selectedDialogRow;
@property(nonatomic, assign) NSInteger lastTappedRow;
@property(nonatomic, assign) NSTimeInterval lastTapTimestamp;

// SA-MP 3D Text Labels, Name Tags, Chat Bubbles, Kill Feed & Speaker List
@property(nonatomic, strong) RLPassthroughView *label3DLayer;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, UILabel *> *label3DViews;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, UIView *> *nameTagViews;
@property(nonatomic, strong) NSTimer *label3DTimer;
@property(nonatomic, strong) UILabel *killFeedLabel;
@property(nonatomic, strong) NSMutableArray<NSString *> *killFeedLines;
@property(nonatomic, strong) UILabel *speakerListLabel;
@property(nonatomic, strong) AVPlayer *audioStreamPlayer;
@property(nonatomic, strong) RLPassthroughView *textDrawLayer;
@property(nonatomic, strong) UIButton *textDrawCancelButton;

// GameText banner & timers
@property(nonatomic, strong) UILabel *gameTextLabel;
@property(nonatomic, strong) CADisplayLink *fpsLink;
@property(nonatomic, assign) CFTimeInterval fpsLastTimestamp;
@property(nonatomic, assign) NSInteger fpsFrameCount;
@property(nonatomic, strong) NSTimer *bootDriverTimer;
@property(nonatomic, strong) NSTimer *hudTelemetryTimer;
@property(nonatomic, assign) BOOL loadingSceneApplied;
@property(nonatomic, assign) BOOL serverCameraTookOver;
@property(nonatomic, assign) NSInteger gameTextGeneration;

+ (instancetype)shared;
- (void)prepareAutoConnectHost:(NSString *)host port:(NSInteger)port nickname:(NSString *)nick password:(NSString *)password;
- (void)attachBootLoadingOverlayToWindow:(UIWindow *)window;
- (void)installWhenReady;
- (void)startBoot3DWorldDriver;
- (void)showGameText:(NSString *)rawText durationMs:(NSInteger)durationMs;
- (void)markServerCameraActive;
@end

@implementation ZonaAppleRuntimeUI {
    std::unique_ptr<zonaapple::SampIOSSession> _session;
    std::vector<zonaapple::SampScoreboardPlayer> _scoreboardRows;
}

+ (instancetype)shared {
    static ZonaAppleRuntimeUI *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [ZonaAppleRuntimeUI new]; });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _session = std::make_unique<zonaapple::SampIOSSession>();
        _dataSync = [ZonaAppleDataSync new];
        _chatLines = [NSMutableArray array];
        _activeDialogId = -1;
        _selectedDialogRow = 0;
        _lastTappedRow = -1;

        __weak ZonaAppleRuntimeUI *weakSelf = self;
        _session->setChatCallback([weakSelf](const zonaapple::SampChatMessage& msg) {
            NSString *text = RLDecodeSampString(msg.text);
            uint32_t rgba = msg.rgbaColor;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf appendChatText:text rgba:rgba];
            });
        });
        _session->setDialogCallback([weakSelf](const zonaapple::SampDialog& dlg) {
            int16_t dlgId = dlg.id;
            uint8_t style = dlg.style;
            NSString *title = RLDecodeSampString(dlg.title);
            NSString *button1 = RLDecodeSampString(dlg.button1);
            NSString *button2 = RLDecodeSampString(dlg.button2);
            NSString *info = RLDecodeSampString(dlg.info);
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf showDialogId:dlgId style:style title:title info:info button1:button1 button2:button2];
            });
        });
        _session->setTextDrawCallback([weakSelf](const std::vector<zonaapple::SampTextDraw>& tds, bool selectMode) {
            auto copy = tds;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf renderTextDraws:copy selectMode:selectMode];
            });
        });
        _session->setCustomPacketCallback([weakSelf](const zonaapple::SampCustomPacket& pkt) {
            if (pkt.packetId != 220 || pkt.payload.size() < 5) return;
            std::string raw(reinterpret_cast<const char*>(pkt.payload.data() + 1), pkt.payload.size() - 1);
            if (pkt.payload.size() >= 6) {
                uint32_t prefLen = static_cast<uint32_t>(pkt.payload[1]) |
                                   (static_cast<uint32_t>(pkt.payload[2]) << 8) |
                                   (static_cast<uint32_t>(pkt.payload[3]) << 16) |
                                   (static_cast<uint32_t>(pkt.payload[4]) << 24);
                if (prefLen == pkt.payload.size() - 5) {
                    raw.assign(reinterpret_cast<const char*>(pkt.payload.data() + 5), prefLen);
                }
            }
            NSData *data = [NSData dataWithBytes:raw.data() length:raw.size()];
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![obj isKindOfClass:NSDictionary.class]) return;
            NSDictionary *d = (NSDictionary *)obj;
            NSString *cmd = [d[@"cmd"] isKindOfClass:NSString.class] ? d[@"cmd"] : @"";
            NSInteger bid = [d[@"id"] respondsToSelector:@selector(integerValue)] ? [d[@"id"] integerValue] : 9401;
            if ([cmd isEqualToString:@"create"]) {
                NSString *url = [d[@"url"] isKindOfClass:NSString.class] ? d[@"url"] : @"";
                [[RealLifeCefOverlay shared] createBrowser:bid url:url focused:YES hidden:NO inWindow:nil];
            } else if ([cmd isEqualToString:@"destroy"]) {
                [[RealLifeCefOverlay shared] destroyBrowser:bid];
            } else if ([cmd isEqualToString:@"emit"]) {
                NSString *ev = [d[@"event"] isKindOfClass:NSString.class] ? d[@"event"] : @"";
                NSString *argsJson = [d[@"args"] isKindOfClass:NSString.class] ? d[@"args"] : @"[]";
                [[RealLifeCefOverlay shared] emitToBrowser:bid eventName:ev argsJson:argsJson];
            }
            (void)weakSelf;
        });
        [[RealLifeCefOverlay shared] setEventHandler:^(NSInteger browserId, NSString *eventName, NSArray *args) {
            ZonaAppleRuntimeUI *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_session || !strongSelf->_session->running()) return;
            NSDictionary *pkt = @{ @"browserId": @(browserId), @"event": eventName ?: @"", @"args": args ?: @[] };
            NSData *jsonData = [NSJSONSerialization dataWithJSONObject:pkt options:0 error:nil];
            if (jsonData) {
                std::string str(reinterpret_cast<const char*>(jsonData.bytes), jsonData.length);
                strongSelf->_session->sendCefEvent(str);
            }
        }];
        [[OmpCefClient shared] setOnStatusMessage:^(NSString *msg) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf appendChatText:msg rgba:0x66CCFFFFu];
            });
        }];
        zonaapple::SampVoiceIOS::shared().setSendControlCallback(
            [weakSelf](uint16_t packetType, const void* data, uint16_t len) -> bool {
                ZonaAppleRuntimeUI *strongSelf = weakSelf;
                if (!strongSelf || !strongSelf->_session || !strongSelf->_session->running()) return false;
                std::vector<uint8_t> buf(1 + 4 + len);
                buf[0] = zonaapple::SampVoiceIOS::kRaknetPacketId;
                std::memcpy(buf.data() + 1, &packetType, 2);
                std::memcpy(buf.data() + 3, &len, 2);
                if (data && len > 0) std::memcpy(buf.data() + 5, data, len);
                return strongSelf->_session->sendRawPacket(buf.data(), buf.size());
            });
        zonaapple::SampVoiceIOS::shared().setStatusCallback(
            [weakSelf](const std::string& msg) {
                NSString *ns = [NSString stringWithUTF8String:msg.c_str()] ?: @"";
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf appendChatText:ns rgba:0x66EE88FFu];
                });
            });
        _session->setKillFeedCallback([weakSelf](const zonaapple::SampKillFeedEntry& e) {
            NSString *k = [NSString stringWithUTF8String:e.killerName.c_str()] ?: @"";
            NSString *v = [NSString stringWithUTF8String:e.victimName.c_str()] ?: @"";
            NSString *line = k.length ? [NSString stringWithFormat:@"%@ ▸ [%u] ▸ %@", k, e.reason, v]
                                      : [NSString stringWithFormat:@"☠ %@ [%u]", v, e.reason];
            dispatch_async(dispatch_get_main_queue(), ^{
                ZonaAppleRuntimeUI *strongSelf = weakSelf;
                if (!strongSelf || !strongSelf.killFeedLabel) return;
                if (!strongSelf.killFeedLines) strongSelf.killFeedLines = [NSMutableArray new];
                [strongSelf.killFeedLines addObject:line];
                while (strongSelf.killFeedLines.count > 5) [strongSelf.killFeedLines removeObjectAtIndex:0];
                strongSelf.killFeedLabel.text = [strongSelf.killFeedLines componentsJoinedByString:@"\n"];
                strongSelf.killFeedLabel.hidden = NO;
            });
        });

        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillShowNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardWillHide:) name:UIKeyboardWillHideNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [self.fpsLink invalidate];
    [self.bootDriverTimer invalidate];
    [self.hudTelemetryTimer invalidate];
    [self.scoreboardRefreshTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)prepareAutoConnectHost:(NSString *)host port:(NSInteger)port nickname:(NSString *)nick password:(NSString *)password {
    self.pendingAutoHost = host;
    self.pendingAutoPort = port;
    self.pendingAutoNickname = nick;
    self.pendingAutoPassword = password ?: @"";
    self.autoConnectPending = YES;
}

- (void)attachBootLoadingOverlayToWindow:(UIWindow *)window {
    if (!window) return;
    if (self.bootLoadingOverlay.superview) [self.bootLoadingOverlay removeFromSuperview];
    RLLoadingOverlayView *overlay = [[RLLoadingOverlayView alloc] initWithFrame:window.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.layer.zPosition = 20000;
    [window addSubview:overlay];
    self.bootLoadingOverlay = overlay;
}

- (UIWindow *)targetWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (windowScene.activationState != UISceneActivationStateUnattached) {
            for (UIWindow *window in windowScene.windows) if (window.isKeyWindow) return window;
            if (windowScene.windows.firstObject) return windowScene.windows.firstObject;
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return UIApplication.sharedApplication.keyWindow;
#pragma clang diagnostic pop
}

- (void)installWhenReady {
    dispatch_async(dispatch_get_main_queue(), ^{ [self tryInstall:0]; });
}

- (void)tryInstall:(NSInteger)attempt {
    if (self.panel.superview || self.topRightCapsule.superview) return;
    UIWindow *window = [self targetWindow];
    if (!window && attempt < 80) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self tryInstall:attempt + 1]; });
        return;
    }
    if (!window) return;
    self.hostWindow = window;
    [self buildUIInWindow:window];
    if (self.bootLoadingOverlay && self.bootLoadingOverlay.superview != window) {
        [self.bootLoadingOverlay removeFromSuperview];
        self.bootLoadingOverlay.frame = window.bounds;
        [window addSubview:self.bootLoadingOverlay];
    }
    if (self.bootLoadingOverlay) {
        [window bringSubviewToFront:self.bootLoadingOverlay];
    }
}

- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight {
    UILabel *label = [UILabel new];
    label.text = text;
    label.textColor = UIColor.whiteColor;
    label.font = RLBrandFont(size, weight);
    label.numberOfLines = 0;
    return label;
}

- (UIButton *)button:(NSString *)title action:(SEL)action color:(UIColor *)color {
    RLTactileButton *button = [RLTactileButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    UIColor *bg = color ?: RLHudSurfaceElevated(0.95);
    button.backgroundColor = bg;
    // Automatic high-contrast ink for light CTA surfaces
    CGFloat r = 0, g = 0, b = 0, a = 1;
    BOOL isLightBg = ([bg getRed:&r green:&g blue:&b alpha:&a] && (0.299 * r + 0.587 * g + 0.114 * b) > 0.65 && a > 0.5);
    [button setTitleColor:(isLightBg ? RLHudInkDark() : RLHudInkPrimary()) forState:UIControlStateNormal];
    button.titleLabel.font = RLBrandFont(12.5, UIFontWeightBold);
    if (isLightBg) {
        button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    } else if (a < 0.05) {
        button.layer.borderWidth = 0.0;
        button.topSheenLayer.hidden = YES;
    }
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UITextField *)styledFieldWithPlaceholder:(NSString *)placeholder {
    UITextField *field = [UITextField new];
    field.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithRed:154.0/255.0 green:163.0/255.0 blue:181.0/255.0 alpha:0.75]
    }];
    field.textColor = RLHudInkPrimary();
    field.font = RLBrandFont(13, UIFontWeightMedium);
    field.backgroundColor = [UIColor colorWithRed:8.0/255.0 green:10.0/255.0 blue:15.0/255.0 alpha:0.92];
    field.layer.cornerRadius = 9;
    field.layer.borderWidth = 1;
    field.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.returnKeyType = UIReturnKeyDone;
    field.delegate = self;
    field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 1)];
    field.leftViewMode = UITextFieldViewModeAlways;
    return field;
}

- (UIButton *)hudIconButton:(NSString *)assetFile fallbackSymbol:(NSString *)symbol action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImage *img = RLAssetImage(@"HUD", assetFile);
    if (img) {
        [btn setImage:[img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
        btn.imageView.contentMode = UIViewContentModeScaleAspectFit;
        btn.imageEdgeInsets = UIEdgeInsetsMake(7, 7, 7, 7);
    } else if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15.5 weight:UIImageSymbolWeightSemibold];
        [btn setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
    }
    btn.tintColor = RLHudInkPrimary();
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIButton *)virtualKeyButton:(NSString *)title tag:(NSInteger)tag {
    RLGlowGlassButton *btn = [[RLGlowGlassButton alloc] initWithFrame:CGRectZero];
    [btn setTitle:title forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:(title.length >= 3 ? 9.5 : 12.0) weight:UIFontWeightHeavy];
    btn.tag = tag;
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn.widthAnchor constraintEqualToConstant:38].active = YES;
    [btn.heightAnchor constraintEqualToConstant:38].active = YES;
    [btn addTarget:self action:@selector(handleVirtualKeyTap:) forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)buildUIInWindow:(UIWindow *)window {
    RLRegisterBundledFonts();
    UILayoutGuide *safe = window.safeAreaLayoutGuide;

    // --- 0a. SA-MP 3D Text Label Layer (world-projected) ---
    self.label3DLayer = [[RLPassthroughView alloc] initWithFrame:window.bounds];
    self.label3DLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.label3DLayer.userInteractionEnabled = NO;
    self.label3DLayer.layer.zPosition = 9975;
    self.label3DViews = [NSMutableDictionary new];
    self.nameTagViews = [NSMutableDictionary new];
    self.killFeedLines = [NSMutableArray new];
    [window addSubview:self.label3DLayer];

    self.killFeedLabel = [UILabel new];
    self.killFeedLabel.numberOfLines = 5;
    self.killFeedLabel.textAlignment = NSTextAlignmentRight;
    self.killFeedLabel.font = [UIFont boldSystemFontOfSize:11.0];
    self.killFeedLabel.textColor = [UIColor colorWithWhite:0.96 alpha:0.95];
    self.killFeedLabel.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.10 alpha:0.55];
    self.killFeedLabel.layer.cornerRadius = 6;
    self.killFeedLabel.clipsToBounds = YES;
    self.killFeedLabel.hidden = YES;
    self.killFeedLabel.userInteractionEnabled = NO;
    self.killFeedLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.killFeedLabel.layer.zPosition = 9993;
    [window addSubview:self.killFeedLabel];

    self.speakerListLabel = [UILabel new];
    self.speakerListLabel.numberOfLines = 4;
    self.speakerListLabel.font = [UIFont boldSystemFontOfSize:11.5];
    self.speakerListLabel.textColor = UIColor.whiteColor;
    self.speakerListLabel.backgroundColor = UIColor.clearColor;
    self.speakerListLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.speakerListLabel.hidden = YES;
    self.speakerListLabel.userInteractionEnabled = NO;
    self.speakerListLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.speakerListLabel.layer.zPosition = 9994;
    [window addSubview:self.speakerListLabel];

    // --- 0. Clickable SA-MP TextDraw Layer ---
    self.textDrawLayer = [[RLPassthroughView alloc] initWithFrame:window.bounds];
    self.textDrawLayer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.textDrawLayer.layer.zPosition = 9990;
    [window addSubview:self.textDrawLayer];

    self.textDrawCancelButton = [self button:@"ESC · Close Cursor" action:@selector(handleCancelTextDrawSelect) color:RLHudDanger(0.92)];
    self.textDrawCancelButton.titleLabel.font = RLBrandFont(11.5, UIFontWeightBold);
    self.textDrawCancelButton.layer.cornerRadius = 15.0;
    self.textDrawCancelButton.hidden = YES;
    self.textDrawCancelButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.textDrawCancelButton.layer.zPosition = 9997;
    [window addSubview:self.textDrawCancelButton];

    // --- 1. Clean Transparent Outlined SA-MP Chat (Top-Left, matches Picture 2!) ---
    self.chatContainer = [UIView new];
    self.chatContainer.backgroundColor = UIColor.clearColor;
    self.chatContainer.translatesAutoresizingMaskIntoConstraints = NO;
    self.chatContainer.hidden = NO;
    self.chatContainer.layer.zPosition = 9995;
    [window addSubview:self.chatContainer];

    self.chatTextView = [UITextView new];
    self.chatTextView.backgroundColor = UIColor.clearColor;
    self.chatTextView.editable = NO;
    self.chatTextView.selectable = NO;
    self.chatTextView.showsVerticalScrollIndicator = NO;
    self.chatTextView.textContainerInset = UIEdgeInsetsMake(2, 4, 2, 4);
    self.chatTextView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chatContainer addSubview:self.chatTextView];

    UITapGestureRecognizer *chatTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openChatInput)];
    [self.chatContainer addGestureRecognizer:chatTap];

    // --- 2. Floating (...) Refractive Obsidian Circle + Expandable Virtual Keys ---
    self.virtualKeysBackdrop = [UIView new];
    self.virtualKeysBackdrop.backgroundColor = RLHudObsidian(0.76);
    self.virtualKeysBackdrop.layer.cornerRadius = 24;
    self.virtualKeysBackdrop.layer.borderWidth = 1.0;
    self.virtualKeysBackdrop.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    self.virtualKeysBackdrop.userInteractionEnabled = NO;
    self.virtualKeysBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
    self.virtualKeysBackdrop.hidden = YES;
    self.virtualKeysBackdrop.layer.zPosition = 9997;
    [window addSubview:self.virtualKeysBackdrop];

    self.dotsToggleButton = [[RLGlowGlassButton alloc] initWithFrame:CGRectZero];
    self.dotsToggleButton.showsThreeDots = YES;
    self.dotsToggleButton.titleLabel.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightBlack];
    self.dotsToggleButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.dotsToggleButton.layer.zPosition = 9998;
    [self.dotsToggleButton addTarget:self action:@selector(toggleVirtualKeysStrip) forControlEvents:UIControlEventTouchUpInside];
    [window addSubview:self.dotsToggleButton];

    // Virtual Key Tags: 1=TAB, 2=ALT, 3=F, 4=H, 5=Y, 6=N, 7=C
    self.virtualKeysStrip = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self virtualKeyButton:@"TAB" tag:1],
        [self virtualKeyButton:@"ALT" tag:2],
        [self virtualKeyButton:@"F"   tag:3],
        [self virtualKeyButton:@"H"   tag:4],
        [self virtualKeyButton:@"Y"   tag:5],
        [self virtualKeyButton:@"N"   tag:6],
        [self virtualKeyButton:@"C"   tag:7]
    ]];
    self.virtualKeysStrip.axis = UILayoutConstraintAxisHorizontal;
    self.virtualKeysStrip.spacing = 7;
    self.virtualKeysStrip.alignment = UIStackViewAlignmentCenter;
    self.virtualKeysStrip.translatesAutoresizingMaskIntoConstraints = NO;
    self.virtualKeysStrip.hidden = YES;
    self.virtualKeysStrip.layer.zPosition = 9998;
    [window addSubview:self.virtualKeysStrip];

    self.fpsLabel = [UILabel new];
    self.fpsLabel.text = @" FPS 60 ";
    self.fpsLabel.numberOfLines = 1;
    self.fpsLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    self.fpsLabel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.42];
    self.fpsLabel.layer.cornerRadius = 4.0;
    self.fpsLabel.clipsToBounds = YES;
    self.fpsLabel.font = [UIFont monospacedDigitSystemFontOfSize:10.5 weight:UIFontWeightSemibold];
    self.fpsLabel.textAlignment = NSTextAlignmentCenter;
    self.fpsLabel.userInteractionEnabled = NO;
    self.fpsLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.fpsLabel.layer.zPosition = 9997;
    [window addSubview:self.fpsLabel];

    // --- 3. Top-Right Refractive Obsidian Glass HUD Stack ---
    auto addFrostedGlassBackdrop = ^(UIView *container, CGFloat cornerRadius, CGFloat borderAlpha) {
        container.backgroundColor = RLHudObsidian(0.76);
        container.layer.cornerRadius = cornerRadius;
        container.layer.borderWidth = 1.0;
        container.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:MIN(borderAlpha, 0.22)].CGColor;
        container.clipsToBounds = YES;
        if (@available(iOS 13.0, *)) {
            UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
            blur.alpha = 0.72;
            blur.userInteractionEnabled = NO;
            blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            blur.frame = container.bounds;
            [container insertSubview:blur atIndex:0];
        }
    };

    self.moneyPill = [UIView new];
    addFrostedGlassBackdrop(self.moneyPill, 19.0, 0.20);
    self.moneyPill.translatesAutoresizingMaskIntoConstraints = NO;
    self.moneyPill.layer.zPosition = 10000;
    self.moneyPill.hidden = YES;
    [window addSubview:self.moneyPill];

    UIView *moneyBadge = [UIView new];
    moneyBadge.backgroundColor = RLHudOnline(1.0);
    moneyBadge.layer.cornerRadius = 11.5;
    moneyBadge.translatesAutoresizingMaskIntoConstraints = NO;
    [self.moneyPill addSubview:moneyBadge];

    UILabel *moneyIcon = [UILabel new];
    moneyIcon.text = @"$";
    moneyIcon.textColor = RLHudInkDark();
    moneyIcon.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightBlack];
    moneyIcon.textAlignment = NSTextAlignmentCenter;
    moneyIcon.translatesAutoresizingMaskIntoConstraints = NO;
    [moneyBadge addSubview:moneyIcon];

    self.moneyLabel = [UILabel new];
    self.moneyLabel.text = @"0";
    self.moneyLabel.textColor = UIColor.whiteColor;
    self.moneyLabel.font = [UIFont monospacedDigitSystemFontOfSize:16.5 weight:UIFontWeightBold];
    self.moneyLabel.textAlignment = NSTextAlignmentRight;
    self.moneyLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.42];
    self.moneyLabel.shadowOffset = CGSizeMake(0, 1);
    self.moneyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.moneyPill addSubview:self.moneyLabel];

    self.topRightCapsule = [UIView new];
    addFrostedGlassBackdrop(self.topRightCapsule, 23.0, 0.56);
    self.topRightCapsule.translatesAutoresizingMaskIntoConstraints = NO;
    self.topRightCapsule.layer.zPosition = 10000;
    self.topRightCapsule.hidden = YES;
    [window addSubview:self.topRightCapsule];

    // Exact icon order from reference: Backpack, Dance, Phone (Chat), 4-Square Menu
    UIButton *tabIconBtn  = [self hudIconButton:@"hud_backpack.png" fallbackSymbol:@"backpack.fill" action:@selector(openScoreboard)];
    UIButton *carIconBtn  = [self hudIconButton:@"hud_dance.png" fallbackSymbol:@"figure.dance" action:@selector(handlePassengerOrSpawnTap)];
    UIButton *chatIconBtn = [self hudIconButton:@"hud_smartphone.png" fallbackSymbol:@"iphone" action:@selector(openChatInput)];
    UIButton *menuIconBtn = [self hudIconButton:@"hud_menu.png" fallbackSymbol:@"square.grid.2x2.fill" action:@selector(togglePanel)];

    UIStackView *capsuleStack = [[UIStackView alloc] initWithArrangedSubviews:@[tabIconBtn, carIconBtn, chatIconBtn, menuIconBtn]];
    self.capsuleCollapsibleButtons = @[tabIconBtn, carIconBtn, chatIconBtn];
    capsuleStack.axis = UILayoutConstraintAxisHorizontal;
    capsuleStack.spacing = 4;
    capsuleStack.distribution = UIStackViewDistributionFillEqually;
    capsuleStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.topRightCapsule addSubview:capsuleStack];

    // Small crisp '<' collapse chevron on the left of the 4-icon glass capsule
    self.capsuleCollapseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.capsuleCollapseButton.tintColor = UIColor.whiteColor;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *chevCfg = [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightBold];
        [self.capsuleCollapseButton setImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:chevCfg] forState:UIControlStateNormal];
    } else {
        [self.capsuleCollapseButton setTitle:@"‹" forState:UIControlStateNormal];
    }
    [self.capsuleCollapseButton addTarget:self action:@selector(toggleTopRightCapsuleCollapsed) forControlEvents:UIControlEventTouchUpInside];
    self.capsuleCollapseButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.capsuleCollapseButton.layer.zPosition = 10000;
    self.capsuleCollapseButton.hidden = YES;
    self.capsuleCollapseButton.alpha = 0.0; // Hidden to match Newthings reference (clean pill with no '<' chevron)
    self.capsuleCollapseButton.userInteractionEnabled = NO;
    [window addSubview:self.capsuleCollapseButton];

    // Secondary refractive obsidian pill right below the 4-icon capsule: [ N | Settings ]
    self.actionSettingsPill = [UIView new];
    addFrostedGlassBackdrop(self.actionSettingsPill, 18.0, 0.20);
    self.actionSettingsPill.translatesAutoresizingMaskIntoConstraints = NO;
    self.actionSettingsPill.layer.zPosition = 10000;
    self.actionSettingsPill.hidden = YES;
    [window addSubview:self.actionSettingsPill];

    UIButton *quickNBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [quickNBtn setTitle:@"N" forState:UIControlStateNormal];
    [quickNBtn setTitleColor:RLHudAmber(1.0) forState:UIControlStateNormal];
    quickNBtn.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightHeavy];
    quickNBtn.tag = 6; // Virtual key N
    [quickNBtn addTarget:self action:@selector(handleVirtualKeyTap:) forControlEvents:UIControlEventTouchUpInside];
    quickNBtn.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *quickSettingsBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    quickSettingsBtn.tintColor = RLHudInkPrimary();
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *gearCfg = [UIImageSymbolConfiguration configurationWithPointSize:14.5 weight:UIImageSymbolWeightSemibold];
        [quickSettingsBtn setImage:[UIImage systemImageNamed:@"gearshape.fill" withConfiguration:gearCfg] forState:UIControlStateNormal];
    } else {
        [quickSettingsBtn setTitle:@"CFG" forState:UIControlStateNormal];
    }
    [quickSettingsBtn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    quickSettingsBtn.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *actionSettingsStack = [[UIStackView alloc] initWithArrangedSubviews:@[quickNBtn, quickSettingsBtn]];
    actionSettingsStack.axis = UILayoutConstraintAxisHorizontal;
    actionSettingsStack.distribution = UIStackViewDistributionFillEqually;
    actionSettingsStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.actionSettingsPill addSubview:actionSettingsStack];

    // Hairline divider between N and Settings inside the pill
    UIView *actionPillDivider = [UIView new];
    actionPillDivider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    actionPillDivider.userInteractionEnabled = NO;
    actionPillDivider.translatesAutoresizingMaskIntoConstraints = NO;
    [self.actionSettingsPill addSubview:actionPillDivider];
    [NSLayoutConstraint activateConstraints:@[
        [actionPillDivider.centerXAnchor constraintEqualToAnchor:self.actionSettingsPill.centerXAnchor],
        [actionPillDivider.centerYAnchor constraintEqualToAnchor:self.actionSettingsPill.centerYAnchor],
        [actionPillDivider.widthAnchor constraintEqualToConstant:1.0],
        [actionPillDivider.heightAnchor constraintEqualToConstant:16.0],
    ]];

    // --- 3b. Standalone Circular Voice Mic Button (original GTA:SA black-stroked circle, resizable & draggable) ---
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    CGFloat savedMicSize = [defaults objectForKey:@"rl_mic_size"] ? [defaults floatForKey:@"rl_mic_size"] : 50.0;
    if (savedMicSize < 36.0 || savedMicSize > 100.0) savedMicSize = 50.0;
    self.micButtonSize = savedMicSize;
    CGFloat savedMicTrailing = [defaults objectForKey:@"rl_mic_trailing"] ? [defaults floatForKey:@"rl_mic_trailing"] : -130.0;
    CGFloat savedMicCenterY = [defaults objectForKey:@"rl_mic_center_y"] ? [defaults floatForKey:@"rl_mic_center_y"] : -8.0;

    self.micButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.micButton.backgroundColor = RLHudObsidian(0.74);
    self.micButton.layer.cornerRadius = savedMicSize * 0.5;
    self.micButton.layer.borderWidth = 1.25;
    self.micButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.24].CGColor;
    self.micButton.clipsToBounds = YES;
    self.micButton.imageView.contentMode = UIViewContentModeScaleAspectFit;
    CGFloat inset = round(savedMicSize * 0.18);
    self.micButton.imageEdgeInsets = UIEdgeInsetsMake(inset, inset, inset, inset);
    self.lastMicVisualState = -1;
    [self updateVoiceMicButtonVisual];
    [self.micButton addTarget:self action:@selector(toggleVoiceMic) forControlEvents:UIControlEventTouchUpInside];
    self.micPanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleMicButtonPan:)];
    self.micPanGesture.enabled = NO;
    [self.micButton addGestureRecognizer:self.micPanGesture];
    self.micPinchGesture = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handleMicButtonPinch:)];
    self.micPinchGesture.enabled = NO;
    [self.micButton addGestureRecognizer:self.micPinchGesture];
    self.micButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.micButton.layer.zPosition = 10000;
    self.micButton.hidden = YES;
    [window addSubview:self.micButton];

    // --- 3c. Floating HUD Button Edit Bar (Live Resize & Drag for Voice Mic + Weapon Switcher) ---
    self.micEditBar = [UIView new];
    self.micEditBar.backgroundColor = RLHudObsidian(0.92);
    self.micEditBar.layer.cornerRadius = 12;
    self.micEditBar.layer.borderWidth = 1.0;
    self.micEditBar.layer.borderColor = RLHudAmber(0.60).CGColor;
    self.micEditBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.micEditBar.hidden = YES;
    self.micEditBar.layer.zPosition = 10005;
    [window addSubview:self.micEditBar];

    self.micEditTargetBtn = [self button:@"MIC" action:@selector(toggleEditSelectedTarget) color:RLHudSurfaceElevated(1.0)];
    self.micEditTargetBtn.titleLabel.font = [UIFont boldSystemFontOfSize:11];
    [self.micEditTargetBtn setTitleColor:RLHudAmber(1.0) forState:UIControlStateNormal];
    UIButton *micMinusBtn = [self button:@"−" action:@selector(decreaseMicSize) color:RLHudSurfaceElevated(1.0)];
    micMinusBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    self.micSizeSlider = [UISlider new];
    self.micSizeSlider.minimumValue = 36.0f;
    self.micSizeSlider.maximumValue = 100.0f;
    self.micSizeSlider.value = (float)savedMicSize;
    self.micSizeSlider.minimumTrackTintColor = RLHudAmber(1.0);
    [self.micSizeSlider addTarget:self action:@selector(handleMicSizeSliderChanged:) forControlEvents:UIControlEventValueChanged];
    UIButton *micPlusBtn = [self button:@"+" action:@selector(increaseMicSize) color:RLHudSurfaceElevated(1.0)];
    micPlusBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    self.micSizeValueLabel = [self label:[NSString stringWithFormat:@"%.0f", savedMicSize] size:11 weight:UIFontWeightBold];
    self.micSizeValueLabel.textAlignment = NSTextAlignmentCenter;
    UIButton *micResetBtn = [self button:@"Reset" action:@selector(resetMicButtonLayout) color:RLHudSurfaceElevated(1.0)];
    micResetBtn.titleLabel.font = [UIFont boldSystemFontOfSize:11];
    UIButton *micDoneBtn = [self button:@"Done" action:@selector(finishVoiceEditMode) color:RLHudCtaLight()];
    micDoneBtn.titleLabel.font = [UIFont boldSystemFontOfSize:11.5];

    UIStackView *micEditStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.micEditTargetBtn, micMinusBtn, self.micSizeSlider, micPlusBtn, self.micSizeValueLabel, micResetBtn, micDoneBtn
    ]];
    micEditStack.axis = UILayoutConstraintAxisHorizontal;
    micEditStack.alignment = UIStackViewAlignmentCenter;
    micEditStack.spacing = 6;
    micEditStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.micEditBar addSubview:micEditStack];

    // Floating circular Quick Weapon Switcher button (native GTA:SA touch style, draggable & resizable in Edit Mode)
    CGFloat savedWeaponSize = [defaults objectForKey:@"rl_weapon_size"] ? [defaults floatForKey:@"rl_weapon_size"] : 50.0;
    if (savedWeaponSize < 36.0 || savedWeaponSize > 100.0) savedWeaponSize = 50.0;
    self.weaponButtonSize = savedWeaponSize;
    CGFloat savedWeaponTrailing = [defaults objectForKey:@"rl_weapon_trailing"] ? [defaults floatForKey:@"rl_weapon_trailing"] : -64.0;
    CGFloat savedWeaponCenterY = [defaults objectForKey:@"rl_weapon_center_y"] ? [defaults floatForKey:@"rl_weapon_center_y"] : -42.0;

    self.weaponSwitchButton = [[RLGtaWeaponSwitchButton alloc] initWithFrame:CGRectZero];
    [self.weaponSwitchButton addTarget:self action:@selector(handleWeaponSwitchTap) forControlEvents:UIControlEventTouchUpInside];
    self.weaponPanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleWeaponButtonPan:)];
    self.weaponPanGesture.enabled = NO;
    [self.weaponSwitchButton addGestureRecognizer:self.weaponPanGesture];
    self.weaponPinchGesture = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handleWeaponButtonPinch:)];
    self.weaponPinchGesture.enabled = NO;
    [self.weaponSwitchButton addGestureRecognizer:self.weaponPinchGesture];
    self.weaponSwitchButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.weaponSwitchButton.layer.zPosition = 10000;
    self.weaponSwitchButton.hidden = YES;
    [window addSubview:self.weaponSwitchButton];

    // Native bottom-right speedometer removed (server provides CEF speedometer).

    // --- 5. Chat / Command Input Bar ---
    self.chatInputBar = [UIView new];
    self.chatInputBar.backgroundColor = RLHudObsidian(0.94);
    self.chatInputBar.layer.cornerRadius = 12;
    self.chatInputBar.layer.borderWidth = 1;
    self.chatInputBar.layer.borderColor = RLHudAmber(0.55).CGColor;
    self.chatInputBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.chatInputBar.hidden = YES;
    self.chatInputBar.layer.zPosition = 10002;
    [window addSubview:self.chatInputBar];

    self.chatInputField = [self styledFieldWithPlaceholder:@"Type message or /command..."];
    self.chatInputField.returnKeyType = UIReturnKeySend;
    self.chatInputField.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *sendBtn = [self button:@"SEND" action:@selector(sendChatInput) color:RLHudCtaLight()];
    UIButton *closeChatBtn = [self button:@"×" action:@selector(closeChatInput) color:RLHudSurfaceElevated(1.0)];
    sendBtn.translatesAutoresizingMaskIntoConstraints = NO;
    closeChatBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chatInputBar addSubview:self.chatInputField];
    [self.chatInputBar addSubview:sendBtn];
    [self.chatInputBar addSubview:closeChatBtn];

    // --- 6. Compact Quick Settings / Connection Panel (Hidden by Default!) ---
    self.panel = [UIView new];
    self.panel.backgroundColor = RLHudObsidian(0.95);
    self.panel.layer.cornerRadius = 14;
    self.panel.layer.borderWidth = 1;
    self.panel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    self.panel.translatesAutoresizingMaskIntoConstraints = NO;
    self.panel.hidden = YES;
    self.panel.layer.zPosition = 10001;
    [window addSubview:self.panel];

    UILabel *panelTitle = [self label:@"REAL LIFE ROLEPLAY · MENU" size:14 weight:UIFontWeightBold];
    panelTitle.font = RLDisplayFont(14);
    panelTitle.textColor = RLHudAmber(1.0);
    self.serverField = [self styledFieldWithPlaceholder:@"Server IP:Port"];
    self.serverField.text = [NSString stringWithFormat:@"%@:%ld", RLLauncherResolvedServerHost(), (long)RLLauncherResolvedServerPort()];
    self.nicknameField = [self styledFieldWithPlaceholder:@"Nickname"];
    self.nicknameField.text = RLLauncherSavedNickname();
    self.syncButton = [self button:@"Verify Data" action:@selector(syncData) color:RLHudSurfaceElevated(1.0)];
    self.connectButton = [self button:@"Connect" action:@selector(connectOrDisconnect) color:RLHudCtaLight()];
    self.editVoiceButton = [self button:@"Edit HUD" action:@selector(enterVoiceEditModeFromPanel) color:RLHudSurfaceElevated(1.0)];
    self.editVoiceButton.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    self.editChatButton = [self button:@"Edit Chat" action:@selector(enterChatEditModeFromPanel) color:RLHudSurfaceElevated(1.0)];
    self.editChatButton.titleLabel.font = [UIFont boldSystemFontOfSize:12.0];
    self.progressView = [UIProgressView new];
    self.progressView.progressTintColor = RLHudAmber(1.0);
    self.progressView.progress = 0;
    self.statusLabel = [self label:@"Ready" size:11 weight:UIFontWeightRegular];
    self.statusLabel.textColor = [UIColor colorWithRed:228.0/255.0 green:231.0/255.0 blue:238.0/255.0 alpha:0.82];
    UIButton *panelClose = [self button:@"×" action:@selector(hidePanel) color:UIColor.clearColor];
    panelClose.titleLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightMedium];

    for (UIView *v in @[panelTitle, self.serverField, self.nicknameField, self.syncButton, self.connectButton, self.editVoiceButton, self.editChatButton, self.progressView, self.statusLabel, panelClose]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.panel addSubview:v];
    }

    // --- 7. SA-MP TAB Scoreboard Modal ---
    self.scoreboardBackdrop = [UIView new];
    self.scoreboardBackdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.65];
    self.scoreboardBackdrop.hidden = YES;
    self.scoreboardBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
    self.scoreboardBackdrop.layer.zPosition = 10004;
    [window addSubview:self.scoreboardBackdrop];

    UIView *sbCard = [UIView new];
    sbCard.backgroundColor = RLHudObsidian(0.96);
    sbCard.layer.cornerRadius = 14;
    sbCard.layer.borderWidth = 1;
    sbCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    sbCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scoreboardBackdrop addSubview:sbCard];

    UIImageView *sbLogo = [[UIImageView alloc] initWithImage:RLAssetImage(@"Launcher", @"scoreboard_nt_logo.png")];
    sbLogo.contentMode = UIViewContentModeScaleAspectFit;
    sbLogo.translatesAutoresizingMaskIntoConstraints = NO;
    [sbCard addSubview:sbLogo];

    self.scoreboardTitleLabel = [self label:@"REAL LIFE ROLEPLAY" size:15 weight:UIFontWeightBold];
    self.scoreboardTitleLabel.font = RLDisplayFont(15);
    self.scoreboardTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [sbCard addSubview:self.scoreboardTitleLabel];

    self.scoreboardCountLabel = [self label:@"0 Players Online" size:11.5 weight:UIFontWeightMedium];
    self.scoreboardCountLabel.textColor = [UIColor colorWithRed:0.20 green:0.90 blue:0.55 alpha:1.0];
    self.scoreboardCountLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [sbCard addSubview:self.scoreboardCountLabel];

    UIButton *sbClose = [self button:@"×" action:@selector(closeScoreboard) color:[UIColor colorWithWhite:0.20 alpha:1.0]];
    sbClose.translatesAutoresizingMaskIntoConstraints = NO;
    [sbCard addSubview:sbClose];

    UILabel *sbHeader = [self label:@"  ID      PLAYER NAME                                    SCORE       PING" size:10.5 weight:UIFontWeightBold];
    sbHeader.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightBold];
    sbHeader.textColor = [UIColor colorWithRed:0.60 green:0.80 blue:1.0 alpha:1.0];
    sbHeader.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
    sbHeader.translatesAutoresizingMaskIntoConstraints = NO;
    [sbCard addSubview:sbHeader];

    self.scoreboardTableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.scoreboardTableView.backgroundColor = UIColor.clearColor;
    self.scoreboardTableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.scoreboardTableView.rowHeight = 30;
    self.scoreboardTableView.dataSource = self;
    self.scoreboardTableView.delegate = self;
    self.scoreboardTableView.translatesAutoresizingMaskIntoConstraints = NO;
    [sbCard addSubview:self.scoreboardTableView];

    // --- 8. GameText Center Banner ---
    self.gameTextLabel = [UILabel new];
    self.gameTextLabel.textColor = [UIColor colorWithRed:1.0 green:0.84 blue:0.35 alpha:1.0];
    self.gameTextLabel.font = RLDisplayFont(23);
    self.gameTextLabel.textAlignment = NSTextAlignmentCenter;
    self.gameTextLabel.numberOfLines = 4;
    self.gameTextLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.92];
    self.gameTextLabel.shadowOffset = CGSizeMake(1.5, 1.5);
    self.gameTextLabel.userInteractionEnabled = NO;
    self.gameTextLabel.hidden = YES;
    self.gameTextLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.gameTextLabel.layer.zPosition = 9998;
    [window addSubview:self.gameTextLabel];

    // --- 9. SA-MP Dialog Modal ---
    self.dialogBackdrop = [UIView new];
    self.dialogBackdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
    self.dialogBackdrop.translatesAutoresizingMaskIntoConstraints = NO;
    self.dialogBackdrop.hidden = YES;
    self.dialogBackdrop.layer.zPosition = 10003;
    [window addSubview:self.dialogBackdrop];

    self.dialogCard = [UIView new];
    self.dialogCard.backgroundColor = RLHudObsidian(0.96);
    self.dialogCard.layer.cornerRadius = 14;
    self.dialogCard.layer.borderWidth = 1;
    self.dialogCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    self.dialogCard.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dialogBackdrop addSubview:self.dialogCard];

    self.dialogTitleLabel = [self label:@"" size:15.5 weight:UIFontWeightBold];
    self.dialogHeaderLabel = [self label:@"" size:11.5 weight:UIFontWeightSemibold];
    self.dialogHeaderLabel.textColor = RLHudAmber(1.0);
    self.dialogHeaderLabel.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.05];
    self.dialogHeaderLabel.hidden = YES;

    self.dialogMessageView = [UITextView new];
    self.dialogMessageView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.dialogMessageView.layer.cornerRadius = 10;
    self.dialogMessageView.editable = NO;
    self.dialogMessageView.selectable = NO;
    self.dialogMessageView.textContainerInset = UIEdgeInsetsMake(8, 10, 8, 10);

    self.dialogTableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.dialogTableView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    self.dialogTableView.layer.cornerRadius = 10;
    self.dialogTableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    self.dialogTableView.dataSource = self;
    self.dialogTableView.delegate = self;
    self.dialogTableView.hidden = YES;

    self.dialogInputField = [self styledFieldWithPlaceholder:@"Enter text..."];
    self.dialogInputField.hidden = YES;

    self.dialogButton1 = [self button:@"OK" action:@selector(dialogConfirm) color:RLHudCtaLight()];
    self.dialogButton2 = [self button:@"Cancel" action:@selector(dialogCancel) color:RLHudSurfaceElevated(1.0)];

    UIStackView *dialogButtons = [[UIStackView alloc] initWithArrangedSubviews:@[self.dialogButton1, self.dialogButton2]];
    dialogButtons.axis = UILayoutConstraintAxisHorizontal;
    dialogButtons.spacing = 10;
    dialogButtons.distribution = UIStackViewDistributionFillEqually;

    UIStackView *dialogStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.dialogTitleLabel, self.dialogHeaderLabel, self.dialogMessageView,
        self.dialogTableView, self.dialogInputField, dialogButtons
    ]];
    dialogStack.axis = UILayoutConstraintAxisVertical;
    dialogStack.spacing = 10;
    dialogStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.dialogCard addSubview:dialogStack];

    self.chatInputBottomConstraint = [self.chatInputBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12];
    self.dialogCardCenterYConstraint = [self.dialogCard.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:0];

    self.micTrailingConstraint = [self.micButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:savedMicTrailing];
    self.micCenterYConstraint = [self.micButton.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:savedMicCenterY];
    self.micWidthConstraint = [self.micButton.widthAnchor constraintEqualToConstant:savedMicSize];
    self.micHeightConstraint = [self.micButton.heightAnchor constraintEqualToConstant:savedMicSize];
    self.weaponTrailingConstraint = [self.weaponSwitchButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:savedWeaponTrailing];
    self.weaponCenterYConstraint = [self.weaponSwitchButton.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:savedWeaponCenterY];
    self.weaponWidthConstraint = [self.weaponSwitchButton.widthAnchor constraintEqualToConstant:savedWeaponSize];
    self.weaponHeightConstraint = [self.weaponSwitchButton.heightAnchor constraintEqualToConstant:savedWeaponSize];
    self.topRightCapsuleWidthConstraint = [self.topRightCapsule.widthAnchor constraintEqualToConstant:188];

    [NSLayoutConstraint activateConstraints:@[
        // Top-Right Money Pill (frosted glass pill + green circle '$' badge)
        [self.moneyPill.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.moneyPill.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.moneyPill.widthAnchor constraintGreaterThanOrEqualToConstant:118],
        [self.moneyPill.heightAnchor constraintEqualToConstant:38],
        [moneyBadge.leadingAnchor constraintEqualToAnchor:self.moneyPill.leadingAnchor constant:9],
        [moneyBadge.centerYAnchor constraintEqualToAnchor:self.moneyPill.centerYAnchor],
        [moneyBadge.widthAnchor constraintEqualToConstant:23],
        [moneyBadge.heightAnchor constraintEqualToConstant:23],
        [moneyIcon.centerXAnchor constraintEqualToAnchor:moneyBadge.centerXAnchor],
        [moneyIcon.centerYAnchor constraintEqualToAnchor:moneyBadge.centerYAnchor],
        [self.moneyLabel.leadingAnchor constraintEqualToAnchor:moneyBadge.trailingAnchor constant:9],
        [self.moneyLabel.trailingAnchor constraintEqualToAnchor:self.moneyPill.trailingAnchor constant:-14],
        [self.moneyLabel.centerYAnchor constraintEqualToAnchor:self.moneyPill.centerYAnchor],

        // Transparent chat cleanly at top-left right beside the circular radar
        [self.chatContainer.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:116],
        [self.chatContainer.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.chatContainer.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.46],
        [self.chatContainer.heightAnchor constraintEqualToConstant:116],
        [self.chatTextView.leadingAnchor constraintEqualToAnchor:self.chatContainer.leadingAnchor],
        [self.chatTextView.trailingAnchor constraintEqualToAnchor:self.chatContainer.trailingAnchor],
        [self.chatTextView.topAnchor constraintEqualToAnchor:self.chatContainer.topAnchor],
        [self.chatTextView.bottomAnchor constraintEqualToAnchor:self.chatContainer.bottomAnchor],

        // Floating (...) double-ring glass circle centered below the circular radar + expandable Virtual Keys + FPS pill
        [self.dotsToggleButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:34],
        [self.dotsToggleButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:124],
        [self.dotsToggleButton.widthAnchor constraintEqualToConstant:42],
        [self.dotsToggleButton.heightAnchor constraintEqualToConstant:42],

        [self.virtualKeysStrip.leadingAnchor constraintEqualToAnchor:self.dotsToggleButton.trailingAnchor constant:10],
        [self.virtualKeysStrip.centerYAnchor constraintEqualToAnchor:self.dotsToggleButton.centerYAnchor],

        [self.virtualKeysBackdrop.leadingAnchor constraintEqualToAnchor:self.dotsToggleButton.leadingAnchor constant:-6],
        [self.virtualKeysBackdrop.trailingAnchor constraintEqualToAnchor:self.virtualKeysStrip.trailingAnchor constant:6],
        [self.virtualKeysBackdrop.centerYAnchor constraintEqualToAnchor:self.dotsToggleButton.centerYAnchor],
        [self.virtualKeysBackdrop.heightAnchor constraintEqualToConstant:48],

        [self.fpsLabel.centerXAnchor constraintEqualToAnchor:self.dotsToggleButton.centerXAnchor],
        [self.fpsLabel.topAnchor constraintEqualToAnchor:self.dotsToggleButton.bottomAnchor constant:10],
        [self.fpsLabel.heightAnchor constraintEqualToConstant:19],
        [self.fpsLabel.widthAnchor constraintGreaterThanOrEqualToConstant:52],

        // Upper-right 4-icon frosted glass capsule directly below Money Pill (+ '<' collapse chevron)
        [self.topRightCapsule.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.topRightCapsule.topAnchor constraintEqualToAnchor:self.moneyPill.bottomAnchor constant:8],
        self.topRightCapsuleWidthConstraint,
        [self.topRightCapsule.heightAnchor constraintEqualToConstant:46],

        [self.capsuleCollapseButton.trailingAnchor constraintEqualToAnchor:self.topRightCapsule.leadingAnchor constant:2],
        [self.capsuleCollapseButton.centerYAnchor constraintEqualToAnchor:self.topRightCapsule.centerYAnchor],
        [self.capsuleCollapseButton.widthAnchor constraintEqualToConstant:20],
        [self.capsuleCollapseButton.heightAnchor constraintEqualToConstant:28],

        // Secondary frosted glass pill right below 4-icon capsule: [ N | ⚙ ]
        [self.actionSettingsPill.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.actionSettingsPill.topAnchor constraintEqualToAnchor:self.topRightCapsule.bottomAnchor constant:8],
        [self.actionSettingsPill.widthAnchor constraintEqualToConstant:80],
        [self.actionSettingsPill.heightAnchor constraintEqualToConstant:34],
        [actionSettingsStack.leadingAnchor constraintEqualToAnchor:self.actionSettingsPill.leadingAnchor constant:4],
        [actionSettingsStack.trailingAnchor constraintEqualToAnchor:self.actionSettingsPill.trailingAnchor constant:-4],
        [actionSettingsStack.topAnchor constraintEqualToAnchor:self.actionSettingsPill.topAnchor],
        [actionSettingsStack.bottomAnchor constraintEqualToAnchor:self.actionSettingsPill.bottomAnchor],

        // Floating circular Voice Mic button (dynamic constraints for live drag & resize)
        self.micTrailingConstraint,
        self.micCenterYConstraint,
        self.micWidthConstraint,
        self.micHeightConstraint,

        // Floating Voice Edit Bar (top-center)
        [self.micEditBar.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.micEditBar.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [self.micEditBar.heightAnchor constraintEqualToConstant:44],
        [micEditStack.leadingAnchor constraintEqualToAnchor:self.micEditBar.leadingAnchor constant:10],
        [micEditStack.trailingAnchor constraintEqualToAnchor:self.micEditBar.trailingAnchor constant:-10],
        [micEditStack.topAnchor constraintEqualToAnchor:self.micEditBar.topAnchor constant:6],
        [micEditStack.bottomAnchor constraintEqualToAnchor:self.micEditBar.bottomAnchor constant:-6],
        [self.micEditTargetBtn.widthAnchor constraintEqualToConstant:44],
        [self.micEditTargetBtn.heightAnchor constraintEqualToConstant:30],
        [micMinusBtn.widthAnchor constraintEqualToConstant:30],
        [micMinusBtn.heightAnchor constraintEqualToConstant:30],
        [self.micSizeSlider.widthAnchor constraintEqualToConstant:124],
        [micPlusBtn.widthAnchor constraintEqualToConstant:30],
        [micPlusBtn.heightAnchor constraintEqualToConstant:30],
        [self.micSizeValueLabel.widthAnchor constraintEqualToConstant:28],
        [micResetBtn.widthAnchor constraintEqualToConstant:48],
        [micResetBtn.heightAnchor constraintEqualToConstant:30],
        [micDoneBtn.widthAnchor constraintEqualToConstant:48],
        [micDoneBtn.heightAnchor constraintEqualToConstant:30],

        // Floating circular Quick Weapon Switcher button (dynamic constraints for live drag & resize)
        self.weaponTrailingConstraint,
        self.weaponCenterYConstraint,
        self.weaponWidthConstraint,
        self.weaponHeightConstraint,
        [self.killFeedLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [self.killFeedLabel.topAnchor constraintEqualToAnchor:self.actionSettingsPill.bottomAnchor constant:8],
        [self.killFeedLabel.widthAnchor constraintLessThanOrEqualToConstant:240],
        [self.speakerListLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [self.speakerListLabel.topAnchor constraintEqualToAnchor:self.fpsLabel.bottomAnchor constant:8],
        [self.speakerListLabel.widthAnchor constraintLessThanOrEqualToConstant:280],
        [capsuleStack.leadingAnchor constraintEqualToAnchor:self.topRightCapsule.leadingAnchor constant:6],
        [capsuleStack.trailingAnchor constraintEqualToAnchor:self.topRightCapsule.trailingAnchor constant:-6],
        [capsuleStack.topAnchor constraintEqualToAnchor:self.topRightCapsule.topAnchor],
        [capsuleStack.bottomAnchor constraintEqualToAnchor:self.topRightCapsule.bottomAnchor],

        // TextDraw ESC cancel button
        [self.textDrawCancelButton.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.textDrawCancelButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
        [self.textDrawCancelButton.widthAnchor constraintEqualToConstant:150],
        [self.textDrawCancelButton.heightAnchor constraintEqualToConstant:30],

        // GameText banner
        [self.gameTextLabel.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.gameTextLabel.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:-28],
        [self.gameTextLabel.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor multiplier:0.78],

        // Chat input bar
        [self.chatInputBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.chatInputBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        self.chatInputBottomConstraint,
        [self.chatInputBar.heightAnchor constraintEqualToConstant:46],
        [self.chatInputField.leadingAnchor constraintEqualToAnchor:self.chatInputBar.leadingAnchor constant:8],
        [self.chatInputField.topAnchor constraintEqualToAnchor:self.chatInputBar.topAnchor constant:6],
        [self.chatInputField.bottomAnchor constraintEqualToAnchor:self.chatInputBar.bottomAnchor constant:-6],
        [sendBtn.leadingAnchor constraintEqualToAnchor:self.chatInputField.trailingAnchor constant:8],
        [sendBtn.topAnchor constraintEqualToAnchor:self.chatInputBar.topAnchor constant:6],
        [sendBtn.bottomAnchor constraintEqualToAnchor:self.chatInputBar.bottomAnchor constant:-6],
        [sendBtn.widthAnchor constraintEqualToConstant:66],
        [closeChatBtn.leadingAnchor constraintEqualToAnchor:sendBtn.trailingAnchor constant:6],
        [closeChatBtn.trailingAnchor constraintEqualToAnchor:self.chatInputBar.trailingAnchor constant:-8],
        [closeChatBtn.topAnchor constraintEqualToAnchor:self.chatInputBar.topAnchor constant:6],
        [closeChatBtn.bottomAnchor constraintEqualToAnchor:self.chatInputBar.bottomAnchor constant:-6],
        [closeChatBtn.widthAnchor constraintEqualToConstant:36],

        // Quick menu panel
        [self.panel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [self.panel.topAnchor constraintEqualToAnchor:self.topRightCapsule.bottomAnchor constant:8],
        [self.panel.widthAnchor constraintLessThanOrEqualToConstant:320],
        [self.panel.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.84],
        [panelTitle.leadingAnchor constraintEqualToAnchor:self.panel.leadingAnchor constant:14],
        [panelTitle.topAnchor constraintEqualToAnchor:self.panel.topAnchor constant:12],
        [panelClose.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-10],
        [panelClose.centerYAnchor constraintEqualToAnchor:panelTitle.centerYAnchor],
        [panelClose.widthAnchor constraintEqualToConstant:32],
        [self.serverField.leadingAnchor constraintEqualToAnchor:panelTitle.leadingAnchor],
        [self.serverField.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-14],
        [self.serverField.topAnchor constraintEqualToAnchor:panelTitle.bottomAnchor constant:10],
        [self.serverField.heightAnchor constraintEqualToConstant:34],
        [self.nicknameField.leadingAnchor constraintEqualToAnchor:panelTitle.leadingAnchor],
        [self.nicknameField.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-14],
        [self.nicknameField.topAnchor constraintEqualToAnchor:self.serverField.bottomAnchor constant:8],
        [self.nicknameField.heightAnchor constraintEqualToConstant:36],
        [self.syncButton.leadingAnchor constraintEqualToAnchor:panelTitle.leadingAnchor],
        [self.syncButton.topAnchor constraintEqualToAnchor:self.nicknameField.bottomAnchor constant:10],
        [self.syncButton.heightAnchor constraintEqualToConstant:36],
        [self.connectButton.leadingAnchor constraintEqualToAnchor:self.syncButton.trailingAnchor constant:8],
        [self.connectButton.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-14],
        [self.connectButton.topAnchor constraintEqualToAnchor:self.syncButton.topAnchor],
        [self.connectButton.heightAnchor constraintEqualToAnchor:self.syncButton.heightAnchor],
        [self.syncButton.widthAnchor constraintEqualToAnchor:self.connectButton.widthAnchor],
        [self.editVoiceButton.leadingAnchor constraintEqualToAnchor:panelTitle.leadingAnchor],
        [self.editVoiceButton.topAnchor constraintEqualToAnchor:self.syncButton.bottomAnchor constant:8],
        [self.editVoiceButton.heightAnchor constraintEqualToConstant:34],
        [self.editChatButton.leadingAnchor constraintEqualToAnchor:self.editVoiceButton.trailingAnchor constant:8],
        [self.editChatButton.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-14],
        [self.editChatButton.topAnchor constraintEqualToAnchor:self.editVoiceButton.topAnchor],
        [self.editChatButton.heightAnchor constraintEqualToAnchor:self.editVoiceButton.heightAnchor],
        [self.editVoiceButton.widthAnchor constraintEqualToAnchor:self.editChatButton.widthAnchor],
        [self.progressView.leadingAnchor constraintEqualToAnchor:panelTitle.leadingAnchor],
        [self.progressView.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-14],
        [self.progressView.topAnchor constraintEqualToAnchor:self.editVoiceButton.bottomAnchor constant:10],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:panelTitle.leadingAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:self.panel.trailingAnchor constant:-14],
        [self.statusLabel.topAnchor constraintEqualToAnchor:self.progressView.bottomAnchor constant:8],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:self.panel.bottomAnchor constant:-12],

        // Scoreboard modal
        [self.scoreboardBackdrop.leadingAnchor constraintEqualToAnchor:window.leadingAnchor],
        [self.scoreboardBackdrop.trailingAnchor constraintEqualToAnchor:window.trailingAnchor],
        [self.scoreboardBackdrop.topAnchor constraintEqualToAnchor:window.topAnchor],
        [self.scoreboardBackdrop.bottomAnchor constraintEqualToAnchor:window.bottomAnchor],
        [sbCard.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [sbCard.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [sbCard.widthAnchor constraintLessThanOrEqualToConstant:500],
        [sbCard.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.82],
        [sbCard.heightAnchor constraintEqualToAnchor:safe.heightAnchor multiplier:0.80],
        [sbLogo.leadingAnchor constraintEqualToAnchor:sbCard.leadingAnchor constant:14],
        [sbLogo.topAnchor constraintEqualToAnchor:sbCard.topAnchor constant:12],
        [sbLogo.widthAnchor constraintEqualToConstant:44],
        [sbLogo.heightAnchor constraintEqualToConstant:32],
        [self.scoreboardTitleLabel.leadingAnchor constraintEqualToAnchor:sbLogo.trailingAnchor constant:10],
        [self.scoreboardTitleLabel.topAnchor constraintEqualToAnchor:sbCard.topAnchor constant:10],
        [self.scoreboardCountLabel.leadingAnchor constraintEqualToAnchor:self.scoreboardTitleLabel.leadingAnchor],
        [self.scoreboardCountLabel.topAnchor constraintEqualToAnchor:self.scoreboardTitleLabel.bottomAnchor constant:1],
        [sbClose.trailingAnchor constraintEqualToAnchor:sbCard.trailingAnchor constant:-12],
        [sbClose.topAnchor constraintEqualToAnchor:sbCard.topAnchor constant:12],
        [sbClose.widthAnchor constraintEqualToConstant:32],
        [sbClose.heightAnchor constraintEqualToConstant:32],
        [sbHeader.leadingAnchor constraintEqualToAnchor:sbCard.leadingAnchor constant:12],
        [sbHeader.trailingAnchor constraintEqualToAnchor:sbCard.trailingAnchor constant:-12],
        [sbHeader.topAnchor constraintEqualToAnchor:sbLogo.bottomAnchor constant:10],
        [sbHeader.heightAnchor constraintEqualToConstant:24],
        [self.scoreboardTableView.leadingAnchor constraintEqualToAnchor:sbCard.leadingAnchor constant:12],
        [self.scoreboardTableView.trailingAnchor constraintEqualToAnchor:sbCard.trailingAnchor constant:-12],
        [self.scoreboardTableView.topAnchor constraintEqualToAnchor:sbHeader.bottomAnchor constant:4],
        [self.scoreboardTableView.bottomAnchor constraintEqualToAnchor:sbCard.bottomAnchor constant:-12],

        // Dialog modal
        [self.dialogBackdrop.leadingAnchor constraintEqualToAnchor:window.leadingAnchor],
        [self.dialogBackdrop.trailingAnchor constraintEqualToAnchor:window.trailingAnchor],
        [self.dialogBackdrop.topAnchor constraintEqualToAnchor:window.topAnchor],
        [self.dialogBackdrop.bottomAnchor constraintEqualToAnchor:window.bottomAnchor],
        [self.dialogCard.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        self.dialogCardCenterYConstraint,
        [self.dialogCard.widthAnchor constraintLessThanOrEqualToConstant:440],
        [self.dialogCard.widthAnchor constraintEqualToAnchor:safe.widthAnchor multiplier:0.80],
        [dialogStack.leadingAnchor constraintEqualToAnchor:self.dialogCard.leadingAnchor constant:16],
        [dialogStack.trailingAnchor constraintEqualToAnchor:self.dialogCard.trailingAnchor constant:-16],
        [dialogStack.topAnchor constraintEqualToAnchor:self.dialogCard.topAnchor constant:14],
        [dialogStack.bottomAnchor constraintEqualToAnchor:self.dialogCard.bottomAnchor constant:-14],
        [self.dialogMessageView.heightAnchor constraintEqualToConstant:110],
        [self.dialogTableView.heightAnchor constraintEqualToConstant:155],
        [self.dialogInputField.heightAnchor constraintEqualToConstant:38],
        [dialogButtons.heightAnchor constraintEqualToConstant:38]
    ]];

    if (!self.fpsLink) {
        self.fpsLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onFpsDisplayLink:)];
        if (UIScreen.mainScreen.maximumFramesPerSecond >= 120) {
            if (@available(iOS 15.0, *)) {
                self.fpsLink.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
            } else {
                self.fpsLink.preferredFramesPerSecond = 120;
            }
        }
        [self.fpsLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }

    const auto info = zonaapple::GTAIOSBridge::shared().inspect();
    self.statusLabel.text = [NSString stringWithFormat:@"%s", info.diagnostic.c_str()];
    if (!info.isGTAHost) self.connectButton.enabled = NO;

    [self startBoot3DWorldDriver];
    [self startHudTelemetryTimer];
}

#pragma mark - 3D Boot Driver & Live Vehicle HUD Telemetry

- (void)syncPauseMenuOverlayVisibility {
    auto& engine = zonaapple::GTAIOSMappedEngine::shared();
    const BOOL adjOpen = (self.loadingSceneApplied && engine.isWorldRunning() && engine.isAdjustableHudOpen()) ? YES : NO;
    if (adjOpen != self.adjustableHudWasOpen) {
        self.adjustableHudWasOpen = adjOpen;
        [self setVoiceEditMode:adjOpen];
    }
    const BOOL menuOpen = (self.loadingSceneApplied && engine.isWorldRunning() && engine.isMobileMenuOpen()) ? YES : NO;
    if (menuOpen == self.pauseMenuHiddenActive && !adjOpen) return;
    self.pauseMenuHiddenActive = menuOpen;
    gRLBootStage = adjOpen ? "adjustable_hud" : (menuOpen ? "mobile_menu_open" : "running");

    [[RealLifeCefOverlay shared] setAllBrowsersSuppressed:menuOpen];
    self.chatContainer.hidden = menuOpen;
    self.textDrawLayer.hidden = menuOpen;
    self.label3DLayer.hidden = menuOpen;
    self.dotsToggleButton.hidden = menuOpen;
    self.virtualKeysStrip.hidden = menuOpen ? YES : !self.virtualKeysExpanded;
    self.virtualKeysBackdrop.hidden = menuOpen ? YES : !self.virtualKeysExpanded;
    self.fpsLabel.hidden = menuOpen;
    self.moneyPill.hidden = menuOpen;
    self.topRightCapsule.hidden = menuOpen;
    self.capsuleCollapseButton.hidden = menuOpen;
    self.actionSettingsPill.hidden = menuOpen;
    const BOOL spawned = (_session && _session->running() && _session->telemetry().spawned) ? YES : NO;
    if (adjOpen) {
        // Inside GTA:SA's Touch Controls Editor: keep Voice Mic & Weapon Switcher visible and editable!
        self.micButton.hidden = NO;
        self.weaponSwitchButton.hidden = NO;
        self.micEditBar.hidden = NO;
        [self.hostWindow bringSubviewToFront:self.micButton];
        [self.hostWindow bringSubviewToFront:self.weaponSwitchButton];
        [self.hostWindow bringSubviewToFront:self.micEditBar];
    } else {
        self.micButton.hidden = menuOpen ? YES : !spawned;
        self.weaponSwitchButton.hidden = menuOpen ? YES : !spawned;
        self.micEditBar.hidden = menuOpen ? YES : !self.micEditMode;
    }
    if (menuOpen) {
        self.killFeedLabel.hidden = YES;
        self.speakerListLabel.hidden = YES;
        self.gameTextLabel.hidden = YES;
        self.textDrawCancelButton.hidden = YES;
    } else {
        self.killFeedLabel.hidden = (self.killFeedLines.count == 0);
        self.speakerListLabel.hidden = (self.speakerListLabel.text.length == 0);
    }
}

- (void)onFpsDisplayLink:(CADisplayLink *)link {
    [self syncPauseMenuOverlayVisibility];
    if (!self.pauseMenuHiddenActive) {
        [self update3DTextLabelsOverlay];
    }
    if (self.fpsLastTimestamp == 0) {
        self.fpsLastTimestamp = link.timestamp;
        return;
    }
    self.fpsFrameCount++;
    CFTimeInterval dt = link.timestamp - self.fpsLastTimestamp;
    if (dt >= 0.5) {
        NSInteger fps = (NSInteger)llround((double)self.fpsFrameCount / dt);
        self.fpsLabel.text = [NSString stringWithFormat:@" FPS %ld ", (long)fps];
        self.fpsFrameCount = 0;
        self.fpsLastTimestamp = link.timestamp;
    }
}

static void RLSetOpenALMasterGain(float gain) {
    using AlListenerfFn = void (*)(int, float);
    static AlListenerfFn sAlListenerf = reinterpret_cast<AlListenerfFn>(dlsym(RTLD_DEFAULT, "alListenerf"));
    if (sAlListenerf) {
        sAlListenerf(0x100A, gain); // AL_GAIN
    }
}

- (void)startBoot3DWorldDriver {
    if (self.bootDriverTimer) return;
    __weak ZonaAppleRuntimeUI *weakSelf = self;
    self.bootDriverTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer * _Nonnull timer) {
        ZonaAppleRuntimeUI *strongSelf = weakSelf;
        if (!strongSelf) { [timer invalidate]; return; }

        auto& engine = zonaapple::GTAIOSMappedEngine::shared();
        const uint32_t gs = engine.gameState();
        if (gs < 10) {
            // Mute GTA:SA's OpenAL loading/menu music while the loading screen is up.
            RLSetOpenALMasterGain(0.0f);
        }
        if (gs == 3 || gs == 5 || gs == 8) {
            [strongSelf.bootLoadingOverlay setStatusText:@"Loading Los Santos world..."];
            engine.triggerSkipMainMenuToWorld();
            return;
        }
        if (gs == 10 && engine.findPlayerPed(-1) != nullptr) {
            UIWindow *win = strongSelf.hostWindow ?: [strongSelf targetWindow];
            UIViewController *rootVC = win.rootViewController;
            SEL hideSplashSel = sel_registerName("hideSplashScreen");
            if (rootVC && [rootVC respondsToSelector:hideSplashSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [rootVC performSelector:hideSplashSel];
#pragma clang diagnostic pop
            }
            if (!strongSelf.loadingSceneApplied) {
                engine.dismissMobileMenuScreens();
                strongSelf.loadingSceneApplied = YES;
                if (!strongSelf.serverCameraTookOver) {
                    engine.applySampLoadingScene();
                }
                RLSetOpenALMasterGain(1.0f);
                [strongSelf appendChatText:@"SA-MP 0.3.7 Started" rgba:0xA9C4E4FFu];
                [strongSelf.bootLoadingOverlay dismissAnimated];
                strongSelf.bootLoadingOverlay = nil;

                // Automatically join the server chosen in the launcher!
                if (strongSelf.autoConnectPending) {
                    strongSelf.autoConnectPending = NO;
                    [strongSelf connectToHost:strongSelf.pendingAutoHost
                                         port:strongSelf.pendingAutoPort
                                     nickname:strongSelf.pendingAutoNickname
                                     password:strongSelf.pendingAutoPassword];
                }
            } else if (!strongSelf.serverCameraTookOver) {
                // Do not tear down an active native Map/Pause screen from this timer. GTA owns
                // the screen-stack lifetime while UIKit is dispatching the map tap; unloading it
                // here can destroy the tapped screen mid-event and crash on iPhone.
                if (engine.isMobileMenuOpen()) return;
                engine.dismissMobileMenuScreens();
                engine.suppressSinglePlayerTraffic();
                // Keep camera unfaded & locked on Santa Maria Beach Pier while offline / connecting
                // so main.scm or disconnect cannot snap it back onto CJ.
                engine.setCameraPos(1093.0f, -2036.0f, 90.0f);
                engine.setCameraLookAt(384.0f, -1557.0f, 20.0f, 2);
                engine.cameraFade(0, 1);
            }
        }
    }];
}

- (void)startHudTelemetryTimer {
    if (self.hudTelemetryTimer) return;
    __weak ZonaAppleRuntimeUI *weakSelf = self;
    self.hudTelemetryTimer = [NSTimer scheduledTimerWithTimeInterval:0.20 repeats:YES block:^(NSTimer * _Nonnull t) {
        ZonaAppleRuntimeUI *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_session) { [t invalidate]; return; }
        if (!strongSelf->_session->running()) {
            return;
        }
        const auto tel = strongSelf->_session->telemetry();
        static NSNumberFormatter *sMoneyFmt = nil;
        if (!sMoneyFmt) {
            sMoneyFmt = [NSNumberFormatter new];
            sMoneyFmt.numberStyle = NSNumberFormatterDecimalStyle;
            sMoneyFmt.groupingSeparator = @",";
        }
        strongSelf.moneyLabel.text = [sMoneyFmt stringFromNumber:@(MAX(0, tel.money))] ?: @"0";
        strongSelf.moneyPill.hidden = !tel.spawned || strongSelf.pauseMenuHiddenActive;
        strongSelf.topRightCapsule.hidden = !tel.spawned || strongSelf.pauseMenuHiddenActive;
        strongSelf.capsuleCollapseButton.hidden = !tel.spawned || strongSelf.pauseMenuHiddenActive;
        strongSelf.actionSettingsPill.hidden = !tel.spawned || strongSelf.pauseMenuHiddenActive;
        const BOOL escMode = (!strongSelf.textDrawCancelButton.hidden || !strongSelf.panel.hidden);
        NSString *wantDotsTitle = escMode ? @"ESC" : @"";
        if (strongSelf.dotsToggleButton.showsThreeDots == escMode ||
            ![([strongSelf.dotsToggleButton titleForState:UIControlStateNormal] ?: @"") isEqualToString:wantDotsTitle]) {
            strongSelf.dotsToggleButton.showsThreeDots = !escMode;
            [strongSelf.dotsToggleButton setTitle:wantDotsTitle forState:UIControlStateNormal];
            strongSelf.dotsToggleButton.activeGlow = (escMode || strongSelf.virtualKeysExpanded);
        }
        auto& hudEng = zonaapple::GTAIOSMappedEngine::shared();
        const BOOL menuOpenNow = strongSelf.pauseMenuHiddenActive || hudEng.isMobileMenuOpen();
        static int sTrafficSuppressTick = 0;
        if (!menuOpenNow && ++sTrafficSuppressTick >= 10) { // every ~2s while connected, keep NPC traffic/gangs/radio off
            sTrafficSuppressTick = 0;
            hudEng.suppressSinglePlayerTraffic();
        }
        zonaapple::GTAVec3 lpPos{};
        const BOOL hasLpPos = (!menuOpenNow && hudEng.findPlayerCoors(-1, lpPos)) ? YES : NO;
        if (hasLpPos) {
            zonaapple::SampVoiceIOS::shared().updateListenerPosition(lpPos.x, lpPos.y, lpPos.z);
        }
        const auto speakers = zonaapple::SampVoiceIOS::shared().activeSpeakerInfos();
        if (speakers.empty()) {
            strongSelf.speakerListLabel.hidden = YES;
        } else {
            static UIFont *sSpeakerFont = nil;
            static NSShadow *sSpeakerShadow = nil;
            if (!sSpeakerFont) {
                sSpeakerFont = [UIFont boldSystemFontOfSize:11.5];
                sSpeakerShadow = [NSShadow new];
                sSpeakerShadow.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.95];
                sSpeakerShadow.shadowOffset = CGSizeMake(1.0, 1.0);
                sSpeakerShadow.shadowBlurRadius = 1.5;
            }
            NSMutableAttributedString *listAttr = [NSMutableAttributedString new];
            const auto players = strongSelf->_session->scoreboardPlayers();
            int shownLines = 0;
            for (const auto& spk : speakers) {
                if (shownLines >= 4) break;
                // Filter local streams beyond stream distance (matching Android SpeakerList::Render)
                std::vector<zonaapple::VoiceStreamTag> visibleStreams;
                zonaapple::GTAVec3 rpPos{};
                const BOOL hasRpPos = (hasLpPos && hudEng.findPlayerCoors(spk.playerId, rpPos)) ? YES : NO;
                float rpDist = 0.0f;
                if (hasRpPos) {
                    const float ddx = rpPos.x - lpPos.x;
                    const float ddy = rpPos.y - lpPos.y;
                    const float ddz = rpPos.z - lpPos.z;
                    rpDist = std::sqrt(ddx * ddx + ddy * ddy + ddz * ddz);
                }
                for (const auto& st : spk.streams) {
                    if (st.isLocal && hasRpPos && st.distance > 0.0f && rpDist > st.distance) {
                        continue;
                    }
                    visibleStreams.push_back(st);
                }
                if (visibleStreams.empty()) continue;

                NSString *playerName = nil;
                UIColor *nameColor = UIColor.whiteColor;
                for (const auto& p : players) {
                    if (p.id == spk.playerId) {
                        if (!p.name.empty()) {
                            playerName = [NSString stringWithUTF8String:p.name.c_str()];
                        }
                        if ((p.color & 0xFFFFFF00u) != 0) {
                            nameColor = RLColorFromRGBA(p.color);
                        }
                        break;
                    }
                }
                if (!playerName.length) {
                    playerName = [NSString stringWithFormat:@"Player %u", spk.playerId];
                }

                if (shownLines > 0) {
                    [listAttr appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
                }
                if (@available(iOS 13.0, *)) {
                    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:11.0 weight:UIImageSymbolWeightBold];
                    UIImage *iconImg = [[UIImage systemImageNamed:@"speaker.wave.2.fill" withConfiguration:symCfg] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
                    if (iconImg) {
                        NSTextAttachment *att = [NSTextAttachment new];
                        att.image = iconImg;
                        att.bounds = CGRectMake(0, -1.5, iconImg.size.width, iconImg.size.height);
                        [listAttr appendAttributedString:[NSAttributedString attributedStringWithAttachment:att]];
                        [listAttr appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:@{
                            NSFontAttributeName: sSpeakerFont,
                            NSForegroundColorAttributeName: UIColor.whiteColor,
                            NSShadowAttributeName: sSpeakerShadow
                        }]];
                    }
                }
                NSString *namePart = [NSString stringWithFormat:@"%@ (%u)", playerName, spk.playerId];
                [listAttr appendAttributedString:[[NSAttributedString alloc] initWithString:namePart attributes:@{
                    NSFontAttributeName: sSpeakerFont,
                    NSForegroundColorAttributeName: nameColor,
                    NSShadowAttributeName: sSpeakerShadow
                }]];
                for (const auto& st : visibleStreams) {
                    if (st.color == 0 || st.name.empty()) continue;
                    NSString *stName = RLDecodeSampString(st.name);
                    if (!stName.length) continue;
                    NSString *tagStr = [NSString stringWithFormat:@" [%@]", stName];
                    UIColor *tagColor = RLColorFromABGR(st.color);
                    [listAttr appendAttributedString:[[NSAttributedString alloc] initWithString:tagStr attributes:@{
                        NSFontAttributeName: sSpeakerFont,
                        NSForegroundColorAttributeName: tagColor,
                        NSShadowAttributeName: sSpeakerShadow
                    }]];
                }
                ++shownLines;
            }
            if (shownLines == 0) {
                strongSelf.speakerListLabel.hidden = YES;
            } else {
                strongSelf.speakerListLabel.attributedText = listAttr;
                strongSelf.speakerListLabel.hidden = NO;
            }
        }
        if (menuOpenNow) {
            const BOOL adjOpenNow = hudEng.isAdjustableHudOpen() ? YES : NO;
            strongSelf.micButton.hidden = !adjOpenNow;
            strongSelf.micEditBar.hidden = !adjOpenNow;
            strongSelf.weaponSwitchButton.hidden = !adjOpenNow;
            strongSelf.speakerListLabel.hidden = YES;
            return;
        }
        strongSelf.micButton.hidden = !tel.spawned;
        if (!strongSelf.micButton.hidden) {
            [strongSelf updateVoiceMicButtonVisual];
            strongSelf.micEditBar.hidden = !strongSelf.micEditMode;
        } else {
            strongSelf.micEditBar.hidden = YES;
        }
        strongSelf.weaponSwitchButton.hidden = !tel.spawned;
        if (tel.spawned) {
            if (hudEng.isWorldRunning() && !hudEng.isMobileMenuOpen() && !hudEng.isHudDrawingEnabled()) {
                hudEng.setDisplayHud(true);
                hudEng.setDisplayRadar(true);
                hudEng.setPlayerControllable(true);
            }
        }
    }];
}

- (void)update3DTextLabelsOverlay {
    if (!self.label3DLayer) return;
    if (!_session || !_session->running() || !_session->telemetry().spawned) {
        if (self.label3DViews.count > 0) {
            for (UILabel *lbl in self.label3DViews.allValues) [lbl removeFromSuperview];
            [self.label3DViews removeAllObjects];
        }
        if (self.nameTagViews.count > 0) {
            for (UIView *v in self.nameTagViews.allValues) [v removeFromSuperview];
            [self.nameTagViews removeAllObjects];
        }
        return;
    }
    const auto labels = _session->text3DLabels();
    const auto nameTags = _session->remoteNameTags();

    auto& engine = zonaapple::GTAIOSMappedEngine::shared();
    zonaapple::GTAVec3 camPos{}, camLook{};
    if (!engine.getActiveCamera(camPos, camLook)) return;

    zonaapple::GTAVec3 localPos{};
    bool hasLocalPos = false;
    if (void* lp = engine.findPlayerPed(-1)) {
        hasLocalPos = engine.getEntityPosition(lp, localPos);
    }

    // Render 60/120 FPS ZoneDomes + KillFx 3D Bursts + KillStack Banner/Overhead
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    zonaapple::RealLifeEffectsIOS::shared().renderOverlay(
        self.label3DLayer, camPos, camLook, nameTags, localPos, hasLocalPos);

    if (labels.empty() && nameTags.empty()) {
        if (self.label3DViews.count > 0) {
            for (UILabel *lbl in self.label3DViews.allValues) [lbl removeFromSuperview];
            [self.label3DViews removeAllObjects];
        }
        if (self.nameTagViews.count > 0) {
            for (UIView *v in self.nameTagViews.allValues) [v removeFromSuperview];
            [self.nameTagViews removeAllObjects];
        }
        [CATransaction commit];
        return;
    }

    float fx = camLook.x - camPos.x;
    float fy = camLook.y - camPos.y;
    float fz = camLook.z - camPos.z;
    const float flen = std::sqrt(fx * fx + fy * fy + fz * fz);
    if (flen < 1e-4f) { [CATransaction commit]; return; }
    fx /= flen; fy /= flen; fz /= flen;

    // right = normalize(forward x worldUp(0,0,1)) = (fy, -fx, 0)
    float rx = fy, ry = -fx, rz = 0.0f;
    const float rlen = std::sqrt(rx * rx + ry * ry);
    if (rlen < 1e-4f) { rx = 1.0f; ry = 0.0f; } else { rx /= rlen; ry /= rlen; }
    // up = right x forward
    const float ux = ry * fz - rz * fy;
    const float uy = rz * fx - rx * fz;
    const float uz = rx * fy - ry * fx;

    const CGSize bounds = self.label3DLayer.bounds.size;
    if (bounds.width < 10 || bounds.height < 10) { [CATransaction commit]; return; }
    const float aspect = static_cast<float>(bounds.width / bounds.height);
    const float tanHalfH = 0.7002075f; // tan(35 deg) -> 70 deg horizontal FOV
    const float tanHalfV = tanHalfH / std::max(0.5f, aspect);
    const CGFloat screenScale = UIScreen.mainScreen.scale;

    NSMutableSet<NSNumber *> *activeIds = [NSMutableSet setWithCapacity:labels.size()];
    static UIFont *sLabel3DFont = nil;
    if (!sLabel3DFont) sLabel3DFont = [UIFont boldSystemFontOfSize:11.5];

    for (const auto& item : labels) {
        NSNumber *key = @(item.id);
        [activeIds addObject:key];
        UILabel *lbl = self.label3DViews[key];

        const float dx = item.x - camPos.x;
        const float dy = item.y - camPos.y;
        const float dz = item.z - camPos.z;
        const float distSq = dx * dx + dy * dy + dz * dz;
        const float maxDist = (item.distance > 1.0f && item.distance < 500.0f) ? item.distance : 30.0f;
        if (distSq > maxDist * maxDist || distSq < 0.04f) {
            if (lbl && !lbl.hidden) lbl.hidden = YES;
            continue;
        }

        const float depth = dx * fx + dy * fy + dz * fz;
        if (depth <= 0.15f) {
            if (lbl && !lbl.hidden) lbl.hidden = YES;
            continue;
        }

        const float px = dx * rx + dy * ry + dz * rz;
        const float py = dx * ux + dy * uy + dz * uz;
        const float ndcX = px / (depth * tanHalfH);
        const float ndcY = py / (depth * tanHalfV);
        const CGFloat sx = (0.5 + 0.5 * ndcX) * bounds.width;
        const CGFloat sy = (0.5 - 0.5 * ndcY) * bounds.height;
        if (sx < -160.0 || sx > bounds.width + 160.0 || sy < -90.0 || sy > bounds.height + 90.0) {
            if (lbl && !lbl.hidden) lbl.hidden = YES;
            continue;
        }

        if (!lbl) {
            lbl = [UILabel new];
            lbl.numberOfLines = 0;
            lbl.textAlignment = NSTextAlignmentCenter;
            lbl.userInteractionEnabled = NO;
            lbl.backgroundColor = UIColor.clearColor;
            lbl.layer.shadowColor = UIColor.blackColor.CGColor;
            lbl.layer.shadowOffset = CGSizeMake(0.8, 0.8);
            lbl.layer.shadowRadius = 1.4;
            lbl.layer.shadowOpacity = 0.95;
            lbl.layer.shouldRasterize = YES;
            lbl.layer.rasterizationScale = screenScale;
            [self.label3DLayer addSubview:lbl];
            self.label3DViews[key] = lbl;
        }
        NSString *nsText = [NSString stringWithUTF8String:item.text.c_str()] ?: @"";
        if (![lbl.accessibilityValue isEqualToString:nsText]) {
            lbl.accessibilityValue = nsText;
            lbl.attributedText = RLAttributedSampText(nsText, RLColorFromRGBA(item.color), sLabel3DFont, YES);
            CGSize fit = [lbl sizeThatFits:CGSizeMake(260.0, 200.0)];
            lbl.bounds = CGRectMake(0, 0, ceil(fit.width) + 6.0, ceil(fit.height) + 4.0);
        }
        lbl.layer.position = CGPointMake(sx, sy);
        if (lbl.hidden) lbl.hidden = NO;
    }

    if (self.label3DViews.count > activeIds.count) {
        NSArray<NSNumber *> *existing = self.label3DViews.allKeys.copy;
        for (NSNumber *k in existing) {
            if (![activeIds containsObject:k]) {
                [self.label3DViews[k] removeFromSuperview];
                [self.label3DViews removeObjectForKey:k];
            }
        }
    }

    // Remote Player Name Tags + HP/Armour Bars + Overhead Chat Bubbles + Voice Speaker Icon
    std::unordered_set<uint16_t> localVoiceSpeakers;
    {
        const auto activeSpks = zonaapple::SampVoiceIOS::shared().activeSpeakerInfos();
        for (const auto& spk : activeSpks) {
            for (const auto& st : spk.streams) {
                if (st.isLocalAtPlayer) {
                    localVoiceSpeakers.insert(spk.playerId);
                    break;
                }
            }
        }
    }
    NSMutableSet<NSNumber *> *activeTags = [NSMutableSet setWithCapacity:nameTags.size()];
    for (const auto& tag : nameTags) {
        NSNumber *key = @(tag.playerId);
        [activeTags addObject:key];
        UIView *container = self.nameTagViews[key];

        const float dx = tag.x - camPos.x;
        const float dy = tag.y - camPos.y;
        const float dz = (tag.z + 1.15f) - camPos.z;
        const float distSq = dx * dx + dy * dy + dz * dz;
        if (distSq > 70.0f * 70.0f || distSq < 0.04f) {
            if (container && !container.hidden) container.hidden = YES;
            continue;
        }

        const float depth = dx * fx + dy * fy + dz * fz;
        if (depth <= 0.15f) {
            if (container && !container.hidden) container.hidden = YES;
            continue;
        }

        const float px = dx * rx + dy * ry + dz * rz;
        const float py = dx * ux + dy * uy + dz * uz;
        const CGFloat sx = (0.5 + 0.5 * (px / (depth * tanHalfH))) * bounds.width;
        const CGFloat sy = (0.5 - 0.5 * (py / (depth * tanHalfV))) * bounds.height;
        if (sx < -140.0 || sx > bounds.width + 140.0 || sy < -90.0 || sy > bounds.height + 90.0) {
            if (container && !container.hidden) container.hidden = YES;
            continue;
        }

        if (!container) {
            container = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 150, 44)];
            container.userInteractionEnabled = NO;
            container.backgroundColor = UIColor.clearColor;

            UILabel *bubble = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 150, 16)];
            bubble.tag = 1;
            bubble.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
            bubble.textAlignment = NSTextAlignmentCenter;
            bubble.numberOfLines = 1;
            bubble.layer.shadowColor = UIColor.blackColor.CGColor;
            bubble.layer.shadowOffset = CGSizeMake(0.8, 0.8);
            bubble.layer.shadowOpacity = 0.95;
            bubble.layer.shadowRadius = 1.0;
            [container addSubview:bubble];

            UILabel *nameLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, 16, 150, 15)];
            nameLbl.tag = 2;
            nameLbl.font = [UIFont boldSystemFontOfSize:11.5];
            nameLbl.textAlignment = NSTextAlignmentCenter;
            nameLbl.layer.shadowColor = UIColor.blackColor.CGColor;
            nameLbl.layer.shadowOffset = CGSizeMake(0.8, 0.8);
            nameLbl.layer.shadowOpacity = 0.95;
            nameLbl.layer.shadowRadius = 1.0;
            [container addSubview:nameLbl];

            UIProgressView *hpBar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
            hpBar.tag = 3;
            hpBar.frame = CGRectMake(45, 33, 60, 4);
            hpBar.progressTintColor = [UIColor colorWithRed:0.90 green:0.20 blue:0.20 alpha:0.95];
            hpBar.trackTintColor = [UIColor colorWithWhite:0.0 alpha:0.65];
            [container addSubview:hpBar];

            UIProgressView *arBar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
            arBar.tag = 4;
            arBar.frame = CGRectMake(45, 39, 60, 3);
            arBar.progressTintColor = [UIColor colorWithWhite:0.92 alpha:0.95];
            arBar.trackTintColor = [UIColor colorWithWhite:0.0 alpha:0.55];
            [container addSubview:arBar];

            UIImageView *spkIcon = [[UIImageView alloc] initWithFrame:CGRectMake(67, 1, 16, 14)];
            spkIcon.tag = 5;
            spkIcon.contentMode = UIViewContentModeScaleAspectFit;
            spkIcon.hidden = YES;
            if (@available(iOS 13.0, *)) {
                UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightBold];
                spkIcon.image = [UIImage systemImageNamed:@"speaker.wave.2.fill" withConfiguration:cfg];
                spkIcon.tintColor = UIColor.whiteColor;
            }
            spkIcon.layer.shadowColor = UIColor.blackColor.CGColor;
            spkIcon.layer.shadowOffset = CGSizeMake(0.8, 0.8);
            spkIcon.layer.shadowOpacity = 0.95;
            spkIcon.layer.shadowRadius = 1.0;
            [container addSubview:spkIcon];

            [self.label3DLayer addSubview:container];
            self.nameTagViews[key] = container;
        }
        UILabel *bubble = (UILabel *)[container viewWithTag:1];
        UILabel *nameLbl = (UILabel *)[container viewWithTag:2];
        UIProgressView *hpBar = (UIProgressView *)[container viewWithTag:3];
        UIProgressView *arBar = (UIProgressView *)[container viewWithTag:4];
        UIImageView *spkIcon = (UIImageView *)[container viewWithTag:5];

        if (!tag.chatBubble.empty() && distSq <= tag.chatBubbleDistance * tag.chatBubbleDistance) {
            NSString *bTxt = [NSString stringWithUTF8String:tag.chatBubble.c_str()] ?: @"";
            if (![bubble.text isEqualToString:bTxt]) {
                bubble.text = bTxt;
                bubble.textColor = RLColorFromRGBA(tag.chatBubbleColor);
            }
            if (bubble.hidden) bubble.hidden = NO;
        } else if (!bubble.hidden) {
            bubble.hidden = YES;
        }
        const BOOL showSpkIcon = (localVoiceSpeakers.count(tag.playerId) > 0 && distSq <= 40.0f * 40.0f) ? YES : NO;
        if (spkIcon) {
            if (spkIcon.hidden != !showSpkIcon) spkIcon.hidden = !showSpkIcon;
            if (showSpkIcon) {
                const CGFloat spkY = bubble.hidden ? 1.0 : -15.0;
                if (std::fabs(spkIcon.frame.origin.y - spkY) > 0.5) {
                    spkIcon.frame = CGRectMake(67, spkY, 16, 14);
                }
            }
        }
        NSString *nTxt = [NSString stringWithFormat:@"%s (%u)", tag.name.c_str(), tag.playerId];
        if (![nameLbl.text isEqualToString:nTxt]) {
            nameLbl.text = nTxt;
            nameLbl.textColor = RLColorFromRGBA(tag.color);
        }
        const float hpNorm = std::max(0.0f, std::min(1.0f, tag.health / 100.0f));
        if (std::fabs(hpBar.progress - hpNorm) > 0.005f) hpBar.progress = hpNorm;
        const BOOL hideAr = (tag.armour <= 0.5f);
        if (arBar.hidden != hideAr) arBar.hidden = hideAr;
        if (!hideAr) {
            const float arNorm = std::max(0.0f, std::min(1.0f, tag.armour / 100.0f));
            if (std::fabs(arBar.progress - arNorm) > 0.005f) arBar.progress = arNorm;
        }
        container.layer.position = CGPointMake(sx, sy);
        if (container.hidden) container.hidden = NO;
    }

    if (self.nameTagViews.count > activeTags.count) {
        NSArray<NSNumber *> *existingTags = self.nameTagViews.allKeys.copy;
        for (NSNumber *k in existingTags) {
            if (![activeTags containsObject:k]) {
                [self.nameTagViews[k] removeFromSuperview];
                [self.nameTagViews removeObjectForKey:k];
            }
        }
    }

    [CATransaction commit];
}

- (void)markServerCameraActive {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.serverCameraTookOver = YES;
    });
}

- (void)showGameText:(NSString *)rawText durationMs:(NSInteger)durationMs {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!rawText.length) {
            self.gameTextLabel.hidden = YES;
            return;
        }
        self.gameTextLabel.text = RLStripGtaTildeCodes(rawText);
        self.gameTextLabel.hidden = NO;
        NSInteger gen = ++self.gameTextGeneration;
        NSTimeInterval sec = MAX(1.0, MIN(12.0, (double)durationMs / 1000.0));
        __weak ZonaAppleRuntimeUI *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(sec * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weakSelf && weakSelf.gameTextGeneration == gen) {
                weakSelf.gameTextLabel.hidden = YES;
            }
        });
    });
}

#pragma mark - Virtual Keys, Speedometer & Scoreboard

- (void)toggleVirtualKeysStrip {
    if (!self.textDrawCancelButton.hidden) {
        [self handleCancelTextDrawSelect];
        return;
    }
    if (!self.panel.hidden) {
        [self hidePanel];
        return;
    }
    self.virtualKeysExpanded = !self.virtualKeysExpanded;
    const BOOL show = self.virtualKeysExpanded;
    self.dotsToggleButton.activeGlow = show;
    if (show) {
        self.virtualKeysBackdrop.alpha = 0.0;
        self.virtualKeysStrip.alpha = 0.0;
        self.virtualKeysStrip.transform = CGAffineTransformMakeTranslation(-10, 0);
        self.virtualKeysBackdrop.hidden = NO;
        self.virtualKeysStrip.hidden = NO;
        [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self.virtualKeysBackdrop.alpha = 1.0;
            self.virtualKeysStrip.alpha = 1.0;
            self.virtualKeysStrip.transform = CGAffineTransformIdentity;
        } completion:nil];
    } else {
        [UIView animateWithDuration:0.15 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self.virtualKeysBackdrop.alpha = 0.0;
            self.virtualKeysStrip.alpha = 0.0;
            self.virtualKeysStrip.transform = CGAffineTransformMakeTranslation(-8, 0);
        } completion:^(BOOL finished) {
            if (!self.virtualKeysExpanded) {
                self.virtualKeysBackdrop.hidden = YES;
                self.virtualKeysStrip.hidden = YES;
                self.virtualKeysStrip.transform = CGAffineTransformIdentity;
            }
        }];
    }
}

- (void)handleWeaponSwitchTap {
    if (self.micEditMode) {
        self.editSelectedTarget = 1;
        [self refreshEditBarForSelectedTarget];
        return;
    }
    if (self.pauseMenuHiddenActive) return;
    zonaapple::GTAIOSMappedEngine::shared().cycleLocalPlayerWeapon();
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [haptic impactOccurred];
    }
}

- (void)handleVirtualKeyTap:(UIButton *)sender {
    switch (sender.tag) {
        case 1: // TAB -> Scoreboard
            [self openScoreboard];
            break;
        case 2: // ALT -> KEY_WALK (1024)
            _session->injectVirtualKeys(1024, 0, 260);
            break;
        case 3: // F -> Smart Enter/Exit Vehicle + KEY_SECONDARY_ATTACK (16)
            _session->injectVirtualKeys(16, 0, 240);
            _session->requestEnterOrExitNearestVehicle(false);
            break;
        case 4: // H -> KEY_CTRL_BACK (exKey=3, pure key matching Android/PC SA-MP)
            _session->injectVirtualKeys(0, 3, 260);
            break;
        case 5: // Y -> KEY_YES (exKey=1)
            _session->injectVirtualKeys(0, 1, 260);
            break;
        case 6: // N -> KEY_NO (exKey=2)
            _session->injectVirtualKeys(0, 2, 260);
            break;
        case 7: // C -> KEY_CROUCH (2)
            _session->injectVirtualKeys(2, 0, 260);
            break;
    }
}

- (void)handlePassengerOrSpawnTap {
    if (!_session->running()) {
        [self togglePanel];
        return;
    }
    const auto st = _session->status();
    if (!st.localSpawned) {
        _session->requestSpawn();
        [self appendChatText:@"Requested spawn from server..." rgba:0x66CCFFFFu];
    } else {
        _session->requestEnterOrExitNearestVehicle(true);
    }
}

- (void)handleSpeedoEngineTap {
    _session->injectVirtualKeys(0, 1, 260); // Y
    _session->sendChatOrCommand("/engine");
}

- (void)handleSpeedoLightsTap {
    _session->injectVirtualKeys(2, 3, 260); // H
}

- (void)handleSpeedoLockTap {
    _session->sendChatOrCommand("/lock");
}

- (void)openScoreboard {
    if (!self.scoreboardBackdrop.hidden) {
        [self closeScoreboard];
        return;
    }
    self.panel.hidden = YES;
    [self closeChatInput];
    [self refreshScoreboardData];
    self.scoreboardBackdrop.hidden = NO;
    [self.hostWindow bringSubviewToFront:self.scoreboardBackdrop];

    [self.scoreboardRefreshTimer invalidate];
    __weak ZonaAppleRuntimeUI *weakSelf = self;
    self.scoreboardRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer * _Nonnull t) {
        if (!weakSelf || weakSelf.scoreboardBackdrop.hidden) { [t invalidate]; return; }
        [weakSelf refreshScoreboardData];
    }];
}

- (void)refreshScoreboardData {
    _session->requestScoreboardUpdate();
    _scoreboardRows = _session->scoreboardPlayers();
    const auto tel = _session->telemetry();
    if (!tel.serverName.empty()) {
        self.scoreboardTitleLabel.text = RLDecodeSampString(tel.serverName);
    }
    self.scoreboardCountLabel.text = [NSString stringWithFormat:@"%lu Player%@ Online • Ping %d ms",
                                      (unsigned long)_scoreboardRows.size(),
                                      _scoreboardRows.size() == 1 ? @"" : @"s",
                                      tel.ping];
    [self.scoreboardTableView reloadData];
}

- (void)closeScoreboard {
    [self.scoreboardRefreshTimer invalidate];
    self.scoreboardRefreshTimer = nil;
    self.scoreboardBackdrop.hidden = YES;
}

#pragma mark - Clickable SA-MP TextDraws

- (void)renderTextDraws:(const std::vector<zonaapple::SampTextDraw>&)tds selectMode:(BOOL)selectMode {
    for (UIView *sub in self.textDrawLayer.subviews) {
        [sub removeFromSuperview];
    }
    self.textDrawCancelButton.hidden = !selectMode;
    if (tds.empty()) return;

    CGSize sz = self.textDrawLayer.bounds.size;
    if (sz.width < 10 || sz.height < 10) return;
    CGFloat sx = sz.width / 640.0;
    CGFloat sy = sz.height / 480.0;

    for (const auto& td : tds) {
        NSString *clean = RLStripGtaTildeCodes(RLDecodeSampString(td.text));
        if (!clean.length && !td.hasBox) continue;

        CGFloat x = td.x * sx;
        CGFloat y = td.y * sy;
        CGFloat fontSize = MAX(9.0, MIN(26.0, td.letterHeight * 11.5 * sy));
        UIFont *font = RLBrandFont(fontSize, UIFontWeightSemibold);
        CGSize textSize = [clean sizeWithAttributes:@{ NSFontAttributeName: font }];
        CGFloat w = MAX(textSize.width + 12.0, (td.width > 1.0f ? (td.width - td.x) * sx : 0.0));
        if (w < 24.0 || w > sz.width * 0.92) w = MIN(sz.width * 0.85, textSize.width + 14.0);
        CGFloat h = MAX(textSize.height + 6.0, 22.0);
        if (td.align == 2) x -= w * 0.5;
        else if (td.align == 3) x -= w;

        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.frame = CGRectMake(MAX(2.0, MIN(sz.width - w - 2.0, x)),
                               MAX(2.0, MIN(sz.height - h - 2.0, y)),
                               w, h);
        btn.tag = (NSInteger)td.id;
        btn.userInteractionEnabled = (selectMode && td.selectable);
        btn.titleLabel.font = font;
        btn.titleLabel.numberOfLines = 0;
        btn.titleLabel.lineBreakMode = NSLineBreakByWordWrapping;
        btn.titleLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.85];
        btn.titleLabel.shadowOffset = CGSizeMake(1, 1);
        [btn setTitle:clean forState:UIControlStateNormal];
        [btn setTitleColor:RLColorFromABGR(td.letterColor) forState:UIControlStateNormal];
        if (td.hasBox) {
            btn.backgroundColor = RLColorFromABGR(td.boxColor);
            btn.layer.cornerRadius = 4;
        } else if (selectMode && td.selectable) {
            btn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35];
            btn.layer.cornerRadius = 4;
            btn.layer.borderWidth = 1;
            btn.layer.borderColor = [UIColor colorWithRed:0.30 green:0.70 blue:1.0 alpha:0.65].CGColor;
        }
        [btn addTarget:self action:@selector(handleTextDrawTap:) forControlEvents:UIControlEventTouchUpInside];
        [self.textDrawLayer addSubview:btn];
    }
}

- (void)handleTextDrawTap:(UIButton *)sender {
    _session->clickTextDraw((uint16_t)sender.tag);
}

- (void)handleCancelTextDrawSelect {
    _session->cancelSelectTextDraw();
}

#pragma mark - Keyboard & TextField Delegate

- (void)keyboardWillChange:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    CGRect endFrame = [info[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    NSTimeInterval duration = [info[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    CGFloat lift = MAX(0, endFrame.size.height - self.hostWindow.safeAreaInsets.bottom);

    self.chatInputBottomConstraint.constant = -(lift + 8);
    if (!self.dialogBackdrop.hidden) {
        self.dialogCardCenterYConstraint.constant = -MIN(lift * 0.45, 95);
    }
    [UIView animateWithDuration:duration > 0 ? duration : 0.25 animations:^{
        [self.hostWindow layoutIfNeeded];
    }];
}

- (void)keyboardWillHide:(NSNotification *)notification {
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    self.chatInputBottomConstraint.constant = -12;
    self.dialogCardCenterYConstraint.constant = 0;
    [UIView animateWithDuration:duration > 0 ? duration : 0.25 animations:^{
        [self.hostWindow layoutIfNeeded];
    }];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == self.chatInputField) {
        [self sendChatInput];
        return YES;
    }
    if (textField == self.dialogInputField) {
        [self dialogConfirm];
        return YES;
    }
    [textField resignFirstResponder];
    return YES;
}

#pragma mark - Quick Menu & Connection Flow

- (void)updateVoiceMicButtonVisual {
    if (!self.micButton) return;
    auto& voice = zonaapple::SampVoiceIOS::shared();
    const BOOL muted = voice.isServerMuted() ? YES : NO;
    const BOOL active = (!muted && voice.isTalking()) ? YES : NO;
    const NSInteger state = muted ? 2 : (active ? 1 : 0);
    if (state == self.lastMicVisualState) return;
    self.lastMicVisualState = state;

    NSString *assetName = muted ? @"hud_voice_muted.png" : (active ? @"hud_voice_active.png" : @"hud_voice_passive.png");
    UIImage *img = RLAssetImage(@"HUD", assetName);
    if (img) {
        [self.micButton setTitle:nil forState:UIControlStateNormal];
        [self.micButton setImage:[img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal] forState:UIControlStateNormal];
    } else if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:22.0 weight:UIImageSymbolWeightBold];
        NSString *sym = muted ? @"mic.slash.fill" : @"mic.fill";
        UIColor *tint = muted
            ? [UIColor colorWithRed:0.98 green:0.24 blue:0.34 alpha:1.0]
            : (active ? [UIColor colorWithRed:0.22 green:0.89 blue:0.46 alpha:1.0] : UIColor.whiteColor);
        self.micButton.tintColor = tint;
        [self.micButton setImage:[UIImage systemImageNamed:sym withConfiguration:cfg] forState:UIControlStateNormal];
    } else {
        [self.micButton setTitle:(muted ? @"MUTE" : @"MIC") forState:UIControlStateNormal];
    }
    self.micButton.backgroundColor = muted
        ? [UIColor colorWithRed:42.0/255.0 green:14.0/255.0 blue:16.0/255.0 alpha:0.84]
        : (active
            ? [UIColor colorWithRed:14.0/255.0 green:38.0/255.0 blue:28.0/255.0 alpha:0.84]
            : RLHudObsidian(0.74));
    self.micButton.layer.borderWidth = self.micEditMode ? 2.2 : ((active || muted) ? 1.8 : 1.25);
    self.micButton.layer.borderColor = self.micEditMode
        ? RLHudAmber(0.95).CGColor
        : (muted
            ? RLHudDanger(0.85).CGColor
            : (active
                ? RLHudOnline(0.90).CGColor
                : [UIColor colorWithWhite:1.0 alpha:0.24].CGColor));
}

- (void)refreshEditBarForSelectedTarget {
    const BOOL isWeapon = (self.editSelectedTarget == 1);
    CGFloat curSz = isWeapon ? self.weaponButtonSize : self.micButtonSize;
    [self.micEditTargetBtn setTitle:(isWeapon ? @"GUN" : @"MIC") forState:UIControlStateNormal];
    self.micSizeSlider.value = (float)curSz;
    self.micSizeValueLabel.text = [NSString stringWithFormat:@"%.0f", curSz];
    if (self.micEditMode) {
        self.micButton.layer.borderColor = (!isWeapon)
            ? [UIColor colorWithRed:0.98 green:0.80 blue:0.18 alpha:1.0].CGColor
            : [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:0.90].CGColor;
        self.weaponSwitchButton.layer.borderWidth = 3.0;
        self.weaponSwitchButton.layer.borderColor = isWeapon
            ? [UIColor colorWithRed:0.98 green:0.80 blue:0.18 alpha:1.0].CGColor
            : [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:0.90].CGColor;
    } else {
        self.weaponSwitchButton.layer.borderWidth = 2.8;
        self.weaponSwitchButton.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:0.95].CGColor;
    }
}

- (void)toggleEditSelectedTarget {
    self.editSelectedTarget = (self.editSelectedTarget == 0) ? 1 : 0;
    [self refreshEditBarForSelectedTarget];
}

- (void)applyMicButtonSize:(CGFloat)newSize save:(BOOL)save {
    CGFloat clamped = MAX(36.0, MIN(100.0, round(newSize)));
    self.micButtonSize = clamped;
    self.micWidthConstraint.constant = clamped;
    self.micHeightConstraint.constant = clamped;
    self.micButton.layer.cornerRadius = clamped * 0.5;
    CGFloat inset = round(clamped * 0.18);
    self.micButton.imageEdgeInsets = UIEdgeInsetsMake(inset, inset, inset, inset);
    if (self.editSelectedTarget == 0) {
        self.micSizeSlider.value = (float)clamped;
        self.micSizeValueLabel.text = [NSString stringWithFormat:@"%.0f", clamped];
    }
    if (save) {
        [NSUserDefaults.standardUserDefaults setFloat:(float)clamped forKey:@"rl_mic_size"];
        [NSUserDefaults.standardUserDefaults synchronize];
    }
}

- (void)applyWeaponButtonSize:(CGFloat)newSize save:(BOOL)save {
    CGFloat clamped = MAX(36.0, MIN(100.0, round(newSize)));
    self.weaponButtonSize = clamped;
    self.weaponWidthConstraint.constant = clamped;
    self.weaponHeightConstraint.constant = clamped;
    [self.weaponSwitchButton setNeedsLayout];
    if (self.editSelectedTarget == 1) {
        self.micSizeSlider.value = (float)clamped;
        self.micSizeValueLabel.text = [NSString stringWithFormat:@"%.0f", clamped];
    }
    if (save) {
        [NSUserDefaults.standardUserDefaults setFloat:(float)clamped forKey:@"rl_weapon_size"];
        [NSUserDefaults.standardUserDefaults synchronize];
    }
}

- (void)setVoiceEditMode:(BOOL)enabled {
    self.micEditMode = enabled;
    self.micPanGesture.enabled = enabled;
    self.micPinchGesture.enabled = enabled;
    self.weaponPanGesture.enabled = enabled;
    self.weaponPinchGesture.enabled = enabled;
    self.micEditBar.hidden = !enabled || self.micButton.hidden;
    if (enabled) {
        [self hidePanel];
        auto& voice = zonaapple::SampVoiceIOS::shared();
        if (voice.isTalking()) voice.setTalking(false);
        [self.hostWindow bringSubviewToFront:self.micButton];
        [self.hostWindow bringSubviewToFront:self.weaponSwitchButton];
        [self.hostWindow bringSubviewToFront:self.micEditBar];
    } else {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setFloat:(float)self.micButtonSize forKey:@"rl_mic_size"];
        [defaults setFloat:(float)self.micTrailingConstraint.constant forKey:@"rl_mic_trailing"];
        [defaults setFloat:(float)self.micCenterYConstraint.constant forKey:@"rl_mic_center_y"];
        [defaults setFloat:(float)self.weaponButtonSize forKey:@"rl_weapon_size"];
        [defaults setFloat:(float)self.weaponTrailingConstraint.constant forKey:@"rl_weapon_trailing"];
        [defaults setFloat:(float)self.weaponCenterYConstraint.constant forKey:@"rl_weapon_center_y"];
        [defaults synchronize];
    }
    self.lastMicVisualState = -1;
    [self updateVoiceMicButtonVisual];
    [self refreshEditBarForSelectedTarget];
}

- (void)enterVoiceEditModeFromPanel {
    [self setVoiceEditMode:YES];
}

- (void)enterChatEditModeFromPanel {
    self.panel.hidden = YES;
    if (_session) {
        _session->sendChatOrCommand("/chatedit");
    }
}

- (void)finishVoiceEditMode {
    [self setVoiceEditMode:NO];
    [self appendChatText:@"[HUD] Voice & Weapon button layout saved." rgba:0x55EE88FFu];
}

- (void)handleMicSizeSliderChanged:(UISlider *)slider {
    if (self.editSelectedTarget == 1) {
        [self applyWeaponButtonSize:slider.value save:YES];
    } else {
        [self applyMicButtonSize:slider.value save:YES];
    }
}

- (void)decreaseMicSize {
    if (self.editSelectedTarget == 1) {
        [self applyWeaponButtonSize:(self.weaponButtonSize - 4.0) save:YES];
    } else {
        [self applyMicButtonSize:(self.micButtonSize - 4.0) save:YES];
    }
}

- (void)increaseMicSize {
    if (self.editSelectedTarget == 1) {
        [self applyWeaponButtonSize:(self.weaponButtonSize + 4.0) save:YES];
    } else {
        [self applyMicButtonSize:(self.micButtonSize + 4.0) save:YES];
    }
}

- (void)resetMicButtonLayout {
    self.micTrailingConstraint.constant = -130.0;
    self.micCenterYConstraint.constant = -8.0;
    [self applyMicButtonSize:50.0 save:NO];
    self.weaponTrailingConstraint.constant = -64.0;
    self.weaponCenterYConstraint.constant = -42.0;
    [self applyWeaponButtonSize:50.0 save:NO];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setFloat:50.0f forKey:@"rl_mic_size"];
    [defaults setFloat:-130.0f forKey:@"rl_mic_trailing"];
    [defaults setFloat:-8.0f forKey:@"rl_mic_center_y"];
    [defaults setFloat:50.0f forKey:@"rl_weapon_size"];
    [defaults setFloat:-64.0f forKey:@"rl_weapon_trailing"];
    [defaults setFloat:-42.0f forKey:@"rl_weapon_center_y"];
    [defaults synchronize];
    [self refreshEditBarForSelectedTarget];
}

- (void)handleMicButtonPan:(UIPanGestureRecognizer *)pan {
    if (!self.micEditMode || !self.hostWindow) return;
    if (self.editSelectedTarget != 0) {
        self.editSelectedTarget = 0;
        [self refreshEditBarForSelectedTarget];
    }
    CGPoint delta = [pan translationInView:self.hostWindow];
    [pan setTranslation:CGPointZero inView:self.hostWindow];

    CGRect safeFrame = self.hostWindow.safeAreaLayoutGuide.layoutFrame;
    CGFloat sz = self.micButtonSize;
    CGFloat nextTrailing = self.micTrailingConstraint.constant + delta.x;
    CGFloat nextCenterY = self.micCenterYConstraint.constant + delta.y;

    CGFloat minTrailing = -(safeFrame.size.width - sz - 6.0);
    CGFloat maxTrailing = -6.0;
    nextTrailing = MAX(minTrailing, MIN(maxTrailing, nextTrailing));

    CGFloat maxHalfY = MAX(0.0, (safeFrame.size.height - sz) * 0.5 - 6.0);
    nextCenterY = MAX(-maxHalfY, MIN(maxHalfY, nextCenterY));

    self.micTrailingConstraint.constant = nextTrailing;
    self.micCenterYConstraint.constant = nextCenterY;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setFloat:(float)nextTrailing forKey:@"rl_mic_trailing"];
        [defaults setFloat:(float)nextCenterY forKey:@"rl_mic_center_y"];
        [defaults synchronize];
    }
}

- (void)handleMicButtonPinch:(UIPinchGestureRecognizer *)pinch {
    if (!self.micEditMode) return;
    if (self.editSelectedTarget != 0) {
        self.editSelectedTarget = 0;
        [self refreshEditBarForSelectedTarget];
    }
    CGFloat scaled = self.micButtonSize * pinch.scale;
    pinch.scale = 1.0;
    [self applyMicButtonSize:scaled save:(pinch.state == UIGestureRecognizerStateEnded)];
}

- (void)handleWeaponButtonPan:(UIPanGestureRecognizer *)pan {
    if (!self.micEditMode || !self.hostWindow) return;
    if (self.editSelectedTarget != 1) {
        self.editSelectedTarget = 1;
        [self refreshEditBarForSelectedTarget];
    }
    CGPoint delta = [pan translationInView:self.hostWindow];
    [pan setTranslation:CGPointZero inView:self.hostWindow];

    CGRect safeFrame = self.hostWindow.safeAreaLayoutGuide.layoutFrame;
    CGFloat sz = self.weaponButtonSize;
    CGFloat nextTrailing = self.weaponTrailingConstraint.constant + delta.x;
    CGFloat nextCenterY = self.weaponCenterYConstraint.constant + delta.y;

    CGFloat minTrailing = -(safeFrame.size.width - sz - 6.0);
    CGFloat maxTrailing = -6.0;
    nextTrailing = MAX(minTrailing, MIN(maxTrailing, nextTrailing));

    CGFloat maxHalfY = MAX(0.0, (safeFrame.size.height - sz) * 0.5 - 6.0);
    nextCenterY = MAX(-maxHalfY, MIN(maxHalfY, nextCenterY));

    self.weaponTrailingConstraint.constant = nextTrailing;
    self.weaponCenterYConstraint.constant = nextCenterY;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setFloat:(float)nextTrailing forKey:@"rl_weapon_trailing"];
        [defaults setFloat:(float)nextCenterY forKey:@"rl_weapon_center_y"];
        [defaults synchronize];
    }
}

- (void)handleWeaponButtonPinch:(UIPinchGestureRecognizer *)pinch {
    if (!self.micEditMode) return;
    if (self.editSelectedTarget != 1) {
        self.editSelectedTarget = 1;
        [self refreshEditBarForSelectedTarget];
    }
    CGFloat scaled = self.weaponButtonSize * pinch.scale;
    pinch.scale = 1.0;
    [self applyWeaponButtonSize:scaled save:(pinch.state == UIGestureRecognizerStateEnded)];
}

- (void)toggleVoiceMic {
    RLTriggerLightHaptic();
    if (self.micEditMode) {
        self.editSelectedTarget = 0;
        [self refreshEditBarForSelectedTarget];
        return;
    }
    auto& voice = zonaapple::SampVoiceIOS::shared();
    if (!voice.isConnected()) {
        [self appendChatText:@"SampVoice is not connected to this server yet." rgba:0xFFAA44FFu];
        [self updateVoiceMicButtonVisual];
        return;
    }
    if (voice.isServerMuted()) {
        [self appendChatText:@"Your microphone is muted by the server." rgba:0xFF5566FFu];
        [self updateVoiceMicButtonVisual];
        return;
    }
    const bool next = !voice.isTalking();
    voice.setTalking(next);
    [self updateVoiceMicButtonVisual];
}

- (void)toggleTopRightCapsuleCollapsed {
    self.topRightCapsuleCollapsed = !self.topRightCapsuleCollapsed;
    for (UIButton *b in self.capsuleCollapsibleButtons) {
        b.hidden = self.topRightCapsuleCollapsed;
    }
    self.topRightCapsuleWidthConstraint.constant = self.topRightCapsuleCollapsed ? 46.0 : 188.0;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *chevCfg = [UIImageSymbolConfiguration configurationWithPointSize:12.0 weight:UIImageSymbolWeightBold];
        NSString *sym = self.topRightCapsuleCollapsed ? @"chevron.right" : @"chevron.left";
        [self.capsuleCollapseButton setImage:[UIImage systemImageNamed:sym withConfiguration:chevCfg] forState:UIControlStateNormal];
    }
    [UIView animateWithDuration:0.20 animations:^{
        [self.hostWindow layoutIfNeeded];
    }];
}

- (void)togglePanel {
    self.panel.hidden = !self.panel.hidden;
    if (!self.panel.hidden) {
        [self.hostWindow bringSubviewToFront:self.panel];
        [self.hostWindow bringSubviewToFront:self.topRightCapsule];
    }
}

- (void)hidePanel {
    self.panel.hidden = YES;
    [self.nicknameField resignFirstResponder];
    [self.serverField resignFirstResponder];
}

- (void)syncData {
    self.syncButton.enabled = NO;
    self.statusLabel.text = @"Checking data manifest...";
    __weak ZonaAppleRuntimeUI *weakSelf = self;
    [self.dataSync syncFromAPI:[NSURL URLWithString:RLLauncherDefaultAPIBase()] progress:^(double progress, NSString *message) {
        weakSelf.progressView.progress = (float)progress;
        weakSelf.statusLabel.text = message;
    } completion:^(BOOL success, NSString *message) {
        weakSelf.syncButton.enabled = YES;
        weakSelf.progressView.progress = success ? 1.0f : weakSelf.progressView.progress;
        weakSelf.statusLabel.text = message;
    }];
}

- (void)updateConnectButtonForRunning:(BOOL)running {
    if (running) {
        [self.connectButton setTitle:@"Disconnect" forState:UIControlStateNormal];
        self.connectButton.backgroundColor = RLHudDanger(0.92);
        [self.connectButton setTitleColor:RLHudInkPrimary() forState:UIControlStateNormal];
        self.connectButton.enabled = YES;
    } else {
        [self.connectButton setTitle:@"Connect" forState:UIControlStateNormal];
        self.connectButton.backgroundColor = RLHudCtaLight();
        [self.connectButton setTitleColor:RLHudInkDark() forState:UIControlStateNormal];
        self.connectButton.enabled = YES;
    }
}

- (void)connectToHost:(NSString *)host port:(NSInteger)port nickname:(NSString *)nick password:(NSString *)password {
    if (!nick.length || nick.length < 3) nick = @"RealLifePlayer";
    if (!host.length) host = RLLauncherResolvedServerHost();
    if (port <= 0 || port > 65535) port = RLLauncherResolvedServerPort();

    self.serverField.text = [NSString stringWithFormat:@"%@:%ld", host, (long)port];
    self.nicknameField.text = nick;
    self.panel.hidden = YES;
    self.statusLabel.text = @"Connecting to SA-MP 0.3.7...";

    __weak ZonaAppleRuntimeUI *weakSelf = self;
    const bool started = _session->start(host.UTF8String, (unsigned short)port, nick.UTF8String, (password ?: @"").UTF8String,
        [weakSelf](const zonaapple::SampStatus& status) {
            NSString *text = [NSString stringWithUTF8String:status.message.c_str()];
            dispatch_async(dispatch_get_main_queue(), ^{
                ZonaAppleRuntimeUI *strongSelf = weakSelf;
                if (!strongSelf) return;
                strongSelf.statusLabel.text = text;
                const bool terminal = status.phase == zonaapple::SampPhase::ConnectionFailed ||
                                      status.phase == zonaapple::SampPhase::ServerFull ||
                                      status.phase == zonaapple::SampPhase::Banned ||
                                      status.phase == zonaapple::SampPhase::InvalidPassword ||
                                      status.phase == zonaapple::SampPhase::Disconnected;
                if (terminal) {
                    [strongSelf hideDialog];
                    [strongSelf closeScoreboard];
                    [strongSelf updateConnectButtonForRunning:NO];
                    // Offline / failed / kicked: go back to the Santa Maria Beach loading scene
                    // instead of leaving CJ standing in the open world.
                    strongSelf.serverCameraTookOver = NO;
                    zonaapple::GTAIOSMappedEngine::shared().applySampLoadingScene();
                } else {
                    [strongSelf updateConnectButtonForRunning:YES];
                }
                if (status.gameplayActive) {
                    strongSelf.statusLabel.text = [NSString stringWithFormat:@"Playing • %d player(s) • %d veh(s)",
                                                   status.remotePlayers, status.vehicles];
                    strongSelf.panel.hidden = YES;
                }
            });
        });

    if (started) {
        [self updateConnectButtonForRunning:YES];
    }
}

- (void)connectOrDisconnect {
    if (_session->running()) {
        self.connectButton.enabled = NO;
        self.statusLabel.text = @"Disconnecting...";
        _session->stop();
        [self hideDialog];
        [self closeScoreboard];
        [self closeChatInput];
        [self updateConnectButtonForRunning:NO];
        self.serverCameraTookOver = NO;
        zonaapple::GTAIOSMappedEngine::shared().applySampLoadingScene();
        self.statusLabel.text = @"Disconnected.";
        return;
    }

    NSString *nick = [self.nicknameField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (nick.length < 3 || nick.length > 24) {
        self.statusLabel.text = @"Nickname must be 3 to 24 characters.";
        return;
    }
    if (![ZonaAppleDataSync isGameDataReady]) {
        self.statusLabel.text = [ZonaAppleDataSync gameDataDiagnostic];
        return;
    }
    [self.serverField resignFirstResponder];
    [self.nicknameField resignFirstResponder];

    NSString *serverText = [self.serverField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *targetHost = RLLauncherDefaultServerHost();
    NSInteger targetPort = RLLauncherDefaultServerPort();
    if (serverText.length > 0) {
        NSArray<NSString *> *parts = [serverText componentsSeparatedByString:@":"];
        if (parts.firstObject.length > 0) targetHost = parts.firstObject;
        if (parts.count >= 2 && parts[1].integerValue > 0 && parts[1].integerValue <= 65535) {
            targetPort = parts[1].integerValue;
        }
        [NSUserDefaults.standardUserDefaults setObject:[NSString stringWithFormat:@"%@:%ld", targetHost, (long)targetPort] forKey:RLPrefServerAddrKey];
    }
    [NSUserDefaults.standardUserDefaults setObject:nick forKey:RLPrefNicknameKey];
    [NSUserDefaults.standardUserDefaults synchronize];

    [self connectToHost:targetHost port:targetPort nickname:nick password:RLLauncherSavedPassword()];
}

#pragma mark - In-Game Chat

- (void)openChatInput {
    self.chatContainer.hidden = NO;
    self.chatInputBar.hidden = NO;
    [self.hostWindow bringSubviewToFront:self.chatInputBar];
    [self.chatInputField becomeFirstResponder];
}

- (void)closeChatInput {
    [self.chatInputField resignFirstResponder];
    self.chatInputBar.hidden = YES;
}

- (void)sendChatInput {
    NSString *trimmed = [self.chatInputField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    self.chatInputField.text = @"";
    [self closeChatInput];
    if (!trimmed.length) return;
    NSString *lower = trimmed.lowercaseString;
    if ([lower isEqualToString:@"/editmic"] || [lower isEqualToString:@"/dragmic"]) {
        [self setVoiceEditMode:!self.micEditMode];
        [self appendChatText:(self.micEditMode
            ? @"[VOICE] Edit mode ON. Drag mic button or use the top size bar, tap Done to save."
            : @"[VOICE] Position & size saved.") rgba:0x55EE88FFu];
        return;
    }
    if ([lower hasPrefix:@"/micsize"] || [lower hasPrefix:@"/voicesize"]) {
        NSString *arg = [lower hasPrefix:@"/voicesize"] ? [trimmed substringFromIndex:10] : [trimmed substringFromIndex:8];
        CGFloat val = [[arg stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] floatValue];
        if (val >= 36.0 && val <= 100.0) {
            [self applyMicButtonSize:val save:YES];
            [self appendChatText:[NSString stringWithFormat:@"[VOICE] Button size set to %.0f pt.", val] rgba:0x55EE88FFu];
        } else {
            [self appendChatText:@"Usage: /micsize <36-100> (e.g. /micsize 60) or /editmic" rgba:0xFFCC44FFu];
        }
        return;
    }
    if (!_session->running()) {
        [self appendChatText:@"Not connected to server. Tap menu icon to reconnect." rgba:0xFFAA44FF];
        return;
    }
    const char *utf8 = trimmed.UTF8String;
    if (utf8 && *utf8) {
        _session->sendChatOrCommand(utf8);
    }
}

- (void)appendChatText:(NSString *)text rgba:(uint32_t)rgba {
    if (!text.length) return;
    UIFont *font = RLChatFont(12.0);
    NSAttributedString *line = RLAttributedSampText(text, RLColorFromRGBA(rgba), font, YES);
    [self.chatLines addObject:line];
    while (self.chatLines.count > kMaxChatLines) {
        [self.chatLines removeObjectAtIndex:0];
    }

    NSMutableAttributedString *combined = [NSMutableAttributedString new];
    NSAttributedString *newline = [[NSAttributedString alloc] initWithString:@"\n"];
    for (NSUInteger idx = 0; idx < self.chatLines.count; ++idx) {
        if (idx > 0) [combined appendAttributedString:newline];
        [combined appendAttributedString:self.chatLines[idx]];
    }
    self.chatTextView.attributedText = combined;
    self.chatContainer.hidden = NO;
    if (combined.length > 0) {
        [self.chatTextView scrollRangeToVisible:NSMakeRange(combined.length - 1, 1)];
    }
}

#pragma mark - In-Game SA-MP Dialogs

- (void)showDialogId:(int16_t)dialogId
               style:(uint8_t)style
               title:(NSString *)title
                info:(NSString *)info
             button1:(NSString *)button1
             button2:(NSString *)button2 {
    if (dialogId < 0) {
        [self hideDialog];
        return;
    }

    self.activeDialogId = dialogId;
    self.activeDialogStyle = style;
    self.selectedDialogRow = 0;
    self.lastTappedRow = -1;
    self.panel.hidden = YES;
    [self closeScoreboard];
    [self closeChatInput];

    self.dialogTitleLabel.attributedText = RLAttributedSampText(
        title.length ? title : @"Real Life Roleplay",
        UIColor.whiteColor,
        RLBrandFont(15.5, UIFontWeightBold),
        NO
    );

    [self.dialogButton1 setTitle:(button1.length ? button1 : @"OK") forState:UIControlStateNormal];
    if (button2.length > 0) {
        [self.dialogButton2 setTitle:button2 forState:UIControlStateNormal];
        self.dialogButton2.hidden = NO;
    } else {
        self.dialogButton2.hidden = YES;
    }

    BOOL isList = (style == 2 || style == 4 || style == 5);
    BOOL isInput = (style == 1 || style == 3);
    BOOL isPassword = (style == 3);

    self.dialogHeaderLabel.hidden = YES;
    self.dialogMessageView.hidden = isList;
    self.dialogTableView.hidden = !isList;
    self.dialogInputField.hidden = !isInput;
    self.dialogInputField.text = @"";
    self.dialogInputField.secureTextEntry = isPassword;
    self.dialogInputField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:(isPassword ? @"Enter password..." : @"Enter text...") attributes:@{
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.60 alpha:1]
    }];

    if (isList) {
        NSString *normalized = [info stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        NSArray<NSString *> *rawLines = [normalized componentsSeparatedByString:@"\n"];
        NSMutableArray<NSString *> *rows = [NSMutableArray array];
        for (NSString *line in rawLines) {
            if (line.length > 0) [rows addObject:line];
        }
        if (style == 5 && rows.count > 0) {
            NSString *header = [rows.firstObject stringByReplacingOccurrencesOfString:@"\t" withString:@"   |   "];
            self.dialogHeaderLabel.attributedText = RLAttributedSampText(
                header,
                [UIColor colorWithRed:0.60 green:0.82 blue:1.0 alpha:1.0],
                RLBrandFont(12, UIFontWeightBold),
                NO
            );
            self.dialogHeaderLabel.hidden = NO;
            [rows removeObjectAtIndex:0];
        }
        self.dialogListRows = rows;
        [self.dialogTableView reloadData];
        if (rows.count > 0) {
            [self.dialogTableView selectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                                              animated:NO
                                        scrollPosition:UITableViewScrollPositionTop];
        }
    } else {
        self.dialogListRows = @[];
        self.dialogMessageView.attributedText = RLAttributedSampText(
            info,
            [UIColor colorWithWhite:0.94 alpha:1.0],
            RLBrandFont(13, UIFontWeightRegular),
            NO
        );
        [self.dialogMessageView setContentOffset:CGPointZero animated:NO];
    }

    self.dialogBackdrop.hidden = NO;
    [self.hostWindow bringSubviewToFront:self.dialogBackdrop];
    if (isInput) {
        [self.dialogInputField becomeFirstResponder];
    }
}

- (void)hideDialog {
    self.activeDialogId = -1;
    self.dialogListRows = @[];
    [self.dialogInputField resignFirstResponder];
    self.dialogBackdrop.hidden = YES;
}

- (void)submitDialogWithButton:(uint8_t)buttonId {
    if (self.activeDialogId < 0) return;

    int16_t dialogId = self.activeDialogId;
    uint8_t style = self.activeDialogStyle;
    int16_t listItem = -1;
    NSString *inputText = @"";

    if (style == 1 || style == 3) {
        inputText = self.dialogInputField.text ?: @"";
    } else if (style == 2 || style == 4 || style == 5) {
        if (self.selectedDialogRow >= 0 && (NSUInteger)self.selectedDialogRow < self.dialogListRows.count) {
            listItem = (int16_t)self.selectedDialogRow;
            NSString *row = self.dialogListRows[self.selectedDialogRow];
            NSString *firstCol = [[row componentsSeparatedByString:@"\t"] firstObject] ?: row;
            inputText = RLStripSampColors(firstCol);
        } else {
            listItem = 0;
        }
    }

    [self hideDialog];
    const char *utf8 = inputText.UTF8String;
    _session->sendDialogResponse(dialogId, buttonId, listItem, utf8 ? utf8 : "");
}

- (void)dialogConfirm { [self submitDialogWithButton:1]; }
- (void)dialogCancel  { [self submitDialogWithButton:0]; }

#pragma mark - UITableView (Dialogs & Scoreboard)

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == self.scoreboardTableView) return (NSInteger)_scoreboardRows.size();
    return (NSInteger)self.dialogListRows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.scoreboardTableView) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RLScoreRow"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RLScoreRow"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightMedium];
        }
        if ((size_t)indexPath.row < _scoreboardRows.size()) {
            const auto& r = _scoreboardRows[(size_t)indexPath.row];
            NSString *name = RLDecodeSampString(r.name);
            cell.backgroundColor = r.isLocal
                ? [UIColor colorWithRed:0.12 green:0.42 blue:0.95 alpha:0.28]
                : UIColor.clearColor;
            cell.textLabel.textColor = r.isLocal ? [UIColor colorWithRed:0.65 green:0.90 blue:1.0 alpha:1.0] : UIColor.whiteColor;
            cell.textLabel.text = [NSString stringWithFormat:@" %3u   %-26s   %6d   %4d ms",
                                   (unsigned)r.id, name.UTF8String, (int)r.score, (int)r.ping];
        }
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"RLDialogRow"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RLDialogRow"];
        cell.backgroundColor = UIColor.clearColor;
        UIView *selectedBg = [UIView new];
        selectedBg.backgroundColor = [UIColor colorWithRed:0.12 green:0.44 blue:0.95 alpha:0.45];
        cell.selectedBackgroundView = selectedBg;
        cell.textLabel.numberOfLines = 1;
    }
    NSString *raw = @"";
    if (indexPath.row >= 0 && (NSUInteger)indexPath.row < self.dialogListRows.count) {
        raw = self.dialogListRows[(NSUInteger)indexPath.row] ?: @"";
    }
    NSString *display = [raw stringByReplacingOccurrencesOfString:@"\t" withString:@"   |   "];
    cell.textLabel.attributedText = RLAttributedSampText(
        display,
        [UIColor colorWithWhite:0.94 alpha:1.0],
        RLBrandFont(13, UIFontWeightMedium),
        NO
    );
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.scoreboardTableView) return;
    if (indexPath.row < 0 || (NSUInteger)indexPath.row >= self.dialogListRows.count) return;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (indexPath.row == self.lastTappedRow && (now - self.lastTapTimestamp) < 0.45) {
        self.selectedDialogRow = indexPath.row;
        [self dialogConfirm];
        return;
    }
    self.selectedDialogRow = indexPath.row;
    self.lastTappedRow = indexPath.row;
    self.lastTapTimestamp = now;
}

@end

#pragma mark - Crash Handler & RockstarMobile Bypass

typedef void (*RLSetDelegateIMP)(id, SEL, id<UIApplicationDelegate>);

static RLSetDelegateIMP gOrigSetDelegate = NULL;
static BOOL gDelegateReplaced = NO;
static char gRLCrashLogPath[1024] = {0};

static NSURL *RLCrashLogURL(void) {
    NSURL *base = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    NSURL *dir = [base URLByAppendingPathComponent:@"ZonaApple" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"last_crash.txt"];
}

static void RLWriteCrashReportText(const char *kind, int sig, void *faultAddr, const char *detail) {
    if (!gRLCrashLogPath[0]) return;
    int fd = open(gRLCrashLogPath, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return;

    char buf[4096];
    int pos = std::snprintf(buf, sizeof(buf),
        "CRASH: %s (sig=%d) fault=%p\nStage: %s\n",
        kind ? kind : "unknown", sig, faultAddr,
        gRLBootStage ? (const char *)gRLBootStage : "?");
    if (detail && *detail && pos > 0 && (size_t)pos < sizeof(buf) - 64) {
        pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, "Detail: %s\n", detail);
    }

    void *frames[16];
    int nframes = backtrace(frames, 16);
    if (pos > 0 && (size_t)pos < sizeof(buf) - 64) {
        pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, "Stack (%d):\n", nframes);
    }
    for (int i = 0; i < nframes && pos > 0 && (size_t)pos < sizeof(buf) - 160; ++i) {
        Dl_info info;
        if (dladdr(frames[i], &info) && info.dli_fname) {
            const char *leaf = std::strrchr(info.dli_fname, '/');
            leaf = leaf ? leaf + 1 : info.dli_fname;
            uintptr_t off = (uintptr_t)frames[i] - (uintptr_t)info.dli_fbase;
            pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos,
                " #%d %s+0x%lx (%s)\n", i, leaf, (unsigned long)off,
                info.dli_sname ? info.dli_sname : "?");
        } else {
            pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, " #%d %p\n", i, frames[i]);
        }
    }

    char filesBuf[1600];
    filesBuf[0] = '\0';
    ZACopyRecentFileLog(filesBuf, sizeof(filesBuf));
    if (filesBuf[0] && pos > 0 && (size_t)pos < sizeof(buf) - 64) {
        pos += std::snprintf(buf + pos, sizeof(buf) - (size_t)pos, "Recent files:\n%s", filesBuf);
    }

    if (pos > 0) {
        if ((size_t)pos > sizeof(buf)) pos = (int)sizeof(buf);
        (void)write(fd, buf, (size_t)pos);
    }
    close(fd);
}

static void RLSignalHandler(int sig, siginfo_t *info, void *uap) {
    (void)uap;
    const char *name = "SIGNAL";
    switch (sig) {
        case SIGSEGV: name = "SIGSEGV"; break;
        case SIGBUS:  name = "SIGBUS"; break;
        case SIGABRT: name = "SIGABRT"; break;
        case SIGILL:  name = "SIGILL"; break;
        case SIGTRAP: name = "SIGTRAP"; break;
        case SIGFPE:  name = "SIGFPE"; break;
    }
    RLWriteCrashReportText(name, sig, info ? info->si_addr : nullptr, nullptr);
    signal(sig, SIG_DFL);
    raise(sig);
}

static void RLUncaughtExceptionHandler(NSException *exception) {
    NSString *msg = [NSString stringWithFormat:@"%@: %@\n%@",
                     exception.name ?: @"NSException",
                     exception.reason ?: @"(no reason)",
                     [[exception.callStackSymbols subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)8, exception.callStackSymbols.count))] componentsJoinedByString:@"\n"]];
    RLWriteCrashReportText("NSException", 0, nullptr, msg.UTF8String);
}

static uintptr_t RLGtasaImageBase(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; ++i) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        const char *slash = std::strrchr(name, '/');
        const char *leaf = slash ? slash + 1 : name;
        if (std::strcmp(leaf, "gtasa") == 0) {
            return (uintptr_t)_dyld_get_image_header(i);
        }
    }
    return count ? (uintptr_t)_dyld_get_image_header(0) : 0;
}

static void RLRockstarNoOp0(id self, SEL _cmd) { (void)self; (void)_cmd; }
static void RLRockstarNoOp1(id self, SEL _cmd, id a) { (void)self; (void)_cmd; (void)a; }
static BOOL RLRockstarInTrial(id self, SEL _cmd) { (void)self; (void)_cmd; return NO; }

static void RLInvokeRockstarStateDone(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        zonaapple::GTAIOSMappedEngine::shared().unblockRockstarBootFlags();
        uintptr_t base = RLGtasaImageBase();
        if (!base) return;
        const uint32_t *prologue = (const uint32_t *)(base + 0x3a3b0);
        if (*prologue == 0xd10243ffu) {
            typedef void (*RLStateCallbackFn)(const char *);
            RLStateCallbackFn cb = (RLStateCallbackFn)(base + 0x3a3b0);
            cb("");
        }
    });
}

extern "C" void RLShowGameText(const char *text, int durationMs) {
    @autoreleasepool {
        NSString *s = text ? [NSString stringWithUTF8String:text] : @"";
        [[ZonaAppleRuntimeUI shared] showGameText:s durationMs:durationMs];
    }
}

extern "C" void RLNotifyServerCameraActive(void) {
    @autoreleasepool {
        [[ZonaAppleRuntimeUI shared] markServerCameraActive];
    }
}

extern "C" void RLPlayAudioStream(const char *url, float x, float y, float z, float radius, bool usePos) {
    (void)x; (void)y; (void)z; (void)radius; (void)usePos;
    if (!url || !*url) return;
    NSString *nsUrl = [NSString stringWithUTF8String:url];
    if (!nsUrl.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        ZonaAppleRuntimeUI *ui = [ZonaAppleRuntimeUI shared];
        if (ui.audioStreamPlayer) {
            [ui.audioStreamPlayer pause];
            ui.audioStreamPlayer = nil;
        }
        NSURL *u = [NSURL URLWithString:nsUrl];
        if (!u) return;
        ui.audioStreamPlayer = [AVPlayer playerWithURL:u];
        ui.audioStreamPlayer.volume = 0.75f;
        [ui.audioStreamPlayer play];
    });
}

extern "C" void RLStopAudioStream(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        ZonaAppleRuntimeUI *ui = [ZonaAppleRuntimeUI shared];
        if (ui.audioStreamPlayer) {
            [ui.audioStreamPlayer pause];
            ui.audioStreamPlayer = nil;
        }
    });
}

static void RLRockstarSetup(id self, SEL _cmd, id a, id b) {
    (void)self; (void)_cmd; (void)a; (void)b;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        RLInvokeRockstarStateDone();
    });
}

static void RLRockstarShowInitial(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    RLInvokeRockstarStateDone();
}

static void RLRockstarShowCloudDisabled(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    uintptr_t base = RLGtasaImageBase();
    if (!base) return;
    const uint32_t *prologue = (const uint32_t *)(base + 0x3abf8);
    if (*prologue == 0xa9be4ff4u) {
        typedef void (*RLCloudCallbackFn)(void);
        RLCloudCallbackFn cb = (RLCloudCallbackFn)(base + 0x3abf8);
        dispatch_async(dispatch_get_main_queue(), ^{ cb(); });
    }
}

static void RLRockstarShowGate(id self, SEL _cmd, int gate) {
    (void)self; (void)_cmd;
    uintptr_t base = RLGtasaImageBase();
    if (!base) return;
    const uint32_t *prologue = (const uint32_t *)(base + 0x3a9ac);
    if (*prologue == 0xd10183ffu) {
        typedef void (*RLGateCallbackFn)(int, bool);
        RLGateCallbackFn cb = (RLGateCallbackFn)(base + 0x3a9ac);
        dispatch_async(dispatch_get_main_queue(), ^{ cb(gate, true); });
    }
}

static void RLInstallRockstarMobileBypass(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SEL setupSel = sel_registerName("rockstarSetup:options:");
        Class targetCls = NSClassFromString(@"_TtC5gtasaP33_96E35FC45676EDB0B02285BAED4CCAB620ImplPlatformServices");
        if (!targetCls || !class_getInstanceMethod(targetCls, setupSel)) {
            targetCls = Nil;
            unsigned int count = 0;
            Class *classes = objc_copyClassList(&count);
            if (classes) {
                for (unsigned int i = 0; i < count; ++i) {
                    const char *cname = class_getName(classes[i]);
                    if (cname && std::strstr(cname, "ImplPlatformServices") != nullptr) {
                        if (class_getInstanceMethod(classes[i], setupSel)) {
                            targetCls = classes[i];
                            break;
                        }
                    }
                }
                free(classes);
            }
        }
        if (!targetCls) return;

        auto replace = [&](const char *selName, IMP imp) {
            Method m = class_getInstanceMethod(targetCls, sel_registerName(selName));
            if (m) method_setImplementation(m, imp);
        };

        replace("rockstarSetup:options:", (IMP)RLRockstarSetup);
        replace("rockstarInTrial", (IMP)RLRockstarInTrial);
        replace("rockstarShowGate:", (IMP)RLRockstarShowGate);
        replace("rockstarShowInitial", (IMP)RLRockstarShowInitial);
        replace("rockstarSignIn", (IMP)RLRockstarShowInitial);
        replace("rockstarSignOut", (IMP)RLRockstarShowInitial);
        replace("rockstarDeleteAccount", (IMP)RLRockstarNoOp0);
        replace("rockstarSetLocalePriority:", (IMP)RLRockstarNoOp1);
        replace("rockstarShowCloudDisabled", (IMP)RLRockstarShowCloudDisabled);
        replace("rockstarRequestReview", (IMP)RLRockstarNoOp0);
    });
}

static void RLInstallCrashHandlers(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURL *url = RLCrashLogURL();
        const char *fsPath = url.fileSystemRepresentation;
        if (fsPath) {
            std::strncpy(gRLCrashLogPath, fsPath, sizeof(gRLCrashLogPath) - 1);
            gRLCrashLogPath[sizeof(gRLCrashLogPath) - 1] = '\0';
        }
        // Install a 64 KB alternate signal stack so stack overflows still write last_crash.txt
        static uint8_t sAltStackMem[65536];
        stack_t ss;
        ss.ss_sp = sAltStackMem;
        ss.ss_size = sizeof(sAltStackMem);
        ss.ss_flags = 0;
        sigaltstack(&ss, nullptr);

        std::set_terminate([]() {
            RLWriteCrashReportText("std::terminate", SIGABRT, nullptr, "Uncaught C++ exception or terminate()");
            std::abort();
        });
        NSSetUncaughtExceptionHandler(&RLUncaughtExceptionHandler);
        struct sigaction sa;
        std::memset(&sa, 0, sizeof(sa));
        sa.sa_sigaction = RLSignalHandler;
        sa.sa_flags = SA_SIGINFO | SA_RESETHAND | SA_ONSTACK;
        const int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGTRAP, SIGFPE };
        for (int s : sigs) sigaction(s, &sa, nullptr);
    });
}

#pragma mark - Pre-Boot Launcher Gate

@interface RLPrebootGate : NSObject <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) UIWindow *gameWindow;
@property(nonatomic, strong) id<UIApplicationDelegate> realDelegate;
@property(nonatomic, weak) UIApplication *capturedApp;
@property(nonatomic, copy) NSDictionary *capturedLaunchOptions;
@property(nonatomic, assign) BOOL gameBooted;
+ (instancetype)shared;
- (void)bootRealGameWithHost:(NSString *)host port:(NSInteger)port nickname:(NSString *)nick password:(NSString *)password;
@end

@implementation RLPrebootGate

+ (instancetype)shared {
    static RLPrebootGate *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [RLPrebootGate new]; });
    return instance;
}

- (UIInterfaceOrientationMask)application:(UIApplication *)application supportedInterfaceOrientationsForWindow:(UIWindow *)window {
    return UIInterfaceOrientationMaskLandscape;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.capturedApp = application;
    self.capturedLaunchOptions = launchOptions;

    RLLauncherViewController *vc = [RLLauncherViewController new];
    vc.crashLogURL = RLCrashLogURL();
    __weak RLPrebootGate *weakSelf = self;
    vc.onPlayRequested = ^(NSString *host, NSInteger port, NSString *nickname, NSString *password) {
        [weakSelf bootRealGameWithHost:host port:port nickname:nickname password:password];
    };

    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.backgroundColor = [UIColor colorWithRed:0.03 green:0.06 blue:0.12 alpha:1.0];
    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)bootRealGameWithHost:(NSString *)host port:(NSInteger)port nickname:(NSString *)nick password:(NSString *)password {
    if (self.gameBooted) return;
    self.gameBooted = YES;

    [[ZonaAppleRuntimeUI shared] prepareAutoConnectHost:host port:port nickname:nick password:password];

    RLInstallCrashHandlers();
    gRLBootStage = "bypassRockstarMobile";
    RLInstallRockstarMobileBypass();
    gRLBootStage = "installLimitAdjuster";
    zonaapple::GTAIOSMappedEngine::shared().installModelLimitAdjusterHooks();
    gRLBootStage = "activateRedirect";
    [ZonaApplePathRedirect activateRedirect];

    id<UIApplicationDelegate> delegate = self.realDelegate;
    UIApplication *app = self.capturedApp ?: UIApplication.sharedApplication;
    NSDictionary *launchOptions = self.capturedLaunchOptions;

    gRLBootStage = "restoreDelegate";
    if (delegate && gOrigSetDelegate) {
        gOrigSetDelegate(app, @selector(setDelegate:), delegate);
    }

    gRLBootStage = "createGameWindow";
    UIWindow *gameWindow = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.gameWindow = gameWindow;
    if ([delegate respondsToSelector:@selector(setWindow:)]) {
        [(id)delegate setWindow:gameWindow];
    }

    gRLBootStage = "loadStoryboard";
    NSString *sbName = NSBundle.mainBundle.infoDictionary[@"ZAOriginalMainStoryboard"];
    if ([sbName isKindOfClass:NSString.class] && sbName.length > 0) {
        UIStoryboard *sb = [UIStoryboard storyboardWithName:sbName bundle:NSBundle.mainBundle];
        UIViewController *initialVC = [sb instantiateInitialViewController];
        gameWindow.rootViewController = initialVC;
        SEL setVCSel = sel_registerName("setViewController:");
        if ([delegate respondsToSelector:setVCSel]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [(id)delegate performSelector:setVCSel withObject:initialVC];
#pragma clang diagnostic pop
        }
        [initialVC loadViewIfNeeded];
    }

    // Mount striped loading overlay on gameWindow BEFORE switching keyWindow so there is ZERO black flash!
    [[ZonaAppleRuntimeUI shared] attachBootLoadingOverlayToWindow:gameWindow];

    gRLBootStage = "makeGameWindowKey";
    UIWindow *oldWindow = self.window;
    self.window = nil;
    [gameWindow makeKeyAndVisible];
    oldWindow.hidden = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        oldWindow.rootViewController = nil;
    });

    gRLBootStage = "willFinishLaunching";
    if ([delegate respondsToSelector:@selector(application:willFinishLaunchingWithOptions:)]) {
        [delegate application:app willFinishLaunchingWithOptions:launchOptions];
    }
    gRLBootStage = "didFinishLaunching";
    if ([delegate respondsToSelector:@selector(application:didFinishLaunchingWithOptions:)]) {
        [delegate application:app didFinishLaunchingWithOptions:launchOptions];
    }

    gRLBootStage = "syncDelegateWindow";
    if ([delegate respondsToSelector:@selector(window)]) {
        UIWindow *delegateWin = [(id)delegate window];
        if (delegateWin && delegateWin != gameWindow) {
            self.gameWindow = delegateWin;
            [delegateWin makeKeyAndVisible];
            [[ZonaAppleRuntimeUI shared] attachBootLoadingOverlayToWindow:delegateWin];
        }
    }

    gRLBootStage = "didBecomeActive";
    if ([delegate respondsToSelector:@selector(applicationDidBecomeActive:)]) {
        [delegate applicationDidBecomeActive:app];
    }

    // Keep self.realDelegate retained for the lifetime of the app (prevents UIKitCore SIGSEGV).
    self.capturedLaunchOptions = nil;

    gRLBootStage = "installRuntimeUI";
    [[ZonaAppleRuntimeUI shared] installWhenReady];
    gRLBootStage = "running";
}

@end

static void RLHookedSetDelegate(id self, SEL _cmd, id<UIApplicationDelegate> delegate) {
    if (!delegate || delegate == [RLPrebootGate shared] || gDelegateReplaced) {
        if (gOrigSetDelegate) gOrigSetDelegate(self, _cmd, delegate);
        return;
    }
    gDelegateReplaced = YES;
    [RLPrebootGate shared].realDelegate = delegate;
    if (gOrigSetDelegate) {
        gOrigSetDelegate(self, _cmd, [RLPrebootGate shared]);
    }
}

static BOOL RLNeedsPrebootLauncherGate(void) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary ?: @{};
    NSString *sb = info[@"ZAOriginalMainStoryboard"];
    if ([sb isKindOfClass:NSString.class] && sb.length > 0) return YES;
    return [info[@"ZASlimIPA"] respondsToSelector:@selector(boolValue)] && [info[@"ZASlimIPA"] boolValue];
}

extern "C" __attribute__((visibility("default"))) const char *zonaapple_runtime_build(void) {
    return "Real Life Roleplay iOS Launcher 2.0 / SA-MP 0.3.7 + W^X Hooks";
}

extern "C" __attribute__((visibility("default"))) int zonaapple_runtime_gameplay_ready(void) {
    return zonaapple::GTAIOSBridge::shared().inspect().gameplayBridgeReady ? 1 : 0;
}

typedef id (*RLDisplayLinkCreateIMP)(id, SEL, id, SEL);
typedef void (*RLSetPreferredFpsIMP)(id, SEL, NSInteger);
static RLDisplayLinkCreateIMP gOrigDisplayLinkCreate = nullptr;
static RLSetPreferredFpsIMP gOrigSetPreferredFps = nullptr;

static void RLApply120FpsToDisplayLink(CADisplayLink *link) {
    if (!link) return;
    const NSInteger maxFps = UIScreen.mainScreen.maximumFramesPerSecond;
    if (maxFps >= 120) {
        if (@available(iOS 15.0, *)) {
            link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
        } else if (gOrigSetPreferredFps) {
            gOrigSetPreferredFps(link, @selector(setPreferredFramesPerSecond:), 120);
        }
    }
}

static id RLHookedDisplayLinkCreate(id self, SEL _cmd, id target, SEL sel) {
    id res = gOrigDisplayLinkCreate ? gOrigDisplayLinkCreate(self, _cmd, target, sel) : nil;
    if ([res isKindOfClass:CADisplayLink.class]) {
        RLApply120FpsToDisplayLink((CADisplayLink *)res);
    }
    return res;
}

static void RLHookedSetPreferredFps(id self, SEL _cmd, NSInteger fps) {
    const NSInteger maxFps = UIScreen.mainScreen.maximumFramesPerSecond;
    if (maxFps >= 120 && fps >= 0) {
        if (@available(iOS 15.0, *)) {
            ((CADisplayLink *)self).preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
        } else if (gOrigSetPreferredFps) {
            gOrigSetPreferredFps(self, _cmd, 120);
        }
        return;
    }
    if (gOrigSetPreferredFps) {
        gOrigSetPreferredFps(self, _cmd, fps);
    }
}

static void RLInstall120FpsDisplayLinkHook(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method mCreate = class_getClassMethod(CADisplayLink.class, @selector(displayLinkWithTarget:selector:));
        if (mCreate) {
            gOrigDisplayLinkCreate = (RLDisplayLinkCreateIMP)method_getImplementation(mCreate);
            method_setImplementation(mCreate, (IMP)RLHookedDisplayLinkCreate);
        }
        Method mFps = class_getInstanceMethod(CADisplayLink.class, @selector(setPreferredFramesPerSecond:));
        if (mFps) {
            gOrigSetPreferredFps = (RLSetPreferredFpsIMP)method_getImplementation(mFps);
            method_setImplementation(mFps, (IMP)RLHookedSetPreferredFps);
        }
    });
}

__attribute__((constructor)) static void ZonaAppleInjectedBootstrap(void) {
    @autoreleasepool {
        RLInstall120FpsDisplayLinkHook();
        if (RLNeedsPrebootLauncherGate()) {
            Method m = class_getInstanceMethod(UIApplication.class, @selector(setDelegate:));
            if (m) {
                gOrigSetDelegate = (RLSetDelegateIMP)method_getImplementation(m);
                method_setImplementation(m, (IMP)RLHookedSetDelegate);
                return;
            }
        }
        RLInstallRockstarMobileBypass();
        [ZonaApplePathRedirect activateRedirect];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[ZonaAppleRuntimeUI shared] installWhenReady];
        });
    }
}
