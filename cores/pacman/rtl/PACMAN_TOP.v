/*
 * Scheda arcade Pac-Man - Arduino MKR Vidor 4000
 * FPGA: Intel Cyclone 10 LP 10CL016YU256C8G
 */
module PACMAN_TOP
(
    // System
    input         iCLK,
    input         iRESETn,
    input         iSAM_INT,
    output        oSAM_INT,

    // SDRAM (non usata)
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

wire wCLK24, wPLL_LOCKED;

SYSTEM_PLL PLL_inst
(
    .iCLK    (iCLK),
    .oCLK    (wCLK24),
    .oLOCKED (wPLL_LOCKED)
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

wire        wROM_WR, wROM_BUSY, wROM_LOADED;
wire [14:0] wROM_ADDR;
wire [7:0]  wROM_DATA, wIN0, wCMD;

ROM_LOADER LOADER_inst
(
    .iCLK    (wCLK24),
    .iRESET  (wRESET),
    .iRX     (bMKR_D[14]),
    .oWR     (wROM_WR),
    .oADDR   (wROM_ADDR),
    .oDATA   (wROM_DATA),
    .oBUSY   (wROM_BUSY),
    .oLOADED (wROM_LOADED),
    .oIN0    (wIN0),
    .oCMD    (wCMD)
);

assign bMKR_D[3] = wROM_LOADED;

// ============================================================
// SCHEDA PAC-MAN
// Senza ROM parte la schermata di prova
// ============================================================

wire [9:0]   wV_ADDR;
wire [7:0]   wV_CODE, wV_COLOR;
wire         wV_FRAME;
wire [127:0] wSPR_ATTR, wSPR_POS;
wire [15:0]  wAUDIO;
wire         wAUDIO_TOGGLE;

PAC_CORE CORE_inst
(
    .iCLK      (wCLK24),
    .iRESET    (wRESET | wROM_BUSY | wCMD[2]),
    .iPAUSE    (wCMD[3]),
    .iROM_WR   (wROM_WR),
    .iROM_ADDR (wROM_ADDR),
    .iROM_DATA (wROM_DATA),
    .iIN0      (wIN0),
    .iSTART1   (wCMD[0]),
    .iSTART2   (wCMD[1]),
    .iVCLK     (wCLK_PIXEL),
    .iV_ADDR   (wV_ADDR),
    .oV_CODE   (wV_CODE),
    .oV_COLOR  (wV_COLOR),
    .iV_FRAME  (wV_FRAME),
    .oSPR_ATTR (wSPR_ATTR),
    .oSPR_POS  (wSPR_POS),
    .oAUDIO    (wAUDIO),
    .oAUDIO_TOGGLE (wAUDIO_TOGGLE)
);

// ============================================================
// VIDEO E AUDIO: HDMI 800x600 a 60 Hz, 48 kHz
// ============================================================

wire [7:0] wRED, wGREEN, wBLUE;
wire       wHSYNC, wVSYNC, wDE;

PAC_VIDEO VIDEO_inst
(
    .iCLK      (wCLK_PIXEL),
    .iRESET    (wVIDEO_RESET),
    .iROM_CLK  (wCLK24),
    .iROM_WR   (wROM_WR),
    .iROM_ADDR (wROM_ADDR),
    .iROM_DATA (wROM_DATA),
    .oV_ADDR   (wV_ADDR),
    .iV_CODE   (wV_CODE),
    .iV_COLOR  (wV_COLOR),
    .oFRAME    (wV_FRAME),
    .iSPR_ATTR (wSPR_ATTR),
    .iSPR_POS  (wSPR_POS),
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

assign oSDRAM_CLK  = 1'b0;
assign oSDRAM_ADDR = 12'd0;
assign oSDRAM_BA   = 2'd0;
assign oSDRAM_CASn = 1'b1;
assign oSDRAM_CKE  = 1'b0;
assign oSDRAM_CSn  = 1'b1;
assign bSDRAM_DQ   = 16'hzzzz;
assign oSDRAM_DQM  = 2'b11;
assign oSDRAM_RASn = 1'b1;
assign oSDRAM_WEn  = 1'b1;

assign oFLASH_SCK  = 1'b0;
assign oFLASH_CS   = 1'b1;
assign oFLASH_MOSI = 1'bz;
assign oFLASH_HOLD = 1'b1;
assign oFLASH_WP   = 1'b1;

assign oSAM_INT = 1'b0;

endmodule
