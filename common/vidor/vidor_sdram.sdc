# ============================================================
# Vidor 4000 - SDRAM (solo per i giochi che la usano, dopo vidor_s.sdc)
# AS4C4M16SA-7: tAC 6.0 ns, tOH 2.5 ns, tIS 2.0 ns, tIH 1.0 ns
# ============================================================

create_generated_clock -name oSDRAM_CLK \
    -source [get_pins {PLL_inst|altpll_component|auto_generated|pll1|clk[2]}] \
    [get_ports {oSDRAM_CLK}]

derive_clock_uncertainty

set wSDRAM_OUT [get_ports {oSDRAM_ADDR[*] oSDRAM_BA[*] oSDRAM_CASn oSDRAM_CKE oSDRAM_CSn oSDRAM_DQM[*] oSDRAM_RASn oSDRAM_WEn bSDRAM_DQ[*]}]

set_output_delay -clock oSDRAM_CLK -max  2.0 $wSDRAM_OUT
set_output_delay -clock oSDRAM_CLK -min -1.0 $wSDRAM_OUT

set_input_delay -clock oSDRAM_CLK -max 6.0 [get_ports {bSDRAM_DQ[*]}]
set_input_delay -clock oSDRAM_CLK -min 2.5 [get_ports {bSDRAM_DQ[*]}]
