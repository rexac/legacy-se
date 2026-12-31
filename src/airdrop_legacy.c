#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <Security/Security.h>
#import <dlfcn.h>
#import <dns_sd.h>
#import <strings.h>
#import <notify.h>

extern void MSHookMessageEx(Class cls, SEL sel, IMP imp, IMP *result);
extern void MSHookFunction(void *symbol, void *replace, void **result);

static id (*orig_copy9)(id, SEL);
static id hook_copy9(id self, SEL _cmd) {
    return nil;
}

static id (*orig_copy10)(id, SEL);
static id hook_copy10(id self, SEL _cmd) {
    return nil;
}

static BOOL (*orig_receiver9)(id, SEL, SecTrustRef);
static BOOL hook_receiver9(id self, SEL _cmd, SecTrustRef trust) {
    return YES;
}

static BOOL (*orig_sender9)(id, SEL, id);
static BOOL hook_sender9(id self, SEL _cmd, id sender) {
    return YES;
}

static BOOL (*orig_receiver10)(id, SEL, SecTrustRef);
static BOOL hook_receiver10(id self, SEL _cmd, SecTrustRef trust) {
    return YES;
}

static BOOL (*orig_sender10)(id, SEL, id);
static BOOL hook_sender10(id self, SEL _cmd, id sender) {
    return YES;
}

static OSStatus (*orig_eval)(SecTrustRef, SecTrustResultType *);
static OSStatus hook_eval(SecTrustRef trust, SecTrustResultType *result) {
    OSStatus st = orig_eval ? orig_eval(trust, result) : errSecSuccess;
    if (result) *result = kSecTrustResultUnspecified;
    return errSecSuccess;
}

/* Keep the legacy AirDrop HTTP server/Bonjour advertisement alive.
 * iOS 9/10 stop the server 30 seconds after the last connection
 * ("AirDrop server idle timeout"), causing the device to disappear from
 * modern AirDrop sheets until something wakes it again. */
static void (*orig_awdl_timeout9)(id, SEL, id);
static void hook_awdl_timeout9(id self, SEL _cmd, id timer) {
}

static void (*orig_awdl_timeout10)(id, SEL, id);
static void hook_awdl_timeout10(id self, SEL _cmd, id timer) {
}

/* Ignore transient CFHTTPServer connection errors instead of letting the old
 * server tear down and rebind on a random port ("AirDrop server terminated",
 * "Trying again with random port number"), which made Bonjour/Bonjour-SRV
 * visibility flap on modern clients. */
static void (*orig_did_receive_error9)(id, SEL, id);
static void hook_did_receive_error9(id self, SEL _cmd, id error) {
}

static void (*orig_did_receive_error10)(id, SEL, id);
static void hook_did_receive_error10(id self, SEL _cmd, id error) {
}

/* Event-driven AWDL scan scheduling: no periodic polling. */
static volatile BOOL g_scan_enabled;
static volatile BOOL g_scan_started;

static BOOL screen_is_off_or_locked(void);

static BOOL screen_is_off_or_locked(void) {
    int tok = 0;
    uint64_t blank = 0, locked = 0;
    BOOL off = NO;
    if (notify_register_check("com.apple.springboard.hasBlankedScreen", &tok) == NOTIFY_STATUS_OK) {
        if (notify_get_state(tok, &blank) == NOTIFY_STATUS_OK && blank != 0) off = YES;
        notify_cancel(tok);
    }
    if (notify_register_check("com.apple.springboard.lockstate", &tok) == NOTIFY_STATUS_OK) {
        if (notify_get_state(tok, &locked) == NOTIFY_STATUS_OK && locked != 0) off = YES;
        notify_cancel(tok);
    }
    return off;
}

/* The old wormhole/AirDrop server normally enters proximity scanning first
 * and only starts its HTTP server/Bonjour advertisement after its AWDL scanner
 * happens to see another peer (SDWormholeServer awdl:foundDevice:).  That makes
 * the old phone undiscoverable while no other AirDrop/AWDL peer is active.
 * After starting the proximity scanner, start the HTTP server immediately but
 * keep the proximity/AWDL scanner alive so the AWDL radio stays active. */
static BOOL proximity_ready(id proximity) {
    SEL stateSel = sel_registerName("state");
    if (!proximity || ![proximity respondsToSelector:stateSel]) return NO;
    NSInteger state = ((NSInteger (*)(id, SEL))objc_msgSend)(proximity, stateSel);
    return state == 3;
}

static void kick_proximity_scan(id server) {
    Ivar iv = class_getInstanceVariable([server class], "_proximity");
    id proximity = iv ? object_getIvar(server, iv) : nil;
    SEL scanSel = sel_registerName("startConnectionlessAWDLServiceScanning");
    SEL stateSel = sel_registerName("state");
    NSInteger state = (proximity && [proximity respondsToSelector:stateSel]) ? ((NSInteger (*)(id, SEL))objc_msgSend)(proximity, stateSel) : -1;
    if (proximity && state == 3 && [proximity respondsToSelector:scanSel]) {
        ((void (*)(id, SEL))objc_msgSend)(proximity, scanSel);
    }
}

static void retry_scan_until_started(id server, int attempts);
static void watchdog_start(id server, double interval);
static void watchdog_stop(void);

static void (*orig_start_proximity9)(id, SEL);
static void hook_start_proximity9(id self, SEL _cmd) {
    g_scan_enabled = YES;
    g_scan_started = NO;
    if (orig_start_proximity9) orig_start_proximity9(self, _cmd);
    if (screen_is_off_or_locked()) return;
    retry_scan_until_started(self, 8);
    SEL sel = sel_registerName("startServer");
    if ([self respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(self, sel);
    }
}

static void (*orig_start_proximity10)(id, SEL);
static void hook_start_proximity10(id self, SEL _cmd) {
    g_scan_enabled = YES;
    g_scan_started = NO;
    if (orig_start_proximity10) orig_start_proximity10(self, _cmd);
    if (screen_is_off_or_locked()) return;
    retry_scan_until_started(self, 8);
    SEL sel = sel_registerName("startServer");
    if ([self respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(self, sel);
    }
}

static void retry_scan_until_started(id server, int attempts) {
    if (!g_scan_enabled || g_scan_started || attempts <= 0 || screen_is_off_or_locked()) return;
    kick_proximity_scan(server);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        retry_scan_until_started(server, attempts - 1);
    });
}

/* Event-driven primary path with a slow safety watchdog.  The 15s tick is
 * only a fallback for the old WPAWDL silently dropping its scan without
 * delivering awdlStoppedScanning:; it is 7.5x less frequent than the old 2s
 * polling and does nothing while AirDrop is off or the screen is off. */
static dispatch_queue_t g_watchdog_queue;
static dispatch_source_t g_watchdog_timer;

static void watchdog_start(id server, double interval) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_watchdog_queue = dispatch_queue_create("airdrop.legacy.watchdog", DISPATCH_QUEUE_SERIAL);
    });
    /* Keep the server alive for the lifetime of the watchdog.  A weak
     * reference was wrong here: if sharingd replaced/released the server
     * object the 15s fallback silently stopped firing and the old WPAWDL scan
     * could go dormant without delivering awdlStoppedScanning:. */
    id strongServer = server;
    dispatch_async(g_watchdog_queue, ^{
        if (g_watchdog_timer) {
            dispatch_source_cancel(g_watchdog_timer);
            g_watchdog_timer = nil;
        }
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, g_watchdog_queue);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, (uint64_t)(interval * NSEC_PER_SEC)),
                                  (uint64_t)(interval * NSEC_PER_SEC), 1 * NSEC_PER_SEC);
        dispatch_source_set_event_handler(timer, ^{
            if (!g_scan_enabled || screen_is_off_or_locked()) return;
            Ivar iv = class_getInstanceVariable([strongServer class], "_proximity");
            id proximity = iv ? object_getIvar(strongServer, iv) : nil;
            SEL scanSel = sel_registerName("startConnectionlessAWDLServiceScanning");
            if (proximity && [proximity respondsToSelector:scanSel]) {
                ((void (*)(id, SEL))objc_msgSend)(proximity, scanSel);
            }
        });
        g_watchdog_timer = timer;
        dispatch_resume(timer);
    });
}

static void watchdog_stop(void) {
    if (!g_watchdog_queue) return;
    dispatch_async(g_watchdog_queue, ^{
        if (g_watchdog_timer) {
            dispatch_source_cancel(g_watchdog_timer);
            g_watchdog_timer = nil;
        }
    });
}

static void (*orig_awdl_state9)(id, SEL, id);
static void hook_awdl_state9(id self, SEL _cmd, id stateArg) {
    if (orig_awdl_state9) orig_awdl_state9(self, _cmd, stateArg);
    if (screen_is_off_or_locked()) return;
    kick_proximity_scan(self);
}

static void (*orig_awdl_state10)(id, SEL, id);
static void hook_awdl_state10(id self, SEL _cmd, id stateArg) {
    if (orig_awdl_state10) orig_awdl_state10(self, _cmd, stateArg);
    if (screen_is_off_or_locked()) return;
    kick_proximity_scan(self);
}

/* Normally once the proximity scanner sees an AWDL peer it calls
 * stopScanningAndStartServer, which stops SDProximityController/WPAWDL and
 * starts the HTTP server.  On iOS 10 tearing down the WPAWDL client makes the
 * AWDL link stop answering unicast packets (Mac can no longer reach it, while
 * an iPhone may connect only intermittently).  Keep the proximity/WPAWDL
 * client alive and only start the server. */
static void (*orig_stop_scan_start9)(id, SEL);
static void hook_stop_scan_start9(id self, SEL _cmd) {
    SEL sel = sel_registerName("startServer");
    if ([self respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(self, sel);
    }
}

static void (*orig_stop_scan_start10)(id, SEL);
static void hook_stop_scan_start10(id self, SEL _cmd) {
    SEL sel = sel_registerName("startServer");
    if ([self respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(self, sel);
    }
}

/* Keep the SDProximityController / WPAWDL client alive when the AirDrop
 * server stops (AirDrop off, screen lock, server stop).  Tearing it down
 * forces WPAWDL to be re-registered with wirelessproxd/wifid and makes AWDL
 * re-synchronization slow (especially on iOS 10).  Re-enabling AirDrop then
 * only needs to restart the HTTP server/Bonjour advertisement. */
static BOOL server_is_screen_off(id server) {
    if (screen_is_off_or_locked()) return YES;
    Ivar iv = class_getInstanceVariable([server class], "_screenOn");
    if (iv) {
        BOOL *slot = (BOOL *)((char *)(__bridge void *)server + ivar_getOffset(iv));
        if (!*slot) return YES;
    }
    return NO;
}

/* Stop the WPAWDL scan when AirDrop is turned off (or the server stops) so
 * the radio isn't left scanning after the user disables AirDrop.  While the
 * screen stays on we keep the WPAWDL object registered so reopening AirDrop
 * can restart scanning immediately without the slow re-registration path.
 * When the screen locks/blanks, run the stock teardown and release WPAWDL so
 * standby battery behaviour matches stock. */
static void (*orig_stop_proximity9)(id, SEL);
static void hook_stop_proximity9(id self, SEL _cmd) {
    Ivar iv = class_getInstanceVariable([self class], "_proximity");
    id proximity = iv ? object_getIvar(self, iv) : nil;
    if (server_is_screen_off(self)) {
        g_scan_enabled = NO;
        g_scan_started = NO;
        watchdog_stop();
        if (orig_stop_proximity9) orig_stop_proximity9(self, _cmd);
        return;
    }
    SEL stopSel = sel_registerName("stopConnectionlessAWDLServiceScanning");
    if (proximity && [proximity respondsToSelector:stopSel]) {
        ((void (*)(id, SEL))objc_msgSend)(proximity, stopSel);
    }
}

static void (*orig_stop_proximity10)(id, SEL);
static void hook_stop_proximity10(id self, SEL _cmd) {
    Ivar iv = class_getInstanceVariable([self class], "_proximity");
    id proximity = iv ? object_getIvar(self, iv) : nil;
    if (server_is_screen_off(self)) {
        g_scan_enabled = NO;
        g_scan_started = NO;
        watchdog_stop();
        if (orig_stop_proximity10) orig_stop_proximity10(self, _cmd);
        return;
    }
    SEL stopSel = sel_registerName("stopConnectionlessAWDLServiceScanning");
    if (proximity && [proximity respondsToSelector:stopSel]) {
        ((void (*)(id, SEL))objc_msgSend)(proximity, stopSel);
    }
}

/* Pre-generate the same kind of self-signed identity CFHTTPServer would
 * produce (O=Apple Inc., CN=Root CA, RSA-1024, SHA-1, 1 year).  Normally the
 * old server creates this lazily during the first TLS handshake; that ~0.8s
 * keygen on iOS 9 can make a modern client abort the handshake and then cache
 * the failed peer for a long time.  Supplying the identity before advertising
 * makes the first handshake fast. */
typedef SecCertificateRef (*SDGenerateSelfSignedCertFn)(CFArrayRef, CFDictionaryRef, SecKeyRef, SecKeyRef);
typedef SecIdentityRef (*SDIdentityCreateFn)(CFAllocatorRef, SecCertificateRef, SecKeyRef);

static SecIdentityRef create_self_signed_identity(void) {
    static SecIdentityRef identity = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SDGenerateSelfSignedCertFn gen = (SDGenerateSelfSignedCertFn)dlsym(RTLD_DEFAULT, "SecGenerateSelfSignedCertificate");
        SDIdentityCreateFn mkid = (SDIdentityCreateFn)dlsym(RTLD_DEFAULT, "SecIdentityCreate");
        if (!gen || !mkid) return;
        NSDictionary *attrs = @{
            (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeRSA,
            (__bridge id)kSecAttrKeySizeInBits: @1024,
            (__bridge id)kSecAttrIsPermanent: @NO,
        };
        SecKeyRef pub = NULL, priv = NULL;
        if (SecKeyGeneratePair((__bridge CFDictionaryRef)attrs, &pub, &priv) != errSecSuccess || !pub || !priv) {
            if (pub) CFRelease(pub);
            if (priv) CFRelease(priv);
            return;
        }
        NSArray *subject = @[
            @[@[@"2.5.4.10", @"Apple Inc."]],
            @[@[@"2.5.4.3", @"Root CA"]],
        ];
        NSDictionary *params = @{};
        SecCertificateRef cert = gen((__bridge CFArrayRef)subject, (__bridge CFDictionaryRef)params, pub, priv);
        if (cert) {
            SecIdentityRef ident = mkid(kCFAllocatorDefault, cert, priv);
            CFRelease(cert);
            identity = ident;
        }
        CFRelease(pub);
        CFRelease(priv);
    });
    return identity;
}

static void inject_identity(id server) {
    if (!server) return;
    Ivar iv = class_getInstanceVariable([server class], "_identity");
    if (!iv) return;
    void **slot = (void **)((char *)(__bridge void *)server + ivar_getOffset(iv));
    if (*slot) return;
    SecIdentityRef ident = create_self_signed_identity();
    if (!ident) return;
    CFRetain(ident);
    *slot = (void *)ident;
}

static void (*orig_start_http9)(id, SEL, unsigned short);
static void hook_start_http9(id self, SEL _cmd, unsigned short port) {
    inject_identity(self);
    if (orig_start_http9) orig_start_http9(self, _cmd, port);
}

static void (*orig_start_http10)(id, SEL, unsigned short);
static void hook_start_http10(id self, SEL _cmd, unsigned short port) {
    inject_identity(self);
    if (orig_start_http10) orig_start_http10(self, _cmd, port);
}

/* Keep the system hostname untouched (iPhone/SE) while giving AirDrop's
 * Bonjour SRV target a unique per-device alias derived from the AirDrop
 * service instance name (the AirDrop/Wormhole ID).  mDNSResponder
 * automatically publishes the AWDL link-local AAAA record for the explicit
 * host passed to DNSServiceRegister. */
typedef DNSServiceErrorType (*DNSServiceRegisterFn)(
    DNSServiceRef *, DNSServiceFlags, uint32_t, const char *, const char *,
    const char *, const char *, uint16_t, uint16_t, const void *,
    DNSServiceRegisterReply, void *);
static DNSServiceRegisterFn orig_dnsservice_register;
static DNSServiceErrorType hook_dnsservice_register(
    DNSServiceRef *sdRef, DNSServiceFlags flags, uint32_t interfaceIndex,
    const char *name, const char *regtype, const char *domain, const char *host,
    uint16_t port, uint16_t txtLen, const void *txtRecord,
    DNSServiceRegisterReply callBack, void *context) {
    const char *aliasHost = host;
    char alias[128];
    if (regtype && strncasecmp(regtype, "_airdrop._tcp", 13) == 0) {
        if (!host || !*host || strcasecmp(host, "iPhone.local.") == 0 ||
            strncasecmp(host, "airdrop-", 8) == 0) {
            const char *id = (name && *name) ? name : "device";
            snprintf(alias, sizeof(alias), "airdrop-%.40s.local.", id);
            aliasHost = alias;
        }
    }
    return orig_dnsservice_register(sdRef, flags, interfaceIndex, name, regtype,
                                    domain, aliasHost, port, txtLen, txtRecord,
                                    callBack, context);
}


/* Low-level WPAWDL events come from the wirelessproxd XPC daemon, not from
 * optional server delegate callbacks.  Hook them directly so a silent scan
 * stop still produces an immediate event. */
static void retry_wpawdl_scan(id wpawdl, int attempts);

static void (*orig_scanner_state_changed)(id, SEL, int64_t);
static void hook_scanner_state_changed(id self, SEL _cmd, int64_t state) {
    if (orig_scanner_state_changed) orig_scanner_state_changed(self, _cmd, state);
}

static void (*orig_wpawdl_update_state)(id, SEL, int64_t);
static void hook_wpawdl_update_state(id self, SEL _cmd, int64_t state) {
    if (orig_wpawdl_update_state) orig_wpawdl_update_state(self, _cmd, state);
    if (state == 3) {
        if (g_scan_enabled && !screen_is_off_or_locked() && !g_scan_started) {
            g_scan_started = YES;
            SEL scanSel = sel_registerName("startConnectionlessAWDLServiceScanning");
            if ([self respondsToSelector:scanSel]) {
                ((void (*)(id, SEL))objc_msgSend)(self, scanSel);
            }
        }
    } else {
        g_scan_started = NO;
    }
}

static void (*orig_wpawdl_state)(id, SEL, int64_t);
static void hook_wpawdl_state(id self, SEL _cmd, int64_t state) {
    if (orig_wpawdl_state) orig_wpawdl_state(self, _cmd, state);
}

static void (*orig_scanning_started)(id, SEL, uint8_t);
static void hook_scanning_started(id self, SEL _cmd, uint8_t type) {
    if (orig_scanning_started) orig_scanning_started(self, _cmd, type);
    g_scan_started = YES;
}
static void (*orig_scanning_stopped)(id, SEL, uint8_t);
static void hook_scanning_stopped(id self, SEL _cmd, uint8_t type) {
    if (orig_scanning_stopped) orig_scanning_stopped(self, _cmd, type);
    g_scan_started = NO;
    if (!g_scan_enabled || screen_is_off_or_locked()) return;
    retry_wpawdl_scan(self, 8);
}
static void (*orig_scanning_failed)(id, SEL, id, uint8_t);
static void hook_scanning_failed(id self, SEL _cmd, id error, uint8_t type) {
    if (orig_scanning_failed) orig_scanning_failed(self, _cmd, error, type);
    g_scan_started = NO;
    if (!g_scan_enabled || screen_is_off_or_locked()) return;
    retry_wpawdl_scan(self, 8);
}
static void retry_wpawdl_scan(id wpawdl, int attempts) {
    if (!g_scan_enabled || g_scan_started || attempts <= 0 || screen_is_off_or_locked()) return;
    SEL scanSel = sel_registerName("startConnectionlessAWDLServiceScanning");
    if (wpawdl && [wpawdl respondsToSelector:scanSel]) {
        ((void (*)(id, SEL))objc_msgSend)(wpawdl, scanSel);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        retry_wpawdl_scan(wpawdl, attempts - 1);
    });
}

static void callback_awdl_started_scanning(id self, SEL _cmd, id arg) {
    g_scan_started = YES;
}
static void callback_awdl_stopped_scanning(id self, SEL _cmd, id arg) {
    Ivar iv = class_getInstanceVariable([self class], "_proximity");
    id proximity = iv ? object_getIvar(self, iv) : nil;
    if (!proximity) return;
    g_scan_started = NO;
    if (!g_scan_enabled || screen_is_off_or_locked()) return;
    retry_scan_until_started(self, 8);
}
static void callback_awdl_started_advertising(id self, SEL _cmd, id arg) {}
static void callback_awdl_stopped_advertising(id self, SEL _cmd, id arg) {}

static void add_optional_wpawdl_callbacks(Class cls) {
    if (!cls) return;
    class_addMethod(cls, sel_registerName("awdlStartedScanning:"), (IMP)callback_awdl_started_scanning, "v@:@");
    class_addMethod(cls, sel_registerName("awdlStoppedScanning:"), (IMP)callback_awdl_stopped_scanning, "v@:@");
    class_addMethod(cls, sel_registerName("awdlStartedAdvertising:"), (IMP)callback_awdl_started_advertising, "v@:@");
    class_addMethod(cls, sel_registerName("awdlStoppedAdvertising:"), (IMP)callback_awdl_stopped_advertising, "v@:@");
}

static void hook_method(const char *clsname, const char *selname, IMP replacement, IMP *original) {
    Class cls = objc_getClass(clsname);
    if (!cls) return;
    SEL sel = sel_registerName(selname);
    if (!class_getInstanceMethod(cls, sel)) return;
    MSHookMessageEx(cls, sel, replacement, original);
}

__attribute__((constructor)) static void airdrop_legacy_init(void) {
    dlopen("/System/Library/PrivateFrameworks/WirelessProximity.framework/WirelessProximity", RTLD_LAZY);
    hook_method("WPClient", "scannerStateDidChange:", (IMP)hook_scanner_state_changed, (IMP *)&orig_scanner_state_changed);
    hook_method("WPAWDL", "stateDidChange:", (IMP)hook_wpawdl_state, (IMP *)&orig_wpawdl_state);
    hook_method("WPAWDL", "updateState:", (IMP)hook_wpawdl_update_state, (IMP *)&orig_wpawdl_update_state);
    hook_method("WPAWDL", "scanningStartedOfType:", (IMP)hook_scanning_started, (IMP *)&orig_scanning_started);
    hook_method("WPAWDL", "scanningStoppedOfType:", (IMP)hook_scanning_stopped, (IMP *)&orig_scanning_stopped);
    hook_method("WPAWDL", "scanningFailedToStart:ofType:", (IMP)hook_scanning_failed, (IMP *)&orig_scanning_failed);
    add_optional_wpawdl_callbacks(objc_getClass("SDWormholeServer"));
    add_optional_wpawdl_callbacks(objc_getClass("SDAirDropServer"));
    add_optional_wpawdl_callbacks(objc_getClass("SDBonjourBrowser"));
    hook_method("SDStatusMonitor", "copyMyAppleIDSecIdentity", (IMP)hook_copy9, (IMP *)&orig_copy9);
    hook_method("SDStatusMonitor", "_copyMyAppleIDSecIdentity", (IMP)hook_copy10, (IMP *)&orig_copy10);
    hook_method("SDWormholeClient", "receiverIsTrusted:", (IMP)hook_receiver9, (IMP *)&orig_receiver9);
    hook_method("SDWormholeConnection", "senderIsTrusted:", (IMP)hook_sender9, (IMP *)&orig_sender9);
    hook_method("SDAirDropClient", "receiverIsTrusted:", (IMP)hook_receiver10, (IMP *)&orig_receiver10);
    hook_method("SDAirDropConnection", "senderIsTrusted:", (IMP)hook_sender10, (IMP *)&orig_sender10);
    hook_method("SDWormholeServer", "awdlTimeoutFired:", (IMP)hook_awdl_timeout9, (IMP *)&orig_awdl_timeout9);
    hook_method("SDAirDropServer", "awdlTimeoutFired:", (IMP)hook_awdl_timeout10, (IMP *)&orig_awdl_timeout10);
    hook_method("SDWormholeServer", "didReceiveError:", (IMP)hook_did_receive_error9, (IMP *)&orig_did_receive_error9);
    hook_method("SDAirDropServer", "didReceiveError:", (IMP)hook_did_receive_error10, (IMP *)&orig_did_receive_error10);
    hook_method("SDWormholeServer", "startProximityScanner", (IMP)hook_start_proximity9, (IMP *)&orig_start_proximity9);
    hook_method("SDAirDropServer", "startProximityScanner", (IMP)hook_start_proximity10, (IMP *)&orig_start_proximity10);
    hook_method("SDWormholeServer", "awdlDidUpdateState:", (IMP)hook_awdl_state9, (IMP *)&orig_awdl_state9);
    hook_method("SDAirDropServer", "awdlDidUpdateState:", (IMP)hook_awdl_state10, (IMP *)&orig_awdl_state10);
    hook_method("SDWormholeServer", "stopScanningAndStartServer", (IMP)hook_stop_scan_start9, (IMP *)&orig_stop_scan_start9);
    hook_method("SDAirDropServer", "stopScanningAndStartServer", (IMP)hook_stop_scan_start10, (IMP *)&orig_stop_scan_start10);
    hook_method("SDWormholeServer", "stopProximityScanner", (IMP)hook_stop_proximity9, (IMP *)&orig_stop_proximity9);
    hook_method("SDAirDropServer", "stopProximityScanner", (IMP)hook_stop_proximity10, (IMP *)&orig_stop_proximity10);
    hook_method("SDWormholeServer", "startHTTPServer:", (IMP)hook_start_http9, (IMP *)&orig_start_http9);
    hook_method("SDAirDropServer", "startHTTPServer:", (IMP)hook_start_http10, (IMP *)&orig_start_http10);
    void *registerFn = dlsym(RTLD_DEFAULT, "DNSServiceRegister");
    if (registerFn) {
        MSHookFunction(registerFn, (void *)hook_dnsservice_register, (void **)&orig_dnsservice_register);
    }
    MSHookFunction((void *)SecTrustEvaluate, (void *)hook_eval, (void **)&orig_eval);
}
