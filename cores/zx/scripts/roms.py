#!/usr/bin/env python3
"""roms.py cache/boot.rom cache/: the 128's two ROMs as zx_rom.hex, and rom48.sv, which turns
the second of them into the 48's (20 bytes differ, and what the 48 has left empty)."""
import hashlib
import sys

d = open(sys.argv[1], "rb").read()
r = {hashlib.md5(d[i:i + 16384]).hexdigest(): d[i:i + 16384] for i in range(0, len(d), 16384)}
r128 = r["a249565f03b98d004ee7f019570069cd"], r["6e09e5d3c4aef166601669feaaadc01c"]
r48 = r["4c42a2f075212361c3117015b107ff68"]
out = sys.argv[2]
open(out + "/zx_rom.hex", "w").write("".join(f"{b:02x}\n" for b in r128[0] + r128[1]))
A, Z = 0x386E, 0x3CFF
diff = [i for i in range(16384) if r48[i] != r128[1][i] and not A <= i <= Z]
assert len(diff) < 40 and set(r48[A:Z + 1]) == {255}
open(out + "/rom48.sv", "w").write(f"""// Made by scripts/roms.py
module rom48 (input wire clk, input wire [13:0] a, output logic hit, output logic [7:0] d);
    always_ff @(posedge clk) begin
        hit <= 1;
        d <= 8'hff;
        case (a)
{"".join(f"        14'h{i:04x}: d <= 8'h{r48[i]:02x};" + chr(10) for i in diff)}        default: hit <= a >= 14'h{A:04x} && a <= 14'h{Z:04x};
        endcase
    end
endmodule
""")
