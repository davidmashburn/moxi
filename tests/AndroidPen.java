package org.moxi.host;

import android.app.*;
import android.content.Intent;
import android.graphics.*;
import android.os.*;
import android.view.*;
import java.io.*;

/** Device test in a separate package and private data directory. */
public final class AndroidPen extends Instrumentation {
    private Activity activity;
    private HostView view;
    private Bitmap pixels;
    private int width, height;
    private long time;
    private float orientation = .4f;
    private Throwable failure;
    private static final int PEN = MotionEvent.TOOL_TYPE_STYLUS, ERASER = MotionEvent.TOOL_TYPE_ERASER;

    @Override public void onCreate(Bundle args) { start(); }

    private void check(boolean condition,String message) {
        if (!condition) throw new AssertionError(message);
    }
    private void event(int tool,int action,float x,float y,float pressure,boolean history) {
        MotionEvent.PointerProperties props = new MotionEvent.PointerProperties();
        props.id = 3;
        props.toolType = tool;
        MotionEvent.PointerCoords point = new MotionEvent.PointerCoords();
        point.x = width*x;
        point.y = height*y;
        point.pressure = pressure;
        point.orientation = orientation;
        point.setAxisValue(MotionEvent.AXIS_TILT,(float)Math.PI/3);
        MotionEvent e = MotionEvent.obtain(time,time+=8,action,1,new MotionEvent.PointerProperties[]{props},
            new MotionEvent.PointerCoords[]{point},0,0,1,1,0,0,InputDevice.SOURCE_STYLUS,0);
        if (history) {
            point.x = width*.8f;
            point.y = height*.5f;
            e.addBatch(time+=8,new MotionEvent.PointerCoords[]{point},0);
        }
        check(view.dispatchTouchEvent(e),"Stylus rejected");
        e.recycle();
    }

    private void stroke(int tool,float y,float pressure,boolean cancel,boolean history) {
        event(tool,MotionEvent.ACTION_DOWN,.20f,y,pressure,false);
        event(tool,MotionEvent.ACTION_MOVE,.50f,history ? .35f : y,pressure,history);
        event(tool,cancel ? MotionEvent.ACTION_CANCEL : MotionEvent.ACTION_UP,.80f,y,0,false);
    }
    private int ink(float y) {
        view.draw(new Canvas(pixels));
        int dark = 0;
        for (int i=0;i<height/6;i++) {
            int color = pixels.getPixel(width/2,(int)(y*height)-height/12+i);
            if (Color.red(color) < 160) dark++;
        }
        return dark;
    }
    private void click(String title) {
        view.draw(new Canvas(pixels));
        for (int i=0;i<view.getChildCount();i++) {
            View child = view.getChildAt(i);
            if (title.equals(child.getContentDescription()) && child.performClick()) return;
        }
        throw new AssertionError("Control unavailable: "+title);
    }
    private void verify() throws Exception {
        width = view.getWidth();
        height = view.getHeight();
        pixels = Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888);
        time = SystemClock.uptimeMillis();
        check(ink(.5f) == 0,"Expected empty page");
        stroke(PEN,.5f,.8f,true,false);
        check(ink(.5f) == 0,"Cancelled stroke persisted");
        stroke(PEN,.5f,.9f,false,true);
        check(ink(.35f) > 0,"Historical pen point missing");
        view.pressure();
        check(ink(.35f) > 0,"Cache eviction lost a stroke");
        stroke(ERASER,.35f,1,false,false);
        check(ink(.35f) == 0,"Inverted pen failed to erase");
        stroke(PEN,.45f,.1f,false,false);
        stroke(PEN,.65f,1,false,false);
        int light = ink(.45f), heavy = ink(.65f);
        check(heavy > light && light > 0,"Pressure widths "+light+" / "+heavy);
        click("Undo");
        click("Undo");
        check(ink(.45f) == 0 && ink(.65f) == 0,"Undo failed");
        click("Brushes, Ink");
        click("Tilt");
        view.draw(new Canvas(pixels));
        orientation = (float)Math.PI/2;
        stroke(PEN,.35f,.8f,false,false);
        orientation = (float)Math.PI;
        stroke(PEN,.65f,.8f,false,false);
        int along = ink(.35f), across = ink(.65f);
        check(along > 0 && across > along*2,"Tilt widths "+along+" / "+across);
        File svg = new File(activity.getCacheDir(),"sample.svg");
        try (InputStream in=activity.getAssets().open("moth.svg"); OutputStream out=new FileOutputStream(svg)) {
            byte[] buffer = new byte[8192];
            int n;
            while ((n=in.read(buffer)) != -1) out.write(buffer,0,n);
        }
        File stage = new File(activity.getCacheDir(),"sample.stage");
        check(HostView.load(svg.getPath(),stage.getPath(),view.fileLimit()),"Fixture SVG rejected");
        check(stage.length() > 16,"Empty import");
    }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            activity = startActivitySync(new Intent(getTargetContext(),CanvasActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            waitForIdleSync();
            runOnMainSync(() -> {
                try {
                    ViewGroup scroll = (ViewGroup)((ViewGroup)activity.findViewById(android.R.id.content)).getChildAt(0);
                    view = (HostView)scroll.getChildAt(0);
                    verify();
                } catch (Throwable t) { failure = t; }
            });
            if (failure != null) throw failure;
            result.putString("result","PASS Android native pen, cancellation, history, eviction, inversion, pressure, undo, tilt and SVG");
        } catch (Throwable t) {
            result.putString("failure",android.util.Log.getStackTraceString(t));
        } finally {
            if (activity != null) runOnMainSync(activity::finish);
            finish(result.containsKey("failure") ? Activity.RESULT_CANCELED : Activity.RESULT_OK,result);
        }
    }
}
