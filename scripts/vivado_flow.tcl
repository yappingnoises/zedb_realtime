# -----------------------------------------------------------------------------
# vivado_flow.tcl - recreate (if needed) and build the Zedboard SOC.
#
# Usage (from the repository root):
#   vivado -mode batch -source scripts/vivado_flow.tcl -tclargs synth
#   vivado -mode batch -source scripts/vivado_flow.tcl -tclargs impl
#
# The project itself is not version controlled. When Top.xpr is missing it is
# recreated from RevisionControl/Scripts/build.tcl, which imports the RTL,
# constraints, data files, and the MicroBlaze V IP from RevisionControl/Sources.
#
# Outputs (all under build/, which is git-ignored):
#   build/SOC_top.bit
#   build/reports/{synth,impl}_{timing,drc,power,utilization}.rpt
# -----------------------------------------------------------------------------

set script_dir [file dirname [file normalize [info script]]]
set repo_dir   [file dirname $script_dir]
cd $repo_dir

if {[llength $argv] > 0} {
    set mode [lindex $argv 0]
} else {
    set mode synth
}
if {$mode ni {synth impl}} {
    error "Usage: vivado -mode batch -source scripts/vivado_flow.tcl -tclargs synth|impl"
}

set jobs 2
if {[info exists ::env(VIVADO_JOBS)]} {
    set jobs $::env(VIVADO_JOBS)
}

set report_dir [file join $repo_dir build reports]
file mkdir $report_dir

if {![file exists [file join $repo_dir Top.xpr]]} {
    puts "== Recreating project from RevisionControl/Scripts/build.tcl =="
    source [file join $repo_dir RevisionControl Scripts build.tcl]
} else {
    open_project [file join $repo_dir Top.xpr]
}

# ---------------------------------------------------------------------------
# Synthesis
# ---------------------------------------------------------------------------
reset_run synth_1
launch_runs synth_1 -jobs $jobs
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    error "Synthesis failed; see Top.runs/synth_1/runme.log"
}

open_run synth_1 -name synth_1
report_timing_summary -file [file join $report_dir synth_timing.rpt]
report_drc            -file [file join $report_dir synth_drc.rpt]
report_power          -file [file join $report_dir synth_power.rpt]
report_utilization    -file [file join $report_dir synth_utilization.rpt]
close_design

# ---------------------------------------------------------------------------
# Implementation + bitstream (optional)
# ---------------------------------------------------------------------------
if {$mode eq "impl"} {
    reset_run impl_1
    launch_runs impl_1 -to_step write_bitstream -jobs $jobs
    wait_on_run impl_1
    if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
        error "Implementation or bitstream generation failed; see Top.runs/impl_1/runme.log"
    }

    open_run impl_1 -name impl_1
    report_timing_summary -file [file join $report_dir timing_summary_routed.rpt]
    report_drc            -file [file join $report_dir drc_routed.rpt]
    report_power          -file [file join $report_dir power_routed.rpt]
    report_utilization    -file [file join $report_dir utilization_placed.rpt]
    close_design

    file copy -force [file join $repo_dir Top.runs impl_1 SOC_top.bit] \
                    [file join $repo_dir build SOC_top.bit]
    puts "== Bitstream: build/SOC_top.bit =="
}

close_project
puts "== $mode flow complete =="
