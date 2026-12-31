#import "../native/ios/MoxiExportStream.h"
#include <assert.h>
#include <stdio.h>

static void spinUntil(BOOL (^done)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!done() && deadline.timeIntervalSinceNow > 0) {
        @autoreleasepool {
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        }
    }
    assert(done());
}

#import "../native/hosts/moxi_app.h"

static NSURL *run(BOOL publish, BOOL overflow, int32_t format, NSString *expected) {
    __block BOOL awake = NO;
    __block BOOL finished = NO;
    __block NSURL *result;
    MoxiExportStream *sink = [[MoxiExportStream alloc] initFormat:format refresh:^{ awake = YES; }];
    uint8_t piece[4096] = {0};
    assert(sink.ready);
    for (int i = 0; i < 256; i++) {
        piece[0] = (uint8_t)i;
        assert([sink append:piece length:sizeof piece]);
    }
    assert(!sink.ready);
    if (overflow) {
        // Sized input is rejected before copying any memory.
        assert(![sink append:piece length:2*1024*1024+1]);
    } else {
        spinUntil(^BOOL { return awake; });
        assert(sink.ready);
    }
    [sink finish:publish completion:^(NSURL *url) { result = url; finished = YES; }];
    assert(![sink append:piece length:1]);
    spinUntil(^BOOL { return finished; });
    assert((result != nil) == (publish && !overflow));
    if (result) {
        assert([result.lastPathComponent isEqualToString:expected]);
        NSData *data = [NSData dataWithContentsOfURL:result];
        assert(data.length == sizeof piece * 256);
        for (int i=0; i<256; i++) assert(((const uint8_t *)data.bytes)[i*sizeof piece] == i);
    }
    (void)[sink ready];
    return result;
}

int main(void) {
    @autoreleasepool {
        NSURL *file = run(YES, NO, MOXI_DOCUMENT_SVG, @"Drawing.svg");
        spinUntil(^BOOL { return ![NSFileManager.defaultManager fileExistsAtPath:file.path]; });
        file = run(YES, NO, MOXI_DOCUMENT_EDITABLE_SVG, @"Drawing.ink.svg");
        spinUntil(^BOOL { return ![NSFileManager.defaultManager fileExistsAtPath:file.path]; });
        file = run(YES, NO, MOXI_DOCUMENT_OPENRASTER, @"Drawing.ora");
        spinUntil(^BOOL { return ![NSFileManager.defaultManager fileExistsAtPath:file.path]; });
        run(NO, NO, MOXI_DOCUMENT_OPENRASTER, nil);
        run(YES, YES, MOXI_DOCUMENT_SVG, nil);
        puts("Document queue backpressure, byte order, cancellation, failure and cleanup passed");
    }
}
