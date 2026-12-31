#import "MoxiSVGImport.h"
#import <Foundation/Foundation.h>
#include <math.h>
#include <string.h>

static NSString *const SVG = @"http://www.w3.org/2000/svg";
static NSString *const INKSCAPE = @"http://www.inkscape.org/namespaces/inkscape";
static NSString *const SODIPODI = @"http://sodipodi.sourceforge.net/DTD/sodipodi-0.dtd";
typedef struct { double a,b,c,d,e,f; } Matrix;
static Matrix identity(void) { return (Matrix){1,0,0,1,0,0}; }
static Matrix multiply(Matrix x, Matrix y) {
    return (Matrix){x.a*y.a+x.c*y.b,x.b*y.a+x.d*y.b,
        x.a*y.c+x.c*y.d,x.b*y.c+x.d*y.d,x.a*y.e+x.c*y.f+x.e,x.b*y.e+x.d*y.f+x.f};
}
static BOOL matrixValid(Matrix m) {
    return isfinite(m.a)&&isfinite(m.b)&&isfinite(m.c)&&isfinite(m.d)&&isfinite(m.e)&&isfinite(m.f)
        &&fmax(fmax(fabs(m.a),fabs(m.b)),fmax(fabs(m.c),fabs(m.d)))<=1e6
        &&fmax(fabs(m.e),fabs(m.f))<=1e12;
}
static BOOL blank(unsigned char c) { return c==' '||c=='\t'||c=='\r'||c=='\n'; }
static BOOL digit(unsigned char c) { return c>='0'&&c<='9'; }
// Strict SVG decimal grammar followed by Foundation's locale-independent scan.
static BOOL number(const char **cursor, const char *end, BOOL comma, double *out) {
    const char *p=*cursor; while(p<end&&blank(*p)) ++p;
    if(comma&&p<end&&*p==',') { ++p; while(p<end&&blank(*p)) ++p; }
    const char *start=p; if(p<end&&(*p=='+'||*p=='-')) ++p;
    size_t digits=0; while(p<end&&digit(*p)) { ++p; ++digits; }
    if(p<end&&*p=='.') { ++p; while(p<end&&digit(*p)) { ++p; ++digits; } }
    if(!digits) return NO;
    if(p<end&&(*p=='e'||*p=='E')) {
        ++p; if(p<end&&(*p=='+'||*p=='-')) ++p;
        const char *e=p; while(p<end&&digit(*p)) ++p; if(e==p) return NO;
    }
    if(p-start>96) return NO;
    NSString *token=[[NSString alloc] initWithBytes:start length:(NSUInteger)(p-start) encoding:NSASCIIStringEncoding];
    NSScanner *scan=[NSScanner scannerWithString:token]; scan.locale=@{@"NSLocaleDecimalSeparator":@"."};
    if(![scan scanDouble:out]||!scan.isAtEnd||!isfinite(*out)||fabs(*out)>1e12) return NO;
    *cursor=p; return YES;
}
static BOOL scalar(NSString *s, double *out) {
    const char *p=s.UTF8String; if(!p) return NO; const char *end=p+strlen(p);
    if(!number(&p,end,NO,out)) return NO; while(p<end&&blank(*p)) ++p; return p==end;
}
static BOOL lengthValue(NSString *s,double *out) {
    const char *p=s.UTF8String; if(!p) return NO; const char *end=p+strlen(p);
    if(!number(&p,end,NO,out)) return NO;
    double factor=1;
    if(!strcmp(p,"mm")) factor=96.0/25.4;
    else if(!strcmp(p,"cm")) factor=96.0/2.54;
    else if(!strcmp(p,"in")) factor=96;
    else if(!strcmp(p,"pt")) factor=96.0/72;
    else if(!strcmp(p,"pc")) factor=16;
    else if(*p&&strcmp(p,"px")) return NO;
    *out*=factor; return isfinite(*out)&&*out>=0&&*out<=1e6;
}
static BOOL geometryValue(NSDictionary *attrs,NSString *key,double fallback,double *out) {
    NSString *s=attrs[key]; if(!s) { *out=fallback;return YES; }
    // The defined primitive subset uses user units, optionally spelled px.
    if([s hasSuffix:@"px"]) s=[s substringToIndex:s.length-2];
    return scalar(s,out);
}
static NSSet *geometryAttributes(NSString *name) {
    static NSDictionary *sets;static dispatch_once_t once;
    dispatch_once(&once, ^{
        sets=@{@"path":[NSSet setWithArray:@[@"d"]],
            @"rect":[NSSet setWithArray:@[@"x",@"y",@"width",@"height",@"rx",@"ry"]],
            @"circle":[NSSet setWithArray:@[@"cx",@"cy",@"r"]],
            @"ellipse":[NSSet setWithArray:@[@"cx",@"cy",@"rx",@"ry"]],
            @"line":[NSSet setWithArray:@[@"x1",@"y1",@"x2",@"y2"]],
            @"polyline":[NSSet setWithArray:@[@"points"]],@"polygon":[NSSet setWithArray:@[@"points"]]};
    });
    return sets[name];
}
static NSString *primitivePath(NSString *name,NSDictionary *attrs,size_t cap) {
    if([name isEqual:@"path"]) return attrs[@"d"];
    double x=0,y=0,w=0,h=0,rx=0,ry=0;
    NSString *result=nil;
    if([name isEqual:@"rect"]) {
        if(!attrs[@"width"]||!attrs[@"height"]||!geometryValue(attrs,@"x",0,&x)||!geometryValue(attrs,@"y",0,&y)
           ||!geometryValue(attrs,@"width",0,&w)||!geometryValue(attrs,@"height",0,&h)||w<=0||h<=0
           ||!geometryValue(attrs,@"rx",0,&rx)||!geometryValue(attrs,@"ry",rx,&ry)||rx<0||ry<0) return nil;
        if(!attrs[@"rx"]&&attrs[@"ry"]) rx=ry;
        rx=fmin(rx,w/2);ry=fmin(ry,h/2);
        if(!isfinite(x+w)||!isfinite(y+h)||fabs(x+w)>1e12||fabs(y+h)>1e12||x+w==x||y+h==y) return nil;
        if(!rx||!ry) result=[NSString stringWithFormat:@"M%.17g %.17gL%.17g %.17gL%.17g %.17gL%.17g %.17gZ",x,y,x+w,y,x+w,y+h,x,y+h];
        else result=[NSString stringWithFormat:@"M%.17g %.17gH%.17gA%.17g %.17g 0 0 1 %.17g %.17gV%.17gA%.17g %.17g 0 0 1 %.17g %.17gH%.17gA%.17g %.17g 0 0 1 %.17g %.17gV%.17gA%.17g %.17g 0 0 1 %.17g %.17gZ",
            x+rx,y,x+w-rx,rx,ry,x+w,y+ry,y+h-ry,rx,ry,x+w-rx,y+h,x+rx,rx,ry,x,y+h-ry,y+ry,rx,ry,x+rx,y];
    } else if([name isEqual:@"circle"]||[name isEqual:@"ellipse"]) {
        BOOL circle=[name isEqual:@"circle"];
        if(!geometryValue(attrs,@"cx",0,&x)||!geometryValue(attrs,@"cy",0,&y)
           ||!attrs[circle?@"r":@"rx"]||!geometryValue(attrs,circle?@"r":@"rx",0,&rx)
           ||(!circle&&(!attrs[@"ry"]||!geometryValue(attrs,@"ry",0,&ry)))) return nil;
        if(circle) ry=rx;
        if(rx<=0||ry<=0||fmax(fabs(x)+rx,fabs(y)+ry)>1e12) return nil;
        result=[NSString stringWithFormat:@"M%.17g %.17gA%.17g %.17g 0 0 1 %.17g %.17gA%.17g %.17g 0 0 1 %.17g %.17gA%.17g %.17g 0 0 1 %.17g %.17gA%.17g %.17g 0 0 1 %.17g %.17gZ",
            x+rx,y,rx,ry,x,y+ry,rx,ry,x-rx,y,rx,ry,x,y-ry,rx,ry,x+rx,y];
    } else if([name isEqual:@"line"]) {
        if(!geometryValue(attrs,@"x1",0,&x)||!geometryValue(attrs,@"y1",0,&y)
           ||!geometryValue(attrs,@"x2",0,&w)||!geometryValue(attrs,@"y2",0,&h)|| (x==w&&y==h)) return nil;
        result=[NSString stringWithFormat:@"M%.17g %.17gL%.17g %.17g",x,y,w,h];
    } else {
        NSString *points=attrs[@"points"];
        if(!points||[points lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>cap) return nil;
        const char *p=points.UTF8String,*end=p+strlen(p);size_t pairs=0;
        NSMutableString *path=[NSMutableString new];
        while(YES) {
            const char *before=p;while(p<end&&blank(*p)) ++p;if(p==end) break;
            if(pairs&&p==before&&*p!=',') return nil;
            if(!number(&p,end,pairs>0,&x)||p==end||(!blank(*p)&&*p!=',')||!number(&p,end,YES,&y)) return nil;
            NSString *piece=[NSString stringWithFormat:@"%c%.17g %.17g",pairs?'L':'M',x,y];
            if(piece.length>cap||path.length>cap-piece.length) return nil;
            [path appendString:piece];++pairs;
        }
        if(pairs<2) return nil;
        if([name isEqual:@"polygon"]) { if(path.length==cap) return nil;[path appendString:@"Z"]; }
        result=path;
    }
    return result&&[result lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=cap?result:nil;
}
static BOOL transform(NSString *s, Matrix *out) {
    Matrix result=identity(); const char *p=s.UTF8String; if(!p) return NO;
    const char *end=p+strlen(p); size_t operations=0;
    while(YES) {
        while(p<end&&blank(*p)) ++p; if(p==end) break;
        if(++operations>64) return NO;
        const char *start=p; while(p<end&&((*p>='A'&&*p<='Z')||(*p>='a'&&*p<='z'))) ++p;
        NSString *name=[[NSString alloc] initWithBytes:start length:(NSUInteger)(p-start) encoding:NSASCIIStringEncoding];
        while(p<end&&blank(*p)) ++p; if(p==end||*p++!='(') return NO;
        double n[6]; size_t count=0;
        while(YES) {
            while(p<end&&blank(*p)) ++p; if(p==end) return NO;
            if(*p==')') { ++p; break; }
            if(count==6||!number(&p,end,count>0,&n[count])) return NO; ++count;
        }
        Matrix m=identity();
        if([name isEqual:@"matrix"]&&count==6) m=(Matrix){n[0],n[1],n[2],n[3],n[4],n[5]};
        else if([name isEqual:@"translate"]&&(count==1||count==2)) { m.e=n[0];m.f=count==2?n[1]:0; }
        else if([name isEqual:@"scale"]&&(count==1||count==2)) { m.a=n[0];m.d=count==2?n[1]:n[0]; }
        else if([name isEqual:@"rotate"]&&(count==1||count==3)) {
            double a=n[0]*(M_PI/180.0); m=(Matrix){cos(a),sin(a),-sin(a),cos(a),0,0};
            if(count==3) { m.e=n[1]-m.a*n[1]-m.c*n[2];m.f=n[2]-m.b*n[1]-m.d*n[2]; }
        } else if(([name isEqual:@"skewX"]||[name isEqual:@"skewY"])&&count==1) {
            double v=tan(n[0]*(M_PI/180.0)); if([name isEqual:@"skewX"]) m.c=v; else m.b=v;
        } else return NO;
        result=multiply(result,m); if(!matrixValid(result)) return NO;
        while(p<end&&blank(*p)) ++p;
        if(p<end&&*p==',') { ++p; while(p<end&&blank(*p)) ++p; if(p==end) return NO; }
    }
    *out=result; return YES;
}
static BOOL paint(NSString *s, BOOL *none, uint32_t *rgba) {
    s=s.lowercaseString; *none=[s isEqual:@"none"]; if(*none) { *rgba=0; return YES; }
    // Deliberately bounded CSS Color 3 subset. Do not clamp malformed colors:
    // callers must be told when editable byte color cannot be preserved.
    if([s hasPrefix:@"rgb("]) {
        const char *p=s.UTF8String+4,*end=p+strlen(p); uint32_t value=0;
        for(int component=0;component<3;++component) {
            while(p<end&&blank(*p)) ++p;
            if(p==end||!digit(*p)) return NO;
            unsigned v=0; size_t digits=0;
            while(p<end&&digit(*p)) {
                if(++digits>3) return NO;
                v=v*10+(unsigned)(*p++-'0');
            }
            if(v>255) return NO;
            value=(value<<8)|v;
            while(p<end&&blank(*p)) ++p;
            if(p==end||*p++!=(component<2?',':')')) return NO;
        }
        if(p!=end) return NO;
        *rgba=(value<<8)|255;return YES;
    }
    static NSDictionary *names; static dispatch_once_t once;
    dispatch_once(&once, ^{
        names=@{@"black":@"000000",@"silver":@"c0c0c0",@"gray":@"808080",@"grey":@"808080",
        @"white":@"ffffff",@"maroon":@"800000",@"red":@"ff0000",@"purple":@"800080",@"fuchsia":@"ff00ff",
        @"green":@"008000",@"lime":@"00ff00",@"olive":@"808000",@"yellow":@"ffff00",@"navy":@"000080",
        @"blue":@"0000ff",@"teal":@"008080",@"aqua":@"00ffff",@"orange":@"ffa500",@"rebeccapurple":@"663399"};
    });
    NSString *hex=names[s]; if(!hex&&[s hasPrefix:@"#"]) hex=[s substringFromIndex:1];
    if(!hex||!(hex.length==3||hex.length==6)) return NO;
    uint32_t value=0; BOOL shortForm=hex.length<=4;
    for(NSUInteger i=0;i<hex.length;++i) {
        unichar c=[hex characterAtIndex:i]; unsigned v;
        if(c>='0'&&c<='9') v=c-'0'; else if(c>='a'&&c<='f') v=c-'a'+10; else return NO;
        value=shortForm?(value<<8)|(v*17):(value<<4)|v;
    }
    if(hex.length==3||hex.length==6) value=(value<<8)|255; *rgba=value; return YES;
}
static NSString *trim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

typedef NS_ENUM(NSInteger,MoxiSVGMode) { MoxiSVGNormal,MoxiSVGNamedView,MoxiSVGMetadata,MoxiSVGRDF,MoxiSVGText,MoxiSVGDefs,MoxiSVGLeaf };

@interface MoxiSVGFrame : NSObject
@property(nonatomic) Matrix matrix;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *style;
@property(nonatomic) MoxiSVGMode mode;
@end
@implementation MoxiSVGFrame @end

@interface MoxiSVGParser : NSObject<NSXMLParserDelegate>
@property(nonatomic) MoxiSVGImportLimits limits;
@property(nonatomic) void *context;
@property(nonatomic) MoxiSVGImportBegin begin;
@property(nonatomic) MoxiSVGImportAppend append;
@property(nonatomic,strong) NSMutableArray<MoxiSVGFrame *> *stack;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *namespaces;
@property(nonatomic,copy) NSString *failure;
@property(nonatomic) size_t nodes, paths;
@property(nonatomic) BOOL rootSeen, rootEnded;
@end

@implementation MoxiSVGParser
- (void)fail:(NSXMLParser *)p message:(NSString *)s { if(!self.failure) self.failure=s; [p abortParsing]; }
- (BOOL)foreignAttribute:(NSString *)key allowed:(NSDictionary *)attrs {
    NSRange colon=[key rangeOfString:@":"]; if(colon.location==NSNotFound) return NO;
    NSString *prefix=[key substringToIndex:colon.location], *local=[key substringFromIndex:colon.location+1];
    NSString *uri=self.namespaces[prefix];
    if([uri isEqual:INKSCAPE]&&[@[@"label",@"groupmode",@"version"] containsObject:local]) return YES;
    if([uri isEqual:SODIPODI]&&[@[@"docname",@"nodetypes",@"version"] containsObject:local]) return YES;
    return [key isEqual:@"xml:space"]&&[attrs[key] isEqual:@"preserve"];
}
- (void)parser:(NSXMLParser *)p didStartMappingPrefix:(NSString *)prefix toURI:(NSString *)uri {
    if([uri.lowercaseString containsString:@"moxi.graphics"]) { [self fail:p message:@"Moxi editable SVG must use its strict loader"]; return; }
    // Rebinding a prefix makes attribute namespace validation ambiguous; reject.
    if(self.namespaces[prefix]&&![self.namespaces[prefix] isEqual:uri]) { [self fail:p message:@"Namespace rebinding unsupported"]; return; }
    self.namespaces[prefix]=uri;
}
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)name namespaceURI:(NSString *)uri
 qualifiedName:(NSString *)qname attributes:(NSDictionary<NSString *,NSString *> *)attrs {
    // NSXMLParser may use one outer pool. Drain temporary normalization/style
    // objects per element; stack frames and callback-owned copies retain theirs.
    @autoreleasepool {
    (void)qname;
    if(self.failure) return;
    if(!self.stack.count&&(![uri isEqual:SVG]||![name isEqual:@"svg"])) { [self fail:p message:@"Expected SVG root"]; return; }
    if(++self.nodes>self.limits.max_nodes||self.stack.count>=self.limits.max_depth) { [self fail:p message:@"SVG structural cap"]; return; }
    for(NSString *key in attrs) {
        if([key isEqual:@"href"]||[key hasSuffix:@":href"]) { [self fail:p message:@"External/reference resources unsupported"]; return; }
        if([attrs[key].lowercaseString containsString:@"moxi-drawing"]||[attrs[key].lowercaseString containsString:@"moxi-ink"]
           ||[attrs[key].lowercaseString containsString:@"moxi.graphics"]) { [self fail:p message:@"Moxi editable SVG rejected"]; return; }
    }
    MoxiSVGFrame *parent=self.stack.lastObject, *frame=[MoxiSVGFrame new];
    frame.matrix=parent?parent.matrix:identity(); frame.style=parent?[parent.style mutableCopy]:[@{@"fill":@"black",@"stroke":@"none",@"stroke-width":@"1",@"stroke-linecap":@"butt",@"stroke-linejoin":@"miter",@"fill-rule":@"nonzero",@"fill-opacity":@"1",@"stroke-opacity":@"1",@"visibility":@"visible"} mutableCopy];
    frame.mode=MoxiSVGNormal;
    if((parent&&parent.mode==MoxiSVGNamedView)||([uri isEqual:SODIPODI]&&[name isEqual:@"namedview"]&&self.stack.count==1)) frame.mode=MoxiSVGNamedView;
    else if((parent&&parent.mode==MoxiSVGMetadata)||(parent&&parent.mode==MoxiSVGRDF)
            ||([uri isEqual:SVG]&&[name isEqual:@"metadata"]&&self.stack.count==1)) {
        frame.mode=MoxiSVGMetadata;
        if((parent&&parent.mode==MoxiSVGMetadata)||(parent&&parent.mode==MoxiSVGRDF)) {
            NSSet *allowed=[NSSet setWithArray:@[@"http://www.w3.org/1999/02/22-rdf-syntax-ns#",@"http://creativecommons.org/ns#",@"http://purl.org/dc/elements/1.1/"]];
            if(![allowed containsObject:uri]||((parent&&parent.mode==MoxiSVGMetadata)&&![name isEqual:@"RDF"])) { [self fail:p message:@"Unsupported metadata; no editable fallback"]; return; }
            frame.mode=MoxiSVGRDF;
        }
    } else if([uri isEqual:SVG]&&([name isEqual:@"title"]||[name isEqual:@"desc"])) frame.mode=MoxiSVGText;
    else if(![uri isEqual:SVG]||(parent&&parent.mode==MoxiSVGDefs)||(parent&&parent.mode==MoxiSVGText)||(parent&&parent.mode==MoxiSVGLeaf)
            ||(![@[@"svg",@"g",@"defs"] containsObject:name]&&!geometryAttributes(name))) { [self fail:p message:@"Unsupported SVG element"]; return; }
    if(frame.mode!=MoxiSVGNormal) { [self.stack addObject:frame]; return; }
    if([name isEqual:@"defs"]) frame.mode=MoxiSVGDefs;
    static NSSet *properties,*plain,*rootOnly; static dispatch_once_t once;
    dispatch_once(&once, ^{
        properties=[NSSet setWithArray:@[@"fill",@"stroke",@"stroke-width",@"stroke-linecap",@"stroke-linejoin",@"fill-rule",@"fill-opacity",@"stroke-opacity",@"opacity",@"visibility",@"display",@"stroke-miterlimit"]];
        plain=[NSSet setWithArray:@[@"id",@"style",@"transform",@"version",@"width",@"height",@"viewBox",@"preserveAspectRatio"]];
        rootOnly=[NSSet setWithArray:@[@"width",@"height",@"viewBox",@"preserveAspectRatio",@"version"]];
    });
    for(NSString *key in attrs) {
        if([properties containsObject:key]) frame.style[key]=trim(attrs[key]);
        else if(![plain containsObject:key]&&![geometryAttributes(name) containsObject:key]&&![self foreignAttribute:key allowed:attrs]) { [self fail:p message:@"Unsupported SVG attribute"]; return; }
        if(![name isEqual:@"svg"]&&[rootOnly containsObject:key]&&![geometryAttributes(name) containsObject:key]) { [self fail:p message:@"Root-only SVG attribute"]; return; }
    }
    if(attrs[@"style"]) for(NSString *declaration in [attrs[@"style"] componentsSeparatedByString:@";"]) {
        if(!trim(declaration).length) continue;
        NSArray *pair=[declaration componentsSeparatedByString:@":"];
        if(pair.count!=2||![properties containsObject:trim(pair[0])]) { [self fail:p message:@"Unsupported SVG style"]; return; }
        frame.style[trim(pair[0])]=trim(pair[1]);
    }
    for(NSString *key in properties) if([frame.style[key] isEqual:@"inherit"]) {
        NSDictionary *initial=@{@"fill":@"black",@"stroke":@"none",@"stroke-width":@"1",@"stroke-linecap":@"butt",@"stroke-linejoin":@"miter",@"fill-rule":@"nonzero",@"fill-opacity":@"1",@"stroke-opacity":@"1",@"visibility":@"visible",@"opacity":@"1",@"display":@"inline",@"stroke-miterlimit":@"4"};
        frame.style[key]=parent.style[key]?:initial[key];
    }
    double opacity=1;
    if(frame.style[@"opacity"]&&!scalar(frame.style[@"opacity"],&opacity)) { [self fail:p message:@"Invalid SVG opacity"]; return; }
    if(opacity<0||opacity>1||([frame.style[@"display"] length]&&![frame.style[@"display"] isEqual:@"inline"])
       ||![frame.style[@"visibility"] isEqual:@"visible"]||(!geometryAttributes(name)&&opacity!=1)) { [self fail:p message:@"Unsupported hidden/group opacity style"]; return; }
    // Opacity is not inherited. Paint opacity, cap/join and other listed fields are.
    [frame.style removeObjectForKey:@"opacity"];
    Matrix local=identity();
    if(attrs[@"transform"]&&!transform(attrs[@"transform"],&local)) { [self fail:p message:@"Invalid SVG transform"]; return; }
    frame.matrix=multiply(frame.matrix,local);
    if([name isEqual:@"svg"]) {
        if(self.rootSeen||self.stack.count) { [self fail:p message:@"Nested SVG unsupported"]; return; }
        self.rootSeen=YES; double width,height;
        BOOL explicitSize=attrs[@"width"]&&attrs[@"height"];
        if((!!attrs[@"width"]!=!!attrs[@"height"])||(!explicitSize&&!attrs[@"viewBox"])
           ||(explicitSize&&(!lengthValue(attrs[@"width"],&width)||!lengthValue(attrs[@"height"],&height)||width<=0||height<=0))
           ||attrs[@"transform"]) { [self fail:p message:@"SVG needs bounded page size or viewBox and no root transform"]; return; }
        Matrix view=identity();
        if(attrs[@"viewBox"]) {
            const char *s=[attrs[@"viewBox"] UTF8String],*end=s+strlen(s); double v[4];
            for(int i=0;i<4;++i) if(!number(&s,end,i>0,&v[i])) { [self fail:p message:@"Invalid viewBox"]; return; }
            while(s<end&&blank(*s)) ++s;
            NSString *aspect=trim(attrs[@"preserveAspectRatio"]?:@"xMidYMid meet");
            if(s!=end||v[2]<=0||v[3]<=0||(!explicitSize&&(v[2]>1e6||v[3]>1e6))
               ||![@[@"xMidYMid meet",@"xMidYMid",@"none"] containsObject:aspect]) { [self fail:p message:@"Unsupported viewBox aspect"]; return; }
            // Standalone viewBox-only documents use viewBox extents as their
            // natural pixel page. No ambiguous one-dimension inference.
            if(!explicitSize) { width=v[2];height=v[3]; }
            double sx=width/v[2],sy=height/v[3];
            if(![aspect isEqual:@"none"]) sx=sy=fmin(sx,sy);
            view=(Matrix){sx,0,0,sy,(width-v[2]*sx)/2-v[0]*sx,(height-v[3]*sy)/2-v[1]*sy};
        }
        frame.matrix=view;
        if(!self.begin(self.context,width,height)) { [self fail:p message:@"SVG begin callback rejected"]; return; }
    }
    if(!matrixValid(frame.matrix)) { [self fail:p message:@"SVG matrix bound"]; return; }
    if(geometryAttributes(name)) {
        NSString *d=primitivePath(name,attrs,self.limits.max_path_bytes); size_t bytes=[d lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        if(!d||!bytes||bytes>self.limits.max_path_bytes||++self.paths>self.limits.max_paths) { [self fail:p message:@"SVG path cap"]; return; }
        BOOL noFill,noStroke; uint32_t fill,stroke;
        if(!paint(frame.style[@"fill"],&noFill,&fill)||!paint(frame.style[@"stroke"],&noStroke,&stroke)||noFill==noStroke
           ||![frame.style[@"fill-rule"] isEqual:@"nonzero"]) { [self fail:p message:@"Need one solid nonzero fill or one solid stroke"]; return; }
        double width=1,paintOpacity;
        if(!scalar(frame.style[noFill?@"stroke-opacity":@"fill-opacity"],&paintOpacity)||paintOpacity<0||paintOpacity>1) { [self fail:p message:@"Invalid paint opacity"]; return; }
        uint32_t color=noFill?stroke:fill; double alpha=(color&255)*paintOpacity*opacity;
        if(fabs(alpha-round(alpha))>1e-10) { [self fail:p message:@"Opacity not exactly representable as byte alpha"]; return; }
        color=(color&0xffffff00)|(uint32_t)llround(alpha);
        if(noFill) {
            if(![frame.style[@"stroke-linecap"] isEqual:@"round"]||![frame.style[@"stroke-linejoin"] isEqual:@"round"]
               ||!lengthValue(frame.style[@"stroke-width"],&width)||width<=0) { [self fail:p message:@"Only positive round-cap round-join strokes supported"]; return; }
            Matrix m=frame.matrix; double u=m.a*m.a+m.b*m.b,v=m.c*m.c+m.d*m.d;
            if(u<=0||fabs(u-v)>1e-12*fmax(u,v)||fabs(m.a*m.c+m.b*m.d)>1e-12*fmax(u,v)) { [self fail:p message:@"Anisotropic stroke transform unsupported"]; return; }
            width*=sqrt(u); if(!isfinite(width)||width>1e6) { [self fail:p message:@"Stroke width bound"]; return; }
        }
        Matrix m=frame.matrix;
        MoxiSVGImportPath path={(const uint8_t *)d.UTF8String,bytes,color,!noFill,width,m.a,m.b,m.c,m.d,m.e,m.f};
        if(!self.append(self.context,&path)) { [self fail:p message:@"SVG path callback rejected"]; return; }
        frame.mode=MoxiSVGLeaf;
    }
    [self.stack addObject:frame];
    }
}
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qname {
    (void)name;(void)uri;(void)qname;
    if(!self.stack.count) { [self fail:p message:@"SVG element stack underflow"]; return; }
    [self.stack removeLastObject]; if(!self.stack.count) self.rootEnded=YES;
}
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s {
    MoxiSVGMode mode=self.stack.lastObject.mode;
    if((mode==MoxiSVGText)||(mode==MoxiSVGNamedView)) return;
    if(mode==MoxiSVGRDF) return;
    if(trim(s).length) [self fail:p message:@"Unexpected SVG text or editable metadata"];
}
- (void)parser:(NSXMLParser *)p foundCDATA:(NSData *)data { (void)data; [self fail:p message:@"CDATA unsupported"]; }
- (void)parser:(NSXMLParser *)p foundProcessingInstructionWithTarget:(NSString *)target data:(NSString *)data {
    (void)target;(void)data; [self fail:p message:@"Processing instruction unsupported"];
}
- (NSData *)parser:(NSXMLParser *)p resolveExternalEntityName:(NSString *)name systemID:(NSString *)systemID {
    (void)name;(void)systemID; [self fail:p message:@"External entity unsupported"]; return nil;
}
@end

MoxiSVGImportLimits moxi_svg_import_limits(void) { return (MoxiSVGImportLimits){32u<<20,4u<<20,100000,200000,32}; }
int moxi_svg_import(const uint8_t *bytes,size_t length,const MoxiSVGImportLimits *provided,
                    void *context,MoxiSVGImportBegin begin,MoxiSVGImportAppend append,char *error,size_t capacity) {
    @autoreleasepool {
        MoxiSVGImportLimits limits=provided?*provided:moxi_svg_import_limits(),hard=moxi_svg_import_limits();
        NSString *failure=nil;
        if(!bytes||!length||!begin||!append||!limits.max_bytes||limits.max_bytes>hard.max_bytes||length>limits.max_bytes
           ||!limits.max_path_bytes||limits.max_path_bytes>hard.max_path_bytes||!limits.max_paths||limits.max_paths>hard.max_paths
           ||!limits.max_nodes||limits.max_nodes>hard.max_nodes||!limits.max_depth||limits.max_depth>hard.max_depth) failure=@"SVG input or limit bound";
        NSData *data=nil; NSString *utf8=nil;
        if(!failure) {
            data=[NSData dataWithBytesNoCopy:(void *)bytes length:length freeWhenDone:NO];
            utf8=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if(!utf8||memchr(bytes,0,length)) failure=@"Only strict UTF-8 SVG supported";
        }
        if(!failure) {
            NSString *lower=utf8.lowercaseString;
            if([lower containsString:@"<!doctype"]||[lower containsString:@"<!entity"]||[lower containsString:@"moxi-drawing"]
               ||[lower containsString:@"moxi-ink"]||[lower containsString:@"moxi.graphics"]) failure=@"DTD/entities or Moxi editable SVG forbidden";
            NSRange instruction=[utf8 rangeOfString:@"<?"];
            if(instruction.location!=NSNotFound) {
                // Only the initial XML declaration is allowed; stylesheet PIs reject.
                NSRange end=[utf8 rangeOfString:@"?>"];
                NSString *prefix=[utf8 substringToIndex:instruction.location];
                if(trim(prefix).length||![utf8 hasPrefix:@"<?xml "]||end.location==NSNotFound
                   ||[[utf8 substringFromIndex:NSMaxRange(end)] containsString:@"<?"]) failure=@"Processing instructions forbidden";
                if(!failure) {
                    NSString *declaration=[[utf8 substringToIndex:NSMaxRange(end)] lowercaseString];
                    if([declaration containsString:@"encoding"]) {
                        NSRegularExpression *encoding=[NSRegularExpression regularExpressionWithPattern:@"encoding\\s*=\\s*([\"'])(utf-8|utf8)\\1" options:0 error:NULL];
                        if(![encoding firstMatchInString:declaration options:0 range:NSMakeRange(0,declaration.length)]) failure=@"Only UTF-8 declaration supported";
                    }
                }
            }
        }
        if(!failure) {
            MoxiSVGParser *delegate=[MoxiSVGParser new]; delegate.limits=limits;delegate.context=context;
            delegate.begin=begin;delegate.append=append;delegate.stack=[NSMutableArray new];delegate.namespaces=[NSMutableDictionary new];
            NSXMLParser *parser=[[NSXMLParser alloc] initWithData:data]; parser.delegate=delegate;
            parser.shouldProcessNamespaces=YES;parser.shouldReportNamespacePrefixes=YES;parser.shouldResolveExternalEntities=NO;
            BOOL ok=[parser parse];
            if(!ok||delegate.failure||!delegate.rootSeen||!delegate.rootEnded||delegate.stack.count||!delegate.paths)
                failure=delegate.failure?:@"Malformed, empty, or incomplete ordinary SVG";
        }
        if(error&&capacity) { const char *message=failure.UTF8String?:""; size_t n=MIN(strlen(message),capacity-1);memcpy(error,message,n);error[n]=0; }
        return failure?0:1;
    }
}
