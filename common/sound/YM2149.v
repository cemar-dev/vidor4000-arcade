/*
 * Generatore di suoni Yamaha YM2149 (compatibile AY-3-8910): tre voci,
 * rumore, inviluppo a 32 passi. Le tre uscite sono sommate.
 */
module YM2149
(
    input              iCLK,
    input              iRESET,
    input              iTICK,       // clock del chip / 8
    input              iMUTE,       // ferma il suono

    input              iWR_ADDR,    // sceglie il registro
    input              iWR_DATA,
    input      [7:0]   iDATA,
    output reg [7:0]   oDATA,
    input      [7:0]   iPORT_A,
    input      [7:0]   iPORT_B,

    output reg [15:0]  oAUDIO,      // con segno
    output reg         oTOGGLE      // cambia a ogni nuovo campione
);

    reg [3:0]  rREG;
    reg [11:0] rTP0, rTP1, rTP2;
    reg [4:0]  rNP;
    reg [7:0]  rMIX;
    reg [4:0]  rV0, rV1, rV2;
    reg [15:0] rEP;
    reg [3:0]  rSHAPE;
    reg [7:0]  rPA, rPB;
    reg        rENV_START;

    always @(posedge iCLK)
    begin
        rENV_START <= 1'b0;

        if (iRESET)
        begin
            rREG   <= 4'd0;
            {rTP0, rTP1, rTP2} <= 36'd0;
            rNP    <= 5'd0;
            rMIX   <= 8'd0;         // porte in ingresso, come nel chip vero
            {rV0, rV1, rV2} <= 15'd0;
            rEP    <= 16'd0;
            rSHAPE <= 4'd0;
            rPA    <= 8'd0;
            rPB    <= 8'd0;
        end
        else
        begin
            if (iWR_ADDR)
                rREG <= iDATA[3:0];

            if (iWR_DATA)
                case (rREG)
                    4'd0:  rTP0[7:0]  <= iDATA;
                    4'd1:  rTP0[11:8] <= iDATA[3:0];
                    4'd2:  rTP1[7:0]  <= iDATA;
                    4'd3:  rTP1[11:8] <= iDATA[3:0];
                    4'd4:  rTP2[7:0]  <= iDATA;
                    4'd5:  rTP2[11:8] <= iDATA[3:0];
                    4'd6:  rNP        <= iDATA[4:0];
                    4'd7:  rMIX       <= iDATA;
                    4'd8:  rV0        <= iDATA[4:0];
                    4'd9:  rV1        <= iDATA[4:0];
                    4'd10: rV2        <= iDATA[4:0];
                    4'd11: rEP[7:0]   <= iDATA;
                    4'd12: rEP[15:8]  <= iDATA;
                    4'd13: begin rSHAPE <= iDATA[3:0]; rENV_START <= 1'b1; end
                    4'd14: rPA        <= iDATA;
                    default: rPB      <= iDATA;
                endcase
        end
    end

    always @(posedge iCLK)
        case (rREG)
            4'd0:  oDATA <= rTP0[7:0];
            4'd1:  oDATA <= {4'd0, rTP0[11:8]};
            4'd2:  oDATA <= rTP1[7:0];
            4'd3:  oDATA <= {4'd0, rTP1[11:8]};
            4'd4:  oDATA <= rTP2[7:0];
            4'd5:  oDATA <= {4'd0, rTP2[11:8]};
            4'd6:  oDATA <= {3'd0, rNP};
            4'd7:  oDATA <= rMIX;
            4'd8:  oDATA <= {3'd0, rV0};
            4'd9:  oDATA <= {3'd0, rV1};
            4'd10: oDATA <= {3'd0, rV2};
            4'd11: oDATA <= rEP[7:0];
            4'd12: oDATA <= rEP[15:8];
            4'd13: oDATA <= {4'd0, rSHAPE};
            // si leggono i piedini: qui li pilota solo la scheda
            4'd14: oDATA <= iPORT_A;
            default: oDATA <= iPORT_B;
        endcase

    // ------------------------------------------------------------
    // Toni, rumore e inviluppo
    // ------------------------------------------------------------
    reg [11:0] rCT0, rCT1, rCT2;
    reg        rT0, rT1, rT2;
    reg [5:0]  rCN;
    reg [16:0] rNOISE;
    reg [15:0] rCE;
    reg [4:0]  rSTEP;
    reg        rATTACK, rHOLDING;

    wire wRUN = iTICK && !iMUTE;
    // periodo 0 = periodo 1
    wire wT0_END = {1'b0, rCT0} + 13'd1 >= {1'b0, rTP0};
    wire wT1_END = {1'b0, rCT1} + 13'd1 >= {1'b0, rTP1};
    wire wT2_END = {1'b0, rCT2} + 13'd1 >= {1'b0, rTP2};
    // il rumore va a meta' velocita'
    wire wN_END  = {1'b0, rCN} + 7'd1 >= {1'b0, rNP, 1'b0} && (rNP != 5'd0 || rCN[0]);
    wire wE_END  = {1'b0, rCE} + 17'd1 >= {1'b0, rEP};

    always @(posedge iCLK)
    begin
        if (iRESET)
        begin
            {rCT0, rCT1, rCT2} <= 36'd0;
            {rT0, rT1, rT2}    <= 3'd0;
            rCN      <= 6'd0;
            rNOISE   <= 17'd1;
            rCE      <= 16'd0;
            rSTEP    <= 5'd0;
            rATTACK  <= 1'b0;
            rHOLDING <= 1'b1;
        end
        else
        begin
            if (wRUN)
            begin
                rCT0 <= wT0_END ? 12'd0 : rCT0 + 1'b1;
                rCT1 <= wT1_END ? 12'd0 : rCT1 + 1'b1;
                rCT2 <= wT2_END ? 12'd0 : rCT2 + 1'b1;
                if (wT0_END) rT0 <= ~rT0;
                if (wT1_END) rT1 <= ~rT1;
                if (wT2_END) rT2 <= ~rT2;

                rCN <= wN_END ? 6'd0 : rCN + 1'b1;
                if (wN_END)
                    rNOISE <= {rNOISE[0] ^ rNOISE[3], rNOISE[16:1]};

                rCE <= wE_END ? 16'd0 : rCE + 1'b1;
                if (wE_END && !rHOLDING)
                begin
                    rSTEP <= rSTEP + 1'b1;

                    if (rSTEP == 5'd31)
                    begin
                        if (!rSHAPE[3])             // una volta sola, poi zero
                        begin
                            rHOLDING <= 1'b1;
                            rATTACK  <= 1'b0;
                            rSTEP    <= 5'd31;
                        end
                        else if (rSHAPE[0])         // si ferma sull'ultimo valore
                        begin
                            rHOLDING <= 1'b1;
                            rSTEP    <= 5'd31;
                            rATTACK  <= rATTACK ^ rSHAPE[1];
                        end
                        else                        // si ripete, anche alternato
                            rATTACK <= rATTACK ^ rSHAPE[1];
                    end
                end
            end

            if (rENV_START)
            begin
                rCE      <= 16'd0;
                rSTEP    <= 5'd0;
                rATTACK  <= rSHAPE[2];
                rHOLDING <= 1'b0;
            end
        end
    end

    wire [4:0] wENV = rATTACK ? rSTEP : ~rSTEP;

    // ------------------------------------------------------------
    // Volume: 1,5 dB per passo, massimo 10900
    // ------------------------------------------------------------
    function [13:0] level(input [4:0] v);
        case (v)
            5'd0:  level = 14'd0;     5'd1:  level = 14'd61;
            5'd2:  level = 14'd73;    5'd3:  level = 14'd87;
            5'd4:  level = 14'd103;   5'd5:  level = 14'd122;
            5'd6:  level = 14'd145;   5'd7:  level = 14'd173;
            5'd8:  level = 14'd205;   5'd9:  level = 14'd244;
            5'd10: level = 14'd290;   5'd11: level = 14'd345;
            5'd12: level = 14'd410;   5'd13: level = 14'd487;
            5'd14: level = 14'd579;   5'd15: level = 14'd688;
            5'd16: level = 14'd817;   5'd17: level = 14'd971;
            5'd18: level = 14'd1154;  5'd19: level = 14'd1372;
            5'd20: level = 14'd1631;  5'd21: level = 14'd1938;
            5'd22: level = 14'd2304;  5'd23: level = 14'd2738;
            5'd24: level = 14'd3254;  5'd25: level = 14'd3868;
            5'd26: level = 14'd4597;  5'd27: level = 14'd5463;
            5'd28: level = 14'd6493;  5'd29: level = 14'd7717;
            5'd30: level = 14'd9171;  default: level = 14'd10900;
        endcase
    endfunction

    // volume fisso a 4 bit = passi dispari dell'inviluppo
    function [4:0] volume(input [4:0] v, input [4:0] e);
        volume = v[4] ? e : (v[3:0] == 4'd0) ? 5'd0 : {v[3:0], 1'b1};
    endfunction

    wire wON0 = (rT0 | rMIX[0]) & (rNOISE[0] | rMIX[3]);
    wire wON1 = (rT1 | rMIX[1]) & (rNOISE[0] | rMIX[4]);
    wire wON2 = (rT2 | rMIX[2]) & (rNOISE[0] | rMIX[5]);

    // ------------------------------------------------------------
    // Uscita: somma, filtro passa basso, poi si toglie la continua
    // ------------------------------------------------------------
    reg  [13:0] rL0, rL1, rL2;
    reg  [15:0] rSUM;
    reg  [19:0] rLOW;               // 16 bit + 4 decimali
    reg  [27:0] rMEAN;              // 16 bit + 12 decimali
    reg  [4:0]  rPIPE;

    wire signed [16:0] wOUT = $signed({1'b0, rLOW[19:4]}) - $signed({1'b0, rMEAN[27:12]});

    always @(posedge iCLK)
    begin
        rPIPE <= {rPIPE[3:0], iTICK};

        rL0  <= (wON0 && !iMUTE) ? level(volume(rV0, wENV)) : 14'd0;
        rL1  <= (wON1 && !iMUTE) ? level(volume(rV1, wENV)) : 14'd0;
        rL2  <= (wON2 && !iMUTE) ? level(volume(rV2, wENV)) : 14'd0;
        rSUM <= {2'd0, rL0} + {2'd0, rL1} + {2'd0, rL2};

        if (iRESET)
        begin
            rLOW    <= 20'd0;
            rMEAN   <= 28'd0;
            oAUDIO  <= 16'd0;
            oTOGGLE <= 1'b0;
        end
        else
        begin
            if (rPIPE[2])
            begin
                rLOW  <= rLOW - (rLOW >> 2) + {2'd0, rSUM, 2'd0};
                rMEAN <= rMEAN - (rMEAN >> 12) + {12'd0, rLOW[19:4]};
            end

            if (rPIPE[3])
                oAUDIO <= (wOUT > 17'sd32767)  ? 16'h7FFF :
                          (wOUT < -17'sd32768) ? 16'h8000 : wOUT[15:0];

            if (rPIPE[4])
                oTOGGLE <= ~oTOGGLE;
        end
    end

endmodule
