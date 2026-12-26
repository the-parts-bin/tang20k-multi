/* exfat.c on a PC: exfat_find DISK PATH OUT copies a file out of a disk image
 * and prints the result, where the file is, and whether it is in one piece;
 * then the pieces, and whether their contents are the file's. */
#include <stdio.h>
#include <string.h>
#include "exfat.h"

static FILE *s_disk;

static int rd(uint32_t lba, uint8_t *buf, uint32_t count)
{
    if (fseek(s_disk, (long)lba * 512, SEEK_SET)) return -16;
    return fread(buf, 512, count, s_disk) == count ? 0 : -16;
}

int main(int argc, char **argv)
{
    static uint8_t buf[400 * 1024];
    static xf_t x;
    xf_file_t f = { 0 };
    uint32_t lba = 0, sectors = 0;
    if (argc != 4 || !(s_disk = fopen(argv[1], "rb"))) return 2;
    int r = xf_mount(&x, rd);
    if (!r) r = xf_open(&x, argv[2], &f);
    int e = r ? r : xf_extent(&x, &f, &lba, &sectors);
    if (!r) r = xf_load(&x, &f, buf, sizeof(buf));
    if (!r) {
        FILE *o = fopen(argv[3], "wb");
        fwrite(buf, 1, f.size, o);
        fclose(o);
    }
    static xf_piece_t p[400];
    static uint8_t again[400 * 1024];
    int n = r ? r : xf_pieces(&x, &f, p, 400);
    uint32_t at = 0;
    for (int i = 0; i < n; i++) {
        if (at + p[i].sectors * 512 > sizeof(again) || rd(p[i].lba, again + at, p[i].sectors)) return 3;
        at += p[i].sectors * 512;
    }
    int same = n > 0 && at == (f.size + 511) / 512 * 512 && !memcmp(again, buf, f.size);
    int few = n > 1 ? xf_pieces(&x, &f, p, n - 1) : XF_ERR_FRAGMENTED;
    printf("%d %d %u %u %d %d\n", r, e, lba, sectors, n, same && few == XF_ERR_FRAGMENTED);
    return 0;
}
