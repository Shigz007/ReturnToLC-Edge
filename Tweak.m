#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <dlfcn.h>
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

// Only select shadow styling; never change the effective SDK or glass effect.
static BOOL RTLCUsesGlassShadowStyling(void) {
    if (@available(iOS 26.0, *)) {
        typedef uint32_t (*SDKVersionFn)(void);
        SDKVersionFn programSDK = (SDKVersionFn)dlsym(RTLD_DEFAULT, "dyld_get_program_sdk_version");
        uint32_t major = programSDK ? programSDK() >> 16 : 0;
        if (major && major < 26) return NO;
        if (major < 27 && [[NSBundle.mainBundle objectForInfoDictionaryKey:@"UIDesignRequiresCompatibility"] boolValue])
            return NO;
        return YES;
    }
    return NO;
}

#import "RTLCAppearance.h"

static NSString *DText(NSString *zh, NSString *en) {
    NSString *lang = NSLocale.preferredLanguages.firstObject;
    return [lang hasPrefix:@"zh"] ? zh : en;
}

static NSString *RTLCGuestID(void) {
    NSString *guest = [NSUserDefaults respondsToSelector:@selector(lcGuestAppId)]
        ? [NSUserDefaults lcGuestAppId] : nil;
    return guest.length ? guest : NSBundle.mainBundle.bundleIdentifier;
}

static NSString *RTLCKey(NSString *name) {
    return [NSString stringWithFormat:@"ReturnToLC.edge.%@.%@", RTLCGuestID(), name];
}

static void RTLCMigratePreferences(NSUserDefaults *defaults) {
    NSString *marker = RTLCKey(@"migrated");
    if ([defaults boolForKey:marker]) return;
    NSDictionary *original = @{@"left": @"ReturnToLC.edge.left", @"dock": @"ReturnToLC.edge.dockFraction"};
    for (NSString *name in @[@"left", @"dock", @"appearance"]) {
        NSString *key = RTLCKey(name);
        if ([defaults objectForKey:key]) continue;
        NSString *beta = [NSString stringWithFormat:@"io.decmoe47.DriftLC.%@.%@", RTLCGuestID(), name];
        id value = [defaults objectForKey:beta];
        if (!value && original[name]) value = [defaults objectForKey:original[name]];
        if (value) [defaults setObject:value forKey:key];
    }
    [defaults setBool:YES forKey:marker];
}

// Remain possible until the last finger lifts. Never claim an event.
@interface RTLCObserver : UIGestureRecognizer
@property(nonatomic, copy) void (^activity)(BOOL);
@property(nonatomic) NSUInteger fingers;
@end
@implementation RTLCObserver
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)g { return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)g { return NO; }
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    self.fingers += t.count;
    self.activity(YES);
}
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    self.fingers -= MIN(self.fingers, t.count);
    if (!self.fingers) {
        self.activity(NO);
        self.state = UIGestureRecognizerStateFailed;
    }
}
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
    [self touchesEnded:t withEvent:e];
}
- (void)reset {
    [super reset];
    if (self.fingers) self.activity(NO);
    self.fingers = 0;
}
@end

@interface RTLCField : UITextField
@end
@implementation RTLCField
- (BOOL)canBecomeFirstResponder { return NO; }
@end

static UIVisualEffectView *DMaterial(void) {
    if (@available(iOS 26.0, *)) {
        UIGlassEffect *effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        effect.interactive = YES;
        UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:effect];
        view.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
        return view;
    }
    UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
    view.clipsToBounds = YES;
    return view;
}
#define RTLCSideKey RTLCKey(@"left")
#define RTLCHeightKey RTLCKey(@"dock")
static NSString *const RTLCReturnURL = @"livecontainer://livecontainer-launch?bundle-name=ui";

static const CGFloat pillWidth = 9, pillHeight = 58, edgeGap = 3;
static const CGFloat hitWidth = 32, hitHeight = 76;
static const UIViewAnimationOptions animationOptions =
    UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState;

static CGFloat bounded(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(MAX(value, low), MAX(low, high));
}

// Track the stationary overlay independently of the visual and its opacity,
// so moving the key underneath the finger never changes the measured distance.
@interface RTLCEdgeTouch : UIGestureRecognizer
@property(nonatomic, weak) UIView *coordinateView;
@property(nonatomic) RTLCGesture input;
- (BOOL)unlock;
@end

@implementation RTLCEdgeTouch
- (BOOL)unlock {
    return RTLCUnlock(&_input, _input.start + RTLCHoldDuration);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.state != UIGestureRecognizerStatePossible || touches.count != 1) {
        self.state = self.state == UIGestureRecognizerStatePossible
            ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    UITouch *touch = touches.anyObject;
    CGPoint p = [touch preciseLocationInView:self.coordinateView];
    _input = RTLCBegin(p.x, p.y, touch.timestamp);
    self.state = UIGestureRecognizerStateBegan;
}
- (void)recordPoint:(UITouch *)touch {
    CGPoint p = [touch preciseLocationInView:self.coordinateView];
    RTLCSample(&_input, p.x, p.y, touch.timestamp);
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

@end

static BOOL isActiveWindow(UIWindow *window) {
    if (!window || window.hidden || window.alpha <= 0.01 || !window.userInteractionEnabled) return NO;
    return window.windowScene ? window.windowScene.activationState == UISceneActivationStateForegroundActive
                              : UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

static char RTLCGeometryContext;
@interface RTLCEdgeOverlay : UIView <UIGestureRecognizerDelegate>
@property(nonatomic, weak) UIWindowScene *observedScene;
@property(nonatomic) BOOL observingDevice;
@property(nonatomic) NSUInteger geometryGeneration;
@property(nonatomic, strong) UIView *carrier;
@property(nonatomic, strong) UIVisualEffectView *glass;
@property(nonatomic, strong) UIView *edgeHighlight;
@property(nonatomic) BOOL leading;
@property(nonatomic) CGFloat fraction;
@property(nonatomic) BOOL pendingTap, protect, down;
@property(nonatomic, strong) RTLCObserver *observer;
@property(nonatomic, strong) RTLCField *field;
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, weak) UIStackView *bodyStack;
@property(nonatomic, weak) UIStackView *samples;
@property(nonatomic, weak) NSLayoutConstraint *cardWidth;
@property(nonatomic, strong) NSLayoutConstraint *previewHeight;
@property(nonatomic, strong) NSLayoutConstraint *previewWidth;
@property(nonatomic) BOOL tracking;
@property(nonatomic) BOOL holdFired;
@property(nonatomic, strong) UIImpactFeedbackGenerator *holdFeedback;
@property(nonatomic) CGPoint startCenter;
@property(nonatomic, strong) RTLCEdgeTouch *touch;
@property(nonatomic) CGRect previousArea;
@property(nonatomic) BOOL suspended;
@property(nonatomic) BOOL opening;
@property(nonatomic) NSUInteger requestID;
@property(nonatomic, weak) UIAlertController *failureAlert;
@property(nonatomic) NSTimeInterval nextOpenTime;
- (void)suspend;
- (void)resume;
- (void)cancelInteraction;
- (void)returnToLC;
- (void)wake;
@end

@implementation RTLCEdgeOverlay { double _values[4]; }
- (void)loadAppearance {
    NSDictionary *prefs = [NSUserDefaults.standardUserDefaults dictionaryForKey:RTLCKey(@"appearance")];
    for (int i = 0; i < 4; i++) {
        NSNumber *n = prefs[@(i).stringValue];
        _values[i] = RTLCValue(i, [n isKindOfClass:NSNumber.class] ? n.doubleValue : NAN);
    }
    self.protect = ![prefs[@"disabled"] boolValue];
}

- (void)saveAppearance {
    NSMutableDictionary *prefs = [@{@"disabled":@(!self.protect)} mutableCopy];
    for (int i = 0; i < 4; i++) prefs[@(i).stringValue] = @(_values[i]);
    [NSUserDefaults.standardUserDefaults setObject:prefs forKey:RTLCKey(@"appearance")];
}

- (CGFloat)targetHeight { return MAX(hitHeight, pillHeight * _values[0] + 12); }

- (void)plain {
    [self.carrier addSubview:self.glass];
    [self.field removeFromSuperview];
    self.field = nil;
    self.glass.frame = self.carrier.bounds;
    self.carrier.layer.shadowOpacity = RTLCUsesGlassShadowStyling() ? 0 : .22;
}

- (void)renderPill {
    CGRect box = CGRectMake(0, 0, pillWidth * _values[0], pillHeight * _values[0]);
    self.carrier.bounds = box;
    CGFloat radius = box.size.width / 2;
    self.carrier.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:radius].CGPath;
    self.edgeHighlight.frame = box;
    self.edgeHighlight.layer.cornerRadius = radius;
    if (@available(iOS 26.0, *)) {} else self.glass.layer.cornerRadius = radius;
    if (!self.protect || !self.window) { [self plain]; return; }
    @try {
        if (!self.field) {
            RTLCField *field = [[RTLCField alloc] initWithFrame:box];
            field.userInteractionEnabled = NO;
            field.accessibilityElementsHidden = YES;
            field.backgroundColor = UIColor.clearColor;
            field.opaque = NO;
            field.secureTextEntry = YES;
            self.field = field;
            [self.carrier addSubview:field];
        }
        self.field.frame = box;
        [self.field setNeedsLayout];
        [self.field layoutIfNeeded];
        for (UIView *canvas in self.field.subviews) {
            if (![NSStringFromClass(canvas.class) hasSuffix:@"TextLayoutCanvasView"] ||
                canvas.hidden || canvas.alpha < .99 || !self.field.isSecureTextEntry ||
                CGRectIsEmpty(canvas.bounds)) continue;
            CGRect local = [canvas convertRect:box fromView:self.carrier];
            if (!CGRectContainsRect(CGRectInset(canvas.bounds, -1, -1), local)) continue;
            canvas.backgroundColor = UIColor.clearColor;
            canvas.opaque = NO;
            if (self.glass.superview != canvas) [canvas addSubview:self.glass];
            self.glass.frame = local;
            self.carrier.layer.shadowOpacity = 0;
            return;
        }
    } @catch (NSException *exception) {
        // UIKit's private view hierarchy is optional.
    }
    [self plain];
}

- (void)single {
    self.pendingTap = NO;
    [self returnToLC];
}

- (void)closePanel {
    self.previewHeight = nil;
    self.previewWidth = nil;
    [self.panel removeFromSuperview];
    self.panel = nil;
    self.isAccessibilityElement = YES;
    [self wake];
}

- (UILabel *)label:(NSString *)text {
    UILabel *label = [UILabel new];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    label.numberOfLines = 0;
    label.text = text;
    return label;
}

- (void)refreshPanel {
    NSArray *names = @[DText(@"按钮大小", @"Size"), DText(@"活跃透明度", @"Active opacity"),
        DText(@"静止透明度", @"Idle opacity"), DText(@"自动淡出等待时间", @"Idle delay")];
    for (int i = 0; i < 4; i++) {
        UISlider *slider = (id)[self.panel viewWithTag:100+i];
        if (!slider.tracking) slider.value = _values[i];
        slider.accessibilityLabel = names[i];
        UILabel *label = (id)[self.panel viewWithTag:200+i];
        NSString *value = i == 3 ? [NSString stringWithFormat:@"%.1f s", _values[i]]
                                 : [NSString stringWithFormat:@"%.0f%%", 100*_values[i]];
        label.text = [NSString stringWithFormat:@"%@    %@", names[i], value];
        slider.accessibilityValue = value;
    }
    for (int i = 1; i <= 2; i++) {
        UIView *sample = [self.panel viewWithTag:300+i];
        CGFloat width = pillWidth * _values[0];
        sample.bounds = CGRectMake(0, 0, width, pillHeight * _values[0]);
        sample.alpha = _values[i];
        if (@available(iOS 26.0, *)) {} else sample.layer.cornerRadius = width/2;
    }
    [(UISwitch *)[self.panel viewWithTag:400] setOn:self.protect];
    [self.panel viewWithTag:401].hidden = !self.protect || self.field != nil;
    [self wake];
}

- (void)adjust:(UIControl *)sender {
    if (sender.tag == 400) self.protect = ((UISwitch *)sender).on;
    else {
        int i = (int)sender.tag - 100;
        _values[i] = RTLCValue(i, ((UISlider *)sender).value);
    }
    if (sender.tag == 100 || sender.tag == 400) {
        [self renderPill];
        [self setNeedsLayout];
    }
    [self saveAppearance];
    [self refreshPanel];
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}

- (void)askReset {
    UIView *row = [self.panel viewWithTag:500];
    row.hidden = !row.hidden;
}
- (void)resetDefaults {
    for (int i = 0; i < 4; i++) _values[i] = ranges[i].initial;
    self.protect = YES;
    self.leading = NO;
    self.fraction = .6;
    [NSUserDefaults.standardUserDefaults removeObjectForKey:RTLCSideKey];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:RTLCHeightKey];
    [self saveAppearance];
    [self renderPill];
    [self setNeedsLayout];
    [self refreshPanel];
    [self askReset];
}
- (void)layoutPanel {
    if (!self.panel) return;
    CGRect safe = self.safeAreaLayoutGuide.layoutFrame;
    BOOL wide = safe.size.width >= 480 && safe.size.width > safe.size.height;
    if (wide ? self.previewWidth.active : self.previewHeight.active) return;
    self.cardWidth.constant = wide ? 650 : 410;
    // The cross-axis fills the body. Never carry the portrait row height into landscape.
    self.previewHeight.active = NO;
    self.previewWidth.active = NO;
    self.bodyStack.axis = wide ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical;
    self.samples.axis = wide ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    self.previewHeight.active = !wide;
    self.previewWidth.active = wide;
}
- (void)showPanel {
    if (self.panel || self.suspended) return;
    self.isAccessibilityElement = NO;
    self.panel = [[UIView alloc] initWithFrame:self.bounds];
    self.panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.panel.accessibilityViewIsModal = YES;
    self.panel.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:.26];
    [self addSubview:self.panel];
    UIVisualEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
    if (@available(iOS 26.0, *)) effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    UIVisualEffectView *card = [[UIVisualEffectView alloc] initWithEffect:effect];
    card.layer.cornerRadius = 26;
    card.clipsToBounds = YES;
    [self.panel addSubview:card];
    UILabel *title = [self label:@"ReturnToLC Edge"];
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    UIButton *done = [self button:DText(@"完成", @"Done") action:@selector(closePanel)];
    done.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
    [done.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    [done setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    [done setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[title, done]];
    header.spacing = 8;
    [header.heightAnchor constraintEqualToConstant:44].active = YES;
    [card.contentView addSubview:header];
    UIScrollView *scroll = [UIScrollView new];
    UIStackView *preview = [UIStackView new];
    UIStackView *body = [[UIStackView alloc] initWithArrangedSubviews:@[preview, scroll]];
    body.spacing = 12;
    [card.contentView addSubview:body];
    self.bodyStack = body;
    self.samples = preview;
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    [scroll addSubview:stack];
    for (UIView *view in @[card, header, body, stack]) view.translatesAutoresizingMaskIntoConstraints = NO;
    UILayoutGuide *safe = self.panel.safeAreaLayoutGuide;
    NSLayoutConstraint *width = [card.widthAnchor constraintEqualToConstant:410];
    width.priority = 999;
    self.cardWidth = width;
    // Fit the controls until the safe area runs out, then scroll instead of compressing them.
    NSLayoutConstraint *fit = [scroll.frameLayoutGuide.heightAnchor constraintEqualToAnchor:stack.heightAnchor];
    fit.priority = UILayoutPriorityDefaultHigh - 1;
    [NSLayoutConstraint activateConstraints:@[width, fit,
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-20],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor constant:-16],
        [header.topAnchor constraintEqualToAnchor:card.topAnchor constant:6],
        [header.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20],
        [header.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20],
        [body.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [body.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12],
        [body.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor]
    ]];
    preview.distribution = UIStackViewDistributionFillEqually;
    preview.spacing = 8;
    self.previewWidth = [preview.widthAnchor constraintEqualToConstant:132];
    self.previewHeight = [preview.heightAnchor constraintEqualToConstant:106];
    [self layoutPanel];
    for (int i = 1; i <= 2; i++) {
        UIView *tile = [[UIView alloc] initWithFrame:CGRectMake(0,0,120,106)];
        tile.backgroundColor = i == 1 ? UIColor.systemIndigoColor : UIColor.systemTealColor;
        tile.layer.cornerRadius = 16;
        UILabel *caption = [self label:i == 1 ? DText(@"活跃", @"Active") : DText(@"静止", @"Idle")];
        caption.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        caption.textColor = UIColor.whiteColor;
        caption.frame = CGRectMake(12, 30, 80, 46);
        [tile addSubview:caption];
        UIView *sample = DMaterial();
        sample.tag = 300+i;
        sample.center = CGPointMake(100,53);
        sample.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        [tile addSubview:sample];
        [preview addArrangedSubview:tile];
    }

    for (int i = 0; i < 4; i++) {
        UILabel *label = [self label:@""];
        label.tag = 200+i;
        [stack addArrangedSubview:label];
        UISlider *slider = [UISlider new];
        slider.tag = 100+i;
        slider.minimumValue = ranges[i].min;
        slider.maximumValue = ranges[i].max;
        [slider addTarget:self action:@selector(adjust:) forControlEvents:UIControlEventValueChanged];
        [stack addArrangedSubview:slider];
    }
    UISwitch *toggle = [UISwitch new];
    toggle.tag = 400;
    [toggle addTarget:self action:@selector(adjust:) forControlEvents:UIControlEventValueChanged];
    toggle.accessibilityLabel = DText(@"截屏时隐藏悬浮按钮（实验性）", @"Hide button in screenshots (experimental)");
    UILabel *toggleTitle = [self label:toggle.accessibilityLabel];
    [toggleTitle setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [toggle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[toggleTitle, toggle]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    // Leave room for the switch thumb beyond its alignment rect inside the scroll view.
    row.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(4, 0, 4, 12);
    row.layoutMarginsRelativeArrangement = YES;
    [stack addArrangedSubview:row];
    UILabel *fallback = [self label:DText(@"保护不可用，已恢复普通显示", @"Protection unavailable. Using normal mode.")];
    fallback.tag = 401;
    [stack addArrangedSubview:fallback];
    [stack addArrangedSubview:[self label:DText(@"此功能使用非官方的 iOS 安全渲染机制，属于实验性功能，可能因系统版本、宿主 App 或 LiveContainer 环境不同而失效，也可能影响 Liquid Glass 显示效果。遇到异常时请关闭此功能。", @"This experimental feature uses an unofficial iOS secure rendering mechanism. It may fail depending on the OS version, host app or LiveContainer environment, and may affect Liquid Glass. Turn it off if you notice problems.")]];
    [stack addArrangedSubview:[self button:DText(@"恢复默认设置", @"Restore defaults") action:@selector(askReset)]];
    UIStackView *confirm = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self button:DText(@"确认重置位置和外观", @"Reset position and style") action:@selector(resetDefaults)],
        [self button:DText(@"取消", @"Cancel") action:@selector(askReset)]]];
    confirm.tag = 500;
    [stack addArrangedSubview:confirm];
    confirm.hidden = YES;
    [self refreshPanel];
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.isAccessibilityElement = YES;
    self.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc]
        initWithName:DText(@"打开设置", @"Open settings") target:self selector:@selector(accessSettings:)]];
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = DText(@"返回 LiveContainer", @"Return to LiveContainer");
    self.accessibilityHint = DText(@"轻点返回，双击设置，长按拖动", @"Tap to return, double tap for settings, hold to drag");

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    RTLCMigratePreferences(defaults);
    _leading = [defaults boolForKey:RTLCSideKey];
    [self loadAppearance];
    NSString *key = RTLCHeightKey;
    double saved = [defaults objectForKey:key] ? [defaults doubleForKey:key] : 0.6;
    _fraction = isfinite(saved) ? bounded(saved, 0, 1) : 0.6;

    _carrier = [[UIView alloc] initWithFrame:CGRectMake(0, 0, pillWidth, pillHeight)];
    if (!RTLCUsesGlassShadowStyling()) {
        _carrier.layer.shadowColor = UIColor.blackColor.CGColor;
        _carrier.layer.shadowRadius = 2.5;
        _carrier.layer.shadowOpacity = 0.22;
        _carrier.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_carrier.bounds
                                                                cornerRadius:pillWidth / 2].CGPath;
    }
    [self addSubview:_carrier];
    _glass = DMaterial();
    _glass.frame = _carrier.bounds;
    if (@available(iOS 17.5, *)) {
        _holdFeedback = [UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleRigid
                                                                      forView:_glass];
    } else {
        _holdFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid];
    }
    [_carrier addSubview:_glass];
    // Fade only the contour. Preserve the glass backdrop during idle retraction.
    _edgeHighlight = [[UIView alloc] initWithFrame:_glass.bounds];
    _edgeHighlight.userInteractionEnabled = NO;
    _edgeHighlight.layer.cornerRadius = pillWidth / 2;
    _edgeHighlight.layer.borderWidth = 0.5;
    _edgeHighlight.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.26].CGColor;
    [_glass.contentView addSubview:_edgeHighlight];

    RTLCEdgeTouch *touch = [[RTLCEdgeTouch alloc] initWithTarget:self action:@selector(onTouch:)];
    _touch = touch;
    touch.coordinateView = self;
    touch.delegate = self;
    touch.cancelsTouchesInView = NO;
    touch.delaysTouchesBegan = NO;
    touch.delaysTouchesEnded = NO;
    [self addGestureRecognizer:touch];
    _observer = [[RTLCObserver alloc] initWithTarget:nil action:NULL];
    _observer.cancelsTouchesInView = NO;
    _observer.delaysTouchesBegan = NO;
    _observer.delaysTouchesEnded = NO;
    __weak RTLCEdgeOverlay *weakSelf = self;
    _observer.activity = ^(BOOL down) {
        RTLCEdgeOverlay *overlay = weakSelf;
        overlay.down = down;
        [overlay wake];
    };
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationWillResignActiveNotification,
           UIApplicationDidEnterBackgroundNotification, UISceneWillDeactivateNotification,
           UISceneDidEnterBackgroundNotification, UISceneDidDisconnectNotification]) {
        [nc addObserver:self selector:@selector(deactivate:) name:name object:nil];
    }
    for (NSNotificationName name in @[UIAccessibilityReduceMotionStatusDidChangeNotification,
           UIAccessibilityVoiceOverStatusDidChangeNotification,
           UIAccessibilitySwitchControlStatusDidChangeNotification,
           UIAccessibilityReduceTransparencyStatusDidChangeNotification,
           UIAccessibilityDarkerSystemColorsStatusDidChangeNotification]) {
        [nc addObserver:self selector:@selector(accessibilityChanged:) name:name object:nil];
    }
    return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    return !self.panel && touch.view == self;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return other.view == self.glass || [other.view isDescendantOfView:self.glass];
}

- (void)deactivate:(NSNotification *)note {
    if ([note.object isKindOfClass:UIScene.class] && note.object != self.window.windowScene) return;
    [self suspend];
}
- (void)accessibilityChanged:(NSNotification *)note {
    if (!self.suspended) { [self cancelInteraction]; [self wake]; }
}
- (void)cancelInteraction {
    self.pendingTap = NO;
    self.tracking = NO;
    self.holdFired = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    self.touch.enabled = NO;
    self.touch.enabled = !self.suspended;
    [self.carrier.layer removeAllAnimations];
    [self.edgeHighlight.layer removeAllAnimations];
    self.carrier.transform = CGAffineTransformIdentity;
    self.edgeHighlight.alpha = 1;
    self.carrier.center = [self parkedCenter];
}
- (void)suspend {
    self.suspended = YES;
    self.observer.enabled = NO;
    self.down = NO;
    self.opening = NO;
    self.requestID++;
    [self cancelInteraction];
}
- (void)resume {
    if (!self.window || !self.suspended) return;
    self.suspended = NO;
    self.observer.enabled = YES;
    self.touch.enabled = YES;
    [self setNeedsLayout];
    [self wake];
}
- (void)checkRotation {
    if (!self.window || self.suspended) return;
    // A 180-degree flip can leave bounds and safeAreaInsets unchanged.
    // Re-evaluate the fixed-screen transform now and after UIKit settles.
    NSUInteger generation = ++self.geometryGeneration;
    __weak RTLCEdgeOverlay *weakOverlay = self;
    void (^refreshPosition)(void) = ^{
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (!overlay.window || overlay.suspended || overlay.geometryGeneration != generation) return;
        if (!CGRectEqualToRect(overlay.previousArea, [overlay safeMovementArea])) {
            [overlay setNeedsLayout];
            [overlay layoutIfNeeded];
        }
    };
    dispatch_async(dispatch_get_main_queue(), refreshPosition);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), refreshPosition);
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context == &RTLCGeometryContext) {
        [self checkRotation];
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}
- (void)deviceOrientationChanged:(NSNotification *)note {
    [self checkRotation];
}
- (void)stopRotationUpdates {
    self.geometryGeneration++;
    [self.observedScene removeObserver:self forKeyPath:@"effectiveGeometry" context:&RTLCGeometryContext];
    self.observedScene = nil;
    if (self.observingDevice) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:UIDeviceOrientationDidChangeNotification object:nil];
        [UIDevice.currentDevice endGeneratingDeviceOrientationNotifications];
        self.observingDevice = NO;
    }
}
- (void)dealloc {
    [self stopRotationUpdates];
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self stopRotationUpdates];
    [self.observer.view removeGestureRecognizer:self.observer];
    if (!self.window) { [self suspend]; return; }
    [self.window addGestureRecognizer:self.observer];
    [self renderPill];
    if (@available(iOS 26.0, *)) {
        self.observedScene = self.window.windowScene;
        [self.observedScene addObserver:self forKeyPath:@"effectiveGeometry"
                               options:0 context:&RTLCGeometryContext];
    }
    if (!self.observedScene) {
        self.observingDevice = YES;
        [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(deviceOrientationChanged:)
                                                  name:UIDeviceOrientationDidChangeNotification object:nil];
    }
    self.suspended = YES;
    [self resume];
}
- (int)landscapeCameraSide {
    CGRect bounds = self.bounds;
    if (CGRectGetWidth(bounds) <= CGRectGetHeight(bounds) ||
        self.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return 0;
    // Physical screen top is independent of the user's grip and rotation lock.
    UIScreen *screen = self.window.windowScene.screen;
    if (!screen) return 0;
    id<UICoordinateSpace> fixed = screen.fixedCoordinateSpace;
    CGPoint top = CGPointMake(CGRectGetMidX(fixed.bounds), CGRectGetMinY(fixed.bounds));
    CGPoint local = [self convertPoint:top fromCoordinateSpace:fixed];
    if (fabs(local.x - CGRectGetMinX(bounds)) < 1) return -1;
    if (fabs(local.x - CGRectGetMaxX(bounds)) < 1) return 1;
    return 0;
}
- (CGRect)safeMovementArea {
    UIEdgeInsets insets = self.safeAreaInsets;
    CGRect bounds = self.bounds;
    if (CGRectGetWidth(bounds) > CGRectGetHeight(bounds) &&
        self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        // UIKit can report the notch inset on both landscape edges. Convert
        // the physical top of the display instead of guessing from device tilt.
        int camera = [self landscapeCameraSide];
        RTLCInsets margins = {insets.top, insets.left, insets.bottom, insets.right};
        margins = RTLCLandscapeInsets(margins, CGRectGetHeight(bounds), self.targetHeight, camera);
        margins.left -= RTLCIslandShift(insets.left, camera, true);
        margins.right -= RTLCIslandShift(insets.right, camera, false);
        insets = UIEdgeInsetsMake(margins.top, margins.left, margins.bottom, margins.right);
    }
    CGRect area = UIEdgeInsetsInsetRect(bounds, insets);
    CGFloat insetX = MIN(edgeGap + pillWidth * _values[0] / 2, MAX(0, area.size.width / 2));
    CGFloat insetY = MIN(self.targetHeight / 2, MAX(0, area.size.height / 2));
    return CGRectInset(area, insetX, insetY);
}
- (CGRect)movementAreaForSafeArea:(CGRect)safe {
    CGRect bounds = self.bounds;
    CGFloat height = CGRectGetHeight(bounds);
    if (height <= CGRectGetWidth(bounds) || CGRectIsEmpty(safe)) return safe;

    // Landscape already accounts for the same band in RTLCLandscapeInsets.
    CGFloat halfHit = self.targetHeight / 2;
    CGFloat lo = MAX(CGRectGetMinY(safe), CGRectGetMinY(bounds) + 0.08 * height + halfHit);
    CGFloat hi = MIN(CGRectGetMaxY(safe), CGRectGetMinY(bounds) + 0.89 * height - halfHit);
    if (lo > hi) return safe;
    return CGRectMake(CGRectGetMinX(safe), lo, CGRectGetWidth(safe), hi - lo);
}
- (CGPoint)parkedCenter {
    CGRect safe = [self safeMovementArea], area = [self movementAreaForSafeArea:safe];
    CGFloat y = RTLCDockY(self.fraction, CGRectGetMinY(area), CGRectGetMaxY(area));
    return CGPointMake(self.leading ? CGRectGetMinX(area) : CGRectGetMaxX(area), y);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutPanel];
    CGRect area = [self safeMovementArea];
    // Old builds stored a safe-area ratio. Recover previous portrait endpoints
    // on a matching layout, without reinterpreting arbitrary landscape values.
    if (!CGRectEqualToRect(area, self.previousArea)) {
        self.previousArea = area;
        [self cancelInteraction];
        [self wake];
    }
    if (self.field && (![self.glass isDescendantOfView:self.field] ||
                       self.glass.superview.hidden || !self.field.isSecureTextEntry)) {
        [self plain];
        [self.panel viewWithTag:401].hidden = NO;
    }
    if (!self.tracking) self.carrier.center = [self parkedCenter];
    self.carrier.layer.shadowOffset = CGSizeMake(self.leading ? 1 : -1, 0);
}
- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}
- (CGRect)targetAround:(CGPoint)center {
    CGFloat offset = self.leading ? edgeGap + pillWidth * _values[0] / 2 : hitWidth - edgeGap - pillWidth * _values[0] / 2;
    return CGRectMake(center.x - offset, center.y - self.targetHeight / 2, hitWidth, self.targetHeight);
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.failureAlert || self.suspended || self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    if (self.panel) return [self.panel hitTest:[self.panel convertPoint:point fromView:self] withEvent:event];
    CALayer *presentation = self.carrier.layer.presentationLayer;
    CGPoint center = presentation ? presentation.position : self.carrier.center;
    if (!CGRectContainsPoint([self targetAround:center], point)) return nil;
    // Route the extended hit area through the real glass responder as well.
    return self;
}
- (CGRect)accessibilityFrame {
    return UIAccessibilityConvertFrameToScreenCoordinates([self targetAround:self.carrier.center], self);
}
- (BOOL)accessSettings:(UIAccessibilityCustomAction *)action {
    [self showPanel];
    return YES;
}
- (BOOL)accessibilityActivate { [self returnToLC]; return YES; }

- (void)wake {
    if (self.suspended || !self.window) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(rest) object:nil];
    [self setOpacity:_values[1] duration:.12];
    if (RTLCCanFade(self.down, self.tracking, self.panel != nil, self.suspended))
        [self performSelector:@selector(rest) withObject:nil afterDelay:_values[3] inModes:@[NSRunLoopCommonModes]];
}
- (void)setOpacity:(CGFloat)value duration:(NSTimeInterval)duration {
    if (fabs(self.carrier.alpha - value) < .0001) return;
    [UIView animateWithDuration:duration delay:0 options:animationOptions animations:^{
        self.carrier.alpha = value;
    } completion:nil];
}
- (void)rest {
    if (!self.window || !RTLCCanFade(self.down, self.tracking, self.panel != nil, self.suspended)
        || UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning()
        || UIAccessibilityIsReduceTransparencyEnabled() || UIAccessibilityDarkerSystemColorsEnabled()) return;
    [self setOpacity:_values[2] duration:.45];
}

- (void)pressIn {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.12 delay:0 options:animationOptions | UIViewAnimationOptionCurveEaseOut animations:^{
        self.carrier.transform = CGAffineTransformMakeScale(1.10, 0.97);
    } completion:nil];
}
- (void)holdDeadline {
    if (self.tracking && !self.suspended && [self.touch unlock]) [self fireHoldFeedback];
}
- (void)fireHoldFeedback {
    if (!self.tracking || self.holdFired || !self.window) return;
    self.holdFired = YES;
    [self.holdFeedback impactOccurred];
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.14 delay:0 options:animationOptions animations:^{
            self.carrier.transform = CGAffineTransformMakeScale(1.18, 1.03);
        } completion:nil];
    }
}
- (void)settleWithVelocity:(CGPoint)v {
    CGPoint destination = [self parkedCenter];
    CGPoint p = self.carrier.center;
    CGFloat initial = RTLCSpringSpeed(destination.x - p.x, destination.y - p.y, v.x, v.y);
    void (^layout)(void) = ^{
        self.carrier.transform = CGAffineTransformIdentity;
        self.carrier.center = destination;
        self.carrier.layer.shadowOffset = CGSizeMake(self.leading ? 1 : -1, 0);
    };
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:layout];
    else [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:initial
                             options:animationOptions animations:layout completion:nil];
    [self wake];
}
- (void)drag:(RTLCGesture)g {
    CGRect area = [self safeMovementArea];
    double dx = g.x - g.anchorX, dy = g.y - g.anchorY;
    double k = RTLCDragScale(dx, dy);
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    CGPoint p = CGPointMake(
        RTLCRubber(self.startCenter.x + dx*k, CGRectGetMinX(area), CGRectGetMaxX(area), reduce ? 0 : 5),
        RTLCRubber(self.startCenter.y + dy*k, CGRectGetMinY(area), CGRectGetMaxY(area), reduce ? 0 : 15));
    [UIView performWithoutAnimation:^{ self.carrier.center = p; }];
    if (reduce) return;
    RTLCStretch scale = RTLCDragStretch(g.vx, g.vy);
    [UIView animateWithDuration:0.075 delay:0 options:animationOptions animations:^{
        self.carrier.transform = CGAffineTransformMakeScale(scale.x, scale.y);
    } completion:nil];
    // Relax if the finger stops without lifting.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(relax) object:nil];
    [self performSelector:@selector(relax) withObject:nil afterDelay:0.09 inModes:@[NSRunLoopCommonModes]];
}
- (void)relax {
    if (!self.tracking || !self.holdFired || UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.15 delay:0 options:animationOptions animations:^{
        self.carrier.transform = CGAffineTransformMakeScale(1.18, 1.03);
    } completion:nil];
}
- (void)dock:(CGPoint)v {
    CGRect safe = [self safeMovementArea], area = [self movementAreaForSafeArea:safe];
    CGPoint p = self.carrier.center;
    double projectedX = RTLCProjected(p.x, v.x, CGRectGetWidth(safe), true);
    self.leading = projectedX < CGRectGetMidX(self.bounds);
    if (CGRectGetHeight(area) > 0) {
        double y = RTLCProjected(p.y, v.y, CGRectGetHeight(area), false);
        self.fraction = RTLCDockFraction(y, CGRectGetMinY(area), CGRectGetMaxY(area));

        [NSUserDefaults.standardUserDefaults setDouble:self.fraction forKey:RTLCHeightKey];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:self.leading forKey:RTLCSideKey];
}
- (void)onTouch:(RTLCEdgeTouch *)touch {
    if (self.suspended || !self.window) return;
    RTLCGesture g = touch.input;
    if (touch.state == UIGestureRecognizerStateBegan) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(single) object:nil];
        self.tracking = YES;
        self.holdFired = NO;
        [self.holdFeedback prepare];
        [self performSelector:@selector(holdDeadline) withObject:nil afterDelay:RTLCHoldDuration
                      inModes:@[NSRunLoopCommonModes]];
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
    BOOL changed = touch.state == UIGestureRecognizerStateChanged;
    if (g.cancelled || g.unlocked || !changed)
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(holdDeadline) object:nil];
    if (ended || changed) {
        if (g.unlocked && !self.holdFired) [self fireHoldFeedback];
        if (g.dragged) [self drag:g];
    }
    if (changed) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(relax) object:nil];
    BOOL inside = CGRectContainsPoint([self targetAround:self.startCenter], CGPointMake(g.x, g.y));
    RTLCReleaseAction action = RTLCRelease(&g, ended, inside);
    self.tracking = NO;
    CGPoint v = CGPointZero;
    if (action == RTLCReleaseDock) {
        if (!UIAccessibilityIsReduceMotionEnabled()) v = CGPointMake(g.vx, g.vy);
        [self dock:v];
    }
    [self settleWithVelocity:v];
    RTLCAction tap = RTLCTap(self.pendingTap, action == RTLCReleaseActivate);
    self.pendingTap = tap == RTLCWait;
    if (self.pendingTap)
        [self performSelector:@selector(single) withObject:nil afterDelay:.32 inModes:@[NSRunLoopCommonModes]];
    else if (tap == RTLCSettings && !self.panel) {
        [self showPanel];
        UIView *panel = self.panel;
        if (!panel.window) return;
        UIImpactFeedbackGenerator *feedback = [self playTapFeedback];
        [feedback prepare];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 160 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (self.panel == panel && !self.suspended && isActiveWindow(panel.window))
                [feedback impactOccurredWithIntensity:0.75];
        });
    }
}
- (UIImpactFeedbackGenerator *)playTapFeedback {
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    return feedback;
}

- (void)returnToLC {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (self.panel || self.suspended || self.opening || self.failureAlert || now < self.nextOpenTime ||
        !self.window || !RTLCIsGuestApp()) return;
    self.opening = YES;
    NSUInteger request = ++self.requestID;
    __weak RTLCEdgeOverlay *weakOverlay = self;
    // Don't permanently block the control if the system never calls back.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (overlay.requestID == request && overlay.opening) {
            overlay.opening = NO;
            overlay.requestID++;
        }
    });
    self.nextOpenTime = now + 1;
    [self playTapFeedback];
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:RTLCReturnURL] options:@{}
                          completionHandler:^(BOOL accepted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RTLCEdgeOverlay *overlay = weakOverlay;
            if (!overlay || overlay.requestID != request || overlay.suspended) return;
            overlay.opening = NO;
            if (accepted) return;
            overlay.nextOpenTime = 0;
            UIWindow *window = overlay.window;
            if (!isActiveWindow(window) || overlay.failureAlert) return;
            UIViewController *presenter = window.rootViewController;
            while (presenter.presentedViewController) presenter = presenter.presentedViewController;
            if (presenter.viewIfLoaded.window != window || presenter.isBeingDismissed ||
                presenter.isBeingPresented || [presenter isKindOfClass:UIAlertController.class]) return;
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:DText(@"无法返回 LiveContainer", @"Cannot return to LiveContainer")
                message:DText(@"当前 App 没能打开 LiveContainer 的返回链接。", @"This app could not open the LiveContainer link.") preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:DText(@"好", @"OK") style:UIAlertActionStyleDefault handler:nil]];
            overlay.failureAlert = alert;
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
// Normal view routing comes first. Only recover a missed hit when the host
// inserted another sibling above our still-visible layer during a transition.
// Build with -DRTLC_WINDOW_FALLBACK=0 to leave UIWindow completely untouched.
#ifndef RTLC_WINDOW_FALLBACK
#define RTLC_WINDOW_FALLBACK 1
#endif
#if RTLC_WINDOW_FALLBACK
static UIView *(*RTLCOriginalWindowHitTest)(UIWindow *, SEL, CGPoint, UIEvent *);

static UIView *RTLCWindowHitTest(UIWindow *window, SEL selector, CGPoint point, UIEvent *event) {
    UIView *normal = RTLCOriginalWindowHitTest(window, selector, point, event);
    if (!event || event.type != UIEventTypeTouches || !normal) return normal;
    RTLCEdgeOverlay *overlay = objc_getAssociatedObject(window, &overlayKey);
    if (!overlay || overlay.superview != window || window.subviews.lastObject == overlay ||
        [normal isDescendantOfView:overlay] || !isCandidate(window) || !isActiveWindow(window) ||
        !CGRectContainsPoint(window.bounds, point)) return normal;
    CGPoint local = [overlay convertPoint:point fromView:window];
    UIView *hit = [overlay hitTest:local withEvent:event];
    if (!hit) return normal;
    UIViewController *top = window.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    return [top isKindOfClass:UIAlertController.class] ? normal : hit;
}

static void RTLCInstallWindowHitTest(void) {
    Class cls = UIWindow.class;
    SEL selector = @selector(hitTest:withEvent:);
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return;
    RTLCOriginalWindowHitTest = (UIView *(*)(UIWindow *, SEL, CGPoint, UIEvent *))method_getImplementation(method);
    class_replaceMethod(cls, selector, (IMP)RTLCWindowHitTest, method_getTypeEncoding(method));
}

#endif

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
    else if (window.subviews.lastObject != overlay) [window bringSubviewToFront:overlay];
    [overlay resume];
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
    if (app.applicationState == UIApplicationStateActive && [app.delegate respondsToSelector:@selector(window)]) {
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
#if RTLC_WINDOW_FALLBACK
        RTLCInstallWindowHitTest();
#endif
        NSNotificationCenter *notifications = NSNotificationCenter.defaultCenter;
        for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification,
             UIWindowDidResignKeyNotification, UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeHiddenNotification, UIWindowDidBecomeKeyNotification]) {
            [notifications addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                   usingBlock:^(NSNotification *note) { scheduleRefresh(); }];
        }
        scheduleRefresh();
    });
}
