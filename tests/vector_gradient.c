/* Exercise the actual Apple path host against an sRGB bitmap. */
#include "moxi_app.h"
#include <CoreGraphics/CoreGraphics.h>
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>

static CGContextRef ctx;
CGContextRef moxi_host_paint_context(void) { return ctx; }

int main(void) {
    unsigned char pixels[16][64][4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    ctx = CGBitmapContextCreate(pixels,64,16,8,64*4,space,
                                kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    assert(ctx);
    moxi_host_path_begin();
    moxi_host_path_move(4,2);
    moxi_host_path_line(60,2);
    moxi_host_path_line(60,14);
    moxi_host_path_line(4,14);
    moxi_host_path_close();
    moxi_host_path_gradient(16,8,48,8,0xff000080,0x0000ff80);
    moxi_host_path_paint(0,0,0x00ff00ff,2,1);
    CGContextFlush(ctx);
    assert(pixels[8][0][3] == 0 && pixels[8][4][1] == 255);
    assert(pixels[8][9][0] == 128 && pixels[8][53][2] == 128);
    assert(abs(pixels[8][32][0]-62) <= 2 && abs(pixels[8][32][2]-66) <= 2);
    assert(pixels[8][32][3] == 128);
    CGContextClearRect(ctx, CGRectMake(0,0,64,16));
    moxi_host_path_begin();
    moxi_host_path_move(4,2);
    moxi_host_path_line(60,2);
    moxi_host_path_line(60,14);
    moxi_host_path_line(4,14);
    moxi_host_path_close();
    moxi_host_path_radial(32.5,8.5,0,4,-20,0,0xff000080,0x0000ff80);
    moxi_host_path_paint(0,0,0x00ff00ff,2,1);
    CGContextFlush(ctx);
    assert(pixels[7][0][3] == 0 && pixels[7][4][1] == 255);
    assert(pixels[7][32][0] >= 126 && pixels[7][32][3] == 128);
    // CoreGraphics quantizes the radial ramp at this four-pixel radius.
    assert(abs(pixels[7][42][2]-64) <= 6 && abs(pixels[5][32][2]-64) <= 6);
    assert(pixels[7][54][2] == 128);
    CGContextClearRect(ctx, CGRectMake(0,0,64,16));
    moxi_host_push_transform(0,1,-1,0,60,0);
    CGContextSetRGBFillColor(ctx,1,0,0,1);
    CGContextFillRect(ctx,CGRectMake(2,6,8,16));
    CGContextRestoreGState(ctx);
    CGContextFlush(ctx);
    assert(pixels[11][44][0] == 255 && pixels[11][55][3] == 0);
    assert(CGAffineTransformIsIdentity(CGContextGetCTM(ctx)));
    for (int pass=0; pass<6; pass++) {
        CGContextClearRect(ctx, CGRectMake(0,0,64,16));
        moxi_host_path_begin();
        if (pass%2 == 0) moxi_host_path_even_odd();
        for (int i=0; i<2; i++) {
            int x=4+16*i, y=2+2*i;
            moxi_host_path_move(x,y);
            moxi_host_path_line(64-x,y);
            moxi_host_path_line(64-x,16-y);
            moxi_host_path_line(x,16-y);
            moxi_host_path_close();
        }
        if (pass>=4) {
            moxi_host_path_clip();
            CGContextSetRGBFillColor(ctx,1,0,0,1);
            CGContextFillRect(ctx,CGRectMake(0,0,64,16));
            CGContextRestoreGState(ctx);
            CGContextSetRGBFillColor(ctx,0,1,0,1);
            CGContextFillRect(ctx,CGRectMake(0,0,2,16));
            assert(pixels[7][1][1] == 255 && pixels[7][3][3] == 0);
            assert(pixels[7][8][0] == 255 && pixels[7][32][3] == (pass%2 ? 255 : 0));
            continue;
        }
        if (pass<2) moxi_host_path_gradient(16,8,48,8,0xff0000ff,0x0000ffff);
        moxi_host_path_paint(0xff0000ff,pass<2?0:1,0,0,0);
        CGContextFlush(ctx);
        assert(pixels[7][8][0] == 255 && pixels[7][32][3] == (pass%2 ? 255 : 0));
    }
    for (int pass=0; pass<3; pass++) {
        CGContextClearRect(ctx, CGRectMake(0,0,64,16));
        moxi_host_path_begin();
        moxi_host_path_move(4,2);
        moxi_host_path_line(60,2);
        moxi_host_path_line(60,14);
        moxi_host_path_line(4,14);
        moxi_host_path_close();
        if (pass < 2) {
            moxi_host_path_gradient_stop(.25f,0x00ff0080);
            moxi_host_path_gradient_stop(.75f,0x00ff0080);
        }
        if (!pass) moxi_host_path_radial(16.5,8.5,32,0,0,10,0xff000080,0x0000ff80);
        else moxi_host_path_gradient(16,8,48,8,0xff000080,0x0000ff80);
        moxi_host_path_paint(0,0,0,0,0);
        CGContextFlush(ctx);
        assert(pixels[7][32][3] == 128 && pixels[7][32][1] == (pass < 2 ? 128 : 0));
    }
    for (int radial=0; radial<2; radial++) {
        CGContextClearRect(ctx, CGRectMake(0,0,64,16));
        moxi_host_path_begin();
        moxi_host_path_move(4,2);
        moxi_host_path_line(60,2);
        moxi_host_path_line(60,14);
        moxi_host_path_line(4,14);
        moxi_host_path_close();
        moxi_host_path_gradient_stop(.5f,0x00ff0040);
        if (radial) moxi_host_path_radial(16.5,8.5,32,0,0,10,0xff000000,0x0000ff80);
        else moxi_host_path_gradient(16.5,8.5,48.5,8.5,0xff000000,0x0000ff80);
        moxi_host_path_paint(0,0,0,0,0);
        CGContextFlush(ctx);
        assert(pixels[7][16][3] <= 1);
        assert(abs(pixels[7][32][3]-64) <= 1 && abs(pixels[7][32][1]-64) <= 4);
        assert(abs(pixels[7][48][3]-128) <= 1 && abs(pixels[7][48][2]-128) <= 4);
    }
    CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    puts("CoreGraphics path gradient, padding, alpha, clipping, border affine transform and fill rules passed");
    return 0;
}
