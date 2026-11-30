`timescale 1ns / 1ps
//==============================================================================
// stream_laplacian_top - real-time 3 x 3 Laplacian for a streaming pixel source
//
//   in_*  : 8-bit pixel stream with per-row (in_eol) and end-of-frame (in_eof)
//           delimiters.  Every pixel is accepted with a in_valid/in_ready
//           handshake, so a source may stall at any time.
//   out_* : filtered pixel stream (one pixel per accepted frame write).
//   wbm_* : Wishbone master (arbiter master 1) that writes every filtered
//           pixel into the shared frame buffer at
//               RAM_BASE + 4 * (row * IMG_WIDTH + col)
//           A 256 x 256 frame therefore fills the whole 64K-word RAM exactly.
//
// Window handling
//   Three line buffers hold rows R-2, R-1 and R.  When row R completes, the
//   (top, mid, bottom) window is snapshotted into one of two ping-pong banks
//   so row R-1 can be filtered while row R+1 arrives.  The top row of the
//   first output row and the bottom row of the last output row are replicated,
//   so W x H input pixels always produce exactly W x H output pixels.
//
// Frame writes
//   Only one Wishbone write is outstanding at a time: the emitter waits for
//   the ack of pixel N before presenting pixel N+1, so no filtered pixel is
//   dropped.  The write path therefore sets the throughput limit, and the
//   source is expected to pace itself (the webcam replay source does) or use
//   in_ready back-pressure.
//==============================================================================
module stream_laplacian_top #(
    parameter DATA_WIDTH = 8,
    parameter IMG_WIDTH  = 256,
    parameter IMG_HEIGHT = 256,
    parameter [31:0] RAM_BASE = 32'h0000_0000
)(
    input  wire                    clk,
    input  wire                    rst,
    input  wire                    start_i,

    input  wire                    in_valid,
    output wire                    in_ready,
    input  wire                    in_eol,
    input  wire                    in_eof,
    input  wire [DATA_WIDTH-1:0]   in_pixel,

    output reg                     out_valid,
    output reg                     out_eol,
    output reg                     out_eof,
    output reg  [DATA_WIDTH-1:0]   out_pixel,

    // Wishbone master (frame write) - arbiter master 1 slot
    output reg  [31:0]             wbm_adr_o,
    output reg  [31:0]             wbm_dat_o,
    output reg                     wbm_we_o,
    output wire [3:0]              wbm_sel_o,
    output reg                     wbm_stb_o,
    output reg                     wbm_cyc_o,
    input  wire                    wbm_ack_i,
    input  wire [31:0]             wbm_dat_i
);

    localparam integer MAXV = (1 << DATA_WIDTH) - 1;

    // incoming frame line buffers
    reg [DATA_WIDTH-1:0] rowA [0:IMG_WIDTH-1];   // row R-2
    reg [DATA_WIDTH-1:0] rowB [0:IMG_WIDTH-1];   // row R-1
    reg [DATA_WIDTH-1:0] rowC [0:IMG_WIDTH-1];   // row R

    // ping-pong window snapshots
    reg [DATA_WIDTH-1:0] ba0 [0:IMG_WIDTH-1];
    reg [DATA_WIDTH-1:0] ba1 [0:IMG_WIDTH-1];
    reg [DATA_WIDTH-1:0] ba2 [0:IMG_WIDTH-1];
    reg [DATA_WIDTH-1:0] bb0 [0:IMG_WIDTH-1];
    reg [DATA_WIDTH-1:0] bb1 [0:IMG_WIDTH-1];
    reg [DATA_WIDTH-1:0] bb2 [0:IMG_WIDTH-1];

    integer in_row;
    integer in_col;
    integer em_col;
    integer em_row;

    reg     em_busy;        // emitter active
    reg     em_bank;        // bank being read
    reg     last_bank;      // bank of the most recent snapshot
    reg     q_valid;        // one snapshot waiting to be emitted
    reg     q_bank;
    integer q_row;
    reg     final_pending;  // last row still to snapshot after in_eof
    reg     wr_busy;        // Wishbone write in flight

    reg [DATA_WIDTH-1:0] w_top, w_mid, w_bot, w_left, w_right;
    reg signed [31:0]    w_sum;
    reg [DATA_WIDTH-1:0] w_out;

    // Pipeline stage inserted between the line-buffer window taps and the
    // filtered output register / Wishbone write.  The emitter used to complete
    // the whole path (em_col -> RAM tap read -> Laplacian sum -> output reg) in
    // a single clock, which missed the 10 ns (100 MHz) timing budget; cutting
    // the path with this register boundary gives the placer a shorter critical
    // path and lets the design meet timing closure.
    reg [DATA_WIDTH-1:0] em_w0_q, em_w1_q, em_w2_q, em_w3_q, em_w4_q;
    reg                  em_f_vld;
    reg                  em_f_eol;
    reg                  em_f_eof;
    reg [31:0]          em_f_adr;

    integer xi;

    assign wbm_sel_o = 4'b1111;

    // The free bank must not be overwritten while a snapshot is still queued
    // (a queued snapshot owns ~last_bank until the emitter takes it), and the
    // deferred final row holds off new input until its snapshot is taken.
    assign in_ready = ~(q_valid | final_pending);

    always @(posedge clk) begin
        if (rst || start_i) begin
            in_row       <= 0;
            in_col       <= 0;
            em_row       <= 0;
            em_col       <= 0;
            em_busy      <= 1'b0;
            em_bank      <= 1'b0;
            last_bank    <= 1'b0;
            q_valid      <= 1'b0;
            q_bank       <= 1'b0;
            q_row        <= 0;
            final_pending<= 1'b0;
            wr_busy      <= 1'b0;

            em_f_vld     <= 1'b0;
            em_f_eol     <= 1'b0;
            em_f_eof     <= 1'b0;
            em_f_adr     <= 32'h0;

            out_valid    <= 1'b0;
            out_eol      <= 1'b0;
            out_eof      <= 1'b0;
            out_pixel    <= {DATA_WIDTH{1'b0}};

            wbm_adr_o    <= 32'h0;
            wbm_dat_o    <= 32'h0;
            wbm_we_o     <= 1'b0;
            wbm_stb_o    <= 1'b0;
            wbm_cyc_o    <= 1'b0;
        end else begin
            out_valid <= 1'b0;
            out_eol   <= 1'b0;
            out_eof   <= 1'b0;

            //------------------------------------------------------------------
            // finish the outstanding frame write
            //------------------------------------------------------------------
            if (wr_busy && wbm_ack_i) begin
                wr_busy   <= 1'b0;
                wbm_cyc_o <= 1'b0;
                wbm_stb_o <= 1'b0;
                wbm_we_o  <= 1'b0;
            end

            //------------------------------------------------------------------
            // input side: line buffers + window snapshot
            //------------------------------------------------------------------
            if (in_valid && in_ready) begin
                if (in_eol) begin
                    // snapshot the window for output row R-1
                    if (in_row >= 1) begin
                        for (xi = 0; xi < IMG_WIDTH; xi = xi + 1) begin
                            // write the free bank (the one not holding the
                            // previous snapshot / current emission)
                            if (last_bank) begin
                                if (in_row == 1) begin
                                    ba0[xi] <= rowB[xi];
                                    ba1[xi] <= rowB[xi];
                                end else begin
                                    ba0[xi] <= rowA[xi];
                                    ba1[xi] <= rowB[xi];
                                end
                                ba2[xi] <= (xi == IMG_WIDTH-1) ? in_pixel : rowC[xi];
                            end else begin
                                if (in_row == 1) begin
                                    bb0[xi] <= rowB[xi];
                                    bb1[xi] <= rowB[xi];
                                end else begin
                                    bb0[xi] <= rowA[xi];
                                    bb1[xi] <= rowB[xi];
                                end
                                bb2[xi] <= (xi == IMG_WIDTH-1) ? in_pixel : rowC[xi];
                            end
                        end
                        q_valid   <= 1'b1;
                        q_bank    <= ~last_bank;
                        q_row     <= in_row - 1;
                        last_bank <= ~last_bank;
                    end

                    // complete rowC with the pixel arriving on this clock
                    rowC[IMG_WIDTH-1] <= in_pixel;

                    // shift the line buffers down (rowC's last pixel is arriving
                    // on this very clock, so substitute it explicitly)
                    for (xi = 0; xi < IMG_WIDTH; xi = xi + 1) begin
                        rowA[xi] <= rowB[xi];
                        rowB[xi] <= (xi == IMG_WIDTH-1) ? in_pixel : rowC[xi];
                    end

                    if (in_eof) begin
                        in_row        <= 0;
                        final_pending <= (in_row >= 1);
                    end else begin
                        in_row <= in_row + 1;
                    end
                    in_col <= 0;
                end else begin
                    rowC[in_col] <= in_pixel;
                    in_col       <= in_col + 1;
                end
            end

            //------------------------------------------------------------------
            // output side: emit one filtered pixel, then wait for its write
            //------------------------------------------------------------------
            if (em_busy) begin
                // capture only when no captured pixel is still waiting to be
                // computed / issued (capture and issue are mutually exclusive:
                // issue consumes the captured pixel one cycle after capture)
                if (!wr_busy && !em_f_vld) begin
                    if (em_bank) begin
                        w_top   = bb0[em_col];
                        w_mid   = bb1[em_col];
                        w_bot   = bb2[em_col];
                        w_left  = (em_col > 0) ? bb1[em_col-1] : bb1[em_col];
                        w_right = (em_col < IMG_WIDTH-1) ? bb1[em_col+1] : bb1[em_col];
                    end else begin
                        w_top   = ba0[em_col];
                        w_mid   = ba1[em_col];
                        w_bot   = ba2[em_col];
                        w_left  = (em_col > 0) ? ba1[em_col-1] : ba1[em_col];
                        w_right = (em_col < IMG_WIDTH-1) ? ba1[em_col+1] : ba1[em_col];
                    end

                    // pipeline capture stage: register the window taps plus the
                    // pending-write metadata so the long path from the emitter
                    // column register through the RAM taps, the Laplacian sum and
                    // the output registers is cut by a flop boundary
                    em_w0_q <= w_top;
                    em_w1_q <= w_mid;
                    em_w2_q <= w_bot;
                    em_w3_q <= w_left;
                    em_w4_q <= w_right;
                    em_f_vld <= 1'b1;
                    em_f_eol <= (em_col == IMG_WIDTH-1);
                    em_f_eof <= (em_row == IMG_HEIGHT-1) && (em_col == IMG_WIDTH-1);
                    em_f_adr <= RAM_BASE + (em_row * IMG_WIDTH + em_col) * 4;

                    if (em_col == IMG_WIDTH-1) begin
                        em_busy <= 1'b0;
                        em_col  <= 0;
                    end else begin
                        em_col <= em_col + 1;
                    end
                end
            end else if (q_valid) begin
                em_busy <= 1'b1;
                em_bank <= q_bank;
                em_row  <= q_row;
                em_col  <= 0;
                q_valid <= 1'b0;
            end else if (final_pending) begin
                // last output row: bottom row replicated (rowC still holds H-1)
                for (xi = 0; xi < IMG_WIDTH; xi = xi + 1) begin
                    if (last_bank) begin
                        ba0[xi] <= rowA[xi];
                        ba1[xi] <= rowB[xi];
                        ba2[xi] <= rowC[xi];
                    end else begin
                        bb0[xi] <= rowA[xi];
                        bb1[xi] <= rowB[xi];
                        bb2[xi] <= rowC[xi];
                    end
                end
                q_valid       <= 1'b1;
                q_bank        <= ~last_bank;
                q_row         <= IMG_HEIGHT - 1;
                last_bank     <= ~last_bank;
                final_pending <= 1'b0;
            end

            //------------------------------------------------------------------
            // output side: compute the filtered pixel from the registered
            // window taps and issue the frame-buffer write.  (Runs one cycle
            // after the capture stage above so the output registers and the
            // Wishbone write are fed through the registered taps.)
            //------------------------------------------------------------------
            if (em_f_vld) begin
                w_sum = (em_w1_q * 4) - (em_w0_q + em_w2_q + em_w3_q + em_w4_q);
                if (w_sum < 0)
                    w_out = {DATA_WIDTH{1'b0}};
                else if (w_sum > MAXV)
                    w_out = MAXV[DATA_WIDTH-1:0];
                else
                    w_out = w_sum[DATA_WIDTH-1:0];

                out_valid <= 1'b1;
                out_pixel <= w_out;
                out_eol   <= em_f_eol;
                out_eof   <= em_f_eof;

                wbm_cyc_o <= 1'b1;
                wbm_stb_o <= 1'b1;
                wbm_we_o  <= 1'b1;
                wbm_adr_o <= em_f_adr;
                wbm_dat_o <= {{(32-DATA_WIDTH){1'b0}}, w_out};
                wr_busy   <= 1'b1;
                em_f_vld  <= 1'b0;
            end
        end
    end

    // wbm_dat_i (read data) is unused: this master only writes.
endmodule
