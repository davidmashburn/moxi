#include "vector_shortcuts.h"
#import "../native/ios/MoxiInkCommands.h"
#include <assert.h>
#include <stdio.h>

/* Headless message-level fakes: no UIWindow, UIView, UIApplication or app is
 * created. Real UIKit UIKeyCommand objects exercise encoding/copy/conflicts.
 * This does not exercise UIKit's event routing or a physical keyboard. */
@interface CommandTestScene : NSObject
@property(nonatomic) UISceneActivationState activationState;
@end
@implementation CommandTestScene @end
@interface CommandTestWindow : NSObject
@property(nonatomic, strong) CommandTestScene *windowScene;
@end
@implementation CommandTestWindow @end
@interface CommandTestCanvas : NSObject
@property(nonatomic, strong) CommandTestWindow *window;
@property(nonatomic) BOOL focused;
@property(nonatomic) BOOL text;
@end
@implementation CommandTestCanvas
- (BOOL)isFirstResponder { return self.focused; }
- (BOOL)conformsToProtocol:(Protocol *)protocol {
    return protocol == @protocol(UIKeyInput) ? self.text : [super conformsToProtocol:protocol];
}
@end

/* Compile-check the exact owner forwarding pattern against the actual SDK. */
@interface CommandTestOwner : UIViewController <MoxiInkCommandTarget>
@property(nonatomic, strong) MoxiInkCommands *ink;
@end
@implementation CommandTestOwner
- (NSArray<UIKeyCommand *> *)keyCommands { return [self.ink commandsAppendingTo:[super keyCommands]]; }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    if (action == @selector(moxiPerformInkCommand:)) return [self.ink canPerformCommand:sender];
    return [super canPerformAction:action withSender:sender];
}
- (void)moxiPerformInkCommand:(id)sender { [self.ink performCommand:sender]; }
@end

int main(void) {
    @autoreleasepool {
        assert(NSThread.isMainThread);
        CommandTestCanvas *canvas = [CommandTestCanvas new];
        __block unsigned delivered = 0;
        __block MoxiInkCommand last = MOXI_INK_COMMAND_NONE;
        MoxiInkCommands *ink = [[MoxiInkCommands alloc] initWithCanvas:(UIView *)canvas handler:^(MoxiInkCommand command) {
            ++delivered; last = command;
        }];
        assert(!ink.enabledMask && ![ink commandsAppendingTo:nil].count);
        for (int i = 1; i < MOXI_INK_COMMAND_COUNT; ++i)
            [ink addBinding:moxi_ink_command_binding(i) title:@"Test command"];
        ink.enabledMask = MOXI_INK_COMMAND_ALL;
        canvas.focused = YES;
        assert(![ink commandsAppendingTo:nil].count); /* Unattached window. */
        canvas.window = [CommandTestWindow new];
        assert(![ink commandsAppendingTo:nil].count); /* No scene. */
        canvas.window.windowScene = [CommandTestScene new];
        canvas.window.windowScene.activationState = UISceneActivationStateForegroundActive;
        NSArray<UIKeyCommand *> *commands = [ink commandsAppendingTo:nil];
        assert(commands.count == MOXI_INK_COMMAND_COUNT-1);
        assert([commands[MOXI_INK_COMMAND_DELETE-1].input isEqual:UIKeyInputDelete]);
        assert([commands[MOXI_INK_COMMAND_ESCAPE-1].input isEqual:UIKeyInputEscape]);
        for (NSUInteger i = 0; i < commands.count; ++i) {
            UIKeyCommand *key = commands[i];
            assert(!key.wantsPriorityOverSystemBehavior);
            assert([ink canPerformCommand:key]);
            assert([ink performCommand:[key copy]]);
            assert(last == (MoxiInkCommand)(i+1));
            ink.enabledMask = moxi_ink_command_mask((MoxiInkCommand)(i+1));
            assert([ink commandsAppendingTo:nil].count == 1);
            ink.enabledMask = MOXI_INK_COMMAND_ALL;
        }
        assert(delivered == MOXI_INK_COMMAND_COUNT-1);
        UIKeyCommand *stale = commands[0];
        canvas.text = YES; assert(![ink commandsAppendingTo:nil].count && ![ink performCommand:stale]);
        canvas.text = NO; canvas.focused = NO; assert(![ink performCommand:stale]);
        canvas.focused = YES; ink.interactionActive = YES; assert(![ink commandsAppendingTo:nil].count && ![ink performCommand:stale]);
        ink.interactionActive = NO;
        UISceneActivationState blocked[] = {UISceneActivationStateForegroundInactive, UISceneActivationStateBackground, UISceneActivationStateUnattached};
        for (unsigned i = 0; i < sizeof(blocked)/sizeof(blocked[0]); ++i) {
            canvas.window.windowScene.activationState = blocked[i];
            assert(![ink commandsAppendingTo:nil].count && ![ink performCommand:stale]);
        }
        canvas.window.windowScene.activationState = UISceneActivationStateForegroundActive;
        ink.enabledMask = 0; assert(![ink performCommand:stale]);
        ink.enabledMask = MOXI_INK_COMMAND_ALL;
        assert(delivered == MOXI_INK_COMMAND_COUNT-1);
        UIKeyCommand *legacy = [UIKeyCommand keyCommandWithInput:@"z" modifierFlags:UIKeyModifierCommand action:@selector(description)];
        NSArray *existing = @[legacy];
        NSArray *combined = [ink commandsAppendingTo:existing];
        assert(existing.count == 1 && combined.count == MOXI_INK_COMMAND_COUNT-1 && combined[0] == legacy);
        assert(![ink canPerformCommand:legacy]);
        UIKeyCommand *differentModifiers = [UIKeyCommand keyCommandWithInput:@"b" modifierFlags:UIKeyModifierCommand action:@selector(description)];
        assert([ink commandsAppendingTo:@[differentModifiers]].count == MOXI_INK_COMMAND_COUNT);
        MoxiInkCommands *other = [[MoxiInkCommands alloc] initWithCanvas:(UIView *)canvas handler:^(MoxiInkCommand command) { (void)command; assert(0); }];
        for (int i = 1; i < MOXI_INK_COMMAND_COUNT; ++i)
            [other addBinding:moxi_ink_command_binding(i) title:@"Test command"];
        other.enabledMask = MOXI_INK_COMMAND_ALL;
        assert(![other performCommand:stale]); /* Per-window token. */
        NSArray *ownedElsewhere = [other commandsAppendingTo:nil];
        assert([[ink commandsAppendingTo:ownedElsewhere] isEqualToArray:ownedElsewhere]);
        UIKeyCommand *wrongChord = [UIKeyCommand commandWithTitle:@"wrong" image:nil action:stale.action input:@"x" modifierFlags:stale.modifierFlags propertyList:stale.propertyList];
        assert(![ink performCommand:wrongChord] && ![ink performCommand:nil] && ![ink performCommand:@1]);
        NSArray *validPayload = stale.propertyList;
        NSArray *badPayloads = @[@[], @[@1, @1], @[validPayload[0], @0],
            @[validPayload[0], @(MOXI_INK_COMMAND_COUNT)], @[validPayload[0], @"1"], @1, @{}];
        for (id payload in badPayloads) {
            UIKeyCommand *bad = [UIKeyCommand commandWithTitle:@"bad" image:nil action:stale.action
                input:stale.input modifierFlags:stale.modifierFlags propertyList:payload];
            assert(![ink performCommand:bad]);
        }
        assert([ink performCommand:stale] && delivered == MOXI_INK_COMMAND_COUNT);
        assert([ink performCommand:stale] && delivered == MOXI_INK_COMMAND_COUNT+1); /* Semantic invocations, not a fabricated repeat filter. */
        canvas = nil;
        assert(![ink commandsAppendingTo:nil].count && ![ink performCommand:stale]);
        puts("PASS UIKit command encoding/copy, mask/focus/text/gesture/scene gates, stale/foreign senders and existing-chord preservation");
    }
    return 0;
}
