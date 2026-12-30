/*
 * Scheda 1942: due Z80 a 3 MHz, memorie, ingressi, due AY-3-8910.
 *
 * Z80 principale
 *   0000-7FFF  ROM fissa          8000-BFFF  ROM, 3 banchi (nella SDRAM)
 *   C000-C004  monete e start, giocatore 1, giocatore 2, interruttori A e B
 *   C800-C801  messaggi per il suono
 *   C802-C803  posizione dello sfondo
 *   C804       reset del suono (bit 4). C805 colori dello sfondo. C806 banco
 *   CC00-CC7F  sprite
 *   D000-D7FF  caratteri: codici, poi colori
 *   D800-DBFF  sfondo
 *   E000-EFFF  RAM
 * Z80 del suono
 *   0000-3FFF  ROM    4000-47FF  RAM    6000-6001  messaggi
 *   8000-8001  AY 1   C000-C001  AY 2
 */
module C42_CORE
(
    input             iCLK,         // 24 MHz
    input             iRESET,
    input             iPAUSE,

    // caricamento
    input             iWR,
    input      [17:0] iWR_ADDR,
    input      [7:0]  iWR_DATA,

    // comandi, 1 = premuto
    input      [7:0]  iSTICK,
    input      [7:0]  iKEYS,

    // ROM nella SDRAM
    output     [1:0]  oPHASE,
    output     [16:0] oROM_ADDR,
    output            oROM_SKIP,
    input      [7:0]  iROM_DATA,

    // lato video
    input      [9:0]  iFG_ADDR,
    output     [15:0] oFG_DATA,     // {colore, codice}
    input      [8:0]  iBG_ADDR,
    output     [15:0] oBG_DATA,     // {colore, codice}
    input      [6:0]  iSPR_ADDR,
    output     [7:0]  oSPR_DATA,
    output reg [8:0]  oSCROLL,
    output reg [1:0]  oPAL_BANK,
    output            oVISIBLE,     // un impulso alla fine del vblank

    // suono
    output reg [15:0] oAUDIO,
    output reg        oAUDIO_TOGGLE
);

    // ------------------------------------------------------------
    // 3 MHz = 24 MHz / 8
    // ------------------------------------------------------------
    reg [2:0] rPHASE = 3'd0;

    always @(posedge iCLK)
        rPHASE <= rPHASE + 1'b1;

    assign oPHASE = rPHASE[1:0];
    wire   wEN    = (rPHASE == 3'd7) && !iPAUSE;

    // ------------------------------------------------------------
    // Quadro del gioco: 262 righe da 192 cicli (59,6 al secondo).
    // Non dipende dall'uscita HDMI. Una PROM dice in quali righe
    // avvisare i due Z80
    // ------------------------------------------------------------
    reg [7:0] rCYCLE;
    reg [8:0] rLINE;
    wire      wLINE_END = wEN && (rCYCLE == 8'd191);
    wire [3:0] wLINE_ROM, wNC0;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rCYCLE <= 8'd0;
            rLINE  <= 9'd0;
        end
        else if (wEN)
        begin
            rCYCLE <= wLINE_END ? 8'd0 : rCYCLE + 1'b1;
            if (wLINE_END)
                rLINE <= (rLINE == 9'd261) ? 9'd0 : rLINE + 1'b1;
        end
    end

    assign oVISIBLE = wLINE_END && (rLINE == 9'd15);

    DPRAM #(.AW(8), .DW(4)) LINE_ROM_inst
    (
        .iCLK_A(iCLK), .iWE(iWR && iWR_ADDR[17:8] == 10'h3C6), .iADDR_A(iWR_ADDR[7:0]),
        .iDATA(iWR_DATA[3:0]), .oA(wNC0),
        .iCLK_B(iCLK), .iADDR_B(rLINE[7:0]), .oB(wLINE_ROM)
    );

    // la PROM e' pronta un ciclo dopo il cambio di riga
    wire wLINE_NEW = wEN && (rCYCLE == 8'd0);

    // ------------------------------------------------------------
    // Z80 principale
    // ------------------------------------------------------------
    wire [15:0] wA;
    wire [7:0]  wDO;
    reg  [7:0]  rDI;
    wire        wM1n, wMREQn, wIORQn, wWRn, wRFSHn;
    reg         rINTn;
    reg  [1:0]  rVECTOR;
    reg  [1:0]  rBANK;

    CPU_Z80 CPU_inst
    (
        .iCLK    (iCLK),
        .iEN     (wEN),
        .iRESETn (~iRESET),
        .iINTn   (rINTn),
        .iDATA   (rDI),
        .oDATA   (wDO),
        .oADDR   (wA),
        .oM1n    (wM1n),
        .oMREQn  (wMREQn),
        .oIORQn  (wIORQn),
        .oWRn    (wWRn),
        .oRFSHn  (wRFSHn)
    );

    // banchi 0, 1, 2 dopo i 32 KB fissi; il banco 3 e' vuoto
    wire wSEL_BANK = (wA[15:14] == 2'b10);
    wire wSEL_ROM  = !wA[15] || wSEL_BANK;

    assign oROM_ADDR = wSEL_BANK ? {{1'b0, rBANK} + 3'd2, wA[13:0]} : {2'b00, wA[14:0]};
    assign oROM_SKIP = !wRFSHn || !wSEL_ROM;

    // due interrupt per quadro, con istruzioni diverse (modo 0):
    // RST 08 a meta' schermo, RST 10 all'inizio del vblank
    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rINTn   <= 1'b1;
            rVECTOR <= 2'd3;
        end
        else if (wLINE_NEW && wLINE_ROM[3])
        begin
            rINTn   <= 1'b0;
            rVECTOR <= wLINE_ROM[1:0];
        end
        else if (!wM1n && !wIORQn)
            rINTn   <= 1'b1;
    end

    wire wWR      = wEN && !wWRn && !wMREQn;
    wire wSEL_IN  = (wA[15:11] == 5'b11000);        // C000
    wire wSEL_OUT = (wA[15:10] == 6'b110010);       // C800
    wire wSEL_SPR = (wA[15:10] == 6'b110011);       // CC00
    wire wSEL_FG  = (wA[15:11] == 5'b11010);        // D000
    wire wSEL_BG  = (wA[15:10] == 6'b110110);       // D800
    wire wSEL_RAM = (wA[15:12] == 4'hE);

    reg [7:0]  rMSG0, rMSG1;
    reg        rSOUND_OFF;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rMSG0      <= 8'd0;
            rMSG1      <= 8'd0;
            oSCROLL    <= 9'd0;
            oPAL_BANK  <= 2'd0;
            rBANK      <= 2'd0;
            rSOUND_OFF <= 1'b0;
        end
        else if (wWR && wSEL_OUT)
            case (wA[2:0])
                3'd0: rMSG0        <= wDO;
                3'd1: rMSG1        <= wDO;
                3'd2: oSCROLL[7:0] <= wDO;
                3'd3: oSCROLL[8]   <= wDO[0];
                // il bit 7 gira lo schermo per la versione a tavolino
                3'd4: rSOUND_OFF   <= wDO[4];
                3'd5: oPAL_BANK    <= wDO[1:0];
                3'd6: rBANK        <= wDO[1:0];
                default: ;
            endcase
    end

    // ------------------------------------------------------------
    // Memorie
    // ------------------------------------------------------------
    wire [7:0] wRAM, wFG_C, wFG_A, wBG_C, wBG_A, wNC1, wNC2;

    DPRAM #(.AW(12)) RAM_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_RAM), .iADDR_A(wA[11:0]),
        .iDATA(wDO), .oA(wRAM),
        .iCLK_B(iCLK), .iADDR_B(12'd0), .oB(wNC1)
    );

    DPRAM #(.AW(10)) FG_CODE_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_FG && !wA[10]), .iADDR_A(wA[9:0]),
        .iDATA(wDO), .oA(wFG_C),
        .iCLK_B(iCLK), .iADDR_B(iFG_ADDR), .oB(oFG_DATA[7:0])
    );

    DPRAM #(.AW(10)) FG_COLOR_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_FG && wA[10]), .iADDR_A(wA[9:0]),
        .iDATA(wDO), .oA(wFG_A),
        .iCLK_B(iCLK), .iADDR_B(iFG_ADDR), .oB(oFG_DATA[15:8])
    );

    DPRAM #(.AW(9)) BG_CODE_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_BG && !wA[4]), .iADDR_A({wA[9:5], wA[3:0]}),
        .iDATA(wDO), .oA(wBG_C),
        .iCLK_B(iCLK), .iADDR_B(iBG_ADDR), .oB(oBG_DATA[7:0])
    );

    DPRAM #(.AW(9)) BG_COLOR_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_BG && wA[4]), .iADDR_A({wA[9:5], wA[3:0]}),
        .iDATA(wDO), .oA(wBG_A),
        .iCLK_B(iCLK), .iADDR_B(iBG_ADDR), .oB(oBG_DATA[15:8])
    );

    // gli sprite si scrivono soltanto
    DPRAM #(.AW(7)) SPR_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_SPR && wA[9:7] == 3'd0), .iADDR_A(wA[6:0]),
        .iDATA(wDO), .oA(wNC2),
        .iCLK_B(iCLK), .iADDR_B(iSPR_ADDR), .oB(oSPR_DATA)
    );

    // ------------------------------------------------------------
    // Lettura
    // ------------------------------------------------------------
    // 1 moneta = 1 partita, cabinato in piedi, vita extra a 20000 e ogni
    // 80000 punti, 3 vite, difficolta' normale
    localparam [7:0] DSW_A = 8'hF7, DSW_B = 8'hFF;

    wire [7:0] wSYSTEM = {~iKEYS[2], 2'b11, ~iKEYS[3], 2'b11, ~iKEYS[1], ~iKEYS[0]};
    wire [7:0] wSTICK  = {2'b11, ~iSTICK[5:0]};

    reg [7:0] rNEXT_DI;

    always @*
    begin
        rNEXT_DI = 8'hFF;
        if (!wM1n && !wIORQn)
            rNEXT_DI = {3'b110, rVECTOR, 3'b111};
        else if (wSEL_ROM)
            rNEXT_DI = (wSEL_BANK && rBANK == 2'd3) ? 8'hFF : iROM_DATA;
        else if (wSEL_IN)
            case (wA[2:0])
                3'd0:       rNEXT_DI = wSYSTEM;
                3'd1, 3'd2: rNEXT_DI = wSTICK;
                3'd3:       rNEXT_DI = DSW_A;
                default:    rNEXT_DI = DSW_B;
            endcase
        else if (wSEL_FG)
            rNEXT_DI = wA[10] ? wFG_A : wFG_C;
        else if (wSEL_BG)
            rNEXT_DI = wA[4] ? wBG_A : wBG_C;
        else if (wSEL_RAM)
            rNEXT_DI = wRAM;
    end

    always @(posedge iCLK)
        rDI <= rNEXT_DI;

    // ------------------------------------------------------------
    // Z80 del suono: quattro interrupt per quadro
    // ------------------------------------------------------------
    wire [15:0] wSA;
    wire [7:0]  wSDO, wSROM, wSRAM, wNC3, wNC4;
    reg  [7:0]  rSDI;
    wire        wSM1n, wSMREQn, wSIORQn, wSWRn, wNC_RFSH;
    reg         rSINTn;

    CPU_Z80 SOUND_CPU_inst
    (
        .iCLK    (iCLK),
        .iEN     (wEN),
        .iRESETn (~(iRESET || rSOUND_OFF)),
        .iINTn   (rSINTn),
        .iDATA   (rSDI),
        .oDATA   (wSDO),
        .oADDR   (wSA),
        .oM1n    (wSM1n),
        .oMREQn  (wSMREQn),
        .oIORQn  (wSIORQn),
        .oWRn    (wSWRn),
        .oRFSHn  (wNC_RFSH)
    );

    always @(posedge iCLK)
    begin
        if (iRESET)
            rSINTn <= 1'b1;
        else if (wLINE_NEW && wLINE_ROM[2])
            rSINTn <= 1'b0;
        else if (!wSM1n && !wSIORQn)
            rSINTn <= 1'b1;
    end

    wire wSWR = wEN && !wSWRn && !wSMREQn;

    DPRAM #(.AW(14)) SOUND_ROM_inst
    (
        .iCLK_A(iCLK), .iWE(iWR && iWR_ADDR[17:14] == 4'hE), .iADDR_A(iWR_ADDR[13:0]),
        .iDATA(iWR_DATA), .oA(wNC3),
        .iCLK_B(iCLK), .iADDR_B(wSA[13:0]), .oB(wSROM)
    );

    DPRAM #(.AW(11)) SOUND_RAM_inst
    (
        .iCLK_A(iCLK), .iWE(wSWR && wSA[15:11] == 5'b01000), .iADDR_A(wSA[10:0]),
        .iDATA(wSDO), .oA(wSRAM),
        .iCLK_B(iCLK), .iADDR_B(11'd0), .oB(wNC4)
    );

    always @(posedge iCLK)
        if (!wSM1n && !wSIORQn)              rSDI <= 8'hFF;
        else if (wSA[15:14] == 2'b00)        rSDI <= wSROM;
        else if (wSA[15:11] == 5'b01000)     rSDI <= wSRAM;
        else if (wSA[15:13] == 3'b011)       rSDI <= wSA[0] ? rMSG1 : rMSG0;
        else                                 rSDI <= 8'h00;

    // ------------------------------------------------------------
    // Suono: due AY-3-8910 a 1,5 MHz, 187500 passi al secondo
    // ------------------------------------------------------------
    reg  [6:0]  rAY_DIV;
    wire        wTICK = &rAY_DIV;
    wire [15:0] wAY1, wAY2;
    wire        wAY_NEW, wNC_T;
    wire [7:0]  wNC5, wNC6;
    wire        wSEL_AY1 = (wSA[15:14] == 2'b10);
    wire        wSEL_AY2 = (wSA[15:14] == 2'b11);

    always @(posedge iCLK)
        rAY_DIV <= rAY_DIV + 1'b1;

    YM2149 AY1_inst
    (
        .iCLK     (iCLK),
        .iRESET   (iRESET),
        .iTICK    (wTICK),
        .iMUTE    (iPAUSE),
        .iWR_ADDR (wSWR && wSEL_AY1 && !wSA[0]),
        .iWR_DATA (wSWR && wSEL_AY1 &&  wSA[0]),
        .iDATA    (wSDO),
        .oDATA    (wNC5),
        .iPORT_A  (8'hFF),
        .iPORT_B  (8'hFF),
        .oAUDIO   (wAY1),
        .oTOGGLE  (wAY_NEW)
    );

    YM2149 AY2_inst
    (
        .iCLK     (iCLK),
        .iRESET   (iRESET),
        .iTICK    (wTICK),
        .iMUTE    (iPAUSE),
        .iWR_ADDR (wSWR && wSEL_AY2 && !wSA[0]),
        .iWR_DATA (wSWR && wSEL_AY2 &&  wSA[0]),
        .iDATA    (wSDO),
        .oDATA    (wNC6),
        .iPORT_A  (8'hFF),
        .iPORT_B  (8'hFF),
        .oAUDIO   (wAY2),
        .oTOGGLE  (wNC_T)
    );

    // somma dei due chip, senza superare il massimo
    wire signed [16:0] wMIX = $signed(wAY1) + $signed(wAY2);

    always @(posedge iCLK)
    begin
        oAUDIO        <= (wMIX[16] == wMIX[15]) ? wMIX[15:0]
                                                : {wMIX[16], {15{~wMIX[16]}}};
        oAUDIO_TOGGLE <= wAY_NEW;
    end

endmodule
