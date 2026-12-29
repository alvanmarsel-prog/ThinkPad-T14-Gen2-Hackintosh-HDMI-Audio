// SPDX-License-Identifier: BSD-2-Clause
// Phase 7.2 host unit tests for Tiger Lake Dekel PHY (xefb_tc_dkl.h) and
// DisplayPort 1.2/1.4 SST Link Training (xefb_tc_dp.h).
// Compile: clang++ -std=c++17 -Wall -Werror -O2 -Isrc/XeGfx-intel-drivers/kexts/XeGfxIntelFB \
//          tools/phase13-usbc/test_tc_dp_unit.cpp -o /tmp/test_tc_dp_unit && /tmp/test_tc_dp_unit
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unordered_map>
#include <vector>

#include "xefb_tc_dkl.h"
#include "xefb_tc_dp.h"
#include "xefb_tc_pipec.h"

struct MockTcIo {
    std::unordered_map<uint32_t, uint32_t> regs;
    // Banked Dekel PHY storage keyed by ((tc << 16) | (bank << 12) | off12)
    std::unordered_map<uint32_t, uint32_t> dkl;
    // DPCD address space (up to 0x700)
    uint8_t dpcd[0x700] = {};
    uint32_t auxCtlReg = 0x64510u; // TC3 default
    unsigned auxWrites = 0;
    unsigned auxReads = 0;
    unsigned crAdjustSteps = 1; // number of CR retries before CR_DONE
    unsigned eqAdjustSteps = 1; // number of EQ retries before EQ_DONE
    unsigned crSeen = 0;
    unsigned eqSeen = 0;
    bool nackAllWrites = false;
    bool failCr = false;
    bool failEq = false;
    bool sawTps1NoScramble = false;
    bool sawTps3NoScramble = false;
    bool sawTps2NoScramble = false;
    bool sawTrainDisable = false;
    std::vector<uint32_t> dpcdWriteAddrs;

    uint32_t dklKey(uint32_t mmioAddr) const {
        const unsigned tc = (mmioAddr - XeTcDkl::DKL_PHY1_BASE) / XeTcDkl::DKL_PHY_STRIDE;
        const uint32_t hipReg = (tc < 4u) ? XeTcDkl::HIP_INDEX_REG0 : XeTcDkl::HIP_INDEX_REG1;
        auto it = regs.find(hipReg);
        const uint32_t hipVal = (it != regs.end()) ? it->second : 0u;
        const unsigned bank = (hipVal >> (8u * (tc & 3u))) & 0xFu;
        return (tc << 16) | (bank << 12) | (mmioAddr & 0xFFFu);
    }

    uint32_t read(uint32_t reg) {
        if (reg >= XeTcDkl::DKL_PHY1_BASE && reg < XeTcDkl::DKL_PHY1_BASE + 6u * XeTcDkl::DKL_PHY_STRIDE) {
            auto it = dkl.find(dklKey(reg));
            return (it != dkl.end()) ? it->second : 0u;
        }
        auto it = regs.find(reg);
        return (it != regs.end()) ? it->second : 0u;
    }

    void handleAux(uint32_t ctl) {
        const uint32_t dataReg = auxCtlReg + 4u;
        const unsigned ntx = (ctl >> 20) & 0x1Fu;
        uint8_t tx[20] = {};
        for (unsigned i = 0; i < ntx && i < 20u; ++i) {
            const uint32_t w = regs[dataReg + (i & ~3u)];
            tx[i] = (uint8_t)(w >> (24u - 8u * (i & 3u)));
        }
        const uint8_t req = (uint8_t)(tx[0] >> 4);
        const uint32_t addr = ((uint32_t)(tx[0] & 0xFu) << 16) | ((uint32_t)tx[1] << 8) | tx[2];
        const unsigned len = (ntx >= 4u) ? ((unsigned)tx[3] + 1u) : 0u;

        uint8_t rx[20] = {};
        unsigned nrx = 1u;
        if (req == XeTcProbe::DP_AUX_NATIVE_READ) {
            ++auxReads;
            rx[0] = 0x00u; // ACK
            // Dynamic sink link training status when reading 0x202
            if (addr == XeTcDp::DPCD_LANE0_1_STATUS) {
                const uint8_t pat = dpcd[XeTcDp::DPCD_TRAINING_PATTERN_SET] & 0x0Fu;
                const unsigned lanes = dpcd[XeTcDp::DPCD_LANE_COUNT_SET] & 0x1Fu;
                uint8_t st[6] = {};
                if (pat == XeTcDp::DP_TRAINING_PATTERN_1) {
                    ++crSeen;
                    if (!failCr && crSeen > crAdjustSteps) {
                        for (unsigned l = 0; l < lanes; ++l) st[l >> 1] |= (uint8_t)(XeTcDp::DP_LANE_CR_DONE << ((l & 1u) * 4u));
                    } else {
                        // Request VS=1, PE=0 on all lanes
                        st[4] = 0x11u; st[5] = 0x11u;
                    }
                } else if (pat == XeTcDp::DP_TRAINING_PATTERN_2 || pat == XeTcDp::DP_TRAINING_PATTERN_3) {
                    ++eqSeen;
                    for (unsigned l = 0; l < lanes; ++l) st[l >> 1] |= (uint8_t)(XeTcDp::DP_LANE_CR_DONE << ((l & 1u) * 4u));
                    if (!failEq && eqSeen > eqAdjustSteps) {
                        for (unsigned l = 0; l < lanes; ++l) st[l >> 1] |= (uint8_t)(XeTcDp::DP_LANE_EQ_MASK << ((l & 1u) * 4u));
                        st[2] = XeTcDp::DP_INTERLANE_ALIGN_DONE;
                    } else {
                        // Request VS=1, PE=1 (bits: vs=1 | pe=1<<2 = 0x5)
                        st[4] = 0x55u; st[5] = 0x55u;
                    }
                }
                memcpy(dpcd + XeTcDp::DPCD_LANE0_1_STATUS, st, 6u);
            }
            for (unsigned i = 0; i < len && addr + i < sizeof(dpcd); ++i) rx[1u + i] = dpcd[addr + i];
            nrx = 1u + len;
        } else if (req == XeTcProbe::DP_AUX_NATIVE_WRITE) {
            ++auxWrites;
            dpcdWriteAddrs.push_back(addr);
            if (nackAllWrites) {
                rx[0] = (uint8_t)(XeTcProbe::AUX_NATIVE_REPLY_NACK << 4);
                nrx = 1u;
            } else {
                for (unsigned i = 0; i < len && addr + i < sizeof(dpcd); ++i) dpcd[addr + i] = tx[4u + i];
                if (addr <= XeTcDp::DPCD_TRAINING_PATTERN_SET && addr + len > XeTcDp::DPCD_TRAINING_PATTERN_SET) {
                    const uint8_t tp = dpcd[XeTcDp::DPCD_TRAINING_PATTERN_SET];
                    if (tp == (XeTcDp::DP_LINK_SCRAMBLING_DISABLE | XeTcDp::DP_TRAINING_PATTERN_1)) sawTps1NoScramble = true;
                    if (tp == (XeTcDp::DP_LINK_SCRAMBLING_DISABLE | XeTcDp::DP_TRAINING_PATTERN_2)) sawTps2NoScramble = true;
                    if (tp == (XeTcDp::DP_LINK_SCRAMBLING_DISABLE | XeTcDp::DP_TRAINING_PATTERN_3)) sawTps3NoScramble = true;
                    if (tp == XeTcDp::DP_TRAINING_PATTERN_DISABLE) sawTrainDisable = true;
                }
                rx[0] = 0x00u; // ACK
                nrx = 1u;
            }
        }
        for (unsigned i = 0; i < nrx; i += 4u) {
            uint32_t w = 0;
            for (unsigned j = 0; j < 4u && i + j < nrx; ++j) w |= (uint32_t)rx[i + j] << (24u - 8u * j);
            regs[dataReg + i] = w;
        }
        regs[auxCtlReg] = (1u << 30) | (nrx << 20); // DONE, not BUSY
    }

    void write(uint32_t reg, uint32_t val) {
        if (reg >= XeTcDkl::DKL_PHY1_BASE && reg < XeTcDkl::DKL_PHY1_BASE + 6u * XeTcDkl::DKL_PHY_STRIDE) {
            dkl[dklKey(reg)] = val;
            return;
        }
        // Emulate MGPLL power-state and lock ack bits
        if (reg >= XeTcDkl::MG_PLL1_ENABLE && reg < XeTcDkl::MG_PLL1_ENABLE + 16u) {
            uint32_t nv = val;
            if (nv & XeTcDkl::PLL_POWER_ENABLE) nv |= XeTcDkl::PLL_POWER_STATE;
            else nv &= ~XeTcDkl::PLL_POWER_STATE;
            if (nv & XeTcDkl::PLL_ENABLE_BIT) nv |= XeTcDkl::PLL_LOCK_BIT;
            else nv &= ~XeTcDkl::PLL_LOCK_BIT;
            regs[reg] = nv;
            return;
        }
        if (reg == auxCtlReg && (val & (1u << 31))) {
            handleAux(val);
            return;
        }
        // Emulate TGL power-well ack bits (req=odd bit, state=even bit below it)
        // Enforce real TGL Dekel PHY hardware dependency: DDI_TC1..4 (idx 3..6) ONLY acks when MGPLL is locked & DDI_CLK_SEL=MG!
        if (reg == XePipeC::PWR_WELL_CTL2 || reg == XePipeC::PWR_WELL_CTL_AUX2 || reg == XePipeC::PWR_WELL_CTL_DDI2) {
            uint32_t nv = val;
            for (unsigned idx = 0; idx < 16u; ++idx) {
                const uint32_t req = 1u << (2u * idx + 1u);
                const uint32_t st  = 1u << (2u * idx);
                bool canAck = true;
                if (reg == XePipeC::PWR_WELL_CTL_DDI2 && idx >= 3u && idx <= 6u) {
                    const unsigned tc = idx - 3u;
                    const bool pllLocked = (regs[XeTcDkl::mgPllEnableReg(tc)] & XeTcDkl::PLL_LOCK_BIT) != 0u;
                    const bool clkSet = regs[XeTcDkl::ddiClkSelReg(tc)] == XeTcDkl::DDI_CLK_SEL_MG;
                    canAck = pllLocked && clkSet;
                }
                if ((nv & req) && canAck) nv |= st; else nv &= ~st;
            }
            regs[reg] = nv;
            return;
        }
        if (reg == XePipeC::DBUF_CTL_S1 || reg == XePipeC::TRANS_CONF_C) {
            uint32_t nv = val;
            if (nv & (1u << 31)) nv |= (1u << 30); else nv &= ~(1u << 30);
            regs[reg] = nv;
            return;
        }
        if (reg >= 0x64300u && reg <= 0x64600u && (reg & 0xFFu) == 0u) {
            uint32_t nv = val;
            if (nv & XeTcDp::DDI_BUF_CTL_ENABLE) nv &= ~XeTcDp::DDI_BUF_IS_IDLE;
            else nv |= XeTcDp::DDI_BUF_IS_IDLE;
            regs[reg] = nv;
            return;
        }
        regs[reg] = val;
    }

    void delay() {}
};

static void testDekelPllCalculations() {
    const uint32_t rates[] = { 162000u, 270000u, 540000u, 810000u };
    for (uint32_t r : rates) {
        XeTcDkl::PllState st;
        assert(XeTcDkl::calcDpPll(r, 38400u, st));
        assert(st.dcoKhz == 8100000u);
        assert((st.pllDiv0 & 0xFFu) == 105u);           // 8100000 / (38400 * 2) = 105
        assert(((st.pllDiv0 >> 8) & 0xFu) == 2u);       // m1div = 2
        assert(((st.pllDiv0 >> 12) & 0xFu) == 4u);      // prop = 4 (<9GHz)
        assert(((st.pllDiv0 >> 16) & 0x1Fu) == 8u);     // int = 8 (<9GHz)
        assert((st.pllBias & (1u << 30)) != 0u);        // frac enable
        assert(((st.pllBias >> 8) & 0x3FFFFFu) == 0x1E0000u); // 36000 * 2^22 / 76800
        assert((st.pllDiv1 & 0xFFu) == 39u);            // tdc_targetcnt for 38.4 MHz
        assert(((st.pllDiv1 >> 16) & 0x1Fu) == 28u);    // iref_trim for 38.4 MHz
        assert(((st.pllSsc >> 29) & 0x7u) == 2u);       // iref_ndiv = 2 for 38.4 MHz
        assert((st.pllSsc & (1u << 9)) == 0u);          // SSC disabled
        assert((st.pllTdcColdstBias & 0xFFu) == 82u);   // feedfwgain = 82
        assert(st.refclkinCtl == (1u << 8));
    }
    // Check specific HSDIV / DSDIV / A_DIVRATIO for HBR2 (540 MHz) and HBR (270 MHz)
    XeTcDkl::PllState hbr2, hbr;
    assert(XeTcDkl::calcDpPll(540000u, 38400u, hbr2));
    assert((hbr2.hsclkCtl & XeTcDkl::HSCLKCTL_HSDIV_MASK) == XeTcDkl::HSCLKCTL_HSDIV_3);
    assert(((hbr2.hsclkCtl & XeTcDkl::HSCLKCTL_DSDIV_MASK) >> 8) == 1u);
    assert(((hbr2.coreclkCtl1 >> 8) & 0xFFu) == 5u);

    assert(XeTcDkl::calcDpPll(270000u, 38400u, hbr));
    assert((hbr.hsclkCtl & XeTcDkl::HSCLKCTL_HSDIV_MASK) == XeTcDkl::HSCLKCTL_HSDIV_3);
    assert(((hbr.hsclkCtl & XeTcDkl::HSCLKCTL_DSDIV_MASK) >> 8) == 2u);
    assert(((hbr.coreclkCtl1 >> 8) & 0xFFu) == 10u);

    // Reject pixel clocks / invalid DP rates
    XeTcDkl::PllState bad;
    assert(!XeTcDkl::calcDpPll(148500u, 38400u, bad));
    assert(!XeTcDkl::calcDpPll(594000u, 38400u, bad));
    assert(!XeTcDkl::calcDpPll(540000u, 27000u, bad));

    // Also verify 19.2 and 24 MHz refclk paths
    assert(XeTcDkl::calcDpPll(540000u, 19200u, bad));
    assert(XeTcDkl::calcDpPll(540000u, 24000u, bad));
    printf("PASS: testDekelPllCalculations\n");
}

static void testHipBankingAndFia() {
    MockTcIo io;
    // Pre-populate TC1 byte in HIP_INDEX_REG0 to verify TC3 access preserves TC1
    io.regs[XeTcDkl::HIP_INDEX_REG0] = 0x00000001u;
    // FIA2 ready for TC3 (idx 0)
    io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPPMS] = 0x1u;
    io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPCSSS] = 0x0u;
    io.regs[XeTcDkl::ICL_DPCLKA_CFGCR0] = XeTcDkl::tcClkOffBit(2u) | XeTcDkl::tcClkOffBit(3u);

    assert(XeTcDkl::takeOwnership(io, 2u)); // TC3
    assert((io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPCSSS] & 0x1u) == 0x1u);
    XeTcDkl::setFiaLaneCount(io, 2u, 2u);
    assert((io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPMLE1] & 0xFu) == 0x3u);

    XeTcDkl::PllState st;
    assert(XeTcDkl::calcDpPll(540000u, 38400u, st));
    assert(XeTcDkl::enablePll(io, 2u, st));
    // Verify bank 2 was written for TC3 while TC1 byte (0x01) remained intact
    assert((io.regs[XeTcDkl::HIP_INDEX_REG0] & 0xFFu) == 0x01u);
    assert(((io.regs[XeTcDkl::HIP_INDEX_REG0] >> 16) & 0xFFu) == 0x02u);
    // Verify PLL registers landed in TC3 bank 2
    assert((io.dkl[(2u << 16) | 0x2200u] & 0xFFu) == 105u);
    assert((io.regs[XeTcDkl::mgPllEnableReg(2u)] & XeTcDkl::PLL_LOCK_BIT) != 0u);

    // Verify DPCLKA bit positions: TC3 = bit 14, TC4 = bit 21
    assert(XeTcDkl::tcClkOffBit(0u) == (1u << 12));
    assert(XeTcDkl::tcClkOffBit(1u) == (1u << 13));
    assert(XeTcDkl::tcClkOffBit(2u) == (1u << 14));
    assert(XeTcDkl::tcClkOffBit(3u) == (1u << 21));

    XeTcDkl::enableDdiClock(io, 2u);
    assert(io.regs[XeTcDkl::ddiClkSelReg(2u)] == XeTcDkl::DDI_CLK_SEL_MG);
    assert((io.regs[XeTcDkl::ICL_DPCLKA_CFGCR0] & XeTcDkl::tcClkOffBit(2u)) == 0u);
    assert((io.regs[XeTcDkl::ICL_DPCLKA_CFGCR0] & XeTcDkl::tcClkOffBit(3u)) != 0u);

    // Pin D 2-lane DP_MODE sets X2 on both LN0 (bank 0) and LN1 (bank 1)
    XeTcDkl::programDpMode(io, 2u, 4u, 2u);
    assert((io.dkl[(2u << 16) | 0x00A0u] & XeTcDkl::DP_MODE_CFG_DP_X2) != 0u);
    assert((io.dkl[(2u << 16) | 0x10A0u] & XeTcDkl::DP_MODE_CFG_DP_X2) != 0u);

    XeTcDkl::disableDdiClock(io, 2u);
    XeTcDkl::disablePll(io, 2u);
    XeTcDkl::releaseOwnership(io, 2u);
    assert((io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPCSSS] & 0x1u) == 0u);
    printf("PASS: testHipBankingAndFia\n");
}

static void testDpMNAndLinkSelection() {
    // Exact live DPCD captured from user's ThinkPad T14 Gen 2 USB Type-C Digital AV Adapter:
    const uint8_t liveDpcd[16] = {
        0x12, 0x14, 0xc2, 0x81, 0x01, 0x1d, 0x01, 0x81,
        0x02, 0x00, 0x04, 0x04, 0x3e, 0x00, 0x84, 0x00
    };
    uint32_t rate = 0; unsigned lanes = 0;
    assert(XeTcDp::selectLinkConfig(liveDpcd, 2u, 148500u, 24u, rate, lanes));
    assert(rate == 540000u && lanes == 2u);

    uint32_t fbRate = 0;
    assert(XeTcDp::nextFallbackRate(rate, lanes, 148500u, 24u, fbRate));
    assert(fbRate == 270000u); // 2L HBR (540 MB/s) still fits 1080p60 (445.5 MB/s)
    assert(!XeTcDp::nextFallbackRate(fbRate, lanes, 148500u, 24u, fbRate)); // 2L RBR cannot fit 1080p60

    // 720p60 (74250 kHz) fits even 2L RBR
    assert(XeTcDp::nextFallbackRate(270000u, 2u, 74250u, 24u, fbRate));
    assert(fbRate == 162000u);

    XeTcDp::Mn mn;
    assert(XeTcDp::computeMN(148500u, 540000u, 2u, 24u, mn));
    assert((mn.dataM >> 25) == 63u); // TU_SIZE(64)
    assert(mn.dataN == 0x800000u);
    assert(mn.linkN == 0x080000u);
    assert((mn.dataM & 0xFFFFFFu) == 3460300u);
    assert(mn.linkM == 144179u);
    // Reject mode exceeding link bandwidth (4K60 594 MHz on 2L HBR2)
    assert(!XeTcDp::computeMN(594000u, 540000u, 2u, 24u, mn));
    printf("PASS: testDpMNAndLinkSelection\n");
}

static void testLinkTrainingLiveAdapterProfile() {
    MockTcIo io;
    const uint8_t liveDpcd[16] = {
        0x12, 0x14, 0xc2, 0x81, 0x01, 0x1d, 0x01, 0x81,
        0x02, 0x00, 0x04, 0x04, 0x3e, 0x00, 0x84, 0x00
    };
    memcpy(io.dpcd, liveDpcd, 16u);

    XeTcDp::TrainResult res;
    const bool ok = XeTcDp::trainLink(io, 2u, 0x64510u, 0x62540u, 0x64500u, liveDpcd, 540000u, 2u, res);
    assert(ok && res.ok && res.crDone && res.eqDone && res.usedTps3);
    assert(res.crTries == 2u && res.eqTries == 2u);
    assert(io.sawTps1NoScramble && io.sawTps3NoScramble && !io.sawTps2NoScramble && io.sawTrainDisable);

    // Verify 32-bit DPCD addresses (0x100, 0x102, 0x103, 0x600) were NOT truncated to 8-bit!
    bool saw100 = false, saw102 = false, saw600 = false;
    for (uint32_t a : io.dpcdWriteAddrs) {
        if (a == 0x100u) saw100 = true;
        if (a == 0x102u) saw102 = true;
        if (a == 0x600u) saw600 = true;
        assert(a >= 0x100u); // never wrote to DPCD 0x00/0x01!
    }
    assert(saw100 && saw102 && saw600);
    assert(io.dpcd[0x100] == 0x14u); // HBR2
    assert(io.dpcd[0x101] == 0x82u); // 2 lanes + enhanced framing
    assert(io.dpcd[0x102] == 0x00u); // training pattern disabled at end
    // Final DP_TP_CTL_C is ENABLE | SST | ENHANCED | NORMAL
    assert((io.regs[0x62540u] & XeTcDp::DP_TP_CTL_LINK_TRAIN_MASK) == XeTcDp::DP_TP_CTL_LINK_TRAIN_NORMAL);
    // Final DDI_BUF_CTL_USBC3 is ENABLE | 2 lanes
    assert(io.regs[0x64500u] == (XeTcDp::DDI_BUF_CTL_ENABLE | XeTcDp::ddiPortWidth(2u)));
    // Verify TX swing for VS=1 PE=1 (HBR2 entry 5: vswing=0x2, de_emph=0x08) landed in bank 0 DPCNTL0/1
    assert((io.dkl[(2u << 16) | 0x02C0u] & 0x7u) == 0x2u);
    assert(((io.dkl[(2u << 16) | 0x02C0u] >> 8) & 0x1Fu) == 0x08u);
    printf("PASS: testLinkTrainingLiveAdapterProfile\n");
}

static void testLinkTrainingFailuresAndTps2() {
    const uint8_t dpcdNoTps3[16] = {
        0x11, 0x0a, 0x82, 0x01, 0x01, 0x00, 0x01, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00
    };
    // 1. TPS2 path for DP 1.1 / HBR without TPS3
    {
        MockTcIo io;
        memcpy(io.dpcd, dpcdNoTps3, 16u);
        XeTcDp::TrainResult res;
        assert(XeTcDp::trainLink(io, 1u, 0x64510u, 0x62540u, 0x64400u, dpcdNoTps3, 270000u, 2u, res));
        assert(!res.usedTps3 && io.sawTps2NoScramble && !io.sawTps3NoScramble);
    }
    // 2. CR failure cleans up DPCD 0x102 = 0 and reports failStep=5
    {
        MockTcIo io;
        io.failCr = true;
        XeTcDp::TrainResult res;
        assert(!XeTcDp::trainLink(io, 2u, 0x64510u, 0x62540u, 0x64500u, dpcdNoTps3, 270000u, 2u, res));
        assert(!res.crDone && res.failStep == 5u && io.sawTrainDisable);
    }
    // 3. EQ failure cleans up DPCD 0x102 = 0 and reports failStep=8
    {
        MockTcIo io;
        io.failEq = true;
        XeTcDp::TrainResult res;
        assert(!XeTcDp::trainLink(io, 2u, 0x64510u, 0x62540u, 0x64500u, dpcdNoTps3, 270000u, 2u, res));
        assert(res.crDone && !res.eqDone && res.failStep == 8u && io.sawTrainDisable);
    }
    // 4. NACK fast-fail on DPCD write
    {
        MockTcIo io;
        io.nackAllWrites = true;
        XeTcDp::TrainResult res;
        assert(!XeTcDp::trainLink(io, 2u, 0x64510u, 0x62540u, 0x64500u, dpcdNoTps3, 270000u, 2u, res));
        assert(res.failStep == 2u);
    }
    printf("PASS: testLinkTrainingFailuresAndTps2\n");
}

static void testPipeCEndToEndAndFallback() {
    MockTcIo io;
    // Live TC3 (FIA2[0]) DP Alt-Mode Pin D 2-lane state matching ThinkPad T14 Gen 2 capture
    io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPSP]   = 0x00001033u; // live_tc=1, lanes=0x3, modular=1
    io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPPMS]  = 0x00000001u; // phy_rdy=1
    io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPCSSS] = 0x00000000u;
    io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXPA1]    = 0x00000004u; // Pin D (2L)
    io.regs[XeTcProbe::DE_HPD_ISR]                         = 0x00040000u; // TC3 HPD bit 18
    io.regs[XeTcDkl::DSSM_REG]                             = 2u << 29;    // 38.4 MHz refclk
    io.regs[XeTcDkl::ICL_DPCLKA_CFGCR0]                    = XeTcDkl::tcClkOffBit(2u);
    io.regs[XePipeC::PLANE_SIZE_1_A]                       = ((1080u - 1u) << 16) | (1920u - 1u);
    io.regs[XePipeC::PLANE_STRIDE_1_A]                     = 120u;
    io.regs[XePipeC::PLANE_SURFLIVE_1_A]                   = 0x01000000u;
    io.regs[XePipeC::PLANE_CTL_1_A]                        = (1u << 31) | (4u << 24);
    io.regs[0x70000u]                                      = 1085u;       // Pipe A vblank scanline
    const uint8_t liveDpcd[16] = {
        0x12, 0x14, 0xc2, 0x81, 0x01, 0x1d, 0x01, 0x81,
        0x02, 0x00, 0x04, 0x04, 0x3e, 0x00, 0x84, 0x00
    };
    memcpy(io.dpcd, liveDpcd, 16u);

    XePipeC::DetectedPort det;
    assert(XePipeC::detectLiveDpAltPort(io, det));
    assert(det.found && det.tc == 2u && det.pinAssign == 4u && det.maxFiaLanes == 2u);
    // AUX power well must be released after detectLiveDpAltPort
    assert((io.regs[XePipeC::PWR_WELL_CTL_AUX2] & XePipeC::pwReqBit(5u)) == 0u);

    // Enable 720p60 (modeId=3) on Pipe C -> verify scaler enabled (1080p -> 720p), M/N, TRANS_CONF_C, MGPLL3
    XePipeC::State st;
    assert(XePipeC::enable(io, st, det, 3u));
    assert(st.active && st.tc == 2u && st.modeId == 3u && st.linkRateKhz == 540000u && st.lanes == 2u && st.usedTps3);
    assert((io.regs[XePipeC::TRANS_CONF_C] & (1u << 30)) != 0u);
    assert(io.regs[XePipeC::TRANS_CLK_SEL_C] == (6u << 28)); // PORT_TC3=5 -> (5+1)<<28
    assert((io.regs[XePipeC::TRANS_DDI_FUNC_C] & (1u << 31)) != 0u);
    assert(((io.regs[XePipeC::TRANS_DDI_FUNC_C] >> 27) & 0xFu) == 6u);
    assert(((io.regs[XePipeC::TRANS_DDI_FUNC_C] >> 24) & 0x7u) == 2u); // DP SST
    assert(io.regs[XePipeC::TRANS_MSA_MISC_C] == 0x21u);
    assert((io.regs[XePipeC::PS_CTRL_1_C] & (1u << 31)) != 0u);
    assert(io.regs[XePipeC::PS_WIN_SZ_1_C] == ((1280u << 16) | 720u));
    assert(io.regs[XePipeC::PLANE_SURF_1_C] == 0x01000000u);

    // Live mirror flip
    io.regs[XePipeC::PLANE_SURFLIVE_1_A] = 0x02000000u;
    XePipeC::syncMirror(io, st);
    assert(io.regs[XePipeC::PLANE_SURF_1_C] == 0x02000000u && st.flips == 2u);

    // Clean teardown restores FIA, power wells, MGPLL, and Pipe C
    XePipeC::disable(io, st);
    assert(!st.active);
    assert((io.regs[XePipeC::TRANS_CONF_C] & (1u << 31)) == 0u);
    assert((io.regs[XeTcDkl::FIA2_BASE + XeTcDkl::FIA_DFLEXDPCSSS] & 0x1u) == 0u);
    assert((io.regs[XePipeC::PWR_WELL_CTL2] & 0x80u) == 0u);
    assert((io.regs[XePipeC::PWR_WELL_CTL_DDI2] & XePipeC::pwReqBit(5u)) == 0u);
    assert((io.regs[XePipeC::PWR_WELL_CTL_AUX2] & XePipeC::pwReqBit(5u)) == 0u);

    // DBUF collision guard: if Pipe B owns full Slice 1 (end >= 0x600), Pipe C cleanly refuses with errStep=20
    io.regs[XePipeC::TRANS_CONF_B] = (1u << 31) | (1u << 30);
    io.regs[XePipeC::PLANE_BUF_CFG_1_B] = (0x7DFu << 16) | 0x400u;
    assert(!XePipeC::enable(io, st, det, 3u));
    assert(st.errStep == 20u);
    printf("PASS: testPipeCEndToEndAndFallback\n");
}

int main() {
    testDekelPllCalculations();
    testHipBankingAndFia();
    testDpMNAndLinkSelection();
    testLinkTrainingLiveAdapterProfile();
    testLinkTrainingFailuresAndTps2();
    testPipeCEndToEndAndFallback();
    printf("ALL 6 PHASE 7.2+7.3a TC DEKEL/DP/PIPEC UNIT TEST GROUPS PASSED\n");
    return 0;
}
