# ============================================================
# Vidor 4000 - Arcade
# Clock di ingresso: 48 MHz dal SAM D21
# ============================================================

set_time_format -unit ns -decimal_places 3

create_clock -name iCLK -period 20.833 [get_ports {iCLK}]
derive_pll_clocks
derive_clock_uncertainty

# Segnali lenti, senza requisiti di timing
set_false_path -to   [get_ports {bMKR_D[*]}]
set_false_path -from [get_ports {bMKR_D[*]}]

# Il video ha un PLL suo: i passaggi con la CPU sono risincronizzati
# o usano memorie a doppio clock
set_clock_groups -asynchronous \
    -group [get_clocks {PLL_inst|*}] \
    -group [get_clocks {HDMI_PLL_inst|*}]

# Uscite TMDS: generate dai registri DDR con il clock video
set_false_path -to [get_ports {oHDMI_TX* oHDMI_CLK*}]
