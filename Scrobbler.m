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
static void LastFM(NSDictionary *params, void (^done)(NSDictionary *, NSInteger)) {
  NSMutableDictionary *p = [params mutableCopy];
  p[@"api_key"] = [D stringForKey:@"key"] ?: @"";
  NSMutableString *sig = [NSMutableString string], *body = [NSMutableString stringWithString:@"format=json"];
  for (NSString *k in [p.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    [sig appendFormat:@"%@%@", k, p[k]];
    [body appendFormat:@"&%@=%@", Esc(k), Esc(p[k])];
  }
  [sig appendString:[D stringForKey:@"secret"] ?: @""];
  unsigned char h[16]; const char *c = sig.UTF8String; CC_MD5(c, (CC_LONG)strlen(c), h);
  [body appendString:@"&api_sig="];
  for (int i = 0; i < 16; i++) [body appendFormat:@"%02x", h[i]];
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://ws.audioscrobbler.com/2.0/"]];
  r.HTTPMethod = @"POST"; r.HTTPBody = [body dataUsingEncoding:NSUTF8StringEncoding];
  Send(r, done);
}
void LastFMLogin(NSString *user, NSString *pass, void (^done)(BOOL)) {
  LastFM(@{@"method": @"auth.getMobileSession", @"username": user, @"password": pass}, ^(NSDictionary *j, NSInteger s) {
    NSString *sk = j[@"session"][@"key"];
    if (sk) [D setObject:sk forKey:@"sk"];
    done(sk != nil);
  });
}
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
static NSDictionary *Meta(NSDictionary *s) { return @{@"artist_name": s[@"artist"], @"track_name": s[@"title"], @"release_name": s[@"album"]}; }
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
  if ([q isEqual:@"qfm"]) {
    if (![D stringForKey:@"sk"]) return;
    [busy addObject:q];
    LastFM(@{@"method": @"track.scrobble", @"sk": [D stringForKey:@"sk"], @"artist": s[@"artist"], @"track": s[@"title"], @"album": s[@"album"], @"timestamp": s[@"ts"]},
      ^(NSDictionary *j, NSInteger code) { finish(j[@"scrobbles"] != nil); });
  } else {
    if (![D stringForKey:@"lb"].length) return;
    [busy addObject:q];
    NSMutableArray *listens = [NSMutableArray array];
    for (NSDictionary *x in [a subarrayWithRange:NSMakeRange(0, n)]) [listens addObject:@{@"listened_at": @([x[@"ts"] longLongValue]), @"track_metadata": Meta(x)}];
    Post(@"import", listens, ^(NSDictionary *j, NSInteger code) {
      if (code == 400 && n > 1) { batch = 1; [busy removeObject:q]; Flush(q); return; } // find the bad one
      finish(code == 200 || code == 400);
    });
  }
}
void FlushScrobbles(void) { Flush(@"qfm"); Flush(@"qlb"); }
void Scrobble(NSDictionary *t, long started) {
  NSDictionary *s = @{@"artist": t[@"artist"], @"title": t[@"title"], @"album": t[@"album"], @"ts": [NSString stringWithFormat:@"%ld", started]};
  for (NSString *q in @[@"qfm", @"qlb"]) {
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
