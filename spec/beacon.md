# Beacons (spec, observables only)

What b43-next does around beacons and what it expects of the ucode. Sources:
b43-next `main.c` (`handle_irq_beacon()`, `b43_write_beacon_template()`,
`b43_set_beacon_int()`, the template layouts) and `b43.h`; vchip runs of the
784.2 ucode (fwmatrix's beacon setup: 100 TU interval, 393 ms).

## Host side

| what | where |
|---|---|
| beacon interval | `TSF_CFP_REP` (MMIO 0x188) = interval in TU << 16; `TSF_CFP_START` (0x18C) = interval << 10 (AP); a station writes the next TBTT there |
| two beacon templates | template RAM at `B43_SHM_SH_BT_BASE0/1`: pre-AC 0x0068/0x0468, AC 784 0x00D8/0x02D8, AC 832 0x0200/0x0480; 0x200 bytes each (0x280 on AC 832) |
| template layout | a header (6-byte PLCP pre-AC; 12 bytes on AC, PLCP at 3, 6 for CCK) then the beacon MPDU; on AC big-endian byte swap when MACCTL_BE is set |
| template lengths | `B43_SHM_SH_BTL0/1` (SHM 0x18/0x1A): header + beacon length |
| beacon PHY TX control | `B43_SHM_SH_BEACPHYCTL` (0x54) pre-AC, `B43_SHM_SH_BEACPHYCTL_AC` (0xCC) on AC |
| TIM | `B43_SHM_SH_TIMBPOS` (0x1E): byte position of the TIM element in the template; `B43_SHM_SH_DTIMPER` (0x12): DTIM period (0 if no TIM; then TIMBPOS points behind the beacon) |
| beacon TSF offset | `B43_SHM_SH_BTSFOFF` (0x1C) |
| pre-TBTT / synth power-up | `B43_SHM_SH_PRETBTT` (0x96), `B43_SHM_SH_SPUWKUP` (0x94), in us |
| which template is valid | MACCMD bit 0 (BEACON0_VALID), bit 1 (BEACON1_VALID) |

## Handshake

- The ucode asks for a template with IRQ 0x2 (`B43_IRQ_BEACON`). The host
  uploads into a template whose MACCMD valid bit is clear and sets that bit;
  the first time it uploads both and marks only template 0 valid. If both bits
  are set the host re-raises IRQ 0x2 itself and waits.
- The 784.2 ucode raises IRQ 0x2 once after its initvals in AP setups; OpenFWWF
  does not.

## At each TBTT (AP)

Observed in vchip with the 784.2 ucode, interval 100 TU: IRQ 0x4
(`B43_IRQ_TBTT_INDI`) at the TBTT, then IRQ 0x8 (`B43_IRQ_BEACON_TX_OK`),
counted in macstat `txbcnfrm` and `txallfrm`.

Expected from the host interface, not checked in vchip yet (vchip has no
air-side model of the beacon bytes):

- the beacon goes out from the valid template with the template's PLCP and
  the beacon PHY TX control word;
- the TSF is put into the beacon's timestamp (offset `BTSFOFF`) and the TIM at
  `TIMBPOS` updated (DTIM count from `DTIMPER`);
- which valid bit the ucode clears: see the next section (it frees the older
  template when both are valid);
- IRQ 0x10 (`B43_IRQ_BEACON_CANCEL`) when a beacon could not be sent.

After a DTIM beacon, group-addressed frames queued in the multicast FIFO go
out (see `tx.md`).

In station mode b43-next masks IRQ 0x4 unless power save uses the TBTT timer.

## Which template, and the beacon's TX (784.2, black-box)

- When the host has both templates valid (MACCMD bits 0 and 1), the ucode
  takes the newer one and clears the other's bit, raising IRQ 0x2 for the
  host to refill it: at boot (MACCMD = 3) bit 0 is cleared and template 1 is
  used. Beacons then go from the template in use at every TBTT, with no
  further handshake.
- At the TBTT: IRQ 0x4, then TXE0_CTL (SPR 0x080) = 0x4D95, which makes the
  engine raise COND_TX_NOW. At COND_TX_NOW, before core revision 40: the
  template's word pointer in TXE0_Template_TX_Pointer (SPR 0x0A6; 0x68 / 4
  = 0x1A for template 0, 0x468 / 4 for 1), its length (SHM BTL0/1) in
  TX_COUNT, TXE0_SELECT 0x0826; from 40: BMCCmd 7, BMCReadReq 0x8580 | the
  template's index, TxSerialCtl 0x8000. After the TX end: IRQ 0x8, macstat
  txbcnfrm (word 0x75) and txallfrm.

The beacon's PHY TX control words before corerev 40: see `tx.md`, PHY TX
control. Also at the TBTT, 784.2 sets SPR_BRC bits 0 (NEED_BEACON), 3 and 5
(OpenFWWF names: CONTENTION_PARAM_MODIFIED, FRAME_BURST) and a bit 12 of
its own, then clears them after the send; it sets IFS_CTL bit 4,
SPR 0x05C 0x7360, SPR 0x0B8/0x0B9 0, WEP_CTL 0x8300 then 0x0300, and zeroes
TXE0_SELECT before the template pointer.

## The beacon from corerev 40 (784.2, vchip and chip read-backs)

At the TBTT, as before corerev 40: SPR_BRC bit 12; TXE0_PHY_CTL (0x086) and
0x08A from `B43_SHM_SH_BEACPHYCTL_AC` words 0 and 1 (0x0045 / 0x0018 on an
RT-AC56U at 5 GHz); 0x08B 0; TXE0_TS_LOC (0x082) 0x0024 (the TSF after the
AC template's 12-byte header and 24 MAC header bytes); SPR 0x11D = BTSFOFF;
SPR_BRC bits 0 and 3; SPR_TSF_Random, IFS_BKOFFDELAY 0; TXE0_CTL 0x4D95.
At COND_TX_NOW: RXE_FIFOCTL1 0x0004 then 0; WEP_CTL 0x0040; SPR_BRC bit 5;
IFS_CTL bit 4; BMCCmd 0; SPR 0x05C bits 1-2 cleared; TXE0_WM1, 0x0B8, WM0 0;
SPR_BRC bit 3 cleared; WM1 2; TME VAL34 the sequence number; BMCReadLength
(0x095) = BTL0/1; BMCCmd 7; BMCReadReq (0x093) = the template index; the
read offset (0x094) 0x00D8 (b43-next's `B43_SHM_SH_BT_BASE0_AC784`, both
templates: the index selects the 0x200 half); BMCReadReq 0x8580 | index;
TxSerialCtl (0x320) 0x8000; SPR_BRC bit 12 cleared; WEP_CTL 0x0010;
TXE0_SELECT 7; SPR_BRC bits 5 then 0 cleared, WEP_CTL 0x0150 between.
On the chip 784.2's TxPlcp (0x323) holds the beacon's PLCP SIGNAL and SPR
0x32D (read-only) the bytes sent (0xEA for a 242-byte template).
In vchip (empty templates) 784.2 writes 0 to BMCReadLength and SPR 0x11D
where SHM BTL0/1 and BTSFOFF give 0x47 and 0x183: on corerev 42 it takes
them from other shared memory words; on the chip the values agree. The BMC
copies the template to shared memory (XmtShmAddr) with BMCReadReq
0x8180 | n; the template starts with the 12-byte AC header, the PLCP at
byte 3.

## The beacon's register sequence before corerev 40 (784.2, vchip, timed from the TBTT)

| when | writes |
|---|---|
| TBTT, +0 to +0.5 us | TXE0_CTL 0x4000; SPR_BRC bit 12 set; TXE0_SELECT 0; TXE0_PHY_CTL and SPR 0x08A (see `tx.md`); SPR 0x11D (spr.inc SPR_TSF_0x3a) = SHM `BTSFOFF` (0x1C, the beacon TSF offset b43-next writes; 0x0183 on an RT-AC56U, 0 in vchip's setup); SPR_BRC bits 0, then 3 set; SPR 0x12D (SPR_TSF_Random) 0; IFS_BKOFFDELAY (0x145) 0; TXE0_CTL 0x4D95 |
| COND_TX_NOW, +1.4 us | RXE_FIFOCTL1 0x0004, then 0 (the RX engine's suspend bit, pulsed); WEP_CTL 0x8300, then 0x0300; SPR_BRC bit 5 set; IFS_CTL bit 4 set (0x0F0F -> 0x0F1F in vchip; a read-modify-write, OpenFWWF `IFS_CTL |= 0x10`); SPR 0x05C 0x7360 (OpenFWWF clears bits 1-2); TXE0_WM1 0; SPR 0x0B8, 0x0B9 0; TXE0_WM0 0; SPR_BRC bit 3 cleared; TXE0_WM0 0x4000; TME VAL28 (the sequence number); TXE0_SELECT 0; the template pointer and TX_COUNT (twice, see above); TXE0_SELECT 0x0826 |
| +2.0 to +2.7 us | SPR_BRC bit 12 cleared; IFS_BKOFFDELAY 0; WEP_CTL 0x0100; SPR 0x0A5 (FIFO_RQ_PRI) 7; SPR_BRC bit 5 cleared; WEP_CTL 0x8700, then 0x0700; SPR 0x1EC 0; SPR 0x1E8 0x0300; SPR_BRC 0 |

On an RT-AC56U the open ucode, with the template, PHY control words and
TXE0_CTL as above but without the rest, counted every beacon as sent
(IRQ 0x8, txbcnfrm) while a b43 monitor next to it, passing FCS failures,
saw nothing stronger than -50 dBm from it: nothing reached the air.

IFS_CTL's low bits are the CRS sub-band selects (d11.h IFS_CTL_CRS_SEL_*):
on an RT-AC56U it reads 0x0F07 under 784.2 at 40 MHz. The open ucode's
whole-value write of 0x0F1F set a fourth sub-band, and the PHY failed the
beacon (TX error bit 5, the engine stopping after 12 bytes); with the write
left out the beacon ran its full 294 us.

The TSF offset: 784.2 copies SHM `B43_SHM_SH_BTSFOFF` into SPR 0x11D at each
TBTT. Seen only with the chip's own shared memory loaded into vchip (vchip's
setup leaves it 0, so 784.2 wrote 0 there and the open ucode copied that).

