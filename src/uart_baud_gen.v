// Baud generator: emits a 1-cycle tick16 pulse every `div` clocks (16x oversampling tick).
// baud = f_clk / (16 * div).  50 MHz, div=27 -> 115740 baud (+0.46 % vs 115200).
`default_nettype none
module uart_baud_gen (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [15:0] div,
    output reg         tick16
);
    reg  [15:0] cnt;
    wire [16:0] nxt = {1'b0, cnt} + 17'd1;

    always @(posedge clk) begin
        if (!rst_n) begin
            cnt    <= 16'd0;
            tick16 <= 1'b0;
        end else if (nxt >= {1'b0, div}) begin
            cnt    <= 16'd0;
            tick16 <= 1'b1;
        end else begin
            cnt    <= cnt + 16'd1;
            tick16 <= 1'b0;
        end
    end
endmodule
