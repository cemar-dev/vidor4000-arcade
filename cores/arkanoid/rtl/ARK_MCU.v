/*
 * Il 68705 della scheda e i due registri con cui parla con lo Z80.
 *
 * Porta A: dati. Porta B: posizione della manopola.
 * Porta C: 0 = lo Z80 ha scritto, 1 = lo Z80 ha letto (attivo basso),
 *          2 = basso per leggere il dato dello Z80, il fronte di salita
 *              dice che e' stato letto,
 *          3 = il fronte di discesa consegna un dato allo Z80.
 */
module ARK_MCU
(
    input             iCLK,         // 24 MHz
    input             iRESET,       // comandato dallo Z80 (D008, bit 7)
    input             iPAUSE,

    input      [7:0]  iPADDLE,

    input             iWR,          // lo Z80 scrive in D018
    input      [7:0]  iDATA,
    input             iRD,          // lo Z80 ha finito di leggere D018
    output reg [7:0]  oDATA,
    output reg        oHOST_FLAG,   // dato dello Z80 non ancora letto
    output reg        oMCU_FLAG,    // dato pronto per lo Z80

    input             iROM_WR,
    input      [10:0] iROM_ADDR,
    input      [7:0]  iROM_DATA
);

    // 3 MHz / 4 = 750 kHz
    reg [4:0] rDIV;

    always @(posedge iCLK)
        if (!iPAUSE)
            rDIV <= rDIV + 1'b1;

    wire       wTICK = !iPAUSE && rDIV == 5'd31;
    wire [7:0] wPA_OUT;
    wire [3:0] wPC_OUT;
    reg  [7:0] rHOST;
    reg  [3:0] rPC;
    reg  [7:0] rPA;

    wire [7:0] wBUS = wPA_OUT & (wPC_OUT[2] ? 8'hFF : rHOST);

    MC68705P5 MCU_inst
    (
        .iCLK      (iCLK),
        .iRESET    (iRESET),
        .iTICK     (wTICK),
        .iINT      (oHOST_FLAG),
        .iPA       (wPC_OUT[2] ? 8'hFF : rHOST),
        .iPB       (iPADDLE),
        .iPC       ({2'b11, ~oMCU_FLAG, oHOST_FLAG}),
        .oPA       (wPA_OUT),
        .oPC       (wPC_OUT),
        .iROM_WR   (iROM_WR),
        .iROM_ADDR (iROM_ADDR),
        .iROM_DATA (iROM_DATA)
    );

    always @(posedge iCLK)
    begin
        rPC <= wPC_OUT;
        rPA <= wBUS;

        if (iWR)
            rHOST <= iDATA;

        if (iRESET)
        begin
            oHOST_FLAG <= 1'b0;
            oMCU_FLAG  <= 1'b0;
            rPC        <= 4'hF;
        end
        else
        begin
            if (wPC_OUT[2] && !rPC[2])
                oHOST_FLAG <= 1'b0;
            if (iWR)
                oHOST_FLAG <= 1'b1;

            if (iRD)
                oMCU_FLAG <= 1'b0;
            if (!wPC_OUT[3] && rPC[3])
            begin
                oMCU_FLAG <= 1'b1;
                oDATA     <= rPA;
            end
        end
    end

endmodule
