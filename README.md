# b43-open-ucode

An open, clean-room D11 microcode for Broadcom 802.11 MACs under the Linux [b43-next](https://github.com/aleferri/b43-next) driver. It is meant to replace Broadcom's 784.2 vendor ucode, and to be redistributable (aleferri/b43-next#18).

**Experimental.** Test it on a spare router, not on your main network.

## Targets

| file | core | chip, as tested | instructions | md5 |
|---|---|---|---|---|
| `firmware/ucode42.fw` | corerev 42 | BCM4352 (RT-AC56U 5 GHz), BCM4360 (RT-AC66U B1 5 GHz) | 1119 | `cde24cc999ec82c0f9a86754d505c229` |
| `firmware/ucode30.fw` | corerev 30 | BCM43217 (RT-AC56U 2.4 GHz) | 828 | `58e74575ae408d50e147c140bb9c83fb` |

## What works

- Beacons, probe responses, ACKs and association in AP mode.
- Legacy, HT and VHT single frames at 20 MHz. At 80 MHz a station cannot join, see the known issues.
- A-MPDU reception with Block Ack.
- WPA2 with software CCMP (`nohwcrypt=1`).
- TX block ack sessions as b43-next opens them (frames go out one at a time), with retries.
- The background noise sample b43-next asks for (corerev 42), from which it sets the receiver's CRS thresholds.

**This release (2027-01-01) answers b43-next's noise sample request.** b43-next asks the ucode for a background noise sample, then sets the receiver's CRS min-power thresholds from the power per chain the ucode leaves in shared memory. The release before ignored the request, so the thresholds stayed at their lowest. The ucode now runs the PHY's I/Q estimator and reports the power the way 784.2 does in the virtual chip.

| | release before | this release | 784.2 |
|---|---|---|---|
| CRS threshold (PHY 0x321-0x336 low byte), 80 MHz, RT-AC56U / RT-AC66U B1 | 0x2D / 0x2D | 0x3B / 0x40 | 0x3B / 0x40 |
| the same at 20 MHz | 0x31 / 0x31 | 0x3D-0x40 / 0x43 | |
| HT20 traffic, interleaved with the release before | | the same: B1 30 of 30 pings in every run, RT-AC56U joins, 175-176 of 176 pings, 24-25 Mbit/s | |

No new warnings in the kernel log. Everything else is as in the release before.

**The 2026-12-29 release works with b43-next's TX block ack sessions.** Current b43-next main opens them with this ucode, and the release before passed no traffic in them: on the RT-AC66U B1 it sent 29 frames and answered none of 5 pings, in 4 of 4 runs. It had two faults:
- A frame that b43-next marks for aggregation took an unfinished A-MPDU path and never arrived. It now goes out as a single frame.
- The TX status left out the block ack bitmap. b43-next counts a frame of a session as delivered only by its bit there, so it saw every frame as lost and sent it again.

It also retried a frame that got no ACK, up to b43-next's short retry limit. Before, it reported the frame failed after one try.

Plain b43-next main (52a5d759), interleaved runs against the release before and 784.2:

| | release before | 2026-12-29 release | 784.2 |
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
- **80 MHz (VHT80): a station cannot join** on current b43-next. RT-AC56U, a PC station:
  - 0 of 16 joins at VHT80 (channels 48 and 149), across this release and the 2026-12-15 and 2026-12-13 ones, on our debug build and on plain main;
  - 4 of 4 at HT20 on the same channels;
  - 784.2 on the same driver joins at VHT80 and runs at 210-214 Mbit/s.
  The VHT80 soak in "What works" ran on an older b43-next. Use HT20 or HT40 with this release: at HT40 on channel 149 the PC joined 8 of 8 times and downloaded at 19-32 Mbit/s over 70 s, without a stall (784.2 78-83).
- **2.4 GHz (`ucode30`, BCM43217): downloads stall for good inside b43-next's TX block ack sessions.** This file predates the 2026-12-28 block ack fixes, which went into `ucode42` only.
  - RT-AC56U, channel 1, PC TCP downloads of 55 s on a current b43-next build with our debug tracing: 3 of 10 stopped after 6-41 s and never recovered. The others ran at 12-16 Mbit/s; 784.2 ran at 32-34 Mbit/s in every run.
  - At the stop the AP sends nothing more to the station (its TX counter freezes, no retries, no failures) but keeps receiving. Half a second before, b43-next logs "A-MPDU TX status for slot N, not M".
  - Workaround: assemble `ucode30` with `-DOPENCAPNOAMPDU`. The file then tells b43-next it sends no A-MPDU, and the driver opens no TX block ack session. In 4 runs this gave a steady 8.0-8.5 Mbit/s with no stall.
  - This needs a b43-next with aleferri/b43-next#188 (2026-12-28 or later). An older driver rejects such a file as a format error.

## Use

The ucode needs the initial register values (initvals) that b43-next loads with it. This repository does not have open ones yet, so take Broadcom's 784.2 initvals from your b43-fwcutter extraction or your distribution's b43 firmware package:
- `ac1initvals42.fw` and `ac1bsinitvals42.fw` for corerev 42;
- `n16initvals30.fw` and `n16bsinitvals30.fw` for corerev 30.

Steps:
1. Put `ucode42.fw` (or `ucode30.fw` as `ucode30_mimo.fw`) and those initvals together in `/lib/firmware/b43-open/`.
2. Load b43-next with `fwpostfix=-open nohwcrypt=1`.

## Traces from your board

The ucode is fitted to what the hardware does under Broadcom's 784.2, and so far only on two boards (RT-AC56U, RT-AC66U B1). Traces from other boards show where they differ. `tools/b43-trace.sh` takes them on the router. It only reads registers through the driver's debugfs: it never reads the ucode memory or the key table.

You need:
- b43-next built with `CONFIG_B43_NEXT_DEBUG`, so that `mmio16read` and `shm16read` are in debugfs;
- `iw`;
- a client on the router's AP that can download, for example with iperf3.

Run it once with 784.2 and once with the open ucode (`fwpostfix=-open nohwcrypt=1`), on the same channel and with the same client:

```
scp -O tools/b43-trace.sh root@router:/tmp/
ssh root@router sh /tmp/b43-trace.sh          # 5 GHz radio; -b 2 for 2.4 GHz, -p phyN to pick one
```

The script runs three stages, one phase after another:
- **idle:** with no traffic, a full matrix of the core's registers (SPR 0x000-0x2FF), the 64 PSM registers and the TX header samples;
- **load:** when the script asks, start a download on the client (`iperf3 -c <router> -R -t 60`). It waits until it sees the traffic, then takes the same reads again;
- **after:** once the download has stopped, the matrix and the samples again.

With a trace build of the module (debugfs `latchregs` and `pdtrace`), it also takes coherent latch rows about 12 µs apart: the TX engine when a frame is queued, the AQM and TX engine blocks at template reads, and the PSM registers. Without those files it skips them. `-h` lists the options. The phases are listed at the top of the script, so you can add or drop some there.

The result is `/tmp/b43-trace-<phy>-<label>-<time>.tar.gz`. MAC addresses are replaced before packing, but still read the files before posting them.

**Send the traces to [aleferri/b43-next-traces](https://github.com/aleferri/b43-next-traces).** There are two ways, whichever is easier for you:

1. **Open a pull request yourself.** Put the files, unpacked, under `<chip>-rev<N>/<board>/traces/<name>/`, for example `bcm4352-rev3/rt-ac56u/traces/b43trace-ch36-20261230/`. The script prints the directory for your board. Add a `README.md` there with the details below.
2. **Open an issue** in [the traces repository's issues](https://github.com/aleferri/b43-next-traces/issues), attach the archives, and write the details below in it. We will make the pull request from it.

Either way, tell us in the traces repository's issues, so that we see the traces and can ask about them. The details we need:
- **Board:** the model and hardware revision, as on its label (for example RT-AC66U B1, H/W ver. A1), and the OpenWrt version or commit. `board.txt` in the archive has the chips, the kernel and the radio's bands, so you don't need to copy those.
- **Driver:** the b43-next commit, and any module options (`fwpostfix`, `nohwcrypt`, ...).
- **Ucode:** 784.2 or the open ucode; for the open ucode, the md5 of the `ucode*.fw` file. One archive for each.
- **Radio:** band, channel and width (for example 5 GHz, ch 36, HT20), and the AP's encryption.
- **Client:** what it is (laptop with its Wi-Fi card, phone, router as a station), how far away, and the traffic (the iperf3 command and the Mbit/s it got).
- **Anything odd:** a download that stops, warnings in the log, a radio that drops. Say when in the run it happened.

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
