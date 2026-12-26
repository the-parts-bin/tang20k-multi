"""Changes to A2600Nano's VHDL (in src/A2600Nano) before it is ported: refsrc/ for GHDL, portsrc/ for vhdl2sv.py.
The shared data bus becomes two and a multiplexer, and what GHDL or GowinSynthesis cannot take is written differently."""
import re,sys
A='src/A2600Nano/src/'
def rd(f): return open(A+f,encoding='latin-1').read().replace('\r','')
def sub(t,a,b,n=1):
    assert t.count(a)>=1,(a,t.count(a)); return t.replace(a,b) if n==0 else t.replace(a,b,n)
R,Po={}, {}
# ---- 6507
t=rd('A6507.vhd')
t=sub(t,"d: inout std_logic_vector(7 downto 0);","din: in std_logic_vector(7 downto 0);\n         dout: out std_logic_vector(7 downto 0);")
t=sub(t,"cpuDi <= d when","cpuDi <= din when"); t=sub(t,"d <= std_logic_vector(cpuDo) when cpuWe = '1' else \"ZZZZZZZZ\";","dout <= std_logic_vector(cpuDo);")
R['A6507']=Po['A6507']=t
# ---- 6532
t=rd('A6532.vhd')
t=sub(t,'d: inout std_logic_vector(7 downto 0) := "ZZZZZZZZ";','din: in std_logic_vector(7 downto 0);\n         dout: out std_logic_vector(7 downto 0);')
t=sub(t,"pa: inout","pa: in"); t=sub(t,"pb: inout","pb: in")
t=sub(t,"        pa(i) <= 'Z';\n        pb(i) <= 'Z';\n","")
t=sub(t,"port map(clk, ram_r, d, ram","port map(clk, ram_r, din, ram")
t=sub(t,"timer <= d - 1","timer <= din - 1")
i=t.index("process(clk, ph2_en, cs, r, rs"); j=t.index("end process;",i)
b=t[i:j]; b=re.sub(r'\bd <= "ZZZZZZZZ"','dout <= "00000000"',b); b=re.sub(r'\bd <= ','dout <= ',b); b=re.sub(r'<= d;','<= din;',b)
R['A6532']=t[:i]+b+t[j:]
def noedge(t):
    a=t.index("    process(pa7, intr_read)"); z=t.index("end process;",a)+len("end process;\n\n"); t=t[:a]+t[z:]
    for l in ("    signal edge_intr_lo: std_logic := '0';\n","    signal edge_intr_hi: std_logic := '0';\n","    signal intr_read: std_logic;\n\n","    intr_read <=  r and rs and a(0) and a(2) and cs;\n","         pa7: in std_logic;\n"): t=sub(t,l,"")
    return sub(t,"    edge_intr <= edge_intr_lo when edge_pol = '0' else edge_intr_hi;","    -- the console wires PA7's edge detector to nothing: it never fires\n    edge_intr <= '0';")
R['A6532']=noedge(R['A6532'])
# port: split the write half off into its own clocked process
k=b.index("            if (clk'event"); wr=b[k:]; m=wr.rindex("        end if;\n"); wr=wr[:m]
c=b[:k]+"        end if;\n    "
wr2="process(clk)\n    begin\n"+re.sub(r'^    ','',wr,flags=re.M).replace("cs = '1' and ph2_en = '1'","r = '0' and cs = '1' and ph2_en = '1'")+"    "
Po['A6532']=t[:i]+c+"end process;\n\n    "+wr2+t[j:]
Po['A6532']=noedge(Po['A6532'])
# ---- TIA
t=rd('TIA/TIA.vhd')
t=sub(t,"d: inout std_logic_vector(7 downto 0);","din: in std_logic_vector(7 downto 0);\n         dout: out std_logic_vector(7 downto 0);\n         bus_d: in std_logic_vector(7 downto 0);")
i=t.index("    process(clk, a, d, r, cs, cx"); j=t.index("end process;",i)
b=t[i:j]; k=b.index("        -- latch the color registers"); q=b.index("        if (clk'event",k)
rdp,lat,ck=b[:k],b[k:q],b[q:]
rdp=re.sub(r'\bd(\([^)]*\))? <= ',r'dout\1 <= ',rdp).replace('"ZZZZZZZZ"','"00000000"').replace("(clk, a, d, r","(clk, a, din, r")
lat=re.sub(r'<= d\(','<= din(',lat); ck=re.sub(r'<= d\b(?=[;(])','<= din',ck).replace("floating_bus <= din;","floating_bus <= bus_d;")
R['TIA']=t[:i]+rdp+lat+ck+t[j:]
Po['TIA']=t[:i]+rdp+"    end process;\n\n    process(all)\n    begin\n"+lat+"    end process;\n\n    process(clk)\n    begin\n"+ck+t[j:]
# paddle: the counter becomes a signal
u=Po['TIA']; a=u.index("entity paddle is"); z=u.index("entity ball is"); pd=u[a:z]
pd=sub(pd,"\t\tvariable cnt: std_logic_vector(7 downto 0);\n",""); pd=sub(pd,"begin\n\tuinp","\tsignal cnt    : std_logic_vector(7 downto 0);\nbegin\n\tuinp"); pd=pd.replace("cnt :=","cnt <=")
pd=re.sub(r"\n\t\t-- return 1 if.*?end if;\n\tend process;","\n\tend process;\n\n\t-- return 1 if counter has \"discharged\"\n\to <= '1' when cnt >= 196 else '0';",pd,flags=re.S)
Po['TIA']=u[:a]+pd+u[z:]
# ---- core: a real multiplexer instead of a shared wire
t=rd('A2601Core.vhd')
t=sub(t,"d: inout std_logic_vector(7 downto 0);","din: in std_logic_vector(7 downto 0);  -- from the cartridge\n\t\tdout: out std_logic_vector(7 downto 0); -- the bus as it stands\n\t\tcart_oe: in std_logic;               -- the cartridge drives the bus")
t=sub(t,"pa: inout","pa: in"); t=sub(t,"pb: inout","pb: in")
t=sub(t,"begin\n","signal cpu_do, riot_do, tia_do, d: std_logic_vector(7 downto 0);\n\nbegin\n\n-- who drives the data bus\nd <= cpu_do when read = '0' else\n     tia_do when tia_cs = '1' else\n     riot_do when riot_cs = '1' else\n     din;\ndout <= d;\n")
t=sub(t,"    d       => d,\n    ad ","    din     => d,\n    dout    => cpu_do,\n    ad ")
t=sub(t,"    d       => d,\n    pa ","    din     => d,\n    dout    => riot_do,\n    pa ")
t=sub(t,"\td          => d,\n","\tdin        => d,\n\tdout       => tia_do,\n\tbus_d      => d,\n")
t=sub(t,"constant riot_pa7: std_logic := '0';\n",""); t=sub(t,"    pa7     => riot_pa7,\n","")
R['A2601Core']=Po['A2601Core']=t
for n,d in (('refsrc',R),('portsrc',Po)):
    for f,t in d.items(): open(f'{n}/{f}.vhd','w').write(t)
# ---- top
t=rd('A2601top.vhd')
t=sub(t,"library std;\nuse std.textio.all;\n\n","")
t=sub(t,"signal cpu_d: std_logic_vector(7 downto 0);","signal cpu_d: std_logic_vector(7 downto 0);  -- the data bus\nsignal cart_d: std_logic_vector(7 downto 0); -- what the cartridge puts on it")
t=sub(t,"\td           => cpu_d,\n","\tdin         => cart_d,\n\tdout        => cpu_d,\n")
i=t.index("process(all)\n\tvariable ampI_v"); j=t.index("end process;",i)
b=t[i:j].replace("cpu_d <= (others => 'Z');",'cart_d <= x"FF";').replace('cpu_d <= "ZZZZZZZZ"','cart_d <= x"FF"').replace("cpu_d <= ","cart_d <= ")
t=t[:i]+b+t[j:]
for n in ("pa","pb"): pass
R['A2601top']=t
Po['A2601top']=t
for n in ('refsrc','portsrc'):
    c=open(n+'/A2601Core.vhd').read(); c=c.replace("\n\t\tcart_oe: in std_logic;               -- the cartridge drives the bus","")
    open(n+'/A2601Core.vhd','w').write(c); open(n+'/A2601top.vhd','w').write(t)
u=open('refsrc/TIA.vhd').read(); open('refsrc/TIA.vhd','w').write(sub(u,"(vsync nand hsync)","(not (vsync and hsync))"))
u=rd('TIA/audio_argh2600.vhd'); u=sub(u,"output : out std_logic","o : out std_logic"); u=sub(u,"output <= w;","o <= w;"); u=u.rstrip()+"\n"
for n in ('refsrc','portsrc'): open(n+'/audio_argh2600.vhd','w').write(u)
