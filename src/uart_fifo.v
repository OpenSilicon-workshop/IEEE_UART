// Tiny 4-entry synchronous FIFO.
`default_nettype none
module uart_fifo #(parameter W = 8) (
    input  wire         clk,
    input  wire         rst_n,
    input  wire         push,
    input  wire [W-1:0] din,
    input  wire         pop,
    output wire [W-1:0] dout,
    output wire         empty,
    output wire         full,
    output wire [2:0]   count
);
    reg [W-1:0] mem [0:3];
    reg [1:0]   wp, rp;
    reg [2:0]   cnt;

    assign empty = (cnt == 3'd0);
    assign full  = (cnt == 3'd4);
    assign count = cnt;
    assign dout  = mem[rp];

    wire do_push = push && !full;
    wire do_pop  = pop  && !empty;

    always @(posedge clk) begin
        if (!rst_n) begin
            wp <= 2'd0; rp <= 2'd0; cnt <= 3'd0;
        end else begin
            if (do_push) begin mem[wp] <= din; wp <= wp + 2'd1; end
            if (do_pop)  rp <= rp + 2'd1;
            cnt <= cnt + {2'b0, do_push} - {2'b0, do_pop};
        end
    end
endmodule
