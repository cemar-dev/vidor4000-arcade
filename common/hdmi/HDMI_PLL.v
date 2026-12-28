/*
 * PLL video: da 48 MHz a 40 MHz (pixel) e 200 MHz (5 x pixel),
 * per 800x600 a 60 Hz
 */
module HDMI_PLL
(
    input  iCLK,
    output oCLK_PIXEL,
    output oCLK_BIT,
    output oLOCKED
);

    wire [4:0] wCLK;

    altpll #(
        .intended_device_family ("Cyclone 10 LP"),
        .lpm_type               ("altpll"),
        .operation_mode         ("NORMAL"),
        .compensate_clock       ("CLK0"),
        .inclk0_input_frequency (20833),
        .clk0_multiply_by       (5),
        .clk0_divide_by         (6),
        .clk0_duty_cycle        (50),
        .clk0_phase_shift       ("0"),
        .clk1_multiply_by       (25),
        .clk1_divide_by         (6),
        .clk1_duty_cycle        (50),
        .clk1_phase_shift       ("0"),
        .port_inclk0            ("PORT_USED"),
        .port_clk0              ("PORT_USED"),
        .port_clk1              ("PORT_USED"),
        .port_locked            ("PORT_USED"),
        .width_clock            (5)
    ) altpll_component (
        .inclk  ({1'b0, iCLK}),
        .clk    (wCLK),
        .locked (oLOCKED)
    );

    assign oCLK_PIXEL = wCLK[0];
    assign oCLK_BIT   = wCLK[1];

endmodule
