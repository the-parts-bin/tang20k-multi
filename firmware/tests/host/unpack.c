/* core_image.c on a PC: unpack CORE.t20 OUT BASE SECTORS SAVE writes the bytes the
 * FPGA would get and prints the checksum for it. */
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include "core_image.h"

static int put(void *ctx, uint8_t *d, uint32_t n) { return fwrite(d, 1, n, ctx) != n; }

_Static_assert(offsetof(core_hdr_t, clock1) == 868 && offsetof(core_hdr_t, clock0) == 872 && offsetof(core_hdr_t, save_patch) == 1024, "core_hdr_t");

int main(int argc, char **argv)
{
    static uint8_t buf[1 << 20] __attribute__((aligned(4)));
    FILE *f = fopen(argv[1], "rb");
    if (argc != 6 || !f) return 2;
    uint32_t len = fread(buf, 1, sizeof(buf), f);
    uint64_t p = core_params(strtoul(argv[3], 0, 0), strtoul(argv[4], 0, 0));
    uint32_t save = strtoul(argv[5], 0, 0);
    int r = core_check(buf, len);
    if (!r) r = core_unpack(buf, 0, 0, NULL, NULL);
    FILE *o = fopen(argv[2], "wb");
    if (!r) r = core_unpack(buf, p, save, put, o);
    fclose(o);
    printf("%d %08x\n", r, r ? 0 : core_checksum(buf, p, save));
    return r != 0;
}
