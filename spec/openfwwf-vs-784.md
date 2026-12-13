# OpenFWWF against the 784.2 ucode (vchip, same scenarios)

OpenFWWF (corerev 5, built with b43-tools' assembler, jand/jnand swapped) and
the 784.2 ucode30_mimo / ucode42 on the virtual chip, fwmatrix's boot and
beacon setups and rxframe.py's frames. What an open ucode for b43-next has to
do beyond what OpenFWWF does:

| scenario | 784.2 | OpenFWWF |
|---|---|---|
| version (SHM 0/1) | 0x0310.2 (784.2): b43 uses the 598 (pre-AC) / AC header formats | 0x019A.2160 (410.2160): the 410 formats |
| boot | MAC_SUSPENDED (IRQ 0x1), then after the initvals IRQ 0x2 (B43_IRQ_BEACON, beacon templates wanted) | MAC_SUSPENDED only |
| beacons, AP mode | one per TBTT, TBTT_INDI (0x4) and BEACON_TX_OK (0x8), counted in txbcnfrm/txallfrm | one per TBTT, IRQs 0x4 and 0x8, no counters |
| macstat counters (SHM from 0x70) | kept (rxstrt, rxdfrmucastmbss, rxdfrmocast, rxbadfcs, txackfrm, ...) | not kept |
| RX header | 12 words (corerev 30), 14 (corerev 42), MAC status 0x8000 based, channel word with PHY type / chanspec | 10 words (410 format), channel word PHY type only |
| unicast data for the station | pushed, ACKed | pushed, ACKed |
| for another station / bad FCS | dropped | dropped |
| broadcast probe request (AP) | pushed | dropped (station firmware) |
| own-BSS beacon / other-BSS beacon | pushed / dropped | not checked |
| TX header | 598 format (118 bytes, corerev 30), AC format (128 bytes, a 4-byte offload header the ucode never sees) | 410 format |
| TX from the EDCF queues | FIFOs 0..3 by EDCF parameters (HF_EDCF) | single queue logic |

So an open ucode for b43-next needs at least: the 598/AC RX and TX header
formats, AP behaviour (probe requests to the host, beacon requests), the
macstat counters b43-next and mac80211 statistics read, and EDCF queueing.
TX of OpenFWWF was not run: no 410-format TX header capture exists (b43-next
builds them only for a 410/351 firmware).
