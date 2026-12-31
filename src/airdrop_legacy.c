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

/* Battery-conscious AWDL keepalive: the 2-second scan refresh only runs while
 * AirDrop is enabled and the screen is on.  It is cancelled on AirDrop off
 * and on screen lock; WPAWDL is released on lock so standby power returns to
 * stock.  The BLE-sentinel experiment (1.2.0/1.2.1) was removed because new
 * iPhones do not reliably trigger the legacy BTLE discovery callback; once
 * the window expired, iOS 10 disappeared from modern AirDrop. */
static dispatch_queue_t g_keepalive_queue;
static dispatch_source_t g_keepalive_timer;

static BOOL screen_is_off_or_locked(void);
static void keepalive_stop(void);

static void keepalive_start(id proximity) {
    SEL scanSel = sel_registerName("startConnectionlessAWDLServiceScanning");
    if (!proximity || ![proximity respondsToSelector:scanSel]) return;
    if (screen_is_off_or_locked()) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_keepalive_queue = dispatch_queue_create("airdrop.legacy.awdl", DISPATCH_QUEUE_SERIAL);
    });
    __weak id weakProximity = proximity;
    dispatch_async(g_keepalive_queue, ^{
        if (g_keepalive_timer) {
            dispatch_source_cancel(g_keepalive_timer);
            g_keepalive_timer = nil;
        }
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, g_keepalive_queue);
        /* The legacy WPAWDL scan goes dormant within a few seconds unless
         * refreshed; 5s was too slow, so keep the proven 2s refresh while
         * AirDrop is enabled and the screen is on. */
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                                  2 * NSEC_PER_SEC, 500 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(timer, ^{
            id p = weakProximity;
            /* Do not cancel the timer on a transient blank/lock state; the
             * server stop hook cancels it when AirDrop is actually torn down.
             * Keeping it alive lets scanning resume automatically if the
             * display comes back while the server stayed active. */
            if (screen_is_off_or_locked()) return;
            if (p && [p respondsToSelector:scanSel]) {
                ((void (*)(id, SEL))objc_msgSend)(p, scanSel);
            }
        });
        g_keepalive_timer = timer;
        dispatch_resume(timer);
    });
}

static void keepalive_stop(void) {
    if (!g_keepalive_queue) return;
    dispatch_async(g_keepalive_queue, ^{
        if (g_keepalive_timer) {
            dispatch_source_cancel(g_keepalive_timer);
            g_keepalive_timer = nil;
        }
    });
}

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

static void (*orig_start_proximity9)(id, SEL);
static void hook_start_proximity9(id self, SEL _cmd) {
    if (orig_start_proximity9) orig_start_proximity9(self, _cmd);
    if (screen_is_off_or_locked()) return;
    Ivar iv = class_getInstanceVariable([self class], "_proximity");
    id proximity = iv ? object_getIvar(self, iv) : nil;
    SEL scanSel = sel_registerName("startConnectionlessAWDLServiceScanning");
    if (proximity && [proximity respondsToSelector:scanSel]) {
        ((void (*)(id, SEL))objc_msgSend)(proximity, scanSel);
        keepalive_start(proximity);
    }
    SEL sel = sel_registerName("startServer");
    if ([self respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(self, sel);
    }
}

static void (*orig_start_proximity10)(id, SEL);
static void hook_start_proximity10(id self, SEL _cmd) {
    if (orig_start_proximity10) orig_start_proximity10(self, _cmd);
    if (screen_is_off_or_locked()) return;
    Ivar iv = class_getInstanceVariable([self class], "_proximity");
    id proximity = iv ? object_getIvar(self, iv) : nil;
    SEL scanSel = sel_registerName("startConnectionlessAWDLServiceScanning");
    if (proximity && [proximity respondsToSelector:scanSel]) {
        ((void (*)(id, SEL))objc_msgSend)(proximity, scanSel);
        keepalive_start(proximity);
    }
    SEL sel = sel_registerName("startServer");
    if ([self respondsToSelector:sel]) {
        ((void (*)(id, SEL))objc_msgSend)(self, sel);
    }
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
    keepalive_stop();
    Ivar iv = class_getInstanceVariable([self class], "_proximity");
    id proximity = iv ? object_getIvar(self, iv) : nil;
    if (server_is_screen_off(self)) {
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
    keepalive_stop();
    Ivar iv = class_getInstanceVariable([self class], "_proximity");
    id proximity = iv ? object_getIvar(self, iv) : nil;
    if (server_is_screen_off(self)) {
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


static void hook_method(const char *clsname, const char *selname, IMP replacement, IMP *original) {
    Class cls = objc_getClass(clsname);
    if (!cls) return;
    SEL sel = sel_registerName(selname);
    if (!class_getInstanceMethod(cls, sel)) return;
    MSHookMessageEx(cls, sel, replacement, original);
}

__attribute__((constructor)) static void airdrop_legacy_init(void) {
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
