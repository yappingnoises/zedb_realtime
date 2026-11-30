`timescale 1ns / 1ps

module wb_ram #
(
    parameter DATA_WIDTH   = 32,
    parameter ADDR_WIDTH   = 32,
    parameter DEPTH_WIDTH  = 16, // 2^16 = 65,536 words (256 KB)
    parameter SELECT_WIDTH = (DATA_WIDTH/8),
    parameter INIT_FILE    = ""
)
(
    input  wire                    clk,
    input  wire [ADDR_WIDTH-1:0]   adr_i,
    input  wire [DATA_WIDTH-1:0]   dat_i,
    output wire [DATA_WIDTH-1:0]   dat_o,
    input  wire                    we_i,
    input  wire [SELECT_WIDTH-1:0] sel_i,
    input  wire                    stb_i,
    output wire                    ack_o,
    input  wire                    cyc_i
);

parameter WORD_WIDTH = SELECT_WIDTH;
parameter WORD_SIZE  = DATA_WIDTH/WORD_WIDTH;

reg [DATA_WIDTH-1:0] dat_o_reg = {DATA_WIDTH{1'b0}};
reg ack_o_reg = 1'b0;

// Control BRAM inference and disable invalid cascade chains
(* ram_style = "block" *)
(* cascade_height = 1 *)
reg [DATA_WIDTH-1:0] mem[(2**DEPTH_WIDTH)-1:0];

// Extract word index (adr_i[18:2] for DEPTH_WIDTH=17)
wire [DEPTH_WIDTH-1:0] adr_i_valid = adr_i[DEPTH_WIDTH+1 : 2];

assign dat_o = dat_o_reg;
assign ack_o = ack_o_reg;

integer i;

initial begin
    if (INIT_FILE != "")
        $readmemh(INIT_FILE, mem);
end

always @(posedge clk) begin
    ack_o_reg <= 1'b0;
    if (cyc_i & stb_i & ~ack_o) begin
        for (i = 0; i < WORD_WIDTH; i = i + 1) begin
            if (we_i & sel_i[i]) begin
                mem[adr_i_valid][WORD_SIZE*i +: WORD_SIZE] <= dat_i[WORD_SIZE*i +: WORD_SIZE];
            end
            dat_o_reg[WORD_SIZE*i +: WORD_SIZE] <= mem[adr_i_valid][WORD_SIZE*i +: WORD_SIZE];
        end
        ack_o_reg <= 1'b1;
    end
end

endmodule