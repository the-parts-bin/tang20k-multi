// The drive alone, with a .d64, and what the KERNAL does on the serial bus: opens
// +name=NAME on channel +ch=N, reads it to the end (in +stop=N at a time) and writes the bytes to
// +out=FILE.
`timescale 1ns/1ps
`default_nettype none

module drive_tb;
    logic        clk = 0, rst = 1;
    always #15.86 clk = !clk;

    logic        atn = 1, c = 1, d = 1;         // the computer's side; 1: let go
    wire         dc, dd, present, req;
    wire  [17:0] a;
    logic  [7:0] disk [0:200000];
    logic  [7:0] q;
    logic  [3:0] wait_n = 0;
    logic        done = 0;
    wire         clk_l = c && dc, data_l = d && dd;
    always_ff @(posedge clk) begin
        done <= 0;
        if (req && !done) begin
            wait_n <= wait_n + 1'b1;
            if (wait_n == '1) begin
                done <= 1;
                q <= disk[a];
            end
        end
    end
    drive dut (.clk(clk), .rst(rst), .disk(1'b1), .id1(8'h49), .id2(8'h44), .atn(atn), .sclk(clk_l), .sdata(data_l),
               .sclk_out(dc), .sdata_out(dd), .present(present), .req(req), .a(a), .q(q), .done(done));

    task automatic us(input int n); repeat (n) #1000; endtask
    task automatic fail(input string s); $display("FAILED: %s at %0.3f ms", s, $realtime / 1e6); $finish; endtask

    logic        eoi, lost;
    task automatic send(input logic [7:0] b, input logic is_last);
        int t;
        c = 1;
        us(5);
        t = 0;
        while (!data_l) begin us(5); if (++t > 400000) fail("nobody listens"); end
        if (is_last) begin
            t = 0;
            while (data_l) begin us(5); if (++t > 200) fail("no answer to EOI"); end
            t = 0;
            while (!data_l) begin us(5); if (++t > 200) fail("EOI's answer stays"); end
        end
        us(40);
        c = 0;
        for (int i = 0; i < 8; i++) begin
            us(25);
            d = b[i];
            us(20);
            c = 1;
            us(20);
            c = 0;
            d = 1;
        end
        t = 0;
        while (data_l) begin us(5); if (++t > 200) fail("byte not taken"); end
        us(100);
    endtask
    task automatic attention();
        atn = 0;
        c = 0;
        d = 1;
        us(1000);
        if (data_l) fail("device not present");
    endtask
    task automatic get(output logic [7:0] b);
        int t;
        eoi = 0;
        lost = 0;
        while (!clk_l) begin us(5); end
        d = 1;
        t = 0;
        while (clk_l) begin
            us(1);
            if (++t > 256) begin
                if (eoi) begin lost = 1; return; end
                eoi = 1;
                d = 0;
                us(80);
                d = 1;
                t = 0;
            end
        end
        for (int i = 0; i < 8; i++) begin
            while (!clk_l) us(8);
            b[i] = data_l;
            while (clk_l) us(8);
        end
        d = 0;
    endtask

    string       name, img, out;
    int          f, ch, n, stop, k, turn;
    logic  [7:0] b;
    initial begin
        if (!$value$plusargs("name=%s", name) || !$value$plusargs("disk=%s", img) || !$value$plusargs("out=%s", out)) $finish;
        if (!$value$plusargs("ch=%d", ch)) ch = 0;
        if (!$value$plusargs("stop=%d", stop)) stop = 1 << 30;
        f = $fopen(img, "rb");
        void'($fread(disk, f));
        f = $fopen(out, "wb");
        us(10);
        rst = 0;
        us(20000);
        if (!present) fail("no ROM");
        attention();
        send(8'h28, 0);
        send(8'hf0 | 8'(ch), 0);
        us(20);
        atn = 1;
        for (int i = 0; i < name.len(); i++)
            send(name[i], i == name.len() - 1);
        attention();
        send(8'h3f, 0);
        atn = 1;
        us(20);
        c = 1;
        us(500);
        n = 0;
        eoi = 0;
        lost = 0;
        while (!eoi && !lost) begin
            attention();
            send(8'h48, 0);
            send(8'h60 | 8'(ch), 0);
            d = 0;
            atn = 1;
            c = 1;
            us(5);
            turn = 0;
            while (clk_l) begin us(5); if (++turn > 2000) fail("no turnaround"); end
            for (k = 0; k < stop && !eoi && !lost; k++) begin
                get(b);
                if (!lost) begin
                    $fwrite(f, "%c", b);
                    n++;
                end
            end
            us(60);
            attention();
            send(8'h5f, 0);
            atn = 1;
            us(20);
            c = 1;
            d = 1;
            us(200);
        end
        $fclose(f);
        $display("%s: %0d bytes%s in %0.0f ms, half track %0d", name, n, lost ? ", then none" : "", $realtime / 1e6, dut.half);
        $finish;
    end
`ifdef TRACE
    // What was read last, and after decode()
    initial forever begin
        #9_000_000;
        $write("%0.0f ms, pc %04x, half %0d, sector %0d, part %0d, raw", $realtime / 1e6, dut.ca[15:0], dut.half, dut.sector, dut.part);
        for (int i = 0; i < 10; i++) $write(" %02x", dut.ram[16'h200 + i]);
        $write(", sec");
        for (int i = 0; i < 8; i++) $write(" %02x", dut.ram[16'h345 + i]);
        $write("\n");
    end
`endif
endmodule

`default_nettype wire
