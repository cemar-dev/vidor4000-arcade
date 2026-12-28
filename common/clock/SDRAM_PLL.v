/*
 * PLL di sistema per i giochi che usano la SDRAM: da 48 MHz a
 * 24 MHz (core), 72 MHz (controller) e 72 MHz in opposizione di fase
 * (piedino di clock della SDRAM).
 */
module SDRAM_PLL
(
    input  iCLK,
    output oCLK24,
    output oCLK72,
    output oCLK_SDRAM,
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
        .clk1_multiply_by       (3),
        .clk1_divide_by         (2),
        .clk1_duty_cycle        (50),
        .clk1_phase_shift       ("0"),
        .clk2_multiply_by       (3),
        .clk2_divide_by         (2),
        .clk2_duty_cycle        (50),
        .clk2_phase_shift       ("6944"),
        .port_inclk0            ("PORT_USED"),
        .port_clk0              ("PORT_USED"),
        .port_clk1              ("PORT_USED"),
        .port_clk2              ("PORT_USED"),
        .port_locked            ("PORT_USED"),
        .width_clock            (5)
    ) altpll_component (
        .inclk  ({1'b0, iCLK}),
        .clk    (wCLK),
        .locked (oLOCKED)
    );

    assign oCLK24     = wCLK[0];
    assign oCLK72     = wCLK[1];
    assign oCLK_SDRAM = wCLK[2];

endmodule
