# Transmit before corerev 40: what an open ucode must do (spec, observables only)

Scope: the classic TX FIFO engine of the cores before corerev 40 (corerev 30
BCM43217 checked against hardware). Sources: OpenFWWF/`spr.inc`, b43-next's
TX header and TX status handling, real TX headers and TX statuses captured
from b43-next on a BCM43217, and the vchip TX model (aleferri/b43-tools#2,
`txe.py`). *model* marks hypotheses about the hardware.

## 1. Host side the ucode can rely on (b43-next)

- MACCMD bit 2 (DFQ_VALID) set (initvals); the ucode sends from its FIFOs only
  with it.
- HOSTF1 (SHM 0x2F) bit 8 EDCF, IFSCTL (SPR 0x144) bit 2 USE_EDCF, and the four
  queues' EDCA parameters from SHM 0x240 (16 words a queue: txop, cwmin, cwmax,
  cwcur, aifs, bslots, reggap, status with 0x100 = updated). Without EDCF the
  frames are taken from FIFO 3 only.
- Retry limits: short 7 in scratch register 6, long 4 in 7; fallback limits 3
  and 2 in SHM 0x44/0x46.
- Watchdog (b43-next `b43_periodic_every15sec()`, open-source firmware only,
  that is firmware loaded from `b43-open`): every 15 s the host checks
  scratch register 1 (PSM r1, `B43_WATCHDOG_REG`) and writes 1 to it; the
  ucode clears it in its idle loop. Still non-zero at the next check, the
  host logs "Firmware watchdog: The firmware died!" and restarts the
  controller. The capability word `B43_SHM_SH_FWCAPA` (SHM 0x42) tells such
  a host about hardware crypto (`B43_FWCAPA_HWCRYPTO`) and QoS; left 0, the
  host does crypto in software.
- TX header (b43-next `b43_txhdr`, 118 bytes on corerev 30) then the frame;
  the PLCP is the header's last 6 bytes.

## 2. Hardware interface

| what | where | notes |
|---|---|---|
| FIFOs holding a frame | SPR 0x0A3 bit n | |
| any frame queued | SPR 0x087 bit 0 | *model* |
| request priority | SPR 0x0A5 (OpenFWWF SPR_TXE0_FIFO_RQ_PRI) = the FIFO, before the pick | 784.2, vchip |
| pick a FIFO / take its frame off | SPR 0x0A0: bit 14 + FIFO in bits 8..10 / bit 13 | |
| move bytes | SPR 0x0B4: source FIFO in bits 8..12, destination in bits 0..1 (1 shared memory, 2 PHY, 3 discard, 0 rewind to the frame start), bit 2 use SPR 0x0B5 (byte count); shared-memory byte address in SPR 0x0B6 | condition 0x2F while a copy runs |
| address command | SPR 0x1F0 bit 2 with an address in SPR 0x1F2..0x1F4, done when the bit clears | |
| TX status | SPR 0x08C..0x08F, written with 0x08C bit 0 set | read by the host as XMITSTAT_0 = 0x08D << 16 | 0x08C, XMITSTAT_1 = 0x08F << 16 | 0x08E |

On an RT-AC56U (BCM43217) condition 0x2F does not cover a copy from the
moment of the SPR 0x0B4 write: a test right after the write finds it clear
and SPR 0x0B5 still holding the whole count, which reads 0 well under a
microsecond later. A FIFO command (SPR 0x0A0 pick) or another 0x0B4 write in
that window cuts a copy short: an 88-byte header copy followed at once by a
pick kept only its first 6 bytes. 784.2 issues its next TXE command about
1.4 us after starting the header copy (vchip).

The MAC-PHY interface lines read back in phydebug (MMIO 0x158; brcmsmac
d11.h: bit 0 CRS, bit 1 TXA the PHY takes a byte, bit 2 TXF the MAC tells the
PHY to transmit, bit 3 TXE the PHY signals a TX error, bits 4-7 RX). On an
RT-AC56U under 784.2 a 203-byte beacon at 6 Mb/s shows TXF with TXA for its
whole air time, and the template's byte count (SPR 0x0B5) is already 0 when
TXF rises: the TX engine moves the frame ahead of the PHY's start. TXE
follows the PHY's TX error latches (PHY 0x007 and 0x0C07).

On an RT-AC56U the crypto engine sits on the TX engine's way to the PHY:
with WEP_CTL (SPR 0x1E0) bit 9 set (0x0300, 0x8300: the values the ucode
leaves for reception) the TX engine hands the PHY three 32-bit words of the
template and stops; with bit 9 clear (e.g. 0x0100, 784.2's value after a
frame's start, or 0) the whole frame goes over at once.
The crypto engine must stay out of its RX mode until the frame's TX_DONE:
setting it back right after the select (where vchip's TX_DONE already came)
stops the transfer the same way.

784.2 copies a queued frame's TX header to shared memory at byte 0x0A64
(FIFO 3) or 0x098C (FIFO 1), below word 0x800 (vchip, SPR_TXE0_TX_SHM_ADDR).
The open ucode's copy at word 0x0E40 gave the host a TX status with the
cookie 0xCBA9 on an RT-AC56U, which no b43 DMA ring hands out (the top
nibble is the ring index + 1): on the chip that copy did not hold the header.

784.2 picks the FIFO (SPR 0x0A0 = 0x4000 | FIFO << 8) and rewinds it (SPR
0x0B4 = FIFO << 8) before it copies the header, and again before it sends, and keeps SHM_TXFCUR (SHM 0x30) at
FIFO << 8 (OpenFWWF does both too). vchip copies from the FIFO without the
pick. Without the rewind the open ucode's copy on an RT-AC56U started
4 bytes into the header (SHM 0x0A64 held the header from `mac_frame_ctl` on:
every field read 2 words off, the TX status cookie 0, PHY TX error bit 7 and
nothing on the air for probe requests); vchip's copy starts at the frame
start either way.

The response timeout (784.2, vchip): at the start of every frame's
contention SPR 0x115 (spr.inc SPR_TSF_0x2a) and 0x116 (SPR_TX_FES_Time) are
cleared; for a frame that wants an ACK (MAC control IACK) SPR 0x112
(SPR_TSF_0x24) = 0x00F2 and 0x115 = 0x05E0 follow, and 0x115 is cleared
again once the response or the timeout (condition 0x23) is in. 784.2
writes SPR_TXE0_TIMEOUT (0x083), which OpenFWWF arms instead, only as 0.
On an RT-AC56U the open ucode, without either, waited for its first
probe response's ACK forever (TX_STATE stuck in its ACK wait): the vchip
model raises 0x23 without any of this.
With 784.2's timer writes added, condition 0x23 still never came on the
chip (rxrsptmout stayed 0); so the open ucode also ends the wait by the
TSF, 400 us after the frame's end (an ACK at 1 Mb/s, CCK, takes about
300 us).

After COND_TX_DONE 784.2 does not write TXE0_CTL 0: after a beacon it
leaves it until the next TBTT, after a queued frame it writes 0x4000 once
the TX status is out (vchip). The open ucode, which wrote 0 at COND_TX_DONE,
measured 19-20 us from COND_TX_NOW to COND_TX_DONE for a 203-byte beacon at
6 Mb/s on an RT-AC56U (about 280 us on air), and nothing was received from
it: on the chip COND_TX_DONE comes before the frame has left the PHY, and
clearing TXE0_CTL then ends the transmission after the PLCP.

TXE0_CTL (SPR 0x080) to start a frame's contention (784.2, vchip, eight
captured BCM43217 frames from FIFOs 1 and 3): 0x4C1D, with bit 8 (0x0100)
added for a probe response (fc 0x0050); the beacon's 0x4D95 has it too, so
bit 8 is taken as "insert the TSF". An ACK/CTS goes with 0x4021. The vchip
model raises COND_TX_NOW for any value; on an RT-AC56U the open ucode's
0x4001 sent beacons but never a queued frame (a probe response stayed in
FIFO 3, SPR 0x0A3 = 0x0008, and the host saw no TX status).

Conditions acknowledged in the main loop (784.2, vchip, two beacon
intervals): on (nearly) every pass it acknowledges 0x05 (OpenFWWF
COND_RX_BADPLCP), 0x08, 0x09, 0x0E, 0x20, 0x21, 0x29 (COND_TX_NAV), 0x2B,
0x2C, and in the PHY condition register 0x30 (COND_PHY0), 0x31 (COND_PHY1),
0x32 (COND_RADAR), 0x36 (COND_PHY6) and 0x39; TX_DONE (0x22) it mostly only
tests, acknowledging it once per transmission. The open ucode acknowledged
none of 0x05, 0x08, 0x09, 0x29 and 0x30-0x39.

The TX conditions (784.2, vchip): right after starting each transmission
(0.7 us after a beacon's TXE0_SELECT, just after a queued frame's start) it
acknowledges condition 0x2D (OpenFWWF COND_TX_PHYERR, "check for PHY TX
errors"); on every pass of its main loop it acknowledges 0x2B
(COND_TX_UNDERFLOW) and tests 0x2D. The project's AC-PHY notes found 0x2D,
held until its EOI, blocking the beacon. The open ucode acknowledged
neither: on an RT-AC56U its beacons stopped after the PLCP with the PHY's
TX error bit 5, even hot-swapped onto 784.2's initialised chip.

## 3. TX status the host expects (b43-next `b43_decode_txstatus`)

| field | bits of XMITSTAT_0 |
|---|---|
| cookie (frame ID from the TX header) | 31..16 |
| frames sent | 15..12 |
| RTS sent | 11..8 |
| PM indicated / intermediate / A-MPDU | 7 / 6 / 5 |
| suppress reason | 4..2 |
| acknowledged | 1 |
| valid | 0 |

XMITSTAT_1: sequence number in 15..0 (the ucode's own counter where the
header asks it to assign one), PHY status in 23..16.

Observed on a BCM43217 for frames b43-next queued: 0x1001 for frames sent
once without an ACK expected (probe responses, group-addressed data), 0x1003
for frames acknowledged at the first try, 0x1103 where an RTS went first.

## The ACK on corerev 40+ (784.2's register writes, black-box)

After a unicast frame for the station (vchip, `rxframe.py`; register names
from Broadcom's public d11.h, SPR n = MMIO 0x400 + 2n):

| when | register | value |
|---|---|---|
| frame end | TXE0_CTL (0x080) | 0 |
| | TxPlcp (0x323, 0x324) | `0x01C0 \| w1`, `w2` of the response rate's block |
| | TME values 12 / 14 / 16..20 (0x0E6, 0x0E7, 0x0E8..0x0EA) | FC 0x00D4 / duration from the block's word 3 / RA = the frame's addr2; TME mask 12 (0x0C6) 0xFFFF |
| | TXE0_PHY_CTL (0x086) | 0x8001 |
| | TXE0_CTL | 0x4021 (FCS, engine on) |
| COND_TX_NOW | BMCCmd (0x0A4) | 7 (FIFO 7) |
| | TXE0_WM0/WM1 (0x084/0x085) | 0x07C0 / 0 |
| | BMCReadLength (0x095), BMCReadReq (0x093) | 10, 0x8580 |
| | TxSerialCtl (0x320), TXE0_SELECT (0x0B4) | 0x8001, 7 |

The response rate's block is the one b43-next fills in `b43_bsinit_ac()`:
its word address is SHM word `0xE0 + rate` (the OFDM direct map at byte
0x1C0, rate = the 4-bit SIGNAL rate, 0xB for 6 Mb/s); words 1 and 2 hold
the response PLCP (`0x01C0 | rate` = 14 bytes, then 2), word 3 SIFS + the
ACK's airtime. In vchip the map is empty and 784.2 reads SHM words 0..3
instead, which is why 0x01C2/0xC80F/0x52CA show there.

On corerev 40+ a PHY register access starts with SPR 0x018 bit 14 (with
bit 13 a read: 0x6000 | register; a write 0x4000 | register after the data
in SPR 0x019), the bit clearing when done. AC-PHY register 0x007 (b43.h:
the TX fault record's status) latches bit 13 when a frame's data runs out
under the PHY (with COND_TX_UNDERFLOW); writing the bit back clears it.

From corerev 40 the TXE_AUX steps of the earlier cores do not apply: 784.2
leaves the initvals' value (0x0060); stepped to 0x00C0 the PHY takes no
frame. The crypto engine must stay out of RX mode (WEP_CTL 0x0150) from the
select until TX_DONE, as before corerev 40: at 0x0010 (784.2's value at the
select) the TXE gives the PHY the whole frame; with RX mode back right
after the select (784.2's order in vchip) every frame underflows.

On corerev 40+ a single queued frame goes out as 784.2 sends it (vchip, chip
read-backs): the header copied to shared memory (BMCReadReq 0x8100, through
rate block 0), the frame's PHY TX control words from rate block 0 (word 1
with bit 14), AQM 0x209-0x20D, the engine idle, backoff 2, the FIFO
selected, the hand-over, then TXE0_CTL 0x4001 (on the chip nothing contends
for the frame without it); at COND_TX_NOW the frame read out of its FIFO
past the 124-byte TX header (BMCReadReq 0x8480), the PLCP from rate block 0
in TxPlcp (TxSerialCtl 0x0001, then 0x8001), the TME steps, the crypto engine
0x0040/0x0010 until TX_DONE, TXE0_SELECT 7. A response starts from the RX
path at its COND_TX_NOW (as before corerev 40); its PHY TX control word 0
must carry the chains and the channel's bandwidth (bits 14-15): a constant
0x8001 the PHY rejects.

On a PHY TX error (condition 0x2D) or a TX underflow (0x2B) from corerev 40,
784.2 counts it (macstat word 0x7F / 0x76), fills b43-next's fault record
(B43_SHM_SH_TXERR_AC784: AC-PHY 0x007, frame code 0x0020, then 1) and clears
the PHY's latch, writing 0xFFFF to AC-PHY 0x007 twice; for an underflow
WEP_CTL 0x0170 first. With the latch left set, frames after a failed one
fault too.

## Transmit on corerev 40+ (aleferri/b43-tools#3; names from d11.h)

| what | where |
|---|---|
| frames waiting, per FIFO | AQMFifoReady (SPR 0x21C) bit n: frames not yet handed over |
| copy part of a frame to SHM | BMCCmd (0x0A4) = FIFO; BMCReadOffset (0x094), BMCReadLength (0x095), XmtShmAddr (0x097, bytes); BMCReadReq (0x093) bit 15 go, bit 7 from the offset, bit 10 the frame handed over last (else the next to hand over); the 4-byte offload header is not in what is copied |
| hand a frame to the AQM | BMCCmd bit 9 (Aggregate) with the FIFO; clears when done |
| send | after the hand-over the engine raises COND_TX_NOW (AIFS); per MPDU SPR 0x0B8 = 0x000A (clears when done) for a VHT PPDU or an A-MPDU, then TxSerialCtl (0x320) = 0x8001 |
| response | the ACK (or Block Ack) received, or condition 0x23 (no response) |
| tell the AQM | AQMRcvdBA0..3 (0x203..0x206) the bitmap, AQMBaSSN (0x207), AQMRefSN (0x208); BMCCmd 0x8080 \| FIFO (UpdateBA): AQMAckCnt (0x21A); then bitmap 0xFFFF x4, SSNs 0, BMCCmd 0x8180 \| FIFO (UpdateBA, Consume): AQMConsCnt (0x21B). For an ACK: bitmap 1, SSNs 0 |
| TX status | SPR 0x08C = 0x87, then SPR 0x08D x7 (16-bit slots 7..1: 0, 0, 0, 0, 0, sequence, frame ID); 0x08C = 0, 0x08D = status (ACKED << 15 \| AQMConsCnt << 8 \| 3); 0x08C = 0x86, 0x08D x7 (slots 6..0 of package 2: time, 0, 0, 0, 0, 1, 1). The host reads w0 = frame ID << 16 \| status, w1 = sequence |

AC TX header (b43-next `b43_txhdr_ac`, offsets after the offload header):
mac_ctl_lo at 2 (bit 7 IACK: an ACK wanted, bit 6 AMPDU), mac_ctl_hi at 4
(bit 2 SVHT), cookie at 12, seq at 14.

## PHY TX control before corerev 40 (784.2, black-box; corerev 30 N-PHY)

The TX core mask: for a queued frame 784.2 builds TXE0_PHY_CTL as
(the header's `phy_ctl` & 0xC03F) | 0x2C00 | (SHM word 0x791 & 3) << 6
(vchip: 0x791 = 0, 1, 2, 3 gives bits 7:6 = 0, 1, 2, 3). Word 0x791 (byte
0xF22) is 1 after the initvals and was 2 under 784.2 on an RT-AC56U. The
0x2C00 comes through SHM words 0x5E/0x5F, which 784.2 sets to 0x0452 at
boot and which act as a pointer, not a value.

The PHY's own TX error register, N-PHY register 0x007 (`B43_NPHY_TXERR`,
also MMIO 0x3EE; write 1s to clear), read 0x0024 under the open ucode on an
RT-AC56U and 0 under 784.2. Bit 2 went away with core bits set in the PHY
control word; the AC-PHY notes of this project tie bit 2 to a core mask the
board does not have and bit 5 to PHY control word 1's bandwidth field.


Two words: TXE0_PHY_CTL (SPR 0x086) and the second word, b43-next's PHY TX
control word 1 (`B43_TXH_PHY1_*`: bandwidth in bits 0-2, 0 = 10 MHz,
2 = 20 MHz; mode; coding rate; modulation), in SPR 0x08A. Left at 0 the
frame goes out at 10 MHz.

| frame | SPR 0x08A | SPR 0x086 |
|---|---|---|
| queued (TX header) | the header's `phy_ctl1` (word 5) | the header's `phy_ctl`, then with the antenna bits (0x03C0) cleared and bits 10-13 replaced (0x2C00 in vchip) |
| ACK / CTS | word 9 of the 6 Mb/s rate block (block address in SHM word 0xF0 + 0xB, the basic rate table): 0x000A (20 MHz, CDD) on the RT-AC56U; 0x0002 in vchip's default SHM | SHM `ACKCTSPHYCTL` bits 0-5, OFDM encoding, bits 7:6 = 3 when word 1's mode (bits 5:3) is not 0 (none for SISO), bits 15:10 = 0x0B (0x2C00) |
| beacon | SHM `EXTNPHYCTL` (byte 0xB0) | SHM `BEACPHYCTL` & 0xC03F, ORed with antenna bits taken from SHM 0xB0 (bits 6-7) and word 0x70B (bits 8-9) |

On the RT-AC56U (BCM43217) under 784.2: EXTNPHYCTL = 0x0002,
BEACPHYCTL = 0xFCC1, ACKCTSPHYCTL = 0xFCC0 (b43-next leaves all TX power
bits set). Where 784.2 takes its bits 10-13 from is not settled. With the chip's SHM image in vchip
784.2's ACK is 0x2CC1 / 0x000A: word 1 follows rate block word 9 (0x3BB here;
0x0002 there gives 0x2C01 / 0x0002), and the rate block's word 10 changes
bits 15:10 (0xFFFF there gives 0xEC00), so the power field is computed from it
in a way not settled; 0x0B with word 10 = 0.

The response's rate block is the one b43's OFDM basic rate map (SHM byte
0x1E0, `B43_SHM_SH_OFDMBASIC`) gives for 6 Mb/s (word 0x0FB): the 6 Mb/s block
in AP mode, the 12 Mb/s block on a station on an RT-AC56U. Its words 1-2 are
the response's PLCP SIGNAL for that rate (length 14: 0x01CB at 6 Mb/s,
0x01CA at 12 Mb/s); with word 9 from the block but a fixed 6 Mb/s PLCP the
PHY sent nothing. 784.2 ACKs at 12 Mb/s on a station.

## CTS-to-self before corerev 40 (784.2, vchip, capture 12; black-box)

For a queued frame with `B43_TXH_MAC_SENDCTS` 784.2 first sends the header's
CTS (598 format: `rts_plcp` at byte 88, then the 10-byte CTS; 16 bytes to
the PHY, the TXE adds the FCS) after the frame's own contention:

| step | SPR writes |
|---|---|
| before contention | 0x116 (`TX_FES_Time`) = the header's `tx_fes_time_norm` (also for frames without a CTS); 0x086 = the header's `phy_ctl` with the encoding (bits 1:0) from `extra_ft` bits 3:2 (`B43_TXH_EFT_RTS_*`), bit 4 (short preamble) from `mac_ctl` bit 30, then the queued frame's antenna/power rule; 0x08A = `phy_ctl1_rts` |
| TX_NOW | rewind, skip 88 (`SELECT` 0x0307 for FIFO 3), `TX_COUNT` 16, `SELECT` 0x0326 (to the PHY, the count, end of frame) |
| TX_DONE | `txctsfrm` (SHM 0x072) + 1; 0x086/0x08A for the frame; the response timer (SPR 0x112 = 0x00F7 for an HT frame, 0x00F2 for a legacy one); `TXE0_CTL` 0 then 0x4001 |
| TX_NOW again | the frame from its PLCP (byte 112) as without a CTS |

The status then has RTS count 1 (word 0 bits 8-11). Its word 1 (the
sequence number) is 0 when the header has no `HWSEQ`.

With `B43_TXH_MAC_SENDRTS` instead the same RTS fields hold an RTS (16 bytes
after the 6-byte PLCP, 22 to the PHY with SELECT 0x0n26). 784.2 skips to them
the same way (with a SELECT 0x0n00 source write between, which does not
rewind); the frame follows the station's CTS SIFS later. Without a CTS the
open ucode sends the RTS again up to the short retry limit and reports the
RTS count, frame count 0.

On the RT-AC56U (b43-next with aggregation on N-PHY) the HT frames to a
station come as single-MPDU A-MPDUs with `SENDRTS` instead (mac_ctl 0x060F,
`extra_ft` 0x16; captures/ac56u-2g-txhdr-ampdu.txt); 784.2 then counts per
frame `txrtsfrm` (0x071), `rxctsucast` (0x08D) and `txburst` (0x0AA), and
the station answers with a Block Ack (spec/ampdu.md).

## Condition 0x08 (cond.inc COND_RX_WME8): EDCF upkeep (784.2, black-box)

vchip, condition 0x08 raised once on corerev 30: 784.2 sets TXE_AUX 0x00C0, reads N-PHY 0x183
(PACPROC_DBG) through SPR 0x018/0x019, clears SPR 0x149 (IFS medium-busy control), writes SHM byte 0x1528
(word 0xA94) = 8 and SHM words 0x36C/0x36D, sets SPR_BRPO0 (0x058) to 0xFCEF, reads PHY 0x183 again, then
for each EDCF queue block (SHM words 0x120, 0x130, 0x140, 0x150) writes word 6 (b43 B43_QOSPARAM_REGGAP),
clears SPR 0x147 and SHM 0x16D. On an RT-AC56U under 784.2 these read: BRPO0 0xFCEF, word 6 of the queues
7/3/1/1, SHM 0x36C/0x36D 0x09BF/0x0034; under the open ucode (which only acknowledges 0x08) 0xFDEF,
0x0D/8/4/3 and 0/0. 784.2 reads PHY 0x183 in ~13% of samples on the chip, so 0x08 is frequent there. Not
implemented yet; writing these values into the open ucode's state live did not change its TX stall.

## Condition handlers 784.2 has and vchip never runs (black-box, each condition raised once)

Raising every condition 0x00-0x7F once in vchip (corerev 30, the chip's SHM image) shows handlers beyond
an acknowledge for: 0x05, 0x0D, 0x0E, 0x54 (RX frame end / bad PLCP, counters), 0x08 (EDCF upkeep,
above), 0x09 (IFS 0x145), 0x20/0x2C/0x4C (TX start, TBTT, beacon), 0x21 (TX_POWER: FIFO_RQ_PRI 7, WEP_CTL
8700/0700, WEP 0x50/0x58, SHM 0x4ED/0x4F4/0x4F6), 0x22 (TX_DONE: IFS 0x149/0x14F, SHM 0x360/0x361/0x78C),
0x2B, 0x2D, 0x34 (PHY_HDR_Parameter 0x0002, MAC_CMD 0x0020), 0x36 (IRQ hi).

Condition 0x2B (TX underflow): FIFO_CMD 0x4300, WEP 0x48 = 2, the RX frame dropped (FIFOCTL1 0x14, 0x10,
0), WEP_CTL 8300/0300, WEP 0x50 0309/0300, WEP 0x58 0009/0, macstat word 0x79 (txfunfl) counted, SHM
0x4ED/0x4F4/0x4F6/0x4F7, then the OFDM and CCK TX error latches cleared (PHY 0x007, 0x0C07 = 0xFFFF). On an
RT-AC56U under the open ucode condition 0x2B comes once per beacon (~10/s): each beacon underflows.
