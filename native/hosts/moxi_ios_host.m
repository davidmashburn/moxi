#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#include <math.h>

#include "moxi_ios_host.h"
#include "moxi_host.h"
#include "../math/math_scene_paint.h"

#define MOXI_IOS_MAX_ACCESSIBILITY_NODES 128
#define MOXI_MATH_SEMANTIC_ID_BASE 600000

#define MOXI_ROLE_BUTTON 2
#define MOXI_ROLE_TEXT_INPUT 3
#define MOXI_ROLE_CHECKBOX 6
#define MOXI_ROLE_PROGRESS_INDICATOR 7
#define MOXI_ROLE_SLIDER 8
#define MOXI_ROLE_SWITCH 9
#define MOXI_ROLE_RADIO 10
#define MOXI_ROLE_IMAGE 11
#define MOXI_ROLE_TEXT_AREA 12
#define MOXI_ROLE_COMBO_BOX 13
#define MOXI_ROLE_LIST 14
#define MOXI_ROLE_TABLE 15
#define MOXI_ROLE_TREE 16
#define MOXI_ROLE_MENU 17
#define MOXI_ROLE_DIALOG 18
#define MOXI_ROLE_TAB_GROUP 19
#define MOXI_ROLE_CANVAS 20

@interface MoxiIOSAccessibilityElement : UIAccessibilityElement
@property(nonatomic, assign) int moxiIdentifier;
@property(nonatomic, assign) int moxiParentIdentifier;
@property(nonatomic, assign) int moxiRole;
@property(nonatomic, copy) NSString *moxiLabel;
@property(nonatomic, copy) NSString *moxiValue;
@property(nonatomic, copy) NSString *moxiHint;
@property(nonatomic, assign) CGRect moxiBounds;
@property(nonatomic, assign) BOOL moxiEnabled;
@property(nonatomic, assign) BOOL moxiFocused;
@property(nonatomic, assign) BOOL moxiSelected;
@property(nonatomic, assign) BOOL moxiChecked;
@property(nonatomic, assign) BOOL moxiExpanded;
@property(nonatomic, assign) BOOL moxiHasValueRange;
@property(nonatomic, assign) float moxiValueMin;
@property(nonatomic, assign) float moxiValueMax;
@property(nonatomic, assign) float moxiValueNow;
@property(nonatomic, assign) int moxiActions;
@property(nonatomic, assign) MoxiHostCallbacks moxiCallbacks;
@property(nonatomic, assign) void *moxiCallbackContext;
@property(nonatomic, strong) NSMutableArray *moxiChildren;
@end

@interface MoxiIOSInkContact : NSObject
@property(nonatomic) MoxiInkSequence sequence;
@property(nonatomic) uint32_t pointerID;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *estimates;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *estimateOrder;
@end
@implementation MoxiIOSInkContact
@end

@interface MoxiIOSHostView : MTKView <MTKViewDelegate>
@property(nonatomic, assign) MoxiHostCallbacks callbacks;
@property(nonatomic, assign) void *callbackContext;
@property(nonatomic, strong) NSMapTable<UITouch *, NSNumber *> *pointerIDs;
@property(nonatomic) uint32_t nextPointerID;
@property(nonatomic) MoxiInkSampleFn inkCallback;
@property(nonatomic) void *inkContext;
@property(nonatomic) BOOL inkHighFrameRate;
@property(nonatomic) BOOL hostActive;
@property(nonatomic) BOOL hostAnimating;
@property(nonatomic, strong) NSMapTable<UITouch *, MoxiIOSInkContact *> *inkContacts;
@property(nonatomic, assign) CGSize lastReportedSize;
@property(nonatomic, assign) CGFloat lastReportedScale;
@property(nonatomic, strong) NSMutableArray *moxiAccessibilityElements;
@property(nonatomic, strong) NSMutableArray *moxiAccessibilityRootElements;
- (void)cancelPointers;
- (void)cancelInkContacts;
- (void)updateInkCadence;
- (void)rebuildAccessibilityElements;
- (void)syncAccessibilityFrames;
@end

@implementation MoxiIOSAccessibilityElement

- (UIAccessibilityTraits)accessibilityTraits {
    UIAccessibilityTraits traits = UIAccessibilityTraitNone;
    switch (self.moxiRole) {
        case MOXI_ROLE_BUTTON:
        case MOXI_ROLE_CHECKBOX:
        case MOXI_ROLE_SWITCH:
        case MOXI_ROLE_RADIO:
        case MOXI_ROLE_COMBO_BOX:
        case MOXI_ROLE_MENU:
        case MOXI_ROLE_DIALOG:
            traits |= UIAccessibilityTraitButton;
            break;
        case MOXI_ROLE_SLIDER:
            traits |= UIAccessibilityTraitAdjustable;
            break;
        case MOXI_ROLE_IMAGE:
            traits |= UIAccessibilityTraitImage;
            break;
        case MOXI_ROLE_PROGRESS_INDICATOR:
            traits |= UIAccessibilityTraitUpdatesFrequently;
            break;
        default:
            break;
    }
    if (self.moxiSelected || self.moxiChecked) {
        traits |= UIAccessibilityTraitSelected;
    }
    if (!self.moxiEnabled) {
        traits |= UIAccessibilityTraitNotEnabled;
    }
    return traits;
}

- (NSString *)accessibilityLabel {
    return self.moxiLabel == nil ? @"" : self.moxiLabel;
}

- (NSString *)accessibilityValue {
    if (self.moxiValue != nil && self.moxiValue.length > 0) {
        return self.moxiValue;
    }
    if (self.moxiHasValueRange) {
        return [NSString stringWithFormat:@"%.3g", self.moxiValueNow];
    }
    return nil;
}

- (NSString *)accessibilityHint {
    return self.moxiHint == nil || self.moxiHint.length == 0
        ? nil
        : self.moxiHint;
}

- (NSArray *)accessibilityElements {
    return self.moxiChildren == nil ? @[] : self.moxiChildren;
}

- (BOOL)moxiPerformAction:(int)action {
    if (!self.moxiEnabled || (self.moxiActions & action) == 0) {
        return NO;
    }
    if (self.moxiCallbacks.action != NULL) {
        self.moxiCallbacks.action(self.moxiCallbackContext, self.moxiIdentifier, action);
    }
    return YES;
}

- (BOOL)accessibilityActivate {
    return [self moxiPerformAction:MOXI_HOST_ACTION_PRESS];
}

- (void)accessibilityIncrement {
    (void)[self moxiPerformAction:MOXI_HOST_ACTION_INCREMENT];
}

- (void)accessibilityDecrement {
    (void)[self moxiPerformAction:MOXI_HOST_ACTION_DECREMENT];
}

- (BOOL)accessibilitySelect {
    return [self moxiPerformAction:MOXI_HOST_ACTION_SELECT];
}

- (BOOL)accessibilityExpand {
    return [self moxiPerformAction:MOXI_HOST_ACTION_EXPAND];
}

- (BOOL)accessibilityCollapse {
    return [self moxiPerformAction:MOXI_HOST_ACTION_COLLAPSE];
}

- (NSArray<UIAccessibilityCustomAction *> *)accessibilityCustomActions {
    NSMutableArray<UIAccessibilityCustomAction *> *actions = [NSMutableArray array];
    if ((self.moxiActions & MOXI_HOST_ACTION_SELECT) != 0) {
        [actions addObject:[[UIAccessibilityCustomAction alloc]
            initWithName:@"Select"
                  target:self
                selector:@selector(accessibilitySelect)]];
    }
    if ((self.moxiActions & MOXI_HOST_ACTION_EXPAND) != 0) {
        [actions addObject:[[UIAccessibilityCustomAction alloc]
            initWithName:@"Expand"
                  target:self
                selector:@selector(accessibilityExpand)]];
    }
    if ((self.moxiActions & MOXI_HOST_ACTION_COLLAPSE) != 0) {
        [actions addObject:[[UIAccessibilityCustomAction alloc]
            initWithName:@"Collapse"
                  target:self
                selector:@selector(accessibilityCollapse)]];
    }
    return actions.count ? actions : nil;
}

@end

/* A UIKit-owned MTKView is the smallest useful native iOS vertical slice:
 * UIKit owns lifecycle/input, MetalKit owns drawable acquisition, and Moxi
 * receives only normalized scalar callbacks. Scene encoding remains in the
 * shared renderer until an iOS Metal resource adapter is linked. */
@implementation MoxiIOSHostView

- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device {
    self = [super initWithFrame:frame device:device];
    if (self != nil) {
        self.pointerIDs = [NSMapTable strongToStrongObjectsMapTable];
        self.inkContacts = [NSMapTable strongToStrongObjectsMapTable];
        self.hostActive = YES;
        self.hostAnimating = YES;
        self.multipleTouchEnabled = YES;
        self.moxiAccessibilityElements = [[NSMutableArray alloc] initWithCapacity:
            MOXI_IOS_MAX_ACCESSIBILITY_NODES];
        self.moxiAccessibilityRootElements = [[NSMutableArray alloc] initWithCapacity:
            MOXI_IOS_MAX_ACCESSIBILITY_NODES];
    }
    return self;
}

- (BOOL)isAccessibilityElement {
    return NO;
}

- (NSArray *)accessibilityElements {
    return self.moxiAccessibilityRootElements == nil
        ? @[]
        : self.moxiAccessibilityRootElements;
}

- (NSInteger)accessibilityElementCount {
    return (NSInteger)self.accessibilityElements.count;
}

- (id)accessibilityElementAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.accessibilityElements.count) {
        return nil;
    }
    return self.accessibilityElements[(NSUInteger)index];
}

- (NSInteger)indexOfAccessibilityElement:(id)element {
    return [self.accessibilityElements indexOfObject:element];
}

- (void)syncAccessibilityFrames {
    for (id candidate in self.moxiAccessibilityElements) {
        if (![candidate isKindOfClass:[MoxiIOSAccessibilityElement class]]) {
            continue;
        }
        MoxiIOSAccessibilityElement *element = (MoxiIOSAccessibilityElement *)candidate;
        element.accessibilityFrame = [self convertRect:element.moxiBounds toView:nil];
    }
}

- (void)rebuildAccessibilityElements {
    [self.moxiAccessibilityRootElements removeAllObjects];
    for (id candidate in self.moxiAccessibilityElements) {
        if ([candidate isKindOfClass:[MoxiIOSAccessibilityElement class]]) {
            MoxiIOSAccessibilityElement *element = (MoxiIOSAccessibilityElement *)candidate;
            [element.moxiChildren removeAllObjects];
        }
    }
    for (id candidate in self.moxiAccessibilityElements) {
        if (![candidate isKindOfClass:[MoxiIOSAccessibilityElement class]]) {
            continue;
        }
        MoxiIOSAccessibilityElement *element = (MoxiIOSAccessibilityElement *)candidate;
        MoxiIOSAccessibilityElement *parent = nil;
        for (id possible in self.moxiAccessibilityElements) {
            if (![possible isKindOfClass:[MoxiIOSAccessibilityElement class]]) {
                continue;
            }
            MoxiIOSAccessibilityElement *possibleParent = (MoxiIOSAccessibilityElement *)possible;
            if (possibleParent.moxiIdentifier == element.moxiParentIdentifier) {
                parent = possibleParent;
                break;
            }
        }
        if (parent == nil || element.moxiParentIdentifier < 0) {
            [self.moxiAccessibilityRootElements addObject:element];
        } else {
            [parent.moxiChildren addObject:element];
        }
    }
    [self syncAccessibilityFrames];
    [self setNeedsLayout];
    UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, nil);
    for (id candidate in self.moxiAccessibilityElements) {
        if ([candidate isKindOfClass:[MoxiIOSAccessibilityElement class]]) {
            MoxiIOSAccessibilityElement *element = (MoxiIOSAccessibilityElement *)candidate;
            if (element.moxiFocused) {
                UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, element);
                break;
            }
        }
    }
}

- (BOOL)canBecomeFirstResponder { return YES; }

- (void)emitResizeIfNeeded {
    CGFloat scale = self.window.windowScene.screen.scale;
    if (scale <= 0.0) scale = self.traitCollection.displayScale;
    if (scale <= 0.0) scale = 1.0;
    CGSize size = self.bounds.size;
    if (CGSizeEqualToSize(size, self.lastReportedSize) && scale == self.lastReportedScale) return;
    self.lastReportedSize = size;
    self.lastReportedScale = scale;
    if (self.callbacks.resize != NULL) {
        self.callbacks.resize(self.callbackContext, (float)size.width, (float)size.height, (float)scale);
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self emitResizeIfNeeded];
    [self syncAccessibilityFrames];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) [self cancelInkContacts];
    if (self.inkCallback || self.inkHighFrameRate) [self updateInkCadence];
}

- (void)drawInMTKView:(MTKView *)view {
    (void)view;
    if (self.callbacks.frame != NULL) self.callbacks.frame(self.callbackContext);
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    (void)view;
    (void)size;
    [self emitResizeIfNeeded];
}

- (void)updateInkCadence {
    BOOL drawing = self.inkHighFrameRate && self.inkContacts.count > 0;
    NSInteger maximum = self.window.windowScene.screen.maximumFramesPerSecond;
    NSInteger requested = moxi_ink_requested_fps(self.inkHighFrameRate,
        (int)self.inkContacts.count, (int)maximum);
    if (self.preferredFramesPerSecond != requested) self.preferredFramesPerSecond = requested;
    self.paused = !self.hostActive || !(self.hostAnimating || drawing);
}

- (MoxiInkSample)inkSample:(UITouch *)touch contact:(MoxiIOSInkContact *)contact
                     phase:(uint32_t)phase sampleID:(uint64_t)sampleID predicted:(BOOL)predicted {
    CGPoint point = [touch locationInView:self];
    BOOL pressure = touch.maximumPossibleForce > 0;
    uint32_t flags = MOXI_INK_PENCIL | MOXI_INK_TILT;
    if (pressure) flags |= MOXI_INK_PRESSURE;
    if (predicted) flags |= MOXI_INK_PREDICTED;
    if (touch.estimatedProperties != 0) flags |= MOXI_INK_ESTIMATED;
    return (MoxiInkSample){
        .sample_id = sampleID, .timestamp = touch.timestamp,
        .pointer_id = contact.pointerID, .phase = phase,
        .x = (float)point.x, .y = (float)point.y,
        .pressure = pressure ? fminf(1, fmaxf(0, touch.force / touch.maximumPossibleForce)) : 1,
        .altitude = (float)touch.altitudeAngle,
        .azimuth = (float)[touch azimuthAngleInView:self], .flags = flags
    };
}

- (void)clearInkPredictions:(MoxiIOSInkContact *)contact {
    MoxiInkSample clear = {.pointer_id = contact.pointerID, .phase = MOXI_INK_PREDICTIONS_CLEAR};
    if (self.inkCallback) self.inkCallback(self.inkContext, &clear);
}

- (void)emitInkPoint:(UITouch *)touch contact:(MoxiIOSInkContact *)contact phase:(uint32_t)phase {
    MoxiInkSequence sequence = contact.sequence;
    uint64_t sampleID = 0;
    if (!moxi_ink_sequence_accept(&sequence, touch.timestamp, phase, &sampleID)) return;
    contact.sequence = sequence;
    NSNumber *estimate = touch.estimationUpdateIndex;
    if (estimate && touch.estimatedPropertiesExpectingUpdates != 0) {
        if (!contact.estimates[estimate]) [contact.estimateOrder addObject:estimate];
        contact.estimates[estimate] = @(sampleID);
        if (contact.estimateOrder.count > 128) {
            [contact.estimates removeObjectForKey:contact.estimateOrder.firstObject];
            [contact.estimateOrder removeObjectAtIndex:0];
        }
    }
    MoxiInkSample sample = [self inkSample:touch contact:contact phase:phase sampleID:sampleID predicted:NO];
    if (self.inkCallback) self.inkCallback(self.inkContext, &sample);
}

- (void)emitInkTouch:(UITouch *)touch kind:(int)kind event:(UIEvent *)event {
    MoxiIOSInkContact *contact = [self.inkContacts objectForKey:touch];
    if (kind == MOXI_HOST_TOUCH_BEGIN) {
        self.nextPointerID = (self.nextPointerID % INT32_MAX) + 1;
        contact = [MoxiIOSInkContact new];
        contact.pointerID = self.nextPointerID;
        contact.estimates = [NSMutableDictionary dictionary];
        contact.estimateOrder = [NSMutableArray array];
        [self.inkContacts setObject:contact forKey:touch];
        [self updateInkCadence];
    }
    if (!contact) return;
    [self clearInkPredictions:contact];
    if (kind == MOXI_HOST_POINTER_CANCEL) {
        MoxiInkSample sample = [self inkSample:touch contact:contact phase:MOXI_INK_CANCEL
                                     sampleID:contact.sequence.last_sample_id predicted:NO];
        if (self.inkCallback) self.inkCallback(self.inkContext, &sample);
    } else {
        NSArray<UITouch *> *actual = [event coalescedTouchesForTouch:touch];
        for (UITouch *point in actual) {
            [self emitInkPoint:point contact:contact
                phase:contact.sequence.last_sample_id ? MOXI_INK_UPDATE : MOXI_INK_BEGIN];
        }
        // Coalesced arrays may be absent, include the event touch, or end before it.
        [self emitInkPoint:touch contact:contact phase:kind == MOXI_HOST_TOUCH_END
            ? MOXI_INK_END : (contact.sequence.last_sample_id ? MOXI_INK_UPDATE : MOXI_INK_BEGIN)];
        if (kind != MOXI_HOST_TOUCH_END) {
            uint64_t predictionID = UINT64_C(1) << 63;
            for (UITouch *point in [event predictedTouchesForTouch:touch]) {
                if (point.timestamp <= contact.sequence.last_timestamp) continue;
                MoxiInkSample sample = [self inkSample:point contact:contact phase:MOXI_INK_UPDATE
                                             sampleID:++predictionID predicted:YES];
                if (self.inkCallback) self.inkCallback(self.inkContext, &sample);
            }
        }
    }
    if (kind == MOXI_HOST_TOUCH_END || kind == MOXI_HOST_POINTER_CANCEL) {
        [self.inkContacts removeObjectForKey:touch];
        [self updateInkCadence];
    }
}

- (void)touchesEstimatedPropertiesUpdated:(NSSet<UITouch *> *)touches {
    for (UITouch *touch in touches) {
        NSNumber *estimate = touch.estimationUpdateIndex;
        if (!estimate) continue;
        for (MoxiIOSInkContact *contact in self.inkContacts.objectEnumerator) {
            NSNumber *sampleID = contact.estimates[estimate];
            if (!sampleID) continue;
            [self clearInkPredictions:contact];
            MoxiInkSample sample = [self inkSample:touch contact:contact phase:MOXI_INK_ESTIMATE_UPDATE
                                         sampleID:sampleID.unsignedLongLongValue predicted:NO];
            if (self.inkCallback) self.inkCallback(self.inkContext, &sample);
            if (touch.estimatedPropertiesExpectingUpdates == 0) {
                [contact.estimates removeObjectForKey:estimate];
                [contact.estimateOrder removeObject:estimate];
            }
        }
    }
}

- (void)cancelInkContacts {
    for (UITouch *touch in self.inkContacts.keyEnumerator.allObjects) {
        [self emitInkTouch:touch kind:MOXI_HOST_POINTER_CANCEL event:nil];
    }
}

- (void)emitTouch:(UITouch *)touch kind:(int)kind event:(UIEvent *)event {
    if (self.inkCallback && touch.type == UITouchTypePencil) {
        [self emitInkTouch:touch kind:kind event:event];
        return;
    }
    if (self.callbacks.event == NULL) return;
    if (kind == MOXI_HOST_TOUCH_BEGIN) {
        self.nextPointerID = (self.nextPointerID % INT32_MAX) + 1;
        [self.pointerIDs setObject:@(self.nextPointerID) forKey:touch];
    }
    NSNumber *pointerID = [self.pointerIDs objectForKey:touch];
    if (!pointerID) return;
    CGPoint point = [touch locationInView:self];
    if (kind == MOXI_HOST_TOUCH_END || kind == MOXI_HOST_POINTER_CANCEL) {
        [self.pointerIDs removeObjectForKey:touch];
    }
    self.callbacks.event(self.callbackContext, kind, pointerID.intValue, (float)point.x, (float)point.y, 1, 0);
}

- (void)cancelPointers {
    [self cancelInkContacts];
    for (UITouch *touch in self.pointerIDs.keyEnumerator.allObjects) {
        [self emitTouch:touch kind:MOXI_HOST_POINTER_CANCEL event:nil];
    }
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) [self emitTouch:touch kind:MOXI_HOST_TOUCH_BEGIN event:event];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) [self emitTouch:touch kind:MOXI_HOST_TOUCH_UPDATE event:event];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) [self emitTouch:touch kind:MOXI_HOST_TOUCH_END event:event];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) [self emitTouch:touch kind:MOXI_HOST_POINTER_CANCEL event:event];
}

@end

void *moxi_ios_host_create(
    float width,
    float height,
    MoxiHostCallbacks callbacks,
    void *context
) {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (device == nil) return NULL;
    CGRect frame = CGRectMake(0.0, 0.0, width > 0.0f ? width : 1.0f, height > 0.0f ? height : 1.0f);
    MoxiIOSHostView *view = [[MoxiIOSHostView alloc] initWithFrame:frame device:device];
    if (view == nil) return NULL;
    view.callbacks = callbacks;
    view.callbackContext = context;
    view.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    view.clearColor = MTLClearColorMake(0.055, 0.067, 0.10, 1.0);
    view.delegate = view;
    view.paused = NO;
    view.enableSetNeedsDisplay = NO;
    view.preferredFramesPerSecond = 60;
    view.userInteractionEnabled = YES;
    [view becomeFirstResponder];
    [view emitResizeIfNeeded];
    return (__bridge_retained void *)view;
}

void moxi_ios_host_destroy(void *handle) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = CFBridgingRelease(handle);
    [view cancelInkContacts];
    view.inkCallback = NULL;
    view.inkContext = NULL;
    view.paused = YES;
    view.delegate = nil;
    view.callbacks = (MoxiHostCallbacks){0};
    view.callbackContext = NULL;
    [view.pointerIDs removeAllObjects];
    for (MoxiIOSAccessibilityElement *element in view.moxiAccessibilityElements) {
        if (![element isKindOfClass:MoxiIOSAccessibilityElement.class]) continue;
        element.moxiCallbacks = (MoxiHostCallbacks){0};
        element.moxiCallbackContext = NULL;
    }
}

void moxi_ios_host_set_active(void *handle, int active) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    view.hostActive = active != 0;
    if (!active) [view cancelPointers];
    view.paused = !active;
}

void moxi_ios_host_set_animating(void *handle, int animating) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    view.hostAnimating = animating != 0;
    if (view.inkCallback || view.inkHighFrameRate) [view updateInkCadence];
    else view.paused = !animating;
}

void moxi_ios_host_set_ink_callback(void *handle, MoxiInkSampleFn callback, void *context) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    if (view.inkCallback == callback && view.inkContext == context) return;
    [view cancelInkContacts];
    view.inkCallback = callback;
    view.inkContext = context;
    [view updateInkCadence];
}

void moxi_ios_host_set_ink_high_frame_rate(void *handle, int enabled) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    if (view.inkHighFrameRate == (enabled != 0)) return;
    view.inkHighFrameRate = enabled != 0;
    [view updateInkCadence];
}

void moxi_ios_host_request_frame(void *handle) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    [view draw];
}

void moxi_ios_host_resize(void *handle, float width, float height) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    CGRect frame = view.frame;
    frame.size = CGSizeMake(width > 0.0f ? width : 1.0f, height > 0.0f ? height : 1.0f);
    view.frame = frame;
    [view setNeedsLayout];
    [view layoutIfNeeded];
}

void moxi_ios_host_text(void *handle, const char *text, int start, int end) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    if (view.callbacks.text != NULL) view.callbacks.text(view.callbackContext, text, start, end);
}

void moxi_ios_host_composition(void *handle, const char *text, int start, int end) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    if (view.callbacks.composition != NULL) view.callbacks.composition(view.callbackContext, text, start, end);
}

static NSString *moxi_ios_accessibility_string(const char *value) {
    if (value == NULL) return @"";
    NSString *result = [NSString stringWithUTF8String:value];
    return result == nil ? @"" : result;
}

void moxi_ios_host_begin_accessibility(void *handle) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    // VoiceOver can retain nodes from the preceding tree. Revoke their actions
    // before replacing the tree or releasing the app's callback context.
    for (MoxiIOSAccessibilityElement *element in view.moxiAccessibilityElements) {
        if (![element isKindOfClass:MoxiIOSAccessibilityElement.class]) continue;
        element.moxiEnabled = NO;
        element.moxiCallbacks = (MoxiHostCallbacks){0};
        element.moxiCallbackContext = NULL;
    }
    [view.moxiAccessibilityElements removeAllObjects];
    [view.moxiAccessibilityRootElements removeAllObjects];
}

void moxi_ios_host_set_accessibility_node(
    void *handle,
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
    int actions
) {
    if (handle == NULL || index < 0 || index >= MOXI_IOS_MAX_ACCESSIBILITY_NODES) {
        return;
    }
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    while ((NSInteger)view.moxiAccessibilityElements.count <= index) {
        [view.moxiAccessibilityElements addObject:[NSNull null]];
    }
    id candidate = view.moxiAccessibilityElements[(NSUInteger)index];
    MoxiIOSAccessibilityElement *element = nil;
    if ([candidate isKindOfClass:[MoxiIOSAccessibilityElement class]]) {
        element = (MoxiIOSAccessibilityElement *)candidate;
    } else {
        element = [[MoxiIOSAccessibilityElement alloc]
            initWithAccessibilityContainer:view];
        view.moxiAccessibilityElements[(NSUInteger)index] = element;
    }
    element.moxiIdentifier = identifier;
    element.moxiParentIdentifier = parent_id;
    element.moxiRole = role;
    element.moxiLabel = moxi_ios_accessibility_string(label);
    element.moxiValue = moxi_ios_accessibility_string(value);
    element.moxiHint = moxi_ios_accessibility_string(hint);
    element.moxiBounds = CGRectMake(x, y, width, height);
    element.moxiEnabled = enabled != 0;
    element.moxiFocused = focused != 0;
    element.moxiSelected = selected != 0;
    element.moxiChecked = checked != 0;
    element.moxiExpanded = expanded != 0;
    element.moxiHasValueRange = has_value_range != 0;
    element.moxiValueMin = value_min;
    element.moxiValueMax = value_max;
    element.moxiValueNow = value_now;
    element.moxiActions = actions;
    element.moxiCallbacks = view.callbacks;
    element.moxiCallbackContext = view.callbackContext;
    element.moxiChildren = [[NSMutableArray alloc] init];
}

void moxi_ios_host_end_accessibility(void *handle) {
    if (handle == NULL) return;
    MoxiIOSHostView *view = (__bridge MoxiIOSHostView *)handle;
    uint32_t semantic_count = moxi_math_semantic_count();
    for (uint32_t semantic_index = 0; semantic_index < semantic_count; semantic_index++) {
        const char *label = "";
        const char *value = "";
        float x = 0.f, y = 0.f, w = 0.f, h = 0.f;
        moxi_math_semantic_rect(semantic_index, &label, &value, &x, &y, &w, &h);
        NSInteger index = (NSInteger)view.moxiAccessibilityElements.count;
        if (index < 0 || index >= MOXI_IOS_MAX_ACCESSIBILITY_NODES) break;
        moxi_ios_host_set_accessibility_node(
            handle, (int)index, MOXI_MATH_SEMANTIC_ID_BASE + (int)semantic_index, -1,
            MOXI_ROLE_BUTTON, label, value, "", x, y, w, h, 1, 0, 0, 0, 0, 0, 0.f, 0.f, 0.f,
            MOXI_HOST_ACTION_PRESS);
    }
    [view rebuildAccessibilityElements];
}

__attribute__((visibility("default")))
int moxi_ios_bundle_resource_path(const char *filename, char *out, int capacity) {
    if (filename == NULL || filename[0] == '\0' || out == NULL || capacity <= 0) return 0;
    @autoreleasepool {
        NSString *name = [NSString stringWithUTF8String:filename];
        if (name == nil) return 0;
        NSString *base = [name stringByDeletingPathExtension];
        NSString *ext = [name pathExtension];
        NSString *resolved = [[NSBundle mainBundle] pathForResource:base ofType:ext];
        if (resolved == nil) return 0;
        if (![resolved getCString:out maxLength:(NSUInteger)capacity encoding:NSUTF8StringEncoding]) return 0;
        return 1;
    }
}
