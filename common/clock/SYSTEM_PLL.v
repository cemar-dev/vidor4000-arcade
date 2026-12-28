/*
 * PLL di sistema: da 48 MHz a 24 MHz, il clock del core.
 * oLOCKED va a 1 quando il clock e' stabile.
 */
module SYSTEM_PLL
(
    input  iCLK,
    output oCLK,
    output oLOCKED
);

    wire [4:0] wCLK;

    altpll #(
        .intended_device_family ("Cyclone 10 LP"),
        .lpm_type               ("altpll"),
        .operation_mode         ("NORMAL"),
        .compensate_clock       ("CLK0"),
        .inclk0_input_frequency (20833),
        .clk0_multiply_by       (1),
        .clk0_divide_by         (2),
        .clk0_duty_cycle        (50),
        .clk0_phase_shift       ("0"),
        .port_inclk0            ("PORT_USED"),
        .port_clk0              ("PORT_USED"),
        .port_locked            ("PORT_USED"),
        .width_clock            (5)
    ) altpll_component (
        .inclk  ({1'b0, iCLK}),
        .clk    (wCLK),
        .locked (oLOCKED)
    );

    assign oCLK = wCLK[0];

endmodule
