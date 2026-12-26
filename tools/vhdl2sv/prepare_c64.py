"""prepare_c64.py C64NANO/src: changes to the VIC-II's VHDL before it is ported, portsrc/ for
vhdl2sv.py. The sprites' X is two registers (GowinSynthesis loses writes to parts of an array's
element), the row of characters a loop's, and the VIA's blocks are dissolved."""
import re
import sys
t = open(sys.argv[1] + "/video_vicII_656x.vhd", encoding="latin-1").read().replace("\r", "")
def sub(a, b, n=1):
    global t
    assert t.count(a) == n, (a, t.count(a))
    t = t.replace(a, b)
sub("signal MX : MXdef; -- Sprite X", "signal MXL : MYdef; -- Sprite X\n\tsignal MXH : unsigned(7 downto 0);")
sub("\ttype MXdef is array(0 to 7) of unsigned(8 downto 0);\n", "")
sub("rasterXDelay = MX(i)", "rasterXDelay = MXH(i) & MXL(i)")
t = re.sub(r"MX\((\d)\)\(7 downto 0\)", r"MXL(\1)", t)
t = re.sub(r"MX\((\d)\)\(8\)", r"MXH(\1)", t)
t = re.sub(r"MX\((\d)\) <= \(others => '0'\);", r"MXL(\1) <= (others => '0'); MXH(\1) <= '0';", t)
assert not re.search(r"\bMX\(", t)
sub("charStore <= charStore(37 downto 0) & nextChar;",
    "for i in 38 downto 1 loop\n\t\t\t\t\tcharStore(i) <= charStore(i-1);\n\t\t\t\tend loop;\n\t\t\t\tcharStore(0) <= nextChar;")
sub("""		rasterBlank := 300;
		if (mode6567old or mode6567R8) = '1' then
			rasterBlank := 12;
		end if;
		if rising_edge(clk) then
""", """		if rising_edge(clk) then
			rasterBlank := 300;
			if (mode6567old or mode6567R8) = '1' then
				rasterBlank := 12;
			end if;
""")
open("portsrc/video_vicII_656x.vhd", "w").write(t)

t = open(sys.argv[1] + "/c1541/via6522.vhd", encoding="latin-1").read().replace("\r", "")
i = t.index("ser: block")              # (its own cb2_c)
t = t[:i] + re.sub(r"\bcb2_c\b", "ser_cb2_c", t[i:])
moved = []
def block(m):
    moved.append(m[2])
    return ""
t = re.sub(r"^    (\w+): block\n(.*?)^    begin\n", block, t, flags=re.S | re.M)
t = re.sub(r"^    end block \w+;\n", "", t, flags=re.M)
i = t.index("\nbegin\n")
t = t[:i] + "\n" + "".join(moved) + t[i:]
t = re.sub(r"(signal irq_events\s*:[^;]*?)\s*:=[^;]*;", r"\1;", t)      # (Gowin: assigned twice)
open("portsrc/via6522.vhd", "w").write(t)
