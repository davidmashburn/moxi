package org.moxi.host;

import android.app.AlertDialog;
import android.graphics.*;
import android.os.Bundle;
import android.view.*;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.*;

/** Retained semantic children with native hit testing and accessibility. */
final class Control extends View {
    static final int LABEL=0, SLIDER=2, SWITCH=3, SWATCH=3, WELL=5;
    private final HostView host;
    private final int id;
    final int kind;
    private final float scale;
    private final Rect bounds = new Rect();
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint shade = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint spectrum = new Paint(Paint.ANTI_ALIAS_FLAG);
    private int style, fill, foreground;
    private float radius, value, min, max;
    private String symbol = "";
    boolean used;

    Control(HostView host,int id,int kind,float scale) {
        super(host.getContext());
        this.host = host;
        this.id = id;
        this.kind = kind;
        this.scale = scale;
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        setFocusable(kind != LABEL);
        setClickable(kind != LABEL);
        paint.setTextAlign(Paint.Align.CENTER);
        shade.setColor(0x50000000);
        spectrum.setStyle(Paint.Style.STROKE);
        spectrum.setStrokeWidth(3*scale);
    }
    void update(float x,float y,float w,float h,String title,String glyph,float radius,
                float value,float min,float max,int style,int fill,int fg) {
        used = true;
        bounds.set(Math.round(x*scale),Math.round(y*scale),Math.round((x+w)*scale),Math.round((y+h)*scale));
        if (!title.contentEquals(getContentDescription() == null ? "" : getContentDescription()))
            setContentDescription(title);
        String text = style == SWATCH || style == WELL ? "" : icon(glyph,title);
        if (this.radius != radius || this.value != value || this.min != min || this.max != max ||
            this.style != style || this.fill != fill || foreground != fg || !symbol.equals(text)) invalidate();
        this.radius = radius;
        this.value = value;
        this.min = min;
        this.max = max;
        this.style = style;
        this.fill = fill;
        foreground = fg;
        symbol = text;
        enabled = true;
        selected = false;
    }
    private boolean enabled, selected;
    void state(boolean enabled,boolean selected) { this.enabled = enabled; this.selected = selected; }
    void place() {
        if (isEnabled() != enabled) { setEnabled(enabled); invalidate(); }
        if (isSelected() != selected) setSelected(selected);
        measure(MeasureSpec.makeMeasureSpec(bounds.width(),MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(bounds.height(),MeasureSpec.EXACTLY));
        layout(bounds.left,bounds.top,bounds.right,bounds.bottom);
    }
    @SuppressWarnings("deprecation") // Boolean check state is supported across API 30–36.
    @Override public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info) {
        super.onInitializeAccessibilityNodeInfo(info);
        info.setViewIdResourceName("moxi-"+id);
        info.setClassName(kind == LABEL ? TextView.class.getName() : kind == SLIDER ? SeekBar.class.getName() :
                          kind == SWITCH ? Switch.class.getName() : Button.class.getName());
        if (kind == SLIDER) {
            info.setRangeInfo(new AccessibilityNodeInfo.RangeInfo(AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_FLOAT,min,max,value));
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS);
        } else if (kind == SWITCH) {
            info.setCheckable(true);
            info.setChecked(value != 0);
        }
    }
    @Override public boolean performAccessibilityAction(int action,Bundle args) {
        if (kind == SLIDER && isEnabled() && args != null &&
            action == AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_PROGRESS.getId()) {
            float progress = args.getFloat(AccessibilityNodeInfo.ACTION_ARGUMENT_PROGRESS_VALUE);
            if (!Float.isFinite(progress)) return false;
            host.action(id,Math.max(min,Math.min(max,progress)));
            return true;
        }
        return super.performAccessibilityAction(action,args);
    }
    @Override protected void onDraw(Canvas canvas) {
        if (kind == LABEL) return;
        float w = getWidth(), h = getHeight();
        paint.setColor(Painter.argb(fill));
        if (kind == SLIDER) {
            float pad = 8*scale;
            float x = pad+(w-2*pad)*(value-min)/Math.max(.0001f,max-min);
            canvas.drawRect(pad,h/2-2*scale,x,h/2+2*scale,paint);
            paint.setColor(Painter.argb(foreground));
            canvas.drawRect(x,h/2-2*scale,w-pad,h/2+2*scale,paint);
            paint.setColor(Painter.argb(fill));
            canvas.drawCircle(x,h/2,pad,paint);
            return;
        }
        if (style == SWATCH || style == WELL) {
            float r = Math.min(w,h)/2 - 6*scale;
            if (style == WELL) {
                if (spectrum.getShader() == null) spectrum.setShader(new SweepGradient(w/2,h/2,
                    new int[]{Color.RED,Color.YELLOW,Color.GREEN,Color.CYAN,Color.BLUE,Color.MAGENTA,Color.RED},null));
                canvas.drawCircle(w/2,h/2,r,spectrum);
                r -= 4*scale;
            }
            canvas.drawCircle(w/2,h/2,r,paint);
            if (!isEnabled() || isPressed()) canvas.drawCircle(w/2,h/2,r,shade);
            return;
        }
        float r = radius*scale;
        canvas.drawRoundRect(0,0,w,h,r,r,paint);
        if (!isEnabled() || isPressed()) canvas.drawRoundRect(0,0,w,h,r,r,shade);
        paint.setColor(Painter.argb(foreground));
        if (!isEnabled()) paint.setAlpha(90);
        paint.setTextSize(Math.min(h*.6f,(symbol.length() == 1 ? 22 : 14)*scale));
        float length = paint.measureText(symbol);
        if (length > w-4*scale && w > 4*scale) paint.setTextSize(paint.getTextSize()*(w-4*scale)/length);
        canvas.drawText(symbol,w/2,(h-paint.ascent()-paint.descent())/2,paint);
    }


    @Override public boolean onTouchEvent(MotionEvent e) {
        if (kind == LABEL) return false;
        if (!isEnabled()) return true;
        if (kind != SLIDER) return super.onTouchEvent(e);
        if (e.getActionMasked() != MotionEvent.ACTION_CANCEL) {
            float fraction = (e.getX()-8*scale)/Math.max(1,getWidth()-16*scale);
            host.action(id,min+(max-min)*Math.max(0,Math.min(1,fraction)));
        }
        return true;
    }
    @Override public boolean performClick() {
        super.performClick();
        if (!isEnabled() || kind == LABEL || kind == SLIDER) return false;
        if (style == WELL) chooseColor();
        else host.action(id,kind == SWITCH && value == 0 ? 1 : 0);
        return true;
    }
    private void chooseColor() {
        LinearLayout box = new LinearLayout(getContext());
        box.setOrientation(LinearLayout.VERTICAL);
        View preview = new View(getContext());
        box.addView(preview,-1,Math.round(44*scale));
        SeekBar[] bars = new SeekBar[3];
        String[] labels = {"Red","Green","Blue"};
        for (int i=0;i<3;i++) {
            bars[i] = new SeekBar(getContext());
            bars[i].setContentDescription(labels[i]);
            bars[i].setMax(255);
            bars[i].setProgress((fill >>> (24-i*8)) & 255);
            box.addView(bars[i],-1,Math.round(48*scale));
        }
        preview.setBackgroundColor(Painter.argb(fill));
        for (SeekBar bar : bars) bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            public void onProgressChanged(SeekBar b,int v,boolean user) { preview.setBackgroundColor(color(bars)); }
            public void onStartTrackingTouch(SeekBar b) {}
            public void onStopTrackingTouch(SeekBar b) {}
        });
        new AlertDialog.Builder(getContext()).setTitle(getContentDescription()).setView(box)
            .setPositiveButton(android.R.string.ok,(d,i) -> host.action(id,color(bars)&0xffffff))
            .setNegativeButton(android.R.string.cancel,null).show();
    }
    private static int color(SeekBar[] bars) {
        return Color.rgb(bars[0].getProgress(),bars[1].getProgress(),bars[2].getProgress());
    }

    private String icon(String glyph,String label) {
        if (!glyph.startsWith("tool:")) return glyph.isEmpty() || glyph.equals(label) ? label : glyph+" "+label;
        String mark;
        switch (glyph.substring(5)) {
            case "restore": mark = "⤾"; break;
            case "mirror-horizontally": mark = "↔"; break;
            case "mirror-vertically": mark = "↕"; break;
            case "expand": mark = "⛶"; break;
            case "undo": mark = "↶"; break;
            case "redo": mark = "↷"; break;
            case "constrain": mark = "∠"; break;
            case "confirm": mark = "✓"; break;
            case "outline": mark = "○"; break;
            case "filled": mark = "●"; break;
            case "documents": mark = "▤"; break;
            case "erase": mark = "▱"; break;
            case "sample-color": mark = "◉"; break;
            case "free-select": mark = "∿"; break;
            case "decrease": mark = "−"; break;
            case "ellipse": mark = "◯"; break;
            case "fill": mark = "◒"; break;
            case "brush": mark = "✎"; break;
            case "trace": mark = "≋"; break;
            case "pen": mark = "✒"; break;
            case "increase": mark = "+"; break;
            case "insert": mark = "⊕"; break;
            case "duplicate": mark = "⧉"; break;
            case "edit-nodes": mark = "⌘"; break;
            case "rectangle": mark = "□"; break;
            case "box-select": mark = "⬚"; break;
            case "rounded-rectangle": mark = "▢"; break;
            case "transform": mark = "⤢"; break;
            case "rotate-left": mark = "↺"; break;
            case "rotate-right": mark = "↻"; break;
            case "target": mark = "⊙"; break;
            case "layers": mark = "▧"; break;
            case "shapes": mark = "△"; break;
            case "star": mark = "☆"; break;
            case "delete": mark = "⌫"; break;
            case "cancel": mark = "×"; break;
            default: return label;
        }
        return paint.hasGlyph(mark) ? mark : label;
    }
}
