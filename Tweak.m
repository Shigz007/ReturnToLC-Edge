#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <dlfcn.h>
#import <stdlib.h>
#import "RTLCGesture.h"
#import "RTLCCapture.h"
#import "RTLCAppearancePreview.h"
#import "RTLCSharedProfile.h"
#import "RTLCStrings.h"

#define RTLC_DIRECT __attribute__((objc_direct))

// LiveContainer exposes its guest state through these NSUserDefaults methods.
// Check availability at runtime to avoid a hard dependency on its internals.
@interface NSUserDefaults (RTLCGuestContext)
+ (NSDictionary *)guestAppInfo;
+ (NSString *)lcGuestAppId;
+ (NSBundle *)lcMainBundle;
+ (instancetype)lcUserDefaults;
@end

static BOOL RTLCIsGuestApp(void) {
    if ([NSUserDefaults respondsToSelector:@selector(guestAppInfo)])
        return [NSUserDefaults guestAppInfo] != nil;
    if ([NSUserDefaults respondsToSelector:@selector(lcGuestAppId)])
        return [NSUserDefaults lcGuestAppId].length > 0;
    return NO;
}

// Read the host process's effective design mode; never change the SDK or glass effect.
static BOOL RTLCUsesModernDesign(void) {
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

// Only a new OS running in the old compatibility design can mix old rows
// with a new system menu. Actual iOS 15-18 has its own traditional menus.
static BOOL RTLCNeedsLegacyChoiceList(void) {
    if (@available(iOS 26.0, *)) return !RTLCUsesModernDesign();
    return NO;
}

// Keys are ordered contiguously by reset scope so RTLCKeysForReset is a range slice.
enum {
    RTLCKeySide = 0, RTLCKeyHeight, RTLCKeyLegacyHeight,
    RTLCKeySize, RTLCKeyOpacity, RTLCKeySizePercent, RTLCKeyActivePercent, RTLCKeyIdlePercent,
    RTLCKeyIdle, RTLCKeyIdleDelay, RTLCKeyIsland, RTLCKeySettingsGesture,
    RTLCKeySettingsHold, RTLCKeySettingsDouble, RTLCKeyDragHold, RTLCKeyIdleDepth,
    RTLCKeyCapture,
    RTLCKeyCount
};

static const char RTLCKeySuffixes[] =
    "left\0dockFraction\0fraction\0"
    "sizeIndex\0opacityIndex\0sizePercent\0activeOpacityPercent\0idleOpacityPercent\0"
    "idleRetraction\0idleDelayCentiseconds\0islandAvoidance\0doubleTapSettings\0"
    "settingsHoldCentiseconds\0settingsDoubleCentiseconds\0dragHoldCentiseconds\0idleDepth\0"
    "experimentalCaptureHiding\0";

static NSArray<NSString *> *RTLCProfileKeys(void) {
    static NSArray<NSString *> *keys;
    if (!keys) {
        NSMutableArray<NSString *> *list = [NSMutableArray arrayWithCapacity:RTLCKeyCount];
        for (const char *p = RTLCKeySuffixes; *p; ) {
            [list addObject:[@"ReturnToLC.edge." stringByAppendingString:@(p)]];
            while (*p++) {}
        }
        keys = [list copy];
    }
    return keys;
}

static NSString *RTLCKey(NSUInteger idx) { return RTLCProfileKeys()[idx]; }

static NSString *RTLCSharedAppIdentifier(void) {
    if ([NSUserDefaults respondsToSelector:@selector(lcGuestAppId)]) {
        NSString *value = [NSUserDefaults lcGuestAppId];
        if ([value isKindOfClass:NSString.class] && value.length) return value;
    }
    return NSBundle.mainBundle.bundleIdentifier;
}

static NSURL *RTLCSharedProfileURL(void) {
    // LiveContainer keeps the real host home here when switching HOME to the guest.
    const char *home = getenv("LC_HOME_PATH");
    if (!home || home[0] != '/') return nil;
    NSString *path = @(home);
    if (!path.length) return nil;
    NSURL *library = [[NSURL fileURLWithPath:path isDirectory:YES] URLByAppendingPathComponent:@"Library" isDirectory:YES];
    return [library URLByAppendingPathComponent:@"ReturnToLCEdge-Shared-v1.plist" isDirectory:NO];
}

static NSDictionary *RTLCLocalProfile(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *profile = [NSMutableDictionary dictionary];
    for (NSString *key in RTLCProfileKeys()) {
        id value = [defaults objectForKey:key];
        if ([value isKindOfClass:NSNumber.class]) profile[key] = value;
    }
    return profile;
}

static NSNumber *RTLCProfileNumber(NSDictionary *profile, NSUInteger keyIdx) {
    id value = profile[RTLCKey(keyIdx)];
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

static const CGFloat edgeGap = 3;

static id RTLCHostLanguagePreference(void) {
    NSUserDefaults *host = [NSUserDefaults respondsToSelector:@selector(lcUserDefaults)]
        ? [NSUserDefaults lcUserDefaults] : nil;
    return host && host != NSUserDefaults.standardUserDefaults
        ? [host objectForKey:@"AppleLanguages"] : nil;
}

static NSString *RTLCText(NSUInteger index) {
    return RTLCStringForLanguage(index, RTLCResolveLanguage(RTLCHostLanguagePreference(), NSLocale.preferredLanguages));
}

static const CGFloat RTLCFooterTopInset = 10, RTLCFooterBottomInset = 8;

static NSString *RTLCSettingsGestureTitle(BOOL doubleTap) {
    return RTLCText(doubleTap ? RTLC_S_DOUBLE_TAP : RTLC_S_HOLD_RELEASE);
}

static NSString *RTLCPercent(int value) { return [NSString stringWithFormat:@"%d%%", value]; }

// Use the same native 0...1 range for all three appearance sliders.
// Persisted/display values remain whole percentages.
static float RTLCAppearanceSliderFraction(NSInteger row, double percent) {
    if (row != 0) return RTLCIdleFraction(percent);
    return (float)((fmin(RTLCFineSizeMax, fmax(RTLCFineSizeMin, percent)) - RTLCFineSizeMin)
                   / (RTLCFineSizeMax - RTLCFineSizeMin));
}

static double RTLCAppearanceSliderPercent(NSInteger row, double fraction) {
    if (row != 0) return RTLCIdlePercentFromFraction(fraction);
    return RTLCFineSizeMin + (RTLCFineSizeMax - RTLCFineSizeMin) * fmin(1.0, fmax(0.0, fraction));
}

static NSAttributedString *RTLCPercentTitle(NSString *value) {
    UIFont *font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
    return [[NSAttributedString alloc] initWithString:value attributes:@{NSFontAttributeName: font}];
}

static const UIViewAnimationOptions animationOptions =
    UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState;

static CGFloat bounded(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(MAX(value, low), MAX(low, high));
}

static BOOL RTLCBeginNoAnim(void) {
    BOOL was = UIView.areAnimationsEnabled;
    [UIView setAnimationsEnabled:NO];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    return was;
}

static void RTLCEndNoAnim(BOOL was) {
    [CATransaction commit];
    [UIView setAnimationsEnabled:was];
}

static void RTLCPin(UIView *view, UILayoutGuide *guide, UIView *vBox, CGFloat hPad, BOOL bottomLess) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutYAxisAnchor *top = vBox ? vBox.topAnchor : guide.topAnchor;
    NSLayoutYAxisAnchor *bottom = vBox ? vBox.bottomAnchor : guide.bottomAnchor;
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor constant:hPad],
        [view.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor constant:-hPad],
        [view.topAnchor constraintEqualToAnchor:top],
        bottomLess ? [view.bottomAnchor constraintLessThanOrEqualToAnchor:bottom]
                   : [view.bottomAnchor constraintEqualToAnchor:bottom]
    ]];
}

static void RTLCSetHPriority(UIView *view, UILayoutPriority p) {
    [view setContentHuggingPriority:p forAxis:UILayoutConstraintAxisHorizontal];
    [view setContentCompressionResistancePriority:p forAxis:UILayoutConstraintAxisHorizontal];
}

static UIButtonConfiguration *RTLCPillConfig(UIColor *fg, NSAttributedString *title) {
    UIButtonConfiguration *config = [UIButtonConfiguration tintedButtonConfiguration];
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.baseForegroundColor = fg;
    config.baseBackgroundColor = UIColor.tertiaryLabelColor;
    config.contentInsets = NSDirectionalEdgeInsetsMake(6, 12, 6, 12);
    config.attributedTitle = title;
    return config;
}

static UIAlertController *RTLCShowOKAlert(UIViewController *presenter, NSUInteger titleID, NSUInteger messageID) {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:RTLCText(titleID)
        message:RTLCText(messageID) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(RTLC_S_OK) style:UIAlertActionStyleDefault handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
    return alert;
}

static UIViewController *RTLCTopController(UIWindow *window) {
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

static void RTLCAddObservers(id observer, SEL selector, const __unsafe_unretained NSNotificationName *names, size_t count) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (size_t i = 0; i < count; ++i) [nc addObserver:observer selector:selector name:names[i] object:nil];
}

static void RTLCPresentPopover(UIViewController *host,
                               UIViewController<UIPopoverPresentationControllerDelegate> *vc,
                               UIView *source, CGSize size, BOOL allowSourceItem) {
    vc.preferredContentSize = size;
    vc.modalPresentationStyle = UIModalPresentationPopover;
    UIPopoverPresentationController *pop = vc.popoverPresentationController;
    pop.delegate = vc;
    BOOL usedItem = NO;
    if (allowSourceItem) {
        if (@available(iOS 26.0, *)) {
            if (RTLCUsesModernDesign()) {
                // Anchor to the actual button item so UIKit can run its native
                // source-to-popover transition rather than a rect-anchored fade.
                pop.sourceItem = source;
                usedItem = YES;
            }
        }
    }
    if (!usedItem) {
        pop.sourceView = source;
        pop.sourceRect = source.bounds;
    }
    pop.permittedArrowDirections = (UIPopoverArrowDirection)0;
    [host presentViewController:vc animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}

static BOOL isActiveWindow(UIWindow *window) {
    if (!window || window.hidden || window.alpha <= 0.01 || !window.userInteractionEnabled) return NO;
    return window.windowScene ? window.windowScene.activationState == UISceneActivationStateForegroundActive
                              : UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

typedef NS_ENUM(NSInteger, RTLCCaptureStatus) {
    RTLCCaptureOff, RTLCCaptureUnavailable, RTLCCaptureLayerReady
};

typedef NS_ENUM(NSInteger, RTLCResetScope) {
    RTLCResetPosition, RTLCResetAppearance, RTLCResetBehavior, RTLCResetAll
};

static NSArray<NSString *> *RTLCKeysForReset(RTLCResetScope scope) {
    static const struct { uint8_t loc, len; } ranges[4] = {
        {0, 3}, {3, 5}, {8, 8}, {0, RTLCKeyCount}
    };
    if (scope < RTLCResetPosition || scope > RTLCResetAll) return @[];
    return [RTLCProfileKeys() subarrayWithRange:NSMakeRange(ranges[scope].loc, ranges[scope].len)];
}

static NSString *RTLCResetTitle(RTLCResetScope scope) {
    static const uint8_t ids[4] = {
        RTLC_S_RESET_POS_TITLE, RTLC_S_RESET_APP_TITLE, RTLC_S_RESET_BEH_TITLE, RTLC_S_RESET_ALL_TITLE
    };
    return (scope >= RTLCResetPosition && scope <= RTLCResetAll) ? RTLCText(ids[scope]) : @"";
}

typedef NS_ENUM(NSInteger, RTLCTimingKind) { RTLCTimingIdle, RTLCTimingHold, RTLCTimingDouble, RTLCTimingDrag };

static NSInteger RTLCTimingMin(RTLCTimingKind kind) { return kind == RTLCTimingIdle ? 0 : kind == RTLCTimingHold ? 60 : 20; }
static NSInteger RTLCTimingMax(RTLCTimingKind kind) { return kind == RTLCTimingIdle ? 600 : kind == RTLCTimingHold ? 120 : 50; }
static NSInteger RTLCTimingDefault(RTLCTimingKind kind) {
    return kind == RTLCTimingIdle ? 300 : kind == RTLCTimingHold ? lround(RTLCSettingsDuration * 100)
         : kind == RTLCTimingDrag ? lround(RTLCHoldDuration * 100) : lround(RTLCDoubleTapInterval * 100);
}
static NSInteger RTLCTimingStep(RTLCTimingKind kind) { return kind == RTLCTimingIdle ? 100 : 5; }
static NSInteger RTLCTimingClamp(RTLCTimingKind kind, NSInteger value) {
    NSInteger clamped = MAX(RTLCTimingMin(kind), MIN(value, RTLCTimingMax(kind)));
    return kind == RTLCTimingIdle ? (clamped / 100) * 100 : clamped;
}
static NSString *RTLCTimingTitle(RTLCTimingKind kind) {
    static const uint8_t ids[4] = { RTLC_S_TIME_IDLE, RTLC_S_TIME_HOLD, RTLC_S_TIME_DOUBLE, RTLC_S_TIME_DRAG };
    return RTLCText(ids[kind]);
}
static NSString *RTLCTimingDigits(NSInteger value) {
    return [NSString stringWithFormat:@"%ld.%02ld", (long)(value / 100), (long)(value % 100)];
}
static NSString *RTLCTimingCompactDigits(NSInteger value) {
    return value % 100 ? RTLCTimingDigits(value) : [NSString stringWithFormat:@"%ld", (long)(value / 100)];
}
static NSString *RTLCTimingValue(NSInteger value) {
    return [NSString stringWithFormat:RTLCText(RTLC_S_SECONDS_FMT), RTLCTimingDigits(value)];
}

// The legacy popover does not use the modern source-item morph. Animate
// its presented content gently while leaving the system's chrome intact.
static void RTLCAnimateLegacyPopover(UIViewController *controller, BOOL opening) {
    if (RTLCUsesModernDesign() || UIAccessibilityIsReduceMotionEnabled()) return;
    CALayer *layer = (controller.presentationController.presentedView ?: controller.view).layer;
    [layer removeAnimationForKey:@"RTLC.LegacyPopover"];
    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = opening ? @0.94 : @1;
    scale.toValue = opening ? @1 : @0.96;
    CABasicAnimation *opacity = [CABasicAnimation animationWithKeyPath:@"opacity"];
    opacity.fromValue = opening ? @0 : @1;
    opacity.toValue = opening ? @1 : @0;
    CAAnimationGroup *group = [CAAnimationGroup animation];
    group.duration = opening ? 0.20 : 0.14;
    scale.duration = group.duration;
    opacity.duration = group.duration;
    group.animations = @[scale, opacity];
    group.timingFunction = [CAMediaTimingFunction functionWithName:opening ? kCAMediaTimingFunctionEaseOut : kCAMediaTimingFunctionEaseIn];
    group.removedOnCompletion = opening;
    group.fillMode = opening ? kCAFillModeBackwards : kCAFillModeForwards;
    [layer addAnimation:group forKey:@"RTLC.LegacyPopover"];
}
static void RTLCClearLegacyPopoverAnimation(UIViewController *controller) {
    [(controller.presentationController.presentedView ?: controller.view).layer removeAnimationForKey:@"RTLC.LegacyPopover"];
}

// Observe the same touch as the glass. Use coordinates of the stationary overlay,
// so moving the key underneath the finger never changes the measured distance.
@interface RTLCEdgeTouch : UIGestureRecognizer {
@package
    __weak UIView *_coordinateView;
    RTLCGesture _input;
}
- (void)recordPoint:(UITouch *)touch RTLC_DIRECT;
@end

@implementation RTLCEdgeTouch
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.state != UIGestureRecognizerStatePossible || touches.count != 1) {
        self.state = self.state == UIGestureRecognizerStatePossible
            ? UIGestureRecognizerStateFailed : UIGestureRecognizerStateCancelled;
        return;
    }
    UITouch *touch = touches.anyObject;
    CGPoint p = [touch preciseLocationInView:_coordinateView];
    _input = RTLCBegin(p.x, p.y, touch.timestamp);
    self.state = UIGestureRecognizerStateBegan;
}
- (void)recordPoint:(UITouch *)touch {
    CGPoint p = [touch preciseLocationInView:_coordinateView];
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

// This field is only a local drawing host, never an input or a separate window.
@interface RTLCCaptureField : UITextField
@end
@implementation RTLCCaptureField
- (BOOL)canBecomeFirstResponder { return NO; }
@end

// A reset takes priority over any finger already on a settings slider.
@interface RTLCSettingsSlider : UISlider {
@package
    BOOL _ignoresTracking;
    RTLCSliderTickFeedback _tickFeedback;
}
@end

@implementation RTLCSettingsSlider
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    _ignoresTracking = NO;
    return [super beginTrackingWithTouch:touch withEvent:event];
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    return _ignoresTracking ? NO : [super continueTrackingWithTouch:touch withEvent:event];
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (!_ignoresTracking) [super endTrackingWithTouch:touch withEvent:event];
}
- (void)accessibilityIncrement {
    _ignoresTracking = NO;
    [super accessibilityIncrement];
}
- (void)accessibilityDecrement {
    _ignoresTracking = NO;
    [super accessibilityDecrement];
}
@end

@class RTLCEdgeOverlay, RTLCSettingsController;

typedef struct {
    BOOL followingActiveSlider, idlePreviewQueued, appearanceTracking;
    BOOL sharingAvailable, sharingEnabled, sharingExcluded, sharingHasProfile;
    BOOL doubleTapSettings, idleRetraction, islandAvoidance, captureRequested;
    BOOL previewIdle, closingRequested, observingInteractiveDismissal;
    float activeThumbPercent;
    NSInteger idleDelay, settingsHold, settingsDouble, dragHold, idleDepth;
    NSInteger sizePercent, activePercent, idlePercent;
    RTLCCaptureStatus captureStatus;
    CGFloat footerAlignmentTableWidth;
    NSUInteger generation;
} RTLCSettingsState;

typedef struct {
    BOOL usingSharedProfile, usesDefaultDockHeight, observingDevice, usesNativeGlass;
    BOOL leading, idleRetraction, islandAvoidance;
    BOOL settingsClosing, closingTapTracking, returnAfterSettings, settingsTouchTracking;
    BOOL captureRequested, captureAttempted, previewIdle, legacyHeight;
    BOOL tracking, holdFired, doubleTapSettings, completingSettingsDoubleTap;
    BOOL suspended, opening;
    int blockedDockSide;
    NSInteger idleDelay, settingsHold, settingsDouble, dragHold, idleDepth;
    NSInteger sizePercent, activePercent, idlePercent;
    RTLCCaptureStatus captureStatus;
    NSUInteger geometryGeneration, settingsGeneration, requestID;
    CGFloat fraction, landscapeFraction;
    NSTimeInterval waitingTapDeadline, nextOpenTime;
    CGPoint startCenter;
    CGRect previousArea;
} RTLCOverlayState;

typedef NS_ENUM(NSInteger, RTLCSettingsSection) {
    RTLCAppearanceSection, RTLCBehaviorSection, RTLCEntrySection, RTLCGlobalSection,
    RTLCCaptureSection, RTLCPartialResetSection, RTLCFullResetSection, RTLCSectionCount
};

enum {
    RTLCResetButtonTagBase = 400,
    RTLCEntryChoiceTag = 510,
    RTLCDepthChoiceTag = 511,
    RTLCTimingRowTag = 301
};

@interface RTLCSettingsController : UITableViewController <UIAdaptivePresentationControllerDelegate> {
@package
    RTLCSettingsState _s;
    __weak RTLCEdgeOverlay *_overlay;
    UISelectionFeedbackGenerator *_sliderFeedback;
    NSArray<UILabel *> *_captureFooterLabels;
    NSArray<UILabel *> *_behaviorFooterLabels;
    __weak UILabel *_globalFooterLabel;
    NSMutableDictionary<NSNumber *, NSNumber *> *_footerLeadingBySection;
}
- (void)beginConfirmedClose RTLC_DIRECT;
- (void)notifyDismiss RTLC_DIRECT;
- (NSString *)footerTextForSection:(NSInteger)section RTLC_DIRECT;
- (void)refreshCaptureFooter RTLC_DIRECT;
- (void)refreshBehaviorFooter RTLC_DIRECT;
- (NSArray<NSString *> *)footerMessagesForSection:(NSInteger)section RTLC_DIRECT;
- (UIFont *)footerFont RTLC_DIRECT;
- (UILayoutGuide *)titleGuideInView:(UIView *)view RTLC_DIRECT;
- (UIEdgeInsets)footerTextInsetsForTableView:(UITableView *)tableView section:(NSInteger)section RTLC_DIRECT;
- (void)updateCaptureStatus:(RTLCCaptureStatus)status RTLC_DIRECT;
- (void)commitSettings RTLC_DIRECT;
- (NSString *)appearanceName:(NSInteger)row RTLC_DIRECT;
- (NSInteger)appearancePercent:(NSInteger)row RTLC_DIRECT;
- (void)configureIdleRange:(UISlider *)slider activePercent:(float)activePercent RTLC_DIRECT;
- (void)updateAppearanceControls:(NSInteger)row synchronizeSlider:(BOOL)sync RTLC_DIRECT;
- (void)setAppearanceRow:(NSInteger)row percent:(double)raw settle:(BOOL)settle RTLC_DIRECT;
- (void)applySlider:(UISlider *)slider settle:(BOOL)settle RTLC_DIRECT;
- (void)previewLinkedIdleThumb:(float)activePercent RTLC_DIRECT;
- (RTLCSettingsSlider *)makeAppearanceSlider:(NSInteger)row RTLC_DIRECT;
- (void)resetVisibleAppearanceSlider:(NSInteger)row RTLC_DIRECT;
- (UITableViewCell *)appearanceCell:(NSInteger)row RTLC_DIRECT;
- (void)selectChoice:(NSInteger)choice isDepth:(BOOL)isDepth button:(UIButton *)button RTLC_DIRECT;
- (void)updateChoiceButton:(UIButton *)button isDepth:(BOOL)isDepth RTLC_DIRECT;
- (NSInteger)valueForTimingKind:(RTLCTimingKind)kind RTLC_DIRECT;
- (void)applyTimingKind:(RTLCTimingKind)kind value:(NSInteger)value RTLC_DIRECT;
- (void)configureTimingCell:(UITableViewCell *)cell kind:(RTLCTimingKind)kind RTLC_DIRECT;
- (void)refreshTimingRows RTLC_DIRECT;
- (NSIndexPath *)syncRowPath RTLC_DIRECT;
- (BOOL)usesGlobalSettings RTLC_DIRECT;
- (NSString *)syncTitleForGlobal:(BOOL)usingGlobal RTLC_DIRECT;
- (void)confirmProfileSync RTLC_DIRECT;
- (NSString *)titleForDepth:(NSInteger)depth RTLC_DIRECT;
- (void)syncVisibleSettingSwitch:(BOOL)value section:(NSInteger)section row:(NSInteger)row RTLC_DIRECT;
- (void)refreshVisibleProfileAfterSharing:(BOOL)wasSharing idleWasOn:(BOOL)idleWasOn resetting:(BOOL)resetting RTLC_DIRECT;
- (void)performRestoreDefaults:(RTLCResetScope)scope RTLC_DIRECT;
@end

@interface RTLCEdgeOverlay : UIView <UIGestureRecognizerDelegate> {
@package
    RTLCOverlayState _s;
    NSURL *_sharedProfileURL;
    NSString *_sharedAppID;
    __weak UIWindowScene *_observedScene;
    UIView *_carrier;
    UIView *_legacyMaterial;
    UIVisualEffectView *_glass;
    __weak UINavigationController *_settingsPanel;
    RTLCCaptureField *_captureField;
    __weak UIView *_captureCanvas;
    UIImpactFeedbackGenerator *_holdFeedback;
    UIImpactFeedbackGenerator *_tapFeedback;
    UISelectionFeedbackGenerator *_settingsFeedback;
    RTLCEdgeTouch *_touch;
    __weak UIAlertController *_failureAlert;
}
- (NSDictionary *)readEffectiveProfile RTLC_DIRECT;
- (NSDictionary *)refreshEffectiveProfile RTLC_DIRECT;
- (void)persistProfilePatch:(NSDictionary *)patch RTLC_DIRECT;
- (void)applyProfileToPanel:(RTLCSettingsController *)panel state:(NSDictionary *)state RTLC_DIRECT;
- (void)updateLegacyOutlineColor RTLC_DIRECT;
- (BOOL)concernsMe:(NSNotification *)note RTLC_DIRECT;
- (void)updateShadowGeometry RTLC_DIRECT;
- (void)moveCarrierToCenter:(CGPoint)center RTLC_DIRECT;
- (void)cancelInteraction RTLC_DIRECT;
- (void)suspendOverlay RTLC_DIRECT;
- (void)resumeOverlay RTLC_DIRECT;
- (void)checkRotation RTLC_DIRECT;
- (void)stopRotationUpdates RTLC_DIRECT;
- (int)landscapeCameraSide RTLC_DIRECT;
- (int)currentBlockedDockSide RTLC_DIRECT;
- (BOOL)visibleDockLeading RTLC_DIRECT;
- (void)resizeButton RTLC_DIRECT;
- (CGRect)safeMovementArea RTLC_DIRECT;
- (CGRect)movementAreaForSafeArea:(CGRect)safe RTLC_DIRECT;
- (CGPoint)parkedCenter RTLC_DIRECT;
- (void)reportCaptureStatus:(RTLCCaptureStatus)status RTLC_DIRECT;
- (CGRect)captureFieldFrame RTLC_DIRECT;
- (void)restorePlainAppearance RTLC_DIRECT;
- (BOOL)captureCanvas:(UIView *)canvas fitsRect:(CGRect *)placement RTLC_DIRECT;
- (void)refreshCaptureLayer RTLC_DIRECT;
- (CGRect)targetAround:(CGPoint)center RTLC_DIRECT;
- (BOOL)settingsHasActiveSubpanel RTLC_DIRECT;
- (void)updateSettingsAccessibilityHint RTLC_DIRECT;
- (BOOL)settingsAppearanceTracking RTLC_DIRECT;
- (void)wakeOverlay RTLC_DIRECT;
- (void)animateScaleX:(CGFloat)sx y:(CGFloat)sy duration:(NSTimeInterval)duration extra:(UIViewAnimationOptions)extra RTLC_DIRECT;
- (void)fireHoldFeedback RTLC_DIRECT;
- (void)settleWithVelocity:(CGPoint)v RTLC_DIRECT;
- (void)dragGesture:(RTLCGesture)g RTLC_DIRECT;
- (void)dockWithVelocity:(CGPoint)v RTLC_DIRECT;
- (void)clearPendingTap RTLC_DIRECT;
- (BOOL)openSettingsWithFeedback:(BOOL)feedback RTLC_DIRECT;
- (void)returnToLCWithFeedback:(BOOL)feedback RTLC_DIRECT;
- (void)panelWillCloseWithGeneration:(NSUInteger)generation RTLC_DIRECT;
- (void)panelDidDismissWithGeneration:(NSUInteger)generation RTLC_DIRECT;
- (void)panelDidChangeSettingsGesture:(BOOL)doubleTap RTLC_DIRECT;
- (void)panelDidChangeIdleDepth:(NSInteger)depth RTLC_DIRECT;
- (void)panelDidChangeTiming:(RTLCTimingKind)kind value:(NSInteger)value RTLC_DIRECT;
- (BOOL)panel:(RTLCSettingsController *)panel didChangeSharing:(BOOL)globalSwitch enabled:(BOOL)enabled RTLC_DIRECT;
- (BOOL)panel:(RTLCSettingsController *)panel didSyncUsingGlobal:(BOOL)usingGlobal RTLC_DIRECT;
- (BOOL)panel:(RTLCSettingsController *)panel didResetScope:(RTLCResetScope)scope RTLC_DIRECT;
- (void)panelDidUpdateSettings:(RTLCSettingsController *)panel RTLC_DIRECT;
@end

@interface RTLCTimingPicker : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate, UIPopoverPresentationControllerDelegate> {
@package
    RTLCTimingKind _kind;
    NSInteger _initialValue;
    __weak RTLCSettingsController *_panel;
}
@end

@implementation RTLCTimingPicker
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; RTLCAnimateLegacyPopover(self, YES); }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; RTLCAnimateLegacyPopover(self, NO); }
- (void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated]; RTLCClearLegacyPopoverAnimation(self); }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    UIPickerView *picker = [UIPickerView new];
    picker.accessibilityLabel = RTLCTimingTitle(_kind);
    picker.dataSource = self;
    picker.delegate = self;
    [self.view addSubview:picker];
    RTLCPin(picker, self.view.safeAreaLayoutGuide, nil, 8, NO);
    [picker selectRow:(_initialValue - RTLCTimingMin(_kind)) / RTLCTimingStep(_kind) inComponent:0 animated:NO];
}
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller {
    return UIModalPresentationNone;
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)picker { return 1; }
- (NSInteger)pickerView:(UIPickerView *)picker numberOfRowsInComponent:(NSInteger)component {
    return (RTLCTimingMax(_kind) - RTLCTimingMin(_kind)) / RTLCTimingStep(_kind) + 1;
}
- (NSString *)pickerView:(UIPickerView *)picker titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    NSInteger value = RTLCTimingMin(_kind) + RTLCTimingStep(_kind) * row;
    return _kind == RTLCTimingIdle ? RTLCTimingCompactDigits(value) : RTLCTimingDigits(value);
}
- (void)pickerView:(UIPickerView *)picker didSelectRow:(NSInteger)row inComponent:(NSInteger)component {
    NSInteger value = RTLCTimingMin(_kind) + RTLCTimingStep(_kind) * row;
    [_panel applyTimingKind:_kind value:RTLCTimingClamp(_kind, value)];
}
@end

// Keep timing row geometry in the cell's own layout margins, rather than
// relying on the SDK-dependent accessory-view reservation.
static UITableViewCell *RTLCMakeTimingCell(id target, SEL action) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UILabel *timingLabel = [UILabel new];
    timingLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    timingLabel.adjustsFontForContentSizeCategory = YES;
    timingLabel.textColor = UIColor.labelColor;
    timingLabel.numberOfLines = 0;
    timingLabel.isAccessibilityElement = NO; // the value button announces the title and value
    RTLCSetHPriority(timingLabel, UILayoutPriorityDefaultLow);
    UIButton *valueButton = [UIButton buttonWithType:UIButtonTypeSystem];
    valueButton.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    RTLCSetHPriority(valueButton, UILayoutPriorityRequired);
    [valueButton addTarget:target action:action forControlEvents:UIControlEventPrimaryActionTriggered];
    UILabel *unitLabel = [UILabel new];
    unitLabel.text = RTLCText(RTLC_S_SECONDS_UNIT);
    unitLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    unitLabel.adjustsFontForContentSizeCategory = YES;
    unitLabel.textColor = UIColor.secondaryLabelColor;
    unitLabel.isAccessibilityElement = NO;
    RTLCSetHPriority(unitLabel, UILayoutPriorityRequired);
    UIStackView *value = [[UIStackView alloc] initWithArrangedSubviews:@[valueButton, unitLabel]];
    value.alignment = UIStackViewAlignmentCenter;
    value.spacing = 5;
    RTLCSetHPriority(value, UILayoutPriorityRequired);
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[timingLabel, value]];
    row.tag = RTLCTimingRowTag;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 8;
    [cell.contentView addSubview:row];
    RTLCPin(row, cell.contentView.layoutMarginsGuide, nil, 0, NO);
    return cell;
}

// A native settings-style list for new OS hosts using the legacy design.
@interface RTLCLegacyChoiceController : UITableViewController <UIPopoverPresentationControllerDelegate> {
@package
    NSArray<NSString *> *_choices;
    CGFloat _rowHeights[3];
    BOOL _requiresScrolling;
    BOOL _isDepth;
    NSInteger _selectedRow;
    __weak RTLCSettingsController *_panel;
    __weak UIButton *_sourceButton;
}
@end

@implementation RTLCLegacyChoiceController
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; RTLCAnimateLegacyPopover(self, YES); }
- (void)viewWillDisappear:(BOOL)animated { [super viewWillDisappear:animated]; RTLCAnimateLegacyPopover(self, NO); }
- (void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated]; RTLCClearLegacyPopoverAnimation(self); }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.tableView.estimatedRowHeight = 0;
    self.tableView.tableFooterView = [UIView new];
    self.tableView.contentInset = UIEdgeInsetsZero;
    self.tableView.bounces = NO;
    self.tableView.alwaysBounceVertical = NO;
    self.tableView.scrollEnabled = _requiresScrolling;
    self.tableView.showsVerticalScrollIndicator = _requiresScrolling;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // Only allow scrolling when accessibility sizing or an unusually small
    // presentation truly makes the list taller than its viewport.
    BOOL overflow = _requiresScrolling || self.tableView.contentSize.height > CGRectGetHeight(self.tableView.bounds) + 2;
    self.tableView.scrollEnabled = overflow;
    self.tableView.showsVerticalScrollIndicator = overflow;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)path {
    return path.row >= 0 && path.row < 3 && (NSUInteger)path.row < _choices.count ? _rowHeights[path.row] : 44;
}
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller {
    return UIModalPresentationNone;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _choices.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    content.text = _choices[path.row];
    content.textProperties.numberOfLines = 0;
    cell.contentConfiguration = content;
    cell.backgroundColor = UIColor.clearColor;
    cell.tintColor = UIColor.systemBlueColor;
    cell.accessoryType = path.row == _selectedRow ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    if ((NSUInteger)path.row + 1 == _choices.count) {
        // No divider or empty strip after the final native cell.
        cell.separatorInset = UIEdgeInsetsMake(0, MAX(CGRectGetWidth(tableView.bounds), self.preferredContentSize.width) + 1, 0, 0);
    }
    if (path.row == _selectedRow) cell.accessibilityTraits |= UIAccessibilityTraitSelected;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.row < 0 || (NSUInteger)path.row >= _choices.count) return;
    _selectedRow = path.row;
    [_panel selectChoice:(_isDepth ? path.row : (path.row == 0)) isDepth:_isDepth button:_sourceButton];
    [self dismissViewControllerAnimated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
}
@end

@implementation RTLCSettingsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.estimatedSectionFooterHeight = 0;
    self.title = RTLCText(RTLC_S_SETTINGS_TITLE);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(closeSettings)];
}
- (void)beginConfirmedClose {
    if (_s.closingRequested) return;
    _s.closingRequested = YES;
    [_overlay panelWillCloseWithGeneration:_s.generation];
}
- (void)notifyDismiss {
    [_overlay panelDidDismissWithGeneration:_s.generation];
}
- (void)closeSettings {
    if (_s.closingRequested) return;
    [self beginConfirmedClose];
    [self.view endEditing:YES];
    __weak RTLCSettingsController *weakSelf = self;
    [self dismissViewControllerAnimated:YES completion:^{ [weakSelf notifyDismiss]; }];
}
- (void)presentationControllerWillDismiss:(UIPresentationController *)presentationController {
    if (_s.closingRequested || _s.observingInteractiveDismissal) return;
    id<UIViewControllerTransitionCoordinator> coordinator = presentationController.presentedViewController.transitionCoordinator;
    if (!coordinator || !coordinator.isInteractive) return;
    _s.observingInteractiveDismissal = YES;
    __weak RTLCSettingsController *weakSelf = self;
    [coordinator notifyWhenInteractionChangesUsingBlock:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        RTLCSettingsController *panel = weakSelf;
        if (!panel) return;
        panel->_s.observingInteractiveDismissal = NO;
        if (!context.isCancelled) [panel beginConfirmedClose];
    }];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    [self notifyDismiss];
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    static const uint8_t headers[5] = {
        RTLC_S_SEC_APPEARANCE, RTLC_S_SEC_BEHAVIOR, RTLC_S_SEC_ENTRY, RTLC_S_SEC_GLOBAL, RTLC_S_SEC_EXPERIMENTAL
    };
    return (section >= 0 && section < 5) ? RTLCText(headers[section]) : nil;
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = [self tableView:tableView titleForHeaderInSection:section];
    if (!title.length) return nil;
    UITableViewHeaderFooterView *header = [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:nil];
    UIListContentConfiguration *style = [UIListContentConfiguration prominentInsetGroupedHeaderConfiguration];
    style.text = title;
    style.textProperties.color = UIColor.secondaryLabelColor;
    header.contentConfiguration = style;
    return header;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return RTLCSectionCount; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == RTLCGlobalSection) return _s.sharingAvailable ? (_s.sharingEnabled ? 3 : 2) : 1;
    if (section == RTLCBehaviorSection) return _s.idleRetraction ? 5 : 3;
    if (section == RTLCEntrySection) return 2;
    if (section == RTLCPartialResetSection) return RTLCResetAll;
    return section == RTLCAppearanceSection ? 3 : 1;
}
- (NSString *)footerTextForSection:(NSInteger)section {
    if (section == RTLCAppearanceSection) return RTLCText(RTLC_S_FOOTER_APPEARANCE);
    if (section == RTLCGlobalSection) {
        if (!_s.sharingAvailable) return RTLCText(RTLC_S_FOOTER_GLOBAL_UNAVAIL);
        NSString *base = RTLCText(RTLC_S_FOOTER_GLOBAL_BASE);
        if (!_s.sharingHasProfile) {
            base = [NSString stringWithFormat:@"%@%@%@", RTLCText(RTLC_S_FOOTER_GLOBAL_INTRO),
                    RTLCText(RTLC_S_WORD_SPACE), base];
        }
        return _s.sharingEnabled
            ? [NSString stringWithFormat:@"%@\n\n%@", base, RTLCText(RTLC_S_FOOTER_GLOBAL_EXCL)] : base;
    }
    if (section == RTLCPartialResetSection) return RTLCText(RTLC_S_FOOTER_PARTIAL_RESET);
    if (section == RTLCFullResetSection) return RTLCText(RTLC_S_FOOTER_FULL_RESET);
    return nil;
}
- (void)refreshCaptureFooter {
    for (NSUInteger i = 0; i < _captureFooterLabels.count; ++i) {
        UILabel *label = _captureFooterLabels[i];
        BOOL visible = i == (NSUInteger)_s.captureStatus;
        label.alpha = visible ? 1 : 0;
        label.accessibilityElementsHidden = !visible;
    }
}
- (void)refreshBehaviorFooter {
    NSUInteger selected = (_s.islandAvoidance ? 2 : 0) + (_s.idleRetraction ? 1 : 0);
    for (NSUInteger i = 0; i < _behaviorFooterLabels.count; ++i) {
        _behaviorFooterLabels[i].alpha = i == selected ? 1 : 0;
        _behaviorFooterLabels[i].accessibilityElementsHidden = i != selected;
    }
}
- (NSArray<NSString *> *)footerMessagesForSection:(NSInteger)section {
    if (section == RTLCBehaviorSection) {
        NSString *drag = RTLCText(RTLC_S_BEH_DRAG_HINT);
        NSArray *landscape = @[RTLCText(RTLC_S_BEH_ISLAND_OFF), RTLCText(RTLC_S_BEH_ISLAND_ON)];
        NSArray *idle = @[RTLCText(RTLC_S_BEH_IDLE_OFF), RTLCText(RTLC_S_BEH_IDLE_ON)];
        NSMutableArray *messages = [NSMutableArray arrayWithCapacity:4];
        for (NSString *rotation in landscape) for (NSString *retraction in idle)
            [messages addObject:[NSString stringWithFormat:@"%@ %@\n\n%@", drag, rotation, retraction]];
        return messages;
    }
    if (section == RTLCEntrySection) return @[RTLCText(RTLC_S_FOOTER_ENTRY)];
    if (section != RTLCCaptureSection) {
        NSString *value = [self footerTextForSection:section];
        return value ? @[value] : @[];
    }
    return @[RTLCText(RTLC_S_CAPTURE_OFF), RTLCText(RTLC_S_CAPTURE_UNAVAIL), RTLCText(RTLC_S_CAPTURE_READY)];
}
- (UIFont *)footerFont {
    return [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote compatibleWithTraitCollection:self.traitCollection];
}
- (UILayoutGuide *)titleGuideInView:(UIView *)view {
    if ([view isKindOfClass:UIListContentView.class]) return ((UIListContentView *)view).textLayoutGuide;
    for (UIView *child in view.subviews) {
        UILayoutGuide *guide = [self titleGuideInView:child];
        if (guide) return guide;
    }
    return nil;
}
- (UIEdgeInsets)footerTextInsetsForTableView:(UITableView *)tableView section:(NSInteger)section {
    UIEdgeInsets safe = tableView.safeAreaInsets;
    NSNumber *measured = nil;
    if (fabs(_s.footerAlignmentTableWidth - CGRectGetWidth(tableView.bounds)) < 0.5) {
        measured = _footerLeadingBySection[@(section)] ?: _footerLeadingBySection.allValues.firstObject;
    }
    // Before the rows have been laid out, use the nominal inset for height measurement only.
    CGFloat inset = measured ? measured.doubleValue : 36;
    return UIEdgeInsetsMake(RTLCFooterTopInset, safe.left + inset, RTLCFooterBottomInset, safe.right + inset);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UITableView *table = self.tableView;
    CGFloat width = CGRectGetWidth(table.bounds);
    if (!_footerLeadingBySection || fabs(_s.footerAlignmentTableWidth - width) >= 0.5) {
        _s.footerAlignmentTableWidth = width;
        _footerLeadingBySection = [NSMutableDictionary dictionary];
    }
    BOOL rtl = table.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    UIEdgeInsets safe = table.safeAreaInsets;
    CGFloat safeMinX = CGRectGetMinX(table.bounds) + safe.left;
    CGFloat safeMaxX = CGRectGetMaxX(table.bounds) - safe.right;
    for (UITableViewCell *cell in table.visibleCells) {
        NSIndexPath *path = [table indexPathForCell:cell];
        if (!path) continue;
        BOOL standardRow = path.section != RTLCAppearanceSection && path.section < RTLCPartialResetSection;
        UILayoutGuide *guide = (standardRow ? [self titleGuideInView:cell.contentView] : nil)
                               ?: cell.contentView.layoutMarginsGuide;
        if (!guide.owningView || CGRectIsEmpty(guide.layoutFrame)) continue;
        CGRect title = [guide.owningView convertRect:guide.layoutFrame toView:table];
        CGFloat inset = rtl ? safeMaxX - CGRectGetMaxX(title) : CGRectGetMinX(title) - safeMinX;
        if (inset >= 0 && inset < width / 3) _footerLeadingBySection[@(path.section)] = @(inset);
    }
    for (NSInteger section = 0; section < table.numberOfSections; ++section) {
        UIView *content = [table footerViewForSection:section].contentView;
        if (!content || CGRectIsEmpty(content.bounds)) continue;
        UIEdgeInsets insets = [self footerTextInsetsForTableView:table section:section];
        // The footer itself can already be inset. Convert from table space to avoid counting its inset twice.
        CGRect frame = [content convertRect:content.bounds toView:table];
        insets.left = MAX(0, CGRectGetMinX(table.bounds) + insets.left - CGRectGetMinX(frame));
        insets.right = MAX(0, CGRectGetMaxX(frame) - (CGRectGetMaxX(table.bounds) - insets.right));
        if (!UIEdgeInsetsEqualToEdgeInsets(content.layoutMargins, insets)) content.layoutMargins = insets;
    }
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    NSArray<NSString *> *messages = [self footerMessagesForSection:section];
    if (!messages.count) return CGFLOAT_MIN;
    UIEdgeInsets insets = [self footerTextInsetsForTableView:tableView section:section];
    CGFloat width = CGRectGetWidth(tableView.bounds) - insets.left - insets.right;
    if (width <= 0) return UITableViewAutomaticDimension;
    UIFont *font = [self footerFont];
    CGFloat textHeight = font.lineHeight;
    for (NSString *message in messages) {
        CGRect size = [message boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                            options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
                                         attributes:@{NSFontAttributeName: font} context:nil];
        textHeight = MAX(CGRectGetHeight(size), textHeight);
    }
    return ceil(textHeight) + insets.top + insets.bottom;
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    NSArray<NSString *> *messages = [self footerMessagesForSection:section];
    if (!messages.count) return nil;
    UITableViewHeaderFooterView *footer = [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:nil];
    footer.contentView.insetsLayoutMarginsFromSafeArea = NO;
    footer.contentView.layoutMargins = UIEdgeInsetsMake(RTLCFooterTopInset, 0, RTLCFooterBottomInset, 0);
    UILayoutGuide *margins = footer.contentView.layoutMarginsGuide;
    NSMutableArray<UILabel *> *labels = [NSMutableArray arrayWithCapacity:messages.count];
    UIFont *font = [self footerFont];
    for (NSString *message in messages) {
        UILabel *label = [UILabel new];
        label.numberOfLines = 0;
        label.font = font;
        label.adjustsFontForContentSizeCategory = YES;
        label.textColor = UIColor.secondaryLabelColor;
        label.text = message;
        label.isAccessibilityElement = YES;
        [footer.contentView addSubview:label];
        RTLCPin(label, margins, nil, 0, YES);
        [labels addObject:label];
    }
    // Keep the height of the longest status while showing just the current one.
    if (section == RTLCCaptureSection) {
        _captureFooterLabels = [labels copy];
        [self refreshCaptureFooter];
    } else if (section == RTLCBehaviorSection) {
        _behaviorFooterLabels = [labels copy];
        [self refreshBehaviorFooter];
    } else if (section == RTLCGlobalSection) {
        _globalFooterLabel = labels.firstObject;
    }
    return footer;
}
- (void)updateCaptureStatus:(RTLCCaptureStatus)status {
    if (_s.captureStatus == status) return;
    _s.captureStatus = status;
    BOOL was = RTLCBeginNoAnim();
    [self refreshCaptureFooter];
    RTLCEndNoAnim(was);
}
- (void)commitSettings { [_overlay panelDidUpdateSettings:self]; }
- (NSString *)appearanceName:(NSInteger)row {
    static const uint8_t ids[3] = { RTLC_S_APP_SIZE, RTLC_S_APP_ACTIVE, RTLC_S_APP_IDLE };
    return RTLCText(ids[row == 0 ? 0 : row == 1 ? 1 : 2]);
}
- (NSInteger)appearancePercent:(NSInteger)row {
    return row == 0 ? _s.sizePercent : row == 1 ? _s.activePercent : RTLCEffectiveIdle((int)_s.activePercent, (int)_s.idlePercent);
}
- (void)configureIdleRange:(UISlider *)slider activePercent:(float)activePercent {
    if (!slider) return;
    float max = RTLCIdleFraction(activePercent);
    if (@available(iOS 26.0, *)) {
        UISliderTrackConfiguration *track = slider.trackConfiguration;
        if (track && fabsf(track.maximumEnabledValue - max) > 0.0001f) {
            track.maximumEnabledValue = max;
            slider.trackConfiguration = track;
        }
    } else {
        slider.maximumValue = max > 0 ? max : 1;
    }
    slider.enabled = max > 0;
}
- (void)updateAppearanceControls:(NSInteger)row synchronizeSlider:(BOOL)sync {
    const NSInteger value = [self appearancePercent:row];
    UISlider *slider = (UISlider *)[self.tableView viewWithTag:100 + row];
    UIButton *number = (UIButton *)[self.tableView viewWithTag:200 + row];
    if (row == 2 && !_s.followingActiveSlider) [self configureIdleRange:slider activePercent:_s.activePercent];
    float display = RTLCAppearanceSliderFraction(row, value);
    if (sync && slider && fabsf(slider.value - display) > 0.0001f) [slider setValue:display animated:NO];
    NSString *formatted = RTLCPercent((int)value);
    if (![slider.accessibilityValue isEqualToString:formatted]) slider.accessibilityValue = formatted;
    if (number && ![number.configuration.attributedTitle.string isEqualToString:formatted]) {
        UIButtonConfiguration *config = number.configuration;
        config.attributedTitle = RTLCPercentTitle(formatted);
        number.configuration = config;
        number.accessibilityValue = formatted;
    }
}
- (void)setAppearanceRow:(NSInteger)row percent:(double)raw settle:(BOOL)settle {
    NSInteger lower = row == 0 ? RTLCFineSizeMin : RTLCFineOpacityMin;
    NSInteger upper = row == 0 ? RTLCFineSizeMax : row == 2 ? _s.activePercent : RTLCFineOpacityMax;
    NSInteger value = RTLCFinePercent(raw, (int)lower, (int)upper);
    _s.previewIdle = row == 2;
    NSInteger prior = [self appearancePercent:row], priorIdle = _s.idlePercent;
    if (row == 0) _s.sizePercent = value;
    else if (row == 1) _s.activePercent = value;
    else _s.idlePercent = value;
    [self updateAppearanceControls:row synchronizeSlider:settle];
    if (row == 1 && prior != _s.activePercent) [self updateAppearanceControls:2 synchronizeSlider:!_s.followingActiveSlider];
    if (prior != [self appearancePercent:row] || priorIdle != _s.idlePercent || settle) [self commitSettings];
}
- (void)applySlider:(UISlider *)slider settle:(BOOL)settle {
    NSInteger row = slider.tag - 100;
    double raw = RTLCAppearanceSliderPercent(row, slider.value);
    if (row == 2 && RTLCFinePercent(raw, RTLCFineOpacityMin, (int)_s.activePercent) == [self appearancePercent:2]) {
        // Touching an already capped knob must not overwrite the stored preference.
        if (settle || raw > _s.activePercent + 0.001) [self updateAppearanceControls:2 synchronizeSlider:YES];
        return;
    }
    [self setAppearanceRow:row percent:raw settle:settle];
}
- (void)previewLinkedIdleThumb:(float)activePercent {
    _s.activeThumbPercent = activePercent;
    if (_s.idlePreviewQueued) return;
    _s.idlePreviewQueued = YES;
    __weak RTLCSettingsController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        RTLCSettingsController *panel = weakSelf;
        if (!panel) return;
        panel->_s.idlePreviewQueued = NO;
        if (!panel->_s.followingActiveSlider) return;
        UISlider *idle = (UISlider *)[panel.tableView viewWithTag:102];
        if (!idle) return;
        float cap = panel->_s.activeThumbPercent;
        float position = RTLCIdleFraction(fmin(cap, panel->_s.idlePercent));
        BOOL was = RTLCBeginNoAnim();
        [panel configureIdleRange:idle activePercent:cap];
        if (fabsf(idle.value - position) > 0.0001f) [idle setValue:position animated:NO];
        RTLCEndNoAnim(was);
    });
}
- (void)dragAppearance:(RTLCSettingsSlider *)slider {
    if (slider->_ignoresTracking) return;
    if (@available(iOS 26.0, *)) {
        if (slider.isTracking) {
            double raw = RTLCAppearanceSliderPercent(slider.tag - 100, slider.value);
            if (slider.tag == 102) raw = fmin(raw, _s.activePercent);
            if (RTLCSliderTickCrossed(&slider->_tickFeedback, raw)) {
                [_sliderFeedback selectionChanged];
                [_sliderFeedback prepare];
            }
        }
    }
    if (slider.tag == 101 && _s.followingActiveSlider)
        [self previewLinkedIdleThumb:(float)RTLCAppearanceSliderPercent(1, slider.value)];
    [self applySlider:slider settle:NO];
}
- (void)finishAppearance:(RTLCSettingsSlider *)slider {
    _s.appearanceTracking = NO;
    BOOL needsCommit = YES;
    if (!slider->_ignoresTracking) {
        if (slider.tag == 101) _s.followingActiveSlider = NO;
        // The capped idle knob's early return does not call commitSettings.
        needsCommit = slider.tag == 102 &&
            RTLCFinePercent(RTLCIdlePercentFromFraction(slider.value), RTLCFineOpacityMin, (int)_s.activePercent) == [self appearancePercent:2];
        [self applySlider:slider settle:YES];
        if (slider.tag == 101) [self updateAppearanceControls:2 synchronizeSlider:YES];
    }
    if (needsCommit) [self commitSettings];
}
- (void)cancelAppearance:(UISlider *)slider {
    _s.appearanceTracking = NO;
    if (slider.tag == 101) {
        _s.followingActiveSlider = NO;
        [self updateAppearanceControls:2 synchronizeSlider:YES];
    }
    [self commitSettings];
}
- (void)startAppearance:(RTLCSettingsSlider *)slider {
    _s.appearanceTracking = YES;
    [self.view endEditing:YES];
    if (@available(iOS 26.0, *)) {
        double raw = RTLCAppearanceSliderPercent(slider.tag - 100, slider.value);
        if (slider.tag == 102) raw = fmin(_s.activePercent, raw);
        slider->_tickFeedback = (RTLCSliderTickFeedback){raw, 0};
        if (!_sliderFeedback) _sliderFeedback = [UISelectionFeedbackGenerator new];
        [_sliderFeedback prepare];
    }
    _s.followingActiveSlider = slider.tag == 101;
    _s.previewIdle = slider.tag == 102;
    [self commitSettings];
}
- (void)enterAppearance:(UIButton *)button {
    NSInteger row = button.tag - 200, lo = row == 0 ? RTLCFineSizeMin : RTLCFineOpacityMin;
    NSInteger hi = row == 0 ? RTLCFineSizeMax : row == 2 ? _s.activePercent : RTLCFineOpacityMax;
    NSString *name = [self appearanceName:row];
    NSString *message = [NSString stringWithFormat:RTLCText(RTLC_S_ENTER_PCT_MSG), (long)lo, (long)hi];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:name
        message:message preferredStyle:UIAlertControllerStyleAlert];
    NSInteger current = [self appearancePercent:row];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.text = [NSString stringWithFormat:@"%ld", (long)current];
        field.accessibilityLabel = name;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(RTLC_S_CANCEL) style:UIAlertActionStyleCancel handler:nil]];
    __weak RTLCSettingsController *weakSelf = self;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(RTLC_S_APPLY) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *entry = weakAlert.textFields.firstObject.text;
        if (!entry.length) return;
        NSScanner *scanner = [NSScanner scannerWithString:entry];
        NSInteger value = 0;
        if (![scanner scanInteger:&value] || !scanner.isAtEnd) return;
        RTLCSettingsController *panel = weakSelf;
        if (!panel) return;
        [panel setAppearanceRow:row percent:value settle:NO];
        [panel updateAppearanceControls:row synchronizeSlider:YES];
        [panel commitSettings];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (RTLCSettingsSlider *)makeAppearanceSlider:(NSInteger)row {
    RTLCSettingsSlider *slider = [RTLCSettingsSlider new];
    slider.exclusiveTouch = NO;
    slider.tag = 100 + row;
    slider.minimumValue = 0;
    slider.maximumValue = 1;
    slider.continuous = YES;
    if (@available(iOS 26.0, *)) {
        // Match the working continuous idle slider: explicit normalized
        // configuration, no native detents, and separate 10% haptics.
        UISliderTrackConfiguration *track = [UISliderTrackConfiguration configurationWithTicks:@[]];
        track.allowsTickValuesOnly = NO;
        slider.trackConfiguration = track;
    }
    if (row == 2) [self configureIdleRange:slider activePercent:_s.activePercent];
    NSInteger pct = [self appearancePercent:row];
    slider.value = RTLCAppearanceSliderFraction(row, pct);
    slider.accessibilityLabel = [self appearanceName:row];
    slider.accessibilityValue = RTLCPercent((int)pct);
    [slider addTarget:self action:@selector(startAppearance:) forControlEvents:UIControlEventTouchDown];
    [slider addTarget:self action:@selector(dragAppearance:) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(finishAppearance:)
     forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [slider addTarget:self action:@selector(cancelAppearance:) forControlEvents:UIControlEventTouchCancel];
    return slider;
}
- (void)resetVisibleAppearanceSlider:(NSInteger)row {
    RTLCSettingsSlider *slider = (RTLCSettingsSlider *)[self.tableView viewWithTag:100 + row];
    const float target = RTLCAppearanceSliderFraction(row, [self appearancePercent:row]);
    if (!slider || (!slider.isTracking && fabsf(slider.value - target) <= 0.0001f)) return;
    UIView *parent = slider.superview;
    if (![parent isKindOfClass:UIStackView.class]) return;
    UIStackView *stack = (UIStackView *)parent;
    NSUInteger index = [stack.arrangedSubviews indexOfObjectIdenticalTo:slider];
    if (index == NSNotFound) return;
    // UIKit can keep drawing the old thumb while the original touch is down.
    // Retire only that slider, leaving every row, number, and scroll position intact.
    slider->_ignoresTracking = YES;
    [slider removeTarget:self action:NULL forControlEvents:UIControlEventAllEvents];
    [stack removeArrangedSubview:slider];
    [slider removeFromSuperview];
    [stack insertArrangedSubview:[self makeAppearanceSlider:row] atIndex:index];
}
- (UITableViewCell *)appearanceCell:(NSInteger)row {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSString *name = [self appearanceName:row];
    NSString *value = RTLCPercent((int)[self appearancePercent:row]);
    UILabel *label = [UILabel new];
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    label.text = name;

    UIButtonConfiguration *config = RTLCPillConfig(UIColor.secondaryLabelColor, RTLCPercentTitle(value));
    config.titleLineBreakMode = NSLineBreakByClipping;
    config.image = [UIImage systemImageNamed:@"pencil"
                      withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10
                                                              weight:UIImageSymbolWeightSemibold]];
    config.imagePlacement = NSDirectionalRectEdgeTrailing;
    config.imagePadding = 5;
    UIButton *number = [UIButton buttonWithConfiguration:config primaryAction:nil];
    number.tag = 200 + row;
    number.accessibilityLabel = [NSString stringWithFormat:RTLCText(RTLC_S_EDIT_PCT_A11Y), name];
    number.accessibilityValue = value;
    [number addTarget:self action:@selector(enterAppearance:) forControlEvents:UIControlEventTouchUpInside];
    [number setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    // Size all three chips for the widest formatted value, including the system's padding.
    UIButtonConfiguration *widest = [config copy];
    widest.attributedTitle = RTLCPercentTitle(RTLCPercent(RTLCFineSizeMax));
    UIButton *sizing = [UIButton buttonWithConfiguration:widest primaryAction:nil];
    CGFloat width = MAX(94, ceil(sizing.intrinsicContentSize.width));
    [NSLayoutConstraint activateConstraints:@[
        [number.widthAnchor constraintEqualToConstant:width],
        [number.heightAnchor constraintGreaterThanOrEqualToConstant:36]
    ]];

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[label, number]];
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 8;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header, [self makeAppearanceSlider:row]]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 6;
    [cell.contentView addSubview:stack];
    RTLCPin(stack, cell.contentView.layoutMarginsGuide, nil, 0, NO);
    return cell;
}
- (NSString *)titleForDepth:(NSInteger)depth {
    static const uint8_t ids[3] = { RTLC_S_DEPTH_SHALLOW, RTLC_S_DEPTH_STANDARD, RTLC_S_DEPTH_DEEP };
    return RTLCText(ids[depth == 0 ? 0 : depth == 2 ? 2 : 1]);
}
- (void)selectChoice:(NSInteger)choice isDepth:(BOOL)isDepth button:(UIButton *)button {
    if (isDepth) {
        if (choice == _s.idleDepth) return;
        _s.idleDepth = choice;
        [_overlay panelDidChangeIdleDepth:choice];
    } else {
        BOOL doubleTap = choice != 0;
        if (_s.doubleTapSettings == doubleTap) return;
        _s.doubleTapSettings = doubleTap;
        [_overlay panelDidChangeSettingsGesture:doubleTap];
        [self refreshTimingRows];
    }
    [self updateChoiceButton:button isDepth:isDepth];
}
- (void)updateChoiceButton:(UIButton *)button isDepth:(BOOL)isDepth {
    if (!button) return;
    NSInteger count = isDepth ? 3 : 2;
    NSMutableArray<UIAction *> *actions = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    __weak RTLCSettingsController *weakSelf = self;
    __weak UIButton *weakButton = button;
    for (NSInteger i = 0; i < count; ++i) {
        NSInteger val = isDepth ? i : (i == 0 ? 1 : 0);
        NSString *title = isDepth ? [self titleForDepth:i] : RTLCSettingsGestureTitle(val != 0);
        UIAction *item = [UIAction actionWithTitle:title image:nil identifier:nil
            handler:^(__kindof UIAction *action) {
                [weakSelf selectChoice:val isDepth:isDepth button:weakButton];
            }];
        item.state = (isDepth ? (_s.idleDepth == i) : (_s.doubleTapSettings == (val != 0)))
            ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:item];
    }
    button.menu = RTLCNeedsLegacyChoiceList() ? nil : [UIMenu menuWithTitle:@"" children:actions];
    NSString *value = isDepth ? [self titleForDepth:_s.idleDepth] : RTLCSettingsGestureTitle(_s.doubleTapSettings);
    UIButtonConfiguration *style = button.configuration;
    style.title = value;
    style.titleLineBreakMode = NSLineBreakByTruncatingTail;
    button.configuration = style;
    button.accessibilityValue = value;
}
- (NSInteger)valueForTimingKind:(RTLCTimingKind)kind {
    return kind == RTLCTimingIdle ? _s.idleDelay : kind == RTLCTimingHold ? _s.settingsHold
         : kind == RTLCTimingDrag ? _s.dragHold : _s.settingsDouble;
}
- (void)applyTimingKind:(RTLCTimingKind)kind value:(NSInteger)value {
    if (value == [self valueForTimingKind:kind]) return;
    if (kind == RTLCTimingIdle) _s.idleDelay = value;
    else if (kind == RTLCTimingDrag) _s.dragHold = value;
    else if (kind == RTLCTimingHold) _s.settingsHold = value;
    else _s.settingsDouble = value;
    [_overlay panelDidChangeTiming:kind value:value];
    [self refreshTimingRows];
}
- (void)configureTimingCell:(UITableViewCell *)cell kind:(RTLCTimingKind)kind {
    UIView *rowView = [cell.contentView viewWithTag:RTLCTimingRowTag];
    if (![rowView isKindOfClass:UIStackView.class]) return;
    NSArray<UIView *> *parts = ((UIStackView *)rowView).arrangedSubviews;
    if (parts.count < 2 || ![parts[1] isKindOfClass:UIStackView.class]) return;
    UILabel *label = (UILabel *)parts[0];
    UIButton *chip = (UIButton *)((UIStackView *)parts[1]).arrangedSubviews.firstObject;
    if (!chip) return;
    label.text = RTLCTimingTitle(kind);
    NSInteger value = [self valueForTimingKind:kind];
    UIFont *font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody]
                    scaledFontForFont:[UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightRegular]];
    // Keep the original gray numeric capsule; the picker still uses
    // the system's source-item presentation on modern iOS.
    chip.configuration = RTLCPillConfig(UIColor.labelColor,
        [[NSAttributedString alloc] initWithString:RTLCTimingDigits(value) attributes:@{NSFontAttributeName: font}]);
    chip.tag = kind;
    chip.accessibilityLabel = label.text;
    chip.accessibilityValue = RTLCTimingValue(value);
    [cell setNeedsLayout];
}
- (void)refreshTimingRows {
    [self configureTimingCell:[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:RTLCBehaviorSection]] kind:RTLCTimingDrag];
    if (_s.idleRetraction)
        [self configureTimingCell:[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:RTLCBehaviorSection]] kind:RTLCTimingIdle];
    [self configureTimingCell:[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:1 inSection:RTLCEntrySection]]
                         kind:_s.doubleTapSettings ? RTLCTimingDouble : RTLCTimingHold];
}
- (NSIndexPath *)syncRowPath {
    return _s.sharingAvailable ? [NSIndexPath indexPathForRow:_s.sharingEnabled ? 2 : 1 inSection:RTLCGlobalSection] : nil;
}
- (BOOL)usesGlobalSettings { return _s.sharingEnabled && !_s.sharingExcluded; }
- (NSString *)syncTitleForGlobal:(BOOL)usingGlobal {
    return RTLCText(usingGlobal ? RTLC_S_SYNC_TO_LOCAL : RTLC_S_SYNC_TO_GLOBAL);
}
- (void)confirmProfileSync {
    if (!_s.sharingAvailable || self.presentedViewController) return;
    BOOL usingGlobal = [self usesGlobalSettings];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[self syncTitleForGlobal:usingGlobal]
        message:RTLCText(usingGlobal ? RTLC_S_SYNC_TO_LOCAL_MSG : RTLC_S_SYNC_TO_GLOBAL_MSG)
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(RTLC_S_CANCEL) style:UIAlertActionStyleCancel handler:nil]];
    __weak RTLCSettingsController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(RTLC_S_OVERWRITE) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        RTLCSettingsController *panel = weakSelf;
        if (!panel || [panel->_overlay panel:panel didSyncUsingGlobal:usingGlobal]) return;
        RTLCShowOKAlert(panel, RTLC_S_SYNC_FAIL_TITLE, RTLC_S_SYNC_FAIL_MSG);
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)path {
    return [path isEqual:[self syncRowPath]] && _s.sharingAvailable ? path : nil;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if ([path isEqual:[self syncRowPath]]) [self confirmProfileSync];
}
- (void)openTimingPicker:(UIButton *)chip {
    if (!chip.window || self.presentedViewController) return;
    RTLCTimingKind kind = (RTLCTimingKind)chip.tag;
    RTLCTimingPicker *chooser = [RTLCTimingPicker new];
    chooser->_kind = kind;
    chooser->_initialValue = [self valueForTimingKind:kind];
    chooser->_panel = self;
    UIFont *wheelFont = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleTitle2]
                         scaledFontForFont:[UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightRegular]
                         compatibleWithTraitCollection:self.traitCollection];
    NSDictionary *attributes = @{NSFontAttributeName: wheelFont};
    CGFloat width = 0;
    for (NSInteger value = RTLCTimingMin(kind); value <= RTLCTimingMax(kind); value += RTLCTimingStep(kind)) {
        NSString *digits = kind == RTLCTimingIdle ? RTLCTimingCompactDigits(value) : RTLCTimingDigits(value);
        width = MAX(width, [digits sizeWithAttributes:attributes].width);
    }
    RTLCPresentPopover(self, chooser, chip, CGSizeMake(MAX(88, ceil(width) + 60), 184), YES);
}
- (void)showLegacyChoice:(UIButton *)button {
    if (!RTLCNeedsLegacyChoiceList() || self.presentedViewController || self.navigationController.topViewController != self) return;
    BOOL depth = button.tag == RTLCDepthChoiceTag;
    RTLCLegacyChoiceController *chooser = [[RTLCLegacyChoiceController alloc] initWithStyle:UITableViewStylePlain];
    chooser.title = button.accessibilityLabel;
    chooser->_choices = depth ? @[[self titleForDepth:0], [self titleForDepth:1], [self titleForDepth:2]]
                              : @[RTLCSettingsGestureTitle(YES), RTLCSettingsGestureTitle(NO)];
    chooser->_selectedRow = depth ? _s.idleDepth : (_s.doubleTapSettings ? 0 : 1);
    chooser->_isDepth = depth;
    chooser->_panel = self;
    chooser->_sourceButton = button;
    UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody compatibleWithTraitCollection:self.traitCollection];
    NSDictionary *attrs = @{NSFontAttributeName: font};
    CGFloat widest = 0;
    for (NSString *choice in chooser->_choices) widest = MAX(widest, [choice sizeWithAttributes:attrs].width);
    CGFloat available = CGRectGetWidth(self.view.bounds) - self.view.safeAreaInsets.left - self.view.safeAreaInsets.right;
    CGFloat width = MIN(MAX(128, ceil(widest) + 64), MAX(128, available - 24));
    CGFloat height = 0;
    for (NSUInteger i = 0; i < chooser->_choices.count && i < 3; ++i) {
        CGRect size = [chooser->_choices[i] boundingRectWithSize:CGSizeMake(MAX(64, width - 64), CGFLOAT_MAX)
            options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading attributes:attrs context:nil];
        CGFloat rowHeight = MAX(44, ceil(CGRectGetHeight(size)) + 16);
        chooser->_rowHeights[i] = rowHeight;
        height += rowHeight;
    }
    CGFloat maxHeight = MAX(120, CGRectGetHeight(self.view.bounds) * 0.65);
    chooser->_requiresScrolling = height > maxHeight;
    RTLCPresentPopover(self, chooser, button, CGSizeMake(width, MIN(height, maxHeight)), NO);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == RTLCAppearanceSection) return [self appearanceCell:path.row];
    if ((path.section == RTLCBehaviorSection && (path.row == 0 || path.row == 3)) ||
        (path.section == RTLCEntrySection && path.row == 1)) {
        RTLCTimingKind kind = path.section == RTLCBehaviorSection
            ? (path.row == 0 ? RTLCTimingDrag : RTLCTimingIdle)
            : (_s.doubleTapSettings ? RTLCTimingDouble : RTLCTimingHold);
        UITableViewCell *timing = RTLCMakeTimingCell(self, @selector(openTimingPicker:));
        [self configureTimingCell:timing kind:kind];
        return timing;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    if ([path isEqual:[self syncRowPath]]) {
        content.text = [self syncTitleForGlobal:[self usesGlobalSettings]];
        content.textProperties.color = _s.sharingAvailable ? UIColor.systemBlueColor : UIColor.tertiaryLabelColor;
        content.textProperties.numberOfLines = 0;
        cell.contentConfiguration = content;
        cell.selectionStyle = _s.sharingAvailable ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        cell.accessibilityTraits |= _s.sharingAvailable ? UIAccessibilityTraitButton : (UIAccessibilityTraitButton | UIAccessibilityTraitNotEnabled);
        return cell;
    }
    BOOL depthRow = path.section == RTLCBehaviorSection && path.row == 4;
    if (depthRow || (path.section == RTLCEntrySection && path.row == 0)) {
        content.text = RTLCText(depthRow ? RTLC_S_ROW_DEPTH : RTLC_S_ROW_TRIGGER);
        content.textProperties.numberOfLines = 0;
        cell.contentConfiguration = content;

        UIButton *mode = [UIButton buttonWithType:UIButtonTypeSystem];
        UIButtonConfiguration *style = [UIButtonConfiguration plainButtonConfiguration];
        style.baseForegroundColor = UIColor.secondaryLabelColor;
        style.contentInsets = NSDirectionalEdgeInsetsMake(0, 8, 0, 0);
        BOOL legacy = RTLCNeedsLegacyChoiceList();
        if (@available(iOS 16.0, *)) {
            style.indicator = UIButtonConfigurationIndicatorPopup;
        } else {
            // iOS 15 predates the public indicator configuration. Keep the
            // native menu but display its indicator with a system symbol.
            style.image = [UIImage systemImageNamed:@"chevron.up.chevron.down"
                withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightMedium]];
            style.imagePlacement = NSDirectionalRectEdgeTrailing;
            style.imagePadding = 6;
        }
        mode.configuration = style;
        mode.tintColor = UIColor.secondaryLabelColor;
        mode.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        mode.titleLabel.adjustsFontForContentSizeCategory = YES;
        mode.showsMenuAsPrimaryAction = !legacy;
        if (@available(iOS 16.0, *)) mode.changesSelectionAsPrimaryAction = !legacy;
        if (legacy) {
            mode.tag = depthRow ? RTLCDepthChoiceTag : RTLCEntryChoiceTag;
            [mode addTarget:self action:@selector(showLegacyChoice:) forControlEvents:UIControlEventPrimaryActionTriggered];
        }
        mode.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
        mode.accessibilityLabel = content.text;
        [self updateChoiceButton:mode isDepth:depthRow];

        // Size for every choice so selecting a longer label never shifts the indicator.
        UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        NSDictionary *attributes = @{NSFontAttributeName: font};
        NSArray<NSString *> *choices = depthRow
            ? @[[self titleForDepth:0], [self titleForDepth:1], [self titleForDepth:2]]
            : @[RTLCSettingsGestureTitle(NO), RTLCSettingsGestureTitle(YES)];
        CGFloat widestChoice = 0;
        for (NSString *choice in choices) widestChoice = MAX(widestChoice, [choice sizeWithAttributes:attributes].width);
        CGFloat available = CGRectGetWidth(tableView.bounds) - tableView.safeAreaInsets.left - tableView.safeAreaInsets.right;
        CGFloat accessoryWidth = MIN(ceil(widestChoice) + 44, MAX(90, floor(available * 0.50)));
        mode.frame = CGRectMake(0, 0, accessoryWidth, MAX(44, ceil(font.lineHeight)));
        cell.accessoryView = mode;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (path.section >= RTLCPartialResetSection) {
        RTLCResetScope scope = path.section == RTLCFullResetSection ? RTLCResetAll : (RTLCResetScope)path.row;
        content.text = RTLCResetTitle(scope);
        content.textProperties.color = UIColor.clearColor;
        cell.contentConfiguration = content;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.isAccessibilityElement = NO;
        cell.contentView.accessibilityElementsHidden = YES;

        // The standard table content owns the row height; the button only handles touches.
        UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
        reset.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
        reset.tintColor = UIColor.systemBlueColor;
        reset.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        reset.titleLabel.adjustsFontForContentSizeCategory = YES;
        reset.titleLabel.numberOfLines = 0;
        [reset setTitle:content.text forState:UIControlStateNormal];
        reset.isAccessibilityElement = YES;
        reset.exclusiveTouch = NO;
        reset.tag = RTLCResetButtonTagBase + scope;
        [reset addTarget:self action:@selector(restoreDefaults:) forControlEvents:UIControlEventPrimaryActionTriggered];
        [cell addSubview:reset];
        RTLCPin(reset, cell.contentView.layoutMarginsGuide, cell.contentView, 0, NO);
        return cell;
    }
    static const uint8_t toggleTitles[5] = {
        RTLC_S_ROW_IDLE_RETRACT, RTLC_S_ROW_ISLAND_AVOID, RTLC_S_ROW_CAPTURE_HIDE,
        RTLC_S_ROW_GLOBAL_SYNC, RTLC_S_ROW_GLOBAL_EXCL
    };
    UISwitch *toggle = [UISwitch new];
    NSInteger tag = path.section == RTLCGlobalSection ? 3 + path.row
                  : path.section == RTLCCaptureSection ? 2 : (path.row == 2 ? 0 : 1);
    toggle.tag = tag;
    content.text = RTLCText(toggleTitles[tag]);
    BOOL on = tag == 3 ? _s.sharingEnabled : tag == 4 ? _s.sharingExcluded
            : tag == 0 ? _s.idleRetraction : tag == 1 ? _s.islandAvoidance : _s.captureRequested;
    toggle.on = on;
    if (tag == 3) toggle.enabled = _s.sharingAvailable;
    toggle.accessibilityLabel = content.text;
    [toggle addTarget:self action:@selector(changeSwitch:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.contentConfiguration = content;
    return cell;
}
- (void)changeSwitch:(UISwitch *)sender {
    if (sender.tag >= 3) {
        if (![_overlay panel:self didChangeSharing:(sender.tag == 3) enabled:sender.isOn]) {
            [sender setOn:!sender.isOn animated:YES];
            RTLCShowOKAlert(self, RTLC_S_SAVE_FAIL_TITLE, RTLC_S_SAVE_FAIL_MSG);
        }
        return;
    }
    if (sender.tag == 0) {
        BOOL previous = _s.idleRetraction;
        _s.idleRetraction = sender.isOn;
        if (previous != _s.idleRetraction) {
            NSArray *paths = @[[NSIndexPath indexPathForRow:3 inSection:RTLCBehaviorSection],
                               [NSIndexPath indexPathForRow:4 inSection:RTLCBehaviorSection]];
            BOOL was = RTLCBeginNoAnim();
            if (_s.idleRetraction) [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
            else [self.tableView deleteRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
            RTLCEndNoAnim(was);
        }
    } else if (sender.tag == 1) _s.islandAvoidance = sender.isOn;
    else _s.captureRequested = sender.isOn;
    [self refreshBehaviorFooter];
    [self commitSettings];
}
- (void)syncVisibleSettingSwitch:(BOOL)value section:(NSInteger)section row:(NSInteger)row {
    UISwitch *toggle = (UISwitch *)[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]].accessoryView;
    // Don't restart the animation on the switch the user just moved.
    if (toggle && toggle.isOn != value) [toggle setOn:value animated:NO];
}
- (void)refreshVisibleProfileAfterSharing:(BOOL)wasSharing idleWasOn:(BOOL)idleWasOn resetting:(BOOL)resetting {
    BOOL was = RTLCBeginNoAnim();
    NSString *footer = [self footerTextForSection:RTLCGlobalSection];
    BOOL footerChanged = _globalFooterLabel && ![_globalFooterLabel.text isEqualToString:footer];
    if (_s.sharingEnabled != wasSharing || _s.idleRetraction != idleWasOn || footerChanged) {
        _globalFooterLabel.text = footer;
        [self.tableView beginUpdates];
        if (_s.sharingEnabled != wasSharing) {
            NSArray *ex = @[[NSIndexPath indexPathForRow:1 inSection:RTLCGlobalSection]];
            if (_s.sharingEnabled) [self.tableView insertRowsAtIndexPaths:ex withRowAnimation:UITableViewRowAnimationNone];
            else [self.tableView deleteRowsAtIndexPaths:ex withRowAnimation:UITableViewRowAnimationNone];
        }
        if (_s.idleRetraction != idleWasOn) {
            NSArray *paths = @[[NSIndexPath indexPathForRow:3 inSection:RTLCBehaviorSection],
                               [NSIndexPath indexPathForRow:4 inSection:RTLCBehaviorSection]];
            if (_s.idleRetraction) [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
            else [self.tableView deleteRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
        }
        [self.tableView endUpdates];
    }
    for (NSInteger row = 0; row < 3; ++row) {
        UISlider *slider = (UISlider *)[self.tableView viewWithTag:100 + row];
        if (resetting || slider.isTracking) [self resetVisibleAppearanceSlider:row];
        [self updateAppearanceControls:row synchronizeSlider:YES];
    }
    [self syncVisibleSettingSwitch:_s.idleRetraction section:RTLCBehaviorSection row:2];
    [self syncVisibleSettingSwitch:_s.islandAvoidance section:RTLCBehaviorSection row:1];
    UITableViewCell *modeCell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:RTLCEntrySection]];
    [self updateChoiceButton:(UIButton *)modeCell.accessoryView isDepth:NO];
    [self refreshTimingRows];
    if (_s.idleRetraction) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:4 inSection:RTLCBehaviorSection]];
        [self updateChoiceButton:(UIButton *)cell.accessoryView isDepth:YES];
    }
    [self refreshBehaviorFooter];
    [self syncVisibleSettingSwitch:_s.captureRequested section:RTLCCaptureSection row:0];
    [self syncVisibleSettingSwitch:_s.sharingEnabled section:RTLCGlobalSection row:0];
    if (_s.sharingEnabled) [self syncVisibleSettingSwitch:_s.sharingExcluded section:RTLCGlobalSection row:1];
    NSIndexPath *syncPath = [self syncRowPath];
    if (syncPath) [self.tableView reloadRowsAtIndexPaths:@[syncPath] withRowAnimation:UITableViewRowAnimationNone];
    [self.tableView layoutIfNeeded];
    RTLCEndNoAnim(was);
}
- (void)performRestoreDefaults:(RTLCResetScope)scope {
    if ([_overlay panel:self didResetScope:scope]) return;
    RTLCShowOKAlert(self, RTLC_S_RESET_FAIL_TITLE, RTLC_S_RESET_FAIL_MSG);
}
- (void)restoreDefaults:(UIButton *)sender {
    RTLCResetScope scope = (RTLCResetScope)(sender.tag - RTLCResetButtonTagBase);
    if (scope < RTLCResetPosition || scope > RTLCResetAll || self.presentedViewController) return;
    static const uint8_t msgIDs[4] = {
        RTLC_S_RESET_POS_MSG, RTLC_S_RESET_APP_MSG, RTLC_S_RESET_BEH_MSG, RTLC_S_RESET_ALL_MSG
    };
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:RTLCResetTitle(scope)
        message:RTLCText(msgIDs[scope]) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(RTLC_S_CANCEL) style:UIAlertActionStyleCancel handler:nil]];
    __weak RTLCSettingsController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(scope == RTLCResetAll ? RTLC_S_RESET_ALL_CONFIRM : RTLC_S_RESET_CONFIRM)
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [weakSelf performRestoreDefaults:scope];
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

static char RTLCGeometryContext;

@implementation RTLCEdgeOverlay
- (NSDictionary *)readEffectiveProfile {
    NSDictionary *state = RTLCSharedRead(_sharedProfileURL);
    _s.usingSharedProfile = RTLCSharedApplies(state, _sharedAppID);
    NSDictionary *profile = _s.usingSharedProfile ? RTLCSharedDictionary(state[RTLCSharedProfileKey]) : RTLCLocalProfile();
    _s.leading = [RTLCProfileNumber(profile, RTLCKeySide) boolValue];
    NSNumber *height = RTLCProfileNumber(profile, RTLCKeyHeight);
    NSNumber *legacy = RTLCProfileNumber(profile, RTLCKeyLegacyHeight);
    _s.legacyHeight = !height && legacy != nil;
    _s.usesDefaultDockHeight = !height && !legacy;
    double saved = (height ?: legacy ?: @0.6).doubleValue;
    _s.fraction = isfinite(saved) ? bounded(saved, 0, 1) : 0.6;
    _s.idleRetraction = (RTLCProfileNumber(profile, RTLCKeyIdle) ?: @YES).boolValue;
    _s.idleDelay = RTLCTimingClamp(RTLCTimingIdle, (RTLCProfileNumber(profile, RTLCKeyIdleDelay) ?: @(RTLCTimingDefault(RTLCTimingIdle))).integerValue);
    _s.dragHold = RTLCTimingClamp(RTLCTimingDrag, (RTLCProfileNumber(profile, RTLCKeyDragHold) ?: @(RTLCTimingDefault(RTLCTimingDrag))).integerValue);
    _s.idleDepth = MAX(0, MIN(2, (RTLCProfileNumber(profile, RTLCKeyIdleDepth) ?: @1).integerValue));
    _s.settingsHold = RTLCTimingClamp(RTLCTimingHold, (RTLCProfileNumber(profile, RTLCKeySettingsHold) ?: @(RTLCTimingDefault(RTLCTimingHold))).integerValue);
    _s.settingsDouble = RTLCTimingClamp(RTLCTimingDouble, (RTLCProfileNumber(profile, RTLCKeySettingsDouble) ?: @(RTLCTimingDefault(RTLCTimingDouble))).integerValue);
    _s.islandAvoidance = (RTLCProfileNumber(profile, RTLCKeyIsland) ?: @YES).boolValue;
    _s.captureRequested = [RTLCProfileNumber(profile, RTLCKeyCapture) boolValue];
    _s.doubleTapSettings = (RTLCProfileNumber(profile, RTLCKeySettingsGesture) ?: @YES).boolValue;
    [self updateSettingsAccessibilityHint];
    NSNumber *size = RTLCProfileNumber(profile, RTLCKeySize), *opacity = RTLCProfileNumber(profile, RTLCKeyOpacity);
    NSInteger previousSize = size ? RTLCSizePercent(size.doubleValue) : 100;
    NSInteger previousOpacity = opacity ? RTLCOpacityPercent(opacity.doubleValue) : 100;
    _s.sizePercent = RTLCFinePercent((RTLCProfileNumber(profile, RTLCKeySizePercent) ?: @(previousSize)).doubleValue, RTLCFineSizeMin, RTLCFineSizeMax);
    _s.activePercent = RTLCFinePercent((RTLCProfileNumber(profile, RTLCKeyActivePercent) ?: @(previousOpacity)).doubleValue, RTLCFineOpacityMin, RTLCFineOpacityMax);
    _s.idlePercent = RTLCFinePercent((RTLCProfileNumber(profile, RTLCKeyIdlePercent) ?: @(_s.activePercent)).doubleValue, RTLCFineOpacityMin, RTLCFineOpacityMax);
    return state;
}
- (NSDictionary *)refreshEffectiveProfile {
    BOOL leading = _s.leading, capture = _s.captureRequested, island = _s.islandAvoidance;
    BOOL defaultHeight = _s.usesDefaultDockHeight;
    NSInteger size = _s.sizePercent;
    CGFloat fraction = _s.fraction;
    NSDictionary *state = [self readEffectiveProfile];
    if (size != _s.sizePercent) [self resizeButton];
    if (capture != _s.captureRequested) {
        _s.captureAttempted = NO;
        [self refreshCaptureLayer];
    }
    if (leading != _s.leading || fraction != _s.fraction || island != _s.islandAvoidance ||
        defaultHeight != _s.usesDefaultDockHeight) _s.landscapeFraction = NAN;
    [self setNeedsLayout];
    [self wakeOverlay];
    return state;
}
- (void)persistProfilePatch:(NSDictionary *)patch {
    RTLCWriteEffectivePatch(_sharedProfileURL, _sharedAppID, _s.usingSharedProfile,
                            NSUserDefaults.standardUserDefaults, patch);
}
- (void)applyProfileToPanel:(RTLCSettingsController *)panel state:(NSDictionary *)state {
    panel->_s.sharingAvailable = _sharedProfileURL != nil && _sharedAppID.length > 0;
    panel->_s.sharingEnabled = panel->_s.sharingAvailable && RTLCSharedEnabled(state);
    panel->_s.sharingExcluded = panel->_s.sharingAvailable && RTLCSharedExcluded(state, _sharedAppID);
    panel->_s.sharingHasProfile = panel->_s.sharingAvailable && RTLCSharedHasProfile(state);
    panel->_s.idleRetraction = _s.idleRetraction;
    panel->_s.idleDelay = _s.idleDelay;
    panel->_s.dragHold = _s.dragHold;
    panel->_s.idleDepth = _s.idleDepth;
    panel->_s.settingsHold = _s.settingsHold;
    panel->_s.settingsDouble = _s.settingsDouble;
    panel->_s.islandAvoidance = _s.islandAvoidance;
    panel->_s.captureRequested = _s.captureRequested;
    panel->_s.doubleTapSettings = _s.doubleTapSettings;
    panel->_s.sizePercent = _s.sizePercent;
    panel->_s.activePercent = _s.activePercent;
    panel->_s.idlePercent = _s.idlePercent;
    [panel updateCaptureStatus:_s.captureStatus];
    panel->_s.previewIdle = NO;
    panel->_s.appearanceTracking = NO;
}
- (void)updateLegacyOutlineColor {
    if (_s.usesNativeGlass || !_glass) return;
    UIColor *stroke = [UIColor.separatorColor resolvedColorWithTraitCollection:self.traitCollection];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _glass.layer.borderWidth = 0.5;
    _glass.layer.borderColor = stroke.CGColor;
    [CATransaction commit];
}
// Keep the resolved CALayer color current on both older and newer iOS.
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [super traitCollectionDidChange:previousTraitCollection];
#pragma clang diagnostic pop
    if (!previousTraitCollection ||
        [self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
        [self updateLegacyOutlineColor];
    }
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = RTLCText(RTLC_S_A11Y_RETURN);
    self.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc]
        initWithName:RTLCText(RTLC_S_SETTINGS_TITLE) target:self selector:@selector(accessSettings:)]];

    _sharedProfileURL = RTLCSharedProfileURL();
    _sharedAppID = [RTLCSharedAppIdentifier() copy];
    _s.landscapeFraction = NAN;
    [self readEffectiveProfile];

    _carrier = [[UIView alloc] initWithFrame:CGRectMake(0, 0, RTLCFineSizeWidth((int)_s.sizePercent), RTLCFineSizeHeight((int)_s.sizePercent))];
    _carrier.alpha = _s.activePercent / 100.0;
    _s.usesNativeGlass = RTLCUsesModernDesign();
    [self addSubview:_carrier];

    if (@available(iOS 26.0, *)) {
        if (_s.usesNativeGlass) {
            UIGlassEffect *material = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
            material.interactive = YES;
            _glass = [[UIVisualEffectView alloc] initWithEffect:material];
            _glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
        }
    }
    if (!_glass) {
        _s.usesNativeGlass = NO;
        _glass = [[UIVisualEffectView alloc] initWithEffect:
                  [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        _glass.layer.cornerRadius = RTLCFineSizeWidth((int)_s.sizePercent) / 2;
        _glass.clipsToBounds = YES;
    }
    // Native Liquid Glass provides its own optics. Only traditional blur
    // receives the ordinary, unmasked supplemental shadow.
    if (!_s.usesNativeGlass) {
        _legacyMaterial = [[UIView alloc] initWithFrame:_carrier.bounds];
        _legacyMaterial.backgroundColor = UIColor.clearColor;
        _legacyMaterial.clipsToBounds = NO;
        [_carrier addSubview:_legacyMaterial];
        _legacyMaterial.layer.shadowColor = UIColor.blackColor.CGColor;
        _legacyMaterial.layer.shadowRadius = 2.5;
        _legacyMaterial.layer.shadowOpacity = 0.22;
        _legacyMaterial.layer.shadowOffset = CGSizeZero;
        [self updateShadowGeometry];
    }
    _glass.frame = _carrier.bounds;
    if (@available(iOS 17.5, *)) {
        _holdFeedback = [UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleRigid forView:_glass];
    } else {
        _holdFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid];
    }
    _tapFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    _settingsFeedback = [UISelectionFeedbackGenerator new];
    [(_legacyMaterial ?: _carrier) addSubview:_glass];
    if (!_s.usesNativeGlass) [self updateLegacyOutlineColor];

    RTLCEdgeTouch *touch = [[RTLCEdgeTouch alloc] initWithTarget:self action:@selector(onTouch:)];
    _touch = touch;
    touch->_coordinateView = self;
    touch.delegate = self;
    touch.cancelsTouchesInView = NO;
    touch.delaysTouchesBegan = NO;
    touch.delaysTouchesEnded = NO;
    [_glass addGestureRecognizer:touch];

    // Transient interruptions (Control Center, banners, system alerts) only cancel
    // the current interaction; leaving the foreground suspends the control.
    const __unsafe_unretained NSNotificationName interrupts[] = {
        UIApplicationWillResignActiveNotification, UISceneWillDeactivateNotification
    };
    const __unsafe_unretained NSNotificationName deactivates[] = {
        UIApplicationDidEnterBackgroundNotification, UISceneDidEnterBackgroundNotification, UISceneDidDisconnectNotification
    };
    const __unsafe_unretained NSNotificationName a11y[] = {
        UIAccessibilityReduceMotionStatusDidChangeNotification, UIAccessibilityVoiceOverStatusDidChangeNotification,
        UIAccessibilitySwitchControlStatusDidChangeNotification, UIAccessibilityReduceTransparencyStatusDidChangeNotification,
        UIAccessibilityDarkerSystemColorsStatusDidChangeNotification
    };
    RTLCAddObservers(self, @selector(interrupt:), interrupts, 2);
    RTLCAddObservers(self, @selector(deactivate:), deactivates, 3);
    RTLCAddObservers(self, @selector(accessibilityChanged:), a11y, 5);
    return self;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return other.view == _glass || [other.view isDescendantOfView:_glass];
}
- (BOOL)concernsMe:(NSNotification *)note {
    return ![note.object isKindOfClass:UIScene.class] || note.object == self.window.windowScene;
}
- (void)interrupt:(NSNotification *)note {
    if ([self concernsMe:note] && !_s.suspended) [self cancelInteraction];
}
- (void)deactivate:(NSNotification *)note {
    if ([self concernsMe:note]) [self suspendOverlay];
}
- (void)accessibilityChanged:(NSNotification *)note {
    if (!_s.suspended) { [self cancelInteraction]; [self wakeOverlay]; }
}
// Match the original ordinary shadow directly to the material's capsule.
- (void)updateShadowGeometry {
    if (!_legacyMaterial) return;
    CGRect bounds = _carrier.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _legacyMaterial.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds
                                                                 cornerRadius:CGRectGetWidth(bounds) / 2].CGPath;
    [CATransaction commit];
}
// Keep the supplemental shadow pointing inward as the carrier crosses the screen.
- (void)moveCarrierToCenter:(CGPoint)center {
    if (!CGPointEqualToPoint(_carrier.center, center)) _carrier.center = center;
    if (!_legacyMaterial) return;
    CGRect area = [self safeMovementArea];
    CGFloat mid = CGRectGetMidX(self.bounds);
    CGFloat span = center.x <= mid ? mid - CGRectGetMinX(area) : CGRectGetMaxX(area) - mid;
    CGFloat offset = span > 0 ? bounded((mid - center.x) / span, -1, 1) : 0;
    CGSize shadow = CGSizeMake(offset, 0);
    if (!CGSizeEqualToSize(_legacyMaterial.layer.shadowOffset, shadow))
        _legacyMaterial.layer.shadowOffset = shadow;
}
- (void)cancelInteraction {
    [self clearPendingTap];
    _s.returnAfterSettings = NO;
    _s.closingTapTracking = NO;
    _s.settingsTouchTracking = NO;
    _s.tracking = NO;
    _s.holdFired = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    _touch.enabled = NO;
    _touch.enabled = !_s.suspended;
    [_carrier.layer removeAllAnimations];
    [_legacyMaterial.layer removeAnimationForKey:@"shadowOffset"];
    _carrier.transform = CGAffineTransformIdentity;
    [self moveCarrierToCenter:[self parkedCenter]];
}
- (void)suspendOverlay {
    _s.suspended = YES;
    _s.opening = NO;
    _s.requestID++;
    [self cancelInteraction];
}
- (void)resumeOverlay {
    if (!self.window || !_s.suspended) return;
    _s.suspended = NO;
    _touch.enabled = YES;
    if (!_settingsPanel) [self refreshEffectiveProfile];
    else [self wakeOverlay];
}
- (void)checkRotation {
    if (!self.window || _s.suspended) return;
    // A 180-degree flip can leave bounds and safeAreaInsets unchanged.
    // Re-evaluate the fixed-screen transform now and after UIKit settles.
    NSUInteger generation = ++_s.geometryGeneration;
    __weak RTLCEdgeOverlay *weakOverlay = self;
    void (^refreshPosition)(void) = ^{
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (!overlay || !overlay.window || overlay->_s.suspended || overlay->_s.geometryGeneration != generation) return;
        if (overlay->_s.blockedDockSide != [overlay currentBlockedDockSide] ||
            !CGRectEqualToRect(overlay->_s.previousArea, [overlay safeMovementArea])) {
            [overlay setNeedsLayout];
            [overlay layoutIfNeeded];
        }
    };
    dispatch_async(dispatch_get_main_queue(), refreshPosition);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), refreshPosition);
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context == &RTLCGeometryContext) { [self checkRotation]; return; }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}
- (void)deviceOrientationChanged:(NSNotification *)note { [self checkRotation]; }
- (void)stopRotationUpdates {
    _s.geometryGeneration++;
    [_observedScene removeObserver:self forKeyPath:@"effectiveGeometry" context:&RTLCGeometryContext];
    _observedScene = nil;
    if (_s.observingDevice) {
        [NSNotificationCenter.defaultCenter removeObserver:self name:UIDeviceOrientationDidChangeNotification object:nil];
        [UIDevice.currentDevice endGeneratingDeviceOrientationNotifications];
        _s.observingDevice = NO;
    }
}
- (void)dealloc { [self stopRotationUpdates]; }
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self stopRotationUpdates];
    _s.captureAttempted = NO;
    if (!self.window) {
        [self suspendOverlay];
        [self restorePlainAppearance];
        return;
    }
    [self updateLegacyOutlineColor];
    // effectiveGeometry is KVO-observable since iOS 16; device notifications
    // and the delayed re-check in checkRotation remain as a fallback.
    if (@available(iOS 16.0, *)) {
        _observedScene = self.window.windowScene;
        [_observedScene addObserver:self forKeyPath:@"effectiveGeometry" options:0 context:&RTLCGeometryContext];
    }
    if (!_observedScene) {
        _s.observingDevice = YES;
        [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(deviceOrientationChanged:)
                                                  name:UIDeviceOrientationDidChangeNotification object:nil];
    }
    _s.suspended = YES;
    [self resumeOverlay];
}
- (int)landscapeCameraSide {
    CGRect bounds = self.bounds;
    if (CGRectGetWidth(bounds) <= CGRectGetHeight(bounds) ||
        self.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return 0;
    UIScreen *screen = self.window.windowScene.screen;
    if (!screen) return 0;
    id<UICoordinateSpace> fixed = screen.fixedCoordinateSpace;
    CGPoint local = [self convertPoint:CGPointMake(CGRectGetMidX(fixed.bounds), CGRectGetMinY(fixed.bounds))
                   fromCoordinateSpace:fixed];
    if (fabs(local.x - CGRectGetMinX(bounds)) < 1) return -1;
    if (fabs(local.x - CGRectGetMaxX(bounds)) < 1) return 1;
    return 0;
}
- (int)currentBlockedDockSide {
    if (!_s.islandAvoidance) return 0;
    UIEdgeInsets insets = self.safeAreaInsets;
    return RTLCBlockedDockSide([self landscapeCameraSide], insets.left, insets.right);
}
- (BOOL)visibleDockLeading { return RTLCVisibleDockLeading(_s.leading, _s.blockedDockSide); }
- (void)resizeButton {
    CGFloat width = RTLCFineSizeWidth((int)_s.sizePercent), height = RTLCFineSizeHeight((int)_s.sizePercent);
    CGRect bounds = CGRectMake(0, 0, width, height);
    BOOL was = RTLCBeginNoAnim();
    _carrier.bounds = bounds;
    [self updateShadowGeometry];
    [self moveCarrierToCenter:_carrier.center];
    if (_legacyMaterial) {
        _legacyMaterial.bounds = bounds;
        _glass.frame = bounds;
    }
    if (_captureField) {
        _captureField.frame = [self captureFieldFrame];
        [_captureField setNeedsLayout];
        [_captureField layoutIfNeeded];
    } else {
        (_legacyMaterial ?: _glass).frame = bounds;
    }
    if (!_s.usesNativeGlass) _glass.layer.cornerRadius = width / 2;
    RTLCEndNoAnim(was);
    if (_captureCanvas) _s.captureAttempted = NO;
    [self setNeedsLayout];
}
- (CGRect)safeMovementArea {
    UIEdgeInsets insets = self.safeAreaInsets;
    CGRect bounds = self.bounds;
    if (CGRectGetWidth(bounds) > CGRectGetHeight(bounds) &&
        self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        int camera = [self landscapeCameraSide];
        RTLCInsets margins = {insets.top, insets.left, insets.bottom, insets.right};
        margins = RTLCLandscapeInsets(margins, CGRectGetHeight(bounds), RTLCFineHitHeight((int)_s.sizePercent), camera);
        margins.left -= RTLCIslandShift(insets.left, camera, true);
        margins.right -= RTLCIslandShift(insets.right, camera, false);
        insets = UIEdgeInsetsMake(margins.top, margins.left, margins.bottom, margins.right);
    }
    CGRect area = UIEdgeInsetsInsetRect(bounds, insets);
    CGFloat insetX = MIN(edgeGap + RTLCFineSizeWidth((int)_s.sizePercent) / 2, MAX(0, area.size.width / 2));
    CGFloat insetY = MIN(RTLCFineHitHeight((int)_s.sizePercent) / 2, MAX(0, area.size.height / 2));
    return CGRectInset(area, insetX, insetY);
}
- (CGRect)movementAreaForSafeArea:(CGRect)safe {
    CGRect bounds = self.bounds;
    CGFloat height = CGRectGetHeight(bounds);
    if (height <= CGRectGetWidth(bounds) || CGRectIsEmpty(safe)) return safe;
    CGFloat halfHit = RTLCFineHitHeight((int)_s.sizePercent) / 2;
    CGFloat lo = MAX(CGRectGetMinY(safe), CGRectGetMinY(bounds) + 0.08 * height + halfHit);
    CGFloat hi = MIN(CGRectGetMaxY(safe), CGRectGetMinY(bounds) + 0.89 * height - halfHit);
    return lo > hi ? safe : CGRectMake(CGRectGetMinX(safe), lo, CGRectGetWidth(safe), hi - lo);
}
- (CGPoint)parkedCenter {
    CGRect safe = [self safeMovementArea], area = [self movementAreaForSafeArea:safe];
    CGFloat fraction = _s.blockedDockSide && isfinite(_s.landscapeFraction) ? _s.landscapeFraction : _s.fraction;
    CGFloat y = RTLCDockY(fraction, CGRectGetMinY(area), CGRectGetMaxY(area));
    if (_s.usesDefaultDockHeight && CGRectGetHeight(self.bounds) > CGRectGetWidth(self.bounds)) {
        CGFloat reference = CGRectGetMinY(self.bounds) + 0.365 * CGRectGetHeight(self.bounds);
        y = bounded(reference, CGRectGetMinY(safe), CGRectGetMaxY(safe));
    }
    return CGPointMake([self visibleDockLeading] ? CGRectGetMinX(area) : CGRectGetMaxX(area), y);
}
// Local rendering idea suggested by Decmoe47 (PR #3), referencing
// yoxisem544/ScreenshotPreventing-iOS. No package or capture interception.
- (void)reportCaptureStatus:(RTLCCaptureStatus)status {
    if (_s.captureStatus == status) return;
    _s.captureStatus = status;
    RTLCSettingsController *panel = (RTLCSettingsController *)_settingsPanel.viewControllers.firstObject;
    [panel updateCaptureStatus:status];
}
- (CGRect)captureFieldFrame {
    return _legacyMaterial ? CGRectInset(_carrier.bounds, -24, -24) : _carrier.bounds;
}
- (void)restorePlainAppearance {
    UIView *material = _legacyMaterial ?: _glass;
    if (!_captureField && material.superview == _carrier) return;
    BOOL was = RTLCBeginNoAnim();
    if (material.superview != _carrier) [_carrier addSubview:material];
    material.frame = _carrier.bounds;
    [_captureField removeFromSuperview];
    _captureCanvas = nil;
    _captureField = nil;
    RTLCEndNoAnim(was);
}
- (BOOL)captureCanvas:(UIView *)canvas fitsRect:(CGRect *)placement {
    if (!canvas || canvas.superview != _captureField || canvas.window != self.window ||
        canvas.hidden || canvas.alpha < 0.99 || !_captureField.isSecureTextEntry) return NO;
    CGRect box = [canvas convertRect:_carrier.bounds fromView:_carrier];
    CGRect rect = canvas.bounds;
    CGRect required = _legacyMaterial ? CGRectInset(box, -12, -12) : box;
    if (!RTLCCaptureFits(CGRectGetMinX(rect), CGRectGetMinY(rect), CGRectGetWidth(rect),
                         CGRectGetHeight(rect), CGRectGetMinX(required), CGRectGetMinY(required),
                         CGRectGetWidth(required), CGRectGetHeight(required))) return NO;
    if (placement) *placement = box;
    return YES;
}
- (void)refreshCaptureLayer {
    if (!_s.captureRequested || !self.window) {
        [self restorePlainAppearance];
        [self reportCaptureStatus:_s.captureRequested ? RTLCCaptureUnavailable : RTLCCaptureOff];
        return;
    }
    if (_s.tracking || _s.suspended) return;

    CGRect placement;
    UIView *material = _legacyMaterial ?: _glass;
    UIView *canvas = _captureCanvas;
    if (canvas && material.superview == canvas && [self captureCanvas:canvas fitsRect:&placement]) {
        if (!CGRectEqualToRect(material.frame, placement)) material.frame = placement;
        return;
    }
    [self restorePlainAppearance];
    if (_s.captureAttempted) {
        [self reportCaptureStatus:RTLCCaptureUnavailable];
        return;
    }

    _s.captureAttempted = YES;
    BOOL mounted = NO;
    @try {
        RTLCCaptureField *field = [[RTLCCaptureField alloc] initWithFrame:[self captureFieldFrame]];
        field.borderStyle = UITextBorderStyleNone;
        field.backgroundColor = UIColor.clearColor;
        field.opaque = NO;
        field.userInteractionEnabled = NO;
        field.accessibilityElementsHidden = YES;
        field.secureTextEntry = YES;
        _captureField = field;
        [_carrier insertSubview:field belowSubview:material];
        [field setNeedsLayout];
        [field layoutIfNeeded];

        for (UIView *candidate in field.subviews) {
            if (![NSStringFromClass(candidate.class) isEqualToString:@"_UITextLayoutCanvasView"] ||
                ![self captureCanvas:candidate fitsRect:&placement]) continue;
            [UIView performWithoutAnimation:^{
                [candidate addSubview:material];
                material.frame = placement;
            }];
            _captureCanvas = candidate;
            mounted = YES;
            break;
        }
    } @catch (NSException *exception) {
        // An unexpected UIKit hierarchy must not take the side button down.
    }
    if (!mounted) [self restorePlainAppearance];
    [self reportCaptureStatus:mounted ? RTLCCaptureLayerReady : RTLCCaptureUnavailable];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (_s.captureRequested) [self refreshCaptureLayer];
    CGRect area = [self safeMovementArea];
    // Old builds stored a safe-area ratio. Recover previous portrait endpoints
    // on a matching layout, without reinterpreting arbitrary landscape values.
    if (_s.legacyHeight && self.window && !_s.tracking &&
        CGRectGetHeight(self.bounds) > CGRectGetWidth(self.bounds)) {
        CGRect band = [self movementAreaForSafeArea:area];
        CGFloat oldY = RTLCDockY(_s.fraction, CGRectGetMinY(area), CGRectGetMaxY(area));
        if (CGRectGetHeight(band) > 0 &&
            (fabs(oldY - CGRectGetMinY(band)) < 0.5 || fabs(oldY - CGRectGetMaxY(band)) < 0.5)) {
            _s.fraction = oldY < CGRectGetMidY(band) ? 0 : 1;
            _s.legacyHeight = NO;
            [self persistProfilePatch:@{RTLCKey(RTLCKeyHeight): @(_s.fraction)}];
        }
    }
    int blocked = [self currentBlockedDockSide];
    if (!blocked) _s.landscapeFraction = NAN;
    if (blocked != _s.blockedDockSide || !CGRectEqualToRect(area, _s.previousArea)) {
        _s.blockedDockSide = blocked;
        _s.previousArea = area;
        [self cancelInteraction];
        [self wakeOverlay];
    }
    [self moveCarrierToCenter:_s.tracking ? _carrier.center : [self parkedCenter]];
}
- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}
- (CGRect)targetAround:(CGPoint)center {
    CGFloat hitWidth = RTLCFineHitWidth((int)_s.sizePercent);
    CGFloat offset = [self visibleDockLeading]
        ? edgeGap + RTLCFineSizeWidth((int)_s.sizePercent) / 2
        : hitWidth - edgeGap - RTLCFineSizeWidth((int)_s.sizePercent) / 2;
    return CGRectMake(center.x - offset, center.y - RTLCFineHitHeight((int)_s.sizePercent) / 2,
                      hitWidth, RTLCFineHitHeight((int)_s.sizePercent));
}
- (BOOL)settingsHasActiveSubpanel {
    UINavigationController *nav = _settingsPanel;
    return nav && (nav.viewControllers.count > 1 || nav.presentedViewController || nav.topViewController.presentedViewController);
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (_failureAlert || _s.suspended || self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    if (_s.returnAfterSettings || [self settingsHasActiveSubpanel]) return nil;
    CALayer *presentation = _carrier.layer.presentationLayer;
    CGPoint center = presentation ? presentation.position : _carrier.center;
    if (!CGRectContainsPoint([self targetAround:center], point)) return nil;
    // Route the extended hit area through the real glass responder as well.
    CGPoint local = [_glass convertPoint:point fromView:self];
    return [_glass hitTest:local withEvent:event] ?: _glass;
}
- (CGRect)accessibilityFrame {
    return UIAccessibilityConvertFrameToScreenCoordinates([self targetAround:_carrier.center], self);
}
- (void)updateSettingsAccessibilityHint { self.accessibilityHint = RTLCText(RTLC_S_A11Y_HINT); }
- (BOOL)accessibilityActivate {
    if (_s.returnAfterSettings || [self settingsHasActiveSubpanel]) return NO;
    [self returnToLCWithFeedback:YES];
    return YES;
}
- (BOOL)accessSettings:(UIAccessibilityCustomAction *)action { return [self openSettingsWithFeedback:NO]; }
- (BOOL)settingsAppearanceTracking {
    RTLCSettingsController *panel = (RTLCSettingsController *)_settingsPanel.viewControllers.firstObject;
    return panel != nil && panel->_s.appearanceTracking;
}
- (void)wakeOverlay {
    if (_s.suspended || !self.window) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(rest) object:nil];
    NSInteger idle = RTLCEffectiveIdle((int)_s.activePercent, (int)_s.idlePercent);
    CGFloat opacity = (_settingsPanel && _s.previewIdle && !_s.tracking ? idle : _s.activePercent) / 100.0;
    void (^apply)(void) = ^{
        if (!self->_s.tracking && !CGAffineTransformIsIdentity(self->_carrier.transform))
            self->_carrier.transform = CGAffineTransformIdentity;
        if (fabs(self->_carrier.alpha - opacity) > 0.0001) self->_carrier.alpha = opacity;
    };
    if (_settingsPanel || UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:apply];
    else [UIView animateWithDuration:0.15 delay:0 options:animationOptions animations:apply completion:nil];
    if (!_s.tracking && ![self settingsAppearanceTracking] && (_s.idleRetraction || idle < _s.activePercent)) {
        NSTimeInterval delay = (_s.idleRetraction ? _s.idleDelay : RTLCTimingDefault(RTLCTimingIdle)) / 100.0;
        [self performSelector:@selector(rest) withObject:nil afterDelay:delay];
    }
}
- (void)rest {
    if ([self settingsAppearanceTracking] || _s.tracking || _s.suspended || !self.window ||
        UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning() ||
        UIAccessibilityIsReduceTransparencyEnabled() || UIAccessibilityDarkerSystemColorsEnabled()) return;
    BOOL leading = [self visibleDockLeading];
    void (^apply)(void) = ^{
        self->_carrier.alpha = RTLCEffectiveIdle((int)self->_s.activePercent, (int)self->_s.idlePercent) / 100.0;
        if (!self->_s.idleRetraction) return;
        CGFloat width = CGRectGetWidth(self->_carrier.bounds);
        CGFloat minX = self->_carrier.center.x - width / 2;
        CGFloat exposed = leading ? (minX + width) - CGRectGetMinX(self.bounds)
                                  : CGRectGetMaxX(self.bounds) - minX;
        CGFloat fraction = (3.0 - self->_s.idleDepth) / 3.0;
        CGFloat desiredOffset = edgeGap + width * (1.0 - fraction);
        CGFloat offset = MIN(desiredOffset, MAX(0, exposed - width * fraction));
        self->_carrier.transform = CGAffineTransformMakeTranslation(leading ? -offset : offset, 0);
    };
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:apply];
    else [UIView animateWithDuration:0.6 delay:0 options:animationOptions animations:apply completion:nil];
}
- (void)animateScaleX:(CGFloat)sx y:(CGFloat)sy duration:(NSTimeInterval)duration extra:(UIViewAnimationOptions)extra {
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:duration delay:0 options:animationOptions | extra animations:^{
        self->_carrier.transform = CGAffineTransformMakeScale(sx, sy);
    } completion:nil];
}
- (void)holdDeadline {
    if (_s.tracking && !_s.suspended && _touch &&
        RTLCUnlock(&_touch->_input, _touch->_input.start + _touch->_input.holdDuration))
        [self fireHoldFeedback];
}
- (void)settingsDeadline {
    if (_s.doubleTapSettings || !_s.tracking || _s.suspended || !isActiveWindow(self.window) ||
        _s.settingsClosing || _s.returnAfterSettings || [self settingsHasActiveSubpanel] ||
        _s.opening || _failureAlert || !_touch) return;
    RTLCGesture *g = &_touch->_input;
    BOOL inside = CGRectContainsPoint([self targetAround:_s.startCenter], CGPointMake(g->x, g->y));
    if (RTLCArmSettings(g, g->start + g->settingsDuration, inside)) [_settingsFeedback selectionChanged];
}
- (void)fireHoldFeedback {
    if (!_s.tracking || _s.holdFired || !self.window) return;
    _s.holdFired = YES;
    [_holdFeedback impactOccurred];
    if (!_s.doubleTapSettings && _touch && !_touch->_input.settingsMoved) [_settingsFeedback prepare];
    [self animateScaleX:1.18 y:1.03 duration:0.14 extra:0];
}
- (void)settleWithVelocity:(CGPoint)v {
    CGPoint destination = [self parkedCenter];
    CGPoint p = _carrier.center;
    CGFloat initial = RTLCSpringSpeed(destination.x - p.x, destination.y - p.y, v.x, v.y);
    void (^layout)(void) = ^{
        self->_carrier.transform = CGAffineTransformIdentity;
        [self moveCarrierToCenter:destination];
    };
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:layout];
    else [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:initial
                             options:animationOptions animations:layout completion:nil];
    [self wakeOverlay];
}
- (void)dragGesture:(RTLCGesture)g {
    CGRect area = [self safeMovementArea];
    double dx = g.x - g.anchorX, dy = g.y - g.anchorY;
    double k = RTLCDragScale(dx, dy);
    BOOL reduce = UIAccessibilityIsReduceMotionEnabled();
    CGPoint p = CGPointMake(
        RTLCRubber(_s.startCenter.x + dx * k, CGRectGetMinX(area), CGRectGetMaxX(area), reduce ? 0 : 5),
        RTLCRubber(_s.startCenter.y + dy * k, CGRectGetMinY(area), CGRectGetMaxY(area), reduce ? 0 : 15));
    RTLCStretch scale = RTLCDragStretch(g.vx, g.vy);
    // Follow the finger directly; per-move animations pile up on ProMotion displays.
    BOOL was = RTLCBeginNoAnim();
    [_carrier.layer removeAnimationForKey:@"position"];
    [_carrier.layer removeAnimationForKey:@"transform"];
    [_legacyMaterial.layer removeAnimationForKey:@"shadowOffset"];
    [self moveCarrierToCenter:p];
    if (!reduce) _carrier.transform = CGAffineTransformMakeScale(scale.x, scale.y);
    RTLCEndNoAnim(was);
    if (reduce) return;
    // Relax if the finger stops without lifting.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(relax) object:nil];
    [self performSelector:@selector(relax) withObject:nil afterDelay:0.09 inModes:@[NSRunLoopCommonModes]];
}
- (void)relax {
    if (!_s.tracking || !_s.holdFired) return;
    [self animateScaleX:1.18 y:1.03 duration:0.15 extra:0];
}
- (void)dockWithVelocity:(CGPoint)v {
    CGRect safe = [self safeMovementArea], area = [self movementAreaForSafeArea:safe];
    CGPoint p = _carrier.center;
    if (_s.blockedDockSide) {
        if (CGRectGetHeight(area) > 0) {
            double y = RTLCProjected(p.y, v.y, CGRectGetHeight(area), false);
            _s.landscapeFraction = RTLCDockFraction(y, CGRectGetMinY(area), CGRectGetMaxY(area));
        }
        return;
    }
    double projectedX = RTLCProjected(p.x, v.x, CGRectGetWidth(safe), true);
    _s.leading = projectedX < CGRectGetMidX(self.bounds);
    if (CGRectGetHeight(area) > 0) {
        double y = RTLCProjected(p.y, v.y, CGRectGetHeight(area), false);
        _s.fraction = RTLCDockFraction(y, CGRectGetMinY(area), CGRectGetMaxY(area));
        _s.legacyHeight = NO;
        _s.usesDefaultDockHeight = NO;
    }
    NSMutableDictionary *position = [@{RTLCKey(RTLCKeySide): @(_s.leading)} mutableCopy];
    if (CGRectGetHeight(area) > 0) position[RTLCKey(RTLCKeyHeight)] = @(_s.fraction);
    [self persistProfilePatch:position];
}
- (void)clearPendingTap {
    _s.waitingTapDeadline = 0;
    _s.completingSettingsDoubleTap = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(finishSingleTap) object:nil];
}
- (void)finishSingleTap {
    if (!_s.waitingTapDeadline) return;
    [self clearPendingTap];
    if (!_s.tracking && isActiveWindow(self.window)) [self returnToLCWithFeedback:YES];
}
- (void)onTouch:(RTLCEdgeTouch *)touch {
    if (_s.suspended || !self.window || !touch) return;
    RTLCGesture g = touch->_input;
    if (touch.state == UIGestureRecognizerStateBegan && _settingsPanel && _s.settingsClosing) {
        if (_s.returnAfterSettings || [self settingsHasActiveSubpanel]) return;
        _s.closingTapTracking = YES;
        CALayer *shown = _carrier.layer.presentationLayer;
        _s.startCenter = shown ? shown.position : _carrier.center;
        [_tapFeedback prepare];
        [self animateScaleX:1.10 y:0.97 duration:0.12 extra:UIViewAnimationOptionCurveEaseOut];
        return;
    }
    if (_s.closingTapTracking) {
        if (touch.state == UIGestureRecognizerStateChanged) return;
        _s.closingTapTracking = NO;
        BOOL ended = touch.state == UIGestureRecognizerStateEnded;
        BOOL inside = CGRectContainsPoint([self targetAround:_s.startCenter], CGPointMake(g.x, g.y));
        [self settleWithVelocity:CGPointZero];
        if (RTLCRelease(&g, ended, inside) != RTLCReleaseActivate || g.settingsMoved) return;
        [_tapFeedback impactOccurred];
        if (_settingsPanel && _s.settingsClosing) _s.returnAfterSettings = YES;
        else if (!_settingsPanel && isActiveWindow(self.window)) [self returnToLCWithFeedback:NO];
        return;
    }
    if (touch.state == UIGestureRecognizerStateBegan) {
        if (_s.returnAfterSettings || [self settingsHasActiveSubpanel]) return;
        _s.settingsTouchTracking = _settingsPanel != nil;
        if (_settingsPanel) {
            _s.previewIdle = NO;
            RTLCSettingsController *panel = (RTLCSettingsController *)_settingsPanel.viewControllers.firstObject;
            if (panel) panel->_s.previewIdle = NO;
        }
        BOOL second = RTLCSecondTapBeginsWithInterval(_s.waitingTapDeadline, g.start, _s.settingsDouble / 100.0);
        g.settingsDuration = _s.settingsHold / 100.0;
        g.holdDuration = _s.dragHold / 100.0;
        touch->_input = g;
        [self clearPendingTap];
        _s.completingSettingsDoubleTap = _s.doubleTapSettings && second;
        _s.tracking = YES;
        _s.holdFired = NO;
        [_holdFeedback prepare];
        [_tapFeedback prepare];
        [self performSelector:@selector(holdDeadline) withObject:nil afterDelay:g.holdDuration inModes:@[NSRunLoopCommonModes]];
        if (!_s.doubleTapSettings)
            [self performSelector:@selector(settingsDeadline) withObject:nil afterDelay:g.settingsDuration inModes:@[NSRunLoopCommonModes]];
        CALayer *shown = _carrier.layer.presentationLayer;
        if (shown) {
            CGPoint point = shown.position;
            [_carrier.layer removeAnimationForKey:@"position"];
            [_legacyMaterial.layer removeAnimationForKey:@"shadowOffset"];
            [self moveCarrierToCenter:point];
        }
        _s.startCenter = _carrier.center;
        [self wakeOverlay];
        [self animateScaleX:1.10 y:0.97 duration:0.12 extra:UIViewAnimationOptionCurveEaseOut];
        return;
    }
    if (!_s.tracking) return;
    BOOL ended = touch.state == UIGestureRecognizerStateEnded;
    BOOL changed = touch.state == UIGestureRecognizerStateChanged;
    if (g.cancelled || g.unlocked || !changed)
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(holdDeadline) object:nil];
    BOOL inside = CGRectContainsPoint([self targetAround:_s.startCenter], CGPointMake(g.x, g.y));
    if (!inside) touch->_input.settingsMoved = true;
    if (g.cancelled || g.dragged || g.settingsMoved || !inside || !changed)
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settingsDeadline) object:nil];
    if (ended || changed) {
        if (g.unlocked && !_s.holdFired) [self fireHoldFeedback];
        if (g.dragged) [self dragGesture:g];
    }
    if (changed) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(relax) object:nil];
    RTLCReleaseAction action = RTLCRelease(&g, ended, inside);
    _s.tracking = NO;
    CGPoint v = CGPointZero;
    if (action == RTLCReleaseDock) {
        if (!UIAccessibilityIsReduceMotionEnabled()) v = CGPointMake(g.vx, g.vy);
        [self dockWithVelocity:v];
    }
    [self settleWithVelocity:v];
    BOOL second = _s.completingSettingsDoubleTap;
    BOOL beganInSettings = _s.settingsTouchTracking;
    _s.settingsTouchTracking = NO;
    _s.completingSettingsDoubleTap = NO;
    if (action == RTLCReleaseActivate) {
        if (!_s.doubleTapSettings) [self returnToLCWithFeedback:YES];
        else if (second) {
            if (beganInSettings && !_settingsPanel) [_settingsFeedback selectionChanged];
            else [self openSettingsWithFeedback:YES];
        } else {
            [_settingsFeedback prepare];
            NSTimeInterval interval = _s.settingsDouble / 100.0;
            _s.waitingTapDeadline = g.time + interval;
            [self performSelector:@selector(finishSingleTap) withObject:nil afterDelay:interval inModes:@[NSRunLoopCommonModes]];
        }
    } else if (action == RTLCReleaseSettings && !_s.doubleTapSettings) {
        if (!beganInSettings && !_settingsPanel) [self openSettingsWithFeedback:NO];
    }
}
- (void)panelWillCloseWithGeneration:(NSUInteger)generation {
    if (_s.settingsGeneration == generation) _s.settingsClosing = YES;
}
- (void)panelDidDismissWithGeneration:(NSUInteger)generation {
    if (_s.settingsGeneration != generation) return;
    _s.settingsGeneration++;
    BOOL queuedReturn = _s.returnAfterSettings;
    _settingsPanel = nil;
    _s.settingsClosing = NO;
    _s.returnAfterSettings = NO;
    _s.previewIdle = NO;
    [self refreshEffectiveProfile];
    if (queuedReturn && !_s.suspended && isActiveWindow(self.window))
        [self returnToLCWithFeedback:NO];
}
- (void)panelDidChangeSettingsGesture:(BOOL)doubleTap {
    if (_s.doubleTapSettings == doubleTap) return;
    [self clearPendingTap];
    _s.doubleTapSettings = doubleTap;
    [self persistProfilePatch:@{RTLCKey(RTLCKeySettingsGesture): @(doubleTap)}];
}
- (void)panelDidChangeIdleDepth:(NSInteger)depth {
    [self persistProfilePatch:@{RTLCKey(RTLCKeyIdleDepth): @(depth)}];
    _s.idleDepth = depth;
    [self wakeOverlay];
}
- (void)panelDidChangeTiming:(RTLCTimingKind)kind value:(NSInteger)value {
    static const uint8_t timingKeys[4] = {
        RTLCKeyIdleDelay, RTLCKeySettingsHold, RTLCKeySettingsDouble, RTLCKeyDragHold
    };
    if (kind == RTLCTimingIdle) _s.idleDelay = value;
    else if (kind == RTLCTimingDrag) _s.dragHold = value;
    else if (kind == RTLCTimingHold) _s.settingsHold = value;
    else { [self clearPendingTap]; _s.settingsDouble = value; }
    [self persistProfilePatch:@{RTLCKey(timingKeys[kind]): @(value)}];
    if (kind == RTLCTimingIdle) [self wakeOverlay];
}
- (BOOL)panel:(RTLCSettingsController *)panel didChangeSharing:(BOOL)globalSwitch enabled:(BOOL)enabled {
    if (!panel) return NO;
    NSString *appID = _sharedAppID;
    BOOL saved = RTLCSharedWrite(_sharedProfileURL, ^BOOL(NSMutableDictionary *shared) {
        return globalSwitch ? RTLCSharedSetEnabled(shared, enabled)
                            : RTLCSharedSetExcluded(shared, appID, enabled);
    });
    if (!saved) return NO;
    BOOL wasSharing = panel->_s.sharingEnabled, idleWasOn = panel->_s.idleRetraction;
    _s.previewIdle = NO;
    panel->_s.followingActiveSlider = NO;
    [self applyProfileToPanel:panel state:[self refreshEffectiveProfile]];
    [panel refreshVisibleProfileAfterSharing:wasSharing idleWasOn:idleWasOn resetting:NO];
    return YES;
}
- (BOOL)panel:(RTLCSettingsController *)panel didSyncUsingGlobal:(BOOL)usingGlobal {
    if (!panel || !panel->_s.sharingAvailable) return NO;
    BOOL saved;
    if (usingGlobal) {
        NSDictionary *shared = RTLCSharedRead(_sharedProfileURL);
        saved = RTLCCopySharedToLocal(shared, _sharedAppID, NSUserDefaults.standardUserDefaults, RTLCProfileKeys());
    } else {
        NSDictionary *local = RTLCLocalProfile();
        NSString *appID = _sharedAppID;
        saved = RTLCSharedWrite(_sharedProfileURL, ^BOOL(NSMutableDictionary *shared) {
            return RTLCSharedReplaceFromLocal(shared, appID, local);
        });
    }
    if (saved && !panel->_s.sharingHasProfile) {
        panel->_s.sharingHasProfile = YES;
        [panel refreshVisibleProfileAfterSharing:panel->_s.sharingEnabled idleWasOn:panel->_s.idleRetraction resetting:NO];
    }
    return saved;
}
- (BOOL)panel:(RTLCSettingsController *)panel didResetScope:(RTLCResetScope)scope {
    NSArray<NSString *> *keys = RTLCKeysForReset(scope);
    if (!panel || !keys.count) return NO;
    if (scope == RTLCResetAll) {
        if (_sharedProfileURL &&
            (panel->_s.sharingEnabled || [NSFileManager.defaultManager fileExistsAtPath:_sharedProfileURL.path]) &&
            !RTLCSharedWrite(_sharedProfileURL, ^BOOL(NSMutableDictionary *shared) {
                [shared removeAllObjects];
                return YES;
            })) return NO;
        for (NSString *key in keys) [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
    } else if (!RTLCResetEffectiveKeys(_sharedProfileURL, _sharedAppID, _s.usingSharedProfile,
                                       NSUserDefaults.standardUserDefaults, keys)) return NO;

    if (scope == RTLCResetPosition || scope == RTLCResetAll) _s.landscapeFraction = NAN;
    if (scope == RTLCResetBehavior || scope == RTLCResetAll) [self clearPendingTap];
    if (scope == RTLCResetPosition) {
        [self refreshEffectiveProfile];
        [self layoutIfNeeded];
        return YES;
    }
    BOOL wasSharing = panel->_s.sharingEnabled, idleWasOn = panel->_s.idleRetraction;
    BOOL appearanceReset = scope == RTLCResetAppearance || scope == RTLCResetAll;
    _s.previewIdle = NO;
    panel->_s.followingActiveSlider = NO;
    if (appearanceReset) panel->_s.activeThumbPercent = 100;
    [self applyProfileToPanel:panel state:[self refreshEffectiveProfile]];
    [panel refreshVisibleProfileAfterSharing:wasSharing idleWasOn:idleWasOn resetting:appearanceReset];
    [self layoutIfNeeded];
    return YES;
}
- (void)panelDidUpdateSettings:(RTLCSettingsController *)panel {
    if (!panel) return;
    NSMutableDictionary *patch = [NSMutableDictionary dictionary];
    if (panel->_s.idleRetraction != _s.idleRetraction) patch[RTLCKey(RTLCKeyIdle)] = @(panel->_s.idleRetraction);
    if (panel->_s.islandAvoidance != _s.islandAvoidance) patch[RTLCKey(RTLCKeyIsland)] = @(panel->_s.islandAvoidance);
    if (panel->_s.sizePercent != _s.sizePercent) patch[RTLCKey(RTLCKeySizePercent)] = @(panel->_s.sizePercent);
    if (panel->_s.activePercent != _s.activePercent) patch[RTLCKey(RTLCKeyActivePercent)] = @(panel->_s.activePercent);
    if (panel->_s.idlePercent != _s.idlePercent) patch[RTLCKey(RTLCKeyIdlePercent)] = @(panel->_s.idlePercent);
    if (panel->_s.captureRequested != _s.captureRequested) patch[RTLCKey(RTLCKeyCapture)] = @(panel->_s.captureRequested);
    [self persistProfilePatch:patch];
    if (_s.islandAvoidance != panel->_s.islandAvoidance) [self setNeedsLayout];
    _s.idleRetraction = panel->_s.idleRetraction;
    _s.islandAvoidance = panel->_s.islandAvoidance;
    if (panel->_s.sizePercent != _s.sizePercent) {
        _s.sizePercent = panel->_s.sizePercent;
        [self resizeButton];
    }
    _s.activePercent = panel->_s.activePercent;
    _s.idlePercent = panel->_s.idlePercent;
    _s.previewIdle = panel->_s.previewIdle;
    if (panel->_s.captureRequested != _s.captureRequested) {
        _s.captureRequested = panel->_s.captureRequested;
        _s.captureAttempted = NO;
        [self refreshCaptureLayer];
    }
    [self layoutIfNeeded];
    [self wakeOverlay];
}
- (BOOL)openSettingsWithFeedback:(BOOL)feedback {
    [self clearPendingTap];
    UIWindow *window = self.window;
    if (_s.suspended || _s.opening || _failureAlert || !isActiveWindow(window) || !RTLCIsGuestApp()) return NO;
    if (_settingsPanel) {
        if (_s.settingsClosing || _s.returnAfterSettings || [self settingsHasActiveSubpanel]) return NO;
        if (feedback) [_settingsFeedback selectionChanged];
        return YES;
    }
    UIViewController *presenter = RTLCTopController(window);
    if (presenter.viewIfLoaded.window != window || presenter.isBeingDismissed ||
        presenter.isBeingPresented || presenter.transitionCoordinator ||
        [presenter isKindOfClass:UIAlertController.class]) return NO;
    NSDictionary *state = [self refreshEffectiveProfile];
    RTLCSettingsController *panel = [[RTLCSettingsController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    panel->_overlay = self;
    NSUInteger generation = ++_s.settingsGeneration;
    panel->_s.generation = generation;
    [self applyProfileToPanel:panel state:state];
    _s.settingsClosing = NO;
    _s.closingTapTracking = NO;
    _s.returnAfterSettings = NO;

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent mediumDetent],
                                                [UISheetPresentationControllerDetent largeDetent]];
    nav.sheetPresentationController.prefersGrabberVisible = YES;
    nav.presentationController.delegate = panel;
    _settingsPanel = nav;
    [self wakeOverlay];
    if (feedback) [_settingsFeedback selectionChanged];
    __weak RTLCEdgeOverlay *weakOverlay = self;
    void (^checkSettingsOverlayOrder)(void) = ^{
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (!overlay || overlay->_s.settingsGeneration != generation || overlay->_s.settingsClosing ||
            overlay->_settingsPanel != nav || overlay->_s.suspended) return;
        UIWindow *hostWindow = overlay.window;
        if (hostWindow && overlay.superview == hostWindow && hostWindow.subviews.lastObject != overlay) {
            [hostWindow bringSubviewToFront:overlay];
            [overlay setNeedsLayout];
        }
    };
    [presenter presentViewController:nav animated:!UIAccessibilityIsReduceMotionEnabled() completion:checkSettingsOverlayOrder];
    checkSettingsOverlayOrder();
    return YES;
}
- (void)returnToLCWithFeedback:(BOOL)feedback {
    [self clearPendingTap];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_s.suspended || _s.opening || _failureAlert || now < _s.nextOpenTime ||
        !self.window || !RTLCIsGuestApp()) return;
    if (_settingsPanel) {
        if (_s.returnAfterSettings || [self settingsHasActiveSubpanel]) return;
        if (_s.settingsClosing) {
            _s.returnAfterSettings = YES;
            if (feedback) [_tapFeedback impactOccurred];
            return;
        }
    }
    _s.opening = YES;
    NSUInteger request = ++_s.requestID;
    __weak RTLCEdgeOverlay *weakOverlay = self;
    // Don't permanently block the control if the system never calls back.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (overlay && overlay->_s.requestID == request && overlay->_s.opening) {
            overlay->_s.opening = NO;
            overlay->_s.requestID++;
        }
    });
    _s.nextOpenTime = now + 1;
    if (feedback) [_tapFeedback impactOccurred];
    NSURL *url = [NSURL URLWithString:@"livecontainer://livecontainer-launch?bundle-name=ui"];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL accepted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            RTLCEdgeOverlay *overlay = weakOverlay;
            if (!overlay || overlay->_s.requestID != request || overlay->_s.suspended) return;
            overlay->_s.opening = NO;
            if (accepted) return;
            overlay->_s.nextOpenTime = 0;
            UIWindow *window = overlay.window;
            if (!isActiveWindow(window) || overlay->_failureAlert) return;
            UIViewController *presenter = RTLCTopController(window);
            if (presenter.viewIfLoaded.window != window || presenter.isBeingDismissed ||
                presenter.isBeingPresented || [presenter isKindOfClass:UIAlertController.class]) return;
            overlay->_failureAlert = RTLCShowOKAlert(presenter, RTLC_S_RETURN_FAIL_TITLE, RTLC_S_RETURN_FAIL_MSG);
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
    return [RTLCTopController(window) isKindOfClass:UIAlertController.class] ? normal : hit;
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
        overlay.layer.zPosition = 1000;
        objc_setAssociatedObject(window, &overlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (overlay.superview != window) [window addSubview:overlay];
    else if (window.subviews.lastObject != overlay) [window bringSubviewToFront:overlay];
    [overlay resumeOverlay];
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

static BOOL RTLCRefreshPending;
static void RTLCRunRefresh(void *ctx) {
    (void)ctx;
    RTLCRefreshPending = NO;
    refresh();
}
static void scheduleRefresh(void) {
    if (RTLCRefreshPending) return;
    RTLCRefreshPending = YES;
    dispatch_async_f(dispatch_get_main_queue(), NULL, RTLCRunRefresh);
}

static void RTLCStartMain(void *ctx) {
    (void)ctx;
    // The launcher can load global tweaks too (LCLoadTweaksToSelf).
    // Guest state is populated before TweakLoader runs in a guest process.
    if (!RTLCIsGuestApp()) return;
#if RTLC_WINDOW_FALLBACK
    RTLCInstallWindowHitTest();
#endif
    NSNotificationCenter *notifications = NSNotificationCenter.defaultCenter;
    const __unsafe_unretained NSNotificationName names[] = {
        UIApplicationDidBecomeActiveNotification, UISceneDidActivateNotification,
        UIWindowDidResignKeyNotification, UIWindowDidBecomeVisibleNotification,
        UIWindowDidBecomeHiddenNotification, UIWindowDidBecomeKeyNotification
    };
    for (size_t i = 0; i < 6; ++i) {
        [notifications addObserverForName:names[i] object:nil queue:NSOperationQueue.mainQueue
                               usingBlock:^(NSNotification *note) { scheduleRefresh(); }];
    }
    scheduleRefresh();
}

__attribute__((constructor)) static void RTLCStart(void) {
    dispatch_async_f(dispatch_get_main_queue(), NULL, RTLCStartMain);
}
