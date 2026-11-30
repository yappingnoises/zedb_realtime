`timescale 1ns / 1ps

//==============================================================================
// axi4_lite_instr_slave - AXI4-Lite slave for MicroBlaze V instruction fetch
// (MicroBlaze V AXI4-Lite master M_AXI_IP -> instruction read-only memory)
//
// Read-only, single outstanding transaction. INIT_FILE is a $readmemh image
// with one 32-bit word per line (see scripts/build_firmware.sh).
//==============================================================================
module axi4_lite_instr_slave #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter DEPTH      = 16384,
    parameter INIT_FILE  = ""
)(
    input  wire                    clk,
    input  wire                    rst,
    input  wire [ADDR_WIDTH-1:0] araddr,
    input  wire [2:0]             arprot,
    input  wire                    arvalid,
    output reg                     arready,
    output reg                     rvalid,
    output reg [DATA_WIDTH-1:0]  rdata,
    output reg [1:0]              rresp,
    input  wire                    rready
);

    localparam INDEX_BITS = $clog2(DEPTH);

    reg [DATA_WIDTH-1:0] mem[0:DEPTH-1];

    initial begin
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        if (rst) begin
            arready <= 1'b1;
            rvalid  <= 1'b0;
            rdata   <= {DATA_WIDTH{1'b0}};
            rresp   <= 2'b0;
        end else begin
            if (arready && arvalid) begin
                arready <= 1'b0;
                rvalid  <= 1'b1;
                rdata   <= mem[araddr[INDEX_BITS+1:2]];
                rresp   <= 2'b0;
            end else if (rvalid && rready) begin
                rvalid  <= 1'b0;
                arready <= 1'b1;
            end
        end
    end

endmodule
