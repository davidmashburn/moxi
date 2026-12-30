/* Actual vector-editor Mojo object, isolated streamed recovery/Quartz presenter.
 * Reproduction and limitations: examples/vector_editor/workspace.md. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include <mach/mach.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>
#include <inttypes.h>

/* Reuse the exhaustive ABI host for controls and unrelated export capabilities.
 * Replace only recovery, geometry, and the committed-art layer below. */
#define MOXI_TEST_VECTOR_EDITOR 1
#define main moxi_abi_reference_main
#define moxi_host_begin abi_begin
#define moxi_host_clip abi_clip
#define moxi_host_pop_clip abi_pop_clip
#define moxi_host_rect abi_rect
#define moxi_host_ellipse abi_ellipse
#define moxi_host_stroke_ellipse abi_stroke_ellipse
#define moxi_host_line abi_line
#define moxi_host_stroke_rounded_rect abi_stroke_rounded_rect
#define moxi_host_path_clip abi_path_clip
#define moxi_host_path_even_odd abi_path_even_odd
#define moxi_host_path_begin abi_path_begin
#define moxi_host_path_move abi_path_move
#define moxi_host_path_line abi_path_line
#define moxi_host_path_quad abi_path_quad
#define moxi_host_path_cubic abi_path_cubic
#define moxi_host_path_close abi_path_close
#define moxi_host_path_paint abi_path_paint
#define moxi_host_begin_ink_layer abi_begin_ink_layer
#define moxi_host_end_ink_layer abi_end_ink_layer
#define moxi_host_begin_ink_group abi_begin_ink_group
#define moxi_host_begin_ink_opacity abi_begin_ink_opacity
#define moxi_host_end_ink_opacity abi_end_ink_opacity
#define moxi_host_recovery_next abi_recovery_next
#define moxi_host_recovery_read abi_recovery_read
#define moxi_host_recovery_write abi_recovery_write
/* The shared ABI test can grow import coverage while this experiment keeps
 * frozen drawing objects. Its reference main is never executed here. */
#define moxi_app_import_paths moxi_bench_unused_import_paths
#include "mobile_app_abi.c"
#undef moxi_app_import_paths
int32_t moxi_bench_unused_import_paths(intptr_t context) {
    (void)context;
    abort();
}
#undef main
#undef moxi_host_begin
#undef moxi_host_clip
#undef moxi_host_pop_clip
#undef moxi_host_rect
#undef moxi_host_ellipse
#undef moxi_host_stroke_ellipse
#undef moxi_host_line
#undef moxi_host_stroke_rounded_rect
#undef moxi_host_path_clip
#undef moxi_host_path_even_odd
#undef moxi_host_path_begin
#undef moxi_host_path_move
#undef moxi_host_path_line
#undef moxi_host_path_quad
#undef moxi_host_path_cubic
#undef moxi_host_path_close
#undef moxi_host_path_paint
#undef moxi_host_begin_ink_layer
#undef moxi_host_end_ink_layer
#undef moxi_host_begin_ink_group
#undef moxi_host_begin_ink_opacity
#undef moxi_host_end_ink_opacity
#undef moxi_host_recovery_next
#undef moxi_host_recovery_read
#undef moxi_host_recovery_write
#include "../native/hosts/moxi_ink_cache.h"
#include "../native/hosts/moxi_ink_journal.h"

typedef enum { LayoutSpread, LayoutDense, LayoutEdges, LayoutEdgeGroups } Layout;
typedef enum { StreamHistory, StreamBase } Stream;
typedef enum { PaintFull, PaintCache } Paint;
static unsigned CanvasWidth = 1024, CanvasHeight = 768;
static int bucket_fixture;
static CGContextRef split_target;
static uint64_t split_count, split_completed;
enum { MaxPoints = 32, BlockMarks = 256,
       MaximumMarks = 1000000, EraseSetBytes = (MaximumMarks+7)/8 };
static uint64_t mark_count = 10000, record_cursor, source_bytes, generation_ns;
static unsigned vertices = 2, pixel_scale = 1;
static Layout layout;
static Stream stream;
static Paint paint_mode = PaintCache;
static int draw_pixels = 1, skip_loading_paint = 0, cache_open;
static int frame_requests_more;
static int renew_frame_context;
static unsigned soak_frames;
static int cold_edits;
static int uniform_source, upper_fixture, multiply_groups;
static double settle_max_ms;
static uint64_t settle_over8,settle_over16;
static uint64_t frame_paths, frame_discs, frame_quads, total_paths, total_discs;
static uint64_t host_count, host_completed, appended_records, appended_bytes, append_sync_ns;
static uint64_t appended_points;
static uint64_t erase_count, erase_sum, erase_xor;
static uint8_t erase_set[EraseSetBytes];
static const char *output_directory, *variant_name;
static uint32_t point_slot=UINT32_MAX, point_vertex=UINT32_MAX;
static double appended_min_width = INFINITY, appended_max_width;
static CGContextRef target, current;
static CGMutablePathRef path;
static MoxiInkSurfaces surfaces;
static MoxiInkCache *ink_cache;
static MoxiInkCache *upper_cache;
static uint64_t upper_count, upper_completed;
static MoxiInkCache *active_ink_cache;
static CGContextRef active_target;
static uint64_t active_count, active_completed, active_epoch, active_position, active_position_epoch;
static uint64_t active_byte_limit=UINT64_C(32)*1024*1024;
static int active_open;
static int active_fail_once, active_failed;
static uint64_t active_failed_epoch;
static MoxiInkJournal *write_journal;
static const char *layout_name, *stream_name;
static uint64_t now_ns(void) {
    struct timespec t; assert(clock_gettime(CLOCK_MONOTONIC, &t) == 0);
    return (uint64_t)t.tv_sec*1000000000u+(uint64_t)t.tv_nsec;
}
static uint64_t resident(void) {
    mach_task_basic_info_data_t info; mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    assert(task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS);
    return info.resident_size;
}
static uint64_t footprint(void) {
    task_vm_info_data_t info; mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS);
    return info.phys_footprint;
}
static void report(const char *operation, double ms, uint64_t frames, uint64_t paths, uint64_t discs) {
    struct rusage usage; assert(getrusage(RUSAGE_SELF, &usage) == 0);
    MoxiInkCacheStats cache = moxi_ink_cache_stats(ink_cache);
    cache.reserved_bytes += moxi_ink_cache_stats(active_ink_cache).reserved_bytes;
    cache.reserved_bytes += moxi_ink_cache_stats(upper_cache).reserved_bytes;
    cache.reserved_bytes += moxi_ink_cache_stats(surfaces.slots[MOXI_INK_SPLIT]).reserved_bytes;
    assert(cache.reserved_bytes <= UINT64_C(96)*1024*1024);
    printf("%" PRIu64 ",%s,%u,%s,%u,%s,%.6f,%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%ld,%" PRIu64 ",%" PRIu64 "\n",
           mark_count, layout_name, vertices, stream_name, pixel_scale, operation, ms, frames,
           paths, discs, resident(), footprint(), usage.ru_maxrss, cache.reserved_bytes, host_completed);
    fflush(stdout);
}
static void pressure_snapshot(const char *label) {
    task_vm_info_data_t info; mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count) == KERN_SUCCESS);
    int pressure=0; size_t size=sizeof pressure;
    int result=sysctlbyname("kern.memorystatus_vm_pressure_level",&pressure,&size,NULL,0);
    fprintf(stderr,"memory %s task_compressed=%" PRIu64 " task_internal=%" PRIu64 " system_pressure=%d query_ok=%d\n",
        label,(uint64_t)info.compressed,(uint64_t)info.internal,pressure,result == 0);
}
static void put16(uint8_t *p, uint16_t value) { p[0]=(uint8_t)value; p[1]=(uint8_t)(value>>8); }
static void put32(uint8_t *p, uint32_t value) { for (unsigned i=0;i<4;i++) p[i]=(uint8_t)(value>>(i*8)); }
static void put64(uint8_t *p, uint64_t value) { for (unsigned i=0;i<8;i++) p[i]=(uint8_t)(value>>(i*8)); }
static void put_double(uint8_t *p, double value) { uint64_t bits; memcpy(&bits,&value,8); put64(p,bits); }
static uint32_t get32(const uint8_t *p) { return (uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24; }
static double get_double(const uint8_t *p) { double d; memcpy(&d,p,8); return d; }
// Four busy ranges around five dividers on the half-opacity middle layer.
// Keep strokes outside the box selection, with at most four per cell.
static void bucket_point(uint64_t mark, unsigned point, double *x, double *y, double *width) {
    const uint64_t first = (mark_count - 5) / 2;
    if (mark >= first && mark < first + 5) {
        unsigned line = (unsigned)(mark - first);
        *x = line < 2 ? (point ? 800 : 224) : 256 + (line - 2)*256;
        *y = line < 2 ? 220 + line*200 : (point ? 450 : 190);
        *width = 6;
    } else {
        unsigned row = (mark/240)%70;
        *x = 20 + mark%240*4 + point*2;
        *y = row < 35 ? 20 + row*3 : 510 + (row-35)*3;
        *width = 1;
    }
}

static void point_for(uint64_t mark, unsigned point, double *x, double *y, double *width) {
    if (bucket_fixture) { bucket_point(mark,point,x,y,width); return; }
    /* Every mark is independently allocated; no repeating path object alias. */
    uint64_t mixed = mark*UINT64_C(6364136223846793005)+UINT64_C(1442695040888963407);
    double u=(double)((mixed>>17)&0xffffff)/16777216.0;
    double v=(double)((mixed>>41)&0x7fffff)/8388608.0;
    double jitter=(double)(mark%1000000)*1e-9;
    if (layout == LayoutDense) { *x=506+u*12+jitter; *y=314+v*12; }
    else if (layout == LayoutEdges || layout == LayoutEdgeGroups) {
        uint64_t corner=layout == LayoutEdges ? mark : mark/256;
        *x=(corner&1 ? 900 : 40)+u*60+jitter;
        *y=(corner&2 ? 550 : 25)+v*35;
    } else { *x=12+u*984+jitter; *y=12+v*600; }
    *x += point*0.45; *y += sin(point*0.6+u*3)*1.3;
    *width = 0.8+2.8*((mark+(uniform_source ? 0 : point*3))%13)/12.0;
}
static uint32_t mark_size(void) { return 16+24*vertices; }
static void emit_mark(uint8_t *out, uint64_t mark) {
    memset(out,0,mark_size()); put32(out,mark_size()); put16(out+4,1);
    put32(out+8,(mark&1) ? UINT32_C(0x215A9AFF) : UINT32_C(0xA32548FF));
    put32(out+12,vertices);
    for (unsigned i=0;i<vertices;i++) {
        double x,y,w; point_for(mark,i,&x,&y,&w);
        put_double(out+16+i*24,x); put_double(out+24+i*24,y); put_double(out+32+i*24,w);
    }
}
int32_t moxi_host_recovery_next(void) {
    if (!record_cursor) return 32;
    if (stream == StreamHistory) return record_cursor <= mark_count ? (int32_t)mark_size() : 0;
    if (record_cursor == 1) return bucket_fixture ? 13 : upper_fixture ? 15 : 9;
    uint64_t first=(record_cursor-2)*BlockMarks;
    if (first >= mark_count) return 0;
    uint64_t n=mark_count-first < BlockMarks ? mark_count-first : BlockMarks;
    return (int32_t)(3+n*(24+mark_size()));
}
int32_t moxi_host_recovery_read(void *bytes, int32_t size) {
    assert(size == moxi_host_recovery_next() && size > 0);
    uint64_t start=now_ns(); uint8_t *out=bytes;
    if (!record_cursor) {
        memset(out,0,32); put64(out,UINT64_C(0x004b4e4949584f4d)); put16(out+8,1);
        put_double(out+16,1024); put_double(out+24,640);
    } else if (stream == StreamHistory) emit_mark(out,record_cursor-1);
    else if (record_cursor == 1) {
        memset(out,0,size); out[0]=8; out[1]=bucket_fixture ? 3 : upper_fixture ? 4 : 1;
        out[2]=(upper_fixture || bucket_fixture) ? 1 : 0; put32(out+3,(uint32_t)mark_count);
        for (unsigned i=0;i<out[1];i++) { out[7+i*2]=1; out[8+i*2]=i==3 ? 50 : 100; }
        if (bucket_fixture) out[10]=50;
    } else {
        uint64_t first=(record_cursor-2)*BlockMarks;
        unsigned n=(unsigned)(mark_count-first < BlockMarks ? mark_count-first : BlockMarks);
        out[0]=9; put16(out+1,(uint16_t)n); out+=3;
        for (unsigned i=0;i<n;i++) {
            memset(out,0,24);
            if (upper_fixture) {
                uint64_t bucket=(first+i)*10/mark_count;
                out[0]=bucket==0 ? 0 : bucket==1 ? 1 : bucket<6 ? 2 : 3;
            }
            if (bucket_fixture) {
                uint64_t n=(mark_count-5)/4;
                out[0]=first+i<n ? 0 : first+i<mark_count-n ? 1 : 2;
            }
            emit_mark(out+24,first+i);
            out+=24+mark_size();
        }
    }
    record_cursor++; source_bytes+=(uint64_t)size; generation_ns+=now_ns()-start;
    return 1;
}
int32_t moxi_host_recovery_write(const void *bytes, int32_t size) {
    assert(size > 0); appended_records++; appended_bytes+=(uint64_t)size;
    if (size >= 16 && get32(bytes) == (uint32_t)size) {
        const uint8_t *data=bytes; unsigned n=get32(data+12); appended_points+=n;
        assert(size == (int32_t)(16+24*n));
        for (unsigned i=0;i<n;i++) {
            double w=get_double(data+32+24*i);
            if (w < appended_min_width) appended_min_width=w;
            if (w > appended_max_width) appended_max_width=w;
        }
    }
    const uint8_t *command=bytes;
    if (size >= 11 && command[0] == 81) {
        enum { X32=2, Y32=4, Width32=8, Flat=16 };
        unsigned flags=command[2], n=get32(command+7);
        unsigned xy=(flags & X32 ? 4 : 8)+(flags & Y32 ? 4 : 8);
        unsigned width=flags & Width32 ? 4 : 8;
        unsigned widths=flags & Flat ? 1 : n;
        assert(n && n <= 600000 && (unsigned)size == 11+n*xy+widths*width);
        appended_points+=n;
        for (unsigned i=0;i<widths;i++) {
            const uint8_t *field=command+11+xy+i*(xy+width);
            double w;
            if (flags & Width32) {
                float value; memcpy(&value,field,4); w=value;
            } else w=get_double(field);
            if (w < appended_min_width) appended_min_width=w;
            if (w > appended_max_width) appended_max_width=w;
        }
    }
    if (size >= 5 && size%4 == 1 && command[0] == 3) {
        erase_count=(uint64_t)(size-1)/4; erase_sum=erase_xor=0;
        memset(erase_set,0,sizeof erase_set);
        for (int32_t i=1;i<size;i+=4) {
            uint64_t slot=get32(command+i); erase_sum+=slot; erase_xor^=slot*UINT64_C(0x9e3779b185ebca87);
            assert(slot < MaximumMarks && !(erase_set[slot/8] & (1u<<(slot%8))));
            erase_set[slot/8] |= (uint8_t)(1u<<(slot%8));
        }
    }
    if (size == 33 && command[0] == 4) { point_slot=get32(command+1); point_vertex=get32(command+5); }
    if (write_journal) {
        uint64_t start=now_ns();
        MoxiInkJournalResult result=moxi_ink_journal_append(write_journal,bytes,(uint32_t)size);
        append_sync_ns+=now_ns()-start; assert(result == MOXI_INK_JOURNAL_OK);
    }
    return 1;
}
static void fill_color(CGContextRef g, uint32_t c, double a) {
    CGContextSetRGBFillColor(g,(c>>24)/255.,((c>>16)&255)/255.,((c>>8)&255)/255.,(c&255)/255.*a);
}
static void stroke_color(CGContextRef g, uint32_t c, float w, double a) {
    CGContextSetRGBStrokeColor(g,(c>>24)/255.,((c>>16)&255)/255.,((c>>8)&255)/255.,(c&255)/255.*a);
    CGContextSetLineWidth(g,w);
    CGContextSetLineCap(g,kCGLineCapRound);CGContextSetLineJoin(g,kCGLineJoinRound);
}
void moxi_host_begin(uint32_t color) {
    abi_begin(color); frame_paths=frame_discs=frame_quads=0; current=target;
    if (draw_pixels) { fill_color(current,color,1); CGContextFillRect(current,CGRectMake(0,0,CanvasWidth,CanvasHeight)); }
}
void moxi_host_clip(float x,float y,float w,float h,float radius) {
    abi_clip(x,y,w,h,radius);
    if (draw_pixels) { CGContextSaveGState(current); CGContextClipToRect(current,CGRectMake(x,y,w,h)); }
}
void moxi_host_pop_clip(void) { if (draw_pixels) CGContextRestoreGState(current); abi_pop_clip(); }
void moxi_host_rect(float x,float y,float w,float h,float r,uint32_t c) {
    abi_rect(x,y,w,h,r,c);
    if (draw_pixels) { fill_color(current,c,1); CGContextFillRect(current,CGRectMake(x,y,w,h)); }
}
void moxi_host_ellipse(float x,float y,float w,float h,uint32_t c) {
    abi_ellipse(x,y,w,h,c); if (clips) { frame_discs++; total_discs++; }
    if (draw_pixels) { fill_color(current,c,1); CGContextFillEllipseInRect(current,CGRectMake(x,y,w,h)); }
}
void moxi_host_stroke_ellipse(float x,float y,float w,float h,float sw,uint32_t c) {
    if (draw_pixels) { stroke_color(current,c,sw,1); CGContextStrokeEllipseInRect(current,CGRectMake(x,y,w,h)); }
}
void moxi_host_line(float x,float y,float xx,float yy,float w,uint32_t c) {
    if (draw_pixels) { stroke_color(current,c,w,1); CGContextSetLineCap(current,kCGLineCapRound); CGContextMoveToPoint(current,x,y); CGContextAddLineToPoint(current,xx,yy); CGContextStrokePath(current); }
}
void moxi_host_stroke_rounded_rect(float x,float y,float w,float h,float r,float sw,uint32_t c) {
    (void)r; if (draw_pixels) { stroke_color(current,c,sw,1); CGContextStrokeRect(current,CGRectMake(x,y,w,h)); }
}
static int path_even_odd;
void moxi_host_path_clip(void) {
    abi_path_clip();
    if (!draw_pixels) return;
    CGContextSaveGState(current);
    CGContextBeginPath(current);
    if (path) CGContextAddPath(current,path);
    if (path_even_odd) CGContextEOClip(current); else CGContextClip(current);
}
void moxi_host_path_even_odd(void) { path_even_odd=1; }
void moxi_host_path_begin(void) { path_even_odd=0; if (path) CGPathRelease(path); path=draw_pixels ? CGPathCreateMutable() : NULL; }
void moxi_host_path_move(float x,float y) { if (path) CGPathMoveToPoint(path,NULL,x,y); }
void moxi_host_path_line(float x,float y) { if (path) CGPathAddLineToPoint(path,NULL,x,y); }
void moxi_host_path_quad(float cx,float cy,float x,float y) { if (path) CGPathAddQuadCurveToPoint(path,NULL,cx,cy,x,y); }
void moxi_host_path_cubic(float cx,float cy,float dx,float dy,float x,float y) { if (path) CGPathAddCurveToPoint(path,NULL,cx,cy,dx,dy,x,y); }
void moxi_host_path_close(void) { frame_quads++; if (path) CGPathCloseSubpath(path); }
void moxi_host_path_paint(uint32_t fill,float fa,uint32_t stroke,float sw,float sa) {
    if (clips) { frame_paths++; total_paths++; }
    if (path) {
        if (fa > 0) { fill_color(current,fill,fa); CGContextAddPath(current,path); if (path_even_odd) CGContextEOFillPath(current); else CGContextFillPath(current); }
        if (sa > 0 && sw > 0) { stroke_color(current,stroke,sw,sa); CGContextAddPath(current,path); CGContextStrokePath(current); }
        CGPathRelease(path); path=NULL;
    }
}
void moxi_host_begin_ink_group(int32_t percent,int32_t mode);
void moxi_host_begin_ink_opacity(int32_t percent) {
    moxi_host_begin_ink_group(percent,0);
}
void moxi_host_begin_ink_group(int32_t percent,int32_t mode) {
    assert(in_group<2 && mode>=0 && mode<=15); in_group++; groups++;
    if (mode==kCGBlendModeMultiply) multiply_groups++;
    if (draw_pixels) { CGContextSaveGState(current); CGContextSetBlendMode(current,(CGBlendMode)mode); CGContextSetAlpha(current,percent/100.); CGContextBeginTransparencyLayer(current,NULL); }
}
void moxi_host_end_ink_opacity(void) {
    assert(in_group); in_group--;
    if (draw_pixels) { CGContextEndTransparencyLayer(current); CGContextRestoreGState(current); }
}
int64_t moxi_host_begin_ink_layer(uint64_t epoch,uint64_t count) {
    host_count=count;
    if (skip_loading_paint) return (int64_t)count;
    if (paint_mode == PaintFull) return -1;
    if (!draw_pixels) {
        if (cache_generation != epoch || cache_position > count) cache_position=0;
        cache_generation=epoch; cache_limit=count; cache_open=1;
        return (int64_t)cache_position;
    }
    MoxiInkCacheUpdate update;
    ink_cache = moxi_ink_surface(&surfaces,MOXI_INK_PRIMARY,CanvasWidth,CanvasHeight,pixel_scale,epoch);
    MoxiInkCacheResult result=moxi_ink_cache_begin(ink_cache,target,CanvasWidth,CanvasHeight,pixel_scale,epoch,count,&update);
    assert(result != MOXI_INK_CACHE_INVALID && result != MOXI_INK_CACHE_BYPASS);
    cache_open=1; current=update.count ? update.context : target;
    return (int64_t)(count-update.count);
}
int32_t moxi_host_end_ink_layer(uint64_t completed) {
    host_completed=completed;
    if (skip_loading_paint) return 1;
    assert(cache_open); cache_open=0;
    if (!draw_pixels) { cache_position=completed; return 1; }
    current=target;
    return moxi_ink_cache_end_prefix(ink_cache,completed) != MOXI_INK_CACHE_INVALID;
}
/* The second cache contains the translucent current layer or the upper stack. */
int32_t moxi_host_relabel_ink_layer(int32_t image, uint64_t epoch, uint64_t expected, uint64_t logical) {
    assert(image == 0 || image == 1);
    if (draw_pixels) return moxi_ink_cache_relabel(surfaces.slots[image],epoch,expected,logical);
    uint64_t *position = image ? &active_position : &cache_position;
    if ((image ? active_position_epoch : cache_generation) != epoch || *position != expected ||
            !logical || logical > expected) return 0;
    *position = logical;
    return 1;
}

int64_t moxi_host_begin_active_ink_layer(uint64_t epoch,uint64_t count) {
    assert(!active_open && !cache_open);
    if (skip_loading_paint) return (int64_t)count;
    active_count=count;
    if (paint_mode == PaintFull) { active_completed=count; return -1; }
    if (active_failed && active_failed_epoch == epoch) { active_completed=count;return -1; }
    active_failed=0;
    active_epoch=epoch;
    if (!draw_pixels) {
        if (active_position > count || active_position_epoch != epoch) active_position=0;
        active_position_epoch=epoch; active_open=1;
        return (int64_t)active_position;
    }
    if (!active_byte_limit && !surfaces.slots[MOXI_INK_AUXILIARY])
        surfaces.slots[MOXI_INK_AUXILIARY]=moxi_ink_cache_create(0);
    active_ink_cache=moxi_ink_surface(&surfaces,MOXI_INK_AUXILIARY,CanvasWidth,CanvasHeight,pixel_scale,epoch);
    assert(active_ink_cache);
    MoxiInkCacheUpdate update;
    MoxiInkCacheResult result=moxi_ink_cache_begin(active_ink_cache,current,
        CanvasWidth,CanvasHeight,pixel_scale,epoch,count,&update);
    assert(result != MOXI_INK_CACHE_INVALID);
    if (result == MOXI_INK_CACHE_BYPASS) {
        assert(moxi_ink_cache_end_prefix(active_ink_cache,count) == MOXI_INK_CACHE_BYPASS);
        active_completed=count; return -1;
    }
    active_open=1; active_target=current;
    if (update.count) current=update.context;
    return (int64_t)(count-update.count);
}
int32_t moxi_host_end_active_ink_layer(uint64_t completed) {
    if (skip_loading_paint) return 1;
    assert(active_open && completed <= active_count); active_open=0;
    active_completed=completed;
    if (!draw_pixels) { active_position=completed; return 1; }
    current=active_target; active_target=NULL;
    if (active_fail_once) {
        active_fail_once=0;
        assert(moxi_ink_cache_end_prefix(active_ink_cache,active_count+1) == MOXI_INK_CACHE_INVALID);
        active_failed=1;active_failed_epoch=active_epoch;active_completed=active_count;
        return 0;
    }
    MoxiInkCacheResult result=moxi_ink_cache_end_prefix(active_ink_cache,completed);
    if (result == MOXI_INK_CACHE_INVALID) {
        active_failed=1;active_failed_epoch=active_epoch;active_completed=active_count;return 0;
    }
    return 1;
}
int64_t moxi_host_begin_split_ink_layer(uint64_t epoch,uint64_t count) {
    assert(!active_open && !cache_open && in_group);
    if (skip_loading_paint) return (int64_t)count;
    if (!draw_pixels || paint_mode == PaintFull) return -1;
    MoxiInkCache *cache = moxi_ink_surface(&surfaces,MOXI_INK_SPLIT,
        CanvasWidth,CanvasHeight,pixel_scale,epoch);
    if (!cache) return -1;
    MoxiInkCacheUpdate update;
    MoxiInkCacheResult result = moxi_ink_cache_begin(cache,current,
        CanvasWidth,CanvasHeight,pixel_scale,epoch,count,&update);
    assert(result != MOXI_INK_CACHE_INVALID);
    if (result == MOXI_INK_CACHE_BYPASS) {
        moxi_ink_cache_end(cache);
        return -1;
    }
    split_count=count;
    split_target=current;
    if (update.count) current=update.context;
    return (int64_t)(count-update.count);
}
int32_t moxi_host_end_split_ink_layer(uint64_t completed) {
    if (skip_loading_paint) return 1;
    assert(split_target && completed<=split_count);
    current=split_target;
    split_target=NULL;
    split_completed=completed;
    return moxi_ink_cache_end_prefix(surfaces.slots[MOXI_INK_SPLIT],completed) != MOXI_INK_CACHE_INVALID;
}
int64_t moxi_host_begin_upper_ink_layer(uint64_t epoch,uint64_t count) {
    assert(!active_open && !cache_open && in_group<=2);
    if (skip_loading_paint) return (int64_t)count;
    upper_count=upper_completed=count;
    if (!draw_pixels || paint_mode == PaintFull) return -1;
    upper_cache=moxi_ink_surface(&surfaces,MOXI_INK_OVERLAY,CanvasWidth,CanvasHeight,pixel_scale,epoch);
    if (!upper_cache) return -1;
    MoxiInkCacheUpdate update;
    MoxiInkCacheResult result=moxi_ink_cache_begin(upper_cache,current,CanvasWidth,CanvasHeight,
        pixel_scale,epoch,count,&update);
    assert(result != MOXI_INK_CACHE_INVALID);
    if (result == MOXI_INK_CACHE_BYPASS) {
        moxi_ink_cache_end(upper_cache);
        return -1;
    }
    if (update.count) current=update.context;
    return (int64_t)(count-update.count);
}
int32_t moxi_host_end_upper_ink_layer(uint64_t completed) {
    if (skip_loading_paint) return 1;
    current=target;
    int ok=moxi_ink_cache_end_prefix(upper_cache,completed) != MOXI_INK_CACHE_INVALID;
    if (ok) upper_completed=completed;
    return ok;
}
static double run_frame(void) {
    uint64_t start=now_ns();
    @autoreleasepool {
        if (renew_frame_context && draw_pixels) {
            assert(!cache_open && !active_open && !in_group);
            CGContextRelease(target);
            CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
            target=CGBitmapContextCreate(NULL,CanvasWidth*pixel_scale,CanvasHeight*pixel_scale,
                8,CanvasWidth*pixel_scale*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
            CGColorSpaceRelease(space);assert(target);current=target;
            CGContextTranslateCTM(target,0,CanvasHeight*pixel_scale);
            CGContextScaleCTM(target,pixel_scale,-(double)pixel_scale);
        }
        split_count=split_completed=0;
        upper_count=upper_completed=active_count=active_completed=0;
        frame_requests_more=moxi_app_frame(CanvasWidth,CanvasHeight,0,0,1.f/60);
        if (draw_pixels) {
            CGContextFlush(target);
            (void)CGBitmapContextGetData(target);
        }
    }
    return (now_ns()-start)/1e6;
}
static double settle(uint64_t *frames) {
    uint64_t start=now_ns(); *frames=0;
    settle_max_ms=0;settle_over8=settle_over16=0;
    do {
        double ms=run_frame();if(ms>settle_max_ms)settle_max_ms=ms;
        settle_over8+=ms>8;settle_over16+=ms>16;
        ++*frames;assert(*frames < 100000);
    } while (host_completed < host_count);
    return (now_ns()-start)/1e6;
}
static void sample(uint32_t phase,uint64_t id,float x,float y,float pressure) {
    MoxiInkSample event={.sample_id=id,.timestamp=100+id/240.,.pointer_id=42,.phase=phase,
        .x=x,.y=y,.pressure=pressure,.altitude=1,.flags=MOXI_INK_PENCIL|MOXI_INK_PRESSURE};
    moxi_app_ink_input(&event);
}
static void action(int id) { moxi_app_input(MOXI_APP_ACTION,id,0,0); }
static void save_erase_set(const char *operation) {
    char filename[4096];
    int n=snprintf(filename,sizeof filename,"%s/sets-%" PRIu64 "-%s-%u-%s-%u-%s-%s.bin",
        output_directory,mark_count,layout_name,vertices,stream_name,pixel_scale,variant_name,operation);
    assert(n > 0 && n < (int)sizeof filename);
    FILE *file=fopen(filename,"wb"); assert(file);
    assert(fwrite(erase_set,1,sizeof erase_set,file) == sizeof erase_set);
    assert(fclose(file) == 0);
}
static uint64_t image_hash(void) {
    const uint8_t *bytes=CGBitmapContextGetData(target); size_t n=CGBitmapContextGetBytesPerRow(target)*CGBitmapContextGetHeight(target);
    uint64_t hash=UINT64_C(1469598103934665603);
    for (size_t i=0;i<n;i++) { hash^=bytes[i]; hash*=UINT64_C(1099511628211); }
    return hash;
}
static void save_preview(const char *label) {
    if (!draw_pixels || mark_count > 10000) return;
    char filename[4096];
    int n=snprintf(filename,sizeof filename,"%s/preview-%" PRIu64 "-%s-%u-%u-%s-%s.ppm",
        output_directory,mark_count,layout_name,vertices,pixel_scale,variant_name,label);
    assert(n > 0 && n < (int)sizeof filename);
    FILE *file=fopen(filename,"wb"); assert(file);
    unsigned side=256*pixel_scale;
    assert(fprintf(file,"P6\n%u %u\n255\n",side,side)>0);
    const uint8_t *data=CGBitmapContextGetData(target);
    size_t stride=CGBitmapContextGetBytesPerRow(target);
    for (unsigned y=0;y<side;y++) for (unsigned x=0;x<side;x++) {
        const uint8_t *pixel=data+(260*pixel_scale+y)*stride+(400*pixel_scale+x)*4;
        assert(fwrite(pixel,1,3,file)==3);
    }
    assert(fclose(file)==0);
}
/* Compare this same live app state with all cache hooks bypassed. */
static void check_bucket_cells(int red);
static uint64_t compare_scene(const char *label, int expected_red) {
    char operation[96];
    double first=run_frame();
    if (!strcmp(label,"lift")) assert(frame_discs > 0 && frame_discs < 400);
    snprintf(operation,sizeof operation,"%s_first",label);
    report(operation,first,1,frame_paths,frame_discs);
    uint64_t start=now_ns(),frames=0,before_paths=total_paths,before_discs=total_discs;
    while (host_completed < host_count || active_completed < active_count || upper_completed < upper_count || split_completed < split_count) {
        assert(frame_requests_more && frames < 100000);
        run_frame();frames++;
    }
    snprintf(operation,sizeof operation,"%s_remaining",label);
    report(operation,(now_ns()-start)/1e6,frames,total_paths-before_paths,total_discs-before_discs);
    for (int i=0;i<3;i++) {
        double elapsed=run_frame(); snprintf(operation,sizeof operation,"%s_hit",label);
        report(operation,elapsed,1,frame_paths,frame_discs);
    }
    if (expected_red) check_bucket_cells(expected_red);
    size_t bytes=CGBitmapContextGetBytesPerRow(target)*CGBitmapContextGetHeight(target);
    uint8_t *cached=malloc(bytes); assert(cached);
    memcpy(cached,CGBitmapContextGetData(target),bytes);
    uint64_t cached_hash=image_hash();
    if (!strcmp(label,"predicted") || !strcmp(label,"cancel")) save_preview(label);
    paint_mode=PaintFull;
    double full=run_frame(); snprintf(operation,sizeof operation,"%s_full",label);
    report(operation,full,1,frame_paths,frame_discs);
    const uint8_t *direct=CGBitmapContextGetData(target);
    uint64_t changed=0,difference=0;unsigned maximum=0;
    for (size_t i=0;i<bytes;i++) {
        unsigned delta=(unsigned)abs((int)cached[i]-(int)direct[i]);
        changed+=delta!=0;difference+=delta;if(delta>maximum)maximum=delta;
    }
    fprintf(stderr,"scene %s cached=%016" PRIx64 " direct=%016" PRIx64 " changed=%" PRIu64 " max=%u mean=%.9f bytes=%zu\n",
        label,cached_hash,image_hash(),changed,maximum,(double)difference/bytes,bytes);
    assert(!draw_pixels || maximum <= 16);
    free(cached);paint_mode=PaintCache;
    return cached_hash;
}
static uint64_t check_scene(const char *label) {
    return compare_scene(label,0);
}

// Probe both cells after compositing the half-opacity preview onto white.
static void check_bucket_cells(int red) {
    const uint8_t *base=CGBitmapContextGetData(target);
    size_t row=CGBitmapContextGetBytesPerRow(target);
    for (unsigned x=300;x<600;x+=230) {
        const uint8_t *pixel=base+(CanvasHeight-600)*pixel_scale*row+x*pixel_scale*4;
        assert(abs(pixel[0]-red) <= 1);
        if (red==255) assert(pixel[0]==255 && pixel[1]==255 && pixel[2]==255);
    }
}

static void bucket_scenario(void) {
    enum { Edit = 107, Box = 152, Bucket = 513, Red = 517, Gold = 518, Cancel = 522 };
    skip_loading_paint=0;
    run_frame();
    action(Edit);
    action(Box);
    sample(MOXI_INK_BEGIN,1,145,480,.7f);
    sample(MOXI_INK_END,2,690,735,.7f);
    uint64_t frames=0;
    do {
        assert(++frames<10000);
        run_frame();
    } while (frame_requests_more);
    action(Bucket);
    run_frame();
    while (frame_requests_more) {
        assert(++frames<10000);
        run_frame();
    }
    uint64_t n=(mark_count-5)/4;
    assert(host_count==n && active_count==n+5 && upper_count==n && split_count==n);
    for (unsigned i=0;i<MOXI_INK_SURFACE_COUNT;++i)
        assert(moxi_ink_cache_stats(surfaces.slots[i]).committed_count >= (mark_count-5)/4);
    for (int i=0;i<2;++i) {
        action(i ? Gold : Red);
        sample(MOXI_INK_BEGIN,3+i*2,175,600,.7f);
        sample(MOXI_INK_END,4+i*2,655,600,.7f);
        double elapsed=run_frame();
        report(i ? "bucket_gold" : "bucket_red",elapsed,1,frame_paths,frame_discs);
        assert(!frame_requests_more && frame_paths==2 && !frame_discs);
        check_bucket_cells(i ? 243 : 233);
    }
    compare_scene("bucket_warm",243);
    moxi_ink_surfaces_pressure(&surfaces);
    compare_scene("bucket_warning",243);
    assert(!moxi_ink_cache_stats(surfaces.slots[MOXI_INK_SPLIT]).reserved_bytes);
    check_bucket_cells(243);
    action(Red);
    sample(MOXI_INK_BEGIN,7,175,600,.7f);
    sample(MOXI_INK_END,8,655,600,.7f);
    compare_scene("bucket_recolor",233);
    check_bucket_cells(233);
    action(Cancel);
    compare_scene("bucket_cancel",255);
    check_bucket_cells(255);
}

static void predicted_sample(uint64_t id,float x,float y,float pressure) {
    MoxiInkSample event={.sample_id=id,.timestamp=100+id/240.,.pointer_id=42,.phase=MOXI_INK_UPDATE,
        .x=x,.y=y,.pressure=pressure,.altitude=1,
        .flags=MOXI_INK_PENCIL|MOXI_INK_PRESSURE|MOXI_INK_PREDICTED};
    moxi_app_ink_input(&event);
}
static void loop_samples(unsigned first, unsigned stop) {
    for (unsigned id=first;id<=stop;id++) {
        double t=(id-1)*.0125;
        sample(id==1 ? MOXI_INK_BEGIN : MOXI_INK_UPDATE,id,
               512+260*sin(t*.7),385+145*sin(t),.6+.4*sin(t*.43));
    }
}
/* Exercise real cache hooks and compare against a fresh, direct render at
 * every lifecycle transition. The full-pressure vector stream is the oracle
 * for recovery. Predictions and cancelled strokes may never be serialized. */
static void long_scenario(int translucent) {
    run_frame();skip_loading_paint=0;
    if(translucent) action(114);
    uint64_t idle=check_scene("idle"),before=appended_points;
    loop_samples(1,392);
    check_scene("short_limit");
    loop_samples(393,393);
    check_scene("first_block");
    loop_samples(394,3000);
    predicted_sample(3001,540,400,.1f);
    check_scene("preview");
    sample(MOXI_INK_PREDICTIONS_CLEAR,3001,532,390,.9f);
    sample(MOXI_INK_ESTIMATE_UPDATE,2998,510,480,.75f);
    check_scene("correction");
    sample(MOXI_INK_CANCEL,3001,532,390,.9f);
    assert(check_scene("cancelled")==idle && appended_points==before);
    loop_samples(1,30000);
    check_scene("long_live");
    double tail=run_frame();
    report("mutable_tail",tail,1,frame_paths,frame_discs);
    assert(frame_discs>0 && frame_discs<400);
    predicted_sample(30001,520,390,.9f);run_frame();
    sample(MOXI_INK_END,30001,560,380,.3f);
    uint64_t committed=check_scene("lift");
    assert(committed!=idle && appended_points-before==30001);
    /* Force deletion of all retained pixels and reconstruct the final path. */
    moxi_ink_cache_purge(ink_cache);
    if(active_ink_cache) moxi_ink_cache_purge(active_ink_cache);
    assert(check_scene("purged")==committed);
    action(101);assert(check_scene("undo")==idle);
    action(102);assert(check_scene("redo")==committed);
    loop_samples(1,4200);run_frame();
    sample(MOXI_INK_END,4201,540,380,.5f);
    loop_samples(1,800);
    check_scene("next_before_frame");
    sample(MOXI_INK_CANCEL,801,520,380,.5f);
    check_scene("next_cancel");
    action(101);assert(check_scene("undo_next")==committed);
    loop_samples(1,4200);run_frame();
    sample(MOXI_INK_END,4201,540,380,.5f);
    loop_samples(1,30);
    sample(MOXI_INK_END,31,460,460,.9f);
    check_scene("two_lifts");
    action(101);action(101);assert(check_scene("undo_both")==committed);
}
/* The author stream and painter share no test-only hooks. Replay an
 * immutable page, add ordinary pressure strokes and traverse just the
 * eligible suffix. Use cached pixel equality for both directions. */
static void recent_scenario(void) {
    run_frame(); skip_loading_paint=0;
    uint64_t frames=0,start=now_ns();
    double worst=0;
    do {
        double elapsed=run_frame();
        if (elapsed>worst)worst=elapsed;
        ++frames;
        assert(frames<100000);
    } while (frame_requests_more);
    report("recent_cold",(now_ns()-start)/1e6,frames,total_paths,total_discs);
    report("recent_cold_slowest",worst,1,0,0);
    assert(host_completed==mark_count);
    uint64_t hashes[5]={image_hash()},serial=1;
    for(unsigned i=1;i<=4;i++) {
        for(int j=0;j<13;j++) {
            sample(!j ? MOXI_INK_BEGIN : j==12 ? MOXI_INK_END : MOXI_INK_UPDATE,
                   serial++,380+12*j,250+i*40+j,.65f);
        }
        double elapsed=run_frame();
        report("recent_append",elapsed,1,frame_paths,frame_discs);
        assert(host_completed==mark_count && frame_discs==13*i && !frame_requests_more);
        hashes[i]=image_hash(); assert(hashes[i]!=hashes[i-1]);
    }
    for(int step=0;step<8;step++) {
        int undo=step<4;
        unsigned visible=undo ? 3-step : step-3;
        start=now_ns();
        action(undo?101:102);
        run_frame();
        report(undo?"recent_undo":"recent_redo",(now_ns()-start)/1e6,1,frame_paths,frame_discs);
        assert(!frame_requests_more && host_completed==mark_count && frame_discs==13*visible);
        assert(image_hash()==hashes[visible]);
    }
    action(101); action(101);
    sample(MOXI_INK_BEGIN,serial++,481,342,.4f);
    sample(MOXI_INK_END,serial++,535,366,.8f);
    run_frame();
    assert(!frame_requests_more && host_completed==mark_count && frame_discs==28);
    assert(!(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_REDO)));
    uint64_t branch=image_hash(); assert(branch!=hashes[3]);
    action(101);run_frame();assert(image_hash()==hashes[2]);
    action(102);run_frame();assert(image_hash()==branch);
    if(mark_count<=100000) {
        assert(check_scene("recent_branch")==branch);
        // The 17th point forces this stroke and the entire older tail into
        // the bitmap. Undo crosses that boundary and requires a new epoch.
        loop_samples(1,16);
        sample(MOXI_INK_END,17,550,415,.2f);
        run_frame();
        assert(host_completed==mark_count+4);
        action(101);run_frame();
        assert(host_count==mark_count);
        while(frame_requests_more)run_frame();
        assert(image_hash()==branch);
    }
}
/* Two equally sized colors, each with independent geometry. Exercise the
 * real input, selection, journal serializer and history without pixel costs. */
static void matching_scenario(void) {
    run_frame();
    action(117);
    sample(MOXI_INK_BEGIN,1,512,382,.5f);
    sample(MOXI_INK_END,2,512,382,.5f);
    run_frame();
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DELETE));
    action(169);
    moxi_app_input(MOXI_APP_SHORTCUT,MOXI_INK_COMMAND_ESCAPE,0,0);
    run_frame();
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DUPLICATE));
    uint64_t start=now_ns(), callbacks=0;
    action(169);
    double worst=0;
    do {
        double elapsed=run_frame(); if(elapsed>worst)worst=elapsed;
        assert(++callbacks<=64);
    } while(frame_requests_more);
    report("match",(now_ns()-start)/1e6,callbacks,0,0);
    report("match_slowest_frame",worst,1,0,0);
    assert(!(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DUPLICATE)));
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_DELETE));
    start=now_ns();
    action(153);
    report("delete_matched",(now_ns()-start)/1e6,1,0,erase_count);
    assert(erase_count==mark_count/2);
    unsigned parity=(erase_set[0]&1)?0:1;
    for (uint64_t i=0;i<mark_count;++i)
        assert(!!(erase_set[i/8]&(1u<<(i%8))) == ((i&1)==parity));
    assert(appended_records==1 && appended_bytes==1+4*erase_count);
    run_frame();
    start=now_ns(); action(101);
    report("undo_matched",(now_ns()-start)/1e6,1,0,0);
    assert(appended_records==2 && appended_bytes==2+4*erase_count);
    run_frame();
    assert(ink_keys & moxi_ink_command_mask(MOXI_INK_COMMAND_REDO));
}

static void stroke_limit_scenario(void) {
    run_frame();skip_loading_paint=0;run_frame();
    const unsigned limit=600000; /* editable SVG per-mark bound */
    uint64_t before=appended_points;
    loop_samples(1,limit+20);
    predicted_sample(limit+21,500,386,.7f);
    sample(MOXI_INK_ESTIMATE_UPDATE,limit,512,386,.8f);
    run_frame();
    assert(strstr(ink_notice,"Stroke full") && frame_discs==limit);
    sample(MOXI_INK_CANCEL,limit+22,520,380,.5f);
    run_frame();
    assert(appended_points==before && !strstr(ink_notice,"Stroke full"));
    loop_samples(1,limit+20);
    sample(MOXI_INK_END,limit+21,524,398,.3f);
    assert(appended_points-before==limit);
    report("stroke_payload_bytes",0,0,0,appended_bytes);
    run_frame();assert(!strstr(ink_notice,"Stroke full"));
    sample(MOXI_INK_BEGIN,1,512,386,.8f);
    sample(MOXI_INK_END,2,520,388,.7f);
    assert(appended_points-before==limit+2);
    report("stroke_limit",0,0,0,appended_points-before);
}
static void translucent_scenario(void) {
    skip_loading_paint=1;run_frame();skip_loading_paint=0;
    action(114);
    uint64_t idle=check_scene("idle");
    uint64_t serial=20000000;
    if(cold_edits) {
        if(active_ink_cache)moxi_ink_cache_purge(active_ink_cache);
        moxi_ink_cache_purge(ink_cache);run_frame();
        sample(MOXI_INK_BEGIN,serial++,512,382,.2f);
        sample(MOXI_INK_UPDATE,serial++,532,390,.9f);run_frame();
        predicted_sample(serial++,550,400,.8f);run_frame();
        sample(MOXI_INK_PREDICTIONS_CLEAR,serial++,532,390,.9f);
        sample(MOXI_INK_CANCEL,serial++,532,390,.9f);
        assert(check_scene("cold_cancel")==idle);
        if(active_ink_cache)moxi_ink_cache_purge(active_ink_cache);
        moxi_ink_cache_purge(ink_cache);run_frame();
        sample(MOXI_INK_BEGIN,serial++,512,382,.2f);
        sample(MOXI_INK_UPDATE,serial++,532,390,.9f);
        sample(MOXI_INK_END,serial++,542,395,.7f);run_frame();
        action(101);assert(check_scene("cold_append_undo")==idle);
        action(102);check_scene("cold_redo");
        action(114);check_scene("opacity25");
        action(114);check_scene("opacity100");
        action(114);check_scene("opacity50_again");
        pressure_snapshot("cold_edits_complete");return;
    }
    sample(MOXI_INK_BEGIN,serial++,512,382,.2f);
    uint64_t update_id=serial++;
    sample(MOXI_INK_UPDATE,update_id,532,390,.9f);
    uint64_t live=check_scene("live");
    predicted_sample(serial++,550,400,.8f);
    uint64_t predicted=check_scene("predicted");
    assert(!draw_pixels || predicted != live);
    sample(MOXI_INK_PREDICTIONS_CLEAR,serial++,532,390,.9f);
    assert(check_scene("predictions_cleared") == live);
    sample(MOXI_INK_ESTIMATE_UPDATE,update_id,530,388,.6f);
    check_scene("corrected");
    sample(MOXI_INK_CANCEL,serial++,530,388,.6f);
    assert(check_scene("cancel") == idle);
    sample(MOXI_INK_BEGIN,serial++,512,382,.2f);
    sample(MOXI_INK_UPDATE,serial++,532,390,.9f);
    sample(MOXI_INK_END,serial++,542,395,.7f);
    check_scene("append");
    action(101);assert(check_scene("undo") == idle);
    action(102);check_scene("redo");
    if (active_ink_cache) moxi_ink_cache_purge(active_ink_cache);
    moxi_ink_cache_purge(ink_cache);check_scene("purge");
    action(109);check_scene("earlier_translucent_layer");
    sample(MOXI_INK_BEGIN,serial++,510,383,.9f);
    sample(MOXI_INK_UPDATE,serial++,540,390,.3f);
    sample(MOXI_INK_END,serial++,548,399,.7f);
    action(114);check_scene("two_translucent_layers");
    action(110);check_scene("layer_down");
    action(111);check_scene("layer_up");
    action(106);check_scene("zoom");
    for (unsigned batch=0;batch<soak_frames/20;batch++) {
        uint64_t start=now_ns(),paths_before=total_paths,discs_before=total_discs;
        for (unsigned i=0;i<20;i++)run_frame();
        report("soak_20",(now_ns()-start)/1e6,20,total_paths-paths_before,total_discs-discs_before);
        if (resident() > UINT64_C(384)*1024*1024 || footprint() > UINT64_C(256)*1024*1024) {
            fprintf(stderr,"bounded soak stopped at memory guard\n");break;
        }
    }
    pressure_snapshot("translucent_complete");
}
typedef struct { double x,y; } ProbePoint;
/* Direct CoreGraphics transcription of Page.draw's Float32 screen projection.
 * This is a geometry probe; it excludes Mojo/ABI dispatch and app UI work. */
static void probe_stroke(CGContextRef g,const ProbePoint *points,unsigned count,
                         float width,uint32_t color,int round) {
    fill_color(g,color,1);
    if (round && count>1) {
        stroke_color(g,color,width,1);
        CGContextSetLineJoin(g,kCGLineJoinRound);CGContextSetLineCap(g,kCGLineCapRound);
        CGContextBeginPath(g);
        CGContextMoveToPoint(g,(float)points[0].x,(float)points[0].y);
        for(unsigned i=1;i<count;i++)CGContextAddLineToPoint(g,(float)points[i].x,(float)points[i].y);
        CGContextStrokePath(g);return;
    }
    if(count>1) {
        CGMutablePathRef strips=CGPathCreateMutable();
        for(unsigned i=1;i<count;i++) {
            double dx=points[i].x-points[i-1].x,dy=points[i].y-points[i-1].y;
            double length=hypot(dx,dy),nx=0,ny=1;
            if(length>1e-12){nx=-dy/length;ny=dx/length;}
            double rx=nx*width/2,ry=ny*width/2;
            CGPathMoveToPoint(strips,NULL,(float)(points[i-1].x+rx),(float)(points[i-1].y+ry));
            CGPathAddLineToPoint(strips,NULL,(float)(points[i-1].x-rx),(float)(points[i-1].y-ry));
            CGPathAddLineToPoint(strips,NULL,(float)(points[i].x-rx),(float)(points[i].y-ry));
            CGPathAddLineToPoint(strips,NULL,(float)(points[i].x+rx),(float)(points[i].y+ry));
            CGPathCloseSubpath(strips);
        }
        CGContextAddPath(g,strips);CGContextFillPath(g);CGPathRelease(strips);
    }
    for(unsigned i=0;i<count;i++) {
        float x=(float)points[i].x-width/2,y=(float)points[i].y-width/2;
        CGContextFillEllipseInRect(g,CGRectMake(x,y,width,width));
    }
}
static double probe_render(CGContextRef g,const ProbePoint *p,unsigned count,
                           float width,uint32_t color,int round) {
    CGContextClearRect(g,CGRectMake(0,0,CanvasWidth,CanvasHeight));
    uint64_t start=now_ns();probe_stroke(g,p,count,width,color,round);CGContextFlush(g);
    (void)CGBitmapContextGetData(g);return(now_ns()-start)/1e6;
}
static int geometry_probe(unsigned scale,const char *directory) {
    assert(scale==1 || scale==2);
    enum { MaximumProbePoints=4096 };
    ProbePoint points[MaximumProbePoints];
    static const struct {const char *name;unsigned points;float width;uint8_t alpha;} cases[]={
        {"line",2,4,255},{"thin_line",2,.8f,255},{"corner",3,12,255},
        {"retrace",64,4,255},{"zero",32,4,255},{"one",1,4,255},
        {"sparse1024",1024,4,255},{"dense1024",1024,4,255},
        {"dense4096",4096,4,255},{"alpha_retrace",64,4,128}};
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef g=CGBitmapContextCreate(NULL,CanvasWidth*scale,CanvasHeight*scale,8,
        CanvasWidth*scale*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);assert(g);
    CGContextTranslateCTM(g,0,CanvasHeight*scale);CGContextScaleCTM(g,scale,-(double)scale);
    size_t bytes=CGBitmapContextGetBytesPerRow(g)*CGBitmapContextGetHeight(g);
    uint8_t *reference=malloc(bytes);assert(reference);
    printf("shape,points,scale,width,alpha,strips_ms,round_ms,samples,max_diff,mean_diff,changed,over4,rss_bytes,footprint_bytes\n");
    for(unsigned c=0;c<sizeof cases/sizeof cases[0];c++) {
        unsigned count=cases[c].points;
        for(unsigned i=0;i<count;i++) {
            if(strstr(cases[c].name,"retrace"))points[i]=(ProbePoint){128.25+768*(i&1),384.25};
            else if(!strcmp(cases[c].name,"zero") || !strcmp(cases[c].name,"one"))points[i]=(ProbePoint){512.25,384.25};
            else if(!strcmp(cases[c].name,"corner"))points[i]=(ProbePoint){128.25+384*i,i==1?100.25:600.25};
            else if(strstr(cases[c].name,"dense"))points[i]=(ProbePoint){506.25+6*sin(i*2.3999632297),378.25+6*cos(i*1.6180339887)};
            else if(!strcmp(cases[c].name,"sparse1024"))points[i]=(ProbePoint){112.25+800.*i/(count-1),384.25+270*sin(i*.05)};
            else points[i]=(ProbePoint){128.25+768.*i/(count>1?count-1:1),384.25+63.*i};
        }
        uint32_t color=UINT32_C(0x315DC600)|cases[c].alpha;
        double baseline=probe_render(g,points,count,cases[c].width,color,0);
        memcpy(reference,CGBitmapContextGetData(g),bytes);
        double alternate=probe_render(g,points,count,cases[c].width,color,1);
        const uint8_t *result=CGBitmapContextGetData(g);uint64_t changed=0,sum=0,over4=0;unsigned maximum=0;
        for(size_t i=0;i<bytes;i++) {unsigned d=(unsigned)abs(reference[i]-result[i]);changed+=d!=0;sum+=d;over4+=d>4;if(d>maximum)maximum=d;}
        unsigned samples=1;
        if(baseline<250 && alternate<250) {
            double a[3]={baseline,0,0},b[3]={alternate,0,0};samples=3;
            for(unsigned j=1;j<3;j++){a[j]=probe_render(g,points,count,cases[c].width,color,0);b[j]=probe_render(g,points,count,cases[c].width,color,1);}
            for(unsigned j=0;j<3;j++)for(unsigned k=j+1;k<3;k++){if(a[k]<a[j]){double t=a[k];a[k]=a[j];a[j]=t;}if(b[k]<b[j]){double t=b[k];b[k]=b[j];b[j]=t;}}
            baseline=a[1];alternate=b[1];
        }
        printf("%s,%u,%u,%g,%u,%.6f,%.6f,%u,%u,%.9f,%" PRIu64 ",%" PRIu64 ",%" PRIu64 ",%" PRIu64 "\n",
            cases[c].name,count,scale,cases[c].width,cases[c].alpha,baseline,alternate,samples,maximum,(double)sum/bytes,changed,over4,resident(),footprint());fflush(stdout);
        if(!strcmp(cases[c].name,"corner") || !strcmp(cases[c].name,"alpha_retrace")) {
            char filename[4096];int n=snprintf(filename,sizeof filename,"%s/geometry-%s-%u.rgba",directory,cases[c].name,scale);
            assert(n>0 && n<(int)sizeof filename);FILE *f=fopen(filename,"wb");assert(f);
            assert(fwrite(reference,1,bytes,f)==bytes);assert(fwrite(CGBitmapContextGetData(g),1,bytes,f)==bytes);assert(!fclose(f));
        }
    }
    free(reference);CGContextRelease(g);return 0;
}
/* Write to a unique, empty directory under output, never to an existing
 * app container. A real journal lets the simulator test native cold replay. */
static int write_fixture(void) {
    const uint64_t maximum=128u*1024u*1024u;
    uint64_t expected=16+24+32+24+9+(mark_count+BlockMarks-1)/BlockMarks*(24+3)
                      +mark_count*(24+mark_size());
    if(stream!=StreamBase || expected>maximum) {
        fprintf(stderr,"Use a base stream that fits the 128 MiB journal.\n");
        return 2;
    }
    char directory[]="output/ink-fixture-XXXXXX", file[128];
    if(!mkdtemp(directory)) { perror("Cannot create fixture");return 1; }
    snprintf(file,sizeof file,"%s/Working Drawing.journal",directory);
    MoxiInkJournal *log=NULL;
    MoxiInkJournalResult result=moxi_ink_journal_open(file,16u*1024u*1024u,&log);
    uint8_t frame[BlockMarks*(24+16+24*MaxPoints)+3];
    int32_t size;
    while(result==MOXI_INK_JOURNAL_OK && (size=moxi_host_recovery_next())>0) {
        assert((size_t)size<=sizeof frame);
        assert(moxi_host_recovery_read(frame,size));
        result=moxi_ink_journal_append_limited(log,frame,(uint32_t)size,maximum);
    }
    if(log) moxi_ink_journal_close(log);
    if(result==MOXI_INK_JOURNAL_OK)
        result=moxi_ink_journal_open(file,16u*1024u*1024u,&log);
    if(result==MOXI_INK_JOURNAL_OK) {
        MoxiInkJournalInfo info=moxi_ink_journal_info(log);
        moxi_ink_journal_close(log);
        if(info.file_bytes==expected && info.tail==MOXI_INK_JOURNAL_CLEAN && info.record_count==record_cursor) {
            printf("%s (%" PRIu64 " marks, %" PRIu64 " bytes)\n",file,mark_count,expected);
            return 0;
        }
    }
    fprintf(stderr,"Fixture failed validation in %s (%d)\n",directory,result);
    unlink(file); rmdir(directory);return 1;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        if(argc==4 && !strcmp(argv[1],"geometry"))return geometry_probe((unsigned)strtoul(argv[2],NULL,10),argv[3]);
        if (argc != 8 && argc != 9) {
            fprintf(stderr,"usage: %s MARKS spread|dense|edges|edgegroups POINTS history|base SCALE pixels|count OUTPUT_DIR [queries|opacity|upper|long|long-opacity|stroke-limit|match|recent|fixture|bucket|translucent|translucent-bypass]\n",argv[0]); return 2;
        }
        mark_count=strtoull(argv[1],NULL,10); assert(mark_count <= MaximumMarks);
        output_directory=argv[7];
        variant_name=strrchr(argv[0],'/'); variant_name=variant_name ? variant_name+1 : argv[0];
        layout_name=argv[2]; layout=!strcmp(layout_name,"dense") ? LayoutDense : !strcmp(layout_name,"edges") ? LayoutEdges : !strcmp(layout_name,"edgegroups") ? LayoutEdgeGroups : LayoutSpread;
        vertices=(unsigned)strtoul(argv[3],NULL,10); assert(vertices >= 2 && vertices <= MaxPoints);
        stream_name=argv[4]; stream=!strcmp(stream_name,"base") ? StreamBase : StreamHistory;
        pixel_scale=(unsigned)strtoul(argv[5],NULL,10); assert(pixel_scale == 1 || pixel_scale == 2);
        draw_pixels=!strcmp(argv[6],"pixels");
        if(argc==9 && !strcmp(argv[8],"fixture"))return write_fixture();
        bucket_fixture=argc==9 && !strcmp(argv[8],"bucket");
        if (bucket_fixture) {
            assert(draw_pixels && stream==StreamBase && vertices==2 && pixel_scale==2);
            assert(mark_count>=4005 && mark_count<=64005 && (mark_count-5)%4==0);
            CanvasWidth=834; CanvasHeight=1210;
        }
        upper_fixture=argc==9 && !strcmp(argv[8],"upper");
        assert(!upper_fixture || stream==StreamBase);
        uniform_source=argc==9 && !strcmp(argv[8],"uniform");
        CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
        target=CGBitmapContextCreate(NULL,CanvasWidth*pixel_scale,CanvasHeight*pixel_scale,8,CanvasWidth*pixel_scale*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space); assert(target); current=target;
        CGContextTranslateCTM(target,0,CanvasHeight*pixel_scale); CGContextScaleCTM(target,pixel_scale,-(double)pixel_scale);
        printf("marks,layout,points,stream,scale,operation,ms,frames,paths,discs,rss_bytes,footprint_bytes,peak_rss_bytes,cache_reserved_bytes,completed\n");
        report("baseline",0,0,0,0);
        pressure_snapshot("baseline");
        uint64_t start=now_ns(),loading_frames=0; double max_loading_ms=0;
        /* Keep the final replay frame from painting the first cache chunk, so
         * replay and first publication have separate measured boundaries. */
        skip_loading_paint=1;
        moxi_app_reset();
        while (moxi_host_recovery_next() > 0) {
            double elapsed=run_frame(); if (elapsed > max_loading_ms) max_loading_ms=elapsed;
            loading_frames++; assert(loading_frames < 1000000);
        }
        double replay=(now_ns()-start)/1e6;
        report("replay_no_ink_publication",replay,loading_frames,total_paths,total_discs);
        report("replay_max_frame",max_loading_ms,1,frame_paths,frame_discs);
        report("source_generation",generation_ns/1e6,record_cursor,source_bytes,0);
        int queries_only=argc == 9 && !strcmp(argv[8],"queries");
        if (bucket_fixture) {
            bucket_scenario();
            moxi_app_destroy();
            if(path)CGPathRelease(path);
            moxi_ink_surfaces_destroy(&surfaces);CGContextRelease(target);
            return 0;
        }
        if(argc==9 && !strcmp(argv[8],"recent")) {
            assert(draw_pixels && stream==StreamBase && mark_count>=1024 && mark_count<=MaximumMarks-4);
            recent_scenario();
            moxi_app_destroy();
            if(path)CGPathRelease(path);
            moxi_ink_surfaces_destroy(&surfaces);CGContextRelease(target);
            return 0;
        }
        if(argc==9 && !strcmp(argv[8],"match")) {
            assert(!draw_pixels && stream==StreamBase && mark_count==999900 && vertices==2 && layout==LayoutSpread);
            matching_scenario();
            moxi_app_destroy();
            if(path)CGPathRelease(path);
            moxi_ink_surfaces_destroy(&surfaces);CGContextRelease(target);
            return 0;
        }
        if(argc==9 && !strcmp(argv[8],"stroke-limit")) {
            assert(!draw_pixels && mark_count==1 && vertices==2 && layout==LayoutSpread);
            stroke_limit_scenario();
            moxi_app_destroy();
            if(path)CGPathRelease(path);
            moxi_ink_surfaces_destroy(&surfaces);CGContextRelease(target);
            return 0;
        }
        if (argc == 9 && (!strcmp(argv[8],"long") || !strcmp(argv[8],"long-opacity"))) {
            assert(draw_pixels && mark_count<=MaximumMarks-2);
            long_scenario(!strcmp(argv[8],"long-opacity"));
            moxi_app_destroy();
            if(path)CGPathRelease(path);
            moxi_ink_surfaces_destroy(&surfaces);CGContextRelease(target);
            return 0;
        }
        if (argc == 9 && (!strcmp(argv[8],"translucent") || !strcmp(argv[8],"translucent-bypass") ||
            !strcmp(argv[8],"translucent-soak") || !strcmp(argv[8],"translucent-fresh") ||
            !strcmp(argv[8],"translucent-failure") || !strcmp(argv[8],"translucent-cold"))) {
            if (!strcmp(argv[8],"translucent-bypass")) active_byte_limit=0;
            active_fail_once=!strcmp(argv[8],"translucent-failure");
            cold_edits=!strcmp(argv[8],"translucent-cold");
            if (!strcmp(argv[8],"translucent-soak") || !strcmp(argv[8],"translucent-fresh"))soak_frames=200;
            renew_frame_context=!strcmp(argv[8],"translucent-fresh");
            translucent_scenario();
            start=now_ns();moxi_app_destroy();report("destroy",(now_ns()-start)/1e6,1,0,0);
            if(path)CGPathRelease(path);
            moxi_ink_surfaces_destroy(&surfaces);CGContextRelease(target);
            return 0;
        }
        if (upper_fixture || (argc == 9 && !strcmp(argv[8],"opacity"))) {
            run_frame();
            skip_loading_paint=0;
            if (upper_fixture) {
                uint64_t idle=check_scene("upper");
                sample(MOXI_INK_BEGIN,1,512,382,.2f);
                sample(MOXI_INK_UPDATE,2,532,390,.9f);
                check_scene("under_live");
                sample(MOXI_INK_CANCEL,3,532,390,.9f);
                assert(check_scene("under_cancel")==idle);
                sample(MOXI_INK_BEGIN,4,508,380,.4f);
                sample(MOXI_INK_END,5,545,390,.9f);
                uint64_t append=check_scene("under_append");
                action(101);assert(check_scene("under_undo")==idle);
                action(102);assert(check_scene("under_redo")==append);
                action(114);
                uint64_t semi=check_scene("under_opacity50");
                sample(MOXI_INK_BEGIN,6,512,382,.2f);
                sample(MOXI_INK_UPDATE,7,532,390,.9f);
                check_scene("under_opacity_live");
                sample(MOXI_INK_CANCEL,8,532,390,.9f);
                assert(check_scene("under_opacity_cancel")==semi);
                /* Blend the next layer over live ink, including the third cache. */
                action(111);action(108);action(238);action(542);action(243);action(108);action(110);
                uint64_t blended=check_scene("under_multiply");
                assert(multiply_groups && !in_group);
                sample(MOXI_INK_BEGIN,9,512,382,.2f);
                sample(MOXI_INK_UPDATE,10,532,390,.9f);
                check_scene("under_multiply_live");
                sample(MOXI_INK_CANCEL,11,532,390,.9f);
                assert(check_scene("under_multiply_cancel")==blended);
                action(101);action(110);assert(check_scene("under_multiply_undo")==semi);
                moxi_ink_surfaces_pressure(&surfaces);
                check_scene("under_warning");
                assert(moxi_ink_cache_stats(upper_cache).reserved_bytes==0);
                action(111);check_scene("upper_switch");
                action(110);check_scene("upper_return");
            } else {
                action(114);
                check_scene("opacity50_active");
                action(109);
                check_scene("opacity50_committed");
            }
            start=now_ns(); moxi_app_destroy(); report("destroy",(now_ns()-start)/1e6,1,0,0);
            if (path) CGPathRelease(path);
            moxi_ink_surfaces_destroy(&surfaces); CGContextRelease(target);
            return 0;
        }
        uint64_t nframes, before_paths=total_paths, before_discs=total_discs;
        double ready=0;
        if (!queries_only) {
        skip_loading_paint=0;
        /* EOF becomes READY on a refresh after a budget boundary. */
        double first=run_frame(); report("first_paint_frame",first,1,frame_paths,frame_discs);
        before_paths=total_paths; before_discs=total_discs;
        ready=settle(&nframes);
        report("paint_remaining",ready,nframes,total_paths-before_paths,total_discs-before_discs);
        report("paint_max_frame",fmax(first,settle_max_ms),1,0,0);
        report("paint_over8ms",0,settle_over8+(first>8),0,0);
        report("paint_over16ms",0,settle_over16+(first>16),0,0);
        fprintf(stderr,"ready marks=%" PRIu64 " host_count=%" PRIu64 " completed=%" PRIu64 " records=%" PRIu64 "\n",mark_count,host_count,host_completed,record_cursor);
        uint64_t resident_tail=stream==StreamHistory && mark_count>1024 ? (mark_count-1024) : 0;
        if(resident_tail>8)resident_tail=8;
        if(vertices>16)resident_tail=0;
        if(resident_tail*vertices>64)resident_tail=64/vertices;
        assert(host_count == mark_count-resident_tail && host_completed == host_count);
        for (int i=0;i<5;i++) { double ms=run_frame(); report("cache_hit",ms,1,frame_paths,frame_discs); }
        uint64_t cached_hash=image_hash();
        size_t image_bytes=CGBitmapContextGetBytesPerRow(target)*CGBitmapContextGetHeight(target);
        if(uniform_source) {
            char filename[4096];int written=snprintf(filename,sizeof filename,
                "%s/uniform-%" PRIu64 "-%s-%u-%u-%s.rgba",output_directory,mark_count,layout_name,vertices,pixel_scale,variant_name);
            assert(written>0 && written<(int)sizeof filename);
            FILE *file=fopen(filename,"wb");assert(file);
            assert(fwrite(CGBitmapContextGetData(target),1,image_bytes,file)==image_bytes);assert(fclose(file)==0);
        }
        uint8_t *cached_bytes=malloc(image_bytes); assert(cached_bytes);
        memcpy(cached_bytes,CGBitmapContextGetData(target),image_bytes);
        paint_mode=PaintFull;
        for (int i=0;i<3;i++) { double ms=run_frame(); report("full_redraw",ms,1,frame_paths,frame_discs); }
        uint64_t full_hash=image_hash();
        fprintf(stderr,"pixel_hash cache=%016" PRIx64 " full=%016" PRIx64 " equal=%d\n",cached_hash,full_hash,cached_hash==full_hash);
        const uint8_t *full_bytes=CGBitmapContextGetData(target);
        uint64_t changed=0,total_difference=0; unsigned max_difference=0;
        for (size_t i=0;i<image_bytes;i++) {
            unsigned difference=(unsigned)abs((int)cached_bytes[i]-(int)full_bytes[i]);
            changed+=difference != 0; total_difference+=difference;
            if (difference > max_difference) max_difference=difference;
        }
        fprintf(stderr,"pixel_delta changed=%" PRIu64 " max=%u mean=%.9f bytes=%zu\n",changed,max_difference,(double)total_difference/image_bytes,image_bytes);
        free(cached_bytes);
        paint_mode=PaintCache;
        /* Toggle zoom to create a camera epoch and expose broadphase culling. */
        start=now_ns(); action(106); double zoom_first=run_frame();
        report("zoom_first_frame",zoom_first,1,frame_paths,frame_discs);
        before_paths=total_paths; before_discs=total_discs;
        ready=settle(&nframes); report("zoom_remaining",ready,nframes,total_paths-before_paths,total_discs-before_discs);
        paint_mode=PaintFull; double zoom_full=run_frame(); report("zoom_full_redraw",zoom_full,1,frame_paths,frame_discs); paint_mode=PaintCache;
        action(106); (void)settle(&nframes);
        } else { run_frame(); report("query_scene_ready",0,1,0,0); }
        /* App inputs and serial fsync writes measured separately. No UI frames
         * interleave this burst; this is a producer/worker diagnostic. */
        char journal_path[4096];
        int chars=snprintf(journal_path,sizeof journal_path,"%s/append-%ld.journal",argv[7],(long)getpid());
        assert(chars > 0 && chars < (int)sizeof journal_path && access(journal_path,F_OK) != 0);
        assert(moxi_ink_journal_open(journal_path,16*1024*1024,&write_journal) == MOXI_INK_JOURNAL_OK);
        float cx=512, cy=382;
        start=now_ns(); uint64_t serial=10000000;
        unsigned burst=(unsigned)(MaximumMarks-mark_count < 100 ? MaximumMarks-mark_count : 100);
        for (unsigned i=0;i<burst;i++) {
            sample(MOXI_INK_BEGIN,serial++,cx,cy,.2f);
            sample(MOXI_INK_UPDATE,serial++,cx+2,cy+1,.9f);
            sample(MOXI_INK_END,serial++,cx+3,cy+1,.8f);
        }
        double append_ms=(now_ns()-start)/1e6;
        report("append_inputs_and_fsync",append_ms,burst,appended_records,appended_points);
        report("append_fsync_only",append_sync_ns/1e6,appended_records,appended_bytes,0);
        fprintf(stderr,"appended=%" PRIu64 " points=%" PRIu64 " width_min=%.6f width_max=%.6f\n",appended_records,appended_points,appended_min_width,appended_max_width);
        assert(appended_records == burst && appended_points >= 2*burst);
        assert(!burst || appended_min_width < appended_max_width);
        MoxiInkJournalInfo info=moxi_ink_journal_info(write_journal);
        assert(info.record_count == appended_records && info.tail == MOXI_INK_JOURNAL_CLEAN);
        moxi_ink_journal_close(write_journal); write_journal=NULL; assert(unlink(journal_path) == 0);
        double append_frame=run_frame(); report("append_paint_frame",append_frame,1,frame_paths,frame_discs);
        (void)settle(&nframes);
        /* Short recent commits redraw over the immutable cache. These
         * three-sample bursts always fit the 64-point preview limit. */
        uint64_t total=mark_count+burst, tail=total>1024 ? total-1024 : 0;
        if(tail>8)tail=8;
        if((stream==StreamBase || vertices>16) && tail>burst)tail=burst;
        while(tail>burst && (tail-burst)*vertices+3*burst>64)--tail;
        uint64_t baked=total-tail;
        assert(host_count == baked && host_completed == baked);
        start=now_ns(); action(101); double undo_input=(now_ns()-start)/1e6;
        report("undo_input",undo_input,1,0,0);
        double undo_first=run_frame(); report("undo_first_frame",undo_first,1,frame_paths,frame_discs);
        before_paths=total_paths; before_discs=total_discs;
        ready=settle(&nframes); report("undo_remaining",ready,nframes,total_paths-before_paths,total_discs-before_discs);
        unsigned undoable=burst || (stream == StreamHistory && mark_count);
        assert(host_count == (tail ? baked : baked-undoable) && host_completed == host_count);
        if(tail && !queries_only)assert(frame_discs<=64 && total_discs-before_discs<=64);
        start=now_ns(); action(102); double redo_input=(now_ns()-start)/1e6;
        report("redo_input",redo_input,1,0,0); (void)settle(&nframes);
        assert(host_count == baked && host_completed == baked);
        action(107);
        start=now_ns(); sample(MOXI_INK_BEGIN,serial++,cx,cy,.5f);
        report("node_cold_hit",(now_ns()-start)/1e6,1,0,0); sample(MOXI_INK_CANCEL,serial++,cx,cy,.5f);
        for (int i=0;i<5;i++) {
            start=now_ns(); sample(MOXI_INK_BEGIN,serial++,200,200,.5f);
            report("node_warm_query",(now_ns()-start)/1e6,1,0,0); sample(MOXI_INK_CANCEL,serial++,200,200,.5f);
        }
        if (burst) {
            sample(MOXI_INK_BEGIN,serial++,cx,cy,.5f);
            start=now_ns();
            sample(MOXI_INK_UPDATE,serial++,cx+4,cy,.5f);
            report("node_edit_update",(now_ns()-start)/1e6,1,0,0);
            start=now_ns();
            sample(MOXI_INK_END,serial++,cx+4,cy,.5f);
            report("node_edit_commit",(now_ns()-start)/1e6,1,0,0);
            assert(point_slot == mark_count+burst-1 && point_vertex < 3);
            fprintf(stderr,"node_edit slot=%u vertex=%u expected_topmost=%" PRIu64 "\n",point_slot,point_vertex,mark_count+burst-1);
            action(101);
        }
        action(107); action(101); action(102); /* Clear query index using real undo/redo. */
        action(105);
        start=now_ns(); sample(MOXI_INK_BEGIN,serial++,cx,cy,.5f);
        report("eraser_first_begin",(now_ns()-start)/1e6,1,0,0);
        start=now_ns(); sample(MOXI_INK_CANCEL,serial++,cx,cy,.5f);
        report("eraser_cancel",(now_ns()-start)/1e6,1,0,0);
        for (int i=0;i<5;i++) {
            start=now_ns(); sample(MOXI_INK_BEGIN,serial++,200,200,.5f);
            report("eraser_repeat_begin",(now_ns()-start)/1e6,1,0,0); sample(MOXI_INK_CANCEL,serial++,200,200,.5f);
        }
        memset(erase_set,0,sizeof erase_set);
        start=now_ns();
        sample(MOXI_INK_BEGIN,serial++,cx,cy,.5f);
        report("eraser_tap_begin",(now_ns()-start)/1e6,1,0,0);
        start=now_ns();
        sample(MOXI_INK_END,serial++,cx,cy,.5f);
        unsigned tap_frames=0;
        double tap_peak=0;
        if (!erase_count) {
            do {
                double elapsed=run_frame();
                tap_peak=fmax(tap_peak,elapsed);
                assert(++tap_frames<100000);
            } while (frame_requests_more && !erase_count);
        }
        report("eraser_tap_through_commit",(now_ns()-start)/1e6,tap_frames,0,0);
        report("eraser_tap_max_frame",tap_peak,tap_frames,0,0);
        fprintf(stderr,"erase_tap count=%" PRIu64 " sum=%" PRIu64 " xor=%016" PRIx64 "\n",erase_count,erase_sum,erase_xor);
        save_erase_set("tap");
        if (burst) assert(erase_count >= burst);
        start=now_ns();
        action(101);
        report("eraser_tap_undo",(now_ns()-start)/1e6,1,0,0);
        erase_count=erase_sum=erase_xor=0;
        memset(erase_set,0,sizeof erase_set);
        sample(MOXI_INK_BEGIN,serial++,200,200,.5f);
        start=now_ns(); sample(MOXI_INK_UPDATE,serial++,900,600,.5f);
        report("eraser_sweep_update",(now_ns()-start)/1e6,1,0,0);
        start=now_ns();
        sample(MOXI_INK_END,serial++,900,600,.5f);
        unsigned sweep_frames=0;
        double sweep_peak=0;
        if (!erase_count) {
            do {
                double elapsed=run_frame();
                sweep_peak=fmax(sweep_peak,elapsed);
                assert(++sweep_frames<100000);
            } while (frame_requests_more && !erase_count);
        }
        report("eraser_sweep_through_commit",(now_ns()-start)/1e6,sweep_frames,0,0);
        report("eraser_sweep_max_frame",sweep_peak,sweep_frames,0,0);
        fprintf(stderr,"erase_sweep count=%" PRIu64 " sum=%" PRIu64 " xor=%016" PRIx64 "\n",erase_count,erase_sum,erase_xor);
        save_erase_set("sweep");
        start=now_ns();
        action(101);
        report("eraser_sweep_undo",(now_ns()-start)/1e6,1,0,0);
        action(105);
        pressure_snapshot("after_queries");
        start=now_ns(); moxi_app_destroy(); report("destroy",(now_ns()-start)/1e6,1,0,0);
        if (path) CGPathRelease(path);
        moxi_ink_surfaces_destroy(&surfaces); CGContextRelease(target);
        return 0;
    }
}
