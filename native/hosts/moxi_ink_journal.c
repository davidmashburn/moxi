#define _POSIX_C_SOURCE 200809L
#define _DARWIN_C_SOURCE
#define _DEFAULT_SOURCE
#include "moxi_ink_journal.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

enum { FILE_HEADER = 16, RECORD_HEADER = 20, RECORD_FOOTER = 4, SCAN_BUFFER = 65536, SCAN_SCRATCH = 4096 };
static const unsigned char file_header[FILE_HEADER] = {
    'M','O','X','I','I','N','K','1', 1,0,0,0, FILE_HEADER,0,0,0
};
static const uint32_t record_magic = UINT32_C(0x314b4e49);
static const uint32_t record_end = UINT32_C(0x31444e45);

struct MoxiInkJournal {
    enum { EXISTING_FILE, FRESH_FILE, IMMEDIATE_WRITER, STAGED_WRITER, SEALED_FILE } writer;
    MoxiInkJournalResult stage_error;
    int fd;
    uint32_t max_record;
    uint64_t read_offset;
    uint64_t read_sequence;
    MoxiInkJournalInfo info;
    unsigned char cache[SCAN_BUFFER];
    uint32_t crc_slices[8][256];
    uint64_t cache_offset;
    size_t cache_bytes;
    int stamp_valid;
#ifdef MOXI_INK_JOURNAL_TESTING
    int64_t write_budget;
    int injected_error;
    int fail_sync;
    void (*after_read)(void *);
    void *after_read_context;
#endif
};

static uint32_t u32(const unsigned char *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static uint64_t u64(const unsigned char *p) { return u32(p) | (uint64_t)u32(p + 4) << 32; }
static void put32(unsigned char *p, uint32_t value) {
    for (unsigned i = 0; i < 4; ++i) p[i] = (unsigned char)(value >> (i * 8));
}
static void put64(unsigned char *p, uint64_t value) {
    put32(p, (uint32_t)value); put32(p + 4, (uint32_t)(value >> 32));
}
static const uint32_t crc_table[256] = {
    UINT32_C(0x00000000), UINT32_C(0x77073096), UINT32_C(0xee0e612c), UINT32_C(0x990951ba),
    UINT32_C(0x076dc419), UINT32_C(0x706af48f), UINT32_C(0xe963a535), UINT32_C(0x9e6495a3),
    UINT32_C(0x0edb8832), UINT32_C(0x79dcb8a4), UINT32_C(0xe0d5e91e), UINT32_C(0x97d2d988),
    UINT32_C(0x09b64c2b), UINT32_C(0x7eb17cbd), UINT32_C(0xe7b82d07), UINT32_C(0x90bf1d91),
    UINT32_C(0x1db71064), UINT32_C(0x6ab020f2), UINT32_C(0xf3b97148), UINT32_C(0x84be41de),
    UINT32_C(0x1adad47d), UINT32_C(0x6ddde4eb), UINT32_C(0xf4d4b551), UINT32_C(0x83d385c7),
    UINT32_C(0x136c9856), UINT32_C(0x646ba8c0), UINT32_C(0xfd62f97a), UINT32_C(0x8a65c9ec),
    UINT32_C(0x14015c4f), UINT32_C(0x63066cd9), UINT32_C(0xfa0f3d63), UINT32_C(0x8d080df5),
    UINT32_C(0x3b6e20c8), UINT32_C(0x4c69105e), UINT32_C(0xd56041e4), UINT32_C(0xa2677172),
    UINT32_C(0x3c03e4d1), UINT32_C(0x4b04d447), UINT32_C(0xd20d85fd), UINT32_C(0xa50ab56b),
    UINT32_C(0x35b5a8fa), UINT32_C(0x42b2986c), UINT32_C(0xdbbbc9d6), UINT32_C(0xacbcf940),
    UINT32_C(0x32d86ce3), UINT32_C(0x45df5c75), UINT32_C(0xdcd60dcf), UINT32_C(0xabd13d59),
    UINT32_C(0x26d930ac), UINT32_C(0x51de003a), UINT32_C(0xc8d75180), UINT32_C(0xbfd06116),
    UINT32_C(0x21b4f4b5), UINT32_C(0x56b3c423), UINT32_C(0xcfba9599), UINT32_C(0xb8bda50f),
    UINT32_C(0x2802b89e), UINT32_C(0x5f058808), UINT32_C(0xc60cd9b2), UINT32_C(0xb10be924),
    UINT32_C(0x2f6f7c87), UINT32_C(0x58684c11), UINT32_C(0xc1611dab), UINT32_C(0xb6662d3d),
    UINT32_C(0x76dc4190), UINT32_C(0x01db7106), UINT32_C(0x98d220bc), UINT32_C(0xefd5102a),
    UINT32_C(0x71b18589), UINT32_C(0x06b6b51f), UINT32_C(0x9fbfe4a5), UINT32_C(0xe8b8d433),
    UINT32_C(0x7807c9a2), UINT32_C(0x0f00f934), UINT32_C(0x9609a88e), UINT32_C(0xe10e9818),
    UINT32_C(0x7f6a0dbb), UINT32_C(0x086d3d2d), UINT32_C(0x91646c97), UINT32_C(0xe6635c01),
    UINT32_C(0x6b6b51f4), UINT32_C(0x1c6c6162), UINT32_C(0x856530d8), UINT32_C(0xf262004e),
    UINT32_C(0x6c0695ed), UINT32_C(0x1b01a57b), UINT32_C(0x8208f4c1), UINT32_C(0xf50fc457),
    UINT32_C(0x65b0d9c6), UINT32_C(0x12b7e950), UINT32_C(0x8bbeb8ea), UINT32_C(0xfcb9887c),
    UINT32_C(0x62dd1ddf), UINT32_C(0x15da2d49), UINT32_C(0x8cd37cf3), UINT32_C(0xfbd44c65),
    UINT32_C(0x4db26158), UINT32_C(0x3ab551ce), UINT32_C(0xa3bc0074), UINT32_C(0xd4bb30e2),
    UINT32_C(0x4adfa541), UINT32_C(0x3dd895d7), UINT32_C(0xa4d1c46d), UINT32_C(0xd3d6f4fb),
    UINT32_C(0x4369e96a), UINT32_C(0x346ed9fc), UINT32_C(0xad678846), UINT32_C(0xda60b8d0),
    UINT32_C(0x44042d73), UINT32_C(0x33031de5), UINT32_C(0xaa0a4c5f), UINT32_C(0xdd0d7cc9),
    UINT32_C(0x5005713c), UINT32_C(0x270241aa), UINT32_C(0xbe0b1010), UINT32_C(0xc90c2086),
    UINT32_C(0x5768b525), UINT32_C(0x206f85b3), UINT32_C(0xb966d409), UINT32_C(0xce61e49f),
    UINT32_C(0x5edef90e), UINT32_C(0x29d9c998), UINT32_C(0xb0d09822), UINT32_C(0xc7d7a8b4),
    UINT32_C(0x59b33d17), UINT32_C(0x2eb40d81), UINT32_C(0xb7bd5c3b), UINT32_C(0xc0ba6cad),
    UINT32_C(0xedb88320), UINT32_C(0x9abfb3b6), UINT32_C(0x03b6e20c), UINT32_C(0x74b1d29a),
    UINT32_C(0xead54739), UINT32_C(0x9dd277af), UINT32_C(0x04db2615), UINT32_C(0x73dc1683),
    UINT32_C(0xe3630b12), UINT32_C(0x94643b84), UINT32_C(0x0d6d6a3e), UINT32_C(0x7a6a5aa8),
    UINT32_C(0xe40ecf0b), UINT32_C(0x9309ff9d), UINT32_C(0x0a00ae27), UINT32_C(0x7d079eb1),
    UINT32_C(0xf00f9344), UINT32_C(0x8708a3d2), UINT32_C(0x1e01f268), UINT32_C(0x6906c2fe),
    UINT32_C(0xf762575d), UINT32_C(0x806567cb), UINT32_C(0x196c3671), UINT32_C(0x6e6b06e7),
    UINT32_C(0xfed41b76), UINT32_C(0x89d32be0), UINT32_C(0x10da7a5a), UINT32_C(0x67dd4acc),
    UINT32_C(0xf9b9df6f), UINT32_C(0x8ebeeff9), UINT32_C(0x17b7be43), UINT32_C(0x60b08ed5),
    UINT32_C(0xd6d6a3e8), UINT32_C(0xa1d1937e), UINT32_C(0x38d8c2c4), UINT32_C(0x4fdff252),
    UINT32_C(0xd1bb67f1), UINT32_C(0xa6bc5767), UINT32_C(0x3fb506dd), UINT32_C(0x48b2364b),
    UINT32_C(0xd80d2bda), UINT32_C(0xaf0a1b4c), UINT32_C(0x36034af6), UINT32_C(0x41047a60),
    UINT32_C(0xdf60efc3), UINT32_C(0xa867df55), UINT32_C(0x316e8eef), UINT32_C(0x4669be79),
    UINT32_C(0xcb61b38c), UINT32_C(0xbc66831a), UINT32_C(0x256fd2a0), UINT32_C(0x5268e236),
    UINT32_C(0xcc0c7795), UINT32_C(0xbb0b4703), UINT32_C(0x220216b9), UINT32_C(0x5505262f),
    UINT32_C(0xc5ba3bbe), UINT32_C(0xb2bd0b28), UINT32_C(0x2bb45a92), UINT32_C(0x5cb36a04),
    UINT32_C(0xc2d7ffa7), UINT32_C(0xb5d0cf31), UINT32_C(0x2cd99e8b), UINT32_C(0x5bdeae1d),
    UINT32_C(0x9b64c2b0), UINT32_C(0xec63f226), UINT32_C(0x756aa39c), UINT32_C(0x026d930a),
    UINT32_C(0x9c0906a9), UINT32_C(0xeb0e363f), UINT32_C(0x72076785), UINT32_C(0x05005713),
    UINT32_C(0x95bf4a82), UINT32_C(0xe2b87a14), UINT32_C(0x7bb12bae), UINT32_C(0x0cb61b38),
    UINT32_C(0x92d28e9b), UINT32_C(0xe5d5be0d), UINT32_C(0x7cdcefb7), UINT32_C(0x0bdbdf21),
    UINT32_C(0x86d3d2d4), UINT32_C(0xf1d4e242), UINT32_C(0x68ddb3f8), UINT32_C(0x1fda836e),
    UINT32_C(0x81be16cd), UINT32_C(0xf6b9265b), UINT32_C(0x6fb077e1), UINT32_C(0x18b74777),
    UINT32_C(0x88085ae6), UINT32_C(0xff0f6a70), UINT32_C(0x66063bca), UINT32_C(0x11010b5c),
    UINT32_C(0x8f659eff), UINT32_C(0xf862ae69), UINT32_C(0x616bffd3), UINT32_C(0x166ccf45),
    UINT32_C(0xa00ae278), UINT32_C(0xd70dd2ee), UINT32_C(0x4e048354), UINT32_C(0x3903b3c2),
    UINT32_C(0xa7672661), UINT32_C(0xd06016f7), UINT32_C(0x4969474d), UINT32_C(0x3e6e77db),
    UINT32_C(0xaed16a4a), UINT32_C(0xd9d65adc), UINT32_C(0x40df0b66), UINT32_C(0x37d83bf0),
    UINT32_C(0xa9bcae53), UINT32_C(0xdebb9ec5), UINT32_C(0x47b2cf7f), UINT32_C(0x30b5ffe9),
    UINT32_C(0xbdbdf21c), UINT32_C(0xcabac28a), UINT32_C(0x53b39330), UINT32_C(0x24b4a3a6),
    UINT32_C(0xbad03605), UINT32_C(0xcdd70693), UINT32_C(0x54de5729), UINT32_C(0x23d967bf),
    UINT32_C(0xb3667a2e), UINT32_C(0xc4614ab8), UINT32_C(0x5d681b02), UINT32_C(0x2a6f2b94),
    UINT32_C(0xb40bbe37), UINT32_C(0xc30c8ea1), UINT32_C(0x5a05df1b), UINT32_C(0x2d02ef8d),
};
static void crc_init(MoxiInkJournal *j) {
    memcpy(j->crc_slices[0], crc_table, sizeof(crc_table));
    for (unsigned slice = 1; slice < 8; ++slice)
        for (unsigned byte = 0; byte < 256; ++byte) {
            uint32_t crc = j->crc_slices[slice - 1][byte];
            j->crc_slices[slice][byte] = (crc >> 8) ^ crc_table[crc & 255];
        }
}
/* Slicing-by-eight IEEE CRC32, identical to the original bitwise polynomial.
 * Tables belong to a handle: no lazy global initialization or thread races.
 * Explicit little-endian loads also work on unaligned and big-endian hosts. */
static uint32_t crc_update(const MoxiInkJournal *j, uint32_t crc, const unsigned char *p, size_t n) {
    const uint32_t (*t)[256] = j->crc_slices;
    while (n >= 8) {
        uint32_t first = crc ^ u32(p);
        crc = t[7][first & 255] ^ t[6][(first >> 8) & 255] ^
            t[5][(first >> 16) & 255] ^ t[4][first >> 24] ^
            t[3][p[4]] ^ t[2][p[5]] ^ t[1][p[6]] ^ t[0][p[7]];
        p += 8; n -= 8;
    }
    while (n--) crc = (crc >> 8) ^ crc_table[(crc ^ *p++) & 255];
    return crc;
}
static MoxiInkJournalResult io_result(int error) {
    return error == ENOSPC || error == EDQUOT ? MOXI_INK_JOURNAL_NO_SPACE : MOXI_INK_JOURNAL_IO;
}
static int read_at(int fd, void *buffer, size_t count, uint64_t offset) {
    unsigned char *p = buffer;
    while (count) {
        ssize_t n = pread(fd, p, count, (off_t)offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { if (!n) errno = EIO; return 0; }
        p += n; count -= (size_t)n; offset += (uint64_t)n;
    }
    return 1;
}
/* The journal lock excludes cooperating writers. Every batch starts with fresh
 * read-ahead; stamps detect in-call changes and CRC/footer checks validate records. */
static int same_stamp(const struct stat *a, const struct stat *b) {
#if defined(__APPLE__)
    return a->st_size == b->st_size &&
        a->st_mtimespec.tv_sec == b->st_mtimespec.tv_sec &&
        a->st_mtimespec.tv_nsec == b->st_mtimespec.tv_nsec &&
        a->st_ctimespec.tv_sec == b->st_ctimespec.tv_sec &&
        a->st_ctimespec.tv_nsec == b->st_ctimespec.tv_nsec;
#else
    return a->st_size == b->st_size &&
        a->st_mtim.tv_sec == b->st_mtim.tv_sec && a->st_mtim.tv_nsec == b->st_mtim.tv_nsec &&
        a->st_ctim.tv_sec == b->st_ctim.tv_sec && a->st_ctim.tv_nsec == b->st_ctim.tv_nsec;
#endif
}
static int read_begin(MoxiInkJournal *j, struct stat *stamp) {
    if (fstat(j->fd, stamp)) return 0;
    j->cache_bytes = 0;
    j->stamp_valid = 1;
    return 1;
}
static int cached_read(MoxiInkJournal *j, void *buffer, size_t count, uint64_t offset) {
    unsigned char *out = buffer;
    while (count) {
        if (!j->cache_bytes || offset < j->cache_offset ||
            offset - j->cache_offset >= j->cache_bytes) {
            if (offset >= j->info.file_bytes) { errno = EIO; return 0; }
            size_t chunk = j->info.file_bytes - offset < SCAN_BUFFER ?
                (size_t)(j->info.file_bytes - offset) : SCAN_BUFFER;
            if (!read_at(j->fd, j->cache, chunk, offset)) { j->cache_bytes = 0; return 0; }
            j->cache_offset = offset;
            j->cache_bytes = chunk;
        }
        size_t at = (size_t)(offset - j->cache_offset);
        size_t n = j->cache_bytes - at;
        if (n > count) n = count;
        memcpy(out, j->cache + at, n);
        out += n; count -= n; offset += n;
    }
    return 1;
}
static int write_at(MoxiInkJournal *j, const void *buffer, size_t count, uint64_t offset) {
    const unsigned char *p = buffer;
    while (count) {
        size_t request = count;
#ifdef MOXI_INK_JOURNAL_TESTING
        if (j->write_budget == 0) { errno = j->injected_error; return 0; }
        if (j->write_budget > 0 && request > (uint64_t)j->write_budget) request = (size_t)j->write_budget;
#endif
        ssize_t n = pwrite(j->fd, p, request, (off_t)offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { if (!n) errno = EIO; return 0; }
        j->info.bytes_written += (uint64_t)n;
#ifdef MOXI_INK_JOURNAL_TESTING
        if (j->write_budget > 0) j->write_budget -= n;
#endif
        p += n; count -= (size_t)n; offset += (uint64_t)n;
    }
    return 1;
}
static int sync_file(MoxiInkJournal *j) {
#ifdef MOXI_INK_JOURNAL_TESTING
    if (j->fail_sync) { errno = j->injected_error; return 0; }
#endif
    int result;
    do { result = fsync(j->fd); } while (result < 0 && errno == EINTR);
    if (!result) ++j->info.sync_count;
    return result == 0;
}

static MoxiInkJournalResult scan(MoxiInkJournal *j) {
    unsigned char header[RECORD_HEADER], scratch[SCAN_SCRATCH], footer[RECORD_FOOTER];
    uint64_t offset = FILE_HEADER;
    j->info.valid_bytes = offset;
    while (offset < j->info.file_bytes) {
        if (j->info.file_bytes - offset < RECORD_HEADER) {
            j->info.tail = MOXI_INK_JOURNAL_TRUNCATED; break;
        }
        if (!cached_read(j, header, sizeof(header), offset)) return io_result(errno);
        uint32_t bytes = u32(header + 4);
        if (u32(header) != record_magic || u64(header + 8) != j->info.record_count + 1) {
            j->info.tail = MOXI_INK_JOURNAL_CORRUPT; break;
        }
        if (bytes > j->max_record) return MOXI_INK_JOURNAL_TOO_LARGE;
        uint64_t wire_bytes = (uint64_t)RECORD_HEADER + bytes + RECORD_FOOTER;
        if (wire_bytes > j->info.file_bytes - offset) {
            j->info.tail = MOXI_INK_JOURNAL_TRUNCATED; break;
        }
        uint32_t crc = crc_update(j, UINT32_MAX, header, 16);
        uint64_t payload_offset = offset + RECORD_HEADER;
        uint32_t remaining = bytes;
        while (remaining) {
            size_t chunk = remaining < sizeof(scratch) ? remaining : sizeof(scratch);
            if (!cached_read(j, scratch, chunk, payload_offset)) return io_result(errno);
            crc = crc_update(j, crc, scratch, chunk);
            payload_offset += chunk; remaining -= (uint32_t)chunk;
        }
        if (!cached_read(j, footer, sizeof(footer), payload_offset)) return io_result(errno);
        if (~crc != u32(header + 16) || u32(footer) != record_end) {
            j->info.tail = MOXI_INK_JOURNAL_CORRUPT; break;
        }
        offset += wire_bytes;
        j->info.valid_bytes = offset;
        ++j->info.record_count;
    }
    return MOXI_INK_JOURNAL_OK;
}

MoxiInkJournalResult moxi_ink_journal_open(const char *path, uint32_t maximum, MoxiInkJournal **out) {
    if (out) *out = NULL;
    if (!path || !*path || !out || !maximum || maximum > 16u * 1024 * 1024)
        return MOXI_INK_JOURNAL_INVALID;
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return io_result(errno);
    if (flock(fd, LOCK_EX | LOCK_NB) < 0) {
        int error = errno; close(fd); errno = error;
        return error == EWOULDBLOCK || error == EAGAIN ? MOXI_INK_JOURNAL_LOCKED : io_result(error);
    }
    struct stat status;
    if (fstat(fd, &status) < 0) {
        int error = errno; close(fd); errno = error; return io_result(error);
    }
    if (!S_ISREG(status.st_mode) || status.st_size < 0) {
        close(fd); return MOXI_INK_JOURNAL_INVALID;
    }
    MoxiInkJournal *j = calloc(1, sizeof(*j));
    if (!j) { close(fd); return MOXI_INK_JOURNAL_NO_MEMORY; }
    j->fd = fd; j->max_record = maximum; crc_init(j);
    j->info.file_bytes = (uint64_t)status.st_size;
#ifdef MOXI_INK_JOURNAL_TESTING
    j->write_budget = -1; j->injected_error = EIO;
#endif
    MoxiInkJournalResult result = MOXI_INK_JOURNAL_OK;
    if (!status.st_size) {
        j->writer = FRESH_FILE;
        if (!write_at(j, file_header, sizeof(file_header), 0) || !sync_file(j)) result = io_result(errno);
        else j->info.file_bytes = sizeof(file_header);
    } else {
        unsigned char header[FILE_HEADER];
        if (status.st_size < FILE_HEADER) result = MOXI_INK_JOURNAL_BAD_HEADER;
        else if (!read_at(fd, header, sizeof(header), 0)) result = io_result(errno);
        else if (memcmp(header, file_header, sizeof(header))) result = MOXI_INK_JOURNAL_BAD_HEADER;
    }
    if (result == MOXI_INK_JOURNAL_OK) result = scan(j);
    if (result != MOXI_INK_JOURNAL_OK) {
        int error = errno; moxi_ink_journal_close(j); errno = error; return result;
    }
    moxi_ink_journal_rewind(j);
    *out = j;
    return MOXI_INK_JOURNAL_OK;
}

MoxiInkJournalInfo moxi_ink_journal_info(const MoxiInkJournal *j) {
    return j ? j->info : (MoxiInkJournalInfo){0};
}

uint64_t moxi_ink_journal_record_bytes(uint32_t bytes) {
    return (uint64_t)RECORD_HEADER + bytes + RECORD_FOOTER;
}
MoxiInkJournalResult moxi_ink_journal_append(MoxiInkJournal *j, const void *payload, uint32_t bytes) {
    return moxi_ink_journal_append_limited(j, payload, bytes, UINT64_MAX);
}
static MoxiInkJournalResult append_record(MoxiInkJournal *j,
    const void *payload, uint32_t bytes, uint64_t max_file_bytes) {
    if (!j || (!payload && bytes)) return MOXI_INK_JOURNAL_INVALID;
    if (bytes > j->max_record) return MOXI_INK_JOURNAL_TOO_LARGE;
    if (j->info.tail != MOXI_INK_JOURNAL_CLEAN) return MOXI_INK_JOURNAL_RECOVERY_REQUIRED;
    uint64_t wire_bytes = moxi_ink_journal_record_bytes(bytes);
    if (j->info.valid_bytes > max_file_bytes || wire_bytes > max_file_bytes - j->info.valid_bytes)
        return MOXI_INK_JOURNAL_FILE_LIMIT;
    if (j->info.valid_bytes > INT64_MAX - wire_bytes || j->info.record_count == UINT64_MAX)
        return MOXI_INK_JOURNAL_TOO_LARGE;
    unsigned char header[RECORD_HEADER], footer[RECORD_FOOTER];
    put32(header, record_magic); put32(header + 4, bytes);
    put64(header + 8, j->info.record_count + 1);
    uint32_t crc = crc_update(j, UINT32_MAX, header, 16);
    crc = crc_update(j, crc, payload, bytes);
    put32(header + 16, ~crc); put32(footer, record_end);
    uint64_t offset = j->info.valid_bytes;
    if (!write_at(j, header, sizeof(header), offset) ||
        !write_at(j, payload, bytes, offset + RECORD_HEADER) ||
        !write_at(j, footer, sizeof(footer), offset + RECORD_HEADER + bytes) ||
        (j->writer != STAGED_WRITER && !sync_file(j))) {
        int error = errno;
        j->info.tail = MOXI_INK_JOURNAL_UNCERTAIN; j->info.system_error = error;
        struct stat status;
        if (!fstat(j->fd, &status)) j->info.file_bytes = (uint64_t)status.st_size;
        return io_result(error);
    }
    j->info.valid_bytes += wire_bytes;
    j->info.file_bytes = j->info.valid_bytes;
    ++j->info.record_count;
    return MOXI_INK_JOURNAL_OK;
}

MoxiInkJournalResult moxi_ink_journal_append_limited(MoxiInkJournal *j,
    const void *payload, uint32_t bytes, uint64_t max_file_bytes) {
    if (!j || j->writer == SEALED_FILE) return MOXI_INK_JOURNAL_INVALID;
    if (j->writer == STAGED_WRITER) {
        if (!j->stage_error) j->stage_error = MOXI_INK_JOURNAL_INVALID;
        return j->stage_error;
    }
    if (j->writer == FRESH_FILE) j->writer = IMMEDIATE_WRITER;
    return append_record(j, payload, bytes, max_file_bytes);
}

MoxiInkJournalResult moxi_ink_journal_stage_append(MoxiInkJournal *j,
    const void *payload, uint32_t bytes, uint64_t max_file_bytes) {
    if (!j || j->writer == EXISTING_FILE || j->writer == SEALED_FILE)
        return MOXI_INK_JOURNAL_INVALID;
    if (j->stage_error) return j->stage_error;
    if (j->writer == IMMEDIATE_WRITER) return j->stage_error = MOXI_INK_JOURNAL_INVALID;
    j->writer = STAGED_WRITER;
    j->stage_error = append_record(j, payload, bytes, max_file_bytes);
    return j->stage_error;
}

MoxiInkJournalResult moxi_ink_journal_prepare_publication(MoxiInkJournal *j) {
    if (!j || j->writer == EXISTING_FILE || j->writer == SEALED_FILE)
        return MOXI_INK_JOURNAL_INVALID;
    if (j->stage_error) return j->stage_error;
    if (j->info.tail != MOXI_INK_JOURNAL_CLEAN) return MOXI_INK_JOURNAL_RECOVERY_REQUIRED;
    if (j->writer == STAGED_WRITER && !sync_file(j)) {
        j->info.system_error = errno;
        j->info.tail = MOXI_INK_JOURNAL_UNCERTAIN;
        j->stage_error = io_result(j->info.system_error);
        return j->stage_error;
    }
    j->writer = SEALED_FILE;
    return MOXI_INK_JOURNAL_OK;
}

void moxi_ink_journal_rewind(MoxiInkJournal *j) {
    if (j) { j->read_offset = FILE_HEADER; j->read_sequence = 1; j->cache_bytes = 0; j->stamp_valid = 0; }
}

static MoxiInkJournalResult replay_failure(MoxiInkJournal *j, int error) {
    j->info.tail = error ? MOXI_INK_JOURNAL_UNCERTAIN : MOXI_INK_JOURNAL_CORRUPT;
    j->info.system_error = error;
    if (!error) {
        j->info.valid_bytes = j->read_offset;
        j->info.record_count = j->read_sequence - 1;
    }
    return error ? io_result(error) : MOXI_INK_JOURNAL_RECOVERY_REQUIRED;
}

static int record_read_at(MoxiInkJournal *j, void *buffer, size_t bytes,
    uint64_t offset, int buffered) {
    return buffered ? cached_read(j, buffer, bytes, offset) : read_at(j->fd, buffer, bytes, offset);
}
static MoxiInkJournalResult read_record(MoxiInkJournal *j, void *buffer, uint32_t capacity,
    uint32_t *bytes, uint64_t *sequence, int buffered) {
    if (!j || !bytes || !sequence || (!buffer && capacity)) return MOXI_INK_JOURNAL_INVALID;
    *bytes = 0; *sequence = 0;
    if (j->read_offset == j->info.valid_bytes) return MOXI_INK_JOURNAL_EOF;
    unsigned char header[RECORD_HEADER], footer[RECORD_FOOTER];
    if (!record_read_at(j, header, sizeof(header), j->read_offset, buffered)) return replay_failure(j, errno);
    *bytes = u32(header + 4);
    uint64_t wire_bytes = (uint64_t)RECORD_HEADER + *bytes + RECORD_FOOTER;
    if (u32(header) != record_magic || *bytes > j->max_record ||
        wire_bytes > j->info.valid_bytes - j->read_offset || u64(header + 8) != j->read_sequence)
        return replay_failure(j, 0);
    if (*bytes > capacity) return MOXI_INK_JOURNAL_BUFFER_SMALL;
    if (!record_read_at(j, buffer, *bytes, j->read_offset + RECORD_HEADER, buffered) ||
        !record_read_at(j, footer, sizeof(footer), j->read_offset + RECORD_HEADER + *bytes, buffered)) return replay_failure(j, errno);
    uint32_t crc = crc_update(j, UINT32_MAX, header, 16);
    if (~crc_update(j, crc, buffer, *bytes) != u32(header + 16) || u32(footer) != record_end)
        return replay_failure(j, 0);
    *sequence = j->read_sequence++;
    j->read_offset += wire_bytes;
    return MOXI_INK_JOURNAL_OK;
}

static MoxiInkJournalResult read_end(MoxiInkJournal *j, const struct stat *before,
    uint64_t offset, uint64_t sequence, MoxiInkJournalResult result) {
#ifdef MOXI_INK_JOURNAL_TESTING
    if (j->after_read) {
        void (*hook)(void *) = j->after_read;
        j->after_read = NULL;
        hook(j->after_read_context);
    }
#endif
    struct stat after;
    int ok = !fstat(j->fd, &after);
    if (!ok || !same_stamp(before, &after)) {
        int error = ok ? EAGAIN : errno;
        j->cache_bytes = 0;
        j->stamp_valid = 0;
        j->read_offset = offset;
        j->read_sequence = sequence;
        return replay_failure(j, error);
    }
    return result;
}
MoxiInkJournalResult moxi_ink_journal_read(MoxiInkJournal *j, void *buffer, uint32_t capacity,
    uint32_t *bytes, uint64_t *sequence) {
    /* Fresh demand reads retain the original probe/retry and storage-change
     * behavior, independent of filesystem timestamp precision. */
    return read_record(j, buffer, capacity, bytes, sequence, 0);
}
MoxiInkJournalResult moxi_ink_journal_read_batch(MoxiInkJournal *j, void *buffer,
    uint32_t capacity, MoxiInkJournalRecord *records, uint32_t record_capacity,
    uint32_t *count, uint32_t *bytes) {
    if (!j || !count || !bytes || !records || !record_capacity || (!buffer && capacity))
        return MOXI_INK_JOURNAL_INVALID;
    *count = 0; *bytes = 0;
    struct stat before;
    if (!read_begin(j, &before)) return replay_failure(j, errno);
    uint64_t offset = j->read_offset, next = j->read_sequence;
    MoxiInkJournalResult result = MOXI_INK_JOURNAL_OK;
    while (*count < record_capacity) {
        uint32_t size = 0; uint64_t sequence = 0;
        // Read directly into remaining capacity. BUFFER_SMALL never advances,
        // including when the first record needs the isolated giant retry.
        void *destination = buffer ? (unsigned char *)buffer + *bytes : NULL;
        result = read_record(j, destination, capacity - *bytes, &size, &sequence, 1);
        if (result == MOXI_INK_JOURNAL_EOF) {
            if (*count) result = MOXI_INK_JOURNAL_OK;
            break;
        }
        if (result == MOXI_INK_JOURNAL_BUFFER_SMALL) {
            if (*count) result = MOXI_INK_JOURNAL_OK;
            else *bytes = size;
            break;
        }
        if (result != MOXI_INK_JOURNAL_OK) break;
        records[*count] = (MoxiInkJournalRecord){*bytes, size, sequence};
        ++*count; *bytes += size;
    }
    MoxiInkJournalResult checked = read_end(j, &before, offset, next, result);
    if (!j->stamp_valid) { *count = 0; *bytes = 0; }
    return checked;
}

void moxi_ink_journal_close(MoxiInkJournal *j) {
    if (j) { close(j->fd); free(j); }
}

#ifdef MOXI_INK_JOURNAL_TESTING
void moxi_ink_journal_test_after_read(MoxiInkJournal *j, void (*hook)(void *), void *context) {
    if (j) { j->after_read = hook; j->after_read_context = context; }
}
void moxi_ink_journal_test_fault(MoxiInkJournal *j, int64_t budget, int error, int fail_sync) {
    if (j) { j->write_budget = budget; j->injected_error = error; j->fail_sync = fail_sync; }
}
#endif
