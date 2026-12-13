# Receive: what an open ucode must do (spec, observables only)

Scope: the 784.2 hardware generation driven by b43-next (corerev 30 N-PHY,
corerev 26/29 HT-PHY, corerev 40/42 AC-PHY; corerev 11/16..25 alike unless
said). Sources: OpenFWWF's public interface (`spr.inc`, `cond.inc`), b43-next
(what the host reads), brcmsmac's `struct macstat` (counter names), real RX
headers captured from b43-next on BCM4360/BCM4352 (corerev 42) and BCM43217
(corerev 30), and the vchip RX engine model (aleferri/b43-tools, `rxe.py`).
Items marked *model* are hypotheses about the hardware that the ucode relies
on; the rest is checked.

## 1. Hardware interface the ucode uses

| what | where | notes |
|---|---|---|
| PLCP received | condition 0x0E | acknowledge (EOI) when taken |
| frame complete | condition 0x06 | stays set while the frame is in the RX buffer; also latched until EOI |
| FCS good | condition 0x03 | set at the frame's end when the FCS is good |
| RX FIFO busy | condition 0x0B | rises after a push and falls when the copy to the FIFO is done |
| RA / BSS match (before corerev 40) | conditions 0x60 / 0x66 | |
| address lookup (corerev 40+) | command 1 in SPR 0x260, done = SPR 0x271 bit 0 | *model*: conditions 0x61 RA = SELF row, 0x62 TA = BSSID row, 0x63 addr3 = BSSID row or broadcast, against the 64-row address match table the host fills (b43-next `b43_amt_write()`) |
| frame bytes received | SPR 0x00C (FRAMELEN) | counts bytes already in the RX buffer |
| RX status | SPR 0x00D | bit 12: valid PLCP in; bit 13: frame data arriving (*model*, LP-PHY ucode needs it within 14 us); bit 14: all of the copy in shared memory; bit 15: overflow |
| frame format | SPR 0x00E | bit 13 OFDM; bits 10..12 format (0 CCK, 1 OFDM, ...) on arch15 cores |
| PHY RX status words 0..5 | SPR 0x009, 0x00A, 0x01A, 0x01B, 0x022, 0x023 | from the PHY |
| RX timestamp | SPR 0x11F | TSF low word at the PLCP |
| frame copy | SPR 0x001 (word offset), 0x002 (byte length) | the first bytes of the frame are copied to shared memory; with the HT and AC PHY one word after the offset. Corerev 11 initvals leave the length 0; the host side must set it (0xB4 on later cores) |
| next frame waiting | SPR 0x02B | bit 15 set: none |
| push / drop | SPR 0x004 (FIFOCTL1) | bit 0 push RX header + frame to the host FIFO, bit 4 drop; bit 5 = 2 bytes of padding between header and frame |
| RX header to push | SPR 0x007 (word offset in SHM), 0x008 (length in words) | |
| frame control (corerev 40+) | SPR 0x241 | |
| 20 MHz sub-bands of the frame (corerev 40+) | PHY register 0x143 bits 12..15 | *model* |
| frame count (corerev 40+) | SPR 0x293 | counts PLCPs; low 6 bits go to RX header word 9 bits 10..15 |
| ucode flags as conditions | SPR 0x06C bit n = condition 0x50 + n | the ucode sets and tests them itself |

From corerev 40, SPR 0x290 must hold 1 (784.2's boot writes it): without it
the RXE takes each pushed header but nothing reaches the RX DMA ring.

## 2. RX header the host reads (b43-next `b43_rxhdr_fw4`, AC layout at the same offsets)

Pushed in front of each frame; the DMA places the frame at offset 38
(corerev < 40) or 40 (AC). Words (16-bit, little endian):

| word | content |
|---|---|
| 0 | frame length: PLCP + MPDU + FCS |
| 1 | 0 |
| 2..7 | PHY RX status 0..5 (corerev 30: words 2..5, 6/7 = 0). Word 2 bits 0..1 frame type (CCK 0, OFDM 1, VHT 3); AC word 3 low bits the RX core mask (0x3 on 2 chains, 0x7 on 3) |
| 8 | MAC status low: 0x8000 always set; 0x1 FCS error, 0x2 response (ACK/CTS) sent, 0x4 padding, 0x8 decryption attempted, 0x10 decryption error |
| 9 | MAC status high: corerev 30: 0x0106; corerev 42: bits 1..2 = 3, bit 8 set, bits 10..15 a frame counter |
| 10 | RX timestamp (TSF low at the PLCP) |
| 11 | channel: corerev < 40 `(channel << 3) | PHY type`; AC the chanspec the host wrote to SHM 0x50 (e.g. 0xE02A = channel 36, 80 MHz) |
| 12.. | 0 |

## 3. Behaviour: which frames go to the host

Observed with b43-next as an AP, checked through the macstat counters (SHM
from word 0x70, names from brcmsmac):

| frame | counter | pushed | response |
|---|---|---|---|
| unicast data for the station | rxdfrmucastmbss | yes | ACK (txackfrm) |
| unicast data for another station | rxdfrmocast | no | no |
| bad FCS | rxbadfcs | no | no |
| broadcast probe request, wildcard BSSID, on the control sub-band | rxmfrmmcast | yes | no |
| probe request for another BSSID, or off the control sub-band | rxmfrmmcast | no | no |
| beacon of the own BSS | rxbeaconmbss | yes | no |
| beacon of another BSS (no BEACPROMISC) | rxbeaconobss | no | no |
| any frame with a PLCP | rxstrt | | |
| frame longer than SHM 0x10 (max RX frame length) | rxfrmtoolong | no | |

Frames back to back are each judged on their own; the response to one frame
must not keep the next from being received.

## 4. PSM setup the hardware needs (784.2 at boot, black-box; OpenFWWF does the same)

Found when the open ucode ran on an RT-AC56U (2026-11-16): without these it
saw PLCPs (rxstrt) but never a completed frame, while vchip, which ignores
them, worked. Final values 784.2 leaves after boot (vchip, corerev 30 / 42):

| SPR | name (OpenFWWF spr.inc) | value | what OpenFWWF says |
|---|---|---|---|
| 0x049 | PHY_HDR_Parameter | 0x0002, written whole before it reads PHY register 0 at init and again after | OpenFWWF sets bit 0 for the read, but bit 0 is MAC_PHY_RESET in b43.h (B43_PSM_HDR_*), 0x0002 MAC_PHY_CLOCK_EN: the open ucode, doing as OpenFWWF, reset the PHY at every ucode start |
| 0x05C..0x05F | BRWK0..3 | 0x7360, 0 / 0x0001, 0x730F, 0x0257 | set at the end of the MAC suspend; OpenFWWF 0x7360, 0, 0x730F, 0x0057 |
| 0x054..0x057 | BRCL0..3 | 0xFFFF, then 0 | cleared around the RXE suspend handshake |
| 0x004 | RXE_FIFOCTL1 | bit 2 set, waited for clear | the RXE suspend handshake |
| 0x1E0 | WEP_CTL | 0x0700 / 0x0150 | 0x8300: hardware crypto off |
| 0x1E8 | WEP_0x50 | 0x0300 (corerev 30) | 0x0303 suspended, 0x0301 running |
| 0x04E, 0x046, 0x067 | GPIO_OUT, PSM_0x0c, PSM_0x4e | 0 | cleared at init |
| 0x048 | BRC | 0 | cleared at the MAC suspend |

Also at boot, on both corerev 30 and 42 (names from Broadcom's public d11.h,
SPR n = MMIO 0x400 + 2n), found when the open ucode's frames read bad FCS
and its beacons did not reach the air:

| SPR | name (d11.h) | value | when |
|---|---|---|---|
| 0x078 | psm_corectlsts | 0x0020, then 0x2020 (bits 5 PPAR, 13 PPAS) | in the init, before the MAC suspend |
| 0x15A | btcx_ctrl | 0x0003 (BTCX_CTRL_EN, BTCX_CTRL_SW: the coex block on, software override) | after the MAC is enabled |
| 0x15C | btcx_trans_ctrl | 0x0040 (BTCX_TRANS_ANTSEL: the ANTSEL output) | right after |
| 0x081 | txe_aux (OpenFWWF SPR_TXE0_AUX) | 0x00C4, 0x00C8, 0x00CC, then 0x00C0 (bits 2-3 stepped), each a few instructions apart; then the N-PHY's TIMEOUTSTATUS (0x235) read through SPR 0x018/0x019 | after the coex setup, at each MAC enable |

## 5. The RX FIFO command per frame (784.2, black-box; vchip does not need it, the hardware does)

784.2 writes SPR_RXE_FIFOCTL1 (0x004) whole, around a base of 0x20C0 (bits 6,
7, 13), never just the push or drop bit; OpenFWWF too sets bit 1 before it
analyses a frame. The open ucode, which only ORed the push/drop bits in, saw
frames start but never complete on an RT-AC56U.

When matters (vchip, timed against the model's PLCP and frame end; the same
for 40- to 1000-byte bodies): 784.2 puts the RX FIFO in its start state at
the PLCP and leaves it there for the whole frame, with SPR 0x02A
(SPR_RXE_0x54) at 0x0006; everything else comes 0.15 us after the frame's
end. The open ucode, which did all of it at the PLCP and set up the crypto
engine mid-frame, got bad FCS on every frame on the RT-AC56U.

| when | corerev 30 | corerev 42 |
|---|---|---|
| PLCP | TXE0_CTL 0, SPR_BRC 0, SPR 0x024 = 0x0C02, SPR 0x02A = 0x0006, FIFOCTL1 0x0040 | TXE0_CTL 0, SPR_BRC 0, a PHY register access (0x0143 through SPR 0x018/0x019), WEP_CTL (0x1E0) = 0, SPR 0x02A = 0x0006, FIFOCTL1 0x0040, SPR 0x265 = 3 |
| until the frame's end | nothing | nothing |
| frame end | SPR_BRC 0x0140, SPR 0x02A = 0, FIFOCTL1 0x20C0, NAV (0x186, 0x180), WEP_CTL 0x8300 then 0x0300, SPR 0x1E4 0, 0x1E8 0x0300, 0x1EC 0, FIFOCTL1 0x20C2 | SPR_BRC 0x0140, SPR 0x02A = 0, FIFOCTL1 0x20C0, the address lookup (0x260), NAV, WEP_CTL 0x0150, FIFOCTL1 0x20C2 |
| push | FIFOCTL1 0x20C1, then 0x20C0 at once (on the chip bit 0 does not clear by itself: waiting for it hangs); then SPR 0x047 (OpenFWWF SPR_MAC_CMD) = 0x0100, FIFOCTL1 0x20C2, 0x20C0, 0x0004, 0; SPR_BRC 0x0100 | FIFOCTL1 0x20C3, 0x20C2, then 0x20C0; SPR 0x265 = 7 |
| drop | SPR 0x024 0x0C02, 0x02A 0; FIFOCTL1 0x0014, 0, 0x0010; the crypto engine reset (SPR 0x1E4 2, WEP_CTL 0x8300/0x0300 twice, SPR 0x1E8 0x0309/0x0300); FIFOCTL1 0x0014, 0, 0x0010 again; SPR 0x1EC 0x0009 then 0 (a bad-FCS frame, vchip; with condition 0x0D up first MAC IRQ 0x0100 through SPR 0x042, a third FIFO drop and SHM 0x09D, rxf1ovfl, counted) | the same |

### SPR 0x02A is a mark (corerev 30, RT-AC56U, black-box)

b43-tools' vchip models SPR 0x02A as a mark (origin/vchip f84d052): while it
is not zero, the RXE raises COND_RX_COMPLETE once FRAMELEN reaches it and
holds the frame there until the PSM acknowledges the condition (EOI). On an
RT-AC56U the open ucode, which wrote 6 there at the PLCP and took that
COND_RX_COMPLETE for the frame's end, saw what looked like a hold:
FRAMELEN stopped at 6 while the frame arrived, the copy and the push came
after the end, frames over the RX buffer's ~383 bytes were cut, and the count
came out 2 bytes short (a 209-byte beacon read 207; 784.2 counts it whole).

What the open ucode does instead, measured on the chip with a one-frame
event log in test builds (copy pointer SPR 0x027 against FRAMELEN) and with
PC pings fixed at 24 Mbit/s and at MCS 7, 1200-byte frames 56/60 both:

| when | corerev 30 (the open ucode) |
|---|---|
| PLCP | SPR 0x024 = 0x0C02, SPR 0x02A = 6, FIFOCTL1 0x0040 |
| the mark (COND_RX_COMPLETE at 6 bytes) | its EOI, SPR_BRC bit 6, SPR 0x02A = 0, FIFOCTL1 0x20C0: the frame streams, the copy pointer one word per two bytes |
| 38 bytes in | WEP_CTL 0x8300 then 0x0300, FIFOCTL1 0x2082 (drains the RX buffer into the FIFO) |
| frame end | the push as below, no second 0x20C0 / analyse write |

FIFOCTL1 bit 6 (0x0040) during a frame restarts the copy right after the
PLCP: with 0x20C2 (784.2's analyse value in the model) at 38 bytes the copy
then held the PLCP and the bytes from 38 on, the header gone. 0x2082 is the
same step without it. With no drain at all, frames stop at the RX buffer's
383 bytes. Without the 0x20C0 at the mark the frame stays held (FRAMELEN 6)
and one byte is lost from the copy and the count at the release.

On the chip the push takes the RX header out of shared memory after the
command, and SPR_RXE_RXHDR_OFFSET moves on by the words taken: under 784.2
it reads 0x0772 (0x0766 + 12) after every push. The RXE stops taking the
header while the PSM itself accesses shared memory: the open ucode, going
straight on to code that reads and writes shared memory, left the offset at
0x076A (4 words), no frame reached the host and the RX FIFO filled. With no
shared-memory access until the offset has moved past the header, every
push took it whole and the RX DMA ring advanced. vchip copies the header at
once and leaves the offset where it is.

The FCS verdict (condition 0x03) comes some microseconds after the frame
end on the BCM43217: the open ucode, testing it 3 us after the end, read
~97% of frames bad (784.2 ~7% on the same air); with a few microseconds
more (a test-only snapshot in that path) 70-76% read good. It now waits
for the condition up to 10 us after the end.

On an RT-AC56U (BCM43217) under the open ucode condition 0x61 (register 6
bit 1) was seen once during receptions of frames to our address, and
condition 0x60 not at all; latching 0x61 while the frame arrives caught 2
of 6 frames in one test and none in the next ones, so it is not the match.
The RXE copies the frame's first bytes into shared memory after the frame
end, while the PSM steps FIFOCTL1 0x20C0 / 0x20C2. Setting the crypto engine
for reception (WEP_CTL 0x8300/0x0300, SPR 0x1E4/0x1E8/0x1EC) right after
0x20C0 cut or shifted that copy around addr1 on an RT-AC56U, and left the
RXE status (SPR 0x00D) low bits at 0x1F and its pointer (SPR 0x027) at 0x0769;
784.2 sets it ~0.5 us after 0x20C0 (vchip). Set once the copy is in shared
memory (SPR 0x00D bit 14), the copy is aligned, the status low bits are 0
and the pointer rests at 0x0767, as under 784.2 (0x0766).

Even with the copy aligned, condition 0x60 did not come for frames to our
address under the open ucode. The RCM's entries 0-2 hold our address (b43-next
writes them through MMIO 0x420/0x422); the ucode reads them through SPR 0x010
(index) and 0x011 (data), where a data read returns the previous index's
word unless a dummy read follows the index write. The open ucode compares
addr1 with them when 0x60 is not up.

784.2 tests 0x60 right after FIFOCTL1 = 0x20C0 at the frame end (vchip) and
spins through receptions (~1240 tests of RX_COMPLETE for one frame). Under
the open ucode the RXE's frame copy goes wrong around the end of addr1
(a byte missing or garbled there), 784.2's is aligned: open.

The same holds while a frame arrives: the RXE copies its first
SPR_RXE_Copy_Length bytes into shared memory, so the open ucode keeps off
shared memory from the PLCP to the frame's end (no status store, no counter,
no TX setup in that time).

Without the steps after the push the open ucode's pushes never reached the
host on an RT-AC56U: the RX DMA ring's current descriptor stayed 0, no RX
interrupt came, and a build that pushed every frame stopped handling frames
after 10 (rxstrt kept counting); under 784.2 the ring advances.

The RX header the push sends goes from shared memory at SPR_RXE_RXHDR_OFFSET
(a word address): 784.2 keeps it at word 0x0766 (12 words, corerev 30) and
0x07E8 (14 words, corerev 42), below word 0x800. vchip reads it wherever it
is; on the chip the open ucode's header at word 0x0E00 reached nothing on
the host (no probe response to a probe request that read FCS good).

On the BCM43217 (RT-AC56U) the frame-end condition can come while the
frame still arrives: test-only snapshots under the open ucode caught it
11 us after the PLCP with SPR_RXE_0x1a (rxe_status1) 0x3A00: bit 13 (the
vchip model's STATUS_DATA, "bytes still arriving") and bit 12 (STATUS_PLCP,
which stays until the push or drop) set, and those frames read bad FCS; the
frames read good had bit 13 clear by the time of the FCS test. The frame's
end is bit 13 clear.

### Frame end on the RT-AC56U under the open ucode (2026-11-16, test-only snapshots)

At the frame's end, after a 3 us tail, conditions 0x00..0x7F on the BCM43217
(corerev 30) were the same for every frame, the neighbours' beacons that
recur every 100 ms with the same lengths included: 0x00-0x0F 0x0110,
0x20-0x2F 0x0030, 0x30-0x3F 0x7007, 0x40-0x4F 0x0100, 0x70-0x7F 0x8000.
Condition 0x03 (FCS good in OpenFWWF and in the vchip model) never set, and
not acknowledging it at the PLCP changed nothing. SPR_RXE_0x1a read 0x4080
at every end (vchip: 0x5000). 784.2 counts about 60% of the same air as
good, so the FCS verdict comes from somewhere these snapshots do not show,
or the open ucode's RX setup corrupts the frames. Not settled.

784.2 writes SPR_PSM_COND (0x06C, d11.h psm_brc_1, "PSM external condition
bits" in OpenFWWF) all the time: 0 in its idle loop, 0x0100 while it
handles a received frame, 0x0040 elsewhere. The open ucode does not.

The core's registers at idle on the RT-AC56U, 2.4 GHz, 784.2 against the
open ucode (MMIO 0x400-0x7FE through b43-next's debugfs, registers whose
reads may pop data skipped; unmapped addresses return stale bus data):
rxe_status1 (SPR 0x00D) 0x4017 / 0x4000, rxe_status2 (SPR 0x00E,
OpenFWWF's ENCODING) 0x0440 / 0x4000, RXE_FIFOCTL1 0x0800 / 0x0802,
wepivloc (SPR 0x1E1) 0x001E / 0, MACCMD 0x0006 / 0x0015 (the open ucode
leaves the host's background-noise request, bit 4, pending).
In vchip 784.2's verdict on a frame follows condition 0x03 only; SPR 0x00E
can hold anything.

## 6. Corerev 42: the MAC header's progress in SPR 0x240 (BCM4352, black-box)

Regwatch on the RT-AC56U's BCM4352 under 784.2, 600-byte QoS data frames to
us (aleferri/b43-next-traces#3, `regwatch-240-600.txt`): SPR 0x240 (MMIO
0x880) builds up while the MAC header arrives, at ~8-byte resolution:

| FRAMELEN | SPR 0x240 |
|---|---|
| 0x0E | 0x0008 |
| 0x16 | 0x0018 |
| 0x1E | 0x0028 |
| 0x26 | 0x0031 |

Bit 0 comes once the header is in. 784.2 takes its second streaming step
(FIFOCTL1 0x20C0 / 0x20C2, WEP_CTL, SPR_BRC 0x0142) on it, mid-frame, and
pushes at the end; with SPR 0x240 held at 0 (vchip before `--hdr240`,
aleferri/b43-tools#6) it waits for the frame's end instead. Under the open
ucode the register reads differently (0x0000 / 0x0200 at FRAMELEN 0x0A,
0x0019 / 0x0021 at 0x1A), so some of its bits follow what the ucode writes.
