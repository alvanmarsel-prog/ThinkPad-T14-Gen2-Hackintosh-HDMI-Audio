// Host unit test for Fase 4A + 4B.1 (Dynamic EDID parser, Combo-PHY DPLL 25..600 MHz, HDMI 2.0 SCDC, DDC/CI, TC Probe)
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cassert>
#include <cmath>
#ifdef NDEBUG
#error "This test requires assertions"
#endif
#include "../../src/XeGfx-intel-drivers/kexts/XeGfxIntelFB/xefb_hdmi_edid.h"
#include "../../src/XeGfx-intel-drivers/kexts/XeGfxIntelFB/xefb_hdmi_timing.h"
#include "../../src/XeGfx-intel-drivers/kexts/XeGfxIntelFB/xefb_hdmi_modes.h"
#include "../../src/XeGfx-intel-drivers/kexts/XeGfxIntelFB/xefb_hdmi_packet.h"
#include "../../src/XeGfx-intel-drivers/kexts/XeGfxIntelFB/xefb_hdmi_pipeb.h"
#include "../../src/XeGfx-intel-drivers/kexts/XeGfxIntelFB/xefb_tc_probe.h"

static void fixChecksum(uint8_t *blk) {
    uint8_t sum = 0;
    for (unsigned i = 0; i < 127; ++i) sum = uint8_t(sum + blk[i]);
    blk[127] = uint8_t(0u - sum);
}

static void writeDtd(uint8_t *d, unsigned khz, unsigned h, unsigned hblank, unsigned hso, unsigned hspw,
                     unsigned v, unsigned vblank, unsigned vso, unsigned vspw, uint8_t pol) {
    memset(d, 0, 18);
    unsigned p10 = khz / 10u;
    d[0] = uint8_t(p10 & 0xffu);
    d[1] = uint8_t(p10 >> 8);
    d[2] = uint8_t(h & 0xffu);
    d[3] = uint8_t(hblank & 0xffu);
    d[4] = uint8_t(((h >> 8) << 4) | ((hblank >> 8) & 0xfu));
    d[5] = uint8_t(v & 0xffu);
    d[6] = uint8_t(vblank & 0xffu);
    d[7] = uint8_t(((v >> 8) << 4) | ((vblank >> 8) & 0xfu));
    d[8] = uint8_t(hso & 0xffu);
    d[9] = uint8_t(hspw & 0xffu);
    d[10] = uint8_t(((vso & 0xfu) << 4) | (vspw & 0xfu));
    d[11] = uint8_t((((hso >> 8) & 3u) << 6) | (((hspw >> 8) & 3u) << 4) |
                    (((vso >> 4) & 3u) << 2) | ((vspw >> 4) & 3u));
    d[17] = uint8_t(0x18u | ((pol & 1u) ? 0x02u : 0u) | ((pol & 2u) ? 0x04u : 0u));
}

// Models the GMBUS contract that matters here: SW_RDY (VALID) in GMBUS1 stays set through the data
// cycle and is only cleared by a separate CYCLE_STOP|SW_RDY cycle (or SW_CLR_INT on error/NAK).
// Putting STOP on the initial data cycle does NOT clear it, and reading GMBUS2 acquires the INUSE
// semaphore until software releases it with a write-one-to-INUSE.
struct MockDdcIo {
    uint32_t g0 = 0, g1 = 0, g2 = 0, g3 = 0;
    uint8_t lastTx[32] = {};
    unsigned lastTxLen = 0;
    unsigned txExpect = 0;
    uint8_t lastAddr7 = 0;
    uint8_t reply[12] = {};
    unsigned rxOff = 0;
    bool isRead = false;
    bool started = false;
    bool valid = false;
    bool inuse = false;
    unsigned txWordsLeft = 0;
    unsigned rxWordsLeft = 0;
    bool nakTransfer = false;
    bool nakPending = false;

    void stopCycle() {
        valid = false;
        started = false;
        isRead = false;
        txWordsLeft = 0;
        rxWordsLeft = 0;
        g1 = 0;
    }
    uint32_t read(uint32_t reg) {
        if (reg == XeHDMI::HPD) return XeHDMI::HPDB;
        if (reg == XeHDMI::G0) return g0;
        if (reg == XeHDMI::G1) return g1 | (valid ? XeHDMI::VALID : 0u);
        if (reg == XeHDMI::G2) {
            inuse = true; // first read acquires; later polls see status until G2 writes INUSE
            if (nakPending) return XeHDMI::NAK;
            if (!valid || !started) return 0u;
            if (isRead) return rxWordsLeft ? XeHDMI::READY : XeHDMI::WAITPHASE;
            return txWordsLeft ? XeHDMI::READY : XeHDMI::WAITPHASE;
        }
        if (reg == XeHDMI::G3) {
            uint32_t v = 0;
            if (isRead) {
                for (unsigned j = 0; j < 4 && rxOff + j < 12; ++j) v |= uint32_t(reply[rxOff + j]) << (8 * j);
                rxOff += 4;
                if (rxWordsLeft) --rxWordsLeft;
            }
            return v;
        }
        return 0;
    }
    void write(uint32_t reg, uint32_t v) {
        if (reg == XeHDMI::G0) g0 = v;
        else if (reg == XeHDMI::G3) {
            for (unsigned j = 0; j < 4 && lastTxLen < sizeof(lastTx); ++j) {
                if (started && txExpect && lastTxLen >= txExpect) break;
                lastTx[lastTxLen++] = uint8_t(v >> (8 * j));
            }
            if (started && !isRead && txWordsLeft) --txWordsLeft;
        } else if (reg == XeHDMI::G1) {
            if (v & XeHDMI::CLEAR) {
                stopCycle();
                nakPending = false;
                return;
            }
            const bool stopOnly = (v & XeHDMI::VALID) && (v & XeHDMI::STOP) &&
                                  ((v & ~(XeHDMI::VALID | XeHDMI::CLEAR | XeHDMI::STOP)) == 0);
            if (stopOnly) { stopCycle(); return; }
            if (v & XeHDMI::VALID) {
                g1 = v & ~(XeHDMI::VALID | XeHDMI::CLEAR);
                valid = true;
                started = true;
                lastAddr7 = uint8_t((v >> 1) & 0x7fu);
                isRead = (v & 1u) != 0;
                const unsigned cnt = (v >> 16) & 0x1ffu;
                txExpect = isRead ? 0u : cnt;
                if (isRead) {
                    rxOff = 0;
                    rxWordsLeft = (cnt + 3u) / 4u;
                    txWordsLeft = 0;
                } else {
                    txWordsLeft = cnt > 4u ? (cnt - 4u + 3u) / 4u : 0u;
                    rxWordsLeft = 0;
                    if (lastTxLen > txExpect) lastTxLen = txExpect;
                }
                nakPending = nakTransfer;
                return;
            }
            g1 = 0;
        } else if (reg == XeHDMI::G2) {
            if (v & XeHDMI::INUSE) {
                inuse = false;
                nakPending = false;
            }
        }
    }
    void delay() {}
};

struct MockPipeIo {
    MockDdcIo ddc;
    uint32_t transDdi = 0;

    uint32_t read(uint32_t reg) {
        switch (reg) {
            case XeHDMI::HPD: case XeHDMI::G0: case XeHDMI::G1: case XeHDMI::G2:
            case XeHDMI::G3: case XeHDMI::G4: case XeHDMI::G5:
                return ddc.read(reg);
            case XePipeB::PWR_WELL_CTL2: return 0x1cu;
            case XePipeB::PWR_WELL_CTL_AUX2: case XePipeB::PWR_WELL_CTL_DDI2: return 0x0cu;
            case XePipeB::DBUF_CTL_S1: return 1u << 30;
            case XePipeB::DPLL1_ENABLE: return XePipeB::DPLL_PSTATE | XePipeB::DPLL_LOCK;
            case XePipeB::TRANS_CONF_B: return 1u << 30;
            default: return 0;
        }
    }
    void write(uint32_t reg, uint32_t v) {
        if (reg == XeHDMI::G0 || reg == XeHDMI::G1 || reg == XeHDMI::G2 ||
            reg == XeHDMI::G3 || reg == XeHDMI::G4 || reg == XeHDMI::G5) ddc.write(reg, v);
        else if (reg == XePipeB::TRANS_DDI_FUNC_B) transDdi = v;
    }
    void delay() {}
};

struct MockTcIo {
    uint32_t read(uint32_t reg) {
        if (reg == XeTcProbe::FIA1_BASE + XeTcProbe::FIA_DFLEXDPSP) return 0x00001010u; // modular FIA, idle
        if (reg == XeTcProbe::FIA2_BASE + XeTcProbe::FIA_DFLEXDPSP) return 0x00001010u;
        if (reg == XeTcProbe::SHOTPLUG_CTL_TC) return 0x00008888u;
        if (reg == XeTcProbe::TBT_HOTPLUG_CTL) return 0x00008888u;
        if (reg == XeTcProbe::SDEISR) return 0x00030000u;
        if (reg == XeTcProbe::PWR_WELL_CTL_AUX2) return 0x0000000fu;
        if (reg == XeTcProbe::PWR_WELL_CTL_DDI2) return 0x0000000fu;
        return 0;
    }
    void write(uint32_t, uint32_t) {}
    void delay() {}
};

// Models the Tiger Lake (display 12) TC/TBT + DDI AUX hardware for the live branch of XeTcProbe:
// Modular FIA1/FIA2, HPD bits, PWR_WELL_CTL_AUX2 request/status pairs, AUX_CH_CTL_USBC1..4
// control/data registers (TGL skl_get_aux_send_ctl layout, big-endian data packing, reply nibble
// in rx[0]>>4), DPCD native reads and EDID I2C-over-AUX transactions (bare-address packets, MOT,
// 16-byte chunks, page-scoped 128-byte blocks, NACK/DEFER/error injection).
struct MockTcAuxIo {
    // FIA / HPD / power well state
    uint32_t fia1Dpsp = 0x00001010u, fia2Dpsp = 0x00001010u;
    uint32_t fia1Pa = 0, fia2Pa = 0, fia1Dppms = 0, fia2Dppms = 0, fia1Dpcss = 0, fia2Dpcss = 0;
    uint32_t sdeisr = 0x00030000u, shpdTc = 0x00008888u, tbtCtl = 0x00008888u, deHpd = 0;
    uint32_t pwrAux = 0x0000000fu, pwrDdi = 0x0000000fu;
    bool pwFail = false;
    unsigned pwOnWrites = 0, pwOffWrites = 0;

    // Per-port AUX sink model
    uint8_t dpcd[1024] = { 0x14, 0x14, 0x04, 0 }; // DP 1.4, HBR2 (20*270=5400 Mbps), 4 lanes
    bool dpcdPresent = true;
    uint8_t edid[256] = {};
    unsigned edidLen = 0;       // 0 => no EDID (I2C NACK)
    bool tbtPort[4] = {};       // expected AUX_CH_CTL_TBT_IO bit per port

    // Fault injection
    unsigned deferNative = 0;   // native DEFER replies before ACK
    unsigned deferI2c = 0;      // I2C DEFER replies before ACK
    bool nakNative = false;     // native NACK
    bool nakI2c = false;        // I2C NACK
    unsigned busyForeverLeft = 0; // CTL stays SEND_BUSY through the 200-poll timeout
    unsigned timeoutLeft = 0;   // DONE + TIME_OUT_ERROR (bit 28)
    unsigned recvErrLeft = 0;   // DONE + RECEIVE_ERROR (bit 25)
    unsigned sizeZeroLeft = 0;  // DONE with MESSAGE_SIZE=0

    // Observation / protocol errors
    unsigned auxStarts[4] = {}, auxTbtStarts[4] = {};
    unsigned nativeReads = 0, nativeWrites = 0;
    unsigned i2cBareWrites = 0, i2cWrites = 0, i2cReadChunks = 0, i2cCloses = 0;
    unsigned i2cNaks = 0, i2cDefers = 0;
    unsigned badCtl = 0, badHeader = 0;
    uint8_t lastTx[20] = {};
    unsigned lastTxLen = 0;

    // Register-level state
    uint32_t txWords[4][5] = {}, rxWords[4][5] = {};
    uint32_t pendingStatus[4] = {};
    bool haveStatus[4] = {}, statusBusy[4] = {};

    // I2C transaction state (single bus, shared by all ports since only one is probed at a time)
    bool i2cOpen = false, i2cReading = false, i2cOffsetSet = false;
    unsigned i2cOff = 0, i2cChunks = 0;

    static bool isAuxReg(uint32_t reg, unsigned &port, uint32_t &off) {
        if (reg < XeTcProbe::AUX_CTL_USBC1) return false;
        const uint32_t rel = reg - XeTcProbe::AUX_CTL_USBC1;
        if (rel >= 4u * XeTcProbe::AUX_CTL_STRIDE) return false;
        port = rel / XeTcProbe::AUX_CTL_STRIDE;
        off = rel % XeTcProbe::AUX_CTL_STRIDE;
        return true;
    }

    void writePwAux(uint32_t v) {
        for (unsigned i = 0; i < 16; ++i) {
            const uint32_t req = 1u << (2u * i + 1u), st = 1u << (2u * i);
            const bool wasReq = (pwrAux & req) != 0, nowReq = (v & req) != 0;
            if (!wasReq && nowReq) {
                ++pwOnWrites;
                if (pwFail) v &= ~st; else v |= st;
            } else if (wasReq && !nowReq) {
                ++pwOffWrites;
                v &= ~st;
            }
        }
        pwrAux = v;
    }

    void handleMessage(unsigned port, unsigned req, uint32_t addr, const uint8_t *tx, unsigned ntx,
                       uint8_t *rx, unsigned &rxN) {
        const unsigned cmd = req & ~0x4u;
        const bool mot = (req & 0x4u) != 0;
        if (cmd == 0x9u) { // DP_AUX_NATIVE_READ
            if (ntx != 4 || addr + (unsigned)tx[3] + 1u > sizeof dpcd) {
                ++badHeader; rx[0] = 0x10; rxN = 1; return;
            }
            const unsigned len = (unsigned)tx[3] + 1u;
            if (deferNative) { --deferNative; rx[0] = 0x20; rxN = 1; return; } // native DEFER
            if (nakNative || !dpcdPresent) { rx[0] = 0x10; rxN = 1; return; }  // native NACK
            rx[0] = 0x00; // native ACK, I2C bits 0
            memcpy(rx + 1, dpcd + addr, len);
            rxN = len + 1u;
            return;
        }
        if (cmd != 0x0u && cmd != 0x1u) { ++badHeader; rx[0] = 0x10; rxN = 1; return; }
        if (addr != 0x50u || ntx < 3 || ntx > 20) { ++badHeader; rx[0] = 0x10; rxN = 1; return; }
        // A write-with-payload of 0 bytes is never valid in i915's header rule (bare = 3 bytes).
        if (mot && deferI2c) { --deferI2c; ++i2cDefers; rx[0] = 0x80; rxN = 1; return; } // I2C DEFER
        if (nakI2c) { ++i2cNaks; rx[0] = 0x40; rxN = 1; return; } // native ACK + I2C NACK
        const bool isRead = (cmd == 0x1u);
        if (!mot) {
            if (isRead && ntx == 3) { // close: bare READ without MOT
                ++i2cCloses;
                i2cOpen = i2cReading = i2cOffsetSet = false;
                i2cChunks = 0;
                rx[0] = 0x00; rxN = 1; return;
            }
            ++badHeader; rx[0] = 0x10; rxN = 1; return;
        }
        if (!isRead) {
            if (ntx == 3) { // bare-address WRITE(MOT) starts an I2C transaction
                i2cOpen = true; i2cReading = i2cOffsetSet = false; i2cChunks = 0;
                ++i2cBareWrites;
                rx[0] = 0x00; rxN = 1; return;
            }
            if (ntx >= 5) { // WRITE(MOT) with 1..16 data bytes (offset write)
                const unsigned len = (unsigned)tx[3] + 1u;
                if (len != ntx - 4u || len != 1u || !i2cOpen) { ++badHeader; rx[0] = 0x40; rxN = 1; return; }
                i2cOff = tx[4]; i2cOffsetSet = true; i2cReading = false; i2cChunks = 0;
                ++i2cWrites;
                rx[0] = 0x00; rx[1] = (uint8_t)len; rxN = 2; // ACK + written-count byte
                return;
            }
            ++badHeader; rx[0] = 0x10; rxN = 1; return;
        }
        if (ntx == 3) { // bare-address READ(MOT)
            if (!i2cOpen || !i2cOffsetSet) { rx[0] = 0x40; rxN = 1; return; }
            i2cReading = true; i2cChunks = 0;
            rx[0] = 0x00; rxN = 1; return;
        }
        if (ntx == 4) { // READ(MOT) of 1..16 bytes; one transaction covers at most one 128-byte block
            const unsigned len = (unsigned)tx[3] + 1u;
            if (!i2cReading || !i2cOffsetSet || len > 16u || i2cChunks >= 8u || edidLen == 0 ||
                i2cOff + len > edidLen) {
                ++i2cNaks; rx[0] = 0x40; rxN = 1; return;
            }
            rx[0] = 0x00;
            memcpy(rx + 1, edid + i2cOff, len);
            i2cOff += len;
            ++i2cChunks; ++i2cReadChunks;
            rxN = len + 1u;
            return;
        }
        ++badHeader; rx[0] = 0x10; rxN = 1;
    }

    void startXfer(unsigned port, uint32_t ctl) {
        const unsigned ntx = (ctl >> 20) & 0x1fu;
        uint8_t tx[20] = {};
        for (unsigned i = 0; i < ntx && i < 20u; ++i)
            tx[i] = uint8_t(txWords[port][i >> 2] >> (24 - 8u * (i & 3u)));
        ++auxStarts[port];
        if (ctl & XeTcProbe::AUX_CTL_TBT_IO) ++auxTbtStarts[port];
        memcpy(lastTx, tx, ntx <= 20u ? ntx : 20u);
        lastTxLen = ntx <= 20u ? ntx : 20u;

        // Exact send_ctl contract for TGL display 12 (i915 skl_get_aux_send_ctl).
        const uint32_t fixed = (1u << 31) | (1u << 30) | (1u << 29) | (1u << 28) | (3u << 26) | (1u << 25) |
                               (17u << 5) | 31u;
        const uint32_t allowed = fixed | (0x1fu << 20) | XeTcProbe::AUX_CTL_TBT_IO;
        if ((ctl & fixed) != fixed || (ctl & ~allowed) != 0 || ntx < 3 || ntx > 20) ++badCtl;
        if (((ctl & XeTcProbe::AUX_CTL_TBT_IO) != 0) != tbtPort[port]) ++badCtl;

        const unsigned req = tx[0] >> 4;
        const unsigned cmd = req & ~0x4u;
        const uint32_t addr = ((uint32_t)(tx[0] & 0xfu) << 16) | ((uint32_t)tx[1] << 8) | tx[2];
        if (cmd == 0x9u) ++nativeReads;
        if (cmd == 0x8u) ++nativeWrites;

        haveStatus[port] = true;
        statusBusy[port] = false;
        pendingStatus[port] = 0;
        if (busyForeverLeft) { --busyForeverLeft; statusBusy[port] = true; return; }
        if (timeoutLeft) { --timeoutLeft; pendingStatus[port] = (1u << 28); return; }
        if (recvErrLeft) { --recvErrLeft; pendingStatus[port] = (1u << 30) | (1u << 25); return; }
        if (sizeZeroLeft) { --sizeZeroLeft; pendingStatus[port] = (1u << 30); return; }

        uint8_t rx[20] = {};
        unsigned rxN = 0;
        handleMessage(port, req, addr, tx, ntx, rx, rxN);
        for (unsigned w = 0; w < 5; ++w) rxWords[port][w] = 0;
        for (unsigned i = 0; i < rxN && i < 20u; ++i)
            rxWords[port][i >> 2] |= (uint32_t)rx[i] << (24 - 8u * (i & 3u));
        pendingStatus[port] = (1u << 30) | ((rxN & 0x1fu) << 20);
    }

    uint32_t read(uint32_t reg) {
        if (reg == XeTcProbe::FIA1_BASE + XeTcProbe::FIA_DFLEXDPSP) return fia1Dpsp;
        if (reg == XeTcProbe::FIA1_BASE + XeTcProbe::FIA_DFLEXPA1) return fia1Pa;
        if (reg == XeTcProbe::FIA1_BASE + XeTcProbe::FIA_DFLEXDPPMS) return fia1Dppms;
        if (reg == XeTcProbe::FIA1_BASE + XeTcProbe::FIA_DFLEXDPCSSS) return fia1Dpcss;
        if (reg == XeTcProbe::FIA2_BASE + XeTcProbe::FIA_DFLEXDPSP) return fia2Dpsp;
        if (reg == XeTcProbe::FIA2_BASE + XeTcProbe::FIA_DFLEXPA1) return fia2Pa;
        if (reg == XeTcProbe::FIA2_BASE + XeTcProbe::FIA_DFLEXDPPMS) return fia2Dppms;
        if (reg == XeTcProbe::FIA2_BASE + XeTcProbe::FIA_DFLEXDPCSSS) return fia2Dpcss;
        if (reg == XeTcProbe::SDEISR) return sdeisr;
        if (reg == XeTcProbe::SHOTPLUG_CTL_TC) return shpdTc;
        if (reg == XeTcProbe::TBT_HOTPLUG_CTL) return tbtCtl;
        if (reg == XeTcProbe::DE_HPD_ISR) return deHpd;
        if (reg == XeTcProbe::PWR_WELL_CTL_AUX2) return pwrAux;
        if (reg == XeTcProbe::PWR_WELL_CTL_DDI2) return pwrDdi;
        unsigned port = 0; uint32_t off = 0;
        if (isAuxReg(reg, port, off)) {
            if (off == 0x00u) return statusBusy[port] ? (1u << 31) : (haveStatus[port] ? pendingStatus[port] : 0u);
            if (off >= 0x04u && off <= 0x14u && (off & 3u) == 0)
                return rxWords[port][(off - 0x04u) / 4u];
        }
        return 0;
    }

    void write(uint32_t reg, uint32_t v) {
        if (reg == XeTcProbe::PWR_WELL_CTL_AUX2) { writePwAux(v); return; }
        unsigned port = 0; uint32_t off = 0;
        if (!isAuxReg(reg, port, off)) return;
        if (off == 0x00u) {
            if (v & (1u << 31)) startXfer(port, v);
            else { haveStatus[port] = false; statusBusy[port] = false; pendingStatus[port] = 0; }
        } else if (off >= 0x04u && off <= 0x14u && (off & 3u) == 0) {
            txWords[port][(off - 0x04u) / 4u] = v;
        }
    }
    void delay() {}
};

int main() {
    // For this divider table the 10 GHz DCO limit at /4 and the
    // 7.998 GHz lower limit at /3 leave a gap between the two bands.
    double worstPpm = 0;
    unsigned accepted = 0;
    for (unsigned khz = 24999; khz <= 600001; ++khz) {
        uint32_t c0 = 0, c1 = 0;
        bool ok = XeTiming::pllKhz(khz, c0, c1);
        bool reachable = (khz >= 25000 && khz <= 500000) || (khz >= 533200 && khz <= 600000);
        assert(ok == reachable);
        if (!ok) continue;
        ++accepted;
        uint32_t dcoInt = c0 & 0x3ffu;
        uint32_t dcoFrac = (c0 >> 10) & 0x7fffu;
        // TGL 38.4 MHz refclk (WA 22010492432): DCO_FRACTION is stored halved (denominator 16384)
        double dcoKhz = 19200.0 * (double(dcoInt) + double(dcoFrac) / 16384.0);
        // Decode divider back from c1
        unsigned pdivCode = (c1 >> 2) & 0xfu;
        unsigned pdiv = pdivCode == 1 ? 2 : pdivCode == 2 ? 3 : pdivCode == 4 ? 5 : 7;
        unsigned kdivCode = (c1 >> 6) & 0x7u;
        assert(pdivCode == 1 || pdivCode == 2 || pdivCode == 4 || pdivCode == 8);
        assert(kdivCode == 1 || kdivCode == 2 || kdivCode == 4);
        unsigned kdiv = kdivCode == 1 ? 1 : kdivCode == 2 ? 2 : 3;
        unsigned qdiv = ((c1 >> 9) & 1u) ? ((c1 >> 10) & 0xffu) : 1u;
        unsigned div = pdiv * kdiv * qdiv;
        double gotKhz = dcoKhz / (5.0 * double(div));
        double errPpm = fabs(gotKhz - double(khz)) / double(khz) * 1e6;
        if (errPpm > worstPpm) worstPpm = errPpm;
        assert(errPpm < 50.0);
    }
    // Verify static IDs 1..38 still match pll() and pllKhz()
    for (unsigned id = 1; id <= XeTiming::Count; ++id) {
        uint32_t a0 = 0, a1 = 0, b0 = 0, b1 = 0;
        assert(XeTiming::pll(id, a0, a1));
        assert(XeTiming::pllKhz(XeTiming::get(id).khz, b0, b1));
        assert(a0 == b0 && a1 == b1);
    }
    printf("[PASS] DPLL: %u reachable integer-kHz clocks; worst %.5f ppm; 38 static IDs resolve\n",
           accepted, worstPpm);

    // 2. Build synthetic 256-byte HDMI 2.0 4K@60 + 1440p@120 + 2560x1080@60 EDID
    uint8_t edid[256] = {};
    const uint8_t hdr[8] = { 0x00,0xff,0xff,0xff,0xff,0xff,0xff,0x00 };
    memcpy(edid, hdr, 8);
    edid[18] = 1; edid[19] = 4; edid[20] = 0x80; edid[126] = 1;
    // DTD 0: 2560x1440@120 (CVT-RB: 497.75 MHz -> 497750 kHz, ht=2720, vt=1525)
    writeDtd(edid + 54, 497750, 2560, 160, 48, 32, 1440, 85, 3, 5, 1);
    // DTD 1: 2560x1440@60 (241.5 MHz, ht=2720, vt=1481)
    writeDtd(edid + 72, 241500, 2560, 160, 48, 32, 1440, 41, 3, 5, 1);
    fixChecksum(edid);

    // CTA-861 extension block
    uint8_t *cta = edid + 128;
    cta[0] = 0x02; cta[1] = 0x03;
    unsigned pos = 4;
    // Video Data Block: VIC 97 (4K60), VIC 95 (4K30), VIC 63 (1080p120), VIC 90 (2560x1080@60), VIC 16 (1080p60 static)
    cta[pos++] = (2u << 5) | 5u;
    cta[pos++] = 97; cta[pos++] = 95; cta[pos++] = 63; cta[pos++] = 90; cta[pos++] = 16;
    // HDMI 1.4 VSDB (0x000C03): max TMDS 300 MHz (60 * 5)
    cta[pos++] = (3u << 5) | 7u;
    cta[pos++] = 0x03; cta[pos++] = 0x0c; cta[pos++] = 0x00;
    cta[pos++] = 0x10; cta[pos++] = 0x00; cta[pos++] = 0x00; cta[pos++] = 60;
    // HDMI 2.0 HF-VSDB (0xC45DD8): max TMDS 600 MHz (120 * 5), SCDC present (0x80)
    cta[pos++] = (3u << 5) | 7u;
    cta[pos++] = 0xd8; cta[pos++] = 0x5d; cta[pos++] = 0xc4;
    cta[pos++] = 1;
    const unsigned hfMaxRateOffset = pos;
    cta[pos++] = 120; cta[pos++] = 0x80; cta[pos++] = 0x00;
    cta[2] = uint8_t(pos);
    fixChecksum(cta);
    // Pristine copies for the AUX-over-DP probe tests below (before the 500 MHz mutation).
    uint8_t edid256[256];
    memcpy(edid256, edid, sizeof edid256);
    uint8_t edid128[128];
    memcpy(edid128, edid256, sizeof edid128);
    edid128[126] = 0;
    fixChecksum(edid128);
    assert(XeModes::validEdid(edid128, 128));

    assert(XeModes::validEdid(edid, 256));
    bool scdc = false;
    unsigned maxTmds = XeModes::maxTmdsKhz(edid, 256, &scdc);
    assert(maxTmds == 600000u && scdc);
    XeTiming::Mode dyn[16] = {};
    unsigned dn = XeModes::parseDynamicModes(edid, 256, dyn, 16);
    printf("Dynamic modes parsed: %u (maxTmds=%u kHz scdc=%d)\n", dn, maxTmds, scdc);
    for (unsigned i = 0; i < dn; ++i) {
        printf("  dyn[%u]: %ux%u@%u.%03u Hz (%u kHz) vic=%u link=0x%08x\n",
               i, dyn[i].h, dyn[i].v, dyn[i].millihz / 1000, dyn[i].millihz % 1000,
               dyn[i].khz, dyn[i].vic, XeTiming::link(dyn[i], true));
    }
    assert(dn == 6); // 1440p120, 1440p60, 4K60, 4K30, 1080p120, 2560x1080@60 (1080p60 is already static so skipped!)
    // Verify 4K60 sets HDMI 2.0 scrambling + 1:40 clock ratio bits (3u) in TRANS_DDI_FUNC_CTL
    bool found4k60 = false;
    for (unsigned i = 0; i < dn; ++i) {
        if (dyn[i].h == 3840 && dyn[i].v == 2160 && dyn[i].khz == 594000) {
            found4k60 = true;
            assert((XeTiming::link(dyn[i], true) & 3u) == 3u);
            uint32_t words[8] = {};
            XePacket::avi(words, dyn[i], true, XePacket::RgbRange::Full);
            assert(words[0] == 0x000d0282u);
        }
    }
    assert(found4k60);
    // Keep VIC 97 in the EDID, but restrict the sink to 500 MHz.
    cta[hfMaxRateOffset] = 100;
    fixChecksum(cta);
    dn = XeModes::parseDynamicModes(edid, sizeof(edid), dyn, 16);
    assert(dn == 5);
    for (unsigned i = 0; i < dn; ++i) assert(dyn[i].khz <= 500000);
    printf("[PASS] Dynamic EDID + HF-VSDB 600 MHz + 4K60 SCDC link bits + AVI InfoFrame\n");

    // 3. Verify SCDC write + DDC/CI Set & Get checksum math
    MockDdcIo dio;
    const auto gmbusReleased = [&]() {
        return !dio.inuse && (dio.read(XeHDMI::G1) & (XeHDMI::VALID | XeHDMI::CLEAR)) == 0;
    };
    assert(XeHDMI::scdcSetTmds(dio, 2, true) == XeHDMI::OK);
    assert(dio.lastAddr7 == 0x54u && dio.lastTxLen == 2 && dio.lastTx[0] == 0x20u && dio.lastTx[1] == 0x03u);
    assert(gmbusReleased());
    dio.nakTransfer = true;
    assert(XeHDMI::scdcSetTmds(dio, 2, true) == XeHDMI::Nak);
    assert(gmbusReleased() && !dio.nakPending);
    dio.nakTransfer = false;

    dio.lastTxLen = 0; dio.txExpect = 0;
    assert(XeHDMI::ddcSetVcp(dio, 2, 0x10u, 75u) == XeHDMI::OK);
    assert(dio.lastAddr7 == 0x37u && dio.lastTxLen == 7 && dio.lastTx[3] == 0x10u && dio.lastTx[5] == 75u);
    assert(gmbusReleased());
    uint8_t chk = 0x6Eu;
    for (unsigned i = 0; i < 6; ++i) chk ^= dio.lastTx[i];
    assert(chk == dio.lastTx[6]);

    // Build valid DDC/CI reply for VCP 0x10: cur=64, max=100
    uint8_t rep[12] = { 0x6Eu, 0x88u, 0x02u, 0x00u, 0x10u, 0x00u, 0x00u, 100u, 0x00u, 64u, 0x00u, 0x00u };
    uint8_t rchk = 0x50u;
    for (unsigned i = 0; i < 11; ++i) rchk ^= rep[i];
    rep[11] = rchk;
    memcpy(dio.reply, rep, 12);
    dio.lastTxLen = 0;
    uint16_t cur = 0, maxV = 0;
    assert(XeHDMI::ddcGetVcp(dio, 2, 0x10u, cur, maxV, [](unsigned){}) == XeHDMI::OK);
    assert(cur == 64u && maxV == 100u);
    assert(gmbusReleased() && dio.rxOff == 12);
    MockPipeIo pipe;
    XePipeB::State state{};
    const XeTiming::Mode &uhd60 = dyn[5];
    pipe.ddc.nakTransfer = true;
    assert(!XePipeB::enableNative(pipe, state, 0, uhd60, 2560, 1440, 0x100000, 2560 * 4,
                                  edid, sizeof(edid), true, 2));
    assert(state.errStep == 12 && !state.scdcActive && !state.active && pipe.transDdi == 0);
    pipe.ddc.nakTransfer = false;
    state = XePipeB::State{};
    assert(XePipeB::enableNative(pipe, state, 0, uhd60, 2560, 1440, 0x100000, 2560 * 4,
                                 edid, sizeof(edid), true, 2));
    assert(state.scdcActive && state.active && pipe.transDdi == XeTiming::link(uhd60, true));
    printf("[PASS] SCDC NAK aborts high-rate enable; successful SCDC enables the link\n");
    printf("[PASS] SCDC I2C 0x54 + DDC/CI VCP 0x10 Set/Get checksum validation\n");

    // 4. Verify TC probe formatter (modular FIA idle)
    MockTcIo tcio;
    char buf[2048] = {};
    int n = XeTcProbe::format(tcio, nullptr, 0, buf, sizeof buf);
    assert(n > 0 && strstr(buf, "fia modular=1") != nullptr && strstr(buf, "TC4(fia2[1]):") != nullptr);
    assert(strstr(buf, "aux_mode=") == nullptr && strstr(buf, "dpcd=") == nullptr);
    printf("[PASS] XeTcProbe Modular FIA1/FIA2 idle formatting (no aux registers touched)\n");

    static const char *dpcdOk = "dpcd=14140400000000000000000000000000(rev=1.4 rate=5400Mbps lanes=4)";

    // 5a. TC1 DP Alt live: DPCD + 256-byte EDID over AUX; DEFER retries; power well released.
    {
        MockTcAuxIo a;
        a.fia1Dpsp = 0x00001010u | 4u | (1u << 5); // TC1: lanes=4, live DP Alt
        a.sdeisr = 0x00030000u | (1u << 24);       // TC1 HPD live via SDEISR
        memcpy(a.edid, edid256, 256);
        a.edidLen = 256;
        a.deferNative = 1;
        a.deferI2c = 2;
        char b[4096] = {};
        int r = XeTcProbe::format(a, nullptr, 0, b, sizeof b);
        assert(r > 0);
        assert(strstr(b, "TC1(fia1[0]): live_tc=1 live_tbt=0 hpd_tc=1 hpd_tbt=0 lanes=0x4 pin=none(0) phy_rdy=0 not_safe=0 aux_mode=dp_alt aux_up=1 ") != nullptr);
        assert(strstr(b, dpcdOk) != nullptr);
        assert(strstr(b, "edid=256B maker=0000 prod=0000 dyn=6(2560x1440@120Hz)") != nullptr);
        assert(strstr(b, "TC2(fia1[1]): live_tc=0 live_tbt=0 hpd_tc=0 hpd_tbt=0") != nullptr);
        assert(strstr(b, "TC3(fia2[0]): live_tc=0 live_tbt=0 hpd_tc=0 hpd_tbt=0") != nullptr);
        assert(strstr(b, "TC4(fia2[1]): live_tc=0 live_tbt=0 hpd_tc=0 hpd_tbt=0") != nullptr);
        // 2 DPCD attempts (1 DEFER) + block0 14 + block1 12 = 28 AUX transactions (100% read-only: 0 nativeWrites).
        assert(a.auxStarts[0] == 28 && a.auxStarts[1] == 0 && a.auxStarts[2] == 0 && a.auxStarts[3] == 0);
        assert(a.nativeReads == 2 && a.nativeWrites == 0 && a.i2cDefers == 2);
        assert(a.i2cBareWrites == 2 && a.i2cWrites == 2 && a.i2cReadChunks == 16 && a.i2cCloses == 2);
        assert(a.pwOnWrites == 1 && a.pwOffWrites == 1 && a.pwrAux == 0x0000000fu);
        assert(a.badCtl == 0 && a.badHeader == 0 && a.auxTbtStarts[0] == 0);
        printf("[PASS] XeTcProbe TC1 DP-alt live: DPCD 1.4/HBR3/4-lane, 256B EDID (2 blocks), DEFER retries, PW released\n");
    }

    // 5b. TC3 TBT live: TBT_IO bit, pre-owned AUX_TBT3 power well left untouched, 128-byte EDID.
    {
        MockTcAuxIo p;
        p.fia2Dpsp = 0x00001010u | (1u << 6); // TC3 = FIA2[0]: live TBT Alt
        p.deHpd = 1u << 2;                    // TBT3 HPD live via DE_HPD_ISR bit 2
        p.tbtPort[2] = true;
        p.pwrAux |= (1u << 23) | (1u << 22);  // AUX_TBT3 (idx 11) already requested and up
        const uint32_t pwrBefore = p.pwrAux;
        memcpy(p.edid, edid128, 128);
        p.edidLen = 128;
        char b[4096] = {};
        int r = XeTcProbe::format(p, nullptr, 0, b, sizeof b);
        assert(r > 0);
        assert(strstr(b, "TC3(fia2[0]): live_tc=0 live_tbt=1 hpd_tc=0 hpd_tbt=1 lanes=0x0 pin=none(0) phy_rdy=0 not_safe=0 aux_mode=tbt aux_up=1 ") != nullptr);
        assert(strstr(b, dpcdOk) != nullptr);
        assert(strstr(b, "edid=128B maker=0000 prod=0000 dyn=0\n") != nullptr);
        assert(p.auxStarts[2] == 13 && p.auxTbtStarts[2] == 13);
        assert(p.auxStarts[0] == 0 && p.auxStarts[1] == 0 && p.auxStarts[3] == 0);
        assert(p.nativeReads == 1 && p.nativeWrites == 0 && p.i2cBareWrites == 1 && p.i2cWrites == 1 && p.i2cReadChunks == 8 && p.i2cCloses == 1);
        assert(p.pwOnWrites == 0 && p.pwOffWrites == 0 && p.pwrAux == pwrBefore);
        assert(p.badCtl == 0 && p.badHeader == 0);
        printf("[PASS] XeTcProbe TC3 TBT-alt live: AUX_CTL_TBT_IO, AUX_TBT3 pre-owned well preserved, 128B EDID\n");
    }

    // 5c. TC2 DP Alt live via DE_HPD_TC; EDID I2C NACK fails fast (no 7x retry storm), PW released.
    {
        MockTcAuxIo c;
        c.fia1Dpsp = 0x00001010u | (0x32u << 8); // TC2 = FIA1[1]: lanes=2, live DP Alt (0x32 = bit4|bit5|2)
        c.deHpd = 1u << 17;                      // TC2 HPD live via DE_HPD_ISR bit 16+1
        c.nakI2c = true;
        c.edidLen = 128;
        memcpy(c.edid, edid128, 128);
        char b[4096] = {};
        int r = XeTcProbe::format(c, nullptr, 0, b, sizeof b);
        assert(r > 0);
        assert(strstr(b, "TC2(fia1[1]): live_tc=1 live_tbt=0 hpd_tc=1 hpd_tbt=0 lanes=0x2 pin=none(0) phy_rdy=0 not_safe=0 aux_mode=dp_alt aux_up=1 ") != nullptr);
        assert(strstr(b, dpcdOk) != nullptr);
        assert(strstr(b, " edid=fail\n") != nullptr);
        assert(c.auxStarts[1] == 3);       // DPCD ACK + bare-WRITE NACK + close NACK
        assert(c.nativeReads == 1 && c.nativeWrites == 0 && c.i2cNaks == 2 && c.i2cReadChunks == 0 && c.i2cCloses == 0);
        assert(c.pwOnWrites == 1 && c.pwOffWrites == 1 && c.pwrAux == 0x0000000fu);
        assert(c.badCtl == 0 && c.badHeader == 0 && c.i2cDefers == 0);
        printf("[PASS] XeTcProbe TC2 DP-alt: I2C NACK fails fast, DPCD still reported, PW released\n");
    }

    // 5d. Transient AUX failures on DPCD (busy, timeout, recv error, zero size, DEFER) are retried.
    {
        MockTcAuxIo d;
        d.fia1Dpsp = 0x00001010u | 4u | (1u << 5);
        d.sdeisr = 0x00030000u | (1u << 24);
        d.busyForeverLeft = 1;
        d.timeoutLeft = 1;
        d.recvErrLeft = 1;
        d.sizeZeroLeft = 1;
        d.deferNative = 1;
        memcpy(d.edid, edid128, 128);
        d.edidLen = 128;
        char b[4096] = {};
        int r = XeTcProbe::format(d, nullptr, 0, b, sizeof b);
        assert(r > 0);
        assert(strstr(b, dpcdOk) != nullptr);
        assert(strstr(b, "edid=128B maker=0000 prod=0000 dyn=0\n") != nullptr);
        assert(d.nativeReads == 6 && d.nativeWrites == 0 && d.auxStarts[0] == 18 && d.i2cReadChunks == 8);
        assert(d.pwOnWrites == 1 && d.pwOffWrites == 1 && d.pwrAux == 0x0000000fu);
        assert(d.badCtl == 0 && d.badHeader == 0);
        printf("[PASS] XeTcProbe AUX fault tolerance: busy/timeout/receive-error/size-0/DEFER retried to success\n");
    }

    // 5e. Native DPCD NACK fails fast; EDID is still probed independently.
    {
        MockTcAuxIo e;
        e.fia1Dpsp = 0x00001010u | 4u | (1u << 5);
        e.sdeisr = 0x00030000u | (1u << 24);
        e.nakNative = true;
        memcpy(e.edid, edid128, 128);
        e.edidLen = 128;
        char b[4096] = {};
        int r = XeTcProbe::format(e, nullptr, 0, b, sizeof b);
        assert(r > 0);
        assert(strstr(b, " dpcd=fail edid=128B maker=0000 prod=0000 dyn=0\n") != nullptr);
        assert(e.auxStarts[0] == 13 && e.i2cReadChunks == 8 && e.i2cCloses == 1);
        assert(e.nativeReads == 1 && e.nativeWrites == 0);
        assert(e.pwOnWrites == 1 && e.pwOffWrites == 1 && e.pwrAux == 0x0000000fu);
        assert(e.badCtl == 0 && e.badHeader == 0);
        printf("[PASS] XeTcProbe DPCD native NACK fails fast, EDID path independent\n");
    }

    // 5f. AUX power well never comes up: no AUX traffic, request bit released.
    {
        MockTcAuxIo f;
        f.fia1Dpsp = 0x00001010u | 4u | (1u << 5);
        f.sdeisr = 0x00030000u | (1u << 24);
        f.pwFail = true;
        memcpy(f.edid, edid128, 128);
        f.edidLen = 128;
        char b[4096] = {};
        int r = XeTcProbe::format(f, nullptr, 0, b, sizeof b);
        assert(r > 0);
        assert(strstr(b, "aux_mode=dp_alt aux_up=0\n") != nullptr);
        assert(strstr(b, "dpcd=") == nullptr && strstr(b, "edid=") == nullptr);
        assert(f.auxStarts[0] == 0 && f.auxStarts[1] == 0 && f.auxStarts[2] == 0 && f.auxStarts[3] == 0);
        assert(f.pwOnWrites == 1 && f.pwOffWrites == 1 && f.pwrAux == 0x0000000fu);
        printf("[PASS] XeTcProbe AUX power-well timeout: aux_up=0, no AUX access, request released\n");
    }

    // 5g. Corrupt EDID checksum is rejected; corrupt extension degrades to the valid base block.
    {
        MockTcAuxIo g;
        g.fia1Dpsp = 0x00001010u | 4u | (1u << 5);
        g.sdeisr = 0x00030000u | (1u << 24);
        memcpy(g.edid, edid128, 128);
        g.edid[10] ^= 0x5au; // stored product code byte, breaks base checksum
        g.edidLen = 128;
        char b[4096] = {};
        int r = XeTcProbe::format(g, nullptr, 0, b, sizeof b);
        assert(r > 0);
        assert(strstr(b, dpcdOk) != nullptr && strstr(b, " edid=fail\n") != nullptr);
        assert(g.auxStarts[0] == 13 && g.i2cReadChunks == 8 && g.i2cCloses == 1 && g.nativeReads == 1 && g.nativeWrites == 0);
        assert(g.pwOnWrites == 1 && g.pwOffWrites == 1 && g.pwrAux == 0x0000000fu);
        assert(g.badCtl == 0 && g.badHeader == 0);

        MockTcAuxIo h;
        h.fia1Dpsp = 0x00001010u | 4u | (1u << 5);
        h.sdeisr = 0x00030000u | (1u << 24);
        memcpy(h.edid, edid256, 256);
        h.edid[200] ^= 0x5au; // break only the CTA extension checksum
        h.edidLen = 256;
        char hb[4096] = {};
        r = XeTcProbe::format(h, nullptr, 0, hb, sizeof hb);
        assert(r > 0);
        assert(strstr(hb, dpcdOk) != nullptr);
        assert(strstr(hb, "edid=128B maker=0000 prod=0000 dyn=0\n") != nullptr);
        assert(h.auxStarts[0] == 25 && h.i2cReadChunks == 16 && h.i2cCloses == 2 && h.i2cBareWrites == 2 && h.i2cWrites == 2);
        assert(h.nativeReads == 1 && h.nativeWrites == 0);
        assert(h.pwOnWrites == 1 && h.pwOffWrites == 1 && h.pwrAux == 0x0000000fu);
        assert(h.badCtl == 0 && h.badHeader == 0);
        printf("[PASS] XeTcProbe EDID validation: bad base checksum rejected, bad extension falls back to 128B base\n");
    }

    return 0;
}
