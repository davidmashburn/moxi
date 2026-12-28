#import <UIKit/UIKit.h>

// One private staging directory per job. Keep alive through the picker.
// The callback receives nil while preparing, a URL on success, or failure.
@interface MoxiRasterExport : NSObject
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height
                      refresh:(void (^)(MoxiRasterExport *job, NSURL *file, BOOL failed))refresh;
- (int32_t)acquire:(int32_t)row;
- (BOOL)submit;
- (void)cancel;
@end
