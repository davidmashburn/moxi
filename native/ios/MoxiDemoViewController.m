#import "MoxiDemoViewController.h"
#import "../hosts/moxi_ios_host.h"
#import <math.h>

static UIColor *ink(void) {
    return [UIColor colorWithRed:0.08 green:0.20 blue:0.17 alpha:1];
}

static UIColor *brass(void) {
    return [UIColor colorWithRed:0.99 green:0.74 blue:0.35 alpha:1];
}

// The displacement is normalized to the available travel on either side of rest.
@interface SpringCanvas : UIView
@property(nonatomic) CGFloat displacement;
@property(nonatomic, readonly) CGFloat travel;
@end

@implementation SpringCanvas
- (CGFloat)travel { return self.bounds.size.height * 0.28; }

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat x = w * 0.5, rest = h * 0.56;
    CGFloat y = rest + self.displacement * self.travel;
    CGContextRef g = UIGraphicsGetCurrentContext();
    [[UIColor colorWithWhite:1 alpha:0.16] setFill];
    for (CGFloat i = 16; i < w; i += 16)
        for (CGFloat j = 16; j < h; j += 16)
            CGContextFillEllipseInRect(g, CGRectMake(i, j, 1.4, 1.4));

    [[UIColor colorWithWhite:1 alpha:0.32] setStroke];
    CGFloat dash[] = {3,5};
    CGContextSetLineDash(g, 0, dash, 2);
    CGContextMoveToPoint(g, 20, rest);
    CGContextAddLineToPoint(g, w-20, rest);
    CGContextStrokePath(g);
    CGContextSetLineDash(g, 0, NULL, 0);

    CGFloat start = 27, end = y - 29;
    UIBezierPath *wire = [UIBezierPath bezierPath];
    [wire moveToPoint:CGPointMake(x, 18)];
    for (int i = 0; i <= 160; ++i) {
        CGFloat t = i / 160.0;
        [wire addLineToPoint:CGPointMake(x + 15*sin(16*M_PI*t),
                                          start + (end-start)*t + 4*(1-cos(16*M_PI*t)))];
    }
    [wire addLineToPoint:CGPointMake(x, y)];
    wire.lineWidth = 2.8;
    wire.lineJoinStyle = kCGLineJoinRound;
    [brass() setStroke];
    [wire stroke];
    [brass() setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x-21, 15, 42, 5) cornerRadius:2.5] fill];
    CGContextSaveGState(g);
    CGContextSetShadowWithColor(g, CGSizeMake(0, 5), 7, [UIColor colorWithWhite:0 alpha:0.35].CGColor);
    CGContextFillEllipseInRect(g, CGRectMake(x-29, y-29, 58, 58));
    CGContextRestoreGState(g);
    [ink() setStroke];
    for (int i = -1; i <= 1; i++) {
        CGContextMoveToPoint(g, x-9, y+4*i);
        CGContextAddLineToPoint(g, x+9, y+4*i);
    }
    CGContextStrokePath(g);
}
@end

@interface MoxiDemoViewController ()
@property(nonatomic) void *host;
@property(nonatomic, strong) SpringCanvas *canvas;
@property(nonatomic, strong) UISlider *damping;
@property(nonatomic) CGFloat velocity;
@property(nonatomic) CFTimeInterval lastFrame;
@property(nonatomic) BOOL dragging;
@property(nonatomic) int pointer;
@property(nonatomic) CGFloat grabOffset;
@end

static void springTouch(void *context, int kind, int pointer, float x, float y, int buttons, int modifiers) {
    (void)buttons;
    (void)modifiers;
    MoxiDemoViewController *c = (__bridge MoxiDemoViewController *)context;
    SpringCanvas *s = c.canvas;
    CGFloat rest = s.bounds.size.height * 0.56;
    CGFloat center = rest + s.displacement*s.travel;
    if (kind == MOXI_HOST_TOUCH_BEGIN && !c.dragging &&
        hypot(x - CGRectGetMidX(s.bounds), y - center) <= 44) {
        c.dragging = YES;
        c.pointer = pointer;
        c.grabOffset = y - center;
        c.velocity = 0;
    }
    if (!c.dragging || c.pointer != pointer) return;
    if (kind != MOXI_HOST_POINTER_CANCEL && s.travel > 0) {
        s.displacement = MAX(-1, MIN(1, (y-rest-c.grabOffset)/s.travel));
        [s setNeedsDisplay];
    }
    if (kind == MOXI_HOST_TOUCH_END || kind == MOXI_HOST_POINTER_CANCEL) c.dragging = NO;
}

static void springFrame(void *context) {
    MoxiDemoViewController *c = (__bridge MoxiDemoViewController *)context;
    CFTimeInterval now = CACurrentMediaTime();
    CGFloat dt = MIN(now-c.lastFrame, 1.0/30);
    c.lastFrame = now;
    SpringCanvas *s = c.canvas;
    if (c.dragging || (s.displacement == 0 && c.velocity == 0)) return;
    CGFloat drag = 1.2 + 11*c.damping.value;
    c.velocity += (-48*s.displacement - drag*c.velocity)*dt;
    s.displacement += c.velocity*dt;
    if (fabs(c.velocity) + fabs(s.displacement) < 0.004) {
        c.velocity = 0;
        s.displacement = 0;
    }
    [s setNeedsDisplay];
}

static UILabel *label(NSString *text, UIFont *font) {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = font;
    l.textColor = ink();
    l.numberOfLines = 0;
    return l;
}

@implementation MoxiDemoViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    self.view.backgroundColor = [UIColor colorWithRed:0.97 green:0.95 blue:0.90 alpha:1];
    UILabel *title = label(@"Spring study", [UIFont fontWithName:@"Georgia" size:44]);
    UILabel *hint = label(@"Pull the brass weight and let go.", [UIFont systemFontOfSize:17]);
    UIView *stage = [[UIView alloc] init];
    stage.backgroundColor = ink();
    stage.layer.cornerRadius = 18;
    stage.clipsToBounds = YES;

    self.canvas = [[SpringCanvas alloc] init];
    self.canvas.userInteractionEnabled = NO;
    self.canvas.backgroundColor = ink();
    self.canvas.contentMode = UIViewContentModeRedraw;
    self.host = moxi_ios_host_create(1, 1, (MoxiHostCallbacks){.event=springTouch, .frame=springFrame}, (__bridge void *)self);
    UIView *surface = (__bridge UIView *)self.host;
    if (surface) {
        [stage addSubview:surface];
        surface.frame = stage.bounds;
        surface.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    [stage addSubview:self.canvas];
    self.canvas.frame = stage.bounds;
    self.canvas.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    self.damping = [[UISlider alloc] init];
    self.damping.value = 0.28;
    self.damping.tintColor = ink();
    self.damping.accessibilityLabel = @"Damping";
    UIButton *pluck = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    for (UIButton *button in @[pluck, reset]) {
        BOOL primary = button == pluck;
        UIButtonConfiguration *style = primary ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration tintedButtonConfiguration];
        style.title = primary ? @"Pluck spring" : @"Reset";
        style.image = [UIImage systemImageNamed:primary ? @"waveform" : @"arrow.counterclockwise"];
        style.imagePadding = 8;
        style.baseBackgroundColor = ink();
        style.baseForegroundColor = primary ? UIColor.whiteColor : ink();
        button.configuration = style;
        [button addTarget:self action:primary ? @selector(pluck) : @selector(reset) forControlEvents:UIControlEventTouchUpInside];
    }
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[pluck,reset]];
    actions.spacing = 10;
    actions.distribution = UIStackViewDistributionFillEqually;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title,hint,stage,label(@"Damping", [UIFont boldSystemFontOfSize:17]),self.damping,actions]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    [stack setCustomSpacing:4 afterView:title];
    [stack setCustomSpacing:20 afterView:hint];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [actions.heightAnchor constraintEqualToConstant:48]
    ]];
}
- (void)pluck {
    self.dragging = NO;
    self.canvas.displacement = 0.95;
    self.velocity = 0;
    [self.canvas setNeedsDisplay];
}
- (void)reset {
    self.dragging = NO;
    self.velocity = 0;
    self.canvas.displacement = 0;
    self.damping.value = 0.28;
    [self.canvas setNeedsDisplay];
}
- (void)dealloc { moxi_ios_host_destroy(self.host); }
@end
