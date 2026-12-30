/*
 * Seriale dal SAM D21 (8N1 su D14, 1 Mbit al secondo).
 *
 * ROM del gioco: "CMDR", 328704 byte, somma a 16 bit (prima il byte basso)
 *     0x00000   49152  programma, ancora cifrato
 *     0x0C000  131072  sfondo     |  gia' ruotati dallo sketch: per ogni
 *     0x2C000   98304  sprite     |  colonna 4 byte (uno per piano) ogni
 *     0x44000   32768  caratteri  |  8 righe
 *     0x4C000   16384  programma del suono
 *     0x50000     768  colori: rosso, verde, blu
 *     0x50300     256  righe degli interrupt
 * Comandi: $AA, leva, tasti, leva ^ tasti ^ $55
 *     leva:  0 destra, 1 sinistra, 2 giu', 3 su, 4 fuoco, 5 bomba
 *     tasti: 0 start 1, 1 start 2, 2 moneta, 3 credito di servizio,
 *            6 pausa, 7 reset
 */
module CMD_LOADER
#(
    parameter CLKS_PER_BIT = 24     // 24 MHz / 1 Mbit
)
(
    input             iCLK,
    input             iRESET,
    input             iRX,
    output reg        oWR,
    output reg [18:0] oADDR,
    output reg [7:0]  oDATA,
    output reg        oLOADED,
    output reg [7:0]  oSTICK,
    output reg [7:0]  oKEYS
);

    localparam [18:0] LAST = 19'd328703;

    reg [1:0] rSYNC = 2'b11;

    always @(posedge iCLK)
        rSYNC <= {rSYNC[0], iRX};

    wire wRX = rSYNC[1];

    // Ricevitore seriale
    reg        rACTIVE;
    reg [7:0]  rCOUNT;
    reg [3:0]  rBIT;
    reg [7:0]  rSHIFT;
    reg        rVALID;

    always @(posedge iCLK)
    begin
        rVALID <= 1'b0;

        if (iRESET)
            rACTIVE <= 1'b0;
        else if (!rACTIVE)
        begin
            if (!wRX)
            begin
                rACTIVE <= 1'b1;
                rCOUNT  <= CLKS_PER_BIT / 2 - 1;    // meta' del bit di start
                rBIT    <= 4'd0;
            end
        end
        else if (rCOUNT != 0)
            rCOUNT <= rCOUNT - 1'b1;
        else
        begin
            rCOUNT <= CLKS_PER_BIT - 1;
            rBIT   <= rBIT + 1'b1;

            if (rBIT == 4'd0)
                rACTIVE <= !wRX;                // falso start
            else if (rBIT <= 4'd8)
                rSHIFT <= {wRX, rSHIFT[7:1]};
            else
            begin
                rACTIVE <= 1'b0;
                rVALID  <= wRX;                 // bit di stop
            end
        end
    end

    // Protocollo
    localparam [2:0] S_IDLE = 3'd0, S_DATA = 3'd1, S_SUM0 = 3'd2, S_SUM1 = 3'd3,
                     S_POS  = 3'd4, S_KEYS = 3'd5, S_CHECK = 3'd6;

    reg [2:0]  rSTATE;
    reg [23:0] rLAST3;
    reg [18:0] rNEXT;
    reg [15:0] rSUM;
    reg [7:0]  rA, rB;

    always @(posedge iCLK)
    begin
        oWR <= 1'b0;

        if (iRESET)
        begin
            rSTATE  <= S_IDLE;
            rLAST3  <= 24'd0;
            oLOADED <= 1'b0;
            oSTICK  <= 8'd0;
            oKEYS   <= 8'd0;
        end
        else if (rVALID)
        begin
            case (rSTATE)
                S_IDLE:
                begin
                    rLAST3 <= {rLAST3[15:0], rSHIFT};

                    if ({rLAST3, rSHIFT} == "CMDR")
                    begin
                        rSTATE  <= S_DATA;
                        rNEXT   <= 19'd0;
                        rSUM    <= 16'd0;
                        oLOADED <= 1'b0;
                    end
                    else if (rSHIFT == 8'hAA)
                        rSTATE <= S_POS;
                end

                S_DATA:
                begin
                    oWR   <= 1'b1;
                    oADDR <= rNEXT;
                    oDATA <= rSHIFT;
                    rSUM  <= rSUM + rSHIFT;
                    rNEXT <= rNEXT + 1'b1;

                    if (rNEXT == LAST)
                        rSTATE <= S_SUM0;
                end

                S_SUM0:
                begin
                    rA     <= rSHIFT;
                    rSTATE <= S_SUM1;
                end

                S_SUM1:
                begin
                    oLOADED <= ({rSHIFT, rA} == rSUM);
                    rLAST3  <= 24'd0;
                    rSTATE  <= S_IDLE;
                end

                S_POS:
                begin
                    rA     <= rSHIFT;
                    rSTATE <= S_KEYS;
                end

                S_KEYS:
                begin
                    rB     <= rSHIFT;
                    rSTATE <= S_CHECK;
                end

                default:
                begin
                    if (rSHIFT == (rA ^ rB ^ 8'h55))
                    begin
                        oSTICK <= rA;
                        oKEYS   <= rB;
                    end
                    rSTATE <= S_IDLE;
                end
            endcase
        end
    end

endmodule
