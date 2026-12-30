#import "MoxiInkRaster.h"
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

NSErrorDomain const MoxiInkRasterErrorDomain = @"MoxiInkRaster";
enum { RASTER_MAX_SIDE = 32768, RASTER_MAX_ROWS = 256,
    RASTER_GUARD_ROWS = 8,
    RASTER_MAX_BUFFER = 32 * 1024 * 1024, RASTER_MAX_OUTPUT = 60 * 1024 * 1024,
    RASTER_Z_CHUNK = 65536 };
int32_t moxi_host_png_margin(void) { return RASTER_GUARD_ROWS; }
static const uint64_t raster_max_pixels = UINT64_C(256) * 1024 * 1024;
static NSError *raster_error(MoxiInkRasterResult code, NSString *message, int number) {
    NSMutableDictionary *info = [@{NSLocalizedDescriptionKey:message} mutableCopy];
    if (number) info[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSPOSIXErrorDomain code:number userInfo:nil];
    return [NSError errorWithDomain:MoxiInkRasterErrorDomain code:code userInfo:info];
}
static void put_be32(unsigned char p[4], uint32_t x) {
    p[0]=(unsigned char)(x>>24); p[1]=(unsigned char)(x>>16);
    p[2]=(unsigned char)(x>>8); p[3]=(unsigned char)x;
}

@implementation MoxiInkRaster {
    NSURL *_directory;
    NSString *_path;
    dispatch_queue_t _callbacks, _encoder;
    NSLock *_lock;
    uint64_t _bufferLimit, _outputLimit;
    uint32_t _width, _height, _stripRows, _nextRow, _activeRows, _renderFirst, _renderRows;
    size_t _rowBytes;
    unsigned char *_pixels;
    CGContextRef _context;
    int _fd;
    dev_t _fileDevice;
    ino_t _fileInode;
    z_stream _z;
    BOOL _zReady, _published, _cancelQueued, _ownsFile;
    MoxiInkRasterState _state;
    atomic_bool _cancelled;
    atomic_uint_fast64_t _bufferBytes, _peakBufferBytes, _written, _rows;
}
- (instancetype)initWithDirectoryURL:(NSURL *)directory maxBufferBytes:(uint64_t)buffer
    maxOutputBytes:(uint64_t)output callbackQueue:(dispatch_queue_t)queue error:(NSError **)error {
    if (!(self=[super init])) return nil;
    _fd=-1;
    if (!directory.isFileURL || !buffer || buffer>RASTER_MAX_BUFFER || output<80 || output>RASTER_MAX_OUTPUT || !queue) {
        if(error)*error=raster_error(MoxiInkRasterInvalid,@"Invalid raster limits, queue or local directory",0);
        return nil;
    }
    struct stat s;
    if (lstat(directory.fileSystemRepresentation,&s) || !S_ISDIR(s.st_mode)) {
        if(error)*error=raster_error(MoxiInkRasterInvalid,@"A private existing local directory is required",errno);
        return nil;
    }
    _directory=directory; _bufferLimit=buffer; _outputLimit=output;
    _callbacks=queue; _encoder=dispatch_queue_create("moxi.ink.raster.encoder",DISPATCH_QUEUE_SERIAL);
    _lock=[NSLock new]; _state=MoxiInkRasterIdle;
    atomic_init(&_cancelled,false); atomic_init(&_bufferBytes,0); atomic_init(&_peakBufferBytes,0);
    atomic_init(&_written,0); atomic_init(&_rows,0);
    return self;
}
- (void)cleanupIO {
    if (_zReady) { deflateEnd(&_z); _zReady=NO; }
    if (_fd>=0) { close(_fd); _fd=-1; }
    if (!_published && _ownsFile && _path) {
        struct stat s;
        if(lstat(_path.fileSystemRepresentation,&s)==0) {
            if(s.st_dev!=_fileDevice||s.st_ino!=_fileInode) _ownsFile=NO;
            else if(!unlink(_path.fileSystemRepresentation))_ownsFile=NO;
        } else if(errno==ENOENT)_ownsFile=NO;
    }
}
- (void)dealloc {
    [self cleanupIO];
    if (_context) CGContextRelease(_context);
    free(_pixels);
}
- (MoxiInkRasterState)state {
    [_lock lock]; MoxiInkRasterState s=_state; [_lock unlock]; return s;
}
- (MoxiInkRasterStats)stats {
    [_lock lock];
    MoxiInkRasterStats s={atomic_load(&_bufferBytes),atomic_load(&_peakBufferBytes),
        atomic_load(&_written),atomic_load(&_rows),_stripRows,_width,_height,(uint32_t)_state};
    [_lock unlock]; return s;
}
- (MoxiInkRasterResult)writeBytes:(const void *)bytes count:(size_t)count error:(NSError **)error {
    uint64_t written=atomic_load(&_written);
    if (written>_outputLimit || count>_outputLimit-written) {
        if(error)*error=raster_error(MoxiInkRasterLimit,@"PNG output exceeded configured byte limit",0);
        return MoxiInkRasterLimit;
    }
    const unsigned char *p=bytes;
    while(count) {
        if(atomic_load(&_cancelled))return MoxiInkRasterCancelled;
        ssize_t n=write(_fd,p,count);
        if(n<0&&errno==EINTR)continue;
        if(n<=0) {
            if(error)*error=raster_error(MoxiInkRasterIO,@"PNG write failed",n<0?errno:EIO);
            return MoxiInkRasterIO;
        }
        atomic_fetch_add(&_written,(uint64_t)n); p+=n; count-=(size_t)n;
    }
    return MoxiInkRasterAccepted;
}
- (MoxiInkRasterResult)chunk:(const char *)kind bytes:(const void *)bytes count:(uint32_t)count error:(NSError **)error {
    unsigned char header[8], footer[4]; put_be32(header,count); memcpy(header+4,kind,4);
    uLong crc=crc32(0,header+4,4); if(count)crc=crc32(crc,bytes,count); put_be32(footer,(uint32_t)crc);
    MoxiInkRasterResult r=[self writeBytes:header count:sizeof(header) error:error];
    if(!r&&count)r=[self writeBytes:bytes count:count error:error];
    if(!r)r=[self writeBytes:footer count:sizeof(footer) error:error];
    return r;
}
- (BOOL)beginWithWidth:(uint32_t)width height:(uint32_t)height error:(NSError **)error {
    [_lock lock];
    if(_state!=MoxiInkRasterIdle) {
        [_lock unlock]; if(error)*error=raster_error(MoxiInkRasterStateError,@"Raster jobs are single-use",0); return NO;
    }
    if(!width||!height||width>RASTER_MAX_SIDE||height>RASTER_MAX_SIDE||
        (uint64_t)width*height>raster_max_pixels||(uint64_t)width*4>_bufferLimit) {
        _state=MoxiInkRasterFailed; [_lock unlock];
        if(error)*error=raster_error(MoxiInkRasterInvalid,@"Invalid dimensions or row exceeds buffer budget",0); return NO;
    }
    _width=width; _height=height; _rowBytes=(size_t)width*4;
    uint64_t rows=_bufferLimit/_rowBytes;
    if(rows>RASTER_MAX_ROWS+2*RASTER_GUARD_ROWS)rows=RASTER_MAX_ROWS+2*RASTER_GUARD_ROWS;
    if(rows>height)rows=height;
    if(rows<height&&rows<=2*RASTER_GUARD_ROWS) {
        _state=MoxiInkRasterFailed; [_lock unlock];
        if(error)*error=raster_error(MoxiInkRasterInvalid,@"Buffer must include guard rows plus one output row",0); return NO;
    }
    _stripRows=(uint32_t)(rows==height?MIN(rows,RASTER_MAX_ROWS):rows-2*RASTER_GUARD_ROWS);
    size_t bytes=_rowBytes*(size_t)rows; _pixels=calloc(1,bytes);
    NSError *failure=nil;
    if(!_pixels)failure=raster_error(MoxiInkRasterMemory,@"Could not allocate strip buffer",0);
    if(!failure) {
        atomic_store(&_bufferBytes,bytes); atomic_store(&_peakBufferBytes,bytes);
        _path=[_directory.path stringByAppendingPathComponent:@"Drawing.png"];
        _fd=open(_path.fileSystemRepresentation,O_RDWR|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
        if(_fd<0)failure=raster_error(MoxiInkRasterIO,@"Could not create exclusive Drawing.png",errno);
        else {
            struct stat s;
            if(fstat(_fd,&s))failure=raster_error(MoxiInkRasterIO,@"Could not inspect PNG descriptor",errno);
            else {_ownsFile=YES;_fileDevice=s.st_dev;_fileInode=s.st_ino;}
            if(!failure&&fchmod(_fd,0600))failure=raster_error(MoxiInkRasterIO,@"Could not protect PNG descriptor",errno);
        }
    }
    if(!failure) {
        int z=deflateInit(&_z,Z_DEFAULT_COMPRESSION);
        if(z!=Z_OK)failure=raster_error(z==Z_MEM_ERROR?MoxiInkRasterMemory:MoxiInkRasterIO,@"Could not initialize PNG compression",0);
        else _zReady=YES;
    }
    if(!failure) {
        static const unsigned char signature[8]={137,80,78,71,13,10,26,10};
        unsigned char ihdr[13]={0}; put_be32(ihdr,width); put_be32(ihdr+4,height); ihdr[8]=8; ihdr[9]=6;
        unsigned char intent=0;
        MoxiInkRasterResult r=[self writeBytes:signature count:8 error:&failure];
        if(!r)r=[self chunk:"IHDR" bytes:ihdr count:13 error:&failure];
        if(!r)(void)[self chunk:"sRGB" bytes:&intent count:1 error:&failure];
    }
    if(failure) {
        [self cleanupIO]; _state=MoxiInkRasterFailed; [_lock unlock]; if(error)*error=failure; return NO;
    }
    _state=MoxiInkRasterReady; [_lock unlock]; return YES;
}
- (MoxiInkRasterResult)acquireStrip:(MoxiInkRasterStrip *)strip error:(NSError **)error {
    if(!strip)return MoxiInkRasterInvalid; *strip=(MoxiInkRasterStrip){0};
    [_lock lock];
    if(_state!=MoxiInkRasterReady) {
        MoxiInkRasterResult r=atomic_load(&_cancelled)?MoxiInkRasterCancelled:
            (_state==MoxiInkRasterEncoding?MoxiInkRasterBusy:MoxiInkRasterStateError);
        [_lock unlock]; return r;
    }
    _activeRows=MIN(_stripRows,_height-_nextRow);
    _renderFirst=_nextRow>RASTER_GUARD_ROWS?_nextRow-RASTER_GUARD_ROWS:0;
    uint32_t end=MIN(_height,_nextRow+_activeRows+RASTER_GUARD_ROWS);
    _renderRows=end-_renderFirst;
    memset(_pixels,0,_rowBytes*_renderRows);
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _context=CGBitmapContextCreate(_pixels,_width,_renderRows,8,_rowBytes,color,
        kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    if(color)CGColorSpaceRelease(color);
    if(!_context) {
        _state=MoxiInkRasterFailed; [self cleanupIO]; [_lock unlock];
        if(error)*error=raster_error(MoxiInkRasterMemory,@"Could not create strip context",0); return MoxiInkRasterMemory;
    }
    CGContextTranslateCTM(_context,0,(CGFloat)_renderRows+_renderFirst); CGContextScaleCTM(_context,1,-1);
    CGContextClipToRect(_context,CGRectMake(0,_renderFirst,_width,_renderRows));
    *strip=(MoxiInkRasterStrip){_context,_nextRow,_activeRows,_width,_height};
    _state=MoxiInkRasterAcquired; [_lock unlock]; return MoxiInkRasterAccepted;
}
- (MoxiInkRasterResult)compress:(const unsigned char *)input count:(uint32_t)count finish:(BOOL)finish error:(NSError **)error {
    unsigned char output[RASTER_Z_CHUNK];
    _z.next_in=(Bytef *)input; _z.avail_in=count;
    for(;;) {
        if(atomic_load(&_cancelled))return MoxiInkRasterCancelled;
        _z.next_out=output; _z.avail_out=sizeof(output);
        int status=deflate(&_z,finish?Z_FINISH:Z_NO_FLUSH);
        if(status==Z_BUF_ERROR&&!finish&&!_z.avail_in)return MoxiInkRasterAccepted;
        if(status!=Z_OK&&status!=Z_STREAM_END) {
            if(error)*error=raster_error(MoxiInkRasterIO,@"PNG compressor failed",0); return MoxiInkRasterIO;
        }
        uint32_t produced=(uint32_t)(sizeof(output)-_z.avail_out);
        if(produced) { MoxiInkRasterResult r=[self chunk:"IDAT" bytes:output count:produced error:error]; if(r)return r; }
        if(status==Z_STREAM_END)return MoxiInkRasterAccepted;
        if(!finish&&!_z.avail_in&&_z.avail_out)return MoxiInkRasterAccepted;
    }
}
- (MoxiInkRasterResult)encodeRows:(uint32_t)rows final:(BOOL)final error:(NSError **)error {
    for(uint32_t y=0;y<rows;++y) {
        if(atomic_load(&_cancelled))return MoxiInkRasterCancelled;
        unsigned char *p=_pixels+(size_t)(y+_nextRow-_renderFirst)*_rowBytes;
        for(size_t x=0;x<_rowBytes;x+=4) {
            unsigned a=p[x+3];
            for(unsigned c=0;c<3;++c) p[x+c]=a?(unsigned char)MIN(255u,((unsigned)p[x+c]*255+a/2)/a):0;
        }
        for(size_t x=_rowBytes;x-->4;)p[x]=(unsigned char)(p[x]-p[x-4]);
        unsigned char filter=1;
        MoxiInkRasterResult r=[self compress:&filter count:1 finish:NO error:error];
        if(!r)r=[self compress:p count:(uint32_t)_rowBytes finish:NO error:error];
        if(r)return r;
        atomic_fetch_add(&_rows,1);
    }
    if(!final)return MoxiInkRasterAccepted;
    MoxiInkRasterResult r=[self compress:NULL count:0 finish:YES error:error];
    if(!r)r=[self chunk:"IEND" bytes:NULL count:0 error:error];
    if(r)return r;
    deflateEnd(&_z); _zReady=NO;
    int result; do { result=fsync(_fd); } while(result&&errno==EINTR);
    if(result) { if(error)*error=raster_error(MoxiInkRasterIO,@"PNG sync failed",errno); return MoxiInkRasterIO; }
    result=close(_fd); _fd=-1;
    if(result) { if(error)*error=raster_error(MoxiInkRasterIO,@"PNG close failed",errno); return MoxiInkRasterIO; }
    return MoxiInkRasterAccepted;
}
- (MoxiInkRasterResult)finishStripWithCompletion:(MoxiInkRasterCompletion)completion {
    [_lock lock];
    if(_state!=MoxiInkRasterAcquired) {
        MoxiInkRasterResult r=atomic_load(&_cancelled)?MoxiInkRasterCancelled:MoxiInkRasterStateError;
        [_lock unlock]; return r;
    }
    CGContextFlush(_context); CGContextRelease(_context); _context=NULL;
    uint32_t rows=_activeRows; BOOL final=_nextRow+rows==_height;
    _state=MoxiInkRasterEncoding;
    dispatch_async(_encoder,^{ @autoreleasepool {
        __block NSError *failure=nil;
        __block MoxiInkRasterResult result=[self encodeRows:rows final:final error:&failure];
        if(result)[self cleanupIO];
        dispatch_async(self->_callbacks,^{
            [self->_lock lock]; NSURL *url=nil;
            BOOL cancelled=atomic_load(&self->_cancelled);
            if(cancelled) { result=MoxiInkRasterCancelled; failure=nil; self->_state=MoxiInkRasterStopped; }
            else if(result)self->_state=MoxiInkRasterFailed;
            else {
                self->_nextRow+=rows;
                if(final) { self->_published=YES; self->_state=MoxiInkRasterFinished; url=[NSURL fileURLWithPath:self->_path]; }
                else self->_state=MoxiInkRasterReady;
            }
            [self->_lock unlock];
            if(cancelled) {
                /* The producer may cancel after encoding queued this callback.
                 * Acknowledge only after the encoder has retired private I/O. */
                dispatch_async(self->_encoder,^{
                    [self cleanupIO];
                    dispatch_async(self->_callbacks,^{if(completion)completion(MoxiInkRasterCancelled,nil,nil);});
                });
                return;
            }
            if(completion)completion(result,url,failure);
        });
    }});
    [_lock unlock]; return MoxiInkRasterAccepted;
}
- (void)cancel {
    [_lock lock];
    if(_published||_cancelQueued) { [_lock unlock]; return; }
    atomic_store(&_cancelled,true); _state=MoxiInkRasterStopped; _cancelQueued=YES;
    dispatch_async(_encoder,^{ @autoreleasepool { [self cleanupIO]; }});
    [_lock unlock];
}
@end
