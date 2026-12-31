#import "MoxiAppViewController.h"
#import "MoxiDrawings.h"
#import "MoxiExportStream.h"
#import "MoxiInkCommands.h"
#import "MoxiRasterExport.h"
#import "../hosts/moxi_app.h"
#import "../hosts/moxi_host.h"
#import "../hosts/moxi_ios_host.h"
#import "../hosts/moxi_ink_cache.h"
#import "../math/math_scene_paint.h"
#import <math.h>
#import <QuartzCore/QuartzCore.h>

@class MoxiAppViewController;
static __weak MoxiAppViewController *currentApp;

@interface MoxiButton : UIButton
@property(nonatomic) int32_t appStyle;
@property(nonatomic, copy) NSString *appSymbol;
@end
@implementation MoxiButton
- (void)updateConfiguration {
    [super updateConfiguration];
    UIButtonConfiguration *config = self.configuration;
    if (!config) return;
    // The app supplies colors for its surface, which may differ from UIKit's
    // current appearance. Derive disabled text from that foreground as well.
    UIColor *foreground = config.baseForegroundColor;
    if (!self.enabled && foreground) {
        UIColor *disabledForeground = [foreground colorWithAlphaComponent:0.6];
        if (config.image) {
            config.imageColorTransformer = ^UIColor *(UIColor *color) { return disabledForeground; };
        }
        config.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(
            NSDictionary<NSAttributedStringKey, id> *attributes) {
            NSMutableDictionary *result = [attributes mutableCopy];
            result[NSForegroundColorAttributeName] = disabledForeground;
            return result;
        };
    } else {
        config.titleTextAttributesTransformer = nil;
        config.imageColorTransformer = nil;
    }
    self.configuration = config;
}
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

@interface MoxiTextView : UITextView
@end
@implementation MoxiTextView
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

@interface MoxiViewport : UIScrollView
@property(nonatomic, weak) UIView *canvasTouchView;
@property(nonatomic, weak) UIView *canvasPaintView;
@property(nonatomic) BOOL canvasCapturesPan;
@end

@implementation MoxiViewport
- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    if (view == self.canvasTouchView) return NO;
    if (view == self.canvasPaintView && self.canvasCapturesPan) return NO;
    return [super touchesShouldCancelInContentView:view];
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!self.canvasCapturesPan) return hit;
    UIView *metal = self.canvasTouchView;
    if (hit == self && metal) {
        CGPoint local = [metal convertPoint:point fromView:self];
        if ([metal pointInside:local withEvent:event]) {
            UIView *metalHit = [metal hitTest:local withEvent:event];
            if (metalHit) return metalHit;
        }
    }
    return hit;
}
@end

@interface MoxiCanvas : UIView
@property(nonatomic, weak) MoxiAppViewController *controller;
@end

@interface MoxiAppViewController () <UITextFieldDelegate, UITextViewDelegate,
    UIGestureRecognizerDelegate, UIDocumentPickerDelegate, MoxiInkCommandTarget> {
    _Alignas(MOXI_APP_STATE_ALIGNMENT) unsigned char _appState[MOXI_APP_STATE_BYTES];
    MoxiInkSurfaces _inkSurfaces;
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
@property(nonatomic) MoxiInkSampleFn inkCallback;
@property(nonatomic) void *inkContext;
@property(nonatomic, readonly) MoxiInkSurfaces *inkSurfaces;
@property(nonatomic) MoxiInkCache *openInkCache;
@property(nonatomic) BOOL trimAfterInk;
@property(nonatomic, strong) MoxiDrawings *drawings;
@property(nonatomic, strong) MoxiInkCommands *inkCommands;
@property(nonatomic) BOOL inkContextPushed;
@property(nonatomic) CGFloat contentHeight;
@property(nonatomic, strong) MoxiExportStream *svgStream;
@property(nonatomic, strong) MoxiRasterExport *rasterExport;
@property(nonatomic, strong) NSData *pendingExportData;
@property(nonatomic, copy) NSString *pendingExportFilename;
@property(nonatomic, copy) NSString *pendingExportMIME;
@property(nonatomic, strong) NSURL *pendingExportTempURL;
@property(nonatomic) int32_t fileExportStatus;
@property(nonatomic) BOOL exportPickerVisible;
@property(nonatomic) int32_t paintGesturePointerID;
// Retain scene bitmap bytes until the next frame; layer compositing may read them
// after Mojo returns from moxi_app_frame.
@property(nonatomic, strong) NSMutableArray<NSData *> *frameBitmapCopies;
@property(nonatomic, strong) UIPanGestureRecognizer *scenePanGesture;
@property(nonatomic) int32_t scenePanPointerID;
- (void *)appState;
- (void)beginPendingFileExportIfNeeded;
- (void)clearPendingExportTempFile;
- (void)render;
- (void)renderAtTime:(CFTimeInterval)now;
- (void)sendInput:(int)kind identifier:(int)identifier x:(float)x y:(float)y;
@end

// UIKit calls each app synchronously on the main thread. The installed context
// selects the window's state and presenters for exactly one call into Mojo.
// Keep the selected storage separate from the weak presenter. ARC clears weak
// references during deallocation, while Mojo still needs to destroy its value.
static void *currentAppState;

extern void moxi_app_ink_input(const MoxiInkSample *sample) __attribute__((weak_import));

static void forwardAppInk(void *context, const MoxiInkSample *sample) {
    (void)context;
    if (moxi_app_ink_input) moxi_app_ink_input(sample);
}

static void raiseVisibleHostControls(MoxiAppViewController *app);

static void forwardTouch(void *context, int kind, int pointer, float x, float y,
                         int buttons, int modifiers) {
    (void)buttons;
    (void)modifiers;
    MoxiAppViewController *controller = (__bridge MoxiAppViewController *)context;
    UIView *host = (__bridge UIView *)controller.host;
    if (controller.inkCommands && (kind == MOXI_HOST_TOUCH_BEGIN || kind == MOXI_HOST_POINTER_DOWN))
        [host becomeFirstResponder];
    CGPoint point = CGPointMake(x, y);
    if (host) {
        point = [controller.viewport convertPoint:point fromView:host];
    }
    [controller sendInput:kind identifier:pointer x:(float)point.x y:(float)point.y];
}

static void forwardInk(void *context, const MoxiInkSample *source) {
    __unsafe_unretained MoxiAppViewController *controller = (__bridge MoxiAppViewController *)context;
    if (!controller.inkCallback || controller.drawings.busy) return;
    MoxiInkSample sample = *source;
    if (sample.phase != MOXI_INK_PREDICTIONS_CLEAR) {
        UIView *host = (__bridge UIView *)controller.host;
        if (controller.inkCommands && sample.phase == MOXI_INK_BEGIN) [host becomeFirstResponder];
        CGPoint point = [controller.viewport convertPoint:CGPointMake(sample.x, sample.y) fromView:host];
        sample.x = (float)point.x;
        sample.y = (float)point.y;
    }
    MoxiAppViewController *previous = currentApp;
    void *previousState = currentAppState;
    currentApp = controller;
    currentAppState = [controller appState];
    controller.inkCallback(controller.inkContext, &sample);
    currentApp = previous;
    currentAppState = previousState;
    [controller.canvas setNeedsDisplay];
}

static void forwardAccessibilityAction(void *context, int target, int action) {
    MoxiAppViewController *controller = (__bridge MoxiAppViewController *)context;
    [controller sendInput:MOXI_APP_SEMANTIC_ACTION identifier:target x:(float)action y:0];
}

static void requestFrame(void *context) {
    MoxiAppViewController *controller = (__bridge MoxiAppViewController *)context;
    [controller.canvas setNeedsDisplay];
}

@implementation MoxiCanvas
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    // Paint-only surface: host controls and the metal touch view sit in sibling subviews.
    return nil;
}

- (void)drawRect:(CGRect)rect {
    [self.controller render];
}
@end

@implementation MoxiAppViewController

- (MoxiInkSurfaces *)inkSurfaces { return &_inkSurfaces; }
- (void *)appState { return _appState; }

- (NSArray<UIKeyCommand *> *)keyCommands {
    NSArray<UIKeyCommand *> *existing = [super keyCommands];
    return self.inkCommands ? [self.inkCommands commandsAppendingTo:existing] : existing;
}

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(moxiPerformInkCommand:))
        return !self.presentedViewController && [self.inkCommands canPerformCommand:sender];
    return [super canPerformAction:action withSender:sender];
}

- (void)moxiPerformInkCommand:(id)sender {
    if (!self.presentedViewController) [self.inkCommands performCommand:sender];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.elements = [NSMutableDictionary dictionary];
    self.visibleIDs = [NSMutableSet set];
    self.frameBitmapCopies = [NSMutableArray array];
    self.contentHeight = 0;
    self.fileExportStatus = MOXI_FILE_EXPORT_IDLE;
    self.viewport = [[MoxiViewport alloc] init];
    self.viewport.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.viewport.bounces = NO;
    self.viewport.delaysContentTouches = NO;
    self.viewport.canCancelContentTouches = NO;
    self.viewport.scrollEnabled = NO;
    [self.view addSubview:self.viewport];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
    UITapGestureRecognizer *dismissKeyboard = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(dismissKeyboard:)];
    dismissKeyboard.cancelsTouchesInView = NO;
    dismissKeyboard.delegate = self;
    [self.viewport addGestureRecognizer:dismissKeyboard];
    UILongPressGestureRecognizer *paintPointer = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(paintPointer:)];
    paintPointer.minimumPressDuration = 0;
    paintPointer.cancelsTouchesInView = NO;
    paintPointer.delegate = self;
    [self.viewport addGestureRecognizer:paintPointer];
    self.scenePanGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                   action:@selector(scenePan:)];
    self.scenePanGesture.cancelsTouchesInView = NO;
    self.scenePanGesture.delegate = self;
    self.scenePanGesture.enabled = NO;
    self.canvas = [[MoxiCanvas alloc] init];
    self.canvas.controller = self;
    // Let paintPointer and native controls receive touches; the canvas only paints.
    self.canvas.userInteractionEnabled = NO;
    self.canvas.contentMode = UIViewContentModeRedraw;
    self.host = moxi_ios_host_create(1, 1, (MoxiHostCallbacks){
        .event = forwardTouch,
        .frame = requestFrame,
        .action = forwardAccessibilityAction,
    }, (__bridge void *)self);
    UIView *input = (__bridge UIView *)self.host;
    if (input) {
        input.userInteractionEnabled = NO;
        [self.viewport addSubview:input];
        ((MoxiViewport *)self.viewport).canvasTouchView = input;
    }
    [self.viewport addSubview:self.canvas];
    ((MoxiViewport *)self.viewport).canvasPaintView = self.canvas;
    MoxiAppViewController *previous = currentApp;
    void *previousState = currentAppState;
    currentApp = self;
    currentAppState = _appState;
    moxi_app_reset();
    currentApp = previous;
    currentAppState = previousState;
    [self setHostActive:YES];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self setHostActive:YES];
    if (self.inkCommands && !self.focusedTextField) [(__bridge UIView *)self.host becomeFirstResponder];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    self.viewport.frame = UIEdgeInsetsInsetRect(self.view.bounds,
                                                UIEdgeInsetsMake(safe.top, safe.left, 0, safe.right));
    CGFloat width = self.viewport.bounds.size.width;
    CGFloat viewportHeight = self.viewport.bounds.size.height;
    CGFloat height = self.contentHeight > viewportHeight ? self.contentHeight : viewportHeight;
    CGRect contentFrame = CGRectMake(0, 0, width, height);
    self.viewport.contentSize = contentFrame.size;
    BOOL canvasCapturesPan = [self.viewport isKindOfClass:MoxiViewport.class] &&
        ((MoxiViewport *)self.viewport).canvasCapturesPan;
    if (canvasCapturesPan) {
        self.viewport.scrollEnabled = NO;
        self.viewport.canCancelContentTouches = NO;
    } else {
        self.viewport.scrollEnabled = height > viewportHeight + 1.0;
        self.viewport.canCancelContentTouches = self.viewport.scrollEnabled;
    }
    self.viewport.delaysContentTouches = NO;
    self.canvas.frame = contentFrame;
    UIView *input = (__bridge UIView *)self.host;
    input.frame = contentFrame;
    if (canvasCapturesPan) {
        [self.viewport insertSubview:self.canvas aboveSubview:input];
        [self.viewport insertSubview:input aboveSubview:self.canvas];
    } else {
        [self.viewport insertSubview:self.canvas aboveSubview:input];
    }
    raiseVisibleHostControls(self);
    [self updateKeyboardInsets];
    [self.canvas setNeedsDisplay];
}

- (void)setHostActive:(BOOL)active {
    self.lastFrame = 0;
    _hostActive = active;
    moxi_ios_host_set_active(self.host, active);
    if (active) [self.canvas setNeedsDisplay];
}

- (void)renderAtTime:(CFTimeInterval)now {
    float elapsed = self.lastFrame ? (float)(now - self.lastFrame) : 0;
    self.lastFrame = now;
    CGSize viewport = self.viewport.bounds.size;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    MoxiAppViewController *previous = currentApp;
    void *previousState = currentAppState;
    currentApp = self;
    currentAppState = _appState;
    BOOL animate = moxi_app_frame(viewport.width, viewport.height, 0, safe.bottom, elapsed) != 0;
    CGFloat viewport_h = self.viewport.bounds.size.height;
    CGFloat expected_height = self.contentHeight > viewport_h ? self.contentHeight : viewport_h;
    CGFloat painted_height = self.canvas.bounds.size.height;
    if (fabs(expected_height - painted_height) > 1.0) {
        [self.view setNeedsLayout];
    }
    moxi_ios_host_set_animating(self.host, self.hostActive && animate);
    if (!animate) self.lastFrame = 0;
    currentApp = previous;
    currentAppState = previousState;
}

- (void)render {
    [self renderAtTime:CACurrentMediaTime()];
}

- (void)sendInput:(int)kind identifier:(int)identifier x:(float)x y:(float)y {
    if (self.drawings.busy) return;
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
    if ([sender isKindOfClass:UIColorWell.class]) {
        UIColor *selected = ((UIColorWell *)sender).selectedColor;
        CGFloat r, g, b;
        if (![selected getRed:&r green:&g blue:&b alpha:NULL]) return;
        // Limit extended sRGB to the drawing format's opaque 8-bit channels.
        unsigned red = (unsigned)lround(fmin(1, fmax(0, r)) * 255);
        unsigned green = (unsigned)lround(fmin(1, fmax(0, g)) * 255);
        unsigned blue = (unsigned)lround(fmin(1, fmax(0, b)) * 255);
        value = (float)((red << 16) | (green << 8) | blue);
    }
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

- (void)textViewChanged:(UITextView *)sender {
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
    [self.canvas setNeedsDisplay];
}

- (void)updateKeyboardInsets {
    UIWindow *window = self.view.window;
    CGRect keyboard = [window convertRect:self.keyboardFrame fromCoordinateSpace:window.screen.coordinateSpace];
    keyboard = [self.view convertRect:keyboard fromView:window];
    CGRect overlap = CGRectIntersection(self.viewport.frame, keyboard);
    CGFloat bottom = !CGRectIsNull(overlap) && CGRectGetMaxY(overlap) >= CGRectGetMaxY(self.viewport.frame) - 1
        ? CGRectGetHeight(overlap) : 0;
    BOOL canvasCapturesPan = [self.viewport isKindOfClass:MoxiViewport.class] &&
        ((MoxiViewport *)self.viewport).canvasCapturesPan;
    if (!canvasCapturesPan) {
        bottom = MAX(bottom, self.view.safeAreaInsets.bottom);
    }
    self.viewport.contentInset = UIEdgeInsetsMake(0, 0, bottom, 0);
    self.viewport.verticalScrollIndicatorInsets = UIEdgeInsetsMake(0, 0, bottom, 0);
    if (canvasCapturesPan) {
        self.viewport.scrollEnabled = NO;
        self.viewport.canCancelContentTouches = NO;
    } else {
        self.viewport.scrollEnabled =
            self.contentHeight > self.viewport.bounds.size.height + 1.0 || bottom > 0;
        self.viewport.canCancelContentTouches = self.viewport.scrollEnabled;
    }
    self.viewport.delaysContentTouches = NO;
    if (bottom > 0 && self.focusedTextField) {
        [self.viewport scrollRectToVisible:CGRectInset(self.focusedTextField.frame, 0, -12) animated:NO];
    }
}

- (void)dismissKeyboard:(UITapGestureRecognizer *)recognizer {
    [self.viewport endEditing:YES];
}

- (void)scenePan:(UIPanGestureRecognizer *)recognizer {
    if (![self.viewport isKindOfClass:MoxiViewport.class] ||
        !((MoxiViewport *)self.viewport).canvasCapturesPan) {
        return;
    }
    CGPoint point = [recognizer locationInView:self.viewport];
    if (recognizer.view != self.viewport && recognizer.view) {
        point = [recognizer locationInView:recognizer.view];
        point = [self.viewport convertPoint:point fromView:recognizer.view];
    }
    int kind = 0;
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.scenePanPointerID = (self.scenePanPointerID % INT32_MAX) + 1;
        kind = MOXI_HOST_TOUCH_BEGIN;
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        kind = MOXI_HOST_TOUCH_UPDATE;
    } else if (recognizer.state == UIGestureRecognizerStateEnded) {
        kind = MOXI_HOST_TOUCH_END;
    } else if (recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        kind = MOXI_HOST_POINTER_CANCEL;
    } else {
        return;
    }
    [self sendInput:kind identifier:self.scenePanPointerID x:(float)point.x y:(float)point.y];
}

- (void)paintPointer:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan
        && recognizer.state != UIGestureRecognizerStateChanged
        && recognizer.state != UIGestureRecognizerStateEnded
        && recognizer.state != UIGestureRecognizerStateCancelled) {
        return;
    }
    // UIScrollView bounds coordinates already include the content offset.
    CGPoint point = [recognizer locationInView:self.viewport];
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.paintGesturePointerID = (self.paintGesturePointerID % INT32_MAX) + 1;
        [self sendInput:MOXI_HOST_TOUCH_BEGIN identifier:self.paintGesturePointerID
                       x:(float)point.x y:(float)point.y];
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        [self sendInput:MOXI_HOST_TOUCH_UPDATE identifier:self.paintGesturePointerID
                       x:(float)point.x y:(float)point.y];
    } else if (recognizer.state == UIGestureRecognizerStateEnded) {
        [self sendInput:MOXI_HOST_TOUCH_END identifier:self.paintGesturePointerID
                       x:(float)point.x y:(float)point.y];
    } else {
        [self sendInput:MOXI_HOST_POINTER_CANCEL identifier:self.paintGesturePointerID
                       x:(float)point.x y:(float)point.y];
    }
}

- (void)textViewDidChange:(UITextView *)textView {
    [self textViewChanged:textView];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
    // Editing and other native controls keep their normal UIKit touch flow.
    for (UIView *view = touch.view; view && view != self.viewport; view = view.superview) {
        if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UITextView.class]) return NO;
    }
    MoxiViewport *viewport = (MoxiViewport *)self.viewport;
    if (viewport.canvasCapturesPan && viewport.canvasTouchView) {
        CGPoint local = [touch locationInView:viewport.canvasTouchView];
        if ([viewport.canvasTouchView pointInside:local withEvent:nil]) return NO;
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    if (recognizer.view != self.viewport || other.view != self.viewport) return NO;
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
        } else if ([element isKindOfClass:MoxiTextView.class]) {
            MoxiTextView *view = (MoxiTextView *)element;
            view.delegate = (id<UITextViewDelegate>)self;
            view.autocapitalizationType = UITextAutocapitalizationTypeNone;
            view.autocorrectionType = UITextAutocorrectionTypeNo;
        } else if ([element isKindOfClass:UIControl.class]) {
            UIControlEvents event = (type == UISlider.class || type == UIColorWell.class) ? UIControlEventValueChanged : UIControlEventTouchUpInside;
            [(UIControl *)element addTarget:self action:@selector(controlChanged:) forControlEvents:event];
        }
        self.elements[key] = element;
        [self.viewport addSubview:element];
    }
    element.hidden = NO;
    [self.visibleIDs addObject:key];
    return element;
}

- (void)clearPendingExportTempFile {
    if (self.rasterExport) {
        [self.rasterExport cancel];
        self.rasterExport = nil;
        self.pendingExportTempURL = nil;
        return;
    }
    if (self.svgStream) {
        self.svgStream = nil;
        self.pendingExportTempURL = nil;
        return;
    }
    if (self.pendingExportTempURL == nil) return;
    [[NSFileManager defaultManager] removeItemAtURL:self.pendingExportTempURL error:NULL];
    self.pendingExportTempURL = nil;
}

- (void)beginPendingFileExportIfNeeded {
    if (self.exportPickerVisible || self.fileExportStatus != MOXI_FILE_EXPORT_PENDING) return;
    NSURL *url = self.pendingExportTempURL;
    if (!url) {
        if (!self.pendingExportData) return;
        NSString *name = self.pendingExportFilename.length ? self.pendingExportFilename : @"export.bin";
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
        url = [NSURL fileURLWithPath:path];
        if (![self.pendingExportData writeToURL:url options:NSDataWritingAtomic error:nil]) {
            self.fileExportStatus = MOXI_FILE_EXPORT_FAILED;
            self.pendingExportData = nil;
            self.pendingExportFilename = nil;
            self.pendingExportMIME = nil;
            [self clearPendingExportTempFile];
            return;
        }
        self.pendingExportTempURL = url;
    }
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
    picker.delegate = self;
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    self.exportPickerVisible = YES;
    self.pendingExportData = nil;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    (void)controller;
    self.exportPickerVisible = NO;
    self.fileExportStatus = MOXI_FILE_EXPORT_CANCELLED;
    self.pendingExportFilename = nil;
    self.pendingExportMIME = nil;
    [self clearPendingExportTempFile];
    [self.canvas setNeedsDisplay];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    (void)urls;
    self.exportPickerVisible = NO;
    self.fileExportStatus = urls.count > 0 ? MOXI_FILE_EXPORT_SAVED : MOXI_FILE_EXPORT_CANCELLED;
    self.pendingExportFilename = nil;
    self.pendingExportMIME = nil;
    [self clearPendingExportTempFile];
    [self.canvas setNeedsDisplay];
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    if (self.openInkCache) self.trimAfterInk = YES;
    else moxi_ink_surfaces_pressure(&_inkSurfaces);
    // Avoid an immediate redraw that would allocate the discarded bitmaps.
    if (self.host && !self.drawings.busy && !currentApp) {
        void *previousState = currentAppState;
        currentApp = self;
        currentAppState = _appState;
        moxi_app_input(MOXI_APP_MEMORY_PRESSURE, 0, 0, 0);
        currentAppState = previousState;
        currentApp = nil;
    }
}

- (void)dealloc {
    moxi_ink_surfaces_destroy(&_inkSurfaces);
    [self clearPendingExportTempFile];
    // The app value is destroyed below; avoid reentering a deallocating presenter
    // when host destruction cancels its last active Pencil contact.
    _inkCallback = NULL;
    _inkContext = NULL;
    moxi_ios_host_destroy(_host);
    void *previousState = currentAppState;
    currentAppState = _appState;
    moxi_app_destroy();
    currentAppState = previousState;
}
@end

static void raiseVisibleHostControls(MoxiAppViewController *app) {
    if (!app) return;
    for (NSNumber *key in app.visibleIDs) {
        UIView *element = app.elements[key];
        if (element) [app.viewport bringSubviewToFront:element];
    }
}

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

CGContextRef moxi_host_paint_context(void) { return UIGraphicsGetCurrentContext(); }

void moxi_host_begin(uint32_t background) {
    moxi_math_semantics_reset();
    MoxiAppViewController *app = currentApp;
    if ([app.viewport isKindOfClass:MoxiViewport.class]) {
        ((MoxiViewport *)app.viewport).canvasCapturesPan = NO;
    }
    [app.frameBitmapCopies removeAllObjects];
    [app.visibleIDs removeAllObjects];
    for (UIView *element in app.elements.allValues) {
        if ([element isKindOfClass:UITextField.class] && ((UITextField *)element).isFirstResponder)
            continue;
        if ([element isKindOfClass:MoxiTextView.class] && ((UITextView *)element).isFirstResponder)
            continue;
        element.hidden = YES;
    }
    UIColor *color = appColor(background);
    if (![app.view.backgroundColor isEqual:color]) app.view.backgroundColor = color;
    CGContextRef g = UIGraphicsGetCurrentContext();
    if (g == NULL) return;
    CGRect canvas = app.canvas.bounds;
    setFill(g, background);
    CGContextFillRect(g, canvas);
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

static NSMutableData *moxi_premultiplied_bitmap_copy(const uint8_t *pixels, size_t byte_count) {
    NSMutableData *copy = [NSMutableData dataWithLength:byte_count];
    if (copy == nil) return nil;
    uint8_t *dest = (uint8_t *)copy.mutableBytes;
    for (size_t offset = 0; offset + 3 < byte_count; offset += 4) {
        uint8_t r = pixels[offset];
        uint8_t g = pixels[offset + 1];
        uint8_t b = pixels[offset + 2];
        uint8_t a = pixels[offset + 3];
        if (a == 255) {
            dest[offset] = r;
            dest[offset + 1] = g;
            dest[offset + 2] = b;
            dest[offset + 3] = a;
        } else if (a == 0) {
            dest[offset] = dest[offset + 1] = dest[offset + 2] = dest[offset + 3] = 0;
        } else {
            dest[offset] = (uint8_t)((unsigned)r * a / 255);
            dest[offset + 1] = (uint8_t)((unsigned)g * a / 255);
            dest[offset + 2] = (uint8_t)((unsigned)b * a / 255);
            dest[offset + 3] = a;
        }
    }
    return copy;
}

static void drawBitmap(const uint8_t *pixels, int32_t byte_count,
                       int32_t pixel_width, int32_t pixel_height,
                       CGFloat x, CGFloat y, CGFloat width, CGFloat height,
                       CGFloat opacity, BOOL tiled, BOOL replace) {
    if (pixels == NULL || pixel_width < 1 || pixel_height < 1 || width <= 0.f || height <= 0.f ||
        byte_count < pixel_width * pixel_height * 4)
        return;
    CGContextRef g = UIGraphicsGetCurrentContext();
    if (g == NULL) return;
    NSMutableData *pixel_copy = moxi_premultiplied_bitmap_copy(pixels, (size_t)byte_count);
    if (pixel_copy == nil || currentApp == nil) return;
    [currentApp.frameBitmapCopies addObject:pixel_copy];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixel_copy);
    CGImageRef image = CGImageCreate(
        pixel_width, pixel_height, 8, 32, pixel_width * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big, provider, NULL, false,
        kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if (image == NULL) return;
    CGFloat scale_x = width / (CGFloat)pixel_width;
    CGFloat scale_y = height / (CGFloat)pixel_height;
    CGContextSaveGState(g);
    if (tiled) {
        if (replace) CGContextSetBlendMode(g, kCGBlendModeCopy);
        CGContextSetShouldAntialias(g, false);
        CGContextSetInterpolationQuality(g, kCGInterpolationNone);
    }
    CGContextSetAlpha(g, fminf(1.f, fmaxf(0.f, opacity)));
    CGContextTranslateCTM(g, x, y);
    CGContextScaleCTM(g, scale_x, scale_y);
    CGContextTranslateCTM(g, 0, (CGFloat)pixel_height);
    CGContextScaleCTM(g, 1.0, -1.0);
    CGContextDrawImage(g, CGRectMake(0, 0, pixel_width, pixel_height), image);
    CGContextRestoreGState(g);
    CGImageRelease(image);
}

void moxi_host_bitmap_tile(const uint8_t *pixels, int32_t byte_count,
                           int32_t pixel_width, int32_t pixel_height,
                           float left, float top, float right, float bottom, int32_t replace) {
    drawBitmap(pixels, byte_count, pixel_width, pixel_height, left, top,
               (CGFloat)right-left, (CGFloat)bottom-top, 1, YES, replace != 0);
}

void moxi_host_bitmap(const uint8_t *pixels, int32_t byte_count,
                      int32_t pixel_width, int32_t pixel_height,
                      float x, float y, float width, float height,
                      float opacity) {
    drawBitmap(pixels, byte_count, pixel_width, pixel_height, x, y, width, height, opacity, NO, NO);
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
    label.lineBreakMode = NSLineBreakByWordWrapping;
    label.font = font;
    label.textAlignment = alignment;
    label.textColor = color;
    if (![label.text isEqualToString:string]) label.text = string;
}

void moxi_host_text_field(int32_t identifier, float x, float y, float w, float h,
                          const char *value, const char *placeholder, const char *label,
                          float size, uint32_t fill, uint32_t foreground,
                          uint32_t border, float radius, int32_t multiline) {
    Class type = multiline != 0 ? MoxiTextView.class : MoxiTextField.class;
    UIView *editor = [currentApp element:identifier type:type];
    editor.frame = CGRectMake(x, y, w, h);
    if (multiline != 0) {
        MoxiTextView *field = (MoxiTextView *)editor;
        field.font = appFont(size, MOXI_APP_FONT_SYSTEM, MOXI_APP_WEIGHT_REGULAR);
        field.textColor = appColor(foreground);
        field.tintColor = appColor(foreground);
        field.backgroundColor = appColor(fill);
        field.layer.borderColor = appColor(border).CGColor;
        field.layer.borderWidth = 1;
        field.layer.cornerRadius = radius;
        field.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
        field.accessibilityLabel = [NSString stringWithUTF8String:label];
        field.isAccessibilityElement = YES;
        NSString *text = [NSString stringWithUTF8String:value];
        if (![field.text isEqualToString:text]) field.text = text;
        return;
    }
    MoxiTextField *field = (MoxiTextField *)editor;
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

// Tool identifiers are portable. Unavailable artwork uses the control label.
static NSString *toolSymbol(NSString *token) {
    static NSDictionary<NSString *, NSString *> *symbols;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        symbols = @{
            @"tool:restore": @"arrow.down.right.and.arrow.up.left",
            @"tool:mirror-horizontally": @"arrow.left.and.right",
            @"tool:mirror-vertically": @"arrow.up.and.down",
            @"tool:expand": @"arrow.up.left.and.arrow.down.right",
            @"tool:undo": @"arrow.uturn.backward",
            @"tool:redo": @"arrow.uturn.forward",
            @"tool:constrain": @"aspectratio",
            @"tool:confirm": @"checkmark",
            @"tool:outline": @"circle.dashed",
            @"tool:filled": @"circle.fill",
            @"tool:documents": @"doc.badge.ellipsis",
            @"tool:erase": @"eraser",
            @"tool:sample-color": @"eyedropper",
            @"tool:free-select": @"lasso",
            @"tool:decrease": @"minus",
            @"tool:ellipse": @"oval",
            @"tool:fill": @"paintbrush.fill",
            @"tool:brush": @"paintbrush.pointed",
            @"tool:trace": @"pencil.and.outline",
            @"tool:pen": @"pencil.tip",
            @"tool:increase": @"plus",
            @"tool:insert": @"plus.circle",
            @"tool:duplicate": @"plus.square.on.square",
            @"tool:edit-nodes": @"point.topleft.down.curvedto.point.bottomright.up",
            @"tool:rectangle": @"rectangle",
            @"tool:box-select": @"rectangle.dashed",
            @"tool:rounded-rectangle": @"rectangle.roundedtop",
            @"tool:transform": @"rotate.3d",
            @"tool:rotate-left": @"rotate.left",
            @"tool:rotate-right": @"rotate.right",
            @"tool:target": @"scope",
            @"tool:layers": @"square.3.layers.3d",
            @"tool:shapes": @"square.on.circle",
            @"tool:star": @"star",
            @"tool:delete": @"trash",
            @"tool:cancel": @"xmark",
        };
    });
    return token.length ? symbols[token] : nil;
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
    } else if (kind == MOXI_APP_CONTROL_BUTTON && style == MOXI_APP_STYLE_COLOR_WELL) {
        UIColorWell *well = (UIColorWell *)[currentApp element:identifier type:UIColorWell.class];
        well.frame = frame;
        well.supportsAlpha = NO;
        well.title = title;
        well.accessibilityLabel = title;
        UIColor *ink = appColor(fill);
        if (![well.selectedColor isEqual:ink]) well.selectedColor = ink;
    } else if (kind == MOXI_APP_CONTROL_BUTTON) {
        MoxiButton *button = (MoxiButton *)[currentApp element:identifier type:MoxiButton.class];
        button.frame = frame;
        UIButtonConfiguration *existing = button.configuration;
        NSString *symbol = glyph ? [NSString stringWithUTF8String:glyph] : nil;
        BOOL swatch = style == MOXI_APP_STYLE_SWATCH;
        // A tool can request a native symbol while retaining its spoken label.
        BOOL tool = style == MOXI_APP_STYLE_TOOL;
        NSString *icon = tool ? (toolSymbol(symbol) ?: @"") : @"";
        NSString *displayTitle = (swatch || icon.length) ? @"" : !tool && symbol.length ? [NSString stringWithFormat:@"%@  %@", symbol, title] : title;
        UIColor *bg = appColor(fill), *fg = appColor(foreground);
        if (existing == nil || button.appStyle != style || ![button.appSymbol isEqualToString:icon] ||
            existing.background.cornerRadius != radius || ![existing.title isEqualToString:displayTitle] ||
            ![existing.background.backgroundColor isEqual:bg] ||
            ![existing.baseForegroundColor isEqual:fg]) {
            UIButtonConfiguration *config = style == MOXI_APP_STYLE_PRIMARY || swatch ?
                UIButtonConfiguration.filledButtonConfiguration : UIButtonConfiguration.tintedButtonConfiguration;
            config.cornerStyle = UIButtonConfigurationCornerStyleFixed;
            config.background.cornerRadius = radius;
            config.background.backgroundColor = bg;
            if (swatch) {
                config.contentInsets = NSDirectionalEdgeInsetsZero;
                config.background.backgroundInsets = NSDirectionalEdgeInsetsMake(6, 6, 6, 6);
            }
            if (style == MOXI_APP_STYLE_TOOL) {
                config.contentInsets = NSDirectionalEdgeInsetsMake(0, 2, 0, 2);
                config.titleLineBreakMode = NSLineBreakByTruncatingTail;
                button.titleLabel.adjustsFontSizeToFitWidth = YES;
                button.titleLabel.minimumScaleFactor = 0.75;
            }
            if (icon.length) {
                config.image = [UIImage systemImageNamed:icon];
                if (!config.image) displayTitle = title;
            }
            button.appSymbol = icon;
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
    UIAccessibilityTraits traits = control.accessibilityTraits & ~UIAccessibilityTraitNotEnabled;
    if (!control.enabled) traits |= UIAccessibilityTraitNotEnabled;
    control.accessibilityTraits = selected ? traits | UIAccessibilityTraitSelected
                                           : traits & ~UIAccessibilityTraitSelected;
}

void moxi_host_set_canvas_captures_pan(int32_t enabled) {
    MoxiAppViewController *app = currentApp;
    if (!app || ![app.viewport isKindOfClass:MoxiViewport.class]) return;
    BOOL captures = enabled != 0;
    MoxiViewport *viewport = (MoxiViewport *)app.viewport;
    viewport.canvasCapturesPan = captures;
    UIView *touch = viewport.canvasTouchView;
    if (touch) {
        touch.userInteractionEnabled = captures;
        if (app.scenePanGesture.view != touch) {
            [app.scenePanGesture.view removeGestureRecognizer:app.scenePanGesture];
            [touch addGestureRecognizer:app.scenePanGesture];
        }
    }
    app.scenePanGesture.enabled = captures;
    if (captures) {
        viewport.scrollEnabled = NO;
        viewport.canCancelContentTouches = NO;
    } else {
        CGFloat viewportHeight = viewport.bounds.size.height;
        BOOL scroll = app.contentHeight > viewportHeight + 1.0;
        viewport.scrollEnabled = scroll;
        viewport.canCancelContentTouches = scroll;
    }
}

void moxi_host_set_ink_input(MoxiInkSampleFn callback, void *context) {
    MoxiAppViewController *app = currentApp;
    if (!app || (app.inkCallback == callback && app.inkContext == context)) return;
    // Cancel through the old recipient before replacing its context.
    moxi_ios_host_set_ink_callback(app.host, NULL, NULL);
    app.inkCallback = callback;
    app.inkContext = context;
    moxi_ios_host_set_ink_callback(app.host, callback ? forwardInk : NULL,
                                 callback ? (__bridge void *)app : NULL);
}

void moxi_host_set_ink_high_frame_rate(int enabled) {
    moxi_ios_host_set_ink_high_frame_rate(currentApp.host, enabled);
}

// The editable path and SVG projection both use round strokes. UIKit and
// bitmap contexts start with butt caps and miter joins unless configured.
static void configureInkStroke(CGContextRef context) {
    if (!context) return;
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
}

void moxi_host_enable_ink(int32_t enabled) {
    if (enabled) configureInkStroke(UIGraphicsGetCurrentContext());
    moxi_host_set_ink_input(enabled && moxi_app_ink_input ? forwardAppInk : NULL, NULL);
}

int32_t moxi_host_needs_shortcuts(void) {
    return currentApp && currentApp.host && !currentApp.inkCommands;
}

void moxi_host_shortcut(int32_t slot, int32_t key, int32_t modifiers, const char *title) {
    MoxiAppViewController *app = currentApp;
    if (!app || !app.host) return;
    if (!app.inkCommands) {
        __weak MoxiAppViewController *owner = app;
        UIView *host = (__bridge UIView *)app.host;
        app.inkCommands = [[MoxiInkCommands alloc] initWithCanvas:host handler:^(MoxiInkCommand key) {
            [owner sendInput:MOXI_APP_SHORTCUT identifier:key x:0 y:0];
        }];
    }
    if (title) [app.inkCommands addBinding:(MoxiInkBinding){key, modifiers, slot}
                                    title:[NSString stringWithUTF8String:title]];
}

void moxi_host_enable_shortcuts(uint32_t enabled) {
    MoxiAppViewController *app = currentApp;
    if (!app.inkCommands) return;
    if (app.inkCommands.enabledMask != enabled) {
        app.inkCommands.enabledMask = enabled;
        [UIMenuSystem.mainSystem setNeedsRevalidate];
    }
}

// Redirect portable drawing commands only during the missing committed range.
// The target keeps its outer page clip when the cached layer is composited.
static int64_t beginInkCache(uint64_t epoch, uint64_t count, MoxiInkSurface role) {
    MoxiAppViewController *app = currentApp;
    if (!app || app.openInkCache) return -1;
    CGSize size = app.viewport.bounds.size;
    MoxiInkCache *cache = moxi_ink_surface(app.inkSurfaces, role, size.width, size.height,
        app.canvas.contentScaleFactor, epoch);
    if (!cache) return -1;
    MoxiInkCacheUpdate update;
    MoxiInkCacheResult result = moxi_ink_cache_begin(cache, UIGraphicsGetCurrentContext(),
        size.width, size.height, app.canvas.contentScaleFactor, epoch, count, &update);
    if (result == MOXI_INK_CACHE_INVALID) return -1;
    if (result == MOXI_INK_CACHE_BYPASS) {
        moxi_ink_cache_end(cache);
        return -1;
    }
    app.openInkCache = cache;
    app.inkContextPushed = update.count && update.context != UIGraphicsGetCurrentContext();
    if (app.inkContextPushed) {
        configureInkStroke(update.context);
        UIGraphicsPushContext(update.context);
    }
    return (int64_t)(count - update.count);
}

static int32_t endInkCache(uint64_t completed) {
    MoxiAppViewController *app = currentApp;
    MoxiInkCache *cache = app.openInkCache;
    if (!cache) return 0;
    if (app.inkContextPushed) UIGraphicsPopContext();
    app.inkContextPushed = NO;
    MoxiInkCacheResult result = moxi_ink_cache_end_prefix(cache, completed);
    app.openInkCache = NULL;
    if (app.trimAfterInk) {
        app.trimAfterInk = NO;
        moxi_ink_surfaces_pressure(app.inkSurfaces);
    }
    return result != MOXI_INK_CACHE_INVALID;
}

int64_t moxi_host_begin_split_ink_layer(uint64_t epoch, uint64_t count) {
    return beginInkCache(epoch, count, MOXI_INK_SPLIT);
}

int32_t moxi_host_end_split_ink_layer(uint64_t completed) {
    return endInkCache(completed);
}

int64_t moxi_host_begin_upper_ink_layer(uint64_t epoch, uint64_t count) {
    return beginInkCache(epoch, count, MOXI_INK_OVERLAY);
}

int32_t moxi_host_end_upper_ink_layer(uint64_t completed) {
    return endInkCache(completed);
}

int64_t moxi_host_begin_ink_layer(uint64_t epoch, uint64_t count) {
    return beginInkCache(epoch, count, MOXI_INK_PRIMARY);
}

int32_t moxi_host_end_ink_layer(uint64_t completed) {
    return endInkCache(completed);
}

int32_t moxi_host_relabel_ink_layer(int32_t image, uint64_t epoch, uint64_t expected, uint64_t logical) {
    MoxiAppViewController *app = currentApp;
    if (!app || app.openInkCache || (image != MOXI_INK_PRIMARY && image != MOXI_INK_AUXILIARY)) return 0;
    return moxi_ink_cache_relabel(app.inkSurfaces->slots[image], epoch, expected, logical);
}

int64_t moxi_host_begin_active_ink_layer(uint64_t epoch, uint64_t count) {
    return beginInkCache(epoch, count, MOXI_INK_AUXILIARY);
}

int32_t moxi_host_end_active_ink_layer(uint64_t completed) {
    return endInkCache(completed);
}

void moxi_host_begin_ink_opacity(int32_t percent) {
    moxi_host_begin_ink_group(percent, kCGBlendModeNormal);
}

void moxi_host_begin_ink_group(int32_t percent, int32_t mode) {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    // The first 16 CGBlendMode values follow the portable order.
    if (mode >= kCGBlendModeNormal && mode <= kCGBlendModeLuminosity)
        CGContextSetBlendMode(context, (CGBlendMode)mode);
    CGContextSetAlpha(context, percent / 100.0);
    CGContextBeginTransparencyLayer(context, NULL);
}

void moxi_host_end_ink_opacity(void) {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextEndTransparencyLayer(context);
    CGContextRestoreGState(context);
}

void moxi_host_set_content_extent(float width, float height) {
    (void)width;
    MoxiAppViewController *app = currentApp;
    if (!app) return;
    if (fabs(app.contentHeight - height) > 1.0) {
        app.contentHeight = height;
        [app.view setNeedsLayout];
    } else {
        app.contentHeight = height;
    }
}

void moxi_host_end(void) {
    MoxiAppViewController *app = currentApp;
    if (app) {
        [app beginPendingFileExportIfNeeded];
    }
    if (!app) return;
    for (NSNumber *key in [app.elements.allKeys copy]) {
        if ([app.visibleIDs containsObject:key]) continue;
        [app.elements[key] removeFromSuperview];
        [app.elements removeObjectForKey:key];
    }
  UIView *input = (__bridge UIView *)app.host;
  if (input) [app.viewport sendSubviewToBack:input];
  if (input) [app.viewport insertSubview:app.canvas aboveSubview:input];
  raiseVisibleHostControls(app);
}

#ifndef MOXI_NO_DOCUMENT_SERVICES
int32_t moxi_host_png_begin(int32_t width, int32_t height) {
    MoxiAppViewController *app = currentApp;
    if (!app || app.fileExportStatus != MOXI_FILE_EXPORT_IDLE || app.exportPickerVisible ||
        app.rasterExport || width <= 0 || height <= 0) return 0;
    __weak MoxiAppViewController *weakApp = app;
    app.rasterExport = [[MoxiRasterExport alloc] initWithWidth:(uint32_t)width height:(uint32_t)height
        refresh:^(MoxiRasterExport *job, NSURL *file, BOOL failed) {
            MoxiAppViewController *owner = weakApp;
            if (!owner || owner.rasterExport != job) return;
            if (failed) {
                [job cancel];
                owner.rasterExport = nil;
                owner.fileExportStatus = MOXI_FILE_EXPORT_FAILED;
            } else if (file) {
                owner.pendingExportTempURL = file;
            }
            [owner.canvas setNeedsDisplay];
        }];
    if (!app.rasterExport) return 0;
    app.fileExportStatus = MOXI_FILE_EXPORT_PENDING;
    return 1;
}
int32_t moxi_host_png_acquire(int32_t expected_row) {
    MoxiRasterExport *job = currentApp.rasterExport;
    return job ? [job acquire:expected_row] : -1;
}
int32_t moxi_host_png_submit(void) { return [currentApp.rasterExport submit]; }
void moxi_host_png_cancel(void) {
    MoxiAppViewController *app = currentApp;
    if (!app.rasterExport || app.exportPickerVisible) return;
    [app.rasterExport cancel];
    app.rasterExport = nil;
    app.pendingExportTempURL = nil;
    app.fileExportStatus = MOXI_FILE_EXPORT_CANCELLED;
    [app.canvas setNeedsDisplay];
}

int32_t moxi_host_svg_begin(int32_t editable) {
    return moxi_host_document_begin(editable ? MOXI_DOCUMENT_EDITABLE_SVG : MOXI_DOCUMENT_SVG);
}

int32_t moxi_host_document_begin(int32_t format) {
    MoxiAppViewController *app = currentApp;
    if (!app || app.exportPickerVisible || app.svgStream ||
        app.fileExportStatus != MOXI_FILE_EXPORT_IDLE) return 0;
    __weak MoxiAppViewController *weakApp = app;
    app.svgStream = [[MoxiExportStream alloc] initFormat:format refresh:^{ [weakApp.canvas setNeedsDisplay]; }];
    if (!app.svgStream) return 0;
    app.fileExportStatus = MOXI_FILE_EXPORT_PENDING;
    return 1;
}

int32_t moxi_host_svg_ready(void) { return currentApp.svgStream.ready; }

intptr_t moxi_svg_sink_write(intptr_t context, const uint8_t *bytes, intptr_t count) {
    (void)context;
    return count > 0 && [currentApp.svgStream append:bytes length:(NSUInteger)count] ? count : -1;
}

void moxi_host_svg_finish(int32_t result) {
    __weak MoxiAppViewController *weakApp = currentApp;
    [currentApp.svgStream finish:result == MOXI_FILE_EXPORT_SAVED completion:^(NSURL *file) {
        MoxiAppViewController *app = weakApp;
        if (!app) return;
        if (file) {
            app.pendingExportTempURL = file;
        } else {
            app.svgStream = nil;
            app.fileExportStatus = result == MOXI_FILE_EXPORT_CANCELLED ?
                MOXI_FILE_EXPORT_CANCELLED : MOXI_FILE_EXPORT_FAILED;
        }
        [app.canvas setNeedsDisplay];
    }];
}

#endif

int32_t moxi_host_offer_file_export(const char *filename, const char *content_type,
                                    const char *bytes, int32_t byte_count) {
    if (!currentApp || filename == NULL || content_type == NULL || bytes == NULL ||
        byte_count < 0) {
        return -1;
    }
    if (currentApp.exportPickerVisible ||
        currentApp.fileExportStatus == MOXI_FILE_EXPORT_PENDING) {
        return -1;
    }
    if (byte_count == 0) return -1;
    NSData *payload = [NSData dataWithBytes:bytes length:(NSUInteger)byte_count];
    if (payload == nil) return -1;
    currentApp.pendingExportData = payload;
    currentApp.pendingExportFilename = [NSString stringWithUTF8String:filename];
    currentApp.pendingExportMIME = [NSString stringWithUTF8String:content_type];
    currentApp.fileExportStatus = MOXI_FILE_EXPORT_PENDING;
    return 0;
}

int32_t moxi_host_file_export_status(void) {
    return currentApp ? currentApp.fileExportStatus : MOXI_FILE_EXPORT_IDLE;
}

void moxi_host_ack_file_export(void) {
    if (!currentApp || currentApp.fileExportStatus == MOXI_FILE_EXPORT_PENDING) return;
    currentApp.fileExportStatus = MOXI_FILE_EXPORT_IDLE;
}

void moxi_host_test_cancel_next_file_export(void) {}

int32_t moxi_host_test_last_file_export(char *out, int32_t capacity) {
    (void)out;
    (void)capacity;
    return -1;
}

int moxi_host_test_file_export_offer_count(void) { return 0; }

void moxi_host_begin_accessibility(void) {
    if (!currentApp || !currentApp.host) return;
    moxi_ios_host_begin_accessibility(currentApp.host);
}

void moxi_host_set_accessibility_node(
    int index,
    int identifier,
    int parent_id,
    int role,
    const char *label,
    const char *value,
    const char *hint,
    float x,
    float y,
    float width,
    float height,
    int enabled,
    int focused,
    int selected,
    int checked,
    int expanded,
    int has_value_range,
    float value_min,
    float value_max,
    float value_now,
    int actions) {
    if (!currentApp || !currentApp.host) return;
    moxi_ios_host_set_accessibility_node(
        currentApp.host, index, identifier, parent_id, role, label, value, hint, x, y, width,
        height, enabled, focused, selected, checked, expanded, has_value_range, value_min,
        value_max, value_now, actions);
}

void moxi_host_end_accessibility(void) {
    if (!currentApp || !currentApp.host) return;
    moxi_ios_host_end_accessibility(currentApp.host);
}

#ifndef MOXI_NO_DOCUMENT_SERVICES
extern intptr_t moxi_app_image_budget(void) __attribute__((weak_import));
extern int32_t moxi_app_finish_image(intptr_t, int32_t) __attribute__((weak_import));
extern int32_t moxi_app_drawing_copy(intptr_t, int32_t) __attribute__((weak_import));

void moxi_host_drawings(int32_t action) {
    if (!currentApp || currentApp.fileExportStatus == MOXI_FILE_EXPORT_PENDING) return;
    if (action == MOXI_DRAWINGS_COPY) {
        __weak MoxiAppViewController *weakApp = currentApp;
        [currentApp.drawings saveCopyWithReader:^int32_t(intptr_t context, BOOL first) {
            MoxiAppViewController *owner = weakApp;
            if (!owner || !moxi_app_drawing_copy) return MOXI_COPY_FAILED;
            MoxiAppViewController *previous = currentApp;
            void *previousState = currentAppState;
            currentApp = owner;
            currentAppState = [owner appState];
            int32_t status = moxi_app_drawing_copy(context, first);
            currentApp = previous;
            currentAppState = previousState;
            return status;
        }];
    } else if (action == MOXI_DRAWINGS_PLACE && moxi_app_image_budget && moxi_app_finish_image) {
        __weak MoxiAppViewController *weakApp = currentApp;
        [currentApp.drawings chooseImageWithBudget:^intptr_t(void) {
            MoxiAppViewController *owner = weakApp;
            if (!owner) return 0;
            MoxiAppViewController *previous = currentApp;
            void *previousState = currentAppState;
            currentApp = owner;
            currentAppState = [owner appState];
            intptr_t budget = moxi_app_image_budget();
            currentApp = previous;
            currentAppState = previousState;
            return budget;
        } finish:^BOOL(intptr_t image, BOOL valid) {
            MoxiAppViewController *owner = weakApp;
            MoxiAppViewController *previous = currentApp;
            void *previousState = currentAppState;
            currentApp = owner;
            currentAppState = [owner appState];
            BOOL added = moxi_app_finish_image(image, valid && owner != nil) != 0;
            currentApp = previous;
            currentAppState = previousState;
            return added;
        }];
    } else if (action == MOXI_DRAWINGS_LIST || action == MOXI_DRAWINGS_IMPORT) {
        [currentApp.drawings showLibraryOrImport:action == MOXI_DRAWINGS_IMPORT];
    }
}

void moxi_host_open_library(int64_t limit, int32_t restore, int32_t create) {
    MoxiAppViewController *app = currentApp;
    if (!app || limit <= 0) return;
    if (!app.drawings) {
        __weak MoxiAppViewController *weakApp = app;
        app.drawings = [[MoxiDrawings alloc] initWithOwner:app limit:(uint64_t)limit
            restore:restore != 0 create:create != 0 refresh:^{
            [weakApp.canvas setNeedsDisplay];
        } reset:^{
            MoxiAppViewController *owner = weakApp;
            if (!owner) return;
            moxi_ink_surfaces_purge(owner.inkSurfaces);
            MoxiAppViewController *previous = currentApp;
            void *previousState = currentAppState;
            currentApp = owner;
            currentAppState = [owner appState];
            moxi_app_reset();
            currentApp = previous;
            currentAppState = previousState;
        }];
    }
}

int32_t moxi_host_recovery_next(void) {
    return currentApp.drawings ? [currentApp.drawings nextSize] : MoxiRecoveryFailed;
}
int32_t moxi_host_recovery_read(void *bytes, int32_t size) {
    return [currentApp.drawings.log consume:bytes length:size];
}
int32_t moxi_host_recovery_admit(int32_t size, int32_t header) {
    return [currentApp.drawings.log admissionForLength:size headerBytes:header];
}
int64_t moxi_host_recovery_remaining(void) {
    return (int64_t)currentApp.drawings.log.remainingBytes;
}
int32_t moxi_host_recovery_write(const void *bytes, int32_t size) {
    return [currentApp.drawings.log append:bytes length:size];
}
#endif
