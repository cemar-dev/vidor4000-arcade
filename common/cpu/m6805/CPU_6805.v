/*
 * Processore Motorola 6805 (versione HMOS, indirizzi a 11 bit).
 *
 * Ogni istruzione si esegue in fretta, poi si aspetta che passino i cicli
 * che impiegava il chip vero: iTICK arriva una volta per ciclo.
 * La memoria risponde due clock dopo l'indirizzo. Tra un iTICK e l'altro
 * servono almeno 16 clock.
 */
module CPU_6805
(
    input             iCLK,
    input             iRESET,
    input             iTICK,        // un ciclo del processore
    input             iINT,         // piedino /INT, 1 = attivo
    input             iTIMER_INT,   // interrupt del timer (a livello)

    output reg [10:0] oADDR,
    output reg        oWR,
    output reg [7:0]  oDATA,
    input      [7:0]  iDATA
);

    localparam [4:0]
        S_VECTOR = 5'd0,  S_VEC_HI = 5'd1,  S_VEC_LO = 5'd2,  S_FETCH  = 5'd3,
        S_MEM    = 5'd4,  S_DECODE = 5'd5,  S_OPER1  = 5'd6,  S_OPER2  = 5'd7,
        S_READ   = 5'd8,  S_EXEC   = 5'd9,  S_REL    = 5'd10, S_PUSH   = 5'd11,
        S_PULL   = 5'd12, S_PULLED = 5'd13, S_REL_GET = 5'd14;

    reg [4:0]  rSTATE, rNEXT;
    reg [1:0]  rMEM_WAIT;
    reg [3:0]  rCYCLES;             // cicli che mancano alla prossima

    reg [7:0]  rA, rX, rOP;
    reg [10:0] rPC, rEA;
    reg [4:0]  rSP;                 // lo stack sta tra 60 e 7F
    reg        rH, rI, rN, rZ, rC;
    reg [2:0]  rSTEP, rLAST_STEP;
    reg [10:0] rVEC;                // vettore, o destinazione di JSR
    reg        rTO_VECTOR;

    reg        rINT_PREV, rINT_PENDING;

    // ------------------------------------------------------------
    // Cicli di ogni istruzione
    // ------------------------------------------------------------
    function [3:0] cycles(input [7:0] op);
        reg [3:0] c;
        case (op[7:4])
            4'h0: cycles = 4'd10;
            4'h1: cycles = 4'd7;
            4'h2: cycles = 4'd4;
            4'h3: cycles = 4'd6;
            4'h4: cycles = 4'd4;
            4'h5: cycles = 4'd4;
            4'h6: cycles = 4'd7;
            4'h7: cycles = 4'd6;
            4'h8: cycles = (op[3:0] == 4'h0) ? 4'd9 :
                           (op[3:0] == 4'h1) ? 4'd6 :
                           (op[3:0] == 4'h3) ? 4'd11 : 4'd2;
            4'h9: cycles = 4'd2;
            4'hA: cycles = (op[3:0] == 4'hD) ? 4'd8 : 4'd2;
            default:
            begin
                case (op[7:4])
                    4'hB:    c = 4'd4;
                    4'hC:    c = 4'd5;
                    4'hD:    c = 4'd6;
                    4'hE:    c = 4'd5;
                    default: c = 4'd4;
                endcase
                case (op[3:0])
                    4'h7, 4'hF: cycles = c + 4'd1;      // STA, STX
                    4'hC:       cycles = c - 4'd1;      // JMP
                    4'hD:       cycles = c + 4'd3;      // JSR
                    default:    cycles = c;
                endcase
            end
        endcase
    endfunction

    // ------------------------------------------------------------
    // Calcoli su un solo valore (colonne 3x-7x)
    // ------------------------------------------------------------
    wire [7:0] wIN = (rOP[7:4] == 4'h4) ? rA : (rOP[7:4] == 4'h5) ? rX : iDATA;
    reg  [7:0] wUN;
    reg        wUN_C;

    always @*
    begin
        wUN   = wIN;
        wUN_C = rC;
        case (rOP[3:0])
            4'h0: begin wUN = -wIN;               wUN_C = (wIN != 8'd0); end
            4'h3: begin wUN = ~wIN;               wUN_C = 1'b1;          end
            4'h4: begin wUN = {1'b0, wIN[7:1]};   wUN_C = wIN[0];        end
            4'h6: begin wUN = {rC, wIN[7:1]};     wUN_C = wIN[0];        end
            4'h7: begin wUN = {wIN[7], wIN[7:1]}; wUN_C = wIN[0];        end
            4'h8: begin wUN = {wIN[6:0], 1'b0};   wUN_C = wIN[7];        end
            4'h9: begin wUN = {wIN[6:0], rC};     wUN_C = wIN[7];        end
            4'hA: wUN = wIN - 8'd1;
            4'hC: wUN = wIN + 8'd1;
            4'hF: wUN = 8'd0;
            default: ;
        endcase
    end

    wire wUN_OK = rOP[3:0] != 4'h1 && rOP[3:0] != 4'h2 && rOP[3:0] != 4'h5 &&
                  rOP[3:0] != 4'hB && rOP[3:0] != 4'hE;

    // ------------------------------------------------------------
    // Calcoli con A o X (colonne Ax-Fx)
    // ------------------------------------------------------------
    wire [7:0] wREG = (rOP[3:0] == 4'h3) ? rX : rA;
    wire [8:0] wSUB = {1'b0, wREG} - {1'b0, iDATA} - {8'd0, rC && rOP[3:0] == 4'h2};
    wire       wCIN = rC && rOP[3:0] == 4'h9;
    wire [8:0] wADD = {1'b0, rA} + {1'b0, iDATA} + {8'd0, wCIN};
    wire [4:0] wADD_H = {1'b0, rA[3:0]} + {1'b0, iDATA[3:0]} + {4'd0, wCIN};

    reg [7:0] wBIN;

    always @*
        case (rOP[3:0])
            4'h0, 4'h1, 4'h2, 4'h3: wBIN = wSUB[7:0];
            4'h4, 4'h5:             wBIN = rA & iDATA;
            4'h8:                   wBIN = rA ^ iDATA;
            4'hA:                   wBIN = rA | iDATA;
            4'h9, 4'hB:             wBIN = wADD[7:0];
            default:                wBIN = iDATA;       // LDA, LDX
        endcase

    // ------------------------------------------------------------
    // Salti condizionati (colonna 2x)
    // ------------------------------------------------------------
    reg wCOND;

    always @*
        case (rOP[3:1])
            3'd0:    wCOND = 1'b1;
            3'd1:    wCOND = !(rC || rZ);
            3'd2:    wCOND = !rC;
            3'd3:    wCOND = !rZ;
            3'd4:    wCOND = !rH;
            3'd5:    wCOND = !rN;
            3'd6:    wCOND = !rI;
            default: wCOND = iINT;
        endcase

    // salti sul valore di un bit (0x): il bit provato finisce in C
    wire       wTAKE = (rOP[7:4] == 4'h2) ? (wCOND ^ rOP[0]) :
                       (rOP[7:4] == 4'h0) ? (rC ^ rOP[0]) : 1'b1;
    wire [10:0] wREL = {{3{iDATA[7]}}, iDATA};
    wire [7:0]  wMASK = 8'd1 << rOP[3:1];

    wire [7:0]  wFLAGS = {3'b111, rH, rI, rN, rZ, rC};

    // ------------------------------------------------------------
    // Sequenza
    // ------------------------------------------------------------
    task mem_read(input [10:0] a, input [4:0] next);
        begin
            oADDR     <= a;
            rMEM_WAIT <= 2'd2;
            rSTATE    <= S_MEM;
            rNEXT     <= next;
        end
    endtask

    always @(posedge iCLK)
    begin
        oWR       <= 1'b0;
        rINT_PREV <= iINT;

        if (iTICK && rCYCLES != 4'd0)
            rCYCLES <= rCYCLES - 1'b1;

        if (iRESET)
        begin
            rSTATE       <= S_VECTOR;
            rVEC         <= 11'h7FE;
            rCYCLES      <= 4'd0;
            rA           <= 8'd0;
            rX           <= 8'd0;
            rSP          <= 5'h1F;
            {rH, rI, rN, rZ, rC} <= 5'b01000;
            rINT_PENDING <= 1'b0;
            oADDR        <= 11'h7FE;
        end
        else
        begin
            if (iINT && !rINT_PREV)
                rINT_PENDING <= 1'b1;

            case (rSTATE)
                S_VECTOR: mem_read(rVEC, S_VEC_HI);

                S_VEC_HI:
                begin
                    rPC[10:8] <= iDATA[2:0];
                    mem_read(rVEC + 11'd1, S_VEC_LO);
                end

                S_VEC_LO:
                begin
                    rPC[7:0] <= iDATA;
                    rSTATE   <= S_FETCH;
                end

                S_MEM:
                begin
                    rMEM_WAIT <= rMEM_WAIT - 1'b1;
                    if (rMEM_WAIT == 2'd0)
                        rSTATE <= rNEXT;
                end

                S_FETCH:
                    if (rCYCLES == 4'd0)
                    begin
                        if (!rI && (rINT_PENDING || iTIMER_INT))
                        begin
                            if (rINT_PENDING)
                                rINT_PENDING <= iINT && !rINT_PREV;
                            rVEC       <= rINT_PENDING ? 11'h7FA : 11'h7F8;
                            rTO_VECTOR <= 1'b1;
                            rSTEP      <= 3'd0;
                            rLAST_STEP <= 3'd4;
                            rCYCLES    <= 4'd11;
                            rSTATE     <= S_PUSH;
                        end
                        else
                        begin
                            mem_read(rPC, S_DECODE);
                            rPC <= rPC + 1'b1;
                        end
                    end

                S_DECODE:
                begin
                    rOP     <= iDATA;
                    rCYCLES <= cycles(iDATA);

                    case (iDATA[7:4])
                        4'h4, 4'h5:                     // su A o X
                            rSTATE <= S_EXEC;

                        4'h2:                           // salti
                        begin
                            mem_read(rPC, S_REL);
                            rPC <= rPC + 1'b1;
                        end

                        4'h7:                           // ,X
                        begin
                            rEA    <= {3'd0, rX};
                            rSTATE <= S_READ;
                        end

                        4'hF:
                        begin
                            rEA    <= {3'd0, rX};
                            rSTATE <= S_READ;
                        end

                        4'h8:
                            case (iDATA[3:0])
                                4'h0:                   // RTI
                                begin
                                    rSTEP      <= 3'd0;
                                    rLAST_STEP <= 3'd4;
                                    rSTATE     <= S_PULL;
                                end
                                4'h1:                   // RTS
                                begin
                                    rSTEP      <= 3'd3;
                                    rLAST_STEP <= 3'd4;
                                    rSTATE     <= S_PULL;
                                end
                                4'h3:                   // SWI
                                begin
                                    rVEC       <= 11'h7FC;
                                    rTO_VECTOR <= 1'b1;
                                    rSTEP      <= 3'd0;
                                    rLAST_STEP <= 3'd4;
                                    rSTATE     <= S_PUSH;
                                end
                                default: rSTATE <= S_FETCH;
                            endcase

                        4'h9:
                        begin
                            case (iDATA[3:0])
                                4'h7: rX  <= rA;        // TAX
                                4'h8: rC  <= 1'b0;      // CLC
                                4'h9: rC  <= 1'b1;      // SEC
                                4'hA: rI  <= 1'b0;      // CLI
                                4'hB: rI  <= 1'b1;      // SEI
                                4'hC: rSP <= 5'h1F;     // RSP
                                4'hF: rA  <= rX;        // TXA
                                default: ;
                            endcase
                            rSTATE <= S_FETCH;
                        end

                        4'hA:                           // valore immediato
                        begin
                            if (iDATA[3:0] == 4'h7 || iDATA[3:0] == 4'hC ||
                                iDATA[3:0] == 4'hF)
                                rSTATE <= S_FETCH;      // non esistono
                            else
                            begin
                                mem_read(rPC, (iDATA[3:0] == 4'hD) ? S_REL : S_EXEC);
                                rPC <= rPC + 1'b1;
                            end
                        end

                        default:
                        begin
                            mem_read(rPC, S_OPER1);
                            rPC <= rPC + 1'b1;
                        end
                    endcase
                end

                // primo byte dell'indirizzo
                S_OPER1:
                    case (rOP[7:4])
                        4'hC, 4'hD:
                        begin
                            rEA[10:8] <= iDATA[2:0];
                            mem_read(rPC, S_OPER2);
                            rPC <= rPC + 1'b1;
                        end
                        4'h6, 4'hE:
                        begin
                            rEA    <= {3'd0, iDATA} + {3'd0, rX};
                            rSTATE <= S_READ;
                        end
                        default:
                        begin
                            rEA    <= {3'd0, iDATA};
                            rSTATE <= S_READ;
                        end
                    endcase

                S_OPER2:
                begin
                    rEA    <= {rEA[10:8], iDATA} +
                              ((rOP[7:4] == 4'hD) ? {3'd0, rX} : 11'd0);
                    rSTATE <= S_READ;
                end

                // l'indirizzo e' pronto
                S_READ:
                    if (rOP[7] && rOP[3:0] == 4'hC)             // JMP
                    begin
                        rPC    <= rEA;
                        rSTATE <= S_FETCH;
                    end
                    else if (rOP[7] && rOP[3:0] == 4'hD)        // JSR
                    begin
                        rVEC       <= rEA;
                        rTO_VECTOR <= 1'b0;
                        rSTEP      <= 3'd0;
                        rLAST_STEP <= 3'd1;
                        rSTATE     <= S_PUSH;
                    end
                    else if (rOP[7] && (rOP[2:0] == 3'd7))      // STA, STX
                    begin
                        oADDR  <= rEA;
                        oDATA  <= rOP[3] ? rX : rA;
                        oWR    <= 1'b1;
                        rN     <= rOP[3] ? rX[7] : rA[7];
                        rZ     <= rOP[3] ? (rX == 8'd0) : (rA == 8'd0);
                        rSTATE <= S_FETCH;
                    end
                    else if (!rOP[7] && rOP[6:5] != 2'b00 && !wUN_OK)
                        rSTATE <= S_FETCH;
                    else if (!rOP[7] && rOP[6:4] >= 3'd3 && rOP[3:0] == 4'hF)
                    begin                                       // CLR
                        oADDR  <= rEA;
                        oDATA  <= 8'd0;
                        oWR    <= 1'b1;
                        rN     <= 1'b0;
                        rZ     <= 1'b1;
                        rSTATE <= S_FETCH;
                    end
                    else
                        mem_read(rEA, S_EXEC);

                S_EXEC:
                begin
                    rSTATE <= S_FETCH;

                    case (rOP[7:4])
                        4'h0:                                   // BRSET, BRCLR
                        begin
                            rC <= |(iDATA & wMASK);
                            rSTATE <= S_REL_GET;
                        end

                        4'h1:                                   // BSET, BCLR
                        begin
                            oDATA <= rOP[0] ? (iDATA & ~wMASK) : (iDATA | wMASK);
                            oWR   <= 1'b1;
                        end

                        4'h3, 4'h4, 4'h5, 4'h6, 4'h7:
                            if (wUN_OK)
                            begin
                                rN <= wUN[7];
                                rZ <= (wUN == 8'd0);
                                rC <= wUN_C;
                                if (rOP[7:4] == 4'h4)
                                    rA <= wUN;
                                else if (rOP[7:4] == 4'h5)
                                    rX <= wUN;
                                else if (rOP[3:0] != 4'hD)      // non TST
                                begin
                                    oDATA <= wUN;
                                    oWR   <= 1'b1;
                                end
                            end

                        default:
                        begin
                            rN <= wBIN[7];
                            rZ <= (wBIN == 8'd0);

                            case (rOP[3:0])
                                4'h0, 4'h1, 4'h2, 4'h3: rC <= wSUB[8];
                                4'h9, 4'hB:
                                begin
                                    rC <= wADD[8];
                                    rH <= wADD_H[4];
                                end
                                default: ;
                            endcase

                            case (rOP[3:0])
                                4'h1, 4'h3, 4'h5: ;             // solo confronto
                                4'hE:    rX <= wBIN;
                                default: rA <= wBIN;
                            endcase
                        end
                    endcase
                end

                S_REL_GET:
                begin
                    mem_read(rPC, S_REL);
                    rPC <= rPC + 1'b1;
                end

                S_REL:
                    if (rOP == 8'hAD)                           // BSR
                    begin
                        rVEC       <= rPC + wREL;
                        rTO_VECTOR <= 1'b0;
                        rSTEP      <= 3'd0;
                        rLAST_STEP <= 3'd1;
                        rSTATE     <= S_PUSH;
                    end
                    else
                    begin
                        if (wTAKE)
                            rPC <= rPC + wREL;
                        rSTATE <= S_FETCH;
                    end

                // PC basso, PC alto, X, A, flag
                S_PUSH:
                begin
                    oADDR <= {6'b000011, rSP};
                    oWR   <= 1'b1;
                    rSP   <= rSP - 1'b1;
                    rSTEP <= rSTEP + 1'b1;

                    case (rSTEP)
                        3'd0:    oDATA <= rPC[7:0];
                        3'd1:    oDATA <= {5'b11111, rPC[10:8]};
                        3'd2:    oDATA <= rX;
                        3'd3:    oDATA <= rA;
                        default: oDATA <= wFLAGS;
                    endcase

                    if (rSTEP == rLAST_STEP)
                    begin
                        if (rTO_VECTOR)
                        begin
                            rI     <= 1'b1;
                            rSTATE <= S_VECTOR;
                        end
                        else
                        begin
                            rPC    <= rVEC;
                            rSTATE <= S_FETCH;
                        end
                    end
                end

                S_PULL:
                begin
                    rSP <= rSP + 1'b1;
                    mem_read({6'b000011, rSP + 5'd1}, S_PULLED);
                end

                // flag, A, X, PC alto, PC basso
                S_PULLED:
                begin
                    rSTEP  <= rSTEP + 1'b1;
                    rSTATE <= (rSTEP == rLAST_STEP) ? S_FETCH : S_PULL;

                    case (rSTEP)
                        3'd0:    {rH, rI, rN, rZ, rC} <= iDATA[4:0];
                        3'd1:    rA        <= iDATA;
                        3'd2:    rX        <= iDATA;
                        3'd3:    rPC[10:8] <= iDATA[2:0];
                        default: rPC[7:0]  <= iDATA;
                    endcase
                end

                default: rSTATE <= S_VECTOR;
            endcase
        end
    end

endmodule
