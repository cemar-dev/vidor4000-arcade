/*
 * Scheda arcade Arkanoid - Arduino MKR Vidor 4000
 * FPGA: Intel Cyclone 10 LP 10CL016YU256C8G
 *
 * VERSIONE DI DIAGNOSI: quadretti di stato ai lati dello schermo
 */
module ARKANOID_TOP
#(
    parameter SERIAL_CLOCKS = 24    // clock a 24 MHz per bit: 1 Mbit
)
(
    // System
    input         iCLK,
    input         iRESETn,
    input         iSAM_INT,
    output        oSAM_INT,

    // SDRAM
    output        oSDRAM_CLK,
    output [11:0] oSDRAM_ADDR,
    output [1:0]  oSDRAM_BA,
    output        oSDRAM_CASn,
    output        oSDRAM_CKE,
    output        oSDRAM_CSn,
    inout  [15:0] bSDRAM_DQ,
    output [1:0]  oSDRAM_DQM,
    output        oSDRAM_RASn,
    output        oSDRAM_WEn,

    // SAM D21
    inout         bMKR_AREF,
    inout  [6:0]  bMKR_A,
    inout  [14:0] bMKR_D,

    // HDMI
    output [2:0]  oHDMI_TX,
    output        oHDMI_CLK,
    inout         bHDMI_SDA,
    inout         bHDMI_SCL,
    input         iHDMI_HPD,

    // QSPI Flash
    output        oFLASH_SCK,
    output        oFLASH_CS,
    inout         oFLASH_MOSI,
    inout         iFLASH_MISO,
    inout         oFLASH_HOLD,
    inout         oFLASH_WP
);

// ============================================================
// CLOCK E RESET
// ============================================================

wire wCLK24, wCLK72, wPLL_LOCKED;

SDRAM_PLL PLL_inst
(
    .iCLK       (iCLK),
    .oCLK24     (wCLK24),
    .oCLK72     (wCLK72),
    .oCLK_SDRAM (oSDRAM_CLK),
    .oLOCKED    (wPLL_LOCKED)
);

reg [3:0] rRESET_PIPE;

// iRESETn non e' usato: il SAM D21 non lo pilota
always @(posedge wCLK24 or negedge wPLL_LOCKED)
begin
    if (!wPLL_LOCKED)
        rRESET_PIPE <= 4'b1111;
    else
        rRESET_PIPE <= {rRESET_PIPE[2:0], 1'b0};
end

wire wRESET = rRESET_PIPE[3];

wire wCLK_PIXEL, wCLK_BIT, wVIDEO_LOCKED;

HDMI_PLL HDMI_PLL_inst
(
    .iCLK       (iCLK),
    .oCLK_PIXEL (wCLK_PIXEL),
    .oCLK_BIT   (wCLK_BIT),
    .oLOCKED    (wVIDEO_LOCKED)
);

reg [3:0] rVIDEO_RESET_PIPE;

always @(posedge wCLK_PIXEL or negedge wVIDEO_LOCKED)
begin
    if (!wVIDEO_LOCKED)
        rVIDEO_RESET_PIPE <= 4'b1111;
    else
        rVIDEO_RESET_PIPE <= {rVIDEO_RESET_PIPE[2:0], 1'b0};
end

wire wVIDEO_RESET = rVIDEO_RESET_PIPE[3];

// ============================================================
// ROM E COMANDI DAL SAM D21 (seriale su D14)
// D3 = ROM caricate. D4, D5, D8-D10 restano liberi per la
// MKR MEM Shield (microSD)
// ============================================================

wire        wROM_WR, wLOADED;
wire [17:0] wROM_ADDR;
wire [7:0]  wROM_DATA, wPADDLE, wKEYS;

ARK_LOADER #(.CLKS_PER_BIT(SERIAL_CLOCKS)) LOADER_inst
(
    .iCLK    (wCLK24),
    .iRESET  (wRESET),
    .iRX     (bMKR_D[14]),
    .oWR     (wROM_WR),
    .oADDR   (wROM_ADDR),
    .oDATA   (wROM_DATA),
    .oLOADED (wLOADED),
    .oPADDLE (wPADDLE),
    .oKEYS   (wKEYS)
);

assign bMKR_D[3] = wLOADED;

// il gioco sta fermo finche' non ci sono le ROM
reg rCORE_RESET;
wire wDIAG_RUN;

always @(posedge wCLK24)
    rCORE_RESET <= wRESET || !wLOADED || wKEYS[7] || !wDIAG_RUN;

// ============================================================
// SDRAM: programma e grafica
// ============================================================

wire [1:0]  wPHASE;
wire [15:0] wCPU_ADDR;
wire        wCPU_SKIP;
wire [7:0]  wCPU_DATA;
wire        wV_REQ, wV_ACK, wV_VALID;
wire [14:0] wV_REQ_ADDR;
wire [23:0] wV_BITS;
wire        wSLOT, wREAD, wWRITE;
wire [21:0] wMEM_ADDR;
wire [15:0] wMEM_WDATA;
wire [1:0]  wMEM_BE;
wire [31:0] wMEM_RDATA;
wire        wNC_INIT;

wire        wDIAG_ON, wDIAG_WR, wDIAG_RD;
wire [15:0] wDIAG_ADDR;
wire [7:0]  wDIAG_DATA;

ARK_MEM MEM_inst
(
    .iCLK      (wCLK24),
    .iRESET    (wRESET),
    .iPHASE    (wPHASE),
    .iWR       (wDIAG_ON ? wDIAG_WR : wROM_WR),
    .iWR_ADDR  (wDIAG_ON ? {2'b00, wDIAG_ADDR} : wROM_ADDR),
    .iWR_DATA  (wDIAG_ON ? wDIAG_DATA : wROM_DATA),
    .iCPU_ON   (wDIAG_ON ? wDIAG_RD : !rCORE_RESET),
    .iCPU_ADDR (wDIAG_ON ? wDIAG_ADDR : wCPU_ADDR),
    .iCPU_SKIP (wDIAG_ON ? 1'b0 : wCPU_SKIP),
    .oCPU_DATA (wCPU_DATA),
    .iV_REQ    (wV_REQ),
    .iV_ADDR   (wV_REQ_ADDR),
    .oV_ACK    (wV_ACK),
    .oV_VALID  (wV_VALID),
    .oV_DATA   (wV_BITS),
    .oSLOT     (wSLOT),
    .oREAD     (wREAD),
    .oWRITE    (wWRITE),
    .oADDR     (wMEM_ADDR),
    .oDATA     (wMEM_WDATA),
    .oBE       (wMEM_BE),
    .iDATA     (wMEM_RDATA)
);

reg [1:0] rMEM_RESET;

always @(posedge wCLK72)
    rMEM_RESET <= {rMEM_RESET[0], wRESET};

SDRAM_SLOT SDRAM_inst
(
    .iCLK        (wCLK72),
    .iRESET      (rMEM_RESET[1]),
    .iSLOT       (wSLOT),
    .iREAD       (wREAD),
    .iWRITE      (wWRITE),
    .iADDR       (wMEM_ADDR),
    .iDATA       (wMEM_WDATA),
    .iBE         (wMEM_BE),
    .oDATA       (wMEM_RDATA),
    .oINIT_DONE  (wNC_INIT),
    .oSDRAM_ADDR (oSDRAM_ADDR),
    .oSDRAM_BA   (oSDRAM_BA),
    .oSDRAM_CKE  (oSDRAM_CKE),
    .oSDRAM_CSn  (oSDRAM_CSn),
    .oSDRAM_RASn (oSDRAM_RASn),
    .oSDRAM_CASn (oSDRAM_CASn),
    .oSDRAM_WEn  (oSDRAM_WEn),
    .oSDRAM_DQM  (oSDRAM_DQM),
    .bSDRAM_DQ   (bSDRAM_DQ)
);

// ============================================================
// SCHEDA ARKANOID
// ============================================================

wire [10:0] wV_ADDR;
wire [15:0] wV_DATA;
wire        wGFX_BANK, wPAL_BANK, wVISIBLE;
wire [15:0] wAUDIO;
wire        wAUDIO_TOGGLE;

ARK_CORE CORE_inst
(
    .iCLK      (wCLK24),
    .iRESET    (rCORE_RESET),
    .iPAUSE    (wKEYS[6]),
    .iWR       (wROM_WR),
    .iWR_ADDR  (wROM_ADDR),
    .iWR_DATA  (wROM_DATA),
    .iPADDLE   (wPADDLE),
    .iKEYS     (wKEYS),
    .oPHASE    (wPHASE),
    .oROM_ADDR (wCPU_ADDR),
    .oROM_SKIP (wCPU_SKIP),
    .iROM_DATA (wCPU_DATA),
    .iV_ADDR   (wV_ADDR),
    .oV_DATA   (wV_DATA),
    .oGFX_BANK (wGFX_BANK),
    .oPAL_BANK (wPAL_BANK),
    .oVISIBLE  (wVISIBLE),
    .oAUDIO    (wAUDIO),
    .oAUDIO_TOGGLE (wAUDIO_TOGGLE)
);

// ============================================================
// VIDEO E AUDIO: HDMI 800x600 a 60 Hz, 48 kHz
// Barre colorate = la FPGA funziona ma aspetta le ROM
// ============================================================

wire [7:0] wRED, wGREEN, wBLUE;
wire       wHSYNC, wVSYNC, wDE;

ARK_VIDEO VIDEO_inst
(
    .iCLK      (wCLK24),
    .iRESET    (rCORE_RESET),
    .iVISIBLE  (wVISIBLE),
    .iGFX_BANK (wGFX_BANK),
    .iPAL_BANK (wPAL_BANK),
    .iWR       (wROM_WR),
    .iWR_ADDR  (wROM_ADDR),
    .iWR_DATA  (wROM_DATA[3:0]),
    .oV_ADDR   (wV_ADDR),
    .iV_DATA   (wV_DATA),
    .oREQ      (wV_REQ),
    .oREQ_ADDR (wV_REQ_ADDR),
    .iACK      (wV_ACK),
    .iVALID    (wV_VALID),
    .iDATA     (wV_BITS),
    .iVCLK     (wCLK_PIXEL),
    .iVRESET   (wVIDEO_RESET),
    .iLOADED   (wLOADED),
    .oRED      (wRED),
    .oGREEN    (wGREEN),
    .oBLUE     (wBLUE),
    .oHSYNC    (wHSYNC),
    .oVSYNC    (wVSYNC),
    .oDE       (wDE)
);

wire [7:0] wRED2, wGREEN2, wBLUE2;
wire       wHSYNC2, wVSYNC2, wDE2;

ARK_DIAG DIAG_inst
(
    .iCLK      (wCLK24),
    .iRESET    (wRESET),
    .iREADY    (wNC_INIT),
    .iPHASE    (wPHASE),
    .iWR       (wROM_WR),
    .iWR_ADDR  (wROM_ADDR),
    .iWR_DATA  (wROM_DATA),
    .iLOADED   (wLOADED),
    .oON       (wDIAG_ON),
    .oWR       (wDIAG_WR),
    .oRD       (wDIAG_RD),
    .oADDR     (wDIAG_ADDR),
    .oDATA     (wDIAG_DATA),
    .iDATA     (wCPU_DATA),
    .oRUN      (wDIAG_RUN),
    .iCORE_ON  (!rCORE_RESET),
    .iCPU_ADDR (wCPU_ADDR),
    .iV_DATA   (wV_DATA),
    .iG_VALID  (wV_VALID),
    .iG_DATA   (wV_BITS),
    .iSERIAL   (bMKR_D[14]),
    .iVCLK     (wCLK_PIXEL),
    .iRGB      ({wRED, wGREEN, wBLUE}),
    .iSYNC     ({wHSYNC, wVSYNC, wDE}),
    .oRGB      ({wRED2, wGREEN2, wBLUE2}),
    .oSYNC     ({wHSYNC2, wVSYNC2, wDE2})
);

HDMI_TX HDMI_TX_inst
(
    .iCLK_PIXEL (wCLK_PIXEL),
    .iCLK_BIT   (wCLK_BIT),
    .iRESET     (wVIDEO_RESET),
    .iRED       (wRED2),
    .iGREEN     (wGREEN2),
    .iBLUE      (wBLUE2),
    .iHSYNC     (wHSYNC2),
    .iVSYNC     (wVSYNC2),
    .iDE        (wDE2),
    .iAUDIO     (wAUDIO),
    .iAUDIO_TOGGLE (wAUDIO_TOGGLE),
    .oTMDS      (oHDMI_TX),
    .oTMDS_CLK  (oHDMI_CLK)
);

assign bHDMI_SDA = 1'bz;
assign bHDMI_SCL = 1'bz;

// ============================================================
// PARTI NON USATE
// ============================================================

assign oFLASH_SCK  = 1'b0;
assign oFLASH_CS   = 1'b1;
assign oFLASH_MOSI = 1'bz;
assign oFLASH_HOLD = 1'b1;
assign oFLASH_WP   = 1'b1;

assign oSAM_INT = 1'b0;

endmodule

/*
 * Diagnosi. All'accensione scrive e rilegge 48 KB della SDRAM; dopo il
 * caricamento rilegge il programma e ne confronta la somma, poi lascia
 * partire il gioco.
 *
 * A sinistra, dall'alto (verde = si', rosso = no):
 *   1 prova della SDRAM superata      5 memoria video scritta
 *   2 ROM accettate                   6 grafica letta dalla SDRAM
 *   3 programma riletto giusto        7 immagine non nera
 *   4 lo Z80 usa la memoria video     8 il SAM D21 sta trasmettendo
 * A destra i 16 fili dei dati della SDRAM (0-7 e 8-15): rosso = errori.
 */
module ARK_DIAG
(
    input             iCLK,
    input             iRESET,
    input             iREADY,
    input      [1:0]  iPHASE,

    input             iWR,
    input      [17:0] iWR_ADDR,
    input      [7:0]  iWR_DATA,
    input             iLOADED,

    output            oON,
    output reg        oWR,
    output reg        oRD,
    output reg [15:0] oADDR,
    output     [7:0]  oDATA,
    input      [7:0]  iDATA,
    output            oRUN,

    input             iCORE_ON,
    input      [15:0] iCPU_ADDR,
    input      [15:0] iV_DATA,
    input             iG_VALID,
    input      [23:0] iG_DATA,
    input             iSERIAL,

    input             iVCLK,
    input      [23:0] iRGB,
    input      [2:0]  iSYNC,        // HSYNC, VSYNC, DE
    output reg [23:0] oRGB,
    output reg [2:0]  oSYNC
);

    localparam [2:0] WAIT = 3'd0, FILL = 3'd1, TEST = 3'd2, LOAD = 3'd3,
                     SUM  = 3'd4, RUN  = 3'd5;

    reg [2:0]  rSTATE;
    reg [1:0]  rTURN;
    reg [15:0] rERRORS;
    reg        rTEST_OK, rSUM_OK;
    reg [23:0] rWANT, rGOT;

    assign oON   = (rSTATE == FILL) || (rSTATE == TEST) || (rSTATE == SUM);
    assign oRUN  = (rSTATE == RUN);
    assign oDATA = oADDR[7:0] ^ oADDR[15:8] ^ {8{oADDR[0]}};

    wire       wLAST  = (oADDR == 16'hBFFF);
    wire [7:0] wWRONG = iDATA ^ oDATA;

    always @(posedge iCLK)
    begin
        oWR <= 1'b0;

        if (iRESET)
        begin
            rSTATE   <= WAIT;
            rTURN    <= 2'd0;
            rERRORS  <= 16'd0;
            rTEST_OK <= 1'b0;
            rSUM_OK  <= 1'b0;
            rWANT    <= 24'd0;
            rGOT     <= 24'd0;
            oRD      <= 1'b0;
            oADDR    <= 16'd0;
        end
        else
        begin
            // somma del programma mentre arriva
            if (iWR && iWR_ADDR < 18'h0C000)
                rWANT <= ((iWR_ADDR == 18'd0) ? 24'd0 : rWANT) + iWR_DATA;

            case (rSTATE)
                WAIT:
                    if (iREADY && iPHASE == 2'd1)
                    begin
                        oADDR  <= 16'd0;
                        rTURN  <= 2'd0;
                        rSTATE <= FILL;
                    end

                // ogni byte: 4 turni
                FILL:
                    if (iPHASE == 2'd1)
                    begin
                        rTURN <= rTURN + 1'b1;
                        if (rTURN == 2'd0)
                            oWR <= 1'b1;
                        if (rTURN == 2'd3)
                        begin
                            oADDR <= wLAST ? 16'd0 : oADDR + 1'b1;
                            if (wLAST)
                            begin
                                rSTATE <= TEST;
                                oRD    <= 1'b1;
                            end
                        end
                    end

                TEST, SUM:
                    if (iPHASE == 2'd1)
                    begin
                        rTURN <= rTURN + 1'b1;
                        if (rTURN == 2'd3)
                        begin
                            if (rSTATE == TEST)
                            begin
                                if (oADDR[0]) rERRORS[15:8] <= rERRORS[15:8] | wWRONG;
                                else          rERRORS[7:0]  <= rERRORS[7:0]  | wWRONG;
                            end
                            rGOT  <= rGOT + iDATA;
                            oADDR <= oADDR + 1'b1;
                            if (wLAST)
                            begin
                                oRD    <= 1'b0;
                                rSTATE <= (rSTATE == TEST) ? LOAD : RUN;
                                if (rSTATE == TEST)
                                    rTEST_OK <= (rERRORS == 16'd0) && (wWRONG == 8'd0);
                                else
                                    rSUM_OK  <= (rGOT + iDATA == rWANT);
                            end
                        end
                    end

                LOAD:
                    if (iLOADED && iPHASE == 2'd1)
                    begin
                        rGOT   <= 24'd0;
                        oADDR  <= 16'd0;
                        rTURN  <= 2'd0;
                        oRD    <= 1'b1;
                        rSTATE <= SUM;
                    end

                default:
                    if (!iLOADED)
                    begin
                        rSUM_OK <= 1'b0;
                        rSTATE  <= LOAD;
                    end
            endcase
        end
    end

    // cosa e' successo da quando il gioco e' partito
    reg        rZ80, rVRAM, rGFX, rIMAGE;
    reg [2:0]  rRX;
    reg [23:0] rALIVE;
    reg [1:0]  rLIT;
    reg        rBRIGHT;

    always @(posedge iCLK)
    begin
        rRX  <= {rRX[1:0], iSERIAL};
        rLIT <= {rLIT[0], rBRIGHT};

        if (iRESET)
            rALIVE <= 24'd0;
        else if (rRX[2] && !rRX[1])
            rALIVE <= 24'hFFFFFF;           // 0,7 secondi
        else if (rALIVE != 24'd0)
            rALIVE <= rALIVE - 1'b1;

        if (!iCORE_ON)
            {rZ80, rVRAM, rGFX, rIMAGE} <= 4'd0;
        else
        begin
            if (iCPU_ADDR[15:12] == 4'hE)       rZ80   <= 1'b1;
            if (iV_DATA != 16'd0)               rVRAM  <= 1'b1;
            if (iG_VALID && iG_DATA != 24'd0)   rGFX   <= 1'b1;
            if (rLIT[1])                        rIMAGE <= 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Quadretti da 40 punti, uno ogni 64
    // ------------------------------------------------------------
    wire [7:0] wSTATUS = {rALIVE != 24'd0, rIMAGE, rGFX, rVRAM,
                          rZ80, rSUM_OK, iLOADED, rTEST_OK};
    reg [23:0] rS0, rS1;
    reg [9:0]  rX, rY;
    reg        rDE;

    wire [9:0] wYB  = rY - 10'd44;
    wire       wROW = rY >= 10'd44 && wYB < 10'd512 && wYB[5:0] >= 6'd12 && wYB[5:0] < 6'd52;
    wire [2:0] wN   = wYB[8:6];
    wire       wC0  = rX >= 10'd70  && rX < 10'd110;
    wire       wC1  = rX >= 10'd650 && rX < 10'd690;
    wire       wC2  = rX >= 10'd720 && rX < 10'd760;
    wire       wGOOD = wC0 ? rS1[{2'b00, wN}] : wC1 ? rS1[{2'b01, wN}] : rS1[{2'b10, wN}];

    always @(posedge iVCLK)
    begin
        rS0 <= {~rERRORS, wSTATUS};
        rS1 <= rS0;
        rDE <= iSYNC[0];

        rX <= iSYNC[0] ? rX + 1'b1 : 10'd0;
        if (iSYNC[1])
            rY <= 10'd0;
        else if (rDE && !iSYNC[0])
            rY <= rY + 1'b1;

        // le barre colorate non contano: iCORE_ON e' 0
        rBRIGHT <= (iRGB != 24'd0) ? 1'b1 : (iSYNC[1] ? 1'b0 : rBRIGHT);

        oSYNC <= iSYNC;
        oRGB  <= (iSYNC[0] && wROW && (wC0 || wC1 || wC2))
               ? (wGOOD ? 24'h00C000 : 24'hE00000) : iRGB;
    end

endmodule
