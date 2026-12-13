# Timing: IFS, backoff, retries (spec, observables only)

What b43-next programs and what the statuses show. Sources: b43-next `main.c`
(`b43_set_slot_time()`, `b43_qos_params_upload()`, `b43_qos_init()`,
`b43_set_retry_limits()`, `b43_bsinit_ac()`, the AC IFS setup) and `b43.h`;
the real BCM43217 TX statuses in `captures/ac56u-2g-tx.txt`; vchip runs.

## What the host programs

| what | where | value |
|---|---|---|
| slot time | MMIO `IFSSLOT` (0x684) = 510 + slot; SHM `SLOTT` (0x10) = slot | 9 us short slot, 20 us long; pre-AC: only `IFSSLOT`, on 2.4 GHz only (5 GHz left alone); from corerev 42 (and HT N-PHY) both, either band, register first |
| IFS control | MMIO `IFSCTL` (0x688) bit `USE_EDCF`; on AC bit 3 cleared and `IFSTBL` (0x69C) entry 0 = 1 (initvals: IFSCTL 0x0f0b, table entries 2) | EDCF on when QoS is enabled |
| IFS control 1 | MMIO `IFSCTL1` (0x69E) and its SHM copy `SH_IFSCTL1`: energy-detect carrier sense bit set | |
| EDCF on | host flag `HF_EDCF` | |
| EDCF parameters | SHM `EDCFQ` + 32 * queue (queues 0..3 = BK, BE, VI, VO), 16 words: TXOP (* 32 us), CWmin, CWmax, CWcur (= CWmin), AIFS, backoff slots (RNG & CWmin), reg gap (slots + AIFS), status (bit 8 set = updated) | written with the MAC suspended |
| retry limits | SHM scratch 6 (short) = 7, scratch 7 (long) = 4, 4-bit | |
| fallback limits | SHM `SFFBLIM` (0x44) = 3, `LFFBLIM` (0x46) = 2 | attempts before the fallback rate |
| AC response times | per OFDM rate, in the block the OFDM direct map (`SH_OFDMDIRECT`) points to: SIFS (16 us) + airtime of a 14-, 32-, 20-byte frame (ACK, BlockAck, RTS) at +6, +16, +18 | `b43_bsinit_ac()` |

## What the ucode does with it

- **ACK / CTS**: sent SIFS after a received unicast frame for the station,
  with the PHY control word from SHM `ACKCTSPHYCTL` (pre-AC) and, on AC, the
  response times above. vchip has no air model, so the timing is not
  measurable there.
- **Backoff**: per EDCF queue from the 16-word block. Its layout (CWcur,
  backoff slots, the status word's update bit) implies the ucode keeps the
  current window and slot count there; not checked.
- **Retries**: on no ACK the frame is sent again up to the short/long limit
  (long for frames over the RTS threshold), dropping to the fallback rate after
  `SFFBLIM`/`LFFBLIM` attempts; the TX status carries the attempt count.

## TX status as the timing observable

Pre-AC status word 0, low 16 bits (b43-next `b43_decode_txstatus()`):
frame count in bits 12-15, RTS count in 8-11, acked bit 1, A-MPDU bit 5,
suppress reason in 2-4, intermediate bit 6, PM bit 7.

Real BCM43217 statuses (2.4 GHz, `captures/ac56u-2g-tx.txt`), single frames:

| attempts | RTS | acked | count |
|---|---|---|---|
| 1 | 0 | no (group-addressed or no-ACK) | 67 |
| 1 | 0 | yes | 5 |
| 1 | 1 | yes | 3 |
| 2 | 0 | yes | 1 |

The A-MPDU statuses (bit 5) are in `ampdu.md`.

## Not checked

vchip does not model air-time, SIFS or slot timing; the backoff countdown and
retry timing are only described from the host interface. A check needs a
second station timing the frames on air.
