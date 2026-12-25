#import <CommonCrypto/CommonDigest.h>
#import "Scrobbler.h"
#define D [NSUserDefaults standardUserDefaults]

static NSString *Esc(NSString *s) {
  return [s stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"]];
}
static void Send(NSMutableURLRequest *r, void (^done)(NSDictionary *, NSInteger)) {
  static NSURLSession *wifi;
  if (!wifi) { NSURLSessionConfiguration *c = [NSURLSessionConfiguration defaultSessionConfiguration]; c.allowsCellularAccess = NO; wifi = [NSURLSession sessionWithConfiguration:c]; }
  [[wifi dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *res, NSError *e) {
    NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ done(j, [(NSHTTPURLResponse *)res statusCode]); });
  }] resume];
}
static void API(BOOL libre, NSDictionary *params, void (^done)(NSDictionary *, NSInteger)) {
  NSMutableDictionary *p = [params mutableCopy];
  p[@"api_key"] = libre ? @"openmusicopenmusicopenmusic000000" : ([D stringForKey:@"key"] ?: @"");
  NSMutableString *sig = [NSMutableString string], *body = [NSMutableString stringWithString:@"format=json"];
  for (NSString *k in [p.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    [sig appendFormat:@"%@%@", k, p[k]];
    [body appendFormat:@"&%@=%@", Esc(k), Esc(p[k])];
  }
  [sig appendString:libre ? @"openmusicopenmusicopenmusic000000" : ([D stringForKey:@"secret"] ?: @"")];
  unsigned char h[16]; const char *c = sig.UTF8String; CC_MD5(c, (CC_LONG)strlen(c), h);
  [body appendString:@"&api_sig="];
  for (int i = 0; i < 16; i++) [body appendFormat:@"%02x", h[i]];
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:libre ? @"https://libre.fm/2.0/" : @"https://ws.audioscrobbler.com/2.0/"]];
  r.HTTPMethod = @"POST"; r.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
  Send(r, done);
}
static void Login(BOOL libre, NSString *user, NSString *pass, void (^done)(BOOL)) {
  API(libre, @{@"method": @"auth.getMobileSession", @"username": user, @"password": pass}, ^(NSDictionary *j, NSInteger s) {
    NSString *sk = j[@"session"][@"key"];
    if (sk) [D setObject:sk forKey:libre ? @"sklibre" : @"sk"];
    done(sk != nil);
  });
}
void LastFMLogin(NSString *user, NSString *pass, void (^done)(BOOL)) { Login(NO, user, pass, done); }
void LibreFMLogin(NSString *user, NSString *pass, void (^done)(BOOL)) { Login(YES, user, pass, done); }
static NSMutableURLRequest *LB(NSString *path, NSString *token) {
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[@"https://api.listenbrainz.org/1/" stringByAppendingString:path]]];
  [r setValue:[@"Token " stringByAppendingString:token ?: @""] forHTTPHeaderField:@"Authorization"];
  return r;
}
static void Post(NSString *type, NSArray *listens, void (^done)(NSDictionary *, NSInteger)) {
  NSMutableURLRequest *r = LB(@"submit-listens", [D stringForKey:@"lb"]);
  r.HTTPMethod = @"POST"; [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"listen_type": type, @"payload": listens} options:0 error:nil];
  Send(r, done);
}
static NSDictionary *Meta(NSDictionary *s) {
  NSMutableDictionary *m = [@{@"artist_name": s[@"artist"], @"track_name": s[@"title"]} mutableCopy];
  if (![s[@"album"] isEqual:@"Unknown Album"]) m[@"release_name"] = s[@"album"];
  NSMutableDictionary *extra = [@{@"media_player": @"OpenMusic", @"submission_client": @"OpenMusic", @"submission_client_version": @"0.3"} mutableCopy];
  if ([s[@"ms"] longLongValue] > 0) extra[@"duration_ms"] = @([s[@"ms"] longLongValue]);
  m[@"additional_info"] = extra; return m;
}
// History is kept per service, oldest first, and removed only once accepted.
static void Flush(NSString *q) {
  static NSMutableSet *busy; static NSUInteger batch = 100; if (!busy) busy = [NSMutableSet set];
  NSArray *a = [D arrayForKey:q];
  if (!a.count || [busy containsObject:q]) return;
  NSDictionary *s = a[0];
  NSUInteger n = [q isEqual:@"qlb"] ? MIN(a.count, batch) : 1;
  void (^finish)(BOOL) = ^(BOOL ok) {
    [busy removeObject:q];
    if (!ok) return;
    NSMutableArray *m = [[D arrayForKey:q] mutableCopy];
    [m removeObjectsInRange:NSMakeRange(0, MIN(n, m.count))]; [D setObject:m forKey:q];
    Flush(q);
  };
  if (![q isEqual:@"qlb"]) {
    BOOL libre = [q isEqual:@"qlibre"]; NSString *sk = [D stringForKey:libre ? @"sklibre" : @"sk"];
    if (!sk) return;
    [busy addObject:q];
    API(libre, @{@"method": @"track.scrobble", @"sk": sk, @"artist": s[@"artist"], @"track": s[@"title"], @"album": s[@"album"], @"timestamp": s[@"ts"]},
      ^(NSDictionary *j, NSInteger code) { finish(j[@"scrobbles"] != nil); });
  } else {
    if (![D stringForKey:@"lb"].length) return;
    [busy addObject:q];
    NSMutableArray *listens = [NSMutableArray array];
    for (NSDictionary *x in [a subarrayWithRange:NSMakeRange(0, n)]) [listens addObject:@{@"listened_at": @([x[@"ts"] longLongValue]), @"track_metadata": Meta(x)}];
    Post(n == 1 ? @"single" : @"import", listens, ^(NSDictionary *j, NSInteger code) {
      if (code == 400 && n > 1) { batch = 1; [busy removeObject:q]; Flush(q); return; } // find the bad one
      [D setObject:code == 200 ? @"Last send worked." : [NSString stringWithFormat:@"Last send: %ld %@", (long)code, j[@"error"] ?: (code ? @"" : @"(no Wi-Fi)")] forKey:@"lblast"];
      finish(code == 200); // nothing is thrown away unless accepted
    });
  }
}
void FlushScrobbles(void) { Flush(@"qfm"); Flush(@"qlb"); Flush(@"qlibre"); }
void Scrobble(NSDictionary *t, long started) {
  NSDictionary *s = @{@"artist": t[@"artist"], @"title": t[@"title"], @"album": t[@"album"], @"ts": [NSString stringWithFormat:@"%ld", started], @"ms": @((long long)([t[@"duration"] doubleValue]*1000))};
  for (NSString *q in @[@"qfm", @"qlb", @"qlibre"]) {
    if ([q isEqual:@"qlibre"] && ![D stringForKey:@"sklibre"]) continue;
    if ([q isEqual:@"qlb"] && [D boolForKey:@"lboff"]) continue;
    NSMutableArray *m = [[D arrayForKey:q] ?: @[] mutableCopy];
    [m addObject:s]; if (m.count > 3000) [m removeObjectAtIndex:0];
    [D setObject:m forKey:q];
  }
  [D synchronize]; FlushScrobbles();
}
void NowPlayingSend(NSDictionary *t) {
  if (t && [D stringForKey:@"lb"].length && ![D boolForKey:@"npoff"]) Post(@"playing_now", @[@{@"track_metadata": Meta(t)}], ^(NSDictionary *j, NSInteger code) {});
}
void ListenBrainzConnect(NSString *token, void (^done)(NSString *)) {
  token = [token stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  Send(LB(@"validate-token", token), ^(NSDictionary *j, NSInteger code) {
    if ([j[@"valid"] boolValue]) {
      [D setObject:token forKey:@"lb"]; [D setObject:j[@"user_name"] ?: @"Connected" forKey:@"lbuser"]; [D synchronize];
      done(nil); FlushScrobbles();
    } else done(code ? (j[@"message"] ?: [NSString stringWithFormat:@"Server said %ld", (long)code]) : @"No Wi-Fi connection.");
  });
}
