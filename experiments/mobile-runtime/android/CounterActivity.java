package org.moxi.probe;

import android.app.Activity;
import android.os.Bundle;
import android.view.Gravity;
import android.view.ViewGroup.LayoutParams;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Android owns the displayed value. Only the shared Mojo model increments it. */
public final class CounterActivity extends Activity {
    static {
        System.loadLibrary("counter");
    }

    private static native int increment(int value);
    private static final String COUNT = "count";
    private int count;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (increment(-3) != -2) {
            throw new AssertionError("Mojo signed counter transition failed");
        }
        count = state == null ? 0 : state.getInt(COUNT);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER);
        TextView total = new TextView(this);
        total.setTextSize(32);
        total.setGravity(Gravity.CENTER);
        total.setText("Count: " + count);
        root.addView(total);
        Button button = new Button(this);
        button.setText("Increment");
        button.setOnClickListener(view -> {
            count = increment(count);
            total.setText("Count: " + count);
        });
        root.addView(button, LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
        setContentView(root);
    }

    @Override
    protected void onSaveInstanceState(Bundle state) {
        state.putInt(COUNT, count);
        super.onSaveInstanceState(state);
    }
}
