/* Reads files from an exFAT partition: enough to find a core and the image to
 * go with it. The one thing it writes is a new file of zeros, for a game's
 * saves. Plain C without dependencies: firmware/tests/host
 * runs it on a PC. */
#pragma once
#include <stdint.h>
#include <stdbool.h>

enum {
    XF_ERR_NO_FS = -31,    /* no exFAT partition */
    XF_ERR_NOT_FOUND = -32,
    XF_ERR_DAMAGED = -33,
    XF_ERR_TOO_BIG = -34,
    XF_ERR_FRAGMENTED = -35,
    XF_ERR_NAME = -36,     /* a directory, or not a name at all */
    XF_ERR_DIRTY = -37,    /* not written to: it wasn't unmounted properly */
    XF_ERR_FULL = -38,     /* no room in one piece, or none in the directory */
};

/* Reads count sectors of the card; nonzero is an error, passed on. */
typedef int (*xf_read_t)(uint32_t lba, uint8_t *buf, uint32_t count);

typedef int (*xf_write_t)(uint32_t lba, const uint8_t *buf, uint32_t count);

typedef struct {
    xf_read_t read;
    xf_write_t write;        /* NULL, unless set after xf_mount */
    uint32_t start, sectors; /* the partition */
    uint32_t fat;            /* lba */
    uint32_t heap;           /* lba of cluster 2 */
    uint32_t clusters;
    uint32_t root;
    uint8_t shift;           /* sectors per cluster, log2 */
    uint32_t cached;         /* lba in sec */
    uint8_t sec[512];
} xf_t;

typedef struct {
    uint32_t first; /* cluster */
    uint64_t size;  /* bytes */
    bool dir;
    bool chained;   /* false: contiguous, the FAT says nothing of it */
} xf_file_t;

/* Takes the first exFAT partition of the MBR, or the whole card. */
int xf_mount(xf_t *x, xf_read_t read);

/* "dir/name" from the root, UTF-8. Case matters only outside ASCII. */
int xf_open(xf_t *x, const char *path, xf_file_t *f);

/* Every visible file and directory in the directory path; stops when fn
 * returns nonzero, and returns that. Names longer than XF_NAME_MAX bytes are
 * left out. */
#define XF_NAME_MAX 100
typedef int (*xf_list_t)(void *ctx, const char *name, uint64_t size, bool dir);
int xf_list(xf_t *x, const char *path, xf_list_t fn, void *ctx);

/* The whole file; buf has room for max bytes, whole sectors are written. */
int xf_load(xf_t *x, const xf_file_t *f, uint8_t *buf, uint32_t max);

/* Where a file is on the card, if it is in one piece. */
int xf_extent(xf_t *x, const xf_file_t *f, uint32_t *lba, uint32_t *sectors);

/* The same for one in up to max pieces: how many there are, or an error. */
typedef struct {
    uint32_t lba, sectors;
} xf_piece_t;
int xf_pieces(xf_t *x, const xf_file_t *f, xf_piece_t *p, int max);

/* A new file of size zeros, in one piece, and the directories to it that
 * aren't there. The file must not exist. Directories don't grow: a full one is
 * XF_ERR_FULL. Its directory entry is written last, so if this is cut short,
 * there is no file, and at worst some clusters are lost, with the volume
 * marked as in need of a check. */
int xf_create(xf_t *x, const char *path, uint32_t size);
