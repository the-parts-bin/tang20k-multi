// Ported from Open Pocket GBC's VHDL (cores/gb/README.md says how it was checked).

package pReg_savestates_pkg;
	import pBus_savestates_pkg::*;

	//   (                                                   adr   upper    lower    size   default)

	// cpu
	localparam regmap_type REG_SAVESTATE_GBSE = '{10'd0, 6'd11, 6'd0, 10'd1, 64'h000000000000000F};
	localparam regmap_type REG_SAVESTATE_CPUREGS = '{10'd1, 6'd63, 6'd0, 10'd1, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_T80_1 = '{10'd2, 6'd61, 6'd0, 10'd1, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_T80_2 = '{10'd3, 6'd50, 6'd0, 10'd1, 64'h00000000FFFF0000};
	localparam regmap_type REG_SAVESTATE_T80_3 = '{10'd4, 6'd57, 6'd0, 10'd1, 64'h020000801FE0FFFF};
	localparam regmap_type REG_SAVESTATE_T80_4 = '{10'd5, 6'd52, 6'd0, 10'd1, 64'h0001000000000000};

	// components
	localparam regmap_type REG_SAVESTATE_Timer = '{10'd6, 6'd46, 6'd0, 10'd1, 64'h0000000000000008};

	localparam regmap_type REG_SAVESTATE_HDMA = '{10'd7, 6'd47, 6'd0, 10'd1, 64'h0000E00001FFFFF0};

	localparam regmap_type REG_SAVESTATE_Link = '{10'd8, 6'd16, 6'd0, 10'd1, 64'h0000000000000000};

	localparam regmap_type REG_SAVESTATE_Video1 = '{10'd9, 6'd62, 6'd0, 10'd1, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_Video2 = '{10'd10, 6'd63, 6'd0, 10'd1, 64'h00000000FFFFFC00};
	localparam regmap_type REG_SAVESTATE_BPalette = '{10'd11, 6'd63, 6'd0, 10'd8, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_OPalette = '{10'd19, 6'd63, 6'd0, 10'd8, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_Video3 = '{10'd27, 6'd63, 6'd0, 10'd1, 64'h0000000000000000};

	localparam regmap_type REG_SAVESTATE_Sound1 = '{10'd28, 6'd63, 6'd0, 10'd1, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_Sound2 = '{10'd29, 6'd54, 6'd0, 10'd1, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_Sound3 = '{10'd30, 6'd62, 6'd0, 10'd1, 64'h0000000000000000};

	localparam regmap_type REG_SAVESTATE_Wave1 = '{10'd33, 6'd63, 6'd0, 10'd1, 64'hC32987D2AA340448};
	localparam regmap_type REG_SAVESTATE_Wave2 = '{10'd34, 6'd63, 6'd0, 10'd1, 64'hADE28B430B959506};
	localparam regmap_type REG_SAVESTATE_Wave1_GBC = '{10'd35, 6'd63, 6'd0, 10'd1, 64'hFF00FF00FF00FF00};
	localparam regmap_type REG_SAVESTATE_Wave2_GBC = '{10'd36, 6'd63, 6'd0, 10'd1, 64'hFF00FF00FF00FF00};

	localparam regmap_type REG_SAVESTATE_Top = '{10'd31, 6'd60, 6'd0, 10'd1, 64'h1000000000800000};
	localparam regmap_type REG_SAVESTATE_Top2 = '{10'd38, 6'd10, 6'd0, 10'd1, 64'h0000000000000000};
	localparam regmap_type REG_SAVESTATE_Ext = '{10'd32, 6'd15, 6'd0, 10'd1, 64'h0000000000000001};
	localparam regmap_type REG_SAVESTATE_Ext2 = '{10'd37, 6'd63, 6'd0, 10'd1, 64'h0000000000000000};

endpackage
