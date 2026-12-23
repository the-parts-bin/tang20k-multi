/* menu_ui.c on a PC: menu DISK KEY... shows the screen after the keys (names
 * as tang20k_ops.py key's; "=" shows it in between) and what is launched. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "menu_ui.h"

static FILE *s_disk;
static xf_t s_x;
static uint8_t s_cell[30][80], s_col[30][80];
static uint8_t s_list[64 * 104];
static int s_error;

static int rd(uint32_t lba, uint8_t *buf, uint32_t count)
{
    if (fseek(s_disk, (long)lba * 512, SEEK_SET)) return -16;
    return fread(buf, 512, count, s_disk) == count ? 0 : -16;
}

int menu_card_open(xf_t **x) { *x = &s_x; return xf_mount(&s_x, rd); }
void menu_card_close(void) {}

void menu_launch(const char *core, const char *image)
{
    printf("LAUNCH [%s] [%s]\n", core, image);
    memset(s_list, 0xee, sizeof(s_list)); /* the core's file goes there */
    s_error = -22;
}

/* cores/ui/rtl/term.sv */
void menu_send(const uint8_t *d, uint32_t n)
{
    static int want, colours, row, cur, col = 7;
    for (; n--; d++) {
        if (want) {
            want--;
            if (colours) col = *d;
            else if (want) row = *d;
            else cur = row * 80 + *d;
        } else if (*d >= 0x20) {
            if (cur >= 2400) { printf("OUTSIDE\n"); exit(1); }
            s_cell[cur / 80][cur % 80] = *d;
            s_col[cur / 80][cur % 80] = col;
            cur++;
        } else if (*d == 1) { want = 2; colours = 0; }
        else if (*d == 2) { want = 1; colours = 1; }
    }
}

static void show(void)
{
    for (int r = 0; r < 30; r++) {
        for (int c = 0; c < 80; c++) {
            int g = s_cell[r][c], sel = s_col[r][c] == 0x2f, was = c && s_col[r][c - 1] == 0x2f;
            if (!g) { printf("UNWRITTEN %d %d\n", r, c); exit(1); }
            putchar(sel && !was ? '>' : g == 0x81 ? '-' : g == 0x8a ? '^' : g == 0x8b ? 'v' : g >= 0x80 ? '#' : g);
        }
        putchar('\n');
    }
}

int main(int argc, char **argv)
{
    static const char *names[] = { "up", "down", "pgup", "pgdn", "home", "end", "enter", "esc", "f5", "next" };
    s_disk = fopen(argv[1], "rb");
    ui_start(s_list, sizeof(s_list), 0);
    for (int i = 2; i < argc; i++) {
        int k = argv[i][0];
        if (!strcmp(argv[i], "=")) { show(); continue; }
        for (int j = 0; j < 10; j++) if (!strcmp(argv[i], names[j])) k = j + 1;
        ui_key(k);
        if (s_error) { int e = s_error; s_error = 0; ui_start(s_list, sizeof(s_list), e); }
    }
    show();
    return 0;
}
