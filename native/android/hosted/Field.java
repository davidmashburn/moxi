package org.moxi.host;

import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.text.*;
import android.util.TypedValue;
import android.view.inputmethod.BaseInputConnection;
import android.widget.EditText;

/** Stable identity keeps the IME, selection and composing span across frames. */
final class Field extends EditText {
    final Rect bounds = new Rect();
    final GradientDrawable background = new GradientDrawable();
    boolean used, updating;
    private int lastFill, lastBorder;
    private float lastScale, lastRadius;
    Field(HostView parent,int id,boolean multiline) {
        super(parent.getContext());
        setSingleLine(!multiline);
        setBackground(background);
        int inset = Math.round(5*getResources().getDisplayMetrics().density);
        setPadding(inset,0,inset,0);
        addTextChangedListener(new TextWatcher() {
            public void beforeTextChanged(CharSequence s,int start,int count,int after) {}
            public void onTextChanged(CharSequence s,int start,int before,int count) {}
            public void afterTextChanged(Editable s) {
                if (!updating) parent.edited(id,s.toString());
            }
        });
    }
    void update(String value,String hint,String label,float size,int fill,int fg,int border,float radius,float scale) {
        used = true;
        Editable old = getText();
        if (!value.contentEquals(old) && BaseInputConnection.getComposingSpanStart(old) < 0) {
            int cursor = getSelectionStart();
            updating = true;
            setText(value);
            setSelection(Math.max(0,Math.min(cursor,value.length())));
            updating = false;
        }
        if (!TextUtils.equals(hint,getHint())) setHint(hint);
        if (!TextUtils.equals(label,getContentDescription())) setContentDescription(label);
        if (getTextSize() != size*scale) setTextSize(TypedValue.COMPLEX_UNIT_PX,size*scale);
        if (getCurrentTextColor() != Painter.argb(fg)) setTextColor(Painter.argb(fg));
        if (lastFill != fill || lastBorder != border || lastRadius != radius || lastScale != scale) {
            background.setColor(Painter.argb(fill));
            background.setStroke(Math.round(scale),Painter.argb(border));
            background.setCornerRadius(radius*scale);
            lastFill = fill;
            lastBorder = border;
            lastScale = scale;
            lastRadius = radius;
        }
    }
    void place() {
        measure(MeasureSpec.makeMeasureSpec(bounds.width(),MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(bounds.height(),MeasureSpec.EXACTLY));
        layout(bounds.left,bounds.top,bounds.right,bounds.bottom);
    }
}
