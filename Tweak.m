#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

static NSString * const kSide = @"ReturnToLC.edge.left";
static NSString * const kY = @"ReturnToLC.edge.fraction";
static NSString * const kURL = @"livecontainer://livecontainer-launch?bundle-name=ui";
static CGFloat clamp(CGFloat v, CGFloat lo, CGFloat hi) { return MIN(MAX(v,lo),hi); }

@interface RTLCButton : UIButton
@property(nonatomic,strong) UIView *pill;
@property(nonatomic,strong) UIVisualEffectView *glass;
@property(nonatomic) BOOL leading;
@property(nonatomic) CGFloat fraction;
@property(nonatomic) BOOL dragging;
@property(nonatomic) BOOL opening;
- (void)wake;
@end

@interface RTLCRoot : UIViewController
@property(nonatomic,strong) RTLCButton *edge;
- (void)placeEdge;
@end

@interface RTLCWindow : UIWindow @end
@implementation RTLCWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    RTLCButton *edge = ((RTLCRoot *)self.rootViewController).edge;
    return (v && (v == edge || [v isDescendantOfView:edge])) ? v : nil;
}
@end

@implementation RTLCButton
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.exclusiveTouch = YES;
    self.accessibilityLabel = @"返回 LiveContainer";
    self.accessibilityHint = @"轻点返回，拖动可移动侧键";
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    self.leading = [defaults boolForKey:kSide];
    self.fraction = [defaults objectForKey:kY] ? clamp([defaults doubleForKey:kY],0,1) : 0.60;
    self.pill = [[UIView alloc] initWithFrame:CGRectZero];
    self.pill.userInteractionEnabled = NO;
    self.pill.layer.cornerRadius = 4.5;
    self.pill.layer.shadowColor = UIColor.blackColor.CGColor;
    self.pill.layer.shadowOpacity = 0.35;
    self.pill.layer.shadowRadius = 3;
    [self addSubview:self.pill];
    UIVisualEffect *effect = nil;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26.0, *)) {
        effect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    }
#endif
    if (!effect) effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
    self.glass = [[UIVisualEffectView alloc] initWithEffect:effect];
    self.glass.userInteractionEnabled = NO;
    self.glass.layer.cornerRadius = 4.5;
    self.glass.clipsToBounds = YES;
    self.glass.contentView.backgroundColor = [UIColor.whiteColor colorWithAlphaComponent:0.9];
    [self.pill addSubview:self.glass];
    [self addTarget:self action:@selector(returnToLC) forControlEvents:UIControlEventTouchUpInside];
    [self addTarget:self action:@selector(wake) forControlEvents:UIControlEventTouchDown];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)];
    pan.maximumNumberOfTouches = 1;
    pan.cancelsTouchesInView = YES;
    [self addGestureRecognizer:pan];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat x = self.leading ? 3 : self.bounds.size.width - 12;
    if (self.dragging) x = (self.bounds.size.width - 9)/2;
    self.pill.frame = CGRectMake(x,(self.bounds.size.height-58)/2,9,58);
    self.pill.layer.shadowOffset = CGSizeMake(self.leading ? 1 : -1,0);
    self.pill.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.pill.bounds cornerRadius:4.5].CGPath;
    self.glass.frame = self.pill.bounds;
}
- (void)wake {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fade) object:nil];
    [UIView animateWithDuration:0.15 animations:^{ self.pill.alpha=1; }];
    [self performSelector:@selector(fade) withObject:nil afterDelay:3];
}
- (void)fade {
    if (self.dragging || self.opening || UIAccessibilityIsVoiceOverRunning()) return;
    [UIView animateWithDuration:0.6 animations:^{ self.pill.alpha=0.6; }];
}
- (void)returnToLC {
    if (self.dragging || self.opening) return;
    self.opening = YES;
    [self wake];
    NSURL *url = [NSURL URLWithString:kURL];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success){
        dispatch_async(dispatch_get_main_queue(), ^{ self.opening=NO; [self wake]; });
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
        self.opening=NO; [self wake];
    });
}
- (void)pan:(UIPanGestureRecognizer *)g {
    UIView *parent = self.superview;
    if (!parent) return;
    if (g.state == UIGestureRecognizerStateBegan) { self.dragging=YES; [self wake]; }
    if (g.state == UIGestureRecognizerStateChanged || g.state == UIGestureRecognizerStateBegan) {
        CGPoint delta=[g translationInView:parent];
        UIEdgeInsets safe=parent.safeAreaInsets;
        CGFloat lo=safe.top+35, hi=MAX(lo,parent.bounds.size.height-safe.bottom-35);
        self.center=CGPointMake(clamp(self.center.x+delta.x,14,MAX(14,parent.bounds.size.width-14)),clamp(self.center.y+delta.y,lo,hi));
        [g setTranslation:CGPointZero inView:parent];
        [self setNeedsLayout];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        UIEdgeInsets safe=parent.safeAreaInsets;
        CGFloat lo=safe.top+35, hi=MAX(lo,parent.bounds.size.height-safe.bottom-35);
        self.leading=self.center.x<parent.bounds.size.width/2;
        self.fraction=hi>lo ? clamp((self.center.y-lo)/(hi-lo),0,1) : 0.5;
        self.dragging=NO;
        NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
        [d setBool:self.leading forKey:kSide]; [d setDouble:self.fraction forKey:kY];
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionCurveEaseOut animations:^{
            self.center=CGPointMake(self.leading?14:parent.bounds.size.width-14,lo+self.fraction*(hi-lo));
            [self setNeedsLayout]; [self layoutIfNeeded];
        } completion:nil];
        [self wake];
    }
}
@end

@implementation RTLCRoot
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=UIColor.clearColor;
    self.edge=[[RTLCButton alloc] initWithFrame:CGRectMake(0,0,28,70)];
    [self.view addSubview:self.edge];
    [self.edge wake];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self placeEdge]; }
- (void)viewSafeAreaInsetsDidChange { [super viewSafeAreaInsetsDidChange]; [self placeEdge]; }
- (void)placeEdge {
    if (!self.edge || self.edge.dragging) return;
    CGRect b=self.view.bounds; UIEdgeInsets s=self.view.safeAreaInsets;
    CGFloat lo=s.top+35, hi=MAX(lo,b.size.height-s.bottom-35);
    self.edge.center=CGPointMake(self.edge.leading?14:MAX(14,b.size.width-14),lo+self.edge.fraction*(hi-lo));
    [self.edge setNeedsLayout];
}
@end

static NSMutableDictionary<NSString *,RTLCWindow *> *windows;
static void refresh(void) {
    if (!windows) windows=[NSMutableDictionary dictionary];
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class] || s.activationState!=UISceneActivationStateForegroundActive) continue;
        UIWindowScene *scene=(UIWindowScene *)s;
        NSString *key=scene.session.persistentIdentifier;
        if (windows[key]) continue;
        BOOL ready=NO;
        for (UIWindow *w in scene.windows) {
            if (![w isKindOfClass:RTLCWindow.class] && !w.hidden && w.rootViewController && w.windowLevel==UIWindowLevelNormal) { ready=YES; break; }
        }
        if (!ready) continue;
        RTLCWindow *w=[[RTLCWindow alloc] initWithWindowScene:scene];
        w.frame=scene.coordinateSpace.bounds;
        w.backgroundColor=UIColor.clearColor;
        w.windowLevel=UIWindowLevelNormal+1;
        w.rootViewController=[RTLCRoot new];
        windows[key]=w;
        w.hidden=NO; // Never make this window key.
    }
}
__attribute__((constructor)) static void RTLCStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
        for (NSString *name in @[UIApplicationDidBecomeActiveNotification,UISceneDidActivateNotification,UIWindowDidBecomeVisibleNotification]) {
            [nc addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){
                dispatch_async(dispatch_get_main_queue(), ^{ refresh(); });
            }];
        }
        [nc addObserverForName:UISceneDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){
            if ([n.object isKindOfClass:UIWindowScene.class]) {
                NSString *key=((UIWindowScene *)n.object).session.persistentIdentifier;
                windows[key].hidden=YES; [windows removeObjectForKey:key];
            }
        }];
        refresh();
    });
}
