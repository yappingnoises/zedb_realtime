# ----------------------------------------------------------------------------
# Zedboard (Zynq-7020, xc7z020clg484-1) board constraints.
# Pin names follow the Digilent Zedboard Master XDC.
#
# Board resources used by SOC_top:
#   clk   : 100 MHz GCLK           (Y9,  bank 13, 3.3 V)
#   rst   : BTNC push button       (P16, bank 34, 1.8 V VADJ)  active-high
#   start : SW0 slide switch       (F22, bank 35, 1.8 V VADJ)
#   done  : LD0 user LED           (T22, bank 33, 3.3 V)
#   VGA   : 4:4:4 resistor DAC on PL pins (bank 33, 3.3 V).
#           NOTE: the physical connector/wiring is still TBD - the pin list
#           below only has to be revisited once the lab setup is known.
#
# NOTE: the Zedboard USB-UART bridge is wired to the Zynq PS (MIO), not to the
# PL, so uart_txd/uart_rxd cannot reach it. They are mapped to Pmod JA1/JA2 to
# keep the ports constrained (bank 13, 3.3 V) pending a future PS/PL UART link.
# ----------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Clock
# ---------------------------------------------------------------------------
set_property PACKAGE_PIN Y9 [get_ports clk]
set_property IOSTANDARD LVCMOS33 [get_ports clk]
create_clock -name sys_clk -period 10.000 [get_ports clk]

# ---------------------------------------------------------------------------
# Reset / start / done
# ---------------------------------------------------------------------------
set_property PACKAGE_PIN P16 [get_ports rst]
set_property IOSTANDARD LVCMOS18 [get_ports rst]
set_false_path -from [get_ports rst]

set_property PACKAGE_PIN F22 [get_ports start]
set_property IOSTANDARD LVCMOS18 [get_ports start]
set_input_delay -clock sys_clk 0 [get_ports start]

set_property PACKAGE_PIN T22 [get_ports done]
set_property IOSTANDARD LVCMOS33 [get_ports done]
set_property DRIVE 8 [get_ports done]
set_property SLEW SLOW [get_ports done]
set_false_path -to [get_ports done]

# ---------------------------------------------------------------------------
# UART (not on the on-board USB bridge; routed to Pmod JA)
# ---------------------------------------------------------------------------
set_property PACKAGE_PIN Y11 [get_ports uart_txd]
set_property IOSTANDARD LVCMOS33 [get_ports uart_txd]
set_property PACKAGE_PIN AA11 [get_ports uart_rxd]
set_property IOSTANDARD LVCMOS33 [get_ports uart_rxd]

# ---------------------------------------------------------------------------
# VGA - Bank 33 (fixed 3.3 V)
# ---------------------------------------------------------------------------
set_property PACKAGE_PIN AA19 [get_ports vga_hsync]
set_property IOSTANDARD LVCMOS33 [get_ports vga_hsync]
set_property PACKAGE_PIN Y19 [get_ports vga_vsync]
set_property IOSTANDARD LVCMOS33 [get_ports vga_vsync]

set_property IOSTANDARD LVCMOS33 [get_ports {vga_red[*] vga_green[*] vga_blue[*]}]
set_property PACKAGE_PIN V20  [get_ports vga_red[0]]
set_property PACKAGE_PIN U20  [get_ports vga_red[1]]
set_property PACKAGE_PIN V19  [get_ports vga_red[2]]
set_property PACKAGE_PIN V18  [get_ports vga_red[3]]
set_property PACKAGE_PIN AB22 [get_ports vga_green[0]]
set_property PACKAGE_PIN AA22 [get_ports vga_green[1]]
set_property PACKAGE_PIN AB21 [get_ports vga_green[2]]
set_property PACKAGE_PIN AA21 [get_ports vga_green[3]]
set_property PACKAGE_PIN Y21  [get_ports vga_blue[0]]
set_property PACKAGE_PIN Y20  [get_ports vga_blue[1]]
set_property PACKAGE_PIN AB20 [get_ports vga_blue[2]]
set_property PACKAGE_PIN AB19 [get_ports vga_blue[3]]

# The VGA core crosses between sys_clk and the MMCM pixel domain through its
# asynchronous FIFO. Do not time those CDC paths as synchronous transfers.
set_clock_groups -asynchronous \
    -group [get_clocks sys_clk] \
    -group [get_clocks -of_objects [get_pins u_vga_bufg/O]]

# ---------------------------------------------------------------------------
# Configuration bank
# ---------------------------------------------------------------------------
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
