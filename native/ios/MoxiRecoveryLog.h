#import <Foundation/Foundation.h>
#import "../hosts/moxi_ink_quota.h"

// The presenter owns one log per open working document. Disk work runs on a
// serial queue. These methods and the refresh callback run on the main thread.
typedef NS_ENUM(int32_t, MoxiRecoveryStatus) {
    MoxiRecoveryReady = 0,
    MoxiRecoveryWaiting = -1,
    MoxiRecoveryReadOnly = -2,
    MoxiRecoveryFailed = -3,
    MoxiRecoveryNoSpace = -4,
    MoxiRecoverySaving = -5,
};

@class MoxiInkLibrarySession;
@interface MoxiRecoveryLog : NSObject
- (instancetype)initWithSession:(MoxiInkLibrarySession *)session limit:(uint64_t)limit refresh:(void (^)(void))refresh;
@property(nonatomic, readonly) BOOL canLeave;
// Main-thread snapshots; capacity is independent of replay/Saving status.
@property(nonatomic, readonly) MoxiInkQuota quota;
@property(nonatomic, readonly) uint64_t remainingBytes;
@property(nonatomic, readonly) MoxiInkCapacity capacity;
@property(nonatomic, readonly) MoxiInkAdmission lastAdmission;
- (MoxiInkAdmission)checkPayloadBytes:(uint64_t)bytes records:(uint32_t)records;
- (MoxiInkAdmission)admissionForLength:(int32_t)size headerBytes:(int32_t)header;
- (int32_t)nextSize;
- (BOOL)consume:(void *)destination length:(int32_t)size;
- (BOOL)append:(const void *)bytes length:(int32_t)size;
@end
