#ifndef MOXI_INK_RASTER_H
#define MOXI_INK_RASTER_H
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const MoxiInkRasterErrorDomain;
typedef NS_ENUM(NSInteger, MoxiInkRasterResult) {
    MoxiInkRasterAccepted = 0, MoxiInkRasterBusy = 1,
    MoxiInkRasterInvalid = 2, MoxiInkRasterCancelled = 3,
    MoxiInkRasterIO = 4, MoxiInkRasterLimit = 5,
    MoxiInkRasterMemory = 6, MoxiInkRasterStateError = 7
};
typedef NS_ENUM(NSInteger, MoxiInkRasterState) {
    MoxiInkRasterIdle = 0, MoxiInkRasterReady = 1,
    MoxiInkRasterAcquired = 2, MoxiInkRasterEncoding = 3,
    MoxiInkRasterFinished = 4, MoxiInkRasterStopped = 5,
    MoxiInkRasterFailed = 6
};
/* 24 bytes on 64-bit: borrowed context, then four uint32s. Full page-pixel
 * coordinates, y down. firstRow/count describe output rows, not local coords. */
typedef struct {
    CGContextRef _Nullable context;
    uint32_t firstRow, rowCount, width, height;
} MoxiInkRasterStrip;
typedef struct {
    uint64_t bufferBytes, peakBufferBytes, bytesWritten, rowsEncoded;
    uint32_t stripRows, width, height, state;
} MoxiInkRasterStats;
typedef void (^MoxiInkRasterCompletion)(MoxiInkRasterResult result,
    NSURL * _Nullable completedPNG, NSError * _Nullable error);

/* ARC, Foundation/CoreGraphics/zlib only, iOS15+/Catalyst/macOS.
 * Single-use job. Serialize begin/acquire/finish. An explicit dispatch handoff
 * from a setup worker to the main/callback queue is supported; one fixed thread
 * is not required. cancel is thread-safe AFTER begin returns. Never draw
 * through a context after finish/cancel. No producer context/payload is retained
 * by client callbacks. Exactly one callback per ACCEPTED finish, on callbackQueue.
 * Supply a serial callbackQueue. At most one pixel buffer and zero queued
 * strips. Buffer <=32MiB; <=256 output rows plus <=8 guard rows on either side.
 * Arbitrary CGContext transparency-group scratch is caller-controlled extra RAM.
 * Curves rasterized into clipped CG contexts can differ slightly from a full
 * bitmap at antialiased edges. The PNG preserves the produced strip pixels;
 * full-bitmap bit parity is not promised. Shadows/filters are not covered.
 */
@interface MoxiInkRaster : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (nullable instancetype)initWithDirectoryURL:(NSURL *)directory
    maxBufferBytes:(uint64_t)maxBufferBytes maxOutputBytes:(uint64_t)maxOutputBytes
    callbackQueue:(dispatch_queue_t)callbackQueue error:(NSError * _Nullable * _Nullable)error;
/* Width/height 1..32768, <=256M pixels. Configured output cap <=60MiB.
 * Supply a UNIQUE app-private local temp subdirectory for this job. Output is
 * Drawing.png, created exclusively, never overwriting an existing file.
 * Buffer must hold min(height,17) full RGBA rows. Begin performs allocation/file setup;
 * do it outside an input frame. Output remains private until final callback. */
- (BOOL)beginWithWidth:(uint32_t)width height:(uint32_t)height
    error:(NSError * _Nullable * _Nullable)error;
- (MoxiInkRasterResult)acquireStrip:(MoxiInkRasterStrip *)strip
    error:(NSError * _Nullable * _Nullable)error;
/* Release/pop all drawing contexts and close transparency groups first. Repaint
 * the complete ordered scene into each strip (or cull conservatively to
 * CGContextGetClipBoundingBox, which includes the guard rows). Do not translate
 * by firstRow or flip y again. CGContext data is borrowed until finish/cancel.
 * Last strip asynchronously finalizes PNG, fsyncs and closes before returning URL.
 * Until callback, acquire returns Busy; never block an input frame waiting.
 * On URL delivery caller owns the file and its later deletion; cancel thereafter
 * does not delete it. Compression uses Sub-filtered straight-alpha sRGB RGBA8. */
- (MoxiInkRasterResult)finishStripWithCompletion:(MoxiInkRasterCompletion)completion;
/* Before the final callback claims its result, cancel suppresses publication and attempts partial-file removal
 * output after encoder retirement. An acquired context remains allocated until
 * job release, so stop drawing and release the cancelled job. Pending callbacks
 * still arrive once, with Cancelled after private I/O retirement; do not use
 * their obsolete app state. Cancellation racing a claimed final callback may
 * still receive its URL, which the caller owns and must remove if unwanted.
 * Keep the job alive until any in-progress CGContext drawing call returns.
 * Cleanup is best effort if directory permissions/identity change; the host
 * owns the unique directory and interruption cleanup. */
- (void)cancel;
@property(nonatomic,readonly) MoxiInkRasterState state;
@property(nonatomic,readonly) MoxiInkRasterStats stats;
@end
NS_ASSUME_NONNULL_END
#endif
