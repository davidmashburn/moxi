#import <UIKit/UIKit.h>

@interface MoxiAppViewController : UIViewController
- (void)setHostActive:(BOOL)active;
- (void)sendInput:(int)kind identifier:(int)identifier x:(float)x y:(float)y;
@end
