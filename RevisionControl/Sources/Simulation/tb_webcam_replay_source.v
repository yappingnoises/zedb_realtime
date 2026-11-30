`timescale 1ns / 1ps
//==============================================================================
// tb_webcam_replay_source - unit test for the host-capture replay source.
//
// Fills the source ROM with a known byte-packed 8x8 pattern, enables the
// source and checks two consecutive frames: byte order within each 32-bit
// word, row delimiters, one end-of-frame per frame, and the inter-frame gap.
//==============================================================================
module tb_webcam_replay_source;

    reg clk = 1'b0;
    always #5 clk = ~clk;   // 100 MHz

    reg rst = 1'b1;
    reg enable = 1'b0;

    wire       in_valid;
    wire       in_ready = 1'b1;   // consumer is always ready
    wire       in_eol;
    wire       in_eof;
    wire [7:0] in_pixel;

    localparam W = 8;
    localparam H = 8;
    localparam N = W * H;

    webcam_replay_source #(
        .IMG_WIDTH (W),
        .IMG_HEIGHT(H),
        .PIXEL_DIV (2),
        .FRAME_GAP (32),
        .INIT_FILE (""),
        .ROM_WORDS (N / 4)
    ) dut (
        .clk      (clk),
        .rst      (rst),
        .enable_i (enable),
        .in_valid (in_valid),
        .in_ready (in_ready),
        .in_eol   (in_eol),
        .in_eof   (in_eof),
        .in_pixel (in_pixel)
    );

    // known pattern: pixel k = (k*7 + 3) & 0xff, packed 4 per word
    function [7:0] pat(input integer k);
        pat = (k * 7 + 3) & 8'hff;
    endfunction

    integer i;
    initial begin
        for (i = 0; i < N / 4; i = i + 1) begin
            dut.rom[i] = { pat(i*4+3), pat(i*4+2), pat(i*4+1), pat(i*4+0) };
        end
    end

    integer pix_idx   = 0;   // index within the current frame
    integer frames    = 0;
    integer eol_count = 0;
    integer idle      = 0;
    integer gap_seen  = -1;
    reg     seen_eof  = 1'b0;
    integer errors    = 0;

    always @(posedge clk) begin
        if (in_valid) begin
            if (seen_eof && (frames == 1) && (gap_seen <= 0))
                gap_seen = idle;

            if (in_pixel !== pat(pix_idx)) begin
                $display("FAIL: pixel %0d = %0d, expected %0d",
                         pix_idx, in_pixel, pat(pix_idx));
                errors = errors + 1;
            end
            if (in_eol !== ((pix_idx % W) == (W - 1))) begin
                $display("FAIL: eol at pixel %0d", pix_idx);
                errors = errors + 1;
            end
            if (in_eof !== (pix_idx == (N - 1))) begin
                $display("FAIL: eof at pixel %0d", pix_idx);
                errors = errors + 1;
            end
            if (in_eol) eol_count = eol_count + 1;

            if (pix_idx == (N - 1)) begin
                frames  = frames + 1;
                pix_idx = 0;
                seen_eof = 1'b1;
            end else begin
                pix_idx = pix_idx + 1;
            end
            idle = 0;
        end else begin
            idle = idle + 1;
        end
    end

    initial begin
        $display("tb_webcam_replay_source: reset");
        repeat (4) @(negedge clk);
        rst = 1'b0;
        @(negedge clk);

        // arm the source
        enable = 1'b1;
        @(negedge clk);
        enable = 1'b0;

        // two frames at ~4 clocks/pixel plus a 32-clock gap, with ample margin
        repeat (2 * N * 16 + 512) @(negedge clk);

        if (frames < 2) begin
            $display("FAIL: only %0d frames completed", frames);
            errors = errors + 1;
        end
        if (eol_count < 2 * H) begin
            $display("FAIL: eol pulses = %0d, expected at least %0d", eol_count, 2 * H);
            errors = errors + 1;
        end
        if (gap_seen < 32) begin
            $display("FAIL: inter-frame gap = %0d clocks, expected >= 32", gap_seen);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("tb_webcam_replay_source: PASSED! %0d frames, gap=%0d clocks, byte order/delimiters OK",
                     frames, gap_seen);
            $finish;
        end else begin
            $fatal(1, "tb_webcam_replay_source: FAILED with %0d errors", errors);
        end
    end

endmodule
