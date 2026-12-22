#include "../native/hosts/moxi_app.h"
#include <assert.h>
#include <string.h>

static char export_buffer[1 << 16];
static int export_length;
static int export_status = MOXI_FILE_EXPORT_IDLE;
static int export_cancel_next;
static int export_offer_count;
static char export_filename[256];
static char export_mime[128];

int moxi_host_test_file_export_offer_count(void) { return export_offer_count; }

int32_t moxi_host_offer_file_export(const char *filename, const char *content_type,
                                    const char *bytes, int32_t byte_count) {
    if (filename == NULL || content_type == NULL || bytes == NULL || byte_count < 0)
        return -1;
    if (export_status != MOXI_FILE_EXPORT_IDLE)
        return -1;
    if (export_cancel_next) {
        export_cancel_next = 0;
        export_status = MOXI_FILE_EXPORT_CANCELLED;
        export_length = 0;
        return 0;
    }
    if (byte_count >= (int32_t)sizeof(export_buffer))
        return -1;
    memcpy(export_buffer, bytes, (size_t)byte_count);
    export_length = byte_count;
    strncpy(export_filename, filename, sizeof(export_filename) - 1);
    export_filename[sizeof(export_filename) - 1] = '\0';
    strncpy(export_mime, content_type, sizeof(export_mime) - 1);
    export_mime[sizeof(export_mime) - 1] = '\0';
    export_status = MOXI_FILE_EXPORT_SAVED;
    export_offer_count++;
    return 0;
}

int32_t moxi_host_file_export_status(void) { return export_status; }

void moxi_host_ack_file_export(void) {
    if (export_status == MOXI_FILE_EXPORT_PENDING)
        return;
    export_status = MOXI_FILE_EXPORT_IDLE;
}

void moxi_host_test_cancel_next_file_export(void) { export_cancel_next = 1; }

int32_t moxi_host_test_last_file_export(char *out, int32_t capacity) {
    if (out == NULL || capacity <= 0 || export_length <= 0)
        return -1;
    if (export_length >= capacity)
        return -1;
    memcpy(out, export_buffer, (size_t)export_length);
    out[export_length] = '\0';
    return export_length;
}

const char *host_file_export_test_filename(void) { return export_filename; }

const char *host_file_export_test_mime(void) { return export_mime; }