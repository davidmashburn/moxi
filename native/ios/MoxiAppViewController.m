#import "MoxiAppViewController.h"
#import "../hosts/moxi_app.h"
#import "../hosts/moxi_ios_host.h"

@interface MoxiButton : UIButton
@property(nonatomic) int32_t appStyle;
@end
@implementation MoxiButton
@end

@interface MoxiCanvas : UIView
@property(nonatomic, weak) MoxiAppViewController *controller;
@end

@interface MoxiAppViewController () {
    _Alignas(MOXI_APP_STATE_ALIGNMENT) unsigned char _appState[MOXI_APP_STATE_BYTES];
}
@property(nonatomic) void *host;
@property(nonatomic, strong) UIView *viewport;
@property(nonatomic, strong) MoxiCanvas *canvas;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, UIView *> *elements;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *visibleIDs;
@property(nonatomic) CFTimeInterval lastFrame;
@property(nonatomic) BOOL hostActive;
- (void *)appState;
- (void)render;
- (void)sendInput:(int)kind identifier:(int)identifier x:(float)x y:(float)y;
@end

// UIKit calls each app synchronously on the main thread. The installed context
// selects the window's state and presenters for exactly one call into Mojo.
static __weak MoxiAppViewController *currentApp;

static void forwardTouch(void *context, int kind, int pointer, float x, float y,
                         int buttons, int modifiers) {
    (void)buttons;
    (void)modifiers;
    MoxiAppViewController *controller = (__bridge MoxiAppViewController *)context;
    [controller sendInput:kind identifier:pointer x:x y:y];
}

static void requestFrame(void *context) {
    MoxiAppViewController *controller = (__bridge MoxiAppViewController *)context;
    [controller.canvas setNeedsDisplay];
}

@implementation MoxiCanvas
- (void)drawRect:(CGRect)rect {
    [self.controller render];
}
@end

@implementation MoxiAppViewController
- (void *)appState { return _appState; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.elements = [NSMutableDictionary dictionary];
    self.visibleIDs = [NSMutableSet set];
    self.viewport = [[UIView alloc] init];
    [self.view addSubview:self.viewport];
    self.canvas = [[MoxiCanvas alloc] init];
    self.canvas.controller = self;
    self.canvas.userInteractionEnabled = NO;
    self.canvas.contentMode = UIViewContentModeRedraw;
    self.host = moxi_ios_host_create(1, 1, (MoxiHostCallbacks){
        .event = forwardTouch, .frame = requestFrame
    }, (__bridge void *)self);
    UIView *input = (__bridge UIView *)self.host;
    if (input) [self.viewport addSubview:input];
    [self.viewport addSubview:self.canvas];
    MoxiAppViewController *previous = currentApp;
    currentApp = self;
    moxi_app_reset();
    currentApp = previous;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    // The app receives top and bottom insets. Respect the cutout in landscape
    // by giving drawing, controls and touches the same horizontal safe bounds.
    self.viewport.frame = UIEdgeInsetsInsetRect(self.view.bounds, UIEdgeInsetsMake(0, safe.left, 0, safe.right));
    self.canvas.frame = self.viewport.bounds;
    UIView *input = (__bridge UIView *)self.host;
    input.frame = self.viewport.bounds;
    [self.canvas setNeedsDisplay];
}

- (void)setHostActive:(BOOL)active {
    self.lastFrame = 0;
    _hostActive = active;
    moxi_ios_host_set_active(self.host, active);
    if (active) [self.canvas setNeedsDisplay];
}

- (void)render {
    CFTimeInterval now = CACurrentMediaTime();
    float elapsed = self.lastFrame ? (float)(now - self.lastFrame) : 0;
    self.lastFrame = now;
    CGSize size = self.canvas.bounds.size;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    MoxiAppViewController *previous = currentApp;
    currentApp = self;
    BOOL animate = moxi_app_frame(size.width, size.height, safe.top, safe.bottom, elapsed) != 0;
    moxi_ios_host_set_animating(self.host, self.hostActive && animate);
    if (!animate) self.lastFrame = 0;
    currentApp = previous;
}

- (void)sendInput:(int)kind identifier:(int)identifier x:(float)x y:(float)y {
    MoxiAppViewController *previous = currentApp;
    currentApp = self;
    moxi_app_input(kind, identifier, x, y);
    currentApp = previous;
    [self.canvas setNeedsDisplay];
}

- (void)controlChanged:(UIControl *)sender {
    float value = [sender isKindOfClass:UISlider.class] ? ((UISlider *)sender).value : 0;
    [self sendInput:MOXI_APP_ACTION identifier:(int)sender.tag x:value y:0];
}

// Retaining native controls by app ID preserves tracking and VoiceOver focus.
- (UIView *)element:(int)identifier type:(Class)type {
    NSNumber *key = @(identifier);
    UIView *element = self.elements[key];
    if (![element isKindOfClass:type]) {
        [element removeFromSuperview];
        if (type == MoxiButton.class) {
            element = [MoxiButton buttonWithType:UIButtonTypeSystem];
        } else {
            element = [[type alloc] init];
        }
        element.tag = identifier;
        element.accessibilityIdentifier = [NSString stringWithFormat:@"moxi-%d", identifier];
        if ([element isKindOfClass:UIControl.class]) {
            UIControlEvents event = type == UISlider.class ? UIControlEventValueChanged : UIControlEventTouchUpInside;
            [(UIControl *)element addTarget:self action:@selector(controlChanged:) forControlEvents:event];
        }
        self.elements[key] = element;
        [self.viewport addSubview:element];
    }
    [self.visibleIDs addObject:key];
    return element;
}

- (void)dealloc {
    moxi_ios_host_destroy(_host);
}
@end

static UIColor *appColor(uint32_t rgba) {
    return [UIColor colorWithRed:(rgba >> 24) / 255.0
                           green:((rgba >> 16) & 255) / 255.0
                            blue:((rgba >> 8) & 255) / 255.0
                           alpha:(rgba & 255) / 255.0];
}

static void setFill(CGContextRef g, uint32_t rgba) {
    CGContextSetRGBFillColor(g, (rgba >> 24) / 255.0, ((rgba >> 16) & 255) / 255.0,
                             ((rgba >> 8) & 255) / 255.0, (rgba & 255) / 255.0);
}

void *moxi_host_app_state(void) { return [currentApp appState]; }

void moxi_host_begin(uint32_t background) {
    MoxiAppViewController *app = currentApp;
    [app.visibleIDs removeAllObjects];
    UIColor *color = appColor(background);
    if (![app.view.backgroundColor isEqual:color]) app.view.backgroundColor = color;
    CGContextRef g = UIGraphicsGetCurrentContext();
    setFill(g, background);
    CGContextFillRect(g, app.canvas.bounds);
}

void moxi_host_clip(float x, float y, float w, float h, float radius) {
    CGContextSaveGState(UIGraphicsGetCurrentContext());
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, w, h) cornerRadius:radius] addClip];
}

void moxi_host_pop_clip(void) {
    CGContextRestoreGState(UIGraphicsGetCurrentContext());
}

void moxi_host_rect(float x, float y, float w, float h, float radius, uint32_t rgba) {
    CGContextRef g = UIGraphicsGetCurrentContext();
    CGRect rect = CGRectMake(x, y, w, h);
    setFill(g, rgba);
    if (radius > 0) [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius] fill];
    else CGContextFillRect(g, rect);
}

void moxi_host_vertical_gradient(float x, float y, float w, float h,
                                  uint32_t top, uint32_t bottom) {
    CGContextRef g = UIGraphicsGetCurrentContext();
    CGFloat components[] = {
        (top >> 24) / 255.0, ((top >> 16) & 255) / 255.0,
        ((top >> 8) & 255) / 255.0, (top & 255) / 255.0,
        (bottom >> 24) / 255.0, ((bottom >> 16) & 255) / 255.0,
        ((bottom >> 8) & 255) / 255.0, (bottom & 255) / 255.0,
    };
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGContextSaveGState(g);
    CGContextClipToRect(g, CGRectMake(x, y, w, h));
    CGContextDrawLinearGradient(g, gradient, CGPointMake(x, y), CGPointMake(x, y + h), 0);
    CGContextRestoreGState(g);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
}

void moxi_host_ellipse(float x, float y, float w, float h, uint32_t rgba) {
    CGContextRef g = UIGraphicsGetCurrentContext();
    setFill(g, rgba);
    CGContextFillEllipseInRect(g, CGRectMake(x, y, w, h));
}

static void setStroke(CGContextRef g, float width, uint32_t rgba) {
    CGContextSetRGBStrokeColor(g, (rgba >> 24) / 255.0, ((rgba >> 16) & 255) / 255.0,
                               ((rgba >> 8) & 255) / 255.0, (rgba & 255) / 255.0);
    CGContextSetLineWidth(g, width);
}

void moxi_host_stroke_ellipse(float x, float y, float w, float h, float width, uint32_t rgba) {
    CGContextRef g = UIGraphicsGetCurrentContext();
    setStroke(g, width, rgba);
    CGContextStrokeEllipseInRect(g, CGRectMake(x, y, w, h));
}

void moxi_host_line(float x1, float y1, float x2, float y2, float width, uint32_t rgba) {
    CGContextRef g = UIGraphicsGetCurrentContext();
    setStroke(g, width, rgba);
    CGContextSetLineCap(g, kCGLineCapRound);
    CGContextMoveToPoint(g, x1, y1);
    CGContextAddLineToPoint(g, x2, y2);
    CGContextStrokePath(g);
}

static UIFont *appFont(float size, int face, int weight) {
    BOOL bold = weight == MOXI_APP_WEIGHT_BOLD;
    UIFontWeight w = bold ? UIFontWeightBold : UIFontWeightRegular;
    if (face == MOXI_APP_FONT_SERIF) return [UIFont fontWithName:bold ? @"Georgia-Bold" : @"Georgia" size:size];
    if (face == MOXI_APP_FONT_MONOSPACE) return [UIFont monospacedSystemFontOfSize:size weight:w];
    return [UIFont systemFontOfSize:size weight:w];
}

void moxi_host_text(int32_t identifier, float x, float y, float w, float h,
                    const char *text, float size, int32_t face, int32_t weight,
                    int32_t align, uint32_t rgba) {
    NSString *string = [NSString stringWithUTF8String:text];
    CGRect frame = CGRectMake(x, y, w, h);
    NSTextAlignment alignment = align == MOXI_APP_ALIGN_RIGHT ? NSTextAlignmentRight :
                                align == MOXI_APP_ALIGN_CENTER ? NSTextAlignmentCenter : NSTextAlignmentLeft;
    UIFont *font = appFont(size, face, weight);
    UIColor *color = appColor(rgba);
    if (identifier == 0) {
        NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
        paragraph.alignment = alignment;
        [string drawInRect:frame withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:color,
                                                  NSParagraphStyleAttributeName:paragraph}];
        return;
    }
    UILabel *label = (UILabel *)[currentApp element:identifier type:UILabel.class];
    label.frame = frame;
    label.numberOfLines = 0;
    label.font = font;
    label.textAlignment = alignment;
    label.textColor = color;
    if (![label.text isEqualToString:string]) label.text = string;
}

void moxi_host_control(int32_t kind, int32_t identifier, float x, float y, float w, float h,
                       const char *label, const char *glyph, float radius, float value, float minimum, float maximum,
                       int32_t style, uint32_t fill, uint32_t foreground) {
    CGRect frame = CGRectMake(x, y, w, h);
    NSString *title = [NSString stringWithUTF8String:label];
    if (kind == MOXI_APP_CONTROL_SLIDER) {
        UISlider *slider = (UISlider *)[currentApp element:identifier type:UISlider.class];
        slider.frame = frame;
        slider.accessibilityLabel = title;
        slider.minimumTrackTintColor = appColor(fill);
        slider.maximumTrackTintColor = appColor(foreground);
        slider.minimumValue = minimum;
        slider.maximumValue = maximum;
        if (slider.value != value) slider.value = value;
    } else if (kind == MOXI_APP_CONTROL_BUTTON) {
        MoxiButton *button = (MoxiButton *)[currentApp element:identifier type:MoxiButton.class];
        button.frame = frame;
        UIButtonConfiguration *existing = button.configuration;
        NSString *symbol = glyph ? [NSString stringWithUTF8String:glyph] : nil;
        NSString *displayTitle = symbol.length ? [NSString stringWithFormat:@"%@  %@", symbol, title] : title;
        UIColor *bg = appColor(fill), *fg = appColor(foreground);
        if (existing == nil || button.appStyle != style ||
            existing.background.cornerRadius != radius || ![existing.title isEqualToString:displayTitle] ||
            ![existing.background.backgroundColor isEqual:bg] ||
            ![existing.baseForegroundColor isEqual:fg]) {
            UIButtonConfiguration *config = style == MOXI_APP_STYLE_PRIMARY ?
                UIButtonConfiguration.filledButtonConfiguration : UIButtonConfiguration.tintedButtonConfiguration;
            config.cornerStyle = UIButtonConfigurationCornerStyleFixed;
            config.background.cornerRadius = radius;
            config.background.backgroundColor = bg;
            config.title = displayTitle;
            config.baseBackgroundColor = bg;
            config.baseForegroundColor = fg;
            button.configuration = config;
            button.appStyle = style;
        }
        button.isAccessibilityElement = YES;
        button.accessibilityLabel = title;
        button.titleLabel.accessibilityElementsHidden = YES;
        button.titleLabel.isAccessibilityElement = NO;
    }
}

void moxi_host_end(void) {
    MoxiAppViewController *app = currentApp;
    if (app.visibleIDs.count == app.elements.count) return;
    for (NSNumber *key in app.elements.allKeys) {
        if ([app.visibleIDs containsObject:key]) continue;
        [app.elements[key] removeFromSuperview];
        [app.elements removeObjectForKey:key];
    }
}
