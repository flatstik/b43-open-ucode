# PHY hooks: what the host and the ucode share for the PHY (spec, observables only)

The PHY itself (calibration, gain, TX power, radar detection) is run by
b43-next from the host; the ucode only sees a few SHM cells, host flags and
MACCMD bits. Sources: b43-next `main.c`, `phy_common.c`, `phy_ac.c`, `b43.h`.

## Written by the host, read by the ucode

| what | where | notes |
|---|---|---|
| PHY type / revision | SHM `PHYTYPE` (0x52), `PHYVER` (0x50) | at core init |
| channel | SHM `CHAN` (0xA0): pre-AC channel number, bit 8 5 GHz, bit 9 40 MHz (then the centre channel); AC: the chanspec | written before the PHY switches; restored if the switch fails. The ucode stamps RX headers with it (`rx.md`) |
| MAC bandwidth | written right after the chanspec on AC when the width changed (`b43_mac_bw_set()`) | |
| PHY TX control for ucode-made frames | SHM `ACKCTSPHYCTL` (0x22), `PRPHYCTL` (0x188), `BEACPHYCTL` (0x54; 0xCC on AC) | CCK, default antenna, TX power bits; antenna bits changed on antenna select |
| radio attenuation | SHM `RFATT` (0x64) = 0x0480 on AC and N | |
| radar | host flag bit 13 `HF_RADARW` set when the detector is armed, cleared otherwise; SHM `RADAR` (0x66) = the blanking value while armed, 0 off | the pulses are read by the host from PHY FIFOs (PHY 0x0251/0x0252 fill levels), not through the ucode |
| PHY workarounds | host flags (`b43.h`, `B43_HF_*`): 20-in-40 I/Q, ACI, N 40 MHz, ML ADV, PR45960, TSSI reset, CCK/OFDM boost, hardware power control | the ucode applies them on its PHY accesses around TX/RX |

## Requested by the host, done by the ucode

| request | answer |
|---|---|
| noise sample: MACCMD bit 4 `BGNOISE` (AC: written alone, MACCMD not read first) | IRQ 0x40000 `NOISESAMPLE_OK`; G-PHY: JSSI in SHM 0x88/0x8A (host writes 0x7F7F7F7F first); N-PHY (every one, since b43-next fa7eed3): per-core power summed over 512 samples in SHM `NOISEPWR` 0x308 + 4 * core, 32 bits (host zeroes it first; dBm = 10log of the mean - 103, -99 before PHY rev 3); AC: the host zeroes 0x308-0x312 and reads one 32-bit cell per chain from 0x308 after the IRQ (0x314 read to latch-and-clear); the low word also drives the CRS thresholds, the whole cell the survey noise (c5b3d50) |
| CCA measurement: MACCMD bit 3 `CCA` | IRQ 0x20000 `CCA_MEASURE_OK` (not used by b43-next) |

## Reported by the ucode

| what | where |
|---|---|
| TSSI of the last frames | SHM `TSSI_CCK` (0x58), `TSSI_OFDM_A` (0x68), `TSSI_OFDM_G` (0x70), 4 frames, 32 bits (G-PHY power control) |
| PHY noise after TX | SHM `PHYTXNOI` (0x6E), low 8 bits |
| PHY TX error | IRQ 0x800 `PHY_TXERR`: AC keeps it unmasked and reports it, others mask it outside debug |
| RX: per-frame PHY status words | RX header (`rx.md`) |

## MAC suspend around PHY work

The host suspends the MAC (MACCTL `ENABLED` off, IRQ 0x1 `MAC_SUSPENDED`)
before PHY and radio register access; the ucode must stop TX/RX and idle
while suspended. The b43-next DEBUG build warns on PHY/radio access with the
MAC enabled (seen flooding on corerev 42, item 5).

## Not checked

None of these were run in vchip: it
has no PHY model. The values are b43-next's, mostly from bus traces of the
stock drivers.
