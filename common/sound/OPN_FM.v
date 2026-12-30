/*
 * Parte FM dello Yamaha YM2203 (OPN): 3 canali da 4 operatori.
 *
 * Come nel chip vero, i 12 operatori si calcolano uno dopo l'altro: qui 36
 * clock ciascuno, 432 per campione. La parte SSG del chip e' in YM2149.v.
 * Mancano i due timer e il registro di prova.
 *
 * iSTART chiede un campione nuovo, ogni 72 clock del chip.
 */
module OPN_FM
(
    input              iCLK,
    input              iRESET,
    input              iSTART,

    // scrittura dei registri
    input              iWR_ADDR,
    input              iWR_DATA,
    input      [7:0]   iDATA,

    output reg [15:0]  oFM,         // con segno
    output reg         oDONE        // un impulso a campione finito
);

    localparam [1:0] ATTACK = 2'd0, DECAY = 2'd1, SUSTAIN = 2'd2, RELEASE = 2'd3;
    localparam [5:0] LAST = 6'd35;

    // ------------------------------------------------------------
    // Registri del chip, in memoria. Dopo il reset si azzerano
    // ------------------------------------------------------------
    (* ramstyle = "M9K, no_rw_check" *) reg [7:0]  rREGS [0:255];
    (* ramstyle = "M9K, no_rw_check" *) reg [33:0] rSTATE_RAM [0:15];

    reg [8:0]  rCLEAR;              // 0-255 = pulizia in corso
    wire       wCLEAR = !rCLEAR[8];

    reg [7:0]  rREG;                // registro scelto
    reg [5:0]  rHIGH [0:1];         // parte alta della frequenza, in attesa
    reg [15:0] rKEYS;               // {canale, operatore}
    reg        rMULTI;              // canale 3 con quattro frequenze
    reg        rWE;
    reg [7:0]  rWA;
    reg [7:0]  rWD;
    reg        rPAIR;               // seconda meta' della frequenza
    reg [5:0]  rPAIR_D;

    wire       wFREQ = (rREG[7:4] == 4'hA);

    always @(posedge iCLK)
    begin
        rWE   <= 1'b0;
        rPAIR <= 1'b0;

        if (iRESET)
        begin
            rCLEAR <= 9'd0;
            rREG   <= 8'd0;
            rKEYS  <= 16'd0;
            rMULTI <= 1'b0;
        end
        else if (wCLEAR)
        begin
            rCLEAR <= rCLEAR + 1'b1;
            rWE    <= 1'b1;
            rWA    <= rCLEAR[7:0];
            rWD    <= 8'd0;
        end
        else
        begin
            if (iWR_ADDR)
                rREG <= iDATA;

            if (iWR_DATA)
            begin
                rWA <= rREG;
                rWD <= iDATA;
                // A4-A6 e AC-AE aspettano la scrittura della parte bassa
                if (wFREQ && rREG[2])
                    rHIGH[rREG[3]] <= iDATA[5:0];
                else if (wFREQ)
                begin
                    rWE     <= (rREG[1:0] != 2'd3);
                    rPAIR   <= (rREG[1:0] != 2'd3);
                    rPAIR_D <= rHIGH[rREG[3]];
                end
                else
                    rWE <= (rREG[7:4] >= 4'h3);

                if (rREG == 8'h28 && iDATA[1:0] != 2'd3)
                    rKEYS[{iDATA[1:0], 2'd0} +: 4] <= iDATA[7:4];
                if (rREG == 8'h27)
                    rMULTI <= |iDATA[7:6];
            end
            else if (rPAIR)
            begin
                rWE    <= 1'b1;
                rWA[2] <= 1'b1;
                rWD    <= {2'd0, rPAIR_D};
            end
        end
    end

    // ------------------------------------------------------------
    // Sequenza: canale, operatore, passo
    // ------------------------------------------------------------
    reg        rRUN;
    reg [1:0]  rCH;                 // canale
    reg [1:0]  rK;                  // operatore nell'ordine di calcolo
    reg [5:0]  rT;                  // passo
    reg [1:0]  rEG_DIV;             // l'inviluppo va a un terzo
    reg [13:0] rEG_COUNT;
    reg        rEG_TICK;

    // gli operatori 2 e 3 sono scambiati nei registri
    wire [3:0] wOP = {rK[0], rK[1], rCH};

    reg  [7:0]  rRA;
    reg  [7:0]  rRQ;
    reg         rSWE;
    reg  [3:0]  rSA;
    reg  [33:0] rSD, rSQ;

    always @(posedge iCLK)
    begin
        if (rWE)
            rREGS[rWA] <= rWD;
        rRQ <= rREGS[rRA];
        if (rSWE)
            rSTATE_RAM[rSA] <= rSD;
        rSQ <= rSTATE_RAM[rSA];
    end

    // ------------------------------------------------------------
    // Dati dell'operatore
    // ------------------------------------------------------------
    reg [2:0]  rDT;
    reg [3:0]  rMUL;
    reg [6:0]  rTL;
    reg [1:0]  rKS;
    reg [4:0]  rAR, rDR, rSR;
    reg [3:0]  rSL, rRR, rSSG;
    reg [13:0] rFREQ;               // ottava e frequenza
    reg [2:0]  rFB, rALG;

    reg [19:0] rPHASE;
    reg [9:0]  rENV;
    reg [1:0]  rEG;
    reg        rDIR, rKEY;

    wire       wNOTE  = (rFREQ[10:7] == 4'd7) || (rFREQ[10:7] >= 4'd9);
    wire [4:0] wCODE  = {rFREQ[13:10], wNOTE};

    function [14:0] detune(input [4:0] code);
        case (code)
            5'd0: detune = {5'd2, 5'd1, 5'd0};
            5'd1: detune = {5'd2, 5'd1, 5'd0};
            5'd2: detune = {5'd2, 5'd1, 5'd0};
            5'd3: detune = {5'd2, 5'd1, 5'd0};
            5'd4: detune = {5'd2, 5'd2, 5'd1};
            5'd5: detune = {5'd3, 5'd2, 5'd1};
            5'd6: detune = {5'd3, 5'd2, 5'd1};
            5'd7: detune = {5'd3, 5'd2, 5'd1};
            5'd8: detune = {5'd4, 5'd2, 5'd1};
            5'd9: detune = {5'd4, 5'd3, 5'd1};
            5'd10: detune = {5'd4, 5'd3, 5'd1};
            5'd11: detune = {5'd5, 5'd3, 5'd1};
            5'd12: detune = {5'd5, 5'd4, 5'd2};
            5'd13: detune = {5'd6, 5'd4, 5'd2};
            5'd14: detune = {5'd6, 5'd4, 5'd2};
            5'd15: detune = {5'd7, 5'd5, 5'd2};
            5'd16: detune = {5'd8, 5'd5, 5'd2};
            5'd17: detune = {5'd8, 5'd6, 5'd3};
            5'd18: detune = {5'd9, 5'd6, 5'd3};
            5'd19: detune = {5'd10, 5'd7, 5'd3};
            5'd20: detune = {5'd11, 5'd8, 5'd4};
            5'd21: detune = {5'd12, 5'd8, 5'd4};
            5'd22: detune = {5'd13, 5'd9, 5'd4};
            5'd23: detune = {5'd14, 5'd10, 5'd5};
            5'd24: detune = {5'd16, 5'd11, 5'd5};
            5'd25: detune = {5'd17, 5'd12, 5'd6};
            5'd26: detune = {5'd19, 5'd13, 5'd6};
            5'd27: detune = {5'd20, 5'd14, 5'd7};
            5'd28: detune = {5'd22, 5'd16, 5'd8};
            5'd29: detune = {5'd22, 5'd16, 5'd8};
            5'd30: detune = {5'd22, 5'd16, 5'd8};
            5'd31: detune = {5'd22, 5'd16, 5'd8};
        endcase
    endfunction

    reg [14:0] rDET3;
    reg [4:0]  rDET;
    reg [16:0] rSTEP;
    reg [20:0] rINC;
    reg [4:0]  rKSR;

    wire [23:0] wBASE_FULL = ({13'd0, rFREQ[10:0]} << rFREQ[13:11]) >> 1;

    // velocita' dell'inviluppo: 0 = fermo, massimo 63
    function [5:0] speed(input [5:0] raw, input [4:0] ksr);
        reg [6:0] s;
        begin
            s = {1'b0, raw} + {2'd0, ksr};
            speed = (raw == 6'd0) ? 6'd0 : s[6] ? 6'd63 : s[5:0];
        end
    endfunction

    wire [5:0] wRATE_A = speed({rAR, 1'b0}, rKSR);
    reg  [5:0] rRATE;
    wire [9:0] wSL     = {rSL == 4'd15, rSL, 5'd0};
    wire       wSSG_ON = rSSG[3];
    wire       wINVERT = wSSG_ON && (rDIR ^ rSSG[2]);

    // passo dell'inviluppo
    wire [3:0]  wSHIFT = (rRATE[5:2] < 4'd11) ? 4'd11 - rRATE[5:2] : 4'd0;
    reg  [2:0]  rINDEX;
    reg         rEG_NOW;
    reg  [3:0]  rADD;
    wire [13:0] wMASK  = (14'd1 << wSHIFT) - 14'd1;
    wire [13:0] wSHOWN = rEG_COUNT >> wSHIFT;

    // schema del passo in base ai due bit bassi della velocita'
    reg wEXTRA;
    always @*
        case ((rRATE < 6'd4) ? 2'd0 : (rRATE < 6'd8) ? {rRATE[1], 1'b0} : rRATE[1:0])
            2'd0: wEXTRA = (rRATE >= 6'd48) ? 1'b0 : rINDEX[0];
            2'd1: wEXTRA = (rRATE >= 6'd48) ? (rINDEX[1:0] == 2'd3)
                                            : (rINDEX[0] || rINDEX == 3'd4);
            2'd2: wEXTRA = (rRATE >= 6'd48) ? rINDEX[0] : (rINDEX[1:0] != 2'd0);
            default: wEXTRA = (rRATE >= 6'd48) ? (rINDEX[1:0] != 2'd0) : (rINDEX != 3'd0);
        endcase

    // attacco: ci si avvicina a zero in proporzione alla distanza
    wire signed [14:0] wNEG = -$signed({5'd0, rENV}) - 15'sd1;
    wire signed [14:0] wATT = rADD[3] ? (wNEG >>> 1) : rADD[2] ? (wNEG >>> 2) :
                              rADD[1] ? (wNEG >>> 3) : rADD[0] ? (wNEG >>> 4) : 15'sd0;
    wire [10:0] wDEC = {1'b0, rENV} + (wSSG_ON ? {5'd0, rADD, 2'd0} : {7'd0, rADD});

    // ------------------------------------------------------------
    // Calcolo del suono
    // ------------------------------------------------------------
    reg signed [13:0] rO1, rO2, rO3, rOUT;      // uscite degli operatori
    reg signed [13:0] rF1, rF2;                 // ultime due del primo
    reg signed [15:0] rMOD;
    reg [9:0]  rLEVEL, rINDEX_S;
    reg [11:0] rSIN;
    reg [9:0]  rPOW;
    reg [12:0] rSUM;
    reg        rNEG, rNEG2, rQUIET;
    reg [12:0] rAMP;
    reg signed [18:0] rMIX;

    wire signed [14:0] wFSUM = rF1 + rF2;
    wire [9:0]  wENV_OUT = (wINVERT && rKEY) ? 10'h200 - rENV : rENV;
    wire [10:0] wLEVEL   = {1'b0, wENV_OUT} + {1'b0, rTL, 3'd0};

    // chi modula chi, secondo l'algoritmo
    reg signed [14:0] wM;
    always @*
    begin
        wM = 15'sd0;
        case (rK)
            2'd1:
                if (rALG == 3'd0 || (rALG >= 3'd3 && rALG != 3'd7)) wM = rO1;
            2'd2:
                case (rALG)
                    3'd0, 3'd2: wM = rO2;
                    3'd1:       wM = rO1 + rO2;
                    3'd5:       wM = rO1;
                    default:    wM = 15'sd0;
                endcase
            2'd3:
                case (rALG)
                    3'd0, 3'd1, 3'd4: wM = rO3;
                    3'd2:             wM = rO1 + rO3;
                    3'd3:             wM = rO2 + rO3;
                    3'd5:             wM = rO1;
                    default:          wM = 15'sd0;
                endcase
            default: ;
        endcase
    end

    wire wHEARD = (rK == 2'd3) || (rALG == 3'd7) ||
                  (rK == 2'd1 && rALG >= 3'd4) || (rK == 2'd2 && rALG >= 3'd5);

    // il convertitore del chip e' a virgola mobile: 10 bit e un esponente
    function signed [15:0] dac(input signed [18:0] v);
        reg [15:0] c;
        reg [14:0] m;
        begin
            c = (v > 19'sd32767) ? 16'h7FFF : (v < -19'sd32768) ? 16'h8000 : v[15:0];
            m = c[14:0] ^ {15{c[15]}};
            dac = (v > 19'sd32767) ? 16'h7FFF : m[14] ? {c[15:6], 6'd0} : m[13] ? {c[15:5], 5'd0} :
                  m[12] ? {c[15:4], 4'd0} : m[11] ? {c[15:3], 3'd0} :
                  m[10] ? {c[15:2], 2'd0} : m[9]  ? {c[15:1], 1'd0} : c;
        end
    endfunction

    always @(posedge iCLK)
    begin
        oDONE <= 1'b0;
        rSWE  <= 1'b0;

        if (iRESET || wCLEAR)
        begin
            rRUN      <= 1'b0;
            rEG_DIV   <= 2'd0;
            rEG_COUNT <= 14'd0;
            rEG_TICK  <= 1'b0;
            oFM       <= 16'd0;
            rSWE      <= !iRESET;
            rSA       <= rCLEAR[3:0];
            // canali muti, uscite precedenti a zero
            rSD       <= (rCLEAR[1:0] == 2'd3) ? 34'd0 : {1'b0, 1'b0, RELEASE, 10'h3FF, 20'd0};
        end
        else if (!rRUN)
        begin
            if (iSTART)
            begin
                rRUN     <= 1'b1;
                rCH      <= 2'd0;
                rK       <= 2'd0;
                rT       <= 6'd0;
                rMIX     <= 19'sd0;
                rEG_TICK <= (rEG_DIV == 2'd2);
                rEG_DIV  <= (rEG_DIV == 2'd2) ? 2'd0 : rEG_DIV + 1'b1;
                if (rEG_DIV == 2'd2)
                    rEG_COUNT <= rEG_COUNT + 1'b1;
            end
        end
        else
        begin
            rT <= (rT == LAST) ? 6'd0 : rT + 1'b1;

            // lettura dei registri: indirizzo al passo n, dato al passo n+2
            case (rT)
                6'd0: rRA <= {4'h3, wOP};
                6'd1: rRA <= {4'h4, wOP};
                6'd2: rRA <= {4'h5, wOP};
                6'd3: rRA <= {4'h6, wOP};
                6'd4: rRA <= {4'h7, wOP};
                6'd5: rRA <= {4'h8, wOP};
                6'd6: rRA <= {4'h9, wOP};
                // nel canale 3 gli operatori possono avere frequenze proprie
                6'd7:
                    if (rMULTI && rCH == 2'd2 && rK != 2'd3)
                        rRA <= {6'b101010, (rK == 2'd0) ? 2'd1 : (rK == 2'd1) ? 2'd2 : 2'd0};
                    else
                        rRA <= {6'b101000, rCH};
                6'd8: rRA[2] <= 1'b1;
                6'd9: rRA <= {6'b101100, rCH};
                default: ;
            endcase

            case (rT)
                6'd2:  {rDT, rMUL}    <= rRQ[6:0];
                6'd3:  rTL            <= rRQ[6:0];
                6'd4:  {rKS, rAR}     <= {rRQ[7:6], rRQ[4:0]};
                6'd5:  rDR            <= rRQ[4:0];
                6'd6:  rSR            <= rRQ[4:0];
                6'd7:  {rSL, rRR}     <= rRQ;
                6'd8:  rSSG           <= rRQ[3:0];
                6'd9:  rFREQ[7:0]     <= rRQ;
                6'd10: rFREQ[13:8]    <= rRQ[5:0];
                6'd11: {rFB, rALG}    <= rRQ[5:0];
                default: ;
            endcase

            case (rT)
                // stato dell'operatore, e le uscite precedenti del canale
                6'd0: rSA <= wOP;
                6'd1: rSA <= {rCH, 2'd3};
                6'd2: {rKEY, rDIR, rEG, rENV, rPHASE} <= rSQ;
                6'd3: if (rK == 2'd0) {rF2, rF1} <= rSQ[27:0];

                6'd12:
                begin
                    rDET3 <= detune(wCODE);
                    rSTEP <= wBASE_FULL[16:0];
                    case (rKS)
                        2'd0: rKSR <= {3'd0, wCODE[4:3]};
                        2'd1: rKSR <= {2'd0, wCODE[4:2]};
                        2'd2: rKSR <= {1'd0, wCODE[4:1]};
                        default: rKSR <= wCODE;
                    endcase
                end
                6'd13:
                    rDET <= (rDT[1:0] == 2'd0) ? 5'd0 : (rDT[1:0] == 2'd1) ? rDET3[4:0] :
                            (rDT[1:0] == 2'd2) ? rDET3[9:5] : rDET3[14:10];
                6'd14: rSTEP <= rDT[2] ? rSTEP - {12'd0, rDET} : rSTEP + {12'd0, rDET};
                6'd15: rINC  <= (rMUL == 4'd0) ? {5'd0, rSTEP[16:1]} : rSTEP * rMUL;

                // tasto premuto o lasciato
                6'd16:
                begin
                    rKEY <= rKEYS[{rCH, rK}];
                    if (rKEYS[{rCH, rK}] && !rKEY && rEG != ATTACK)
                    begin
                        rEG    <= ATTACK;
                        rDIR   <= 1'b0;
                        rPHASE <= 20'd0;
                        if (wRATE_A >= 6'd62)
                            rENV <= 10'd0;
                    end
                    if (!rKEYS[{rCH, rK}] && rKEY && rEG != RELEASE)
                    begin
                        rEG  <= RELEASE;
                        rDIR <= 1'b0;
                        if (wINVERT)
                            rENV <= 10'h200 - rENV;
                    end
                end

                // inviluppi speciali "SSG-EG"
                6'd17:
                    if (!wSSG_ON)
                        rDIR <= 1'b0;
                    else if (rENV[9])
                    begin
                        if (rSSG[1])
                            rDIR <= rSSG[0] | ~rDIR;
                        if (rSSG[0])
                        begin
                            if (rEG != ATTACK && rSSG[1] == rSSG[2])
                                rENV <= 10'h3FF;
                        end
                        else
                        begin
                            if (rEG == DECAY || rEG == SUSTAIN)
                            begin
                                rEG <= ATTACK;
                                if (wRATE_A >= 6'd62)
                                    rENV <= 10'd0;
                            end
                            if (!rSSG[1])
                                rPHASE <= 20'd0;
                        end
                        if (rEG == RELEASE)
                            rENV <= 10'h3FF;
                    end

                // inviluppo
                6'd18:
                    if (rEG_TICK && rEG == ATTACK && rENV == 10'd0)
                        rEG <= DECAY;
                6'd19:
                    if (rEG_TICK && rEG == DECAY && rENV >= wSL)
                        rEG <= SUSTAIN;
                6'd20:
                    case (rEG)
                        ATTACK:  rRATE <= wRATE_A;
                        DECAY:   rRATE <= speed({rDR, 1'b0}, rKSR);
                        SUSTAIN: rRATE <= speed({rSR, 1'b0}, rKSR);
                        default: rRATE <= speed({rRR, 2'b10}, rKSR);
                    endcase
                6'd21:
                begin
                    rINDEX  <= wSHOWN[2:0];
                    rEG_NOW <= rEG_TICK && (rEG_COUNT & wMASK) == 14'd0;
                end
                6'd22:
                    rADD <= (!rEG_NOW || rRATE < 6'd2) ? 4'd0 :
                            (rRATE < 6'd48) ? {3'd0, wEXTRA} :
                            (rRATE >= 6'd60) ? 4'd8 :
                            ((wEXTRA ? 4'd2 : 4'd1) << rRATE[3:2]);
                6'd23:
                    if (rEG == ATTACK)
                    begin
                        if (rRATE < 6'd62)
                            rENV <= rENV + wATT[9:0];
                    end
                    else if (!wSSG_ON || !rENV[9])
                        rENV <= wDEC[10] ? 10'h3FF : wDEC[9:0];

                // fase e livello
                6'd24:
                begin
                    rPHASE <= rPHASE + rINC[19:0];
                    rLEVEL <= wLEVEL[10] ? 10'h3FF : wLEVEL[9:0];
                    rQUIET <= (rENV > 10'h380);
                    if (rK == 2'd0)
                        rMOD <= (rFB == 3'd0) ? 15'sd0 : (wFSUM >>> (4'd10 - {1'b0, rFB}));
                    else
                        rMOD <= wM >>> 1;
                end
                6'd25: rINDEX_S <= rPHASE[19:10] + rMOD[9:0];
                // 26: tabella del seno
                6'd27:
                begin
                    rSUM  <= {1'b0, rSIN} + {1'b0, rLEVEL, 2'd0};
                    rNEG  <= rINDEX_S[9];
                end
                // 28: tabella delle potenze
                6'd29: rAMP <= (rQUIET || rSUM[12:8] > 5'd12) ? 13'd0
                                                              : {1'b1, rPOW, 2'd0} >> rSUM[12:8];
                6'd30: rOUT <= rNEG ? -$signed({1'b0, rAMP}) : $signed({1'b0, rAMP});

                6'd31:
                begin
                    case (rK)
                        2'd0:    rO1 <= rOUT;
                        2'd1:    rO2 <= rOUT;
                        default: rO3 <= rOUT;
                    endcase
                    if (wHEARD)
                        rMIX <= rMIX + rOUT;
                    rSWE <= 1'b1;
                    rSA  <= wOP;
                    rSD  <= {rKEY, rDIR, rEG, rENV, rPHASE};
                end
                6'd32:
                    if (rK == 2'd0)
                    begin
                        rSWE <= 1'b1;
                        rSA  <= {rCH, 2'd3};
                        rSD  <= {6'd0, rF1, rO1};
                    end

                LAST:
                begin
                    rK <= rK + 1'b1;
                    if (rK == 2'd3)
                    begin
                        rCH <= rCH + 1'b1;
                        if (rCH == 2'd2)
                        begin
                            rCH   <= 2'd0;
                            oFM   <= dac(rMIX);
                            rRUN  <= 1'b0;
                            oDONE <= 1'b1;
                        end
                    end
                end
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Un quarto di seno, in decibel: -256 * log2(sin)
    // ------------------------------------------------------------
    wire [7:0] wQUARTER = rINDEX_S[7:0] ^ {8{rINDEX_S[8]}};

    always @(posedge iCLK)
        case (wQUARTER)
            8'd0: rSIN <= 12'h859; 8'd1: rSIN <= 12'h6C3; 8'd2: rSIN <= 12'h607; 8'd3: rSIN <= 12'h58B;
            8'd4: rSIN <= 12'h52E; 8'd5: rSIN <= 12'h4E4; 8'd6: rSIN <= 12'h4A6; 8'd7: rSIN <= 12'h471;
            8'd8: rSIN <= 12'h443; 8'd9: rSIN <= 12'h41A; 8'd10: rSIN <= 12'h3F5; 8'd11: rSIN <= 12'h3D3;
            8'd12: rSIN <= 12'h3B5; 8'd13: rSIN <= 12'h398; 8'd14: rSIN <= 12'h37E; 8'd15: rSIN <= 12'h365;
            8'd16: rSIN <= 12'h34E; 8'd17: rSIN <= 12'h339; 8'd18: rSIN <= 12'h324; 8'd19: rSIN <= 12'h311;
            8'd20: rSIN <= 12'h2FF; 8'd21: rSIN <= 12'h2ED; 8'd22: rSIN <= 12'h2DC; 8'd23: rSIN <= 12'h2CD;
            8'd24: rSIN <= 12'h2BD; 8'd25: rSIN <= 12'h2AF; 8'd26: rSIN <= 12'h2A0; 8'd27: rSIN <= 12'h293;
            8'd28: rSIN <= 12'h286; 8'd29: rSIN <= 12'h279; 8'd30: rSIN <= 12'h26D; 8'd31: rSIN <= 12'h261;
            8'd32: rSIN <= 12'h256; 8'd33: rSIN <= 12'h24B; 8'd34: rSIN <= 12'h240; 8'd35: rSIN <= 12'h236;
            8'd36: rSIN <= 12'h22C; 8'd37: rSIN <= 12'h222; 8'd38: rSIN <= 12'h218; 8'd39: rSIN <= 12'h20F;
            8'd40: rSIN <= 12'h206; 8'd41: rSIN <= 12'h1FD; 8'd42: rSIN <= 12'h1F5; 8'd43: rSIN <= 12'h1EC;
            8'd44: rSIN <= 12'h1E4; 8'd45: rSIN <= 12'h1DC; 8'd46: rSIN <= 12'h1D4; 8'd47: rSIN <= 12'h1CD;
            8'd48: rSIN <= 12'h1C5; 8'd49: rSIN <= 12'h1BE; 8'd50: rSIN <= 12'h1B7; 8'd51: rSIN <= 12'h1B0;
            8'd52: rSIN <= 12'h1A9; 8'd53: rSIN <= 12'h1A2; 8'd54: rSIN <= 12'h19B; 8'd55: rSIN <= 12'h195;
            8'd56: rSIN <= 12'h18F; 8'd57: rSIN <= 12'h188; 8'd58: rSIN <= 12'h182; 8'd59: rSIN <= 12'h17C;
            8'd60: rSIN <= 12'h177; 8'd61: rSIN <= 12'h171; 8'd62: rSIN <= 12'h16B; 8'd63: rSIN <= 12'h166;
            8'd64: rSIN <= 12'h160; 8'd65: rSIN <= 12'h15B; 8'd66: rSIN <= 12'h155; 8'd67: rSIN <= 12'h150;
            8'd68: rSIN <= 12'h14B; 8'd69: rSIN <= 12'h146; 8'd70: rSIN <= 12'h141; 8'd71: rSIN <= 12'h13C;
            8'd72: rSIN <= 12'h137; 8'd73: rSIN <= 12'h133; 8'd74: rSIN <= 12'h12E; 8'd75: rSIN <= 12'h129;
            8'd76: rSIN <= 12'h125; 8'd77: rSIN <= 12'h121; 8'd78: rSIN <= 12'h11C; 8'd79: rSIN <= 12'h118;
            8'd80: rSIN <= 12'h114; 8'd81: rSIN <= 12'h10F; 8'd82: rSIN <= 12'h10B; 8'd83: rSIN <= 12'h107;
            8'd84: rSIN <= 12'h103; 8'd85: rSIN <= 12'hFF; 8'd86: rSIN <= 12'hFB; 8'd87: rSIN <= 12'hF8;
            8'd88: rSIN <= 12'hF4; 8'd89: rSIN <= 12'hF0; 8'd90: rSIN <= 12'hEC; 8'd91: rSIN <= 12'hE9;
            8'd92: rSIN <= 12'hE5; 8'd93: rSIN <= 12'hE2; 8'd94: rSIN <= 12'hDE; 8'd95: rSIN <= 12'hDB;
            8'd96: rSIN <= 12'hD7; 8'd97: rSIN <= 12'hD4; 8'd98: rSIN <= 12'hD1; 8'd99: rSIN <= 12'hCD;
            8'd100: rSIN <= 12'hCA; 8'd101: rSIN <= 12'hC7; 8'd102: rSIN <= 12'hC4; 8'd103: rSIN <= 12'hC1;
            8'd104: rSIN <= 12'hBE; 8'd105: rSIN <= 12'hBB; 8'd106: rSIN <= 12'hB8; 8'd107: rSIN <= 12'hB5;
            8'd108: rSIN <= 12'hB2; 8'd109: rSIN <= 12'hAF; 8'd110: rSIN <= 12'hAC; 8'd111: rSIN <= 12'hA9;
            8'd112: rSIN <= 12'hA7; 8'd113: rSIN <= 12'hA4; 8'd114: rSIN <= 12'hA1; 8'd115: rSIN <= 12'h9F;
            8'd116: rSIN <= 12'h9C; 8'd117: rSIN <= 12'h99; 8'd118: rSIN <= 12'h97; 8'd119: rSIN <= 12'h94;
            8'd120: rSIN <= 12'h92; 8'd121: rSIN <= 12'h8F; 8'd122: rSIN <= 12'h8D; 8'd123: rSIN <= 12'h8A;
            8'd124: rSIN <= 12'h88; 8'd125: rSIN <= 12'h86; 8'd126: rSIN <= 12'h83; 8'd127: rSIN <= 12'h81;
            8'd128: rSIN <= 12'h7F; 8'd129: rSIN <= 12'h7D; 8'd130: rSIN <= 12'h7A; 8'd131: rSIN <= 12'h78;
            8'd132: rSIN <= 12'h76; 8'd133: rSIN <= 12'h74; 8'd134: rSIN <= 12'h72; 8'd135: rSIN <= 12'h70;
            8'd136: rSIN <= 12'h6E; 8'd137: rSIN <= 12'h6C; 8'd138: rSIN <= 12'h6A; 8'd139: rSIN <= 12'h68;
            8'd140: rSIN <= 12'h66; 8'd141: rSIN <= 12'h64; 8'd142: rSIN <= 12'h62; 8'd143: rSIN <= 12'h60;
            8'd144: rSIN <= 12'h5E; 8'd145: rSIN <= 12'h5C; 8'd146: rSIN <= 12'h5B; 8'd147: rSIN <= 12'h59;
            8'd148: rSIN <= 12'h57; 8'd149: rSIN <= 12'h55; 8'd150: rSIN <= 12'h53; 8'd151: rSIN <= 12'h52;
            8'd152: rSIN <= 12'h50; 8'd153: rSIN <= 12'h4E; 8'd154: rSIN <= 12'h4D; 8'd155: rSIN <= 12'h4B;
            8'd156: rSIN <= 12'h4A; 8'd157: rSIN <= 12'h48; 8'd158: rSIN <= 12'h46; 8'd159: rSIN <= 12'h45;
            8'd160: rSIN <= 12'h43; 8'd161: rSIN <= 12'h42; 8'd162: rSIN <= 12'h40; 8'd163: rSIN <= 12'h3F;
            8'd164: rSIN <= 12'h3E; 8'd165: rSIN <= 12'h3C; 8'd166: rSIN <= 12'h3B; 8'd167: rSIN <= 12'h39;
            8'd168: rSIN <= 12'h38; 8'd169: rSIN <= 12'h37; 8'd170: rSIN <= 12'h35; 8'd171: rSIN <= 12'h34;
            8'd172: rSIN <= 12'h33; 8'd173: rSIN <= 12'h31; 8'd174: rSIN <= 12'h30; 8'd175: rSIN <= 12'h2F;
            8'd176: rSIN <= 12'h2E; 8'd177: rSIN <= 12'h2D; 8'd178: rSIN <= 12'h2B; 8'd179: rSIN <= 12'h2A;
            8'd180: rSIN <= 12'h29; 8'd181: rSIN <= 12'h28; 8'd182: rSIN <= 12'h27; 8'd183: rSIN <= 12'h26;
            8'd184: rSIN <= 12'h25; 8'd185: rSIN <= 12'h24; 8'd186: rSIN <= 12'h23; 8'd187: rSIN <= 12'h22;
            8'd188: rSIN <= 12'h21; 8'd189: rSIN <= 12'h20; 8'd190: rSIN <= 12'h1F; 8'd191: rSIN <= 12'h1E;
            8'd192: rSIN <= 12'h1D; 8'd193: rSIN <= 12'h1C; 8'd194: rSIN <= 12'h1B; 8'd195: rSIN <= 12'h1A;
            8'd196: rSIN <= 12'h19; 8'd197: rSIN <= 12'h18; 8'd198: rSIN <= 12'h17; 8'd199: rSIN <= 12'h17;
            8'd200: rSIN <= 12'h16; 8'd201: rSIN <= 12'h15; 8'd202: rSIN <= 12'h14; 8'd203: rSIN <= 12'h14;
            8'd204: rSIN <= 12'h13; 8'd205: rSIN <= 12'h12; 8'd206: rSIN <= 12'h11; 8'd207: rSIN <= 12'h11;
            8'd208: rSIN <= 12'h10; 8'd209: rSIN <= 12'hF; 8'd210: rSIN <= 12'hF; 8'd211: rSIN <= 12'hE;
            8'd212: rSIN <= 12'hD; 8'd213: rSIN <= 12'hD; 8'd214: rSIN <= 12'hC; 8'd215: rSIN <= 12'hC;
            8'd216: rSIN <= 12'hB; 8'd217: rSIN <= 12'hA; 8'd218: rSIN <= 12'hA; 8'd219: rSIN <= 12'h9;
            8'd220: rSIN <= 12'h9; 8'd221: rSIN <= 12'h8; 8'd222: rSIN <= 12'h8; 8'd223: rSIN <= 12'h7;
            8'd224: rSIN <= 12'h7; 8'd225: rSIN <= 12'h7; 8'd226: rSIN <= 12'h6; 8'd227: rSIN <= 12'h6;
            8'd228: rSIN <= 12'h5; 8'd229: rSIN <= 12'h5; 8'd230: rSIN <= 12'h5; 8'd231: rSIN <= 12'h4;
            8'd232: rSIN <= 12'h4; 8'd233: rSIN <= 12'h4; 8'd234: rSIN <= 12'h3; 8'd235: rSIN <= 12'h3;
            8'd236: rSIN <= 12'h3; 8'd237: rSIN <= 12'h2; 8'd238: rSIN <= 12'h2; 8'd239: rSIN <= 12'h2;
            8'd240: rSIN <= 12'h2; 8'd241: rSIN <= 12'h1; 8'd242: rSIN <= 12'h1; 8'd243: rSIN <= 12'h1;
            8'd244: rSIN <= 12'h1; 8'd245: rSIN <= 12'h1; 8'd246: rSIN <= 12'h1; 8'd247: rSIN <= 12'h1;
            8'd248: rSIN <= 12'h0; 8'd249: rSIN <= 12'h0; 8'd250: rSIN <= 12'h0; 8'd251: rSIN <= 12'h0;
            8'd252: rSIN <= 12'h0; 8'd253: rSIN <= 12'h0; 8'd254: rSIN <= 12'h0; 8'd255: rSIN <= 12'h0;
        endcase

    // ------------------------------------------------------------
    // Da decibel a volume: 1024 * (2^(1 - (n+1)/256) - 1)
    // ------------------------------------------------------------
    always @(posedge iCLK)
        case (rSUM[7:0])
            8'd0: rPOW <= 10'h3FA; 8'd1: rPOW <= 10'h3F5; 8'd2: rPOW <= 10'h3EF; 8'd3: rPOW <= 10'h3EA;
            8'd4: rPOW <= 10'h3E4; 8'd5: rPOW <= 10'h3DF; 8'd6: rPOW <= 10'h3DA; 8'd7: rPOW <= 10'h3D4;
            8'd8: rPOW <= 10'h3CF; 8'd9: rPOW <= 10'h3C9; 8'd10: rPOW <= 10'h3C4; 8'd11: rPOW <= 10'h3BF;
            8'd12: rPOW <= 10'h3B9; 8'd13: rPOW <= 10'h3B4; 8'd14: rPOW <= 10'h3AE; 8'd15: rPOW <= 10'h3A9;
            8'd16: rPOW <= 10'h3A4; 8'd17: rPOW <= 10'h39F; 8'd18: rPOW <= 10'h399; 8'd19: rPOW <= 10'h394;
            8'd20: rPOW <= 10'h38F; 8'd21: rPOW <= 10'h38A; 8'd22: rPOW <= 10'h384; 8'd23: rPOW <= 10'h37F;
            8'd24: rPOW <= 10'h37A; 8'd25: rPOW <= 10'h375; 8'd26: rPOW <= 10'h370; 8'd27: rPOW <= 10'h36A;
            8'd28: rPOW <= 10'h365; 8'd29: rPOW <= 10'h360; 8'd30: rPOW <= 10'h35B; 8'd31: rPOW <= 10'h356;
            8'd32: rPOW <= 10'h351; 8'd33: rPOW <= 10'h34C; 8'd34: rPOW <= 10'h347; 8'd35: rPOW <= 10'h342;
            8'd36: rPOW <= 10'h33D; 8'd37: rPOW <= 10'h338; 8'd38: rPOW <= 10'h333; 8'd39: rPOW <= 10'h32E;
            8'd40: rPOW <= 10'h329; 8'd41: rPOW <= 10'h324; 8'd42: rPOW <= 10'h31F; 8'd43: rPOW <= 10'h31A;
            8'd44: rPOW <= 10'h315; 8'd45: rPOW <= 10'h310; 8'd46: rPOW <= 10'h30B; 8'd47: rPOW <= 10'h306;
            8'd48: rPOW <= 10'h302; 8'd49: rPOW <= 10'h2FD; 8'd50: rPOW <= 10'h2F8; 8'd51: rPOW <= 10'h2F3;
            8'd52: rPOW <= 10'h2EE; 8'd53: rPOW <= 10'h2E9; 8'd54: rPOW <= 10'h2E5; 8'd55: rPOW <= 10'h2E0;
            8'd56: rPOW <= 10'h2DB; 8'd57: rPOW <= 10'h2D6; 8'd58: rPOW <= 10'h2D2; 8'd59: rPOW <= 10'h2CD;
            8'd60: rPOW <= 10'h2C8; 8'd61: rPOW <= 10'h2C4; 8'd62: rPOW <= 10'h2BF; 8'd63: rPOW <= 10'h2BA;
            8'd64: rPOW <= 10'h2B5; 8'd65: rPOW <= 10'h2B1; 8'd66: rPOW <= 10'h2AC; 8'd67: rPOW <= 10'h2A8;
            8'd68: rPOW <= 10'h2A3; 8'd69: rPOW <= 10'h29E; 8'd70: rPOW <= 10'h29A; 8'd71: rPOW <= 10'h295;
            8'd72: rPOW <= 10'h291; 8'd73: rPOW <= 10'h28C; 8'd74: rPOW <= 10'h288; 8'd75: rPOW <= 10'h283;
            8'd76: rPOW <= 10'h27F; 8'd77: rPOW <= 10'h27A; 8'd78: rPOW <= 10'h276; 8'd79: rPOW <= 10'h271;
            8'd80: rPOW <= 10'h26D; 8'd81: rPOW <= 10'h268; 8'd82: rPOW <= 10'h264; 8'd83: rPOW <= 10'h25F;
            8'd84: rPOW <= 10'h25B; 8'd85: rPOW <= 10'h257; 8'd86: rPOW <= 10'h252; 8'd87: rPOW <= 10'h24E;
            8'd88: rPOW <= 10'h249; 8'd89: rPOW <= 10'h245; 8'd90: rPOW <= 10'h241; 8'd91: rPOW <= 10'h23C;
            8'd92: rPOW <= 10'h238; 8'd93: rPOW <= 10'h234; 8'd94: rPOW <= 10'h230; 8'd95: rPOW <= 10'h22B;
            8'd96: rPOW <= 10'h227; 8'd97: rPOW <= 10'h223; 8'd98: rPOW <= 10'h21E; 8'd99: rPOW <= 10'h21A;
            8'd100: rPOW <= 10'h216; 8'd101: rPOW <= 10'h212; 8'd102: rPOW <= 10'h20E; 8'd103: rPOW <= 10'h209;
            8'd104: rPOW <= 10'h205; 8'd105: rPOW <= 10'h201; 8'd106: rPOW <= 10'h1FD; 8'd107: rPOW <= 10'h1F9;
            8'd108: rPOW <= 10'h1F5; 8'd109: rPOW <= 10'h1F0; 8'd110: rPOW <= 10'h1EC; 8'd111: rPOW <= 10'h1E8;
            8'd112: rPOW <= 10'h1E4; 8'd113: rPOW <= 10'h1E0; 8'd114: rPOW <= 10'h1DC; 8'd115: rPOW <= 10'h1D8;
            8'd116: rPOW <= 10'h1D4; 8'd117: rPOW <= 10'h1D0; 8'd118: rPOW <= 10'h1CC; 8'd119: rPOW <= 10'h1C8;
            8'd120: rPOW <= 10'h1C4; 8'd121: rPOW <= 10'h1C0; 8'd122: rPOW <= 10'h1BC; 8'd123: rPOW <= 10'h1B8;
            8'd124: rPOW <= 10'h1B4; 8'd125: rPOW <= 10'h1B0; 8'd126: rPOW <= 10'h1AC; 8'd127: rPOW <= 10'h1A8;
            8'd128: rPOW <= 10'h1A4; 8'd129: rPOW <= 10'h1A0; 8'd130: rPOW <= 10'h19C; 8'd131: rPOW <= 10'h199;
            8'd132: rPOW <= 10'h195; 8'd133: rPOW <= 10'h191; 8'd134: rPOW <= 10'h18D; 8'd135: rPOW <= 10'h189;
            8'd136: rPOW <= 10'h185; 8'd137: rPOW <= 10'h181; 8'd138: rPOW <= 10'h17E; 8'd139: rPOW <= 10'h17A;
            8'd140: rPOW <= 10'h176; 8'd141: rPOW <= 10'h172; 8'd142: rPOW <= 10'h16F; 8'd143: rPOW <= 10'h16B;
            8'd144: rPOW <= 10'h167; 8'd145: rPOW <= 10'h163; 8'd146: rPOW <= 10'h160; 8'd147: rPOW <= 10'h15C;
            8'd148: rPOW <= 10'h158; 8'd149: rPOW <= 10'h154; 8'd150: rPOW <= 10'h151; 8'd151: rPOW <= 10'h14D;
            8'd152: rPOW <= 10'h149; 8'd153: rPOW <= 10'h146; 8'd154: rPOW <= 10'h142; 8'd155: rPOW <= 10'h13E;
            8'd156: rPOW <= 10'h13B; 8'd157: rPOW <= 10'h137; 8'd158: rPOW <= 10'h134; 8'd159: rPOW <= 10'h130;
            8'd160: rPOW <= 10'h12C; 8'd161: rPOW <= 10'h129; 8'd162: rPOW <= 10'h125; 8'd163: rPOW <= 10'h122;
            8'd164: rPOW <= 10'h11E; 8'd165: rPOW <= 10'h11B; 8'd166: rPOW <= 10'h117; 8'd167: rPOW <= 10'h114;
            8'd168: rPOW <= 10'h110; 8'd169: rPOW <= 10'h10C; 8'd170: rPOW <= 10'h109; 8'd171: rPOW <= 10'h106;
            8'd172: rPOW <= 10'h102; 8'd173: rPOW <= 10'hFF; 8'd174: rPOW <= 10'hFB; 8'd175: rPOW <= 10'hF8;
            8'd176: rPOW <= 10'hF4; 8'd177: rPOW <= 10'hF1; 8'd178: rPOW <= 10'hED; 8'd179: rPOW <= 10'hEA;
            8'd180: rPOW <= 10'hE7; 8'd181: rPOW <= 10'hE3; 8'd182: rPOW <= 10'hE0; 8'd183: rPOW <= 10'hDC;
            8'd184: rPOW <= 10'hD9; 8'd185: rPOW <= 10'hD6; 8'd186: rPOW <= 10'hD2; 8'd187: rPOW <= 10'hCF;
            8'd188: rPOW <= 10'hCC; 8'd189: rPOW <= 10'hC8; 8'd190: rPOW <= 10'hC5; 8'd191: rPOW <= 10'hC2;
            8'd192: rPOW <= 10'hBE; 8'd193: rPOW <= 10'hBB; 8'd194: rPOW <= 10'hB8; 8'd195: rPOW <= 10'hB5;
            8'd196: rPOW <= 10'hB1; 8'd197: rPOW <= 10'hAE; 8'd198: rPOW <= 10'hAB; 8'd199: rPOW <= 10'hA8;
            8'd200: rPOW <= 10'hA4; 8'd201: rPOW <= 10'hA1; 8'd202: rPOW <= 10'h9E; 8'd203: rPOW <= 10'h9B;
            8'd204: rPOW <= 10'h98; 8'd205: rPOW <= 10'h94; 8'd206: rPOW <= 10'h91; 8'd207: rPOW <= 10'h8E;
            8'd208: rPOW <= 10'h8B; 8'd209: rPOW <= 10'h88; 8'd210: rPOW <= 10'h85; 8'd211: rPOW <= 10'h82;
            8'd212: rPOW <= 10'h7E; 8'd213: rPOW <= 10'h7B; 8'd214: rPOW <= 10'h78; 8'd215: rPOW <= 10'h75;
            8'd216: rPOW <= 10'h72; 8'd217: rPOW <= 10'h6F; 8'd218: rPOW <= 10'h6C; 8'd219: rPOW <= 10'h69;
            8'd220: rPOW <= 10'h66; 8'd221: rPOW <= 10'h63; 8'd222: rPOW <= 10'h60; 8'd223: rPOW <= 10'h5D;
            8'd224: rPOW <= 10'h5A; 8'd225: rPOW <= 10'h57; 8'd226: rPOW <= 10'h54; 8'd227: rPOW <= 10'h51;
            8'd228: rPOW <= 10'h4E; 8'd229: rPOW <= 10'h4B; 8'd230: rPOW <= 10'h48; 8'd231: rPOW <= 10'h45;
            8'd232: rPOW <= 10'h42; 8'd233: rPOW <= 10'h3F; 8'd234: rPOW <= 10'h3C; 8'd235: rPOW <= 10'h39;
            8'd236: rPOW <= 10'h36; 8'd237: rPOW <= 10'h33; 8'd238: rPOW <= 10'h30; 8'd239: rPOW <= 10'h2D;
            8'd240: rPOW <= 10'h2A; 8'd241: rPOW <= 10'h28; 8'd242: rPOW <= 10'h25; 8'd243: rPOW <= 10'h22;
            8'd244: rPOW <= 10'h1F; 8'd245: rPOW <= 10'h1C; 8'd246: rPOW <= 10'h19; 8'd247: rPOW <= 10'h16;
            8'd248: rPOW <= 10'h14; 8'd249: rPOW <= 10'h11; 8'd250: rPOW <= 10'hE; 8'd251: rPOW <= 10'hB;
            8'd252: rPOW <= 10'h8; 8'd253: rPOW <= 10'h6; 8'd254: rPOW <= 10'h3; 8'd255: rPOW <= 10'h0;
        endcase

endmodule
