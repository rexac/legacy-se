#!/bin/sh
# Install the tweak on one device over SSH.
# Usage: ./deploy.sh <ssh-port> [host]
set -e
cd "$(dirname "$0")"

PORT=${1:?usage: $0 <ssh-port> [host]}
HOST=${2:-root@127.0.0.1}
PASS="${DEVICE_PASS:-}"
DEB=dist/airdrop-fix.deb
[ -f "$DEB" ] || { echo "Place the downloaded package in $DEB" >&2; exit 1; }

SSHPASS_BIN=""
for p in sshpass "$HOME/Legacy-iOS-Kit/bin/macos/sshpass"; do
  if command -v "$p" >/dev/null 2>&1 || [ -x "$p" ]; then SSHPASS_BIN=$p; break; fi
done

SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 -o HostKeyAlgorithms=+ssh-rsa -o KexAlgorithms=+diffie-hellman-group14-sha1,diffie-hellman-group1-sha1 -o Ciphers=+aes128-cbc,3des-cbc -o PubkeyAcceptedAlgorithms=+ssh-rsa"
if [ -n "$PASS" ] && [ -n "$SSHPASS_BIN" ]; then
  SSH_OPTS="$SSH_OPTS -o PreferredAuthentications=password -o PubkeyAuthentication=no"
  # shellcheck disable=SC2086
  SSHPASS="$PASS" "$SSHPASS_BIN" -e scp -q $SSH_OPTS -P "$PORT" "$DEB" "$HOST:/var/tmp/airdrop_legacy.deb"
  # shellcheck disable=SC2086
  SSHPASS="$PASS" "$SSHPASS_BIN" -e ssh $SSH_OPTS -p "$PORT" "$HOST" 'dpkg -i /var/tmp/airdrop_legacy.deb && rm -f /var/tmp/airdrop_legacy.deb'
else
  # shellcheck disable=SC2086
  scp -q $SSH_OPTS -P "$PORT" "$DEB" "$HOST:/var/tmp/airdrop_legacy.deb"
  # shellcheck disable=SC2086
  ssh $SSH_OPTS -p "$PORT" "$HOST" 'dpkg -i /var/tmp/airdrop_legacy.deb && rm -f /var/tmp/airdrop_legacy.deb'
fi
