# b43-open-ucode

An open, clean-room D11 microcode for Broadcom 802.11 MACs under the Linux [b43-next](https://github.com/aleferri/b43-next) driver. It is meant to replace Broadcom's 784.2 vendor ucode, and to be redistributable (aleferri/b43-next#18).

**Experimental.** Test it on a spare router, not on your main network.

## Targets

| file | core | chip, as tested | instructions | md5 |
|---|---|---|---|---|
| `firmware/ucode42.fw` | corerev 42 | BCM4352 (RT-AC56U 5 GHz) | 981 | `721b8768d7013cf556d83f05f4616106` |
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

## Known issues

- With software CCMP this build is limited to about 40 Mbit/s up on VHT80 (784.2: about 44).
- Hardware CCMP works only in test builds, not in this release.
- In the hardware-CCMP test builds, about 3 % of sessions stop receiving in the middle of a keyed frame. 784.2 never does. This is being researched (b43-next#18).
- Under load, when the host reads TX statuses late, the transmit side can stall. The statuses of a block of about 15 sent frames never reach b43-next, which then logs "Out of order TX status report" and stops sending to that station. In our test harness this hit about 1 session in 5 at a 60 Mbit/s upload, and 1 of 39 sessions died. The trigger there was the harness itself: a bulk register read that keeps the router busy for 10-12 s (2 of 5 sessions with it, 0 of 4 without, 0 of 5 at 20 Mbit/s). 784.2 survives the same load. Under investigation (b43-next#18).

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
