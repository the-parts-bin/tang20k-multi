/* xf_create on a PC: exfat_make DISK CUT SIZE PATH... makes the files in a
 * disk image and prints each result. After CUT writes the "power" is off. */
#include <stdio.h>
#include <stdlib.h>
#include "exfat.h"

static FILE *s_disk;
static long s_left;

static int rd(uint32_t lba, uint8_t *buf, uint32_t count)
{
    if (fseek(s_disk, (long)lba * 512, SEEK_SET)) return -16;
    return fread(buf, 512, count, s_disk) == count ? 0 : -16;
}

static int wr(uint32_t lba, const uint8_t *buf, uint32_t count)
{
    if (s_left-- <= 0) return -17;
    fseek(s_disk, 0, SEEK_END);
    if (((long)lba + count) * 512 > ftell(s_disk)) return -18;
    fseek(s_disk, (long)lba * 512, SEEK_SET);
    return fwrite(buf, 512, count, s_disk) == count ? 0 : -16;
}

int main(int argc, char **argv)
{
    static xf_t x;
    if (argc < 5 || !(s_disk = fopen(argv[1], "r+b"))) return 2;
    s_left = atol(argv[2]);
    for (int i = 4; i < argc; i++) {
        int r = xf_mount(&x, rd);
        x.write = wr;
        if (!r) r = xf_create(&x, argv[i], atoi(argv[3]));
        printf("%d ", r);
    }
    printf("\n%ld\n", atol(argv[2]) - s_left);
    return fclose(s_disk);
}
