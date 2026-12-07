import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

DIV = 27                 # reset default of BAUD register
BIT = DIV * 16           # clocks per UART bit
ADDR_DATA, ADDR_STATUS, ADDR_CTRL, ADDR_BAUDL, ADDR_BAUDH = range(5)
RX_AVAIL, TX_READY, TX_BUSY, OVR, FERR, PERR, BRK, RX_FULL = [1 << i for i in range(8)]


class Bus:
    """Drives the parallel register bus and the serial pins."""

    def __init__(self, dut):
        self.dut = dut
        self.ui = 0x20           # rx idle high, nCTS = 0, strobes low
        dut.ui_in.value = self.ui
        dut.uio_in.value = 0

    def _set(self):
        self.dut.ui_in.value = self.ui

    async def write(self, addr, data):
        self.ui = (self.ui & 0xE0) | addr
        self.dut.uio_in.value = data
        self._set()
        await ClockCycles(self.dut.clk, 2)
        self.ui |= 0x08
        self._set()
        await ClockCycles(self.dut.clk, 6)
        self.ui &= ~0x08
        self._set()
        await ClockCycles(self.dut.clk, 6)

    async def read(self, addr):
        self.ui = (self.ui & 0xE0) | addr
        self._set()
        await ClockCycles(self.dut.clk, 2)
        self.ui |= 0x10
        self._set()
        await ClockCycles(self.dut.clk, 6)
        val = int(self.dut.uio_out.value)
        self.ui &= ~0x10
        self._set()
        await ClockCycles(self.dut.clk, 6)   # pop happens on RD falling edge
        return val

    def set_cts_n(self, v):
        self.ui = (self.ui & ~0x40) | (v << 6)
        self._set()

    async def send(self, byte, nbits=8, parity=None, bad_parity=False, bad_stop=False, stop_bits=1):
        """Drive one frame on the RX pin."""
        bits = [0] + [(byte >> i) & 1 for i in range(nbits)]
        if parity is not None:
            p = sum(bits[1:]) & 1
            if parity == "odd":
                p ^= 1
            if bad_parity:
                p ^= 1
            bits.append(p)
        bits += [0 if bad_stop else 1] * stop_bits
        for b in bits:
            self.ui = (self.ui & ~0x20) | (b << 5)
            self._set()
            await ClockCycles(self.dut.clk, BIT)
        self.ui |= 0x20
        self._set()

    async def capture(self, nbits=8, parity=None, timeout_bits=60):
        """Decode one frame from the TX pin (uo[0]). Returns (byte, parity_bit)."""
        for _ in range(BIT * timeout_bits):
            if (int(self.dut.uo_out.value) & 1) == 0:
                break
            await RisingEdge(self.dut.clk)
        else:
            raise AssertionError("timeout waiting for start bit")
        await ClockCycles(self.dut.clk, BIT // 2)
        assert (int(self.dut.uo_out.value) & 1) == 0, "start bit not low at centre"
        val = 0
        for i in range(nbits):
            await ClockCycles(self.dut.clk, BIT)
            val |= (int(self.dut.uo_out.value) & 1) << i
        pbit = None
        if parity is not None:
            await ClockCycles(self.dut.clk, BIT)
            pbit = int(self.dut.uo_out.value) & 1
        await ClockCycles(self.dut.clk, BIT)
        assert (int(self.dut.uo_out.value) & 1) == 1, "stop bit not high"
        return val, pbit


async def setup(dut):
    try:
        clk = Clock(dut.clk, 20, unit="ns")      # cocotb 2.x
    except TypeError:
        clk = Clock(dut.clk, 20, units="ns")     # cocotb 1.x
    cocotb.start_soon(clk.start())
    dut.ena.value = 1
    bus = Bus(dut)
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 10)
    return bus


@cocotb.test()
async def test_reset_defaults(dut):
    bus = await setup(dut)
    assert await bus.read(ADDR_CTRL) == 0x03
    assert await bus.read(ADDR_BAUDL) == DIV
    assert await bus.read(ADDR_BAUDH) == 0
    st = await bus.read(ADDR_STATUS)
    assert st & TX_READY and not st & (RX_AVAIL | TX_BUSY | OVR | FERR | PERR | BRK)
    assert int(dut.uo_out.value) & 1 == 1          # TX idle high


@cocotb.test()
async def test_tx(dut):
    bus = await setup(dut)
    for b in (0x55, 0xA3, 0x00, 0xFF):
        cap = cocotb.start_soon(bus.capture())
        await bus.write(ADDR_DATA, b)
        got, _ = await cap
        assert got == b, f"TX sent {got:#x}, expected {b:#x}"
    await ClockCycles(dut.clk, 2 * BIT)
    assert not (await bus.read(ADDR_STATUS)) & TX_BUSY


@cocotb.test()
async def test_tx_parity_stop2_5bit(dut):
    bus = await setup(dut)
    await bus.write(ADDR_CTRL, 0x02 | 0x04)         # 7 bits, even parity
    cap = cocotb.start_soon(bus.capture(nbits=7, parity=True))
    await bus.write(ADDR_DATA, 0x2B)                # 0b0101011 -> 4 ones -> even parity bit 0
    val, p = await cap
    assert val == 0x2B and p == 0
    await bus.write(ADDR_CTRL, 0x03 | 0x04 | 0x08)  # 8 bits, odd parity
    cap = cocotb.start_soon(bus.capture(nbits=8, parity=True))
    await bus.write(ADDR_DATA, 0x07)                # 3 ones -> odd parity bit 0
    val, p = await cap
    assert val == 0x07 and p == 0
    cap = cocotb.start_soon(bus.capture(nbits=8, parity=True))
    await bus.write(ADDR_DATA, 0x03)                # 2 ones -> odd parity bit 1
    val, p = await cap
    assert val == 0x03 and p == 1


@cocotb.test()
async def test_rx_basic(dut):
    bus = await setup(dut)
    for b in (0x55, 0xA5, 0x00, 0xFF, 0x3C):
        await bus.send(b)
        await ClockCycles(dut.clk, 20)
        st = await bus.read(ADDR_STATUS)
        assert st & RX_AVAIL and not st & (FERR | PERR | OVR)
        assert await bus.read(ADDR_DATA) == b
        assert not (await bus.read(ADDR_STATUS)) & RX_AVAIL


@cocotb.test()
async def test_rx_burst_and_5bit(dut):
    bus = await setup(dut)
    data = [0x11, 0x22, 0x33, 0x44]
    for b in data:
        await bus.send(b)                           # back-to-back, no gap
    await ClockCycles(dut.clk, 20)
    for b in data:
        assert await bus.read(ADDR_DATA) == b
    await bus.write(ADDR_CTRL, 0x00)                # 5 data bits
    await bus.send(0x15, nbits=5)
    await ClockCycles(dut.clk, 20)
    assert await bus.read(ADDR_DATA) == 0x15


@cocotb.test()
async def test_loopback(dut):
    bus = await setup(dut)
    await bus.write(ADDR_CTRL, 0x03 | 0x20)
    msg = [0x12, 0xED, 0x80]
    for b in msg:
        await bus.write(ADDR_DATA, b)
    await ClockCycles(dut.clk, BIT * 40)
    assert int(dut.uo_out.value) & 1 == 1           # pin stays idle in loopback
    for b in msg:
        assert await bus.read(ADDR_DATA) == b


@cocotb.test()
async def test_parity_error(dut):
    bus = await setup(dut)
    await bus.write(ADDR_CTRL, 0x03 | 0x04)         # even parity
    await bus.send(0x5A, parity="even")
    await ClockCycles(dut.clk, 20)
    assert not (await bus.read(ADDR_STATUS)) & PERR
    assert await bus.read(ADDR_DATA) == 0x5A
    await bus.send(0x5A, parity="even", bad_parity=True)
    await ClockCycles(dut.clk, 20)
    assert (await bus.read(ADDR_STATUS)) & PERR
    await bus.read(ADDR_DATA)
    await bus.write(ADDR_CTRL, 0x03 | 0x04 | 0x08)  # odd parity
    await bus.send(0xC3, parity="odd")
    await ClockCycles(dut.clk, 20)
    assert not (await bus.read(ADDR_STATUS)) & PERR
    assert await bus.read(ADDR_DATA) == 0xC3


@cocotb.test()
async def test_framing_error_and_break(dut):
    bus = await setup(dut)
    await bus.send(0x41, bad_stop=True)
    await ClockCycles(dut.clk, 20)
    assert (await bus.read(ADDR_STATUS)) & FERR
    assert await bus.read(ADDR_DATA) == 0x41
    await bus.send(0x00, bad_stop=True)             # all-zero + low stop = break
    await ClockCycles(dut.clk, 20)
    st = await bus.read(ADDR_STATUS)
    assert st & BRK and st & FERR
    await bus.write(ADDR_STATUS, BRK)               # write-1-to-clear
    assert not (await bus.read(ADDR_STATUS)) & BRK


@cocotb.test()
async def test_overrun(dut):
    bus = await setup(dut)
    for b in (1, 2, 3, 4, 5):
        await bus.send(b)
    await ClockCycles(dut.clk, 20)
    st = await bus.read(ADDR_STATUS)
    assert st & OVR and st & RX_FULL
    for b in (1, 2, 3, 4):
        assert await bus.read(ADDR_DATA) == b
    await bus.write(ADDR_STATUS, OVR)
    assert not (await bus.read(ADDR_STATUS)) & OVR


@cocotb.test()
async def test_flow_control(dut):
    bus = await setup(dut)
    await bus.write(ADDR_CTRL, 0x03 | 0x40)         # flow control on
    assert (int(dut.uo_out.value) >> 1) & 1 == 0    # nRTS asserted (low)
    for b in (1, 2, 3):
        await bus.send(b)
    await ClockCycles(dut.clk, 20)
    assert (int(dut.uo_out.value) >> 1) & 1 == 1    # FIFO nearly full -> nRTS deasserted
    # nCTS high blocks the transmitter
    bus.set_cts_n(1)
    await bus.write(ADDR_DATA, 0x66)
    await ClockCycles(dut.clk, 3 * BIT)
    assert int(dut.uo_out.value) & 1 == 1
    cap = cocotb.start_soon(bus.capture())
    bus.set_cts_n(0)
    val, _ = await cap
    assert val == 0x66
