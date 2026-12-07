// UART receiver: 2-flop synchronizer, falling-edge start detect, 3-sample majority vote
// near bit centre, start-bit validation, parity / framing error and break detection.
`default_nettype none
module uart_rx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       tick16,
    input  wire       rx_in,
    input  wire [1:0] nbits_m5,
    input  wire       parity_en,
    input  wire       parity_odd,
    output reg        valid,      // 1-cycle pulse: a frame finished
    output reg  [7:0] data,
    output reg        ferr,
    output reg        perr,
    output reg        brk
);
    localparam IDLE = 3'd0, START = 3'd1, DATA = 3'd2, PAR = 3'd3, STOP = 3'd4;

    reg [2:0] state;
    reg [3:0] tcnt;
    reg [2:0] bcnt;
    reg [2:0] smp;        // last samples, smp[0] = previous tick
    reg [1:0] sync;
    reg [7:0] sh;
    reg       pacc, perr_r;

    wire rx_s    = sync[1];
    wire maj     = (smp[1] & smp[0]) | (smp[1] & rx_s) | (smp[0] & rx_s);
    wire [2:0] last = {1'b0, nbits_m5} + 3'd4;

    always @(posedge clk) begin
        if (!rst_n) begin
            sync <= 2'b11; smp <= 3'b111; state <= IDLE; tcnt <= 4'd0; bcnt <= 3'd0;
            sh <= 8'd0; pacc <= 1'b0; perr_r <= 1'b0;
            valid <= 1'b0; data <= 8'd0; ferr <= 1'b0; perr <= 1'b0; brk <= 1'b0;
        end else begin
            sync  <= {sync[0], rx_in};
            valid <= 1'b0;
            brk   <= 1'b0;
            if (tick16) begin
                smp  <= {smp[1:0], rx_s};
                tcnt <= tcnt + 4'd1;
                case (state)
                    IDLE: if (smp[0] && !rx_s) begin      // falling edge
                        state <= START;
                        tcnt  <= 4'd1;
                    end
                    START: if (tcnt == 4'd8) begin
                        if (!maj) begin
                            state <= DATA; bcnt <= 3'd0; sh <= 8'd0; pacc <= 1'b0; perr_r <= 1'b0;
                        end else state <= IDLE;            // glitch, reject
                    end
                    DATA: if (tcnt == 4'd8) begin
                        sh[bcnt] <= maj;
                        pacc     <= pacc ^ maj;
                        if (bcnt == last) state <= parity_en ? PAR : STOP;
                        else              bcnt  <= bcnt + 3'd1;
                    end
                    PAR: if (tcnt == 4'd8) begin
                        perr_r <= (maj != (pacc ^ parity_odd));
                        state  <= STOP;
                    end
                    STOP: if (tcnt == 4'd8) begin
                        valid <= 1'b1;
                        data  <= sh;
                        ferr  <= ~maj;
                        perr  <= perr_r;
                        brk   <= ~maj & (sh == 8'd0);
                        state <= IDLE;                     // re-arm only on next falling edge
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
endmodule
