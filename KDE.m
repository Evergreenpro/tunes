#import <UIKit/UIKit.h>
#import <Security/Security.h>
#import <Security/SecureTransport.h>
#import <CommonCrypto/CommonDigest.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/utsname.h>
#import "KDE.h"
#define D [NSUserDefaults standardUserDefaults]

@interface KDELink : NSObject
@property int fd; @property BOOL dead, waiting, incoming; @property long long stamp;
@property NSString *ident, *name, *code; @property NSData *cert; @property NSMutableArray *out;
@end
@implementation KDELink
@end

static NSDictionary *(^StateBlock)(void);
static void (^CommandBlock)(NSString *, double);
static NSData *(^CoverBlock)(void);
static SecIdentityRef Identity(void);
static OSStatus Read(SSLConnectionRef c, void *data, size_t *len);
static OSStatus Write(SSLConnectionRef c, const void *data, size_t *len);
static BOOL Wait(int fd, BOOL write, int ms);
static int Server = -1;
static NSString *Status = @"Off";
static NSTimer *Beacon;
static NSMutableArray *Links;
static dispatch_queue_t Q(void) { static dispatch_queue_t q; static dispatch_once_t once; dispatch_once(&once, ^{ q = dispatch_queue_create("kde", NULL); Links = [NSMutableArray array]; }); return q; }
static void Changed(void) { dispatch_async(dispatch_get_main_queue(), ^{ [[NSNotificationCenter defaultCenter] postNotificationName:@"kde" object:nil]; }); }

// ---- certificate: a small self-signed X.509 written by hand, as iOS has no call for it
static NSData *DER(uint8_t tag, NSArray *parts) {
  NSMutableData *body = [NSMutableData data]; for (NSData *p in parts) [body appendData:p];
  NSMutableData *o = [NSMutableData dataWithBytes:&tag length:1];
  NSUInteger n = body.length; uint8_t len[3];
  if (n < 128) { len[0] = n; [o appendBytes:len length:1]; }
  else if (n < 256) { len[0] = 0x81; len[1] = n; [o appendBytes:len length:2]; }
  else { len[0] = 0x82; len[1] = n >> 8; len[2] = n & 255; [o appendBytes:len length:3]; }
  [o appendData:body]; return o;
}
static NSData *Raw(const char *b, NSUInteger n) { return [NSData dataWithBytes:b length:n]; }
static NSData *RDN(uint8_t which, NSString *v) {
  char oid[5] = {0x06, 0x03, 0x55, 0x04, (char)which};
  return DER(0x31, @[DER(0x30, @[Raw(oid, 5), DER(0x0c, @[[v dataUsingEncoding:NSUTF8StringEncoding]])])]);
}
static NSString *DeviceID(void) {
  NSString *i = [D stringForKey:@"kdeid"];
  if (!i) { i = [[[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""] lowercaseString]; [D setObject:i forKey:@"kdeid"]; [D synchronize]; }
  return i;
}
static SecIdentityRef FindIdentity(NSData *cert) {
  CFTypeRef all = NULL;
  SecItemCopyMatching((__bridge CFDictionaryRef)@{(__bridge id)kSecClass: (__bridge id)kSecClassIdentity, (__bridge id)kSecReturnRef: @YES, (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll}, &all);
  SecIdentityRef found = NULL;
  for (id item in (__bridge NSArray *)all) {
    SecCertificateRef c = NULL; SecIdentityCopyCertificate((__bridge SecIdentityRef)item, &c);
    if (c && [CFBridgingRelease(SecCertificateCopyData(c)) isEqual:cert]) found = (SecIdentityRef)CFRetain((__bridge CFTypeRef)item);
    if (c) CFRelease(c);
  }
  if (all) CFRelease(all);
  return found;
}
static SecIdentityRef MakeIdentity(void) {
  static SecIdentityRef id_; if (id_) return id_;
  NSData *saved = [D dataForKey:@"kdecert"];
  if (saved && (id_ = FindIdentity(saved))) return id_;
  // remove leftovers from an earlier try, or the keychain calls the new one a duplicate
  for (id cls in @[(__bridge id)kSecClassCertificate, (__bridge id)kSecClassKey]) SecItemDelete((__bridge CFDictionaryRef)@{(__bridge id)kSecClass: cls});
  SecKeyRef pub = NULL, priv = NULL;
  NSDictionary *params = @{(__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeRSA, (__bridge id)kSecAttrKeySizeInBits: @2048,
    (__bridge id)kSecPrivateKeyAttrs: @{(__bridge id)kSecAttrIsPermanent: @YES, (__bridge id)kSecAttrApplicationTag: [@"openmusic.kde" dataUsingEncoding:NSUTF8StringEncoding], (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlock}};
  OSStatus e = SecKeyGeneratePair((__bridge CFDictionaryRef)params, &pub, &priv);
  if (e) { Status = [NSString stringWithFormat:@"Could not make a key (%d)", (int)e]; return NULL; }
  NSData *key = CFBridgingRelease(SecKeyCopyExternalRepresentation(pub, NULL));
  NSData *alg = DER(0x30, @[Raw("\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x0b\x05\x00", 13)]);
  NSData *name = DER(0x30, @[RDN(0x0a, @"KDE"), RDN(0x0b, @"KDE Connect"), RDN(0x03, DeviceID())]);
  NSData *spki = DER(0x30, @[DER(0x30, @[Raw("\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x01\x05\x00", 13)]), DER(0x03, @[Raw("\x00", 1), key])]);
  NSData *tbs = DER(0x30, @[Raw("\xa0\x03\x02\x01\x02\x02\x01\x01", 8), alg, name,
    DER(0x30, @[DER(0x17, @[Raw("200101000000Z", 13)]), DER(0x17, @[Raw("370101000000Z", 13)])]), name, spki]);
  uint8_t hash[32], sig[512]; size_t n = sizeof(sig);
  CC_SHA256(tbs.bytes, (CC_LONG)tbs.length, hash);
  e = SecKeyRawSign(priv, kSecPaddingPKCS1SHA256, hash, 32, sig, &n);
  if (e) { Status = [NSString stringWithFormat:@"Could not sign (%d)", (int)e]; return NULL; }
  NSData *cert = DER(0x30, @[tbs, alg, DER(0x03, @[Raw("\x00", 1), [NSData dataWithBytes:sig length:n]])]);
  SecCertificateRef c = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)cert);
  if (!c) { Status = @"Certificate was rejected"; return NULL; }
  e = SecItemAdd((__bridge CFDictionaryRef)@{(__bridge id)kSecClass: (__bridge id)kSecClassCertificate, (__bridge id)kSecValueRef: (__bridge id)c, (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlock}, NULL);
  CFRelease(c); CFRelease(pub); CFRelease(priv);
  [D setObject:cert forKey:@"kdecert"]; [D synchronize];
  id_ = FindIdentity(cert);
  if (!id_) Status = [NSString stringWithFormat:@"Keychain refused the certificate (%d)", (int)e];
  return id_;
}
// One at a time: two connections must not both create it.
static SecIdentityRef Identity(void) {
  static dispatch_queue_t q; static dispatch_once_t once; dispatch_once(&once, ^{ q = dispatch_queue_create("kde.id", NULL); });
  __block SecIdentityRef i; dispatch_sync(q, ^{ i = MakeIdentity(); }); return i;
}
// The public key block (SubjectPublicKeyInfo) inside a certificate.
static NSData *SPKI(NSData *cert) {
  const uint8_t *p = cert.bytes, *end = p + cert.length;
  for (int step = 0; p < end - 4; step++) {
    const uint8_t *start = p; p++; size_t n = *p++;
    if (n & 128) { int k = n & 127; n = 0; while (k-- && p < end) n = n << 8 | *p++; }
    if (n > (size_t)(end - p)) return nil;
    if (step < 2) continue;                       // step into Certificate, then TBSCertificate
    if (step == 2 && *start == 0xa0) { p += n; step--; continue; } // optional version
    if (step == 7) return [NSData dataWithBytes:start length:p + n - start];
    p += n;                                       // serial, algorithm, issuer, validity, subject
  }
  return nil;
}
static NSString *Code(NSData *theirs, long long stamp) {
  NSData *a = SPKI([D dataForKey:@"kdecert"]), *b = SPKI(theirs);
  if (!a || !b) return @"????????";
  int c = memcmp(a.bytes, b.bytes, MIN(a.length, b.length));
  BOOL aFirst = c > 0 || (c == 0 && a.length > b.length);
  NSMutableData *m = [(aFirst ? a : b) mutableCopy]; [m appendData:aFirst ? b : a];
  [m appendData:[[NSString stringWithFormat:@"%lld", stamp] dataUsingEncoding:NSUTF8StringEncoding]];
  uint8_t h[32]; CC_SHA256(m.bytes, (CC_LONG)m.length, h);
  return [NSString stringWithFormat:@"%02X%02X%02X%02X", h[0], h[1], h[2], h[3]];
}

// ---- packets
static NSData *Packet(NSString *type, NSDictionary *body) {
  NSMutableData *d = [[NSJSONSerialization dataWithJSONObject:@{@"id": @((long long)([NSDate date].timeIntervalSince1970*1000)), @"type": type, @"body": body} options:0 error:nil] mutableCopy];
  [d appendBytes:"\n" length:1]; return d;
}
static NSString *DeviceName(void) {
  struct utsname u; uname(&u); NSString *hw = @(u.machine), *model = [UIDevice currentDevice].model;
  NSDictionary *names = @{@"iPhone4,1": @"iPhone 4S", @"iPhone5,1": @"iPhone 5", @"iPhone5,2": @"iPhone 5", @"iPhone5,3": @"iPhone 5c", @"iPhone5,4": @"iPhone 5c"};
  return [NSString stringWithFormat:@"%@ OpenMusic", names[hw] ?: model];
}
static NSData *IdentityPacket(int port) {
  NSMutableDictionary *b = [@{@"deviceId": DeviceID(), @"deviceName": DeviceName(), @"deviceType": @"phone", @"protocolVersion": @8,
    @"incomingCapabilities": @[@"kdeconnect.mpris.request"], @"outgoingCapabilities": @[@"kdeconnect.mpris"]} mutableCopy];
  if (port) b[@"tcpPort"] = @(port);
  return Packet(@"kdeconnect.identity", b);
}
static void Send(KDELink *l, NSData *d) { dispatch_sync(Q(), ^{ [l.out addObject:d]; }); }
static BOOL Paired(NSString *i) { return [D dictionaryForKey:@"kdepaired"][i] != nil; }
static void Trust(KDELink *l, BOOL yes) {
  NSMutableDictionary *m = [[D dictionaryForKey:@"kdepaired"] ?: @{} mutableCopy];
  if (yes) m[l.ident] = l.cert; else [m removeObjectForKey:l.ident];
  [D setObject:m forKey:@"kdepaired"]; [D synchronize];
  l.waiting = l.incoming = NO; l.code = nil; Changed();
}
// The cover goes over its own short TLS connection: we listen, the computer fetches.
static void SendCover(KDELink *l, NSString *url, NSData *img) {
  int s = socket(AF_INET, SOCK_STREAM, 0), yes = 1, port; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
  struct sockaddr_in a = {0}; a.sin_len = sizeof(a); a.sin_family = AF_INET;
  for (port = 1739; port <= 1764; port++) { a.sin_port = htons(port); if (!bind(s, (struct sockaddr *)&a, sizeof(a))) break; }
  if (port > 1764 || listen(s, 1)) { close(s); return; }
  NSMutableData *p = [[NSJSONSerialization dataWithJSONObject:@{@"id": @((long long)([NSDate date].timeIntervalSince1970*1000)), @"type": @"kdeconnect.mpris",
    @"body": @{@"player": @"OpenMusic", @"transferringAlbumArt": @YES, @"albumArtUrl": url}, @"payloadSize": @(img.length), @"payloadTransferInfo": @{@"port": @(port)}} options:0 error:nil] mutableCopy];
  [p appendBytes:"\n" length:1]; Send(l, p);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    int c = Wait(s, NO, 10000) ? accept(s, NULL, NULL) : -1; close(s);
    SecIdentityRef me = Identity();
    if (c < 0 || !me) { if (c >= 0) close(c); return; }
    int one = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one)); fcntl(c, F_SETFL, O_NONBLOCK);
    SSLContextRef ssl = SSLCreateContext(NULL, kSSLServerSide, kSSLStreamType);
    SSLSetIOFuncs(ssl, Read, Write); SSLSetConnection(ssl, (SSLConnectionRef)(intptr_t)c);
    SSLSetProtocolVersionMin(ssl, kTLSProtocol12); SSLSetCertificate(ssl, (__bridge CFArrayRef)@[(__bridge id)me]);
    SSLSetClientSideAuthenticate(ssl, kAlwaysAuthenticate); SSLSetSessionOption(ssl, kSSLSessionOptionBreakOnClientAuth, true);
    OSStatus e; int tries = 0; BOOL trusted = NO;
    do {
      e = SSLHandshake(ssl);
      if (e == errSSLWouldBlock) Wait(c, NO, 200);
      if (e == errSSLPeerAuthCompleted) {
        SecTrustRef tr = NULL; SSLCopyPeerTrust(ssl, &tr);
        if (tr && SecTrustGetCertificateCount(tr)) trusted = [CFBridgingRelease(SecCertificateCopyData(SecTrustGetCertificateAtIndex(tr, 0))) isEqual:l.cert];
        if (tr) CFRelease(tr);
        if (!trusted) break; // only the paired computer gets the picture
      }
    } while ((e == errSSLWouldBlock || e == errSSLPeerAuthCompleted) && ++tries < 100);
    size_t done = 0, all = 0;
    while (!e && trusted && all < img.length) { if (SSLWrite(ssl, (const char *)img.bytes + all, img.length - all, &done) || !done) break; all += done; }
    SSLClose(ssl); CFRelease(ssl); close(c);
  });
}
static void SendState(KDELink *l) {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSDictionary *s = StateBlock ? StateBlock() : nil;
    if (s && Paired(l.ident)) Send(l, Packet(@"kdeconnect.mpris", s));
  });
}
static void Incoming(KDELink *l, NSDictionary *p) {
  NSString *type = p[@"type"]; NSDictionary *b = p[@"body"];
  if (![type isKindOfClass:[NSString class]] || ![b isKindOfClass:[NSDictionary class]]) return;
  if ([type isEqual:@"kdeconnect.pair"]) {
    if (![b[@"pair"] boolValue]) { Trust(l, NO); return; }
    if (l.waiting) { Trust(l, YES); SendState(l); }
    else if (Paired(l.ident)) Send(l, Packet(type, @{@"pair": @YES}));
    else { l.incoming = YES; l.code = Code(l.cert, [b[@"timestamp"] longLongValue]); Changed(); }
    return;
  }
  if (!Paired(l.ident) || ![type isEqual:@"kdeconnect.mpris.request"]) return; // nothing works before pairing
  if ([b[@"requestPlayerList"] boolValue]) Send(l, Packet(@"kdeconnect.mpris", @{@"playerList": @[@"OpenMusic"], @"supportAlbumArtPayload": @YES}));
  NSString *wanted = [b[@"albumArtUrl"] isKindOfClass:[NSString class]] ? b[@"albumArtUrl"] : nil;
  if (wanted) { dispatch_async(dispatch_get_main_queue(), ^{ NSData *img = CoverBlock ? CoverBlock() : nil; if (img && [StateBlock()[@"albumArtUrl"] isEqual:wanted]) SendCover(l, wanted, img); }); return; }
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!CommandBlock) return;
    if ([b[@"action"] isKindOfClass:[NSString class]]) CommandBlock(b[@"action"], 0);
    if (b[@"SetPosition"]) CommandBlock(@"SetPosition", [b[@"SetPosition"] doubleValue] / 1000);
    if (b[@"setVolume"]) CommandBlock(@"Volume", [b[@"setVolume"] doubleValue] / 100);
    if (b[@"Seek"]) CommandBlock(@"Seek", [b[@"Seek"] doubleValue] / 1000000);
    SendState(l);
  });
}

// ---- transport
static BOOL Wait(int fd, BOOL write, int ms) {
  fd_set s; FD_ZERO(&s); FD_SET(fd, &s); struct timeval t = {ms / 1000, (ms % 1000) * 1000};
  return select(fd + 1, write ? NULL : &s, write ? &s : NULL, NULL, &t) > 0;
}
static OSStatus Read(SSLConnectionRef c, void *data, size_t *len) {
  int fd = (int)(intptr_t)c; size_t want = *len, got = 0;
  while (got < want) {
    ssize_t n = recv(fd, (char *)data + got, want - got, 0);
    if (n > 0) got += n;
    else { *len = got; return n == 0 ? errSSLClosedGraceful : errno == EAGAIN ? errSSLWouldBlock : errSSLClosedAbort; }
  }
  return noErr;
}
static OSStatus Write(SSLConnectionRef c, const void *data, size_t *len) {
  int fd = (int)(intptr_t)c; size_t want = *len, done = 0;
  while (done < want) {
    ssize_t n = send(fd, (const char *)data + done, want - done, 0);
    if (n > 0) done += n; else if (errno != EAGAIN || !Wait(fd, YES, 5000)) { *len = done; return errSSLClosedAbort; }
  }
  return noErr;
}
static void Serve(int fd) {
  // 1. the PC says who it is, in plain text
  NSMutableData *line = [NSMutableData data]; char ch;
  while (line.length < 8192 && Wait(fd, NO, 5000) && recv(fd, &ch, 1, 0) == 1 && ch != '\n') [line appendBytes:&ch length:1];
  NSDictionary *hello = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil][@"body"];
  SecIdentityRef me = Identity();
  if (![hello[@"deviceId"] isKindOfClass:[NSString class]] || !me) { close(fd); return; }
  KDELink *l = [KDELink new]; l.fd = fd; l.ident = hello[@"deviceId"]; l.name = [hello[@"deviceName"] description] ?: @"Computer"; l.out = [NSMutableArray array];
  // 2. TLS: the side that accepted the connection is the TLS client
  fcntl(fd, F_SETFL, O_NONBLOCK);
  SSLContextRef ssl = SSLCreateContext(NULL, kSSLClientSide, kSSLStreamType);
  SSLSetIOFuncs(ssl, Read, Write); SSLSetConnection(ssl, (SSLConnectionRef)(intptr_t)fd);
  SSLSetProtocolVersionMin(ssl, kTLSProtocol12);
  SSLSetCertificate(ssl, (__bridge CFArrayRef)@[(__bridge id)me]);
  SSLSetSessionOption(ssl, kSSLSessionOptionBreakOnServerAuth, true);
  OSStatus e; int tries = 0;
  do {
    e = SSLHandshake(ssl);
    if (e == errSSLWouldBlock) Wait(fd, NO, 200);
    if (e == errSSLPeerAuthCompleted) {
      SecTrustRef trust = NULL; SSLCopyPeerTrust(ssl, &trust);
      if (trust && SecTrustGetCertificateCount(trust)) l.cert = CFBridgingRelease(SecCertificateCopyData(SecTrustGetCertificateAtIndex(trust, 0)));
      if (trust) CFRelease(trust);
    }
  } while ((e == errSSLWouldBlock || e == errSSLPeerAuthCompleted) && ++tries < 100);
  NSData *pinned = [D dictionaryForKey:@"kdepaired"][l.ident];
  if (e || !l.cert || (pinned && ![pinned isEqual:l.cert])) {
    Status = e ? [NSString stringWithFormat:@"Secure connection failed (%d)", (int)e] : @"A paired device showed a different certificate";
    Changed();
  } else {
    dispatch_sync(Q(), ^{ for (KDELink *o in Links) if ([o.ident isEqual:l.ident]) o.dead = YES; [Links addObject:l]; });
    Send(l, IdentityPacket(0)); // protocol 8 repeats identity inside TLS
    Changed();
    NSMutableData *in = [NSMutableData data];
    while (!l.dead && Server >= 0) @autoreleasepool {
      __block NSArray *queue;
      dispatch_sync(Q(), ^{ queue = [l.out copy]; [l.out removeAllObjects]; });
      for (NSData *d in queue) { size_t done = 0, all = 0; while (all < d.length) { if (SSLWrite(ssl, (const char *)d.bytes + all, d.length - all, &done) || !done) { l.dead = YES; break; } all += done; } }
      size_t buffered = 0; SSLGetBufferedReadSize(ssl, &buffered);
      if (!buffered && !Wait(fd, NO, 200)) continue;
      char buf[4096]; size_t n = 0; e = SSLRead(ssl, buf, sizeof(buf), &n);
      if (n) [in appendBytes:buf length:n];
      if ((e && e != errSSLWouldBlock) || in.length > 1 << 20) break;
      NSData *nl = [NSData dataWithBytes:"\n" length:1]; NSRange r;
      while ((r = [in rangeOfData:nl options:0 range:NSMakeRange(0, in.length)]).location != NSNotFound) {
        NSDictionary *p = [NSJSONSerialization JSONObjectWithData:[in subdataWithRange:NSMakeRange(0, r.location)] options:0 error:nil];
        [in replaceBytesInRange:NSMakeRange(0, r.location + 1) withBytes:NULL length:0];
        if ([p isKindOfClass:[NSDictionary class]]) Incoming(l, p);
      }
    }
    dispatch_sync(Q(), ^{ [Links removeObject:l]; });
    Changed();
  }
  SSLClose(ssl); CFRelease(ssl); close(fd);
}
static int Port = 0;
void KDEAnnounce(void) {
  if (Server < 0) return;
  int s = socket(AF_INET, SOCK_DGRAM, 0), on = 1; setsockopt(s, SOL_SOCKET, SO_BROADCAST, &on, sizeof(on));
  NSData *d = IdentityPacket(Port);
  struct sockaddr_in to = {0}; to.sin_len = sizeof(to); to.sin_family = AF_INET; to.sin_port = htons(1716); to.sin_addr.s_addr = INADDR_BROADCAST;
  sendto(s, d.bytes, d.length, 0, (struct sockaddr *)&to, sizeof(to));
  struct ifaddrs *list = NULL; getifaddrs(&list);
  for (struct ifaddrs *a = list; a; a = a->ifa_next) if (a->ifa_addr && a->ifa_addr->sa_family == AF_INET && (a->ifa_flags & IFF_BROADCAST) && a->ifa_dstaddr) {
    to.sin_addr = ((struct sockaddr_in *)a->ifa_dstaddr)->sin_addr; sendto(s, d.bytes, d.length, 0, (struct sockaddr *)&to, sizeof(to));
  }
  if (list) freeifaddrs(list);
  close(s);
}
@interface KDETick : NSObject
@end
@implementation KDETick
+ (void)beat { if (Server < 0 && [D boolForKey:@"kde"]) { KDESetEnabled(YES); return; } __block NSUInteger n; dispatch_sync(Q(), ^{ n = Links.count; }); if (!n) KDEAnnounce(); }
@end
void KDESetEnabled(BOOL on) {
  [D setBool:on forKey:@"kde"]; Q();
  [Beacon invalidate]; Beacon = nil;
  if (!on) { if (Server >= 0) close(Server); Server = -1; Status = @"Off"; Changed(); return; }
  if (Server < 0) {
    int s = socket(AF_INET, SOCK_STREAM, 0), yes = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in a = {0}; a.sin_len = sizeof(a); a.sin_family = AF_INET;
    for (Port = 1716; Port <= 1764; Port++) { a.sin_port = htons(Port); if (!bind(s, (struct sockaddr *)&a, sizeof(a))) break; }
    if (Port > 1764 || listen(s, 4)) { close(s); Status = @"No free port"; Changed(); return; }
    Server = s; Status = @"Looking for devices on this Wi-Fi";
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      for (;;) {
        int c = accept(s, NULL, NULL);
        if (c < 0 && errno == EINTR) continue;
        if (c < 0) break;
        int alive = 1, idle = 15; setsockopt(c, SOL_SOCKET, SO_KEEPALIVE, &alive, sizeof(alive)); setsockopt(c, IPPROTO_TCP, TCP_KEEPALIVE, &idle, sizeof(idle)); // notice dead links
        int one = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        dispatch_async(dispatch_get_global_queue(0, 0), ^{ Serve(c); });
      }
      if (Server == s) { close(s); Server = -1; } // the next beat opens a fresh one
    });
  }
  Beacon = [NSTimer scheduledTimerWithTimeInterval:8 target:[KDETick class] selector:@selector(beat) userInfo:nil repeats:YES];
  KDEAnnounce(); Changed();
}
void KDECover(NSData *(^art)(void)) { CoverBlock = [art copy]; }
void KDEWake(void) {
  dispatch_sync(Q(), ^{ for (KDELink *l in Links) l.dead = YES; });
  if (Server >= 0) { int old = Server; Server = -1; close(old); }
  KDESetEnabled(YES);
}
void KDEHandlers(NSDictionary *(^state)(void), void (^command)(NSString *, double)) { StateBlock = [state copy]; CommandBlock = [command copy]; }
static NSArray *All(void) { Q(); __block NSArray *a; dispatch_sync(Q(), ^{ a = [Links copy]; }); return a; }
void KDEPublish(void) { for (KDELink *l in All()) if (Paired(l.ident)) SendState(l); }
NSArray *KDEDevices(void) {
  NSMutableArray *o = [NSMutableArray array];
  for (KDELink *l in All()) [o addObject:@{@"id": l.ident, @"name": l.name, @"paired": @(Paired(l.ident)), @"code": l.code ?: @"", @"incoming": @(l.incoming), @"waiting": @(l.waiting)}];
  return o;
}
void KDEPair(NSString *ident, BOOL yes) {
  for (KDELink *l in All()) {
    if (![l.ident isEqual:ident]) continue;
    if (!yes) { Send(l, Packet(@"kdeconnect.pair", @{@"pair": @NO})); Trust(l, NO); }
    else if (l.incoming) { Send(l, Packet(@"kdeconnect.pair", @{@"pair": @YES})); Trust(l, YES); SendState(l); }
    else {
      long long now = (long long)[NSDate date].timeIntervalSince1970;
      l.waiting = YES; l.code = Code(l.cert, now);
      Send(l, Packet(@"kdeconnect.pair", @{@"pair": @YES, @"timestamp": @(now)})); Changed();
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30*NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (l.waiting) { l.waiting = NO; l.code = nil; Changed(); } });
    }
  }
}
NSString *KDEStatus(void) { return Status; }
