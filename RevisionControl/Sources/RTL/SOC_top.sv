`timescale 1ns / 1ps

//==============================================================================
// SOC_top - MicroBlaze V (AXI4-Lite) + Laplacian filter + VGA scan-out
//
//   master 0 : MicroBlaze V AXI4-Lite master (M_AXI_DP) -> Wishbone master
//              port of the arbiter (bridge FSM translates AXI4-Lite transfers
//              into Wishbone master transactions towards the shared RAM)
//   master 1 : Laplacian filter       (Wishbone)
//   master 2 : VGA scan-out           (Wishbone)
//   slave  0 : wb_ram                 (framebuffer + master_arbiter activator)
//
//   MicroBlaze V instruction fetch: M_AXI_IP -> axi4_lite_instr_slave
//   MicroBlaze V data access:       M_AXI_DP -> AXI4-Lite slave side (bridge FSM)
//
//   Methodology follows the ITU 2021 thesis (Ch. 7-8): every IP is a master with
//   direct access to the one RAM; the CPU switches IPs on/off by writing an
//   "arbiter activator" word (thesis: master_arbiter, VGA = bit 16). Because the
//   framebuffer fills the whole RAM, that control word is decoded by the bridge
//   at VGA_CTRL_ADDR (0x0004_0000), just outside the RAM.
//
//   firmware:   *(volatile uint32_t *)VGA_CTRL_ADDR = (1u << 16);   // VGA on
//               *(volatile uint32_t *)VGA_CTRL_ADDR = 0;            // VGA off
//==============================================================================
module SOC_top #(
    parameter DATA_WIDTH = 32,
    parameter ADDR_WIDTH = 32,
    parameter SELECT_WIDTH = (DATA_WIDTH/8),
    parameter RAM_DEPTH_WIDTH = 16,
    parameter IMG_H = 256,
    parameter IMG_W = 256,
    // The 256x256 x 32-bit frame buffer is exactly one 256 KiB (64K word) RAM,
    // so it must start at word 0 for pixel (r,c) -> word r*256+c to be unique.
    parameter [31:0] FB_BASE = 32'h0000_0000,
    // Control word lives just past the RAM, decoded locally in the AXI bridge.
    parameter [31:0] VGA_CTRL_ADDR = 32'h0004_0000,
    parameter RAM_INIT_FILE = "cameraman.mem",
    parameter INSTR_INIT_FILE = "firmware.hex",
    // USB-webcam replay branch: the frame the replay source streams into the
    // Laplacian pipeline (4 pixels per 32-bit word, see webcam_replay_source).
    parameter CAM_INIT_FILE = "webcam_source.mem",
    parameter CAM_PIXEL_DIV = 4
)(
    input  wire clk,
    input  wire rst,
    input  wire start,
    output wire done,

    output       vga_hsync,
    output       vga_vsync,
    output [3:0] vga_red,
    output [3:0] vga_green,
    output [3:0] vga_blue,

    output       uart_txd,
    input        uart_rxd
);

    wire clk_vga_mmcm;
    wire clk_vga;
    wire clk_vga_fb;
    wire clk_vga_locked;

    MMCME2_BASE #(
        .BANDWIDTH("OPTIMIZED"),
        .CLKIN1_PERIOD(10.0),
        .DIVCLK_DIVIDE(1),
        .CLKFBOUT_MULT_F(10.0),
        .CLKOUT0_DIVIDE_F(40.0),
        .STARTUP_WAIT("FALSE")
    ) u_vga_mmcm (
        .CLKIN1(clk),
        .CLKFBIN(clk_vga_fb),
        .RST(rst),
        .PWRDWN(1'b0),
        .CLKFBOUT(clk_vga_fb),
        .CLKOUT0(clk_vga_mmcm),
        .LOCKED(clk_vga_locked)
    );
    BUFG u_vga_bufg (
        .I(clk_vga_mmcm),
        .O(clk_vga)
    );

    //================= WISHBONE INTERCONNECTS (before arbiter) ==============

    //master 0 inputs: AXI4-Lite bridge (MicroBlaze V)
    reg        wb_cpu_cyc;
    reg        wb_cpu_we;
    reg        wb_cpu_stb;
    reg [31:0] wb_cpu_adr;
    reg [31:0] wb_cpu_dat_o;    // write data (master -> slave)
    wire [31:0] wb_cpu_dat_i;   // read data (slave -> master)
    reg [3:0]  wb_cpu_sel;
    wire        wb_cpu_ack;
    wire        wb_cpu_err;
    wire        wb_cpu_rty;

    //slave 0 : shared RAM
    wire [31:0] wbs_ram_adr;
    wire [31:0] wbs_ram_dat_o;
    wire [31:0] wbs_ram_dat_i;
    wire        wbs_ram_we;
    wire [3:0]  wbs_ram_sel;
    wire        wbs_ram_stb;
    wire        wbs_ram_ack;
    wire        wbs_ram_cyc;

    //master 1 inputs: laplacian filter
    wire [31:0] wbm_adr;
    wire [31:0] wbm_dat_o;
    wire [31:0] wbm_dat_i;
    wire        wbm_we;
    wire [3:0]  wbm_sel;
    wire        wbm_stb;
    wire        wbm_cyc;
    wire        wbm_ack;

    // streaming Laplacian outputs (frame write source -> arbiter master 1)
    wire        out_valid_stream;
    wire        out_eol_stream;
    wire        out_eof_stream;
    wire [7:0]  out_pixel_stream;

    // USB-webcam replay source -> streaming Laplacian (in_* pixel stream)
    wire        cam_valid;
    wire        cam_ready;
    wire        cam_eol;
    wire        cam_eof;
    wire [7:0]  cam_pixel;

    //master 2 inputs: VGA scan-out (read-only master)
    wire [31:0] wb_vga_adr;
    wire [31:0] wb_vga_dat_o;
    wire [31:0] wb_vga_dat_i;
    wire [3:0]  wb_vga_sel;
    wire        wb_vga_we;
    wire        wb_vga_cyc;
    wire        wb_vga_stb;
    wire        wb_vga_ack;
    wire        wb_vga_err;
    wire        wb_vga_irq;

    //================= MICROBLAZE V AXI4-LITE INTERFACE NETS =====================
    // MicroBlaze V is the AXI4-Lite master; the bridge FSM below is the AXI4-Lite
    // slave for the M_AXI_DP bus, the axi4_lite_instr_slave the slave for M_AXI_IP.

    // master-side nets: driven by the MicroBlaze V master (outputs of the instance)
    wire [31:0] M_AXI_DP_AWADDR;
    wire [2:0]  M_AXI_DP_AWPROT;
    wire        M_AXI_DP_AWVALID;
    wire [31:0] M_AXI_DP_WDATA;
    wire [3:0]  M_AXI_DP_WSTRB;
    wire        M_AXI_DP_WVALID;
    wire        M_AXI_DP_BREADY;
    wire [31:0] M_AXI_DP_ARADDR;
    wire [2:0]  M_AXI_DP_ARPROT;
    wire        M_AXI_DP_ARVALID;
    wire        M_AXI_DP_RREADY;
    wire [31:0] M_AXI_IP_AWADDR;
    wire [2:0]  M_AXI_IP_AWPROT;
    wire        M_AXI_IP_AWVALID;
    wire [31:0] M_AXI_IP_WDATA;
    wire [3:0]  M_AXI_IP_WSTRB;
    wire        M_AXI_IP_WVALID;
    wire        M_AXI_IP_BREADY;
    wire [31:0] M_AXI_IP_ARADDR;
    wire [2:0]  M_AXI_IP_ARPROT;
    wire        M_AXI_IP_ARVALID;
    wire        M_AXI_IP_RREADY;

    // slave-side nets: driven by the bridge FSM / instruction slave
    // (the AXI master receives READY / VALID / DATA / RESP from the slave)

    wire        M_AXI_DP_AWREADY;
    wire        M_AXI_DP_WREADY;
    wire        M_AXI_DP_BVALID;
    wire [1:0]  M_AXI_DP_BRESP;
    wire        M_AXI_DP_ARREADY;
    wire [31:0] M_AXI_DP_RDATA;
    wire [1:0]  M_AXI_DP_RRESP;
    wire        M_AXI_DP_RVALID;

    wire        M_AXI_IP_ARREADY;
    wire        M_AXI_IP_RVALID;
    wire [31:0] M_AXI_IP_RDATA;
    wire [1:0]  M_AXI_IP_RRESP;
    wire        M_AXI_IP_BVALID;
    wire [1:0]  M_AXI_IP_BRESP;
    wire        M_AXI_IP_WREADY;
    wire        M_AXI_IP_AWREADY;

    wire        instr_arready;
    wire        instr_rvalid;
    wire [31:0] instr_rdata;
    wire [1:0] instr_rresp;

    assign M_AXI_IP_ARREADY = instr_arready;
    assign M_AXI_IP_RVALID  = instr_rvalid;
    assign M_AXI_IP_RDATA   = instr_rdata;
    assign M_AXI_IP_RRESP   = instr_rresp;
    assign M_AXI_IP_BVALID  = 1'b0;
    assign M_AXI_IP_BRESP   = 2'b0;
    assign M_AXI_IP_WREADY  = 1'b0;
    assign M_AXI_IP_AWREADY = 1'b0;

    //================= AXI4-LITE SLAVE SIDE (MicroBlaze V master -> shared RAM) =====
    reg        arready_q;
    reg        awready_q;
    reg        wready_q;
    reg        bvalid_q;
    reg [1:0] bresp_q;
    reg        rvalid_q;
    reg [31:0] rdata_q;
    reg [1:0] rresp_q;

    assign M_AXI_DP_ARREADY = arready_q;
    assign M_AXI_DP_AWREADY = awready_q;
    assign M_AXI_DP_WREADY  = wready_q;
    assign M_AXI_DP_BVALID  = bvalid_q;
    assign M_AXI_DP_BRESP   = bresp_q;
    assign M_AXI_DP_RVALID  = rvalid_q;
    assign M_AXI_DP_RDATA   = rdata_q;
    assign M_AXI_DP_RRESP   = rresp_q;

    localparam [2:0] S_IDLE = 3'd0, S_READ = 3'd1, S_READ_WAIT = 3'd2,
                     S_WRITE = 3'd3, S_WRITE_WAIT = 3'd4;

    reg [2:0] state;
    reg       op_we;
    reg [31:0] addr_q;
    reg [31:0] wdata_q;
    // one-shot activator: control-word bit 0 pulses the Laplacian master start
    reg        lstart_q;

    //================= MICROBLAZE V CONTROL NETS ================
    wire        mb_interrupt = 1'b0;   // no interrupt sources wired yet
    wire [1:0]  mb_interrupt_ack;

    axi4_lite_instr_slave #(
        .ADDR_WIDTH(32),
        .DATA_WIDTH(32),
        .DEPTH(16384),
        .INIT_FILE(INSTR_INIT_FILE)
    ) u_axi4_instr (
        .clk       (clk),
        .rst       (rst),
        .araddr    (M_AXI_IP_ARADDR),
        .arprot    (M_AXI_IP_ARPROT),
        .arvalid   (M_AXI_IP_ARVALID),
        .arready   (instr_arready),
        .rvalid    (instr_rvalid),
        .rdata     (instr_rdata),
        .rresp     (instr_rresp),
        .rready    (M_AXI_IP_RREADY)
    );

    microblaze_v_0 u_mb (
        .Clk               (clk),
        .Reset             (rst),
        .Interrupt         (mb_interrupt),
        .Interrupt_Address(32'h0),
        .Interrupt_Ack     (mb_interrupt_ack),
        .M_AXI_DP_AWADDR (M_AXI_DP_AWADDR),
        .M_AXI_DP_AWPROT (M_AXI_DP_AWPROT),
        .M_AXI_DP_AWVALID (M_AXI_DP_AWVALID),
        .M_AXI_DP_AWREADY (M_AXI_DP_AWREADY),
        .M_AXI_DP_WDATA (M_AXI_DP_WDATA),
        .M_AXI_DP_WSTRB (M_AXI_DP_WSTRB),
        .M_AXI_DP_WVALID (M_AXI_DP_WVALID),
        .M_AXI_DP_WREADY (M_AXI_DP_WREADY),
        .M_AXI_DP_BRESP (M_AXI_DP_BRESP),
        .M_AXI_DP_BVALID (M_AXI_DP_BVALID),
        .M_AXI_DP_BREADY (M_AXI_DP_BREADY),
        .M_AXI_DP_ARADDR (M_AXI_DP_ARADDR),
        .M_AXI_DP_ARPROT (M_AXI_DP_ARPROT),
        .M_AXI_DP_ARVALID (M_AXI_DP_ARVALID),
        .M_AXI_DP_ARREADY (M_AXI_DP_ARREADY),
        .M_AXI_DP_RDATA (M_AXI_DP_RDATA),
        .M_AXI_DP_RRESP (M_AXI_DP_RRESP),
        .M_AXI_DP_RVALID (M_AXI_DP_RVALID),
        .M_AXI_DP_RREADY (M_AXI_DP_RREADY),
        .M_AXI_IP_AWADDR (M_AXI_IP_AWADDR),
        .M_AXI_IP_AWPROT (M_AXI_IP_AWPROT),
        .M_AXI_IP_AWVALID (M_AXI_IP_AWVALID),
        .M_AXI_IP_AWREADY (M_AXI_IP_AWREADY),
        .M_AXI_IP_WDATA (M_AXI_IP_WDATA),
        .M_AXI_IP_WSTRB (M_AXI_IP_WSTRB),
        .M_AXI_IP_WVALID (M_AXI_IP_WVALID),
        .M_AXI_IP_WREADY (M_AXI_IP_WREADY),
        .M_AXI_IP_BRESP (M_AXI_IP_BRESP),
        .M_AXI_IP_BVALID (M_AXI_IP_BVALID),
        .M_AXI_IP_BREADY (M_AXI_IP_BREADY),
        .M_AXI_IP_ARADDR (M_AXI_IP_ARADDR),
        .M_AXI_IP_ARPROT (M_AXI_IP_ARPROT),
        .M_AXI_IP_ARVALID (M_AXI_IP_ARVALID),
        .M_AXI_IP_ARREADY (M_AXI_IP_ARREADY),
        .M_AXI_IP_RDATA (M_AXI_IP_RDATA),
        .M_AXI_IP_RRESP (M_AXI_IP_RRESP),
        .M_AXI_IP_RVALID (M_AXI_IP_RVALID),
        .M_AXI_IP_RREADY (M_AXI_IP_RREADY)
    );

    //================= AXI4-LITE -> WISHBONE MASTER BRIDGE FSM ==================
    // Master-arbiter activator word ("VGA enable" and future IP enables). It is
    // decoded here, not in the RAM, because the 256x256 frame buffer occupies
    // the whole 64K-word RAM.
    reg [31:0] master_arbiter;
    wire       ctrl_sel = (addr_q[31:2] == VGA_CTRL_ADDR[31:2]);

    always @(posedge clk) begin
        if (rst) begin
            state       <= S_IDLE;
            op_we       <= 1'b0;
            addr_q      <= 32'h0;
            wdata_q     <= 32'h0;
            wb_cpu_cyc  <= 1'b0;
            wb_cpu_we   <= 1'b0;
            wb_cpu_stb  <= 1'b0;
            wb_cpu_adr  <= 32'h0;
            wb_cpu_dat_o <= 32'h0;
            wb_cpu_sel  <= 4'hF;
            arready_q   <= 1'b1;
            awready_q   <= 1'b1;
            wready_q    <= 1'b1;
            bvalid_q    <= 1'b0;
            bresp_q     <= 2'b0;
            rvalid_q    <= 1'b0;
            rdata_q     <= 32'h0;
            rresp_q     <= 2'b0;
            master_arbiter <= 32'h0;
            lstart_q      <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    wb_cpu_cyc <= 1'b0;
                    wb_cpu_we  <= 1'b0;
                    wb_cpu_stb <= 1'b0;
                    arready_q  <= 1'b1;
                    awready_q  <= 1'b1;
                    wready_q   <= 1'b1;
                    if (M_AXI_DP_ARVALID && arready_q) begin
                        addr_q <= M_AXI_DP_ARADDR;
                        state  <= S_READ;
                    end else if (M_AXI_DP_AWVALID && awready_q && M_AXI_DP_WVALID && wready_q) begin
                        addr_q   <= M_AXI_DP_AWADDR;
                        wdata_q  <= M_AXI_DP_WDATA;
                        wb_cpu_sel <= M_AXI_DP_WSTRB;
                        op_we    <= 1'b1;
                        state    <= S_WRITE;
                    end
                end
                S_READ: begin
                    arready_q  <= 1'b0;
                    awready_q  <= 1'b0;
                    wready_q   <= 1'b0;
                    if (ctrl_sel) begin
                        // local control register read, no Wishbone access
                        rvalid_q <= 1'b1;
                        rdata_q  <= master_arbiter;
                        rresp_q  <= 2'b0;
                        state    <= S_READ_WAIT;
                    end else begin
                        wb_cpu_cyc <= 1'b1;
                        wb_cpu_we  <= 1'b0;
                        wb_cpu_stb <= 1'b1;
                        wb_cpu_adr <= addr_q;
                        if (wb_cpu_ack) begin
                            rvalid_q <= 1'b1;
                            rdata_q  <= wb_cpu_dat_i;
                            rresp_q  <= 2'b0;
                            state    <= S_READ_WAIT;
                        end
                    end
                end
                S_READ_WAIT: begin
                    wb_cpu_cyc <= 1'b0;
                    wb_cpu_we  <= 1'b0;
                    wb_cpu_stb <= 1'b0;
                    if (rvalid_q && M_AXI_DP_RREADY) begin
                        rvalid_q <= 1'b0;
                        state    <= S_IDLE;
                    end
                end
                S_WRITE: begin
                    arready_q   <= 1'b0;
                    awready_q   <= 1'b0;
                    wready_q    <= 1'b0;
                    if (ctrl_sel) begin
                        // local control register write (byte enables honoured)
                        if (wb_cpu_sel[0] && wdata_q[0]) lstart_q <= 1'b1; // bit 0: one-shot start pulse for the Laplacian master
                        if (wb_cpu_sel[0]) master_arbiter[7:0]   <= wdata_q[7:0];
                        if (wb_cpu_sel[1]) master_arbiter[15:8]  <= wdata_q[15:8];
                        if (wb_cpu_sel[2]) master_arbiter[23:16] <= wdata_q[23:16];
                        if (wb_cpu_sel[3]) master_arbiter[31:24] <= wdata_q[31:24];
                        bvalid_q <= 1'b1;
                        bresp_q  <= 2'b0;
                        state    <= S_WRITE_WAIT;
                    end else begin
                        wb_cpu_cyc  <= 1'b1;
                        wb_cpu_we   <= 1'b1;
                        wb_cpu_stb  <= 1'b1;
                        wb_cpu_adr  <= addr_q;
                        wb_cpu_dat_o <= wdata_q;
                        if (wb_cpu_ack) begin
                            bvalid_q <= 1'b1;
                            bresp_q  <= 2'b0;
                            state    <= S_WRITE_WAIT;
                        end
                    end
                end
                S_WRITE_WAIT: begin
                    wb_cpu_cyc <= 1'b0;
                    wb_cpu_we  <= 1'b0;
                    wb_cpu_stb <= 1'b0;
                    lstart_q <= 1'b0;
                    if (M_AXI_DP_BREADY) begin
                        bvalid_q <= 1'b0;
                        state    <= S_IDLE;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    //================= WISHBONE INTERCONNECTS ==============

    //master 0 inputs: AXI4-Lite bridge (MicroBlaze V)
    //master 1 inputs: streaming Laplacian filter (frame write) -> Wishbone master
    //master 2 inputs: VGA scan-out (read-only master)

    //============== WISHBONE INTERCONNECTS ==============

    // USB-webcam replay source: replays a host-captured 256x256 frame into the
    // streaming Laplacian.  It replaces the camera capture block until the
    // physical camera module is wired up; the in_* contract is identical.
    webcam_replay_source #(
        .IMG_WIDTH (IMG_W),
        .IMG_HEIGHT(IMG_H),
        .PIXEL_DIV (CAM_PIXEL_DIV),
        .INIT_FILE (CAM_INIT_FILE)
    ) u_replay (
        .clk       (clk),
        .rst       (rst),
        .enable_i  (lstart_q),
        .in_valid  (cam_valid),
        .in_ready  (cam_ready),
        .in_eol    (cam_eol),
        .in_eof    (cam_eof),
        .in_pixel  (cam_pixel)
    );

    // Real-time streaming Laplacian: camera pixel stream (in_*) ->
    // line-buffered 3x3 Laplacian -> streaming output -> Wishbone frame write
    // into the framebuffer (arbiter master 1), which the VGA scan-out master
    // (arbiter master 2, enabled via the master_arbiter activator word) reads
    // back out to display the filtered frame.
    stream_laplacian_top #(
        .IMG_WIDTH(IMG_W),
        .IMG_HEIGHT(IMG_H),
        .RAM_BASE(FB_BASE)
    ) u_stream (
        .clk       (clk),
        .rst       (rst),
        .start_i   (lstart_q),
        .in_valid  (cam_valid),
        .in_ready  (cam_ready),
        .in_eol    (cam_eol),
        .in_eof    (cam_eof),
        .in_pixel  (cam_pixel),
        .out_valid (out_valid_stream),
        .out_eol   (out_eol_stream),
        .out_eof   (out_eof_stream),
        .out_pixel (out_pixel_stream),
        .wbm_adr_o (wbm_adr),
        .wbm_dat_o (wbm_dat_o),
        .wbm_dat_i (wbm_dat_i),
        .wbm_we_o  (wbm_we),
        .wbm_sel_o (wbm_sel),
        .wbm_stb_o (wbm_stb),
        .wbm_cyc_o (wbm_cyc),
        .wbm_ack_i (wbm_ack)
    );

    //---- master_arbiter activator word (thesis Sec. 8.3) --------------------------
    // written by the bridge FSM above (control-register decode)
    wire vga_en = master_arbiter[16];
    assign done = out_eof_stream;

    wire [7:0] vga_r8, vga_g8, vga_b8;

    wb_vga_top #(
        .FB_BASE(FB_BASE),
        .IMG_W(256),
        .IMG_H(IMG_H),
        .GRAY(1)
    ) u_vga (
        .clk_i      (clk),
        .rst_i      (rst),
        .enable_i   (vga_en),
        .clk_pix_i  (clk_vga),

        .wbm_adr_o  (wb_vga_adr),
        .wbm_dat_o  (wb_vga_dat_o),
        .wbm_dat_i  (wb_vga_dat_i),
        .wbm_we_o   (wb_vga_we),
        .wbm_sel_o  (wb_vga_sel),
        .wbm_stb_o  (wb_vga_stb),
        .wbm_cyc_o  (wb_vga_cyc),
        .wbm_ack_i  (wb_vga_ack),
        .wbm_err_i  (wb_vga_err),

        .vga_hsync_o(vga_hsync),
        .vga_vsync_o(vga_vsync),
        .vga_r_o    (vga_r8),
        .vga_g_o    (vga_g8),
        .vga_b_o    (vga_b8),

        .irq_o      (wb_vga_irq)
    );

    assign vga_red   = vga_r8[7:4];
    assign vga_green = vga_g8[7:4];
    assign vga_blue  = vga_b8[7:4];

    /* ============================ARBITER MODULE==================================*/
    wb_arbiter_3 #( .DATA_WIDTH(32), .ADDR_WIDTH(32), .ARB_TYPE_ROUND_ROBIN(1), .ARB_LSB_HIGH_PRIORITY(1)
    ) u_wb_arbiter_3 (
        .clk(clk),
        .rst(rst),

        //master 0 inputs (MicroBlaze V AXI4-Lite bridge)
        .wbm0_adr_i (wb_cpu_adr),
        .wbm0_dat_i (wb_cpu_dat_o),
        .wbm0_dat_o (wb_cpu_dat_i),
        .wbm0_sel_i (wb_cpu_sel),
        .wbm0_we_i  (wb_cpu_we),
        .wbm0_cyc_i(wb_cpu_cyc),
        .wbm0_stb_i(wb_cpu_stb),
        .wbm0_ack_o(wb_cpu_ack),
        .wbm0_err_o(wb_cpu_err),
        .wbm0_rty_o(wb_cpu_rty),

        //master  1 inputs (Laplacian filter)
        .wbm1_adr_i(wbm_adr),
        .wbm1_dat_i(wbm_dat_o),
        .wbm1_dat_o(wbm_dat_i),
        .wbm1_we_i(wbm_we),
        .wbm1_sel_i(wbm_sel),
        .wbm1_cyc_i(wbm_cyc),
        .wbm1_stb_i(wbm_stb),
        .wbm1_ack_o(wbm_ack),
        .wbm1_err_o(),
        .wbm1_rty_o(),

        //master  2 inputs (VGA)
        .wbm2_adr_i(wb_vga_adr),
        .wbm2_dat_i(wb_vga_dat_o),
        .wbm2_dat_o(wb_vga_dat_i),
        .wbm2_we_i(wb_vga_we),
        .wbm2_sel_i(wb_vga_sel),
        .wbm2_cyc_i(wb_vga_cyc),
        .wbm2_stb_i(wb_vga_stb),
        .wbm2_ack_o(wb_vga_ack),
        .wbm2_err_o(wb_vga_err),
        .wbm2_rty_o(),

        //slave  outputs
        .wbs_adr_o(wbs_ram_adr),
        .wbs_dat_i(wbs_ram_dat_o),
        .wbs_dat_o(wbs_ram_dat_i),
        .wbs_we_o(wbs_ram_we),
        .wbs_sel_o(wbs_ram_sel),
        .wbs_stb_o(wbs_ram_stb),
        .wbs_ack_i(wbs_ram_ack),
        .wbs_err_i(1'b0),
        .wbs_rty_i(1'b0),
        .wbs_cyc_o(wbs_ram_cyc)
    );

    // =============== initialising RAM ======================
    wb_ram #( .DATA_WIDTH(32), .ADDR_WIDTH(32), .DEPTH_WIDTH(RAM_DEPTH_WIDTH),
              .INIT_FILE(RAM_INIT_FILE)) u_wb_ram
    (
        .clk(clk),
        .adr_i(wbs_ram_adr),
        .dat_i(wbs_ram_dat_i),
        .dat_o(wbs_ram_dat_o),
        .we_i(wbs_ram_we),
        .sel_i(wbs_ram_sel),
        .stb_i(wbs_ram_stb),
        .ack_o(wbs_ram_ack),
        .cyc_i(wbs_ram_cyc)
    );

    // MicroBlaze V has no UART in this configuration; uart_txd/uart_rxd stay
    // as header-level signals for the external bootloader link.
    assign uart_txd = 1'b0;

endmodule

