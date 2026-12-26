// cart_type with made-up cartridges: noise of a size, with signatures in it
module tb_types;
    logic        clk = 0, rst = 1, valid = 0;
    logic  [7:0] data, sectors;
    logic [16:0] n = 0;
    wire   [4:0] bss;
    wire         sc, ok;
    cart_type dut (.*);
    always #5 clk = ~clk;

    logic [7:0] f [0:65535];
    int         bad = 0, tests = 0;

    task put(int at, logic [39:0] b, int len);
        for (int i = 0; i < len; i++) f[at + i] = b[8 * (len - 1 - i) +: 8];
    endtask
    task noise();
        for (int i = 0; i < 65536; i++) f[i] = 8'(($urandom() & 32'h3f) | 32'h40);     // (no signature is of such bytes, but for CDF's and CTY's)
        for (int i = 0; i < 65536; i += 4) f[i] = 8'h60;
    endtask
    task superchip();
        for (int b = 0; b < 65536; b += 4096)
            for (int i = 0; i < 128; i++) f[b + i + 128] = f[b + i];
    endtask
    task check(string name, int size, int want, bit want_sc = 0);
        sectors = 8'(size);
        rst = 1; n = 0;
        repeat (3) @(negedge clk);
        rst = 0;
        for (int i = 0; i < size * 512; i++) begin
            n = 17'(i); data = f[i]; valid = 1;
            @(negedge clk);
            valid = 0; n = 17'(i + 1);
            repeat (2) @(negedge clk);
        end
        repeat (4) @(negedge clk);
        tests++;
        if (bss != 5'(want) || sc != want_sc || ok != (want != 31)) begin
            bad++;
            $display("%s: type %0d sc %b, not %0d %b", name, bss, sc, want, want_sc);
        end
        noise();
    endtask

    initial begin
        noise();
        check("2K", 4, 10);
        check("4K", 8, 0);
        check("8K", 16, 1);
        check("12K", 23, 8);
        check("16K", 32, 2);
        check("32K", 64, 6);
        check("64K", 128, 13);
        check("48K", 96, 14);
        check("DPC", 21, 7);
        check("DPC, 10K", 20, 7);
        check("tape", 17, 31);
        superchip(); check("8K SC", 16, 1, 1);
        superchip(); check("16K SC", 32, 2, 1);
        superchip(); check("32K SC", 64, 6, 1);
        superchip(); f[4096 + 130] ^= 1; check("16K, SC in the first bank only", 32, 2);
        put(700, 40'h9DFFF3, 3); check("CV", 4, 9);
        put(700, 40'h9900F4, 3); check("CV 2", 4, 9);
        put(16'h1ff0, 40'h8DE01F, 3); check("E0", 16, 4);
        put(511, 40'hADEDFF, 3); check("E0 2", 16, 4);
        put(511, 40'hADEDFF, 3); check("E0's, 16K", 32, 2);
        put(700, 40'h853F, 2); check("3F once", 16, 1);
        put(700, 40'h853F, 2); put(9, 40'h853F, 2); check("3F", 16, 5);
        put(700, 40'h853F, 2); put(9, 40'h853F, 2); put(5000, 40'h853E, 2); check("3E", 16, 31);
        put(700, 40'h853F, 2); put(9, 40'h853F, 2); check("3F, 32K", 64, 31);
        put(700, 40'h2000D0C6C5, 5); check("FE", 16, 3);
        put(8180, 40'hD0FB2073FE, 5); check("FE 2", 16, 3);
        put(700, 40'h2000D0C6C5, 5); put(9, 40'h8DF91F, 3); put(4000, 40'h8DF91F, 3); check("FE but F8", 16, 1);
        put(700, 40'h2CC00F, 3); check("UA", 16, 11);
        put(700, 40'hA5394C, 3); check("WD", 16, 31);
        put(16380, 40'hADE2FF, 3); check("E7", 32, 12);
        put(700, 40'hADE5FF, 3); check("E7 with 8 KB", 16, 12);
        put(700, 40'h0CE0FF, 3); check("EF", 128, 31);
        put(700, 40'h4450432B, 4); check("DPC+ once", 64, 6);
        put(700, 40'h4450432B, 4); put(709, 40'h4450432B, 4); check("DPC+", 64, 31);
        put(700, 40'h534344464A, 5); check("CDFJ", 64, 31);
        put(700, 40'h4C454E494E, 5); check("CTY", 64, 31);
        $display("%0d cartridges, %0d wrong: %s", tests, bad, bad == 0 ? "pass" : "FAILED");
        if (bad != 0) $fatal;
        $finish;
    end
endmodule
