#import <Foundation/Foundation.h>

// Main-thread producer, serial background file writer. Only a successful
// finish makes the URL available. Retain the owner until the picker returns.
@interface MoxiExportStream : NSObject
- (instancetype)initFormat:(int32_t)format refresh:(void (^)(void))refresh;
- (BOOL)ready;
- (BOOL)append:(const void *)bytes length:(NSUInteger)length;
- (void)finish:(BOOL)publish completion:(void (^)(NSURL *file))completion;
@end
