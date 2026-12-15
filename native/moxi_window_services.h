#ifndef MOXI_WINDOW_SERVICES_H
#define MOXI_WINDOW_SERVICES_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* UI-thread services. Extensions are comma-separated filename extensions.
 * The caller owns dialog wording, formats and default filename. Return the
 * UTF-8 path length, 0 for cancellation, or -1 for invalid input/path. */
int64_t moxi_window_choose_save_path(const char *title, const char *default_name,
    const char *extensions, uint8_t *buffer, int64_t capacity);
enum { MOXI_FILE_OPEN = 0, MOXI_FILE_SAVE = 1 };
/* Empty extensions leave the file type unrestricted. Empty initial_directory
 * uses the operating system's default. All dialog policy belongs to callers. */
int64_t moxi_window_choose_path(int32_t mode, const char *title,
    const char *default_name, const char *extensions, const char *initial_directory,
    uint8_t *buffer, int64_t capacity);
void moxi_window_present_frame(void);
/* Offscreen content capture, excluding desktop and window decorations. */
int32_t moxi_window_capture_frame(const char *path);
#ifdef __cplusplus
}
#endif
#endif
