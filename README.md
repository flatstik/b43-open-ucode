# b43-open-ucode

An open, clean-room D11 microcode for Broadcom 802.11 MACs under the Linux [b43-next](https://github.com/aleferri/b43-next) driver. It is meant to replace Broadcom's 784.2 vendor ucode, and to be redistributable (aleferri/b43-next#18).

**Experimental.** Test it on a spare router, not on your main network.

## Targets

| file | core | chip, as tested | instructions | md5 |
|---|---|---|---|---|
| `firmware/ucode42.fw` | corerev 42 | BCM4352 (RT-AC56U 5 GHz), BCM4360 (RT-AC66U B1 5 GHz) | 1056 | `7bca31baf2cd8e6e3193eae19e285596` |
| `firmware/ucode30.fw` | corerev 30 | BCM43217 (RT-AC56U 2.4 GHz) | 828 | `58e74575ae408d50e147c140bb9c83fb` |

## What works

- Beacons, probe responses, ACKs and association in AP mode.
- Legacy, HT and VHT single frames.
- A-MPDU reception with Block Ack.
- WPA2 with software CCMP (`nohwcrypt=1`).
- TX block ack sessions as b43-next opens them (frames go out one at a time), with retries.

**This release (2026-12-29) works with b43-next's TX block ack sessions.** Current b43-next main opens them with this ucode, and the release before passed no traffic in them: on the RT-AC66U B1 it sent 29 frames and answered none of 5 pings, in 4 of 4 runs. It had two faults:
- A frame that b43-next marks for aggregation took an unfinished A-MPDU path and never arrived. It now goes out as a single frame.
- The TX status left out the block ack bitmap. b43-next counts a frame of a session as delivered only by its bit there, so it saw every frame as lost and sent it again.

This release also retries a frame that got no ACK, up to b43-next's short retry limit. Before, it reported the frame failed after one try.

Plain b43-next main (52a5d759), interleaved runs against the release before and 784.2:

| | release before | this release | 784.2 |
|---|---|---|---|
| RT-AC66U B1, UDP flood: AP frames sent / failed | 29 / 10-11 | 132-232k / 0-18 | 172-179k / 0 |
| RT-AC66U B1, pings after the flood | 0 of 5 | 5 of 5 (8 of 8 runs) | 5 of 5 |
| RT-AC56U, PC download, good air: TCP | not run | 15-25 Mbit/s | 46-52 Mbit/s |
| RT-AC56U, UDP loss at 80 Mbit/s offered | not run | 0.005-1.2 % (without retries: 12-14 %) | 0-0.3 % |

On the B1, 15-minute UDP floods lost 0.14-0.18 % of the frames. Without retries they lost 2.3-4.6 %.

Earlier, the sequence-number release, on the RT-AC56U's BCM4352, WPA2 at VHT80 with software CCMP, a PC uploading and pinging every 50 ms, 14 sessions:
- that build kept all 14 sessions; 11 answered 98-99 % of the pings, 3 lost 7 %, 32 % and 44 %; overall 93 %;
- the release before it lost 11-14 %;
- 784.2 answers about 99.6 %.

The fix is the sequence numbers. The old TX path left a template-engine word on, which stamped a stale sequence number on most frames, and receivers dropped them as duplicates.

**The 2026-12-15 release fixed the TX stall.** When the host read TX statuses late, the old release kept sending, wrote past the host's read position in the hardware's status ring and lost the statuses of 16 frames. b43-next then logged "Out of order TX status report" and stopped sending to that station. This build starts no new frame while SPR 0x087 bit 0 is clear, which the hardware does while the ring is full. 784.2 behaves the same way: sampled on the chip with the reads held, it stops there and resumes when the host reads. With b43-next holding its status reads on purpose:

| hold | old release | this release | 784.2 |
|---|---|---|---|
| 1 s | 0 of 13 sessions | 3 of 3, every status in order | clean |
| 15 s | wedged for good | 2 of 2: silent, then the ~155 queued frames sent in order | the same |

The same change on a hardware-CCMP test build came through 3 of 3 at full rate.

## Known issues

- A retransmission goes out without the Retry bit. A station with a block ack session drops the copy by its sequence number. One without a session keeps it: a capture under a UDP flood saw 214-248 such copies in 16 s. A fix that sets the bit is in testing; with it the B1 had out-of-order TX status resets (8 in 4 runs, none without).
- No A-MPDU TX: the frames of a session go out one at a time. Our own aggregation still fails on the air. This costs the download whenever the same station also uploads: the station sends aggregates, we send one frame each time we get the channel.
  - RT-AC56U, a PC downloading and uploading TCP at once, 120 s, 4 sessions each: this release 1.7-4.7 Mbit/s down and 34-39 up; 784.2 26-31 down and 22-28 up.
  - A download alone runs at 15-25 Mbit/s (784.2 46-52).
- b43-next logs "PHY transmission error" warnings, about 60-130 per 5-minute flood; 784.2 has none. Traffic goes on.
- With software CCMP this build is limited to about 40 Mbit/s up on VHT80 (784.2: about 44).
- Hardware CCMP works only in test builds, not in this release.
- Now and then a session stops receiving: frames pile up in the RX FIFO, the RX DMA stops moving them, and the PC's upload no longer reaches the router while some pings still get through. It hits builds with and without this release's TX change: in our soaks 5 of 29 sessions of this build, while builds without the change lost about as many sessions to the TX stall instead. 784.2 never does. This is being researched (b43-next#18).

## Use

The ucode needs the initial register values (initvals) that b43-next loads with it. This repository does not have open ones yet, so take Broadcom's 784.2 initvals from your b43-fwcutter extraction or your distribution's b43 firmware package:
- `ac1initvals42.fw` and `ac1bsinitvals42.fw` for corerev 42;
- `n16initvals30.fw` and `n16bsinitvals30.fw` for corerev 30.

Steps:
1. Put `ucode42.fw` (or `ucode30.fw` as `ucode30_mimo.fw`) and those initvals together in `/lib/firmware/b43-open/`.
2. Load b43-next with `fwpostfix=-open nohwcrypt=1`.

## Build

The source is in the syntax of Alessio Ferri's macro assembler (`b43-masm`, aleferri/b43-tools `macroassembler/`):

```
cd src
make B43MASM=/path/to/b43-masm check
```

`check` compares the builds with `firmware/`.

## Clean room

- `src/` is written from the behaviour described in `spec/`, from OpenFWWF and from b43-next. Nothing in it is copied or translated from vendor code.
- `spec/` records what the host and the air see: shared memory and register values, interrupts, TX status, the RX header, timing. These were taken from b43-tools' virtual chip and from chip register traces, never from instruction listings.

## License

GPLv2, see `COPYING`.
