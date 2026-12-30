/*
 * Video di 1942 su HDMI 800x600 a 60 Hz.
 *
 * Lo schermo del gioco (224x256, verticale) e' raddoppiato: 448x512, al
 * centro. Ogni riga si prepara mentre la TV mostra la precedente: sfondo,
 * sprite, caratteri. Il gioco va a 59,6 quadri al secondo, la TV a 60,3.
 *
 * Il monitor originale era ruotato: x originale = 255 - riga sulla TV,
 * y originale = 16 + colonna sulla TV.
 */
module C42_VIDEO
(
    input             iCLK,         // 24 MHz: preparazione delle righe
    input             iRESET,
    input             iVISIBLE,     // il gioco ha finito il vblank
    input      [8:0]  iSCROLL,
    input      [1:0]  iPAL_BANK,

    // colori
    input             iWR,
    input      [17:0] iWR_ADDR,
    input      [3:0]  iWR_DATA,

    // memoria video
    output reg [9:0]  oFG_ADDR,
    input      [15:0] iFG_DATA,
    output reg [8:0]  oBG_ADDR,
    input      [15:0] iBG_DATA,
    output reg [6:0]  oSPR_ADDR,
    input      [7:0]  iSPR_DATA,

    // grafica nella SDRAM
    output reg        oREQ,
    output reg [16:0] oREQ_ADDR,
    input             iACK,
    input             iVALID,
    input      [31:0] iDATA,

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
                rREQ_X    <= (rY == 10'd626) ? 8'd255 : 8'd254 - rY[8:1];
                rREQ_LINE <= ~rREQ_LINE;
            end
        end
    end

    // ------------------------------------------------------------
    // Fotografia di sprite (32 da 4 byte) e sfondo, due copie
    // ------------------------------------------------------------
    reg         rPAGE;              // copia che si mostra
    reg         rFRESH;             // l'altra copia e' completa e nuova
    reg         rSNAP;              // copia da fare
    reg  [6:0]  rCOPY_A;
    reg         rCOPY_WE;
    reg  [6:0]  rSPR_A;
    wire [7:0]  wSPR_Q, wNC0;
    reg  [8:0]  rSCROLL0, rSCROLL1;
    reg  [1:0]  rBANK0, rBANK1;

    DPRAM #(.AW(8)) SPR_inst
    (
        .iCLK_A(iCLK), .iWE(rCOPY_WE), .iADDR_A({~rPAGE, rCOPY_A}),
        .iDATA(iSPR_DATA), .oA(wNC0),
        .iCLK_B(iCLK), .iADDR_B({rPAGE, rSPR_A}), .oB(wSPR_Q)
    );

    wire [8:0] wSCROLL = rPAGE ? rSCROLL1 : rSCROLL0;
    wire [1:0] wBANK   = rPAGE ? rBANK1 : rBANK0;

    // ------------------------------------------------------------
    // Preparazione di una riga
    // ------------------------------------------------------------
    localparam [3:0]
        S_IDLE = 4'd0, S_COPY = 4'd1, S_BG   = 4'd2,  S_BG1  = 4'd3,
        S_BG2  = 4'd4, S_BG3  = 4'd5, S_SPR  = 4'd6,  S_SPR1 = 4'd7,
        S_SPR2 = 4'd8, S_FG   = 4'd9, S_FG1  = 4'd10, S_FG2  = 4'd11,
        S_FG3  = 4'd12;

    localparam [1:0] L_BG = 2'd0, L_SPR = 2'd1, L_FG = 2'd2;

    reg [3:0] rSTATE;
    reg [2:0] rTGL_LINE, rTGL_FRAME;
    reg       rLINE_TODO, rFRAME_TODO;
    reg [7:0] rLX;                  // x originale della riga
    reg [8:0] rMX;                  // x dentro lo sfondo
    reg [4:0] rN;                   // casella o sprite
    reg [7:0] rCOPY_N;
    reg       rHALF;                // meta' di una casella da 16

    // cosa disegnare: viaggia insieme alla lettura
    // {piano 2, y 10, colore 6, capovolto, solo meta' alta, solo meta' bassa}
    reg [20:0] rREQ_M, rFLY_M, rLAND_M;
    reg [31:0] rBITS;
    reg [20:0] rDRAW_M;
    reg        rDRAW;
    reg [1:0]  rK;

    // sfondo
    wire [8:0] wBG_CODE = {iBG_DATA[15], iBG_DATA[7:0]};
    wire       wBG_FX   = iBG_DATA[13];
    wire       wBG_FY   = iBG_DATA[14];

    // sprite
    reg [2:0]  rBYTE;
    reg [7:0]  rS0, rS1, rS2;
    reg [3:0]  rCELL;
    reg [3:0]  rDX;
    wire signed [9:0] wSX  = $signed({2'b00, wSPR_Q}) - (rS1[4] ? 10'sd256 : 10'sd0);
    wire signed [9:0] wSDX = $signed({2'b00, rLX}) - wSX;
    wire       wHIT  = wSDX >= 10'sd0 && wSDX < 10'sd16;
    wire [3:0] wMASK = (rS1[7:6] == 2'd0) ? 4'd0 : (rS1[7:6] == 2'd1) ? 4'd1 :
                       (rS1[7:6] == 2'd2) ? 4'd3 : 4'd15;
    wire [8:0] wSCODE = {rS0[7], rS1[5], rS0[6:0]};
    wire [9:0] wSYY   = {2'b00, rS2} + {2'b00, rCELL, rHALF, 3'b000};
    wire       wSEEN  = wSYY >= 10'd9 && wSYY < 10'd240;
    wire       wSLAST = (rCELL == wMASK && rHALF) || wSYY >= 10'd240;

    wire wFREE = !oREQ || iACK;     // si puo' chiedere

    always @(posedge iCLK)
    begin
        rTGL_LINE  <= {rTGL_LINE[1:0], rREQ_LINE};
        rTGL_FRAME <= {rTGL_FRAME[1:0], rFRAME};
        rCOPY_WE   <= 1'b0;
        // quando arriva un dato si puo' gia' essere presa la lettura dopo:
        // serve il valore di un clock prima
        rLAND_M    <= rFLY_M;

        if (iRESET)
        begin
            rSTATE      <= S_IDLE;
            rLINE_TODO  <= 1'b0;
            rFRAME_TODO <= 1'b0;
            rSNAP       <= 1'b0;
            rFRESH      <= 1'b0;
            rPAGE       <= 1'b0;
            oREQ        <= 1'b0;
            rDRAW       <= 1'b0;
            {rSCROLL0, rSCROLL1} <= 18'd0;
            {rBANK0, rBANK1}     <= 4'd0;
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

            // grafica in arrivo: una ogni 4 clock, il tempo di disegnarla
            if (iACK)
            begin
                oREQ   <= 1'b0;
                rFLY_M <= rREQ_M;
            end

            rK <= rK + 1'b1;
            if (rK == 2'd3)
                rDRAW <= 1'b0;

            if (iVALID)
            begin
                rDRAW   <= 1'b1;
                rK      <= 2'd0;
                rBITS   <= iDATA;
                rDRAW_M <= rLAND_M;
            end

            case (rSTATE)
                S_IDLE:
                    if (rFRAME_TODO)
                        ;
                    else if (rLINE_TODO)
                    begin
                        rLINE_TODO <= 1'b0;
                        rMX        <= {1'b0, rLX} + wSCROLL;
                        rN         <= 5'd1;
                        rSTATE     <= S_BG;
                    end
                    else if (rSNAP)
                    begin
                        rSNAP     <= 1'b0;
                        rFRESH    <= 1'b0;
                        rCOPY_N   <= 8'd0;
                        oSPR_ADDR <= 7'd0;
                        rSTATE    <= S_COPY;
                    end

                // il dato arriva un clock dopo l'indirizzo, come la scrittura
                S_COPY:
                begin
                    rCOPY_N   <= rCOPY_N + 1'b1;
                    oSPR_ADDR <= oSPR_ADDR + 1'b1;
                    rCOPY_WE  <= (rCOPY_N < 8'd128);
                    rCOPY_A   <= rCOPY_N[6:0];
                    if (rCOPY_N == 8'd129)
                    begin
                        if (rPAGE) begin rSCROLL0 <= iSCROLL; rBANK0 <= iPAL_BANK; end
                        else       begin rSCROLL1 <= iSCROLL; rBANK1 <= iPAL_BANK; end
                        rFRESH <= 1'b1;
                        rSTATE <= S_IDLE;
                    end
                end

                // sfondo: 14 caselle, righe originali 16-239
                S_BG:
                begin
                    oBG_ADDR <= {rMX[8:4], rN[3:0]};
                    rHALF    <= 1'b0;
                    rSTATE   <= S_BG1;
                end
                S_BG1: rSTATE <= S_BG2;
                S_BG2: rSTATE <= S_BG3;
                S_BG3:
                    if (wFREE)
                    begin
                        oREQ      <= 1'b1;
                        oREQ_ADDR <= {3'b010, wBG_CODE, rMX[3:0] ^ {4{wBG_FX}}, rHALF ^ wBG_FY};
                        rREQ_M    <= {L_BG, 1'b0, rN, rHALF, 3'b000, 1'b0, iBG_DATA[12:8],
                                      wBG_FY, 2'b00};
                        rHALF     <= 1'b1;
                        if (rHALF)
                        begin
                            rN     <= rN + 1'b1;
                            rSTATE <= S_BG;
                            if (rN == 5'd14)
                            begin
                                rN     <= 5'd31;
                                rBYTE  <= 3'd0;
                                rSTATE <= S_SPR;
                            end
                        end
                    end

                // sprite: il numero 0 sta sopra a tutti
                S_SPR:
                begin
                    rBYTE  <= rBYTE + 1'b1;
                    rSPR_A <= {rN, rBYTE[1:0]};
                    case (rBYTE)
                        3'd2: rS0 <= wSPR_Q;
                        3'd3: rS1 <= wSPR_Q;
                        3'd4: rS2 <= wSPR_Q;
                        default: ;
                    endcase
                    if (rBYTE == 3'd5)
                    begin
                        rDX    <= wSDX[3:0];
                        rCELL  <= 4'd0;
                        rHALF  <= 1'b0;
                        rSTATE <= wHIT ? S_SPR1 : S_SPR2;
                    end
                end
                // 1, 2, 4 o 16 caselle in fila
                S_SPR1:
                    if (!wSEEN || wFREE)
                    begin
                        if (wSEEN)
                        begin
                            oREQ      <= 1'b1;
                            oREQ_ADDR <= {3'b011, wSCODE[8:4],
                                          (wSCODE[3:0] & ~wMASK) | rCELL, rDX, rHALF};
                            rREQ_M    <= {L_SPR, wSYY, 2'b00, rS1[3:0], 1'b0,
                                          rN[4:3] == 2'd2, rN[4:3] == 2'd3};
                        end
                        {rCELL, rHALF} <= {rCELL, rHALF} + 1'b1;
                        if (wSLAST)
                            rSTATE <= S_SPR2;
                    end
                S_SPR2:
                begin
                    rBYTE  <= 3'd0;
                    rN     <= rN - 1'b1;
                    rSTATE <= S_SPR;
                    if (rN == 5'd0)
                    begin
                        rN     <= 5'd2;
                        rSTATE <= S_FG;
                    end
                end

                // caratteri: 28, sopra a tutto
                S_FG:
                begin
                    oFG_ADDR <= {rN, rLX[7:3]};
                    rSTATE   <= S_FG1;
                end
                S_FG1: rSTATE <= S_FG2;
                S_FG2: rSTATE <= S_FG3;
                default:
                    if (wFREE)
                    begin
                        oREQ      <= 1'b1;
                        oREQ_ADDR <= {5'b10000, iFG_DATA[15], iFG_DATA[7:0], rLX[2:0]};
                        rREQ_M    <= {L_FG, 2'b00, rN, 3'b000, iFG_DATA[13:8], 3'b000};
                        rN        <= rN + 1'b1;
                        rSTATE    <= (rN == 5'd29) ? S_IDLE : S_FG;
                    end
            endcase
        end
    end

    // ------------------------------------------------------------
    // Disegno: 2 pixel per clock. Le tabelle danno il colore finale:
    // 00-3F sfondo, 40-4F sprite, 80-8F caratteri
    // ------------------------------------------------------------
    wire [1:0] wLAYER = rDRAW_M[20:19];
    wire [9:0] wY0    = rDRAW_M[18:9] + {7'd0, rK, 1'b0};
    wire [9:0] wY1    = wY0 + 10'd1;
    wire [5:0] wCOLOR = rDRAW_M[8:3];
    wire [2:0] wB0    = {rK, 1'b0} ^ {3{rDRAW_M[2]}};
    wire [2:0] wB1    = {rK, 1'b1} ^ {3{rDRAW_M[2]}};
    wire [3:0] wP0    = {rBITS[{2'd3, wB0}], rBITS[{2'd2, wB0}], rBITS[{2'd1, wB0}], rBITS[{2'd0, wB0}]};
    wire [3:0] wP1    = {rBITS[{2'd3, wB1}], rBITS[{2'd2, wB1}], rBITS[{2'd1, wB1}], rBITS[{2'd0, wB1}]};

    wire       wLUT_WR = iWR && iWR_ADDR[17:10] == 8'hF0 && iWR_ADDR[9:8] == 2'd3 ||
                         iWR && iWR_ADDR[17:10] == 8'hF1 && !iWR_ADDR[9];
    // 3C300 caratteri, 3C400 sfondo, 3C500 sprite
    wire [1:0] wLUT_N  = iWR_ADDR[9:8] + 2'd1;      // 0, 1, 2
    wire [3:0] wFG0, wFG1, wBG0, wBG1, wSP0, wSP1;

    DPRAM #(.AW(8), .DW(4)) FG_LUT_inst
    (
        .iCLK_A(iCLK), .iWE(wLUT_WR && wLUT_N == 2'd0), .iDATA(iWR_DATA),
        .iADDR_A(iWR ? iWR_ADDR[7:0] : {wCOLOR, wP0[1:0]}), .oA(wFG0),
        .iCLK_B(iCLK), .iADDR_B({wCOLOR, wP1[1:0]}), .oB(wFG1)
    );
    DPRAM #(.AW(8), .DW(4)) BG_LUT_inst
    (
        .iCLK_A(iCLK), .iWE(wLUT_WR && wLUT_N == 2'd1), .iDATA(iWR_DATA),
        .iADDR_A(iWR ? iWR_ADDR[7:0] : {wCOLOR[4:0], wP0[2:0]}), .oA(wBG0),
        .iCLK_B(iCLK), .iADDR_B({wCOLOR[4:0], wP1[2:0]}), .oB(wBG1)
    );
    DPRAM #(.AW(8), .DW(4)) SPR_LUT_inst
    (
        .iCLK_A(iCLK), .iWE(wLUT_WR && wLUT_N == 2'd2), .iDATA(iWR_DATA),
        .iADDR_A(iWR ? iWR_ADDR[7:0] : {wCOLOR[3:0], wP0}), .oA(wSP0),
        .iCLK_B(iCLK), .iADDR_B({wCOLOR[3:0], wP1}), .oB(wSP1)
    );

    // gli sprite 16-23 si vedono fino alla riga 128, i 24-31 dopo
    function shown(input [9:0] y, input [3:0] pen, input [1:0] layer,
                   input upper, input lower);
        shown = !(layer == L_SPR && pen == 4'd15) &&
                !(layer == L_FG  && pen[1:0] == 2'd0) &&
                !(upper && y > 10'd128) && !(lower && y < 10'd129);
    endfunction

    reg [1:0]  rLAYER;
    reg        rW0, rW1, rODD, rSIDE;
    reg [6:0]  rA0, rA1;

    always @(posedge iCLK)
    begin
        rLAYER <= wLAYER;
        rW0    <= rDRAW && shown(wY0, wP0, wLAYER, rDRAW_M[1], rDRAW_M[0]);
        rW1    <= rDRAW && shown(wY1, wP1, wLAYER, rDRAW_M[1], rDRAW_M[0]);
        rODD   <= wY0[0];
        rA0    <= wY0[7:1];
        rA1    <= wY1[7:1];
        rSIDE  <= rLX[0];
    end

    wire [7:0] wC0 = (rLAYER == L_BG)  ? {2'b00, wBANK, wBG0} :
                     (rLAYER == L_SPR) ? {4'h4, wSP0} : {4'h8, wFG0};
    wire [7:0] wC1 = (rLAYER == L_BG)  ? {2'b00, wBANK, wBG1} :
                     (rLAYER == L_SPR) ? {4'h4, wSP1} : {4'h8, wFG1};

    // ------------------------------------------------------------
    // Due righe: una si mostra, l'altra si prepara. Pixel pari e dispari
    // stanno in due memorie
    // ------------------------------------------------------------
    reg  [8:0]  rLB_RA;
    reg         rLB_ODD;
    wire [7:0]  wLB_E, wLB_O, wNC1, wNC2;

    DPRAM #(.AW(8)) EVEN_inst
    (
        .iCLK_A(iCLK), .iWE(rODD ? rW1 : rW0), .iADDR_A({rSIDE, rODD ? rA1 : rA0}),
        .iDATA(rODD ? wC1 : wC0), .oA(wNC1),
        .iCLK_B(iVCLK), .iADDR_B(rLB_RA[8:1]), .oB(wLB_E)
    );
    DPRAM #(.AW(8)) ODD_inst
    (
        .iCLK_A(iCLK), .iWE(rODD ? rW0 : rW1), .iADDR_A({rSIDE, rODD ? rA0 : rA1}),
        .iDATA(rODD ? wC0 : wC1), .oA(wNC2),
        .iCLK_B(iVCLK), .iADDR_B(rLB_RA[8:1]), .oB(wLB_O)
    );

    wire [7:0] wPIXEL = rLB_ODD ? wLB_O : wLB_E;

    // ------------------------------------------------------------
    // Colori: 3C000 rosso, 3C100 verde, 3C200 blu, 4 bit ciascuno
    // ------------------------------------------------------------
    wire       wPAL_WR = iWR && iWR_ADDR[17:10] == 8'hF0;
    wire [3:0] wR, wG, wB, wNC3, wNC4, wNC5;

    DPRAM #(.AW(8), .DW(4)) RED_inst
    (
        .iCLK_A(iCLK), .iWE(wPAL_WR && iWR_ADDR[9:8] == 2'd0),
        .iADDR_A(iWR_ADDR[7:0]), .iDATA(iWR_DATA), .oA(wNC3),
        .iCLK_B(iVCLK), .iADDR_B(wPIXEL), .oB(wR)
    );
    DPRAM #(.AW(8), .DW(4)) GREEN_inst
    (
        .iCLK_A(iCLK), .iWE(wPAL_WR && iWR_ADDR[9:8] == 2'd1),
        .iADDR_A(iWR_ADDR[7:0]), .iDATA(iWR_DATA), .oA(wNC4),
        .iCLK_B(iVCLK), .iADDR_B(wPIXEL), .oB(wG)
    );
    DPRAM #(.AW(8), .DW(4)) BLUE_inst
    (
        .iCLK_A(iCLK), .iWE(wPAL_WR && iWR_ADDR[9:8] == 2'd2),
        .iADDR_A(iWR_ADDR[7:0]), .iDATA(iWR_DATA), .oA(wNC5),
        .iCLK_B(iVCLK), .iADDR_B(wPIXEL), .oB(wB)
    );

    // resistenze da 2200, 1000, 470 e 220 ohm
    function [7:0] shade(input [3:0] v);
        shade = (v[0] ? 8'h0E : 8'd0) + (v[1] ? 8'h1F : 8'd0) +
                (v[2] ? 8'h43 : 8'd0) + (v[3] ? 8'h8F : 8'd0);
    endfunction

    // ------------------------------------------------------------
    // Uscita
    // ------------------------------------------------------------
    wire [10:0] wGX = (rX - LEFT) >> 1;
    wire [7:0]  wGY = wGX[7:0] + 8'd16;
    reg  [2:0]  rIN, rDE, rHS, rVS;
    reg  [2:0]  rBAR0, rBAR1, rBAR2;
    reg  [1:0]  rLOADED;

    always @(posedge iVCLK)
    begin
        rLOADED <= {rLOADED[0], iLOADED};
        rLB_RA  <= {~rY[1], wGY};
        rLB_ODD <= rLB_RA[0];

        rIN <= {rIN[1:0], rX >= LEFT && rX < LEFT + 11'd448 && rY < 10'd512};
        rDE <= {rDE[1:0], !iVRESET && rX < 11'd800 &&
                          (rY < 10'd556 || rY >= 10'd584)};
        rHS <= {rHS[1:0], rX >= 11'd840 && rX < 11'd968};
        rVS <= {rVS[1:0], rY >= 10'd557 && rY < 10'd561};

        rBAR0 <= wGX[7:5];
        rBAR1 <= rBAR0;
        rBAR2 <= rBAR1;

        oRED   <= !rIN[2] ? 8'd0 : rLOADED[1] ? shade(wR) : {8{rBAR2[2]}};
        oGREEN <= !rIN[2] ? 8'd0 : rLOADED[1] ? shade(wG) : {8{rBAR2[1]}};
        oBLUE  <= !rIN[2] ? 8'd0 : rLOADED[1] ? shade(wB) : {8{rBAR2[0]}};
        oDE    <= rDE[2];
        oHSYNC <= rHS[2];
        oVSYNC <= rVS[2];
    end

endmodule
