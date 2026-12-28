#!/usr/bin/env python3
"""netcheck.py MODULE FILE.sv [CLOCKS [SEED]] [NAME=EXPR ...]: what Gowin's synthesis, place and route made of a
module, against its source: both get the same random inputs, all outputs are compared in each clock.
They can differ: with V1.9.11.03, arrays of which parts of an element are written (x[i][7:0] <= ...) and
that are written in another place, too, lost one of the two in cores/msx (not each such array does:
the PC/XT's write queue is right). Two arrays instead of one are safe.

In the first half there may be some, from registers that have no value before something is written
to them; the second half counts.

"Active region did not converge" from Verilator is a finding, too: the netlist has a loop without a
register. In cores/pce a sum over several clocks went into the DSP block of its multiplier without the
block's output register, and on the board channels of the sound were missing. syn_preserve on the
product's register keeps the two apart.

The module needs an input clk; rst, if there is one, is high at first and seldom after that. NAME=EXPR
gives an input another value than any (Verilog; cyc is the clock's number, $urandom at random).
Needs the Gowin IDE (tools/gw_sh.sh) and Verilator; works in build/netcheck/MODULE."""
import os
import re
import subprocess
import sys

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.dirname(os.path.dirname(here))
args = [a for a in sys.argv[1:] if "=" not in a]
exprs = dict(a.split("=", 1) for a in sys.argv[1:] if "=" in a)
mod, src = args[0], os.path.abspath(args[1])
clocks = int(args[2]) if len(args) > 2 else 200000
seed = args[3] if len(args) > 3 else "1"
gowin = os.environ.get("GOWIN_HOME", os.path.expanduser("~/gowin/IDE"))
work = f"{root}/build/netcheck/{mod}"
os.makedirs(work, exist_ok=True)
os.chdir(work)

text = open(src).read()
# (the same FPGA in a package with more pins)
open("b.tcl", "w").write(f"""set_device GW2A-LV18PG256C8/I7 -name GW2A-18C
add_file {src}
set_option -top_module {mod}
set_option -output_base_name net
set_option -verilog_std sysv2017
set_option -rw_check_on_ram 1
set_option -gen_verilog_sim_netlist 1
run all
""")
if os.path.exists("impl/pnr/net.vo"):
    os.remove("impl/pnr/net.vo")
with open("log", "w") as f:
    subprocess.run([f"{root}/tools/gw_sh.sh", "b.tcl"], stdout=f, stderr=f)
if not os.path.exists("impl/pnr/net.vo"):
    sys.exit(f"{mod}: no netlist, see {work}/log")
open("src.sv", "w").write(re.sub(rf"\bmodule\s+{mod}\b", f"module {mod}_src", text))

net = re.sub(r"\n\s*", " ", open("impl/pnr/net.vo").read())
body = re.search(rf"\bmodule {mod} ?\((.*?)\);(.*?)\bendmodule", net, re.S)[2]
ports = []
for d, w, names in re.findall(r"\b(input|output) (\[\d+:\d+\] ?)?([\w, ]+);", body):
    ports += [(d, w.strip(), n.strip()) for n in names.split(",")]
ins = [(w, n) for d, w, n in ports if d == "input" and n not in ("clk", "rst")]
outs = [(w, n) for d, w, n in ports if d == "output"]
rst = any(n == "rst" for _, _, n in ports)
if unknown := set(exprs) - {n for _, n in ins} - {"rst"}:
    sys.exit(f"{mod}: no input {', '.join(unknown)}")
conn = lambda k: ", ".join([".clk(clk)"] + [".rst(rst)"] * rst + [f".{n}({n})" for _, n in ins] + [f".{n}({n}_{k})" for _, n in outs])
nl = "\n"
open("t.sv", "w").write(f"""`timescale 1ns/1ps
module t;
    reg clk = 0, rst = 1;
    integer cyc = 0, bad = 0, late = 0, s;
    always #20 clk = !clk;
{nl.join(f"    reg {w} {n} = 0;" for w, n in ins)}
{nl.join(f"    wire {w} {n}_a, {n}_b;" for w, n in outs)}
    {mod}_src ref_i ({conn("a")});
    {mod} net_i ({conn("b")});
    initial begin s = {seed}; void'($urandom(s)); end
    always @(posedge clk) begin
        #3;
        cyc = cyc + 1;
        rst = {exprs.pop('rst', 'cyc < 20 || cyc % 7919 < 3')};
{nl.join(f"        {n} = {exprs.get(n, '$urandom')};" for _, n in ins)}
    end
    always @(negedge clk) if (cyc > 25) begin
{nl.join(f'''        if ({n}_a !== {n}_b) begin
            if (cyc > {clocks} / 2) late = late + 1;
            if (late > 0 && late < 10) $display("clock %0d: {n} is %h, the netlist's %h", cyc, {n}_a, {n}_b);
            bad = bad + 1;
        end''' for _, n in outs)}
        if (cyc >= {clocks}) begin
            $display("{mod}: %0d clocks, %0d differences, %0d of them in the second half", cyc, bad, late);
            $finish;
        end
    end
endmodule
""")
# Gowin's models of the primitives that are there, without the global reset, which Verilator can't have
lib = open(f"{gowin}/simlib/gw2a/prim_sim.v", errors="replace").read()
prims = dict((m[2], m[1]) for m in re.finditer(r"^(module (\w+)\b.*?^endmodule)", lib, re.S | re.M))
used, todo = set(), [net]
while todo:
    new = {w for w in re.findall(r"^\s*([A-Za-z]\w+)\s+(?:#|\\?\S+\s*\()", todo.pop().replace(";", ";\n"), re.M) if w in prims} - used
    used |= new
    todo += [prims[w] for w in new]
models = "".join(prims[w] + "\n" for w in sorted(used - {"GSR"}))
models = re.sub(r"always @\((?:gsrt|GSR\.GSRO)\)\s*begin.*?deassign.*?\nend\n", "", models, flags=re.S).replace("GSR.GSRO", "1'b1")
open("prims.v", "w").write("module GSR (input GSRI);\nendmodule\n"
    "module mux2 (output O, input I0, I1, S); assign O = S ? I1 : I0; endmodule\n" + models)
r = subprocess.run(["verilator", "--binary", "--timing", "-j", "4", "-O3", "--x-assign", "0", "--x-initial", "0", "-Wno-fatal", "-Wno-lint",
                    "-Wno-style", "-Wno-MULTIDRIVEN", "--top-module", "t", "-o", "t", "t.sv", "src.sv", "impl/pnr/net.vo", "prims.v"],
                   capture_output=True, text=True)
if r.returncode:
    sys.exit(f"{mod}: " + "\n".join(l for l in r.stderr.split("\n") if "rror" in l)[:1500])
out = subprocess.run(["obj_dir/t"], capture_output=True, text=True).stdout
out = "\n".join(l for l in out.split("\n") if not l.startswith("- "))
print(out.strip())
sys.exit(" 0 of them" not in out)
