#import "MoxiExportStream.h"
#import "../hosts/moxi_app.h"
#import <errno.h>
#import <fcntl.h>
#import <unistd.h>

static const NSUInteger queueLimit = 2 * 1024 * 1024;
static const NSUInteger exportLimit = 256 * 1024 * 1024;

@implementation MoxiExportStream {
    dispatch_queue_t _writer;
    void (^_refresh)(void);
    NSUInteger _pending, _total;
    BOOL _closed, _failed;
    // Worker-owned until the queue releases its last block.
    NSURL *_folder, *_url;
    int _fd;
    BOOL _ioError;
}

- (instancetype)initFormat:(int32_t)format refresh:(void (^)(void))refresh {
    if (!(self = [super init])) return nil;
    _fd = -1;
    NSString *filename;
    switch (format) {
        case MOXI_DOCUMENT_SVG: filename = @"Drawing.svg"; break;
        case MOXI_DOCUMENT_EDITABLE_SVG: filename = @"Drawing.ink.svg"; break;
        case MOXI_DOCUMENT_OPENRASTER: filename = @"Drawing.ora"; break;
        default: return nil;
    }
    _refresh = [refresh copy];
    _writer = dispatch_queue_create("org.moxi.ink.svg", DISPATCH_QUEUE_SERIAL);
    dispatch_async(_writer, ^{
        NSURL *base = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
        NSURL *dir = [base URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        if ([NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:NO
               attributes:nil error:nil]) {
            self->_folder = dir;
            self->_url = [dir URLByAppendingPathComponent:filename];
            self->_fd = open(self->_url.fileSystemRepresentation, O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC, 0600);
        }
        self->_ioError = self->_fd < 0;
    });
    return self;
}

- (BOOL)ready {
    // Reserve the other half for the next bounded encoding slice.
    return !_closed && (_failed || _pending < queueLimit/2);
}

- (BOOL)append:(const void *)bytes length:(NSUInteger)n {
    if (_closed || _failed) return NO;
    if (!bytes || !n || n > queueLimit-_pending || n > exportLimit-_total) {
        _failed = YES;
        return NO;
    }
    NSData *copy = [NSData dataWithBytes:bytes length:n];
    _total += n;
    _pending += n;
    dispatch_async(_writer, ^{
        const uint8_t *p = copy.bytes;
        NSUInteger offset = 0;
        while (!self->_ioError && offset < n) {
            ssize_t count = write(self->_fd, p+offset, n-offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) self->_ioError = YES;
            else offset += (NSUInteger)count;
        }
        BOOL failed = self->_ioError;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL wasBlocked = !self.ready;
            self->_pending -= n;
            self->_failed |= failed;
            if (wasBlocked && self.ready) self->_refresh();
        });
    });
    return YES;
}

- (void)finish:(BOOL)publish completion:(void (^)(NSURL *))completion {
    if (_closed) return;
    _closed = YES;
    BOOL accepted = publish && !_failed && _total > 0;
    dispatch_async(_writer, ^{
        if (self->_fd >= 0) {
            if (close(self->_fd) != 0) self->_ioError = YES;
            self->_fd = -1;
        }
        NSURL *file = accepted && !self->_ioError ? self->_url : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(file); });
    });
}

- (void)dealloc {
    if (_fd >= 0) close(_fd);
    // Remove only this export's private staging directory.
    if (_folder) [NSFileManager.defaultManager removeItemAtURL:_folder error:nil];
}
@end
