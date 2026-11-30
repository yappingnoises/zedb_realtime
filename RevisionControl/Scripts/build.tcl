#*******************************************************************************
# build.tcl - Project Recreation Script
# Generated: Thu Nov 26 00:05:33 2026
# Original Project: Top
#*******************************************************************************

set script_dir [file dirname [file normalize [info script]]]
set base_dir [file dirname $script_dir]
set proj_name Top

#─────────────────────────────────────────────────────────────────────────────────
# Step 1: Create Project
#─────────────────────────────────────────────────────────────────────────────────
create_project Top . -part xc7z020clg484-1 -force

#─────────────────────────────────────────────────────────────────────────────────
# Step 2: Add RTL Sources
#─────────────────────────────────────────────────────────────────────────────────
# Local sources — import into project for full portability
set rtl_files {}
catch {set rtl_files [glob $base_dir/Sources/RTL/*]}
if {[llength $rtl_files] > 0} {
    import_files $rtl_files
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 3: Add Constraint Files
#─────────────────────────────────────────────────────────────────────────────────
set _constrs_files_constrs_1 [list \
    [file join $base_dir Sources Constraints {zedboard.xdc}] \
]
if {[llength [set _constrs_files_constrs_1]] > 0} {
    import_files -fileset constrs_1 [set _constrs_files_constrs_1]
}
# Include NoC constraints if present (attached to the primary constrs_1 set)
catch {
    set _noc_xdc [glob $base_dir/Sources/NoC/*.xdc]
    if {[llength $_noc_xdc] > 0} { import_files -fileset constrs_1 $_noc_xdc }
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 4: Add Simulation Files
#─────────────────────────────────────────────────────────────────────────────────
set sim_files {}
catch {set sim_files [glob $base_dir/Sources/Simulation/*]}
if {[llength $sim_files] > 0} {
    import_files -fileset sim_1 $sim_files
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 5: Add Data Files (Memory init, config, etc.)
#─────────────────────────────────────────────────────────────────────────────────
set data_files {}
catch {set data_files [glob $base_dir/Sources/Data/*]}
if {[llength $data_files] > 0} {
    import_files $data_files
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 6: Recreate IP Cores
#─────────────────────────────────────────────────────────────────────────────────
set ip_tcls {}
catch {set ip_tcls [glob $base_dir/Sources/IP/*.tcl]}
foreach ip_tcl $ip_tcls {
    source $ip_tcl
}

# Create OOC synthesis runs for standalone IPs (outside Block Designs)
set standalone_ips [get_ips]
foreach ip $standalone_ips {
    set is_bd [get_property IS_BD_CONTEXT $ip]
    if {$is_bd ne "1" && $is_bd ne "true"} {
        catch {create_ip_run [get_ips [get_property NAME $ip]]}
    }
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 7: Recreate Block Designs
# CRITICAL: BDC child BDs must be sourced BEFORE parent BDs that instantiate them.
# For DFX: RM Block Designs are skipped here — they are added to RM filesets in
#          Step 12 (dfx_define_partition) to prevent them from becoming independent BDs.
#─────────────────────────────────────────────────────────────────────────────────
set _preserved_bd_names [list ]
set bd_tcls {}
catch {set bd_tcls [glob $base_dir/Sources/BD/*.tcl]}
foreach bd_tcl $bd_tcls {
    set bd_basename [file rootname [file tail $bd_tcl]]
    # Preserved BDs never get a Sources/BD/*.tcl written at export time (see
    # the add_files+.gen-restore path below), so this glob naturally never
    # sees them -- no skip needed here.
    set bd_is_rm_owned 0
    if {[info exists _rm_owned_bd_names]} {
        set bd_is_rm_owned [expr {[lsearch $_rm_owned_bd_names $bd_basename] >= 0}]
    }
    if {$bd_is_rm_owned} {
        puts "  Skipping BD (RM-owned): $bd_basename"
    } else {
        source $bd_tcl
        if {[catch {validate_bd_design -force -design $bd_basename} _vbd_err]} {
            puts "  WARNING: validate_bd_design reported an error for $bd_basename: $_vbd_err"
            puts "  This is usually caused by locked/out-of-date IPs in the BD."
            puts "  On the ORIGINAL project: open_bd_design ${bd_basename}.bd; report_ip_status"
            puts "  then upgrade_ip the flagged IPs and re-run this export."
            puts "  NOTE: later commands (e.g. make_wrapper) may fail with 'failed due to"
            puts "  earlier errors' even though THIS is the real root cause."
        }
        catch {save_bd_design [get_bd_designs -quiet $bd_basename]}
    }
}
# Preserved BDs (remote cache mode): add_files their .bd restored from the cache
# in Step 1c, relying on the .gen restored there too to avoid regeneration.
# Step 1c already guarantees each preserved BD's source exists (it errors out
# the whole build otherwise), so no existence check is needed here.
array set _preserved_bd_rel_dir {}
foreach _bd_name $_preserved_bd_names {
    set _preserved_bd_src [file join ${proj_name}.srcs $_preserved_bd_rel_dir($_bd_name) "${_bd_name}.bd"]
    add_files -norecurse $_preserved_bd_src
    catch {generate_target all [get_files ${_bd_name}.bd]}
    catch {open_bd_design [get_files ${_bd_name}.bd]}
    catch {validate_bd_design -force -design $_bd_name}
    catch {save_bd_design [get_bd_designs -quiet $_bd_name]}
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 8: Recreate Block Design wrappers (only if wrapper was present in project)
#─────────────────────────────────────────────────────────────────────────────────
# No BD wrappers were present in the original project - skipping

#─────────────────────────────────────────────────────────────────────────────────
# Step 9: Generate BD Targets and Create BD IP OOC Runs
# NOTE: Only operate on top-level user BDs from sources_1 fileset.
#       Nested sub-designs (e.g., inside Versal CIPS) are auto-generated by
#       their parent IP and MUST NOT be generated independently.
#       Using FILE_TYPE filter + .srcs path check to exclude them.
#─────────────────────────────────────────────────────────────────────────────────
set bd_files {}
catch {set bd_files [get_files -filter {FILE_TYPE == "Block Designs"} -of_objects [get_filesets sources_1]]}
foreach bd $bd_files {
    set bd_norm [file normalize $bd]
    # Skip nested sub-designs in .gen/ (auto-generated by parent IPs like Versal CIPS)
    if {[string match "*/.gen/*" $bd_norm]} {
        puts "  Skipping nested sub-design: [file tail $bd]"
        continue
    }
    # Skip generated BDs
    if {[get_property IS_GENERATED $bd] eq "1"} {
        puts "  Skipping generated BD: [file tail $bd]"
        continue
    }
    puts "  Generating targets for: [file tail $bd]"
    if {[catch {generate_target all $bd} _gt_err]} {
        puts "  ERROR: generate_target failed for [file tail $bd]: $_gt_err"
        puts "  Check the ERROR/CRITICAL WARNING lines just above for the real root"
        puts "  cause. Two known classes seen in this skill's own validation:"
        puts "    1) Debug-net (mark_debug/ILA) connections routed through a Block"
        puts "       Design Container failing to resolve on a freshly recreated"
        puts "       design ('Could not find the cell' errors) -- not an export"
        puts "       issue. Workaround: remove debug cores from the BD before"
        puts "       export, or manually regenerate targets for [file tail $bd]"
        puts "       in the GUI."
        puts "    2) A NoC memory-controller PHY IP (e.g. noc_mc_ddr5_phy_v1_0)"
        puts "       failing to generate simulation BFM outputs due to a missing"
        puts "       file under this Vivado install's own"
        puts "       data/ip/xilinx/<ip>/hdl/bfm/ tree ('Failed to copy file ..."
        puts "       it does not exist' CRITICAL WARNING) -- a Vivado installation"
        puts "       gap, not something export/rebuild can fix; report it to your"
        puts "       Vivado install owner."
    }
}

# Create OOC runs for IPs within top-level Block Designs only
foreach bd $bd_files {
    set bd_norm [file normalize $bd]
    if {[string match "*/.gen/*" $bd_norm]} { continue }
    if {[get_property IS_GENERATED $bd] eq "1"} { continue }
    catch {create_ip_run [get_ips -of_objects [get_files $bd]]}
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 10: Add Hook Scripts to utils_1 fileset
#─────────────────────────────────────────────────────────────────────────────────
set hook_scripts {}
catch {set hook_scripts [glob $base_dir/Sources/Scripts/*.tcl]}
if {[llength $hook_scripts] > 0} {
    import_files -fileset utils_1 $hook_scripts
}

#─────────────────────────────────────────────────────────────────────────────────
# Step 11: Apply Captured Project Settings
#─────────────────────────────────────────────────────────────────────────────────
source $script_dir/project_settings.tcl
update_compile_order -fileset sources_1

#─────────────────────────────────────────────────────────────────────────────────
# Step 11b: Restore fileset source ordering (if captured)
#─────────────────────────────────────────────────────────────────────────────────
proc _rc_restore_fileset_order {fileset_name ordered_tails} {
    if {[llength [get_filesets -quiet $fileset_name]] == 0} { return }
    set last_file ""
    foreach tail $ordered_tails {
        set match {}
        catch {set match [get_files -quiet -of_objects [get_filesets $fileset_name] -filter "NAME =~ *${tail}"]}
        if {[llength $match] == 0} { continue }
        set f [lindex $match 0]
        if {$last_file eq ""} {
            catch {reorder_files -fileset $fileset_name -front $f}
        } else {
            catch {reorder_files -fileset $fileset_name -after $last_file $f}
        }
        set last_file $f
    }
    catch {update_compile_order -fileset $fileset_name}
}

_rc_restore_fileset_order constrs_1 zedboard.xdc
_rc_restore_fileset_order sim_1 {tb_soc.sv tb_stream_laplacian.v tb_webcam_replay_source.v}
_rc_restore_fileset_order sources_1 {vga_cur_cregs.v vga_curproc.v cameraman.mem webcam_source.mem firmware.hex microblaze_v_0.xci microblaze_v_0_stub.vhdl microblaze_v_0_stub.v microblaze_v_0.dcp microblaze_riscv_v1_0_changelog.txt microblaze_v_0.vho microblaze_v_0.veo microblaze_v_0_sv.sveo riscv_bootloop.elf microblaze_v_0.xdc microblaze_v_0_ooc_debug.xdc microblaze_v_0.vhd microblaze_v_0.vhd microblaze_v_0_ooc.xdc arbiter.v axi4_lite_instr_slave.v timescale.v generic_dpram.v generic_spram.v laplacian_addr_gen.v laplacian_fsm.v laplacian_mac.v priority_encoder.v vga_defines.v vga_clkgen.v vga_colproc.v vga_csm_pb.v vga_enh_top.v vga_fifo.v vga_fifo_dc.v vga_pgen.v vga_tgen.v vga_vtim.v vga_wb_master.v vga_wb_slave.v wb_arbiter_3.v wb_laplacian_top.v stream_laplacian_top.v webcam_replay_source.v wb_ram.v wb_vga_top.v SOC_top.sv}
_rc_restore_fileset_order utils_1 SOC_top.dcp

#─────────────────────────────────────────────────────────────────────────────────
# Step 13: Finalize Project
#─────────────────────────────────────────────────────────────────────────────────
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "──────────────────────────────────────────────────────────────────────────"
puts "Project recreated successfully!"
puts "──────────────────────────────────────────────────────────────────────────"
