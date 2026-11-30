`timescale 1ns / 1ps
//==============================================================================
// webcam_replay_source - replay a stored webcam frame as a pixel stream
//
// This is the host-capture route for the USB-webcam branch: a frame grabbed on
// the PC (scripts/webcam_capture.py) is stored byte-packed in a small ROM and
// replayed into stream_laplacian_top through exactly the same in_* contract a
// real camera capture block will use.  That lets the whole camera -> Laplacian
// -> frame buffer -> VGA path be built, simulated and programmed without any
// camera hardware attached to the board.
//
//   ROM layout : 4 pixels per 32-bit word, little-endian byte lanes
//                (pixel 4k in bits [7:0], 4k+1 in [15:8], ...).  A 256 x 256
//                frame is 16384 words (64 KiB) instead of a full 64K-word
//                frame buffer, so it fits next to the frame buffer in BRAM.
//   Output     : in_valid/in_ready handshake, one pixel per handshake, with
//                in_eol on the last pixel of every row and in_eof on the last
//                pixel of the frame.  Frames repeat forever with FRAME_GAP
//                idle clocks between them (the vertical-blank interval the
//                filter needs for its last-row snapshot).
//
// PIXEL_DIV paces the source (one pixel every PIXEL_DIV clocks).  It only sets
// the maximum rate; in_ready back-pressure slows it down further if the
// filter's Wishbone frame writes cannot keep up.
//==============================================================================
module webcam_replay_source #(
    parameter IMG_WIDTH  = 256,
    parameter IMG_HEIGHT = 256,
    parameter PIXEL_DIV  = 4,                                   // clocks per pixel
    parameter FRAME_GAP  = 512,                                 // idle clocks between frames
    parameter INIT_FILE  = "webcam_source.mem",
    parameter ROM_WORDS  = (IMG_WIDTH * IMG_HEIGHT + 3) / 4
)(
    input  wire       clk,
    input  wire       rst,
    input  wire       enable_i,     // level: run after the CPU arms the datapath

    output wire       in_valid,
    input  wire       in_ready,
    output wire       in_eol,
    output wire       in_eof,
    output wire [7:0] in_pixel
);

    localparam integer NPIX = IMG_WIDTH * IMG_HEIGHT;

    localparam [2:0] S_IDLE    = 3'd0,
                     S_FETCH   = 3'd1,
                     S_LOAD    = 3'd2,
                     S_PRESENT = 3'd3,
                     S_DELAY   = 3'd4,
                     S_GAP     = 3'd5;

    reg [2:0]  st;
    reg        run;
    integer    idx;         // pixel index in the frame, 0 .. NPIX-1
    integer    col;         // column, 0 .. IMG_WIDTH-1
    integer    wait_cnt;

    (* ram_style = "block" *)
    reg [31:0] rom [0:ROM_WORDS-1];
    reg [31:0] rom_addr;
    reg [31:0] rom_q;

    initial begin
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, rom);
    end

    always @(posedge clk)
        rom_q <= rom[rom_addr];

    assign in_valid = (st == S_PRESENT);
    assign in_pixel = rom_q[8 * idx[1:0] +: 8];
    assign in_eol   = (st == S_PRESENT) && (col == IMG_WIDTH - 1);
    assign in_eof   = (st == S_PRESENT) && (idx == NPIX - 1);

    always @(posedge clk) begin
        if (rst) begin
            st       <= S_IDLE;
            run      <= 1'b0;
            idx      <= 0;
            col      <= 0;
            wait_cnt <= 0;
            rom_addr <= 32'h0;
        end else begin
            if (enable_i)
                run <= 1'b1;

            case (st)
                S_IDLE: begin
                    if (run) begin
                        idx <= 0;
                        col <= 0;
                        st  <= S_FETCH;
                    end
                end

                S_FETCH: begin
                    rom_addr <= idx >> 2;
                    st       <= S_LOAD;
                end

                S_LOAD: begin
                    // rom_q is loaded on this edge (registered BRAM read)
                    st <= S_PRESENT;
                end

                S_PRESENT: begin
                    if (in_ready) begin
                        if (col == IMG_WIDTH - 1)
                            col <= 0;
                        else
                            col <= col + 1;

                        if (idx == NPIX - 1) begin
                            idx      <= 0;
                            col      <= 0;
                            wait_cnt <= FRAME_GAP;
                            st       <= S_GAP;
                        end else begin
                            idx      <= idx + 1;
                            wait_cnt <= (PIXEL_DIV > 1) ? (PIXEL_DIV - 1) : 0;
                            st       <= S_DELAY;
                        end
                    end
                end

                S_DELAY: begin
                    if (wait_cnt == 0)
                        st <= S_FETCH;
                    else
                        wait_cnt <= wait_cnt - 1;
                end

                S_GAP: begin
                    if (wait_cnt == 0)
                        st <= S_FETCH;
                    else
                        wait_cnt <= wait_cnt - 1;
                end

                default: st <= S_IDLE;
            endcase
        end
    end

endmodule
