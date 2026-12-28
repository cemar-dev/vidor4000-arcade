/*
 * Scheda Pac-Man: Z80 a 3,072 MHz, memorie, ingressi, interrupt.
 *
 *   0000-3FFF  ROM del programma
 *   4000-43FF  caratteri sullo schermo    4400-47FF  colori
 *   4C00-4FFF  RAM (4FF0-4FFF: forma e colore degli sprite)
 *   5000-50FF  ingressi, interruttori, posizione degli sprite
 * Le linee A15 e A13 (sopra 4000) non sono collegate.
 *              suono (5001 e 5040-505F, in PAC_SOUND)
 */
module PAC_CORE
(
    input          iCLK,            // 24 MHz
    input          iRESET,
    input          iPAUSE,

    // caricamento delle ROM
    input          iROM_WR,
    input  [14:0]  iROM_ADDR,
    input  [7:0]   iROM_DATA,

    // comandi, 1 = premuto
    input  [7:0]   iIN0,
    input          iSTART1,
    input          iSTART2,

    // lato video
    input          iVCLK,
    input  [9:0]   iV_ADDR,
    output [7:0]   oV_CODE,
    output [7:0]   oV_COLOR,
    input          iV_FRAME,        // cambia a ogni immagine
    output reg [127:0] oSPR_ATTR,
    output reg [127:0] oSPR_POS,

    // suono
    output [15:0]  oAUDIO,
    output         oAUDIO_TOGGLE
);

    // ------------------------------------------------------------
    // 3,072 MHz = 24 MHz * 16 / 125
    // ------------------------------------------------------------
    reg [6:0] rACC;
    reg       rEN;

    always @(posedge iCLK)
    begin
        if (iPAUSE)
            rEN <= 1'b0;
        else
        begin
            rEN  <= (rACC >= 7'd109);
            rACC <= (rACC >= 7'd109) ? rACC - 7'd109 : rACC + 7'd16;
        end

        if (iRESET)
            rACC <= 7'd0;
    end

    // ------------------------------------------------------------
    // Quadro del gioco: 264 righe da 192 cicli (60,6 al secondo).
    // Non dipende dall'uscita HDMI.
    // ------------------------------------------------------------
    reg [7:0] rCYCLE;
    reg [8:0] rLINE;

    wire wLINE_END    = rEN && (rCYCLE == 8'd191);
    wire wVBLANK      = wLINE_END && (rLINE == 9'd223);
    wire wVBLANK_END  = wLINE_END && (rLINE == 9'd263);

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rCYCLE <= 8'd0;
            rLINE  <= 9'd0;
        end
        else if (rEN)
        begin
            rCYCLE <= wLINE_END ? 8'd0 : rCYCLE + 1'b1;
            if (wLINE_END)
                rLINE <= wVBLANK_END ? 9'd0 : rLINE + 1'b1;
        end
    end

    // ------------------------------------------------------------
    // CPU
    // ------------------------------------------------------------
    wire [15:0] wA;
    wire [7:0]  wDO;
    reg  [7:0]  rDI;
    wire        wM1n, wMREQn, wIORQn, wWRn;
    reg         rINTn;

    CPU_Z80 CPU_inst
    (
        .iCLK    (iCLK),
        .iEN     (rEN),
        .iRESETn (~iRESET),
        .iINTn   (rINTn),
        .iDATA   (rDI),
        .oDATA   (wDO),
        .oADDR   (wA),
        .oM1n    (wM1n),
        .oMREQn  (wMREQn),
        .oIORQn  (wIORQn),
        .oWRn    (wWRn)
    );

    wire wMEM_WR = rEN && !wWRn && !wMREQn && wA[14];
    wire wIO_WR  = rEN && !wWRn && !wIORQn;

    wire wSEL_RAM  = !wA[12];                       // 4000-4FFF
    wire wWR_VRAM  = wMEM_WR && wSEL_RAM && wA[11:10] == 2'd0;
    wire wWR_CRAM  = wMEM_WR && wSEL_RAM && wA[11:10] == 2'd1;
    wire wWR_WRAM  = wMEM_WR && wSEL_RAM && wA[11:10] == 2'd3;
    wire wWR_REG   = wMEM_WR && !wSEL_RAM;          // 5000-5FFF

    // ------------------------------------------------------------
    // Memorie
    // ------------------------------------------------------------
    wire [7:0] wROM, wVRAM, wCRAM, wWRAM;
    wire [7:0] wNC0, wNC1;

    wire wPROG_WR = iROM_WR && !iROM_ADDR[14];

    DPRAM #(.AW(14), .FILE("../testrom/test_prog.hex")) ROM_inst
    (
        .iCLK_A(iCLK), .iWE(wPROG_WR), .iADDR_A(iROM_ADDR[13:0]),
        .iDATA(iROM_DATA), .oA(wNC0),
        .iCLK_B(iCLK), .iADDR_B(wA[13:0]), .oB(wROM)
    );

    DPRAM #(.AW(10)) VRAM_inst
    (
        .iCLK_A(iCLK), .iWE(wWR_VRAM), .iADDR_A(wA[9:0]),
        .iDATA(wDO), .oA(wVRAM),
        .iCLK_B(iVCLK), .iADDR_B(iV_ADDR), .oB(oV_CODE)
    );

    DPRAM #(.AW(10)) CRAM_inst
    (
        .iCLK_A(iCLK), .iWE(wWR_CRAM), .iADDR_A(wA[9:0]),
        .iDATA(wDO), .oA(wCRAM),
        .iCLK_B(iVCLK), .iADDR_B(iV_ADDR), .oB(oV_COLOR)
    );

    DPRAM #(.AW(10)) WRAM_inst
    (
        .iCLK_A(iCLK), .iWE(wWR_WRAM), .iADDR_A(wA[9:0]),
        .iDATA(wDO), .oA(wWRAM),
        .iCLK_B(iCLK), .iADDR_B(10'd0), .oB(wNC1)
    );

    // ------------------------------------------------------------
    // Registri
    // ------------------------------------------------------------
    reg         rINT_ON;
    reg         rSOUND_ON;
    reg [7:0]   rVECTOR;
    reg [127:0] rATTR, rPOS;        // sprite 0 nei bit bassi
    reg [127:0] rATTR_S, rPOS_S;

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            rINT_ON   <= 1'b0;
            rSOUND_ON <= 1'b0;
            rINTn   <= 1'b1;
            rVECTOR <= 8'd0;
            rATTR   <= 128'd0;
            rPOS    <= 128'd0;
        end
        else
        begin
            if (wIO_WR)
                rVECTOR <= wDO;

            if (wWR_REG && wA[7:0] == 8'h00)
                rINT_ON <= wDO[0];

            if (wWR_REG && wA[7:0] == 8'h01)
                rSOUND_ON <= wDO[0];

            if (!rINT_ON)
                rINTn <= 1'b1;
            else if (wVBLANK)
                rINTn <= 1'b0;

            if (wWR_WRAM && wA[9:4] == 6'h3F)
                rATTR[{wA[3:0], 3'b000} +: 8] <= wDO;

            if (wWR_REG && wA[7:4] == 4'h6)
                rPOS[{wA[3:0], 3'b000} +: 8] <= wDO;
        end
    end

    // Gli sprite passano al video tutti insieme: fotografati a fine
    // vblank, consegnati all'inizio di ogni immagine HDMI
    reg [2:0] rFRAME;

    always @(posedge iCLK)
    begin
        rFRAME <= {rFRAME[1:0], iV_FRAME};

        if (wVBLANK_END)
        begin
            rATTR_S <= rATTR;
            rPOS_S  <= rPOS;
        end

        if (rFRAME[2] != rFRAME[1])
        begin
            oSPR_ATTR <= rATTR_S;
            oSPR_POS  <= rPOS_S;
        end

        if (iRESET)
        begin
            rATTR_S <= 128'd0;
            rPOS_S  <= 128'd0;
        end
    end

    // ------------------------------------------------------------
    // Suono: le onde stanno in fondo alle ROM (6120-621F)
    // ------------------------------------------------------------
    wire       wWAVE_WR = iROM_WR && iROM_ADDR >= 15'h6120 && iROM_ADDR < 15'h6220;
    wire [7:0] wWAVE_A  = iROM_ADDR[7:0] - 8'h20;

    PAC_SOUND SOUND_inst
    (
        .iCLK      (iCLK),
        .iRESET    (iRESET),
        .iEN       (rEN),
        .iMUTE     (iPAUSE),
        .iON       (rSOUND_ON),
        .iWR       (wWR_REG && wA[7:5] == 3'b010),
        .iADDR     (wA[4:0]),
        .iDATA     (wDO[3:0]),
        .iROM_WR   (wWAVE_WR),
        .iROM_ADDR (wWAVE_A),
        .iROM_DATA (iROM_DATA[3:0]),
        .oAUDIO    (oAUDIO),
        .oTOGGLE   (oAUDIO_TOGGLE)
    );

    // ------------------------------------------------------------
    // Lettura
    // ------------------------------------------------------------
    // attivi bassi; mobile verticale, test spento
    wire [7:0] wIN0 = ~{iIN0[7:5], 1'b0, iIN0[3:0]};
    wire [7:0] wIN1 = {1'b1, ~iSTART2, ~iSTART1, 5'b11111};
    // 1 moneta = 1 partita, 3 vite, vita extra a 10000, normale
    localparam [7:0] DSW1 = 8'hC9;

    reg [7:0] rNEXT_DI;

    always @*
    begin
        if (!wM1n && !wIORQn)
            rNEXT_DI = rVECTOR;
        else if (!wA[14])
            rNEXT_DI = wROM;
        else if (wSEL_RAM)
            case (wA[11:10])
                2'd0:    rNEXT_DI = wVRAM;
                2'd1:    rNEXT_DI = wCRAM;
                2'd3:    rNEXT_DI = wWRAM;
                default: rNEXT_DI = 8'hBF;
            endcase
        else
            case (wA[7:6])
                2'd0:    rNEXT_DI = wIN0;
                2'd1:    rNEXT_DI = wIN1;
                2'd2:    rNEXT_DI = DSW1;
                default: rNEXT_DI = 8'hFF;
            endcase
    end

    always @(posedge iCLK)
        rDI <= rNEXT_DI;

endmodule
