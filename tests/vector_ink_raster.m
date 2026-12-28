#import "../native/ios/MoxiInkRaster.h"
#import <ImageIO/ImageIO.h>
#include <assert.h>
#include <dirent.h>
#include <fcntl.h>
#include <math.h>
#include <stddef.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <zlib.h>

_Static_assert(sizeof(MoxiInkRasterStrip)==24,"strip C ABI");
_Static_assert(offsetof(MoxiInkRasterStrip,firstRow)==8,"strip C ABI");
_Static_assert(sizeof(MoxiInkRasterStats)==48,"stats C ABI");
static uint64_t checks;
#define CHECK(x) do { ++checks; if(!(x)){fprintf(stderr,"FAIL line%d %s\n",__LINE__,#x);abort();} } while(0)
static NSURL *directory;
typedef void (^Draw)(CGContextRef,uint32_t,uint32_t,uint32_t,uint32_t);
typedef struct { CGContextRef cg; unsigned char *pixels; size_t bytes; uint32_t width,height; } Surface;
static Surface surface(uint32_t width,uint32_t height,BOOL yDown) {
    Surface s={.bytes=(size_t)width*height*4,.width=width,.height=height};
    s.pixels=calloc(1,s.bytes); CHECK(s.pixels);
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    s.cg=CGBitmapContextCreate(s.pixels,width,height,8,(size_t)width*4,color,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(color); CHECK(s.cg);
    if(yDown){CGContextTranslateCTM(s.cg,0,height);CGContextScaleCTM(s.cg,1,-1);} return s;
}
static void dispose(Surface s){CGContextRelease(s.cg);free(s.pixels);}
static double now(void){struct timespec t;CHECK(!clock_gettime(CLOCK_MONOTONIC,&t));return t.tv_sec+t.tv_nsec*1e-9;}
static void pressure(CGContextRef cg,CGFloat phase) {
    CGPoint p[97]; CGFloat r[97];
    for(unsigned n=0;n<97;++n){CGFloat t=n*0.21+phase;p[n]=CGPointMake(40+n*5.6,195+55*sin(t));r[n]=0.4+8*(0.5+0.5*sin(n*0.13));}
    CGMutablePathRef path=CGPathCreateMutable();
    for(unsigned n=1;n<97;++n){CGFloat dx=p[n].x-p[n-1].x,dy=p[n].y-p[n-1].y,d=hypot(dx,dy);CGFloat nx=-dy/d,ny=dx/d;
        CGPoint q[4]={{p[n-1].x+nx*r[n-1],p[n-1].y+ny*r[n-1]}, {p[n].x+nx*r[n],p[n].y+ny*r[n]},
            {p[n].x-nx*r[n],p[n].y-ny*r[n]}, {p[n-1].x-nx*r[n-1],p[n-1].y-ny*r[n-1]}};
        CGPathAddLines(path,NULL,q,4);CGPathCloseSubpath(path);
    }
    CGContextAddPath(cg,path);CGContextFillPath(cg);CGPathRelease(path);
    for(unsigned n=0;n<97;++n)CGContextFillEllipseInRect(cg,CGRectMake(p[n].x-r[n],p[n].y-r[n],r[n]*2,r[n]*2));
}
static void scene(CGContextRef cg,uint32_t width,uint32_t height,unsigned variant) {
    CGContextSaveGState(cg);CGContextScaleCTM(cg,width/641.0,height/389.0);
    if(variant==3){CGContextRestoreGState(cg);return;}
    CGContextSetRGBFillColor(cg,1,0,0,1);CGContextFillRect(cg,CGRectMake(0,0,13,19));
    CGContextSetRGBFillColor(cg,0,0,1,1);CGContextFillRect(cg,CGRectMake(622,366,19,23));
    CGContextSetRGBFillColor(cg,.12,.31,.8,.63);pressure(cg,0);
    CGContextSaveGState(cg);CGContextSetAlpha(cg,.37);CGContextBeginTransparencyLayer(cg,NULL);
    CGContextSetRGBFillColor(cg,.9,.1,.05,1);CGContextFillRect(cg,CGRectMake(101.25,45.5,300.5,230.25));
    CGContextSetRGBFillColor(cg,.05,.8,.2,1);CGContextFillEllipseInRect(cg,CGRectMake(230.25,80.75,295.5,250.125));
    CGContextSetRGBFillColor(cg,.2,.05,.9,.74);pressure(cg,2);
    CGContextEndTransparencyLayer(cg);CGContextRestoreGState(cg);
    CGMutablePathRef path=CGPathCreateMutable();
    CGPathMoveToPoint(path,NULL,75.375,320.25);CGPathAddCurveToPoint(path,NULL,180,-40,580,460,570.25,24.625);
    CGPathAddLineToPoint(path,NULL,320.25,350.75);CGPathCloseSubpath(path);
    CGPathAddEllipseInRect(path,NULL,CGRectMake(210.3,205.6,63.7,51.1));
    CGContextAddPath(cg,path);CGContextSetRGBFillColor(cg,.9,.65,.08,.42);CGContextEOFillPath(cg);CGPathRelease(path);
    CGContextSetRGBStrokeColor(cg,.05,.04,.02,.55);CGContextSetLineWidth(cg,3.375);
    CGContextSetLineJoin(cg,kCGLineJoinRound);CGContextSetLineCap(cg,kCGLineCapRound);
    CGContextMoveToPoint(cg,20.75,36.125);CGContextAddCurveToPoint(cg,550.25,10.5,60.25,370.75,610.125,310.875);CGContextStrokePath(cg);
    if(variant==1||variant==2)for(unsigned i=0;i<(variant==2?1000u:200u);++i){
        CGFloat x=20+(i*97%600),y=20+(i*53%340);
        CGContextSetRGBFillColor(cg,(i%17)/16.0,(i%13)/12.0,(i%7)/6.0,.13+(i%5)*.14);
        CGContextFillEllipseInRect(cg,CGRectMake(x,y,4.5+i%21,3.75+i%17));
    }
    CGContextRestoreGState(cg);
}
static Draw drawScene(unsigned variant){return ^(CGContextRef cg,uint32_t w,uint32_t h,uint32_t row,uint32_t rows){(void)row;(void)rows;scene(cg,w,h,variant);};}
static NSURL *fullPNG(uint32_t width,uint32_t height,Draw draw,Surface *raw) {
    Surface s=surface(width,height,YES);draw(s.cg,width,height,0,height);
    CGImageRef image=CGBitmapContextCreateImage(s.cg);CHECK(image);
    NSURL *url=[directory URLByAppendingPathComponent:[[NSUUID UUID].UUIDString stringByAppendingString:@".png"]];
    CGImageDestinationRef dst=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("public.png"),1,NULL);CHECK(dst);
    CGImageDestinationAddImage(dst,image,NULL);CHECK(CGImageDestinationFinalize(dst));CFRelease(dst);CGImageRelease(image);
    int fd=open(url.fileSystemRepresentation,O_RDWR);CHECK(fd>=0&&!fsync(fd));close(fd);
    if(raw)*raw=s;else dispose(s);return url;
}
static Surface decode(NSURL *url){
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);CHECK(source);
    CHECK(CGImageSourceGetStatus(source)==kCGImageStatusComplete);
    CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,NULL);CHECK(image);
    Surface s=surface((uint32_t)CGImageGetWidth(image),(uint32_t)CGImageGetHeight(image),NO);
    CGContextSetBlendMode(s.cg,kCGBlendModeCopy);CGContextDrawImage(s.cg,CGRectMake(0,0,s.width,s.height),image);
    CGImageRelease(image);CFRelease(source);return s;
}
static uint32_t be32(const unsigned char *p){return (uint32_t)p[0]<<24|(uint32_t)p[1]<<16|(uint32_t)p[2]<<8|p[3];}
static BOOL validPNG(NSURL *url){
    FILE *f=fopen(url.fileSystemRepresentation,"rb");if(!f)return NO;
    const unsigned char signature[8]={137,80,78,71,13,10,26,10};
    unsigned char header[8],data[65536],footer[4];BOOL valid=fread(header,1,8,f)==8&&!memcmp(header,signature,8),end=NO,idat=NO;
    unsigned chunks=0;
    while(valid&&!end){
        if(fread(header,1,8,f)!=8){valid=NO;break;}
        uint32_t left=be32(header),length=left;uLong crc=crc32(0,header+4,4);
        if(left>60u*1024u*1024u){valid=NO;break;}
        if(!chunks++&&(length!=13||memcmp(header+4,"IHDR",4))){valid=NO;break;}
        while(left){size_t n=MIN((size_t)left,sizeof(data));if(fread(data,1,n,f)!=n){valid=NO;break;}crc=crc32(crc,data,(uInt)n);left-=(uint32_t)n;}
        if(!valid||fread(footer,1,4,f)!=4||be32(footer)!=(uint32_t)crc){valid=NO;break;}
        if(!memcmp(header+4,"IDAT",4))idat=YES;
        if(!memcmp(header+4,"IEND",4)){end=YES;valid=length==0&&fgetc(f)==EOF;}
    }
    fclose(f);return valid&&end&&idat;
}
@interface Driver:NSObject
@property(nonatomic,strong)MoxiInkRaster *job;
@property(nonatomic,copy)Draw draw;
@property(nonatomic,strong)dispatch_semaphore_t done;
@property(nonatomic,strong)NSURL *url;
@property(nonatomic,strong)NSError *error;
@property(nonatomic)MoxiInkRasterResult result;
@property(nonatomic)NSUInteger callbacks;
@property(nonatomic)BOOL cancelNext;
- (void)step;
@end
@implementation Driver
- (void)step {
    MoxiInkRasterStrip s;NSError *error=nil;
    MoxiInkRasterResult acquired=[_job acquireStrip:&s error:&error];CHECK(acquired==MoxiInkRasterAccepted);
    CHECK(s.context&&s.rowCount&&s.firstRow+s.rowCount<=s.height);
    CHECK((size_t)CGBitmapContextGetBytesPerRow(s.context)*CGBitmapContextGetHeight(s.context)<=32u*1024u*1024u);
    _draw(s.context,s.width,s.height,s.firstRow,s.rowCount);
    CHECK([_job finishStripWithCompletion:^(MoxiInkRasterResult result,NSURL *url,NSError *failure){
        self.callbacks++;self.result=result;self.error=failure;
        if(result||url){self.url=url;dispatch_semaphore_signal(self.done);}else [self step];
    }]==MoxiInkRasterAccepted);
    MoxiInkRasterStrip busy;CHECK([_job acquireStrip:&busy error:NULL]==MoxiInkRasterBusy);
    if(_cancelNext){[_job cancel];[_job cancel];}
}
@end
static Driver *exportPNG(uint32_t width,uint32_t height,uint32_t rows,uint64_t output,Draw draw,BOOL cancel){
    dispatch_queue_t q=dispatch_queue_create("moxi.raster.test.producer",DISPATCH_QUEUE_SERIAL);
    NSError *error=nil;Driver *d=[Driver new];d.done=dispatch_semaphore_create(0);d.draw=draw;d.cancelNext=cancel;
    NSURL *jobDir=[directory URLByAppendingPathComponent:[NSUUID UUID].UUIDString isDirectory:YES];
    CHECK([[NSFileManager defaultManager]createDirectoryAtURL:jobDir withIntermediateDirectories:NO attributes:nil error:NULL]);
    d.job=[[MoxiInkRaster alloc]initWithDirectoryURL:jobDir maxBufferBytes:(uint64_t)width*4*(rows+16) maxOutputBytes:output callbackQueue:q error:&error];CHECK(d.job&&!error);
    dispatch_sync(q,^{CHECK([d.job beginWithWidth:width height:height error:NULL]);[d step];});
    CHECK(!dispatch_semaphore_wait(d.done,dispatch_time(DISPATCH_TIME_NOW,60*NSEC_PER_SEC)));
    return d;
}
static void parity(void){
    for(unsigned scale=1;scale<=2;++scale)for(unsigned variant=0;variant<4;++variant)@autoreleasepool{
        uint32_t w=641*scale,h=389*scale;Surface raw;NSURL *reference=fullPNG(w,h,drawScene(variant),&raw);
        Surface baseline=decode(reference);
        const unsigned strips[]={1,7,64,256};
        for(unsigned test=0;test<4;++test)@autoreleasepool{
            Surface encoded=surface(w,h,NO);
            __block uint64_t rawDifferent=0,rawTotal=0; __block unsigned rawMax=0,rawAlpha=0;
            Draw checked=^(CGContextRef cg,uint32_t cw,uint32_t ch,uint32_t first,uint32_t rows){
                scene(cg,cw,ch,variant);CGContextFlush(cg);
                size_t renderFirst=(size_t)llround(CGContextGetCTM(cg).ty)-(size_t)CGBitmapContextGetHeight(cg);
                const unsigned char *p=(const unsigned char *)CGBitmapContextGetData(cg)+(first-renderFirst)*(size_t)cw*4;
                const unsigned char *q=raw.pixels+(size_t)first*cw*4;
                memcpy(encoded.pixels+(size_t)first*cw*4,p,(size_t)rows*cw*4);
                for(size_t n=0;n<(size_t)rows*cw*4;++n){unsigned delta=p[n]>q[n]?p[n]-q[n]:q[n]-p[n];
                    if(delta){rawDifferent++;rawTotal+=delta;if(delta>rawMax)rawMax=delta;if(n%4==3&&delta>rawAlpha)rawAlpha=delta;}}
            };
            Driver *d=exportPNG(w,h,strips[test],8u*1024u*1024u,checked,NO);
            CHECK(d.result==MoxiInkRasterAccepted&&d.url&&!d.error);
            CHECK(validPNG(d.url));CHECK([d.url.lastPathComponent isEqualToString:@"Drawing.png"]);
            struct stat protection;CHECK(!stat(d.url.fileSystemRepresentation,&protection)&&(protection.st_mode&0777)==0600);
            Surface actual=decode(d.url);CHECK(actual.width==w&&actual.height==h);
            CHECK(!memcmp(actual.pixels,encoded.pixels,actual.bytes));
            uint64_t different=0;unsigned max=0,alphaMax=0;
            for(size_t n=0;n<actual.bytes;++n){unsigned a=actual.pixels[n],b=baseline.pixels[n],delta=a>b?a-b:b-a;if(delta){different++;if(delta>max)max=delta;if(n%4==3&&delta>alphaMax)alphaMax=delta;}}
            printf("parity scale=%u variant=%u rows=%u different=%llu max=%u alpha_max=%u buffer=%llu\n",scale,variant,strips[test],(unsigned long long)different,max,alphaMax,(unsigned long long)d.job.stats.peakBufferBytes);
            printf("raw different=%llu max=%u alpha_max=%u mean=%.7f\n",(unsigned long long)rawDifferent,rawMax,rawAlpha,rawTotal/(double)actual.bytes);
            /* CGContext curve clipping is not bit-identical across bitmap
             * extents. Encoding itself above MUST preserve every pixel. */
            CHECK(max<=24&&alphaMax<=24&&rawTotal/(double)actual.bytes<0.02);
            if(variant==3)for(size_t n=0;n<actual.bytes;++n)CHECK(actual.pixels[n]==0);
            else {CHECK(actual.pixels[0]>250&&actual.pixels[1]==0&&actual.pixels[3]==255);size_t last=actual.bytes-4;CHECK(actual.pixels[last+2]>250&&actual.pixels[last+3]==255);}
            CHECK(d.job.stats.rowsEncoded==h&&d.callbacks==(h+strips[test]-1)/strips[test]);
            [d.job cancel];CHECK([[NSFileManager defaultManager]fileExistsAtPath:d.url.path]);
            CHECK([[NSFileManager defaultManager]removeItemAtURL:d.url error:NULL]);dispose(actual);dispose(encoded);
        }
        dispose(baseline);dispose(raw);CHECK([[NSFileManager defaultManager]removeItemAtURL:reference error:NULL]);
    }
}
static void pixelEncoding(void){
    Draw pattern=^(CGContextRef cg,uint32_t w,uint32_t h,uint32_t first,uint32_t rows){
        (void)h;(void)first;(void)rows;size_t ch=CGBitmapContextGetHeight(cg);
        uint32_t start=(uint32_t)llround(CGContextGetCTM(cg).ty)-(uint32_t)ch;
        unsigned char *p=CGBitmapContextGetData(cg);
        for(size_t y=0;y<ch;++y)for(uint32_t x=0;x<w;++x){unsigned a=(x+start+y)%256;size_t n=(y*w+x)*4;
            p[n]=(unsigned char)((x*23+y+start)%(a+1));p[n+1]=(unsigned char)((x+7*(y+start))%(a+1));p[n+2]=(unsigned char)((x*17)%(a+1));p[n+3]=(unsigned char)a;}
    };
    for(unsigned mode=0;mode<3;++mode)@autoreleasepool{
        uint32_t w=mode==2?32768:257,h=mode==2?3:(mode?521:23);Surface raw;NSURL *reference=fullPNG(w,h,pattern,&raw);
        Driver *d=exportPNG(w,h,mode==1?7:1,4u*1024u*1024u,pattern,NO);CHECK(d.url&&validPNG(d.url));
        Surface actual=decode(d.url);CHECK(actual.bytes==raw.bytes&&!memcmp(actual.pixels,raw.pixels,raw.bytes));
        CHECK([[NSFileManager defaultManager]removeItemAtURL:d.url error:NULL]);CHECK([[NSFileManager defaultManager]removeItemAtURL:reference error:NULL]);dispose(raw);dispose(actual);
    }
    Draw layers=^(CGContextRef cg,uint32_t w,uint32_t h,uint32_t first,uint32_t rows){
        (void)w;(void)h;(void)first;(void)rows;
        CGContextSetRGBFillColor(cg,0,0,1,1);CGContextFillRect(cg,CGRectMake(0,0,128,128));
        CGContextSaveGState(cg);CGContextSetAlpha(cg,.5);CGContextBeginTransparencyLayer(cg,NULL);
        CGContextSetRGBFillColor(cg,1,0,0,1);CGContextFillRect(cg,CGRectMake(0,0,100,100));
        CGContextSetRGBFillColor(cg,0,1,0,1);CGContextFillRect(cg,CGRectMake(50,50,100,100));
        CGContextEndTransparencyLayer(cg);CGContextRestoreGState(cg);
    };
    Surface raw;NSURL *reference=fullPNG(257,257,layers,&raw);Driver *d=exportPNG(257,257,7,1024u*1024u,layers,NO);Surface actual=decode(d.url);
    CHECK(!memcmp(raw.pixels,actual.pixels,raw.bytes));
    size_t overlap=(75u*257+75)*4;CHECK(actual.pixels[overlap]==0&&actual.pixels[overlap+1]==128&&actual.pixels[overlap+2]==127&&actual.pixels[overlap+3]==255);
    size_t alphaOnly=(140u*257+140)*4;CHECK(actual.pixels[alphaOnly]==0&&actual.pixels[alphaOnly+1]==128&&actual.pixels[alphaOnly+3]==128);
    CHECK([[NSFileManager defaultManager]removeItemAtURL:d.url error:NULL]);CHECK([[NSFileManager defaultManager]removeItemAtURL:reference error:NULL]);dispose(raw);dispose(actual);
}
static NSUInteger fileCount(void){NSUInteger count=0;NSDirectoryEnumerator *e=[[NSFileManager defaultManager]enumeratorAtURL:directory includingPropertiesForKeys:nil options:0 errorHandler:nil];for(NSURL *u in e){NSNumber *isDirectory=nil;[u getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:NULL];if(!isDirectory.boolValue)count++;}return count;}
static void ownershipAndHandoff(void){
    dispatch_queue_t q=dispatch_queue_create("moxi.raster.handoff",DISPATCH_QUEUE_SERIAL);
    NSURL *root=[directory URLByAppendingPathComponent:@"ownership" isDirectory:YES];CHECK([[NSFileManager defaultManager]createDirectoryAtURL:root withIntermediateDirectories:NO attributes:nil error:NULL]);
    NSURL *path=[root URLByAppendingPathComponent:@"Drawing.png"];NSData *sentinel=[@"preserve existing file" dataUsingEncoding:NSUTF8StringEncoding];CHECK([sentinel writeToURL:path atomically:NO]);
    @autoreleasepool{NSError *error=nil;MoxiInkRaster *j=[[MoxiInkRaster alloc]initWithDirectoryURL:root maxBufferBytes:4096 maxOutputBytes:1024 callbackQueue:q error:NULL];CHECK(j);
        CHECK(![j beginWithWidth:32 height:32 error:&error]&&error.code==MoxiInkRasterIO);}
    CHECK([[NSData dataWithContentsOfURL:path]isEqualToData:sentinel]);CHECK([[NSFileManager defaultManager]removeItemAtURL:path error:NULL]);
    NSURL *alias=[directory URLByAppendingPathComponent:@"alias"];CHECK(!symlink(root.fileSystemRepresentation,alias.fileSystemRepresentation));
    CHECK(![[MoxiInkRaster alloc]initWithDirectoryURL:alias maxBufferBytes:4096 maxOutputBytes:1024 callbackQueue:q error:NULL]);CHECK(!unlink(alias.fileSystemRepresentation));
    MoxiInkRaster *j=[[MoxiInkRaster alloc]initWithDirectoryURL:root maxBufferBytes:4096 maxOutputBytes:1024 callbackQueue:q error:NULL];CHECK(j);
    /* Producer setup and drawing use different serialized queues/threads. */
    dispatch_sync(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{CHECK([j beginWithWidth:32 height:32 error:NULL]);});
    dispatch_semaphore_t done=dispatch_semaphore_create(0),blocked=dispatch_semaphore_create(0),unblock=dispatch_semaphore_create(0);
    dispatch_async(q,^{dispatch_semaphore_signal(blocked);dispatch_semaphore_wait(unblock,DISPATCH_TIME_FOREVER);});
    CHECK(!dispatch_semaphore_wait(blocked,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC)));
    MoxiInkRasterStrip s;CHECK([j acquireStrip:&s error:NULL]==MoxiInkRasterAccepted);CGContextSetRGBFillColor(s.context,1,0,0,.5);CGContextFillRect(s.context,CGRectMake(0,0,32,32));
    __block unsigned callbacks=0;
    CHECK([j finishStripWithCompletion:^(MoxiInkRasterResult r,NSURL *url,NSError *error){CHECK(r==MoxiInkRasterCancelled&&!url&&!error);callbacks++;CHECK(![[NSFileManager defaultManager]fileExistsAtPath:path.path]);dispatch_semaphore_signal(done);}]==MoxiInkRasterAccepted);
    [j cancel];[j cancel];dispatch_semaphore_signal(unblock);
    CHECK(!dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC)));CHECK(callbacks==1&&j.state==MoxiInkRasterStopped);
}
static void invalidAndCancel(void){
    dispatch_queue_t q=dispatch_queue_create("moxi.raster.invalid",DISPATCH_QUEUE_SERIAL);NSError *error=nil;
    CHECK(![[MoxiInkRaster alloc]initWithDirectoryURL:directory maxBufferBytes:32u*1024u*1024u+1 maxOutputBytes:1024 callbackQueue:q error:&error]&&error);
    CHECK(![[MoxiInkRaster alloc]initWithDirectoryURL:directory maxBufferBytes:4096 maxOutputBytes:60u*1024u*1024u+1 callbackQueue:q error:NULL]);
    CHECK(![[MoxiInkRaster alloc]initWithDirectoryURL:[NSURL URLWithString:@"https://invalid.example/"] maxBufferBytes:4096 maxOutputBytes:1024 callbackQueue:q error:NULL]);
    const uint32_t dimensions[][2]={{0,1},{1,0},{32769,1},{32768,32768},{1000,1000}};
    for(unsigned n=0;n<5;++n){MoxiInkRaster *j=[[MoxiInkRaster alloc]initWithDirectoryURL:directory maxBufferBytes:4 maxOutputBytes:1024 callbackQueue:q error:NULL];CHECK(j);
        CHECK(![j beginWithWidth:dimensions[n][0] height:dimensions[n][1] error:NULL]);CHECK(j.state==MoxiInkRasterFailed);}
    @autoreleasepool{Driver *d=exportPNG(1024,1024,16,8u*1024u*1024u,drawScene(2),YES);CHECK(d.result==MoxiInkRasterCancelled&&!d.url&&d.callbacks==1);}
    /* Drain cleanup queued after the accepted finish callback via object release. */
    @autoreleasepool{MoxiInkRaster *j=[[MoxiInkRaster alloc]initWithDirectoryURL:directory maxBufferBytes:4096 maxOutputBytes:1024 callbackQueue:q error:NULL];
        CHECK([j beginWithWidth:32 height:32 error:NULL]);MoxiInkRasterStrip s;CHECK([j acquireStrip:&s error:NULL]==0);[j cancel];CHECK(j.state==MoxiInkRasterStopped);}
    Draw noise=^(CGContextRef cg,uint32_t w,uint32_t h,uint32_t first,uint32_t rows){(void)h;unsigned char *p=CGBitmapContextGetData(cg);uint32_t seed=first+1;
        for(size_t n=0;n<(size_t)w*rows;++n){seed=seed*1664525u+1013904223u;p[n*4]=(unsigned char)(seed>>24);seed=seed*1664525u+1013904223u;p[n*4+1]=(unsigned char)(seed>>24);seed=seed*1664525u+1013904223u;p[n*4+2]=(unsigned char)(seed>>24);p[n*4+3]=255;}};
    @autoreleasepool{Driver *d=exportPNG(512,512,32,1024,noise,NO);CHECK(d.result==MoxiInkRasterLimit&&!d.url&&d.error);}
    CHECK(fileCount()==0);
}
typedef enum { MeasureSparse,MeasureDense,MeasureEmpty,MeasureLarge } MeasureScene;
static void measurement(BOOL strip,MeasureScene sceneKind,uint32_t stripRows){
    uint32_t w=sceneKind==MeasureLarge?8192:2048,h=w;double t=now();NSURL *url;uint64_t buffer;
    unsigned variant=sceneKind==MeasureDense?2:(sceneKind==MeasureEmpty?3:0);
    if(strip){Driver *d=exportPNG(w,h,stripRows,16u*1024u*1024u,drawScene(variant),NO);CHECK(d.url);url=d.url;buffer=d.job.stats.peakBufferBytes;}
    else{url=fullPNG(w,h,drawScene(variant),NULL);buffer=(uint64_t)w*h*4;}
    double ms=(now()-t)*1000;struct stat s;CHECK(!stat(url.fileSystemRepresentation,&s));struct rusage usage;CHECK(!getrusage(RUSAGE_SELF,&usage));
    const char *names[]={"sparse","dense","empty","large"};
    printf("measure strategy=%s scene=%s rows=%u width=%u height=%u buffer=%llu png=%lld elapsed_ms=%.3f maxrss_native=%ld\n",strip?"strip":"full",names[sceneKind],strip?stripRows:h,w,h,(unsigned long long)buffer,(long long)s.st_size,ms,usage.ru_maxrss);
    CHECK(validPNG(url));
    CHECK([[NSFileManager defaultManager]removeItemAtURL:url error:NULL]);
}
int main(int argc,const char **argv){@autoreleasepool{
    char temp[]="/tmp/moxi-raster.XXXXXX";CHECK(mkdtemp(temp));directory=[NSURL fileURLWithFileSystemRepresentation:temp isDirectory:YES relativeToURL:nil];
    if(argc>1&&!strcmp(argv[1],"--measure")){CHECK(argc==4||argc==5);MeasureScene kind=MeasureSparse;
        if(!strcmp(argv[3],"dense"))kind=MeasureDense;else if(!strcmp(argv[3],"empty"))kind=MeasureEmpty;else if(!strcmp(argv[3],"large"))kind=MeasureLarge;
        uint32_t rows=argc==5?(uint32_t)strtoul(argv[4],NULL,10):64;CHECK(rows>=1&&rows<=256);
        measurement(!strcmp(argv[2],"strip"),kind,rows);}
    else {parity();pixelEncoding();ownershipAndHandoff();invalidAndCancel();}
    CHECK(fileCount()==0);CHECK([[NSFileManager defaultManager]removeItemAtURL:directory error:NULL]);
    printf("PASS raster assertions=%llu\n",(unsigned long long)checks);return 0;
}}
