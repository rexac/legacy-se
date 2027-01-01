#!/bin/sh
# Event-driven recovery after switching from a non-Telecom SIM back to the
# Telecom SIM. Invoked by launchd WatchPaths (no polling, no resident loop).
set -u

PATH=/bin:/usr/bin:/sbin:/usr/sbin
PREF=/private/var/mobile/Library/Preferences
LINK="$PREF/com.apple.carrier.plist"
STATE=/var/root/.ctlte_ims_fix_last_target
LOG=/var/root/ctlte_ims_fix_swap.log
LOCK=/var/root/.ctlte_ims_fix_recover.lock
BASE=/usr/share/ctlte_ims_fix
IPHONE_DIR="/System/Library/Carrier Bundles/iPhone"
BUNDLE="$IPHONE_DIR/ChinaTelecom_USIM_cn.bundle"
OVERLAY_DIR="/private/var/mobile/Library/Carrier Bundles/Overlay"
OVERLAY_DEST="$OVERLAY_DIR/device+carrier+46011+N69AP+50.0.plist"

# CommCenterMobileHelper rewrites preference symlinks using either
# /var/mobile/... or /private/var/mobile/... for the same file. Normalize
# so the spelling change does not look like a SIM swap and retrigger recovery.
normalize() {
    case "$1" in
        /private/var/*) printf '/var/%s\n' "${1#/private/var/}" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

target=$(normalize "$(/bin/readlink "$LINK" 2>/dev/null || true)")
[ -n "$target" ] || exit 0
last=$(normalize "$(cat "$STATE" 2>/dev/null || true)")
[ "$target" = "$last" ] && exit 0

# Allow helper/CommCenterMobileHelper to finish updating all links after a
# SIM swap before deciding which carrier is now active.
/bin/sleep 2
target=$(normalize "$(/bin/readlink "$LINK" 2>/dev/null || true)")
[ -n "$target" ] || exit 0
[ "$target" = "$last" ] && exit 0

# Non-Telecom SIMs (e.g. Unicom 46001/46009, CMCC) are left alone.
case "$target" in
    *46011*) ;;
    *)
        echo "$target" > "$STATE" 2>/dev/null || true
        exit 0
        ;;
esac

# Prevent re-entry while this recovery writes watched paths.
mkdir "$LOCK" 2>/dev/null || exit 0

target=$(normalize "$(/bin/readlink "$LINK" 2>/dev/null || true)")
case "$target" in
    *46011*) ;;
    *)
        echo "$target" > "$STATE" 2>/dev/null || true
        rmdir "$LOCK" 2>/dev/null || true
        exit 0
        ;;
esac

echo "recover: $last -> $target" >> "$LOG" 2>/dev/null || true
# Persist the new target immediately so queued WatchPaths events do not run
# a second recovery after this one finishes.
echo "$target" > "$STATE" 2>/dev/null || true

# Step 1: restore the stock 9.3.4 24.0 bundle first and clear helper caches.
TMP=/var/tmp/ctlte_swap_restore
rm -rf "$TMP"
mkdir -p "$TMP"
tar -xf "$BASE/stock_24_bundle.tar" -C "$TMP" 2>/dev/null || true
SRC=$(find "$TMP" -maxdepth 2 -name carrier.plist 2>/dev/null | /bin/sed -n '1p')
if [ -n "$SRC" ]; then
    SRCDIR=${SRC%/carrier.plist}
    rm -rf "$BUNDLE"
    cp -a "$SRCDIR" "$BUNDLE"
    chown -R 0:0 "$BUNDLE"
fi
rm -rf "$TMP"
rm -rf "/private/var/mobile/Library/Carrier Bundles"
rm -rf "/private/var/mobile/Library/Carrier Bundle.bundle"
rm -f "$PREF/com.apple.carrier.plist"
rm -f "$PREF/com.apple.carrier.default.plist"
rm -f "$PREF/com.apple.operator.plist"
# Keep CommCenter running during the stock phase. Restarting it here makes
# the status bar cycle through No Service/Searching an extra time; only the
# final CommCenter restart after the 50.0 bundle is in place is needed.
/bin/sleep 15

# Step 2: reinstall the full 50.0 base bundle + carrier/override from the deb.
if [ -d "$BASE/ChinaTelecom_USIM_cn.bundle" ]; then
    rm -rf "$BUNDLE"
    cp -a "$BASE/ChinaTelecom_USIM_cn.bundle" "$BUNDLE"
    chown -R 0:0 "$BUNDLE"
fi
# Remove every helper-managed cache/link and let CommCenterMobileHelper
# rebuild the complete merged overlay from the installed 50.0 system bundle.
# Do not pre-create the raw overlay or preference symlinks here: doing so
# stops the helper from generating the full merged overlay and leaves the
# device with an incomplete carrier configuration.
rm -rf "/private/var/mobile/Library/Carrier Bundles"
rm -rf "/private/var/mobile/Library/Carrier Bundle.bundle"
rm -f "$PREF/com.apple.carrier.plist"
rm -f "$PREF/com.apple.carrier.default.plist"
rm -f "$PREF/com.apple.operator.plist"

/usr/bin/killall -9 CommCenter 2>/dev/null || true
# Do not kill SpringBoard here: killing it causes a visible logout/respring.
# Wait briefly for CommCenterMobileHelper to rebuild the merged overlay and
# recreate the preference symlinks before refreshing StatusBarImages.
i=0
while [ "$i" -lt 25 ]; do
    [ -e "$LINK" ] && [ -e "$OVERLAY_DEST" ] && break
    /bin/sleep 1
    i=$((i + 1))
done

if [ ! -e "$PREF/com.apple.operator.plist" ] && [ -e "$OVERLAY_DEST" ]; then
    ln -sf "$OVERLAY_DEST" "$PREF/com.apple.operator.plist"
    chown -h mobile:mobile "$PREF/com.apple.operator.plist"
fi
if [ -e "$IPHONE_DIR/46011" ] && [ ! -e "/private/var/mobile/Library/Carrier Bundle.bundle" ]; then
    ln -sf "$IPHONE_DIR/46011" "/private/var/mobile/Library/Carrier Bundle.bundle"
    chown -h mobile:mobile "/private/var/mobile/Library/Carrier Bundle.bundle"
fi

# Refresh the carrier cfprefsd cache the same way postinst does; this also
# updates StatusBarImages for the Telecom network name.
if [ -x "$BASE/ctlte_setstatusbar" ]; then
    "$BASE/ctlte_setstatusbar" "CHN-CT" "中国电信" >/dev/null 2>&1 || true
fi

/bin/sleep 1
now=$(normalize "$(/bin/readlink "$LINK" 2>/dev/null || true)")
echo "${now:-$target}" > "$STATE" 2>/dev/null || true
rmdir "$LOCK" 2>/dev/null || true
echo "recover_done" >> "$LOG" 2>/dev/null || true
exit 0
