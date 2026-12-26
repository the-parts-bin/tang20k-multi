// video_vicii_656x, ported to SystemVerilog by tools/vhdl2sv from
// C64Nano (MiSTle-Dev), commit ab2c993d92298a59f233bfb4d396ca83ab4baac2, GPL-3.0
// -----------------------------------------------------------------------
//
//                                 FPGA 64
//
//     A fully functional commodore 64 implementation in a single FPGA
//
// -----------------------------------------------------------------------
// Peter Wendrich (pwsoft@syntiac.com)
// http://www.syntiac.com/fpga64.html
// -----------------------------------------------------------------------
//
// VIC-II - Video Interface Chip no 2
//
// -----------------------------------------------------------------------
// Dar 08/03/2014 : shift hsync to sprite #3
// -----------------------------------------------------------------------

module video_vicii_656x #(
	parameter logic registeredAddress,
	parameter logic emulateRefresh = 1'b0,
	parameter logic emulateLightpen = 1'b0,
	parameter logic emulateGraphics = 1'b1
) (
	input  logic clk,
	// phi = 0 is VIC cycle
	// phi = 1 is CPU cycle (only used by VIC when BA is low)
	input  logic phi,
	input  logic enaData,
	input  logic enaPixel,

	input  logic baSync,
	output logic ba,
	output logic ba_dma,

	input  logic mode6569,  // PAL 63 cycles and 312 lines
	input  logic mode6567old,  // old NTSC 64 cycles and 262 line
	input  logic mode6567R8,  // new NTSC 65 cycles and 263 line
	input  logic mode6572,  // PAL-N 65 cycles and 312 lines

	input  logic turbo_en,
	output logic turbo_state,

	input  logic [1:0] variant,  // 00 - NMOS, 01 - HMOS, 10 - old HMOS
	input  logic reset,
	input  logic cs,
	input  logic we,
	input  logic lp_n,

	input  logic [5:0] aRegisters,
	input  logic [7:0] diRegisters,

	input  logic [7:0] di,
	input  logic [3:0] diColor,
	output logic [7:0] do_,

	output logic [13:0] vicAddr,
	output logic irq_n,

	// Video output
	output logic hSync,
	output logic vSync,
	output logic [3:0] colorIndex,

	// Debug outputs
	output logic [9:0] debugX,
	output logic [8:0] debugY,
	output logic vicRefresh,
	output logic addrValid
);
typedef enum logic [3:0] {
	cycleRefresh1, cycleRefresh2, cycleRefresh3, cycleRefresh4, cycleRefresh5,
	cycleIdle1, cycleIdle2, cycleChar, cycleCalcSprites, cycleSpriteBa1,
	cycleSpriteBa2, cycleSpriteBa3, cycleSpriteA, cycleSpriteB
} vicCycles;

localparam int PIX_DELAY = 6;

// State machine
logic lastLineFlag;  // True for on last line of the frame.
vicCycles vicCycle = cycleRefresh1;
logic [2:0] sprite = 3'b000;
logic shiftChars;
logic shiftLoadEna;
logic idle = 1'b1;
logic rasterIrqDone;  // Only one interrupt each rasterLine
logic rasterEnable;

// BA signal
logic badLine;  // true if we have a badline condition
logic baLoc;
logic [2:0] baCnt;

logic baChars;
logic baSprite04;
logic baSprite15;
logic baSprite26;
logic baSprite37;
logic baSpriteLast;

// Memory refresh cycles
logic [7:0] refreshCounter;

// User registers
logic [7:0] MXL [0:7];  // Sprite X
logic [7:0] MXH;
logic [7:0] MY [0:7];  // Sprite Y
logic [7:0] ME;  // Sprite enable
logic [7:0] MXE;  // Sprite X expansion
logic [7:0] MYE;  // Sprite Y expansion
logic [7:0] MPRIO;  // Sprite priority

logic [7:0] MC;  // sprite multi color
logic [7:0] MCDelay;  // sprite multi color
logic [7:0] MCColorDelay;
logic [7:0] MCColor;  // sprite multi color switch for color decoding

// mode
logic BMM;  // Bitmap mode
logic BMMDelay;
logic ECM;  // Extended color mode
logic ECMDelay;
logic MCM;  // Multi color mode
logic MCMDelay;
logic DEN;  // DMA enable
logic RSEL;  // Visible rows selection (24/25)
logic CSEL;  // Visible columns selection (38/40)

logic RES;

logic [13:10] VM;
logic [13:11] CB;

logic [3:0] EC;  // border color
logic [3:0] B0C;  // background color 0
logic [3:0] B1C;  // background color 1
logic [3:0] B2C;  // background color 2
logic [3:0] B3C;  // background color 3
logic [3:0] MM0;  // sprite multicolor 0
logic [3:0] MM1;  // sprite multicolor 1
logic [3:0] spriteColors [7:0];

// borders and blanking
logic MainBorder;
logic TBBorder;
logic setTBBorder;
logic hBlack;
logic vBlanking;
logic hBlanking;
logic [2:0] xscroll;
logic [2:0] yscroll;
logic [8:0] rasterCmp;

// Address generator
logic [13:0] vicAddrReg;
logic [13:0] vicAddrLoc;

// Address counters
logic [9:0] ColCounter = '0;  // VC
logic [9:0] ColRestart = '0;  // VCBASE
logic [2:0] RowCounter = '0;

// IRQ Registers
logic IRST = 1'b0;
logic ERST = 1'b0;
logic IMBC = 1'b0;
logic EMBC = 1'b0;
logic IMMC = 1'b0;
logic EMMC = 1'b0;
logic ILP = 1'b0;
logic ELP = 1'b0;
logic IRQ;

// Collision detection registers
logic [7:0] collision;
logic [7:0] M2M;  // Sprite to sprite collision
logic [7:0] M2D;  // Sprite to character collision
logic [7:0] M2DDelay;  // Sprite to character collision
logic M2Mhit;
logic M2Dhit;
logic M2MClr;  // collision register clear flag

// Raster counters
logic [9:0] rasterX = '0;
logic [8:0] rasterY = '0;
logic [8:0] rasterY_next;
logic cycleLast;
logic cycleLastDelay;
logic [9:0] rasterXDelay;

// Light pen
logic lightPenHit;
logic [7:0] lpX;
logic [7:0] lpY;

// IRQ Resets
logic resetLightPenIrq;
logic resetIMMC;
logic resetIMBC;
logic resetRasterIrq;

// Character generation
logic [11:0] charStore [38:0];
logic [11:0] nextChar;
// Char/Pixels pair waiting to be shifted
logic [11:0] waitingChar;
logic [11:0] waitingChar_r;
logic [7:0] waitingPixels;
logic [7:0] waitingPixels_r;
// Stores colorinfo and the Pixels that are currently in shift register
logic [11:0] shiftingChar;
logic [11:0] shiftingChar_d;
logic [7:0] shiftingPixels;
logic [1:0] currentPixels;
logic [1:0] currentPixels_d;
logic shifting_ff;  // Multicolor shift-regiter status bit.

// Sprite work registers
logic [7:0] MPtr;  // sprite base pointer
logic [23:0] MPixels [0:7];  // Sprite 24 bit shift register
logic [15:0] MPixelStore;  // Store fetched sprite bytes until ready to load into the shift register
logic MActive [0:7];  // Sprite is active
logic MActive_next [0:7];  // Sprite is active combinatorial
logic MDMA [0:7];  // Sprite DMA is enabled
logic MDMA_next [0:7];  // Sprite DMA is enabled combinatorial
logic [5:0] MCnt [0:7];
logic [5:0] MCnt_next [0:7];
logic [5:0] MCBase [0:7];
logic [5:0] MCBase_next [0:7];
logic [7:0] MXE_ff;  // Sprite X expansion flipflop
logic [7:0] MYE_ff;  // Sprite Y expansion flipflop
logic [7:0] MYE_ff_next;  // Sprite Y expansion flipflop combinatorial
logic [7:0] MC_ff;  // controls sprite shift-register in multicolor
logic MShift_stop [0:7];  // Stop sprite shifting flag
logic [1:0] MCurrentPixel_r [0:7];
logic [1:0] MCurrentPixel [0:7];

// Current colors and pixels
logic pixelBgFlag;  // For collision detection

// Read/Write lines
logic we_r;
logic rd_r;
logic [5:0] addr_r;
logic [7:0] di_r;

logic myWr_phi1;
logic myWr_a;
logic myWr_b;
logic myWr_c;
logic myRd;

logic turbo_reg;
// -----------------------------------------------------------------------
// Ouput signals
// -----------------------------------------------------------------------
assign ba = baLoc;
assign vicAddr = registeredAddress ? vicAddrReg : vicAddrLoc;
assign hSync = hBlanking;
assign vSync = vBlanking;
assign irq_n = ~IRQ;
assign turbo_state = turbo_reg;

// -----------------------------------------------------------------------
// chip-select signals and data/address bus latch
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (phi) begin
		we_r <= cs & we;
		rd_r <= cs & ~we;
		addr_r <= aRegisters;
		di_r <= diRegisters;
	end
end

assign myWr_phi1 = cs & phi & we;
assign myWr_a = we_r && enaPixel && rasterX[2:0] == 3'b011;
assign myWr_b = we_r && enaPixel && rasterX[2:0] == 3'b100;
assign myWr_c = we_r && enaPixel && rasterX[2:0] == 3'b101;
// timing of the read is only important for the collision register reads
assign myRd = cs && phi && !we && enaPixel && rasterX[1:0] == 2'b01;

// -----------------------------------------------------------------------
// debug signals
// -----------------------------------------------------------------------
assign debugX = rasterXDelay;
assign debugY = rasterY;

// -----------------------------------------------------------------------
// Badline condition
// -----------------------------------------------------------------------
always_comb begin
	badLine = 1'b0;
	if (rasterY[2:0] == yscroll && rasterEnable) begin
		badLine = 1'b1;
	end
end

// -----------------------------------------------------------------------
// BA=low counter
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (!baLoc) begin
		if (!phi && enaData && !baCnt[2]) begin
			baCnt <= baCnt + 3'd1;
		end
	end else begin
		baCnt <= '0;
	end
end

// -----------------------------------------------------------------------
// Calculate lastLineFlag
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : p4
	logic [8:0] rasterLines;
	lastLineFlag <= 1'b0;

	rasterLines = 9'd311;  // PAL
	if (mode6567old) begin
		rasterLines = 9'd261;  // NTSC (R7 and earlier have 262 lines)
	end
	if (mode6567R8) begin
		rasterLines = 9'd262;  // NTSC (R8 and newer have 263 lines)
	end
	if (rasterY == 9'(rasterLines)) begin
		lastLineFlag <= 1'b1;
	end
end

// -----------------------------------------------------------------------
// State machine
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : vicStateMachine
	if (enaData && !baSync) begin
		if (!phi) begin
			case (vicCycle)
				cycleRefresh1: vicCycle <= cycleRefresh2;
				cycleRefresh2: vicCycle <= cycleRefresh3;
				cycleRefresh3: vicCycle <= cycleRefresh4;  // X=0..7 on this cycle
				cycleRefresh4: vicCycle <= cycleRefresh5;
				cycleRefresh5: vicCycle <= cycleChar;
				cycleChar: begin
					if (rasterX[9:3] == 7'b010_1000) begin
						if (mode6569 || mode6572) begin  // PAL/PAL-N
							vicCycle <= cycleCalcSprites;
						end
						if (mode6567R8 || mode6567old) begin  // New/Old NTSC
							vicCycle <= cycleIdle1;
						end
					end
				end
				// NTSC adds an idle cycle before sprite 0; 6567R8 also adds one after sprite 7.
				cycleIdle1: vicCycle <= cycleCalcSprites;
				cycleIdle2: vicCycle <= cycleRefresh1;
				cycleCalcSprites: vicCycle <= cycleSpriteBa1;
				cycleSpriteBa1: vicCycle <= cycleSpriteBa2;
				cycleSpriteBa2: vicCycle <= cycleSpriteBa3;
				default: ;
			endcase
		end else begin
			case (vicCycle)
				cycleSpriteBa3: vicCycle <= cycleSpriteA;
				cycleSpriteA: begin
					vicCycle <= cycleSpriteB;
				end
				cycleSpriteB: begin
					vicCycle <= cycleSpriteA;
					if (sprite == 3'd7) begin
						vicCycle <= cycleRefresh1;
						if (mode6567R8) begin
							vicCycle <= cycleIdle2;
						end
					end
				end
				default: ;
			endcase
		end
	end
end

// -----------------------------------------------------------------------
// Iterate through all sprites.
// Only used when state-machine above is in any sprite cycles.
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (phi && enaData && vicCycle == cycleSpriteB && !baSync) begin
		sprite <= sprite + 3'd1;
	end
end

// -----------------------------------------------------------------------
// Address generator
// -----------------------------------------------------------------------
always_comb begin
	//
	// Default case ($3FFF fetches)
	vicAddrLoc = '1;
	if (!idle && shiftChars) begin
		if (BMM) begin
			vicAddrLoc = {CB[13], ColCounter, RowCounter};
		end else begin
			vicAddrLoc = {CB, nextChar[7:0], RowCounter};
		end
	end

	case (vicCycle)
		cycleRefresh1, cycleRefresh2, cycleRefresh3, cycleRefresh4, cycleRefresh5: begin
			if (emulateRefresh) begin
				vicAddrLoc = {6'b11_1111, refreshCounter};
			end else begin
				vicAddrLoc = 'x;
			end
		end
		cycleSpriteBa1, cycleSpriteBa2, cycleSpriteBa3: begin
			vicAddrLoc = '1;
		end
		cycleSpriteA: begin
			if (phi) begin
				if (MDMA_next[sprite]) begin
					vicAddrLoc = {MPtr, MCnt[sprite]};
				end
			end else begin
				vicAddrLoc = {VM, 7'b111_1111, sprite};
			end
		end
		cycleSpriteB: begin
			if (MDMA_next[sprite]) begin
				vicAddrLoc = {MPtr, MCnt[sprite]};
			end
		end
		default: begin
			// 6567R8 idle slots read $3FFF, including in extended color mode.
			if (ECM && !(mode6567R8 && (vicCycle == cycleIdle2 || vicCycle == cycleCalcSprites))) begin
				vicAddrLoc[10:9] = 2'b00;
			end
			if (phi) begin
				vicAddrLoc = {VM, ColCounter};
			end
		end
	endcase
end

// Registered address
always_ff @(posedge clk) begin
	vicAddrReg <= vicAddrLoc;
end

// -----------------------------------------------------------------------
// Character storage
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (enaData && shiftChars && phi) begin
		if (!baChars) begin
			nextChar[7:0] <= di;
			nextChar[11:8] <= diColor;
		end else begin
			nextChar <= charStore[38];
		end
		for (int i = 38; i >= 1; i--) begin
			charStore[i] <= charStore[i - 1];
		end
		charStore[0] <= nextChar;
	end
end

// -----------------------------------------------------------------------
// Sprite base pointer (MPtr)
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (!phi && enaData && vicCycle == cycleSpriteA) begin
		MPtr <= '1;
		if (MActive_next[sprite]) begin
			MPtr <= di;
		end

		// If refresh counter is not emulated we don't care about
		// MPtr having the correct value in idle state.
		if (!emulateRefresh) begin
			MPtr <= di;
		end
	end
end

// -----------------------------------------------------------------------
// Refresh counter
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	vicRefresh <= 1'b0;
	case (vicCycle)
		cycleRefresh1, cycleRefresh2, cycleRefresh3, cycleRefresh4, cycleRefresh5: begin
			vicRefresh <= 1'b1;
			if (!phi && enaData && !baSync) begin
				refreshCounter <= refreshCounter - 8'd1;
			end
		end
		default: ;
	endcase
	if (lastLineFlag) begin
		refreshCounter <= '1;
	end
end

// -----------------------------------------------------------------------
// Generate Raster Enable
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	// Enable screen and character display.
	// This is only possible in line 48 on the VIC-II.
	// On other lines any DEN changes are ignored.
	if (rasterY == 9'd48 && DEN) begin
		rasterEnable <= 1'b1;
	end
	if (rasterY == 9'd248) begin
		rasterEnable <= 1'b0;
	end
end

// -----------------------------------------------------------------------
// BA generator (Text/Bitmap)
// -----------------------------------------------------------------------
//
// For Text/Bitmap BA goes low 3 cycles before real access. So BA starts
// going low during refresh2 state. See diagram below for timing:
//
// X               0  0  0  0  0
//                 0  0  0  0  1
//                 0  4  8  C  0
//
// phi ___   ___   ___   ___   ___   ___   ___   ___...
//        ___   ___   ___   ___   ___   ___   ___   ...
//
//          |     |     |     |     |     |     |...
//     rfr2  rfr3  rfr4  rfr5  char1 char2 char3
//
// BA _______
//        \\\_______________________________________
//          |  1  |  2  |  3  |
//
// BACnt 000  001 | 010 | 011 | 100   100   100  ...
//
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (!phi) begin
		baChars <= 1'b1;
		case (vicCycle)
			cycleRefresh2, cycleRefresh3, cycleRefresh4, cycleRefresh5: begin
				if (badLine) begin
					baChars <= 1'b0;
				end
			end
			default: begin
				if (rasterX[9:3] < 7'b010_1001 && badLine) begin
					baChars <= 1'b0;
				end
			end
		endcase
	end
end

// -----------------------------------------------------------------------
// BA generator (Sprites)
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (!phi) begin
		if (sprite == 3'd1) begin
			baSprite04 <= 1'b1;
		end
		if (sprite == 3'd2) begin
			baSprite15 <= 1'b1;
		end
		if (sprite == 3'd3) begin
			baSprite26 <= 1'b1;
		end
		if (sprite == 3'd4) begin
			baSprite37 <= 1'b1;
		end
		if (sprite == 3'd5) begin
			baSprite04 <= 1'b1;
		end
		if (sprite == 3'd6) begin
			baSprite15 <= 1'b1;
		end
		if (sprite == 3'd7) begin
			baSprite26 <= 1'b1;
		end
		if (vicCycle == cycleIdle2 || vicCycle == cycleRefresh1) begin
			baSprite37 <= 1'b1;
			baSpriteLast <= baSpriteLast & baSprite37;
		end
		if (vicCycle == cycleRefresh3) begin
			baSprite37 <= 1'b1;
			baSpriteLast <= 1'b1;
		end

		if (MDMA_next[0] && (vicCycle == cycleCalcSprites || vicCycle == cycleSpriteBa1)) begin
			baSprite04 <= 1'b0;
		end
		if (MDMA[1] && vicCycle == cycleSpriteBa2) begin
			baSprite15 <= 1'b0;
		end
		if (MDMA[2] && vicCycle == cycleSpriteB && sprite == 3'd0) begin
			baSprite26 <= 1'b0;
		end
		if (MDMA[3] && vicCycle == cycleSpriteB && sprite == 3'd1) begin
			baSprite37 <= 1'b0;
		end
		if (MDMA[4] && vicCycle == cycleSpriteB && sprite == 3'd2) begin
			baSprite04 <= 1'b0;
		end
		if (MDMA[5] && vicCycle == cycleSpriteB && sprite == 3'd3) begin
			baSprite15 <= 1'b0;
		end
		if (MDMA[6] && vicCycle == cycleSpriteB && sprite == 3'd4) begin
			baSprite26 <= 1'b0;
		end
		if (MDMA[7] && vicCycle == cycleSpriteB && sprite == 3'd5) begin
			baSprite37 <= 1'b0;
		end
	end
end
assign baLoc = baChars & baSprite04 & baSprite15 & baSprite26 & baSprite37;
assign ba_dma = (!baSpriteLast || vicCycle == cycleRefresh3) && badLine;

// -----------------------------------------------------------------------
// Address valid?
// -----------------------------------------------------------------------
always_comb begin
	addrValid = 1'b0;
	if (!phi || baCnt[2]) begin
		addrValid = 1'b1;
	end
end

// -----------------------------------------------------------------------
// Generate ShiftChars and ShiftLoadEna flags
// -----------------------------------------------------------------------
always_comb begin
	shiftChars = 1'b0;
	if (rasterX[9:3] > 7'b000_0001 && rasterX[9:3] <= 7'b010_1001) begin
		shiftChars = 1'b1;
	end
	shiftLoadEna = 1'b0;
	if (rasterXDelay[9:3] > 7'b000_0001 && rasterXDelay[9:3] <= 7'b010_1010) begin
		shiftLoadEna = 1'b1;
	end
end

// -----------------------------------------------------------------------
// RowCounter and ColCounter
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (!phi && enaData && !baSync) begin
		// 4. VC and VMLI are incremented after each g-access in display state.
		if (shiftChars && !idle) begin
			ColCounter <= ColCounter + 10'd1;
		end

		case (vicCycle)
			cycleRefresh4: begin
				// 2. In the first phase of cycle 14 of each line, VC is loaded from VCBASE
				// (VCBASE->VC) and VMLI is cleared. If there is a Bad Line Condition in
				// this phase, RC is also reset to zero.
				ColCounter <= ColRestart;
				if (badLine) begin
					RowCounter <= '0;
				end
			end
			cycleSpriteBa2, cycleSpriteA: begin
				// RC/VCBASE update in cycle 58; 6567R8 sprite 0 starts one cycle later.
				if ((mode6567R8 && vicCycle == cycleSpriteBa2) || (!mode6567R8 && vicCycle == cycleSpriteA && sprite == 3'd0)) begin
					if (RowCounter == 3'd7) begin
						ColRestart <= ColCounter;
						idle <= 1'b1;
					end else begin
						RowCounter <= RowCounter + 3'd1;
					end
					if (badLine) begin
						RowCounter <= RowCounter + 3'd1;
					end
				end
			end
			default: ;
		endcase
		if (lastLineFlag) begin
			// 1. Once somewhere outside of the range of raster lines $30-$f7 (i.e.
			// outside of the Bad Line range), VCBASE is reset to zero. This is
			// presumably done in raster line 0, the exact moment cannot be determined
			// and is irrelevant.
			ColRestart <= '0;
		end

		// Set display mode (leave idle-mode) as soon as
		// there is a badline condition.
		if (badLine) begin
			idle <= 1'b0;
		end
	end
end

// -----------------------------------------------------------------------
// X/Y Raster counter
// -----------------------------------------------------------------------
// 6567R8 starts the raster line with sprite 3's second data cycle.
assign cycleLast = 
	mode6567R8 ? vicCycle == cycleSpriteA && sprite == 3'd3 :
	vicCycle == cycleSpriteB && sprite == 3'd2;
assign rasterY_next = lastLineFlag ? '0 : rasterY + 9'd1;

always_ff @(posedge clk) begin : rasterCounters
	if (enaPixel) begin
		rasterX[2:0] <= rasterX[2:0] + 3'd1;
		rasterXDelay <= rasterXDelay + 10'd1;
		if (rasterX == 10'd5) begin
			rasterXDelay <= '0;
		end
	end
	if (!phi && enaData && !baSync) begin
		rasterX[9:3] <= rasterX[9:3] + 7'd1;
		rasterX[2:0] <= '0;
		if (vicCycle == cycleRefresh3) begin
			rasterX <= '0;
		end
	end
	if (phi && enaData && !baSync) begin
		cycleLastDelay <= 1'b0;
		if (lastLineFlag) begin
			cycleLastDelay <= cycleLast;
		end
		if ((lastLineFlag && cycleLastDelay) || (!lastLineFlag && cycleLast)) begin
			rasterY <= rasterY_next;
		end
	end
end

// -----------------------------------------------------------------------
// Raster IRQ
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin
	if (phi && enaData && !baSync && ((lastLineFlag && cycleLastDelay) || (!lastLineFlag && cycleLast))) begin
		rasterIrqDone <= 1'b0;
	end
	if (resetRasterIrq) begin
		IRST <= 1'b0;
	end
	if (!rasterIrqDone && rasterY == rasterCmp) begin
		rasterIrqDone <= 1'b1;
		IRST <= 1'b1;
	end
end

// -----------------------------------------------------------------------
// Light pen
// -----------------------------------------------------------------------
// On a negative edge on the LP input, the current position of the raster beam
// is latched in the registers LPX ($d013) and LPY ($d014). LPX contains the
// upper 8 bits (of 9) of the X position and LPY the lower 8 bits (likewise of
// 9) of the Y position. So the horizontal resolution of the light pen is
// limited to 2 pixels.

// Only one negative edge on LP is recognized per frame. If multiple edges
// occur on LP, all following ones are ignored. The trigger is not released
// until the next vertical blanking interval.
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : lightPen
	if (emulateLightpen) begin
		if (resetLightPenIrq) begin
			// Reset light pen interrupt
			ILP <= 1'b0;
		end
		if (lastLineFlag) begin
			// Reset lightpen state at beginning of frame
			lightPenHit <= 1'b0;
		end else if (!lightPenHit && !lp_n) begin
			// One hit/frame
			lightPenHit <= 1'b1;
			// Toggle Interrupt
			ILP <= 1'b1;
			// Store position of beam
			lpX <= rasterX[8:1];
			lpY <= rasterY[7:0];
		end
	end else begin
		ILP <= 1'b0;
		lpX <= '1;
		lpY <= '1;
	end
end

// -----------------------------------------------------------------------
// VSync
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : doVBlanking
	logic [8:0] rasterBlank;
	rasterBlank = 9'd300;
	if (mode6567old | mode6567R8) begin
		rasterBlank = 9'd12;
	end
	vBlanking <= 1'b0;
	if (rasterY == 9'(rasterBlank)) begin
		vBlanking <= 1'b1;
	end
end

// -----------------------------------------------------------------------
// HSync
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : doHBlanking
	if (enaPixel) begin
		if (sprite == 3'd2) begin
			hBlack <= 1'b1;
		end
		if (vicCycle == cycleRefresh1) begin
			hBlack <= 1'b0;
		end
		if (rasterX == 10'd396) begin  // from VIC II datasheet
			hBlanking <= 1'b1;
		end else if (rasterX == 10'd496) begin  // from VIC II datasheet
			hBlanking <= 1'b0;
		end
	end
end

// -----------------------------------------------------------------------
// Borders
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : calcBorders
	logic newTBBorder;
	if (enaPixel) begin
		newTBBorder = TBBorder;
		// 1. If the X coordinate reaches the right comparison value, the main border
		//   flip flop is set (comparison values are from VIC II datasheet).
		if ((rasterX == 10'd342 && !CSEL) || (rasterX == 10'd351 && CSEL)) begin
			MainBorder <= 1'b1;
		end
		// 2. If the Y coordinate reaches the bottom comparison value in cycle 63, the
		// vertical border flip flop is set. FIX: compare during the whole line, but set at cycle 63
		// 3. If the Y coordinate reaches the top comparison value in cycle 63 and the
		// DEN bit in register $d011 is set, the vertical border flip flop is
		// reset. FIX: compare during the whole line and act immediately
		if ((rasterY == 9'd247 && !RSEL) || (rasterY == 9'd251 && RSEL)) begin
			setTBBorder <= 1'b1;
		end
		if (((rasterY == 9'd55 && !RSEL) || (rasterY == 9'd51 && RSEL)) && DEN) begin
			newTBBorder = 1'b0;
		end
		if (cycleLast) begin
			if (setTBBorder) begin
				newTBBorder = 1'b1;
				setTBBorder <= 1'b0;
			end
		end
		if ((rasterX == 10'd38 && !CSEL) || (rasterX == 10'd31 && CSEL)) begin
			// 4. If the X coordinate reaches the left comparison value and the Y
			// coordinate reaches the bottom one, the vertical border flip flop is set.
			// FIX: act on the already triggered condition
			if (setTBBorder) begin
				newTBBorder = 1'b1;
				setTBBorder <= 1'b0;
			end
			// 5. If the X coordinate reaches the left comparison value and the Y
			// coordinate reaches the top one and the DEN bit in register $d011 is set,
			// the vertical border flip flop is reset.
			if (((rasterY == 9'd55 && !RSEL) || (rasterY == 9'd51 && RSEL)) && DEN) begin
				newTBBorder = 1'b0;
			end
			// 6. If the X coordinate reaches the left comparison value and the vertical
			// border flip flop is not set, the main flip flop is reset.
			if (!newTBBorder && !setTBBorder) begin
				MainBorder <= 1'b0;
			end
		end
		TBBorder <= newTBBorder;
	end
end

// -----------------------------------------------------------------------
// Pixel generator for Text/Bitmap screen
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : calcBitmap
	logic multiColor;
	if (enaPixel) begin
		//
		// Toggle flipflop for multicolor 2-bits shift.
		shifting_ff <= ~shifting_ff;

		//
		// Multicolor mode is active with MCM, but for character
		// mode it depends on bit3 of color ram too.
		multiColor = MCM & (BMM | ECM | shiftingChar[11]);

		// store the waiting values to be ready at the start of the delayed cell matrix,
		// otherwise they'll be overwritten too soon
		if (rasterXDelay[2:0] == 3'b111) begin
			waitingChar_r <= waitingChar;
			waitingPixels_r <= waitingPixels;
		end

		//
		// Reload shift register when xscroll=rasterX
		// otherwise shift pixels
		if (shiftLoadEna && xscroll == rasterXDelay[2:0]) begin
			shifting_ff <= 1'b0;
			shiftingChar <= waitingChar_r;
			shiftingPixels <= waitingPixels_r;
			currentPixels <= waitingPixels_r[7:6];
		end else begin
			shiftingPixels <= {shiftingPixels[6:0], 1'b0};
			if (!multiColor || shifting_ff) begin
				currentPixels <= shiftingPixels[6:5];
			end
		end

		//
		// Calculate if pixel is in foreground or background
		pixelBgFlag <= currentPixels[1];

		currentPixels_d <= currentPixels;
		shiftingChar_d <= shiftingChar;
		MCMDelay <= MCM;
		ECMDelay <= ECM;
		BMMDelay <= BMM;
	end

	//
	// Store fetched pixels, until current pixels are displayed
	// and shift-register is empty.
	if (enaData && !phi) begin
		// Store the characters until shiftregister is empty
		waitingPixels <= '0;
		if (shiftChars) begin
			waitingPixels <= di;
			waitingChar <= '0;
			if (!idle) begin
				waitingChar <= nextChar;
			end
		end
	end
end

// -----------------------------------------------------------------------
// Sprite byte counter
// Y expansion flipflop
// -----------------------------------------------------------------------

always_comb begin
	MCBase_next = MCBase;
	MDMA_next = MDMA;
	MYE_ff_next = MYE_ff;
	MCnt_next = MCnt;
	MActive_next = MActive;

	// 1. The expansion flip flip is set as long as the bit in MxYE in register
	// $d017 corresponding to the sprite is cleared.
	for (int i = 0; i <= 7; i++) begin
		if (!MYE[i]) begin
			MYE_ff_next[i] = 1'b1;
		end
	end

	case (vicCycle)

		cycleChar: begin
			// 7. In the first phase of cycle 16, it is checked if the expansion flip flop
			// is set. If so, MCBASE load from MC (MC->MCBASE), unless the CPU cleared
			// the Y expansion bit in $d017 in the second phase of cycle 15, in which case
			// MCBASE is set to X = (101010 & (MCBASE & MC)) | (010101 & (MCBASE | MC)).
			// After the MCBASE update, the VIC checks if MCBASE is equal to 63 and turns
			// off the DMA of the sprite if it is. (VIC Addendum)
			if (rasterX[9:3] == 7'b000_0010) begin
				for (int i = 0; i <= 7; i++) begin
					if (MDMA[i]) begin
						if (MYE_ff[i]) begin
							MCBase_next[i] = MCnt[i];
						end else if (!MYE[i]) begin
							// MYE just turned off
							MCBase_next[i] = (6'b10_1010 & MCBase[i] & MCnt[i]) | (6'b01_0101 & (MCBase[i] | MCnt[i]));
						end
						if (MCBase_next[i] == 6'd63) begin
							MDMA_next[i] = 1'b0;
						end
					end
				end
			end
		end

		cycleCalcSprites, cycleSpriteBa1: begin
			// 2. If the MxYE bit is set in the first phase of cycle 55, the expansion
			// flip flop is inverted. FIX: VirtualC64 does it at cycle 56, FLI demos likes it
			for (int i = 0; i <= 7; i++) begin
				if (MYE[i] && vicCycle == cycleSpriteBa1) begin
					MYE_ff_next[i] = ~MYE_ff[i];
				end
			end
			// 3. In the first phases of cycle 55 and 56, the VIC checks for every sprite
			// if the corresponding MxE bit in register $d015 is set and the Y
			// coordinate of the sprite (odd registers $d001-$d00f) match the lower 8
			// bits of RASTER. If this is the case and the DMA for the sprite is still
			// off, the DMA is switched on, MCBASE is cleared, and if the MxYE bit is
			// set the expansion flip flip is reset.
			for (int i = 0; i <= 7; i++) begin
				if (!MDMA[i] && ME[i] && rasterY[7:0] == MY[i]) begin
					MCBase_next[i] = '0;
					MDMA_next[i] = 1'b1;
					if (MYE[i]) begin
						if (vicCycle == cycleCalcSprites) begin
							MYE_ff_next[i] = 1'b1;  // will inverted in the next cycle
						end else begin
							MYE_ff_next[i] = 1'b0;
						end
					end
				end
			end
		end

		cycleSpriteA: begin
			// 4. In the first phase of cycle 58, the MC of every sprite is loaded from
			// its belonging MCBASE (MCBASE->MC) and it is checked if the DMA for the
			// sprite is turned on and the Y coordinate of the sprite matches the lower
			// 8 bits of RASTER. If this is the case, the display of the sprite is
			// turned on.
			// VIC Addendum: the actual disabling of sprite display is likely handled
			// during the first phase of cycle 58 (see rule 4).

			if (sprite == 3'b000) begin
				for (int i = 0; i <= 7; i++) begin
					MCnt_next[i] = MCBase[i];
					if (MDMA[i]) begin
						if (ME[i] && rasterY[7:0] == MY[i]) begin
							MActive_next[i] = 1'b1;
						end
					end else begin
						MActive_next[i] = 1'b0;
					end
				end
			end
		end

		default: ;
	endcase
end

always_ff @(posedge clk) begin

	if (!phi && enaData) begin
		MCBase <= MCBase_next;
		MDMA <= MDMA_next;
		MYE_ff <= MYE_ff_next;
		MCnt <= MCnt_next;
	end
	if (phi && enaPixel) begin
		MActive <= MActive_next;
	end

	// 5. If the DMA for a sprite is turned on, three s-accesses are done in
	// sequence in the corresponding cycles assigned to the sprite (see the
	// diagrams in section 3.6.3.). The p-accesses are always done, even if the
	// sprite is turned off. The read data of the first access is stored in the
	// upper 8 bits of the shift register, that of the second one in the middle
	// 8 bits and that of the third one in the lower 8 bits.
	// MC is incremented by one after each s-access.
	if (enaData) begin
		if ((vicCycle == cycleSpriteA && phi) || vicCycle == cycleSpriteB) begin
			if (MDMA[sprite]) begin
				MCnt[sprite] <= MCnt[sprite] + 6'd1;
			end
		end
	end
end

// -----------------------------------------------------------------------
// Sprite pixel Shift register
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : p27
	logic MShift [0:7];  // Sprite is shifting
	if (enaPixel) begin
		for (int i = 0; i <= 7; i++) begin
			// Enable sprites on the correct X position
			if (MActive[i] && rasterXDelay == {MXH[i], MXL[i]}) begin
				MShift[i] = 1'b1;
			end
			// Stop shifting in the third s cycle
			MShift_stop[i] <= 1'b0;
			if (sprite == 3'(i) && phi && vicCycle == cycleSpriteB) begin
				MShift_stop[i] <= 1'b1;
			end
			if (MShift_stop[i]) begin
				MShift[i] = 1'b0;
			end
		end

		// Shift one pixel of the sprite from the shift register.
		for (int i = 0; i <= 7; i++) begin
			if (MShift[i]) begin
				MXE_ff[i] <= ~MXE_ff[i] & MXE[i];
				if (!MXE_ff[i]) begin
					MC_ff[i] <= ~MC_ff[i] & MC[i];
					if (!MC_ff[i]) begin
						MCurrentPixel_r[i] <= MPixels[i][23:22];
						if (MPixels[i] == 24'd0) begin
							MShift[i] = 1'b0;
						end
					end
					// Don't shift in the s cycles (sprite0move.prg, demusinterruptus.prg)
					if (!(sprite == 3'(i) && ((vicCycle == cycleSpriteA && phi) || vicCycle == cycleSpriteB))) begin
						MPixels[i] <= {MPixels[i][22:0], 1'b0};
					end
				end
			end else begin
				MXE_ff[i] <= 1'b0;
				MC_ff[i] <= 1'b0;
				MCurrentPixel_r[i] <= 2'b00;
			end
			MCurrentPixel[i] <= MCurrentPixel_r[i];
		end

		// Changing the MC register directly affects the MC flip-flop
		// Also looks like the value used for color decoding is delayed to
		// what's used for the shift register (ss-hires-mc.prg)
		for (int i = 0; i <= 7; i++) begin
			MC[i] <= MCDelay[i];
			MCColorDelay[i] <= MC[i];
			MCColor[i] <= MCColorDelay[i];
			if (MCDelay[i] != MC[i]) begin
				MC_ff[i] <= MCDelay[i];
			end
		end
	end

	//
	// Fill Sprite shift-register with new data (even if the sprite is not active)
	if (enaData) begin
		case (vicCycle)
			cycleSpriteA: begin
				if (phi) begin
					MPixelStore[15:8] <= di;
				end
			end
			cycleSpriteB: begin
				if (!phi) begin
					MPixelStore[7:0] <= di;
				end else begin
					MPixels[sprite] <= {MPixelStore, di};
				end
			end
			default: ;
		endcase
	end
end

// -----------------------------------------------------------------------
// Video output
// -----------------------------------------------------------------------

always_ff @(posedge clk) begin : p28
	logic [3:0] pixelColor;
	logic multiColor;
	logic [3:0] myColor;
	logic [2:0] muxSprite;
	logic [1:0] muxColor;
	// 00 = pixels
	// 01 = MM0
	// 10 = Sprite
	// 11 = MM1
	muxColor = 2'b00;
	muxSprite = 'x;
	for (int i = 7; i >= 0; i--) begin
		if (MCColor[i]) begin
			if (MCurrentPixel[i] != 2'b00) begin
				if (!MPRIO[i] || !pixelBgFlag) begin
					muxColor = MCurrentPixel[i];
				end else begin
					muxColor = 2'b00;
				end
				muxSprite = 3'(i);
			end
		end else if (MCurrentPixel[i][1]) begin
			if (!MPRIO[i] || !pixelBgFlag) begin
				muxColor = 2'b10;
			end else begin
				muxColor = 2'b00;
			end
			muxSprite = 3'(i);
		end
	end

	// Multicolor mode is active with MCM, but for character
	// mode it depends on bit3 of color ram too.
	multiColor = MCMDelay & (BMMDelay | ECMDelay | shiftingChar_d[11]);

	//
	// Calculate color of next pixel
	pixelColor = B0C;
	if (!BMMDelay && !ECMDelay) begin
		if (!multiColor) begin
			// normal character mode
			if (currentPixels_d[1]) begin
				pixelColor = shiftingChar_d[11:8];
			end
		end else begin
			// multi-color character mode
			case (currentPixels_d)
				2'b01: pixelColor = B1C;
				2'b10: pixelColor = B2C;
				2'b11: pixelColor = {1'b0, shiftingChar_d[10:8]};
				default: ;
			endcase
		end
	end else if (!MCMDelay && !BMMDelay && ECMDelay) begin
		// extended-color character mode
		// multiple background colors but only 64 characters
		if (currentPixels_d[1]) begin
			pixelColor = shiftingChar_d[11:8];
		end else begin
			case (shiftingChar_d[7:6])
				2'b01: pixelColor = B1C;
				2'b10: pixelColor = B2C;
				2'b11: pixelColor = B3C;
				default: ;
			endcase
		end
	end else if (emulateGraphics && !MCMDelay && BMMDelay && !ECMDelay) begin
		// highres bitmap mode
		if (currentPixels_d[1]) begin
			pixelColor = shiftingChar_d[7:4];
		end else begin
			pixelColor = shiftingChar_d[3:0];
		end
	end else if (emulateGraphics && MCMDelay && BMMDelay && !ECMDelay) begin
		// Multi-color bitmap mode
		case (currentPixels_d)
			2'b01: pixelColor = shiftingChar_d[7:4];
			2'b10: pixelColor = shiftingChar_d[3:0];
			2'b11: pixelColor = shiftingChar_d[11:8];
			default: ;
		endcase
	end else begin
		// illegal display mode, the output is black
		pixelColor = 4'b0000;
	end

	myColor = pixelColor;
	case (muxColor)
		2'b01: myColor = MM0;
		2'b10: myColor = spriteColors[muxSprite];
		2'b11: myColor = MM1;
		default: ;
	endcase

	//			myColor := pixelColor;
	//			for i in 7 downto 0 loop
	//				if (MPRIO(i) = '0') or (pixelBgFlag = '0') then
	//					if MC(i) = '1' then
	//						case MCurrentPixel(i) is
	//						when "01" => myColor := MM0;
	//						when "10" => myColor := spriteColors(i);
	//						when "11" => myColor := MM1;
	//						when others => null;
	//						end case;
	//					elsif MCurrentPixel(i)(1) = '1' then
	//						myColor := spriteColors(i);
	//					end if;
	//				end if;
	//			end loop;

	if (enaPixel) begin
		colorIndex <= myColor;

		// Krestage 3 debugging routine
		//				if (cs = '1' and aRegisters = "011100") then
		//					colorIndex <= "1111";
		//				end if;
		if (MainBorder) begin
			colorIndex <= EC;
		end
		if (hBlack) begin
			colorIndex <= '0;
		end
	end
end

// -----------------------------------------------------------------------
// Collision register clear flag
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : collisionClearFlag
	// spritevssprite.prg
	if (myRd && aRegisters == 6'b01_1110) begin
		M2MClr <= 1'b1;
	end
	if (!phi && enaPixel && !(addr_r == 6'b01_1110 && rd_r)) begin
		M2MClr <= 1'b0;
	end
end

// -----------------------------------------------------------------------
// Sprite to sprite collision
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : spriteSpriteCollision
	if (resetIMMC) begin
		IMMC <= 1'b0;
	end

	if (enaPixel) begin
		for (int i = 0; i <= 7; i++) begin
			if (!MC[i]) begin
				collision[i] <= MCurrentPixel[i][1];
			end else begin
				collision[i] <= MCurrentPixel[i][1] | MCurrentPixel[i][0];
			end
		end
		if (collision != 8'b0000_0000 && collision != 8'b0000_0001 && collision != 8'b0000_0010 &&
			collision != 8'b0000_0100 && collision != 8'b0000_1000 && collision != 8'b0001_0000 &&
			collision != 8'b0010_0000 && collision != 8'b0100_0000 && collision != 8'b1000_0000) begin
			M2M <= M2M | collision;

		end

		// Give collision interrupt but only once until clear of register
		if (M2M != 8'd0 && !M2Mhit) begin
			IMMC <= 1'b1;
			M2Mhit <= 1'b1;
		end

		if (M2MClr) begin
			M2M <= '0;
			M2Mhit <= 1'b0;
		end
	end
end

// -----------------------------------------------------------------------
// Sprite to background collision
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : spriteBackgroundCollision
	if (resetIMBC) begin
		IMBC <= 1'b0;
	end

	if (enaPixel) begin
		for (int i = 0; i <= 7; i++) begin
			if (((!MC[i] && MCurrentPixel[i][1]) || (MC[i] && MCurrentPixel[i] != 2'b00)) && pixelBgFlag && !TBBorder) begin
				M2DDelay[i] <= 1'b1;
			end
		end

		M2D <= M2DDelay;
		// Give collision interrupt but only once until clear of register
		if (M2DDelay != 8'd0 && !M2Dhit) begin
			IMBC <= 1'b1;
			M2Dhit <= 1'b1;
		end
	end

	if (myRd && aRegisters == 6'b01_1111) begin
		M2D <= '0;
		M2DDelay <= '0;
		M2Dhit <= 1'b0;
	end
end

// -----------------------------------------------------------------------
// Generate IRQ signal
// -----------------------------------------------------------------------
assign IRQ = (ILP & ELP) | (IMMC & EMMC) | (IMBC & EMBC) | (IRST & ERST);

// -----------------------------------------------------------------------
// Write registers
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : writeRegisters
	resetLightPenIrq <= 1'b0;
	resetIMMC <= 1'b0;
	resetIMBC <= 1'b0;
	resetRasterIrq <= 1'b0;

	//
	// write to registers
	if (reset) begin
		MXL[0] <= '0;
		MXH[0] <= 1'b0;
		MXL[1] <= '0;
		MXH[1] <= 1'b0;
		MXL[2] <= '0;
		MXH[2] <= 1'b0;
		MXL[3] <= '0;
		MXH[3] <= 1'b0;
		MXL[4] <= '0;
		MXH[4] <= 1'b0;
		MXL[5] <= '0;
		MXH[5] <= 1'b0;
		MXL[6] <= '0;
		MXH[6] <= 1'b0;
		MXL[7] <= '0;
		MXH[7] <= 1'b0;
		rasterCmp <= '0;
		ECM <= 1'b0;
		BMM <= 1'b0;
		DEN <= 1'b0;
		RSEL <= 1'b0;
		yscroll <= '0;
		ME <= '0;
		RES <= 1'b0;
		MCM <= 1'b0;
		CSEL <= 1'b0;
		xscroll <= '0;
		MYE <= '0;
		VM <= '0;
		CB <= '0;
		resetLightPenIrq <= 1'b0;
		resetIMMC <= 1'b0;
		resetIMBC <= 1'b0;
		resetRasterIrq <= 1'b0;
		ELP <= 1'b0;
		EMMC <= 1'b0;
		EMBC <= 1'b0;
		ERST <= 1'b0;
		MPRIO <= '0;
		MCDelay <= '0;
		MXE <= '0;
		EC <= '0;
		B0C <= '0;
		B1C <= '0;
		B2C <= '0;
		B3C <= '0;
		MM0 <= '0;
		MM1 <= '0;
		spriteColors[0] <= '0;
		spriteColors[1] <= '0;
		spriteColors[2] <= '0;
		spriteColors[3] <= '0;
		spriteColors[4] <= '0;
		spriteColors[5] <= '0;
		spriteColors[6] <= '0;
		spriteColors[7] <= '0;
		turbo_reg <= 1'b0;
	end else begin

		if (myWr_phi1 && rasterX[1:0] == 2'b00 && !enaPixel && variant == 2'b01) begin
			// HMOS versions seems to use the color registers too fast, before they latch the proper value from the bus
			case (aRegisters)
				6'b10_0000: EC <= 4'hF;
				6'b10_0001: B0C <= 4'hF;
				6'b10_0010: B1C <= 4'hF;
				6'b10_0011: B2C <= 4'hF;
				6'b10_0100: B3C <= 4'hF;
				6'b10_0101: MM0 <= 4'hF;
				6'b10_0110: MM1 <= 4'hF;
				6'b10_0111: spriteColors[0] <= 4'hF;
				6'b10_1000: spriteColors[1] <= 4'hF;
				6'b10_1001: spriteColors[2] <= 4'hF;
				6'b10_1010: spriteColors[3] <= 4'hF;
				6'b10_1011: spriteColors[4] <= 4'hF;
				6'b10_1100: spriteColors[5] <= 4'hF;
				6'b10_1101: spriteColors[6] <= 4'hF;
				6'b10_1110: spriteColors[7] <= 4'hF;
				default: ;
			endcase
		end

		if (myWr_phi1 && (enaPixel || variant == 2'b10)) begin
			// assumption: color registers are latched during the whole PHI high cycle
			case (aRegisters)
				6'b10_0000: EC <= diRegisters[3:0];
				6'b10_0001: B0C <= diRegisters[3:0];
				6'b10_0010: B1C <= diRegisters[3:0];
				6'b10_0011: B2C <= diRegisters[3:0];
				6'b10_0100: B3C <= diRegisters[3:0];
				6'b10_0101: MM0 <= diRegisters[3:0];
				6'b10_0110: MM1 <= diRegisters[3:0];
				6'b10_0111: spriteColors[0] <= diRegisters[3:0];
				6'b10_1000: spriteColors[1] <= diRegisters[3:0];
				6'b10_1001: spriteColors[2] <= diRegisters[3:0];
				6'b10_1010: spriteColors[3] <= diRegisters[3:0];
				6'b10_1011: spriteColors[4] <= diRegisters[3:0];
				6'b10_1100: spriteColors[5] <= diRegisters[3:0];
				6'b10_1101: spriteColors[6] <= diRegisters[3:0];
				6'b10_1110: spriteColors[7] <= diRegisters[3:0];
				default: ;
			endcase
		end

		if (myWr_a) begin
			case (addr_r)
				6'b01_0001: begin
					RSEL <= di_r[3];
				end
				6'b01_1001: begin
					resetLightPenIrq <= di_r[3];
					resetIMMC <= di_r[2];
					resetIMBC <= di_r[1];
					resetRasterIrq <= di_r[0];
				end
				6'b01_1101: MXE <= di_r;
				default: ;
			endcase
		end
		if (myWr_b) begin
			case (addr_r)
				6'b01_0001: begin
					rasterCmp[8] <= di_r[7];
					ECM <= di_r[6];
					BMM <= di_r[5];
					DEN <= di_r[4];
					yscroll <= di_r[2:0];
				end
				6'b01_0010: begin
					rasterCmp[7:0] <= di_r;
				end
				6'b01_0101: begin
					ME <= di_r;
				end
				6'b01_0110: begin
					RES <= di_r[5];
					MCM <= di_r[4];
					CSEL <= di_r[3];
				end
				6'b01_0111: MYE <= di_r;
				6'b01_1000: begin
					VM <= di_r[7:4];
					CB <= di_r[3:1];
				end
				6'b01_1010: begin
					ELP <= di_r[3];
					EMMC <= di_r[2];
					EMBC <= di_r[1];
					ERST <= di_r[0];
				end
				6'b01_1011: MPRIO <= di_r;
				6'b01_1100: begin
					// MC <= di_r;
					MCDelay <= di_r;  // !!! Krestage 3 hack
				end
				default: ;
			endcase
		end else if (myWr_c) begin
			case (addr_r)
				6'b00_0000: MXL[0] <= di_r;
				6'b00_0001: MY[0] <= di_r;
				6'b00_0010: MXL[1] <= di_r;
				6'b00_0011: MY[1] <= di_r;
				6'b00_0100: MXL[2] <= di_r;
				6'b00_0101: MY[2] <= di_r;
				6'b00_0110: MXL[3] <= di_r;
				6'b00_0111: MY[3] <= di_r;
				6'b00_1000: MXL[4] <= di_r;
				6'b00_1001: MY[4] <= di_r;
				6'b00_1010: MXL[5] <= di_r;
				6'b00_1011: MY[5] <= di_r;
				6'b00_1100: MXL[6] <= di_r;
				6'b00_1101: MY[6] <= di_r;
				6'b00_1110: MXL[7] <= di_r;
				6'b00_1111: MY[7] <= di_r;
				6'b01_0110: xscroll <= di_r[2:0];
				6'b01_0000: begin
					MXH[0] <= di_r[0];
					MXH[1] <= di_r[1];
					MXH[2] <= di_r[2];
					MXH[3] <= di_r[3];
					MXH[4] <= di_r[4];
					MXH[5] <= di_r[5];
					MXH[6] <= di_r[6];
					MXH[7] <= di_r[7];
				end
				6'b11_0000: turbo_reg <= diRegisters[0];
				default: ;
			endcase
		end
	end
end

// -----------------------------------------------------------------------
// Read registers
// -----------------------------------------------------------------------
always_ff @(posedge clk) begin : readRegisters
	if (myRd) begin
		case (aRegisters)
			6'b00_0000: do_ <= MXL[0];
			6'b00_0001: do_ <= MY[0];
			6'b00_0010: do_ <= MXL[1];
			6'b00_0011: do_ <= MY[1];
			6'b00_0100: do_ <= MXL[2];
			6'b00_0101: do_ <= MY[2];
			6'b00_0110: do_ <= MXL[3];
			6'b00_0111: do_ <= MY[3];
			6'b00_1000: do_ <= MXL[4];
			6'b00_1001: do_ <= MY[4];
			6'b00_1010: do_ <= MXL[5];
			6'b00_1011: do_ <= MY[5];
			6'b00_1100: do_ <= MXL[6];
			6'b00_1101: do_ <= MY[6];
			6'b00_1110: do_ <= MXL[7];
			6'b00_1111: do_ <= MY[7];
			6'b01_0000: begin
				do_ <= {MXH[7], MXH[6], MXH[5], MXH[4], MXH[3], MXH[2], MXH[1], MXH[0]};
			end
			6'b01_0001: do_ <= {rasterY[8], ECM, BMM, DEN, RSEL, yscroll};
			6'b01_0010: do_ <= rasterY[7:0];
			6'b01_0011: do_ <= lpX;
			6'b01_0100: do_ <= lpY;
			6'b01_0101: do_ <= ME;
			6'b01_0110: do_ <= {2'b11, RES, MCM, CSEL, xscroll};
			6'b01_0111: do_ <= MYE;
			6'b01_1000: do_ <= {VM, CB, 1'b1};
			6'b01_1001: do_ <= {IRQ, 3'b111, ILP, IMMC, IMBC, IRST};
			6'b01_1010: do_ <= {4'b1111, ELP, EMMC, EMBC, ERST};
			6'b01_1011: do_ <= MPRIO;
			6'b01_1100: do_ <= MC;
			6'b01_1101: do_ <= MXE;
			6'b01_1110: do_ <= M2M;
			6'b01_1111: do_ <= M2D;
			6'b10_0000: do_ <= {4'b1111, EC};
			6'b10_0001: do_ <= {4'b1111, B0C};
			6'b10_0010: do_ <= {4'b1111, B1C};
			6'b10_0011: do_ <= {4'b1111, B2C};
			6'b10_0100: do_ <= {4'b1111, B3C};
			6'b10_0101: do_ <= {4'b1111, MM0};
			6'b10_0110: do_ <= {4'b1111, MM1};
			6'b10_0111: do_ <= {4'b1111, spriteColors[0]};
			6'b10_1000: do_ <= {4'b1111, spriteColors[1]};
			6'b10_1001: do_ <= {4'b1111, spriteColors[2]};
			6'b10_1010: do_ <= {4'b1111, spriteColors[3]};
			6'b10_1011: do_ <= {4'b1111, spriteColors[4]};
			6'b10_1100: do_ <= {4'b1111, spriteColors[5]};
			6'b10_1101: do_ <= {4'b1111, spriteColors[6]};
			6'b10_1110: do_ <= {4'b1111, spriteColors[7]};
			6'b11_0000: do_ <= {7'b111_1111, turbo_reg | ~turbo_en};
			default: do_ <= '1;
		endcase
	end
end
endmodule
