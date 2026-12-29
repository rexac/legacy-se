#!/bin/bash
#
# Deploy ctlte_ims_fix to the target iPhone over SSH.
#
# Usage:
#   ./deploy.sh deploy [--dry-run] [--no-reload]
#   ./deploy.sh restore-stock /path/to/stock_bundle.tar [--dry-run] [--no-reload]
#
# Connection settings can be overridden with environment variables:
#   SSH_TARGET   default root@127.0.0.1
#   SSH_PORT     default 2222
#   SSH_PASSWORD optional password (used with sshpass; empty = interactive/key auth)
#   SSHPASS_BIN  optional explicit path to sshpass
#   DYLIB_PATH   optional explicit path to a built ctlte_ims.dylib
#                (default: prebuilt/ctlte_ims.dylib)
#
# The device is expected to be jailbroken with root SSH available on port 2222
# (for example through iproxy). Whole-device reboot is never performed here.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
SSH_TARGET="${SSH_TARGET:-root@127.0.0.1}"
SSH_PORT="${SSH_PORT:-2222}"
SSH_PASSWORD="${SSH_PASSWORD:-}"
SSHPASS_BIN="${SSHPASS_BIN:-}"
DYLIB_PATH="${DYLIB_PATH:-}"

DRY_RUN=0
RELOAD=1
MODE=""
STOCK_TAR="${STOCK_BUNDLE_TAR:-}"

DYLIB_DIR="/var/stash/_.ioxH0C/DynamicLibraries"
BUNDLE_PARENT="/System/Library/Carrier Bundles/iPhone"
BUNDLE_DIR="$BUNDLE_PARENT/ChinaTelecom_USIM_cn.bundle"
OVERLAY_DIR="/private/var/mobile/Library/Carrier Bundles/Overlay"
OVERLAY_FILE="$OVERLAY_DIR/device+carrier+46011+N69AP+50.0.plist"
MOBILE_PREFS="/private/var/mobile/Library/Preferences"

BASE_BUNDLE_TAR="$ROOT_DIR/carrier/ChinaTelecom_USIM_cn_50.0_base.tar"
FINAL_CARRIER="$ROOT_DIR/carrier/ChinaTelecom_USIM_cn_carrier.plist"
FINAL_OVERRIDE="$ROOT_DIR/carrier/ChinaTelecom_USIM_cn_overrides_N69.plist"
FINAL_OVERLAY="$ROOT_DIR/carrier/device+carrier+46011+N69AP+50.0.plist"
TWEAK_PLIST="$ROOT_DIR/src/ctlte_ims.plist"

usage() {
    sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        deploy)
            MODE="deploy"
            shift
            ;;
        restore-stock)
            MODE="restore-stock"
            shift
            if [[ $# -gt 0 && "$1" != --* ]]; then
                STOCK_TAR="$1"
                shift
            fi
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --no-reload)
            RELOAD=0
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

MODE="${MODE:-deploy}"

# Find a password-aware SSH launcher when possible.
if [[ -z "$SSHPASS_BIN" ]]; then
    if command -v sshpass >/dev/null 2>&1; then
        SSHPASS_BIN="$(command -v sshpass)"
    elif [[ -x "$ROOT_DIR/../Legacy-iOS-Kit/bin/macos/sshpass" ]]; then
        SSHPASS_BIN="$ROOT_DIR/../Legacy-iOS-Kit/bin/macos/sshpass"
    fi
fi

SSH_OPTS=(
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o ConnectTimeout=10
    -o HostKeyAlgorithms=+ssh-rsa
    -o KexAlgorithms=+diffie-hellman-group14-sha1,diffie-hellman-group1-sha1
    -o Ciphers=+aes128-cbc,3des-cbc
    -o PubkeyAcceptedAlgorithms=+ssh-rsa
    -p "$SSH_PORT"
)
if [[ -n "$SSH_PASSWORD" ]]; then
    SSH_OPTS+=(
        -o PreferredAuthentications=password
        -o PubkeyAuthentication=no
    )
fi

SSH_CMD=()
if [[ -n "$SSH_PASSWORD" ]]; then
    if [[ -z "$SSHPASS_BIN" ]]; then
        echo "ERROR: sshpass not found; set SSHPASS_BIN or SSH_PASSWORD=''" >&2
        exit 1
    fi
    SSH_CMD=("$SSHPASS_BIN" -p "$SSH_PASSWORD" ssh "${SSH_OPTS[@]}" "$SSH_TARGET")
else
    SSH_CMD=(ssh "${SSH_OPTS[@]}" "$SSH_TARGET")
fi

run_remote() {
    local cmd="$1"
    if (( DRY_RUN )); then
        printf '[dry-run] remote command:\n%s\n' "$cmd"
    else
        "${SSH_CMD[@]}" "$cmd"
    fi
}

run_remote_script() {
    local script="$1"
    if (( DRY_RUN )); then
        printf '[dry-run] remote script:\n%s\n' "$script"
    else
        printf '%s\n' "$script" | "${SSH_CMD[@]}" 'sh -s'
    fi
}

upload() {
    local src="$1"
    local dst="$2"
    if (( DRY_RUN )); then
        echo "[dry-run] upload: $src -> $dst"
    else
        cat "$src" | "${SSH_CMD[@]}" "cat > '$dst'"
    fi
}

require_local() {
    local f="$1"
    if [[ ! -f "$f" ]]; then
        echo "ERROR: missing local file: $f" >&2
        exit 1
    fi
}

reload_commcenter() {
    if (( RELOAD )); then
        run_remote "killall -9 CommCenter && echo 'CommCenter restarted'"
        echo "Note: after restart, allow 1-3 minutes for LTE/IMS registration."
        echo "      If service sticks on 'No Service', toggle Airplane Mode once and wait."
    else
        echo "Skipped CommCenter restart (--no-reload)."
    fi
}

check_ccpatch_safe() {
    if (( DRY_RUN )); then
        echo "[dry-run] would verify chinasnow.ccpatch.plist does not inject CommCenterRootHelper"
        return
    fi
    "${SSH_CMD[@]}" "if [ -f '$DYLIB_DIR/chinasnow.ccpatch.plist' ] && /bin/grep -q 'CommCenterRootHelper' '$DYLIB_DIR/chinasnow.ccpatch.plist'; then echo 'ERROR: chinasnow.ccpatch.plist injects CommCenterRootHelper; refusing deployment' >&2; exit 1; fi; true"
}

check_ccpatch_safe

case "$MODE" in
    deploy)
        if [[ -z "$DYLIB_PATH" ]]; then
            if [[ -f "$ROOT_DIR/prebuilt/ctlte_ims.dylib" ]]; then
                DYLIB_PATH="$ROOT_DIR/prebuilt/ctlte_ims.dylib"
            elif [[ -f "$ROOT_DIR/build/ctlte_ims.dylib" ]]; then
                DYLIB_PATH="$ROOT_DIR/build/ctlte_ims.dylib"
            else
                echo "ERROR: no dylib found; run 'make' or set DYLIB_PATH" >&2
                exit 1
            fi
        fi

        require_local "$DYLIB_PATH"
        require_local "$TWEAK_PLIST"
        require_local "$BASE_BUNDLE_TAR"
        require_local "$FINAL_CARRIER"
        require_local "$FINAL_OVERRIDE"
        require_local "$FINAL_OVERLAY"
        require_local "$ROOT_DIR/prebuilt/ctlte_setstatusbar"

        BACKUP_DIR="/var/root/ctlte_ims_fix_backup/$(date +%Y%m%d-%H%M%S)"

        if [[ -n "$(command -v shasum || true)" ]]; then
            echo "Dylib: $DYLIB_PATH"
            echo "SHA-256: $(shasum -a 256 "$DYLIB_PATH" | awk '{print $1}')"
        fi
        echo "Backup on device: $BACKUP_DIR"

        BACKUP_SCRIPT=$(cat <<EOF
set -e
B="$BACKUP_DIR"
mkdir -p "\$B"
if [ -d "$BUNDLE_DIR" ]; then
    tar -cf "\$B/ChinaTelecom_USIM_cn.bundle.tar" -C "$BUNDLE_PARENT" ChinaTelecom_USIM_cn.bundle
fi
if [ -e "$DYLIB_DIR/ctlte_ims.dylib" ]; then cp -a "$DYLIB_DIR/ctlte_ims.dylib" "\$B/ctlte_ims.dylib"; fi
if [ -e "$DYLIB_DIR/ctlte_ims.plist" ]; then cp -a "$DYLIB_DIR/ctlte_ims.plist" "\$B/ctlte_ims.plist"; fi
if [ -e "$OVERLAY_FILE" ]; then cp -a "$OVERLAY_FILE" "\$B/device+carrier+46011+N69AP+50.0.plist"; fi
echo "Backup written to \$B"
EOF
)
        run_remote_script "$BACKUP_SCRIPT"

        # Install the complete 50.0 base bundle first so a stock 24.0 bundle can
        # be brought to the known-good baseline without relying on leftovers.
        if (( DRY_RUN )); then
            echo "[dry-run] upload: $BASE_BUNDLE_TAR -> /var/tmp/ctlte_ims_bundle_base.tar"
        else
            cat "$BASE_BUNDLE_TAR" | "${SSH_CMD[@]}" "cat > '/var/tmp/ctlte_ims_bundle_base.tar'"
        fi

        BASE_SCRIPT=$(cat <<EOF
set -e
BASE="/var/tmp/ctlte_ims_bundle_base.tar"
if [ ! -f "\$BASE" ]; then echo "missing base bundle tar" >&2; exit 1; fi
cd "$BUNDLE_PARENT"
rm -rf ChinaTelecom_USIM_cn.bundle
tar -xf "\$BASE"
rm -f "\$BASE"
chown -R 0:0 ChinaTelecom_USIM_cn.bundle
echo "Base 50.0 carrier bundle installed"
EOF
)
        run_remote_script "$BASE_SCRIPT"

        # Apply final carrier overrides.
        upload "$FINAL_CARRIER" "$BUNDLE_DIR/carrier.plist"
        upload "$FINAL_OVERRIDE" "$BUNDLE_DIR/overrides_N69.plist"
        run_remote "chown 0:0 '$BUNDLE_DIR/carrier.plist' '$BUNDLE_DIR/overrides_N69.plist' && chmod 644 '$BUNDLE_DIR/carrier.plist' '$BUNDLE_DIR/overrides_N69.plist' && echo 'Carrier conf pushed'"

        # Install tweak.
        upload "$DYLIB_PATH" "$DYLIB_DIR/ctlte_ims.dylib"
        upload "$TWEAK_PLIST" "$DYLIB_DIR/ctlte_ims.plist"
        run_remote "chown 0:0 '$DYLIB_DIR/ctlte_ims.dylib' '$DYLIB_DIR/ctlte_ims.plist' && chmod 755 '$DYLIB_DIR/ctlte_ims.dylib' && chmod 644 '$DYLIB_DIR/ctlte_ims.plist' && echo 'Tweak pushed'"

        # Clear helper-managed carrier caches so CommCenterMobileHelper
        # regenerates Overlay and preferences symlinks from the new bundle.
        CLEAR_SCRIPT=$(cat <<'EOF'
set -e
rm -rf "/private/var/mobile/Library/Carrier Bundles"
rm -rf "/private/var/mobile/Library/Carrier Bundle.bundle"
rm -f "/private/var/mobile/Library/Preferences/com.apple.carrier.plist"
rm -f "/private/var/mobile/Library/Preferences/com.apple.carrier.default.plist"
rm -f "/private/var/mobile/Library/Preferences/com.apple.operator.plist"
echo "Carrier helper cache cleared"
EOF
)
        run_remote_script "$CLEAR_SCRIPT"

        reload_commcenter

        # Wait for helper to regenerate the 50.0 overlay; if it does not,
        # install the archived overlay and create the preference symlinks manually.
        if (( ! DRY_RUN )); then
            sleep 12
            if ! "${SSH_CMD[@]}" "test -f '$OVERLAY_FILE'"; then
                echo "Helper did not regenerate overlay; installing archived overlay manually"
                run_remote "mkdir -p '$OVERLAY_DIR' && chown -R mobile:mobile '/private/var/mobile/Library/Carrier Bundles'"
                upload "$FINAL_OVERLAY" "$OVERLAY_FILE"
                run_remote "chown mobile:mobile '$OVERLAY_FILE' && chmod 644 '$OVERLAY_FILE' && ln -sf '$OVERLAY_FILE' '$MOBILE_PREFS/com.apple.carrier.plist' && ln -sf '$OVERLAY_FILE' '$MOBILE_PREFS/com.apple.operator.plist' && chown -h mobile:mobile '$MOBILE_PREFS/com.apple.carrier.plist' '$MOBILE_PREFS/com.apple.operator.plist'"
                if (( RELOAD )); then
                    run_remote "killall -9 CommCenter && echo 'CommCenter restarted again after overlay fallback'"
                fi
            else
                echo "Helper regenerated overlay: $OVERLAY_FILE"
            fi
        fi

        # Refresh com.apple.carrier/StatusBarImages through CFPreferences so
        # mobile cfprefsd and SpringBoard do not keep the raw network name.
        upload "$ROOT_DIR/prebuilt/ctlte_setstatusbar" "/var/tmp/ctlte_setstatusbar_tmp"
        run_remote "chmod 755 '/var/tmp/ctlte_setstatusbar_tmp' && '/var/tmp/ctlte_setstatusbar_tmp' 'CHN-CT' '中国电信' >/dev/null 2>&1 || true; rm -f '/var/tmp/ctlte_setstatusbar_tmp'"
        if (( RELOAD )); then
            run_remote "/usr/bin/killall -9 SpringBoard 2>/dev/null || true"
        fi

        echo "Deployment complete."
        ;;

    restore-stock)
        if [[ -z "$STOCK_TAR" ]]; then
            echo "ERROR: restore-stock requires a stock bundle tar path" >&2
            echo "Usage: ./deploy.sh restore-stock /path/to/bundle_24.0_original.tar" >&2
            exit 1
        fi
        require_local "$STOCK_TAR"

        echo "Restoring stock 9.3.4 ChinaTelecom_USIM_cn.bundle from: $STOCK_TAR"
        if (( DRY_RUN )); then
            echo "[dry-run] upload: $STOCK_TAR -> /var/tmp/ctlte_ims_stock_restore.tar"
        else
            cat "$STOCK_TAR" | "${SSH_CMD[@]}" "cat > '/var/tmp/ctlte_ims_stock_restore.tar'"
        fi

        RESTORE_SCRIPT=$(cat <<'EOF'
set -e
TAR="/var/tmp/ctlte_ims_stock_restore.tar"
TMP="/var/tmp/ctlte_ims_stock_restore"
DEST="/System/Library/Carrier Bundles/iPhone/ChinaTelecom_USIM_cn.bundle"
if [ ! -f "$TAR" ]; then echo "missing stock tar" >&2; exit 1; fi
rm -rf "$TMP"
mkdir -p "$TMP"
tar -xf "$TAR" -C "$TMP"
SRC=$(find "$TMP" -maxdepth 2 -name carrier.plist | /bin/sed -n '1p')
if [ -z "$SRC" ]; then echo "carrier.plist not found in stock tar" >&2; exit 1; fi
SRCDIR=${SRC%/carrier.plist}
rm -rf "$DEST"
cp -a "$SRCDIR" "$DEST"
chown -R 0:0 "$DEST"
rm -rf "/private/var/mobile/Library/Carrier Bundles"
rm -rf "/private/var/mobile/Library/Carrier Bundle.bundle"
rm -f "/private/var/mobile/Library/Preferences/com.apple.carrier.plist"
rm -f "/private/var/mobile/Library/Preferences/com.apple.carrier.default.plist"
rm -f "/private/var/mobile/Library/Preferences/com.apple.operator.plist"
rm -f "$TAR"
rm -rf "$TMP"
echo "Stock ChinaTelecom_USIM_cn.bundle restored and carrier helper cache cleared"
EOF
)
        run_remote_script "$RESTORE_SCRIPT"
        reload_commcenter
        echo "Stock restore complete."
        ;;

    *)
        echo "Unsupported mode: $MODE" >&2
        exit 2
        ;;
esac
