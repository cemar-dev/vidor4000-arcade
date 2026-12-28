/*
 * Divide la SDRAM tra lo Z80, la grafica e il caricamento.
 *
 * Un turno dura quanto un ciclo dello Z80 (4 clock a 24 MHz). L'indirizzo
 * dello Z80 cambia all'inizio di un ciclo e il dato serve due cicli dopo:
 * chiedendolo subito arriva sempre in tempo, senza attese. La grafica usa i
 * turni che restano liberi.
 *
 * Indirizzi in byte: 00000 programma, 20000 grafica.
 */
module ARK_MEM
(
    input             iCLK,         // 24 MHz
    input             iRESET,
    input      [1:0]  iPHASE,       // 0 = subito dopo un passo dello Z80

    // caricamento
    input             iWR,
    input      [17:0] iWR_ADDR,
    input      [7:0]  iWR_DATA,

    // Z80
    input             iCPU_ON,
    input      [15:0] iCPU_ADDR,
    input             iCPU_SKIP,    // indirizzo di rinfresco: non serve
    output reg [7:0]  oCPU_DATA,

    // grafica: 3 byte per 8 pixel
    input             iV_REQ,
    input      [14:0] iV_ADDR,      // carattere 12, colonna 3
    output reg        oV_ACK,
    output reg        oV_VALID,
    output     [23:0] oV_DATA,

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
    reg [16:0] rFETCHED;            // ultimo indirizzo letto, col bit di validita'
    reg [31:0] rDATA;

    reg        rPENDING;            // byte da scrivere
    reg [17:0] rWA;
    reg [7:0]  rWD;

    wire wCPU_WANTS = iCPU_ON && !iCPU_SKIP && iCPU_ADDR[15:14] != 2'b11 &&
                      rFETCHED != {1'b1, iCPU_ADDR};

    assign oV_DATA = rDATA[23:0];

    always @(posedge iCLK)
    begin
        oV_ACK   <= 1'b0;
        oV_VALID <= 1'b0;

        if (iRESET)
        begin
            oSLOT    <= 1'b0;
            oREAD    <= 1'b0;
            oWRITE   <= 1'b0;
            rOWNER   <= NONE;
            rFETCHED <= 17'd0;
            rPENDING <= 1'b0;
        end
        else
        begin
            if (iWR && iWR_ADDR < 18'h2C000)
            begin
                rPENDING <= 1'b1;
                rWA      <= (iWR_ADDR < 18'h0C000) ? iWR_ADDR
                                                   : iWR_ADDR + 18'h14000;
                rWD      <= iWR_DATA;
            end

            if (!iCPU_ON)
                rFETCHED[16] <= 1'b0;

            if (iPHASE == 2'd0)
            begin
                // fine del turno precedente
                if (rOWNER == CPU)
                    oCPU_DATA <= rFETCHED[0] ? iDATA[15:8] : iDATA[7:0];
                if (rOWNER == VIDEO)
                begin
                    rDATA    <= iDATA;
                    oV_VALID <= 1'b1;
                end

                // nuovo turno
                oSLOT  <= ~oSLOT;
                oREAD  <= 1'b0;
                oWRITE <= 1'b0;
                rOWNER <= NONE;

                if (rPENDING)
                begin
                    oWRITE   <= 1'b1;
                    oADDR    <= {5'd0, rWA[17:1]};
                    oDATA    <= {rWD, rWD};
                    oBE      <= rWA[0] ? 2'b10 : 2'b01;
                    rPENDING <= 1'b0;
                end
                else if (wCPU_WANTS)
                begin
                    oREAD    <= 1'b1;
                    oADDR    <= {7'd0, iCPU_ADDR[15:1]};
                    rOWNER   <= CPU;
                    rFETCHED <= {1'b1, iCPU_ADDR};
                end
                else if (iV_REQ)
                begin
                    oREAD  <= 1'b1;
                    oADDR  <= {6'b000001, iV_ADDR, 1'b0};
                    rOWNER <= VIDEO;
                    oV_ACK <= 1'b1;
                end
            end
        end
    end

endmodule
