/*
 * Suono di Pac-Man: tre voci, onde di 32 campioni da 4 bit lette dalla
 * ROM 82s126.1m, 96000 campioni al secondo (3,072 MHz / 32).
 *
 * Registri, 4 bit ciascuno (5040-505F, qui 00-1F):
 *   00-04 fase voce 1      05 onda 1      10-14 frequenza 1   15 volume 1
 *   06-09 fase voce 2      0A onda 2      16-19 frequenza 2   1A volume 2
 *   0B-0E fase voce 3      0F onda 3      1B-1E frequenza 3   1F volume 3
 * Fase e frequenza hanno 20 bit; alle voci 2 e 3 mancano i 4 piu' bassi.
 */
module PAC_SOUND
(
    input              iCLK,        // 24 MHz
    input              iRESET,
    input              iEN,         // 3,072 MHz
    input              iMUTE,       // pausa
    input              iON,         // interruttore del suono (5001)

    input              iWR,
    input      [4:0]   iADDR,
    input      [3:0]   iDATA,

    // caricamento delle onde
    input              iROM_WR,
    input      [7:0]   iROM_ADDR,
    input      [3:0]   iROM_DATA,

    output reg [15:0]  oAUDIO,      // con segno
    output reg         oTOGGLE      // cambia a ogni nuovo campione
);

    reg [19:0] rPHASE0, rPHASE1, rPHASE2;
    reg [19:0] rFREQ0,  rFREQ1,  rFREQ2;
    reg [2:0]  rWAVE0,  rWAVE1,  rWAVE2;
    reg [3:0]  rVOL0,   rVOL1,   rVOL2;

    // ------------------------------------------------------------
    // Un campione ogni 32 cicli. In pausa il contatore va da solo,
    // cosi' il silenzio arriva comunque all'uscita
    // ------------------------------------------------------------
    reg  [7:0] rDIV;
    wire       wTICK = iMUTE ? (rDIV == 8'd249) : (iEN && rDIV[4:0] == 5'd31);

    always @(posedge iCLK)
    begin
        if (iRESET || wTICK)
            rDIV <= 8'd0;
        else if (iMUTE || iEN)
            rDIV <= rDIV + 1'b1;
    end

    // ------------------------------------------------------------
    // Le tre voci si calcolano una dopo l'altra, 3 cicli ciascuna
    // ------------------------------------------------------------
    reg  [3:0]  rSTEP;              // 1-9 voci, 10-12 uscita
    wire        wADD = (rSTEP == 4'd1);

    reg  [7:0]  rWAVE_A;
    wire [3:0]  wWAVE_Q, wNC;
    reg  [3:0]  rVOL;

    DPRAM #(.AW(8), .DW(4)) WAVE_inst
    (
        .iCLK_A(iCLK), .iWE(iROM_WR), .iADDR_A(iROM_ADDR),
        .iDATA(iROM_DATA), .oA(wNC),
        .iCLK_B(iCLK), .iADDR_B(rWAVE_A), .oB(wWAVE_Q)
    );

    // campione da -8 a +7, volume da 0 a 15
    wire signed [4:0]  wLEVEL = $signed({1'b0, wWAVE_Q}) - 5'sd8;
    wire signed [9:0]  wVOICE = wLEVEL * $signed({1'b0, rVOL});

    reg  signed [9:0]  rSUM, rLAST;
    // media di due campioni: l'HDMI ne porta 48000 al secondo
    wire signed [10:0] wMEAN = rSUM + rLAST;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rSTEP   <= 4'd0;
            rSUM    <= 10'sd0;
            rLAST   <= 10'sd0;
            oAUDIO  <= 16'd0;
            oTOGGLE <= 1'b0;
        end
        else
        begin
            if (wTICK)
                rSTEP <= 4'd1;
            else if (rSTEP != 4'd0)
                rSTEP <= (rSTEP == 4'd12) ? 4'd0 : rSTEP + 1'b1;

            case (rSTEP)
                4'd1:
                begin
                    rLAST <= rSUM;
                    rSUM  <= 10'sd0;
                end

                4'd2:    begin rWAVE_A <= {rWAVE0, rPHASE0[19:15]}; rVOL <= rVOL0; end
                4'd5:    begin rWAVE_A <= {rWAVE1, rPHASE1[19:15]}; rVOL <= rVOL1; end
                4'd8:    begin rWAVE_A <= {rWAVE2, rPHASE2[19:15]}; rVOL <= rVOL2; end

                4'd4, 4'd7, 4'd10:
                    if (iON && !iMUTE)
                        rSUM <= rSUM + wVOICE;

                4'd11:   oAUDIO  <= {wMEAN, 5'd0};
                4'd12:   oTOGGLE <= ~oTOGGLE;
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Registri
    // ------------------------------------------------------------
    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            {rPHASE0, rPHASE1, rPHASE2} <= 60'd0;
            {rFREQ0,  rFREQ1,  rFREQ2}  <= 60'd0;
            {rWAVE0,  rWAVE1,  rWAVE2}  <= 9'd0;
            {rVOL0,   rVOL1,   rVOL2}   <= 12'd0;
        end
        else
        begin
            if (wADD && !iMUTE)
            begin
                rPHASE0 <= rPHASE0 + rFREQ0;
                rPHASE1 <= rPHASE1 + rFREQ1;
                rPHASE2 <= rPHASE2 + rFREQ2;
            end

            if (iWR)
                case (iADDR)
                    5'h00: rPHASE0[3:0]   <= iDATA;
                    5'h01: rPHASE0[7:4]   <= iDATA;
                    5'h02: rPHASE0[11:8]  <= iDATA;
                    5'h03: rPHASE0[15:12] <= iDATA;
                    5'h04: rPHASE0[19:16] <= iDATA;
                    5'h05: rWAVE0         <= iDATA[2:0];
                    5'h06: rPHASE1[7:4]   <= iDATA;
                    5'h07: rPHASE1[11:8]  <= iDATA;
                    5'h08: rPHASE1[15:12] <= iDATA;
                    5'h09: rPHASE1[19:16] <= iDATA;
                    5'h0A: rWAVE1         <= iDATA[2:0];
                    5'h0B: rPHASE2[7:4]   <= iDATA;
                    5'h0C: rPHASE2[11:8]  <= iDATA;
                    5'h0D: rPHASE2[15:12] <= iDATA;
                    5'h0E: rPHASE2[19:16] <= iDATA;
                    5'h0F: rWAVE2         <= iDATA[2:0];
                    5'h10: rFREQ0[3:0]    <= iDATA;
                    5'h11: rFREQ0[7:4]    <= iDATA;
                    5'h12: rFREQ0[11:8]   <= iDATA;
                    5'h13: rFREQ0[15:12]  <= iDATA;
                    5'h14: rFREQ0[19:16]  <= iDATA;
                    5'h15: rVOL0          <= iDATA;
                    5'h16: rFREQ1[7:4]    <= iDATA;
                    5'h17: rFREQ1[11:8]   <= iDATA;
                    5'h18: rFREQ1[15:12]  <= iDATA;
                    5'h19: rFREQ1[19:16]  <= iDATA;
                    5'h1A: rVOL1          <= iDATA;
                    5'h1B: rFREQ2[7:4]    <= iDATA;
                    5'h1C: rFREQ2[11:8]   <= iDATA;
                    5'h1D: rFREQ2[15:12]  <= iDATA;
                    5'h1E: rFREQ2[19:16]  <= iDATA;
                    default: rVOL2        <= iDATA;
                endcase
        end
    end

endmodule
