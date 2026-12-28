#ifndef MOXI_LINUX_WINDOW_H
#define MOXI_LINUX_WINDOW_H
#include "desktop_window.h"
#ifdef MOXI_LINUX_TEST
#include <cairo.h>
void moxi_linux_test_draw(cairo_t *cr, int width, int height);
void moxi_linux_test_push_event(int kind, int target, const char *text, float dx, float dy);
#endif
#endif
