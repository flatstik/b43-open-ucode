# b43-open-ucode

An open, clean-room D11 microcode for Broadcom 802.11 MACs under the Linux [b43-next](https://github.com/aleferri/b43-next) driver. It is meant to replace Broadcom's 784.2 vendor ucode, and to be redistributable (aleferri/b43-next#18).

**Experimental.** Test it on a spare router, not on your main network.

## Targets

| file | core | chip, as tested | instructions | md5 |
|---|---|---|---|---|
| `firmware/ucode42.fw` | corerev 42 | BCM4352 (RT-AC56U 5 GHz) | 983 | `d6d03e535b176c112a02676e2479b750` |
| `firmware/ucode30.fw` | corerev 30 | BCM43217 (RT-AC56U 2.4 GHz) | 828 | `58e74575ae408d50e147c140bb9c83fb` |

## What works

- Beacons, probe responses, ACKs and association in AP mode.
- Legacy, HT and VHT single frames.
- A-MPDU reception with Block Ack.
- WPA2 with software CCMP (`nohwcrypt=1`).

On the RT-AC56U's BCM4352, WPA2 at VHT80 with software CCMP, a PC uploading and pinging every 50 ms, 14 sessions:
- this build kept all 14 sessions; 11 answered 98-99 % of the pings, 3 lost 7 %, 32 % and 44 %; overall 93 %;
- the release before it lost 11-14 %;
- 784.2 answers about 99.6 %.

The fix is the sequence numbers. The old TX path left a template-engine word on, which stamped a stale sequence number on most frames, and receivers dropped them as duplicates.

**This release (2026-12-15) also fixes the TX stall.** When the host read TX statuses late, the old release kept sending, wrote past the host's read position in the hardware's status ring and lost the statuses of 16 frames. b43-next then logged "Out of order TX status report" and stopped sending to that station. This build starts no new frame while SPR 0x087 bit 0 is clear, which the hardware does while the ring is full. 784.2 behaves the same way: sampled on the chip with the reads held, it stops there and resumes when the host reads. With b43-next holding its status reads on purpose:

| hold | old release | this release | 784.2 |
|---|---|---|---|
| 1 s | 0 of 13 sessions | 3 of 3, every status in order | clean |
| 15 s | wedged for good | 2 of 2: silent, then the ~155 queued frames sent in order | the same |

The same change on a hardware-CCMP test build came through 3 of 3 at full rate.

## Known issues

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
