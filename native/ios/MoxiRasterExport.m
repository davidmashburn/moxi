#import "MoxiRasterExport.h"
#import "MoxiInkRaster.h"

@implementation MoxiRasterExport {
    NSURL *_directory;
    MoxiInkRaster *_job;
    BOOL _pushed, _cancelled, _waiting;
    void (^_refresh)(MoxiRasterExport *, NSURL *, BOOL);
}
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height
                      refresh:(void (^)(MoxiRasterExport *, NSURL *, BOOL))refresh {
    if (!(self = [super init])) return nil;
    _refresh = [refresh copy];
    _waiting = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSURL *base = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
        NSURL *folder = [base URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        MoxiInkRaster *job = nil;
        if ([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO
                                                     attributes:nil error:NULL]) {
            self->_directory = folder;
            job = [[MoxiInkRaster alloc] initWithDirectoryURL:folder maxBufferBytes:4*1024*1024
                maxOutputBytes:60*1024*1024 callbackQueue:dispatch_get_main_queue() error:NULL];
        }
        BOOL ok = [job beginWithWidth:width height:height error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_waiting = NO;
            if (self->_cancelled) { [job cancel]; return; }
            self->_job = job;
            self->_refresh(self, nil, !ok);
        });
    });
    return self;
}
- (int32_t)acquire:(int32_t)row {
    if (_waiting) return 0;
    if (!_job || _pushed || _cancelled) return -1;
    MoxiInkRasterStrip strip = {0};
    MoxiInkRasterResult result = [_job acquireStrip:&strip error:NULL];
    if (result != MoxiInkRasterAccepted || !strip.context || row < 0 ||
        strip.firstRow != (uint32_t)row || !strip.rowCount) {
        _refresh(self, nil, YES);
        return -1;
    }
    CGContextSetLineCap(strip.context, kCGLineCapRound);
    CGContextSetLineJoin(strip.context, kCGLineJoinRound);
    UIGraphicsPushContext(strip.context);
    _pushed = YES;
    return (int32_t)strip.rowCount;
}
- (BOOL)submit {
    if (!_pushed) return NO;
    UIGraphicsPopContext();
    _pushed = NO;
    _waiting = YES;
    MoxiInkRasterResult result = [_job finishStripWithCompletion:^(
        MoxiInkRasterResult outcome, NSURL *file, NSError *error) {
        (void)error;
        self->_waiting = NO;
        if (!self->_cancelled) self->_refresh(self, file, outcome != MoxiInkRasterAccepted);
    }];
    if (result != MoxiInkRasterAccepted) _refresh(self, nil, YES);
    return result == MoxiInkRasterAccepted;
}
- (void)cancel {
    _cancelled = YES;
    [_job cancel];
}
- (void)dealloc {
    // Only our own freshly-created directory is removed. Pending producer
    // and encoder blocks keep this owner alive until they have retired.
    if (_directory) [NSFileManager.defaultManager removeItemAtURL:_directory error:NULL];
}
@end
