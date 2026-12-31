#import "../native/tests/MoxiSVGImport.h"
#import <Foundation/Foundation.h>
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <time.h>

typedef struct { size_t count; double width,height; MoxiSVGImportPath last; int fail; char normalized[2048]; } State;
static int begin(void *context,double w,double h) { State *s=context;s->width=w;s->height=h;return s->fail!=1; }
static int append(void *context,const MoxiSVGImportPath *p) {
    State *s=context;++s->count;s->last=*p;
    if(p->length<sizeof(s->normalized)) { memcpy(s->normalized,p->data,p->length);s->normalized[p->length]=0; }
    return s->fail!=2;
}
#ifndef MOXI_SVG_IMPORT_NO_MAIN
static NSString *document(NSString *body) { return [NSString stringWithFormat:@"<svg xmlns='http://www.w3.org/2000/svg' width='256' height='256'>%@</svg>",body]; }
static int parse(NSString *xml,MoxiSVGImportLimits *limits,State *state,char *error) {
    @autoreleasepool {
    NSData *data=[xml dataUsingEncoding:NSUTF8StringEncoding];
    return moxi_svg_import(data.bytes,data.length,limits,state,begin,append,error,256);
    }
}

#endif

// Test-only bridge: bounded fixture input, retained records -> portable Mojo.
static NSMutableArray<NSDictionary *> *records;
static State bridge;
static int capture(void *context,const MoxiSVGImportPath *p) {
    append(context,p);
    [records addObject:@{@"data":[NSData dataWithBytes:p->data length:p->length],
        @"info":@[@(p->width),@(p->filled),@(p->color),@(p->a),@(p->b),@(p->c),@(p->d),@(p->e),@(p->f)]}];return 1;
}
intptr_t moxi_svg_import_test_load(const char *path) {
    @autoreleasepool {
        records=[NSMutableArray new];bridge=(State){0};
        NSString *name=[NSString stringWithUTF8String:path];
        NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:name error:NULL];
        if(!attrs||[attrs fileSize]>(32u<<20)) return -1;
        NSData *data=[NSData dataWithContentsOfFile:name]; char error[256];
        if(!moxi_svg_import(data.bytes,data.length,NULL,&bridge,begin,capture,error,sizeof(error))) {
            fprintf(stderr,"SVG native rejection: %s\n",error);records=nil;return -1;
        }
        return (intptr_t)records.count;
    }
}
double moxi_svg_import_test_page(intptr_t axis) { return axis?bridge.height:bridge.width; }
intptr_t moxi_svg_import_test_length(intptr_t index) { return (intptr_t)[records[(NSUInteger)index][@"data"] length]; }
void moxi_svg_import_test_copy(intptr_t index,uint8_t *data,double *info) {
    NSDictionary *r=records[(NSUInteger)index];NSData *bytes=r[@"data"];
    memcpy(data,bytes.bytes,bytes.length);for(NSUInteger i=0;i<9;++i) info[i]=[r[@"info"][i] doubleValue];
}
void moxi_svg_import_test_release(void) { records=nil; }

#ifndef MOXI_SVG_IMPORT_NO_MAIN
int main(int argc,const char *argv[]) { @autoreleasepool {
    size_t stress=argc==2&&!strcmp(argv[1],"--large")?100000:10000;
    char error[256]; State s={0};
    NSString *stroke=@"<path fill='none' stroke='navy' stroke-width='3' stroke-linecap='round' stroke-linejoin='round' d='M1 2C3 4 5 6 7 8'/>";
    assert(parse(document(stroke),NULL,&s,error));assert(s.count==1&&s.last.color==0x000080ff&&!s.last.filled&&s.last.width==3);
    s=(State){0};assert(parse(document(@"<g transform='translate(10 20) scale(2)' fill='#f03'><path d='M0 0L10 0L5 10z'/></g>"),NULL,&s,error));
    assert(s.last.filled&&s.last.color==0xff0033ff&&s.last.a==2&&s.last.e==10&&s.last.f==20);
    s=(State){0};assert(parse(@"<?xml version='1.0' encoding='UTF-8'?><svg xmlns='http://www.w3.org/2000/svg' width='25.4mm' height='1in' viewBox='10 20 48 48'><path d='M10 20L58 20L10 68z'/></svg>",NULL,&s,error));
    assert(fabs(s.width-96)<1e-12&&s.last.a==2&&s.last.e==-20&&s.last.f==-40);
    s=(State){0};assert(parse(@"<svg xmlns='http://www.w3.org/2000/svg' viewBox='10 20 834 1042'><path fill='rgb(230, 157,35)' d='M10 20L58 20L10 68z'/></svg>",NULL,&s,error));
    assert(s.width==834&&s.height==1042&&s.last.color==0xe69d23ff&&s.last.a==1&&s.last.e==-10&&s.last.f==-20);
    for(NSString *rgb in @[@"rgb(0,0,0)",@"rgb(255,255,255)",@"RGB(032,035,050)"]) {
        s=(State){0};assert(parse(document([NSString stringWithFormat:@"<path fill='%@' d='M0 0L1 0L0 1z'/>",rgb]),NULL,&s,error));
    }
    for(NSString *rgb in @[@"rgb(256,0,0)",@"rgb(-1,0,0)",@"rgb(+1,0,0)",@"rgb(1.0,0,0)",@"rgb(1e2,0,0)",@"rgb(1%,0,0)",@"rgb(1 2 3)",@"rgba(1,2,3,1)",@"rgb(1,2,3,4)",@"rgb(1,2,3)junk",@"rgb(0000,2,3)"]) {
        s=(State){0};assert(!parse(document([NSString stringWithFormat:@"<path fill='%@' d='M0 0L1 0L0 1z'/>",rgb]),NULL,&s,error));
    }
    NSArray *bad=@[@"<image href='https://example.invalid/x'/>",@"<use href='#x'/>",@"<style>path{fill:red}</style>",
        @"<path fill='url(#a)' d='M0 0L1 1'/>",@"<path fill='red' stroke='blue' d='M0 0L1 1'/>",
        @"<path fill-rule='evenodd' d='M0 0L1 1'/>",@"<path clip-path='url(#x)' d='M0 0L1 1'/>",
        @"<path opacity='.5' d='M0 0L1 1'/>",@"<g opacity='.5'><path d='M0 0L1 1'/></g>",
        @"<g display='none'><path d='M0 0L1 1'/></g>",@"<defs><path d='M0 0L1 1'/></defs>",
        @"<metadata id='foreign'>TU9YSV...stale archive</metadata>",@"<metadata><x xmlns='https://moxi.graphics/ns/editable-ink/1'/></metadata>",
        @"<path fill='none' stroke='red' d='M0 0L1 1'/>",
        @"<g transform='scale(2 3)'><path fill='none' stroke='red' stroke-linecap='round' stroke-linejoin='round' d='M0 0L1 1'/></g>",
        @"<path d='M0 0L1 1'><g><path d='M2 2L3 3'/></g></path>",@"<path fill='nonesuch' d='M0 0L1 1'/>",@"<path fill='#f038' d='M0 0L1 1'/>"];
    for(NSString *body in bad) { s=(State){0};assert(!parse(document(body),NULL,&s,error));assert(error[0]); }
    // A later rejection invalidates earlier callbacks. Host must discard stage.
    s=(State){0};assert(!parse(document([stroke stringByAppendingString:@"<image href='x'/>"]),NULL,&s,error));assert(s.count==1);
    s=(State){0};assert(!parse(document(@"<metadata><rdf:RDF xmlns:rdf='http://www.w3.org/1999/02/22-rdf-syntax-ns#'/></metadata><metadata>stale</metadata>"),NULL,&s,error));
    NSArray *whole=@[@"<!DOCTYPE svg [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><svg/>",
        @"<?xml-stylesheet href='x'?><svg/>",@"<?xml version='1.0' encoding='ISO-8859-1'?><svg/>",
        @"<svg xmlns='http://www.w3.org/2000/svg' width='1' height='1'><path d='M0 0L1 1'/>",
        @"<svg xmlns='http://www.w3.org/2000/svg' width='1' viewBox='0 0 1 1'><path d='M0 0L1 1'/></svg>",
        @"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1000001 1'><path d='M0 0L1 1'/></svg>",
        @"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 0 1'><path d='M0 0L1 1'/></svg>",
        @"<g xmlns='http://www.w3.org/2000/svg'><path d='M0 0L1 1'/></g>"];
    for(NSString *xml in whole) { s=(State){0};assert(!parse(xml,NULL,&s,error)); }
    NSData *valid=[document(stroke) dataUsingEncoding:NSUTF8StringEncoding];
    for(NSUInteger n=0;n<valid.length;++n) { s=(State){0};assert(!moxi_svg_import(valid.bytes,n,NULL,&s,begin,append,error,256)); }
    const uint8_t invalid[]={0xc0,0xaf};s=(State){0};assert(!moxi_svg_import(invalid,2,NULL,&s,begin,append,error,256));
    for(int i=0;i<5;++i) { MoxiSVGImportLimits l=moxi_svg_import_limits();((size_t *)&l)[i]=1;s=(State){0};
        NSString *two=document([stroke stringByAppendingString:stroke]);assert(!parse(two,&l,&s,error)); }
    // Reject impossible source lengths before touching beyond the real buffer.
    s=(State){0};assert(!moxi_svg_import(valid.bytes,(32u<<20)+1,NULL,&s,begin,append,error,256));assert(s.count==0);
    for(int i=0;i<5;++i) {
        MoxiSVGImportLimits l=moxi_svg_import_limits();++((size_t *)&l)[i];s=(State){0};assert(!parse(document(stroke),&l,&s,error));
        ((size_t *)&l)[i]=0;s=(State){0};assert(!parse(document(stroke),&l,&s,error));
    }
    for(int i=1;i<=2;++i) { s=(State){.fail=i};assert(!parse(document(stroke),NULL,&s,error)); }
    // Repeated clean documents after failure; inheritance and byte alpha.
    s=(State){0};assert(parse(document(@"<path fill='inherit' d='M0 0L1 0L0 1z'/><path fill='#f00' opacity='0.5333333333333333' d='M0 0L1 0L0 1z'/>"),NULL,&s,error));
    assert(s.count==2&&s.last.color==0xff000088);
    // Geometry adapters preserve the callback ABI, painter order and inherited style.
    NSArray *primitives=@[@"<rect x='10' y='20' width='30' height='40'/>",
        @"<rect x='10' y='20' width='30' height='40' rx='4'/>",
        @"<rect width='30' height='40' ry='50'/>",@"<rect width='30' height='40' rx='4' ry='0'/>",
        @"<circle cx='20' cy='30' r='3'/>",@"<ellipse cx='20' cy='30' rx='3' ry='8'/>",
        @"<polyline points='0,0 10,0 10,10'/>",@"<polygon points='0 0,10 0,10 10'/>"];
    for(NSString *body in primitives) {
        s=(State){0};assert(parse(document([NSString stringWithFormat:@"<g transform='translate(5 7)' fill='navy'>%@</g>",body]),NULL,&s,error));
        assert(s.count==1&&s.last.filled&&s.last.color==0x000080ff&&s.last.e==5&&s.last.f==7);
    }
    s=(State){0};assert(parse(document(primitives[0]),NULL,&s,error));assert(!strcmp(s.normalized,"M10 20L40 20L40 60L10 60Z"));
    s=(State){0};assert(parse(document(primitives[2]),NULL,&s,error));assert(strstr(s.normalized,"A15 20"));
    s=(State){0};assert(parse(document(primitives[3]),NULL,&s,error));assert(!strchr(s.normalized,'A'));
    s=(State){0};assert(parse(document(@"<rect x='1px' y='2px' width='3px' height='4px' fill='red' opacity='0.5333333333333333'/>"),NULL,&s,error));
    assert(s.last.color==0xff000088&&!strcmp(s.normalized,"M1 2L4 2L4 6L1 6Z"));
    NSString *line=@"<line x1='1' y1='2' x2='3' y2='4' fill='none' stroke='teal' stroke-width='3' stroke-linecap='round' stroke-linejoin='round'/>";
    s=(State){0};assert(parse(document([NSString stringWithFormat:@"<g transform='scale(2)'>%@</g>",line]),NULL,&s,error));
    assert(!s.last.filled&&s.last.width==6&&!strcmp(s.normalized,"M1 2L3 4"));
    NSArray *invalidPrimitives=@[@"<rect width='0' height='1'/>",@"<rect width='-1' height='1'/>",@"<rect width='1'/>",
        @"<rect width='1' height='1' rx='-1'/>",@"<rect width='1%' height='1'/>",@"<rect width='1mm' height='1'/>",
        @"<rect x='1e12' width='1' height='1'/>",@"<rect x='1e13' width='1' height='1'/>",
        @"<circle r='0'/>",@"<circle r='-1'/>",@"<circle r='nan'/>",@"<circle r='1' rx='2'/>",
        @"<circle r='1' d='M0 0L1 1'/>",@"<ellipse rx='1'/>",@"<ellipse rx='1' ry='0'/>",
        @"<line/>",@"<line x2='1' stroke='red'/>",
        @"<polyline points='0,0'/>",@"<polyline points='0,0 1'/>",@"<polyline points='0,0 1,1,'/>",
        @"<polyline points='0,0,,1,1'/>",@"<polyline points='0,01,1'/>",@"<polyline points='0 0 1e13 1'/>",
        @"<polygon points='0 0 1 1' pathLength='10'/>",@"<rect width='1' height='1'><circle r='1'/></rect>",
        @"<g opacity='0.5333333333333333'><circle r='1'/></g>",
        @"<circle r='1' fill='red' stroke='blue'/>",@"<rect width='1' height='1' filter='url(#x)'/>"];
    for(NSString *body in invalidPrimitives) { s=(State){0};assert(!parse(document(body),NULL,&s,error));assert(error[0]); }
    MoxiSVGImportLimits tiny=moxi_svg_import_limits();tiny.max_path_bytes=16;
    s=(State){0};assert(!parse(document(primitives[0]),&tiny,&s,error));assert(s.count==0);
    s=(State){0};assert(!parse(document(@"<polyline points='0 0 1.123456789 1'/>") ,&tiny,&s,error));assert(s.count==0);
    for(int i=1;i<=2;++i) { s=(State){.fail=i};assert(!parse(document(primitives[1]),NULL,&s,error)); }
    s=(State){0};assert(!parse(document([primitives[1] stringByAppendingString:@"<image href='x'/>"]),NULL,&s,error));assert(s.count==1);
    // Counting callback owns no records. Large-node test measures XML adapter only.
    NSMutableString *many=[NSMutableString new];for(size_t i=0;i<stress;++i) [many appendString:stroke];
    NSString *xml=document(many);s=(State){0};clock_t start=clock();assert(parse(xml,NULL,&s,error));
    printf("Foundation SVG PASS: malformed/style/resources/metadata/UTF8/truncation/caps/callbacks; %zu paths %zu bytes %.3f ms CPU\n",stress,[xml lengthOfBytesUsingEncoding:NSUTF8StringEncoding],1000.0*(clock()-start)/CLOCKS_PER_SEC);
    many=[NSMutableString new];for(size_t i=0;i<stress;++i) [many appendString:primitives[1]];
    xml=document(many);s=(State){0};start=clock();assert(parse(xml,NULL,&s,error));assert(s.count==stress);
    printf("Foundation primitive PASS: rect/rounded/circle/ellipse/line/polyline/polygon, units/style/transform/abort/caps; %zu rounded rects %zu bytes %.3f ms CPU\n",stress,[xml lengthOfBytesUsingEncoding:NSUTF8StringEncoding],1000.0*(clock()-start)/CLOCKS_PER_SEC);
    return 0;
} }
#endif
