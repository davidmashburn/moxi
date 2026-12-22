#ifndef MOXI_MINDMAP_STORAGE_H
#define MOXI_MINDMAP_STORAGE_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Portable local-document policy. Each result owns immutable UTF-16 fields;
 * length/codepoint preserve the Mojo adapter's scalar iteration contract. */
uint64_t moxi_mm_read(const char *path);
uint64_t moxi_mm_destination(const char *path);
uint64_t moxi_mm_write(const char *path, const char *text, const char *expected, int recovery);
/* Only a token returned by Recover or a successful snapshot authorizes
 * replacing pending edits. A normal read never grants ownership. */
uint64_t moxi_mm_write_checked(const char *path, const char *text, const char *expected,
                               int recovery, const char *snapshot);
uint64_t moxi_mm_recover(const char *path);
uint64_t moxi_mm_import(const char *path);
/* The app selects its recovery directory through generic system services. */
uint64_t moxi_mm_draft_path(const char *directory);
int moxi_mm_result_ok(uint64_t result);
int moxi_mm_result_length(uint64_t result, int field);
int moxi_mm_result_codepoint(uint64_t result, int field, int offset);
void moxi_mm_result_free(uint64_t result);
#ifdef __cplusplus
}
#endif
#endif
