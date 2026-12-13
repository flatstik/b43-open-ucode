# Hardware crypto: key table, RX decrypt, TX encrypt (spec, observables only)

What b43-next writes for keys and what it expects back. Sources: b43-next
`main.c` (`b43_security_init()`, `key_write()`, `keymac_write()`,
`b43_amt_write()`, `rx_tkip_phase1_write()`, `b43_key_write()`), `xmit.h`
(`b43_kidx_to_fw()`, `b43_sec_algo_fw()`, `b43_shm_sh_keyidxblock()`),
`xmit.c` (TX header key fields, RX drop rules), `b43.h`.

## Key memory

| what | where |
|---|---|
| key table | at the word address the ucode leaves in SHM `KTP` (0x56); 16 bytes per key, little-endian words |
| key index / algorithm block | SHM 0x05D4 (v4 layout), 0x05E0 on the corerev 42 AC ucode (0x05D4 is PHY state there); one word per firmware key index: `(kidx << 4) \| cipher`; an empty AC slot is 0 |
| key slots | 4 group (default) keys, then pairwise keys; ucode rev >= 351 numbers them straight through, older ucode starts the pairwise keys at 8 and the firmware index is raw - 4 |
| pairwise address match | SHM `RCMTA`, one word pair per pairwise key: the peer's address, low byte first; on corerev 42 (64 rows, top two the BSSID and own address) the row's flags word holds `B43_AMT_F_KEY` (0x8004) while the key is installed |
| match count | MMIO `RCMTA_COUNT` (0x43C) = 50 pre-AC; not written on AC |
| TKIP RX phase 1 | from SHM `TKIPTSCTTAK` (0x318): per pairwise key the IV32 and the 5-word phase-1 key (14 bytes) |

Cipher numbers the ucode takes:

| cipher | pre-AC (b43) | AC (d11 WSEC_ALGO from corerev 40) |
|---|---|---|
| none | 0 | 0 |
| WEP-40 | 1 | 1 |
| TKIP | 2 | 2 |
| AES-CCMP | 3 | 5 |
| WEP-104 | 4 | 3 |
| AES legacy | 5 | 4 |

The host writes the address row empty first, then the key, then the address,
so the ucode never matches an address to a half-written key.

## RX

- The ucode looks the transmitter address up in the match table; with a key
  installed it decrypts in hardware.
- RX header MAC status: bit 3 `DEC` (decryption attempted), bit 4 `DECERR`
  (failed; the frame was modified and is dropped by the host), bits 5-10 the
  key index used.
- TKIP: decryption is only tried when the frame's IV32 matches the stored one;
  otherwise the frame comes up untouched for software decryption.
- AC ucode: it also sets `DECERR` with `DEC` clear on frames with no hardware
  key (EAPOL, unprotected frames); b43-next passes those up. An open ucode
  should not do that.

## TX

- Pre-AC TX header MAC control: key index in bits 20-27, cipher in 16-18; the
  ucode encrypts and appends the ICV (the host counts it in the PLCP length).
- TKIP: the host puts the phase-1 key (5 words) and IV16 in the header's IV
  field; the ucode/hardware does phase 2.

## Not checked

vchip has no crypto engine model and no encrypted frame has been run; the RX
bits above are b43-next's reading of real hardware.
