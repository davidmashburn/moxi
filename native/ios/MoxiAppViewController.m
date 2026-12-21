#import "MoxiAppViewController.h"
#import "../hosts/moxi_app.h"
#import "../hosts/moxi_host.h"
#import "../hosts/moxi_ios_host.h"
#import "../math/math_scene_paint.h"
#import <math.h>
#import <QuartzCore/QuartzCore.h>

@class MoxiAppViewController;
static __weak MoxiAppViewController *currentApp;

@interface MoxiButton : UIButton
@property(nonatomic) int32_t appStyle;
@end
@implementation MoxiButton
- (MoxiAppViewController *)moxiAppController {
    for (UIResponder *r = self; r; r = r.nextResponder) {
        if ([r isKindOfClass:MoxiAppViewController.class]) return (MoxiAppViewController *)r;
    }
    return nil;
}
// XCTest and agent-device ref taps activate accessibility rather than always
// delivering UIControlEventTouchUpInside on configured system buttons.
- (BOOL)accessibilityActivate {
    MoxiAppViewController *controller = [self moxiAppController] ?: currentApp;
    if (controller) {
        [controller sendInput:MOXI_APP_ACTION identifier:(int)self.tag x:0 y:0];
        return YES;
    }
    return [super accessibilityActivate];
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
    UIGestureRecognizerDelegate, UIDocumentPickerDelegate> {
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
@property(nonatomic) CGFloat contentHeight;
@property(nonatomic, strong) NSData *pendingExportData;
@property(nonatomic, copy) NSString *pendingExportFilename;
@property(nonatomic, copy) NSString *pendingExportMIME;
@property(nonatomic, strong) NSURL *pendingExportTempURL;
@property(nonatomic) int32_t fileExportStatus;
@property(nonatomic) BOOL exportPickerVisible;
@property(nonatomic, strong) NSMapTable<UITouch *, NSNumber *> *touchPointers;
@property(nonatomic) int32_t nextTouchPointer;
@property(nonatomic) int32_t paintGesturePointerID;
// Retain scene bitmap bytes until the next frame; layer compositing may read them
// after Mojo returns from moxi_app_frame.
@property(nonatomic, strong) NSMutableArray<NSData *> *frameBitmapCopies;
@property(nonatomic, strong) CADisplayLink *canvasDisplayLink;
@property(nonatomic) CFTimeInterval pumpFrameTime;
@property(nonatomic) BOOL pumpingFrame;
@property(nonatomic, strong) UIPanGestureRecognizer *scenePanGesture;
@property(nonatomic) int32_t scenePanPointerID;
@property(nonatomic) int32_t moxiLastAppActionId;
@property(nonatomic) CFTimeInterval moxiLastAppActionTime;
- (void *)appState;
- (void)tickCanvas:(CADisplayLink *)link;
- (void)emitViewportTouch:(UITouch *)touch kind:(int)kind;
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

static void raiseVisibleHostControls(MoxiAppViewController *app);

static void forwardTouch(void *context, int kind, int pointer, float x, float y,
                         int buttons, int modifiers) {
    (void)buttons;
    (void)modifiers;
    MoxiAppViewController *controller = (__bridge MoxiAppViewController *)context;
    UIView *host = (__bridge UIView *)controller.host;
    CGPoint point = CGPointMake(x, y);
    if (host) {
        point = [controller.viewport convertPoint:point fromView:host];
    }
    [controller sendInput:kind identifier:pointer x:(float)point.x y:(float)point.y];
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
    if (self.controller.pumpingFrame) {
        [self.controller renderAtTime:self.controller.pumpFrameTime];
    } else {
        [self.controller render];
    }
}
@end

@implementation MoxiAppViewController
- (void *)appState { return _appState; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.elements = [NSMutableDictionary dictionary];
    self.visibleIDs = [NSMutableSet set];
    self.touchPointers = [NSMapTable strongToStrongObjectsMapTable];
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
    self.canvasDisplayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tickCanvas:)];
    [self.canvasDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    self.canvasDisplayLink.paused = YES;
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
    self.canvasDisplayLink.paused = !active;
    if (active) [self.canvas setNeedsDisplay];
}

- (void)tickCanvas:(CADisplayLink *)link {
    (void)link;
    self.canvas.layer.contents = nil;
    [self.canvas setNeedsDisplay];
}

- (void)pumpCanvasFrames:(int)count {
    CFTimeInterval now = self.lastFrame ? self.lastFrame : CACurrentMediaTime();
    CGSize size = self.canvas.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    CGFloat scale = self.canvas.contentScaleFactor;
    CGRect rect = CGRectMake(0, 0, size.width, size.height);
    self.pumpingFrame = YES;
    for (int frame = 0; frame < count; frame++) {
        now += 1.0 / 60.0;
        self.pumpFrameTime = now;
        UIGraphicsBeginImageContextWithOptions(size, NO, scale);
        CGContextRef context = UIGraphicsGetCurrentContext();
        UIGraphicsPushContext(context);
        [self.canvas drawRect:rect];
        UIGraphicsPopContext();
        UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        self.canvas.layer.contents = (__bridge id)image.CGImage;
    }
    self.pumpingFrame = NO;
    self.lastFrame = now;
    [self.canvas setNeedsDisplay];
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

- (void)emitViewportTouch:(UITouch *)touch kind:(int)kind {
    if (kind == MOXI_HOST_TOUCH_BEGIN) {
        self.nextTouchPointer = (self.nextTouchPointer % INT32_MAX) + 1;
        [self.touchPointers setObject:@(self.nextTouchPointer) forKey:touch];
    }
    NSNumber *pointerID = [self.touchPointers objectForKey:touch];
    if (!pointerID) return;
    CGPoint point = [touch locationInView:self.viewport];
    point.x += self.viewport.contentOffset.x;
    point.y += self.viewport.contentOffset.y;
    if (kind == MOXI_HOST_TOUCH_END || kind == MOXI_HOST_POINTER_CANCEL) {
        [self.touchPointers removeObjectForKey:touch];
    }
    [self sendInput:kind identifier:pointerID.intValue x:(float)point.x y:(float)point.y];
}

- (void)sendInput:(int)kind identifier:(int)identifier x:(float)x y:(float)y {
    if (kind == MOXI_APP_ACTION) {
        CFTimeInterval now = CACurrentMediaTime();
        if (identifier == self.moxiLastAppActionId &&
            now - self.moxiLastAppActionTime < 0.1) {
            return;
        }
        self.moxiLastAppActionId = identifier;
        self.moxiLastAppActionTime = now;
    }
    MoxiAppViewController *previous = currentApp;
    void *previousState = currentAppState;
    currentApp = self;
    currentAppState = _appState;
    moxi_app_input(kind, identifier, x, y);
    currentApp = previous;
    currentAppState = previousState;
    BOOL canvasCapturesPan = [self.viewport isKindOfClass:MoxiViewport.class] &&
        ((MoxiViewport *)self.viewport).canvasCapturesPan;
    self.canvas.layer.contents = nil;
    if (kind == MOXI_APP_ACTION ||
        (!canvasCapturesPan &&
         (kind == MOXI_HOST_TOUCH_END || kind == MOXI_HOST_POINTER_CANCEL))) {
        [self.canvas setNeedsDisplay];
        NSTimeInterval wait = 0.35;
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:wait];
        while ([deadline timeIntervalSinceNow] > 0) {
            [[NSRunLoop currentRunLoop] runMode:NSRunLoopCommonModes beforeDate:deadline];
        }
    } else {
        [self.canvas setNeedsDisplay];
    }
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
    point.x += self.viewport.contentOffset.x;
    point.y += self.viewport.contentOffset.y;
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

- (BOOL)deliverHostedControlAtViewportPoint:(CGPoint)point sendAction:(BOOL)sendAction {
    NSUInteger canvasIndex = [self.viewport.subviews indexOfObject:self.canvas];
    for (UIControl *element in self.elements.allValues) {
        if (![element isKindOfClass:UIControl.class] || element.hidden) continue;
        CGPoint local = [self.viewport convertPoint:point toView:element];
        if (![element pointInside:local withEvent:nil]) continue;
        NSUInteger controlIndex = [self.viewport.subviews indexOfObject:element];
        if (controlIndex != NSNotFound && canvasIndex != NSNotFound && controlIndex > canvasIndex) {
            if (sendAction) {
                [self sendInput:MOXI_APP_ACTION identifier:(int)element.tag x:0 y:0];
            }
            return YES;
        }
        if (sendAction) {
            [self sendInput:MOXI_APP_ACTION identifier:(int)element.tag x:0 y:0];
        }
        return YES;
    }
    return NO;
}

- (void)paintPointer:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan
        && recognizer.state != UIGestureRecognizerStateChanged
        && recognizer.state != UIGestureRecognizerStateEnded
        && recognizer.state != UIGestureRecognizerStateCancelled) {
        return;
    }
    CGPoint point = [recognizer locationInView:self.viewport];
    if ([self deliverHostedControlAtViewportPoint:point
                                      sendAction:recognizer.state == UIGestureRecognizerStateEnded]) {
        return;
    }
    point.x += self.viewport.contentOffset.x;
    point.y += self.viewport.contentOffset.y;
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
            UIControlEvents event = type == UISlider.class ? UIControlEventValueChanged : UIControlEventTouchUpInside;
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
    if (self.pendingExportTempURL == nil) return;
    [[NSFileManager defaultManager] removeItemAtURL:self.pendingExportTempURL error:NULL];
    self.pendingExportTempURL = nil;
}

- (void)beginPendingFileExportIfNeeded {
    if (self.exportPickerVisible || self.pendingExportData == nil ||
        self.fileExportStatus != MOXI_FILE_EXPORT_PENDING) {
        return;
    }
    NSString *name = self.pendingExportFilename.length ? self.pendingExportFilename : @"export.bin";
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    NSURL *url = [NSURL fileURLWithPath:path];
    NSError *error = nil;
    if (![self.pendingExportData writeToURL:url options:NSDataWritingAtomic error:&error]) {
        self.fileExportStatus = MOXI_FILE_EXPORT_FAILED;
        self.pendingExportData = nil;
        self.pendingExportFilename = nil;
        self.pendingExportMIME = nil;
        [self clearPendingExportTempFile];
        return;
    }
    self.pendingExportTempURL = url;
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

- (void)dealloc {
    [self.canvasDisplayLink invalidate];
    [self clearPendingExportTempFile];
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

void moxi_host_bitmap(const uint8_t *pixels, int32_t byte_count,
                      int32_t pixel_width, int32_t pixel_height,
                      float x, float y, float width, float height,
                      float opacity) {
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
    CGContextSetAlpha(g, fminf(1.f, fmaxf(0.f, opacity)));
    CGContextTranslateCTM(g, x, y);
    CGContextScaleCTM(g, scale_x, scale_y);
    CGContextTranslateCTM(g, 0, (CGFloat)pixel_height);
    CGContextScaleCTM(g, 1.0, -1.0);
    CGContextDrawImage(g, CGRectMake(0, 0, pixel_width, pixel_height), image);
    CGContextRestoreGState(g);
    CGImageRelease(image);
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
