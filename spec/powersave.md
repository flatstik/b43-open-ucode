# Power save (spec, observables only)

What b43-next does for power save and what it expects of the ucode. Sources:
b43-next `main.c` (`b43_power_saving_ctl_bits()`, `b43_ps_work()`,
`b43_ps_doze()`, `b43_ps_rx()`, `b43_ps_tx_status()`, `b43_set_sta_tbtt()`,
`handle_irq_tbtt_indication()`, `handle_irq_atim_end()`, `handle_irq_pmq()`,
`b43_adjust_opmode()`), `b43.h`.

## Station

Host interface:

| what | where |
|---|---|
| hardware power save on | MACCTL bit 25 `HWPS` |
| held awake | MACCTL bit 26 `AWAKE`; after setting it the host polls SHM `UCODESTAT` (0x40) until it is no longer 4 (asleep), 100 x 10 us |
| TBTT timer | `TSF_CFP_REP` = beacon interval << 16, `TSF_CFP_START` = the next TBTT in the low 32 bits of the TSF; rewritten when a beacon moves the TSF |
| beacon listen interval | SHM `BCN_LI` (0xB6), at most 255 |

Sequence b43-next runs (mac80211 dynamic power save done in the driver):

1. After the idle timeout (or at once in static power save) the host sends a
   null frame with PM=1 to the AP.
2. When its TX status says acked, the host starts the TBTT timer and clears
   `AWAKE` with `HWPS` set: from then the ucode dozes between beacons.
3. The ucode wakes for each TBTT (IRQ 0x4 `TBTT_INDI` where unmasked) to
   receive the beacon, and goes back to sleep after it unless `AWAKE` is set.
4. A beacon whose TIM has the station's AID: in dynamic power save the host
   sets `AWAKE` and sends a null frame with PM=0; in static power save it
   sends a PS-Poll and holds `AWAKE` until the answer or the next beacon.
5. The host holds `AWAKE` while the MAC is suspended and until the first
   beacon after power save started.

What the ucode must do: doze (`UCODESTAT` = 4) only with `HWPS` set and
`AWAKE` clear; wake before each TBTT from `TSF_CFP_START`/`REP` (the pre-TBTT
and synth power-up times in SHM 0x96/0x94, `beacon.md`); answer `AWAKE` within
1 ms.

## AP

- Power management queue (PMQ): b43-next sets MACCTL bit 30 `DISCPMQ` in
  every mode, so the ucode discards PM state changes it sees; the PMQ
  interrupt (IRQ 0x40) is drained from MMIO `PS_STATUS` (0x140, bit 3 = entry
  there) and acked with a 16-bit write of 2. mac80211 tracks the stations'
  power save from the PM bit of received frames instead.
- Frames for a dozing station are held by the host (`b43_tx_pull_asleep()`),
  and its TIM bit set by mac80211 in the beacon template.
- Group-addressed frames after a DTIM beacon: the host queues them in the
  multicast FIFO; SHM scratch 8 `DTIMC` is the current DTIM count, set to 0 when
  a beaconing BSS starts (corerev 42).

## IBSS

ATIM window: at TBTT (IRQ 0x4) the host notes the directed frame queue as
valid; at IRQ 0x20 `ATIM_END` it sets MACCMD bit 2 `DFQ_VALID`. The ucode sends
from its FIFOs only with that bit set (OpenFWWF, and vchip runs, where
`rxframe.setup()` sets it as the initvals do); whether the ucode clears it at
the next ATIM window is not checked.

## Not checked

vchip has not run a doze/wake cycle; `UCODESTAT` 4 and the wake on `AWAKE`
come from b43-next's poll, not from a run.
