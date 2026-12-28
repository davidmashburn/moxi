package org.moxi.host;

import android.graphics.*;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** Native display-list playback and incremental transparent layer caches. */
final class Painter {
    private static final int RECT=0, OVAL=1, LINE=2, CLIP=3, RESTORE=4, OPACITY=5,
        PATH=6, MOVE=7, SEGMENT=8, CUBIC=9, CLOSE=10, PAINT=11;
    private static final class Layer {
        Bitmap bitmap;
        Canvas canvas;
        long epoch, count;
    }
    private final Layer[] layers = {new Layer(), new Layer(), new Layer()};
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
        Layer l = layers[slot];
        if (l.canvas == null) {
            if (android.os.SystemClock.uptimeMillis() < retryAfter) return -1;
            // Limit all three caches together to 72 MiB or a quarter of the heap.
            long bytes = Math.min(72L << 20, Runtime.getRuntime().maxMemory()/4);
            if (12L * width * height > bytes) return -1;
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
                case RESTORE: canvas.restore(); break;
                case OPACITY: canvas.saveLayerAlpha(null,Math.round(x*2.55f)); break;
                case PATH: path.rewind(); break;
                case MOVE: path.moveTo(x,y); break;
                case SEGMENT: path.lineTo(x,y); break;
                case CUBIC: path.cubicTo(x,y,w,h,r,s); break;
                case CLOSE: path.close(); break;
                case PAINT:
                    if (x > 0) { style(color,0,x); canvas.drawPath(path,paint); }
                    if (y > 0 && w > 0) { style(stroke,y,w); canvas.drawPath(path,paint); }
                    break;
                default: throw new IllegalStateException("Unknown native geometry command");
            }
        }
    }

    void text(float x,float y,float w,float h,String value,float size,int face,int bold,int align,int rgba) {
        style(rgba,0,1);
        Typeface family = face == 1 ? Typeface.SERIF : face == 2 ? Typeface.MONOSPACE : Typeface.DEFAULT;
        paint.setTypeface(Typeface.create(family,bold == 0 ? Typeface.NORMAL : Typeface.BOLD));
        paint.setTextSize(size);
        paint.setTextAlign(align == 1 ? Paint.Align.CENTER : align == 2 ? Paint.Align.RIGHT : Paint.Align.LEFT);
        paint.setTextScaleX(1);
        float measured = paint.measureText(value);
        if (measured > w && w > 0) paint.setTextScaleX(w/measured);
        canvas.drawText(value,x+w*align/2,y+(h-paint.ascent()-paint.descent())/2,paint);
    }
}
