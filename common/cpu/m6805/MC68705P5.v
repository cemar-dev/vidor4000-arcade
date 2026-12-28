/*
 * Microcontrollore Motorola MC68705P5: 6805, 112 byte di RAM, 2 KB di
 * ROM (caricata da fuori), porte A, B e C, timer.
 *
 *   000-002  porte A, B, C        004-006  direzioni (1 = uscita)
 *   008      timer                009      controllo del timer
 *   010-07F  RAM                  080-7FF  ROM (784 = opzioni)
 */
module MC68705P5
(
    input             iCLK,
    input             iRESET,
    input             iTICK,        // un ciclo: 3 MHz / 4
    input             iINT,

    input      [7:0]  iPA,
    input      [7:0]  iPB,
    input      [3:0]  iPC,
    output     [7:0]  oPA,          // i piedini in ingresso valgono 1
    output     [3:0]  oPC,

    input             iROM_WR,
    input      [10:0] iROM_ADDR,
    input      [7:0]  iROM_DATA
);

    wire [10:0] wADDR;
    wire [7:0]  wDO;
    wire        wWR;
    reg  [7:0]  rDI;
    wire        wTIMER_INT;

    CPU_6805 CPU_inst
    (
        .iCLK       (iCLK),
        .iRESET     (iRESET),
        .iTICK      (iTICK),
        .iINT       (iINT),
        .iTIMER_INT (wTIMER_INT),
        .oADDR      (wADDR),
        .oWR        (wWR),
        .oDATA      (wDO),
        .iDATA      (rDI)
    );

    // ------------------------------------------------------------
    // Memorie
    // ------------------------------------------------------------
    wire [7:0] wROM, wRAM, wNC0, wNC1;
    wire       wIO     = (wADDR[10:4] == 7'd0);
    wire       wIS_RAM = (wADDR[10:7] == 4'd0) && !wIO;

    DPRAM #(.AW(11)) ROM_inst
    (
        .iCLK_A(iCLK), .iWE(iROM_WR), .iADDR_A(iROM_ADDR),
        .iDATA(iROM_DATA), .oA(wNC0),
        .iCLK_B(iCLK), .iADDR_B(wADDR), .oB(wROM)
    );

    DPRAM #(.AW(7)) RAM_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wIS_RAM), .iADDR_A(wADDR[6:0]),
        .iDATA(wDO), .oA(wRAM),
        .iCLK_B(iCLK), .iADDR_B(7'd0), .oB(wNC1)
    );

    // le opzioni si leggono mentre la ROM viene caricata
    reg [7:0] rMOR = 8'd0;

    always @(posedge iCLK)
        if (iROM_WR && iROM_ADDR == 11'h784)
            rMOR <= iROM_DATA;

    // ------------------------------------------------------------
    // Porte
    // ------------------------------------------------------------
    reg [7:0] rPA, rPB, rDDRA, rDDRB;
    reg [3:0] rPC, rDDRC;

    assign oPA = rPA | ~rDDRA;
    assign oPC = rPC | ~rDDRC;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rPA   <= 8'hFF;
            rPB   <= 8'hFF;
            rPC   <= 4'hF;
            rDDRA <= 8'd0;
            rDDRB <= 8'd0;
            rDDRC <= 4'd0;
        end
        else if (wWR && wIO)
            case (wADDR[3:0])
                4'h0: rPA   <= wDO;
                4'h1: rPB   <= wDO;
                4'h2: rPC   <= wDO[3:0];
                4'h4: rDDRA <= wDO;
                4'h5: rDDRB <= wDO;
                4'h6: rDDRC <= wDO[3:0];
                default: ;
            endcase
    end

    // ------------------------------------------------------------
    // Timer: sorgente e divisore dalle opzioni (784) o dal registro
    // ------------------------------------------------------------
    reg [6:0] rPRE;
    reg [7:0] rTDR, rTCR;

    wire       wFIXED  = rMOR[6];
    wire [2:0] wDIVIDE = wFIXED ? rMOR[2:0] : rTCR[2:0];
    // il piedino TIMER non e' collegato: conta solo il clock interno
    wire       wRUN    = wFIXED ? !rMOR[5] : !rTCR[5];
    wire [6:0] wPMASK  = ~(7'h7F << wDIVIDE);
    wire       wCOUNT  = iTICK && wRUN && ((rPRE & wPMASK) == wPMASK);

    assign wTIMER_INT = rTCR[7] && !rTCR[6];

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rPRE <= 7'h7F;
            rTDR <= 8'hFF;
            rTCR <= 8'h7F;
        end
        else
        begin
            if (iTICK && wRUN)
                rPRE <= rPRE + 1'b1;

            if (wCOUNT)
            begin
                rTDR <= rTDR - 1'b1;
                if (rTDR == 8'd1)
                    rTCR[7] <= 1'b1;
            end

            if (wWR && wIO && wADDR[3:0] == 4'h8)
                rTDR <= wDO;

            if (wWR && wIO && wADDR[3:0] == 4'h9)
            begin
                rTCR <= {rTCR[7] & wDO[7], wDO[6:5], wDO[4] | wFIXED, 1'b0, wDO[2:0]};
                if (wDO[3])
                    rPRE <= 7'd0;
            end
        end
    end

    // ------------------------------------------------------------
    // Lettura
    // ------------------------------------------------------------
    reg [7:0] rNEXT_DI;

    always @*
    begin
        if (wIS_RAM)
            rNEXT_DI = wRAM;
        else if (!wIO)
            rNEXT_DI = wROM;
        else
            case (wADDR[3:0])
                4'h0:    rNEXT_DI = (rPA & rDDRA) | (iPA & ~rDDRA);
                4'h1:    rNEXT_DI = (rPB & rDDRB) | (iPB & ~rDDRB);
                4'h2:    rNEXT_DI = {4'hF, (rPC & rDDRC) | (iPC & ~rDDRC)};
                4'h8:    rNEXT_DI = rTDR;
                4'h9:    rNEXT_DI = {rTCR[7:4], wFIXED, rTCR[2:0]};
                default: rNEXT_DI = 8'hFF;
            endcase
    end

    always @(posedge iCLK)
        rDI <= rNEXT_DI;

endmodule
