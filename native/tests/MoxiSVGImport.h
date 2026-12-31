#ifndef MOXI_SVG_IMPORT_H
#define MOXI_SVG_IMPORT_H
#include <stddef.h>
#include <stdint.h>

// Ordinary SVG only. Invoke on a worker with bounded, immutable UTF-8 input.
// Callbacks append into a NEW staged document. Publish only on return == 1.
// Any callback failure or later unsupported element invalidates the whole stage.
// No network, filesystem, resource lookup, or Moxi editable-SVG fallback occurs.
// Rect/circle/ellipse/line/polyline/polygon normalize to ordinary path data;
// max_paths counts all geometry and max_path_bytes also caps normalized data.
// Conics use a defined A subset. Pass every record through import_svg_path;
// only its success establishes supported author geometry and error limits.
typedef struct {
    size_t max_bytes, max_path_bytes, max_paths, max_nodes, max_depth;
} MoxiSVGImportLimits;
typedef struct {
    const uint8_t *data; size_t length; // Valid only during callback; UTF-8 d.
    uint32_t color;                    // RRGGBBAA.
    int32_t filled;
    double width;                      // Already scaled for stroke; 1 for fill.
    double a,b,c,d,e,f;                 // Apply to author coordinates in Mojo.
} MoxiSVGImportPath;
typedef int (*MoxiSVGImportBegin)(void *context, double width, double height);
typedef int (*MoxiSVGImportAppend)(void *context, const MoxiSVGImportPath *path);
MoxiSVGImportLimits moxi_svg_import_limits(void);
// 1: fully accepted; 0: rejected. Error is a bounded NUL-terminated diagnostic.
int moxi_svg_import(const uint8_t *bytes, size_t length,
                    const MoxiSVGImportLimits *limits, void *context,
                    MoxiSVGImportBegin begin, MoxiSVGImportAppend append,
                    char *error, size_t error_capacity);
#endif
