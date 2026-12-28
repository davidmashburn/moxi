package org.moxi.host;

import android.app.*;
import android.content.Intent;
import android.graphics.*;
import android.os.Bundle;
import android.view.*;
import android.widget.EditText;
import java.util.concurrent.*;

/** Run against the packaged host and Mojo library in an isolated test install. */
public final class AndroidCatalog extends Instrumentation {
    private String demo;
    private Throwable failure;
    private static final String NAME = "Zoë 東京 🖊";

    @Override public void onCreate(Bundle args) {
        demo = args.getString("demo");
        start();
    }
    private View find(HostView view,String name) {
        for (int i=0;i<view.getChildCount();i++) {
            View child = view.getChildAt(i);
            if (name.equals(child.getContentDescription()) && (!name.equals("Name") || child instanceof EditText)) return child;
        }
        throw new AssertionError("Missing control or label: "+name);
    }
    private void verify(HostView view) {
        Bitmap frame = Bitmap.createBitmap(view.getWidth(),Math.min(view.getHeight(),1800),Bitmap.Config.ARGB_8888);
        Canvas target = new Canvas(frame);
        view.draw(target);
        boolean painted = false;
        for (int y=0;y<frame.getHeight() && !painted;y+=4)
            for (int x=0;x<frame.getWidth();x+=4)
                if (frame.getPixel(x,y) != frame.getPixel(0,0)) { painted = true; break; }
        if (!painted) throw new AssertionError("Blank first frame");
        switch (demo) {
            case "authoring-counter":
            case "composed":
            case "counter":
                find(view,"Count: 0");
                find(view,"Increment").performClick();
                view.draw(target);
                find(view,"Count: 1");
                if ("counter".equals(demo)) {
                    find(view,"Reset").performClick();
                    view.draw(target);
                    find(view,"Count: 0");
                }
                break;
            case "wrapped":
                View body = find(view,"Moxi uses a deterministic estimate for wrapped text. Resize the window or change the width to see the body reflow while the retained identity stays stable.");
                // Verify painted rows, not just the invisible accessibility bounds.
                int inkRows = 0;
                for (int y=body.getTop();y<body.getBottom();y++) {
                    int background = frame.getPixel(body.getLeft(),y);
                    for (int col=body.getLeft()+1;col<body.getRight();col++) {
                        if (frame.getPixel(col,y) != background) { inkRows++; break; }
                    }
                }
                if (inkRows < body.getHeight()/3) throw new AssertionError("Paragraph painted on one line");
                break;
            case "wx-style":
                find(view,"Backend: Android Canvas");
                find(view,"Text layout: host canvas + native fields");
                EditText name = (EditText)find(view,"Name");
                name.setText(NAME);
                view.draw(target);
                if (find(view,"Approve reset").isEnabled()) throw new AssertionError("Unexpected approval");
                find(view,"Agent reset").performClick();
                view.draw(target);
                View approve = find(view,"Approve reset");
                if (!approve.isEnabled() || !NAME.equals(name.getText().toString()))
                    throw new AssertionError("Request must preserve edits until approved");
                approve.performClick();
                view.draw(target);
                if (find(view,"Approve reset").isEnabled() || ((EditText)find(view,"Name")).length() != 0)
                    throw new AssertionError("Approval must consume the request and clear the form");
                break;
            case "alignment":
                find(view,"Start").performClick();
                view.draw(target);
                find(view,"Center");
                find(view,"End").performClick();
                view.draw(target);
                find(view,"Start");
                break;
            case "theme":
                EditText sample = (EditText)find(view,"Theme sample input");
                sample.setText(NAME);
                view.draw(target);
                find(view,"Emerald Teal").performClick();
                view.draw(target);
                find(view,"Switched to Emerald Teal palette.");
                if (!NAME.equals(((EditText)find(view,"Theme sample input")).getText().toString()))
                    throw new AssertionError("Palette change erased text");
                break;
            case "form":
                EditText field = (EditText)find(view,"Name");
                field.setText(NAME);
                view.draw(target);
                if (field != find(view,"Name")) throw new AssertionError("Lost field identity");
                find(view,"Submit").performClick();
                view.draw(target);
                find(view,"Submitted: "+NAME+" (1)");
                break;
            case "formula-editor":
                EditText x = (EditText)find(view,"X axis notation");
                x.setText("bad(");
                view.draw(target);
                find(view,"Check X axis notation");
                x.setText("scripts(a, b, ?, ?, ?)");
                view.draw(target);
                find(view,"X axis");
                if (!x.getText().toString().startsWith("scripts(a")) throw new AssertionError("Lost edit");
                break;
        }
    }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            // An animated scene need never idle. Wait for layout instead.
            ActivityMonitor monitor = addMonitor(CanvasActivity.class.getName(), null, false);
            getTargetContext().startActivity(new Intent(getTargetContext(),CanvasActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            Activity app = waitForMonitorWithTimeout(monitor, 15000);
            if (app == null) throw new AssertionError("Activity did not start");
            CountDownLatch layout = new CountDownLatch(1);
            runOnMainSync(() -> {
                View root = app.findViewById(android.R.id.content);
                if (root.isLaidOut()) layout.countDown();
                else root.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob) -> layout.countDown());
            });
            if (!layout.await(15, TimeUnit.SECONDS)) throw new AssertionError("No layout");
            runOnMainSync(() -> {
                try {
                    ViewGroup root = app.findViewById(android.R.id.content);
                    verify((HostView)((ViewGroup)root.getChildAt(0)).getChildAt(0));
                } catch (Throwable t) { failure = t; }
                finally { app.finish(); }
            });
            if (failure != null) throw failure;
            result.putString("result","PASS Android native "+demo);
        } catch (Throwable t) {
            result.putString("failure",android.util.Log.getStackTraceString(t));
        }
        finish(result.containsKey("failure") ? Activity.RESULT_CANCELED : Activity.RESULT_OK,result);
    }
}
