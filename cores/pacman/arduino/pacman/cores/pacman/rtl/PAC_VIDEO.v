/*
 * Video Pac-Man su HDMI 800x600 a 60 Hz.
 *
 * Lo schermo del gioco (224x288, verticale) e' raddoppiato: 448x576,
 * al centro, con 12 righe nere sopra e sotto. Caratteri e colori si leggono dalla memoria del gioco
 * mentre si disegna, quindi il gioco puo' andare a 60,6 quadri al
 * secondo anche se la TV ne mostra 60,3.
 *
 * Il monitor originale era ruotato: x originale = riga sulla TV,
 * y originale = 223 - colonna sulla TV.
 */
module PAC_VIDEO
(
    input              iCLK,        // 40 MHz
    input              iRESET,

    // caricamento delle ROM
    input              iROM_CLK,
    input              iROM_WR,
    input      [14:0]  iROM_ADDR,
    input      [7:0]   iROM_DATA,

    // memoria del gioco
    output reg [9:0]   oV_ADDR,
    input      [7:0]   iV_CODE,
    input      [7:0]   iV_COLOR,
    output reg         oFRAME,
    input      [127:0] iSPR_ATTR,
    input      [127:0] iSPR_POS,

    output reg [7:0]   oRED,
    output reg [7:0]   oGREEN,
    output reg [7:0]   oBLUE,
    output reg         oHSYNC,
    output reg         oVSYNC,
    output reg         oDE
);

    localparam [10:0] LEFT = 11'd176;    // (800 - 448) / 2

    // ------------------------------------------------------------
    // Grafica e colori
    // ------------------------------------------------------------
    wire wGFX_WR  = iROM_WR && iROM_ADDR[14:13] == 2'b10;
    wire wCHR_WR  = wGFX_WR && !iROM_ADDR[12];
    wire wSPR_WR  = wGFX_WR &&  iROM_ADDR[12];
    wire wPAL_WR  = iROM_WR && iROM_ADDR >= 15'h6000 && iROM_ADDR < 15'h6020;
    wire wLUT_WR  = iROM_WR && iROM_ADDR >= 15'h6020 && iROM_ADDR < 15'h6120;
    wire [7:0] wLUT_WA = iROM_ADDR[7:0] - 8'h20;

    reg  [11:0] rCHR_A;
    wire [11:0] wSPR_A;
    wire [7:0]  wCHR_Q, wSPR_Q, wPAL_Q;
    wire [3:0]  wLUT_Q, wSLUT_Q;
    wire [7:0]  wLUT_A, wSLUT_A;
    wire [7:0]  wNC0, wNC1, wNC2;
    wire [3:0]  wNC3, wNC4;
    reg  [3:0]  rPIXEL;

    DPRAM #(.AW(12), .FILE("../testrom/test_char.hex")) CHR_inst
    (
        .iCLK_A(iROM_CLK), .iWE(wCHR_WR), .iADDR_A(iROM_ADDR[11:0]),
        .iDATA(iROM_DATA), .oA(wNC0),
        .iCLK_B(iCLK), .iADDR_B(rCHR_A), .oB(wCHR_Q)
    );

    DPRAM #(.AW(12), .FILE("../testrom/test_sprite.hex")) SPR_inst
    (
        .iCLK_A(iROM_CLK), .iWE(wSPR_WR), .iADDR_A(iROM_ADDR[11:0]),
        .iDATA(iROM_DATA), .oA(wNC1),
        .iCLK_B(iCLK), .iADDR_B(wSPR_A), .oB(wSPR_Q)
    );

    // una copia della tabella per i caratteri, una per gli sprite
    DPRAM #(.AW(8), .DW(4), .FILE("../testrom/test_lut.hex")) LUT_inst
    (
        .iCLK_A(iROM_CLK), .iWE(wLUT_WR), .iADDR_A(wLUT_WA),
        .iDATA(iROM_DATA[3:0]), .oA(wNC3),
        .iCLK_B(iCLK), .iADDR_B(wLUT_A), .oB(wLUT_Q)
    );

    DPRAM #(.AW(8), .DW(4), .FILE("../testrom/test_lut.hex")) SLUT_inst
    (
        .iCLK_A(iROM_CLK), .iWE(wLUT_WR), .iADDR_A(wLUT_WA),
        .iDATA(iROM_DATA[3:0]), .oA(wNC4),
        .iCLK_B(iCLK), .iADDR_B(wSLUT_A), .oB(wSLUT_Q)
    );

    DPRAM #(.AW(5), .FILE("../testrom/test_palette.hex")) PAL_inst
    (
        .iCLK_A(iROM_CLK), .iWE(wPAL_WR), .iADDR_A(iROM_ADDR[4:0]),
        .iDATA(iROM_DATA), .oA(wNC2),
        .iCLK_B(iCLK), .iADDR_B({1'b0, rPIXEL}), .oB(wPAL_Q)
    );

    // ------------------------------------------------------------
    // Contatori: 1056 x 628, 60,3 Hz. La riga 0 e' la prima del gioco:
    // si vedono le righe 616-627 (nere), 0-575 (gioco) e 576-587 (nere)
    // ------------------------------------------------------------
    reg [10:0] rX;
    reg [9:0]  rY;

    wire wLINE_END = (rX == 11'd1055);

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rX     <= 11'd0;
            rY     <= 10'd0;
            oFRAME <= 1'b0;
        end
        else
        begin
            rX <= wLINE_END ? 11'd0 : rX + 1'b1;

            if (wLINE_END)
            begin
                rY <= (rY == 10'd627) ? 10'd0 : rY + 1'b1;
                if (rY == 10'd599)
                    oFRAME <= ~oFRAME;
            end
        end
    end

    // ------------------------------------------------------------
    // Caratteri: posizione -> memoria -> grafica -> colore
    // ------------------------------------------------------------
    wire [10:0] wGX   = (rX - LEFT) >> 1;
    wire [7:0] wNY    = 8'd223 - wGX[7:0];
    wire [8:0] wNX    = rY[9:1];
    wire       wINSIDE = rX >= LEFT && rX < LEFT + 11'd448 && rY < 10'd576;

    wire [5:0] wCOL = wNX[8:3] - 6'd2;
    wire [4:0] wROW = wNY[7:3] + 5'd2;

    // stadio 1: indirizzo
    reg [2:0] rNY1, rNY2;
    reg [2:0] rNX1, rNX2, rNX3, rNX4;

    // stadio 3: codice pronto, indirizzo della grafica
    reg [4:0] rCOLOR3, rCOLOR4;

    always @(posedge iCLK)
    begin
        // le due righe in alto e in basso sono in ordine diverso
        oV_ADDR <= wCOL[5] ? {wCOL[4:0], wROW} : {wROW, wCOL[4:0]};
        rNX1 <= wNX[2:0];  rNY1 <= wNY[2:0];

        rNX2 <= rNX1;      rNY2 <= rNY1;

        rCHR_A  <= {iV_CODE, ~rNX2[2], rNY2};
        rCOLOR3 <= iV_COLOR[4:0];
        rNX3    <= rNX2;

        rCOLOR4 <= rCOLOR3;
        rNX4    <= rNX3;
    end

    // stadio 4: byte pronto, 4 pixel da 2 bit
    wire [1:0] wPEN = {wCHR_Q[3'd7 - {1'b0, rNX4[1:0]}],
                       wCHR_Q[3'd3 - {1'b0, rNX4[1:0]}]};

    assign wLUT_A = {1'b0, rCOLOR4, wPEN};

    // ------------------------------------------------------------
    // Sprite: ogni riga si prepara mentre si mostra la precedente
    // ------------------------------------------------------------
    localparam [1:0] S_IDLE = 2'd0, S_CLEAR = 2'd1, S_DRAW = 2'd2;

    reg [1:0] rSTATE;
    reg [8:0] rTARGET;             // riga del gioco da preparare
    reg [7:0] rCOUNT;
    reg [2:0] rSPR;
    reg [3:0] rPY;

    wire [15:0] wATTR = iSPR_ATTR[{rSPR, 4'b0000} +: 16];
    wire [15:0] wPOS  = iSPR_POS [{rSPR, 4'b0000} +: 16];

    // posizione lungo la riga originale, con giro a 256
    wire [7:0] wDX    = rTARGET[7:0] + wPOS[15:8] - 8'd17;
    // come sulla scheda originale, gli sprite 0 e 7 non si vedono
    wire       wHIT   = (wDX[7:4] == 4'd0) && rSPR != 3'd0 && rSPR != 3'd7 &&
                        rTARGET >= 9'd17 && rTARGET < 9'd273;
    // i primi sprite (1 e 2) sono spostati di un pixel
    wire signed [9:0] wSY = $signed({2'b00, wPOS[7:0]}) - 10'sd31
                          + ((rSPR < 3'd3) ? 10'sd1 : 10'sd0)
                          + $signed({6'd0, rPY});

    wire [3:0] wPX = wATTR[0] ? ~wDX[3:0] : wDX[3:0];
    wire [3:0] wPYS = wATTR[1] ? ~rPY : rPY;
    wire [1:0] wQUARTER = wPX[3:2] + 2'd1;

    assign wSPR_A = {wATTR[7:2], wPYS[3], wQUARTER, wPYS[2:0]};

    reg       rV1, rV2;
    reg [7:0] rBX1, rBX2;
    reg [4:0] rSC1;
    reg [1:0] rPX1;

    wire [1:0] wSPEN = {wSPR_Q[3'd7 - {1'b0, rPX1}],
                        wSPR_Q[3'd3 - {1'b0, rPX1}]};
    assign wSLUT_A = {1'b0, rSC1, wSPEN};

    always @(posedge iCLK)
    begin
        rV1 <= 1'b0;

        if (iRESET)
            rSTATE <= S_IDLE;
        else
            case (rSTATE)
                S_IDLE:
                    if (rX == 11'd0 && (rY == 10'd627 ||
                                        (rY[0] && rY < 10'd575)))
                    begin
                        rTARGET <= (rY == 10'd627) ? 9'd0 : rY[9:1] + 1'b1;
                        rCOUNT  <= 8'd0;
                        rSTATE  <= S_CLEAR;
                    end

                S_CLEAR:
                begin
                    rCOUNT <= rCOUNT + 1'b1;
                    rSPR   <= 3'd7;         // i primi vanno sopra agli altri
                    rPY    <= 4'd0;
                    if (rCOUNT == 8'd255)
                        rSTATE <= S_DRAW;
                end

                default:
                begin
                    rV1  <= wHIT && wSY >= 10'sd0 && wSY < 10'sd224;
                    rBX1 <= 8'd223 - wSY[7:0];
                    rSC1 <= wATTR[12:8];
                    rPX1 <= wPX[1:0];

                    rPY <= rPY + 1'b1;
                    if (rPY == 4'd15)
                    begin
                        rSPR <= rSPR - 1'b1;
                        if (rSPR == 3'd0)
                            rSTATE <= S_IDLE;
                    end
                end
            endcase

        rV2  <= rV1;
        rBX2 <= rBX1;
    end

    // due righe: una si mostra, l'altra si prepara. Colore 0 = trasparente
    wire       wLB_WE = (rSTATE == S_CLEAR) || (rV2 && wSLUT_Q != 4'd0);
    wire [8:0] wLB_WA = {rTARGET[0], (rSTATE == S_CLEAR) ? rCOUNT : rBX2};
    wire [3:0] wLB_WD = (rSTATE == S_CLEAR) ? 4'd0 : wSLUT_Q;

    reg  [8:0] rLB_RA3, rLB_RA2, rLB_RA1, rLB_RA4;
    wire [3:0] wLB_Q, wNC5;

    DPRAM #(.AW(9), .DW(4)) LINE_inst
    (
        .iCLK_A(iCLK), .iWE(wLB_WE), .iADDR_A(wLB_WA),
        .iDATA(wLB_WD), .oA(wNC5),
        .iCLK_B(iCLK), .iADDR_B(rLB_RA4), .oB(wLB_Q)
    );

    // ------------------------------------------------------------
    // Uscita
    // ------------------------------------------------------------
    reg [6:0] rIN, rDE, rHS, rVS;

    always @(posedge iCLK)
    begin
        // stadio 5: caratteri e sprite pronti insieme
        rLB_RA1 <= {rY[1], wGX[7:0]};
        rLB_RA2 <= rLB_RA1;
        rLB_RA3 <= rLB_RA2;
        rLB_RA4 <= rLB_RA3;

        rIN <= {rIN[5:0], wINSIDE};
        rDE <= {rDE[5:0], !iRESET && rX < 11'd800 &&
                          (rY < 10'd588 || rY >= 10'd616)};
        rHS <= {rHS[5:0], rX >= 11'd840 && rX < 11'd968};
        rVS <= {rVS[5:0], rY >= 10'd589 && rY < 10'd593};

        // stadio 6: gli sprite coprono i caratteri
        rPIXEL <= (wLB_Q != 4'd0) ? wLB_Q : wLUT_Q;

        // stadio 8: resistenze della scheda originale
        oRED   <= rIN[6] ? (wPAL_Q[0] ? 8'h21 : 8'd0) + (wPAL_Q[1] ? 8'h47 : 8'd0)
                         + (wPAL_Q[2] ? 8'h97 : 8'd0) : 8'd0;
        oGREEN <= rIN[6] ? (wPAL_Q[3] ? 8'h21 : 8'd0) + (wPAL_Q[4] ? 8'h47 : 8'd0)
                         + (wPAL_Q[5] ? 8'h97 : 8'd0) : 8'd0;
        oBLUE  <= rIN[6] ? (wPAL_Q[6] ? 8'h51 : 8'd0)
                         + (wPAL_Q[7] ? 8'hAE : 8'd0) : 8'd0;
        oDE    <= rDE[6];
        oHSYNC <= rHS[6];
        oVSYNC <= rVS[6];
    end

endmodule
