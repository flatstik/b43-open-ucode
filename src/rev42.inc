/*
 * The corerev 42 (BCM4352, AC-PHY) receive / transmit path the release builds with, as found on the RT-AC56U
 * (QUEUE item 24, runs 1455-2143). Each switch keeps its test-only name for now; NOREV42DEFAULTS builds without them.
 *
 * Transmit and association (runs 1455-1717): BMCWAIT, CRYPTOLEN, LEN42PLUS4, PUSHRESET, ACKWIN, FAULTREPORT, MEDWD.
 * Bounded waits (the PSM wedge): BIT2BOUND, LOOKUPBOUND.
 * Long frames (runs 2045-2143): the frame streams once the gate (its PLCP length at the mark) says it would not fit the
 * RX buffer (GATEMARK, STREAMLONG); SPR_BRC 0x0140 before the mark's writes and kept to the frame's end (MARKBRC,
 * KEEPREC); the second step at FRAMELEN 38 writes FIFOCTL1 0x2082: bit 6 there restarts the RXE's copy and lost the
 * first 32 bytes (run 2132, spec/rx.md); the RA lookup at that step, bounded 200 us for the lowest rates
 * (STREAMLOOKUP, SLBOUND); a streamed frame skips the end waits (STREAMEND).
 * A-MPDUs (runs 2159-2261): taken member by member as 784.2 drives the RXE, the mark at each member's length from
 * SPR 0x02B, the pushes padded with MAC status bit 2 (AGG42); a compressed Block Ack after the last member with a 64-bit
 * bitmap, BARs answered (RXBA42); responses at the host's basic rate for the received rate, 24 Mbit/s for MCS 7
 * (RSPRATE42); a frame whose FRAMELEN has reached the mark at its PLCP taken at once, the mark's event consumed: the
 * chip raises none for a mark written equal to the count, and a station's 6 Mb/s fallback frames went unanswered
 * (MARKLATE42). The PHY's status words come at the PPDU's end: members with another behind them carry the frame type
 * only and RX status valid clear (STAT42, runs 2339-2347: the failed reception's before them had mac80211 drop 0.3% of
 * the frames), their length is FRAMELEN + 2 (LENAGG42), both as 784.2. A streamed single frame has its FCS in FRAMELEN (LENSTREAM42: 4 bytes too long otherwise, software CCMP then misses the MIC). An upload from an MCS 7 station runs at 28-40
 * Mbit/s (784.2 40).
 * A VHT PPDU is taken member by member too, when SPR 0x02B holds a first MPDU's length and the PPDU is no wider than the
 * channel word's bandwidth (VHTAGG42, VHTBWGATE, runs 2441-2468, vht61-66): a VHT80 AP gets 38-60 of 60 Mbit/s offered
 * (52.9 mean, 784.2 59.9, without it 2); HT20 unchanged. A lone VHT MPDU whose delimiter has EOF (SPR 0x02B bit 14 at the gate), an
 * S-MPDU, gets an ACK and not a Block Ack (SMPDUACK42: a phone repeated such frames to its retry limit, 73-98 bursts of ~27 in 20 s, 10-13 s
 * lost; 0 with it), and the responses to VHT frames go at the rate of the MCS as for HT (VHTRSPRATE42: 24 Mbit/s as 784.2, where the
 * default sent 6): a phone's WPA2 upload on VHT80 51-58 Mbit/s of 60 (784.2 57, without 36-38).
 * The RXE is reset as a drop does it (FIFOCTL1 0x0014, 0x0010, 0) at the TX_DONE of the response to a pushed single frame (RXRESET42): the push
 * after the response's RX suspend pulse left the next full-size 6 Mb/s frame at FRAMELEN 2 for 1.6 ms, then at 506 bytes (30 of 36, 784.2 1 of 17),
 * and a PC sent each of its 6 Mb/s retries twice (4.5 ms each, 2.0-2.5 now and with 784.2; open VHT80 59 of 60 Mbit/s, WPA2 22-25 against 14).
 * FRAMELEN under the mark (6) at a PLCP is polled for up to 40 us and the mark's work then done at once, not left to the mark's event, which on the
 * chip sometimes does not come and left the frame unhandled until the next PLCP (MARKPOLL42): 2.4 / 1.8% of PLCPs against 5.3 / 7.0%; PC WPA2
 * VHT80 46.5 / 41.2 / 40.4 Mbit/s against 27.5 / 33.3 / 30.0 (784.2 42.7), open, HT20 and the phone as before.
 * A bad MPDU of an A-MPDU (bad FCS, or no end within 1 ms) is dropped as 784.2 drops it (FIFOCTL1 0x0014, 0x0110, 0x0014, 0x0110, 0x0004), the
 * next one of the PPDU armed (the mark, 0x30C4 / 0x1804) and the good ones acknowledged (BADCONT42): the release dropped once and went idle in
 * the middle of the PPDU, its other MPDUs stayed in the RXE, one frame behind for 40-60 ms at a time (HT20, 96 times in 20 s). PC HT20 31.3 / 31.5 /
 * 35.7 Mbit/s against 20.7 / 22.7 / 24.4 (784.2 35-45), WPA2 VHT80 43.7 / 39.8 against 34.2 / 39.5, open and the phone as before. The loss is higher
 * (open 0.9% against 0.4%).
 */
IF COREREV >= 40 && !DEFINED(NOREV42DEFAULTS)
DEBUGBMCWAIT	EQU 1
DEBUGCRYPTOLEN	EQU 1
DEBUGLEN42PLUS4	EQU 1
DEBUGPUSHRESET	EQU 1
IFNDEF NOACKWIN /* test-only: NOACKWIN leaves it out (the hardware response timeout taken, 2026-12-27) */
DEBUGACKWIN	EQU 1
ENDIF
DEBUGFAULTREPORT	EQU 1
IFNDEF NOMEDWD
DEBUGMEDWD	EQU 1
ENDIF
DEBUGBIT2BOUND	EQU 1
DEBUGLOOKUPBOUND	EQU 1
DEBUGSTREAM42B	EQU 1
DEBUGSTREAMEND	EQU 1
DEBUGSTREAMLONG	EQU 1
DEBUGGATEMARK	EQU 1
DEBUGMARKBRC	EQU 1
DEBUGSTREAMLOOKUP	EQU 1
DEBUGSLBOUND	EQU 200
DEBUGKEEPREC	EQU 1
AGG42	EQU 1
DEBUGRXBA42	EQU 1
RSPRATE42	EQU 1
MARKLATE42	EQU 1
STAT42	EQU 1
LENAGG42	EQU 1
LENSTREAM42	EQU 1
VHTAGG42	EQU 1
VHTBWGATE	EQU 1
SMPDUACK42	EQU 1
VHTRSPRATE42	EQU 1
RXRESET42	EQU 1
MARKPOLL42	EQU 40
BADCONT42	EQU 1
DROPNORM42	EQU 1
MEMBIT42	EQU 1
/*
 * TX (QUEUE item 24, 2026-12-10 to 12-13, relbis1-3): the data path leaves TXE0_WM1 at 0 after the frame read, as 784.2
 * (HWCWM1ZERO: with 2 the template engine stamped a stale sequence number on 50-80 % of the frames, and a receiver drops
 * a frame with a repeated sequence number as a duplicate). Under software CCMP this alone brings the ping loss from 11-14 %
 * to about 1.3 % (6 of 6 sessions, no session death).
 * Not here, test flags only:
 * - HWCNOFAULTABORT + HWCERRONCE (no abort of a frame on the air at a PHY TX error, one serve per error): the ping fix of
 *   the hardware-key test builds, but on this release's TX path, together with HWCWM1ZERO, they put the TX status reports
 *   out of ring order ("Out of order TX status report") and sessions died (release 2e03252: 3 of 16 sessions); alone they
 *   changed nothing here.
 * - DEBUGRETRY40 (up to 4 tries for a frame without its ACK): the same out-of-order reports, far more often (7f039f3).
 * Open: hardware-key test builds still stop receiving in the middle of a keyed frame in about 3 % of sessions (item 24).
 */
HWCWM1ZERO	EQU 1
/*
 * TX status ring (2026-12-15, b43-next#18): no new send while SPR 0x087 bit 0 is clear. The hardware clears it while the
 * TX status FIFO has no room; 784.2 stops there (sampled on the chip with the host's status reads held: 0x087 = 0x0400 and
 * AQM FIFO 1 ready until the host reads again). Without it the release wrote past the host's read position and lost 16
 * statuses ("Out of order TX status report", the TX stall): 0 of 13 sessions through a 1 s status-read hold; with it 3 of 3
 * (software CCMP), 3 of 3 with hardware keys at full rate, and 2 of 2 through a 15 s hold, recovering like 784.2.
 */
IFNDEF HWCNOPICK87
HWCPICK87	EQU 1
ENDIF
/*
 * TX for b43-next's TX block ack sessions, retries, and the TX path fixes since 2026-12-15 (b43-next#18, 2026-12-29).
 * b43-next opens TX block ack sessions with this ucode; the release before passed no traffic in them on plain b43-next main
 * (B1: 29 frames, 0 of 5 pings in 4 of 4 runs).
 * - NOAMPATH40: a frame with MAC_AMPDU goes out as any other frame (it took the A-MPDU path, half built with no A-MPDU
 *   flags, and nothing arrived: AC56U 0 of 100 pings, with MAC_AMPDU masked by the driver 78-100).
 * - STATBA40: the TX status's words 5-6 carry the block ack bitmap from word 1's sequence number, word 4 = 1, as 784.2
 *   posts them; b43-next counts an MPDU of a session acked only by its bit there (ours wrote zeros: every acked MPDU
 *   counted lost and sent again, ~50 % "failed").
 * - RETRY40 (with the Retry bit through TME word 6): without an ACK the frame contends again up to the host's short retry
 *   limit. AC56U channel 48, good air: UDP loss 0.005-1.2 % (without: 12-14 %), TCP 15-25 Mbit/s (without: 1-13);
 *   B1 15-min UDP floods 0.14-0.18 % failed (without: 2.3-4.6 %).
 * - BMCIDLE, STATTRIES, HWCMPDUTMO, SENDWD40 / SENDWD40FLUSH, PLCPAQM, LSIG321, HDRDLY=10: the item 33 HT TX path
 *   (L-SIG in SPR 0x321, the TX attempt count in the status, bounded MPDU_GO / send waits).
 * Release candidate on plain b43-next main (52a5d759), B1: 136-184k frames per flood, 0-2 failed, 5 of 5 pings in 4 of 4
 * runs (784.2 179k, 0).
 */
NOAMPATH40	EQU 1
STATBA40	EQU 1
RETRY40	EQU 1
BMCIDLE	EQU 1
STATTRIES	EQU 1
HWCMPDUTMO	EQU 1
SENDWD40	EQU 1
SENDWD40FLUSH	EQU 1
PLCPAQM	EQU 1
LSIG321	EQU 1
IFNDEF HDRDLY
HDRDLY	EQU 10
ENDIF
/*
 * The background noise sample (2027-01-01, b43-next#18). NOISEMEAS answers the host's MACCMD BG_NOISE as 784.2 does in the
 * virtual chip: the PHY's I/Q estimator (0x271 0x0020, 0x272 0x0200, start in 0x270 bit 0), the power I^2 + Q^2 per core at
 * SHM 0x0308 / 0x030C / 0x0310, BG_NOISE cleared, NOISESAMPLE_OK raised. b43-next sets the CRS min-power thresholds from it;
 * without it they stayed at their lowest (PHY 0x321-0x336 low byte 0x2D at 80 MHz, 784.2 0x3B / 0x40). Release against
 * release + NOISEMEAS, ABBA: thresholds from real samples on both chips (80 MHz 0x3B-0x40, 20 MHz 0x3D-0x43, against the
 * default 0x2D / 0x31); HT20 B1 30 of 30 pings in every arm, AC56U joins, 176 of 176 spaced pings and 24-25 Mbit/s either
 * way; the same warnings (full dmesg: 8 against 9 lines).
 */
NOISEMEAS	EQU 1
IFNDEF DEBUGSTREAM42V
DEBUGSTREAM42V	EQU 0
ENDIF
ENDIF
