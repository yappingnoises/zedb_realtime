`timescale 1ns/1ps

module tb_wb_ram;
    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg [31:0] adr_i = 0;
    reg [31:0] dat_i = 0;
    wire [31:0] dat_o;
    reg we_i = 0;
    reg [3:0] sel_i = 4'b1111;
    reg stb_i = 0;
    wire ack_o;
    reg cyc_i = 0;

    wb_ram #(.DEPTH_WIDTH(4)) dut (
        .clk(clk), .adr_i(adr_i), .dat_i(dat_i), .dat_o(dat_o),
        .we_i(we_i), .sel_i(sel_i), .stb_i(stb_i), .ack_o(ack_o),
        .cyc_i(cyc_i)
    );

    task wb_write(input [31:0] address, input [31:0] data, input [3:0] select);
        begin
            @(negedge clk);
            adr_i = address; dat_i = data; sel_i = select;
            we_i = 1'b1; cyc_i = 1'b1; stb_i = 1'b1;
            @(posedge clk);
            #1;
            if (!ack_o) $fatal(1, "write was not acknowledged");
            @(negedge clk);
            cyc_i = 1'b0; stb_i = 1'b0; we_i = 1'b0;
        end
    endtask

    task wb_read(input [31:0] address, input [31:0] expected);
        begin
            @(negedge clk);
            adr_i = address; cyc_i = 1'b1; stb_i = 1'b1;
            @(posedge clk);
            #1;
            if (!ack_o) $fatal(1, "read was not acknowledged");
            if (dat_o !== expected)
                $fatal(1, "read 0x%08x, expected 0x%08x", dat_o, expected);
            @(negedge clk);
            cyc_i = 1'b0; stb_i = 1'b0;
        end
    endtask

    initial begin
        wb_write(32'h0000_0000, 32'h1122_3344, 4'b1111);
        wb_read(32'h0000_0000, 32'h1122_3344);
        wb_write(32'h0000_0000, 32'h0000_AA00, 4'b0010);
        wb_read(32'h0000_0000, 32'h1122_AA44);
        wb_write(32'h0000_003c, 32'hdead_beef, 4'b1111);
        wb_read(32'h0000_003c, 32'hdead_beef);
        $display("wb_ram tests passed");
        $finish;
    end
endmodule
