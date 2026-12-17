#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static UIButton *gProbeBtn = nil;
static UIButton *gFillBtn = nil;
static UIButton *gTapBtn = nil;
static UILabel *gReport = nil;
static id gChatHelper = nil;
static NSInteger gReportToken = 0;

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
    return v == gProbeBtn || v == gFillBtn || v == gTapBtn || v == gReport;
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

static NSString *KQCDescribe(UIView *v) {
    CGRect r = [v convertRect:v.bounds toView:nil];
    NSString *lab = v.accessibilityLabel;
    if (lab.length == 0) lab = @"-";
    if (lab.length > 24) lab = [lab substringToIndex:24];
    return [NSString stringWithFormat:@"%s [%.0f,%.0f %.0fx%.0f] \"%@\"",
            class_getName([v class]), r.origin.x, r.origin.y, r.size.width, r.size.height, lab];
}

static UIView *KQCPickSend(NSArray *acc, UIView *input, NSString **how) {
    for (UIView *a in acc) {
        if (KQCLabelLooksLikeSend(a.accessibilityLabel)) {
            if (how) *how = @"label";
            return a;
        }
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
    if (how) *how = @"nearest";
    return best;
}

static void KQCShowReport(NSString *text) {
    UIWindow *win = KQCKeyWindow();
    if (!win) return;
    CGFloat w = win.bounds.size.width - 16.0;
    if (!gReport) {
        gReport = [[UILabel alloc] initWithFrame:CGRectMake(8.0, 100.0, w, 200.0)];
        gReport.numberOfLines = 0;
        gReport.font = [UIFont monospacedSystemFontOfSize:9.0 weight:UIFontWeightMedium];
        gReport.textColor = [UIColor orangeColor];
        gReport.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.85];
        gReport.userInteractionEnabled = NO;
        gReport.layer.cornerRadius = 6.0;
        gReport.clipsToBounds = YES;
    }
    if (gReport.superview != win) {
        [gReport removeFromSuperview];
        [win addSubview:gReport];
    }
    gReport.text = text;
    CGSize s = [gReport sizeThatFits:CGSizeMake(w, 2000.0)];
    gReport.frame = CGRectMake(8.0, 100.0, w, MIN(s.height, 600.0));
    gReport.hidden = NO;
    [win bringSubviewToFront:gReport];

    gReportToken++;
    NSInteger token = gReportToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (token == gReportToken && gReport) gReport.hidden = YES;
    });
}

@interface KQCChatHelper : NSObject
- (void)onProbe:(UIButton *)sender;
- (void)onFill:(UIButton *)sender;
- (void)onTapSend:(UIButton *)sender;
@end

@implementation KQCChatHelper

- (void)onProbe:(UIButton *)sender {
    @try {
        UIWindow *win = KQCKeyWindow();
        if (!win) return;
        NSMutableArray *inputs = [NSMutableArray array];
        NSMutableArray *acc = [NSMutableArray array];
        KQCCollect(win, 0, inputs, acc);

        NSMutableString *out = [NSMutableString stringWithString:@"KQC probe"];
        [out appendFormat:@"\ninputs: %lu  accessible: %lu", (unsigned long)inputs.count, (unsigned long)acc.count];

        NSUInteger shown = 0;
        for (UIView *v in inputs) {
            if (shown >= 3) break;
            NSString *t = KQCText(v);
            id del = nil;
            if ([v isKindOfClass:[UITextField class]]) del = ((UITextField *)v).delegate;
            if ([v isKindOfClass:[UITextView class]]) del = ((UITextView *)v).delegate;
            [out appendFormat:@"\nIN %@\n  delegate: %s  textLen: %lu  focus: %d  win: %d",
                KQCDescribe(v),
                del ? class_getName([del class]) : "nil",
                (unsigned long)t.length, (int)[v isFirstResponder], (int)(v.window != nil)];
            shown++;
        }

        UIView *input = KQCFindInput(inputs);
        NSString *how = nil;
        UIView *send = KQCPickSend(acc, input, &how);
        if (send) {
            [out appendFormat:@"\nSEND(%@): %@", how, KQCDescribe(send)];
        } else {
            [out appendString:@"\nSEND: not found"];
        }

        if (input) {
            CGRect ir = [input convertRect:input.bounds toView:nil];
            [out appendString:@"\nnear input:"];
            NSUInteger n = 0;
            for (UIView *a in acc) {
                if (n >= 8) break;
                CGRect r = [a convertRect:a.bounds toView:nil];
                if (fabs(CGRectGetMidY(r) - CGRectGetMidY(ir)) > 60.0) continue;
                [out appendFormat:@"\n  %@", KQCDescribe(a)];
                n++;
            }
        }
        KQCShowReport(out);
    } @catch (NSException *e) {
        KQCShowReport([NSString stringWithFormat:@"KQC probe error: %@", e]);
    }
}

- (void)onFill:(UIButton *)sender {
    @try {
        UIWindow *win = KQCKeyWindow();
        if (!win) return;
        NSMutableArray *inputs = [NSMutableArray array];
        NSMutableArray *acc = [NSMutableArray array];
        KQCCollect(win, 0, inputs, acc);
        UIView *input = KQCFindInput(inputs);
        if (!input) {
            KQCShowReport(@"KQC fill: no input found");
            return;
        }
        if ([input isKindOfClass:[UITextView class]]) {
            UITextView *tv = (UITextView *)input;
            tv.text = @"test";
            id<UITextViewDelegate> d = tv.delegate;
            if ([d respondsToSelector:@selector(textViewDidChange:)]) {
                [d textViewDidChange:tv];
            }
            [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification object:tv];
        } else if ([input isKindOfClass:[UITextField class]]) {
            UITextField *tf = (UITextField *)input;
            tf.text = @"test";
            [tf sendActionsForControlEvents:UIControlEventEditingChanged];
            [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidChangeNotification object:tf];
        }
        KQCShowReport([NSString stringWithFormat:@"KQC fill done\n%@\ntextLen now: %lu",
            KQCDescribe(input), (unsigned long)KQCText(input).length]);
    } @catch (NSException *e) {
        KQCShowReport([NSString stringWithFormat:@"KQC fill error: %@", e]);
    }
}

- (void)onTapSend:(UIButton *)sender {
    @try {
        UIWindow *win = KQCKeyWindow();
        if (!win) return;
        NSMutableArray *inputs = [NSMutableArray array];
        NSMutableArray *acc = [NSMutableArray array];
        KQCCollect(win, 0, inputs, acc);
        UIView *input = KQCFindInput(inputs);
        NSString *how = nil;
        UIView *send = KQCPickSend(acc, input, &how);
        if (!send) {
            KQCShowReport(@"KQC tap: send element not found");
            return;
        }
        NSUInteger before = KQCText(input).length;
        BOOL ok = [send accessibilityActivate];
        NSString *desc = KQCDescribe(send);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSUInteger after = input ? KQCText(input).length : 0;
            KQCShowReport([NSString stringWithFormat:@"KQC tap (%@)\n%@\nactivate returned: %d\ntext len before: %lu after: %lu",
                how, desc, (int)ok, (unsigned long)before, (unsigned long)after]);
        });
    } @catch (NSException *e) {
        KQCShowReport([NSString stringWithFormat:@"KQC tap error: %@", e]);
    }
}

@end

static UIButton *KQCMakeButton(NSString *title, CGFloat y, SEL sel) {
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
    return b;
}

static void KQCTick(void) {
    @try {
        UIWindow *win = KQCKeyWindow();
        if (!win) return;
        if (!gChatHelper) gChatHelper = [[KQCChatHelper alloc] init];
        if (!gProbeBtn) gProbeBtn = KQCMakeButton(@"PROBE", 308.0, @selector(onProbe:));
        if (!gFillBtn) gFillBtn = KQCMakeButton(@"FILL", 338.0, @selector(onFill:));
        if (!gTapBtn) gTapBtn = KQCMakeButton(@"TAP", 368.0, @selector(onTapSend:));
        NSArray *btns = @[gProbeBtn, gFillBtn, gTapBtn];
        for (UIButton *b in btns) {
            if (b.superview != win) {
                [b removeFromSuperview];
                [win addSubview:b];
            }
            [win bringSubviewToFront:b];
        }
    } @catch (NSException *e) {
        NSLog(@"[KickQualityLock] chat button error: %@", e);
    }
}

%ctor {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *t) {
            KQCTick();
        }];
    });
}
