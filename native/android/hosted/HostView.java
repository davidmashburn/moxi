package org.moxi.host;

import android.graphics.*;
import android.os.Build;
import android.util.*;
import android.view.*;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;

/** One portable app instance and its native view hierarchy, confined to the UI thread. */
final class HostView extends ViewGroup {
    static { System.loadLibrary("moxi_host"); }
    private native long create(String output);
    private native void destroy(long handle);
    private native boolean frame(long handle,float w,float h,float dt);
    private native void input(long handle,int kind,int id,float x,float y);
    private native void edit(long handle,int id,byte[] text);
    private native void pen(long handle,long sequence,long ms,int id,int phase,
                            float x,float y,float pressure,float altitude,float azimuth,int flags);
    private native int copy(long handle,String file,boolean first);
    private native long limit(long handle);
    private native long imageBudget(long handle);
    static native long prepareImage(String source,long budget);
    private native boolean finishImage(long handle,long prepared);
    static native boolean load(String source,String destination,long limit);

    // Synchronous service calls from host.c.
    private static final int BEGIN=0, LAYER=1, COMPOSITE=2, RELABEL=3, INK=4, CAPTURE=5,
        RATE=6, KEY=7, MASK=8, DRAWINGS=9, EXPORT_STATUS=10, EXPORT_SET=11,
        PNG_BEGIN=12, PNG_ACQUIRE=13, PNG_SUBMIT=14, PNG_CANCEL=15;
    private static final int ACTION=20, SHORTCUT=23, MEMORY_PRESSURE=24;
    private static final int DOWN=1, MOVE=2, UP=3, CANCEL=4;
    private static final int[] TOUCH={0,16,17,18,19}, MOUSE={0,1,6,5,19};
    private static final int STYLUS=1, PRESSURE=2, TILT=4, INVERTED=32;
    private static final float HALF_PI=(float)Math.PI/2;
    private static final class Contact {
        boolean pen, mouse;
        int flags;
        long sequence;
        float x,y,pressure=1;
    }
    private final SparseArray<Contact> contacts = new SparseArray<>();
    private final SparseIntArray keys = new SparseIntArray();
    private final SparseArray<Control> controls = new SparseArray<>();
    private final SparseArray<Field> fields = new SparseArray<>();
    private int contentHeight;
    private final CanvasActivity activity;
    private final Painter painter = new Painter();
    private final float scale;
    private long handle, sequence, lastFrame;
    private int mask;
    private boolean ink, capture, highRate, fast;

    private String openLibrary(boolean restore,boolean create) throws java.io.IOException {
        return activity.openLibrary(restore,create);
    }

    HostView(CanvasActivity activity) {
        super(activity);
        this.activity = activity;
        scale = getResources().getDisplayMetrics().density;
        setWillNotDraw(false);
        setFocusableInTouchMode(true);
        handle = create(activity.output.getPath());
        if (handle == 0) throw new IllegalStateException("Cannot allocate hosted application");
    }
    void close() {
        if (handle == 0) return;
        cancelAll();
        destroy(handle);
        handle = 0;
        painter.release();
    }
    long availablePixels() { return handle == 0 ? 0 : imageBudget(handle); }
    boolean placeImage(long prepared,boolean apply) {
        boolean added = finishImage(apply ? handle : 0,prepared);
        if (added) invalidate();
        return added;
    }
    long fileLimit() { return limit(handle); }
    int copyTo(File file,boolean first) { return copy(handle,file.getPath(),first); }
    void pressure() {
        if (handle != 0) {
            painter.trim();
            input(handle,MEMORY_PRESSURE,0,0,0);
            invalidate();
        }
    }

    @Override protected void onMeasure(int widthSpec,int heightSpec) {
        setMeasuredDimension(MeasureSpec.getSize(widthSpec),
                Math.max(contentHeight,MeasureSpec.getSize(heightSpec)));
    }
    private void extent(float width,float height) {
        int next = Math.max(0,Math.round(height*scale));
        if (next != contentHeight) {
            contentHeight = next;
            post(this::requestLayout);
        }
    }
    @Override protected void onLayout(boolean changed,int l,int t,int r,int b) {
        for (int i=0;i<controls.size();i++) controls.valueAt(i).place();
        for (int i=0;i<fields.size();i++) fields.valueAt(i).place();
    }
    @Override protected void onDraw(Canvas canvas) {
        if (handle == 0) return;
        long now = System.nanoTime();
        float dt = lastFrame == 0 ? 0 : Math.min(.1f,(now-lastFrame)*1e-9f);
        lastFrame = now;
        painter.attach(canvas,getWidth(),getHeight(),scale);
        for (int i=0;i<controls.size();i++) controls.valueAt(i).used = false;
        for (int i=0;i<fields.size();i++) fields.valueAt(i).used = false;
        float viewport = ((View)getParent()).getHeight()/scale;
        if (frame(handle,getWidth()/scale,viewport,dt)) postInvalidateOnAnimation();
        painter.detach();
        for (int i=fields.size()-1;i>=0;i--) {
            Field f = fields.valueAt(i);
            if (f.used) f.place();
            else {
                removeViewInLayout(f);
                fields.removeAt(i);
            }
        }
        for (int i=controls.size()-1;i>=0;i--) {
            Control c = controls.valueAt(i);
            if (!c.used) {
                removeViewInLayout(c);
                controls.removeAt(i);
            } else c.place();
        }
    }

    private String decode(ByteBuffer buffer) { return StandardCharsets.UTF_8.decode(buffer).toString(); }
    private void gradient(float x,float y,float w,float h,float sx,float sy,float ex,float ey,
                          int a,int b,float alpha) {
        painter.gradient(x,y,w,h,sx,sy,ex,ey,a,b,alpha);
    }
    private void bitmap(ByteBuffer data,int pw,int ph,float x,float y,float right,float bottom,float alpha,boolean tiled,boolean replace) {
        painter.bitmap(data,pw,ph,x,y,right,bottom,alpha,tiled,replace);
    }
    private int offer(String name,String mime,ByteBuffer bytes) {
        return activity.export(name,mime,bytes);
    }
    void edited(int id,String value) {
        if (handle == 0) return;
        edit(handle,id,(value+"\0").getBytes(StandardCharsets.UTF_8));
        invalidate();
    }
    private void field(int id,float x,float y,float w,float h,String value,String hint,String label,
                       float size,int fill,int fg,int border,float radius,int multi) {
        Field f = fields.get(id);
        if (f == null || f.isSingleLine() != (multi == 0)) {
            if (f != null) removeViewInLayout(f);
            f = new Field(this,id,multi != 0);
            fields.put(id,f);
            addViewInLayout(f,-1,new LayoutParams(0,0),true);
        }
        f.bounds.set(Math.round(x*scale),Math.round(y*scale),Math.round((x+w)*scale),Math.round((y+h)*scale));
        f.update(value,hint,label,size,fill,fg,border,radius,scale);
    }
    private void clearHints() {
        for (int i=0;i<controls.size();i++) controls.valueAt(i).setTooltipText(null);
        for (int i=0;i<fields.size();i++) fields.valueAt(i).setTooltipText(null);
    }
    private void describe(int id,String name,String hint,int enabled,int selected) {
        Control c = controls.get(id);
        View node = c == null ? fields.get(id) : c;
        if (node == null) return;
        if (!name.isEmpty()) node.setContentDescription(name);
        if (!hint.isEmpty()) node.setTooltipText(hint);
        if (c != null) c.state(enabled != 0,selected != 0);
        else node.setEnabled(enabled != 0);
    }
    private static final int PREFERENCE_DAMAGED = -2;
    private int preference(int key,boolean save,ByteBuffer bytes) {
        try {
            android.content.SharedPreferences values =
                getContext().getSharedPreferences("moxi.preferences",android.content.Context.MODE_PRIVATE);
            String name = Integer.toString(key);
            if (save) {
                android.content.SharedPreferences.Editor edit = values.edit();
                if (bytes == null) edit.remove(name);
                else {
                    byte[] data = new byte[bytes.remaining()];
                    bytes.get(data);
                    edit.putString(name,Base64.encodeToString(data,Base64.NO_WRAP));
                }
                edit.apply();
                return 1;
            }
            byte[] data;
            try {
                String encoded = values.getString(name,null);
                if (encoded == null) return 0;
                if (encoded.length() > 4*((bytes.remaining()+2)/3)) return PREFERENCE_DAMAGED;
                data = Base64.decode(encoded,Base64.NO_WRAP);
                if (data.length == 0 || data.length > bytes.remaining()
                        || !encoded.equals(Base64.encodeToString(data,Base64.NO_WRAP)))
                    return PREFERENCE_DAMAGED;
            } catch (ClassCastException | IllegalArgumentException damaged) {
                return PREFERENCE_DAMAGED;
            }
            bytes.put(data);
            return data.length;
        } catch (RuntimeException unavailable) {
            return save ? 0 : -1;
        }
    }
    private void batch(ByteBuffer bytes,int count) { painter.batch(bytes,count); }
    private void text(int id,float x,float y,float w,float h,String value,float size,
                      int face,int bold,int align,int rgba) {
        painter.text(x,y,w,h,value,size,face,bold,align,rgba,id != 0);
        if (id != 0) widget(id,Control.LABEL).update(x,y,w,h,value,"",0,0,0,0,0,0,0);
    }
    private Control widget(int id,int kind) {
        Control c = controls.get(id);
        if (c == null || c.kind != kind) {
            if (c != null) removeViewInLayout(c);
            c = new Control(this,id,kind,scale);
            controls.put(id,c);
            addViewInLayout(c,-1,new LayoutParams(0,0),true);
        }
        return c;
    }
    private void control(int kind,int id,float x,float y,float w,float h,String title,String icon,
                         float radius,float value,float min,float max,int style,int fill,int fg) {
        widget(id,kind).update(x,y,w,h,title,icon,radius,value,min,max,style,fill,fg);
    }
    private void controlState(int id,int enabled,int selected) {
        Control c = controls.get(id);
        if (c != null) c.state(enabled != 0,selected != 0);
    }
    void action(int id,float value) {
        if (handle == 0) return;
        input(handle,ACTION,id,value,0);
        invalidate();
    }

    private long service(int op,int arg,long a,long b,long c) {
        switch (op) {
            case BEGIN: painter.clear(arg); break;
            case LAYER: return painter.layer(arg,a,b);
            case COMPOSITE: painter.composite(arg,a); return 1;
            case RELABEL: return painter.relabel(arg,a,b,c);
            case INK: ink = arg != 0; break;
            case CAPTURE: capture = arg != 0; break;
            case RATE: highRate = arg != 0; refreshRate(); break;
            case KEY: keys.put((int)a*16+(int)b,arg); break;
            case MASK: mask = arg; break;
            case DRAWINGS: post(() -> { if (handle != 0) activity.drawings(arg); }); break;
            case EXPORT_STATUS: return activity.status;
            case EXPORT_SET: activity.documentStatus(arg,(int)a); break;
            case PNG_BEGIN:
                if (activity.status != CanvasActivity.IDLE || !painter.beginPng(arg,(int)a)) return 0;
                activity.status = CanvasActivity.PENDING;
                return 1;
            case PNG_ACQUIRE: return painter.acquire(arg);
            case PNG_SUBMIT: activity.savePng(painter.finishPng()); return 1;
            case PNG_CANCEL: painter.finishPng(); activity.finishExport(CanvasActivity.CANCELLED); break;
            default: throw new IllegalStateException("Unknown host service");
        }
        return 0;
    }

    private void refreshRate() {
        boolean next = highRate && contacts.size() != 0;
        if (fast == next) return;
        fast = next;
        Window window = activity.getWindow();
        WindowManager.LayoutParams params = window.getAttributes();
        params.preferredRefreshRate = 0;
        if (next && getDisplay() != null) {
            Display.Mode current = getDisplay().getMode();
            for (Display.Mode m : getDisplay().getSupportedModes()) {
                if (m.getPhysicalWidth() == current.getPhysicalWidth() &&
                    m.getPhysicalHeight() == current.getPhysicalHeight())
                    params.preferredRefreshRate = Math.max(params.preferredRefreshRate,m.getRefreshRate());
            }
        }
        window.setAttributes(params);
    }
    @Override public boolean onKeyDown(int code,KeyEvent event) {
        if (handle == 0 || event.isAltPressed() || contacts.size() != 0) return false;
        int key = event.getUnicodeChar(0);
        switch (code) {
            case KeyEvent.KEYCODE_ESCAPE: key = 27; break;
            case KeyEvent.KEYCODE_FORWARD_DEL: case KeyEvent.KEYCODE_DEL: key = 127; break;
            case KeyEvent.KEYCODE_TAB: key = 9; break;
        }
        int mods = (event.isShiftPressed()?1:0) | (event.isCtrlPressed() || event.isMetaPressed()?2:0);
        int slot = keys.get(key*16+mods);
        if (slot == 0 || (mask & (1 << (slot-1))) == 0) return super.onKeyDown(code,event);
        if (event.getRepeatCount() == 0) input(handle,SHORTCUT,slot,0,0);
        invalidate();
        return true;
    }

    private void sample(MotionEvent event,int i,int history,int phase) {
        int id = event.getPointerId(i)+1;
        Contact c = contacts.get(id);
        if (c == null) return;
        boolean past = history >= 0;
        float x = (past ? event.getHistoricalX(i,history) : event.getX(i))/scale;
        float y = (past ? event.getHistoricalY(i,history) : event.getY(i))/scale;
        if (c.pen) {
            float p = past ? event.getHistoricalPressure(i,history) : event.getPressure(i);
            if (p > 0) { c.pressure = Math.min(1,p); c.flags |= PRESSURE; }
            float tilt = past ? event.getHistoricalAxisValue(MotionEvent.AXIS_TILT,i,history)
                              : event.getAxisValue(MotionEvent.AXIS_TILT,i);
            if (tilt > 0) c.flags |= TILT;
            float orientation = past ? event.getHistoricalOrientation(i,history) : event.getOrientation(i);
            float azimuth = orientation - HALF_PI;
            if (azimuth < 0) azimuth += 4*HALF_PI;
            if (phase != UP || c.x != x || c.y != y) c.sequence = ++sequence;
            pen(handle,c.sequence,past ? event.getHistoricalEventTime(history) : event.getEventTime(),
                id,phase,x,y,c.pressure,HALF_PI-tilt,azimuth,c.flags);
        } else input(handle,(c.mouse ? MOUSE : TOUCH)[phase],id,x,y);
        c.x = x;
        c.y = y;
    }
    void cancelAll() {
        for (int i=0;i<contacts.size();i++) {
            Contact c = contacts.valueAt(i);
            int id = contacts.keyAt(i);
            if (c.pen) pen(handle,c.sequence,android.os.SystemClock.uptimeMillis(),id,CANCEL,
                           c.x,c.y,c.pressure,HALF_PI,0,c.flags);
            else input(handle,TOUCH[CANCEL],id,c.x,c.y);
        }
        contacts.clear();
        refreshRate();
        invalidate();
    }
    @Override public boolean onTouchEvent(MotionEvent event) {
        if (handle == 0) return false;
        int index = event.getActionIndex(), id = event.getPointerId(index)+1;
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN: case MotionEvent.ACTION_POINTER_DOWN:
                if (capture) getParent().requestDisallowInterceptTouchEvent(true);
                int tool = event.getToolType(index);
                Contact c = new Contact();
                c.pen = ink && (tool == MotionEvent.TOOL_TYPE_STYLUS || tool == MotionEvent.TOOL_TYPE_ERASER);
                c.mouse = tool == MotionEvent.TOOL_TYPE_MOUSE;
                c.flags = STYLUS | (tool == MotionEvent.TOOL_TYPE_ERASER ? INVERTED : 0);
                InputDevice device = event.getDevice();
                if (device != null && device.getMotionRange(MotionEvent.AXIS_TILT,event.getSource()) != null)
                    c.flags |= TILT;
                contacts.put(id,c);
                sample(event,index,-1,DOWN);
                break;
            case MotionEvent.ACTION_MOVE:
                for (int j=0;j<event.getPointerCount();j++) {
                    for (int h=0;h<event.getHistorySize();h++) sample(event,j,h,MOVE);
                    sample(event,j,-1,MOVE);
                }
                break;
            case MotionEvent.ACTION_POINTER_UP: case MotionEvent.ACTION_UP:
                boolean cancelled = Build.VERSION.SDK_INT >= 33 && (event.getFlags() & MotionEvent.FLAG_CANCELED) != 0;
                sample(event,index,-1,cancelled ? CANCEL : UP);
                contacts.remove(id);
                break;
            case MotionEvent.ACTION_CANCEL: cancelAll(); break;
            default: return false;
        }
        refreshRate();
        postInvalidateOnAnimation();
        return true;
    }
}
