#import <UIKit/UIKit.h>
#import "MoxiRecoveryLog.h"

// One coordinator per vector window. The library retains the selected journal
// lock through the handoff to recovery, including when another window exists.
@interface MoxiDrawings : NSObject
- (instancetype)initWithOwner:(UIViewController *)owner limit:(uint64_t)limit restore:(BOOL)restore create:(BOOL)create
                      refresh:(void (^)(void))refresh
                        reset:(void (^)(void))reset;
@property(nonatomic, readonly) MoxiRecoveryLog *log;
@property(nonatomic, readonly) BOOL busy;
- (int32_t)nextSize;
- (void)saveCopyWithReader:(int32_t (^)(intptr_t, BOOL))reader;
- (void)chooseImageWithBudget:(intptr_t (^)(void))budget finish:(BOOL (^)(intptr_t, BOOL))finish;
- (void)showLibraryOrImport:(BOOL)importing;
@end
