#!/bin/sh
# b43-trace.sh: read-back traces of a b43 / b43-next radio for the open ucode work (aleferri/b43-next#18).
#
# Runs on the router (OpenWrt busybox sh is enough). It only reads registers through the driver's debugfs:
# no ucode memory, no key table. Run it once with Broadcom's 784.2 ucode and once with the open ucode,
# on the same channel and with the same client.
#
# Where the traces go: https://github.com/aleferri/b43-next-traces, either
#   - your own pull request, the files unpacked under <chip>-rev<N>/<board>/traces/<name>/
#     (for example bcm4352-rev3/rt-ac56u/traces/b43trace-ch36-20261230/) with a README.md, or
#   - an issue there with the archives attached; we make the pull request.
# Either way, tell us in that repository's issues. Details needed (README section "Traces from your board"):
# board model + hardware revision, OpenWrt version, b43-next commit and module options, ucode (784.2 or the
# open ucode's md5), band / channel / width / encryption, the client and the traffic, anything odd and when.
#
#   sh b43-trace.sh [-b 5|2] [-p PHY] [-t SECONDS] [-l NAME] [-n] [all|idle|load]
#
#   -b 5|2   the band of the radio to trace (default 5: the radio that lists 5180 MHz)
#   -p PHY   the wiphy to trace (phy0, phy1, ...), instead of -b
#   -t SEC   how long to wait for traffic before the "load" phases (default 120)
#   -l NAME  a label for the archive name (default: ucode<fwpostfix>, e.g. ucode-open / ucode-784)
#   -n       don't wait for traffic: run the "load" phases at once
#   all      idle phases, then wait for a download, load phases, then the after phases (default)
#   idle     idle phases only
#   load     load phases only: start a download on a client first
#
# Traffic: start a TCP download to a client of this AP when the script asks for it, for example
#   iperf3 -c <router> -R -t 60      (the script starts "iperf3 -s" here if it can)
# The load phases take about 30-60 s.
#
# Needs: a b43-next build with CONFIG_B43_NEXT_DEBUG (or b43 with CONFIG_B43_DEBUG) (debugfs files mmio16read and shm16read) and
# debugfs mounted. If the module has the trace build's latch files (latchregs, pdtrace), the
# coherent ~12 us latch rows are taken too; without them those phases are skipped.
#
# Output: /tmp/b43-trace-<phy>-<label>-<time>.tar.gz
# Privacy: MAC addresses are redacted before packing (the colon form in dmesg / board.txt, and their
# 16-bit words in the TX header samples, as 0xXXXX); still read the files before you post them.
#
# Change for your board: the defaults should work. If your 5 GHz radio is not found, pass -p.
# PHASES below lists what each mode runs, in order; add or drop phases there.

set -u
BAND=5; PHY=; WAIT=120; NOWAIT=0; MODE=all; LABEL=
while [ $# -gt 0 ]; do
	case $1 in
	-b) BAND=$2; shift;;
	-p) PHY=$2; shift;;
	-t) WAIT=$2; shift;;
	-l) LABEL=$2; shift;;
	-n) NOWAIT=1;;
	all|idle|load) MODE=$1;;
	-h|--help) sed -n '2,/^$/p' "$0"; exit 0;;
	*) echo "unknown argument: $1" >&2; exit 1;;
	esac
	shift
done

PHASES_IDLE="matrix gpr hdr latch_gpr"
PHASES_LOAD="latch_txe latch_aqm latch_gpr hdr matrix"
PHASES_AFTER="matrix hdr"

# --- find the radio --------------------------------------------------------------------------
mount | grep -q debugfs || mount -t debugfs none /sys/kernel/debug 2>/dev/null
ROOT=
for r in /sys/kernel/debug/b43_next /sys/kernel/debug/b43; do [ -d $r ] && ROOT=$r && break; done
[ -n "$ROOT" ] || { echo "no b43 debugfs (needs a debug build of the driver)" >&2; exit 1; }
if [ -z "$PHY" ]; then
	case $BAND in 5) F='5180';; 2) F='2412';; *) echo "-b 5 or -b 2" >&2; exit 1;; esac
	for d in $ROOT/phy*; do
		p=${d##*/}
		iw phy $p info 2>/dev/null | grep -qE "$F(\.0)? MHz" && PHY=$p
	done
fi
D=$ROOT/$PHY
[ -n "$PHY" ] && [ -e $D/mmio16read ] && [ -e $D/shm16read ] ||
	{ echo "radio not found under $ROOT (pass -p phyN): $(ls $ROOT)" >&2; exit 1; }
LATCH=0; [ -e $D/latchregs ] && [ -e $D/pdtrace ] && LATCH=1
IF=$(iw dev | awk -v p="phy#${PHY#phy}" '/^phy#/ {q=$1} /Interface/ && q==p {print $2; exit}')

# label: -l, else the module's fwpostfix (b43-next: "-open" for the open ucode), else "default"
FP=$(cat /sys/module/b43_next/parameters/fwpostfix /sys/module/b43/parameters/fwpostfix 2>/dev/null | head -1)
[ -n "$LABEL" ] || LABEL=ucode${FP:--default}
STAMP=$(date +%Y%m%d-%H%M%S)
OUT=/tmp/b43-trace-$PHY-$LABEL-$STAMP
mkdir -p $OUT
log(){ echo "$*"; echo "$*" >> $OUT/run.log; }

# --- readers ---------------------------------------------------------------------------------
mmio(){ echo $1 > $D/mmio16read; cat $D/mmio16read; }
shm(){ # routing 1 (shared, byte address) or 2 (PSM registers, word number); never the key table
	if [ $1 = 0x0001 ] && [ $(( $2 )) -ge $((0x0834 * 2)) ] && [ $(( $2 )) -le $((0x0A4F * 2)) ]; then echo key-table; return; fi
	echo "$1 $(printf 0x%04X $(( $2 )))" > $D/shm16read; cat $D/shm16read; }
up(){ cut -d' ' -f1 /proc/uptime; }
pause(){ sleep $1 2>/dev/null || sleep 1; }

# matrix: every 16-bit MMIO register of the core, SPR 0x000-0x2FF (0x400-0x7FE, 0x800-0x9FE), except the reads
# with side effects (RCM and the FIFO data ports)
ph_matrix(){
	echo "SNAP $(up)"
	for a in $(seq $((0x400)) 2 $((0x7FE))) $(seq $((0x800)) 2 $((0x9FE))); do
		h=$(printf 0x%03X $a)
		case $h in 0x422|0x432|0x518|0x51A|0x51C|0x51E|0x540|0x542|0x560|0x562) continue;; esac
		echo "$h $(mmio $h)"
	done
}
# gpr: the 64 PSM registers (SHM routing 2), 3 reads each
ph_gpr(){
	for k in 1 2 3; do
		l="G $(up)"; for g in $(seq 0 63); do l="$l $(shm 0x0002 $g)"; done; echo "$l"
	done
}
# hdr: the TX header copies in shared memory, 18 words each: the open ucode's (word 0x0532) and 784.2's (word 0x056C);
# the other one holds whatever was there before. Then the TX engine words. 10 samples
ph_hdr(){
	for k in $(seq 1 10); do
		l="H $(up) open"; for w in $(seq $((0x0532)) $((0x0543))); do l="$l $(shm 0x0001 $((w * 2)))"; done
		l="$l | 784"; for w in $(seq $((0x056C)) $((0x057D))); do l="$l $(shm 0x0001 $((w * 2)))"; done
		l="$l |"
		for m in 0x500 0x50C 0x50E 0x514 0x516 0x548 0x568 0x838; do l="$l $m=$(mmio $m)"; done
		echo "$l"; pause 0.3
	done
}
latch(){ # latch ROWS TRIGGER_MASK TRIGGER_REG, ENTRIES...
	n=$1; w=$2; r=$3; shift 3
	echo "$*" > $D/latchregs
	echo "=== latch $(up) trigger $r & $w: $*"
	echo "$n 0x1000$w 0x570 $r" > $D/pdtrace; cat $D/pdtrace
}
# latch_txe: TX engine words around AQM FIFO 1 ready (0x838 bit 1), 6 captures
ph_latch_txe(){
	for k in 1 2 3 4 5 6; do latch 240 0002 0x838 0x500 0x502 0x506 0x50C 0x50E 0x514 0x516 0x548 0x568 0x838 c:20 c:22; pause 1; done
}
# latch_aqm: the AQM block (SPR 0x200-0x22F) and the TX engine block (SPR 0x080-0x0BF), 9 groups, triggered on template-FIFO reads
ph_latch_aqm(){
	for g in '0x800 0x802 0x804 0x806 0x808 0x80A 0x80C 0x80E 0x810 0x812 0x814 0x816' \
		 '0x818 0x81A 0x81C 0x81E 0x820 0x822 0x824 0x826 0x828 0x82A 0x82C 0x82E' \
		 '0x830 0x832 0x834 0x836 0x838 0x83A 0x83C 0x83E 0x840 0x842 0x844 0x846' \
		 '0x848 0x84A 0x84C 0x84E 0x850 0x852 0x854 0x856 0x858 0x85A 0x85C 0x85E' \
		 '0x500 0x502 0x504 0x506 0x508 0x50A 0x50C 0x50E 0x510 0x512 0x514 0x516' \
		 '0x520 0x522 0x524 0x526 0x528 0x52A 0x52C 0x52E 0x530 0x532 0x534 0x536' \
		 '0x538 0x53A 0x53C 0x53E 0x544 0x546 0x548 0x54A 0x54C 0x54E 0x550 0x552' \
		 '0x554 0x556 0x558 0x55A 0x55C 0x55E 0x564 0x566 0x568 0x56A 0x56C 0x56E' \
		 '0x570 0x572 0x574 0x576 0x578 0x57A 0x57C 0x57E 0x834 0x836 0x838 0x804'; do
		latch 240 0006 0x548 $g
	done
}
# latch_gpr: all 64 PSM registers in 6 coherent groups, triggered on TSF bit 15 (one capture every ~65 ms)
ph_latch_gpr(){
	for g in 0 12 24 36 48; do
		e=; for i in $(seq $g $((g + 11))); do e="$e c:$i"; done
		latch 240 8000 0x632 $e
	done
	latch 240 8000 0x632 c:60 c:61 c:62 c:63 0x838 0x836 0x526 0x548 0x50E 0x500 0x52E 0x528
}

run(){ # run STAGE PHASES...
	st=$1; shift
	for p in "$@"; do
		case $p in latch_*) [ $LATCH = 1 ] || { log "$st/$p: skipped (no latch files in this build)"; continue; };; esac
		log "$st/$p: start $(up)"
		ph_$p > $OUT/$st-$p.txt 2>&1
		log "$st/$p: done $(up)"
	done
	[ $LATCH = 1 ] && echo 0 > $D/latchregs
}
txb(){ cat /sys/class/net/$IF/statistics/tx_bytes 2>/dev/null || echo 0; }

# --- run -------------------------------------------------------------------------------------
log "b43-trace: $PHY ($IF) under $ROOT, label $LABEL, mode $MODE, latch $LATCH, $(date)"
{ uname -a; cat /proc/cpuinfo | grep -iE 'machine|system type|model name' | sort -u; iw dev; iw phy $PHY info | grep -E 'MHz|Capabilities' | head -40
  dmesg | grep -iE 'bcma|b43|ssb' | grep -viE 'phy +rd|table rd' | head -60; md5sum /lib/firmware/b43*/ucode*.fw 2>/dev/null; } > $OUT/board.txt 2>&1

[ $MODE = all ] || [ $MODE = idle ] && run idle $PHASES_IDLE
if [ $MODE = all ] || [ $MODE = load ]; then
	if [ $NOWAIT = 0 ] && [ $MODE = all ]; then
		command -v iperf3 >/dev/null && { iperf3 -s -D >/dev/null 2>&1; log "iperf3 server started"; }
		log "start a TCP download to a client of $IF now (iperf3 -c <router> -R -t 60); waiting up to $WAIT s"
		t=0; a=$(txb)
		while [ $t -lt $WAIT ]; do sleep 2; t=$((t + 2)); b=$(txb); [ $((b - a)) -gt 2000000 ] && break; a=$b; done
		[ $t -ge $WAIT ] && log "no download seen (under 1 MB/s on $IF); running the load phases anyway"
	fi
	a=$(txb); sleep 2; log "load: $IF sends $(( ($(txb) - a) / 2000 )) kB/s when the phases start"
	run load $PHASES_LOAD
fi
if [ $MODE = all ]; then
	log "stop the download now; the after phases start in 10 s"; sleep 10
	run after $PHASES_AFTER
fi
dmesg > $OUT/dmesg.txt 2>&1

# --- redact MAC addresses: this router's and its peers' -----------------------------------------
MACS=$( { cat /sys/class/net/*/address; for i in $(iw dev | awk '/Interface/ {print $2}'); do iw dev $i station dump; iw dev $i link; done; } 2>/dev/null |
	grep -oiE '([0-9a-f]{2}:){5}[0-9a-f]{2}' | tr 'A-F' 'a-f' | sort -u | grep -v '^00:00:00:00:00:00$')
k=0; SEDT=; SEDW=
for m in $MACS; do
	k=$((k + 1)); SEDT="$SEDT;s/$m/02:00:00:00:00:$(printf %02x $k)/Ig"
	set -- $(echo $m | tr ':' ' ')
	for w in $2$1 $4$3 $6$5; do SEDW="$SEDW;s/0x$w\b/0xXXXX/Ig"; done
done
for f in $OUT/*.txt; do [ -n "$SEDT" ] && sed -i "${SEDT#;}" $f; done
for f in $OUT/*-hdr.txt; do [ -f $f ] && [ -n "$SEDW" ] && sed -i "${SEDW#;}" $f; done
log "redacted $k MAC addresses"

# the chip: the bus's "Found chip" dmesg line for this radio's PCI address, else the PCI device ID (unreliable on routers whose
# cards have no SROM: the RT-AC56U's BCM4352 reads 0x4360) and its revision
CHIP=; d=$(readlink -f /sys/class/ieee80211/$PHY/device 2>/dev/null)
while [ -n "$d" ] && [ "$d" != / ]; do
	[ -f $d/vendor ] && [ "$(cat $d/vendor)" = 0x14e4 ] && break
	d=${d%/*}
done
[ "$d" = / ] && d=
chipline(){ grep -oiE 'chip with id 0x[0-9a-f]+, rev 0x[0-9a-f]+' | sed -E 's/.*id 0x([0-9a-fA-F]+), rev 0x0*([0-9a-fA-F]+)/bcm\1-rev\2/' | tr 'A-F' 'a-f' | tail -1; }
[ -n "$d" ] && CHIP=$(dmesg | grep "${d##*/}" | chipline)
[ -n "$CHIP" ] || [ -n "$d" ] || CHIP=$(dmesg | grep -i 'chip with id 0x43' | chipline)
[ -n "$CHIP" ] || { [ -n "$d" ] && CHIP="bcm${d:+$(cat $d/device | sed 's/^0x//')}-rev$(( $(cat $d/revision) )) (from the PCI ID: check the chip on the board)"; }
[ -n "$d" ] && echo "PCI ${d##*/}: $(cat $d/vendor):$(cat $d/device) rev $(cat $d/revision)" >> $OUT/board.txt
echo "chip (suggested directory): ${CHIP:-unknown}" >> $OUT/board.txt
BOARD=$(cut -d, -f2 /tmp/sysinfo/board_name 2>/dev/null); BOARD=${BOARD:-your-board}
log "send the archive to https://github.com/aleferri/b43-next-traces: your own pull request (files unpacked under ${CHIP:-bcmXXXX-revN}/$BOARD/traces/b43trace-$STAMP/ with a README.md), or an issue there with the archive attached; either way tell us in its issues, with: board model and hardware revision, OpenWrt version, b43-next commit and module options, ucode, band/channel/width/encryption, client and traffic, anything odd"
tar -C /tmp -czf $OUT.tar.gz ${OUT##*/} && rm -rf $OUT
echo "done: $OUT.tar.gz ($(wc -c < $OUT.tar.gz) bytes)"
