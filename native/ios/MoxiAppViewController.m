#import "MoxiAppViewController.h"
#import "../hosts/moxi_app.h"
#import "../hosts/moxi_ios_host.h"

@interface MoxiButton : UIButton
@property(nonatomic) int32_t appStyle;
@end
@implementation MoxiButton
@end

@interface MoxiTextField : UITextField
@end
@implementation MoxiTextField
- (CGRect)textRectForBounds:(CGRect)bounds {
    return UIEdgeInsetsInsetRect(bounds, UIEdgeInsetsMake(0, 12, 0, 12));
}
- (CGRect)editingRectForBounds:(CGRect)bounds {
    return [self textRectForBounds:bounds];
}
@end

// A switch and its visible label share one action and accessibility target.
@interface MoxiSwitchRow : UIControl
@property(nonatomic, strong) UISwitch *toggle;
@property(nonatomic, strong) UILabel *caption;
@end

@implementation MoxiSwitchRow
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _toggle = [[UISwitch alloc] init];
        _caption = [[UILabel alloc] init];
        _caption.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _caption.adjustsFontSizeToFitWidth = YES;
        _caption.minimumScaleFactor = 0.8;
        _caption.isAccessibilityElement = NO;
        self.isAccessibilityElement = NO;
        [self addSubview:_caption];
        [self addSubview:_toggle];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = [self.toggle sizeThatFits:self.bounds.size];
    self.toggle.frame = CGRectMake(0, (self.bounds.size.height - size.height) / 2,
                                   size.width, size.height);
    CGFloat left = CGRectGetMaxX(self.toggle.frame) + 8;
    self.caption.frame = CGRectMake(left, 0, MAX(0, self.bounds.size.width - left),
                                     self.bounds.size.height);
}
@end

@interface MoxiCanvas : UIView
@property(nonatomic, weak) MoxiAppViewController *controller;
@end

@interface MoxiAppViewController () <UITextFieldDelegate, UIGestureRecognizerDelegate> {
    _Alignas(MOXI_APP_STATE_ALIGNMENT) unsigned char _appState[MOXI_APP_STATE_BYTES];
}
@property(nonatomic) void *host;
@property(nonatomic, strong) UIScrollView *viewport;
@property(nonatomic, strong) MoxiCanvas *canvas;
@property(nonatomic, weak) UITextField *focusedTextField;
@property(nonatomic) CGRect keyboardFrame;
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
// Keep the selected storage separate from the weak presenter. ARC clears weak
// references during deallocation, while Mojo still needs to destroy its value.
static void *currentAppState;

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
    self.viewport = [[UIScrollView alloc] init];
    self.viewport.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.viewport.bounces = NO;
    self.viewport.delaysContentTouches = NO;
    self.viewport.scrollEnabled = NO;
    [self.view addSubview:self.viewport];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
    UITapGestureRecognizer *dismissKeyboard = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(dismissKeyboard:)];
    dismissKeyboard.cancelsTouchesInView = NO;
    dismissKeyboard.delegate = self;
    [self.viewport addGestureRecognizer:dismissKeyboard];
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
    void *previousState = currentAppState;
    currentApp = self;
    currentAppState = _appState;
    moxi_app_reset();
    currentApp = previous;
    currentAppState = previousState;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    // The app receives top and bottom insets. Respect the cutout in landscape
    // by giving drawing, controls and touches the same horizontal safe bounds.
    self.viewport.frame = UIEdgeInsetsInsetRect(self.view.bounds, UIEdgeInsetsMake(0, safe.left, 0, safe.right));
    CGRect contentFrame = CGRectMake(0, 0, self.viewport.bounds.size.width, self.viewport.bounds.size.height);
    self.viewport.contentSize = contentFrame.size;
    self.canvas.frame = contentFrame;
    UIView *input = (__bridge UIView *)self.host;
    input.frame = contentFrame;
    [self updateKeyboardInsets];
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
    void *previousState = currentAppState;
    currentApp = self;
    currentAppState = _appState;
    BOOL animate = moxi_app_frame(size.width, size.height, safe.top, safe.bottom, elapsed) != 0;
    moxi_ios_host_set_animating(self.host, self.hostActive && animate);
    if (!animate) self.lastFrame = 0;
    currentApp = previous;
    currentAppState = previousState;
}

- (void)sendInput:(int)kind identifier:(int)identifier x:(float)x y:(float)y {
    MoxiAppViewController *previous = currentApp;
    void *previousState = currentAppState;
    currentApp = self;
    currentAppState = _appState;
    moxi_app_input(kind, identifier, x, y);
    currentApp = previous;
    currentAppState = previousState;
    [self.canvas setNeedsDisplay];
}

- (void)controlChanged:(UIControl *)sender {
    float value = [sender isKindOfClass:UISlider.class] ? ((UISlider *)sender).value : 0;
    if ([sender isKindOfClass:UISwitch.class]) value = ((UISwitch *)sender).on;
    if ([sender isKindOfClass:MoxiSwitchRow.class]) value = !((MoxiSwitchRow *)sender).toggle.on;
    [self sendInput:MOXI_APP_ACTION identifier:(int)sender.tag x:value y:0];
}

- (void)textChanged:(UITextField *)sender {
    MoxiAppViewController *previous = currentApp;
    void *previousState = currentAppState;
    currentApp = self;
    currentAppState = [self appState];
    moxi_app_text_input((int32_t)sender.tag, (sender.text ?: @"").UTF8String);
    currentAppState = previousState;
    currentApp = previous;
    [self.canvas setNeedsDisplay];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    self.focusedTextField = textField;
    [self updateKeyboardInsets];
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    if (self.focusedTextField == textField) self.focusedTextField = nil;
}

- (void)keyboardChanged:(NSNotification *)notification {
    self.keyboardFrame = [notification.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    NSTimeInterval duration = [notification.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{ [self updateKeyboardInsets]; }];
}

- (void)updateKeyboardInsets {
    UIWindow *window = self.view.window;
    CGRect keyboard = [window convertRect:self.keyboardFrame fromCoordinateSpace:window.screen.coordinateSpace];
    keyboard = [self.view convertRect:keyboard fromView:window];
    CGRect overlap = CGRectIntersection(self.viewport.frame, keyboard);
    CGFloat bottom = !CGRectIsNull(overlap) && CGRectGetMaxY(overlap) >= CGRectGetMaxY(self.viewport.frame) - 1
        ? CGRectGetHeight(overlap) : 0;
    self.viewport.contentInset = UIEdgeInsetsMake(0, 0, bottom, 0);
    self.viewport.verticalScrollIndicatorInsets = UIEdgeInsetsMake(0, 0, bottom, 0);
    self.viewport.scrollEnabled = bottom > 0;
    if (bottom > 0 && self.focusedTextField) {
        [self.viewport scrollRectToVisible:CGRectInset(self.focusedTextField.frame, 0, -12) animated:NO];
    } else if (bottom == 0) {
        self.viewport.contentOffset = CGPointZero;
    }
}

- (void)dismissKeyboard:(UITapGestureRecognizer *)recognizer {
    [self.viewport endEditing:YES];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    // Editing and other native controls keep their normal UIKit touch flow.
    for (UIView *view = touch.view; view && view != self.viewport; view = view.superview) {
        if ([view isKindOfClass:UIControl.class]) return NO;
    }
    return YES;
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
        if (type == MoxiSwitchRow.class) {
            MoxiSwitchRow *row = (MoxiSwitchRow *)element;
            row.toggle.tag = identifier;
            row.toggle.accessibilityIdentifier = element.accessibilityIdentifier;
            element.accessibilityIdentifier = nil;
            [row.toggle addTarget:self action:@selector(controlChanged:) forControlEvents:UIControlEventValueChanged];
        }
        if ([element isKindOfClass:MoxiTextField.class]) {
            MoxiTextField *field = (MoxiTextField *)element;
            field.delegate = self;
            field.returnKeyType = UIReturnKeyDone;
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            [field addTarget:self action:@selector(textChanged:) forControlEvents:UIControlEventEditingChanged];
        } else if ([element isKindOfClass:UIControl.class]) {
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
    void *previousState = currentAppState;
    currentAppState = _appState;
    moxi_app_destroy();
    currentAppState = previousState;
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

void *moxi_host_app_state(void) { return currentAppState; }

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

void moxi_host_text_field(int32_t identifier, float x, float y, float w, float h,
                          const char *value, const char *placeholder, const char *label,
                          float size, uint32_t fill, uint32_t foreground,
                          uint32_t border, float radius) {
    MoxiTextField *field = (MoxiTextField *)[currentApp element:identifier type:MoxiTextField.class];
    field.frame = CGRectMake(x, y, w, h);
    field.font = appFont(size, MOXI_APP_FONT_SYSTEM, MOXI_APP_WEIGHT_REGULAR);
    field.textColor = appColor(foreground);
    field.tintColor = appColor(foreground);
    field.backgroundColor = appColor(fill);
    field.layer.borderColor = appColor(border).CGColor;
    field.layer.borderWidth = 1;
    field.layer.cornerRadius = radius;
    field.attributedPlaceholder = [[NSAttributedString alloc]
        initWithString:[NSString stringWithUTF8String:placeholder]
        attributes:@{NSForegroundColorAttributeName: [field.textColor colorWithAlphaComponent:0.68]}];
    field.accessibilityLabel = [NSString stringWithUTF8String:label];
    field.isAccessibilityElement = YES;
    NSString *text = [NSString stringWithUTF8String:value];
    // Re-emission is normal during edits, layout and theme changes. Keep the
    // same native editor and do not disturb its caret or marked composition.
    if (!field.markedTextRange && ![field.text isEqualToString:text]) field.text = text;
}

void moxi_host_control(int32_t kind, int32_t identifier, float x, float y, float w, float h,
                       const char *label, const char *glyph, float radius, float value, float minimum, float maximum,
                       int32_t style, uint32_t fill, uint32_t foreground) {
    CGRect frame = CGRectMake(x, y, w, h);
    NSString *title = [NSString stringWithUTF8String:label];
    if (kind == MOXI_APP_CONTROL_SWITCH) {
        MoxiSwitchRow *row = (MoxiSwitchRow *)[currentApp element:identifier type:MoxiSwitchRow.class];
        row.frame = frame;
        row.caption.text = title;
        row.caption.textColor = appColor(foreground);
        row.toggle.accessibilityLabel = title;
        row.toggle.onTintColor = appColor(fill);
        if (row.toggle.on != (value != 0)) [row.toggle setOn:value != 0 animated:NO];
    } else if (kind == MOXI_APP_CONTROL_SLIDER) {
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

void moxi_host_control_state(int32_t identifier, int32_t enabled, int32_t selected) {
    UIControl *control = (UIControl *)currentApp.elements[@(identifier)];
    if (![control isKindOfClass:UIControl.class]) return;
    control.enabled = enabled != 0;
    if ([control isKindOfClass:MoxiSwitchRow.class]) {
        ((MoxiSwitchRow *)control).toggle.enabled = control.enabled;
        return;
    }
    UIAccessibilityTraits traits = control.accessibilityTraits;
    control.accessibilityTraits = selected ? traits | UIAccessibilityTraitSelected
                                           : traits & ~UIAccessibilityTraitSelected;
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
