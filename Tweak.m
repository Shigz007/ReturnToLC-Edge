#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <dlfcn.h>
#import "RTLCGesture.h"
#import "RTLCCapture.h"
#import "RTLCAppearancePreview.h"
#import "RTLCSharedProfile.h"
#import "RTLCLanguage.h"
#include <stdlib.h>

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

static NSString *const RTLCSideKey = @"ReturnToLC.edge.left";
static NSString *const RTLCLegacyHeightKey = @"ReturnToLC.edge.fraction";
static NSString *const RTLCHeightKey = @"ReturnToLC.edge.dockFraction";
static NSString *const RTLCIdleKey = @"ReturnToLC.edge.idleRetraction";
static NSString *const RTLCDragHoldKey = @"ReturnToLC.edge.dragHoldCentiseconds";
static NSString *const RTLCIdleDepthKey = @"ReturnToLC.edge.idleDepth";
static NSString *const RTLCIdleDelayKey = @"ReturnToLC.edge.idleDelayCentiseconds";
static NSString *const RTLCSettingsHoldKey = @"ReturnToLC.edge.settingsHoldCentiseconds";
static NSString *const RTLCSettingsDoubleKey = @"ReturnToLC.edge.settingsDoubleCentiseconds";
static NSString *const RTLCIslandKey = @"ReturnToLC.edge.islandAvoidance";
static NSString *const RTLCCaptureKey = @"ReturnToLC.edge.experimentalCaptureHiding";
static NSString *const RTLCReturnURL = @"livecontainer://livecontainer-launch?bundle-name=ui";

static NSString *const RTLCSettingsGestureKey = @"ReturnToLC.edge.doubleTapSettings";
static NSString *const RTLCSizeKey = @"ReturnToLC.edge.sizeIndex";
static NSString *const RTLCOpacityKey = @"ReturnToLC.edge.opacityIndex";
static NSString *const RTLCSizePercentKey = @"ReturnToLC.edge.sizePercent";
static NSString *const RTLCActivePercentKey = @"ReturnToLC.edge.activeOpacityPercent";
static NSString *const RTLCIdlePercentKey = @"ReturnToLC.edge.idleOpacityPercent";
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
    NSString *path = [NSString stringWithUTF8String:home];
    if (!path.length) return nil;
    NSURL *library = [[NSURL fileURLWithPath:path isDirectory:YES] URLByAppendingPathComponent:@"Library" isDirectory:YES];
    return [library URLByAppendingPathComponent:@"ReturnToLCEdge-Shared-v1.plist" isDirectory:NO];
}

static NSArray<NSString *> *RTLCProfileKeys(void) {
    return @[RTLCSideKey, RTLCLegacyHeightKey, RTLCHeightKey, RTLCIdleKey,
        RTLCIslandKey, RTLCCaptureKey, RTLCSizeKey, RTLCOpacityKey, RTLCSizePercentKey,
        RTLCActivePercentKey, RTLCIdlePercentKey, RTLCSettingsGestureKey, RTLCIdleDelayKey, RTLCSettingsHoldKey, RTLCSettingsDoubleKey, RTLCDragHoldKey, RTLCIdleDepthKey];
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

static NSNumber *RTLCProfileNumber(NSDictionary *profile, NSString *key) {
    id value = profile[key];
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

static const CGFloat edgeGap = 3, hitWidth = 32;
static id RTLCHostLanguagePreference(void) {
    NSUserDefaults *host = [NSUserDefaults respondsToSelector:@selector(lcUserDefaults)]
        ? [NSUserDefaults lcUserDefaults] : nil;
    return host && host != NSUserDefaults.standardUserDefaults
        ? [host objectForKey:@"AppleLanguages"] : nil;
}

static NSString *RTLCText(NSString *zh, NSString *en, NSString *traditional, NSString *ja, NSString *ko) {
    switch (RTLCResolveLanguage(RTLCHostLanguagePreference(), NSLocale.preferredLanguages)) {
        case RTLCLanguageSimplifiedChinese: return zh;
        case RTLCLanguageTraditionalChinese: return traditional;
        case RTLCLanguageJapanese: return ja;
        case RTLCLanguageKorean: return ko;
        case RTLCLanguageEnglish: return en;
    }
    return en;
}

// Keep the read-only comparison in the test build to verify on-device selection.
static NSString *RTLCDiagnosticLanguage(id raw, NSString *missing) {
    if ([raw isKindOfClass:NSArray.class]) raw = [raw firstObject];
    if (![raw isKindOfClass:NSString.class]) return missing;
    NSString *code = raw;
    if (!code.length || code.length > 32) return missing;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:
        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"];
    return [code rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound ? code : missing;
}
static NSString *RTLCPreviewLanguageDiagnostic(void) {
    NSString *missing = RTLCText(@"未读到",
            @"Unavailable",
            @"未讀到",
            @"未取得",
            @"읽지 못함");
    NSDictionary *guest = [NSUserDefaults respondsToSelector:@selector(guestAppInfo)]
        ? [NSUserDefaults guestAppInfo] : nil;
    NSString *hostLanguage = RTLCDiagnosticLanguage(RTLCHostLanguagePreference(), missing);
    NSString *guestLanguage = RTLCDiagnosticLanguage(guest[@"LCSelectedLanguage"], missing);
    NSString *preferred = RTLCDiagnosticLanguage(NSLocale.preferredLanguages, missing);
    return [NSString stringWithFormat:RTLCText(@"语言对照（仅测试）\nLiveContainer 语言偏好：%@\n容器 App 指定语言：%@\n此进程首选语言：%@",
            @"Language Debug (Test Only)\nLiveContainer Language Preference: %@\nContainer App Language: %@\nProcess Preferred Language: %@",
            @"語言對照（僅測試）\nLiveContainer 語言偏好：%@\n容器 App 指定語言：%@\n此程序首選語言：%@",
            @"言語参照（テスト専用）\nLiveContainer の言語設定：%@\nコンテナ App の指定言語：%@\nこのプロセスの優先言語：%@",
            @"언어 대조(테스트 전용)\nLiveContainer 언어 기본 설정: %@\n컨테이너 앱 지정 언어: %@\n현재 프로세스 기본 언어: %@"),
            hostLanguage, guestLanguage, preferred];
}
static const CGFloat RTLCFooterTopInset = 10, RTLCFooterBottomInset = 8;
static NSString *RTLCSettingsGestureTitle(BOOL doubleTap) {
    return doubleTap ? RTLCText(@"双击",
            @"Double-Tap",
            @"點兩下",
            @"ダブルタップ",
            @"두 번 탭") : RTLCText(@"长按松手",
            @"Hold & Release",
            @"長按放開",
            @"長押しして離す",
            @"길게 누른 뒤 떼기");
}
static NSDirectionalEdgeInsets RTLCPillInsets(void) { return NSDirectionalEdgeInsetsMake(6, 12, 6, 12); }
static NSString *RTLCPercent(int value) { return [NSString stringWithFormat:@"%d%%", value]; }
static NSAttributedString *RTLCPercentTitle(NSString *value) {
    UIFont *font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
    return [[NSAttributedString alloc] initWithString:value attributes:@{NSFontAttributeName:font}];
}
static const UIViewAnimationOptions animationOptions =
    UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState;

static CGFloat bounded(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(MAX(value, low), MAX(low, high));
}

// Observe the same touch as the glass. Use coordinates of the stationary overlay,
// so moving the key underneath the finger never changes the measured distance.
@interface RTLCEdgeTouch : UIGestureRecognizer
@property(nonatomic, weak) UIView *coordinateView;
@property(nonatomic) RTLCGesture input;
- (BOOL)unlock;
- (BOOL)armSettingsInside:(BOOL)inside;
- (void)disqualifySettings;
@end

@implementation RTLCEdgeTouch
- (BOOL)unlock {
    return RTLCUnlock(&_input, _input.start + _input.holdDuration);
}
- (BOOL)armSettingsInside:(BOOL)inside {
    // This is called only from the second deadline on the main run loop.
    return RTLCArmSettings(&_input, _input.start + _input.settingsDuration, inside);
}
- (void)disqualifySettings { _input.settingsMoved = true; }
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

typedef NS_ENUM(NSInteger, RTLCCaptureStatus) {
    RTLCCaptureOff, RTLCCaptureUnavailable, RTLCCaptureLayerReady
};

// This field is only a local drawing host, never an input or a separate window.
@interface RTLCCaptureField : UITextField
@end

@implementation RTLCCaptureField
- (BOOL)canBecomeFirstResponder { return NO; }
@end

// A reset takes priority over any finger already on a settings slider.
@interface RTLCSettingsSlider : UISlider
@property(nonatomic) BOOL ignoresTrackingUntilNewTouch;
@property(nonatomic) RTLCSliderTickFeedback tickFeedback;
@end

@implementation RTLCSettingsSlider
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    self.ignoresTrackingUntilNewTouch = NO;
    return [super beginTrackingWithTouch:touch withEvent:event];
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    return self.ignoresTrackingUntilNewTouch ? NO : [super continueTrackingWithTouch:touch withEvent:event];
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    if (!self.ignoresTrackingUntilNewTouch) [super endTrackingWithTouch:touch withEvent:event];
}
- (void)accessibilityIncrement {
    self.ignoresTrackingUntilNewTouch = NO;
    [super accessibilityIncrement];
}
- (void)accessibilityDecrement {
    self.ignoresTrackingUntilNewTouch = NO;
    [super accessibilityDecrement];
}
@end

typedef NS_ENUM(NSInteger, RTLCResetScope) {
    RTLCResetPosition, RTLCResetAppearance, RTLCResetBehavior, RTLCResetAll
};
static NSArray<NSString *> *RTLCKeysForReset(RTLCResetScope scope) {
    switch (scope) {
        case RTLCResetPosition:
            return @[RTLCSideKey, RTLCHeightKey, RTLCLegacyHeightKey];
        case RTLCResetAppearance:
            return @[RTLCSizeKey, RTLCOpacityKey, RTLCSizePercentKey, RTLCActivePercentKey, RTLCIdlePercentKey];
        case RTLCResetBehavior:
            return @[RTLCIdleKey, RTLCIdleDelayKey, RTLCIslandKey, RTLCSettingsGestureKey, RTLCSettingsHoldKey, RTLCSettingsDoubleKey, RTLCDragHoldKey, RTLCIdleDepthKey];
        case RTLCResetAll:
            return RTLCProfileKeys();
    }
    return @[];
}
static NSString *RTLCResetTitle(RTLCResetScope scope) {
    switch (scope) {
        case RTLCResetPosition: return RTLCText(@"仅恢复停靠位置",
            @"Reset Position Only",
            @"僅恢復停靠位置",
            @"位置のみリセット",
            @"위치만 초기화");
        case RTLCResetAppearance: return RTLCText(@"仅恢复外观设置",
            @"Reset Appearance Only",
            @"僅恢復外觀設定",
            @"外観設定のみリセット",
            @"외관 설정만 초기화");
        case RTLCResetBehavior: return RTLCText(@"仅恢复操作设置",
            @"Reset Controls Only",
            @"僅恢復操作設定",
            @"操作設定のみリセット",
            @"조작 설정만 초기화");
        case RTLCResetAll: return RTLCText(@"恢复全部默认设置",
            @"Reset All to Defaults",
            @"恢復全部預設設定",
            @"すべて初期設定に戻す",
            @"모든 설정 초기화");
    }
    return @"";
}

typedef NS_ENUM(NSInteger, RTLCTimingKind) { RTLCTimingIdle, RTLCTimingHold, RTLCTimingDouble, RTLCTimingDrag };

static NSInteger RTLCTimingMin(RTLCTimingKind kind) { return kind == RTLCTimingIdle ? 0 : kind == RTLCTimingHold ? 70 : kind == RTLCTimingDrag ? 20 : 15; }
static NSInteger RTLCTimingMax(RTLCTimingKind kind) { return kind == RTLCTimingIdle ? 600 : kind == RTLCTimingHold ? 120 : kind == RTLCTimingDrag ? 50 : 45; }
static NSInteger RTLCTimingDefault(RTLCTimingKind kind) {
    return kind == RTLCTimingIdle ? 300 : kind == RTLCTimingHold ? lround(RTLCSettingsDuration * 100) : kind == RTLCTimingDrag ? lround(RTLCHoldDuration * 100) : lround(RTLCDoubleTapInterval * 100);
}
static NSInteger RTLCTimingStep(RTLCTimingKind kind) { return kind == RTLCTimingIdle ? 100 : 5; }
static NSInteger RTLCTimingClamp(RTLCTimingKind kind, NSInteger value) {
    NSInteger bounded = MAX(RTLCTimingMin(kind), MIN(value, RTLCTimingMax(kind)));
    return kind == RTLCTimingIdle ? (bounded / 100) * 100 : bounded;
}
static NSString *RTLCTimingTitle(RTLCTimingKind kind) {
    if (kind == RTLCTimingIdle) return RTLCText(@"收起延时",
            @"Retraction Delay",
            @"收起延遲",
            @"収納までの時間",
            @"접기 지연 시간");
    if (kind == RTLCTimingDrag) return RTLCText(@"拖动解锁时长",
            @"Drag Unlock Delay",
            @"拖動解鎖時長",
            @"ドラッグ解除時間",
            @"드래그 잠금 해제 시간");
    if (kind == RTLCTimingHold) return RTLCText(@"长按时长",
            @"Hold Duration",
            @"長按時長",
            @"長押し時間",
            @"길게 누르기 시간");
    return RTLCText(@"双击间隔",
            @"Double-Tap Interval",
            @"點兩下間隔",
            @"ダブルタップ間隔",
            @"두 번 탭 간격");
}
static NSString *RTLCTimingDigits(NSInteger value) {
    return [NSString stringWithFormat:@"%ld.%02ld", (long)(value / 100), (long)(value % 100)];
}
static NSString *RTLCTimingCompactDigits(NSInteger value) {
    return value % 100 ? RTLCTimingDigits(value) : [NSString stringWithFormat:@"%ld", (long)(value / 100)];
}
static NSString *RTLCTimingValue(NSInteger value) {
    return [NSString stringWithFormat:RTLCText(@"%@ 秒", @"%@ s", @"%@ 秒", @"%@ 秒", @"%@초"), RTLCTimingDigits(value)];
}

@interface RTLCTimingPicker : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate, UIPopoverPresentationControllerDelegate>
@property(nonatomic) RTLCTimingKind kind;
@property(nonatomic) NSInteger initialValue;
@property(nonatomic, copy) void (^onValueChange)(NSInteger value);
@end

@implementation RTLCTimingPicker
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    UIPickerView *picker = [UIPickerView new];
    picker.accessibilityLabel = RTLCTimingTitle(self.kind);
    picker.translatesAutoresizingMaskIntoConstraints = NO;
    picker.dataSource = self;
    picker.delegate = self;
    [self.view addSubview:picker];
    UILayoutGuide *area = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [picker.leadingAnchor constraintEqualToAnchor:area.leadingAnchor constant:8],
        [picker.trailingAnchor constraintEqualToAnchor:area.trailingAnchor constant:-8],
        [picker.topAnchor constraintEqualToAnchor:area.topAnchor],
        [picker.bottomAnchor constraintEqualToAnchor:area.bottomAnchor]
    ]];
    [picker selectRow:(self.initialValue - RTLCTimingMin(self.kind)) / RTLCTimingStep(self.kind)
          inComponent:0 animated:NO];
}
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)controller {
    return UIModalPresentationNone;
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)picker { return 1; }
- (NSInteger)pickerView:(UIPickerView *)picker numberOfRowsInComponent:(NSInteger)component {
    return (RTLCTimingMax(self.kind) - RTLCTimingMin(self.kind)) / RTLCTimingStep(self.kind) + 1;
}
- (NSString *)pickerView:(UIPickerView *)picker titleForRow:(NSInteger)row forComponent:(NSInteger)component {
    NSInteger value = RTLCTimingMin(self.kind) + RTLCTimingStep(self.kind) * row;
    return self.kind == RTLCTimingIdle ? RTLCTimingCompactDigits(value) : RTLCTimingDigits(value);
}
- (void)pickerView:(UIPickerView *)picker didSelectRow:(NSInteger)row inComponent:(NSInteger)component {
    NSInteger value = RTLCTimingMin(self.kind) + RTLCTimingStep(self.kind) * row;
    if (self.onValueChange) self.onValueChange(RTLCTimingClamp(self.kind, value));
}
@end

@interface RTLCSettingsController : UITableViewController <UIAdaptivePresentationControllerDelegate>
@property(nonatomic) BOOL followingActiveSlider, idlePreviewQueued;
@property(nonatomic, strong) UISelectionFeedbackGenerator *sliderFeedback;
@property(nonatomic) BOOL sharingAvailable, sharingEnabled, sharingExcluded;
@property(nonatomic) BOOL doubleTapSettings;
@property(nonatomic, copy) void (^onSettingsGestureChange)(BOOL doubleTap);
@property(nonatomic, copy) BOOL (^onReset)(RTLCResetScope scope);
@property(nonatomic, copy) BOOL (^onSharingChange)(BOOL globalSwitch, BOOL enabled);
@property(nonatomic) float activeThumbPercent;
@property(nonatomic) BOOL idleRetraction, islandAvoidance, captureRequested;
@property(nonatomic) NSInteger idleDelay, settingsHold, settingsDouble, dragHold, idleDepth;
@property(nonatomic) BOOL globalEditAcknowledged, noticeVisible, sharedLastEditor, trackingAppearance;
@property(nonatomic, copy) void (^onDepthChange)(NSInteger depth);
@property(nonatomic, copy) void (^onTimingChange)(RTLCTimingKind kind, NSInteger value);
@property(nonatomic) NSInteger sizePercent, activePercent, idlePercent;
@property(nonatomic) BOOL previewIdle;
@property(nonatomic) RTLCCaptureStatus captureStatus;
@property(nonatomic, copy) NSArray<UILabel *> *captureFooterLabels, *behaviorFooterLabels;
@property(nonatomic, weak) UILabel *globalFooterLabel;
@property(nonatomic) CGFloat footerAlignmentTableWidth;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *footerLeadingBySection;
@property(nonatomic, copy) void (^onChange)(BOOL retract, BOOL island, BOOL capture,
                                            NSInteger size, NSInteger active, NSInteger idle, BOOL previewIdle);
@property(nonatomic, copy) void (^onClosing)(void);
@property(nonatomic, copy) void (^onDismiss)(void);
@property(nonatomic) BOOL closingRequested, observingInteractiveDismissal;
- (void)updateCaptureStatus:(RTLCCaptureStatus)status;
- (void)refreshTimingRows;
- (void)openTimingPicker:(UIButton *)chip;
- (void)refreshBehaviorFooter;
- (void)updateDepthButton:(UIButton *)button;
- (void)refreshVisibleProfileAfterSharing:(BOOL)wasSharing idleWasOn:(BOOL)idleWasOn resetting:(BOOL)resetting;
@end

typedef NS_ENUM(NSInteger, RTLCSettingsSection) {
    RTLCNoticeSection, RTLCAppearanceSection, RTLCBehaviorSection, RTLCEntrySection, RTLCGlobalSection, RTLCCaptureSection, RTLCPartialResetSection, RTLCFullResetSection, RTLCSectionCount
};

@interface RTLCCompactNoticeButton : UIButton
@end
@implementation RTLCCompactNoticeButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if ([super pointInside:point withEvent:event]) return YES;
    if (!self.enabled || self.hidden || !self.userInteractionEnabled) return NO;
    CGFloat vertical = MAX(0, (44 - CGRectGetHeight(self.bounds)) / 2);
    return CGRectContainsPoint(CGRectInset(self.bounds, 0, -vertical), point);
}
@end

static const NSInteger RTLCResetButtonTagBase = 400;

@implementation RTLCSettingsController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.noticeVisible = [self showsGlobalNotice];
    self.tableView.estimatedSectionFooterHeight = 0;
    self.title = RTLCText(@"侧键设置",
            @"Edge Button Settings",
            @"側鍵設定",
            @"エッジボタン設定",
            @"엣지 버튼 설정");
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(closeSettings)];
}
- (void)beginConfirmedClose {
    if (self.closingRequested) return;
    self.closingRequested = YES;
    if (self.onClosing) self.onClosing();
}
- (void)closeSettings {
    if (self.closingRequested) return;
    [self beginConfirmedClose];
    [self.view endEditing:YES];
    [self dismissViewControllerAnimated:YES completion:self.onDismiss];
}
- (void)presentationControllerWillDismiss:(UIPresentationController *)presentationController {
    if (self.closingRequested || self.observingInteractiveDismissal) return;
    id<UIViewControllerTransitionCoordinator> coordinator = presentationController.presentedViewController.transitionCoordinator;
    if (!coordinator || !coordinator.isInteractive) return;
    self.observingInteractiveDismissal = YES;
    __weak RTLCSettingsController *weakSelf = self;
    [coordinator notifyWhenInteractionChangesUsingBlock:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        RTLCSettingsController *panel = weakSelf;
        panel.observingInteractiveDismissal = NO;
        if (!context.isCancelled) [panel beginConfirmedClose];
    }];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)presentationController {
    if (self.onDismiss) self.onDismiss();
}
- (BOOL)showsGlobalNotice {
    return self.sharingEnabled && !self.sharingExcluded && !self.sharedLastEditor && !self.globalEditAcknowledged;
}
- (BOOL)locksSettingsInSection:(NSInteger)section {
    return [self showsGlobalNotice] && section != RTLCNoticeSection &&
           section != RTLCGlobalSection && section != RTLCFullResetSection;
}
- (void)applyEditingStateToButton:(UIButton *)button locked:(BOOL)locked color:(UIColor *)color {
    if (!button) return;
    button.enabled = !locked;
    UIButtonConfiguration *style = button.configuration;
    if (style) {
        style.baseForegroundColor = locked ? UIColor.tertiaryLabelColor : color;
        if (style.attributedTitle.length) {
            NSMutableAttributedString *title = [style.attributedTitle mutableCopy];
            NSRange range = NSMakeRange(0, title.length);
            if (locked) [title addAttribute:NSForegroundColorAttributeName value:UIColor.tertiaryLabelColor range:range];
            else [title removeAttribute:NSForegroundColorAttributeName range:range];
            style.attributedTitle = title;
        }
        button.configuration = style;
    }
}
- (void)updateResetButtonsInView:(UIView *)view locked:(BOOL)locked {
    for (NSInteger scope = RTLCResetPosition; scope <= RTLCResetAll; ++scope) {
        UIButton *button = (UIButton *)[view viewWithTag:RTLCResetButtonTagBase + scope];
        if (![button isKindOfClass:UIButton.class]) continue;
        [button setTitleColor:UIColor.tertiaryLabelColor forState:UIControlStateDisabled];
        button.enabled = !locked;
    }
}
- (void)updateEditingStateForCell:(UITableViewCell *)cell section:(NSInteger)section {
    BOOL locked = [self locksSettingsInSection:section];
    cell.userInteractionEnabled = !locked;
    // Apply a single semantic disabled text color, not a second alpha multiplier.
    // Keep UIKit's normal automatic configuration updates when editing is allowed.
    if (section == RTLCBehaviorSection || section == RTLCEntrySection || section == RTLCCaptureSection) {
        UIListContentConfiguration *style = (UIListContentConfiguration *)cell.contentConfiguration;
        if ([style isKindOfClass:UIListContentConfiguration.class]) {
            cell.automaticallyUpdatesContentConfiguration = !locked;
            style = [style copy];
            if (locked) {
                style.textProperties.color = UIColor.tertiaryLabelColor;
                style.textProperties.colorTransformer = nil;
            } else {
                UIListContentConfiguration *normal = [UIListContentConfiguration cellConfiguration];
                style.textProperties.color = normal.textProperties.color;
                style.textProperties.colorTransformer = normal.textProperties.colorTransformer;
            }
            cell.contentConfiguration = style;
        }
    }
    // UIKit may manage accessory alpha and reset buttons live outside contentView.
    // Apply the actual disabled state directly to each control instead.
    if (section == RTLCAppearanceSection) {
        for (NSInteger row = 0; row < 3; ++row) {
            UILabel *label = (UILabel *)[cell.contentView viewWithTag:300 + row];
            label.textColor = locked ? UIColor.tertiaryLabelColor : UIColor.labelColor;
            UISlider *slider = (UISlider *)[cell.contentView viewWithTag:100 + row];
            slider.enabled = !locked && (row != 2 || RTLCIdleFraction(self.activePercent) > 0);
            UIButton *number = (UIButton *)[cell.contentView viewWithTag:200 + row];
            [self applyEditingStateToButton:number locked:locked color:UIColor.secondaryLabelColor];
        }
    } else if (section == RTLCBehaviorSection || section == RTLCEntrySection || section == RTLCCaptureSection) {
        UIView *accessory = cell.accessoryView;
        if ([accessory isKindOfClass:UISwitch.class]) {
            UISwitch *toggle = (UISwitch *)accessory;
            toggle.onTintColor = locked ? UIColor.systemGray3Color : nil;
            toggle.enabled = !locked;
        } else if ([accessory isKindOfClass:UIButton.class]) {
            UIButton *menu = (UIButton *)accessory;
            menu.tintColor = locked ? UIColor.tertiaryLabelColor : UIColor.secondaryLabelColor;
            [self applyEditingStateToButton:menu locked:locked color:UIColor.secondaryLabelColor];
        } else if ([accessory isKindOfClass:UIStackView.class]) {
            for (UIView *child in ((UIStackView *)accessory).arrangedSubviews) {
                if ([child isKindOfClass:UIButton.class])
                    [self applyEditingStateToButton:(UIButton *)child locked:locked color:UIColor.labelColor];
                else if ([child isKindOfClass:UILabel.class])
                    ((UILabel *)child).textColor = locked ? UIColor.tertiaryLabelColor : UIColor.secondaryLabelColor;
            }
        }
    } else if (section == RTLCPartialResetSection || section == RTLCFullResetSection) {
        [self updateResetButtonsInView:cell locked:locked];
    }
    if (locked) cell.accessibilityTraits |= UIAccessibilityTraitNotEnabled;
    else cell.accessibilityTraits &= ~UIAccessibilityTraitNotEnabled;
}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    [self updateEditingStateForCell:cell section:path.section];
}
- (void)refreshGlobalNotice {
    if (self.trackingAppearance) return;
    BOOL visible = [self showsGlobalNotice];
    if (self.noticeVisible == visible) return;
    self.noticeVisible = visible;
    [UIView performWithoutAnimation:^{
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:RTLCNoticeSection] withRowAnimation:UITableViewRowAnimationNone];
        for (UITableViewCell *cell in self.tableView.visibleCells) {
            NSIndexPath *path = [self.tableView indexPathForCell:cell];
            if (path) [self updateEditingStateForCell:cell section:path.section];
        }
    }];
}
- (void)acknowledgeGlobalEdit {
    if (![self showsGlobalNotice]) return;
    self.globalEditAcknowledged = YES;
    [self refreshGlobalNotice];
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == RTLCAppearanceSection) return RTLCText(@"外观",
            @"Appearance",
            @"外觀",
            @"外観",
            @"외관");
    if (section == RTLCBehaviorSection) return RTLCText(@"侧键行为",
            @"Edge Button Behavior",
            @"側鍵行為",
            @"エッジボタンの動作",
            @"엣지 버튼 동작");
    if (section == RTLCEntrySection) return RTLCText(@"进入设置",
            @"Open Settings",
            @"進入設定",
            @"設定を開く",
            @"설정 열기");
    if (section == RTLCGlobalSection) return RTLCText(@"全局设置",
            @"Global Settings",
            @"全域設定",
            @"グローバル設定",
            @"전역 설정");
    if (section == RTLCCaptureSection) return RTLCText(@"实验性",
            @"Experimental",
            @"實驗性",
            @"実験的",
            @"실험적");
    return nil;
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
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    // An actual zero asks the table to fall back to the grouped header height.
    return section == RTLCNoticeSection ? CGFLOAT_MIN : UITableViewAutomaticDimension;
}
- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForHeaderInSection:(NSInteger)section {
    return section == RTLCNoticeSection ? CGFLOAT_MIN : tableView.estimatedSectionHeaderHeight;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == RTLCNoticeSection) return self.noticeVisible ? 1 : 0;
    if (section == RTLCGlobalSection) return self.sharingEnabled ? 2 : 1;
    if (section == RTLCBehaviorSection) return self.idleRetraction ? 5 : 3;
    if (section == RTLCEntrySection) return 2;
    if (section == RTLCPartialResetSection) return RTLCResetAll;
    return section == RTLCAppearanceSection ? 3 : 1;
}
- (NSString *)footerTextForSection:(NSInteger)section {
    if (section == RTLCAppearanceSection) return RTLCText(@"点击右侧百分比可精确输入。静止上限跟随活跃值，但不会覆盖你原本的静止值。",
            @"Tap a percentage on the right to enter an exact value. The idle limit follows the active value without overwriting your original idle value.",
            @"點一下右側百分比可精確輸入。靜止上限跟隨活躍值，但不會覆蓋你原本的靜止值。",
            @"右側のパーセンテージをタップすると数値を直接入力できます。静止時の上限はアクティブ値に従いますが、元の静止値は上書きされません。",
            @"오른쪽 퍼센트를 탭하면 정확한 값을 입력할 수 있습니다. 대기 상태의 상한은 활성 값에 맞춰지지만, 원래의 대기 값은 덮어쓰지 않습니다.");
    if (section == RTLCGlobalSection) {
        if (!self.sharingAvailable) return RTLCText(@"当前 LiveContainer 环境不支持跨 App 全局设置。",
            @"This LiveContainer environment doesn't support cross-app global settings.",
            @"目前 LiveContainer 環境不支援跨 App 全域設定。",
            @"この LiveContainer 環境では App 間のグローバル設定に対応していません。",
            @"현재 LiveContainer 환경에서는 앱 간 전역 설정을 지원하지 않습니다.");
        NSString *base = RTLCText(@"开启后，将当前 App 的设置和位置作为全局设置；在任一 App 中修改某项时，仅该项会同时更新到全局设置和该 App 的独立设置。关闭后，各 App 使用各自的独立设置。",
            @"When enabled, this app's settings and position become the global settings. When you change an item in any app, only that item updates both global settings and that app's per-app settings. When disabled, each app uses its own per-app settings.",
            @"開啟後，將目前 App 的設定與位置作為全域設定；在任一 App 中修改某項時，僅該項會同時更新至全域設定與該 App 的獨立設定。關閉後，各 App 使用各自的獨立設定。",
            @"オンにすると、この App の設定と位置がグローバル設定になります。いずれかの App で項目を変更すると、その項目のみグローバル設定とその App の個別設定の両方に反映されます。オフにすると、各 App はそれぞれの個別設定を使用します。",
            @"켜면 이 앱의 설정과 위치가 전역 설정으로 적용됩니다. 어느 앱에서든 항목을 변경하면 해당 항목만 전역 설정과 그 앱의 개별 설정에 함께 반영됩니다. 끄면 각 앱이 저마다의 개별 설정을 사용합니다.");
        if (!self.sharingEnabled) return base;
        NSString *exclusion = RTLCText(@"开启「排除此 App」后，当前 App 使用独立设置，不影响其他 App；取消排除后会重新使用全局设置。",
            @"Turning on \"Exclude This App\" lets this app use its own per-app settings without affecting other apps. Turning it off resumes using global settings.",
            @"開啟「排除此 App」後，目前 App 使用獨立設定，不影響其他 App；取消排除後會重新使用全域設定。",
            @"「この App を除外」をオンにすると、他の App に影響せずこの App のみ個別設定を使用します。オフにすると再びグローバル設定を使用します。",
            @"‘이 앱 제외’를 켜면 다른 앱에 영향을 주지 않고 이 앱만 개별 설정을 사용합니다. 끄면 다시 전역 설정을 사용합니다.");
        return [NSString stringWithFormat:@"%@\n\n%@", base, exclusion];
    }
    if (section == RTLCPartialResetSection) return RTLCText(@"仅恢复所选类别，不会关闭全局设置，也不影响截屏和录屏隐藏。若当前 App 正在使用全局设置，也会同步恢复全局设置中的该类别。",
            @"Resets only the selected category without turning off global settings or affecting screenshot and recording hiding. If this app is using global settings, the same category in global settings is also reset.",
            @"僅恢復所選類別，不會關閉全域設定，也不影響截圖和螢幕錄影隱藏。若目前 App 正在使用全域設定，也會同步恢復全域設定中的該類別。",
            @"選択したカテゴリのみリセットします。グローバル設定はオフにならず、スクリーンショット・画面収録での非表示にも影響しません。この App がグローバル設定を使用している場合、グローバル設定の該当カテゴリも同時にリセットされます。",
            @"선택한 항목만 초기화하며, 전역 설정을 끄거나 스크린샷 및 화면 기록 숨기기에 영향을 주지 않습니다. 이 앱이 전역 설정을 사용 중인 경우 전역 설정의 해당 항목도 함께 초기화됩니다.");
    if (section == RTLCFullResetSection) {
        NSString *help = RTLCText(@"将当前 App 的全部侧键设置和位置恢复默认，关闭全局设置并清空排除名单，不影响其他 App 的独立设置。",
            @"Resets all edge button settings and position for this app to defaults, disables global settings, and clears the exclusion list without affecting other apps' per-app settings.",
            @"將目前 App 的全部側鍵設定與位置恢復預設，關閉全域設定並清空排除名單，不影響其他 App 的獨立設定。",
            @"この App のエッジボタン設定と位置をすべて初期値に戻し、グローバル設定をオフにして除外リストを消去します。他の App の個別設定には影響しません。",
            @"이 앱의 모든 엣지 버튼 설정과 위치를 기본값으로 되돌리고, 전역 설정을 끄며 제외 목록을 비웁니다. 다른 앱의 개별 설정에는 영향을 주지 않습니다.");
        return [NSString stringWithFormat:@"%@\n\n%@", help, RTLCPreviewLanguageDiagnostic()];
    }
    return nil;
}
- (void)refreshCaptureFooter {
    for (NSUInteger index = 0; index < self.captureFooterLabels.count; ++index) {
        UILabel *label = self.captureFooterLabels[index];
        BOOL visible = index == (NSUInteger)self.captureStatus;
        label.alpha = visible ? 1 : 0;
        label.accessibilityElementsHidden = !visible;
    }
}
- (void)refreshBehaviorFooter {
    NSUInteger selected = (self.islandAvoidance ? 2 : 0) + (self.idleRetraction ? 1 : 0);
    for (NSUInteger i = 0; i < self.behaviorFooterLabels.count; ++i) {
        self.behaviorFooterLabels[i].alpha = i == selected ? 1 : 0;
        self.behaviorFooterLabels[i].accessibilityElementsHidden = i != selected;
    }
}
- (NSArray<NSString *> *)footerMessagesForSection:(NSInteger)section {
    if (section == RTLCBehaviorSection) {
        NSString *drag = RTLCText(@"按住侧键，轻震后即可拖动。",
            @"Hold the edge button until you feel a light tap to drag.",
            @"按住側鍵，輕震後即可拖動。",
            @"エッジボタンを長押しし、軽く振動したらドラッグできます。",
            @"엣지 버튼을 길게 눌러 가벼운 진동이 울리면 드래그할 수 있습니다.");
        NSArray *landscape = @[
            RTLCText(@"横屏避让已关闭，横屏时不会自动换边避让灵动岛。",
            @"Dynamic Island avoidance is off. The button won't automatically switch sides in landscape.",
            @"橫向避讓已關閉，橫向時不會自動換邊避讓動態島。",
            @"横画面回避はオフです。横向き時に Dynamic Island を避けて自動で反対側へ移動しません。",
            @"가로 화면 회피가 꺼져 있습니다. 가로 모드에서 Dynamic Island를 피해 자동으로 반대쪽으로 이동하지 않습니다."),
            RTLCText(@"开启横屏避让后，横屏时会停靠到灵动岛对侧，切回竖屏恢复原位。",
            @"With Dynamic Island avoidance on, the button docks on the opposite side in landscape and returns to its original position in portrait.",
            @"開啟橫向避讓後，橫向時會停靠至動態島對側，切回直向恢復原位。",
            @"横画面回避がオンの場合、横向き時は Dynamic Island の反対側に配置され、縦向きに戻ると元の位置に戻ります。",
            @"가로 화면 회피를 켜면 가로 모드에서 Dynamic Island 반대쪽에 배치되며, 세로 모드로 돌아오면 원래 위치로 복귀합니다.")];
        NSArray *idle = @[
            RTLCText(@"闲置收起已关闭，侧键会保持完整显示。",
            @"Idle retraction is off. The button stays fully visible.",
            @"閒置收起已關閉，側鍵會保持完整顯示。",
            @"待機時の収納はオフです。エッジボタンは常に全体が表示されます。",
            @"대기 시 접기가 꺼져 있습니다. 엣지 버튼이 항상 전체 모습으로 표시됩니다."),
            RTLCText(@"开启闲置收起后，侧键会在设定时间后按所选深度收起，触摸范围不变。",
            @"With idle retraction on, the button retracts to the selected depth after the set delay while keeping the same touch area.",
            @"開啟閒置收起後，側鍵會在設定時間後依所選深度收起，觸控範圍不變。",
            @"待機時の収納がオンの場合、設定時間が経過すると選んだ深さで収納されます（タッチ範囲は変わりません）。",
            @"대기 시 접기를 켜면 설정된 시간이 지난 뒤 선택한 깊이만큼 접히며, 터치 영역은 그대로 유지됩니다.")];
        NSMutableArray *messages = [NSMutableArray arrayWithCapacity:4];
        for (NSString *rotation in landscape) for (NSString *retraction in idle)
            [messages addObject:[NSString stringWithFormat:@"%@ %@\n\n%@", drag, rotation, retraction]];
        return messages;
    }
    if (section == RTLCEntrySection) return @[RTLCText(@"双击：在设定间隔内双击侧键即可打开设置；单击返回会在该间隔结束后触发。\n\n长按松手：按住侧键达到设定时长后，原地松手即可打开设置；拖动过侧键则不会触发。",
            @"Double-Tap: Double-tap the edge button within the set interval to open Settings. Single-tap to return triggers after the interval ends.\n\nHold & Release: Hold the edge button for the set duration, then release in place to open Settings. Dragging cancels it.",
            @"點兩下：在設定間隔內點兩下側鍵即可開啟設定；單點返回會在該間隔結束後觸發。\n\n長按放開：按住側鍵達到設定時長後，原地放開即可開啟設定；拖動過側鍵則不會觸發。",
            @"ダブルタップ：設定した間隔内にエッジボタンをダブルタップすると設定が開きます。シングルタップでの戻る動作はその間隔の経過後に実行されます。\n\n長押しして離す：エッジボタンを設定時間まで長押しし、そのまま指を離すと設定が開きます。ドラッグした場合は開きません。",
            @"두 번 탭: 설정된 간격 안에 엣지 버튼을 두 번 탭하면 설정이 열립니다. 한 번 탭해 돌아가는 동작은 해당 간격이 지난 뒤 실행됩니다.\n\n길게 누른 뒤 떼기: 엣지 버튼을 설정 시간만큼 길게 누른 뒤 제자리에서 손을 떼면 설정이 열립니다. 드래그한 경우에는 열리지 않습니다.")];
    if (section != RTLCCaptureSection) {
        NSString *value = [self footerTextForSection:section];
        return value ? @[value] : @[];
    }
    return @[
        RTLCText(@"默认关闭。开启后会尝试在截屏和录屏中隐藏侧键。",
            @"Off by default. When enabled, tries to hide the edge button from screenshots and screen recordings.",
            @"預設關閉。開啟後會嘗試在截圖和螢幕錄影中隱藏側鍵。",
            @"初期設定ではオフです。オンにすると、スクリーンショットや画面収録からエッジボタンを隠すことを試みます。",
            @"기본값은 꺼짐입니다. 켜면 스크린샷과 화면 기록에서 엣지 버튼을 숨기도록 시도합니다."),
        RTLCText(@"当前环境不支持此实验功能，已恢复正常显示。",
            @"This experimental feature isn't available in the current environment. Normal display has been restored.",
            @"目前環境不支援此實驗功能，已恢復正常顯示。",
            @"現在の環境ではこの実験的機能を利用できないため、通常表示に戻しました。",
            @"현재 환경에서는 이 실험적 기능을 사용할 수 없어 일반 표시로 복원되었습니다."),
        RTLCText(@"已开启隐藏，请实际截屏或录屏确认效果；若显示异常可随时关闭。",
            @"Hiding is enabled. Take a screenshot or recording to verify, and turn it off if visuals look wrong.",
            @"已開啟隱藏，請實際截圖或螢幕錄影確認效果；若顯示異常可隨時關閉。",
            @"非表示が有効です。実際にスクリーンショットや画面収録で確認し、表示に異常があればオフにしてください。",
            @"숨김이 켜져 있습니다. 직접 스크린샷이나 화면 기록으로 확인하고, 표시가 이상하면 끌 수 있습니다.")
    ];
}
- (UIFont *)footerFont {
    return [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote compatibleWithTraitCollection:self.traitCollection];
}
- (UILayoutGuide *)titleGuideInView:(UIView *)view {
    if ([view isKindOfClass:UIListContentView.class]) {
        return ((UIListContentView *)view).textLayoutGuide;
    }
    for (UIView *child in view.subviews) {
        UILayoutGuide *guide = [self titleGuideInView:child];
        if (guide) return guide;
    }
    return nil;
}
- (UIEdgeInsets)footerTextInsetsForTableView:(UITableView *)tableView section:(NSInteger)section {
    UIEdgeInsets safe = tableView.safeAreaInsets;
    NSNumber *measured = nil;
    if (fabs(self.footerAlignmentTableWidth - CGRectGetWidth(tableView.bounds)) < 0.5) {
        measured = self.footerLeadingBySection[@(section)] ?: self.footerLeadingBySection.allValues.firstObject;
    }
    // Before the rows have been laid out, use the nominal inset for height measurement only.
    CGFloat inset = measured ? measured.doubleValue : 36;
    return UIEdgeInsetsMake(RTLCFooterTopInset, safe.left + inset,
                            RTLCFooterBottomInset, safe.right + inset);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UITableView *table = self.tableView;
    CGFloat width = CGRectGetWidth(table.bounds);
    if (!self.footerLeadingBySection || fabs(self.footerAlignmentTableWidth - width) >= 0.5) {
        self.footerAlignmentTableWidth = width;
        self.footerLeadingBySection = [NSMutableDictionary dictionary];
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
        if (inset >= 0 && inset < width / 3) self.footerLeadingBySection[@(path.section)] = @(inset);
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
    for (NSString *message in messages) {
        UILabel *label = [UILabel new];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.numberOfLines = 0;
        label.font = [self footerFont];
        label.adjustsFontForContentSizeCategory = YES;
        label.textColor = UIColor.secondaryLabelColor;
        label.text = message;
        label.isAccessibilityElement = YES;
        [footer.contentView addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [label.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [label.topAnchor constraintEqualToAnchor:margins.topAnchor],
            [label.bottomAnchor constraintLessThanOrEqualToAnchor:margins.bottomAnchor]
        ]];
        [labels addObject:label];
    }
    // Keep the height of the longest status while showing just the current one.
    if (section == RTLCCaptureSection) {
        self.captureFooterLabels = labels;
        [self refreshCaptureFooter];
    } else if (section == RTLCBehaviorSection) {
        self.behaviorFooterLabels = labels;
        [self refreshBehaviorFooter];
    } else if (section == RTLCGlobalSection) {
        self.globalFooterLabel = labels.firstObject;
    }
    return footer;
}
- (void)updateCaptureStatus:(RTLCCaptureStatus)status {
    if (self.captureStatus == status) return;
    self.captureStatus = status;
    [UIView performWithoutAnimation:^{ [self refreshCaptureFooter]; }];
}
- (void)commitSettings {
    if ([self showsGlobalNotice]) return;
    if (self.onChange) self.onChange(self.idleRetraction, self.islandAvoidance, self.captureRequested,
                                     self.sizePercent, self.activePercent, self.idlePercent, self.previewIdle);
}
- (NSString *)appearanceName:(NSInteger)row {
    if (row == 0) return RTLCText(@"侧键大小",
            @"Button Size",
            @"側鍵大小",
            @"ボタンサイズ",
            @"버튼 크기");
    if (row == 1) return RTLCText(@"活跃不透明度",
            @"Active Opacity",
            @"活躍不透明度",
            @"アクティブ時の不透明度",
            @"활성 불투명도");
    return RTLCText(@"静止不透明度",
            @"Idle Opacity",
            @"靜止不透明度",
            @"静止時の不透明度",
            @"대기 불투명도");
}
- (NSInteger)appearancePercent:(NSInteger)row {
    return row == 0 ? self.sizePercent : row == 1 ? self.activePercent : RTLCEffectiveIdle((int)self.activePercent, (int)self.idlePercent);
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
    slider.enabled = max > 0 && ![self showsGlobalNotice];
}
- (void)updateAppearanceControls:(NSInteger)row synchronizeSlider:(BOOL)sync {
    const NSInteger value = [self appearancePercent:row];
    UISlider *slider = (UISlider *)[self.tableView viewWithTag:100 + row];
    UIButton *number = (UIButton *)[self.tableView viewWithTag:200 + row];
    if (row == 2 && !self.followingActiveSlider) [self configureIdleRange:slider activePercent:self.activePercent];
    float display = row == 2 ? RTLCIdleFraction(value) : value;
    if (sync && slider && fabsf(slider.value - display) > 0.0001f)
        [slider setValue:display animated:NO];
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
    NSInteger lower = row == 0 ? RTLCFineSizeMin : RTLCFineOpacityMin, upper = row == 0 ? RTLCFineSizeMax : row == 2 ? self.activePercent : RTLCFineOpacityMax;
    NSInteger value = RTLCFinePercent(raw, (int)lower, (int)upper);
    self.previewIdle = row == 2;
    NSInteger prior = [self appearancePercent:row], priorIdle = self.idlePercent;
    if (row == 0) self.sizePercent = value;
    else if (row == 1) self.activePercent = value;
    else self.idlePercent = value;
    [self updateAppearanceControls:row synchronizeSlider:settle];
    if (row == 1 && prior != self.activePercent) [self updateAppearanceControls:2 synchronizeSlider:!self.followingActiveSlider];
    if (prior != [self appearancePercent:row] || priorIdle != self.idlePercent || settle) [self commitSettings];
}
- (void)applySlider:(UISlider *)slider settle:(BOOL)settle {
    NSInteger row = slider.tag - 100;
    double raw = row == 2 ? RTLCIdlePercentFromFraction(slider.value) : slider.value;
    if (row == 2 && RTLCFinePercent(raw, RTLCFineOpacityMin, (int)self.activePercent) == [self appearancePercent:2]) {
        // Touching an already capped knob must not overwrite the stored preference.
        if (settle || raw > self.activePercent + 0.001) [self updateAppearanceControls:2 synchronizeSlider:YES];
        return;
    }
    [self setAppearanceRow:row percent:raw settle:settle];
}
- (void)previewLinkedIdleThumb:(float)activePercent {
    self.activeThumbPercent = activePercent;
    if (self.idlePreviewQueued) return;
    self.idlePreviewQueued = YES;
    __weak RTLCSettingsController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        RTLCSettingsController *panel = weakSelf;
        panel.idlePreviewQueued = NO;
        if (!panel.followingActiveSlider) return;
        UISlider *idle = (UISlider *)[panel.tableView viewWithTag:102];
        if (!idle) return;
        float cap = panel.activeThumbPercent;
        float position = RTLCIdleFraction(fmin(cap, panel.idlePercent));
        [UIView performWithoutAnimation:^{
            [panel configureIdleRange:idle activePercent:cap];
            if (fabsf(idle.value - position) > 0.0001f) [idle setValue:position animated:NO];
        }];
    });
}
- (void)dragAppearance:(RTLCSettingsSlider *)slider {
    if ([self showsGlobalNotice]) return;
    if (slider.ignoresTrackingUntilNewTouch) return;
    if (@available(iOS 26.0, *)) {
        if (slider.isTracking) {
            double raw = slider.tag == 102 ? RTLCIdlePercentFromFraction(slider.value) : slider.value;
            double limit = slider.tag == 102 ? self.activePercent : RTLCFineOpacityMax;
            if (slider.tag == 102) raw = fmin(raw, limit);
            RTLCSliderTickFeedback tick = slider.tickFeedback;
            BOOL crossed = RTLCSliderTickCrossed(&tick, raw);
            slider.tickFeedback = tick;
            if (crossed) {
                [self.sliderFeedback selectionChanged];
                [self.sliderFeedback prepare];
            }
        }
    }
    if (slider.tag == 101 && self.followingActiveSlider) [self previewLinkedIdleThumb:slider.value];
    [self applySlider:slider settle:NO];
}
- (void)finishAppearance:(RTLCSettingsSlider *)slider {
    if (!slider.ignoresTrackingUntilNewTouch && ![self showsGlobalNotice]) {
        if (slider.tag == 101) self.followingActiveSlider = NO;
        [self applySlider:slider settle:YES];
        if (slider.tag == 101) [self updateAppearanceControls:2 synchronizeSlider:YES];
    }
    self.trackingAppearance = NO;
    [self refreshGlobalNotice];
}
- (void)cancelAppearance:(UISlider *)slider {
    if (slider.tag == 101) {
        self.followingActiveSlider = NO;
        [self updateAppearanceControls:2 synchronizeSlider:YES];
    }
    self.trackingAppearance = NO;
    [self refreshGlobalNotice];
}
- (void)startAppearance:(RTLCSettingsSlider *)slider {
    if ([self showsGlobalNotice]) return;
    self.trackingAppearance = YES;
    [self.view endEditing:YES];
    if (@available(iOS 26.0, *)) {
        double raw = slider.tag == 102 ? fmin(self.activePercent, RTLCIdlePercentFromFraction(slider.value)) : slider.value;
        slider.tickFeedback = (RTLCSliderTickFeedback){raw, 0};
        if (!self.sliderFeedback) self.sliderFeedback = [UISelectionFeedbackGenerator new];
        [self.sliderFeedback prepare];
    }
    self.followingActiveSlider = slider.tag == 101;
    self.previewIdle = slider.tag == 102;
    [self commitSettings];
}
- (void)enterAppearance:(UIButton *)button {
    if ([self showsGlobalNotice]) return;
    NSInteger row = button.tag - 200, lo = row == 0 ? RTLCFineSizeMin : RTLCFineOpacityMin;
    NSInteger hi = row == 0 ? RTLCFineSizeMax : row == 2 ? self.activePercent : RTLCFineOpacityMax;
    NSString *message = [NSString stringWithFormat:RTLCText(@"请输入 %ld–%ld 之间的整数百分比。",
            @"Enter a whole percentage between %ld and %ld.",
            @"請輸入 %ld–%ld 之間的整數百分比。",
            @"%ld〜%ld の整数（%%）を入力してください。",
            @"%ld–%ld 사이의 정수 퍼센트를 입력하세요."),
                                                    (long)lo, (long)hi];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[self appearanceName:row]
                                      message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.text = [NSString stringWithFormat:@"%ld", (long)[self appearancePercent:row]];
        field.accessibilityLabel = [self appearanceName:row];
    }];
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(@"取消", @"Cancel", @"取消", @"キャンセル", @"취소") style:UIAlertActionStyleCancel handler:nil]];
    __weak RTLCSettingsController *weakSelf = self;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(@"应用", @"Apply", @"套用", @"適用", @"적용") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *entry = weakAlert.textFields.firstObject.text;
        if (!entry.length) return;
        NSScanner *scanner = [NSScanner scannerWithString:entry];
        NSInteger value = 0;
        if (![scanner scanInteger:&value] || !scanner.isAtEnd) return;
        RTLCSettingsController *panel = weakSelf;
        if (!panel || [panel showsGlobalNotice]) return;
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
    slider.minimumValue = row == 0 ? RTLCFineSizeMin : row == 1 ? RTLCFineOpacityMin : 0;
    slider.maximumValue = row == 0 ? RTLCFineSizeMax : row == 1 ? RTLCFineOpacityMax : 1;
    if (@available(iOS 26.0, *)) {
        UISliderTrackConfiguration *track = [UISliderTrackConfiguration configurationWithNumberOfTicks:row == 0
            ? (RTLCFineSizeMax - RTLCFineSizeMin) / 10 + 1
            : (RTLCFineOpacityMax - RTLCFineOpacityMin) / 10 + 1];
        track.allowsTickValuesOnly = NO;
        slider.trackConfiguration = track;
    }
    if (row == 2) [self configureIdleRange:slider activePercent:self.activePercent];
    else slider.enabled = ![self showsGlobalNotice];
    slider.value = row == 2 ? RTLCIdleFraction((int)[self appearancePercent:row]) : [self appearancePercent:row];
    slider.accessibilityLabel = [self appearanceName:row];
    slider.accessibilityValue = RTLCPercent((int)[self appearancePercent:row]);
    [slider addTarget:self action:@selector(startAppearance:) forControlEvents:UIControlEventTouchDown];
    [slider addTarget:self action:@selector(dragAppearance:) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(finishAppearance:)
     forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    [slider addTarget:self action:@selector(cancelAppearance:) forControlEvents:UIControlEventTouchCancel];
    return slider;
}
- (void)resetVisibleAppearanceSlider:(NSInteger)row {
    RTLCSettingsSlider *slider = (RTLCSettingsSlider *)[self.tableView viewWithTag:100 + row];
    const float target = row == 2 ? RTLCIdleFraction((int)[self appearancePercent:row]) : [self appearancePercent:row];
    if (!slider || (!slider.isTracking && fabsf(slider.value - target) <= 0.0001f)) return;
    UIView *parent = slider.superview;
    if (![parent isKindOfClass:UIStackView.class]) return;
    UIStackView *stack = (UIStackView *)parent;
    NSUInteger index = [stack.arrangedSubviews indexOfObjectIdenticalTo:slider];
    if (index == NSNotFound) return;
    // UIKit can keep drawing the old thumb while the original touch is down.
    // Retire only that slider, leaving every row, number, and scroll position intact.
    slider.ignoresTrackingUntilNewTouch = YES;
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
    label.tag = 300 + row;

    UIButtonConfiguration *config = [UIButtonConfiguration tintedButtonConfiguration];
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.baseForegroundColor = UIColor.secondaryLabelColor;
    config.baseBackgroundColor = UIColor.tertiaryLabelColor;
    config.attributedTitle = RTLCPercentTitle(value);
    config.titleLineBreakMode = NSLineBreakByClipping;
    config.image = [UIImage systemImageNamed:@"pencil"
                      withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10
                                                              weight:UIImageSymbolWeightSemibold]];
    config.imagePlacement = NSDirectionalRectEdgeTrailing;
    config.imagePadding = 5;
    config.contentInsets = RTLCPillInsets();
    UIButton *number = [UIButton buttonWithConfiguration:config primaryAction:nil];
    number.tag = 200 + row;
    number.accessibilityLabel = [NSString stringWithFormat:RTLCText(@"编辑%@百分比", @"Edit %@ percentage", @"編輯%@百分比", @"「%@」のパーセント値を編集", @"‘%@’ 백분율 편집"), name];
    number.accessibilityValue = value;
    [number addTarget:self action:@selector(enterAppearance:) forControlEvents:UIControlEventTouchUpInside];
    [number setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    // Size all three chips for the widest formatted value, including the system's padding.
    UIButtonConfiguration *widest = [config copy];
    widest.attributedTitle = RTLCPercentTitle(RTLCPercent(RTLCFineSizeMax));
    UIButton *sizing = [UIButton buttonWithConfiguration:widest primaryAction:nil];
    CGFloat width = MAX(94, ceil(sizing.intrinsicContentSize.width));
    [[number.widthAnchor constraintEqualToConstant:width] setActive:YES];
    [[number.heightAnchor constraintGreaterThanOrEqualToConstant:36] setActive:YES];

    RTLCSettingsSlider *slider = [self makeAppearanceSlider:row];

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[label, number]];
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 8;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[header, slider]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 6;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [cell.contentView addSubview:stack];
    UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:margins.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor]
    ]];
    return cell;
}
- (void)updateSettingsGestureButton:(UIButton *)button {
    if (!button) return;
    __weak RTLCSettingsController *weakSelf = self;
    __weak UIButton *weakButton = button;
    UIAction *(^option)(BOOL) = ^UIAction *(BOOL doubleTap) {
        UIAction *item = [UIAction actionWithTitle:RTLCSettingsGestureTitle(doubleTap) image:nil identifier:nil
            handler:^(__kindof UIAction *action) {
                RTLCSettingsController *panel = weakSelf;
                if (!panel || [panel showsGlobalNotice] || panel.doubleTapSettings == doubleTap) return;
                panel.doubleTapSettings = doubleTap;
                if (panel.onSettingsGestureChange) panel.onSettingsGestureChange(doubleTap);
                [panel updateSettingsGestureButton:weakButton];
                [panel refreshTimingRows];
            }];
        item.state = self.doubleTapSettings == doubleTap ? UIMenuElementStateOn : UIMenuElementStateOff;
        return item;
    };
    button.menu = [UIMenu menuWithTitle:@"" children:@[option(YES), option(NO)]];
    NSString *value = RTLCSettingsGestureTitle(self.doubleTapSettings);
    UIButtonConfiguration *configuration = button.configuration;
    configuration.title = value;
    configuration.titleLineBreakMode = NSLineBreakByTruncatingTail;
    button.configuration = configuration;
    button.accessibilityValue = value;

}

- (NSInteger)valueForTimingKind:(RTLCTimingKind)kind {
    return kind == RTLCTimingIdle ? self.idleDelay : kind == RTLCTimingHold ? self.settingsHold : kind == RTLCTimingDrag ? self.dragHold : self.settingsDouble;
}
- (void)configureTimingCell:(UITableViewCell *)cell kind:(RTLCTimingKind)kind {
    if (!cell) return;
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    content.text = RTLCTimingTitle(kind);
    cell.contentConfiguration = content;
    UIStackView *accessory = [cell.accessoryView isKindOfClass:UIStackView.class] ? (UIStackView *)cell.accessoryView : nil;
    UIButton *chip = (UIButton *)accessory.arrangedSubviews.firstObject;
    if (!accessory) {
        chip = [UIButton buttonWithType:UIButtonTypeSystem];
        chip.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        [chip addTarget:self action:@selector(openTimingPicker:) forControlEvents:UIControlEventPrimaryActionTriggered];
        UILabel *unit = [UILabel new];
        unit.text = RTLCText(@"秒", @"s", @"秒", @"秒", @"초");
        unit.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        unit.adjustsFontForContentSizeCategory = YES;
        unit.textColor = UIColor.secondaryLabelColor;
        unit.isAccessibilityElement = NO;
        accessory = [[UIStackView alloc] initWithArrangedSubviews:@[chip, unit]];
        accessory.alignment = UIStackViewAlignmentCenter;
        accessory.spacing = 5;
        cell.accessoryView = accessory;
    }
    NSInteger value = [self valueForTimingKind:kind];
    UIFont *font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleBody]
                    scaledFontForFont:[UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightRegular]];
    UIButtonConfiguration *style = [UIButtonConfiguration tintedButtonConfiguration];
    style.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    style.baseForegroundColor = UIColor.labelColor;
    style.baseBackgroundColor = UIColor.tertiaryLabelColor;
    style.contentInsets = RTLCPillInsets();
    style.attributedTitle = [[NSAttributedString alloc] initWithString:RTLCTimingDigits(value)
                                                          attributes:@{NSFontAttributeName: font}];
    chip.configuration = style;
    chip.tag = kind;
    chip.accessibilityLabel = content.text;
    chip.accessibilityValue = RTLCTimingValue(value);
    CGSize intrinsic = [accessory systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    accessory.bounds = CGRectMake(0, 0, ceil(intrinsic.width), ceil(intrinsic.height));
    [self updateEditingStateForCell:cell section:kind == RTLCTimingIdle || kind == RTLCTimingDrag ? RTLCBehaviorSection : RTLCEntrySection];
    [cell setNeedsLayout];
}
- (void)refreshTimingRows {
    [self configureTimingCell:[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:RTLCBehaviorSection]] kind:RTLCTimingDrag];
    if (self.idleRetraction)
        [self configureTimingCell:[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:RTLCBehaviorSection]] kind:RTLCTimingIdle];
    NSIndexPath *path = [NSIndexPath indexPathForRow:1 inSection:RTLCEntrySection];
    [self configureTimingCell:[self.tableView cellForRowAtIndexPath:path] kind:self.doubleTapSettings ? RTLCTimingDouble : RTLCTimingHold];
}
- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)path {
    BOOL timing = (path.section == RTLCBehaviorSection && (path.row == 0 || path.row == 3)) || (path.section == RTLCEntrySection && path.row == 1);
    return timing && ![self locksSettingsInSection:path.section] ? path : nil;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:path];
    UIStackView *accessory = [cell.accessoryView isKindOfClass:UIStackView.class] ? (UIStackView *)cell.accessoryView : nil;
    [self openTimingPicker:(UIButton *)accessory.arrangedSubviews.firstObject];
}
- (void)openTimingPicker:(UIButton *)chip {
    if ([self showsGlobalNotice] || !chip.window || self.presentedViewController) return;
    RTLCTimingKind kind = (RTLCTimingKind)chip.tag;
    RTLCTimingPicker *chooser = [RTLCTimingPicker new];
    chooser.kind = kind;
    chooser.initialValue = [self valueForTimingKind:kind];
    __weak RTLCSettingsController *weakPanel = self;
    chooser.onValueChange = ^(NSInteger value) {
        RTLCSettingsController *panel = weakPanel;
        if (!panel || [panel showsGlobalNotice] || value == [panel valueForTimingKind:kind]) return;
        if (kind == RTLCTimingIdle) panel.idleDelay = value;
        else if (kind == RTLCTimingDrag) panel.dragHold = value;
        else if (kind == RTLCTimingHold) panel.settingsHold = value;
        else panel.settingsDouble = value;
        if (panel.onTimingChange) panel.onTimingChange(kind, value);
        [panel refreshTimingRows];
    };
    UIFont *wheelFont = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleTitle2]
                         scaledFontForFont:[UIFont monospacedDigitSystemFontOfSize:22 weight:UIFontWeightRegular]
                         compatibleWithTraitCollection:self.traitCollection];
    NSDictionary *attributes = @{NSFontAttributeName: wheelFont};
    CGFloat width = 0;
    for (NSInteger value = RTLCTimingMin(kind); value <= RTLCTimingMax(kind); value += RTLCTimingStep(kind)) {
        NSString *digits = kind == RTLCTimingIdle ? RTLCTimingCompactDigits(value) : RTLCTimingDigits(value);
        width = MAX(width, [digits sizeWithAttributes:attributes].width);
    }
    chooser.preferredContentSize = CGSizeMake(MAX(88, ceil(width) + 60), 184);
    chooser.modalPresentationStyle = UIModalPresentationPopover;
    UIPopoverPresentationController *popover = chooser.popoverPresentationController;
    popover.delegate = chooser;
    popover.sourceView = chip;
    popover.sourceRect = chip.bounds;
    popover.permittedArrowDirections = (UIPopoverArrowDirection)0;
    [self presentViewController:chooser animated:YES completion:nil];
}
- (NSString *)titleForDepth:(NSInteger)depth {
    if (depth == 0) return RTLCText(@"浅",
            @"Shallow",
            @"淺",
            @"浅い",
            @"얕게");
    if (depth == 2) return RTLCText(@"深",
            @"Deep",
            @"深",
            @"深い",
            @"깊게");
    return RTLCText(@"标准",
            @"Standard",
            @"標準",
            @"標準",
            @"표준");
}
- (void)updateDepthButton:(UIButton *)button {
    if (!button) return;
    NSMutableArray *actions = [NSMutableArray arrayWithCapacity:3];
    __weak RTLCSettingsController *weakSelf = self;
    __weak UIButton *weakButton = button;
    for (NSInteger depth = 0; depth < 3; ++depth) {
        UIAction *item = [UIAction actionWithTitle:[self titleForDepth:depth] image:nil identifier:nil
            handler:^(__kindof UIAction *action) {
                RTLCSettingsController *panel = weakSelf;
                if (!panel || [panel showsGlobalNotice] || panel.idleDepth == depth) return;
                panel.idleDepth = depth;
                if (panel.onDepthChange) panel.onDepthChange(depth);
                [panel updateDepthButton:weakButton];
            }];
        item.state = self.idleDepth == depth ? UIMenuElementStateOn : UIMenuElementStateOff;
        [actions addObject:item];
    }
    button.menu = [UIMenu menuWithTitle:@"" children:actions];
    UIButtonConfiguration *style = button.configuration;
    style.title = [self titleForDepth:self.idleDepth];
    style.titleLineBreakMode = NSLineBreakByTruncatingTail;
    button.configuration = style;
    button.accessibilityValue = style.title;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == RTLCAppearanceSection) return [self appearanceCell:path.row];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    if (path.section == RTLCNoticeSection) {
        content.text = RTLCText(@"当前使用全局设置，改动的项目会更新到当前 App 的独立设置并同步到全局。",
            @"Global settings are active. Only the items you change will update this app's per-app settings and sync globally.",
            @"目前使用全域設定，變動的項目會更新至目前 App 的獨立設定並同步至全域。",
            @"グローバル設定が有効です。変更した項目のみこの App の個別設定に反映され、グローバルにも同期されます。",
            @"전역 설정을 사용 중입니다. 변경한 항목만 이 앱의 개별 설정에 반영되고 전역 설정에도 동기화됩니다.");
        content.textProperties.color = UIColor.secondaryLabelColor;
        content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        content.textProperties.numberOfLines = 0;
        cell.contentConfiguration = content;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        RTLCCompactNoticeButton *button = [[RTLCCompactNoticeButton alloc] initWithFrame:CGRectZero];
        UIButtonConfiguration *style = [UIButtonConfiguration tintedButtonConfiguration];
        style.baseForegroundColor = UIColor.systemBlueColor;
        style.title = RTLCText(@"编辑",
            @"Edit",
            @"編輯",
            @"編集",
            @"편집");
        style.buttonSize = UIButtonConfigurationSizeSmall;
        style.contentInsets = RTLCPillInsets();
        style.titleLineBreakMode = NSLineBreakByTruncatingTail;
        button.configuration = style;
        button.accessibilityLabel = style.title;
        [button addTarget:self action:@selector(acknowledgeGlobalEdit) forControlEvents:UIControlEventPrimaryActionTriggered];
        UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        CGFloat desiredWidth = MAX(ceil(button.intrinsicContentSize.width), ceil([style.title sizeWithAttributes:@{NSFontAttributeName:font}].width) + 24);
        CGFloat available = CGRectGetWidth(tableView.bounds) - tableView.safeAreaInsets.left - tableView.safeAreaInsets.right;
        CGFloat width = MIN(desiredWidth, MAX(86, floor(available * 0.48)));
        CGFloat visualHeight = MAX(32, ceil(font.lineHeight) + 12);
        CGFloat touchHeight = MAX(44, visualHeight);
        UIView *accessory = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, touchHeight)];
        button.frame = CGRectMake(0, (touchHeight - visualHeight) / 2, width, visualHeight);
        [accessory addSubview:button];
        cell.accessoryView = accessory;
        return cell;
    }
    if ((path.section == RTLCBehaviorSection && (path.row == 0 || path.row == 3)) || (path.section == RTLCEntrySection && path.row == 1)) {
        RTLCTimingKind kind = path.section == RTLCBehaviorSection ? (path.row == 0 ? RTLCTimingDrag : RTLCTimingIdle) : (self.doubleTapSettings ? RTLCTimingDouble : RTLCTimingHold);
        [self configureTimingCell:cell kind:kind];
        return cell;
    }
    BOOL depthRow = path.section == RTLCBehaviorSection && path.row == 4;
    if (depthRow || (path.section == RTLCEntrySection && path.row == 0)) {
        content.text = depthRow
            ? RTLCText(@"收起深度",
            @"Retraction Depth",
            @"收起深度",
            @"収納の深さ",
            @"접기 깊이")
            : RTLCText(@"进入方式",
            @"Trigger",
            @"進入方式",
            @"開き方",
            @"열기 방식");
        content.textProperties.numberOfLines = 0;
        cell.contentConfiguration = content;

        UIButton *mode = [UIButton buttonWithType:UIButtonTypeSystem];
        UIButtonConfiguration *style = [UIButtonConfiguration plainButtonConfiguration];
        style.baseForegroundColor = UIColor.secondaryLabelColor;
        style.contentInsets = NSDirectionalEdgeInsetsMake(0, 8, 0, 0);
        mode.configuration = style;
        mode.tintColor = UIColor.secondaryLabelColor;
        mode.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        mode.titleLabel.adjustsFontForContentSizeCategory = YES;
        mode.showsMenuAsPrimaryAction = YES;
        mode.changesSelectionAsPrimaryAction = YES;
        mode.contentHorizontalAlignment = UIControlContentHorizontalAlignmentTrailing;
        mode.accessibilityLabel = content.text;
        if (depthRow) [self updateDepthButton:mode];
        else [self updateSettingsGestureButton:mode];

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
        // Menus, time-value stacks and switches share UIKit's accessory alignment.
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
        reset.translatesAutoresizingMaskIntoConstraints = NO;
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
        [NSLayoutConstraint activateConstraints:@[
            [reset.leadingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.leadingAnchor],
            [reset.trailingAnchor constraintEqualToAnchor:cell.contentView.layoutMarginsGuide.trailingAnchor],
            [reset.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor],
            [reset.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor]
        ]];
        return cell;
    } else {
        UISwitch *toggle = [UISwitch new];
        toggle.tag = path.section == RTLCGlobalSection ? 3 + path.row : path.section == RTLCCaptureSection ? 2 : (path.row == 2 ? 0 : 1);
        if (toggle.tag == 3) {
            content.text = RTLCText(@"统一所有 App 的设置与位置",
            @"Sync Settings & Position Across All Apps",
            @"統一所有 App 的設定與位置",
            @"すべての App で設定と位置を統一",
            @"모든 앱에서 설정 및 위치 통합");
            toggle.on = self.sharingEnabled;
            toggle.enabled = self.sharingAvailable;
        } else if (toggle.tag == 4) {
            content.text = RTLCText(@"排除此 App",
            @"Exclude This App",
            @"排除此 App",
            @"この App を除外",
            @"이 앱 제외");
            toggle.on = self.sharingExcluded;
        } else if (toggle.tag == 0) {
            content.text = RTLCText(@"闲置收起",
            @"Idle Retraction",
            @"閒置收起",
            @"待機時の収納",
            @"대기 시 접기");
            toggle.on = self.idleRetraction;
        } else if (toggle.tag == 1) {
            content.text = RTLCText(@"横屏避让灵动岛",
            @"Avoid Dynamic Island in Landscape",
            @"橫向避讓動態島",
            @"横画面で Dynamic Island を回避",
            @"가로 화면에서 Dynamic Island 회피");
            toggle.on = self.islandAvoidance;
        } else {
            content.text = RTLCText(@"截屏和录屏隐藏侧键",
            @"Hide in Screenshots & Recordings",
            @"截圖和螢幕錄影隱藏側鍵",
            @"スクリーンショットと画面収録で非表示",
            @"스크린샷 및 화면 기록에서 숨기기");
            toggle.on = self.captureRequested;
        }
        toggle.accessibilityLabel = content.text;
        [toggle addTarget:self action:@selector(changeSwitch:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    cell.contentConfiguration = content;
    return cell;
}
- (void)changeSwitch:(UISwitch *)sender {
    if (sender.tag >= 3) {
        if (!self.onSharingChange || !self.onSharingChange(sender.tag == 3, sender.isOn)) {
            [sender setOn:!sender.isOn animated:YES];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:RTLCText(@"未能保存",
            @"Couldn't Save",
            @"無法儲存",
            @"保存できませんでした",
            @"저장할 수 없음")
                message:RTLCText(@"暂时无法保存全局设置，请重试。",
            @"Unable to save global settings right now. Please try again.",
            @"暫時無法儲存全域設定，請重試。",
            @"現在グローバル設定を保存できません。もう一度お試しください。",
            @"지금은 전역 설정을 저장할 수 없습니다. 다시 시도해 주세요.")
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:RTLCText(@"好", @"OK", @"好", @"OK", @"확인") style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        }
        return;
    }
    if ([self showsGlobalNotice]) {
        [sender setOn:!sender.isOn animated:NO];
        return;
    }
    if (sender.tag == 0) {
        BOOL previous = self.idleRetraction;
        self.idleRetraction = sender.isOn;
        if (previous != self.idleRetraction) {
            NSArray *paths = @[[NSIndexPath indexPathForRow:3 inSection:RTLCBehaviorSection], [NSIndexPath indexPathForRow:4 inSection:RTLCBehaviorSection]];
            [UIView performWithoutAnimation:^{
                if (self.idleRetraction) [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                else [self.tableView deleteRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
            }];
        }
    }
    else if (sender.tag == 1) self.islandAvoidance = sender.isOn;
    else self.captureRequested = sender.isOn;
    [self refreshBehaviorFooter];
    [self commitSettings];
}
- (void)syncVisibleSettingSwitch:(BOOL)value section:(NSInteger)section row:(NSInteger)row {
    UISwitch *toggle = (UISwitch *)[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]].accessoryView;
    // Don't restart the animation on the switch the user just moved.
    if (toggle && toggle.isOn != value) [toggle setOn:value animated:NO];
}
- (void)refreshVisibleProfileAfterSharing:(BOOL)wasSharing idleWasOn:(BOOL)idleWasOn resetting:(BOOL)resetting {
    [UIView performWithoutAnimation:^{
        if (self.sharingEnabled != wasSharing || self.idleRetraction != idleWasOn) {
            [self.tableView beginUpdates];
            if (self.sharingEnabled != wasSharing) {
                self.globalFooterLabel.text = [self footerTextForSection:RTLCGlobalSection];
                NSIndexPath *exclusion = [NSIndexPath indexPathForRow:1 inSection:RTLCGlobalSection];
                if (self.sharingEnabled) [self.tableView insertRowsAtIndexPaths:@[exclusion] withRowAnimation:UITableViewRowAnimationNone];
                else [self.tableView deleteRowsAtIndexPaths:@[exclusion] withRowAnimation:UITableViewRowAnimationNone];
            }
            if (self.idleRetraction != idleWasOn) {
                NSArray *paths = @[[NSIndexPath indexPathForRow:3 inSection:RTLCBehaviorSection], [NSIndexPath indexPathForRow:4 inSection:RTLCBehaviorSection]];
                if (self.idleRetraction) [self.tableView insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
                else [self.tableView deleteRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
            }
            [self.tableView endUpdates];
        }
        for (NSInteger row = 0; row < 3; ++row) {
            UISlider *slider = (UISlider *)[self.tableView viewWithTag:100 + row];
            if (resetting || slider.isTracking) [self resetVisibleAppearanceSlider:row];
            [self updateAppearanceControls:row synchronizeSlider:YES];
        }
        [self syncVisibleSettingSwitch:self.idleRetraction section:RTLCBehaviorSection row:2];
        [self syncVisibleSettingSwitch:self.islandAvoidance section:RTLCBehaviorSection row:1];
        NSIndexPath *modePath = [NSIndexPath indexPathForRow:0 inSection:RTLCEntrySection];
        UITableViewCell *modeCell = [self.tableView cellForRowAtIndexPath:modePath];
        [self updateSettingsGestureButton:(UIButton *)modeCell.accessoryView];
        [self refreshTimingRows];
        if (self.idleRetraction) {
            UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:4 inSection:RTLCBehaviorSection]];
            [self updateDepthButton:(UIButton *)cell.accessoryView];
        }
        [self refreshBehaviorFooter];
        [self syncVisibleSettingSwitch:self.captureRequested section:RTLCCaptureSection row:0];
        [self syncVisibleSettingSwitch:self.sharingEnabled section:RTLCGlobalSection row:0];
        if (self.sharingEnabled) [self syncVisibleSettingSwitch:self.sharingExcluded section:RTLCGlobalSection row:1];
        [self.tableView layoutIfNeeded];
    }];
    if (!self.sharingEnabled || self.sharingExcluded) self.globalEditAcknowledged = NO;
    [self refreshGlobalNotice];
}
- (void)performRestoreDefaults:(RTLCResetScope)scope {
    if (self.onReset && self.onReset(scope)) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:RTLCText(@"未能恢复默认",
            @"Couldn't Reset",
            @"無法恢復預設",
            @"リセットできませんでした",
            @"초기화할 수 없음")
        message:RTLCText(@"暂时无法保存全局设置，原有设置未改动。",
            @"Unable to save global settings right now. Existing settings were not changed.",
            @"暫時無法儲存全域設定，原有設定未變動。",
            @"現在グローバル設定を保存できません。元の設定は変更されていません。",
            @"지금은 전역 설정을 저장할 수 없습니다. 기존 설정은 변경되지 않았습니다.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(@"好", @"OK", @"好", @"OK", @"확인") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)restoreDefaults:(UIButton *)sender {
    RTLCResetScope scope = (RTLCResetScope)(sender.tag - RTLCResetButtonTagBase);
    if (![self showsGlobalNotice]) {
        [self performRestoreDefaults:scope];
        return;
    }
    if (scope != RTLCResetAll || self.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:RTLCResetTitle(RTLCResetAll)
        message:RTLCText(@"这会将当前 App 的全部侧键设置和位置恢复默认，关闭全局设置并清空排除名单，不影响其他 App 的独立设置。",
            @"This will reset all edge button settings and position for this app to defaults, disable global settings, and clear the exclusion list without affecting other apps' per-app settings.",
            @"這會將目前 App 的全部側鍵設定與位置恢復預設，關閉全域設定並清空排除名單，不影響其他 App 的獨立設定。",
            @"この App のエッジボタン設定と位置をすべて初期値に戻し、グローバル設定をオフにして除外リストを消去します。他の App の個別設定には影響しません。",
            @"이 앱의 모든 엣지 버튼 설정과 위치를 기본값으로 되돌리고, 전역 설정을 끄며 제외 목록을 비웁니다. 다른 앱의 개별 설정에는 영향을 주지 않습니다.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(@"取消", @"Cancel", @"取消", @"キャンセル", @"취소") style:UIAlertActionStyleCancel handler:nil]];
    __weak RTLCSettingsController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:RTLCText(@"恢复全部",
            @"Reset All",
            @"恢復全部",
            @"すべて戻す",
            @"모두 초기화")
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [weakSelf performRestoreDefaults:RTLCResetAll];
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

static char RTLCGeometryContext;
@interface RTLCEdgeOverlay : UIView <UIGestureRecognizerDelegate>
@property(nonatomic, strong) NSURL *sharedProfileURL;
@property(nonatomic, copy) NSString *sharedAppID;
@property(nonatomic) BOOL usingSharedProfile, usesDefaultDockHeight;
- (NSDictionary *)readEffectiveProfile;
- (NSDictionary *)refreshEffectiveProfile;
- (void)applyProfileToPanel:(RTLCSettingsController *)panel state:(NSDictionary *)state;
- (void)persistProfilePatch:(NSDictionary *)patch local:(BOOL)local;
@property(nonatomic, weak) UIWindowScene *observedScene;
@property(nonatomic) BOOL observingDevice;
@property(nonatomic) NSUInteger geometryGeneration;
@property(nonatomic, strong) UIView *carrier;
@property(nonatomic, strong) UIVisualEffectView *glass;
@property(nonatomic, strong) UIView *edgeHighlight;
@property(nonatomic) BOOL leading;
@property(nonatomic) CGFloat fraction;
@property(nonatomic) int blockedDockSide;
@property(nonatomic) CGFloat landscapeFraction;
@property(nonatomic) BOOL idleRetraction;
@property(nonatomic) NSInteger idleDelay, settingsHold, settingsDouble, dragHold, idleDepth;
@property(nonatomic) BOOL islandAvoidance;
@property(nonatomic, weak) UINavigationController *settingsPanel;
@property(nonatomic) BOOL settingsClosing, closingTapTracking, returnAfterSettings;
@property(nonatomic) NSUInteger settingsGeneration;
@property(nonatomic) BOOL captureRequested;
@property(nonatomic) BOOL captureAttempted;
@property(nonatomic) NSInteger sizePercent, activePercent, idlePercent;
@property(nonatomic) BOOL previewIdle;
@property(nonatomic) RTLCCaptureStatus captureStatus;
@property(nonatomic) CGFloat originalShadowOpacity;
@property(nonatomic, strong) RTLCCaptureField *captureField;
@property(nonatomic, weak) UIView *captureCanvas;
@property(nonatomic) BOOL legacyHeight;
@property(nonatomic) BOOL tracking;
@property(nonatomic) BOOL holdFired;
@property(nonatomic) BOOL doubleTapSettings, completingSettingsDoubleTap;
@property(nonatomic) NSTimeInterval waitingTapDeadline;
- (void)clearPendingTap;
- (void)updateSettingsAccessibilityHint;
@property(nonatomic, strong) UIImpactFeedbackGenerator *holdFeedback;
@property(nonatomic, strong) UIImpactFeedbackGenerator *tapFeedback;
@property(nonatomic, strong) UISelectionFeedbackGenerator *settingsFeedback;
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
- (void)returnToLCWithFeedback:(BOOL)feedback;
- (void)wake;
- (int)currentBlockedDockSide;
- (BOOL)openSettings;
- (BOOL)openSettingsWithFeedback:(BOOL)feedback;
- (void)refreshCaptureLayer;
- (void)restorePlainAppearance;
@end

@implementation RTLCEdgeOverlay
- (NSDictionary *)readEffectiveProfile {
    NSDictionary *state = RTLCSharedRead(self.sharedProfileURL);
    self.usingSharedProfile = RTLCSharedApplies(state, self.sharedAppID);
    NSDictionary *profile = self.usingSharedProfile ? RTLCSharedDictionary(state[RTLCSharedProfileKey]) : RTLCLocalProfile();
    _leading = [RTLCProfileNumber(profile, RTLCSideKey) boolValue];
    NSNumber *height = RTLCProfileNumber(profile, RTLCHeightKey);
    NSNumber *legacy = RTLCProfileNumber(profile, RTLCLegacyHeightKey);
    _legacyHeight = !height && legacy != nil;
    _usesDefaultDockHeight = !height && !legacy;
    double saved = (height ?: legacy ?: @0.6).doubleValue;
    _fraction = isfinite(saved) ? bounded(saved, 0, 1) : 0.6;
    _idleRetraction = (RTLCProfileNumber(profile, RTLCIdleKey) ?: @YES).boolValue;
    _idleDelay = RTLCTimingClamp(RTLCTimingIdle, (RTLCProfileNumber(profile, RTLCIdleDelayKey) ?: @(RTLCTimingDefault(RTLCTimingIdle))).integerValue);
    _dragHold = RTLCTimingClamp(RTLCTimingDrag, (RTLCProfileNumber(profile, RTLCDragHoldKey) ?: @(RTLCTimingDefault(RTLCTimingDrag))).integerValue);
    _idleDepth = MAX(0, MIN(2, (RTLCProfileNumber(profile, RTLCIdleDepthKey) ?: @1).integerValue));
    _settingsHold = RTLCTimingClamp(RTLCTimingHold, (RTLCProfileNumber(profile, RTLCSettingsHoldKey) ?: @(RTLCTimingDefault(RTLCTimingHold))).integerValue);
    _settingsDouble = RTLCTimingClamp(RTLCTimingDouble, (RTLCProfileNumber(profile, RTLCSettingsDoubleKey) ?: @(RTLCTimingDefault(RTLCTimingDouble))).integerValue);
    _islandAvoidance = (RTLCProfileNumber(profile, RTLCIslandKey) ?: @YES).boolValue;
    _captureRequested = [RTLCProfileNumber(profile, RTLCCaptureKey) boolValue];
    _doubleTapSettings = (RTLCProfileNumber(profile, RTLCSettingsGestureKey) ?: @YES).boolValue;
    [self updateSettingsAccessibilityHint];
    NSNumber *size = RTLCProfileNumber(profile, RTLCSizeKey), *opacity = RTLCProfileNumber(profile, RTLCOpacityKey);
    NSInteger previousSize = size ? RTLCSizePercent(size.doubleValue) : 100;
    NSInteger previousOpacity = opacity ? RTLCOpacityPercent(opacity.doubleValue) : 100;
    _sizePercent = RTLCFinePercent((RTLCProfileNumber(profile, RTLCSizePercentKey) ?: @(previousSize)).doubleValue, RTLCFineSizeMin, RTLCFineSizeMax);
    _activePercent = RTLCFinePercent((RTLCProfileNumber(profile, RTLCActivePercentKey) ?: @(previousOpacity)).doubleValue, RTLCFineOpacityMin, RTLCFineOpacityMax);
    _idlePercent = RTLCFinePercent((RTLCProfileNumber(profile, RTLCIdlePercentKey) ?: @(_activePercent)).doubleValue, RTLCFineOpacityMin, RTLCFineOpacityMax);
    return state;
}
- (NSDictionary *)refreshEffectiveProfile {
    BOOL leading = self.leading, capture = self.captureRequested, island = self.islandAvoidance;
    BOOL defaultHeight = self.usesDefaultDockHeight;
    NSInteger size = self.sizePercent;
    CGFloat fraction = self.fraction;
    NSDictionary *state = [self readEffectiveProfile];
    if (size != self.sizePercent) [self resizeButton];
    if (capture != self.captureRequested) {
        self.captureAttempted = NO;
        [self refreshCaptureLayer];
    }
    if (leading != self.leading || fraction != self.fraction || island != self.islandAvoidance ||
        defaultHeight != self.usesDefaultDockHeight) self.landscapeFraction = NAN;
    [self setNeedsLayout];
    [self wake];
    return state;
}
- (NSDictionary *)currentProfileSnapshot {
    NSMutableDictionary *profile = [@{RTLCSideKey: @(self.leading),
        RTLCIdleKey: @(self.idleRetraction), RTLCIslandKey: @(self.islandAvoidance), RTLCCaptureKey: @(self.captureRequested),
        RTLCSettingsGestureKey: @(self.doubleTapSettings), RTLCIdleDelayKey: @(self.idleDelay),
        RTLCSettingsHoldKey: @(self.settingsHold), RTLCSettingsDoubleKey: @(self.settingsDouble),
        RTLCDragHoldKey: @(self.dragHold), RTLCIdleDepthKey: @(self.idleDepth),
        RTLCSizePercentKey: @(self.sizePercent), RTLCActivePercentKey: @(self.activePercent), RTLCIdlePercentKey: @(self.idlePercent)} mutableCopy];
    if (!self.usesDefaultDockHeight) profile[self.legacyHeight ? RTLCLegacyHeightKey : RTLCHeightKey] = @(self.fraction);
    return profile;
}
- (void)persistProfilePatch:(NSDictionary *)patch local:(BOOL)local {
    if (!patch.count) return;
    if (local) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        for (NSString *key in patch) [defaults setObject:patch[key] forKey:key];
    }
    if (self.usingSharedProfile) {
        __block BOOL lastEditor = NO;
        BOOL saved = RTLCSharedWrite(self.sharedProfileURL, ^BOOL(NSMutableDictionary *state) {
            if (!RTLCSharedPatch(state, self.sharedAppID, patch, local)) return NO;
            lastEditor = RTLCSharedIsLastEditor(state, self.sharedAppID);
            return YES;
        });
        RTLCSettingsController *panel = (RTLCSettingsController *)self.settingsPanel.topViewController;
        if (saved && panel && panel.sharedLastEditor != lastEditor) {
            panel.sharedLastEditor = lastEditor;
            // Don't change cell layout inside a control action or during a slider drag.
            __weak RTLCSettingsController *weakPanel = panel;
            dispatch_async(dispatch_get_main_queue(), ^{ [weakPanel refreshGlobalNotice]; });
        }
    }
}
- (void)applyProfileToPanel:(RTLCSettingsController *)panel state:(NSDictionary *)state {
    panel.sharingAvailable = self.sharedProfileURL != nil && self.sharedAppID.length > 0;
    panel.sharingEnabled = RTLCSharedEnabled(state);
    panel.sharingExcluded = RTLCSharedExcluded(state, self.sharedAppID);
    panel.sharedLastEditor = RTLCSharedIsLastEditor(state, self.sharedAppID);
    panel.idleRetraction = self.idleRetraction;
    panel.idleDelay = self.idleDelay;
    panel.dragHold = self.dragHold;
    panel.idleDepth = self.idleDepth;
    panel.settingsHold = self.settingsHold;
    panel.settingsDouble = self.settingsDouble;
    panel.islandAvoidance = self.islandAvoidance;
    panel.captureRequested = self.captureRequested;
    panel.doubleTapSettings = self.doubleTapSettings;
    panel.sizePercent = self.sizePercent;
    panel.activePercent = self.activePercent;
    panel.idlePercent = self.idlePercent;
    [panel updateCaptureStatus:self.captureStatus];
    panel.previewIdle = NO;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel = RTLCText(@"返回 LiveContainer", @"Return to LiveContainer", @"返回 LiveContainer", @"LiveContainer に戻る", @"LiveContainer로 돌아가기");
    self.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc]
        initWithName:RTLCText(@"侧键设置",
            @"Edge Button Settings",
            @"側鍵設定",
            @"エッジボタン設定",
            @"엣지 버튼 설정") target:self selector:@selector(accessSettings:)]];

    _sharedProfileURL = RTLCSharedProfileURL();
    _sharedAppID = [RTLCSharedAppIdentifier() copy];
    _landscapeFraction = NAN;
    [self readEffectiveProfile];

    _carrier = [[UIView alloc] initWithFrame:CGRectMake(0, 0, RTLCFineSizeWidth(_sizePercent), RTLCFineSizeHeight(_sizePercent))];
    _carrier.alpha = _activePercent / 100.0;
    if (!RTLCUsesGlassShadowStyling()) {
        _carrier.layer.shadowColor = UIColor.blackColor.CGColor;
        _carrier.layer.shadowRadius = 2.5;
        _carrier.layer.shadowOpacity = 0.22;
        _carrier.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_carrier.bounds
                                                                cornerRadius:RTLCFineSizeWidth(self.sizePercent) / 2].CGPath;
    }
    _originalShadowOpacity = _carrier.layer.shadowOpacity;
    [self addSubview:_carrier];

    if (@available(iOS 26.0, *)) {
        UIGlassEffect *material = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
        material.interactive = YES;
        _glass = [[UIVisualEffectView alloc] initWithEffect:material];
        _glass.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
    } else {
        _glass = [[UIVisualEffectView alloc] initWithEffect:
                  [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
        _glass.layer.cornerRadius = RTLCFineSizeWidth(self.sizePercent) / 2;
        _glass.clipsToBounds = YES;
    }
    _glass.frame = _carrier.bounds;
    if (@available(iOS 17.5, *)) {
        _holdFeedback = [UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleRigid
                                                                      forView:_glass];
    } else {
        _holdFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid];
    }
    _tapFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    _settingsFeedback = [UISelectionFeedbackGenerator new];
    [_carrier addSubview:_glass];
    // Fade only the contour. Preserve the glass backdrop during idle retraction.
    _edgeHighlight = [[UIView alloc] initWithFrame:_glass.bounds];
    _edgeHighlight.userInteractionEnabled = NO;
    _edgeHighlight.layer.cornerRadius = RTLCFineSizeWidth(self.sizePercent) / 2;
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
    [_glass addGestureRecognizer:touch];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    // Transient interruptions (Control Center, banners, system alerts) only cancel
    // the current interaction; leaving the foreground suspends the control.
    for (NSNotificationName name in @[UIApplicationWillResignActiveNotification,
           UISceneWillDeactivateNotification]) {
        [nc addObserver:self selector:@selector(interrupt:) name:name object:nil];
    }
    for (NSNotificationName name in @[UIApplicationDidEnterBackgroundNotification,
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

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
        shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return other.view == self.glass || [other.view isDescendantOfView:self.glass];
}

- (BOOL)concernsMe:(NSNotification *)note {
    return ![note.object isKindOfClass:UIScene.class] || note.object == self.window.windowScene;
}
- (void)interrupt:(NSNotification *)note {
    if ([self concernsMe:note] && !self.suspended) [self cancelInteraction];
}
- (void)deactivate:(NSNotification *)note {
    if ([self concernsMe:note]) [self suspend];
}
- (void)accessibilityChanged:(NSNotification *)note {
    if (!self.suspended) { [self cancelInteraction]; [self wake]; }
}
- (void)cancelInteraction {
    [self clearPendingTap];
    self.returnAfterSettings = NO;
    self.closingTapTracking = NO;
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
    self.opening = NO;
    self.requestID++;
    [self cancelInteraction];
}
- (void)resume {
    if (!self.window || !self.suspended) return;
    self.suspended = NO;
    self.touch.enabled = YES;
    if (!self.settingsPanel) [self refreshEffectiveProfile];
    else [self wake];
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
        if (overlay.blockedDockSide != [overlay currentBlockedDockSide] ||
            !CGRectEqualToRect(overlay.previousArea, [overlay safeMovementArea])) {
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
    self.captureAttempted = NO;
    if (!self.window) {
        [self suspend];
        [self restorePlainAppearance];
        return;
    }
    // effectiveGeometry is KVO-observable since iOS 16; device notifications
    // and the delayed re-check in checkRotation remain as a fallback.
    if (@available(iOS 16.0, *)) {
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
- (int)currentBlockedDockSide {
    if (!self.islandAvoidance) return 0;
    UIEdgeInsets insets = self.safeAreaInsets;
    return RTLCBlockedDockSide([self landscapeCameraSide], insets.left, insets.right);
}
- (BOOL)visibleDockLeading {
    return RTLCVisibleDockLeading(self.leading, self.blockedDockSide);
}
- (void)resizeButton {
    CGFloat width = RTLCFineSizeWidth(self.sizePercent), height = RTLCFineSizeHeight(self.sizePercent);
    CGRect bounds = CGRectMake(0, 0, width, height);
    [UIView performWithoutAnimation:^{
        self.carrier.bounds = bounds;
        self.carrier.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:width / 2].CGPath;
        if (self.captureField) {
            self.captureField.frame = bounds;
            [self.captureField setNeedsLayout];
            [self.captureField layoutIfNeeded];
        } else {
            self.glass.frame = bounds;
        }
        self.edgeHighlight.frame = bounds;
        self.edgeHighlight.layer.cornerRadius = width / 2;
        if (@available(iOS 26.0, *)) {} else self.glass.layer.cornerRadius = width / 2;
    }];
    if (self.captureCanvas) self.captureAttempted = NO;
    [self setNeedsLayout];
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
        margins = RTLCLandscapeInsets(margins, CGRectGetHeight(bounds), RTLCFineHitHeight(self.sizePercent), camera);
        margins.left -= RTLCIslandShift(insets.left, camera, true);
        margins.right -= RTLCIslandShift(insets.right, camera, false);
        insets = UIEdgeInsetsMake(margins.top, margins.left, margins.bottom, margins.right);
    }
    CGRect area = UIEdgeInsetsInsetRect(bounds, insets);
    CGFloat insetX = MIN(edgeGap + RTLCFineSizeWidth(self.sizePercent) / 2, MAX(0, area.size.width / 2));
    CGFloat insetY = MIN(RTLCFineHitHeight(self.sizePercent) / 2, MAX(0, area.size.height / 2));
    return CGRectInset(area, insetX, insetY);
}
- (CGRect)movementAreaForSafeArea:(CGRect)safe {
    CGRect bounds = self.bounds;
    CGFloat height = CGRectGetHeight(bounds);
    if (height <= CGRectGetWidth(bounds) || CGRectIsEmpty(safe)) return safe;

    // Landscape already accounts for the same band in RTLCLandscapeInsets.
    CGFloat halfHit = RTLCFineHitHeight(self.sizePercent) / 2;
    CGFloat lo = MAX(CGRectGetMinY(safe), CGRectGetMinY(bounds) + 0.08 * height + halfHit);
    CGFloat hi = MIN(CGRectGetMaxY(safe), CGRectGetMinY(bounds) + 0.89 * height - halfHit);
    if (lo > hi) return safe;
    return CGRectMake(CGRectGetMinX(safe), lo, CGRectGetWidth(safe), hi - lo);
}
- (CGPoint)parkedCenter {
    CGRect safe = [self safeMovementArea], area = [self movementAreaForSafeArea:safe];
    CGFloat fraction = self.blockedDockSide && isfinite(self.landscapeFraction)
        ? self.landscapeFraction : self.fraction;
    CGFloat y = RTLCDockY(fraction, CGRectGetMinY(area), CGRectGetMaxY(area));
    if (self.usesDefaultDockHeight && CGRectGetHeight(self.bounds) > CGRectGetWidth(self.bounds)) {
        // Default follows the portrait reference, without changing the custom drag limits.
        CGFloat reference = CGRectGetMinY(self.bounds) + 0.365 * CGRectGetHeight(self.bounds);
        y = bounded(reference, CGRectGetMinY(safe), CGRectGetMaxY(safe));
    }
    return CGPointMake([self visibleDockLeading] ? CGRectGetMinX(area) : CGRectGetMaxX(area), y);
}
// Local rendering idea suggested by Decmoe47 (PR #3), referencing
// yoxisem544/ScreenshotPreventing-iOS. No package or capture interception.
- (void)reportCaptureStatus:(RTLCCaptureStatus)status {
    if (self.captureStatus == status) return;
    self.captureStatus = status;
    RTLCSettingsController *panel = (RTLCSettingsController *)self.settingsPanel.topViewController;
    if (panel) [panel updateCaptureStatus:status];
}

- (void)restorePlainAppearance {
    if (!self.captureField && self.glass.superview == self.carrier) return;
    [UIView performWithoutAnimation:^{
        if (self.glass.superview != self.carrier) [self.carrier addSubview:self.glass];
        self.glass.frame = self.carrier.bounds;
        [self.captureField removeFromSuperview];
        self.captureCanvas = nil;
        self.captureField = nil;
        self.carrier.layer.shadowOpacity = self.originalShadowOpacity;
    }];
}

- (BOOL)captureCanvas:(UIView *)canvas fitsRect:(CGRect *)placement {
    if (!canvas || canvas.superview != self.captureField || canvas.window != self.window ||
        canvas.hidden || canvas.alpha < 0.99 || !self.captureField.isSecureTextEntry) return NO;
    CGRect box = [canvas convertRect:self.carrier.bounds fromView:self.carrier];
    CGRect rect = canvas.bounds;
    if (!RTLCCaptureFits(CGRectGetMinX(rect), CGRectGetMinY(rect), CGRectGetWidth(rect),
                         CGRectGetHeight(rect), CGRectGetMinX(box), CGRectGetMinY(box),
                         CGRectGetWidth(box), CGRectGetHeight(box))) return NO;
    if (placement) *placement = box;
    return YES;
}

- (void)refreshCaptureLayer {
    if (!self.captureRequested || !self.window) {
        [self restorePlainAppearance];
        [self reportCaptureStatus:self.captureRequested ? RTLCCaptureUnavailable : RTLCCaptureOff];
        return;
    }
    if (self.tracking || self.suspended) return;

    CGRect placement;
    UIView *canvas = self.captureCanvas;
    if (canvas && self.glass.superview == canvas && [self captureCanvas:canvas fitsRect:&placement]) {
        if (!CGRectEqualToRect(self.glass.frame, placement)) self.glass.frame = placement;
        return;
    }
    [self restorePlainAppearance];
    if (self.captureAttempted) {
        [self reportCaptureStatus:RTLCCaptureUnavailable];
        return;
    }

    self.captureAttempted = YES;
    BOOL mounted = NO;
    @try {
        RTLCCaptureField *field = [[RTLCCaptureField alloc] initWithFrame:self.carrier.bounds];
        field.borderStyle = UITextBorderStyleNone;
        field.backgroundColor = UIColor.clearColor;
        field.opaque = NO;
        field.userInteractionEnabled = NO;
        field.accessibilityElementsHidden = YES;
        field.secureTextEntry = YES;
        self.captureField = field;
        [self.carrier insertSubview:field belowSubview:self.glass];
        [field setNeedsLayout];
        [field layoutIfNeeded];

        for (UIView *candidate in field.subviews) {
            if (![NSStringFromClass(candidate.class) isEqualToString:@"_UITextLayoutCanvasView"] ||
                ![self captureCanvas:candidate fitsRect:&placement]) continue;
            [UIView performWithoutAnimation:^{
                [candidate addSubview:self.glass];
                self.glass.frame = placement;
                // The carrier shadow sits outside the secure layer.
                self.carrier.layer.shadowOpacity = 0;
            }];
            self.captureCanvas = candidate;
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
    if (self.captureRequested) [self refreshCaptureLayer];
    CGRect area = [self safeMovementArea];
    // Old builds stored a safe-area ratio. Recover previous portrait endpoints
    // on a matching layout, without reinterpreting arbitrary landscape values.
    if (self.legacyHeight && self.window && !self.tracking &&
        CGRectGetHeight(self.bounds) > CGRectGetWidth(self.bounds)) {
        CGRect band = [self movementAreaForSafeArea:area];
        CGFloat oldY = RTLCDockY(self.fraction, CGRectGetMinY(area), CGRectGetMaxY(area));
        if (CGRectGetHeight(band) > 0 &&
            (fabs(oldY - CGRectGetMinY(band)) < 0.5 || fabs(oldY - CGRectGetMaxY(band)) < 0.5)) {
            self.fraction = oldY < CGRectGetMidY(band) ? 0 : 1;
            self.legacyHeight = NO;
            [self persistProfilePatch:@{RTLCHeightKey: @(self.fraction)} local:!self.usingSharedProfile];
        }
    }
    int blocked = [self currentBlockedDockSide];
    if (!blocked) self.landscapeFraction = NAN;
    if (blocked != self.blockedDockSide || !CGRectEqualToRect(area, self.previousArea)) {
        self.blockedDockSide = blocked;
        self.previousArea = area;
        [self cancelInteraction];
        [self wake];
    }
    if (!self.tracking) self.carrier.center = [self parkedCenter];
    self.carrier.layer.shadowOffset = CGSizeMake([self visibleDockLeading] ? 1 : -1, 0);
}
- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}
- (CGRect)targetAround:(CGPoint)center {
    CGFloat offset = [self visibleDockLeading] ? edgeGap + RTLCFineSizeWidth(self.sizePercent) / 2 : hitWidth - edgeGap - RTLCFineSizeWidth(self.sizePercent) / 2;
    return CGRectMake(center.x - offset, center.y - RTLCFineHitHeight(self.sizePercent) / 2, hitWidth, RTLCFineHitHeight(self.sizePercent));
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.failureAlert || self.suspended || self.hidden || !self.userInteractionEnabled || self.alpha < 0.01) return nil;
    if (self.settingsPanel && (!self.settingsClosing || self.returnAfterSettings)) return nil;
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
- (void)updateSettingsAccessibilityHint {
    self.accessibilityHint = RTLCText(@"激活后返回；可通过辅助功能操作打开侧键设置。",
            @"Activate to return. Use the accessibility action to open edge button settings.",
            @"啟用即可返回。可透過輔助使用動作開啟側鍵設定。",
            @"実行すると戻ります。アクセシビリティアクションからサイドボタンの設定を開けます。",
            @"활성화하면 돌아갑니다. 손쉬운 사용 동작으로 사이드 버튼 설정을 열 수 있습니다.");
}
- (BOOL)accessibilityActivate {
    if (self.settingsPanel) return NO;
    [self returnToLC];
    return YES;
}
- (BOOL)accessSettings:(UIAccessibilityCustomAction *)action { return [self openSettings]; }

- (void)wake {
    if (self.suspended || !self.window) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(rest) object:nil];
    NSInteger idle = RTLCEffectiveIdle((int)self.activePercent, (int)self.idlePercent);
    CGFloat opacity = (self.settingsPanel && self.previewIdle ? idle : self.activePercent) / 100.0;
    void (^apply)(void) = ^{
        if (!self.tracking && !CGAffineTransformIsIdentity(self.carrier.transform))
            self.carrier.transform = CGAffineTransformIdentity;
        if (fabs(self.carrier.alpha - opacity) > 0.0001) self.carrier.alpha = opacity;
        if (self.edgeHighlight.alpha != 1) self.edgeHighlight.alpha = 1;
    };
    if (self.settingsPanel) {
        [UIView performWithoutAnimation:apply];
        return;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:apply];
    else [UIView animateWithDuration:0.15 delay:0 options:animationOptions animations:apply completion:nil];
    if (!self.tracking && (self.idleRetraction || idle < self.activePercent)) {
        NSTimeInterval delay = (self.idleRetraction ? self.idleDelay : RTLCTimingDefault(RTLCTimingIdle)) / 100.0;
        [self performSelector:@selector(rest) withObject:nil afterDelay:delay];
    }
}
- (void)rest {
    if (self.settingsPanel || self.tracking || self.suspended || !self.window || UIAccessibilityIsVoiceOverRunning() || UIAccessibilityIsSwitchControlRunning()
        || UIAccessibilityIsReduceTransparencyEnabled() || UIAccessibilityDarkerSystemColorsEnabled()) return;
    BOOL leading = [self visibleDockLeading];
    CGFloat inset = leading ? self.safeAreaInsets.left : self.safeAreaInsets.right;
    BOOL island = RTLCIslandShift(inset, [self landscapeCameraSide], leading) > 0;
    void (^apply)(void) = ^{
        self.carrier.alpha = RTLCEffectiveIdle((int)self.activePercent, (int)self.idlePercent) / 100.0;
        if (!self.idleRetraction) return;
        self.edgeHighlight.alpha = island ? 0.06 : 0.15;
        // Transform only the visual layer. The center and hit rectangle stay put.
        CGRect face = CGRectMake(self.carrier.center.x - CGRectGetWidth(self.carrier.bounds) / 2, 0,
                                 CGRectGetWidth(self.carrier.bounds), 0);
        CGFloat exposed = leading ? CGRectGetMaxX(face) - CGRectGetMinX(self.bounds)
                                  : CGRectGetMaxX(self.bounds) - CGRectGetMinX(face);
        CGFloat offset = MIN(3.0 * (self.idleDepth + 1), MAX(0, exposed - 3));
        self.carrier.transform = CGAffineTransformMakeTranslation(leading ? -offset : offset, 0);
    };
    if (UIAccessibilityIsReduceMotionEnabled()) [UIView performWithoutAnimation:apply];
    else [UIView animateWithDuration:0.6 delay:0 options:animationOptions animations:apply completion:nil];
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
- (void)settingsDeadline {
    if (self.doubleTapSettings || !self.tracking || self.suspended || !isActiveWindow(self.window) ||
        self.settingsPanel || self.opening || self.failureAlert) return;
    RTLCGesture g = self.touch.input;
    BOOL inside = CGRectContainsPoint([self targetAround:self.startCenter], CGPointMake(g.x, g.y));
    if ([self.touch armSettingsInside:inside]) [self.settingsFeedback selectionChanged];
}
- (void)fireHoldFeedback {
    if (!self.tracking || self.holdFired || !self.window) return;
    self.holdFired = YES;
    [self.holdFeedback impactOccurred];
    if (!self.doubleTapSettings && !self.touch.input.settingsMoved) [self.settingsFeedback prepare];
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
        self.carrier.layer.shadowOffset = CGSizeMake([self visibleDockLeading] ? 1 : -1, 0);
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
    RTLCStretch scale = RTLCDragStretch(g.vx, g.vy);
    // Follow the finger directly; per-move animations pile up on ProMotion displays.
    [UIView performWithoutAnimation:^{
        self.carrier.center = p;
        if (!reduce) self.carrier.transform = CGAffineTransformMakeScale(scale.x, scale.y);
    }];
    if (reduce) return;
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
    if (self.blockedDockSide) {
        // Drag freely, but park on the unobstructed edge. Keep portrait defaults intact.
        if (CGRectGetHeight(area) > 0) {
            double y = RTLCProjected(p.y, v.y, CGRectGetHeight(area), false);
            self.landscapeFraction = RTLCDockFraction(y, CGRectGetMinY(area), CGRectGetMaxY(area));
        }
        return;
    }
    double projectedX = RTLCProjected(p.x, v.x, CGRectGetWidth(safe), true);
    self.leading = projectedX < CGRectGetMidX(self.bounds);
    if (CGRectGetHeight(area) > 0) {
        double y = RTLCProjected(p.y, v.y, CGRectGetHeight(area), false);
        self.fraction = RTLCDockFraction(y, CGRectGetMinY(area), CGRectGetMaxY(area));
        self.legacyHeight = NO;
        self.usesDefaultDockHeight = NO;
    }
    NSMutableDictionary *position = [@{RTLCSideKey: @(self.leading)} mutableCopy];
    if (CGRectGetHeight(area) > 0) position[RTLCHeightKey] = @(self.fraction);
    [self persistProfilePatch:position local:YES];
}
- (void)clearPendingTap {
    self.waitingTapDeadline = 0;
    self.completingSettingsDoubleTap = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(finishSingleTap) object:nil];
}
- (void)finishSingleTap {
    if (!self.waitingTapDeadline) return;
    [self clearPendingTap];
    if (!self.tracking && isActiveWindow(self.window)) [self returnToLC];
}
- (void)onTouch:(RTLCEdgeTouch *)touch {
    if (self.suspended || !self.window) return;
    RTLCGesture g = touch.input;
    if (touch.state == UIGestureRecognizerStateBegan && self.settingsPanel) {
        if (!self.settingsClosing || self.returnAfterSettings) return;
        self.closingTapTracking = YES;
        CALayer *shown = self.carrier.layer.presentationLayer;
        self.startCenter = shown ? shown.position : self.carrier.center;
        [self.tapFeedback prepare];
        [self pressIn];
        return;
    }
    if (self.closingTapTracking) {
        if (touch.state == UIGestureRecognizerStateChanged) return;
        self.closingTapTracking = NO;
        BOOL ended = touch.state == UIGestureRecognizerStateEnded;
        BOOL inside = CGRectContainsPoint([self targetAround:self.startCenter], CGPointMake(g.x, g.y));
        [self settleWithVelocity:CGPointZero];
        if (RTLCRelease(&g, ended, inside) != RTLCReleaseActivate || g.settingsMoved) return;
        // During the committed dismissal this is a single queued return, not a
        // second settings gesture. Give feedback now and perform the action once.
        [self.tapFeedback impactOccurred];
        if (self.settingsPanel && self.settingsClosing) self.returnAfterSettings = YES;
        else if (!self.settingsPanel && isActiveWindow(self.window)) [self returnToLCWithFeedback:NO];
        return;
    }
    if (touch.state == UIGestureRecognizerStateBegan) {
        BOOL second = RTLCSecondTapBeginsWithInterval(self.waitingTapDeadline, g.start, self.settingsDouble / 100.0);
        g.settingsDuration = self.settingsHold / 100.0;
        g.holdDuration = self.dragHold / 100.0;
        touch.input = g;
        [self clearPendingTap];
        self.completingSettingsDoubleTap = self.doubleTapSettings && second;
        self.tracking = YES;
        self.holdFired = NO;
        [self.holdFeedback prepare];
        [self.tapFeedback prepare];
        [self performSelector:@selector(holdDeadline) withObject:nil afterDelay:g.holdDuration
                      inModes:@[NSRunLoopCommonModes]];
        if (!self.doubleTapSettings) [self performSelector:@selector(settingsDeadline) withObject:nil afterDelay:g.settingsDuration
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
    BOOL inside = CGRectContainsPoint([self targetAround:self.startCenter], CGPointMake(g.x, g.y));
    if (!inside) [touch disqualifySettings];
    if (g.cancelled || g.dragged || g.settingsMoved || !inside || !changed)
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settingsDeadline) object:nil];
    if (ended || changed) {
        if (g.unlocked && !self.holdFired) [self fireHoldFeedback];
        if (g.dragged) [self drag:g];
    }
    if (changed) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(relax) object:nil];
    RTLCReleaseAction action = RTLCRelease(&g, ended, inside);
    self.tracking = NO;
    CGPoint v = CGPointZero;
    if (action == RTLCReleaseDock) {
        if (!UIAccessibilityIsReduceMotionEnabled()) v = CGPointMake(g.vx, g.vy);
        [self dock:v];
    }
    [self settleWithVelocity:v];
    BOOL second = self.completingSettingsDoubleTap;
    self.completingSettingsDoubleTap = NO;
    if (action == RTLCReleaseActivate) {
        if (!self.doubleTapSettings) [self returnToLC];
        else if (second) [self openSettingsWithFeedback:YES];
        else {
            [self.settingsFeedback prepare];
            NSTimeInterval interval = self.settingsDouble / 100.0;
            self.waitingTapDeadline = g.time + interval;
            [self performSelector:@selector(finishSingleTap) withObject:nil afterDelay:interval
                          inModes:@[NSRunLoopCommonModes]];
        }
    } else if (action == RTLCReleaseSettings && !self.doubleTapSettings) {
        [self openSettings];
    }
}
- (BOOL)openSettings { return [self openSettingsWithFeedback:NO]; }
- (BOOL)openSettingsWithFeedback:(BOOL)feedback {
    [self clearPendingTap];
    UIWindow *window = self.window;
    if (self.settingsPanel || self.suspended || self.opening || self.failureAlert ||
        !isActiveWindow(window) || !RTLCIsGuestApp()) return NO;
    UIViewController *presenter = window.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    if (presenter.viewIfLoaded.window != window || presenter.isBeingDismissed ||
        presenter.isBeingPresented || presenter.transitionCoordinator ||
        [presenter isKindOfClass:UIAlertController.class]) return NO;
    NSDictionary *state = [self refreshEffectiveProfile];
    RTLCSettingsController *panel = [[RTLCSettingsController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [self applyProfileToPanel:panel state:state];
    __weak RTLCEdgeOverlay *weakOverlay = self;
    __weak RTLCSettingsController *weakPanel = panel;
    NSUInteger generation = ++self.settingsGeneration;
    self.settingsClosing = NO;
    self.closingTapTracking = NO;
    self.returnAfterSettings = NO;
    panel.onClosing = ^{
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (overlay.settingsGeneration == generation) overlay.settingsClosing = YES;
    };
    panel.onDismiss = ^{
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (!overlay || overlay.settingsGeneration != generation) return;
        overlay.settingsGeneration++;
        BOOL queuedReturn = overlay.returnAfterSettings;
        overlay.settingsPanel = nil;
        overlay.settingsClosing = NO;
        overlay.returnAfterSettings = NO;
        overlay.previewIdle = NO;
        [overlay refreshEffectiveProfile];
        if (queuedReturn && !overlay.suspended && isActiveWindow(overlay.window))
            [overlay returnToLCWithFeedback:NO];
    };
    panel.onSettingsGestureChange = ^(BOOL doubleTap) {
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (!overlay || overlay.doubleTapSettings == doubleTap) return;
        [overlay clearPendingTap];
        overlay.doubleTapSettings = doubleTap;
        [overlay persistProfilePatch:@{RTLCSettingsGestureKey: @(doubleTap)} local:YES];
    };
    panel.onDepthChange = ^(NSInteger depth) {
        RTLCEdgeOverlay *overlay = weakOverlay;
        [overlay persistProfilePatch:@{RTLCIdleDepthKey: @(depth)} local:YES];
        overlay.idleDepth = depth;
    };
    panel.onTimingChange = ^(RTLCTimingKind kind, NSInteger value) {
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (!overlay) return;
        NSString *key;
        if (kind == RTLCTimingIdle) {
            overlay.idleDelay = value;
            key = RTLCIdleDelayKey;
        } else if (kind == RTLCTimingDrag) {
            overlay.dragHold = value;
            key = RTLCDragHoldKey;
        } else if (kind == RTLCTimingHold) {
            overlay.settingsHold = value;
            key = RTLCSettingsHoldKey;
        } else {
            [overlay clearPendingTap];
            overlay.settingsDouble = value;
            key = RTLCSettingsDoubleKey;
        }
        [overlay persistProfilePatch:@{key: @(value)} local:YES];
    };
    panel.onSharingChange = ^BOOL(BOOL globalSwitch, BOOL enabled) {
        RTLCEdgeOverlay *overlay = weakOverlay;
        RTLCSettingsController *settings = weakPanel;
        if (!overlay || !settings) return NO;
        NSDictionary *seed = [overlay currentProfileSnapshot];
        BOOL saved = RTLCSharedWrite(overlay.sharedProfileURL, ^BOOL(NSMutableDictionary *shared) {
            if (globalSwitch) return RTLCSharedSetEnabled(shared, enabled, seed, overlay.sharedAppID);
            return RTLCSharedSetExcluded(shared, overlay.sharedAppID, enabled);
        });
        if (!saved) return NO;
        BOOL wasSharing = settings.sharingEnabled;
        BOOL idleWasOn = settings.idleRetraction;
        overlay.previewIdle = NO;
        settings.followingActiveSlider = NO;
        [overlay applyProfileToPanel:settings state:[overlay refreshEffectiveProfile]];
        [settings refreshVisibleProfileAfterSharing:wasSharing idleWasOn:idleWasOn resetting:NO];
        return YES;
    };
    panel.onReset = ^BOOL(RTLCResetScope scope) {
        RTLCEdgeOverlay *overlay = weakOverlay;
        RTLCSettingsController *settings = weakPanel;
        NSArray<NSString *> *keys = RTLCKeysForReset(scope);
        if (!overlay || !settings || !keys.count) return NO;

        if (scope == RTLCResetAll) {
            if (overlay.sharedProfileURL &&
                (settings.sharingEnabled || [NSFileManager.defaultManager fileExistsAtPath:overlay.sharedProfileURL.path]) &&
                !RTLCSharedWrite(overlay.sharedProfileURL, ^BOOL(NSMutableDictionary *shared) {
                    [shared removeAllObjects];
                    return YES;
                })) return NO;
        } else if (overlay.usingSharedProfile) {
            // Drop only these overrides; other preferences and exclusions stay intact.
            if (!RTLCSharedWrite(overlay.sharedProfileURL, ^BOOL(NSMutableDictionary *shared) {
                return RTLCSharedResetKeys(shared, overlay.sharedAppID, keys);
            })) return NO;
        }
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        for (NSString *key in keys) [defaults removeObjectForKey:key];

        if (scope == RTLCResetPosition || scope == RTLCResetAll) overlay.landscapeFraction = NAN;
        if (scope == RTLCResetBehavior || scope == RTLCResetAll) [overlay clearPendingTap];
        if (scope == RTLCResetPosition) {
            NSDictionary *state = [overlay refreshEffectiveProfile];
            settings.sharedLastEditor = RTLCSharedIsLastEditor(state, overlay.sharedAppID);
            [settings refreshGlobalNotice];
            [overlay layoutIfNeeded];
            return YES;
        }
        BOOL wasSharing = settings.sharingEnabled;
        BOOL idleWasOn = settings.idleRetraction;
        BOOL appearanceReset = scope == RTLCResetAppearance || scope == RTLCResetAll;
        overlay.previewIdle = NO;
        settings.followingActiveSlider = NO;
        if (appearanceReset) settings.activeThumbPercent = 100;
        [overlay applyProfileToPanel:settings state:[overlay refreshEffectiveProfile]];
        [settings refreshVisibleProfileAfterSharing:wasSharing idleWasOn:idleWasOn resetting:appearanceReset];
        [overlay layoutIfNeeded];
        return YES;
    };
    panel.onChange = ^(BOOL idle, BOOL island, BOOL capture, NSInteger size, NSInteger active, NSInteger resting, BOOL previewIdle) {
        RTLCEdgeOverlay *overlay = weakOverlay;
        if (!overlay) return;
        NSMutableDictionary *patch = [NSMutableDictionary dictionary];
        if (idle != overlay.idleRetraction) patch[RTLCIdleKey] = @(idle);
        if (island != overlay.islandAvoidance) patch[RTLCIslandKey] = @(island);
        if (size != overlay.sizePercent) patch[RTLCSizePercentKey] = @(size);
        if (active != overlay.activePercent) patch[RTLCActivePercentKey] = @(active);
        if (resting != overlay.idlePercent) patch[RTLCIdlePercentKey] = @(resting);
        if (capture != overlay.captureRequested) patch[RTLCCaptureKey] = @(capture);
        [overlay persistProfilePatch:patch local:YES];
        if (overlay.islandAvoidance != island) [overlay setNeedsLayout];
        overlay.idleRetraction = idle;
        overlay.islandAvoidance = island;
        if (size != overlay.sizePercent) {
            overlay.sizePercent = size;
            [overlay resizeButton];
        }
        overlay.activePercent = active;
        overlay.idlePercent = resting;
        overlay.previewIdle = previewIdle;
        if (capture != overlay.captureRequested) {
            overlay.captureRequested = capture;
            overlay.captureAttempted = NO;
            [overlay refreshCaptureLayer];
        }
        [overlay layoutIfNeeded];
        [overlay wake];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent mediumDetent],
                                                  [UISheetPresentationControllerDetent largeDetent]];
    nav.sheetPresentationController.prefersGrabberVisible = YES;
    nav.presentationController.delegate = panel;
    self.settingsPanel = nav;
    [self wake];
    if (feedback) [self.settingsFeedback selectionChanged];
    [presenter presentViewController:nav animated:!UIAccessibilityIsReduceMotionEnabled() completion:nil];
    return YES;
}
- (void)returnToLC { [self returnToLCWithFeedback:YES]; }
- (void)returnToLCWithFeedback:(BOOL)feedback {
    [self clearPendingTap];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (self.suspended || self.opening || self.failureAlert || self.settingsPanel || now < self.nextOpenTime ||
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
    if (feedback) [self.tapFeedback impactOccurred];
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
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:RTLCText(@"无法返回 LiveContainer",
                    @"Could Not Return to LiveContainer",
                    @"無法返回 LiveContainer",
                    @"LiveContainer に戻れませんでした",
                    @"LiveContainer로 돌아갈 수 없음")
                message:RTLCText(@"当前 App 无法打开 LiveContainer 返回链接。",
                        @"This app could not open the link back to LiveContainer.",
                        @"目前的 App 無法開啟返回 LiveContainer 的連結。",
                        @"このアプリでは LiveContainer に戻るリンクを開けませんでした。",
                        @"현재 앱에서 LiveContainer로 돌아가는 링크를 열 수 없습니다.") preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:RTLCText(@"好", @"OK", @"好", @"OK", @"확인") style:UIAlertActionStyleDefault handler:nil]];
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
