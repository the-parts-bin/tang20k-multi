// The GW2AR's SDRAM behind sdram_ctrl.v, clock by clock: what the controller
// has put on its pins at a clock edge goes in; dq_q0 comes out as the IDDRs
// would have it with the boot ROM's usual setting (rd_extra 1), and complaints.
#pragma once
#include <cstdint>
#include <cstdio>
#include <vector>

struct Sdram {
    std::vector<uint32_t> mem = std::vector<uint32_t>(1u << 21);
    int row[4] = {-1, -1, -1, -1};
    long act[4] = {-99, -99, -99, -99}, pre[4] = {-99, -99, -99, -99}, ref = -99, t = 0;
    uint32_t pipe[32] = {};
    bool has[32] = {};
    int wr = 0, rd = 0, wa = 0, ra = 0, wb = 0, rb = 0;
    bool wap = false, rap = false;
    long errors = 0, reads = 0, writes = 0, busy = 0;

    void bad(const char *s) { if (errors++ < 10) printf("sdram: %s at clock %ld\n", s, t); }

    // cmd {cs, ras, cas, we}; returns dq_q0
    uint32_t clock(int cmd, uint32_t a, int ba, uint32_t dq, bool oe, int dqm) {
        t++;
        switch (cmd) {
            case 3:
                if (row[ba] >= 0) bad("ACTIVE, but a row is open");
                if (t - pre[ba] < 2 || t - ref < 6) bad("ACTIVE too soon");
                row[ba] = a;
                act[ba] = t;
                break;
            case 5: case 4:
                if (row[ba] < 0) bad("READ or WRITE without a row");
                if (t - act[ba] < 2) bad("tRCD");
                if (cmd == 5) { rd = 8; ra = a & 255; rb = ba; rap = a >> 10 & 1; }
                else { wr = 8; wa = a & 255; wb = ba; wap = a >> 10 & 1; }
                break;
            case 2:
                for (int i = 0; i < 4; i++) row[i] = -1, pre[i] = t;
                break;
            case 1:
                for (int i = 0; i < 4; i++) if (row[i] >= 0) bad("REFRESH, but a row is open");
                ref = t;
                break;
        }
        busy += rd || wr;
        if (rd) {
            int i = 8 - rd;
            pipe[(t + 5) & 31] = mem[row[rb] << 10 | rb << 8 | (ra & 0xf8) | ((ra + i) & 7)];
            has[(t + 5) & 31] = true;
            reads++;
            if (!--rd && rap) { row[rb] = -1; pre[rb] = t; }
        }
        if (wr) {
            int i = 8 - wr;
            uint32_t &m = mem[row[wb] << 10 | wb << 8 | (wa & 0xf8) | ((wa + i) & 7)];
            if (!oe) bad("WRITE without data");
            for (int b = 0; b < 4; b++)
                if (!(dqm >> b & 1)) m = (m & ~(0xffu << 8 * b)) | (dq & 0xffu << 8 * b);
            writes++;
            if (!--wr && wap) { row[wb] = -1; pre[wb] = t + 2; }
        }
        uint32_t q = has[t & 31] ? pipe[t & 31] : 0xdeadbeef;
        has[t & 31] = false;
        return q;
    }
};
