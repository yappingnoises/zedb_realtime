`timescale 1ns / 1ps
//==============================================================================
// wb_vga_top  -  Wishbone-MASTER VGA scan-out for the SNS image-processing SoC
//
// Wraps the OpenCores "Enhanced VGA/LCD core" (vga_enh_top) so that, exactly
// like the camera/VGA IPs in the Gholizadehazari thesis (Ch. 7-8, App. E/F),
// it looks like one more bus master that reads the frame buffer straight out
// of the shared Wishbone RAM:
//
//   * RAM is the only slave.  This block only ever READS (we=0, sel=4'hF).
//   * The CPU "activates" the master by storing a 1 in an activator bit
//     (thesis: master_arbiter[16]).  That bit arrives here as enable_i.
//     While enable_i=0 the core is held in reset -> cyc/stb stay low and the
//     bus is left completely alone.
//   * Frame buffer = RAM_BASE + (row*IMG_W + col)*4, one pixel per 32-bit word,
//     pixel value in the LOW BYTE  -> identical to what wb_laplacian_top reads
//     and writes (wbm_dat_o = {24'h0, pixel}).  The low byte is replicated onto
//     R, G and B, so the 8-bit result is shown as grey-scale.
//
// The OpenCores core normally needs a CPU to program its register slave
// (HTIM/VTIM/HVLEN/VBARA/CTRL).  Because the SoC has no register bus (RAM is the
// only slave), a small hard-wired FSM below programs those registers after
// reset and re-writes CTRL whenever enable_i changes.  Everything is set
// through the parameters - no firmware needed apart from the enable bit.
//
// Video timing: VESA 640x480@60Hz (25 MHz pixel clock, HSYNC/VSYNC negative).
// The IMG_W x IMG_H picture is centred inside the 640x480 active area; the
// rest of the active area is blanked (RGB forced to 0 here, because the
// Nexys-4 DDR resistor-ladder DAC has no BLANK pin).
//==============================================================================
module wb_vga_top #(
    parameter [31:0] FB_BASE  = 32'h0000_C000,  // byte address of pixel (0,0); 32-byte aligned
    parameter        IMG_W    = 256,            // must be a multiple of 8 (burst length)
    parameter        IMG_H    = 256,
    parameter        GRAY     = 1,              // 1: replicate low byte to R,G,B  0: word is {8'h0,R,G,B}
    // 640x480 @ 60 Hz
    parameter        H_SYNC   = 96,
    parameter        H_BP     = 48,
    parameter        H_ACTIVE = 640,
    parameter        H_FP     = 16,
    parameter        V_SYNC   = 2,
    parameter        V_BP     = 33,
    parameter        V_ACTIVE = 480,
    parameter        V_FP     = 10
)(
    input  wire        clk_i,        // SoC clock (Wishbone clock)
    input  wire        rst_i,        // synchronous, active high (same polarity as wb_laplacian_top)
    input  wire        enable_i,     // activator bit from the CPU
    input  wire        clk_pix_i,    // pixel clock, 25 MHz (asynchronous to clk_i is fine)

    // Wishbone master (read-only)
    output wire [31:0] wbm_adr_o,
    output wire [31:0] wbm_dat_o,
    input  wire [31:0] wbm_dat_i,
    output wire        wbm_we_o,
    output wire [3:0]  wbm_sel_o,
    output wire        wbm_stb_o,
    output wire        wbm_cyc_o,
    input  wire        wbm_ack_i,
    input  wire        wbm_err_i,

    // VGA pins (pixel-clock domain, registered)
    output reg         vga_hsync_o,
    output reg         vga_vsync_o,
    output reg  [7:0]  vga_r_o,
    output reg  [7:0]  vga_g_o,
    output reg  [7:0]  vga_b_o,

    output wire        irq_o         // core interrupt (not used by the SoC yet)
);

    //--------------------------------------------------------------------------
    // timing registers (the core wants every value as "N-1")
    //--------------------------------------------------------------------------
    localparam [7:0]  THSYNC = H_SYNC - 1;
    localparam [7:0]  THGDEL = H_BP + ((H_ACTIVE - IMG_W) / 2) - 1;
    localparam [15:0] THGATE = IMG_W - 1;
    localparam [15:0] THLEN  = H_SYNC + H_BP + H_ACTIVE + H_FP - 1;

    localparam [7:0]  TVSYNC = V_SYNC - 1;
    localparam [7:0]  TVGDEL = V_BP + ((V_ACTIVE - IMG_H) / 2) - 1;
    localparam [15:0] TVGATE = IMG_H - 1;
    localparam [15:0] TVLEN  = V_SYNC + V_BP + V_ACTIVE + V_FP - 1;

    localparam [31:0] HTIM  = {THSYNC, THGDEL, THGATE};
    localparam [31:0] VTIM  = {TVSYNC, TVGDEL, TVGATE};
    localparam [31:0] HVLEN = {THLEN, TVLEN};

    // CTRL: VSL=1 HSL=1 (negative syncs), PC=0, CD=11 (32 bpp = 1 pixel/word), VBL=11 (8-word bursts)
    localparam [31:0] CTRL_CFG = 32'h0000_3780;

    //--------------------------------------------------------------------------
    // register-programming FSM  (drives the core's internal Wishbone slave)
    //--------------------------------------------------------------------------
    localparam [2:0] S_HTIM  = 3'd0,
                     S_VTIM  = 3'd1,
                     S_HVLEN = 3'd2,
                     S_VBAR  = 3'd3,
                     S_CTRL  = 3'd4,
                     S_RUN   = 3'd5;

    reg  [2:0] st;
    reg        en_q;            // enable value that was last written to CTRL.VEN
    wire       wbs_ack, wbs_rty, wbs_err;
    wire [31:0] wbs_dat_o;      // unused

    reg  [11:0] wbs_adr;
    reg  [31:0] wbs_dat;
    always @(*) begin
        case (st)
            S_HTIM : begin wbs_adr = 12'h008; wbs_dat = HTIM;              end
            S_VTIM : begin wbs_adr = 12'h00C; wbs_dat = VTIM;              end
            S_HVLEN: begin wbs_adr = 12'h010; wbs_dat = HVLEN;             end
            S_VBAR : begin wbs_adr = 12'h014; wbs_dat = FB_BASE;           end
            default: begin wbs_adr = 12'h000; wbs_dat = CTRL_CFG | {31'h0, en_q}; end
        endcase
    end

    // The core's ack_o/rty_o/err_o registers have no reset and feed back on themselves
    // (ack <= ... & ~ack), so they only settle to 0 once the strobe has been low for a clock.
    // Keep the strobe low for 3 clocks after reset (also removes X in simulation).
    reg  [1:0] warm;
    wire wbs_act = (st != S_RUN) && (warm == 2'd3);   // strobe while a write is pending

    always @(posedge clk_i) begin
        if (rst_i) warm <= 2'd0;
        else if (warm != 2'd3) warm <= warm + 2'd1;
    end

    always @(posedge clk_i) begin
        if (rst_i) begin
            st   <= S_HTIM;
            en_q <= 1'b0;
        end else begin
            case (st)
                S_HTIM : if (wbs_ack) st <= S_VTIM;
                S_VTIM : if (wbs_ack) st <= S_HVLEN;
                S_HVLEN: if (wbs_ack) st <= S_VBAR;
                S_VBAR : if (wbs_ack) st <= S_CTRL;   // CTRL is written with VEN = en_q (=0 after reset)
                S_CTRL : if (wbs_ack) st <= S_RUN;    // the core answers with RTY (no ACK) while it is
                                                      // mid-burst; the strobe simply stays up until it ACKs
                S_RUN  : if (enable_i != en_q) begin
                             en_q <= enable_i;
                             st   <= S_CTRL;
                         end
                default: st <= S_HTIM;
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // the OpenCores core
    //--------------------------------------------------------------------------
    wire [31:0] core_dat_i = GRAY ? {8'h00, wbm_dat_i[7:0], wbm_dat_i[7:0], wbm_dat_i[7:0]}
                                  : wbm_dat_i;

    wire        core_hsync, core_vsync, core_csync, core_blank, core_pclk_o;
    wire [7:0]  core_r, core_g, core_b;
    wire [2:0]  wbm_cti;
    wire [1:0]  wbm_bte;

    vga_enh_top #(
        .ARST_LVL         (1'b0),      // rst_i of the core is active LOW
        .LINE_FIFO_AWIDTH (7)
    ) u_vga_core (
        .wb_clk_i   (clk_i),
        .wb_rst_i   (rst_i),
        .rst_i      (~rst_i),
        .wb_inta_o  (irq_o),

        // internal register slave (hard-wired programming FSM)
        .wbs_adr_i  (wbs_adr),
        .wbs_dat_i  (wbs_dat),
        .wbs_dat_o  (wbs_dat_o),
        .wbs_sel_i  (4'hF),
        .wbs_we_i   (1'b1),
        .wbs_stb_i  (wbs_act),
        .wbs_cyc_i  (wbs_act),
        .wbs_ack_o  (wbs_ack),
        .wbs_rty_o  (wbs_rty),
        .wbs_err_o  (wbs_err),

        // frame-buffer master
        .wbm_adr_o  (wbm_adr_o),
        .wbm_dat_i  (core_dat_i),
        .wbm_cti_o  (wbm_cti),
        .wbm_bte_o  (wbm_bte),
        .wbm_sel_o  (wbm_sel_o),
        .wbm_we_o   (wbm_we_o),
        .wbm_stb_o  (wbm_stb_o),
        .wbm_cyc_o  (wbm_cyc_o),
        .wbm_ack_i  (wbm_ack_i),
        .wbm_err_i  (wbm_err_i),

        .clk_p_i      (clk_pix_i),
        .clk_p_o      (core_pclk_o),
        .hsync_pad_o  (core_hsync),
        .vsync_pad_o  (core_vsync),
        .csync_pad_o  (core_csync),
        .blank_pad_o  (core_blank),
        .r_pad_o      (core_r),
        .g_pad_o      (core_g),
        .b_pad_o      (core_b)
    );

    assign wbm_dat_o = 32'h0000_0000;   // read-only master

    //--------------------------------------------------------------------------
    // output stage: force black outside the picture (no BLANK pin on the board)
    //--------------------------------------------------------------------------
    always @(posedge clk_pix_i) begin
        vga_hsync_o <= core_hsync;
        vga_vsync_o <= core_vsync;
        vga_r_o     <= core_blank ? 8'h00 : core_r;
        vga_g_o     <= core_blank ? 8'h00 : core_g;
        vga_b_o     <= core_blank ? 8'h00 : core_b;
    end

endmodule
