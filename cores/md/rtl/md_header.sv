// What a Mega Drive game's header says, taken in while it is loaded: whether the
// cartridge has battery-backed RAM and how much, whether it is a Japanese one
// only, and what is special about a few of them, by serial number (the list is
// Gen Thang's, from MiSTer's; here as a 24-bit hash of the eight characters).
`default_nettype none

module md_header (
    input  wire         clk,
    input  wire         rst,            // a new file
    input  wire         valid,          // a byte of it, at most every eighth clock
    input  wire  [22:0] n,              // its place
    input  wire   [7:0] d,

    output logic        ram,            // "RA": backup RAM
    output logic  [6:0] last,           // its last sector of 512 bytes, from 200000 on
    output logic        japan,
    output logic        q_fmbusy,       // the FM chip never seems busy
    output logic        q_noram,        // no RAM where there is none
    output logic        q_sram,         // a word of RAM at 200000
    output logic        q_eeprom,       // an EEPROM, which we don't have: 0
    output logic        q_schan,        // writes to its ROM
    output logic        q_fifo          // the VDP's FIFO without its delays
);
    // Another header 2 MB on: the game that is locked on to Sonic & Knuckles
    wire         here = n[22] == 0 && n[20:9] == 0;
    wire   [8:0] a = n[8:0];
    logic        r;
    logic  [1:0] ja, us;                // {it stands, letter or digit}
    logic        hex;

    logic [23:0] hash;
    logic  [7:0] sh;
    logic  [3:0] left;
    logic        t68;
    wire         fb = hash[0] ^ sh[0];

    always_ff @(posedge clk) begin
        if (left != 0) begin
            left <= left - 1'b1;
            sh <= sh >> 1;
            hash <= {1'b0, hash[23:1]} ^ (fb ? 24'hdf3261 : 24'd0);
        end
        if (valid && here) begin
            if (a == 9'h1b0)
                r <= d == "R";
            if (a == 9'h1b1 && r && d == "A")
                ram <= 1;
            // (1b8: the last address, usually odd)
            if (a == 9'h1ba && ram)
                last <= d[7:1];
        end
        if (valid && here && !n[21]) begin
            if (a >= 9'h183 && a <= 9'h18a) begin
                sh <= d;
                left <= 4'd8;
            end
            if (a == 9'h187)
                t68 <= hash == 24'h15e48c;
            if (a == 9'h18a && t68 && d == "-")
                q_schan <= 1;           // Game no Kanzume Otokuyou, T-68...-
            if (a == 9'h18c) begin
                case (hash)
                24'h51d64a, 24'hdf43f1, 24'h50a04e, 24'h2a9749, 24'h48687f, 24'h4e09d4: q_sram <= 1;
                // "T-081276" "T-81406 " "T-081586" "T-81576 " "T-81476 " " GM 0000"
                24'h239f7a, 24'h7876d4, 24'h65d174, 24'h664dd9, 24'h7a1139, 24'h96c40b, 24'h8d88df, 24'h6a9c81, 24'h7feb1b:
                    q_eeprom <= 1;
                // "MK-1215 " "G-4060  " "00001211" "MK-1228 " "G-5538  " "00004076" "T-12046 " "T-12053 " "G-4524  "
                24'haaec67: q_noram <= 1;   // "T-113016"
                24'hb838e6: q_fifo <= 1;    // "T-89016 "
                24'h495f25, 24'hce563e, 24'he12a8e, 24'hb93fdc, 24'h8daea6, 24'hfe9f8b: q_fmbusy <= 1;
                // "T-35036 " "T-25073 " "MK-1137-" "G-4034  " "T-44016 " "T-44023 "
                default: ;
                endcase
            end
            // Its regions: letters (J, U, E), or one digit of four bits (1 Japan, 4 America),
            // of which an E alone is a letter too
            if (a == 9'h1f0) begin
                hex <= (d >= "0" && d <= "9") || (d >= "A" && d <= "F");
                ja <= {d == "J", d >= "A" ? !d[0] : d[0]};
                us <= {d == "U", d >= "A" ? d != "A" && d != "B" : d[2]};
            end
            if (a == 9'h1f1 || a == 9'h1f2) begin
                if (d == "J")
                    ja[1] <= 1;
                if (d == "U")
                    us[1] <= 1;
            end
        end
        japan <= hex ? (ja[0] || ja[1]) && !us[0] && !us[1] : ja[1] && !us[1];
        if (rst) begin
            {ram, japan, q_fmbusy, q_noram, q_sram, q_eeprom, q_schan, q_fifo} <= 0;
            last <= '1;
            {r, ja, us, hex, t68} <= 0;
            left <= 0;
            hash <= '1;
        end
    end
endmodule

`default_nettype wire
