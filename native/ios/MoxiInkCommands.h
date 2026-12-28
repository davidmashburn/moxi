#ifndef MOXI_UIKIT_INK_COMMANDS_H
#define MOXI_UIKIT_INK_COMMANDS_H
#import <UIKit/UIKit.h>
#include "../hosts/moxi_ink_commands.h"

NS_ASSUME_NONNULL_BEGIN
typedef void (^MoxiInkCommandHandler)(MoxiInkCommand command);
@protocol MoxiInkCommandTarget <NSObject>
- (void)moxiPerformInkCommand:(id)sender;
@end

/* Opt-in, main-thread ARC helper. It never changes focus or the responder
 * chain. Keep one per canvas/window; canvas is weak. Default enabledMask = 0.
 * The owner, already above the canvas in the responder chain, forwards:
 *
 * -keyCommands:
 *   return [ink commandsAppendingTo:[super keyCommands]];
 * -canPerformAction:withSender:
 *   if (action == @selector(moxiPerformInkCommand:))
 *       return [ink canPerformCommand:sender];
 *   return [super canPerformAction:action withSender:sender];
 * -moxiPerformInkCommand:(id)sender: [ink performCommand:sender];
 *
 * Declare that selector on the owner (or adopt MoxiInkCommandTarget). Focus canvas only in response to an
 * intentional canvas interaction; do not focus it each frame. Presenters,
 * text fields, or navigation may take focus normally. Set interactionActive
 * during Pencil, eraser, node, pan, pinch, and navigation transactions. Disable
 * the mask while a modal/export/other application state must block commands.
 * Handler maps semantic command to existing generic app input under the proper
 * window/app context; no movable Mojo state pointer is stored here. A retained
 * owner must use a weak capture in handler to avoid an ownership cycle.
 *
 * This route receives semantic invocations, with no key-up or repeat metadata.
 * It never maintains a held-tool mode. Tool selection should be idempotent;
 * undo/redo may repeat if UIKit invokes repeatedly. Toggle/export repeat policy
 * needs a UI check. For strict once-per-physical-press semantics use the raw C
 * latch instead, with pressesBegan/Ended/Cancelled and no duplicate keyCommands.
 * Requires iOS/Mac Catalyst 15 or later. System/focus commands retain priority
 * (including Tab when reserved by focus).
 */
API_AVAILABLE(ios(15.0), macCatalyst(15.0))
@interface MoxiInkCommands : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)initWithCanvas:(UIView *)canvas handler:(MoxiInkCommandHandler)handler;
- (void)addBinding:(MoxiInkBinding)binding title:(NSString *)title;
@property(nonatomic) uint32_t enabledMask;
@property(nonatomic) BOOL interactionActive;
- (NSArray<UIKeyCommand *> *)commandsAppendingTo:(nullable NSArray<UIKeyCommand *> *)existing;
- (BOOL)canPerformCommand:(nullable id)sender;
/* Revalidates focus, foreground, mask and gesture gate at execution time. */
- (BOOL)performCommand:(nullable id)sender;
@end
NS_ASSUME_NONNULL_END
#endif
