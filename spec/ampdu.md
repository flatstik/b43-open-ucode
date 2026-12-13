# A-MPDU transmit and block ack (spec, observables only)

What b43-next puts in the TX header for an aggregate and what it reads back.
Sources: b43-next `xmit.c` (`b43_generate_txhdr()`, `b43_txhdr_ac_ampdu()`),
`dma.c` (`b43_dma_tx_ampdu()`), `main.c` (`b43_txstatus_read_ac()`,
`b43_decode_txstatus()`, `handle_irq_transmit_status()`); the real statuses in
`captures/ac56u-2g-tx.txt` (BCM43217, corerev 30 ucode) and
`captures/ac56u-5g-tx.txt` (BCM4352, corerev 42).

## Pre-AC (598 header)

The host builds the aggregate: one TX header per MPDU, queued back to back in
one FIFO (`b43_dma_tx_ampdu()`, one A-MPDU per round).

| header field | value |
|---|---|
| MAC control bits 9-10 (`B43_TXH_MAC_AMPDU`) | 1 first, 2 intermediate, 3 last (or only) |
| MAC control `STMSDU` | on the first MPDU only |
| PLCP (first MPDU) | HT-SIG aggregation bit (byte 3 bit 3), length = the whole PSDU with delimiters and padding |
| `preload_size` (first MPDU) | FIFO bytes to load before the PPDU starts |
| per-MPDU null delimiters | `ndelim`: inserted by the ucode after the MPDU |

The ucode sends the MPDUs as one PPDU, then waits for the block ack.

Status: word 0 bit 5 (`for_ampdu`). An acked A-MPDU's status is followed by a
second package holding the block ack bitmap (bits 0-3 take the frame count's
place, then bits 1-4 and 8-31 of the next word 0 and all of word 1), starting
at the sequence number in word 1. A package whose bits 6:5 are not 01 means no
bitmap came; b43-next then completes the A-MPDU without block ack.

Real BCM43217 A-MPDU statuses (2.4 GHz): 123, 100 of them acked, 23 not
acked. The capture module logs in `b43_decode_txstatus()`, so each acked one
appears twice (on read, and when completed with its bitmap) and the bitmap
package itself is not in the capture.

### On the chip (BCM43217, corerev 30, HT20 download, host-sampled read-backs)

`baselines/pddown.sh` (pdtrace triggered on PHY debug bit 2, ~4.5 us per sample)
during a 40 Mbit/s UDP download to an HT station with a TX Block Ack session:

| observable | 784.2 | open ucode (2026-11-20) |
|---|---|---|
| PPDU (PHY debug bit 2 set) | 0.7-5.4 ms, the whole aggregate | ~400 us, the first member only |
| TXE0_CTL (MMIO 0x500) during it | 0x4000 (0x4001 just before) | 0x4c1c (0x4c1d before) |
| SELECT (0x568) during it | 0x0102; at each member's end 0x0118 for one sample, then 0x0102 again (sometimes 0x0105, 0x010c or 0x011a in between) | 0x0102, then 0x0118 and the PPDU ends |
| FIFO_CMD (0x540) | 0x0180; 0x0181 for one sample at member ends and after the last | not reached |
| TX_COUNT (0x56A) | 0 except one-sample values (0x1c, 0x20, 0x4c) at some member ends | |
| UDP download | 40 Mbit/s | 1.7 Mbit/s |

| SPR 0x0B8 (MMIO 0x570) | 0x080a at the PPDU's start, 0x000b after the first member, 0x0008 for one sample at a member's end then 0x000b again, 0x0003 for the last member | 0x0002 throughout |
| SPR 0x0B9 (0x572) | 0xbd40 | 0x5ea0 |
| TX_SHM_ADDR (0x56C) | 0x1410, then 0x09e4 after the first member, one-sample 0x09bc / 0x0990 at member ends | |

With members of different lengths (the station pinging during the download)
784.2's SPR 0x0B9 follows each member: 0xbd40 (3028 << 4) for the middle
members, 0x5ea0 (1514 << 4) for a shorter last one, one sample of 0 before a
rewrite: SPR 0x0B9 bits 15:4 are the current member's MPDU length, set at each
member's end.

Preload (the first member's `preload_size`, header word 36): 784.2 does not
arm the A-MPDU until SPR 0x092 >= preload_size (vchip, baselines/ampdu30p.py
--preload/--seed: preload 1000 sends from SPR 0x092 = 1000, 3000 from 3000;
unset, SPR 0x092 reads 0 and any preload holds it); it copies the header
again on each try. On the chip SPR 0x092 (MMIO 0x524) is the bytes queued in
the FIFO: 0x49b0 when an A-MPDU starts, less 0x0C48 (a member with its header)
at each member's end. b43-next raises preload_size by 1000 after every 10
underflows that a status with supp_reason PREV (3) makes it read from SHM
`TXFUNFL` (byte 0xEC) + 2 * the FIFO.

SELECT 0x0118 is the TXE's state at a frame's end in the FIFO (both ucodes'
PPDUs end in it). 784.2 keeps the PPDU going with TXE0_CTL 0x4000 and points
the TXE back at the PHY within ~5 us of each member's end.

## AC (corerev 42 header)

| header field | value |
|---|---|
| MAC low `B43_TXH_AC_MAC_AMPDU` (0x0040) | MPDU may be aggregated |
| `ampdu_dur` | max duration 0x152 << 4 (16 us units), density (802.11 code) in bits 0-3 |
| `max_agg_len` | 13 + the station's A-MPDU exponent |

Here the ucode aggregates: the host queues MPDUs flagged aggregatable and the
ucode builds the A-MPDU from them.

Status: one entry, two packages of four words in `XMITSTAT_0..3`, read twice.

| word | contents |
|---|---|
| package 1 word 0 | bit 0 valid, bit 2 intermediate, bit 3 PM, bits 4-7 suppress reason, bits 8-14 MPDUs covered (from the frame ID on), bit 15 acked, bits 16-31 frame ID |
| package 1 word 1 | sequence number of the first MPDU |
| package 1 words 2/3 | per rate block 0-3: attempts in bits 7:0 / 23:16, acked MPDUs in 15:8 / 31:24 |
| package 2 words 1/2 | block ack bitmap from that sequence number on |

Real BCM4352 statuses (5 GHz, 297 entries):

| MPDUs | acked | attempts (block 0) | acked MPDUs | count |
|---|---|---|---|---|
| 1 | yes | 1 | 1 | 86 |
| 1 | no | 1 | 0 | 71 |
| 1 | no | 0 | 0 | 13 |
| 1 | yes | 1 | 0 | 6 |
| 2..8 | yes | = MPDUs | = MPDUs | 64 |
| 28 | yes | 28 | 28 | 3 |
| 32 | yes | 32 | 32 | 27 |

So the ucode aggregated up to 32 MPDUs, and the attempts field counts MPDUs
sent (not PPDUs) at that rate.

## Not checked

vchip: pre-AC A-MPDU headers have not been run; the corerev 42 aggregation
has (aleferri/b43-tools#3, `txframe.py --ampdu`), without the hardware's
retries (next section). Block ack request/response timing (BlockAck at SIFS +
airtime of 32 bytes, `timing.md`) is from the host setup only.

## Failing A-MPDUs on corerev 42 (real, BCM4352; `captures/ac56u-5g-retry.txt`)

b43-next on the RT-AC56U sending to a phone that went into airplane mode
mid-transfer; TX headers and statuses captured in the same session. The
frames are aggregatable (mac_ctl_lo 0x40C0: IACK, AMPDU), four rate blocks
of the same rate. 23 queued MPDUs (sequence 0x93D..0x953) got no Block Ack:

| status of | word 2 / 3 (attempts per rate block 0..3, acked 0) | reading |
|---|---|---|
| 0x93D, the aggregate's first MPDU | 46 / 23 / 23 / 0 | 23 MPDUs x (2 at block 0, 1 at block 1, 1 at block 2): the hardware retries the whole A-MPDU with rate fallback, then gives up |
| 0x949 | 0 / 33 / 11 / 11 | the 11 MPDUs left from there, 3 + 1 + 1 tries from block 1 |
| the others, one MPDU each | 0 / n / 0 / 0, n = 22, 21, ... 2 stepping down; the last 1 / 0 / 0 / 0 | not understood: a count of the MPDUs left, not attempts? |

All not acknowledged (status 0x0103, one MPDU each, bitmap 0). Frames
without AMPDU (FIX_RATE, ring 4 multicast) report one attempt. What sets the
tries per block (2,1,1 once, 3,1,1 the other time) is not settled by one
capture.

## Receive: Block Ack for a station's A-MPDUs (corerev 30, observables)

Seen on the RT-AC56U (BCM43217, corerev 30) during an HT20 UDP upload from an rtl8821ae station that
has an RX Block Ack session with the AP (mac80211 agg_status: TID 0, RX 1). Sniffer captures of 784.2
(`baselines/assocpcapB.sh` with APHT=HT20, `baselines/pcapba.py`) and our ucode's own counters
(test-only DEBUGAMPDUCNT).

- The station's HT PPDUs carry HT-SIG2's Aggregation bit. In our ucode's PLCP copy (SPR_RXE_Copy_Offset
  base, corerev 30) the PLCP is words 0-2 and FC word 3; HT-SIG2's first byte is word 1's high byte, so
  Aggregation is word 1 bit 11 (0x0E: smoothing 0, not sounding, reserved, aggregation; frames outside
  the session 0x86, the bit clear).
- 784.2 answers such frames with a compressed Block Ack, not an ACK: FC 0x0094, 32 bytes on air with
  the FCS, at the ACK's basic rate (24 Mb/s for MCS 7), RA = the station, TA = the AP, BA control
  0x0005 (BA Ack Policy 1 = no acknowledgement, compressed bitmap, TID in bits 15:12, here 0), the
  starting sequence control (SSN << 4) and an 8-byte bitmap. Duration 0x003A or 0 (as an ACK's: the
  frame's Duration less SIFS and the response's airtime).
- 784.2 keeps a window per session: successive Block Acks repeat an SSN with a growing bitmap
  (`ff1f...`, then `ffff1f...`) and then move the SSN on; for a single MPDU after a gap, SSN = its
  sequence number and bitmap 0x01.
- Under our ucode (which ACKs these frames) every PPDU held one MPDU (PLCP entries = frame ends, 4852 /
  4851), the station's rate fell to MCS 4 and it sent 4-12 Mbit/s against 784.2's 20 Mbit/s at MCS 7.
- On the chip with an rtl8821ae station (UDP up, unmasked, MCS 4): 784.2 pushes an A-MPDU's later MPDUs
  each with an all-zero PLCP in its RX header (b43-next pairs them with the first by mactime): 15615
  later members, 2312 first members, 11773 single MPDUs in one run. Under our ucode the RXE signals one
  frame end per PLCP and no later member reaches the host (runs 1310-1317).
- Not checked yet: multi-MPDU PPDUs on our side (frame ends per PLCP > 1; the PPDU's end from HT-SIG1's
  length against the MPDUs and delimiters taken), the exact window rule (when the SSN advances), a
  Block Ack Request from the station, other TIDs.
