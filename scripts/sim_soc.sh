#!/usr/bin/env bash
# Compile and run the board-level smoke test with XSim.
#
# Requires a generated MicroBlaze V simulation netlist, i.e. run
#   ./scripts/build.sh synth
# at least once after a clean checkout.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(dirname "$here")"
VIVADO_BIN="${VIVADO_BIN:-$(dirname "$(command -v vivado)")}"

src="$root/RevisionControl/Sources"
simdir="$root/.xsim_soc"
rm -rf "$simdir"
mkdir -p "$simdir"

ip_netlist="$root/Top.gen/sources_1/ip/microblaze_v_0/microblaze_v_0_sim_netlist.v"
if [[ ! -f "$ip_netlist" ]]; then
  printf 'error: %s is missing.\nRun ./scripts/build.sh synth first.\n' "$ip_netlist" >&2
  exit 1
fi

# Verilog-2001 sources (compiled without -sv so identifiers such as "do" are
# not treated as SystemVerilog keywords).
vsrcs=(
  "$src/RTL/timescale.v"
  "$src/RTL/vga_defines.v"
  "$src/RTL/generic_dpram.v"
  "$src/RTL/generic_spram.v"
  "$src/RTL/vga_enh_top.v"
  "$src/RTL/vga_tgen.v"
  "$src/RTL/vga_vtim.v"
  "$src/RTL/vga_clkgen.v"
  "$src/RTL/vga_pgen.v"
  "$src/RTL/vga_colproc.v"
  "$src/RTL/vga_curproc.v"
  "$src/RTL/vga_cur_cregs.v"
  "$src/RTL/vga_csm_pb.v"
  "$src/RTL/vga_fifo.v"
  "$src/RTL/vga_fifo_dc.v"
  "$src/RTL/vga_wb_master.v"
  "$src/RTL/vga_wb_slave.v"
  "$src/RTL/arbiter.v"
  "$src/RTL/priority_encoder.v"
  "$src/RTL/wb_arbiter_3.v"
  "$src/RTL/wb_ram.v"
  "$src/RTL/stream_laplacian_top.v"
  "$src/RTL/webcam_replay_source.v"
  "$src/RTL/wb_vga_top.v"
  "$ip_netlist"
  "${XILINX_VIVADO:-/home/toshi/vivado/2025.2/Vivado}/data/verilog/src/glbl.v"
)

sv_srcs=(
  "$src/RTL/SOC_top.sv"
  "$src/RTL/axi4_lite_instr_slave.v"
  "$src/Simulation/tb_soc.sv"
)

cd "$simdir"
cp "$src"/Data/*.mem "$simdir"/
cp "$src"/Data/*.hex "$simdir"/

"$VIVADO_BIN/xvlog" -i "$src/RTL" --work work --log xvlog.log "${vsrcs[@]}"
"$VIVADO_BIN/xvlog" -sv -i "$src/RTL" --work work --log xvlog_sv.log "${sv_srcs[@]}"

"$VIVADO_BIN/xelab" -L unisims_ver -L unimacro_ver -L secureip --nolog \
  --snapshot tb_soc_snap work.tb_soc work.glbl

"$VIVADO_BIN/xsim" tb_soc_snap -R --nolog
