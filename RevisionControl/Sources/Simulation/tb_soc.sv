`timescale 1ns / 1ps
//==============================================================================
// tb_soc - board-level smoke test for the MicroBlaze V + Wishbone SOC.
//
//   * waits for the CPU to boot from firmware.hex and set the VGA activator,
//   * checks that the VGA timing generators run and that pixels are non-zero.
//==============================================================================
module tb_soc;

    reg  clk = 1'b0;
    reg  rst = 1'b1;
    reg  start = 1'b0;

    wire done;
    wire vga_hsync, vga_vsync;
    wire [3:0] vga_red, vga_green, vga_blue;
    wire uart_txd;

    always #5 clk = ~clk;   // 100 MHz

    SOC_top #(
        .RAM_INIT_FILE  ("cameraman.mem"),
        .INSTR_INIT_FILE("firmware.hex")
    ) dut (
        .clk       (clk),
        .rst       (rst),
        .start     (start),
        .done      (done),
        .vga_hsync (vga_hsync),
        .vga_vsync (vga_vsync),
        .vga_red   (vga_red),
        .vga_green (vga_green),
        .vga_blue  (vga_blue),
        .uart_txd  (uart_txd),
        .uart_rxd  (1'b1)
    );

    integer hsync_edges = 0;
    integer vsync_edges = 0;
    integer pix_nonzero = 0;
    integer done_pulses = 0;
    integer ifetch_cnt = 0;
    integer dtrans_cnt = 0;
    reg     hsync_q = 1'b0;
    reg     vsync_q = 1'b0;

    always @(posedge clk) begin
        if ((dut.M_AXI_DP_AWVALID || dut.M_AXI_DP_WVALID || dut.M_AXI_DP_ARVALID) &&
            (dtrans_cnt < 16)) begin
            $display("DP t=%0t AW(v=%b r=%b a=%08x) W(v=%b r=%b d=%08x) AR(v=%b r=%b a=%08x)",
                     $time, dut.M_AXI_DP_AWVALID, dut.M_AXI_DP_AWREADY, dut.M_AXI_DP_AWADDR,
                     dut.M_AXI_DP_WVALID, dut.M_AXI_DP_WREADY, dut.M_AXI_DP_WDATA,
                     dut.M_AXI_DP_ARVALID, dut.M_AXI_DP_ARREADY, dut.M_AXI_DP_ARADDR);
            dtrans_cnt = dtrans_cnt + 1;
        end
        if (dut.M_AXI_DP_BVALID) $display("  BRESP t=%0t bresp=%b", $time, dut.M_AXI_DP_BRESP);
        if (dut.M_AXI_DP_RVALID) $display("  DRESP t=%0t rdata=%08x", $time, dut.M_AXI_DP_RDATA);
        if (dut.M_AXI_IP_ARVALID && dut.M_AXI_IP_ARREADY) begin
            if (ifetch_cnt < 600)
                $display("IFETCH #%0d addr=%08x t=%0t", ifetch_cnt,
                         dut.M_AXI_IP_ARADDR, $time);
            ifetch_cnt = ifetch_cnt + 1;
        end
        if (dut.M_AXI_IP_RVALID && dut.M_AXI_IP_RREADY && ifetch_cnt < 600)
            $display("  IRESP data=%08x t=%0t", dut.instr_rdata, $time);
        // count real rising edges (hsync is active-low in 640x480 timing, so
        // count both directions of the sync pulse instead of clock cycles)
        if (vga_hsync !== hsync_q) begin
            hsync_q = vga_hsync;
            hsync_edges = hsync_edges + 1;
        end
        if (vga_vsync !== vsync_q) begin
            vsync_q = vga_vsync;
            vsync_edges = vsync_edges + 1;
        end
        if ((vga_red != 0) || (vga_green != 0) || (vga_blue != 0))
            pix_nonzero = pix_nonzero + 1;
        if (done)
            done_pulses = done_pulses + 1;
    end

    integer timeout;

    initial begin
        $display("tb_soc: reset");
        #503 rst = 1'b0;   // release away from a clock edge

        // wait up to 1 ms for the CPU to set the VGA enable bit
        timeout = 0;
        while ((dut.master_arbiter[16] !== 1'b1) && (timeout < 100000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (dut.master_arbiter[16] !== 1'b1) begin
            $display("FAIL: CPU never set the VGA activator (master_arbiter=%08x)",
                     dut.master_arbiter);
            $finish;
        end
        $display("PASS: CPU wrote control word 0x%08x at t=%0t", dut.master_arbiter, $time);

        // let the VGA core program itself and scan out at least one field
        #20_000_000;   // 20 ms

        if (hsync_edges < 1000) begin
            $display("FAIL: hsync not toggling (%0d transitions)", hsync_edges);
            $finish;
        end
        if (vsync_edges < 2) begin
            $display("FAIL: vsync not toggling (%0d transitions)", vsync_edges);
            $finish;
        end
        if (pix_nonzero == 0) begin
            $display("FAIL: no non-zero pixel values on the VGA DAC");
            $finish;
        end
        if (done_pulses == 0) begin
            $display("FAIL: replay source never produced a filtered frame (done stayed low)");
            $finish;
        end

        $display("PASS: hsync_edges=%0d vsync_edges=%0d nonzero_pixel_clocks=%0d done_pulses=%0d",
                 hsync_edges, vsync_edges, pix_nonzero, done_pulses);
        $finish;
    end

endmodule
