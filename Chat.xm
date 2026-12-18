#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <objc/runtime.h>
#import <objc/message.h>

#define KQC_MAX_SENDS 60

static NSString *const kKQCIntervalKey = @"KQCIntervalIndex";
static NSString *const kKQCPosAutoKey = @"KQCPosAuto";
static NSString *const kKQCPosIntKey = @"KQCPosInterval";
static const double kKQCIntervals[4] = {3.0, 4.0, 5.0, 10.0};
static NSString *const kKQCIntervalTitles[4] = {@"3s", @"4s", @"5s", @"10s"};

@interface KQCFakeTouch : UITouch
@property (nonatomic, weak) UIView *kqView;
@property (nonatomic, assign) CGPoint kqPoint;
@property (nonatomic, assign) UITouchPhase kqPhase;
@property (nonatomic, assign) NSTimeInterval kqTime;
@end

@implementation KQCFakeTouch
- (UIView *)view { return self.kqView; }
- (UIWindow *)window { return self.kqView.window; }
- (CGPoint)locationInView:(UIView *)v {
    if (!v) return self.kqPoint;
    return [v convertPoint:self.kqPoint fromView:nil];
}
- (CGPoint)previousLocationInView:(UIView *)v {
    if (!v) return self.kqPoint;
    return [v convertPoint:self.kqPoint fromView:nil];
}
- (CGPoint)preciseLocationInView:(UIView *)v {
    if (!v) return self.kqPoint;
    return [v convertPoint:self.kqPoint fromView:nil];
}
- (CGPoint)precisePreviousLocationInView:(UIView *)v {
    if (!v) return self.kqPoint;
    return [v convertPoint:self.kqPoint fromView:nil];
}
- (UITouchPhase)phase { return self.kqPhase; }
- (NSTimeInterval)timestamp { return self.kqTime; }
- (NSUInteger)tapCount { return 1; }
- (UITouchType)type { return UITouchTypeDirect; }
- (CGFloat)force { return 0.0; }
- (CGFloat)maximumPossibleForce { return 1.0; }
- (CGFloat)majorRadius { return 1.0; }
- (CGFloat)majorRadiusTolerance { return 0.0; }
- (CGFloat)altitudeAngle { return 0.0; }
- (CGFloat)azimuthAngleInView:(UIView *)v { return 0.0; }
@end

static NSInteger gIntervalIdx = 1;
static BOOL gAutoOn = NO;
static NSString *gMessage = nil;
static NSUInteger gSentCount = 0;
static NSUInteger gMissCount = 0;
static NSTimer *gAutoTimer = nil;

static UIButton *gAutoBtn = nil;
static UIButton *gIntBtn = nil;
static UILabel *gToast = nil;
static id gChatHelper = nil;
static NSInteger gToastToken = 0;
static KQCFakeTouch *gKeepTouch = nil;

static UIWindow *KQCKeyWindow(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) return w;
        }
    }
    return nil;
}

static BOOL KQCIsOurs(UIView *v) {
    return v == gAutoBtn || v == gIntBtn || v == gToast;
}

static void KQCClampCenter(UIView *v, UIView *sup) {
    if (!v || !sup) return;
    CGFloat hw = v.bounds.size.width / 2.0;
    CGFloat hh = v.bounds.size.height / 2.0;
    CGPoint c = v.center;
    c.x = MAX(hw, MIN(sup.bounds.size.width - hw, c.x));
    c.y = MAX(hh + 40.0, MIN(sup.bounds.size.height - hh, c.y));
    v.center = c;
}

static void KQCCollect(UIView *v, int depth, NSMutableArray *inputs, NSMutableArray *acc) {
    if (!v || depth > 80) return;
    if (KQCIsOurs(v)) return;
    if (v.hidden) return;
    if ([v isKindOfClass:[UITextField class]] || [v isKindOfClass:[UITextView class]]) {
        [inputs addObject:v];
    }
    if (v.isAccessibilityElement) {
        [acc addObject:v];
    }
    for (UIView *s in [v.subviews copy]) {
        KQCCollect(s, depth + 1, inputs, acc);
    }
}

static NSString *KQCText(UIView *input) {
    if ([input isKindOfClass:[UITextField class]]) return ((UITextField *)input).text;
    if ([input isKindOfClass:[UITextView class]]) return ((UITextView *)input).text;
    return nil;
}

static UIView *KQCFindInput(NSArray *inputs) {
    UIView *best = nil;
    CGFloat bestY = -1.0;
    for (UIView *v in inputs) {
        if (!v.window) continue;
        CGRect r = [v convertRect:v.bounds toView:nil];
        if (r.size.width < 20.0 || r.size.height < 10.0) continue;
        if (CGRectGetMidY(r) > bestY) {
            bestY = CGRectGetMidY(r);
            best = v;
        }
    }
    return best;
}

static BOOL KQCLabelLooksLikeSend(NSString *l) {
    if (l.length == 0) return NO;
    NSString *low = [l lowercaseString];
    if ([low containsString:@"send"]) return YES;
    if ([low containsString:@"submit"]) return YES;
    if ([l containsString:@"إرسال"]) return YES;
    if ([l containsString:@"ارسال"]) return YES;
    return NO;
}

static UIView *KQCPickSend(NSArray *acc, UIView *input) {
    for (UIView *a in acc) {
        if (KQCLabelLooksLikeSend(a.accessibilityLabel)) return a;
    }
    if (!input) return nil;
    CGRect ir = [input convertRect:input.bounds toView:nil];
    UIView *best = nil;
    CGFloat bestD = 100000.0;
    for (UIView *a in acc) {
        if (a == input) continue;
        if ([a isDescendantOfView:input] || [input isDescendantOfView:a]) continue;
        CGRect r = [a convertRect:a.bounds toView:nil];
        if (r.size.width < 10.0 || r.size.height < 10.0 || r.size.width > 120.0) continue;
        if (fabs(CGRectGetMidY(r) - CGRectGetMidY(ir)) > 40.0) continue;
        if (CGRectIntersectsRect(r, ir)) continue;
        CGFloat d1 = fabs(r.origin.x - CGRectGetMaxX(ir));
        CGFloat d2 = fabs(ir.origin.x - CGRectGetMaxX(r));
        CGFloat d = MIN(d1, d2);
        if (d < bestD) {
            bestD = d;
            best = a;
        }
    }
    return best;
}

static UIGestureRecognizer *KQCFindTouchHandler(UIView *start) {
    UIView *v = start;
    int guard = 0;
    while (v && guard < 120) {
        for (UIGestureRecognizer *g in v.gestureRecognizers) {
            NSString *n = [NSString stringWithUTF8String:class_getName([g class])];
            if ([n containsString:@"TouchHandler"]) return g;
        }
        v = v.superview;
        guard++;
    }
    return nil;
}

static void KQCToast(NSString *text) {
    UIWindow *win = KQCKeyWindow();
    if (!win) return;
    CGFloat w = win.bounds.size.width - 16.0;
    if (!gToast) {
        gToast = [[UILabel alloc] initWithFrame:CGRectMake(8.0, 100.0, w, 40.0)];
        gToast.numberOfLines = 0;
        gToast.font = [UIFont boldSystemFontOfSize:12.0];
        gToast.textColor = [UIColor orangeColor];
        gToast.textAlignment = NSTextAlignmentCenter;
        gToast.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.85];
        gToast.userInteractionEnabled = NO;
        gToast.layer.cornerRadius = 8.0;
        gToast.clipsToBounds = YES;
    }
    if (gToast.superview != win) {
        [gToast removeFromSuperview];
        [win addSubview:gToast];
    }
    gToast.text = text;
    CGSize s = [gToast sizeThatFits:CGSizeMake(w, 300.0)];
    gToast.frame = CGRectMake(8.0, 100.0, w, MAX(30.0, s.height + 10.0));
    gToast.hidden = NO;
    [win bringSubviewToFront:gToast];

    gToastToken++;
    NSInteger token = gToastToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (token == gToastToken && gToast) gToast.hidden = YES;
    });
}

static void KQCRefreshButtons(void) {
    if (gAutoBtn) {
        NSString *t = gAutoOn
            ? [NSString stringWithFormat:@"STOP %lu", (unsigned long)gSentCount]
            : @"START";
        UIColor *c = gAutoOn ? [UIColor redColor] : [UIColor orangeColor];
        [gAutoBtn setTitle:t forState:UIControlStateNormal];
        [gAutoBtn setTitleColor:c forState:UIControlStateNormal];
        gAutoBtn.layer.borderColor = c.CGColor;
    }
    if (gIntBtn) {
        NSInteger i = gIntervalIdx;
        if (i < 0 || i > 3) i = 1;
        [gIntBtn setTitle:kKQCIntervalTitles[i] forState:UIControlStateNormal];
    }
}

static void KQCSetText(UIView *input, NSString *text) {
    if ([input isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)input;
        tv.text = text;
        id<UITextViewDelegate> d = tv.delegate;
        if ([d respondsToSelector:@selector(textViewDidChange:)]) {
            [d textViewDidChange:tv];
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification object:tv];
    } else if ([input isKindOfClass:[UITextField class]]) {
        UITextField *tf = (UITextField *)input;
        tf.text = text;
        [tf sendActionsForControlEvents:UIControlEventEditingChanged];
        [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidChangeNotification object:tf];
    }
}

static void KQCTapSend(UIView *send) {
    UIGestureRecognizer *h = KQCFindTouchHandler(send);
    if (!h) return;
    CGRect r = [send convertRect:send.bounds toView:nil];
    CGPoint p = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
    id raw = ((id (*)(id, SEL))objc_msgSend)([KQCFakeTouch alloc], sel_registerName("init"));
    KQCFakeTouch *t = (KQCFakeTouch *)raw;
    gKeepTouch = t;
    t.kqView = send;
    t.kqPoint = p;
    t.kqPhase = UITouchPhaseBegan;
    t.kqTime = [[NSProcessInfo processInfo] systemUptime];
    NSSet *set = [NSSet setWithObject:t];
    UIEvent *noEvent = nil;
    [h touchesBegan:set withEvent:noEvent];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @try {
            t.kqPhase = UITouchPhaseEnded;
            t.kqTime = [[NSProcessInfo processInfo] systemUptime];
            UIEvent *noEvent2 = nil;
            [h touchesEnded:set withEvent:noEvent2];
        } @catch (NSException *e) {
            NSLog(@"[KickQualityLock] tap end error: %@", e);
        }
    });
}

static void KQCSubmit(UIView *input, NSArray *acc) {
    BOOL handled = NO;
    if ([input isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)input;
        id<UITextViewDelegate> d = tv.delegate;
        SEL sel = @selector(textView:shouldChangeTextInRange:replacementText:);
        if ([d respondsToSelector:sel]) {
            NSRange rg = NSMakeRange(tv.text.length, 0);
            BOOL allowed = [d textView:tv shouldChangeTextInRange:rg replacementText:@"\n"];
            handled = !allowed;
        }
    }
    if (!handled) {
        UIView *send = KQCPickSend(acc, input);
        if (send) KQCTapSend(send);
    }
}

static void KQCStopAuto(NSString *why) {
    gAutoOn = NO;
    if (gAutoTimer) {
        [gAutoTimer invalidate];
        gAutoTimer = nil;
    }
    KQCRefreshButtons();
    if (why.length > 0) KQCToast(why);
}

static void KQCSendOnce(void) {
    @try {
        if (!gAutoOn || gMessage.length == 0) return;
        UIWindow *win = KQCKeyWindow();
        if (!win) return;
        NSMutableArray *inputs = [NSMutableArray array];
        NSMutableArray *acc = [NSMutableArray array];
        KQCCollect(win, 0, inputs, acc);
        UIView *input = KQCFindInput(inputs);
        if (!input) {
            gMissCount++;
            if (gMissCount >= 5) KQCStopAuto(@"Stopped: chat box not found");
            return;
        }
        gMissCount = 0;
        KQCSetText(input, gMessage);

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try {
                if (!gAutoOn) return;
                KQCSubmit(input, acc);
                gSentCount++;
                KQCRefreshButtons();
                if (gSentCount >= KQC_MAX_SENDS) {
                    KQCStopAuto(@"Stopped: reached max messages");
                }
            } @catch (NSException *e) {
                NSLog(@"[KickQualityLock] submit error: %@", e);
            }
        });
    } @catch (NSException *e) {
        NSLog(@"[KickQualityLock] send error: %@", e);
    }
}

static void KQCSchedule(void) {
    if (gAutoTimer) {
        [gAutoTimer invalidate];
        gAutoTimer = nil;
    }
    NSInteger i = gIntervalIdx;
    if (i < 0 || i > 3) i = 1;
    gAutoTimer = [NSTimer scheduledTimerWithTimeInterval:kKQCIntervals[i] repeats:YES block:^(NSTimer *t) {
        KQCSendOnce();
    }];
}

static void KQCStartAuto(void) {
    UIWindow *win = KQCKeyWindow();
    if (!win) return;
    NSMutableArray *inputs = [NSMutableArray array];
    NSMutableArray *acc = [NSMutableArray array];
    KQCCollect(win, 0, inputs, acc);
    UIView *input = KQCFindInput(inputs);
    if (!input) {
        KQCToast(@"Open a stream with chat first");
        return;
    }
    NSString *msg = [KQCText(input) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (msg.length == 0) {
        KQCToast(@"Type your message in the chat box first, then press START");
        return;
    }
    gMessage = [msg copy];
    gSentCount = 0;
    gMissCount = 0;
    gAutoOn = YES;
    KQCRefreshButtons();
    KQCSendOnce();
    KQCSchedule();
}

@interface KQCChatHelper : NSObject
- (void)onAuto:(UIButton *)sender;
- (void)onInterval:(UIButton *)sender;
- (void)onPan:(UIPanGestureRecognizer *)pan;
@end

@implementation KQCChatHelper

- (void)onAuto:(UIButton *)sender {
    if (gAutoOn) {
        KQCStopAuto(@"Stopped");
    } else {
        KQCStartAuto();
    }
}

- (void)onInterval:(UIButton *)sender {
    gIntervalIdx = (gIntervalIdx + 1) % 4;
    [[NSUserDefaults standardUserDefaults] setInteger:gIntervalIdx forKey:kKQCIntervalKey];
    KQCRefreshButtons();
    if (gAutoOn) KQCSchedule();
}

- (void)onPan:(UIPanGestureRecognizer *)pan {
    UIView *v = pan.view;
    UIView *sup = v.superview;
    if (!v || !sup) return;
    CGPoint t = [pan translationInView:sup];
    v.center = CGPointMake(v.center.x + t.x, v.center.y + t.y);
    KQCClampCenter(v, sup);
    [pan setTranslation:CGPointZero inView:sup];
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        NSString *key = (v == gAutoBtn) ? kKQCPosAutoKey : kKQCPosIntKey;
        [[NSUserDefaults standardUserDefaults] setObject:NSStringFromCGPoint(v.center) forKey:key];
    }
}

@end

static UIButton *KQCMakeButton(NSString *title, CGFloat y, SEL sel, NSString *posKey) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(8.0, y, 56.0, 26.0);
    b.titleLabel.font = [UIFont boldSystemFontOfSize:10.0];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor orangeColor] forState:UIControlStateNormal];
    b.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.6];
    b.layer.cornerRadius = 8.0;
    b.layer.borderWidth = 1.0;
    b.layer.borderColor = [UIColor orangeColor].CGColor;
    b.clipsToBounds = YES;
    [b addTarget:gChatHelper action:sel forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:gChatHelper action:@selector(onPan:)];
    [b addGestureRecognizer:pan];
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:posKey];
    if (saved.length > 0) {
        b.center = CGPointFromString(saved);
    }
    return b;
}

static void KQCTick(void) {
    @try {
        UIWindow *win = KQCKeyWindow();
        if (!win) return;
        if (!gChatHelper) gChatHelper = [[KQCChatHelper alloc] init];
        if (!gAutoBtn) gAutoBtn = KQCMakeButton(@"START", 308.0, @selector(onAuto:), kKQCPosAutoKey);
        if (!gIntBtn) gIntBtn = KQCMakeButton(@"4s", 338.0, @selector(onInterval:), kKQCPosIntKey);
        NSArray *btns = @[gAutoBtn, gIntBtn];
        for (UIButton *b in btns) {
            if (b.superview != win) {
                [b removeFromSuperview];
                [win addSubview:b];
                KQCClampCenter(b, win);
            }
            [win bringSubviewToFront:b];
        }
        KQCRefreshButtons();
    } @catch (NSException *e) {
        NSLog(@"[KickQualityLock] chat button error: %@", e);
    }
}

%ctor {
    @autoreleasepool {
        gIntervalIdx = [[NSUserDefaults standardUserDefaults] integerForKey:kKQCIntervalKey];
        if (gIntervalIdx < 0 || gIntervalIdx > 3) gIntervalIdx = 1;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *t) {
            KQCTick();
        }];
    });
}
