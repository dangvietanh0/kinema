#!/system/bin/sh
# Prodot Studio: collect kernel-side evidence of a Mali GPU hang on a rooted phone.
#
# Usage (on the phone, as root; nothing needs to be built):
#   su -c sh /sdcard/Download/prodot-gpu-hang.sh
# then open Prodot Studio and reproduce the crash. The script stops by itself
# when the app process dies (or on Ctrl-C) and writes
#   /sdcard/Download/prodot-gpu-hang-<time>.tar.gz
#
# While the app runs it records, every second:
#   - the state of the app's GPU queue groups from the Mali driver (debugfs
#     ctx/<pid>_*/): which command stream is running or what it waits on;
#   - the kernel stack of every app thread that is blocked in the kernel,
#     which tells "the CPU is compiling" from "the CPU waits for the GPU";
#   - GPU utilisation and clock (sysfs), when the driver exposes them.
# It also keeps the live kernel log, the full logcat, the tombstones and any
# GPU core dump the vendor kernel writes after the crash.
#
# The script changes nothing permanently: debugfs is mounted only if it was
# not, and unmounted again at the end. Kernel dynamic debug stays off unless
# PRODOT_VERBOSE=1 is set (very noisy, may change the timing).

PKG=${PKG:-studio.prodot.app}
OUT_BASE=${OUT_BASE:-/sdcard/Download}
INTERVAL=${INTERVAL:-1}
RING=${RING:-30}
TS=$(date +%Y%m%d-%H%M%S)
NAME=prodot-gpu-hang-$TS
D=$OUT_BASE/$NAME
DBG=/sys/kernel/debug
MALI_DBG=$DBG/mali0

if [ "$(id -u)" != "0" ] && [ -z "$PRODOT_NO_ROOT_CHECK" ]; then
	echo "Run as root:  su -c sh $0"
	exit 1
fi

mkdir -p "$D/samples" "$D/after" || exit 1
touch "$D/.start"

log() {
	echo "[$(date +%H:%M:%S)] $*" | tee -a "$D/collector.log"
}

have() {
	command -v "$1" >/dev/null 2>&1
}

# Read one file with a time limit and a size limit.
grab() {
	if have timeout; then
		timeout 3 cat "$1" 2>&1 | head -c "${2:-65536}"
	else
		cat "$1" 2>&1 | head -c "${2:-65536}"
	fi
}

# ---------------------------------------------------------------- before
log "Prodot GPU hang collector, output in $D"
{
	echo "== uname"; uname -a
	echo "== /proc/version"; cat /proc/version
	echo "== date"; date
} > "$D/device.txt" 2>&1
if have getprop; then
	# Leave identifiers out of the bundle.
	getprop | grep -v -i -E "serial|imei|meid|iccid|msisdn|phone|mac|bdaddr|bt\.addr|wifi\.|operator|gsm\.|ril\." > "$D/getprop.txt" 2>&1
fi
if have dumpsys; then
	dumpsys package "$PKG" 2>/dev/null | grep -E "versionName|versionCode|lastUpdateTime" > "$D/app-version.txt"
fi

MALI_SYS=$(ls -d /sys/devices/platform/*.mali 2>/dev/null | head -n 1)
dump_sysfs() {
	[ -n "$MALI_SYS" ] || return 0
	for f in "$MALI_SYS"/*; do
		[ -f "$f" ] && [ -r "$f" ] || continue
		echo "== $f"
		grab "$f" 8192
		echo
	done
}
if [ -n "$MALI_SYS" ]; then
	log "Mali sysfs: $MALI_SYS"
	dump_sysfs > "$D/mali-sysfs-before.txt" 2>&1
else
	log "Mali sysfs directory not found"
fi
ls /sys/module/mali_kbase/parameters/ > /dev/null 2>&1 && for p in /sys/module/mali_kbase/parameters/*; do
	echo "$(basename "$p") = $(grab "$p" 512)"
done > "$D/mali-module-parameters.txt" 2>&1

MOUNTED_DEBUGFS=""
if [ ! -d "$MALI_DBG" ]; then
	if mount -t debugfs debugfs "$DBG" 2>>"$D/collector.log"; then
		MOUNTED_DEBUGFS=1
		log "debugfs mounted on $DBG"
	fi
fi
if [ -d "$MALI_DBG" ]; then
	log "Mali debugfs: $MALI_DBG"
	ls -R "$MALI_DBG" 2>&1 | head -n 4000 > "$D/mali-debugfs-tree.txt"
	# Only files known to be safe to read. Unknown debugfs files can halt the
	# GPU firmware (core dumps) or stream forever (timeline), so they are not read.
	for f in gpu_memory active_groups quirks_gpu quirks_sc quirks_tiler quirks_mmu mem_pool_size mem_pool_max_size lp_mem_pool_size; do
		[ -f "$MALI_DBG/$f" ] && { echo "== $f"; grab "$MALI_DBG/$f"; echo; }
	done > "$D/mali-debugfs-before.txt" 2>&1
else
	log "Mali debugfs not available (the queue group state will be missing)"
fi

if [ "$PRODOT_VERBOSE" = "1" ] && [ -f "$DBG/dynamic_debug/control" ]; then
	echo "module mali_kbase +p" > "$DBG/dynamic_debug/control" 2>>"$D/collector.log" && log "dynamic debug on for mali_kbase"
fi

ls -l /data/tombstones > "$D/tombstones-before.txt" 2>&1
dmesg > "$D/dmesg-before.txt" 2>&1

# ---------------------------------------------------------------- during
BG=""
dmesg -w > "$D/dmesg-live.txt" 2>&1 &
DMESG_PID=$!
sleep 1
if ! kill -0 "$DMESG_PID" 2>/dev/null; then
	log "dmesg -w unavailable, reading /proc/kmsg"
	cat /proc/kmsg > "$D/dmesg-live.txt" 2>&1 &
	DMESG_PID=$!
fi
BG="$DMESG_PID"
if have logcat; then
	logcat -b all -v threadtime > "$D/logcat-all.txt" 2>&1 &
	BG="$BG $!"
fi

FINISHED=""
finish() {
	[ -n "$FINISHED" ] && return
	FINISHED=1
	log "collecting the after-crash state"
	sleep 5
	dmesg > "$D/dmesg-after.txt" 2>&1
	for p in $BG; do kill "$p" 2>/dev/null; done
	dump_sysfs > "$D/mali-sysfs-after.txt" 2>&1
	if [ -d "$MALI_DBG" ]; then
		for f in gpu_memory active_groups; do
			[ -f "$MALI_DBG/$f" ] && { echo "== $f"; grab "$MALI_DBG/$f"; echo; }
		done > "$D/mali-debugfs-after.txt" 2>&1
	fi
	if [ "$PRODOT_VERBOSE" = "1" ] && [ -f "$DBG/dynamic_debug/control" ]; then
		echo "module mali_kbase -p" > "$DBG/dynamic_debug/control" 2>/dev/null
	fi
	# Tombstones, ANR traces, pstore and vendor GPU dumps written since the start.
	for dir in /data/tombstones /data/anr /sys/fs/pstore; do
		[ -d "$dir" ] || continue
		find "$dir" -type f -newer "$D/.start" 2>/dev/null | while read -r f; do
			cp "$f" "$D/after/$(echo "$f" | tr '/' '_')" 2>/dev/null
		done
	done
	find /data/vendor -type f -newer "$D/.start" \( -iname "*gpu*" -o -iname "*mali*" -o -path "*ssrdump*" -o -path "*sscoredump*" \) 2>/dev/null | head -n 40 > "$D/vendor-dumps.txt"
	while read -r f; do
		cp "$f" "$D/after/$(echo "$f" | tr '/' '_')" 2>/dev/null
	done < "$D/vendor-dumps.txt"
	if have dumpsys; then
		dumpsys activity exit-info "$PKG" > "$D/exit-info.txt" 2>&1
	fi
	# The ring of samples, oldest first.
	ls -tr "$D/samples" 2>/dev/null | while read -r f; do cat "$D/samples/$f"; done > "$D/samples-ordered.txt"
	[ -n "$MOUNTED_DEBUGFS" ] && umount "$DBG" 2>/dev/null
	rm -f "$D/.start"
	if tar -czf "$D.tar.gz" -C "$OUT_BASE" "$NAME" 2>>"$D/collector.log"; then
		log "done: $D.tar.gz"
	else
		log "done (tar failed, send the folder): $D"
	fi
}
trap 'finish; exit 0' INT TERM

app_pid() {
	pidof "$PKG" 2>/dev/null | awk '{print $1}'
}

sample() {
	pid=$1
	echo "######## $(date +%H:%M:%S) uptime $(cut -d ' ' -f 1 /proc/uptime) pid $pid"
	if [ -n "$MALI_SYS" ]; then
		for f in utilisation utilization clock_info cur_freq dvfs_period power_policy; do
			[ -f "$MALI_SYS/$f" ] && echo "sysfs $f: $(grab "$MALI_SYS/$f" 2048 | tr '\n' ' ')"
		done
	fi
	for c in "$MALI_DBG"/ctx/"${pid}"_*; do
		[ -d "$c" ] || continue
		for f in groups kcpu_queues mem_profile; do
			[ -f "$c/$f" ] && { echo "== $c/$f"; grab "$c/$f" 32768; }
		done
	done
	# Thread states; kernel stacks of the threads that are not runnable.
	for t in /proc/"$pid"/task/*; do
		[ -r "$t/stat" ] || continue
		st=$(cat "$t/stat" 2>/dev/null)
		comm=$(cat "$t/comm" 2>/dev/null)
		state=$(echo "${st##*) }" | cut -d ' ' -f 1)
		stack=""
		case "$state" in
		D|S) stack=$(head -n 24 "$t/stack" 2>/dev/null) ;;
		esac
		# Idle waits (futex, poll, binder, sleep) are noise; anything else,
		# such as a wait inside the Mali driver or on a fence, is kept.
		if [ -n "$stack" ] && { [ "$state" = "D" ] || ! echo "$stack" | grep -q -E "futex|ep_poll|do_sys_poll|do_select|binder_ioctl|binder_thread_read|pipe_read|nanosleep|do_sigtimedwait|inotify|unix_stream_read"; }; then
			echo "-- thread $(basename "$t") [$comm] state $state"
			echo "$stack"
		else
			echo "-- thread $(basename "$t") [$comm] state $state"
		fi
	done
}

log "Open Prodot Studio now and reproduce the crash (Ctrl-C to stop early)."
PID=""
while [ -z "$PID" ]; do
	PID=$(app_pid)
	[ -z "$PID" ] && sleep 1
done
log "app running, pid $PID"
echo "$PID" > "$D/app-pid.txt"

i=0
while kill -0 "$PID" 2>/dev/null; do
	sample "$PID" > "$D/samples/s$((i % RING)).txt" 2>&1
	i=$((i + 1))
	sleep "$INTERVAL"
done
log "app process $PID ended after $i samples"
finish
