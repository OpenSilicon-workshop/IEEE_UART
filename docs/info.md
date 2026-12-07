## How it works

A configurable UART controlled through a small parallel register bus.

* **Baud generator** - 16-bit divider produces a 16x tick: `baud = f_clk / (16 * DIV)`.
  Reset default `DIV = 27` gives ~115.7 kbaud at 50 MHz (+0.46 % error).
* **TX** - 5-8 data bits, none/even/odd parity, 1 or 2 stop bits, 4-byte FIFO, honours nCTS.
* **RX** - 2-flop synchronizer, start-bit validation, 3-sample majority vote at bit centre,
  4-entry FIFO (each byte carries its framing/parity flags), overrun and break detection.
* **nRTS** deasserts when the RX FIFO holds 3 or more bytes (flow control enabled).
* **Loopback** mode connects TX to RX internally; the TX pin stays idle.

### Register map (ui[2:0] = address)

| Addr | Name   | Access | Description |
|------|--------|--------|-------------|
| 0 | DATA   | R/W | W: push TX FIFO. R: head of RX FIFO (popped when RD falls) |
| 1 | STATUS | R/W1C | [0] RX_AVAIL [1] TX_READY [2] TX_BUSY [3] OVERRUN* [4] FRAME_ERR(head) [5] PARITY_ERR(head) [6] BREAK* [7] RX_FULL. *write 1 to clear |
| 2 | CTRL   | R/W | [1:0] data bits-5 [2] parity en [3] odd [4] 2 stop [5] loopback [6] flow ctrl [7] irq en. Reset 0x03 (8N1) |
| 3 | BAUD_L | R/W | divider low byte (reset 27) |
| 4 | BAUD_H | R/W | divider high byte |

### Bus protocol

* Write: put address on ui[2:0] and data on uio, raise WR (ui[3]); hold everything stable for >= 4 clocks, then drop WR.
* Read: put address on ui[2:0], raise RD (ui[4]) (the chip drives uio), sample uio after >= 4 clocks, then drop RD.
  The RX FIFO pops on the falling edge of RD.
* Strobes are synchronised internally, so they may be slow and asynchronous (e.g. driven by the RP2040 on the demo board).

## How to test

Run `make` in `test/` (cocotb + Icarus). On hardware: wire TX/RX to a USB-serial adapter,
write DATA, and read STATUS/DATA via the demo-board MCU.

## External hardware

USB-UART adapter (3.3 V) and a microcontroller (the TT demo board RP2040) for the register bus.
