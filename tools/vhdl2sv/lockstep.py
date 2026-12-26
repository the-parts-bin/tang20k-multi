#!/usr/bin/env python3
"""lockstep.py ENTITY OUTDIR SVDIR "sv files" REF.v clk [name=expr...]  : builds and runs a lockstep comparison of the port with the GHDL netlist.
 extra: 'hold:NAME=p' input NAME changes with probability 1/p per clock (default 1); 'tie:NAME=v'; 'skip:NAME'; 'low:NAME=p' input is 0 for 1/p clocks; 'high:NAME=p'; 'gen:NAME=v' parameter; 'n=cycles'"""
import sys, re, subprocess, os
ent, od, svd, svs, ref, clk = sys.argv[1:7]; ex = sys.argv[7:]
os.makedirs(od, exist_ok=True); od = os.path.abspath(od)
opt = {'hold': {}, 'tie': {}, 'low': {}, 'high': {}, 'skip': {}, 'gen': {}}; N = 2000000
for x in ex:
    if x.startswith('n='): N = int(x[2:]); continue
    k, r = x.split(':', 1); n, _, v = r.partition('='); opt[k][n if k == 'gen' else n.lower()] = v
r = open(ref).read(); mods = re.findall(r'^module\s+(\\?\S+)', r, re.M)
top = next(m for m in mods if m.lower() == ent.lower()) if any(m.lower() == ent.lower() for m in mods) else mods[-1]
r = re.sub(r'^module (\\?)(\S+)', r'module \1ref_\2', r, flags=re.M)
for m in set(mods): r = re.sub(r'^(  )' + re.escape(m) + r'( \S+ \()', lambda q: q[1] + ('\\ref_' + m[1:] if m[0] == '\\' else 'ref_' + m) + q[2], r, flags=re.M)
open(od + '/ref.v', 'w').write('`begin_keywords "1364-2005"\n' + r + '\n`end_keywords\n')
m = re.search(r'^module \\?ref_' + re.escape(top.lstrip('\\')) + r'\s*\((.*?)\);', r, re.M | re.S)
ports = re.findall(r'(input|output)\s+(?:wire|reg)?\s*(?:signed\s*)?(\[[^\]]*\])?\s*(\\?\S+?)\s*(?:,|$)', m[1])
sv = '\n'.join(open(os.path.join(svd, f)).read() for f in svs.split()); mm = re.search(r'\bmodule\s+' + ent + r'\b(.*?)\n\);', sv, re.S | re.I)
real = {'\\'+q.lower()[:-1] if q.endswith('_') else q.lower(): q for q in re.findall(r'(\w+)(?:\s*\[[^\]]*\])*,?\s*(?://.*)?$', mm[1], re.M)}
real.update({k[1:]: v for k, v in real.items() if k[0] == '\\'})
rn = re.search(r'\bmodule\s+(' + ent + r')\b', sv, re.I)[1]
def w(b):
    if not b: return 1
    a, c = b.strip('[]').split(':'); return abs(int(a)-int(c))+1
ins = [(n, w(b)) for d, b, n in ports if d == 'input' and n.lower() != clk.lower()]
outs = [(n, w(b)) for d, b, n in ports if d == 'output']
L = lambda n: n.lstrip('\\')
known = [(n, wd) for n, wd in outs if n.lower() in real and n.lower() not in opt['skip']]
print('not compared:', [n for n, _ in outs if (n, _) not in known])
t = f"module tb(input logic {clk}" + ''.join(f", input logic [{b-1}:0] i_{L(n)}" for n, b in ins) + ", output logic bad);\n"
for n, b in known: t += f"logic [{b-1}:0] a_{L(n)}, b_{L(n)};\n"
rc = next(n for d, b, n in ports if n.lower() == clk.lower())
pr = ', '.join(f'.{real.get(k,k)}({v})' for k, v in opt['gen'].items())
t += f"{rn} {'#('+pr+') ' if pr else ''}dut(.{real[clk.lower()]}({clk})" + ''.join(f", .{real[n.lower()]}(i_{L(n)})" for n, b in ins if n.lower() in real) + ''.join(f", .{real[n.lower()]}(a_{L(n)})" for n, b in known) + ");\n"
t += f"\\ref_{top.lstrip(chr(92))} gold(.{rc}({clk})" + ''.join(f", .{n} (i_{L(n)})" for n, b in ins) + ''.join(f", .\\{L(n)} (b_{L(n)})" for n, b in known) + ");\n"
t += "always_comb begin bad = 0;" + ''.join(f" if (a_{L(n)} !== b_{L(n)}) bad = 1;" for n, b in known) + " end\nint cnt = 0;\n"
t += f"always @(negedge {clk}) if (bad && cnt < 6) begin cnt <= cnt + 1; $display(\"%0t bad\", $time);" + ''.join(f" if (a_{L(n)} !== b_{L(n)}) $display(\"   {L(n)}: port %h original %h\", a_{L(n)}, b_{L(n)});" for n, b in known) + " end\nendmodule\n"
t = t.replace('endmodule\n', ''.join(f"logic [{b-1}:0] o_{L(n)}, m_{L(n)} = 0;\nalways @(negedge {clk}) begin o_{L(n)} <= b_{L(n)}; if ($time > 40) m_{L(n)} <= m_{L(n)} | (o_{L(n)} ^ b_{L(n)}); end\n" for n, b in known) + 'final begin' + ''.join(f' if (~&m_{L(n)}) $display("still {L(n)}: %b", ~m_{L(n)});' for n, b in known) + ' end\nendmodule\n')
open(od + '/tb.sv', 'w').write(t)
c = '#include "Vtb.h"\n#include <random>\n#include <cstdio>\nint main(int c,char**v){Verilated::commandArgs(c,v);auto*x=new VerilatedContext;Vtb t{x};std::mt19937_64 r(%s);long bad=0;\n' % 'c>1?atoi(v[1]):1'
for n, b in ins:
    nl = n.lower()
    if nl in opt['tie']: c += f"t.i_{L(n)}={opt['tie'][nl]};\n"
c += f"for(long k=0;k<{N};k++){{t.{clk}=0;x->timeInc(1);\n"
for n, b in ins:
    nl = n.lower()
    if nl in opt['tie']: continue
    if nl in opt['low']: c += f"t.i_{L(n)}=k>20&&r()%{opt['low'][nl]}!=0;\n"; continue
    if nl in opt['high']: c += f"t.i_{L(n)}=k<20||r()%{opt['high'][nl]}==0;\n"; continue
    p = opt['hold'].get(nl)
    if b <= 64: s = f"t.i_{L(n)}=r(){'&'+hex((1<<b)-1)+'ull' if b < 64 else ''};"
    else: s = f"for(int q=0;q<{(b+31)//32};q++)t.i_{L(n)}[q]=r();" + (f"t.i_{L(n)}[{b//32}]&={hex((1<<(b%32))-1)};" if b % 32 else '')
    c += (f"if(r()%{p}==0){{{s}}}\n" if p else s + '\n')
c += f"t.eval();if(k>4)bad+=t.bad;x->timeInc(1);t.{clk}=1;t.eval();if(k>4)bad+=t.bad;if(bad>50)break;}}t.final();printf(\"{ent}: %ld mismatches\\n\",bad);return bad!=0;}}\n"
open(od + '/tb.cpp', 'w').write(c)
cmd = ['verilator', '--cc', '--exe', '--build', '-j', '4', '-O3', '--x-assign', '0', '--x-initial', '0', '-Wno-fatal', '-Wno-lint', '-Wno-style', '-Wno-MULTIDRIVEN', '-Wno-UNOPTFLAT', '-Wno-LATCH', '--top-module', 'tb', '--Mdir', od + '/obj', '-MAKEFLAGS', 'OPT_FAST=-O1', od + '/tb.sv'] + [os.path.join(svd, f) for f in svs.split()] + [od + '/ref.v', od + '/tb.cpp']
p = subprocess.run(cmd, capture_output=True, text=True)
if p.returncode: print('\n'.join(l for l in (p.stderr + p.stdout).split('\n') if 'rror' in l)[:3000]); sys.exit(1)
if os.environ.get('LINT'): print(p.stderr[:3000])
outs = [p.communicate()[0][:2500] for p in [subprocess.Popen([od+"/obj/Vtb",str(q)],stdout=subprocess.PIPE,text=True) for q in range(1,1+int(os.environ.get("SEEDS","1")))]]
seen = {}
for o in outs:
    for l in o.split("\n"): seen[l] = seen.get(l, 0) + 1
still = lambda l: l.startswith("still")
for l, n in seen.items():
    if l and (not still(l) or n == len(outs)): print(f"{l}" + (f"   x{n}" if n > 1 and not still(l) else ""))
