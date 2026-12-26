// Ported from Open Pocket GBC's VHDL (cores/gb/README.md says how it was checked).

module gbc_snd
	import pBus_savestates_pkg::*;
	import pReg_savestates_pkg::*;
(
	input  logic clk,
	input  logic ce,
	input  logic apu_framecount_en,
	input  logic reset,

	input  logic is_gbc,
	input  logic remove_pops,  // 0: Accurate output, 1: Toggling DACs will not cause pops but some audio can be inaccurate.

	input  logic s1_read,
	input  logic s1_write,
	input  logic [6:0] s1_addr,
	output logic [7:0] s1_readdata,
	input  logic [7:0] s1_writedata,

	output logic [15:0] snd_left,
	output logic [15:0] snd_right,
	output logic [3:0] channels_on,

	// savestates
	input  logic [BUS_buswidth - 1:0] SaveStateBus_Din,
	input  logic [BUS_busadr - 1:0] SaveStateBus_Adr,
	input  logic SaveStateBus_wren,
	input  logic SaveStateBus_rst,
	output logic [BUS_buswidth - 1:0] SaveStateBus_Dout
);

logic en_snd2;  // Enable at clk/2
logic en_snd4;  // Enable at clk/4

logic en_snden2;  // Enable at clk/2
logic en_snden4;  // Enable at clk/4

logic en_len;  // Sample length
logic en_len_r;
logic en_env;  // Envelope
logic en_sweep;  // Sweep

logic snd_enable;

logic [2:0] sq1_swper;  // Sq1 sweep period
logic sq1_swdir;  // Sq1 sweep direction
logic sq1_swdir_change;  // Sq1 sweep direction-change
logic [2:0] sq1_swshift;  // Sq1 sweep frequency shift
logic [1:0] sq1_duty;  // Sq1 duty cycle
logic [6:0] sq1_slen;  // Sq1 play length
logic [3:0] sq1_svol;  // Sq1 initial volume

logic sq1_out;

logic sq1_envsgn;  // Sq1 envelope sign
logic sq1_envsgn_old;  // Sq1 old envelope sign (used in zombie mode)
logic [2:0] sq1_envper;  // Sq1 envelope period
logic [2:0] sq1_envper_old;  // Sq1 old envelope period  (used in zombie mode)
logic [10:0] sq1_freq;  // Sq1 frequency
logic sq1_trigger;  // Sq1 trigger play note
logic sq1_lenchk;  // Sq1 length check enable
logic sq1_len_en_change;  // Sq1 length off -> on

logic [10:0] sq1_fr2;  // Sq1 frequency (shadow copy)
logic [3:0] sq1_vol;  // Sq1 initial volume
logic sq1_nr2change;
logic sq1_lenchange;
logic sq1_lenquirk;
logic sq1_freqchange;

logic sq1_playing;  // Sq1 channel active
logic [3:0] sq1_wav;  // Sq1 output waveform
logic sq1_suppressed;  // Sq1 channel 1st sample suppressed when triggered after poweron

logic sq2_out;

logic [1:0] sq2_duty;  // Sq2 duty cycle
logic [6:0] sq2_slen;  // Sq2 play length
logic [3:0] sq2_svol;  // Sq2 initial volume
logic sq2_nr2change;
logic sq2_lenchange;
logic sq2_lenquirk;
logic sq2_envsgn;  // Sq2 envelope sign
logic [2:0] sq2_envper;  // Sq2 envelope period
logic sq2_envsgn_old;  // Sq2 old envelope sign (used in zombie mode)
logic [2:0] sq2_envper_old;  // Sq2 old envelope period  (used in zombie mode)
logic [10:0] sq2_freq;  // Sq2 frequency
logic sq2_trigger;  // Sq2 trigger play note
logic sq2_lenchk;  // Sq2 length check enable

logic [3:0] sq2_vol;  // Sq2 initial volume
logic sq2_playing;  // Sq2 channel active
logic [3:0] sq2_wav;  // Sq2 output waveform
logic sq2_suppressed;  // Sq2 channel 1st sample suppressed when triggered after poweron

logic wav_enable;  // Wave enable
logic [8:0] wav_slen;  // Wave play length
logic wav_lenchange;
logic wav_lenquirk;
logic [1:0] wav_volsh;  // Wave volume shift
logic [10:0] wav_freq;  // Wave frequency
logic wav_trigger;  // Wave trigger play note
logic wav_lenchk;  // Wave length check enable
logic [4:0] wav_index;  // Wave current sample index
logic [1:0] wav_access;  // Wave table access counter used for DMG
logic wav_playing;
logic [3:0] wav_wav;  // Wave output waveform
logic [3:0] wav_ram [0:31];  // Wave table
logic [3:0] wav_wav_r;  // Wave output waveform sample buffer

logic [6:0] noi_slen;
logic noi_lenchange;
logic noi_lenquirk;
logic [3:0] noi_svol;
logic noi_nr2change;
logic noi_envsgn;
logic [2:0] noi_envper;
logic noi_envsgn_old;  // noi old envelope sign (used in zombie mode)
logic [2:0] noi_envper_old;  // noi old envelope period  (used in zombie mode)
logic [3:0] noi_freqsh;
logic noi_freqchange;
logic noi_short;
logic [2:0] noi_div;
logic noi_trigger;
logic noi_lenchk;

logic [3:0] noi_vol;  // Noise initial volume
logic noi_playing;  // Noise channel active
logic [3:0] noi_wav;  // Noise output waveform

logic [7:0] ch_map;
logic [7:0] ch_vol;
logic [2:0] framecnt = 3'd0;

logic sq1_trigger_r;
logic sq2_trigger_r;
logic wav_trigger_r;
logic noi_trigger_r;
logic s1_write_r;

// savestates
logic [63:0] reg_wired_or [0:6];

logic [63:0] SS_Sound1;
logic [63:0] SS_Sound1_BACK;
logic [54:0] SS_Sound2;
logic [54:0] SS_Sound2_BACK;
logic [62:0] SS_Sound3;
logic [62:0] SS_Sound3_BACK;

logic [63:0] SS_Wave1;
logic [63:0] SS_Wave1_BACK;
logic [63:0] SS_Wave2;
logic [63:0] SS_Wave2_BACK;

logic [63:0] SS_Wave1_GBC;
logic [63:0] SS_Wave2_GBC;

// Analog
logic sq1_dac_en;
logic sq2_dac_en;
// wav_enable
logic noi_dac_en;

logic signed [8:0] sq1_dac_out;
logic signed [8:0] sq2_dac_out;
logic signed [8:0] wav_dac_out;
logic signed [8:0] noi_dac_out;

assign channels_on = snd_enable ? {noi_playing, wav_playing, sq2_playing, sq1_playing} : 4'b0000;

eReg_Savestate #(.Reg(REG_SAVESTATE_Sound1)) iREG_SAVESTATE_Sound1 (
	.clk     (clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[0]),
	.Din     (SS_Sound1_BACK),
	.Dout    (SS_Sound1)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_Sound2)) iREG_SAVESTATE_Sound2 (
	.clk     (clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[1]),
	.Din     (SS_Sound2_BACK),
	.Dout    (SS_Sound2)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_Sound3)) iREG_SAVESTATE_Sound3 (
	.clk     (clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[2]),
	.Din     (SS_Sound3_BACK),
	.Dout    (SS_Sound3)
);

eReg_Savestate #(.Reg(REG_SAVESTATE_Wave1)) iREG_SAVESTATE_Wave1 (
	.clk     (clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[3]),
	.Din     (SS_Wave1_BACK),
	.Dout    (SS_Wave1)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_Wave2)) iREG_SAVESTATE_Wave2 (
	.clk     (clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[4]),
	.Din     (SS_Wave2_BACK),
	.Dout    (SS_Wave2)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_Wave1)) iREG_SAVESTATE_Wave1_GBC (
	.clk     (clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[5]),
	.Din     (SS_Wave1_BACK),
	.Dout    (SS_Wave1_GBC)
);
eReg_Savestate #(.Reg(REG_SAVESTATE_Wave2)) iREG_SAVESTATE_Wave2_GBC (
	.clk     (clk),
	.BUS_Din (SaveStateBus_Din),
	.BUS_Adr (SaveStateBus_Adr),
	.BUS_wren(SaveStateBus_wren),
	.BUS_rst (SaveStateBus_rst),
	.BUS_Dout(reg_wired_or[6]),
	.Din     (SS_Wave2_BACK),
	.Dout    (SS_Wave2_GBC)
);

always_comb begin : p1
	logic [63:0] wired_or;
	wired_or = reg_wired_or[0];
	for (int i = 1; i <= 6; i++) begin
		wired_or = wired_or | reg_wired_or[i];
	end
	SaveStateBus_Dout = wired_or;
end

assign en_snd2 = ce & en_snden2;
assign en_snd4 = ce & en_snden4;

assign SS_Sound1_BACK[0] = 1'b0;
assign SS_Sound1_BACK[3:1] = 3'(framecnt);
assign SS_Sound1_BACK[4] = en_len_r;
assign SS_Sound1_BACK[5] = en_snden2;
assign SS_Sound1_BACK[6] = en_snden4;
assign SS_Sound1_BACK[7] = en_len;
assign SS_Sound1_BACK[8] = en_env;
assign SS_Sound1_BACK[9] = en_sweep;
assign SS_Sound1_BACK[10] = 1'b0;

// Calculate divided and frame sequencer clock enables
always_ff @(posedge clk) begin : frame_sequencer
	logic [1:0] clkcnt;
	if (reset) begin
		clkcnt = 2'b00;
		framecnt <= SS_Sound1[3:1];  // 0;
		en_len_r <= SS_Sound1[4];  // '0';
		en_snden2 <= SS_Sound1[5];  // '0';
		en_snden4 <= SS_Sound1[6];  // '0';
		en_len <= SS_Sound1[7];  // '0';
		en_env <= SS_Sound1[8];  // '0';
		en_sweep <= SS_Sound1[9];  // '0';
	end else if (!snd_enable) begin  //only clock frame sequencer if sound is enabled, restart at 0
		clkcnt = 2'b00;
		framecnt <= 3'd0;
		en_len_r <= 1'b0;
		en_snden2 <= 1'b0;
		en_snden4 <= 1'b0;
		en_len <= 1'b0;
		en_env <= 1'b0;
		en_sweep <= 1'b0;
	end else begin
		// Frame sequencer (length, envelope, sweep) clock enables
		if (ce) begin
			en_len <= 1'b0;
			en_env <= 1'b0;
			en_sweep <= 1'b0;
			en_len_r <= en_len;  // For reg write quirks

			if (apu_framecount_en) begin
				if (framecnt == 0 || framecnt == 2 || framecnt == 4 || framecnt == 6) begin
					en_len <= 1'b1;
				end
				if (framecnt == 2 || framecnt == 6) begin
					en_sweep <= 1'b1;
				end
				if (framecnt == 7) begin
					en_env <= 1'b1;
				end

				if (framecnt < 7) begin
					framecnt <= 3'(framecnt + 1);
				end else begin
					framecnt <= 3'd0;
				end
			end
		end

		if (ce) begin
			// Base clock divider
			clkcnt = clkcnt + 2'd1;
			if (clkcnt[0]) begin
				en_snden2 <= 1'b1;
			end else begin
				en_snden2 <= 1'b0;
			end

			if (clkcnt == 2'b11) begin
				en_snden4 <= 1'b1;
			end else begin
				en_snden4 <= 1'b0;
			end
		end
	end
end

assign SS_Sound1_BACK[13:11] = sq1_swper;
assign SS_Sound1_BACK[14] = sq1_swdir;
assign SS_Sound1_BACK[17:15] = sq1_swshift;
assign SS_Sound1_BACK[19:18] = sq1_duty;
//SS_Sound1_BACK(25 downto 20) <= sq1_slen   ;  size increased, now in sound3 below
assign SS_Sound1_BACK[25:20] = '0;
assign SS_Sound1_BACK[29:26] = sq1_svol;
assign SS_Sound1_BACK[30] = sq1_envsgn;
assign SS_Sound1_BACK[33:31] = sq1_envper;
assign SS_Sound1_BACK[44:34] = sq1_freq;
assign SS_Sound1_BACK[45] = sq1_lenchk;
assign SS_Sound1_BACK[46] = sq1_trigger;

assign SS_Sound1_BACK[48:47] = sq2_duty;
assign SS_Sound1_BACK[55:49] = sq2_slen;
assign SS_Sound1_BACK[59:56] = sq2_svol;
assign SS_Sound1_BACK[60] = sq2_envsgn;
assign SS_Sound1_BACK[63:61] = sq2_envper;
assign SS_Sound2_BACK[10:0] = sq2_freq;
assign SS_Sound2_BACK[11] = sq2_lenchk;
assign SS_Sound2_BACK[12] = sq2_trigger;

assign SS_Sound2_BACK[13] = wav_enable;
assign SS_Sound2_BACK[15:14] = wav_volsh;
assign SS_Sound2_BACK[26:16] = wav_freq;
assign SS_Sound2_BACK[27] = wav_trigger;
assign SS_Sound2_BACK[28] = wav_lenchk;

assign SS_Sound2_BACK[35:29] = noi_slen;
assign SS_Sound2_BACK[39:36] = noi_svol;
assign SS_Sound2_BACK[40] = noi_envsgn;
assign SS_Sound2_BACK[43:41] = noi_envper;
assign SS_Sound2_BACK[47:44] = noi_freqsh;
assign SS_Sound2_BACK[48] = noi_short;
assign SS_Sound2_BACK[51:49] = noi_div;
assign SS_Sound2_BACK[52] = noi_trigger;
assign SS_Sound2_BACK[53] = noi_lenchk;

assign SS_Sound2_BACK[54] = snd_enable;

assign SS_Sound3_BACK[7:0] = ch_map;
assign SS_Sound3_BACK[15:8] = ch_vol;
assign SS_Sound3_BACK[22:16] = sq1_slen;

assign SS_Sound3_BACK[23] = sq1_playing;
assign SS_Sound3_BACK[34:24] = sq1_fr2;
assign SS_Sound3_BACK[38:35] = sq1_vol;
assign SS_Sound3_BACK[39] = sq2_playing;
assign SS_Sound3_BACK[43:40] = sq2_vol;
assign SS_Sound3_BACK[45:44] = 2'b00;  // unused
assign SS_Sound3_BACK[49:46] = wav_wav_r;
assign SS_Sound3_BACK[50] = wav_playing;
assign SS_Sound3_BACK[55:51] = wav_index;
assign SS_Sound3_BACK[57:56] = wav_access;
assign SS_Sound3_BACK[58] = noi_playing;
assign SS_Sound3_BACK[62:59] = noi_vol;

for (genvar k = 0; k <= 15; k++) begin : wav_ram_savestate
	assign SS_Wave1_BACK[4 * k +: 4] = wav_ram[k];
	assign SS_Wave2_BACK[4 * k +: 4] = wav_ram[k + 16];
end

// Registers
logic [4:0] wave_index_lo = 5'd0;
always_ff @(posedge clk) begin : write_registers
	logic [2:0] sq1_trigger_cnt;
	logic [2:0] sq2_trigger_cnt;
	logic [2:0] noi_trigger_cnt;
	logic [1:0] wav_trigger_cnt;
	logic [3:0] wave_index_write;
	// Registers
	if (reset) begin
		// Reset register values
		sq1_swper <= SS_Sound1[13:11];  //(others => '0');
		sq1_swdir <= SS_Sound1[14];  //'0';
		sq1_swshift <= SS_Sound1[17:15];  //(others => '0');
		sq1_duty <= SS_Sound1[19:18];  //(others => '0');
		sq1_slen <= SS_Sound3[22:16];  //(others => '0');
		sq1_svol <= SS_Sound1[29:26];  //(others => '0');
		sq1_envsgn <= SS_Sound1[30];  //'0';
		sq1_envper <= SS_Sound1[33:31];  //(others => '0');
		sq1_freq <= SS_Sound1[44:34];  //(others => '0');
		sq1_lenchk <= SS_Sound1[45];  //'0';
		sq1_trigger <= SS_Sound1[46];  //'0';

		sq2_duty <= SS_Sound1[48:47];  //(others => '0');
		sq2_slen <= SS_Sound1[55:49];  //(others => '0');
		sq2_svol <= SS_Sound1[59:56];  //(others => '0');
		sq2_envsgn <= SS_Sound1[60];  //'0';
		sq2_envper <= SS_Sound1[63:61];  //(others => '0');
		sq2_freq <= SS_Sound2[10:0];  //(others => '0');
		sq2_lenchk <= SS_Sound2[11];  //'0';
		sq2_trigger <= SS_Sound2[12];  //'0';

		wav_enable <= SS_Sound2[13];  //'0';
		wav_volsh <= SS_Sound2[15:14];  //(others => '0');
		wav_freq <= SS_Sound2[26:16];  //(others => '0');
		wav_trigger <= SS_Sound2[27];  //'0';
		wav_lenchk <= SS_Sound2[28];  //'0';
		sq1_trigger_cnt = '0;  //counter to delay the trigger
		sq2_trigger_cnt = '0;  //counter to delay the trigger
		wav_trigger_cnt = '0;  //counter to delay the trigger
		noi_trigger_cnt = '0;  //counter to delay the trigger
		noi_slen <= SS_Sound2[35:29];  //(others     => '0');
		noi_svol <= SS_Sound2[39:36];  //(others     => '0');
		noi_envsgn <= SS_Sound2[40];  //'0';
		noi_envper <= SS_Sound2[43:41];  //(others => '0');
		noi_freqsh <= SS_Sound2[47:44];  //(others => '0');
		noi_short <= SS_Sound2[48];  //'0';
		noi_div <= SS_Sound2[51:49];  //(others => '0');
		noi_trigger <= SS_Sound2[52];  //'0';
		noi_lenchk <= SS_Sound2[53];  //'0';

		ch_map <= SS_Sound3[7:0];  //(others => '0');
		ch_vol <= SS_Sound3[15:8];  //(others => '0');

		s1_write_r <= 1'b0;
		// Wave table default values defined in reg_savestates.vhd
		if (is_gbc) begin
			for (int k = 0; k <= 15; k++) begin
				wav_ram[k] <= SS_Wave1_GBC[4 * k +: 4];
				wav_ram[k + 16] <= SS_Wave2_GBC[4 * k +: 4];
			end
		end else begin
			for (int k = 0; k <= 15; k++) begin
				wav_ram[k] <= SS_Wave1[4 * k +: 4];
				wav_ram[k + 16] <= SS_Wave2[4 * k +: 4];
			end
		end

		snd_enable <= SS_Sound2[54];  // '0';
	end else if (ce) begin

		if (en_snd2) begin
			if (sq1_trigger_cnt == 3'b000) begin
				sq1_trigger <= 1'b0;
			end else begin
				sq1_trigger_cnt = sq1_trigger_cnt - 3'd1;
			end

			if (sq2_trigger_cnt == 3'b000) begin
				sq2_trigger <= 1'b0;
			end else begin
				sq2_trigger_cnt = sq2_trigger_cnt - 3'd1;
			end

			if (wav_trigger_cnt == 2'b00) begin
				wav_trigger <= 1'b0;
			end else begin
				wav_trigger_cnt = wav_trigger_cnt - 2'd1;
			end

			if (noi_trigger_cnt == 3'b000) begin
				noi_trigger <= 1'b0;
			end else begin
				noi_trigger_cnt = noi_trigger_cnt - 3'd1;
			end
		end

		sq2_nr2change <= 1'b0;
		sq1_nr2change <= 1'b0;
		noi_nr2change <= 1'b0;
		noi_freqchange <= 1'b0;

		sq2_lenchange <= 1'b0;
		sq1_lenchange <= 1'b0;
		wav_lenchange <= 1'b0;
		noi_lenchange <= 1'b0;
		sq1_lenquirk <= 1'b0;
		sq2_lenquirk <= 1'b0;
		wav_lenquirk <= 1'b0;
		noi_lenquirk <= 1'b0;
		sq1_swdir_change <= 1'b0;

		if (sq1_freqchange) begin
			sq1_freq <= sq1_fr2;
		end

		s1_write_r <= s1_write;  // check posedge

		// write to registers ignored when the apu is off , Wave memory can be read back freely , NR52 power control is always writable
		if (s1_write && !s1_write_r && (snd_enable || s1_addr == 7'b010_0110 || s1_addr[5:4] == 2'b11 || (!is_gbc &&
			(s1_addr == 7'b001_0001 || s1_addr == 7'b001_0110 || s1_addr == 7'b001_1011 || s1_addr == 7'b010_0000)))) begin
			case (s1_addr)
				// Square 1
				7'b001_0000: begin  // NR10 FF10 -PPP NSSS Sweep period, negate, shift
					sq1_swper <= s1_writedata[6:4];
					if (!s1_writedata[3]) begin  // only neg to pos, 1 -> 0
						sq1_swdir_change <= 1'b1;
					end
					sq1_swdir <= s1_writedata[3];
					sq1_swshift <= s1_writedata[2:0];
				end
				7'b001_0001: begin  // NR11 FF11 DDLL LLLL Duty, Length load (64-L)
					if (snd_enable) begin
						sq1_duty <= s1_writedata[7:6];
					end
					sq1_slen <= 7'b100_0000 - s1_writedata[5:0];
					sq1_lenchange <= 1'b1;
				end
				7'b001_0010: begin  // NR12 FF12 VVVV APPP Starting volume, Envelope add mode, period
					// zombie mode copy old values
					sq1_envsgn_old <= sq1_envsgn;
					sq1_envper_old <= sq1_envper;
					// write to registers
					sq1_nr2change <= 1'b1;
					sq1_svol <= s1_writedata[7:4];
					sq1_envsgn <= s1_writedata[3];
					sq1_envper <= s1_writedata[2:0];
				end
				7'b001_0011: begin  // NR13 FF13 FFFF FFFF Frequency LSB
					sq1_freq[7:0] <= s1_writedata;
				end
				7'b001_0100: begin  // NR14 FF14 TL-- -FFF Trigger, Length enable, Frequency MSB
					sq1_trigger <= s1_writedata[7];
					if (s1_writedata[7]) begin
						if (sq1_playing) begin
							sq1_trigger_cnt = 3'b010;  // --according to sameboy : Timing quirk: if already active, sound starts 2 (2MHz) ticks earlier.
						end else begin
							sq1_trigger_cnt = 3'b100;
						end
					end
					if (!sq1_lenchk && s1_writedata[6] && en_len_r) begin
						sq1_lenquirk <= 1'b1;
					end
					sq1_lenchk <= s1_writedata[6];
					sq1_freq[10:8] <= s1_writedata[2:0];
				end

				// Square 2
				7'b001_0110: begin  // NR21 FF16 DDLL LLLL Duty, Length load (64-L)
					if (snd_enable) begin
						sq2_duty <= s1_writedata[7:6];
					end
					sq2_slen <= 7'b100_0000 - s1_writedata[5:0];
					sq2_lenchange <= 1'b1;
				end
				7'b001_0111: begin  // NR22 FF17 VVVV APPP Starting volume, Envelope add mode, period
					// zombie mode copy old values
					sq2_envsgn_old <= sq2_envsgn;
					sq2_envper_old <= sq2_envper;
					// write to registers
					sq2_svol <= s1_writedata[7:4];
					sq2_nr2change <= 1'b1;
					sq2_envsgn <= s1_writedata[3];
					sq2_envper <= s1_writedata[2:0];
				end
				7'b001_1000: begin  // NR23 FF18 FFFF FFFF Frequency LSB
					sq2_freq[7:0] <= s1_writedata;
				end
				7'b001_1001: begin  // NR24 FF19 TL-- -FFF Trigger, Length enable, Frequency MSB
					sq2_trigger <= s1_writedata[7];
					if (s1_writedata[7]) begin
						if (sq2_playing) begin
							sq2_trigger_cnt = 3'b010;  // according to sameboy : Timing quirk: if already active, sound starts 2 (2MHz) ticks earlier.
						end else begin
							sq2_trigger_cnt = 3'b100;
						end
					end
					if (!sq2_lenchk && s1_writedata[6] && en_len_r) begin
						sq2_lenquirk <= 1'b1;
					end
					sq2_lenchk <= s1_writedata[6];
					sq2_freq[10:8] <= s1_writedata[2:0];
				end

				// Wave
				7'b001_1010: begin  // NR30 FF1A E--- ---- DAC power
					wav_enable <= s1_writedata[7];
				end
				7'b001_1011: begin  // NR31 FF1B LLLL LLLL Length load (256-L)
					// wav_slen <= s1_writedata;
					wav_slen <= 9'b1_0000_0000 - s1_writedata;
					wav_lenchange <= 1'b1;
				end
				7'b001_1100: begin  // NR32 FF1C -VV- ---- Volume code (00=0%, 01=100%, 10=50%, 11=25%)
					wav_volsh <= s1_writedata[6:5];
				end
				7'b001_1101: begin  // NR33 FF1D FFFF FFFF Frequency LSB
					wav_freq[7:0] <= s1_writedata;
				end
				7'b001_1110: begin  // NR34 FF1E TL-- -FFF Trigger, Length enable, Frequency MSB
					wav_trigger <= s1_writedata[7];
					if (s1_writedata[7]) begin
						wav_trigger_cnt = 2'b10;
					end
					if (!wav_lenchk && s1_writedata[6] && en_len_r) begin
						wav_lenquirk <= 1'b1;
					end
					wav_lenchk <= s1_writedata[6];
					wav_freq[10:8] <= s1_writedata[2:0];
				end

				// Noise
				7'b010_0000: begin  // NR41 FF20 --LL LLLL Length load (64-L)
					noi_slen <= 7'b100_0000 - s1_writedata[5:0];
					noi_lenchange <= 1'b1;
				end
				7'b010_0001: begin  // NR42 FF21 VVVV APPP Starting volume, Envelope add mode, period
					// zombie mode copy old values
					noi_envsgn_old <= noi_envsgn;
					noi_envper_old <= noi_envper;
					// write to registers
					noi_svol <= s1_writedata[7:4];
					noi_nr2change <= 1'b1;
					noi_envsgn <= s1_writedata[3];
					noi_envper <= s1_writedata[2:0];
				end
				7'b010_0010: begin  // NR43 FF22 SSSS WDDD Clock shift, Width mode of LFSR, Divisor code
					noi_freqsh <= s1_writedata[7:4];
					noi_short <= s1_writedata[3];
					noi_div <= s1_writedata[2:0];
					noi_freqchange <= 1'b1;
				end
				7'b010_0011: begin  // NR44 FF23 TL-- ---- Trigger, Length enable
					noi_trigger <= s1_writedata[7];
					if (s1_writedata[7]) begin
						if (!noi_playing) begin
							noi_trigger_cnt = 3'b010;
						end else begin
							noi_trigger_cnt = 3'b100;  //noi seems to start later instead of early if already playing
						end
					end
					if (!noi_lenchk && s1_writedata[6] && en_len_r) begin
						noi_lenquirk <= 1'b1;
					end
					noi_lenchk <= s1_writedata[6];
				end

				// Control/Status
				7'b010_0100: begin  // NR50 FF24
					ch_vol <= s1_writedata;
				end
				7'b010_0101: begin  // NR51 FF25
					ch_map <= s1_writedata;
				end
				// NR52 FF26 P--- NW21 Power control/status, Channel length statuses
				7'b010_0110: begin
					snd_enable <= s1_writedata[7];
					if (!s1_writedata[7]) begin
						// Reset register values
						sq1_swper <= '0;
						sq1_swdir <= 1'b0;
						sq1_swshift <= '0;
						sq1_duty <= '0;

						sq1_svol <= '0;
						sq1_envsgn <= 1'b0;
						sq1_envper <= '0;
						sq1_freq <= '0;
						sq1_lenchk <= 1'b0;
						sq1_trigger <= 1'b0;

						sq2_duty <= '0;
						sq2_svol <= '0;
						sq2_envsgn <= 1'b0;
						sq2_envper <= '0;
						sq2_freq <= '0;
						sq2_lenchk <= 1'b0;
						sq2_trigger <= 1'b0;

						wav_enable <= 1'b0;
						wav_volsh <= '0;
						wav_freq <= '0;
						wav_trigger <= 1'b0;
						wav_lenchk <= 1'b0;

						sq1_trigger_cnt = '0;  //counter to leave the trigger high for a few cycles
						sq2_trigger_cnt = '0;  //counter to leave the trigger high for a few cycles
						wav_trigger_cnt = '0;  //counter to leave the trigger high for a few cycles
						noi_trigger_cnt = '0;  //counter to leave the trigger high for a few cycles

						noi_svol <= '0;
						noi_envsgn <= 1'b0;
						noi_envper <= '0;
						noi_freqsh <= '0;
						noi_short <= 1'b0;
						noi_div <= '0;
						noi_trigger <= 1'b0;
						noi_lenchk <= 1'b0;

						ch_map <= '0;
						ch_vol <= '0;
						s1_write_r <= 1'b0;

						if (is_gbc) begin
							sq1_slen <= '0;
							sq2_slen <= '0;
							wav_slen <= '0;
							noi_slen <= '0;
						end

					end
				end

				// Wave Table
				7'b011_0000, 7'b011_0001, 7'b011_0010, 7'b011_0011, 7'b011_0100, 7'b011_0101, 7'b011_0110, 7'b011_0111,
					7'b011_1000, 7'b011_1001, 7'b011_1010, 7'b011_1011, 7'b011_1100, 7'b011_1101, 7'b011_1110, 7'b011_1111: begin  // FF30 to FF3F
					if (wav_playing) begin
						wave_index_write = wav_index[4:1];
					end else begin
						wave_index_write = s1_addr[3:0];
					end

					if (is_gbc || wav_access > 2'd0 || !wav_playing) begin
						wave_index_lo = {wave_index_write, 1'b0};
						wav_ram[wave_index_lo] <= s1_writedata[7:4];
						wav_ram[wave_index_lo + 1] <= s1_writedata[3:0];
					end
				end
				default: ;
			endcase
		end
	end
end

always_comb begin : read_registers
	logic [3:0] wave_index_read;
	logic [4:0] wave_index_lo;
	wave_index_read = '0;
	wave_index_lo = '0;
	case (s1_addr)
		// Square 1
		7'b001_0000: begin  // NR10 FF10 -PPP NSSS Sweep period, negate, shift
			s1_readdata = {1'b1, sq1_swper, sq1_swdir, sq1_swshift};
		end
		7'b001_0001: begin  // NR11 FF11 DDLL LLLL Duty, Length load (64-L)
			s1_readdata = {sq1_duty, 6'b11_1111};
		end
		7'b001_0010: begin  // NR12 FF12 VVVV APPP Starting volume, Envelope add mode, period
			s1_readdata = {sq1_svol, sq1_envsgn, sq1_envper};
		end
		7'b001_0011: begin  // NR13 FF13 FFFF FFFF Frequency LSB
			s1_readdata = 8'hFF;
		end
		7'b001_0100: begin  // NR14 FF14 TL-- -FFF Trigger, Length enable, Frequency MSB
			s1_readdata = {1'b1, sq1_lenchk, 6'b11_1111};
		end

		// Square 2
		7'b001_0110: begin  // NR21 FF16 DDLL LLLL Duty, Length load (64-L)
			s1_readdata = {sq2_duty, 6'b11_1111};
		end
		7'b001_0111: begin  // NR22 FF17 VVVV APPP Starting volume, Envelope add mode, period
			s1_readdata = {sq2_svol, sq2_envsgn, sq2_envper};
		end
		7'b001_1000: begin  // NR23 FF18 FFFF FFFF Frequency LSB
			s1_readdata = 8'hFF;
		end
		7'b001_1001: begin  // NR24 FF19 TL-- -FFF Trigger, Length enable, Frequency MSB
			s1_readdata = {1'b1, sq2_lenchk, 6'b11_1111};
		end

		// Wave
		7'b001_1010: begin  // NR30 FF1A E--- ---- DAC power
			s1_readdata = {wav_enable, 7'b111_1111};
		end
		7'b001_1011: begin  // NR31 FF1B LLLL LLLL Length load (256-L)
			s1_readdata = 8'hFF;
		end
		7'b001_1100: begin  // NR32 FF1C -VV- ---- Volume code (00=0%, 01=100%, 10=50%, 11=25%)
			s1_readdata = {1'b1, wav_volsh, 5'b1_1111};
		end
		7'b001_1101: begin  // NR33 FF1D FFFF FFFF Frequency LSB
			s1_readdata = 8'hFF;
		end
		7'b001_1110: begin  // NR34 FF1E TL-- -FFF Trigger, Length enable, Frequency MSB
			s1_readdata = {1'b1, wav_lenchk, 6'b11_1111};
		end

		// Noise
		7'b010_0000: begin  // NR41 FF20 --LL LLLL Length load (64-L)
			s1_readdata = 8'hFF;
		end
		7'b010_0001: begin  // NR42 FF21 VVVV APPP Starting volume, Envelope add mode, period
			s1_readdata = {noi_svol, noi_envsgn, noi_envper};
		end
		7'b010_0010: begin  // NR43 FF22 SSSS WDDD Clock shift, Width mode of LFSR, Divisor code
			s1_readdata = {noi_freqsh, noi_short, noi_div};
		end
		7'b010_0011: begin  // NR44 FF23 TL-- ---- Trigger, Length enable
			s1_readdata = {1'b1, noi_lenchk, 6'b11_1111};
		end

		// Wave Table
		7'b011_0000, 7'b011_0001, 7'b011_0010, 7'b011_0011, 7'b011_0100, 7'b011_0101, 7'b011_0110, 7'b011_0111,
			7'b011_1000, 7'b011_1001, 7'b011_1010, 7'b011_1011, 7'b011_1100, 7'b011_1101, 7'b011_1110, 7'b011_1111: begin  // FF30 to FF3F
			if (wav_playing) begin
				wave_index_read = wav_index[4:1];
			end else begin
				wave_index_read = s1_addr[3:0];
			end

			if (is_gbc || wav_access > 2'd0 || !wav_playing) begin
				wave_index_lo = {wave_index_read, 1'b0};
				s1_readdata = {wav_ram[wave_index_lo], wav_ram[wave_index_lo + 1]};
			end else begin
				s1_readdata = 8'hFF;
			end
		end

		// Control/Status
		7'b010_0100: begin
			s1_readdata = ch_vol;  // NR50 FF24
		end
		7'b010_0101: begin
			s1_readdata = ch_map;  // NR51 FF25
		end
		7'b010_0110: begin  // NR52 FF26 P--- NW21 Power control/status, Channel length statuses
			s1_readdata = {snd_enable, 3'b111, noi_playing, wav_playing, sq2_playing, sq1_playing};
		end

		// Undocumented Registers
		7'b111_0110: begin  // PCM12 FF76
			if (is_gbc) begin
				s1_readdata = '0;
				if (sq2_playing) begin
					s1_readdata[7:4] = sq2_wav;
				end
				if (sq1_playing) begin
					s1_readdata[3:0] = sq1_wav;
				end
			end else begin
				s1_readdata = 8'hFF;
			end
		end
		7'b111_0111: begin  // PCM34 FF77
			if (is_gbc) begin
				s1_readdata = '0;
				if (noi_playing) begin
					s1_readdata[7:4] = noi_wav;
				end
				if (wav_playing) begin
					s1_readdata[3:0] = wav_wav;
				end
			end else begin
				s1_readdata = 8'hFF;
			end
		end

		default: begin
			s1_readdata = 8'hFF;
		end
	endcase
end

always_ff @(posedge clk) begin : square1
	localparam logic [0:7] duty_0 = 8'b0000_0001;
	localparam logic [0:7] duty_1 = 8'b1000_0001;
	localparam logic [0:7] duty_2 = 8'b1000_0111;
	localparam logic [0:7] duty_3 = 8'b0111_1110;
	logic [10:0] sq1_fcnt;
	logic [2:0] sq1_phase;
	logic [6:0] sq1_len;
	logic [3:0] sq1_envcnt;  // Sq1 envelope timer count
	logic [3:0] sq1_swcnt;  // Sq1 sweep timer count
	logic [11:0] sq1_swoffs;
	logic [11:0] sq1_swfr;

	logic sq1_sweep_en;
	logic sweep_calculate;
	logic sweep_update;
	logic sweep_negate;
	logic [1:0] sq1_sduty;  // Sq1 duty cycle shadow register
	logic [10:0] sq1_trigger_freq;
	logic [11:0] acc_fcnt;
	logic [7:0] tmp_volume;  // used in zombie mode
	if (reset) begin
		sq1_playing <= SS_Sound3[23];  // '0';
		sq1_fr2 <= SS_Sound3[34:24];  // (others => '0');
		sq1_fcnt = '0;
		sq1_phase = 3'd0;
		sq1_vol <= SS_Sound3[38:35];  // "0000";
		sq1_envcnt = 4'b0000;
		sq1_swcnt = 4'b0000;
		sq1_swoffs = '0;
		sq1_swfr = '0;
		sq1_out <= 1'b0;
		sq1_suppressed <= 1'b1;

		sq1_sduty = '0;
		sweep_calculate = 1'b0;
		sweep_update = 1'b0;
		sq1_sweep_en = 1'b0;
		sweep_negate = 1'b0;

		sq1_len = '0;
		sq1_trigger_r <= 1'b0;
		sq1_trigger_freq = '0;
	end else if (ce) begin
		if (sq1_lenchange) begin
			sq1_len = sq1_slen;
		end
		// used to detect trigger negedge
		sq1_trigger_r <= sq1_trigger;

		if (snd_enable) begin
			if (en_snd4) begin
				// Sq1 frequency timer Frequency = 131072/(2048-x) Hz
				if (sq1_playing) begin
					acc_fcnt = {1'b0, sq1_fcnt} + 12'd1;
					if (acc_fcnt[11]) begin
						sq1_suppressed <= 1'b0;
						if (sq1_phase < 7) begin
							sq1_phase = 3'(sq1_phase + 1);
						end else begin
							sq1_phase = 3'd0;
						end
						sq1_fcnt = sq1_freq;
						sq1_sduty = sq1_duty;  // only change duty after the sample is finished
					end else begin
						sq1_fcnt = acc_fcnt[10:0];
					end
				end

				case (sq1_sduty)
					2'b00: sq1_out <= duty_0[sq1_phase];
					2'b01: sq1_out <= duty_1[sq1_phase];
					2'b10: sq1_out <= duty_2[sq1_phase];
					2'b11: sq1_out <= duty_3[sq1_phase];
					default: ;
				endcase
			end

			// Length counter
			if (en_len || sq1_lenquirk) begin
				if (sq1_len > 7'd0 && sq1_lenchk) begin
					sq1_len = sq1_len - 7'd1;
				end
			end

			// Sweep processing

			// sweep counter
			if (en_sweep) begin
				sq1_swcnt = sq1_swcnt - 4'd1;
				if (sq1_swcnt == 4'd0) begin

					// reload counter with period
					if (sq1_swper == 3'b000) begin
						sq1_swcnt = 4'b1000;  // set to 8
					end else begin
						sq1_swcnt = {1'b0, sq1_swper};  // set to period
					end

					// check if update needed
					if (sq1_sweep_en && sq1_swper != 3'b000) begin
						sweep_calculate = 1'b1;
						sweep_update = 1'b1;
					end
				end
			end

			sq1_freqchange <= 1'b0;

			if (sq1_sweep_en) begin

				// Calculate next sweep frequency
				if (sweep_calculate) begin
					case (sq1_swshift)
						3'b000: sq1_swoffs = {1'b0, sq1_fr2};
						3'b001: sq1_swoffs = {2'b00, sq1_fr2[10:1]};
						3'b010: sq1_swoffs = {3'b000, sq1_fr2[10:2]};
						3'b011: sq1_swoffs = {4'b0000, sq1_fr2[10:3]};
						3'b100: sq1_swoffs = {5'b0_0000, sq1_fr2[10:4]};
						3'b101: sq1_swoffs = {6'b00_0000, sq1_fr2[10:5]};
						3'b110: sq1_swoffs = {7'b000_0000, sq1_fr2[10:6]};
						3'b111: sq1_swoffs = {8'b0000_0000, sq1_fr2[10:7]};
						default: sq1_swoffs = {1'b0, sq1_fr2};
					endcase
					if (sq1_swdir) begin
						sq1_swfr = {1'b0, sq1_fr2} - sq1_swoffs;
						sweep_negate = 1'b1;
					end else begin
						sq1_swfr = {1'b0, sq1_fr2} + sq1_swoffs;
						sweep_negate = 1'b0;
					end
					sweep_calculate = 1'b0;
				end

				// update registers, and calculate next frequency
				if (sweep_update) begin
					sweep_update = 1'b0;
					if (sq1_swper != 3'b000 && sq1_swshift != 3'b000) begin
						sq1_fr2 <= sq1_swfr[10:0];
						sq1_freqchange <= 1'b1;
						sweep_calculate = 1'b1;  // when updating calculate 2nd time
					end
				end

			end

			if (sq1_playing) begin
				// Envelope counter
				if (en_env && sq1_envper != 3'b000) begin

					sq1_envcnt = sq1_envcnt - 4'd1;  // decrement counter

					if (sq1_envcnt == 4'd0) begin
						if (sq1_envsgn) begin
							if (sq1_vol != 4'b1111) begin  // sq1_vol < 15
								sq1_vol <= sq1_vol + 4'd1;
							end
						end else begin
							if (sq1_vol != 4'b0000) begin  // sq1_vol >
								sq1_vol <= sq1_vol - 4'd1;
							end
						end

						// reload counter with period
						if (sq1_envper == 3'b000) begin
							sq1_envcnt = 4'b1000;  // set to 8
						end else begin
							sq1_envcnt = {1'b0, sq1_envper};  // set to period
						end

					end
				end

				// Check for end of playing conditions
				if ((sq1_lenchk && sq1_len == 7'd0) || (sq1_sweep_en && sq1_swfr[11]) || (sq1_sweep_en && sq1_swdir_change &&
					sweep_negate)) begin  // Play length timer overrun
					// Sweep frequency overrun
					// sweep direction change after trigger
					sq1_playing <= 1'b0;
					sq1_envcnt = '0;
					sq1_swcnt = '0;
					sq1_swfr = '0;
					sq1_sweep_en = 1'b0;
				end
			end

			if (((sq1_trigger_r && !sq1_trigger) || sq1_nr2change) && sq1_playing) begin  // falling edge of trigger
				// using sameboy's logic
				// "zombie" mode
				tmp_volume = {4'b0000, sq1_vol};

				if (sq1_envsgn) begin
					tmp_volume = tmp_volume + 8'd1;
				end

				if (sq1_envsgn ^ sq1_envsgn_old) begin
					tmp_volume = 8'h10 - tmp_volume;
				end

				if (sq1_envper != 3'b000 && sq1_envper_old == 3'b000 && tmp_volume != 8'b0000_0000 && !sq1_envsgn) begin
					tmp_volume = tmp_volume - 8'd1;
				end

				if (sq1_envper_old != 3'b000 && sq1_envsgn) begin
					tmp_volume = tmp_volume - 8'd1;
				end

				sq1_vol <= tmp_volume[3:0];
				// "zombie" mode

				// check if dac is enabled
				if (sq1_svol == 5'b0_0000 && !sq1_envsgn) begin  // dac disabled
					sq1_playing <= 1'b0;
				end
			end

			// if sound was triggered and already playing reset/stop frequency counter
			if (sq1_trigger && sq1_playing) begin
				sq1_fcnt = '0;
			end

			if (!sq1_trigger_r && sq1_trigger) begin  // rising edge of trigger
				sq1_trigger_freq = sq1_freq;  // keep copy of frequency to avoid change while delaying trigger
			end

			// Check sample trigger and start playing
			if (sq1_trigger_r && !sq1_trigger) begin  // falling edge of trigger
				// from sameboy:
				// Current sample index remains unchanged when restarting channels 1 or 2. It is only reset by turning the APU off.

				if (!sq1_playing) begin
					sq1_suppressed <= 1'b1;  // suppress 1st sample if channel wasn't active
				end

				sq1_vol <= sq1_svol;
				sq1_fr2 <= sq1_freq;  // shadow frequency register for sweep unit
				sq1_sweep_en = 1'b0;
				if (sq1_swper != 3'b000 || sq1_swshift != 3'b000) begin  // sweep unit enabled ?
					sq1_sweep_en = 1'b1;
				end
				//-- sweep quirks ---
				if (sq1_swshift != 3'b000) begin
					sweep_calculate = 1'b1;
				end
				if (sq1_swper == 3'b000) begin
					sq1_swcnt = 4'b1000;  // set to 8
				end else begin
					sq1_swcnt = {1'b0, sq1_swper};  // set to period
				end
				sweep_negate = 1'b0;
				//-- sweep quirks ---

				sq1_fcnt = sq1_trigger_freq;

				if (!(sq1_svol == 5'b0_0000 && !sq1_envsgn)) begin  // dac enabled
					sq1_playing <= 1'b1;
				end

				// reload envelope counter with period
				if (sq1_envper == 3'b000) begin
					sq1_envcnt = 4'b1000;  // set to 8
				end else begin
					sq1_envcnt = {1'b0, sq1_envper};  // set to period
				end

				if (sq1_len == 7'd0) begin  // trigger quirks
					if (sq1_lenchk && en_len_r) begin
						sq1_len = 7'b011_1111;  // 63
					end else begin
						sq1_len = 7'b100_0000;  // 64
					end
				end

			end
		end else begin
			sq1_playing <= 1'b0;
			sq1_fr2 <= '0;
			sq1_fcnt = '0;
			sq1_phase = 3'd0;
			sq1_vol <= 4'b0000;
			sq1_envcnt = 4'b0000;
			sq1_swcnt = 4'b0000;
			sq1_swoffs = '0;
			sq1_swfr = '0;
			sq1_out <= 1'b0;

			sq1_suppressed <= 1'b1;

			sq1_sduty = '0;
			sweep_calculate = 1'b0;
			sweep_update = 1'b0;
			sq1_sweep_en = 1'b0;
			sweep_negate = 1'b0;

			if (is_gbc) begin
				sq1_len = '0;
			end

			sq1_trigger_r <= 1'b0;
		end
	end
end
always_comb begin : square1_comb
	localparam logic [0:7] duty_0 = 8'b0000_0001;
	localparam logic [0:7] duty_1 = 8'b1000_0001;
	localparam logic [0:7] duty_2 = 8'b1000_0111;
	localparam logic [0:7] duty_3 = 8'b0111_1110;
	sq1_dac_en = 1'b1;
	if ({sq1_svol, sq1_envsgn} == 5'b0_0000) begin
		sq1_dac_en = 1'b0;
	end

	if (sq1_out && !sq1_suppressed) begin
		sq1_wav = sq1_vol;
	end else begin
		sq1_wav = 4'b0000;
	end
end

always_ff @(posedge clk) begin : square2
	localparam logic [0:7] duty_0 = 8'b0000_0001;
	localparam logic [0:7] duty_1 = 8'b1000_0001;
	localparam logic [0:7] duty_2 = 8'b1000_0111;
	localparam logic [0:7] duty_3 = 8'b0111_1110;
	logic [10:0] sq2_fcnt;
	logic [2:0] sq2_phase;
	logic [6:0] sq2_len;
	logic [3:0] sq2_envcnt;  // Sq2 envelope timer count
	logic [1:0] sq2_sduty;  // Sq2 duty cycle shadow register
	logic [10:0] sq2_trigger_freq;
	logic [11:0] acc_fcnt;
	logic [7:0] tmp_volume;  // used in zombie mode
	if (reset) begin
		sq2_playing <= SS_Sound3[39];  // '0';
		sq2_fcnt = '0;
		sq2_phase = 3'd0;
		sq2_vol <= SS_Sound3[43:40];  // "0000";
		sq2_envcnt = 4'b0000;
		sq2_out <= 1'b0;

		sq2_suppressed <= 1'b1;
		sq2_sduty = '0;
		sq2_len = '0;
		sq2_trigger_r <= 1'b0;
		sq2_trigger_freq = '0;
	end else if (ce) begin
		if (sq2_lenchange) begin
			sq2_len = sq2_slen;
		end

		sq2_trigger_r <= sq2_trigger;

		if (snd_enable) begin
			if (en_snd4) begin
				// Sq2 frequency timer  Frequency = 131072/(2048-x) Hz
				if (sq2_playing) begin
					acc_fcnt = {1'b0, sq2_fcnt} + 12'd1;
					if (acc_fcnt[11]) begin
						sq2_suppressed <= 1'b0;
						if (sq2_phase < 7) begin
							sq2_phase = 3'(sq2_phase + 1);
						end else begin
							sq2_phase = 3'd0;
						end
						sq2_fcnt = sq2_freq;
						sq2_sduty = sq2_duty;  // only change duty after the sample is finished
					end else begin
						sq2_fcnt = acc_fcnt[10:0];
					end
				end

				case (sq2_sduty)
					2'b00: sq2_out <= duty_0[sq2_phase];
					2'b01: sq2_out <= duty_1[sq2_phase];
					2'b10: sq2_out <= duty_2[sq2_phase];
					2'b11: sq2_out <= duty_3[sq2_phase];
					default: ;
				endcase
			end

			// Length counter
			if (en_len || sq2_lenquirk) begin
				if (sq2_len > 7'd0 && sq2_lenchk) begin
					sq2_len = sq2_len - 7'd1;
				end
			end

			if (sq2_playing) begin

				// Envelope counter
				if (en_env && sq2_envper != 3'b000) begin

					sq2_envcnt = sq2_envcnt - 4'd1;  // decrement counter

					if (sq2_envcnt == 4'd0) begin
						if (sq2_envsgn) begin
							if (sq2_vol != 4'b1111) begin  // sq2_vol < 15
								sq2_vol <= sq2_vol + 4'd1;
							end
						end else begin
							if (sq2_vol != 4'b0000) begin  // sq2_vol > 0
								sq2_vol <= sq2_vol - 4'd1;
							end
						end

						// reload counter with period
						if (sq2_envper == 3'b000) begin
							sq2_envcnt = 4'b1000;  // set to 8
						end else begin
							sq2_envcnt = {1'b0, sq2_envper};  // set to period
						end
					end
				end

				// Check for end of playing conditions
				// if sq2_vol = X"0" 										 -- Volume == 0
				if (sq2_lenchk && sq2_len == 7'd0) begin  // Play length timer overrun
					sq2_playing <= 1'b0;
					sq2_envcnt = 4'b0000;
				end
			end

			if (((sq2_trigger_r && !sq2_trigger) || sq2_nr2change) && sq2_playing) begin  // falling edge of trigger

				// using sameboy's logic
				// "zombie" mode
				tmp_volume = {4'b0000, sq2_vol};

				if (sq2_envsgn) begin
					tmp_volume = tmp_volume + 8'd1;
				end

				if (sq2_envsgn ^ sq2_envsgn_old) begin
					tmp_volume = 8'h10 - tmp_volume;
				end

				if (sq2_envper != 3'b000 && sq2_envper_old == 3'b000 && tmp_volume != 8'b0000_0000 && !sq2_envsgn) begin
					tmp_volume = tmp_volume - 8'd1;
				end

				if (sq2_envper_old != 3'b000 && sq2_envsgn) begin
					tmp_volume = tmp_volume - 8'd1;
				end

				sq2_vol <= tmp_volume[3:0];
				// "zombie" mode

				// check if dac is enabled
				if (sq2_svol == 5'b0_0000 && !sq2_envsgn) begin  // dac disabled
					sq2_playing <= 1'b0;
				end
			end

			// if sound was triggered and already playing reset/stop frequency counter
			if (sq2_trigger && sq2_playing) begin
				sq2_fcnt = '0;
			end

			if (!sq2_trigger_r && sq2_trigger) begin  // rising edge of trigger
				sq2_trigger_freq = sq2_freq;  // keep copy of frequency to avoid change while delaying trigger
			end

			// Check sample trigger and start playing
			if (sq2_trigger_r && !sq2_trigger) begin  // falling edge of trigger

				// from sameboy:
				// Current sample index remains unchanged when restarting channels 1 or 2. It is only reset by turning the APU off.

				if (!sq2_playing) begin
					sq2_suppressed <= 1'b1;  // suppress 1st sample if channel wasn't active
				end

				sq2_vol <= sq2_svol;
				sq2_fcnt = sq2_trigger_freq;

				if (!(sq2_svol == 5'b0_0000 && !sq2_envsgn)) begin  // dac enabled
					sq2_playing <= 1'b1;
				end

				// reload envelope counter with period
				if (sq2_envper == 3'b000) begin
					sq2_envcnt = 4'b1000;  // set to 8
				end else begin
					sq2_envcnt = {1'b0, sq2_envper};  // set to period
				end

				if (sq2_len == 7'd0) begin  // trigger quirks
					if (sq2_lenchk && en_len_r) begin
						sq2_len = 7'b011_1111;  // 63
					end else begin
						sq2_len = 7'b100_0000;  // 64
					end
				end
			end
		end else begin
			sq2_playing <= 1'b0;
			sq2_fcnt = '0;
			sq2_phase = 3'd0;
			sq2_vol <= 4'b0000;
			sq2_envcnt = 4'b0000;
			sq2_out <= 1'b0;
			sq2_suppressed <= 1'b1;
			sq2_sduty = '0;

			if (is_gbc) begin
				sq2_len = '0;
			end

			sq2_trigger_r <= 1'b0;
		end
	end
end
always_comb begin : square2_comb
	localparam logic [0:7] duty_0 = 8'b0000_0001;
	localparam logic [0:7] duty_1 = 8'b1000_0001;
	localparam logic [0:7] duty_2 = 8'b1000_0111;
	localparam logic [0:7] duty_3 = 8'b0111_1110;
	sq2_dac_en = 1'b1;
	if ({sq2_svol, sq2_envsgn} == 5'b0_0000) begin
		sq2_dac_en = 1'b0;
	end

	if (sq2_out && !sq2_suppressed) begin
		sq2_wav = sq2_vol;
	end else begin
		sq2_wav = 4'b0000;
	end
end

always_ff @(posedge clk) begin : wave
	logic [10:0] wav_fcnt;
	logic [8:0] wav_len;
	logic wav_shift_r;
	logic wav_shift;

	logic [11:0] acc_fcnt;
	logic [10:0] wav_trigger_freq;
	if (reset) begin
		wav_wav_r <= SS_Sound3[49:46];  // "0000";
		wav_playing <= SS_Sound3[50];  // '0';
		wav_fcnt = '0;
		wav_shift_r = 1'b0;
		wav_index <= SS_Sound3[55:51];  // (others => '0');
		wav_access <= SS_Sound3[57:56];  // (others => '0');

		wav_len = '0;
		wav_trigger_r <= 1'b0;
		wav_trigger_freq = '0;
	end else if (ce) begin
		if (wav_lenchange) begin
			wav_len = wav_slen;
		end

		wav_trigger_r <= wav_trigger;

		if (snd_enable) begin
			if (wav_access > 2'd0) begin
				wav_access <= wav_access - 2'd1;
			end

			wav_shift = 1'b0;

			if (en_snd2) begin
				// Wave frequency timer Frequency = 4194304/(64*(2048-x)) Hz = 65536/(2048-x) Hz
				if (wav_playing) begin
					acc_fcnt = {1'b0, wav_fcnt} + 12'd1;
					if (acc_fcnt[11]) begin
						wav_shift = 1'b1;
						wav_fcnt = wav_freq;
					end else begin
						wav_fcnt = acc_fcnt[10:0];
					end
				end
			end

			if (wav_trigger_r && !wav_trigger) begin
				wav_index <= '0;
				wav_shift_r = 1'b0;
			end else begin
				// Rotate wave table on rising edge of wav_shift
				if (wav_shift && !wav_shift_r) begin
					wav_index <= wav_index + 5'd1;
					wav_wav_r <= wav_ram[wav_index + 5'd1];
					wav_access <= 2'b10;
				end
				wav_shift_r = wav_shift;
			end

			// Length counter
			if (en_len || wav_lenquirk) begin
				if (wav_len > 9'd0 && wav_lenchk) begin
					wav_len = wav_len - 9'd1;
				end
			end

			if (wav_playing) begin
				// Check for end of playing conditions
				if ((wav_lenchk && wav_len == 9'd0) || !wav_enable) begin
					wav_playing <= 1'b0;
				end
			end

			if (!wav_trigger_r && wav_trigger) begin  // rising edge of trigger
				wav_trigger_freq = wav_freq;  // keep copy of frequency to avoid change while delaying trigger
			end

			// Check sample trigger and start playing
			if (wav_trigger_r && !wav_trigger) begin
				wav_fcnt = wav_trigger_freq;

				wav_playing <= 1'b1;
				if (wav_len == 9'd0) begin  // trigger quirks
					if (wav_lenchk && en_len_r) begin
						wav_len = 9'b0_1111_1111;  // 255
					end else begin
						wav_len = 9'b1_0000_0000;  // 256
					end
				end
			end
		end else begin
			wav_wav_r <= 4'b0000;
			wav_playing <= 1'b0;
			wav_fcnt = '0;
			wav_shift_r = 1'b0;
			wav_index <= '0;
			wav_access <= '0;

			if (is_gbc) begin
				wav_len = '0;
			end

			wav_trigger_r <= 1'b0;
		end
	end
end
always_comb begin : wave_comb
	if (!wav_playing) begin
		wav_wav = '0;
	end else begin
		case (wav_volsh)
			2'b01: wav_wav = wav_wav_r;
			2'b10: wav_wav = {1'b0, wav_wav_r[3:1]};
			2'b11: wav_wav = {2'b00, wav_wav_r[3:2]};
			default: wav_wav = '0;
		endcase
	end
end
// Noise period    (calculated)
// 15 bits
// Noise envelope timer count
logic noi_out;
always_ff @(posedge clk) begin : noise
	logic [19:0] noi_period;
	logic [19:0] noi_fcnt;
	logic [14:0] noi_lfsr;
	logic [6:0] noi_len;
	logic [2:0] noi_envcnt;
	logic noi_xor;

	logic [7:0] tmp_volume;  // used in zombie mode

	// Sound processing
	if (reset) begin
		noi_playing <= SS_Sound3[58];  // '0';
		noi_fcnt = '0;
		noi_lfsr = '0;
		noi_vol <= SS_Sound3[62:59];  // "0000";
		noi_envcnt = 3'b000;
		noi_out = 1'b0;
		noi_len = '0;
		noi_trigger_r <= 1'b0;
	end else if (ce) begin
		if (noi_lenchange) begin
			noi_len = noi_slen;
		end

		// used to detect trigger negedge
		noi_trigger_r <= noi_trigger;

		if (!snd_enable) begin
			noi_playing <= 1'b0;
			noi_fcnt = '0;
			noi_lfsr = '0;
			noi_vol <= 4'b0000;
			noi_envcnt = 3'b000;
			noi_out = 1'b0;
			if (is_gbc) begin
				noi_len = '0;
			end

			noi_trigger_r <= 1'b0;
		end else begin
			// LFSR
			if (noi_playing && en_snd4) begin
				if (noi_fcnt == 20'd1) begin
					// Noise LFSR
					noi_xor = ~(noi_lfsr[0] ^ noi_lfsr[1]);
					noi_lfsr = {noi_xor, noi_lfsr[14:1]};

					if (noi_short) begin
						noi_lfsr[6] = noi_xor;
					end

					noi_out = noi_lfsr[0];
					noi_fcnt = noi_period;
				end else begin
					noi_fcnt = noi_fcnt - 20'd1;
				end
			end

			// Length counter
			if ((en_len || noi_lenquirk) && noi_lenchk) begin
				if (noi_len > 7'd0) begin
					noi_len = noi_len - 7'd1;
				end
			end

			// Check for end of playing conditions
			if (noi_lenchk && noi_len == 7'd0) begin
				noi_playing <= 1'b0;
			end

			// Envelope counter
			if (noi_playing && en_env && noi_envper != 3'b000) begin
				noi_envcnt = noi_envcnt - 3'd1;  // decrement counter

				if (noi_envcnt == 3'd0) begin
					if (noi_envsgn) begin
						if (noi_vol != 4'b1111) begin
							noi_vol <= noi_vol + 4'd1;
						end
					end else begin
						if (noi_vol != 4'b0000) begin
							noi_vol <= noi_vol - 4'd1;
						end
					end

					// reload counter with period
					noi_envcnt = noi_envper;
				end
			end

			// Zombie mode
			if (((!noi_trigger && noi_trigger_r) || noi_nr2change) && noi_playing) begin

				// using sameboy's logic
				tmp_volume = {4'b0000, noi_vol};

				if (noi_envsgn) begin
					tmp_volume = tmp_volume + 8'd1;
				end

				if (noi_envsgn ^ noi_envsgn_old) begin
					tmp_volume = 8'h10 - tmp_volume;
				end

				if (noi_envper != 3'b000 && noi_envper_old == 3'b000 && tmp_volume != 8'b0000_0000 && !noi_envsgn) begin
					tmp_volume = tmp_volume - 8'd1;
				end

				if (noi_envper_old != 3'b000 && noi_envsgn) begin
					tmp_volume = tmp_volume - 8'd1;
				end

				noi_vol <= tmp_volume[3:0];
			end

			// Calculate noise period
			if (noi_trigger || noi_freqchange) begin
				// Calculate LFSR clock period from frequency formula:
				// 	256 KiHz / (r * 2^S)
				// When r = 0, it is treated as 0.5 (i.e. 512 KiHz/2^S)
				// Here, the LFSR block frequency is 1 MiHz (en_snd4)
				// r = noi_div and S = noi_freqsh

				//  First, set period to 4*r, or 2 if r == 0
				noi_period = '0;
				noi_period[4:2] = noi_div;
				if (noi_div == 3'b000) begin
					noi_period[1] = 1'b1;
				end

				noi_period = noi_period << noi_freqsh;
				noi_fcnt = noi_period;
			end

			// Check sample trigger and start playing
			if (noi_trigger_r && !noi_trigger) begin  // falling edge of trigger
				noi_playing <= 1'b1;
				noi_vol <= noi_svol;
				noi_lfsr = '0;
				noi_envcnt = noi_envper;

				if (noi_len == 7'd0) begin  // trigger quirks
					if (noi_lenchk && en_len_r) begin
						noi_len = 7'b011_1111;  // 63
					end else begin
						noi_len = 7'b100_0000;  // 64
					end
				end
			end

			if ({noi_svol, noi_envsgn} == 5'b0_0000) begin  // dac disabled, disable channel
				noi_playing <= 1'b0;
			end
		end
	end
end
always_comb begin : noise_comb
	noi_dac_en = 1'b1;
	if ({noi_svol, noi_envsgn} == 5'b0_0000) begin
		noi_dac_en = 1'b0;
	end

	if (noi_out) begin
		noi_wav = noi_vol;
	end else begin
		noi_wav = 4'b0000;
	end
end

// Analog hardware emulation

apu_dac sq1_dac (
	.clk       (clk),
	.ce        (ce),
	.dac_en    (sq1_dac_en),
	.dac_invert(~remove_pops),
	.dac_input (sq1_wav),
	.dac_output(sq1_dac_out)
);
apu_dac sq2_dac (
	.clk       (clk),
	.ce        (ce),
	.dac_en    (sq2_dac_en),
	.dac_invert(~remove_pops),
	.dac_input (sq2_wav),
	.dac_output(sq2_dac_out)
);
apu_dac wav_dac (
	.clk       (clk),
	.ce        (ce),
	.dac_en    (wav_enable),
	.dac_invert(~remove_pops),
	.dac_input (wav_wav),
	.dac_output(wav_dac_out)
);
apu_dac noi_dac (
	.clk       (clk),
	.ce        (ce),
	.dac_en    (noi_dac_en),
	.dac_invert(~remove_pops),
	.dac_input (noi_wav),
	.dac_output(noi_dac_out)
);

always_comb begin : mixer
	logic signed [10:0] snd_left_in;
	logic signed [10:0] snd_right_in;
	logic signed [15:0] snd_tmp;
	logic signed [8:0] wav_analog;
	snd_left_in = '0;
	snd_right_in = '0;
	for (int k = 0; k <= 3; k++) begin
		case (k)
			0: begin
				wav_analog = sq1_dac_out;
			end
			1: begin
				wav_analog = sq2_dac_out;
			end
			2: begin
				wav_analog = wav_dac_out;
			end
			3: begin
				wav_analog = noi_dac_out;
			end
			default: ;
		endcase

		if (ch_map[k]) begin
			snd_right_in = snd_right_in + wav_analog;
		end

		if (ch_map[k + 4]) begin
			snd_left_in = snd_left_in + wav_analog;
		end
	end

	snd_tmp = 16'(snd_right_in) * 16'($signed({2'b00, ch_vol[2:0]} + 1'b1));
	if (remove_pops) begin
		snd_right = $unsigned(snd_tmp << 1);  // Compensate lower volume
	end else begin
		snd_right = snd_tmp;
	end

	snd_tmp = 16'(snd_left_in) * 16'($signed({2'b00, ch_vol[6:4]} + 1'b1));
	if (remove_pops) begin
		snd_left = $unsigned(snd_tmp << 1);
	end else begin
		snd_left = snd_tmp;
	end
end

endmodule

module apu_dac (
	input  logic clk,
	input  logic ce,
	input  logic dac_en,
	input  logic dac_invert,
	input  logic [3:0] dac_input,
	output logic signed [8:0] dac_output
);
// Analog value has range [-256, 255], which will decay to zero when a DAC is disabled.
// Sameboy uses a DAC decay speed tick of every 50 us, with 120 amplitude steps => Total decay in 6 ms.
// For a 6 ms decay from max output (255), we want to tick the analog value down every ~100 clock cycles (f_clk = 4.19 MHz).
logic [6:0] dac_decay_timer = 7'd0;
localparam int DAC_DECAY_PERIOD = 100;  // Tick rate 41.5 kHz, full decay  6.1 ms
logic signed [8:0] dac_analog;

// Convert a DAC input code to a pseudo-analog value
function automatic logic signed [8:0] dac_out(input logic [3:0] wav, input logic invert);
	if (invert) begin
		return $signed({wav ^ 4'b0111, 5'b0_0000});  // 0xF = -256, 0x0 = 224.
	end else begin
		return $signed({1'b0, wav, 4'b0000});  // 0xF = 240, 0x0 = 0.
	end
endfunction
assign dac_output = dac_analog;

always_ff @(posedge clk) begin : timers
	if (ce) begin
		if (dac_en) begin
			dac_decay_timer <= 7'd100;
		end else begin
			if (dac_decay_timer > 0) begin
				dac_decay_timer <= 7'(dac_decay_timer - 1);
			end else begin
				dac_decay_timer <= 7'd100;  // Automatically reset timer while DAC disabled.
			end
		end
	end
end

always_ff @(posedge clk) begin
	if (ce) begin
		if (dac_en) begin
			dac_analog <= dac_out(dac_input, dac_invert);
		end else if (dac_decay_timer == 0) begin
			if (dac_analog < 9'sd0) begin
				dac_analog <= dac_analog + 9'sd1;
			end else if (dac_analog > 9'sd0) begin
				dac_analog <= dac_analog - 9'sd1;
			end
		end
	end
end
endmodule
