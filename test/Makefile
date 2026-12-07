# RTL simulation:  cd test && make      (needs iverilog + cocotb)
SIM ?= icarus
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
VERILOG_SOURCES = $(SRC_DIR)/uart_baud_gen.v $(SRC_DIR)/uart_tx.v $(SRC_DIR)/uart_rx.v \
                  $(SRC_DIR)/uart_fifo.v $(SRC_DIR)/tt_um_IEEE_UART.v $(PWD)/tb.v
COMPILE_ARGS += -g2012
TOPLEVEL = tb
MODULE = test                 # cocotb 1.x
COCOTB_TEST_MODULES = test    # cocotb 2.x
include $(shell cocotb-config --makefiles)/Makefile.sim
