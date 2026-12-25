#import <CommonCrypto/CommonDigest.h>
#import "Scrobbler.h"
#define D [NSUserDefaults standardUserDefaults]

static NSString *Esc(NSString *s) {
  return [s stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"]];
}
static void Send(NSMutableURLRequest *r, void (^done)(NSDictionary *, NSInteger)) {
  [[[NSURLSession sharedSession] dataTaskWithRequest:r completionHandler:^(NSData *d, NSURLResponse *res, NSError *e) {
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
// Separate offline queue per service, sent oldest first.
static void Flush(NSString *q) {
  static NSMutableSet *busy; if (!busy) busy = [NSMutableSet set];
  NSArray *a = [D arrayForKey:q];
  if (!a.count || [busy containsObject:q]) return;
  NSDictionary *s = a[0];
  void (^finish)(BOOL) = ^(BOOL ok) {
    [busy removeObject:q];
    if (!ok) return;
    NSMutableArray *m = [[D arrayForKey:q] mutableCopy];
    [m removeObjectAtIndex:0]; [D setObject:m forKey:q];
    Flush(q);
  };
  if ([q isEqual:@"qfm"]) {
    if (![D stringForKey:@"sk"]) return;
    [busy addObject:q];
    LastFM(@{@"method": @"track.scrobble", @"sk": [D stringForKey:@"sk"], @"artist": s[@"artist"], @"track": s[@"title"], @"album": s[@"album"], @"timestamp": s[@"ts"]},
      ^(NSDictionary *j, NSInteger code) { finish(j[@"scrobbles"] != nil); });
  } else {
    NSString *token = [D stringForKey:@"lb"];
    if (!token.length) return;
    [busy addObject:q];
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.listenbrainz.org/1/submit-listens"]];
    r.HTTPMethod = @"POST";
    [r setValue:[@"Token " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"listen_type": @"single", @"payload": @[@{@"listened_at": @([s[@"ts"] longLongValue]),
      @"track_metadata": @{@"artist_name": s[@"artist"], @"track_name": s[@"title"], @"release_name": s[@"album"]}}]} options:0 error:nil];
    Send(r, ^(NSDictionary *j, NSInteger code) { finish(code == 200); });
  }
}
void FlushScrobbles(void) { Flush(@"qfm"); Flush(@"qlb"); }
void Scrobble(NSDictionary *t, long started) {
  NSDictionary *s = @{@"artist": t[@"artist"], @"title": t[@"title"], @"album": t[@"album"], @"ts": [NSString stringWithFormat:@"%ld", started]};
  for (NSString *q in @[@"qfm", @"qlb"]) {
    if (![D stringForKey:[q isEqual:@"qfm"] ? @"sk" : @"lb"].length) continue;
    [D setObject:[([D arrayForKey:q] ?: @[]) arrayByAddingObject:s] forKey:q];
  }
  FlushScrobbles();
}
