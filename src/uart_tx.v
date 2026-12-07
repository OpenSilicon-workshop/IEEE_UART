// UART transmitter. Frame starts are aligned to tick16 so every bit is exactly 16 ticks.
// nbits_m5: 0..3 -> 5..8 data bits.  Parity bit = XOR(data) ^ parity_odd.
`default_nettype none
module uart_tx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       tick16,
    input  wire [1:0] nbits_m5,
    input  wire       parity_en,
    input  wire       parity_odd,
    input  wire       stop2,
    input  wire       in_valid,   // FIFO not empty
    input  wire [7:0] in_data,    // FIFO head
    input  wire       cts_ok,     // flow control permits a new frame
    output wire       in_pop,     // pulse: byte consumed from FIFO
    output reg        tx,
    output wire       busy
);
    localparam IDLE = 3'd0, START = 3'd1, DATA = 3'd2, PAR = 3'd3, STOP1 = 3'd4, STOP2 = 3'd5;

    reg [2:0] state;
    reg [3:0] tcnt;
    reg [2:0] bcnt;
    reg [7:0] sh;
    reg       par;

    wire [2:0] last    = {1'b0, nbits_m5} + 3'd4;      // index of last data bit
    wire       bit_end = tick16 && (tcnt == 4'd15);

    assign in_pop = (state == IDLE) && in_valid && cts_ok && tick16;
    assign busy   = (state != IDLE);

    always @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; tx <= 1'b1; tcnt <= 4'd0; bcnt <= 3'd0; sh <= 8'd0; par <= 1'b0;
        end else begin
            if (tick16) tcnt <= tcnt + 4'd1;           // wraps 15 -> 0
            case (state)
                IDLE: begin
                    tx   <= 1'b1;
                    tcnt <= 4'd0;
                    if (in_pop) begin
                        sh    <= in_data;
                        tx    <= 1'b0;                 // start bit
                        state <= START;
                    end
                end
                START: if (bit_end) begin
                    tx    <= sh[0];
                    par   <= parity_odd ^ sh[0];
                    sh    <= {1'b0, sh[7:1]};
                    bcnt  <= 3'd0;
                    state <= DATA;
                end
                DATA: if (bit_end) begin
                    if (bcnt == last) begin
                        if (parity_en) begin tx <= par; state <= PAR; end
                        else           begin tx <= 1'b1; state <= STOP1; end
                    end else begin
                        tx   <= sh[0];
                        par  <= par ^ sh[0];
                        sh   <= {1'b0, sh[7:1]};
                        bcnt <= bcnt + 3'd1;
                    end
                end
                PAR:   if (bit_end) begin tx <= 1'b1; state <= STOP1; end
                STOP1: if (bit_end) state <= stop2 ? STOP2 : IDLE;
                STOP2: if (bit_end) state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
