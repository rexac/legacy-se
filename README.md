# AirDrop Legacy Fix (iOS 9 / iOS 10)

A small MobileSubstrate tweak for `com.apple.sharingd` that makes old
jailbroken iPhones usable with AirDrop on modern iOS and macOS.

## What was wrong

1. **Expired Apple ID certificates**
   - iOS 10 still had an expired Apple ID certificate in its keychain and used it
     for AirDrop TLS. Modern macOS/iOS rejected it (`errSecCertificateExpired`,
     `Missing altDSID on certificate`), and iOS 9 rejected it with SSL `-9809`.
   - iOS 9 had no Apple ID certificate and generated a self-signed
     `O=Apple Inc., CN=Root CA` certificate, which the legacy stack can use.
   - Fix: hook `-[SDStatusMonitor copyMyAppleIDSecIdentity]` and
     `_copyMyAppleIDSecIdentity` to return `nil`, forcing the generated
     self-signed certificate on iOS 10 too (iOS 9 already returns nil).

2. **Legacy trust checks**
   - The old wormhole/AirDrop stack checks peer trust with hostname/Apple ID
     assumptions that fail against modern peers.
   - Fix: return `YES` from `receiverIsTrusted:` / `senderIsTrusted:` on
     `SDWormholeClient` / `SDWormholeConnection` (iOS 9) and
     `SDAirDropClient` / `SDAirDropConnection` (iOS 10), and make
     `SecTrustEvaluate` succeed with `kSecTrustResultUnspecified`.

3. **iOS 9/10 AirDrop server idle timeout**
   - This is the main reason an old iPhone intermittently disappears from a
     modern device's AirDrop sheet. With no incoming connections for 30 seconds,
     `sharingd` fires `awdlTimeoutFired:` and logs:

     ```
     AirDrop server idle timeout
     AirDrop server disabled
     AirDrop server terminated
     Bonjour advertise stopped
     ```

     It then re-advertises only when some later event wakes it, producing a
     roughly "on 30s / off 30s" pattern. Modern devices whose scan happens
     during the off window cannot see the old phone, while a Mac that polls
     every 30 seconds may happen to catch the on window.
   - Fix: hook `-[SDWormholeServer awdlTimeoutFired:]` (iOS 9) and
     `-[SDAirDropServer awdlTimeoutFired:]` (iOS 10) to a no-op so the AirDrop
     server and Bonjour advertisement stay active while the device is unlocked.
   - The device is still stopped normally when the screen actually locks/sleeps;
     keep old iPhones awake/unlocked while discovering or transferring.
   - The old server also starts in proximity-scan mode and normally only switches
     to the HTTP server/Bonjour advertisement after its AWDL scanner sees another
     peer (`awdl:foundDevice:` -> `stopScanningAndStartServer`). If no other
     AirDrop/AWDL peer is active, the old phone never advertises. The tweak
     hooks `startProximityScanner` to call `stopScanningAndStartServer`
     immediately, so the server is enabled as soon as sharingd updates state.
   - Transient `CFHTTPServer` errors are ignored by hooking `didReceiveError:`
     on both server classes, preventing "AirDrop server terminated" /
     "Trying again with random port number" restarts and Bonjour flapping.

4. **First-handshake self-signed certificate generation delay**
   - The old `CFHTTPServer` creates its self-signed identity lazily on the first
     TLS handshake; on iOS 9 that key generation took ~0.8s. A modern client can
     abort the first handshake (`CFNetwork SSLHandshake failed (-9806)`) and then
     cache the failed peer for a long time. The certificate's `Not Before` time
     matched the first incoming connection instead of AirDrop server start.
   - Fix: generate the same kind of identity up front
     (`SecGenerateSelfSignedCertificate` + `SecIdentityCreate`, RSA-1024,
     SHA-1, `O=Apple Inc., CN=Root CA`, 1 year) and inject it into the server's
     `_identity` ivar in a `startHTTPServer:` hook before advertising. The first
     real client handshake is then fast.

5. **AirDrop-only Bonjour SRV hostname**
   - System hostnames are left untouched; `LocalHostName` and `ComputerName`
     are not changed.
   - A modern client can fail to resolve/connect to the old device's local
     hostname (hostname or stale-record collision). The tweak hooks
     `DNSServiceRegister` for `_airdrop._tcp` and registers a unique per-device
     SRV target derived from the AirDrop service ID:
     `airdrop-<AirDropID>.local.`. mDNSResponder automatically publishes the
     matching AWDL link-local AAAA record for that explicit host.

6. **Old AWDL / server restart behavior**
   - Transient connection errors used to make `sharingd` tear down the server
     and rebind on a random port; the `didReceiveError:` no-op hook prevents
     that.
   - Normally `stopScanningAndStartServer` stops `SDProximityController` /
     `WPAWDL` as soon as a peer is found. Tearing down the WPAWDL client makes
     the AWDL link stop answering unicast packets (especially on iOS 10), so
     the old phone becomes unreachable or re-synchronizes slowly.
   - The tweak overrides `stopScanningAndStartServer` to start the server
     without tearing down WPAWDL, and keeps the `WPAWDL` object alive in
     `stopProximityScanner` while the screen is on (AirDrop off/on then only
     needs to restart scanning + the HTTP server).
   - `startProximityScanner` immediately calls
     `startConnectionlessAWDLServiceScanning` on the existing WPAWDL object and
     starts the HTTP server without waiting for another AWDL peer to appear.

7. **Battery-conscious scanning**
   - Turning AirDrop off stops the WPAWDL connectionless AWDL scan even though
     the WPAWDL object is retained for fast re-open.
   - Locking/blanking the screen runs the stock `stopProximityScanner` teardown
     (stops scanning, invalidates and releases WPAWDL), so standby radio/battery
     behavior returns to stock.
   - **BLE-sentinel experiment (1.2.0/1.2.1) was removed in 1.2.2:** it kept
     AWDL awake for an initial 15s and relied on `logDiscoveryWithHash:` to
     wake it again. New iPhones do not reliably trigger the legacy BTLE
     callback, so once the 15s window expired iOS 10 (and sometimes iOS 9)
     disappeared from modern AirDrop even though the HTTP server stayed up.
   - **Final behaviour (1.2.10):** while AirDrop is enabled and the screen is
     on, `startProximityScanner` immediately calls
     `startConnectionlessAWDLServiceScanning` and starts a 2-second refresh
     timer. Testing showed 5s was too slow: WPAWDL went dormant and the device
     disappeared from Bonjour/AirDrop within a minute. AirDrop off explicitly
     stops the scan and cancels the timer; lock/blank runs the stock teardown
     and releases WPAWDL, so standby power stays stock-like.
   - Intermediate no-timer experiments (1.2.5–1.2.8) removed the periodic
     refresh; both devices became unreachable after a while, so 1.2.10 restored
     the immediate kick + 2s refresh.
   - On iOS 9, `clock_gettime` is not available (it caused a dyld crash loop in
     1.2.0); timing uses `CFAbsoluteTimeGetCurrent` instead.
   - Note: legacy devices only have the older AWDL + BLE discovery stack, so
     active AirDrop discovery still uses more power than the native BLE +
     scheduled AWDL/Wi-Fi Aware stack on modern devices. The saving is in
     standby: no timer and no WPAWDL when AirDrop is off or the screen is
     locked.

## Contents

- `src/airdrop_legacy.c` - tweak source
- `src/airdrop_legacy.plist` - MobileSubstrate filter (`com.apple.sharingd`)
- `build.sh` - compile + sign (`ldid -Hsha1 -S` is required on iOS 9; SHA-256
  signing produced `MS:Error: process is not CS_VALID` and killed SpringBoard)
- `packaging/` - Debian control / maintainer scripts
- `tools/make_deb.py` - builds the `.deb` without needing `dpkg-deb` on the host
- `deploy.sh` - build + install over SSH (`./deploy.sh <ssh-port> [host]`);
  local iproxy port forwarding may be used for USB-accessible devices
- `analysis/` is ignored by git: it contains locally extracted binaries,
  keychain data and device preference backups used during diagnosis

## Build and package

```sh
./build.sh
python3 tools/make_deb.py
# -> dist/airdrop_legacy_1.2.10_iphoneos-arm.deb
```

Requirements: Xcode iPhoneOS SDK, `ldid` (Legacy-iOS-Kit's copy is used by
`build.sh`). The dylib targets `arm64-apple-ios9.0` and links
`MSHookMessageEx` / `MSHookFunction` as weak undefined symbols for
MobileSubstrate.

## Install / uninstall

On device as root:

```sh
dpkg -i airdrop_legacy_1.2.10_iphoneos-arm.deb
dpkg -r com.airdroplegacy.fix
```

The package installs:

- `/Library/MobileSubstrate/DynamicLibraries/airdrop_legacy.dylib`
- `/Library/MobileSubstrate/DynamicLibraries/airdrop_legacy.plist`

`postinst`/`postrm` restart only `sharingd`; they do **not** kill
`mDNSResponder` and do **not** respring or kill SpringBoard, so the device
stays unlocked and usable. The devices tested were rooted and SSH-accessible
over USB via local port forwarding. Never reboot a semi-tethered device:
it can lose its jailbreak.

## Verify

On a Mac with AirDrop open (screen unlocked):

```sh
dns-sd -includeAWDL -B _airdrop._tcp local
dns-sd -includeAWDL -L <AirDropID> _airdrop._tcp local
# resolves to airdrop-<AirDropID>.local.:8770
```

On the device:

```sh
ps aux | grep sharingd
```

and via syslog look for `Loading: .../airdrop_legacy.dylib`,
`AirDrop using self-signed certificate`, `AirDrop server enabled` and
`Bonjour advertise ... started`.

## No Wi-Fi network dependency

This fix does **not** depend on a Wi-Fi router, LAN, internet connection, or
same-SSID Wi-Fi. It uses the same peer-to-peer AWDL transport as normal AirDrop:

- Old iOS 9/10 `sharingd` advertises `_airdrop._tcp` on `awdl0` (seen in logs as
  `Bonjour advertise ... over awdl0` / `WiFiD2D_startAdvertisingPair`).
- Modern clients connect to the old iPhones over their AWDL link-local IPv6
  address (`fe80::...%awdl0`), not over the LAN IPv4 address; macOS network logs
  show `required interface subtype: wifi_awdl, use awdl` for these connections.
- The certificate hooks, trust hooks and AirDrop-only Bonjour SRV alias are
  local to the device and work over the same AWDL link; system hostnames are
  not changed.

Like normal AirDrop on any iPhone, the devices still need **Wi-Fi enabled**
(Wi-Fi radio on, creating/using AWDL) and **Bluetooth enabled**; they do not
need to be connected to a Wi-Fi network. Turning Wi-Fi off completely disables
AirDrop on iPhone, including modern devices.

## Notes

- The original debug preferences for `com.apple.sharingd` (which enabled
  `EnableDebugMode`/`EnableDebugLogging`) and the modified `/etc/asl.conf` on
  iOS 9 were restored after testing; helper binaries in `/var/tmp` were removed.
- macOS must stay unlocked for its legacy AirDrop server to advertise; old
  iPhones must be awake/unlocked for reliable discovery.
