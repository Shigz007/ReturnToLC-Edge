#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import "RTLCGesture.h"

// LiveContainer exposes its guest state through these NSUserDefaults methods.
// Check availability at runtime to avoid a hard dependency on its internals.
@interface NSUserDefaults (RTLCGuestContext)
+ (NSDictionary *)guestAppInfo;
+ (NSString *)lcGuestAppId;
@end

static BOOL RTLCIsGuestApp(void) {
    if ([NSUserDefaults respondsToSelector:@selector(guestAppInfo)])
        return [NSUserDefaults guestAppInfo] != nil;
    if ([NSUserDefaults respondsToSelector:@selector(lcGuestAppId)])
        return [NSUserDefaults lcGuestAppId].length > 0;
    return NO;
}

static NSString *const RTLCSideKey = @"ReturnToLC.edge.left";
static NSString *const RTLCHeightKey = @"ReturnToLC.edge.fraction";
static NSString *const RTLCReturnURL = @"livecontainer://livecontainer-launch?bundle-name=ui";

static const CGFloat pillWidth = 9, pillHeight = 58, edgeGap = 3;
static const CGFloat hitWidth = 28, hitHeight = 70;
static const UIViewAnimationOptions animationOptions =
    UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState;

static CGFloat bounded(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(MAX(value, low), MAX(low, high));
}

// Observe the same touch as the glass. Use coordinates of the stationary overlay,
// so moving the key underneath the finger never changes the measured distance.
@interface RTLCEdgeTouch : UIGestureRecognizer
@property(nonatomic, weak) UIView *coordinateView;
@property(nonatomic) CGPoint origin;
@property(nonatomic) CGPoint point;
@property(nonatomic) BOOL moved;
@property(nonatomic) NSTimeInterval beganAt;
@property(nonatomic) NSTimeInterval elapsed;
@end

@implementation RTLCEdgeTouch
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.state != UIGestureRecognizerStatePossible || touches.count != 1) {
        self.state = self.state == UIGestureRecognizerStatePossible
            ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    UITouch *touch = touches.anyObject;
    self.beganAt = touch.timestamp;
    self.origin = [touch preciseLocationInView:self.coordinateView];
    self.point = self.origin;
    self.state = UIGestureRecognizerStateBegan;
}
- (void)recordPoint:(UITouch *)touch {
    self.point = [touch preciseLocationInView:self.coordinateView];
    self.elapsed = touch.timestamp - self.beganAt;
    CGFloat dx = self.point.x - self.origin.x, dy = self.point.y - self.origin.y;
    self.moved = RTLCTrackDrag(self.moved, dx, dy);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self recordPoint:touches.anyObject];
    self.state = UIGestureRecognizerStateChanged;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self recordPoint:touches.anyObject];
    self.state = UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.state = UIGestureRecognizerStateCancelled;
}
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (void)reset { [super reset]; self.moved = NO; self.elapsed = 0; }
@end

@interface RTLCEdgeOverlay : UIView <UIGestureRecognizerDelegate>
@property(nonatomic, strong) UIView *carrier;
@property(nonatomic, strong) UIVisualEffectView *glass;
@property(nonatomic, strong) UIView *edgeHighlight;
@property(nonatomic) BOOL leading;
@property(nonatomic) CGFloat fraction;
@property(nonatomic) BOOL tracking;
@property(nonatomic) BOOL holdFired;
@property(nonatomic, strong) UIImpactFeedbackGenerator *holdFeedback;
@property(nonatomic) CGPoint startCenter;
@property(nonatomic) NSTimeInterval nextOpenTime;
- (void)wake;
@end

@implementation RTLCEdgeOverlay
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = @"返回 LiveContainer";
    self.accessibilityHint = @"轻点返回，长按后拖动可换边或调整高度";

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    _leading = [defaults boolForKey:RTLCSideKey];
    double saved = [defaults objectForKey:RTLCHeightKey] ? [defaults doubleForKey:RTLCHeightKey] : 0.6;
    _fraction = isfinite(saved) ? bounded(saved, 0, 1) : 0.6;

    _carrier = [[UIView alloc] initWithFrame:CGRectMake(0, 0, pillWidth, pillHeight)];
    _carrier.layer.shadowColor = UIColor.blackColor.CGColor;
    _carrier.layer.shadowRadius = 2.5;
    _carrier.layer.shadowOpacity = 0.22;
    _carrier.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_carrier.bounds
                                                            cornerRadius:pillWidth / 2].CGPath;
    [self addSubview:_carrier];

    if (@available(iOS 26.0, *)) {
        UIGlassEffect *material = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        material.interactive = YES;
        _glass = [[UIVisualEffectView alloc] initWithEffect:material];
        _glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
    } else {
        _glass = [[UIVisualEffectView alloc] initWithEffect:
                  [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
        _glass.layer.cornerRadius = pillWidth / 2;
        _glass.clipsToBounds = YES;
    }
    _glass.frame = _carrier.bounds;
    if (@available(iOS 17.5, *)) {
        _holdFeedback = [UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleRigid
                                                                      forView:_glass];
    } else {
        _holdFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid];
    }
    [_carrier addSubview:_glass];
    // Idle feedback affects only this narrow contour. Keep UIKit's backdrop
    // and all of its ancestors fully opaque in alpha throughout the animation.
    _edgeHighlight = [[UIView alloc] initWithFrame:_glass.bounds];
    _edgeHighlight.userInteractionEnabled = NO;
    _edgeHighlight.layer.cornerRadius = pillWidth / 2;
    _edgeHighlight.layer.borderWidth = 0.5;
    _edgeHighlight.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.26].CGColor;
    [_glass.contentView addSubview:_edgeHighlight];

    RTLCEdgeTouch *touch = [[RTLCEdgeTouch alloc] initWithTarget:self action:@selector(onTouch:)];
    touch.coordinateView = self;
    touch.delegate = self;
    touch.cancelsTouchesInView = NO;
    touch.delaysTouchesBegan = NO;
    touch.delaysTouchesEnded = NO;
    [_glass addGestureRecognizer:touch];
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return other.view == self.glass || [other.view isDescendantOfView:self.glass];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self wake];
    else {
        [NSObject cancelPreviousPerformRequestsWithTarget:self];
        self.tracking = NO;
    }
}
- (CGRect)movementArea {
    CGRect area = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
    CGFloat insetX = MIN(edgeGap + pillWidth / 2, MAX(0, area.size.width / 2));
    CGFloat insetY = MIN(hitHeight / 2, MAX(0, area.size.height / 2));
    return CGRectInset(area, insetX, insetY);
}
- (CGPoint)parkedCenter {
    CGRect area = [self movementArea];
    return CGPointMake(self.leading ? CGRectGetMinX(area) : CGRectGetMaxX(area),
                       CGRectGetMinY(area) + self.fraction * area.size.height);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.tracking) self.carrier.center = [self parkedCenter];
    self.carrier.layer.shadowOffset = CGSizeMake(self.leading ? 1 : -1, 0);
}
- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}
- (CGRect)targetAround:(CGPoint)center {
    CGFloat offset = self.leading ? edgeGap + pillWidth / 2 : hitWidth - edgeGap - pillWidth / 2;
    return CGRectMake(center.x - offset, center.y - hitHeight / 2, hitWidth, hitHeight);
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    CALayer *presentation = self.carrier.layer.presentationLayer;
    CGPoint center = presentation ? presentation.position : self.carrier.center;
    if (!CGRectContainsPoint([self targetAround:center], point)) return nil;
    // Route the extended hit area through the real glass responder as well.
    CGPoint local = [self.glass convertPoint:point fromView:self];
    return [self.glass hitTest:local withEvent:event] ?: self.glass;
}
- (CGRect)accessibilityFrame {
    return UIAccessibilityConvertFrameToScreenCoordinates([self targetAround:self.carrier.center], self);
}
- (BOOL)accessibilityActivate { [self returnToLC]; return YES; }

- (void)wake {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(rest) object:nil];
    [UIView animateWithDuration:0.15 delay:0 options:animationOptions animations:^{
        self.edgeHighlight.alpha = 1;
    } completion:nil];
    if (!self.tracking) [self performSelector:@selector(rest) withObject:nil afterDelay:3];
}
- (void)rest {
    if (self.tracking || UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning()
        || UIAccessibilityIsReduceTransparencyEnabled() || UIAccessibilityDarkerSystemColorsEnabled()) return;
    [UIView animateWithDuration:0.6 delay:0 options:animationOptions animations:^{
        self.edgeHighlight.alpha = 0.15;
    } completion:nil];
}
- (void)pressIn {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.12 delay:0 options:animationOptions | UIViewAnimationOptionCurveEaseOut animations:^{
        self.carrier.transform = CGAffineTransformMakeScale(1.20, 0.94);
    } completion:nil];
}
- (void)fireHoldFeedback {
    if (!self.tracking || self.holdFired || !self.window) return;
    self.holdFired = YES;
    [self.holdFeedback impactOccurred];
}
- (void)settle {
    void (^layout)(void) = ^{
        self.carrier.transform = CGAffineTransformIdentity;
        self.carrier.center = [self parkedCenter];
        self.carrier.layer.shadowOffset = CGSizeMake(self.leading ? 1 : -1, 0);
    };
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:layout];
    else [UIView animateWithDuration:0.36 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
                             options:animationOptions animations:layout completion:nil];
    [self wake];
}
- (void)onTouch:(RTLCEdgeTouch *)touch {
    if (touch.state == UIGestureRecognizerStateBegan) {
        self.tracking = YES;
        self.holdFired = NO;
        [self.holdFeedback prepare];
        [self performSelector:@selector(fireHoldFeedback) withObject:nil afterDelay:RTLCHoldDuration
                      inModes:@[NSRunLoopCommonModes]];
        // Interrupt a previous snap at the position that was actually tapped.
        CALayer *shown = self.carrier.layer.presentationLayer;
        if (shown) {
            CGPoint point = shown.position;
            [self.carrier.layer removeAnimationForKey:@"position"];
            self.carrier.center = point;
        }
        self.startCenter = self.carrier.center;
        [self wake];
        [self pressIn];
        return;
    }
    if (!self.tracking) return;
    BOOL ended = touch.state == UIGestureRecognizerStateEnded;
    if (touch.moved || touch.state != UIGestureRecognizerStateChanged)
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fireHoldFeedback) object:nil];
    if (RTLCShouldMove(touch.moved, self.holdFired) && (ended || touch.state == UIGestureRecognizerStateChanged)) {
        CGRect area = [self movementArea];
        CGFloat dx = touch.point.x - touch.origin.x, dy = touch.point.y - touch.origin.y;
        CGFloat scale = RTLCDragScale(dx, dy);
        CGPoint center = CGPointMake(
            bounded(self.startCenter.x + dx * scale, CGRectGetMinX(area), CGRectGetMaxX(area)),
            bounded(self.startCenter.y + dy * scale, CGRectGetMinY(area), CGRectGetMaxY(area)));
        [UIView performWithoutAnimation:^{ self.carrier.center = center; }];
    }
    if (touch.state == UIGestureRecognizerStateChanged) return;
    BOOL inside = CGRectContainsPoint([self targetAround:self.startCenter], touch.point);
    BOOL elapsedHold = touch.elapsed >= RTLCHoldDuration;
    RTLCReleaseAction action = RTLCClassifyRelease(ended, touch.moved, inside, self.holdFired, elapsedHold);
    if (action == RTLCReleaseHold) [self fireHoldFeedback];
    self.tracking = NO;
    if (action == RTLCReleaseDock) {
        CGRect area = [self movementArea];
        self.leading = self.carrier.center.x < CGRectGetMidX(area);
        if (area.size.height > 0)
            self.fraction = bounded((self.carrier.center.y - CGRectGetMinY(area)) / area.size.height, 0, 1);
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setBool:self.leading forKey:RTLCSideKey];
        [defaults setDouble:self.fraction forKey:RTLCHeightKey];
    }
    [self settle];
    if (action == RTLCReleaseActivate) [self returnToLC];
}
- (void)returnToLC {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now < self.nextOpenTime || !self.window || !RTLCIsGuestApp()) return;
    self.nextOpenTime = now + 1;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:RTLCReturnURL] options:@{}
                          completionHandler:^(BOOL accepted) {
        if (accepted) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *presenter = self.window.rootViewController;
            while (presenter.presentedViewController) presenter = presenter.presentedViewController;
            if (!presenter.viewIfLoaded.window || presenter.isBeingDismissed) return;
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法返回 LiveContainer"
                message:@"当前 App 没能打开 LiveContainer 的返回链接。" preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [presenter presentViewController:alert animated:YES completion:nil];
        });
    }];
}
@end

// Render in the guest's own window, where the system can sample the content
// directly under the key. A separate transparent window can lose that backdrop.
static char overlayKey;
static BOOL isCandidate(UIWindow *window) {
    return window && !window.hidden && window.alpha > 0.01 && window.rootViewController
        && window.windowLevel == UIWindowLevelNormal;
}
// Layer z-order is visual only. Give the overlay first refusal for touches
// inside its own hit area, preserving the normal window routing everywhere else.
static UIView *(*RTLCOriginalWindowHitTest)(UIWindow *, SEL, CGPoint, UIEvent *);

static UIView *RTLCWindowHitTest(UIWindow *window, SEL selector, CGPoint point, UIEvent *event) {
    RTLCEdgeOverlay *overlay = objc_getAssociatedObject(window, &overlayKey);
    if (overlay && overlay.superview == window && event && event.type == UIEventTypeTouches
        && isCandidate(window) && window.userInteractionEnabled
        && (!window.windowScene || window.windowScene.activationState == UISceneActivationStateForegroundActive)
        && CGRectContainsPoint(window.bounds, point)) {
        CGPoint local = [overlay convertPoint:point fromView:window];
        UIView *hit = [overlay hitTest:local withEvent:event];
        if (hit) return hit;
    }
    return RTLCOriginalWindowHitTest(window, selector, point, event);
}

static void RTLCInstallWindowHitTest(void) {
    Class cls = UIWindow.class;
    SEL selector = @selector(hitTest:withEvent:);
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    RTLCOriginalWindowHitTest = (UIView *(*)(UIWindow *, SEL, CGPoint, UIEvent *))method_getImplementation(method);
    class_replaceMethod(cls, selector, (IMP)RTLCWindowHitTest, method_getTypeEncoding(method));
}

static void refreshWindow(UIWindow *window, BOOL selected) {
    RTLCEdgeOverlay *overlay = objc_getAssociatedObject(window, &overlayKey);
    if (!selected) {
        if (overlay) {
            [overlay removeFromSuperview];
            objc_setAssociatedObject(window, &overlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!overlay) {
        overlay = [[RTLCEdgeOverlay alloc] initWithFrame:window.bounds];
        // Keep the guest overlay above ordinary sibling layers in the same window.
        overlay.layer.zPosition = 1000;
        objc_setAssociatedObject(window, &overlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (overlay.superview != window) [window addSubview:overlay];
    else [window bringSubviewToFront:overlay];
    [overlay setNeedsLayout];
}
static void refresh(void) {
    UIApplication *app = UIApplication.sharedApplication;
    BOOL isGuest = RTLCIsGuestApp();
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive)
            continue;
        NSArray<UIWindow *> *windows = ((UIWindowScene *)scene).windows;
        UIWindow *chosen = nil;
        for (UIWindow *window in windows.reverseObjectEnumerator) {
            if (!isCandidate(window)) continue;
            if (!chosen || window.isKeyWindow) chosen = window;
            if (window.isKeyWindow) break;
        }
        for (UIWindow *window in windows) refreshWindow(window, isGuest && window == chosen);
    }
    if ([app.delegate respondsToSelector:@selector(window)]) {
        UIWindow *legacyWindow = app.delegate.window;
        if (legacyWindow && !legacyWindow.windowScene) refreshWindow(legacyWindow, isGuest && isCandidate(legacyWindow));
    }
}
static void scheduleRefresh(void) {
    static BOOL pending;
    if (pending) return;
    pending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ pending = NO; refresh(); });
}

__attribute__((constructor)) static void RTLCStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        // The launcher can load global tweaks too (LCLoadTweaksToSelf).
        // Guest state is populated before TweakLoader runs in a guest process.
        if (!RTLCIsGuestApp()) return;
        RTLCInstallWindowHitTest();
        NSNotificationCenter *notifications = NSNotificationCenter.defaultCenter;
        for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification,
             UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeHiddenNotification, UIWindowDidBecomeKeyNotification]) {
            [notifications addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                   usingBlock:^(NSNotification *note) { scheduleRefresh(); }];
        }
        scheduleRefresh();
    });
}
