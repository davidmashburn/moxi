package org.moxi.host;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.widget.Toast;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;

/** Android document provider, private library and activity lifecycle. */
public final class CanvasActivity extends Activity {
    private static final int LIST=0, IMPORT=1, COPY=2, PLACE=3, MORE=1, DONE=2;
    private static final int OPEN=10, SAVE=11, INSERT_IMAGE=12;
    private static final int SVG=0, EDITABLE_SVG=1, OPENRASTER=2; // moxi_app.h
    static final int IDLE=0, PENDING=1, SAVED=2, CANCELLED=3, FAILED=4;
    private static final String SELECTED="selected";
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private HostView view;
    private File directory, current;
    private SharedPreferences prefs;
    private AlertDialog busy;
    File output;
    int status = IDLE;

    @SuppressWarnings("deprecation") // Explicit edge-to-edge opt-in for API 30–34.
    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        // Use the same explicit insets before and after enforced edge-to-edge.
        if (Build.VERSION.SDK_INT < 35) getWindow().setDecorFitsSystemWindows(false);
        directory = getDir("library",MODE_PRIVATE);
        prefs = getSharedPreferences("library",MODE_PRIVATE);
        try {
            output = File.createTempFile("export-", ".tmp", getCacheDir());
            select(null);
        } catch (IOException e) { message("Cannot open local storage"); finish(); }
    }

    // Called only when the portable app opens its library. Explicit picker
    // choices take priority over automatic restoration on a new view.
    String openLibrary(boolean restore, boolean create) throws IOException {
        if (current == null) {
            String name = restore ? prefs.getString(SELECTED,null) : null;
            current = DrawingFiles.open(directory,name,restore,create);
            if (current == null) return null;
        }
        prefs.edit().putString(SELECTED,current.getName()).apply();
        return current.getPath();
    }
    private void select(File file) {
        if (view != null) view.close();
        current = file;
        view = new HostView(this);
        android.widget.ScrollView scroll = new android.widget.ScrollView(this);
        scroll.setFillViewport(true);
        scroll.addView(view);
        scroll.setOnApplyWindowInsetsListener((v,insets) -> {
            Insets i = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
            ViewGroup.MarginLayoutParams params = (ViewGroup.MarginLayoutParams)v.getLayoutParams();
            if (params.leftMargin != i.left || params.topMargin != i.top ||
                params.rightMargin != i.right || params.bottomMargin != i.bottom) {
                params.setMargins(i.left,i.top,i.right,i.bottom);
                v.setLayoutParams(params);
            }
            return insets;
        });
        setContentView(scroll);
        view.requestFocus();
    }
    @Override public void onWindowFocusChanged(boolean focus) {
        super.onWindowFocusChanged(focus);
        if (!focus && view != null) view.cancelAll();
    }
    @Override public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        if (view != null) view.pressure();
    }
    @Override protected void onDestroy() {
        if (view != null) view.close();
        if (busy != null) busy.dismiss();
        if (output != null) io.execute(output::delete);
        io.shutdown();
        super.onDestroy();
    }
    private void message(String text) { Toast.makeText(this,text,Toast.LENGTH_LONG).show(); }
    private void waitFor(String title) {
        busy = new AlertDialog.Builder(this).setMessage(title).setCancelable(false).show();
    }
    private void resumeView() {
        if (busy != null) busy.dismiss();
        busy = null;
    }

    void drawings(int action) {
        if (busy != null || isFinishing()) return;
        switch (action) {
            case LIST:
                File[] files;
                try { files = DrawingFiles.list(directory); }
                catch (IOException e) { message("Cannot list drawings"); return; }
                String[] labels = new String[files.length+1];
                labels[0] = "New drawing";
                for (int i=0;i<files.length;i++) {
                    String name = files[i].getName();
                    labels[i+1] = (files[i].equals(current) ? "✓ " : "") +
                        java.text.DateFormat.getDateTimeInstance().format(new Date(files[i].lastModified())) +
                        " · "+name.substring(8,Math.min(13,name.length()));
                }
                new AlertDialog.Builder(this).setTitle("Drawings").setItems(labels,(dialog,index) -> {
                    try {
                        File next = index == 0 ? DrawingFiles.fresh(directory) : files[index-1];
                        if (!next.equals(current)) select(next);
                    } catch (IOException e) { message("Cannot create drawing"); }
                }).show();
                break;
            case IMPORT:
            case PLACE:
                try {
                    Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE).setType(action == PLACE ? "image/*" : "*/*");
                    if (action == PLACE) picker.putExtra(Intent.EXTRA_MIME_TYPES,
                        new String[]{"image/png","image/jpeg"});
                    startActivityForResult(picker,action == PLACE ? INSERT_IMAGE : OPEN);
                } catch (ActivityNotFoundException e) { message("No document provider available"); }
                break;
            case COPY:
                try {
                    File stage = File.createTempFile("drawing-",".stage",directory);
                    waitFor("Copying drawing…");
                    advance(stage,true);
                } catch (IOException e) { message("Cannot stage drawing"); }
                break;
        }
    }
    private void advance(File stage,boolean first) {
        if (isDestroyed() || isFinishing()) { stage.delete(); return; }
        int result = view.copyTo(stage,first);
        if (result == MORE) view.postOnAnimation(() -> advance(stage,false));
        else publish(stage,result == DONE);
    }
    private void publish(File stage,boolean ok) {
        resumeView();
        if (stage != null && ok && !isDestroyed() && !isFinishing()) {
            File file = new File(directory,stage.getName().replace(".stage",DrawingFiles.EXT));
            if (!file.exists() && stage.renameTo(file)) { select(file); return; }
        }
        if (stage != null) stage.delete();
        if (!isDestroyed()) message("Cannot open this drawing. The original is unchanged.");
    }
    private void read(Uri uri,boolean place) {
        File owner = current;
        long budget = place ? view.availablePixels() : 0;
        if (place && budget <= 0) { message("Image layer unavailable"); return; }
        waitFor(place ? "Adding image…" : "Opening drawing…");
        long limit = view.fileLimit();
        io.execute(() -> {
            File source = null, stage = null;
            long prepared = 0;
            boolean ok = false;
            try {
                source = File.createTempFile("open-",".tmp",getCacheDir());
                try (InputStream in = getContentResolver().openInputStream(uri);
                     FileOutputStream out = new FileOutputStream(source)) {
                    transfer(in,out,(place ? 64L : 256L)<<20);
                }
                if (place) {
                    prepared = HostView.prepareImage(source.getPath(),budget);
                } else {
                    stage = File.createTempFile("drawing-",".stage",directory);
                    ok = HostView.load(source.getPath(),stage.getPath(),limit);
                }
            } catch (IOException | RuntimeException ignored) {
                // An unavailable provider or an invalid stream never replaces a drawing.
            } finally {
                if (source != null) source.delete();
                File result = stage;
                boolean valid = ok;
                long image = prepared;
                runOnUiThread(() -> {
                    if (!place) { publish(result,valid); return; }
                    resumeView();
                    boolean active = !isDestroyed() && !isFinishing() && Objects.equals(owner,current);
                    if (!view.placeImage(image,active) && active)
                        message("Cannot add image. Check PNG or JPEG format, size and drawing space.");
                });
            }
        });
    }
    private static void transfer(InputStream in,OutputStream out,long limit) throws IOException {
        if (in == null || out == null) throw new IOException("No document stream");
        byte[] chunk = new byte[65536];
        int n;
        while ((n=in.read(chunk)) != -1) {
            if ((limit-=n) < 0) throw new IOException("Document too large");
            out.write(chunk,0,n);
        }
    }
    void documentStatus(int result,int format) {
        if (result == FAILED || result == CANCELLED) finishExport(result);
        else if (result != SAVED) status = result;
        else if (format == OPENRASTER) view.post(() -> offer("image/openraster","Drawing.ora"));
        else if (format == SVG || format == EDITABLE_SVG)
            view.post(() -> offer("image/svg+xml",format == EDITABLE_SVG ? "Drawing.ink.svg" : "Drawing.svg"));
        else finishExport(FAILED);
    }
    void savePng(Bitmap bitmap) {
        io.execute(() -> {
            try (FileOutputStream out = new FileOutputStream(output)) {
                if (!bitmap.compress(Bitmap.CompressFormat.PNG,100,out)) throw new IOException();
            } catch (IOException | RuntimeException e) {
                runOnUiThread(() -> finishExport(FAILED));
                return;
            } finally { bitmap.recycle(); }
            runOnUiThread(() -> offer("image/png","Drawing.png"));
        });
    }
    int export(String name,String mime,java.nio.ByteBuffer data) {
        if (status == PENDING || isDestroyed() || isFinishing()) return 1;
        // The producer owns the native buffer only until this call returns.
        byte[] payload = new byte[data.remaining()];
        data.get(payload);
        status = PENDING;
        io.execute(() -> {
            try (FileOutputStream out = new FileOutputStream(output)) {
                out.write(payload);
            } catch (IOException e) {
                runOnUiThread(() -> finishExport(FAILED));
                return;
            }
            runOnUiThread(() -> offer(mime,new File(name).getName()));
        });
        return 0;
    }
    private void offer(String mime,String name) {
        if (isDestroyed() || isFinishing()) return;
        try {
            startActivityForResult(new Intent(Intent.ACTION_CREATE_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE).setType(mime)
                .putExtra(Intent.EXTRA_TITLE,name),SAVE);
        } catch (ActivityNotFoundException e) { finishExport(FAILED); }
    }
    void finishExport(int result) {
        status = result;
        if (!isDestroyed()) {
            output.delete();
            view.invalidate();
        }
    }
    @Override protected void onActivityResult(int request,int result,Intent data) {
        super.onActivityResult(request,result,data);
        Uri uri = result == RESULT_OK && data != null ? data.getData() : null;
        if ((request == OPEN || request == INSERT_IMAGE) && uri != null) read(uri,request == INSERT_IMAGE);
        if (request != SAVE || status != PENDING) return;
        if (uri == null) { finishExport(CANCELLED); return; }
        io.execute(() -> {
            try (InputStream in = new FileInputStream(output);
                 OutputStream out = getContentResolver().openOutputStream(uri,"wt")) {
                transfer(in,out,Long.MAX_VALUE);
            } catch (IOException | RuntimeException e) {
                runOnUiThread(() -> finishExport(FAILED));
                return;
            }
            runOnUiThread(() -> finishExport(SAVED));
        });
    }
}
