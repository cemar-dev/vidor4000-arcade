/*
 * Seriale dal SAM D21 (8N1 su D14).
 *
 * ROM del gioco: "PACR", 25120 byte, somma a 16 bit (prima il byte basso)
 *     0x0000  16384  programma
 *     0x4000   4096  caratteri
 *     0x5000   4096  sprite
 *     0x6000     32  colori
 *     0x6020    256  tabella dei colori
 *     0x6120    256  forme d'onda dell'audio (non ancora usate)
 * Comandi: $AA, IN0, comandi, IN0 ^ comandi ^ $55
 *     IN0: 0 su, 1 sinistra, 2 destra, 3 giu', 5 moneta, 6 moneta 2,
 *          7 credito di servizio
 *     comandi: 0 start 1, 1 start 2, 2 reset, 3 pausa
 */
module ROM_LOADER
#(
    parameter CLKS_PER_BIT = 208    // 24 MHz / 115200
)
(
    input             iCLK,
    input             iRESET,
    input             iRX,
    output reg        oWR,
    output reg [14:0] oADDR,
    output reg [7:0]  oDATA,
    output reg        oBUSY,        // caricamento in corso o fallito
    output reg        oLOADED,
    output reg [7:0]  oIN0,         // 1 = premuto
    output reg [7:0]  oCMD
);

    localparam [14:0] LAST = 15'd25119;

    reg [1:0] rSYNC = 2'b11;

    always @(posedge iCLK)
        rSYNC <= {rSYNC[0], iRX};

    wire wRX = rSYNC[1];

    // Ricevitore seriale
    reg        rACTIVE;
    reg [15:0] rCOUNT;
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
                rCOUNT  <= CLKS_PER_BIT / 2;    // meta' del bit di start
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
                     S_IN0  = 3'd4, S_CMD  = 3'd5, S_CHECK = 3'd6;

    reg [2:0]  rSTATE;
    reg [23:0] rLAST3;
    reg [14:0] rNEXT;
    reg [15:0] rSUM;
    reg [7:0]  rA, rB;

    always @(posedge iCLK)
    begin
        oWR <= 1'b0;

        if (iRESET)
        begin
            rSTATE  <= S_IDLE;
            rLAST3  <= 24'd0;
            oBUSY   <= 1'b0;
            oLOADED <= 1'b0;
            oIN0    <= 8'd0;
            oCMD    <= 8'd0;
        end
        else if (rVALID)
        begin
            case (rSTATE)
                S_IDLE:
                begin
                    rLAST3 <= {rLAST3[15:0], rSHIFT};

                    if ({rLAST3, rSHIFT} == "PACR")
                    begin
                        rSTATE  <= S_DATA;
                        rNEXT   <= 15'd0;
                        rSUM    <= 16'd0;
                        oBUSY   <= 1'b1;
                        oLOADED <= 1'b0;
                    end
                    else if (rSHIFT == 8'hAA)
                        rSTATE <= S_IN0;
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
                    if ({rSHIFT, rA} == rSUM)
                    begin
                        oLOADED <= 1'b1;
                        oBUSY   <= 1'b0;
                    end
                    rLAST3 <= 24'd0;
                    rSTATE <= S_IDLE;
                end

                S_IN0:
                begin
                    rA     <= rSHIFT;
                    rSTATE <= S_CMD;
                end

                S_CMD:
                begin
                    rB     <= rSHIFT;
                    rSTATE <= S_CHECK;
                end

                default:
                begin
                    if (rSHIFT == (rA ^ rB ^ 8'h55))
                    begin
                        oIN0 <= rA;
                        oCMD <= rB;
                    end
                    rSTATE <= S_IDLE;
                end
            endcase
        end
    end

endmodule
