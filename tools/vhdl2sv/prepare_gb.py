"""Changes to Open Pocket GBC's VHDL (directory: the argument) before vhdl2sv.py: portsrc/. T80's adder without a procedure, a named type for the DAC."""
import re,sys
G=sys.argv[1]+'/'
t=open(G+'T80/T80_ALU.vhd',encoding='latin-1').read().replace('\r','')
a=t.index("\tprocedure AddSub("); z=t.index("\t-- AddSub variables"); t=t[:a]+t[z:]
t=t.replace("\tsignal BitMask  ","""	-- the adder in three pieces, for the carries out of bits 3 and 6; the lowest bit of each is the carry in
	signal B_i                     : std_logic_vector(7 downto 0);
	signal Sum3                    : unsigned(5 downto 0);
	signal Sum6                    : unsigned(4 downto 0);
	signal Sum7                    : unsigned(2 downto 0);

	signal BitMask  """,1)
a=t.index("\tAddSub("); z=t.index("\n\n",a)
t=t[:a]+"""	B_i <= not BusB when ALU_Op(1) = '1' else BusB;
	Sum3 <= unsigned("0" & BusA(3 downto 0) & (ALU_Op(1) xor (UseCarry and F_In(Flag_C)))) + unsigned("0" & B_i(3 downto 0) & "1");
	Sum6 <= unsigned("0" & BusA(6 downto 4) & HalfCarry_v) + unsigned("0" & B_i(6 downto 4) & "1");
	Sum7 <= unsigned("0" & BusA(7) & Carry7_v) + unsigned("0" & B_i(7) & "1");
	Q_v <= std_logic_vector(Sum7(1) & Sum6(3 downto 1) & Sum3(4 downto 1));
	HalfCarry_v <= Sum3(5);
	Carry7_v <= Sum6(4);
	Carry_v <= Sum7(2);"""+t[z:]
open('portsrc/T80_ALU.vhd','w').write(t)
t=open(G+'gbc_snd.vhd',encoding='latin-1').read().replace('\r','')
assert t.count(") return signed is")==1
t=t.replace("\tfunction dac_out(","\tsubtype dac_t is signed(8 downto 0);\n\tfunction dac_out(").replace(") return signed is",") return dac_t is")
open('portsrc/gbc_snd.vhd','w').write(t)
