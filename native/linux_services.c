// Window services around Moxi's existing GTK host.
#include <gtk/gtk.h>
#include "moxi_window_services.h"
#include "moxi_system_services.h"
#include <string.h>
extern void moxi_window_end_frame(void);
void moxi_window_present_frame(void) { /* renderer.end_frame already queued GTK draw */ }

typedef struct { GMainLoop *loop; char *path; int32_t mode; } FileRequest;
static void saved(GObject *source, GAsyncResult *result, gpointer data) {
    FileRequest *request = data;
    GError *error = NULL;
    GFile *file = request->mode == MOXI_FILE_SAVE
        ? gtk_file_dialog_save_finish(GTK_FILE_DIALOG(source), result, &error)
        : gtk_file_dialog_open_finish(GTK_FILE_DIALOG(source), result, &error);
    if (file) { request->path = g_file_get_path(file); g_object_unref(file); }
    // Cancellation is a normal empty result; errors remain explicit.
    else if (error && !g_error_matches(error, GTK_DIALOG_ERROR, GTK_DIALOG_ERROR_DISMISSED))
        request->path = g_strdup("");
    g_clear_error(&error);
    g_main_loop_quit(request->loop);
}
int64_t moxi_window_choose_save_path(const char *title, const char *default_name,
    const char *extensions, uint8_t *buffer, int64_t capacity) {
    return moxi_window_choose_path(MOXI_FILE_SAVE, title, default_name, extensions, "", buffer, capacity);
}
int64_t moxi_window_choose_path(int32_t mode, const char *title,
    const char *default_name, const char *extensions, const char *initial_directory,
    uint8_t *buffer, int64_t capacity) {
    if ((mode != MOXI_FILE_SAVE && mode != MOXI_FILE_OPEN) || !title || !default_name ||
        !extensions || !initial_directory || !buffer || capacity <= 0) return -1;
    GtkFileDialog *dialog = gtk_file_dialog_new();
    gtk_file_dialog_set_title(dialog, title);
    if (*default_name) gtk_file_dialog_set_initial_name(dialog, default_name);
    if (*initial_directory) {
        GFile *directory = g_file_new_for_path(initial_directory);
        gtk_file_dialog_set_initial_folder(dialog, directory);
        g_object_unref(directory);
    }
    if (*extensions) {
        GtkFileFilter *filter = gtk_file_filter_new();
        gchar **suffixes = g_strsplit(extensions, ",", -1);
        for (gchar **suffix = suffixes; *suffix; ++suffix) gtk_file_filter_add_suffix(filter, *suffix);
        g_strfreev(suffixes);
        GListStore *filters = g_list_store_new(GTK_TYPE_FILE_FILTER);
        g_list_store_append(filters, filter);
        gtk_file_dialog_set_filters(dialog, G_LIST_MODEL(filters));
        gtk_file_dialog_set_default_filter(dialog, filter);
        g_object_unref(filters);
        g_object_unref(filter);
    }
    FileRequest request = {g_main_loop_new(NULL, FALSE), NULL, mode};
    if (mode == MOXI_FILE_SAVE) gtk_file_dialog_save(dialog, NULL, NULL, saved, &request);
    else gtk_file_dialog_open(dialog, NULL, NULL, saved, &request);
    g_main_loop_run(request.loop);
    g_main_loop_unref(request.loop);
    g_object_unref(dialog);
    if (!request.path) return 0;
    size_t length = strlen(request.path);
    int64_t result = -1;
    if (length && length < (size_t)capacity) {
        memcpy(buffer, request.path, length + 1);
        result = (int64_t)length;
    }
    g_free(request.path);
    return result;
}

int64_t moxi_system_application_support_directory(uint8_t *buffer, int64_t capacity) {
    const char *path = g_get_user_data_dir();
    if (!path || !buffer || capacity <= 0) return -1;
    size_t length = strlen(path);
    if (length >= (size_t)capacity) return -1;
    memcpy(buffer, path, length + 1);
    return (int64_t)length;
}
int32_t moxi_system_reduced_motion(void) {
    GtkSettings *settings = gtk_settings_get_default();
    gboolean enabled = TRUE;
    if (settings) g_object_get(settings, "gtk-enable-animations", &enabled, NULL);
    return enabled ? 0 : 1;
}

// GTK widget snapshot: offscreen-render evidence from the actual running app.
int32_t moxi_window_capture_frame(const char *path) {
    GListModel *windows = gtk_window_get_toplevels();
    GtkWindow *window = NULL;
    for (guint i = 0; i < g_list_model_get_n_items(windows); ++i) {
        GtkWindow *candidate = g_list_model_get_item(windows, i);
        if (gtk_widget_get_visible(GTK_WIDGET(candidate))) { window = candidate; break; }
        g_object_unref(candidate);
    }
    if (!window) return -1;
    GtkWidget *child = gtk_window_get_child(window);
    GdkPaintable *paintable = gtk_widget_paintable_new(child);
    GtkSnapshot *snapshot = gtk_snapshot_new();
    gdk_paintable_snapshot(paintable, GDK_SNAPSHOT(snapshot), gtk_widget_get_width(child), gtk_widget_get_height(child));
    GskRenderNode *node = gtk_snapshot_free_to_node(snapshot);
    int result = -1;
    if (node) {
        GskRenderer *renderer = gtk_native_get_renderer(GTK_NATIVE(window));
        GdkTexture *texture = gsk_renderer_render_texture(renderer, node, NULL);
        if (texture) { result = gdk_texture_save_to_png(texture, path) ? 0 : -1; g_object_unref(texture); }
        gsk_render_node_unref(node);
    }
    g_object_unref(paintable);
    g_object_unref(window);
    return result;
}
