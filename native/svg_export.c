// Application-owned file conversion, not a second Scene renderer.
#define _POSIX_C_SOURCE 200809L
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <signal.h>
#include <limits.h>
#include <time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <spawn.h>
#include <unistd.h>
extern char **environ;

enum ExportStatus { EXPORT_OK, EXPORT_IO, EXPORT_DEPENDENCY, EXPORT_CONVERSION, EXPORT_TIMEOUT };


enum {
    EXPORT_DEFAULT_TIMEOUT_MS = 300000,
    EXPORT_POLL_MS = 10,
};

// Long conversions can opt into a larger budget; invalid values keep the default.
static long converter_timeout_ms(void) {
    const char *value = getenv("MOXI_FDG_EXPORT_TIMEOUT_MS");
    if (value && *value) {
        char *end;
        errno = 0;
        long milliseconds = strtol(value, &end, 10);
        if (!errno && end != value && !*end && milliseconds > 0 &&
                milliseconds <= INT_MAX) return milliseconds;
    }
    return EXPORT_DEFAULT_TIMEOUT_MS;
}

static int64_t monotonic_ms(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now)) return -1;
    return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

// The converter owns a fresh process group. Stop that group while its leader is
// still our unreaped child, so neither PID reuse nor unrelated jobs are targeted.
static void stop_converter(pid_t pid) {
    kill(-pid, SIGKILL);
    while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
}

static int wait_converter(pid_t pid, int *result) {
    long timeout = converter_timeout_ms();
    int64_t start = monotonic_ms();
    if (start < 0) { stop_converter(pid); return EXPORT_CONVERSION; }
    for (;;) {
        pid_t waited = waitpid(pid, result, WNOHANG);
        if (waited == pid) return EXPORT_OK;
        if (waited < 0 && errno != EINTR) return EXPORT_CONVERSION;
        int64_t now = monotonic_ms();
        if (now < 0) { stop_converter(pid); return EXPORT_CONVERSION; }
        if (now - start >= timeout) {
            stop_converter(pid);
            return EXPORT_TIMEOUT;
        }
        struct timespec pause = {0, EXPORT_POLL_MS * 1000000L};
        nanosleep(&pause, NULL);
    }
}

static int spawn_converter(pid_t *pid, const char *converter, char **args) {
    posix_spawnattr_t attributes;
    int error = posix_spawnattr_init(&attributes);
    if (error) return error;
    error = posix_spawnattr_setpgroup(&attributes, 0);
    if (!error) error = posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP);
    if (!error) error = posix_spawnp(pid, converter, NULL, &attributes, args, environ);
    posix_spawnattr_destroy(&attributes);
    return error;
}

static int write_all(int fd, const char *data, size_t length) {
    while (length) {
        ssize_t count = write(fd, data, length);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return -1;
        data += count;
        length -= (size_t)count;
    }
    return 0;
}

// Completion markers reject interrupted output; this is not a full decoder.
static int converted_complete(int fd, const char *format) {
    unsigned char magic[8], tail[12];
    if (fd < 0) return 0;
    ssize_t count = read(fd, magic, sizeof(magic));
    off_t end = lseek(fd, 0, SEEK_END);
    if (!strcmp(format, "png")) {
        const unsigned char iend[] = {0, 0, 0, 0, 'I', 'E', 'N', 'D', 174, 66, 96, 130};
        return count == 8 && !memcmp(magic, "\211PNG\r\n\032\n", 8) &&
            end >= 20 && pread(fd, tail, sizeof(tail), end - 12) == 12 &&
            !memcmp(tail, iend, sizeof(iend));
    }
    if (!strcmp(format, "pdf")) {
        if (count < 5 || memcmp(magic, "%PDF-", 5)) return 0;
        // PDF permits trailing whitespace after its final %%EOF marker.
        unsigned char last;
        do {
            if (end <= 5 || pread(fd, &last, 1, --end) != 1) return 0;
        } while (!last || isspace(last));
        return end >= 4 && pread(fd, tail, 5, end - 4) == 5 &&
            !memcmp(tail, "%%EOF", 5);
    }
    return 1;
}

// Write a sibling temporary file, then rename only after successful conversion.
// No shell expansion; paths, Unicode labels and metacharacters remain data.
int32_t moxi_write_svg_export(const char *svg, const char *path, const char *format) {
    // A valid destination basename can already occupy all of NAME_MAX.
    const char *slash = strrchr(path, '/');
    size_t directory = slash ? (size_t)(slash + 1 - path) : 0;
    const char pattern[] = ".tmp.XXXXXX";
    char *output = malloc(directory + sizeof(pattern));
    if (!output) return EXPORT_IO;
    memcpy(output, path, directory);
    memcpy(output + directory, pattern, sizeof(pattern));
    int out = mkstemp(output);
    if (out < 0) { free(output); return EXPORT_IO; }
    int status = EXPORT_OK;
    if (!strcmp(format, "svg")) {
        if (write_all(out, svg, strlen(svg))) status = EXPORT_IO;
    } else {
        char input[] = "/tmp/moxi-svg-export-XXXXXX";
        int in = mkstemp(input);
        if (in < 0) status = EXPORT_IO;
        else {
            if (write_all(in, svg, strlen(svg))) status = EXPORT_IO;
            if (close(in)) status = EXPORT_IO;
            if (status == EXPORT_OK) {
                const char *converter = getenv("MOXI_FDG_RSVG");
                if (!converter) converter = "rsvg-convert";
                char *args[] = {(char *)converter, "--format", (char *)format,
                    "--dpi-x", "96", "--dpi-y", "96", "--output", output, input, NULL};
                pid_t pid;
                int error = (strchr(converter, '/') && access(converter, X_OK))
                    ? errno : spawn_converter(&pid, converter, args);
                if (error) status = EXPORT_DEPENDENCY;
                else {
                    int result = 0;
                    status = wait_converter(pid, &result);
                    if (status == EXPORT_OK) {
                        if (!WIFEXITED(result)) status = EXPORT_CONVERSION;
                        else if (WEXITSTATUS(result) == 127) status = EXPORT_DEPENDENCY;
                        else if (WEXITSTATUS(result)) status = EXPORT_CONVERSION;
                    }
                }
            }
            unlink(input);
        }
    }
    if (status == EXPORT_OK && strcmp(format, "svg")) {
        // librsvg can atomically replace the temporary output pathname.
        int converted = open(output, O_RDONLY);
        if (!converted_complete(converted, format)) status = EXPORT_CONVERSION;
        if (converted >= 0) close(converted);
    }
    if (close(out)) status = EXPORT_IO;
    if (status == EXPORT_OK && rename(output, path)) status = EXPORT_IO;
    unlink(output);
    free(output);
    return status;
}
