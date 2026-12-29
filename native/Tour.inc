#import <QuartzCore/QuartzCore.h>

static BOOL CTMotion(void) { return !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
static void CTAnimate(NSView *view, NSString *key, NSArray *values, double duration) {
    if (!CTMotion()) return;
    view.wantsLayer=YES;
    CAKeyframeAnimation *a=[CAKeyframeAnimation animationWithKeyPath:key];
    a.values=values;
    a.duration=duration;
    a.calculationMode=kCAAnimationCubic;
    [view.layer addAnimation:a forKey:key];
}

// Scope physical key codes to this window, including non-Latin input sources.
@interface CTTourWindow : NSWindow
@property(copy) BOOL (^shortcut)(NSEvent *);
@end
@implementation CTTourWindow
- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if (self.shortcut && self.shortcut(e)) return YES;
    return [super performKeyEquivalent:e];
}
@end

static void CTPlusBurst(NSView *view) {
    if (!CTMotion()) return;
    view.wantsLayer=YES;
    for (NSInteger i=0;i<19;i++) {
        BOOL center=i==0;
        CGFloat size=center?32:6+(i*7)%11;
        CALayer *plus=[CALayer layer];
        plus.bounds=CGRectMake(0,0,size,size);
        plus.position=CGPointMake(NSMidX(view.bounds),NSMidY(view.bounds));
        for (NSInteger j=0;j<2;j++) {
            CALayer *line=[CALayer layer];
            line.cornerRadius=1.5;
            line.frame=j?CGRectMake(size*.41,0,size*.18,size):CGRectMake(0,size*.41,size,size*.18);
            line.backgroundColor=NSColor.systemRedColor.CGColor;
            [plus addSublayer:line];
        }
        [view.layer addSublayer:plus];
        CGFloat angle=i*2.4, radius=75+(i*37)%128;
        CABasicAnimation *move=[CABasicAnimation animationWithKeyPath:@"position"];
        move.fromValue=[NSValue valueWithPoint:plus.position];
        move.toValue=[NSValue valueWithPoint:NSMakePoint(plus.position.x+radius*cos(angle),plus.position.y+radius*.48*sin(angle))];
        CABasicAnimation *turn=[CABasicAnimation animationWithKeyPath:@"transform.rotation"];
        turn.fromValue=@0; turn.toValue=@(cos(angle)*3);
        CAKeyframeAnimation *fade=[CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        fade.values=@[@0,@1,@1,@0];
        CAKeyframeAnimation *shrink=[CAKeyframeAnimation animationWithKeyPath:@"transform.scale.x"];
        shrink.values=@[@1,@1,@1,@0];
        CAAnimationGroup *group=[CAAnimationGroup animation];
        group.animations=@[move,turn,fade];
        group.duration=.9;
        group.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        if (center) {
            CALayer *bar=plus.sublayers.firstObject;
            shrink.duration=.72;
            shrink.fillMode=kCAFillModeForwards;
            shrink.removedOnCompletion=NO;
            [bar addAnimation:shrink forKey:@"cursor"];
        }
        else { plus.opacity=0; [plus addAnimation:group forKey:@"burst"]; }
    }
}
