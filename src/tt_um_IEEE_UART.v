// Pro UART for TinyTapeout.
//   ui_in[2:0] addr   ui_in[3] WR strobe   ui_in[4] RD strobe
//   ui_in[5]   RX     ui_in[6] nCTS        ui_in[7] unused
//   uio[7:0]   8-bit bidirectional data bus (driven only while RD=1 and WR=0)
//   uo[0] TX  uo[1] nRTS  uo[2] IRQ  uo[3] TX_BUSY
//   uo[4] RX_AVAIL  uo[5] TX_READY  uo[6] OVERRUN  uo[7] ERR(head byte)
// Registers: 0 DATA, 1 STATUS (W1C bits 3,6), 2 CTRL, 3 BAUD_L, 4 BAUD_H
`default_nettype none
module tt_um_hadjer_IEEE_UART (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    wire [2:0] addr_in = ui_in[2:0];
    wire       wr_in   = ui_in[3];
    wire       rd_in   = ui_in[4];
    wire       rx_pin  = ui_in[5];
    wire       cts_n_in = ui_in[6];

    // ---- strobe synchronisers / edge detect ----
    reg [2:0] wr_sr, rd_sr;
    reg [1:0] cts_sr;
    reg [2:0] addr_l;
    wire wr_rise = wr_sr[1] & ~wr_sr[2];
    wire rd_rise = rd_sr[1] & ~rd_sr[2];
    wire rd_fall = ~rd_sr[1] & rd_sr[2];

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_sr <= 3'b0; rd_sr <= 3'b0; cts_sr <= 2'b0; addr_l <= 3'b0;
        end else begin
            wr_sr  <= {wr_sr[1:0], wr_in};
            rd_sr  <= {rd_sr[1:0], rd_in};
            cts_sr <= {cts_sr[0], cts_n_in};
            if (rd_rise) addr_l <= addr_in;
        end
    end

    // ---- configuration registers ----
    reg [7:0]  ctrl;
    reg [15:0] div;
    reg        ovr, brk;

    wire [1:0] nbits      = ctrl[1:0];
    wire       parity_en  = ctrl[2];
    wire       parity_odd = ctrl[3];
    wire       stop2      = ctrl[4];
    wire       loop       = ctrl[5];
    wire       flow_en    = ctrl[6];
    wire       irq_en     = ctrl[7];

    // ---- datapath ----
    wire tick16;
    uart_baud_gen u_baud (.clk(clk), .rst_n(rst_n), .div(div), .tick16(tick16));

    // TX
    wire [7:0] txf_dout;
    wire       txf_empty, txf_full;
    wire [2:0] txf_cnt;
    wire       tx_int, tx_busy, tx_pop;
    wire       cts_ok  = ~flow_en | ~cts_sr[1];
    wire       tx_push = wr_rise && (addr_in == 3'd0);

    uart_fifo #(.W(8)) u_txf (.clk(clk), .rst_n(rst_n), .push(tx_push), .din(uio_in),
                              .pop(tx_pop), .dout(txf_dout), .empty(txf_empty),
                              .full(txf_full), .count(txf_cnt));
    uart_tx u_tx (.clk(clk), .rst_n(rst_n), .tick16(tick16), .nbits_m5(nbits),
                  .parity_en(parity_en), .parity_odd(parity_odd), .stop2(stop2),
                  .in_valid(~txf_empty), .in_data(txf_dout), .cts_ok(cts_ok),
                  .in_pop(tx_pop), .tx(tx_int), .busy(tx_busy));

    // RX
    wire       rx_in = loop ? tx_int : rx_pin;
    wire       rx_valid, rx_ferr, rx_perr, rx_brk;
    wire [7:0] rx_data;
    wire [9:0] rxf_dout;
    wire       rxf_empty, rxf_full;
    wire [2:0] rxf_cnt;
    wire       rx_pop = rd_fall && (addr_l == 3'd0);

    uart_rx u_rx (.clk(clk), .rst_n(rst_n), .tick16(tick16), .rx_in(rx_in),
                  .nbits_m5(nbits), .parity_en(parity_en), .parity_odd(parity_odd),
                  .valid(rx_valid), .data(rx_data), .ferr(rx_ferr), .perr(rx_perr), .brk(rx_brk));
    uart_fifo #(.W(10)) u_rxf (.clk(clk), .rst_n(rst_n), .push(rx_valid),
                               .din({rx_perr, rx_ferr, rx_data}), .pop(rx_pop),
                               .dout(rxf_dout), .empty(rxf_empty), .full(rxf_full),
                               .count(rxf_cnt));

    // ---- register writes / sticky flags ----
    always @(posedge clk) begin
        if (!rst_n) begin
            ctrl <= 8'h03;          // 8N1, no loopback, no flow control
            div  <= 16'd27;         // 50 MHz / (16*27) ~ 115.7 kbaud
            ovr  <= 1'b0;
            brk  <= 1'b0;
        end else begin
            if (wr_rise) begin
                case (addr_in)
                    3'd1: begin if (uio_in[3]) ovr <= 1'b0; if (uio_in[6]) brk <= 1'b0; end
                    3'd2: ctrl        <= uio_in;
                    3'd3: div[7:0]    <= uio_in;
                    3'd4: div[15:8]   <= uio_in;
                    default: ;
                endcase
            end
            if (rx_valid && rxf_full) ovr <= 1'b1;   // set wins over clear
            if (rx_brk)               brk <= 1'b1;
        end
    end

    // ---- register reads ----
    wire head_ferr = ~rxf_empty & rxf_dout[8];
    wire head_perr = ~rxf_empty & rxf_dout[9];
    wire [7:0] status = {rxf_full, brk, head_perr, head_ferr, ovr,
                         (tx_busy | ~txf_empty), ~txf_full, ~rxf_empty};
    reg [7:0] rd_data;
    always @* begin
        case (addr_in)
            3'd0:    rd_data = rxf_empty ? 8'h00 : rxf_dout[7:0];
            3'd1:    rd_data = status;
            3'd2:    rd_data = ctrl;
            3'd3:    rd_data = div[7:0];
            3'd4:    rd_data = div[15:8];
            default: rd_data = 8'h00;
        endcase
    end
    assign uio_out = rd_data;
    assign uio_oe  = {8{rd_in & ~wr_in}};

    // ---- outputs ----
    wire rts_n = flow_en & (rxf_cnt >= 3'd3);
    wire irq   = irq_en & (~rxf_empty | ovr | brk);

    assign uo_out = {head_ferr | head_perr, ovr, ~txf_full, ~rxf_empty,
                     (tx_busy | ~txf_empty), irq, rts_n, (loop ? 1'b1 : tx_int)};

    wire _unused = &{ena, ui_in[7], 1'b0};
endmodule
