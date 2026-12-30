// Native hosted-app ABI. Only the UI thread may enter a live editor instance.
// A separate import worker can use the stateless transfer entry points.
#include "moxi_app.h"
#include "moxi_ink_input.h"
#include "moxi_ink_journal.h"
#include "mojo_posix_runtime.h"
#include "storage.h"
#include <jni.h>
#include <string.h>

#define JNI(name) JNIEXPORT JNICALL Java_org_moxi_host_HostView_##name
extern void moxi_app_ink_input(const MoxiInkSample *);

typedef struct {
    JNIEnv *env;
    jstring source;
    FILE *input;
    MoxiInkJournal *output;
    uint64_t limit;
    void *stage;
    MoxiSvgPage page;
    MoxiSvgPath path;
} Transfer;

// Fixed-size native-order commands. See Painter.java for the decoder.
enum { RECT, OVAL, LINE, CLIP, RESTORE, OPACITY, PATH, MOVE, SEGMENT, CUBIC, CLOSE, PAINT, QUAD, PATH_GRADIENT, PATH_RADIAL, TRANSFORM, PATH_EVEN_ODD, PATH_STOP, PATH_CLIP };
typedef struct { int op; uint32_t color, stroke; float p[6]; } Command;
_Static_assert(sizeof(Command) == 36, "unexpected command alignment");
enum { CAPACITY = 1024 };
typedef struct {
    _Alignas(MOXI_APP_STATE_ALIGNMENT) unsigned char state[MOXI_APP_STATE_BYTES];
    JNIEnv *env;
    jobject view, buffer;
    jmethodID batch, text, control, controlState, service, preference;
    jmethodID gradient, bitmap, extent, field, clearHints, describe, offer, decode;
    Command commands[CAPACITY];
    int used, shortcuts;
    Storage *storage;
    char *export_path;
    FILE *svg;
    Transfer copy;
} Host;

static _Thread_local Host *host;
Storage *current_storage(void) { return host->storage; }
void *moxi_host_app_state(void) { return host->state; }

jlong JNI(create)(JNIEnv *env, jobject view, jstring path, jstring output) {
    Host *h = calloc(1, sizeof(*h));
    if (!h) return 0;
    const char *file = (*env)->GetStringUTFChars(env, path, NULL);
    h->storage = storage_create(file);
    (*env)->ReleaseStringUTFChars(env, path, file);
    file = (*env)->GetStringUTFChars(env, output, NULL);
    h->export_path = strdup(file);
    (*env)->ReleaseStringUTFChars(env, output, file);
    if (!h->storage || !h->export_path) {
        storage_close(h->storage);
        free(h->export_path);
        free(h);
        return 0;
    }
    h->env = env;
    h->view = (*env)->NewGlobalRef(env, view);
    jclass cls = (*env)->GetObjectClass(env, view);
    h->gradient = (*env)->GetMethodID(env, cls, "gradient", "(FFFFFFFFIIF)V");
    h->bitmap = (*env)->GetMethodID(env, cls, "bitmap", "(Ljava/nio/ByteBuffer;IIFFFFFZZ)V");
    h->extent = (*env)->GetMethodID(env, cls, "extent", "(FF)V");
    h->field = (*env)->GetMethodID(env, cls, "field", "(IFFFFLjava/lang/String;Ljava/lang/String;Ljava/lang/String;FIIIFI)V");
    h->clearHints = (*env)->GetMethodID(env, cls, "clearHints", "()V");
    h->describe = (*env)->GetMethodID(env, cls, "describe", "(ILjava/lang/String;Ljava/lang/String;II)V");
    h->offer = (*env)->GetMethodID(env, cls, "offer", "(Ljava/lang/String;Ljava/lang/String;Ljava/nio/ByteBuffer;)I");
    h->decode = (*env)->GetMethodID(env, cls, "decode", "(Ljava/nio/ByteBuffer;)Ljava/lang/String;");
    h->batch = (*env)->GetMethodID(env, cls, "batch", "(Ljava/nio/ByteBuffer;I)V");
    h->preference = (*env)->GetMethodID(env, cls, "preference", "(IZLjava/nio/ByteBuffer;)I");
    h->service = (*env)->GetMethodID(env, cls, "service", "(IIJJJ)J");
    h->text = (*env)->GetMethodID(env, cls, "text", "(IFFFFLjava/lang/String;FIIII)V");
    h->control = (*env)->GetMethodID(env, cls, "control", "(IIFFFFLjava/lang/String;Ljava/lang/String;FFFFIII)V");
    h->controlState = (*env)->GetMethodID(env, cls, "controlState", "(III)V");
    jobject bytes = (*env)->NewDirectByteBuffer(env, h->commands, sizeof(h->commands));
    h->buffer = (*env)->NewGlobalRef(env, bytes);
    host = h;
    moxi_app_reset();
    return (jlong)h;
}

static int preference(int key, int save, void *data, int size) {
    int failure = save ? 0 : -1;
    int capacity = moxi_preference_capacity(key);
    if (!host || !capacity || size < 0 ||
        size > capacity || (!save && !size) || (size && !data)) return failure;
    JNIEnv *env = host->env;
    jobject bytes = size ? (*env)->NewDirectByteBuffer(env, data, size) : NULL;
    if (size && !bytes) {
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
        return failure;
    }
    int result = (*env)->CallIntMethod(env,host->view,host->preference,key,save,bytes);
    if (bytes) (*env)->DeleteLocalRef(env,bytes);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        return failure;
    }
    return result;
}

int32_t moxi_host_preference_read(int32_t key,uint8_t *data,int32_t limit) {
    int result = preference(key,0,data,limit);
    if (result == MOXI_PREFERENCE_DAMAGED && limit != moxi_preference_capacity(key)) return -1;
    return result;
}

int32_t moxi_host_preference_write(int32_t key,const uint8_t *data,int32_t size) {
    return preference(key,1,(void *)data,size);
}

void JNI(destroy)(JNIEnv *env, jobject view, jlong handle) {
    (void)view;
    host = (Host *)handle;
    moxi_app_destroy();
    storage_close(host->storage);
    if (host->svg) fclose(host->svg);
    moxi_ink_journal_close(host->copy.output);
    free(host->export_path);
    (*env)->DeleteGlobalRef(env, host->buffer);
    (*env)->DeleteGlobalRef(env, host->view);
    free(host);
    host = NULL;
}

#define SELECT() do { (void)env; (void)view; host = (Host *)handle; } while (0)
jboolean JNI(frame)(JNIEnv *env, jobject view, jlong handle, jfloat w, jfloat h, jfloat dt) {
    SELECT();
    int more = moxi_app_frame(w, h, 0, 0, dt);
    return more || storage_refresh(host->storage);
}
void JNI(input)(JNIEnv *env, jobject view, jlong handle, jint kind, jint id, jfloat x, jfloat y) {
    SELECT();
    moxi_app_input(kind, id, x, y);
}
void JNI(pen)(JNIEnv *env, jobject view, jlong handle, jlong seq, jlong ms, jint id, jint phase,
              jfloat x, jfloat y, jfloat pressure, jfloat altitude, jfloat azimuth, jint flags) {
    SELECT();
    MoxiInkSample sample = {seq, ms / 1000.0, id, phase, x, y, pressure, altitude, azimuth, flags};
    moxi_app_ink_input(&sample);
}

static void flush(void) {
    if (!host->used) return;
    JNIEnv *env = host->env;
    (*env)->CallVoidMethod(env, host->view, host->batch, host->buffer, host->used);
    host->used = 0;
}

static void emit(Command cmd) {
    host->commands[host->used++] = cmd;
    if (host->used == CAPACITY) flush();
}

void moxi_host_rect(float x,float y,float w,float h,float r,uint32_t c) {
    emit((Command){RECT,c,0,{x,y,w,h,r,0}});
}
void moxi_host_stroke_rounded_rect(float x,float y,float w,float h,float r,float s,uint32_t c) {
    emit((Command){RECT,c,0,{x,y,w,h,r,s}});
}
void moxi_host_ellipse(float x,float y,float w,float h,uint32_t c) {
    emit((Command){OVAL,c,0,{x,y,w,h}});
}
void moxi_host_stroke_ellipse(float x,float y,float w,float h,float s,uint32_t c) {
    emit((Command){OVAL,c,0,{x,y,w,h,0,s}});
}
void moxi_host_line(float x,float y,float a,float b,float s,uint32_t c) {
    emit((Command){LINE,c,0,{x,y,a,b,0,s}});
}
void moxi_host_clip(float x,float y,float w,float h,float r) {
    emit((Command){CLIP,0,0,{x,y,w,h,r}});
}
void moxi_host_push_transform(float a,float b,float c,float d,float tx,float ty) {
    emit((Command){TRANSFORM,0,0,{a,b,c,d,tx,ty}});
}
void moxi_host_pop_clip(void) { emit((Command){.op=RESTORE}); }
void moxi_host_begin_ink_group(int32_t percent, int32_t mode) { emit((Command){OPACITY,mode,0,{percent}}); }
void moxi_host_begin_ink_opacity(int32_t percent) { emit((Command){OPACITY,0,0,{percent}}); }
void moxi_host_end_ink_opacity(void) { moxi_host_pop_clip(); }
void moxi_host_path_begin(void) { emit((Command){.op=PATH}); }
void moxi_host_path_clip(void) { emit((Command){.op=PATH_CLIP}); }
void moxi_host_path_even_odd(void) { emit((Command){.op=PATH_EVEN_ODD}); }
void moxi_host_path_move(float x,float y) { emit((Command){MOVE,0,0,{x,y}}); }
void moxi_host_path_line(float x,float y) { emit((Command){SEGMENT,0,0,{x,y}}); }
void moxi_host_path_cubic(float a,float b,float c,float d,float x,float y) {
    emit((Command){CUBIC,0,0,{a,b,c,d,x,y}});
}
void moxi_host_path_close(void) { emit((Command){.op=CLOSE}); }
void moxi_host_path_radial(float x,float y,float ux,float uy,float vx,float vy,uint32_t a,uint32_t b) {
    emit((Command){PATH_RADIAL,a,b,{x,y,ux,uy,vx,vy}});
}
void moxi_host_path_gradient_stop(float offset,uint32_t color) {
    emit((Command){PATH_STOP,color,0,{offset}});
}
void moxi_host_path_gradient(float x1,float y1,float x2,float y2,uint32_t a,uint32_t b) {
    emit((Command){PATH_GRADIENT,a,b,{x1,y1,x2,y2}});
}
void moxi_host_path_paint(uint32_t fill,float alpha,uint32_t stroke,float width,float opacity) {
    emit((Command){PAINT,fill,stroke,{alpha,width,opacity}});
}

// JNI's NewStringUTF expects modified UTF-8. Decode supplementary characters
// using the same standard UTF-8 as Mojo and the text input callback.
static jstring utf8(const char *s) {
    JNIEnv *env = host->env;
    if (!s || !*s) return (*env)->NewStringUTF(env,"");
    const unsigned char *p=(const unsigned char *)s;
    while (*p && *p < 0xf0) ++p;
    if (!*p) return (*env)->NewStringUTF(env,s);
    jobject buf=(*env)->NewDirectByteBuffer(env,(void *)s,strlen(s));
    jstring value=(*env)->CallObjectMethod(env,host->view,host->decode,buf);
    (*env)->DeleteLocalRef(env,buf);
    return value;
}

void moxi_host_text(int32_t id,float x,float y,float w,float h,const char *text,float size,
                    int32_t face,int32_t bold,int32_t align,uint32_t color) {
    flush();
    JNIEnv *env = host->env;
    jstring value = utf8(text);
    (*env)->CallVoidMethod(env,host->view,host->text,id,x,y,w,h,value,size,face,bold,align,color);
    (*env)->DeleteLocalRef(env,value);
}
void moxi_host_control(int32_t kind,int32_t id,float x,float y,float w,float h,const char *label,
                       const char *glyph,float radius,float value,float low,float high,int32_t style,
                       uint32_t fill,uint32_t fg) {
    JNIEnv *env = host->env;
    jstring title = utf8(label);
    jstring icon = utf8(glyph);
    (*env)->CallVoidMethod(env,host->view,host->control,kind,id,x,y,w,h,title,icon,radius,value,low,high,style,fill,fg);
    (*env)->DeleteLocalRef(env,title);
    (*env)->DeleteLocalRef(env,icon);
}
void moxi_host_control_state(int32_t id,int32_t enabled,int32_t selected) {
    JNIEnv *env = host->env;
    (*env)->CallVoidMethod(env,host->view,host->controlState,id,enabled,selected);
}

// Small non-geometry calls. Keep service identifiers in sync with HostView.
enum { BEGIN, LAYER, COMPOSITE, RELABEL, INK, CAPTURE, RATE, KEY, MASK, DRAWINGS,
       EXPORT_STATUS, EXPORT_SET, PNG_BEGIN, PNG_ACQUIRE, PNG_SUBMIT, PNG_CANCEL };
static jlong service(int op, int arg, jlong a, jlong b, jlong c) {
    flush();
    JNIEnv *env = host->env;
    return (*env)->CallLongMethod(env,host->view,host->service,op,arg,a,b,c);
}
void moxi_host_begin(uint32_t color) { service(BEGIN,color,0,0,0); }
void moxi_host_end(void) { flush(); }
#define LAYER_CALLBACKS(prefix,slot) \
int64_t moxi_host_begin_##prefix##ink_layer(uint64_t epoch,uint64_t count) { \
    return service(LAYER,slot,epoch,count,0); \
} \
int32_t moxi_host_end_##prefix##ink_layer(uint64_t done) { return service(COMPOSITE,slot,done,0,0); }
LAYER_CALLBACKS(,0)
LAYER_CALLBACKS(active_,1)
LAYER_CALLBACKS(upper_,2)
LAYER_CALLBACKS(split_,3)
int32_t moxi_host_relabel_ink_layer(int32_t i,uint64_t e,uint64_t n,uint64_t m) {
    return service(RELABEL,i,e,n,m);
}
void moxi_host_enable_ink(int32_t enabled) { service(INK,enabled,0,0,0); }
void moxi_host_set_canvas_captures_pan(int32_t enabled) { service(CAPTURE,enabled,0,0,0); }
void moxi_host_set_ink_high_frame_rate(int enabled) { service(RATE,enabled,0,0,0); }
int32_t moxi_host_needs_shortcuts(void) { return !host->shortcuts; }
void moxi_host_shortcut(int32_t id,int32_t key,int32_t mods,const char *title) {
    (void)title;
    host->shortcuts = 1;
    service(KEY,id,key,mods,0);
}
void moxi_host_enable_shortcuts(uint32_t mask) { service(MASK,mask,0,0,0); }
void moxi_host_drawings(int32_t action) { service(DRAWINGS,action,0,0,0); }
int32_t moxi_host_file_export_status(void) { return service(EXPORT_STATUS,0,0,0,0); }
void moxi_host_ack_file_export(void) { service(EXPORT_SET,MOXI_FILE_EXPORT_IDLE,0,0,0); }
int32_t moxi_host_png_begin(int32_t w,int32_t h) { return service(PNG_BEGIN,w,h,0,0); }
int32_t moxi_host_png_acquire(int32_t row) { return service(PNG_ACQUIRE,row,0,0,0); }
int32_t moxi_host_png_margin(void) { return 0; }
int32_t moxi_host_png_submit(void) { return service(PNG_SUBMIT,0,0,0,0); }
void moxi_host_png_cancel(void) { service(PNG_CANCEL,0,0,0,0); }
int32_t moxi_host_svg_begin(int32_t editable) {
    (void)editable;
    if (host->svg) return 0;
    host->svg = fopen(host->export_path,"wb");
    if (host->svg) service(EXPORT_SET,MOXI_FILE_EXPORT_PENDING,0,0,0);
    return host->svg != NULL;
}
int32_t moxi_host_svg_ready(void) { return host->svg != NULL; }
intptr_t moxi_svg_sink_write(intptr_t context,const uint8_t *data,intptr_t count) {
    (void)context;
    return host->svg && count > 0 ? (intptr_t)fwrite(data,1,count,host->svg) : 0;
}
void moxi_host_svg_finish(int32_t result) {
    if (!host->svg || fclose(host->svg)) result = MOXI_FILE_EXPORT_FAILED;
    host->svg = NULL;
    service(EXPORT_SET,result,0,0,0);
}

intptr_t moxi_host_drawing_read(intptr_t ctx,void *data,intptr_t size) {
    FILE *input = ((Transfer *)ctx)->input;
    if (!input || size < 0) return -1;
    size_t n = fread(data,1,size,input);
    return ferror(input) ? -1 : (intptr_t)n;
}
int32_t moxi_host_drawing_write(intptr_t ctx,const void *data,int32_t size) {
    Transfer *t = (Transfer *)ctx;
    return size > 0 && moxi_ink_journal_stage_append(t->output,data,size,t->limit) == MOXI_INK_JOURNAL_OK;
}

static int stage(JNIEnv *env,Transfer *t,jstring path,uint64_t limit) {
    t->limit = limit;
    const char *file = (*env)->GetStringUTFChars(env,path,NULL);
    int result = moxi_ink_journal_open(file,MAX_RECORD,&t->output);
    (*env)->ReleaseStringUTFChars(env,path,file);
    return result == MOXI_INK_JOURNAL_OK;
}

jint JNI(copy)(JNIEnv *env,jobject view,jlong handle,jstring path,jboolean first) {
    SELECT();
    Transfer *t = &host->copy;
    if (first && !stage(env,t,path,storage_limit(host->storage))) return MOXI_COPY_FAILED;
    int result = moxi_app_drawing_copy_slice((intptr_t)t,first);
    if (result != MOXI_COPY_MORE) {
        if (result == MOXI_COPY_DONE && moxi_ink_journal_prepare_publication(t->output) != MOXI_INK_JOURNAL_OK)
            result = MOXI_COPY_FAILED;
        moxi_ink_journal_close(t->output);
        t->output = NULL;
    }
    return result;
}

jlong JNI(limit)(JNIEnv *env,jobject view,jlong handle) {
    SELECT();
    return storage_limit(host->storage);
}

jlong JNI(imageBudget)(JNIEnv *env,jobject view,jlong handle) {
    SELECT();
    return moxi_app_image_budget();
}

jlong JNI(prepareImage)(JNIEnv *env,jclass cls,jstring source,jlong budget) {
    (void)cls;
    const char *file = (*env)->GetStringUTFChars(env,source,NULL);
    if (!file) return 0;
    Transfer t = {.input=fopen(file,"rb")};
    (*env)->ReleaseStringUTFChars(env,source,file);
    if (!t.input) return 0;
    intptr_t prepared = moxi_app_prepare_image((intptr_t)&t,budget);
    fclose(t.input);
    return prepared;
}

jboolean JNI(finishImage)(JNIEnv *env,jobject view,jlong handle,jlong prepared) {
    SELECT();
    return moxi_app_finish_image(prepared,handle != 0);
}

jboolean JNI(load)(JNIEnv *env,jclass cls,jstring source,jstring target,jlong limit) {
    (void)cls;
    Transfer t = {.env=env,.source=source};
    const char *file = (*env)->GetStringUTFChars(env,source,NULL);
    t.input = fopen(file,"rb");
    (*env)->ReleaseStringUTFChars(env,source,file);
    if (!t.input) return 0;
    int ok = 0;
    if (stage(env,&t,target,limit)) {
        uint8_t prefix[256];
        fseek(t.input,0,SEEK_END);
        long size = ftell(t.input);
        rewind(t.input);
        size_t n = fread(prefix,1,sizeof(prefix),t.input);
        rewind(t.input);
        int kind = moxi_app_import_kind(prefix,n,size);
        if (kind == MOXI_IMPORT_EDITABLE) ok = moxi_app_import_drawing((intptr_t)&t);
        if (kind == MOXI_IMPORT_IMAGE) ok = moxi_app_import_image((intptr_t)&t);
        if (kind == MOXI_IMPORT_PATHS) ok = moxi_app_import_paths((intptr_t)&t);
        if (ok) ok = moxi_ink_journal_prepare_publication(t.output) == MOXI_INK_JOURNAL_OK;
        moxi_ink_journal_close(t.output);
    }
    fclose(t.input);
    return ok;
}

int32_t moxi_host_svg_parse(intptr_t ctx,void *object,MoxiSvgPage page,MoxiSvgPath path) {
    Transfer *t = (Transfer *)ctx;
    t->stage = object;
    t->page = page;
    t->path = path;
    JNIEnv *env = t->env;
    jclass svg = (*env)->FindClass(env,"org/moxi/host/Svg");
    jmethodID parse = (*env)->GetStaticMethodID(env,svg,"parse","(Ljava/lang/String;J)Z");
    return (*env)->CallStaticBooleanMethod(env,svg,parse,t->source,(jlong)t);
}
jboolean Java_org_moxi_host_Svg_page(JNIEnv *env,jclass cls,jlong ctx,jdouble w,jdouble h) {
    (void)env; (void)cls;
    Transfer *t = (Transfer *)ctx;
    return t->page(t->stage,w,h);
}
jboolean Java_org_moxi_host_Svg_path(JNIEnv *env,jclass cls,jlong ctx,jbyteArray data,jint rgba,
                                      jboolean filled,jdouble width) {
    (void)cls;
    Transfer *t = (Transfer *)ctx;
    jsize n = (*env)->GetArrayLength(env,data);
    jbyte *p = (*env)->GetByteArrayElements(env,data,NULL);
    if (!p) return 0;
    int ok = t->path(t->stage,(uint8_t *)p,n,rgba,filled,width,1,0,0,1,0,0);
    (*env)->ReleaseByteArrayElements(env,data,p,JNI_ABORT);
    return ok;
}

void JNI(edit)(JNIEnv *env,jobject view,jlong handle,jint id,jbyteArray data) {
    SELECT();
    jbyte *bytes = (*env)->GetByteArrayElements(env,data,NULL);
    if (!bytes) return;
    moxi_app_text_input(id,(const char *)bytes);
    (*env)->ReleaseByteArrayElements(env,data,bytes,JNI_ABORT);
}

void moxi_host_path_quad(float cx,float cy,float x,float y) {
    emit((Command){QUAD,0,0,{cx,cy,x,y}});
}
void moxi_host_linear_gradient(float x,float y,float w,float h,float sx,float sy,
                               float ex,float ey,uint32_t a,uint32_t b,float opacity) {
    flush();
    JNIEnv *env = host->env;
    (*env)->CallVoidMethod(env,host->view,host->gradient,x,y,w,h,sx,sy,ex,ey,a,b,opacity);
}
static void draw_bitmap(const uint8_t *data,int32_t n,int32_t pw,int32_t ph,
                        float x,float y,float right,float bottom,float opacity,jboolean tiled,jboolean replace) {
    if (!data || pw <= 0 || ph <= 0 || n < 0 || (int64_t)pw*ph > n/4) return;
    flush();
    JNIEnv *env = host->env;
    jobject bytes = (*env)->NewDirectByteBuffer(env,(void *)data,n);
    (*env)->CallVoidMethod(env,host->view,host->bitmap,bytes,pw,ph,x,y,right,bottom,opacity,tiled,replace);
    (*env)->DeleteLocalRef(env,bytes);
}
void moxi_host_bitmap(const uint8_t *data,int32_t n,int32_t pw,int32_t ph,
                      float x,float y,float w,float h,float opacity) {
    draw_bitmap(data,n,pw,ph,x,y,x+w,y+h,opacity,JNI_FALSE,JNI_FALSE);
}
void moxi_host_bitmap_tile(const uint8_t *data,int32_t n,int32_t pw,int32_t ph,
                           float left,float top,float right,float bottom,int32_t replace) {
    draw_bitmap(data,n,pw,ph,left,top,right,bottom,1,JNI_TRUE,replace ? JNI_TRUE : JNI_FALSE);
}
void moxi_host_set_content_extent(float w,float h) {
    JNIEnv *env = host->env;
    (*env)->CallVoidMethod(env,host->view,host->extent,w,h);
}
void moxi_host_text_field(int32_t id,float x,float y,float w,float h,const char *value,
                          const char *placeholder,const char *label,float size,uint32_t fill,
                          uint32_t fg,uint32_t border,float radius,int32_t multi) {
    JNIEnv *env = host->env;
    jstring text=utf8(value), hint=utf8(placeholder), title=utf8(label);
    (*env)->CallVoidMethod(env,host->view,host->field,id,x,y,w,h,text,hint,title,size,fill,fg,border,radius,multi);
    (*env)->DeleteLocalRef(env,text);
    (*env)->DeleteLocalRef(env,hint);
    (*env)->DeleteLocalRef(env,title);
}
// Native controls supply roles, actions, ranges, and focus. Merge the portable
// descriptions before HostView prunes untouched children at the end of the frame.
void moxi_host_begin_accessibility(void) {
    JNIEnv *env = host->env;
    (*env)->CallVoidMethod(env,host->view,host->clearHints);
}
void moxi_host_set_accessibility_node(int index,int id,int parent,int role,const char *label,
    const char *value,const char *hint,float x,float y,float w,float h,int enabled,int focused,
    int selected,int checked,int expanded,int range,float min,float max,float now,int actions) {
    (void)index; (void)parent; (void)role; (void)value; (void)x; (void)y; (void)w; (void)h;
    (void)focused; (void)checked; (void)expanded; (void)range; (void)min; (void)max; (void)now; (void)actions;
    JNIEnv *env = host->env;
    jstring name=utf8(label), description=utf8(hint);
    (*env)->CallVoidMethod(env,host->view,host->describe,id,name,description,enabled,selected);
    (*env)->DeleteLocalRef(env,name);
    (*env)->DeleteLocalRef(env,description);
}
void moxi_host_end_accessibility(void) {}
int32_t moxi_host_offer_file_export(const char *filename,const char *mime,const char *data,int32_t n) {
    if (!data || n < 0 || n > (64<<20)) return 1;
    JNIEnv *env = host->env;
    jobject bytes=(*env)->NewDirectByteBuffer(env,(void *)data,n);
    jstring name=utf8(filename), type=utf8(mime);
    int result=(*env)->CallIntMethod(env,host->view,host->offer,name,type,bytes);
    (*env)->DeleteLocalRef(env,name);
    (*env)->DeleteLocalRef(env,type);
    (*env)->DeleteLocalRef(env,bytes);
    return result;
}
