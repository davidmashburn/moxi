package org.moxi.host;

import android.graphics.*;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextPaint;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Native display-list playback and incremental transparent layer caches. */
final class Painter {
    private static final int RECT=0, OVAL=1, LINE=2, CLIP=3, RESTORE=4, OPACITY=5,
        PATH=6, MOVE=7, SEGMENT=8, CUBIC=9, CLOSE=10, PAINT=11, QUAD=12, PATH_GRADIENT=13, PATH_RADIAL=14, TRANSFORM=15, PATH_EVEN_ODD=16, PATH_STOP=17, PATH_CLIP=18;
    // Commands may arrive in multiple batches for one path. Reuse the arrays
    // by stop count, including both endpoints required by Android shaders.
    private final int[][] colors = new int[7][];
    private final float[][] offsets = new float[7][];
    private final int[] interior = new int[5];
    private final float[] positions = new float[5];
    private int stopCount;

    private int prepareStops(int start,int end) {
        int n = stopCount + 2;
        if (colors[n] == null) {
            colors[n] = new int[n];
            offsets[n] = new float[n];
            offsets[n][n-1] = 1;
        }
        colors[n][0] = argb(start);
        colors[n][n-1] = argb(end);
        System.arraycopy(interior,1,colors[n],1,stopCount);
        System.arraycopy(positions,1,offsets[n],1,stopCount);
        return n;
    }
    private static final class Layer {
        Bitmap bitmap;
        Canvas canvas;
        long epoch, count;
    }
    private static final int SPLIT = 3;
    private final Layer[] layers = {new Layer(), new Layer(), new Layer(), new Layer()};
    private static final BlendMode[] MODES = {
        BlendMode.SRC_OVER, BlendMode.MULTIPLY, BlendMode.SCREEN, BlendMode.OVERLAY,
        BlendMode.DARKEN, BlendMode.LIGHTEN, BlendMode.COLOR_DODGE, BlendMode.COLOR_BURN,
        BlendMode.SOFT_LIGHT, BlendMode.HARD_LIGHT, BlendMode.DIFFERENCE, BlendMode.EXCLUSION,
        BlendMode.HUE, BlendMode.SATURATION, BlendMode.COLOR, BlendMode.LUMINOSITY
    };
    private final PorterDuffXfermode replaceTile = new PorterDuffXfermode(PorterDuff.Mode.SRC);
    private final Paint tilePaint = new Paint(0);
    private final Paint groupPaint = new Paint();
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    private final Path path = new Path(), clip = new Path();
    private final RectF viewport = new RectF();
    private final Canvas[] stack = new Canvas[5];
    private int depth, width, height;
    private static final long CACHE_RETRY_MS = 10000;
    private long retryAfter;
    private float density;
    private Canvas canvas;
    Bitmap png;
    private boolean acquired;

    Painter() {
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setStrokeJoin(Paint.Join.ROUND);
    }

    void release() {
        for (Layer l : layers) {
            l.canvas = null;
            l.bitmap = null;
            l.count = 0;
        }
    }

    // The next invalidation must not immediately undo a memory-trim request.
    // Draw directly until normal frame traffic reaches the retry deadline.
    void trim() {
        image = null;
        row = null;
        release();
        retryAfter = android.os.SystemClock.uptimeMillis() + CACHE_RETRY_MS;
    }

    void attach(Canvas target, int w, int h, float scale) {
        if (width != w || height != h || density != scale) release();
        width = w;
        height = h;
        density = scale;
        viewport.set(0, 0, w/scale, h/scale);
        canvas = target;
        canvas.save();
        canvas.scale(scale, scale);
    }
    void detach() {
        canvas.restore();
        canvas = null;
    }
    void clear(int rgba) { canvas.drawColor(argb(rgba)); }
    private void push(Canvas next) { stack[depth++] = canvas; canvas = next; }
    private void pop() { canvas = stack[--depth]; stack[depth] = null; }

    long layer(int slot, long epoch, long count) {
        Layer split = layers[SPLIT];
        if (split.canvas != null && split.epoch != epoch) {
            split.canvas = null;
            split.bitmap = null;
            split.count = 0;
        }
        Layer l = layers[slot];
        if (l.canvas == null) {
            if (android.os.SystemClock.uptimeMillis() < retryAfter) return -1;
            // Limit all caches together to 72 MiB or a quarter of the heap.
            long bytes = Math.min(72L << 20, Runtime.getRuntime().maxMemory()/4);
            if ((slot == SPLIT ? 16L : 12L) * width * height > bytes) return -1;
            try {
                l.bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
                l.canvas = new Canvas(l.bitmap);
                l.canvas.scale(density, density);
            } catch (OutOfMemoryError unavailable) {
                l.bitmap = null;
                retryAfter = android.os.SystemClock.uptimeMillis() + CACHE_RETRY_MS;
                return -1;
            }
        }
        if (l.epoch != epoch || count < l.count) {
            l.bitmap.eraseColor(Color.TRANSPARENT);
            l.epoch = epoch;
            l.count = 0;
        }
        push(l.canvas);
        return l.count;
    }
    void composite(int slot, long completed) {
        Layer l = layers[slot];
        l.count = completed;
        pop();
        canvas.drawBitmap(l.bitmap, null, viewport, null);
    }
    int relabel(int slot, long epoch, long expected, long count) {
        if (slot < 0 || slot >= layers.length) return 0;
        Layer l = layers[slot];
        if (l.canvas == null || l.epoch != epoch || l.count != expected) return 0;
        l.count = count;
        return 1;
    }
    boolean beginPng(int w, int h) {
        if (w <= 0 || h <= 0 || Math.max(w,h) > 16384 || (long)w*h > 16*1024*1024) return false;
        try { png = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888); }
        catch (OutOfMemoryError unavailable) { return false; }
        return true;
    }
    int acquire(int row) {
        if (row != 0 || acquired || png == null) return -1;
        push(new Canvas(png));
        acquired = true;
        return png.getHeight();
    }
    Bitmap finishPng() {
        if (acquired) pop();
        acquired = false;
        Bitmap result = png;
        png = null;
        return result;
    }

    static int argb(int rgba) { return Integer.rotateRight(rgba, 8); }
    private void style(int color, float width, float alpha) {
        paint.setColor(argb(color));
        if (alpha < 1) paint.setAlpha(Math.round(paint.getAlpha()*alpha));
        paint.setStyle(width > 0 ? Paint.Style.STROKE : Paint.Style.FILL);
        if (width > 0) paint.setStrokeWidth(width);
    }

    // The native buffer is valid only for this call. No allocation per vertex.
    void batch(ByteBuffer b, int count) {
        b.order(ByteOrder.nativeOrder()).rewind();
        while (count-- > 0) {
            int op = b.getInt(), color = b.getInt(), stroke = b.getInt();
            float x=b.getFloat(), y=b.getFloat(), w=b.getFloat(), h=b.getFloat();
            float r=b.getFloat(), s=b.getFloat();
            switch (op) {
                case RECT:
                    style(color,s,1);
                    canvas.drawRoundRect(x,y,x+w,y+h,r,r,paint);
                    break;
                case OVAL:
                    style(color,s,1);
                    canvas.drawOval(x,y,x+w,y+h,paint);
                    break;
                case LINE:
                    style(color,s,1);
                    canvas.drawLine(x,y,w,h,paint);
                    break;
                case CLIP:
                    canvas.save();
                    clip.rewind();
                    clip.addRoundRect(x,y,x+w,y+h,r,r,Path.Direction.CW);
                    canvas.clipPath(clip);
                    break;
                case TRANSFORM: {
                    Matrix transform = new Matrix();
                    transform.setValues(new float[]{x,w,r,y,h,s,0,0,1});
                    canvas.save();
                    canvas.concat(transform);
                    break;
                }
                case RESTORE: canvas.restore(); break;
                case OPACITY:
                    if (color == 0) canvas.saveLayerAlpha(null,Math.round(x*2.55f));
                    else {
                        groupPaint.setAlpha(Math.round(x*2.55f));
                        groupPaint.setBlendMode(MODES[color]);
                        canvas.saveLayer(null,groupPaint);
                    }
                    break;
                case PATH: stopCount=0; path.rewind(); path.setFillType(Path.FillType.WINDING); break;
                case PATH_STOP:
                    if (stopCount < 4 && x > positions[stopCount] && x < 1) {
                        positions[++stopCount] = x;
                        interior[stopCount] = argb(color);
                    }
                    break;
                case PATH_CLIP: canvas.save(); canvas.clipPath(path); break;
                case PATH_EVEN_ODD: path.setFillType(Path.FillType.EVEN_ODD); break;
                case MOVE: path.moveTo(x,y); break;
                case SEGMENT: path.lineTo(x,y); break;
                case QUAD: path.quadTo(x,y,w,h); break;
                case CUBIC: path.cubicTo(x,y,w,h,r,s); break;
                case CLOSE: path.close(); break;
                case PATH_RADIAL: {
                    style(0xffffffff,0,1);
                    int n = prepareStops(color,stroke);
                    Shader disk = new RadialGradient(0,0,1,colors[n],offsets[n],Shader.TileMode.CLAMP);
                    Matrix basis = new Matrix();
                    basis.setValues(new float[] {w,r,x,h,s,y,0,0,1});
                    disk.setLocalMatrix(basis);
                    paint.setShader(disk);
                    canvas.drawPath(path,paint);
                    paint.setShader(null);
                    break;
                }
                case PATH_GRADIENT:
                    style(0xffffffff,0,1);
                    if (x == w && y == h) style(color,0,1);
                    else {
                        int n = prepareStops(color,stroke);
                        paint.setShader(new LinearGradient(x,y,w,h,colors[n],offsets[n],Shader.TileMode.CLAMP));
                    }
                    canvas.drawPath(path,paint);
                    paint.setShader(null);
                    break;
                case PAINT:
                    if (x > 0) { style(color,0,x); canvas.drawPath(path,paint); }
                    if (y > 0 && w > 0) { style(stroke,y,w); canvas.drawPath(path,paint); }
                    break;
                default: throw new IllegalStateException("Unknown native geometry command");
            }
        }
    }

    void gradient(float x,float y,float w,float h,float sx,float sy,float ex,float ey,
                  int a,int b,float opacity) {
        style(0xffffffff,0,opacity);
        if (sx == ex && sy == ey) style(a,0,opacity);
        else paint.setShader(new LinearGradient(sx,sy,ex,ey,argb(a),argb(b),Shader.TileMode.CLAMP));
        canvas.drawRect(x,y,x+w,y+h,paint);
        paint.setShader(null);
    }
    private Bitmap image;
    private int[] row;
    void bitmap(ByteBuffer data,int pw,int ph,float x,float y,float right,float bottom,float opacity,boolean tiled,boolean replace) {
        if ((long)pw*ph > 16*1024*1024) return;
        if (image == null || image.getWidth() != pw || image.getHeight() != ph) {
            image = Bitmap.createBitmap(pw,ph,Bitmap.Config.ARGB_8888);
            row = new int[pw];
        }
        // Source is straight RGBA8. setPixels handles native layout and premultiplication.
        data.order(ByteOrder.BIG_ENDIAN);
        for (int j=0;j<ph;j++) {
            for (int i=0;i<pw;i++) row[i] = argb(data.getInt());
            image.setPixels(row,0,pw,0,j,pw,1);
        }
        style(0xffffffff,0,opacity);
        if (tiled) tilePaint.setXfermode(replace ? replaceTile : null);
        canvas.drawBitmap(image,null,new RectF(x,y,right,bottom),tiled ? tilePaint : paint);
    }
    void text(float x,float y,float w,float h,String value,float size,int face,int bold,int align,int rgba,boolean label) {
        style(rgba,0,1);
        Typeface family = face == 1 ? Typeface.SERIF : face == 2 ? Typeface.MONOSPACE : Typeface.DEFAULT;
        paint.setTypeface(Typeface.create(family,bold == 0 ? Typeface.NORMAL : Typeface.BOLD));
        paint.setTextSize(size);
        paint.setTextAlign(align == 1 ? Paint.Align.CENTER : align == 2 ? Paint.Align.RIGHT : Paint.Align.LEFT);
        paint.setTextScaleX(1);
        float measured = paint.measureText(value);
        // A label owns a layout box. Anonymous scene text stays on one baseline.
        if (label && size > 0 && w > 0 && h >= 2*size && (measured > w || value.indexOf('\n') >= 0)) {
            TextPaint font = new TextPaint(paint);
            font.setTextAlign(Paint.Align.LEFT);
            Layout.Alignment alignment = align == 1 ? Layout.Alignment.ALIGN_CENTER :
                align == 2 ? Layout.Alignment.ALIGN_OPPOSITE : Layout.Alignment.ALIGN_NORMAL;
            StaticLayout lines = StaticLayout.Builder.obtain(value,0,value.length(),font,Math.max(1,(int)w))
                .setAlignment(alignment).setIncludePad(false).build();
            canvas.save();
            canvas.clipRect(x,y,x+w,y+h);
            canvas.translate(x,y+Math.max(0,h-lines.getHeight())/2);
            canvas.scale(1,Math.min(1,h/Math.max(1,lines.getHeight())));
            lines.draw(canvas);
            canvas.restore();
            return;
        }
        if (measured > w && w > 0) paint.setTextScaleX(w/measured);
        canvas.drawText(value,x+w*align/2,y+(h-paint.ascent()-paint.descent())/2,paint);
    }
}
