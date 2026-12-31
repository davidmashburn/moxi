package org.moxi.host;

import android.app.*;
import android.content.Intent;
import android.graphics.*;
import android.os.*;
import android.view.*;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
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
    private void traceRing() {
        float ringRadius = .12f*height/width;
        event(PEN,MotionEvent.ACTION_DOWN,.50f+ringRadius,.50f,.7f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f+ringRadius,.62f,.7f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f,.75f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.50f,.75f,0,false);
        click("Brushes, Ink");
        click("Back");
        click("Snapping");
        click("Brushes, Ink");
    }
    private int ink(float y) { return ink(.5f,y); }
    private int ink(float x,float y) {
        view.draw(new Canvas(pixels));
        int dark = 0;
        for (int i=0;i<height/6;i++) {
            int color = pixels.getPixel((int)(width*x),(int)(y*height)-height/12+i);
            if (Color.red(color) < 160) dark++;
        }
        return dark;
    }
    private void click(String title) { click(title,false); }
    private void click(String title,boolean allowSuffix) {
        view.draw(new Canvas(pixels));
        for (int i=0;i<view.getChildCount();i++) {
            View child = view.getChildAt(i);
            String label = String.valueOf(child.getContentDescription());
            if ((label.equals(title) || ("Swatches".equals(title) && "Colors".equals(label))
                    || (allowSuffix && label.startsWith(title+" ")))
                    && child.performClick()) return;
        }
        throw new AssertionError("Control unavailable: "+title);
    }
    // Replay the native display-list wire format against the real Canvas painter.
    private static final int RECT=0, RESTORE=4, OPACITY=5, TRANSFORM=15, PATH_EVEN_ODD=16, PATH_STOP=17, PATH_CLIP=18, PATH=6, MOVE=7, SEGMENT=8, CLOSE=10, PAINT=11, PATH_GRADIENT=13, PATH_RADIAL=14;
    private void command(java.nio.ByteBuffer b,int op,int a,int z,float x,float y,float w,float h) {
        b.putInt(op).putInt(a).putInt(z).putFloat(x).putFloat(y).putFloat(w).putFloat(h)
            .putFloat(0).putFloat(0);
    }
    private void blending() {
        final int multiply = 1, screen = 2;
        Painter painter = new Painter();
        Bitmap target = Bitmap.createBitmap(64,16,Bitmap.Config.ARGB_8888);
        java.nio.ByteBuffer b = java.nio.ByteBuffer.allocate(8*36).order(java.nio.ByteOrder.nativeOrder());
        for (int mode : new int[]{multiply, screen}) {
            target.eraseColor(Color.WHITE);
            painter.attach(new Canvas(target),64,16,1);
            b.rewind();
            command(b,OPACITY,0,0,100,0,0,0);
            command(b,RECT,0x805030ff,0,0,0,40,16);
            command(b,OPACITY,mode,0,100,0,0,0);
            command(b,RECT,0xc02030ff,0,10,0,25,16);
            command(b,RECT,0x4080f0ff,0,20,0,36,16);
            command(b,RESTORE,0,0,0,0,0,0);
            command(b,RESTORE,0,0,0,0,0,0);
            painter.batch(b,7);
            painter.detach();
            int red = Color.red(target.getPixel(28,8));
            check(Math.abs(red-(mode == multiply ? 32 : 160)) <= 1,"Wrong group blend "+mode+" red "+red);
            check(target.getPixel(50,8)==0xff4080f0,"Paper leaked into blend backdrop");
        }
    }
    private void gradient() {
        Bitmap target = Bitmap.createBitmap(64,16,Bitmap.Config.ARGB_8888);
        Painter painter = new Painter();
        painter.attach(new Canvas(target),64,16,1);
        java.nio.ByteBuffer b = java.nio.ByteBuffer.allocate(8*36).order(java.nio.ByteOrder.nativeOrder());
        command(b,PATH,0,0,0,0,0,0);
        command(b,MOVE,0,0,4,2,0,0);
        command(b,SEGMENT,0,0,60,2,0,0);
        command(b,SEGMENT,0,0,60,14,0,0);
        command(b,SEGMENT,0,0,4,14,0,0);
        command(b,CLOSE,0,0,0,0,0,0);
        command(b,PATH_GRADIENT,0xff000080,0x0000ff80,16,8,48,8);
        command(b,PAINT,0,0x00ff00ff,0,2,1,0);
        painter.batch(b,8);
        painter.detach();
        int mid = target.getPixel(32,8);
        check(target.getPixel(0,8)==0 && target.getPixel(4,8)==Color.GREEN,"Gradient clip or border");
        check(target.getPixel(9,8)==0x80ff0000 && target.getPixel(53,8)==0x800000ff,"Gradient padding");
        check(Color.alpha(mid)==128 && Math.abs(Color.red(mid)-124)<=4 &&
              Math.abs(Color.blue(mid)-132)<=4,"Gradient alpha or interpolation");
        target.eraseColor(Color.TRANSPARENT);
        painter.attach(new Canvas(target),64,16,1);
        b.position(6*36);
        command(b,PATH_RADIAL,0xff000080,0x0000ff80,32.5f,8.5f,0,4);
        b.putFloat(6*36+28,-20);
        painter.batch(b,8);
        painter.detach();
        check(target.getPixel(0,8)==0 && target.getPixel(4,8)==Color.GREEN,"Radial clip or border");
        check(Color.red(target.getPixel(32,8))>=250 && Color.alpha(target.getPixel(32,8))==128 &&
              Color.blue(target.getPixel(54,8))>=250,"Radial center, opacity or padding");
        check(Math.abs(Color.blue(target.getPixel(42,8))-128)<=4 &&
              Math.abs(Color.blue(target.getPixel(32,10))-128)<=4,"Radial basis");
        for (boolean disk : new boolean[]{false,true}) {
            target.eraseColor(Color.TRANSPARENT);
            painter.attach(new Canvas(target),64,16,1);
            b.position(6*36);
            command(b,PATH_STOP,0x00ff0040,0,.5f,0,0,0);
            if (disk) {
                command(b,PATH_RADIAL,0xff000000,0x0000ff80,16.5f,8.5f,32,0);
                b.putFloat(7*36+32,10);
            } else command(b,PATH_GRADIENT,0xff000000,0x0000ff80,16.5f,8.5f,48.5f,8.5f);
            painter.batch(b,8);
            painter.detach();
            check(Color.alpha(target.getPixel(16,8))<=1 && Math.abs(Color.alpha(target.getPixel(32,8))-64)<=1 &&
                  Color.alpha(target.getPixel(52,8))==128,"Independent gradient opacity");
        }
        for (int pass=0;pass<3;pass++) {
            target.eraseColor(Color.TRANSPARENT);
            painter.attach(new Canvas(target),64,16,1);
            b.position(6*36);
            if (pass < 2) {
                command(b,PATH_STOP,0x00ff0080,0,.25f,0,0,0);
                command(b,PATH_STOP,0x00ff0080,0,.75f,0,0,0);
            }
            painter.batch(b,pass < 2 ? 8 : 6);
            java.nio.ByteBuffer more = java.nio.ByteBuffer.allocate(36).order(java.nio.ByteOrder.nativeOrder());
            if (pass==0) {
                command(more,PATH_RADIAL,0xff000080,0x0000ff80,16.5f,8.5f,32,0);
                more.putFloat(32,10);
            } else command(more,PATH_GRADIENT,0xff000080,0x0000ff80,16,8,48,8);
            painter.batch(more,1);
            painter.detach();
            int center = target.getPixel(32,8);
            check(Color.alpha(center)==128 && Color.green(center)==(pass<2?255:0),"Gradient stops or path reset");
        }
        target.eraseColor(Color.TRANSPARENT);
        painter.attach(new Canvas(target),64,16,1);
        b.clear();
        command(b,TRANSFORM,0,0,0,1,-1,0);
        b.putFloat(28,60);
        command(b,RECT,0xff0000ff,0,2,6,8,16);
        command(b,RESTORE,0,0,0,0,0,0);
        command(b,RECT,0x00ff00ff,0,1,1,5,5);
        painter.batch(b,4);
        painter.detach();
        check(target.getPixel(44,4)==Color.RED && target.getPixel(55,4)==0 &&
              target.getPixel(3,3)==Color.GREEN,"Affine canvas transform or stack restore");
        b = java.nio.ByteBuffer.allocate(16*36).order(java.nio.ByteOrder.nativeOrder());
        for (int pass=0;pass<6;pass++) {
            target.eraseColor(Color.TRANSPARENT);
            painter.attach(new Canvas(target),64,16,1);
            b.clear();
            command(b,PATH,0,0,0,0,0,0);
            boolean parity = pass%2==0;
            if (parity) command(b,PATH_EVEN_ODD,0,0,0,0,0,0);
            for (int i=0;i<2;i++) {
                int x=4+16*i, y=2+2*i;
                command(b,MOVE,0,0,x,y,0,0);
                command(b,SEGMENT,0,0,64-x,y,0,0);
                command(b,SEGMENT,0,0,64-x,16-y,0,0);
                command(b,SEGMENT,0,0,x,16-y,0,0);
                command(b,CLOSE,0,0,0,0,0,0);
            }
            if (pass>=4) {
                command(b,PATH_CLIP,0,0,0,0,0,0);
                command(b,RECT,0xff0000ff,0,0,0,64,16);
                command(b,RESTORE,0,0,0,0,0,0);
                command(b,RECT,0x00ff00ff,0,0,0,2,16);
            } else {
                if (pass<2) command(b,PATH_GRADIENT,0xff0000ff,0x0000ffff,16,8,48,8);
                command(b,PAINT,0xff0000ff,0,pass<2?0:1,0,0,0);
            }
            painter.batch(b,b.position()/36);
            painter.detach();
            if (pass>=4) check(target.getPixel(1,8)==Color.GREEN &&
                               target.getPixel(3,8)==0,"Path clip or stack restore");
            check(target.getPixel(8,8)==Color.RED &&
                  Color.alpha(target.getPixel(32,8))==(parity?0:255),"Fill rule or reset");
        }
        target.recycle();
    }
    private void fullProgress(String title) {
        view.draw(new Canvas(pixels));
        boolean changed = false;
        for (int i=0;i<view.getChildCount();i++) {
            View child = view.getChildAt(i);
            if (!title.contentEquals(String.valueOf(child.getContentDescription()))) continue;
            Bundle args = new Bundle();
            args.putFloat(android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE,1);
            changed = child.performAccessibilityAction(
                android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS.getId(),args);
            break;
        }
        check(changed,"Could not adjust "+title);
    }
    private void taperTips() {
        click("Brushes, Ink");
        click("Tune",true);
        click("Ends");
        fullProgress("Start taper");
        fullProgress("End taper");
        click("Tips");
        fullProgress("Start tip width");
        click("Done");
        click("Brushes, Ink");
        stroke(PEN,.5f,1,false,false);
        int start = ink(.23f,.5f), end = ink(.77f,.5f);
        check(start > end && start > 0,"Tapered start and end widths "+start+" / "+end);
        click("Undo");
        check(ink(.5f) == 0,"Custom tips undo");
        click("Brushes, Ink");
        click("Tune",true);
        click("Reset");
        click("Done");
        click("Brushes, Ink");
    }
    private void bucketSweep() {
        stroke(PEN,.40f,.8f,false,false);
        stroke(PEN,.55f,.8f,false,false);
        for (float x : new float[]{.25f,.50f,.75f}) {
            event(PEN,MotionEvent.ACTION_DOWN,x,.36f,.7f,false);
            event(PEN,MotionEvent.ACTION_UP,x,.59f,0,false);
        }
        click("Edit");
        click("Box");
        click("All");
        click("Bucket");
        click("Red");
        for (int stop : new int[]{MotionEvent.ACTION_CANCEL,MotionEvent.ACTION_UP}) {
            event(PEN,MotionEvent.ACTION_DOWN,.18f,.48f,.8f,false);
            event(PEN,MotionEvent.ACTION_MOVE,.82f,.48f,.8f,false);
            view.draw(new Canvas(pixels));
            for (float x : new float[]{.35f,.65f}) {
                int c = pixels.getPixel((int)(width*x),(int)(height*.48f));
                check(Color.red(c)-Color.green(c)>100,"Bucket sweep missed pane at "+x);
            }
            event(PEN,stop,.82f,.48f,0,false);
            if (stop == MotionEvent.ACTION_CANCEL) {
                view.draw(new Canvas(pixels));
                int c = pixels.getPixel((int)(width*.35f),(int)(height*.48f));
                check(Color.green(c)>220,"Canceled sweep left a pending fill");
            }
        }
        click("Same");
        click("Swatches");
        click("Swatch 1",true);
        event(PEN,MotionEvent.ACTION_DOWN,.35f,.48f,.8f,false);
        event(PEN,MotionEvent.ACTION_UP,.35f,.48f,0,false);
        view.draw(new Canvas(pixels));
        for (float x : new float[]{.35f,.65f}) {
            int c = pixels.getPixel((int)(width*x),(int)(height*.48f));
            check(Color.blue(c)-Color.red(c)>80,"Same missed matching pane at "+x);
        }
        click("Apply");
        click("Edit");
        click("Undo");
        view.draw(new Canvas(pixels));
        for (float x : new float[]{.35f,.65f})
            check(Color.green(pixels.getPixel((int)(width*x),(int)(height*.48f)))>220,"Sweep undo");
        for (int i=0;i<5;i++) click("Undo");
    }
    private void similarInk() {
        stroke(PEN,.35f,.9f,false,false);
        click("Blue");
        stroke(PEN,.55f,.9f,false,false);
        click("Edit");
        event(PEN,MotionEvent.ACTION_DOWN,.5f,.35f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.5f,.35f,0,false);
        click("Select same");
        click("Raise tolerance");
        click("Lower tolerance");
        click("Same RGB");
        click("Select same");
        fullProgress("Match tolerance");
        click("± RGB");
        click("Delete selection");
        click("Edit");
        check(ink(.35f) == 0 && ink(.55f) == 0,"Full RGB tolerance missed a stroke");
        click("Undo");
        check(ink(.35f) > 0 && ink(.55f) > 0,"Matching stroke deletion did not undo together");
        click("Undo");
        click("Undo");
        click("Midnight");
    }
    private int pressureAccent() {
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.45f,.1f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f,.45f,1,false);
        event(PEN,MotionEvent.ACTION_MOVE,.75f,.45f,.1f,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.45f,0,false);
        int thickness = ink(.45f);
        click("Undo");
        check(ink(.45f) == 0,"Pressure accent failed to undo");
        return thickness;
    }
    private void smoothPressure() {
        int raw = pressureAccent();
        click("Brushes, Ink");
        click("Tune",true);
        click("Curve");
        click("Smooth",true);
        click("Done");
        click("Brushes, Ink");
        int filtered = pressureAccent();
        check(filtered > 0 && raw > filtered,"Smoothed pen accent "+raw+" / "+filtered);
        click("Brushes, Ink");
        click("Tune",true);
        click("Reset");
        click("Done");
        click("Brushes, Ink");
        check(pressureAccent() == raw,"Reset did not restore raw pen pressure");
    }
    private void shortTips() {
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.50f,1,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.50f,0,false);
        int original = ink(.50f);
        click("Edit");
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.50f,.5f,false);
        event(PEN,MotionEvent.ACTION_UP,.20f,.50f,0,false);
        click("Width");
        click("Both",true);
        click("Apply");
        click("Edit");
        check(ink(.23f,.50f) < original && ink(.50f) == original,"Short stroke taper");
        click("Undo");
        check(ink(.23f,.50f) == original,"Undo short taper");
        click("Undo");
        check(ink(.50f) == 0,"Short taper undo order");
    }
    private void pullPressure() {
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.50f,1,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.50f,0,false);
        int original = ink(.50f);
        check(original > 0,"Missing two-point stroke");
        click("Edit");
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.50f,.5f,false);
        event(PEN,MotionEvent.ACTION_UP,.20f,.50f,0,false);
        click("Width");
        click("Local");
        event(PEN,MotionEvent.ACTION_DOWN,.50f,.50f,.7f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f,.55f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.50f,.55f,0,false);
        click("Apply");
        click("Edit");
        check(ink(.50f) > original,"Missing width pull between samples");
        click("Undo");
        check(ink(.50f) == original,"Width pull did not undo in one step");
        click("Undo");
        check(ink(.50f) == 0,"Width pull undo order");
    }
    private void detailPressure() {
        stroke(PEN,.30f,1,false,false);
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.50f,1,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.50f,0,false);
        click("Edit");
        event(PEN,MotionEvent.ACTION_DOWN,.50f,.30f,.5f,false);
        event(PEN,MotionEvent.ACTION_UP,.50f,.30f,0,false);
        click("Width");
        click("Both",true);
        click("Copy width");
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.50f,.5f,false);
        event(PEN,MotionEvent.ACTION_UP,.20f,.50f,0,false);
        click("Width");
        click("Recall");
        int thin = ink(.50f);
        click("Detail");
        check(ink(.50f) > thin,"Detail missed the pressure peak");
        click("Apply");
        click("Edit");
        check(ink(.50f) > thin,"Applied pressure peak missing");
        click("Undo");
        click("Undo");
        check(ink(.50f) == 0 && ink(.30f) > 0,"Pressure detail undo order");
        click("Undo");
    }
    private void warpPressure() {
        click("Edit");
        event(PEN,MotionEvent.ACTION_DOWN,.5f,.45f,.5f,false);
        event(PEN,MotionEvent.ACTION_UP,.5f,.45f,0,false);
        click("Width");
        click("Grow");
        click("Profiles");
        click("Store");
        click("1 · Empty");
        click("Back");
        click("Cancel");
        click("Width");
        click("Profiles");
        click("1 · Saved");
        click("Detail");
        click("Reverse");
        click("Profile 1");
        click("Detail");
        click("Profiles");
        click("Clear");
        click("1 · Saved");
        click("Back");
        click("Cancel");
        click("Width");
        click("Warp");
        click("Pressure");
        event(PEN,MotionEvent.ACTION_DOWN,.5f,.45f,.25f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.5f,.51f,.5f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.5f,.55f,.1f,false);
        event(PEN,MotionEvent.ACTION_UP,.5f,.55f,0,false);
        click("Apply");
        click("Edit");
        view.draw(new Canvas(pixels));
        check(Color.red(pixels.getPixel(width/2,height/2)) < 160,"Pressure warp missed the 50% peak");
        check(Color.red(pixels.getPixel(width/2,(int)(.45f*height))) > 230,"Original ink still visible");
        click("Undo");
        view.draw(new Canvas(pixels));
        check(Color.red(pixels.getPixel(width/2,height/2)) > 230,"Warp undo failed");
    }
    private void pixelLayer() {
        click("Layers, layer 1");
        click("+ Pixels");
        click("Blue");
        stroke(PEN,.5f,1,true,false);
        check(ink(.5f)==0,"Cancelled pixel stroke left paint");
        stroke(PEN,.5f,1,false,false);
        int broad = ink(.5f);
        check(broad>0,"Missing pixel brush");
        int c = pixels.getPixel(width/2,height/2);
        check(Color.blue(c)-Color.red(c)>80,"Pixel tile channel order");
        click("Undo");
        check(ink(.5f)==0,"Undo pixel paint");
        click("Redo");
        check(ink(.5f)==broad,"Redo pixel paint");
        stroke(ERASER,.5f,1,false,false);
        check(ink(.5f)==0,"Inverted stylus did not erase the pixel layer");
        click("Undo");
        check(ink(.5f)==broad,"Undo pixel erasure");
        click("Undo");
        click("Undo");
        check(ink(.5f)==0,"Undo pixel layer");
    }

    private void verify() throws Exception {
        gradient();
        blending();
        width = view.getWidth();
        height = view.getHeight();
        pixels = Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888);
        time = SystemClock.uptimeMillis();
        check(ink(.5f) == 0,"Expected empty page");
        pixelLayer();
        android.content.SharedPreferences prefs = activity.getSharedPreferences(
            "moxi.preferences",android.content.Context.MODE_PRIVATE);
        prefs.edit().putString("4","!").apply();
        click("Blue");
        click("Brushes, Ink");
        click("Eyedropper");
        click("Swatches");
        click("Clear");
        click("1 ?");
        check(!prefs.contains("4"),"Damaged swatch could not be removed");
        click("Store");
        click("1");
        click("Back");
        click("Cancel");
        click("Midnight");
        click("Eyedropper");
        click("Swatches");
        click("Swatch 1",true);
        stroke(PEN,.5f,1,false,false);
        view.draw(new Canvas(pixels));
        int blue = pixels.getPixel(width/2,height/2);
        check(Color.blue(blue)-Color.red(blue)>80,"Stored color was not recalled");
        click("Undo");
        click("Midnight");
        bucketSweep();
        similarInk();
        taperTips();
        smoothPressure();
        shortTips();
        pullPressure();
        detailPressure();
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
        warpPressure();
        click("Undo");
        click("Undo");
        check(ink(.45f) == 0 && ink(.65f) == 0,"Undo failed");
        click("Brushes, Ink");
        click("Tune",true);
        click("Curve");
        click("Soft");
        click("Done");
        click("Brushes, Ink");
        stroke(PEN,.45f,.5f,false,false);
        int soft = ink(.45f);
        click("Undo");
        click("Brushes, Ink");
        click("Tune",true);
        click("Curve");
        click("Firm");
        click("Done");
        click("Brushes, Ink");
        stroke(PEN,.45f,.5f,false,false);
        int firm = ink(.45f);
        check(firm > 0 && soft > firm,"Half pressure widths "+soft+" / "+firm);
        click("Undo");
        click("Brushes, Ink");
        click("Tune",true);
        click("Reset");
        click("Done");
        click("Snapping");
        click("Ruler");
        click("Brushes, Ink");
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.45f,.7f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f,.65f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.65f,0,false);
        click("Brushes, Ink");
        click("Back");
        click("Snapping");
        click("Brushes, Ink");
        check(ink(.45f) > 0 && ink(.65f) == 0,"Ruler missed contact line");
        click("Undo");
        click("Brushes, Ink");
        click("Snapping");
        click("Point");
        click("Move",true);
        event(PEN,MotionEvent.ACTION_DOWN,.70f,.55f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.75f,.45f,0,false);
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.45f,.7f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f,.65f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.65f,0,false);
        click("Brushes, Ink");
        click("Back");
        click("Snapping");
        click("Brushes, Ink");
        check(ink(.45f) > 0 && ink(.65f) == 0,"Vanishing point missed contact line");
        click("Undo");
        check(ink(.45f) == 0,"Placing the point left a mark");
        click("Brushes, Ink");
        click("Snapping");
        click("Point");
        click("2-pt");
        click("Right");
        click("Move");
        event(PEN,MotionEvent.ACTION_DOWN,.70f,.55f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.85f,.45f,0,false);
        click("Brushes, Ink");
        click("Left");
        click("Brushes, Ink");
        event(PEN,MotionEvent.ACTION_DOWN,.80f,.45f,.7f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f,.65f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.20f,.65f,0,false);
        click("Brushes, Ink");
        click("Back");
        click("Back");
        click("Snapping");
        click("Brushes, Ink");
        check(ink(.45f) > 0 && ink(.65f) == 0,"Left point missed the shared horizon");
        click("Undo");
        check(ink(.45f) == 0,"Editing the horizon left a mark");
        click("Brushes, Ink");
        click("Snapping");
        click("Point");
        click("2-pt");
        click("Up");
        click("3-pt");
        click("Move");
        event(PEN,MotionEvent.ACTION_DOWN,.60f,.35f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.65f,0,false);
        // Publish the placement before beginning the next gesture.
        view.draw(new Canvas(pixels));
        event(PEN,MotionEvent.ACTION_DOWN,.20f,.65f,.7f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.50f,.45f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.80f,.45f,0,false);
        click("Brushes, Ink");
        click("2-pt");
        click("Back");
        click("Back");
        click("Snapping");
        click("Brushes, Ink");
        check(ink(.65f) > 0 && ink(.45f) == 0,"Third point missed the lower line");
        click("Undo");
        check(ink(.65f) == 0,"Placing the third point left a mark");
        click("Brushes, Ink");
        click("Snapping");
        click("Point");
        click("Rings");
        click("Move",true);
        event(PEN,MotionEvent.ACTION_DOWN,.50f,.50f,.7f,false);
        event(PEN,MotionEvent.ACTION_UP,.50f,.50f,0,false);
        traceRing();
        // The first two events span 45 degrees. Sample halfway along the
        // intended arc and at the old chord, well away from both contacts.
        view.draw(new Canvas(pixels));
        double mid = Math.PI/8;
        double dx = .12*height*Math.cos(mid), dy = .12*height*Math.sin(mid);
        check(Color.red(pixels.getPixel((int)(width/2+dx),(int)(height/2+dy))) < 160,
              "Sparse ring missed the arc");
        check(Color.red(pixels.getPixel((int)(width/2+dx*Math.cos(mid)),
                                       (int)(height/2+dy*Math.cos(mid)))) > 200,
              "Sparse ring kept the chord");
        check(ink(.62f) > 0 && ink(.75f) == 0,"Rings missed the contact radius");
        click("Undo");
        click("Brushes, Ink");
        click("Snapping");
        click("Point");
        click("Rings");
        click("Oval");
        click("100%");
        click("Done");
        click("Brushes, Ink");
        traceRing();
        check(ink(.51f) > 0 && ink(.65f) == 0,"Oval missed the half-height radius");
        click("Undo");
        click("Brushes, Ink");
        click("Tilt");
        view.draw(new Canvas(pixels));
        orientation = (float)Math.PI/2;
        stroke(PEN,.35f,.8f,false,false);
        orientation = (float)Math.PI;
        stroke(PEN,.65f,.8f,false,false);
        int along = ink(.35f), across = ink(.65f);
        check(along > 0 && across > along*2,"Tilt widths "+along+" / "+across);
        // Two horizontal bars alone would look identical when tiled.
        // Add a short center stripe to expose the repeat positions.
        event(PEN,MotionEvent.ACTION_DOWN,.35f,.50f,.8f,false);
        event(PEN,MotionEvent.ACTION_MOVE,.45f,.50f,.8f,false);
        event(PEN,MotionEvent.ACTION_UP,.50f,.50f,0,false);
        click("Tune",true);
        click("Store");
        click("1");
        click("Done");
        click("Ink");
        click("Tune",true);
        click("1",true);
        click("Clear");
        click("1",true);
        click("Done");
        click("Brushes, Tilt");
        click("Brushes, Tilt");
        click("Shape");
        click("Spiral");
        click("Coil");
        click("More turns");
        click("CW");
        view.draw(new Canvas(pixels));
        int[] original = new int[width*height];
        pixels.getPixels(original,0,width,0,0,width,height);
        for (int attempt=0;attempt<3;attempt++) {
            if (attempt == 2) {
                click("Undo");
            } else {
                event(PEN,MotionEvent.ACTION_DOWN,.50f,.42f,.5f,false);
                event(PEN,MotionEvent.ACTION_MOVE,.68f,.42f,.5f,false);
                event(PEN,attempt==0 ? MotionEvent.ACTION_CANCEL : MotionEvent.ACTION_UP,.77f,.42f,0,false);
            }
            view.draw(new Canvas(pixels));
            int different = 0;
            for (int y=height/3;y<height/2;y+=2)
                for (int x=width/5;x<width*4/5;x+=2)
                    if (pixels.getPixel(x,y) != original[y*width+x]) different++;
            check(attempt==1 ? different>100 : different==0,"Spiral cancel, lift or undo");
        }
        click("Ellipse");
        click("Type");
        view.draw(new Canvas(pixels));
        android.widget.EditText field = null;
        for (int i=0;i<view.getChildCount();i++) {
            View child = view.getChildAt(i);
            if (child instanceof android.widget.EditText &&
                    "Lettering".contentEquals(child.getContentDescription()))
                field = (android.widget.EditText)child;
        }
        check(field != null,"Missing lettering input");
        field.setText("Café");
        click("Use outlines");
        view.draw(new Canvas(pixels));
        check(field.getParent() == null,"Lettering input still active");
        int[] before = new int[width*height];
        pixels.getPixels(before,0,width,0,0,width,height);
        event(PEN,MotionEvent.ACTION_DOWN,.10f,.50f,.5f,false);
        event(PEN,MotionEvent.ACTION_UP,.10f,.50f,0,false);
        view.draw(new Canvas(pixels));
        int changed = 0;
        for (int y=height/4;y<height/2;y+=2)
            for (int x=0;x<width;x+=2)
                if (pixels.getPixel(x,y) != before[y*width+x]) changed++;
        check(changed > 100,"Missing lettering outlines");
        click("Undo");
        view.draw(new Canvas(pixels));
        for (int y=height/4;y<height/2;y+=2)
            for (int x=0;x<width;x+=2)
                check(pixels.getPixel(x,y) == before[y*width+x],"Lettering undo");
        click("Edit");
        click("Box");
        click("All");
        click("Stamps");
        click("Save selection");
        click("Stamp 2");
        click("Stamp 1");
        click("Spray");
        click("Vary");
        click("Pen pressure sizes stamps");
        event(PEN,MotionEvent.ACTION_DOWN,.50f,.50f,.25f,false);
        event(PEN,MotionEvent.ACTION_UP,.50f,.50f,0,false);
        view.draw(new Canvas(pixels));
        int[] dab = new int[width*height];
        pixels.getPixels(dab,0,width,0,0,width,height);
        click("Pen pressure sizes stamps");
        view.draw(new Canvas(pixels));
        // Sample every pixel above the center line. On shorter screens
        // the lower band includes the changing Pattern controls.
        int resized = 0;
        for (int y=height*3/8;y<height/2;y++)
            for (int x=0;x<width;x++)
                if (pixels.getPixel(x,y) != dab[y*width+x]) resized++;
        check(resized > 50,"Pressure did not resize the stamped preview");
        click("Single");
        click("Art brush");
        click("Pen pressure varies width");
        stroke(PEN,.50f,.25f,false,false);
        view.draw(new Canvas(pixels));
        pixels.getPixels(dab,0,width,0,0,width,height);
        stroke(PEN,.45f,.80f,true,false);
        view.draw(new Canvas(pixels));
        for (int y=height*3/8;y<height/2;y++)
            for (int x=0;x<width;x++)
                check(pixels.getPixel(x,y) == dab[y*width+x],"Cancelled Art brush lost the preview");
        click("Pen pressure varies width");
        view.draw(new Canvas(pixels));
        resized = 0;
        for (int y=height*3/8;y<height/2;y++)
            for (int x=0;x<width;x++)
                if (pixels.getPixel(x,y) != dab[y*width+x]) resized++;
        check(resized > 50,"Pressure did not resize the Art brush");
        pixels.getPixels(dab,0,width,0,0,width,height);
        click("Pattern");
        click("More tiles");
        view.draw(new Canvas(pixels));
        int patterned = 0;
        for (int y=height*3/8;y<height/2;y++)
            for (int x=0;x<width;x++)
                if (pixels.getPixel(x,y) != dab[y*width+x]) patterned++;
        check(patterned > 50,"Pattern did not repeat the stamp");
        click("Once");
        view.draw(new Canvas(pixels));
        for (int y=height*3/8;y<height/2;y++)
            for (int x=0;x<width;x++)
                check(pixels.getPixel(x,y) == dab[y*width+x],"Once did not restore the brush");
        click("Single");
        click("Rotate stamp 90°");
        click("Place");
        click("Stamps");
        click("Clear slot");
        click("Clear stamp");
        click("Done");
        click("Undo");
        final int failed = 0, more = 1, done = 2;
        File copy = File.createTempFile("copy-", ".stage",activity.getCacheDir());
        int status = more;
        for (int turn=0;status==more && turn<128;turn++)
            status = view.copyTo(copy,turn==0);
        check(status==done && copy.length()>16,"Failed native drawing copy");
        long length = copy.length();
        check(view.copyTo(copy,true)==failed && copy.length()==length,
              "Existing drawing accepted as a fresh stage");
        File svg = new File(activity.getCacheDir(),"sample.svg");
        try (InputStream in=activity.getAssets().open("moth.svg"); OutputStream out=new FileOutputStream(svg)) {
            byte[] buffer = new byte[8192];
            int n;
            while ((n=in.read(buffer)) != -1) out.write(buffer,0,n);
        }
        File stage = new File(activity.getCacheDir(),"sample.stage");
        check(HostView.load(svg.getPath(),stage.getPath(),view.fileLimit()),"Fixture SVG rejected");
        check(stage.length() > 16,"Empty import");
        File ora = new File(activity.getCacheDir(),"layers.ora");
        try (InputStream in=activity.getAssets().open("layers.ora"); OutputStream out=new FileOutputStream(ora)) {
            byte[] buffer = new byte[8192];
            int n;
            while ((n=in.read(buffer)) != -1) out.write(buffer,0,n);
        }
        File oraStage = new File(activity.getCacheDir(),"layers.stage");
        check(HostView.load(ora.getPath(),oraStage.getPath(),view.fileLimit()),"Native OpenRaster rejected");
        check(oraStage.length() > 64,"Empty layered drawing");
        check(HostView.prepareImage(ora.getPath(),view.fileLimit()) == 0,"Layered file admitted as a flat image");
        File png = File.createTempFile("image-", ".png",activity.getCacheDir());
        File imageStage = File.createTempFile("image-", ".stage",activity.getCacheDir());
        File jpeg = File.createTempFile("image-", ".jpg",activity.getCacheDir());
        File jpegStage = File.createTempFile("image-", ".stage",activity.getCacheDir());
        Bitmap tile = Bitmap.createBitmap(129,65,Bitmap.Config.ARGB_8888);
        try {
            tile.eraseColor(0x80e02040);
            tile.setPixel(128,64,0xff204080);
            try (OutputStream out = new FileOutputStream(png)) {
                check(tile.compress(Bitmap.CompressFormat.PNG,100,out),"PNG encode");
            }
            check(HostView.load(png.getPath(),imageStage.getPath(),view.fileLimit()),"Native PNG rejected");
            click("Layers, layer",true);
            long budget = view.availablePixels();
            check(budget > 0,"Missing placement budget");
            long prepared = HostView.prepareImage(png.getPath(),budget);
            check(prepared != 0 && !view.placeImage(prepared,false),"Cancel PNG layer");
            prepared = HostView.prepareImage(png.getPath(),budget);
            check(prepared != 0 && view.placeImage(prepared,true),"Place PNG layer");
            click("Pixel brush");
            click("Undo");
            click("Redo");
            click("Undo");
            check(imageStage.length() > 64,"Empty PNG import");
            tile.eraseColor(0xff204080);
            tile.setPixel(128,64,0xffe02040);
            try (OutputStream out = new FileOutputStream(jpeg)) {
                check(tile.compress(Bitmap.CompressFormat.JPEG,90,out),"JPEG encode");
            }
            check(HostView.load(jpeg.getPath(),jpegStage.getPath(),view.fileLimit())
                && jpegStage.length() > 64,"Native JPEG rejected");
            click("Layers, layer",true);
            prepared = HostView.prepareImage(jpeg.getPath(),view.availablePixels());
            check(prepared != 0 && view.placeImage(prepared,true),"Place JPEG layer");
            click("Pixel brush");
            click("Undo");
        } finally {
            tile.recycle();
            png.delete();
            imageStage.delete();
            jpeg.delete();
            jpegStage.delete();
        }
    }
    // Let the native picker boundary run without reading or writing a user file.
    private final class LayerPicker extends ActivityMonitor {
        final File saved = new File(activity.getCacheDir(),"private.ora");
        byte[] expected;
        long limit;
        int opens, saves;
        @Override public ActivityResult onStartActivity(Intent intent) {
            if (Intent.ACTION_OPEN_DOCUMENT.equals(intent.getAction())) {
                opens++;
                File source = new File(activity.getCacheDir(),"layers.ora");
                return new ActivityResult(Activity.RESULT_OK,new Intent().setData(android.net.Uri.fromFile(source)));
            }
            if (!Intent.ACTION_CREATE_DOCUMENT.equals(intent.getAction())) {
                failure = new AssertionError("Unexpected activity during exchange");
                return new ActivityResult(Activity.RESULT_CANCELED,null);
            }
            saves++;
            try {
                check("image/openraster".equals(intent.getType()),"Incorrect ORA MIME type");
                check("Drawing.ora".equals(intent.getStringExtra(Intent.EXTRA_TITLE)),"Incorrect ORA filename");
                CanvasActivity host = (CanvasActivity)activity;
                check(host.status == CanvasActivity.PENDING,"Export completed before picker");
                try (java.util.zip.ZipFile archive = new java.util.zip.ZipFile(host.output)) {
                    check(archive.size()==7 && archive.getEntry("stack.xml")!=null &&
                          archive.getEntry("mergedimage.png")!=null &&
                          archive.getEntry("Thumbnails/thumbnail.png")!=null,"Incomplete ORA");
                }
                if (saves == 2) {
                    expected = java.nio.file.Files.readAllBytes(host.output.toPath());
                    limit = view.fileLimit();
                    return new ActivityResult(Activity.RESULT_OK,new Intent().setData(android.net.Uri.fromFile(saved)));
                }
            } catch (Throwable t) { failure = t; }
            return new ActivityResult(Activity.RESULT_CANCELED,null);
        }
    }

    // Inspect actual frames on the main thread. The journal can still be
    // flushing after a stroke, or replaying after a drawing switch.
    private void awaitFrame(String error,java.util.function.BooleanSupplier ready) throws Throwable {
        CountDownLatch done = new CountDownLatch(1);
        View root = activity.getWindow().getDecorView();
        Runnable frame = new Runnable() {
            @Override public void run() {
                try {
                    if (failure == null && !ready.getAsBoolean()) {
                        root.postOnAnimation(this);
                        return;
                    }
                } catch (Throwable t) { failure = t; }
                done.countDown();
            }
        };
        runOnMainSync(frame);
        try {
            check(done.await(15,TimeUnit.SECONDS),error);
            if (failure != null) throw failure;
        } finally {
            runOnMainSync(() -> root.removeCallbacks(frame));
        }
    }

    private void tapWhenEnabled(String title) throws Throwable {
        awaitFrame("Control not ready: "+title,() -> {
            for (int i=0;i<view.getChildCount();i++) {
                View child = view.getChildAt(i);
                if (title.equals(child.getContentDescription()) && child.isEnabled())
                    return child.performClick();
            }
            return false;
        });
    }

    private void exchangeLayers() throws Throwable {
        LayerPicker picker = new LayerPicker();
        CanvasActivity host = (CanvasActivity)activity;
        addMonitor(picker);
        try {
            tapWhenEnabled("Files and export");
            tapWhenEnabled("Open artwork");
            awaitFrame("Layered open did not replace the drawing",() -> {
                ViewGroup content = activity.findViewById(android.R.id.content);
                ViewGroup scroll = (ViewGroup)content.getChildAt(0);
                if (scroll == null || !(scroll.getChildAt(0) instanceof HostView) || scroll.getChildAt(0) == view)
                    return false;
                view = (HostView)scroll.getChildAt(0);
                return true;
            });
            tapWhenEnabled("Files and export");
            tapWhenEnabled("OpenRaster");
            awaitFrame("ORA cancellation did not settle",() ->
                picker.saves == 1 && host.status == CanvasActivity.IDLE && !host.output.exists());
            check(!picker.saved.exists(),"Cancelled ORA created a file");
            tapWhenEnabled("Files and export");
            tapWhenEnabled("OpenRaster");
            awaitFrame("ORA save did not settle",() ->
                picker.saves == 2 && host.status == CanvasActivity.IDLE && !host.output.exists());
            check(picker.opens == 1 && picker.saves == 2,"Unexpected picker request count");
            check(java.util.Arrays.equals(picker.expected,java.nio.file.Files.readAllBytes(picker.saved.toPath())),
                  "ORA changed during provider copy");
            File staged = new File(activity.getCacheDir(),"exported.stage");
            check(HostView.load(picker.saved.getPath(),staged.getPath(),picker.limit),
                  "Cannot reopen exported layers");
        } finally {
            // Even after a timeout, a queued offer must never reach DocumentsUI.
            runOnMainSync(activity::finish);
            waitForIdleSync();
            removeMonitor(picker);
        }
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
            exchangeLayers();
            result.putString("result","PASS Android native pen, pixel paint and erasure, width profiles and detail, spiral, similar color selection, cancellation, history, eviction, inversion, pressure curves, ruler, vanishing point, two- and three-point perspective, Rings, oval, Warp, undo, tilt, swatches, favorites, stamps, pressure spray, Art brush, pattern, lettering, gradient, layer blending, staged copy, PNG, JPEG, OpenRaster import, export, picker cancellation and SVG");
        } catch (Throwable t) {
            result.putString("failure",android.util.Log.getStackTraceString(t));
        } finally {
            if (activity != null && !activity.isFinishing()) runOnMainSync(activity::finish);
            finish(result.containsKey("failure") ? Activity.RESULT_CANCELED : Activity.RESULT_OK,result);
        }
    }
}
