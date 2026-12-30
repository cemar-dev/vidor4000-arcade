/*
 * Scheda Commando: due Z80 a 3 MHz, memorie, ingressi, due YM2203.
 *
 * Z80 principale
 *   0000-BFFF  ROM (nella SDRAM): le istruzioni sono cifrate, i dati no
 *   C000-C004  monete e start, giocatore 1, giocatore 2, interruttori 1 e 2
 *   C800       messaggi per il suono
 *   C804       reset del suono (bit 4)
 *   C806       copia gli sprite
 *   C808-C80B  posizione dello sfondo: x, poi y
 *   D000-D7FF  caratteri: codici, poi colori
 *   D800-DFFF  sfondo: codici, poi colori
 *   E000-FFFF  RAM, con gli sprite da FE00 a FF7F
 * Z80 del suono
 *   0000-3FFF  ROM    4000-47FF  RAM    6000  messaggi
 *   8000-8001  YM2203 numero 1    8002-8003  YM2203 numero 2
 */
module CMD_CORE
(
    input             iCLK,         // 24 MHz
    input             iRESET,
    input             iPAUSE,

    // caricamento
    input             iWR,
    input      [18:0] iWR_ADDR,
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
    input      [9:0]  iBG_ADDR,
    output     [15:0] oBG_DATA,     // {colore, codice}
    input      [8:0]  iSPR_ADDR,
    output     [7:0]  oSPR_DATA,
    output reg [8:0]  oSCROLL_X,
    output reg [8:0]  oSCROLL_Y,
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
        .iCLK_A(iCLK), .iWE(iWR && iWR_ADDR[18:8] == 11'h503), .iADDR_A(iWR_ADDR[7:0]),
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

    wire wSEL_ROM = (wA[15:14] != 2'b11);

    assign oROM_ADDR = {1'b0, wA};
    assign oROM_SKIP = !wRFSHn || !wSEL_ROM;

    // due interrupt per quadro, con istruzioni diverse (modo 0):
    // RST 08 a meta' schermo (non usato), RST 10 all'inizio del vblank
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
    wire wSEL_FG  = (wA[15:11] == 5'b11010);        // D000
    wire wSEL_BG  = (wA[15:11] == 5'b11011);        // D800
    wire wSEL_RAM = (wA[15:13] == 3'b111);

    reg [7:0]  rMSG;
    reg        rSOUND_OFF;
    reg        rCOPY;

    always @(posedge iCLK)
    begin
        rCOPY <= 1'b0;

        if (iRESET)
        begin
            rMSG       <= 8'd0;
            oSCROLL_X  <= 9'd0;
            oSCROLL_Y  <= 9'd0;
            rSOUND_OFF <= 1'b0;
        end
        else if (wWR && wSEL_OUT)
            case (wA[3:0])
                4'd0:  rMSG           <= wDO;
                // il bit 7 gira lo schermo per la versione a tavolino
                4'd4:  rSOUND_OFF     <= wDO[4];
                4'd6:  rCOPY          <= 1'b1;
                4'd8:  oSCROLL_X[7:0] <= wDO;
                4'd9:  oSCROLL_X[8]   <= wDO[0];
                4'd10: oSCROLL_Y[7:0] <= wDO;
                4'd11: oSCROLL_Y[8]   <= wDO[0];
                default: ;
            endcase
    end

    // ------------------------------------------------------------
    // Copia dei 96 sprite dalla RAM a una memoria a parte
    // ------------------------------------------------------------
    reg [8:0]  rCOPY_N, rCOPY_A;
    reg        rCOPYING, rCOPY_WE;
    wire [7:0] wCOPY_D;

    always @(posedge iCLK)
    begin
        rCOPY_A  <= rCOPY_N;
        rCOPY_WE <= rCOPYING;       // il dato arriva un clock dopo

        if (iRESET)
            rCOPYING <= 1'b0;
        else if (rCOPY)
        begin
            rCOPYING <= 1'b1;
            rCOPY_N  <= 9'd0;
        end
        else if (rCOPYING)
        begin
            rCOPY_N <= rCOPY_N + 1'b1;
            if (rCOPY_N == 9'd383)
                rCOPYING <= 1'b0;
        end
    end

    // ------------------------------------------------------------
    // Memorie
    // ------------------------------------------------------------
    wire [7:0] wRAM, wFG_C, wFG_A, wBG_C, wBG_A, wNC2;

    DPRAM #(.AW(13)) RAM_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_RAM), .iADDR_A(wA[12:0]),
        .iDATA(wDO), .oA(wRAM),
        .iCLK_B(iCLK), .iADDR_B(13'h1E00 + {4'd0, rCOPY_N}), .oB(wCOPY_D)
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

    DPRAM #(.AW(10)) BG_CODE_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_BG && !wA[10]), .iADDR_A(wA[9:0]),
        .iDATA(wDO), .oA(wBG_C),
        .iCLK_B(iCLK), .iADDR_B(iBG_ADDR), .oB(oBG_DATA[7:0])
    );

    DPRAM #(.AW(10)) BG_COLOR_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_BG && wA[10]), .iADDR_A(wA[9:0]),
        .iDATA(wDO), .oA(wBG_A),
        .iCLK_B(iCLK), .iADDR_B(iBG_ADDR), .oB(oBG_DATA[15:8])
    );

    DPRAM #(.AW(9)) SPR_inst
    (
        .iCLK_A(iCLK), .iWE(rCOPY_WE), .iADDR_A(rCOPY_A),
        .iDATA(wCOPY_D), .oA(wNC2),
        .iCLK_B(iCLK), .iADDR_B(iSPR_ADDR), .oB(oSPR_DATA)
    );

    // ------------------------------------------------------------
    // Lettura
    // ------------------------------------------------------------
    // si parte dalla prima zona, 3 vite, 1 moneta = 1 partita, vita extra a
    // 10000 e ogni 50000 punti, difficolta' normale, cabinato in piedi
    localparam [7:0] DSW_1 = 8'hFF, DSW_2 = 8'h1F;

    wire [7:0] wSYSTEM = {~iKEYS[2], 2'b11, ~iKEYS[3], 2'b11, ~iKEYS[1], ~iKEYS[0]};
    wire [7:0] wSTICK  = {2'b11, ~iSTICK[5:0]};

    // le istruzioni (non i dati) hanno i bit scambiati; la prima e' in chiaro
    wire [7:0] wOPCODE = {iROM_DATA[3:1], iROM_DATA[4], iROM_DATA[7:5], iROM_DATA[0]};

    reg [7:0] rNEXT_DI;

    always @*
    begin
        rNEXT_DI = 8'hFF;
        if (!wM1n && !wIORQn)
            rNEXT_DI = {3'b110, rVECTOR, 3'b111};
        else if (wSEL_ROM)
            rNEXT_DI = (!wM1n && wA != 16'd0) ? wOPCODE : iROM_DATA;
        else if (wSEL_IN)
            case (wA[2:0])
                3'd0:       rNEXT_DI = wSYSTEM;
                3'd1, 3'd2: rNEXT_DI = wSTICK;
                3'd3:       rNEXT_DI = DSW_1;
                default:    rNEXT_DI = DSW_2;
            endcase
        else if (wSEL_FG)
            rNEXT_DI = wA[10] ? wFG_A : wFG_C;
        else if (wSEL_BG)
            rNEXT_DI = wA[10] ? wBG_A : wBG_C;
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
        .iCLK_A(iCLK), .iWE(iWR && iWR_ADDR[18:14] == 5'h13), .iADDR_A(iWR_ADDR[13:0]),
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
        else if (wSA[15:13] == 3'b011)       rSDI <= rMSG;
        else                                 rSDI <= 8'h00;

    // ------------------------------------------------------------
    // Suono: due YM2203 a 1,5 MHz, ognuno con il suo circuito FM e il suo
    // SSG. FM: 20833 campioni al secondo
    // ------------------------------------------------------------
    reg [10:0] rFM_DIV;
    reg        rFM_START;
    wire       wSEL_YM  = wSWR && (wSA[15:13] == 3'b100);
    wire       wYM_ADDR = wSEL_YM && !wSA[0];
    wire       wYM_DATA = wSEL_YM &&  wSA[0];
    wire       wNC_DONE1, wNC_DONE2;
    wire signed [15:0] wFM1, wFM2;

    always @(posedge iCLK)
    begin
        rFM_DIV   <= (rFM_DIV == 11'd1151) ? 11'd0 : rFM_DIV + 1'b1;
        rFM_START <= (rFM_DIV == 11'd0) && !iPAUSE;
    end

    OPN_FM FM1_inst
    (
        .iCLK     (iCLK),
        .iRESET   (iRESET),
        .iSTART   (rFM_START),
        .iWR_ADDR (wYM_ADDR && !wSA[1]),
        .iWR_DATA (wYM_DATA && !wSA[1]),
        .iDATA    (wSDO),
        .oFM      (wFM1),
        .oDONE    (wNC_DONE1)
    );

    OPN_FM FM2_inst
    (
        .iCLK     (iCLK),
        .iRESET   (iRESET),
        .iSTART   (rFM_START),
        .iWR_ADDR (wYM_ADDR && wSA[1]),
        .iWR_DATA (wYM_DATA && wSA[1]),
        .iDATA    (wSDO),
        .oFM      (wFM2),
        .oDONE    (wNC_DONE2)
    );

    // La parte SSG va a 93750 passi al secondo. YM2149 riceve un impulso in
    // piu' ogni due, con le voci ferme: cosi' il suo filtro in uscita lavora
    // a 187500, come per gli altri giochi
    reg  [7:0] rSSG_DIV;
    wire       wTICK = &rSSG_DIV[6:0];
    wire       wHOLD = iPAUSE || (wTICK && rSSG_DIV[7]);
    reg        rSSG1_ON, rSSG2_ON;      // registro da 00 a 0F scelto
    wire signed [15:0] wSSG1, wSSG2;
    wire       wSSG_NEW, wNC_T;
    wire [7:0] wNC5, wNC6;

    always @(posedge iCLK)
    begin
        rSSG_DIV <= rSSG_DIV + 1'b1;

        if (iRESET)
            {rSSG1_ON, rSSG2_ON} <= 2'b00;
        else if (wYM_ADDR)
        begin
            if (wSA[1]) rSSG2_ON <= (wSDO[7:4] == 4'd0);
            else        rSSG1_ON <= (wSDO[7:4] == 4'd0);
        end
    end

    YM2149 SSG1_inst
    (
        .iCLK     (iCLK),
        .iRESET   (iRESET),
        .iTICK    (wTICK),
        .iMUTE    (wHOLD),
        .iWR_ADDR (wYM_ADDR && !wSA[1]),
        .iWR_DATA (wYM_DATA && !wSA[1] && rSSG1_ON),
        .iDATA    (wSDO),
        .oDATA    (wNC5),
        .iPORT_A  (8'hFF),
        .iPORT_B  (8'hFF),
        .oAUDIO   (wSSG1),
        .oTOGGLE  (wSSG_NEW)
    );

    YM2149 SSG2_inst
    (
        .iCLK     (iCLK),
        .iRESET   (iRESET),
        .iTICK    (wTICK),
        .iMUTE    (wHOLD),
        .iWR_ADDR (wYM_ADDR && wSA[1]),
        .iWR_DATA (wYM_DATA && wSA[1] && rSSG2_ON),
        .iDATA    (wSDO),
        .oDATA    (wNC6),
        .iPORT_A  (8'hFF),
        .iPORT_B  (8'hFF),
        .oAUDIO   (wSSG2),
        .oTOGGLE  (wNC_T)
    );

    // FM e SSG nelle proporzioni del chip: FM per 0,67, con lo stesso filtro
    // della parte SSG
    reg  signed [16:0] rFM;
    reg  signed [18:0] rFM_LOW;         // 2 decimali
    wire signed [16:0] wFM_LOW = rFM_LOW[18:2];
    reg  signed [17:0] rMIX;

    always @(posedge iCLK)
    begin
        rFM <= iPAUSE ? 17'sd0 : wFM1 + wFM2;

        if (iRESET)
            rFM_LOW <= 19'sd0;
        else if (wTICK)
            rFM_LOW <= rFM_LOW - (rFM_LOW >>> 2) + rFM;

        rMIX <= (wFM_LOW - (wFM_LOW >>> 2) - (wFM_LOW >>> 4) - (wFM_LOW >>> 6))
                + wSSG1 + wSSG2;

        // meta' volume: quattro chip insieme superano i 16 bit
        oAUDIO        <= (rMIX[17] == rMIX[16])
                         ? rMIX[16:1] : {rMIX[17], {15{~rMIX[17]}}};
        oAUDIO_TOGGLE <= wSSG_NEW;
    end

endmodule
