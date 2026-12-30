/*
 * Scheda arcade Commando - Arduino MKR Vidor 4000
 * FPGA: Intel Cyclone 10 LP 10CL016YU256C8G
 */
module CMD_TOP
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
wire [18:0] wROM_ADDR;
wire [7:0]  wROM_DATA, wSTICK, wKEYS;

CMD_LOADER #(.CLKS_PER_BIT(SERIAL_CLOCKS)) LOADER_inst
(
    .iCLK    (wCLK24),
    .iRESET  (wRESET),
    .iRX     (bMKR_D[14]),
    .oWR     (wROM_WR),
    .oADDR   (wROM_ADDR),
    .oDATA   (wROM_DATA),
    .oLOADED (wLOADED),
    .oSTICK  (wSTICK),
    .oKEYS   (wKEYS)
);

assign bMKR_D[3] = wLOADED;

// il gioco sta fermo finche' non ci sono le ROM
reg rCORE_RESET;

always @(posedge wCLK24)
    rCORE_RESET <= wRESET || !wLOADED || wKEYS[7];

// ============================================================
// SDRAM: programma e grafica
// ============================================================

wire [1:0]  wPHASE;
wire [16:0] wCPU_ADDR;
wire        wCPU_SKIP;
wire [7:0]  wCPU_DATA;
wire        wV_REQ, wV_ACK, wV_VALID;
wire [16:0] wV_REQ_ADDR;
wire [31:0] wV_BITS;
wire        wSLOT, wREAD, wWRITE;
wire [21:0] wMEM_ADDR;
wire [15:0] wMEM_WDATA;
wire [1:0]  wMEM_BE;
wire [31:0] wMEM_RDATA;
wire        wNC_INIT;

CMD_MEM MEM_inst
(
    .iCLK      (wCLK24),
    .iRESET    (wRESET),
    .iPHASE    (wPHASE),
    .iWR       (wROM_WR),
    .iWR_ADDR  (wROM_ADDR),
    .iWR_DATA  (wROM_DATA),
    .iCPU_ON   (!rCORE_RESET),
    .iCPU_ADDR (wCPU_ADDR),
    .iCPU_SKIP (wCPU_SKIP),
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
// SCHEDA COMMANDO
// ============================================================

wire [9:0]  wFG_ADDR;
wire [9:0]  wBG_ADDR;
wire [8:0]  wSCROLL_X, wSCROLL_Y, wSPR_ADDR;
wire [15:0] wFG_DATA, wBG_DATA;
wire [7:0]  wSPR_DATA;
wire        wVISIBLE;
wire [15:0] wAUDIO;
wire        wAUDIO_TOGGLE;

CMD_CORE CORE_inst
(
    .iCLK      (wCLK24),
    .iRESET    (rCORE_RESET),
    .iPAUSE    (wKEYS[6]),
    .iWR       (wROM_WR),
    .iWR_ADDR  (wROM_ADDR),
    .iWR_DATA  (wROM_DATA),
    .iSTICK    (wSTICK),
    .iKEYS     (wKEYS),
    .oPHASE    (wPHASE),
    .oROM_ADDR (wCPU_ADDR),
    .oROM_SKIP (wCPU_SKIP),
    .iROM_DATA (wCPU_DATA),
    .iFG_ADDR  (wFG_ADDR),
    .oFG_DATA  (wFG_DATA),
    .iBG_ADDR  (wBG_ADDR),
    .oBG_DATA  (wBG_DATA),
    .iSPR_ADDR (wSPR_ADDR),
    .oSPR_DATA (wSPR_DATA),
    .oSCROLL_X (wSCROLL_X),
    .oSCROLL_Y (wSCROLL_Y),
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

CMD_VIDEO VIDEO_inst
(
    .iCLK      (wCLK24),
    .iRESET    (rCORE_RESET),
    .iVISIBLE  (wVISIBLE),
    .iSCROLL_X (wSCROLL_X),
    .iSCROLL_Y (wSCROLL_Y),
    .iWR       (wROM_WR),
    .iWR_ADDR  (wROM_ADDR),
    .iWR_DATA  (wROM_DATA[3:0]),
    .oFG_ADDR  (wFG_ADDR),
    .iFG_DATA  (wFG_DATA),
    .oBG_ADDR  (wBG_ADDR),
    .iBG_DATA  (wBG_DATA),
    .oSPR_ADDR (wSPR_ADDR),
    .iSPR_DATA (wSPR_DATA),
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

HDMI_TX HDMI_TX_inst
(
    .iCLK_PIXEL (wCLK_PIXEL),
    .iCLK_BIT   (wCLK_BIT),
    .iRESET     (wVIDEO_RESET),
    .iRED       (wRED),
    .iGREEN     (wGREEN),
    .iBLUE      (wBLUE),
    .iHSYNC     (wHSYNC),
    .iVSYNC     (wVSYNC),
    .iDE        (wDE),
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
