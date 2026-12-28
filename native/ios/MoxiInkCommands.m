#import "MoxiInkCommands.h"

@interface MoxiInkCommands ()
@property(nonatomic, weak) UIView *canvas;
@property(nonatomic, copy) MoxiInkCommandHandler handler;
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSArray<UIKeyCommand *> *commands;
@end

@implementation MoxiInkCommands
- (instancetype)initWithCanvas:(UIView *)canvas handler:(MoxiInkCommandHandler)handler {
    NSParameterAssert(canvas); NSParameterAssert(handler);
    self = [super init];
    if (self) {
        _canvas = canvas; _handler = [handler copy];
        _identifier = NSUUID.UUID.UUIDString;
        _commands = @[];
    }
    return self;
}
- (void)addBinding:(MoxiInkBinding)b title:(NSString *)title {
    if (b.command != (NSInteger)self.commands.count + 1 || !moxi_ink_command_mask(b.command) ||
        !b.key || b.key > 127 || !title.length ||
        (b.modifiers & ~(MOXI_INK_KEY_COMMAND | MOXI_INK_KEY_SHIFT))) return;
    unichar character = (unichar)b.key;
    NSString *input = [NSString stringWithCharacters:&character length:1];
    if (b.key == 27) input = UIKeyInputEscape;
    if (@available(iOS 15.0, *)) {
        if (b.key == 127) input = UIKeyInputDelete;
    }
    UIKeyModifierFlags modifiers = 0;
    if (b.modifiers & MOXI_INK_KEY_COMMAND) modifiers |= UIKeyModifierCommand;
    if (b.modifiers & MOXI_INK_KEY_SHIFT) modifiers |= UIKeyModifierShift;
    UIKeyCommand *key = [UIKeyCommand commandWithTitle:title image:nil
        action:@selector(moxiPerformInkCommand:) input:input modifierFlags:modifiers
        propertyList:@[self.identifier, @(b.command)]];
    key.discoverabilityTitle = key.title;
    if (@available(iOS 15.0, *)) key.wantsPriorityOverSystemBehavior = NO;
    self.commands = [self.commands arrayByAddingObject:key];
}
- (BOOL)allows:(MoxiInkCommand)command {
    NSAssert(NSThread.isMainThread, @"Ink commands are main-thread confined");
    UIView *canvas = self.canvas;
    BOOL text = [canvas conformsToProtocol:@protocol(UIKeyInput)];
    BOOL foreground = canvas.window.windowScene.activationState == UISceneActivationStateForegroundActive;
    /* A nil scene sends zero, which is also ForegroundActive. Require objects. */
    foreground = foreground && canvas.window != nil && canvas.window.windowScene != nil;
    return moxi_ink_command_allowed(command, self.enabledMask, canvas.isFirstResponder,
        text, self.interactionActive, foreground);
}
- (MoxiInkCommand)commandFromSender:(id)sender {
    if (![sender isKindOfClass:UIKeyCommand.class]) return MOXI_INK_COMMAND_NONE;
    UIKeyCommand *key = sender;
    if (key.action != @selector(moxiPerformInkCommand:)) return MOXI_INK_COMMAND_NONE;
    id payload = key.propertyList;
    if (![payload isKindOfClass:NSArray.class] || [payload count] != 2 ||
        ![payload[0] isEqual:self.identifier] || ![payload[1] isKindOfClass:NSNumber.class])
        return MOXI_INK_COMMAND_NONE;
    NSInteger value = [payload[1] integerValue];
    if (value <= MOXI_INK_COMMAND_NONE || value > (NSInteger)self.commands.count) return MOXI_INK_COMMAND_NONE;
    UIKeyCommand *original = self.commands[(NSUInteger)value - 1];
    if (![key.input isEqualToString:original.input] || key.modifierFlags != original.modifierFlags)
        return MOXI_INK_COMMAND_NONE;
    return (MoxiInkCommand)value;
}
- (BOOL)canPerformCommand:(id)sender {
    return [self allows:[self commandFromSender:sender]];
}
- (NSArray<UIKeyCommand *> *)commandsAppendingTo:(NSArray<UIKeyCommand *> *)existing {
    NSMutableArray<UIKeyCommand *> *result = existing ? [existing mutableCopy] : [NSMutableArray array];
    for (UIKeyCommand *key in self.commands) {
        if (![self canPerformCommand:key]) continue;
        BOOL conflict = NO;
        for (UIKeyCommand *other in result) {
            if (other.input && other.modifierFlags == key.modifierFlags &&
                [other.input caseInsensitiveCompare:key.input] == NSOrderedSame) {
                conflict = YES; break;
            }
        }
        if (!conflict) [result addObject:key];
    }
    return [result copy];
}
- (BOOL)performCommand:(id)sender {
    MoxiInkCommand command = [self commandFromSender:sender];
    if (![self allows:command]) return NO;
    MoxiInkCommandHandler handler = self.handler;
    handler(command);
    return YES;
}
@end
