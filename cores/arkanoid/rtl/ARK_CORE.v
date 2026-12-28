/*
 * Scheda Arkanoid: Z80 a 6 MHz, memorie, ingressi, suono, 68705.
 *
 *   0000-BFFF  ROM (nella SDRAM)
 *   C000-C7FF  RAM
 *   D000-D001  YM2149 (la porta B legge gli interruttori)
 *   D008       scrittura: banchi di grafica e colori, reset del 68705
 *   D00C       monete, start, stato del 68705
 *   D010       fuoco
 *   D018       dati da e per il 68705
 *   E000-EFFF  schermo (32 x 32, 2 byte) e sprite (E800-E83F)
 *   F000-FFFF  vuoto: si legge 0
 */
module ARK_CORE
(
    input             iCLK,         // 24 MHz
    input             iRESET,
    input             iPAUSE,

    // caricamento
    input             iWR,
    input      [17:0] iWR_ADDR,
    input      [7:0]  iWR_DATA,

    // comandi, 1 = premuto
    input      [7:0]  iPADDLE,
    input      [7:0]  iKEYS,

    // ROM nella SDRAM
    output     [1:0]  oPHASE,
    output     [15:0] oROM_ADDR,
    output            oROM_SKIP,
    input      [7:0]  iROM_DATA,

    // lato video
    input      [10:0] iV_ADDR,
    output     [15:0] oV_DATA,      // {byte dispari, byte pari}
    output reg        oGFX_BANK,
    output reg        oPAL_BANK,
    output            oVISIBLE,     // un impulso alla fine del vblank

    // suono
    output     [15:0] oAUDIO,
    output            oAUDIO_TOGGLE
);

    // ------------------------------------------------------------
    // 6 MHz = 24 MHz / 4
    // ------------------------------------------------------------
    reg [1:0] rPHASE = 2'd0;

    always @(posedge iCLK)
        rPHASE <= rPHASE + 1'b1;

    assign oPHASE = rPHASE;
    wire   wEN    = (rPHASE == 2'd3) && !iPAUSE;

    // ------------------------------------------------------------
    // Quadro del gioco: 264 righe da 384 cicli (59,2 al secondo).
    // Non dipende dall'uscita HDMI.
    // ------------------------------------------------------------
    reg [8:0] rCYCLE;
    reg [8:0] rLINE;
    wire      wLINE_END = wEN && (rCYCLE == 9'd383);

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rCYCLE <= 9'd0;
            rLINE  <= 9'd0;
        end
        else if (wEN)
        begin
            rCYCLE <= wLINE_END ? 9'd0 : rCYCLE + 1'b1;
            if (wLINE_END)
                rLINE <= (rLINE == 9'd263) ? 9'd0 : rLINE + 1'b1;
        end
    end

    wire   wVBLANK  = wLINE_END && (rLINE == 9'd239);
    assign oVISIBLE = wLINE_END && (rLINE == 9'd15);

    // ------------------------------------------------------------
    // CPU
    // ------------------------------------------------------------
    wire [15:0] wA;
    wire [7:0]  wDO;
    reg  [7:0]  rDI;
    wire        wM1n, wMREQn, wIORQn, wWRn, wRFSHn;
    reg         rINTn;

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

    assign oROM_ADDR = wA;
    assign oROM_SKIP = !wRFSHn;

    // interrupt all'inizio del vblank, finche' lo Z80 non lo accetta
    always @(posedge iCLK)
    begin
        if (iRESET || (!wM1n && !wIORQn))
            rINTn <= 1'b1;
        else if (wVBLANK)
            rINTn <= 1'b0;
    end

    wire wWR  = wEN && !wWRn && !wMREQn;
    wire wSEL_RAM = (wA[15:12] == 4'hC);
    wire wSEL_IO  = (wA[15:12] == 4'hD);
    wire wSEL_VID = (wA[15:12] == 4'hE);

    wire wSEL_YM  = wSEL_IO && wA[4:3] == 2'd0;
    wire wSEL_CTL = wSEL_IO && wA[4:3] == 2'd1;
    wire wSEL_KEY = wSEL_IO && wA[4:3] == 2'd2;
    wire wSEL_MCU = wSEL_IO && wA[4:3] == 2'd3;

    // ------------------------------------------------------------
    // Memorie
    // ------------------------------------------------------------
    wire [7:0] wRAM, wVID_E, wVID_O, wNC0;

    DPRAM #(.AW(11)) RAM_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_RAM), .iADDR_A(wA[10:0]),
        .iDATA(wDO), .oA(wRAM),
        .iCLK_B(iCLK), .iADDR_B(11'd0), .oB(wNC0)
    );

    DPRAM #(.AW(11)) VID_EVEN_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_VID && !wA[0]), .iADDR_A(wA[11:1]),
        .iDATA(wDO), .oA(wVID_E),
        .iCLK_B(iCLK), .iADDR_B(iV_ADDR), .oB(oV_DATA[7:0])
    );

    DPRAM #(.AW(11)) VID_ODD_inst
    (
        .iCLK_A(iCLK), .iWE(wWR && wSEL_VID && wA[0]), .iADDR_A(wA[11:1]),
        .iDATA(wDO), .oA(wVID_O),
        .iCLK_B(iCLK), .iADDR_B(iV_ADDR), .oB(oV_DATA[15:8])
    );

    // ------------------------------------------------------------
    // D008. I bit 0 e 1 girano lo schermo per la versione a tavolino:
    // qui non servono
    // ------------------------------------------------------------
    reg rMCU_ON;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            oGFX_BANK <= 1'b0;
            oPAL_BANK <= 1'b0;
            rMCU_ON   <= 1'b0;
        end
        else if (wWR && wSEL_CTL)
        begin
            oGFX_BANK <= wDO[5];
            oPAL_BANK <= wDO[6];
            rMCU_ON   <= wDO[7];
        end
    end

    // ------------------------------------------------------------
    // 68705
    // ------------------------------------------------------------
    wire [7:0] wMCU_DATA;
    wire       wHOST_FLAG, wMCU_FLAG;
    reg        rMCU_READ, rMCU_SEEN;

    // la lettura conta quando e' finita: il dato e' gia' stato preso.
    // Un ciclo di scrittura non deve sembrare una lettura
    always @(posedge iCLK)
        if (iRESET)
        begin
            rMCU_READ <= 1'b0;
            rMCU_SEEN <= 1'b0;
        end
        else
        begin
            rMCU_READ <= !wMREQn && wSEL_MCU && wRFSHn;
            if (wMREQn)
                rMCU_SEEN <= 1'b0;
            else if (!wWRn)
                rMCU_SEEN <= 1'b1;
        end

    wire wMCU_RD_END = rMCU_READ && wMREQn && !rMCU_SEEN;

    ARK_MCU MCU_inst
    (
        .iCLK       (iCLK),
        .iRESET     (iRESET || !rMCU_ON),
        .iPAUSE     (iPAUSE),
        .iPADDLE    (iPADDLE),
        .iWR        (wWR && wSEL_MCU),
        .iDATA      (wDO),
        .iRD        (wMCU_RD_END),
        .oDATA      (wMCU_DATA),
        .oHOST_FLAG (wHOST_FLAG),
        .oMCU_FLAG  (wMCU_FLAG),
        .iROM_WR    (iWR && iWR_ADDR[17:11] == 7'b1011000),
        .iROM_ADDR  (iWR_ADDR[10:0]),
        .iROM_DATA  (iWR_DATA)
    );

    // ------------------------------------------------------------
    // Suono: 3 MHz / 2 / 8 = 187500 passi al secondo
    // ------------------------------------------------------------
    // "continua" attivo, schermo dritto, difficolta' facile, vita extra a
    // 20000 e 60000 punti, 3 vite, 1 moneta = 1 partita
    localparam [7:0] DSW = 8'hFE;

    reg  [6:0] rYM_DIV;
    wire [7:0] wYM_DATA;

    always @(posedge iCLK)
        rYM_DIV <= rYM_DIV + 1'b1;

    YM2149 YM_inst
    (
        .iCLK     (iCLK),
        .iRESET   (iRESET),
        .iTICK    (&rYM_DIV),
        .iMUTE    (iPAUSE),
        .iWR_ADDR (wWR && wSEL_YM && !wA[0]),
        .iWR_DATA (wWR && wSEL_YM &&  wA[0]),
        .iDATA    (wDO),
        .oDATA    (wYM_DATA),
        .iPORT_A  (8'hFF),
        .iPORT_B  (DSW),
        .oAUDIO   (oAUDIO),
        .oTOGGLE  (oAUDIO_TOGGLE)
    );

    // ------------------------------------------------------------
    // Lettura
    // ------------------------------------------------------------
    wire [7:0] wSYSTEM = {~wMCU_FLAG, ~wHOST_FLAG, 1'b0, iKEYS[3],
                          1'b1, ~iKEYS[4], ~iKEYS[2], ~iKEYS[1]};
    wire [7:0] wBUTTONS = {7'h7F, ~iKEYS[0]};

    reg [7:0] rNEXT_DI;

    always @*
    begin
        if (!wM1n && !wIORQn)
            rNEXT_DI = 8'hFF;
        else if (!wA[15] || !wA[14])
            rNEXT_DI = iROM_DATA;
        else
            case (wA[13:12])
                2'd0:    rNEXT_DI = wRAM;
                2'd1:
                    case (wA[4:3])
                        2'd0:    rNEXT_DI = wYM_DATA;
                        2'd1:    rNEXT_DI = wA[2] ? wSYSTEM : 8'hFF;
                        2'd2:    rNEXT_DI = wBUTTONS;
                        default: rNEXT_DI = wMCU_DATA;
                    endcase
                2'd2:    rNEXT_DI = wA[0] ? wVID_O : wVID_E;
                default: rNEXT_DI = 8'h00;
            endcase
    end

    always @(posedge iCLK)
        rDI <= rNEXT_DI;

endmodule
