`timescale 1ns / 1ps
//==============================================================================
// tb_stream_laplacian - streaming 3x3 Laplacian testbench.
//
// Streams a small (8x8) frame with an impulse at (4,4), models the Wishbone
// frame-write slave with a one-cycle ack, and checks that
//   * every input pixel is accepted through the in_valid/in_ready handshake,
//   * exactly W*H filtered pixels come out (including the last row/column),
//   * in_eol appears once per output row and in_eof exactly once,
//   * the isolated impulse produces the expected saturated response,
//   * every output pixel was written to the frame buffer at 4*(row*W+col).
//==============================================================================
module tb_stream_laplacian;

    reg clk = 1'b0;
    always #5 clk = ~clk;   // 100 MHz

    reg rst = 1'b1;
    reg start = 1'b0;
    reg in_valid = 1'b0;
    wire in_ready;
    reg in_eol   = 1'b0;
    reg in_eof   = 1'b0;
    reg [7:0] in_pixel = 8'd0;

    wire [31:0] wbm_adr;
    wire [31:0] wbm_dat_o;
    wire [31:0] wbm_dat_i = 32'h0;
    wire        wbm_we;
    wire [3:0]  wbm_sel;
    wire        wbm_stb;
    wire        wbm_cyc;
    wire        wbm_ack;

    wire out_valid;
    wire out_eol;
    wire out_eof;
    wire [7:0] out_pixel;

    localparam W = 8;
    localparam H = 8;

    // one-cycle Wishbone slave: ack while a transfer is requested
    assign wbm_ack = wbm_cyc & wbm_stb;

    reg [31:0] ram [0:W*H-1];
    reg [7:0]  got [0:W*H-1];
    integer    out_count = 0;
    integer    eol_count = 0;
    integer    eof_count = 0;

    always @(posedge clk) begin
        if (wbm_cyc && wbm_stb && wbm_we && wbm_ack)
            ram[wbm_adr[9:2]] <= wbm_dat_o;
        if (out_valid) begin
            got[out_count] <= out_pixel;
            out_count      <= out_count + 1;
            if (out_eol) eol_count <= eol_count + 1;
            if (out_eof) eof_count <= eof_count + 1;
        end
    end

    stream_laplacian_top #(
        .DATA_WIDTH(8),
        .IMG_WIDTH(W),
        .IMG_HEIGHT(H),
        .RAM_BASE(32'h0)
    ) dut (
        .clk       (clk),
        .rst       (rst),
        .start_i   (start),
        .in_valid  (in_valid),
        .in_ready  (in_ready),
        .in_eol    (in_eol),
        .in_eof    (in_eof),
        .in_pixel  (in_pixel),
        .out_valid (out_valid),
        .out_eol   (out_eol),
        .out_eof   (out_eof),
        .out_pixel (out_pixel),
        .wbm_adr_o (wbm_adr),
        .wbm_dat_o (wbm_dat_o),
        .wbm_dat_i (wbm_dat_i),
        .wbm_we_o  (wbm_we),
        .wbm_sel_o (wbm_sel),
        .wbm_stb_o (wbm_stb),
        .wbm_cyc_o (wbm_cyc),
        .wbm_ack_i (wbm_ack)
    );

    integer x, y, i;
    integer errors = 0;

    initial begin
        $display("tb_stream_laplacian: reset");
        repeat (4) @(negedge clk);
        rst = 1'b0;
        repeat (2) @(negedge clk);

        // stream the 8x8 frame through the in_valid/in_ready handshake.
        // Pixels are presented on a negedge and held across exactly one
        // posedge; in_ready is re-checked at the following negedge.
        for (y = 0; y < H; y = y + 1) begin
            for (x = 0; x < W; x = x + 1) begin
                @(negedge clk);
                while (!in_ready) @(negedge clk);

                in_valid = 1'b1;
                in_eol   = (x == W - 1);
                in_eof   = (x == W - 1) && (y == H - 1);
                in_pixel = (x == 4 && y == 4) ? 8'd100 : 8'd0;
            end
        end

        @(negedge clk);
        in_valid = 1'b0;
        in_eol   = 1'b0;
        in_eof   = 1'b0;

        // let the last row's snapshot/emission and its writes finish
        repeat (2000) @(negedge clk);

        if (out_count != W * H) begin
            $display("FAIL: output pixels = %0d, expected %0d", out_count, W * H);
            errors = errors + 1;
        end
        if (eol_count != H) begin
            $display("FAIL: eol pulses = %0d, expected %0d", eol_count, H);
            errors = errors + 1;
        end
        if (eof_count != 1) begin
            $display("FAIL: eof pulses = %0d, expected 1", eof_count);
            errors = errors + 1;
        end

        // impulse at (4,4): 4*100 - 0 = 400 -> saturated to 255
        if (got[4*W+4] !== 8'd255) begin
            $display("FAIL: impulse response = %0d, expected 255", got[4*W+4]);
            errors = errors + 1;
        end
        // neighbours of the impulse (center 0) clamp to 0
        for (i = 0; i < W * H; i = i + 1) begin
            if ((i != 4*W+4) && (got[i] !== 8'd0)) begin
                $display("FAIL: pixel %0d = %0d, expected 0", i, got[i]);
                errors = errors + 1;
            end
        end

        // every filtered pixel must be in the frame buffer at 4*(row*W+col)
        for (i = 0; i < W * H; i = i + 1) begin
            if (ram[i] !== {24'h0, got[i]}) begin
                $display("FAIL: frame buffer word %0d = %08x, expected %02x",
                         i, ram[i], got[i]);
                errors = errors + 1;
            end
        end

        if (errors == 0) begin
            $display("tb_stream_laplacian: PASSED! %0d pixels, %0d rows, 1 EOF, all written to the frame buffer",
                     out_count, eol_count);
            $finish;
        end else begin
            $fatal(1, "tb_stream_laplacian: FAILED with %0d errors", errors);
        end
    end

endmodule
