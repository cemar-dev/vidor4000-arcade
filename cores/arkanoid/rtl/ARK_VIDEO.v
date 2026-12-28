/*
 * Video Arkanoid su HDMI 800x600 a 60 Hz.
 *
 * Lo schermo del gioco (224x256, verticale) e' raddoppiato: 448x512, al
 * centro. Ogni riga si prepara mentre la TV mostra la precedente: prima i
 * 28 caratteri, poi gli sprite sopra. Il gioco va a 59,2 quadri al
 * secondo, la TV a 60,3.
 *
 * Il monitor originale era ruotato: x originale = riga sulla TV,
 * y originale = 239 - colonna sulla TV.
 */
module ARK_VIDEO
(
    input             iCLK,         // 24 MHz: preparazione delle righe
    input             iRESET,
    input             iVISIBLE,     // il gioco ha finito il vblank
    input             iGFX_BANK,
    input             iPAL_BANK,

    // colori
    input             iWR,
    input      [17:0] iWR_ADDR,
    input      [3:0]  iWR_DATA,

    // memoria video
    output reg [10:0] oV_ADDR,
    input      [15:0] iV_DATA,

    // grafica nella SDRAM
    output reg        oREQ,
    output reg [14:0] oREQ_ADDR,
    input             iACK,
    input             iVALID,
    input      [23:0] iDATA,

    // uscita
    input             iVCLK,        // 40 MHz
    input             iVRESET,
    input             iLOADED,      // 0 = barre colorate
    output reg [7:0]  oRED,
    output reg [7:0]  oGREEN,
    output reg [7:0]  oBLUE,
    output reg        oHSYNC,
    output reg        oVSYNC,
    output reg        oDE
);

    localparam [10:0] LEFT = 11'd176;    // (800 - 448) / 2

    // ------------------------------------------------------------
    // Contatori: 1056 x 628, 60,3 Hz. La riga 0 e' la prima del gioco:
    // si vedono le righe 584-627 (nere), 0-511 (gioco) e 512-555 (nere)
    // ------------------------------------------------------------
    reg [10:0] rX;
    reg [9:0]  rY;
    reg        rREQ_LINE;           // cambia per chiedere una riga
    reg [7:0]  rREQ_X;
    reg        rFRAME;              // cambia prima di ogni quadro

    wire wLINE_END = (rX == 11'd1055);

    always @(posedge iVCLK)
    begin
        if (iVRESET)
        begin
            rX        <= 11'd0;
            rY        <= 10'd560;
            rREQ_LINE <= 1'b0;
            rREQ_X    <= 8'd0;
            rFRAME    <= 1'b0;
        end
        else
        begin
            rX <= wLINE_END ? 11'd0 : rX + 1'b1;

            if (wLINE_END)
            begin
                rY <= (rY == 10'd627) ? 10'd0 : rY + 1'b1;
                if (rY == 10'd600)
                    rFRAME <= ~rFRAME;
            end

            // la riga n+1 si prepara mentre si mostra la n
            if (rX == 11'd2 && (rY == 10'd626 || (!rY[0] && rY < 10'd510)))
            begin
                rREQ_X    <= (rY == 10'd626) ? 8'd0 : rY[8:1] + 8'd1;
                rREQ_LINE <= ~rREQ_LINE;
            end
        end
    end

    // ------------------------------------------------------------
    // Fotografia degli sprite: 16 da 4 byte, due copie
    // ------------------------------------------------------------
    reg         rPAGE;              // copia che si mostra
    reg         rFRESH;             // l'altra copia e' completa e nuova
    reg         rSNAP;              // copia da fare
    reg  [4:0]  rCOPY_A;
    reg         rCOPY_WE;
    reg  [4:0]  rSPR_A;
    wire [15:0] wSPR_Q, wNC0;

    DPRAM #(.AW(6), .DW(16)) SPR_inst
    (
        .iCLK_A(iCLK), .iWE(rCOPY_WE), .iADDR_A({~rPAGE, rCOPY_A}),
        .iDATA(iV_DATA), .oA(wNC0),
        .iCLK_B(iCLK), .iADDR_B({rPAGE, rSPR_A}), .oB(wSPR_Q)
    );

    // ------------------------------------------------------------
    // Preparazione di una riga
    // ------------------------------------------------------------
    localparam [3:0]
        S_IDLE = 4'd0, S_COPY  = 4'd1, S_TILE  = 4'd2, S_TILE1 = 4'd3,
        S_TILE2 = 4'd4, S_TILE3 = 4'd5, S_SPR  = 4'd6, S_SPR1  = 4'd7,
        S_SPR2 = 4'd8, S_SPR3  = 4'd9, S_SPR4  = 4'd10, S_SPR5 = 4'd11,
        S_SPR6 = 4'd12;

    reg [3:0] rSTATE;
    reg [2:0] rTGL_LINE, rTGL_FRAME;
    reg       rLINE_TODO, rFRAME_TODO;
    reg [7:0] rLX;                  // x originale della riga
    reg [4:0] rCOL;                 // 0-27, poi numero dello sprite
    reg [5:0] rCOPY_N;

    // una lettura di grafica: dove va e con quale colore
    reg        rOUT;                // letta o in arrivo, non ancora disegnata
    reg signed [9:0] rOUT_Y;
    reg [4:0]  rOUT_COLOR;
    reg        rOUT_SPR;

    reg        rDRAW;               // si sta disegnando
    reg [2:0]  rK;
    reg [23:0] rBITS;
    reg signed [9:0] rDY;
    reg [4:0]  rDCOLOR;
    reg        rDSPR;
    reg        rARRIVED;
    reg [23:0] rARR_BITS;

    // sprite
    reg [7:0]  rSX, rSY;
    reg [9:0]  rSCODE;
    reg [4:0]  rSCOLOR;
    wire [7:0] wDX = rLX - rSX;
    wire       wHIT = (rLX >= rSX) && wDX < 8'd8;
    wire signed [9:0] wSTOP = 10'sd248 - $signed({2'b00, rSY});

    wire wCAN_DRAW = !rDRAW || rK == 3'd7;

    always @(posedge iCLK)
    begin
        rTGL_LINE  <= {rTGL_LINE[1:0], rREQ_LINE};
        rTGL_FRAME <= {rTGL_FRAME[1:0], rFRAME};
        rCOPY_WE   <= 1'b0;

        if (iRESET)
        begin
            rSTATE     <= S_IDLE;
            rLINE_TODO <= 1'b0;
            rFRAME_TODO <= 1'b0;
            rSNAP      <= 1'b0;
            rFRESH     <= 1'b0;
            rPAGE      <= 1'b0;
            oREQ       <= 1'b0;
            rOUT       <= 1'b0;
            rDRAW      <= 1'b0;
            rARRIVED   <= 1'b0;
        end
        else
        begin
            if (iVISIBLE)
                rSNAP <= 1'b1;

            if (rTGL_LINE[2] != rTGL_LINE[1])
            begin
                rLINE_TODO <= 1'b1;
                rLX        <= rREQ_X;
            end

            // nuovo quadro sulla TV: si passa alla copia piu' recente
            if (rTGL_FRAME[2] != rTGL_FRAME[1])
                rFRAME_TODO <= 1'b1;
            else if (rFRAME_TODO && rSTATE == S_IDLE)
            begin
                rFRAME_TODO <= 1'b0;
                rFRESH      <= 1'b0;
                if (rFRESH)
                    rPAGE <= ~rPAGE;
            end

            // grafica in arrivo
            if (iACK)
                oREQ <= 1'b0;

            if (iVALID)
            begin
                rARRIVED  <= 1'b1;
                rARR_BITS <= iDATA;
            end

            if (rDRAW)
            begin
                rK <= rK + 1'b1;
                if (rK == 3'd7)
                    rDRAW <= 1'b0;
            end

            if (rARRIVED && wCAN_DRAW)
            begin
                rDRAW    <= 1'b1;
                rK       <= 3'd0;
                rBITS    <= rARR_BITS;
                rDY      <= rOUT_Y;
                rDCOLOR  <= rOUT_COLOR;
                rDSPR    <= rOUT_SPR;
                rARRIVED <= 1'b0;
                rOUT     <= 1'b0;
            end

            case (rSTATE)
                S_IDLE:
                    if (rFRAME_TODO)
                        ;
                    else if (rLINE_TODO)
                    begin
                        rLINE_TODO <= 1'b0;
                        rCOL       <= 5'd0;
                        rSTATE     <= S_TILE;
                    end
                    else if (rSNAP)
                    begin
                        rSNAP   <= 1'b0;
                        rFRESH  <= 1'b0;
                        rCOPY_N <= 6'd0;
                        oV_ADDR <= 11'h400;
                        rSTATE  <= S_COPY;
                    end

                // il dato arriva un clock dopo l'indirizzo, come la scrittura
                S_COPY:
                begin
                    rCOPY_N  <= rCOPY_N + 1'b1;
                    oV_ADDR  <= oV_ADDR + 1'b1;
                    rCOPY_WE <= (rCOPY_N < 6'd32);
                    rCOPY_A  <= rCOPY_N[4:0];
                    if (rCOPY_N == 6'd33)
                    begin
                        rFRESH <= 1'b1;
                        rSTATE <= S_IDLE;
                    end
                end

                // caratteri, da sinistra a destra: righe originali 29-2
                S_TILE:
                begin
                    oV_ADDR <= {1'b0, 5'd29 - rCOL, rLX[7:3]};
                    rSTATE  <= S_TILE1;
                end
                S_TILE1: rSTATE <= S_TILE2;
                S_TILE2: rSTATE <= S_TILE3;

                S_TILE3:
                    if (!rOUT)
                    begin
                        rOUT       <= 1'b1;
                        oREQ       <= 1'b1;
                        oREQ_ADDR  <= {iGFX_BANK, iV_DATA[2:0], iV_DATA[15:8], rLX[2:0]};
                        rOUT_Y     <= {2'b00, 5'd29 - rCOL, 3'b000};
                        rOUT_COLOR <= iV_DATA[7:3];
                        rOUT_SPR   <= 1'b0;

                        rCOL   <= rCOL + 1'b1;
                        rSTATE <= S_TILE;
                        if (rCOL == 5'd27)
                        begin
                            rCOL   <= 5'd0;
                            rSTATE <= S_SPR;
                        end
                    end

                // sprite: gli ultimi stanno sopra
                S_SPR:
                begin
                    rSPR_A <= {rCOL[3:0], 1'b0};
                    rSTATE <= S_SPR1;
                end
                S_SPR1:
                begin
                    rSPR_A <= {rCOL[3:0], 1'b1};
                    rSTATE <= S_SPR2;
                end
                S_SPR2:
                begin
                    {rSY, rSX} <= wSPR_Q;
                    rSTATE     <= S_SPR3;
                end
                S_SPR3:
                begin
                    rSCODE  <= {wSPR_Q[1:0], wSPR_Q[15:8]};
                    rSCOLOR <= wSPR_Q[7:3];
                    rSTATE  <= wHIT ? S_SPR4 : S_SPR6;
                end
                // due caratteri, uno sotto l'altro
                S_SPR4, S_SPR5:
                    if (!rOUT)
                    begin
                        rOUT       <= 1'b1;
                        oREQ       <= 1'b1;
                        oREQ_ADDR  <= {iGFX_BANK, rSCODE, rSTATE == S_SPR5, wDX[2:0]};
                        rOUT_Y     <= (rSTATE == S_SPR5) ? wSTOP : wSTOP - 10'sd8;
                        rOUT_COLOR <= rSCOLOR;
                        rOUT_SPR   <= 1'b1;
                        rSTATE     <= (rSTATE == S_SPR4) ? S_SPR5 : S_SPR6;
                    end
                default:
                begin
                    rCOL   <= rCOL + 1'b1;
                    rSTATE <= (rCOL[3:0] == 4'd15) ? S_IDLE : S_SPR;
                end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Due righe: una si mostra, l'altra si prepara
    // ------------------------------------------------------------
    wire [2:0]  wPEN = {rBITS[5'd16 + {2'b00, rK}], rBITS[5'd8 + {2'b00, rK}], rBITS[{2'b00, rK}]};
    wire signed [9:0] wPY = rDY + $signed({7'd0, rK});
    reg         rLB_WE;
    reg  [8:0]  rLB_WA;
    reg  [8:0]  rLB_WD;
    reg  [8:0]  rLB_RA;
    wire [8:0]  wLB_Q, wNC1;

    always @(posedge iCLK)
    begin
        rLB_WE <= rDRAW && wPY >= 10'sd16 && wPY < 10'sd240 &&
                  (!rDSPR || wPEN != 3'd0);
        rLB_WA <= {rLX[0], 8'd239 - wPY[7:0]};
        rLB_WD <= {iPAL_BANK, rDCOLOR, wPEN};
    end

    DPRAM #(.AW(9), .DW(9)) LINE_inst
    (
        .iCLK_A(iCLK), .iWE(rLB_WE), .iADDR_A(rLB_WA),
        .iDATA(rLB_WD), .oA(wNC1),
        .iCLK_B(iVCLK), .iADDR_B(rLB_RA), .oB(wLB_Q)
    );

    // ------------------------------------------------------------
    // Colori: 2C800 rosso, 2CA00 verde, 2CC00 blu, 4 bit ciascuno
    // ------------------------------------------------------------
    wire       wPAL_WR = iWR && iWR_ADDR[17:11] == 7'b1011001;
    wire [3:0] wR, wG, wB, wNC2, wNC3, wNC4;

    DPRAM #(.AW(9), .DW(4)) RED_inst
    (
        .iCLK_A(iCLK), .iWE(wPAL_WR && iWR_ADDR[10:9] == 2'd0),
        .iADDR_A(iWR_ADDR[8:0]), .iDATA(iWR_DATA), .oA(wNC2),
        .iCLK_B(iVCLK), .iADDR_B(wLB_Q), .oB(wR)
    );
    DPRAM #(.AW(9), .DW(4)) GREEN_inst
    (
        .iCLK_A(iCLK), .iWE(wPAL_WR && iWR_ADDR[10:9] == 2'd1),
        .iADDR_A(iWR_ADDR[8:0]), .iDATA(iWR_DATA), .oA(wNC3),
        .iCLK_B(iVCLK), .iADDR_B(wLB_Q), .oB(wG)
    );
    DPRAM #(.AW(9), .DW(4)) BLUE_inst
    (
        .iCLK_A(iCLK), .iWE(wPAL_WR && iWR_ADDR[10:9] == 2'd2),
        .iADDR_A(iWR_ADDR[8:0]), .iDATA(iWR_DATA), .oA(wNC4),
        .iCLK_B(iVCLK), .iADDR_B(wLB_Q), .oB(wB)
    );

    // ------------------------------------------------------------
    // Uscita
    // ------------------------------------------------------------
    wire [10:0] wGX = (rX - LEFT) >> 1;
    reg  [2:0]  rIN, rDE, rHS, rVS;
    reg  [2:0]  rBAR0, rBAR1, rBAR2;
    reg  [1:0]  rLOADED;

    always @(posedge iVCLK)
    begin
        rLOADED <= {rLOADED[0], iLOADED};
        rLB_RA  <= {rY[1], wGX[7:0]};

        rIN <= {rIN[1:0], rX >= LEFT && rX < LEFT + 11'd448 && rY < 10'd512};
        rDE <= {rDE[1:0], !iVRESET && rX < 11'd800 &&
                          (rY < 10'd556 || rY >= 10'd584)};
        rHS <= {rHS[1:0], rX >= 11'd840 && rX < 11'd968};
        rVS <= {rVS[1:0], rY >= 10'd557 && rY < 10'd561};

        rBAR0 <= wGX[7:5];
        rBAR1 <= rBAR0;
        rBAR2 <= rBAR1;

        oRED   <= !rIN[2] ? 8'd0 : rLOADED[1] ? {wR, wR} : {8{rBAR2[2]}};
        oGREEN <= !rIN[2] ? 8'd0 : rLOADED[1] ? {wG, wG} : {8{rBAR2[1]}};
        oBLUE  <= !rIN[2] ? 8'd0 : rLOADED[1] ? {wB, wB} : {8{rBAR2[0]}};
        oDE    <= rDE[2];
        oHSYNC <= rHS[2];
        oVSYNC <= rVS[2];
    end

endmodule
