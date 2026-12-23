/* exfat.c on a PC: exfat_find DISK PATH OUT copies a file out of a disk image
 * and prints the result, where the file is, and whether it is in one piece. */
#include <stdio.h>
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
    printf("%d %d %u %u\n", r, e, lba, sectors);
    return 0;
}
