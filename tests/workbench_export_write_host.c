/* Test-only POSIX interposition for checked local workbench writes. */
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

enum ExportFault { NO_FAULT = 0, OPEN_FAILURE = 1, SHORT_THEN_EIO = 2,
                   TRANSIENT_SHORT = 3, ZERO_PROGRESS = 4, CLOSE_FAILURE = 5,
                   EMPTY_CLOSE_FAILURE = 6, WRITE_AND_CLOSE_FAILURE = 7 };
static char target[4096];
static int fault, descriptor = -1, partial, hit, closes;

void moxi_export_test_arm(const char *path, int requested_fault) {
    snprintf(target, sizeof target, "%s", path);
    fault = requested_fault;
    descriptor = -1;
    partial = hit = closes = 0;
}
int moxi_export_test_hit(void) { return hit; }
int moxi_export_test_closes(void) { return closes; }
int moxi_export_test_closed(void) {
    return descriptor < 0 || (fcntl(descriptor, F_GETFD) == -1 && errno == EBADF);
}
int open(const char *path, int flags, ...) {
    static int (*real_open)(const char *, int, ...);
    if (!real_open) real_open = dlsym(RTLD_NEXT, "open");
    va_list ap;
    va_start(ap, flags);
    int permissions = flags & O_CREAT ? va_arg(ap, int) : 0;
    va_end(ap);
    int selected = fault != NO_FAULT && !strcmp(path, target) &&
                   (flags & (O_WRONLY | O_RDWR));
    if (selected && fault == OPEN_FAILURE) {
        hit = 1;
        errno = EACCES;
        return -1;
    }
    int result = real_open(path, flags, permissions);
    if (selected && result >= 0) descriptor = result;
    return result;
}
ssize_t write(int fd, const void *bytes, size_t count) {
    static ssize_t (*real_write)(int, const void *, size_t);
    if (!real_write) real_write = dlsym(RTLD_NEXT, "write");
    if (fd >= 0 && fd == descriptor && !closes &&
        (fault == SHORT_THEN_EIO || fault == TRANSIENT_SHORT ||
         fault == ZERO_PROGRESS || fault == WRITE_AND_CLOSE_FAILURE)) {
        if (fault == ZERO_PROGRESS) {
            hit = 1;
            return 0;
        }
        if (partial && (fault == SHORT_THEN_EIO || fault == WRITE_AND_CLOSE_FAILURE)) {
            hit = 1;
            errno = EIO;
            return -1;
        }
        if (!partial) {
            partial = 1;
            if (fault == TRANSIENT_SHORT) hit = 1;
            return real_write(fd, bytes, count > 7 ? 7 : count);
        }
    }
    return real_write(fd, bytes, count);
}

int close(int fd) {
    static int (*real_close)(int);
    if (!real_close) real_close = dlsym(RTLD_NEXT, "close");
    int result = real_close(fd);
    if (fd >= 0 && fd == descriptor) {
        ++closes;
        // Report late EIO only after the real close released the descriptor.
        if (closes == 1 && result == 0 &&
            (fault == CLOSE_FAILURE || fault == EMPTY_CLOSE_FAILURE ||
             fault == WRITE_AND_CLOSE_FAILURE)) {
            ++hit;
            errno = EIO;
            return -1;
        }
    }
    return result;
}
