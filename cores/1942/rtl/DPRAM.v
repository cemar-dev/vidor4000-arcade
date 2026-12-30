/*
 * Memoria a due porte con due clock: A legge e scrive, B legge.
 * FILE = contenuto iniziale (vuoto = nessuno).
 */
module DPRAM
#(
    parameter AW   = 10,
    parameter DW   = 8,
    parameter FILE = ""
)
(
    input               iCLK_A,
    input               iWE,
    input      [AW-1:0] iADDR_A,
    input      [DW-1:0] iDATA,
    output reg [DW-1:0] oA,
    input               iCLK_B,
    input      [AW-1:0] iADDR_B,
    output reg [DW-1:0] oB
);

    (* ramstyle = "M9K, no_rw_check" *) reg [DW-1:0] rMEM [0:(1<<AW)-1];

    initial
        if (FILE != "")
            $readmemh(FILE, rMEM);

    always @(posedge iCLK_A)
    begin
        if (iWE)
            rMEM[iADDR_A] <= iDATA;
        oA <= rMEM[iADDR_A];
    end

    always @(posedge iCLK_B)
        oB <= rMEM[iADDR_B];

endmodule
