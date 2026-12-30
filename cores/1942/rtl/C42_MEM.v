/*
 * Divide la SDRAM tra lo Z80 principale, la grafica e il caricamento.
 *
 * Un turno dura 4 clock a 24 MHz, meta' di un ciclo dello Z80. L'indirizzo
 * dello Z80 cambia all'inizio di un turno e il dato serve due cicli dopo:
 * chiedendolo subito arriva sempre in tempo, senza attese. La grafica usa i
 * turni che restano, uno dopo l'altro.
 *
 * Indirizzi in byte: 00000 programma, 20000 sfondo, 30000 sprite, 40000
 * caratteri.
 */
module C42_MEM
(
    input             iCLK,         // 24 MHz
    input             iRESET,
    input      [1:0]  iPHASE,       // 0 = inizio di un turno

    // caricamento
    input             iWR,
    input      [17:0] iWR_ADDR,
    input      [7:0]  iWR_DATA,

    // Z80
    input             iCPU_ON,
    input      [16:0] iCPU_ADDR,    // indirizzo nella SDRAM, coi banchi
    input             iCPU_SKIP,    // non e' la ROM
    output reg [7:0]  oCPU_DATA,

    // grafica: 4 byte per 8 pixel
    input             iV_REQ,
    input      [16:0] iV_ADDR,      // a gruppi di 4 byte
    output            oV_ACK,       // presa: si puo' chiedere la prossima
    output reg        oV_VALID,
    output reg [31:0] oV_DATA,

    // verso SDRAM_SLOT
    output reg        oSLOT,
    output reg        oREAD,
    output reg        oWRITE,
    output reg [21:0] oADDR,
    output reg [15:0] oDATA,
    output reg [1:0]  oBE,
    input      [31:0] iDATA
);

    localparam [1:0] NONE = 2'd0, CPU = 2'd1, VIDEO = 2'd2;

    reg [1:0]  rOWNER;
    reg [17:0] rFETCHED;            // ultimo indirizzo letto, col bit di validita'
    reg [5:0]  rBUSY;               // turni pieni di seguito

    reg        rPENDING;            // byte da scrivere
    reg [18:0] rWA;
    reg [7:0]  rWD;

    wire wCPU_WANTS = iCPU_ON && !iCPU_SKIP && rFETCHED != {1'b1, iCPU_ADDR};
    // ogni tanto un turno vuoto, per il rinfresco della memoria
    wire wREST      = (rBUSY >= 6'd50);
    wire wTAKE_V    = iV_REQ && !rPENDING && !wCPU_WANTS && !wREST;

    assign oV_ACK = (iPHASE == 2'd0) && wTAKE_V;

    always @(posedge iCLK)
    begin
        oV_VALID <= 1'b0;

        if (iRESET)
        begin
            oSLOT    <= 1'b0;
            oREAD    <= 1'b0;
            oWRITE   <= 1'b0;
            rOWNER   <= NONE;
            rFETCHED <= 18'd0;
            rBUSY    <= 6'd0;
            rPENDING <= 1'b0;
        end
        else
        begin
            // 00000-13FFF programma, 14000-37FFF grafica
            if (iWR && iWR_ADDR < 18'h38000)
            begin
                rPENDING <= 1'b1;
                rWA      <= (iWR_ADDR < 18'h14000) ? {1'b0, iWR_ADDR}
                                                   : {1'b0, iWR_ADDR} + 19'h0C000;
                rWD      <= iWR_DATA;
            end

            if (!iCPU_ON)
                rFETCHED[17] <= 1'b0;

            if (iPHASE == 2'd0)
            begin
                // fine del turno precedente
                if (rOWNER == CPU)
                    oCPU_DATA <= rFETCHED[0] ? iDATA[15:8] : iDATA[7:0];
                if (rOWNER == VIDEO)
                begin
                    oV_DATA  <= iDATA;
                    oV_VALID <= 1'b1;
                end

                // nuovo turno
                oSLOT  <= ~oSLOT;
                oREAD  <= 1'b0;
                oWRITE <= 1'b0;
                rOWNER <= NONE;
                rBUSY  <= (rBUSY == 6'd63) ? rBUSY : rBUSY + 1'b1;

                if (rPENDING)
                begin
                    oWRITE   <= 1'b1;
                    oADDR    <= {4'd0, rWA[18:1]};
                    oDATA    <= {rWD, rWD};
                    oBE      <= rWA[0] ? 2'b10 : 2'b01;
                    rPENDING <= 1'b0;
                end
                else if (wCPU_WANTS)
                begin
                    oREAD    <= 1'b1;
                    oADDR    <= {6'd0, iCPU_ADDR[16:1]};
                    rOWNER   <= CPU;
                    rFETCHED <= {1'b1, iCPU_ADDR};
                end
                else if (wTAKE_V)
                begin
                    oREAD  <= 1'b1;
                    oADDR  <= {4'd0, iV_ADDR, 1'b0};
                    rOWNER <= VIDEO;
                end
                else
                    rBUSY <= 6'd0;
            end
        end
    end

endmodule
