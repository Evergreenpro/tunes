#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <CommonCrypto/CommonDigest.h>
#import "Audio.h"
#import "Scrobbler.h"
#import "Convert.h"
#define D [NSUserDefaults standardUserDefaults]
static NSMutableArray *Library;
static NSDictionary *TunesLists;
static NSDictionary *Playlists(void) {
  NSMutableDictionary *m = [TunesLists ?: @{} mutableCopy];
  [m addEntriesFromDictionary:[D dictionaryForKey:@"playlists"] ?: @{}];
  return m;
}
// Cupertino icons (MIT) for playback, Material Symbols (Apache 2.0) for the rest.
static NSArray *AccentNames(void) { return @[@"Red", @"Pink", @"Orange", @"Green", @"Blue", @"Purple"]; }
static UIColor *Accent(void) {
  float c[6][3] = {{1,.18,.33},{1,.4,.7},{1,.55,0},{.16,.72,.35},{0,.48,1},{.58,.34,.92}};
  NSInteger i = MIN(MAX([D integerForKey:@"accent"], 0), 5);
  return [UIColor colorWithRed:c[i][0] green:c[i][1] blue:c[i][2] alpha:1];
}
static UIImage *Icon(NSString *n, CGFloat size) {
  static NSCache *made; static NSDictionary *cup, *mat; static NSMutableDictionary *fonts;
  if (!made) { made = [NSCache new]; fonts = [NSMutableDictionary dictionary];
    cup = @{@"heart2":@0xf442, @"heartfill":@0xf443, @"lyricsfill":@0xf796, @"play":@0xf488, @"pause":@0xf478, @"next":@0xf683, @"prev":@0xf57c, @"shuffle":@0xf4a9, @"repeat":@0xf7bf, @"lyrics":@0xf795, @"queue":@0xf6e8, @"star":@0xf81f, @"starfill":@0xf822, @"more":@0xf46a, @"vol0":@0xf3b8, @"vol1":@0xf3ba};
    mat = @{@"search":@0xef7a, @"library":@0xe030, @"settings":@0xe8b8, @"moon":@0xf159, @"heart":@0xe87e, @"addlist":@0xe03b}; }
  NSString *ck = [NSString stringWithFormat:@"%@%.0f", n, size];
  if ([made objectForKey:ck]) return [made objectForKey:ck];
  NSString *file = cup[n] ? @"CupertinoIcons" : @"MornyeSymbolsRounded";
  if (!fonts[file]) fonts[file] = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)[[NSBundle mainBundle] URLForResource:file withExtension:@"ttf"])) ?: @[];
  UIFont *f = CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)[fonts[file] firstObject], size, NULL));
  unichar c = [(cup[n] ?: mat[n]) unsignedShortValue];
  NSString *g = [NSString stringWithCharacters:&c length:1];
  CGSize z = [g sizeWithAttributes:@{NSFontAttributeName: f}];
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(MAX(size, z.width), size), NO, 0);
  [g drawAtPoint:CGPointMake((MAX(size, z.width)-z.width)/2, (size-z.height)/2) withAttributes:@{NSFontAttributeName: f}];
  UIImage *i = [UIGraphicsGetImageFromCurrentImageContext() imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]; UIGraphicsEndImageContext();
  [made setObject:i forKey:ck]; return i;
}
static NSString *Id(NSDictionary *t) { return [t[@"url"] absoluteString]; }
// "chrmng,, milo" is the artists "chrmng," and "milo".
static NSArray *Artists(NSDictionary *t) { return [t[@"artist"] componentsSeparatedByString:@", "]; }
static NSPredicate *Match(NSString *key, NSString *value) {
  if (![key isEqual:@"artist"]) return [NSPredicate predicateWithFormat:@"%K == %@", key, value];
  return [NSPredicate predicateWithBlock:^BOOL(NSDictionary *t, NSDictionary *b) { return [Artists(t) containsObject:value]; }];
}
static NSString *CachePath(NSString *name) {
  return [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"TunesCache"] stringByAppendingPathComponent:name];
}
static NSString *ThumbPath(NSDictionary *t) {
  const char *c = ([t[@"album"] isEqual:@"Unknown Album"] ? Id(t) : [NSString stringWithFormat:@"%@|%@", t[@"artist"], t[@"album"]]).UTF8String;
  unsigned char h[16]; CC_MD5(c, (CC_LONG)strlen(c), h);
  return CachePath([[[NSData dataWithBytes:h length:16] base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"/" withString:@"_"]);
}
static UIImage *Folder(NSURL *u) {
  return u.isFileURL ? [UIImage imageWithContentsOfFile:[u.path.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"cover.jpg"]] : nil;
}
static void SaveThumb(NSDictionary *t, UIImage *i) {
  if (!i) return;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(300, 300), YES, 1);
  [i drawInRect:CGRectMake(0, 0, 300, 300)];
  UIImage *small = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  [UIImageJPEGRepresentation(small, .8) writeToFile:ThumbPath(t) atomically:YES];
}
static NSCache *Images(void) { static NSCache *c; if (!c) { c = [NSCache new]; c.countLimit = 120; } return c; }
// Small cached cover, safe to call while scrolling.
static UIImage *Art(NSDictionary *t) {
  if (!t) return nil;
  NSString *p = ThumbPath(t);
  UIImage *i = [Images() objectForKey:p];
  if (!i && (i = [UIImage imageWithContentsOfFile:p])) [Images() setObject:i forKey:p];
  return i;
}
// Large cover, only for the current song.
static NSString *artId; static UIImage *artImage;
static UIImage *LoadFullArt(NSDictionary *t) {
  if (!t) return nil;
  if ([Id(t) isEqual:artId]) return artImage;
  artId = Id(t); artImage = nil;
  NSURL *u = t[@"url"];
  if (t[@"pid"]) {
    MPMediaQuery *q = [MPMediaQuery songsQuery];
    [q addFilterPredicate:[MPMediaPropertyPredicate predicateWithValue:t[@"pid"] forProperty:MPMediaItemPropertyPersistentID]];
    artImage = [((MPMediaItem *)q.items.firstObject).artwork imageWithSize:CGSizeMake(500, 500)];
  } else if (u.isFileURL) { NSData *d = TrackFromFile(u.path)[@"art"]; if (d) artImage = [UIImage imageWithData:d]; }
  if (!artImage) artImage = Folder(u) ?: Art(t);
  return artImage;
}
// One caller at a time, without @synchronized (it needs unwind symbols this SDK lacks).
static UIImage *FullArt(NSDictionary *t) {
  static dispatch_queue_t q; static dispatch_once_t once;
  dispatch_once(&once, ^{ q = dispatch_queue_create("art", NULL); });
  __block UIImage *result;
  dispatch_sync(q, ^{ result = LoadFullArt(t); });
  return result;
}
static void Publish(NSArray *a, NSDictionary *lists) {
  dispatch_async(dispatch_get_main_queue(), ^{
    TunesLists = lists; Library = [a mutableCopy];
    [Images() removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"lib" object:nil];
  });
}
static void Scan(BOOL force) {
  static dispatch_queue_t q; if (!q) q = dispatch_queue_create("scan", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
  NSArray *folders = [D arrayForKey:@"folders"];
  dispatch_async(q, ^{
    NSFileManager *fm = [NSFileManager defaultManager];
    if (force) [fm removeItemAtPath:CachePath(@"") error:nil];
    [fm createDirectoryAtPath:CachePath(@"") withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *old = [NSKeyedUnarchiver unarchiveObjectWithFile:CachePath(@"library")];
    NSMutableDictionary *known = [NSMutableDictionary dictionary];
    for (NSDictionary *t in old[@"tracks"]) known[Id(t)] = t;
    if (old && !Library.count) Publish(old[@"tracks"], old[@"lists"]); // show the cache at once
    NSMutableDictionary *all = [NSMutableDictionary dictionary], *lists = [NSMutableDictionary dictionary];
    for (MPMediaItem *i in [MPMediaQuery songsQuery].items) @autoreleasepool {
      if (!i.assetURL || i.hasProtectedAsset) continue;
      NSDictionary *t = @{@"url": i.assetURL, @"pid": @(i.persistentID), @"title": i.title ?: @"Unknown", @"artist": i.artist ?: @"Unknown Artist",
        @"album": i.albumTitle ?: @"Unknown Album", @"duration": @(i.playbackDuration), @"added": i.dateAdded ?: [NSDate distantPast]};
      if (![fm fileExistsAtPath:ThumbPath(t)]) SaveThumb(t, [i.artwork imageWithSize:CGSizeMake(300, 300)]);
      all[Id(t)] = t;
    }
    for (MPMediaPlaylist *pl in [MPMediaQuery playlistsQuery].collections) {
      NSString *name = [pl valueForProperty:MPMediaPlaylistPropertyName];
      if (name) lists[name] = [pl.items valueForKeyPath:@"assetURL.absoluteString"];
    }
    for (NSString *dir in folders) for (NSString *p in [fm enumeratorAtPath:dir]) @autoreleasepool {
      NSString *full = [dir stringByAppendingPathComponent:p];
      NSDate *date = [fm attributesOfItemAtPath:full error:nil].fileModificationDate ?: [NSDate distantPast];
      NSString *ident = [NSURL fileURLWithPath:full].absoluteString;
      if ([known[ident][@"added"] isEqual:date]) { all[ident] = known[ident]; continue; } // unchanged file
      NSMutableDictionary *t = [TrackFromFile(full) mutableCopy];
      if (!t) continue;
      t[@"added"] = date;
      if (![fm fileExistsAtPath:ThumbPath(t)]) SaveThumb(t, t[@"art"] ? [UIImage imageWithData:t[@"art"]] : Folder(t[@"url"]));
      [t removeObjectForKey:@"art"]; [t removeObjectForKey:@"lyrics"];
      all[Id(t)] = t;
    }
    NSArray *a = [all.allValues sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]]];
    [NSKeyedArchiver archiveRootObject:@{@"tracks": a, @"lists": lists} toFile:CachePath(@"library")];
    if (![old[@"tracks"] isEqual:a] || ![old[@"lists"] isEqual:lists] || force) Publish(a, lists);
  });
}
static void LoadLibrary(void) { Scan(NO); }
static NSArray *Tracks(NSArray *ids) {
  NSDictionary *m = [NSDictionary dictionaryWithObjects:Library forKeys:[Library valueForKeyPath:@"url.absoluteString"]];
  return [[m objectsForKeys:ids ?: @[] notFoundMarker:@0] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != 0"]];
}

@interface Player : NSObject
@property AVPlayer *av; @property NSArray *queue; @property NSInteger index;
@property double played; @property long started; @property BOOL done, shuffle, again, backwards, paused; @property NSInteger gen; @property NSDate *sleepAt;
@end
@implementation Player
+ (Player *)shared { static Player *p; if (!p) p = [Player new]; return p; }
- (instancetype)init {
  self = [super init];
  self.av = [AVPlayer new];
  [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(ended) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
  MPRemoteCommandCenter *c = [MPRemoteCommandCenter sharedCommandCenter];
  [c.playCommand addTarget:self action:@selector(toggle)];
  [c.pauseCommand addTarget:self action:@selector(toggle)];
  [c.togglePlayPauseCommand addTarget:self action:@selector(toggle)];
  [c.nextTrackCommand addTarget:self action:@selector(next)];
  [c.previousTrackCommand addTarget:self action:@selector(prev)];
  return self;
}
- (NSDictionary *)track { return self.queue.count ? self.queue[self.index] : nil; }
- (void)play:(NSArray *)q at:(NSInteger)i {
  self.queue = q; self.index = i; self.paused = NO;
  [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil];
  [self.av pause]; [self.av replaceCurrentItemWithPlayerItem:nil];
  self.played = 0; self.done = NO; self.started = time(NULL);
  static dispatch_queue_t work; if (!work) work = dispatch_queue_create("decode", NULL);
  NSInteger g = ++self.gen; NSURL *src = self.track[@"url"];
  UIBackgroundTaskIdentifier bg = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:nil];
  dispatch_async(work, ^{
    NSURL *u = g == self.gen ? PlayableURL(src) : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g == self.gen && u) { [self.av replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithURL:u]]; if (!self.paused) [self.av play]; [self info]; }
      [[UIApplication sharedApplication] endBackgroundTask:bg];
    });
  });
}
- (void)step:(NSInteger)n {
  NSInteger c = self.queue.count; if (!c) return;
  [self play:self.queue at:(self.index + n + c) % c];
}
- (void)next { self.backwards = NO; [self step:1]; }
- (void)ended { if (self.again) [self play:self.queue at:self.index]; else [self next]; }
- (void)toggleShuffle {
  self.shuffle = !self.shuffle;
  if (!self.shuffle) return;
  NSMutableArray *q = [self.queue mutableCopy];
  for (NSInteger i = (NSInteger)q.count-1; i > self.index+1; i--) [q exchangeObjectAtIndex:i withObjectAtIndex:self.index+1+arc4random_uniform((uint32_t)(i-self.index))];
  self.queue = q;
}
- (void)last { self.backwards = YES; [self step:-1]; }
- (void)prev {
  if (CMTimeGetSeconds(self.av.currentTime) > 3) { [self.av seekToTime:kCMTimeZero]; self.played = 0; self.done = NO; self.started = time(NULL); [self info]; }
  else [self last];
}
- (void)toggle {
  self.paused = !self.paused; if (self.paused) [self.av pause]; else [self.av play];
  [self info]; [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil];
}
- (void)tick {
  if (self.sleepAt && self.sleepAt.timeIntervalSinceNow <= 0) { [self.av pause]; self.paused = YES; self.sleepAt = nil; }
  if (self.av.rate == 0 || !self.track) return;
  double d = [self.track[@"duration"] doubleValue];
  if (++self.played >= MIN(d / 2, 240) && d > 30 && !self.done) { self.done = YES; Scrobble(self.track, self.started); }
}
- (void)info {
  if (!self.track) return;
  NSMutableDictionary *m = [@{MPMediaItemPropertyTitle: self.track[@"title"], MPMediaItemPropertyArtist: self.track[@"artist"],
    MPMediaItemPropertyPlaybackDuration: self.track[@"duration"], MPNowPlayingInfoPropertyElapsedPlaybackTime: @(MAX(0, CMTimeGetSeconds(self.av.currentTime) ?: 0)),
    MPNowPlayingInfoPropertyPlaybackRate: @(self.av.rate)} mutableCopy];
  UIImage *img = Art(self.track);
  if (img) m[MPMediaItemPropertyArtwork] = [[MPMediaItemArtwork alloc] initWithBoundsSize:img.size requestHandler:^UIImage *(CGSize z) { return img; }];
  [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = m;
}
@end

static void Slide(NSArray *views) {
  CGFloat dx = [Player shared].backwards ? -44 : 44;
  for (UIView *v in views) {
    CGAffineTransform rest = v.transform;
    v.transform = CGAffineTransformTranslate(rest, dx, 0); v.alpha = 0;
    [UIView animateWithDuration:.4 delay:0 usingSpringWithDamping:.9 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ v.transform = rest; v.alpha = 1; } completion:nil];
  }
}
static UIVisualEffectView *Frost(CGRect f) {
  UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleExtraLight]];
  v.frame = f; return v;
}
static UIImageView *Cover(CGRect f) {
  UIImageView *v = [[UIImageView alloc] initWithFrame:f];
  v.backgroundColor = [UIColor colorWithWhite:.9 alpha:1]; v.contentMode = UIViewContentModeScaleAspectFill; v.clipsToBounds = YES; v.layer.cornerRadius = 5;
  return v;
}
static UIButton *Button(UIView *in, NSString *s, CGFloat size, CGRect f, id target, SEL a) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = f; if ([s hasPrefix:@"@"]) [b setImage:Icon([s substringFromIndex:1], size) forState:UIControlStateNormal]; else [b setTitle:s forState:UIControlStateNormal]; b.titleLabel.font = [UIFont systemFontOfSize:size];
  [b addTarget:target action:a forControlEvents:UIControlEventTouchUpInside]; [in addSubview:b]; return b;
}

static UIImage *Fit(UIImage *i, CGFloat side) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), YES, 0);
  [[UIColor colorWithWhite:.9 alpha:1] setFill]; UIRectFill(CGRectMake(0,0,side,side));
  [i drawInRect:CGRectMake(0,0,side,side)];
  UIImage *o = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return o;
}
static UIImage *Collage(NSArray *tracks) {
  NSString *ck = [[[tracks subarrayWithRange:NSMakeRange(0, MIN(tracks.count, 8))] valueForKeyPath:@"url.absoluteString"] componentsJoinedByString:@","];
  UIImage *hit = [Images() objectForKey:ck]; if (hit) return hit;
  NSMutableArray *a = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
  for (NSDictionary *t in tracks) {
    if (a.count == 4) break;
    UIImage *i = [seen containsObject:t[@"album"]] ? nil : Art(t);
    if (i) { [a addObject:i]; [seen addObject:t[@"album"]]; }
  }
  if (a.count < 4) return a.firstObject;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(300,300), YES, 1);
  for (int i = 0; i < 4; i++) [a[i] drawInRect:CGRectMake((i%2)*150, (i/2)*150, 150, 150)];
  UIImage *o = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); [Images() setObject:o forKey:ck]; return o;
}
static UIImage *Row(NSDictionary *t) {
  NSString *ck = [@"row" stringByAppendingString:ThumbPath(t)];
  UIImage *i = [Images() objectForKey:ck];
  if (!i) { i = Fit(Art(t), 48); [Images() setObject:i forKey:ck]; }
  return i;
}

// Bottom card like the stock action sheet. Each item: @[title, icon, block].
@interface CardVC : UIViewController
@property NSString *name; @property UIImage *image; @property NSArray *items;
@end
@implementation CardVC
- (void)viewDidLoad {
  [super viewDidLoad];
  CGSize z = UIScreen.mainScreen.bounds.size; CGFloat w = z.width-16, h = 90 + self.items.count*44;
  self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:.3];
  UIVisualEffectView *card = Frost(CGRectMake(8, z.height-h-70, w, h)), *no = Frost(CGRectMake(8, z.height-62, w, 54));
  for (UIView *v in @[card, no]) { v.layer.cornerRadius = 12; v.clipsToBounds = YES; [self.view addSubview:v]; }
  UIImageView *c = Cover(CGRectMake(14, 12, 66, 66)); c.image = self.image; [card.contentView addSubview:c];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(94, 20, w-104, 50)]; l.text = self.name; l.font = [UIFont boldSystemFontOfSize:18]; l.numberOfLines = 2; [card.contentView addSubview:l];
  for (NSUInteger i = 0; i < self.items.count; i++) {
    UIButton *b = Button(card.contentView, self.items[i][0], 19, CGRectMake(0, 90+i*44, w, 44), self, @selector(tap:));
    b.tag = i; b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft; b.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 0);
    UIImageView *ic = [[UIImageView alloc] initWithImage:Icon(self.items[i][1], 26)]; ic.frame = CGRectMake(w-44, 9, 26, 26); [b addSubview:ic];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, .5)]; line.backgroundColor = [UIColor lightGrayColor]; [b addSubview:line];
  }
  Button(no.contentView, @"Cancel", 20, no.bounds, self, @selector(close));
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)tap:(UIButton *)b { void (^run)(void) = self.items[b.tag][2]; [self dismissViewControllerAnimated:YES completion:run]; }
@end

// LRC parsing follows Mornye's formats: line tags, <word> tags, v1: voices, [bg:].
static double Secs(NSString *s, NSTextCheckingResult *m) {
  NSRange f = [m rangeAtIndex:3];
  return [s substringWithRange:[m rangeAtIndex:1]].intValue*60 + [s substringWithRange:[m rangeAtIndex:2]].intValue +
    (f.location == NSNotFound ? 0 : [@"0." stringByAppendingString:[s substringWithRange:f]].doubleValue);
}
static NSArray *ParseLyrics(NSString *text) {
  NSRegularExpression *line = [NSRegularExpression regularExpressionWithPattern:@"\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]" options:0 error:nil];
  NSRegularExpression *word = [NSRegularExpression regularExpressionWithPattern:@"<(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?>" options:0 error:nil];
  NSMutableArray *timed = [NSMutableArray array], *plain = [NSMutableArray array];
  for (NSString *raw in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
    NSString *r = raw;
    if ([r hasPrefix:@"[bg:"] && [r hasSuffix:@"]"]) r = [r substringWithRange:NSMakeRange(4, r.length-5)];
    NSArray *tags = [line matchesInString:r options:0 range:NSMakeRange(0, r.length)];
    NSString *body = [line stringByReplacingMatchesInString:r options:0 range:NSMakeRange(0, r.length) withTemplate:@""];
    body = [body stringByReplacingOccurrencesOfString:@"\\bv[1-9]\\d*:\\s*" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, body.length)];
    NSArray *ws = [word matchesInString:body options:0 range:NSMakeRange(0, body.length)];
    NSMutableString *out = [NSMutableString string]; NSMutableArray *marks = [NSMutableArray array];
    NSUInteger at = 0;
    for (NSTextCheckingResult *m in ws) {
      [out appendString:[body substringWithRange:NSMakeRange(at, m.range.location-at)]];
      [marks addObject:@[@(Secs(body, m)), @(out.length)]]; at = NSMaxRange(m.range);
    }
    [out appendString:[body substringFromIndex:at]];
    for (NSTextCheckingResult *m in tags) [timed addObject:@{@"t": @(Secs(r, m)), @"s": out.length ? out : @"• • •", @"w": marks}];
    if (!tags.count && out.length && ![out hasPrefix:@"["]) [plain addObject:@{@"t": @-1, @"s": out, @"w": @[]}];
  }
  [timed sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"t" ascending:YES]]];
  return timed.count ? timed : plain;
}

static NSString *LyricText(NSDictionary *t) {
  NSURL *u = t[@"url"];
  NSString *s = u.isFileURL ? TrackFromFile(u.path)[@"lyrics"] : nil;
  if (!s.length && u) s = [AVURLAsset assetWithURL:u].lyrics;
  if (!s.length && u.isFileURL) s = [NSString stringWithContentsOfFile:[u.path.stringByDeletingPathExtension stringByAppendingPathExtension:@"lrc"] encoding:NSUTF8StringEncoding error:nil];
  return s;
}
@interface LyricsVC : UITableViewController
@property NSArray *lines;
@end
@implementation LyricsVC { NSInteger current; NSTimer *timer; }
- (void)viewDidLoad {
  [super viewDidLoad]; current = -1; self.tableView.backgroundColor = [UIColor clearColor];
  self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; self.tableView.estimatedRowHeight = 60; self.tableView.rowHeight = UITableViewAutomaticDimension;
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; timer = [NSTimer scheduledTimerWithTimeInterval:.1 target:self selector:@selector(tick) userInfo:nil repeats:YES]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [timer invalidate]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.lines.count; }
- (void)style:(UITableViewCell *)c row:(NSInteger)i {
  NSDictionary *l = self.lines[i]; BOOL now = i == current, synced = [l[@"t"] doubleValue] >= 0;
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:l[@"s"] attributes:@{NSForegroundColorAttributeName: !synced || now ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:.35]}];
  if (now && [l[@"w"] count]) {
    double time = CMTimeGetSeconds([Player shared].av.currentTime); NSUInteger sung = 0;
    NSArray *w = l[@"w"];
    for (NSUInteger k = 0; k < w.count; k++) if ([w[k][0] doubleValue] <= time) sung = k+1 < w.count ? [w[k+1][1] unsignedIntegerValue] : a.length;
    [a addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:1 alpha:.35] range:NSMakeRange(sung, a.length-sung)];
  }
  c.textLabel.attributedText = a;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.backgroundColor = [UIColor clearColor]; c.textLabel.numberOfLines = 0; c.textLabel.font = [UIFont boldSystemFontOfSize:25]; c.selectionStyle = UITableViewCellSelectionStyleNone;
  [self style:c row:i.row]; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  double s = [self.lines[i.row][@"t"] doubleValue];
  if (s >= 0) [[Player shared].av seekToTime:CMTimeMakeWithSeconds(s, 600)];
}
- (void)tick {
  double time = CMTimeGetSeconds([Player shared].av.currentTime); NSInteger n = -1;
  for (NSInteger k = 0; k < (NSInteger)self.lines.count; k++) { double s = [self.lines[k][@"t"] doubleValue]; if (s >= 0 && s <= time) n = k; }
  BOOL moved = n != current; NSInteger old = current; current = n;
  for (NSIndexPath *p in self.tableView.indexPathsForVisibleRows) if (p.row == n || p.row == old) {
    UITableViewCell *c = [self.tableView cellForRowAtIndexPath:p];
    [UIView transitionWithView:c duration:moved ? .35 : .1 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ [self style:c row:p.row]; } completion:nil];
  }
  if (moved && n >= 0 && !self.tableView.dragging) [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:n inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}
@end

static void Toast(NSString *text) {
  UIWindow *w = [UIApplication sharedApplication].keyWindow; CGSize z = w.bounds.size;
  UIVisualEffectView *v = Frost(CGRectMake(12, z.height-160, z.width-24, 48)); v.layer.cornerRadius = 14; v.clipsToBounds = YES;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, z.width-90, 48)]; l.text = text; [v.contentView addSubview:l];
  Button(v.contentView, @"✕\uFE0E", 17, CGRectMake(z.width-72, 2, 44, 44), v, @selector(removeFromSuperview));
  [w addSubview:v];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [v removeFromSuperview]; });
}
@interface QueueVC : UITableViewController
@end
@implementation QueueVC { UITableViewCell *held; UILabel *tag; }
- (void)viewDidLoad {
  [super viewDidLoad]; CGFloat w = UIScreen.mainScreen.bounds.size.width;
  self.tableView.backgroundColor = [UIColor clearColor]; self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; self.tableView.rowHeight = 56; self.tableView.allowsSelectionDuringEditing = YES;
  UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 36)];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, 220, 36)]; l.text = @"Continue Playing"; l.textColor = [UIColor whiteColor]; l.font = [UIFont boldSystemFontOfSize:17]; [h addSubview:l];
  Button(h, @"Edit", 15, CGRectMake(w-72, 0, 60, 36), self, @selector(reorder:));
  self.tableView.tableHeaderView = h;
  UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pull:)]; p.delegate = (id<UIGestureRecognizerDelegate>)self; [self.tableView addGestureRecognizer:p];
}
- (void)reorder:(UIButton *)b { [self.tableView setEditing:!self.tableView.editing animated:YES]; [b setTitle:self.tableView.editing ? @"Done" : @"Edit" forState:UIControlStateNormal]; }
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)g {
  CGPoint v = [g velocityInView:self.tableView];
  return !self.tableView.editing && v.x < 0 && -v.x > fabs(v.y);
}
- (void)pull:(UIPanGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) {
    held = [self.tableView cellForRowAtIndexPath:[self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]]];
    if (!held) return;
    tag = [[UILabel alloc] initWithFrame:CGRectMake(held.bounds.size.width, 0, 0, held.bounds.size.height)];
    tag.text = @"Remove"; tag.textAlignment = NSTextAlignmentCenter; tag.textColor = [UIColor whiteColor]; tag.font = [UIFont boldSystemFontOfSize:13];
    tag.backgroundColor = [UIColor colorWithRed:.9 green:.22 blue:.2 alpha:1]; tag.clipsToBounds = YES; [held addSubview:tag];
  }
  if (!held) return;
  CGFloat x = MAX(0, -[g translationInView:self.tableView].x), w = held.bounds.size.width;
  if (g.state == UIGestureRecognizerStateChanged) {
    held.contentView.transform = CGAffineTransformMakeTranslation(-x, 0); tag.frame = CGRectMake(w-x, 0, x, held.bounds.size.height);
  } else if (g.state >= UIGestureRecognizerStateEnded) {
    UITableViewCell *c = held; UILabel *red = tag; held = nil; tag = nil;
    BOOL go = g.state == UIGestureRecognizerStateEnded && x > 90;
    [UIView animateWithDuration:.2 animations:^{ c.contentView.transform = CGAffineTransformMakeTranslation(go ? -w : 0, 0); red.frame = CGRectMake(go ? 0 : w, 0, go ? w : 0, c.bounds.size.height); } completion:^(BOOL f) {
      [red removeFromSuperview];
      NSIndexPath *i = [self.tableView indexPathForCell:c]; Player *p = [Player shared];
      if (!go || !i || p.index+1+i.row >= (NSInteger)p.queue.count) return;
      NSMutableArray *q = [p.queue mutableCopy]; [q removeObjectAtIndex:p.index+1+i.row]; p.queue = q;
      [self.tableView deleteRowsAtIndexPaths:@[i] withRowAnimation:UITableViewRowAnimationFade];
      Toast(@"Removed from queue");
    }];
  }
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { Player *p = [Player shared]; return p.queue.count ? p.queue.count - p.index - 1 : 0; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  Player *p = [Player shared]; NSDictionary *x = p.queue[p.index+1+i.row];
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  c.backgroundColor = [UIColor clearColor]; c.textLabel.textColor = [UIColor whiteColor]; c.detailTextLabel.textColor = [UIColor lightGrayColor];
  c.imageView.image = Row(x); c.textLabel.text = x[@"title"]; c.detailTextLabel.text = x[@"artist"]; return c;
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)i { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)t shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)i { return NO; }
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)i { return YES; }
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
  Player *p = [Player shared]; NSMutableArray *q = [p.queue mutableCopy]; id x = q[p.index+1+a.row];
  [q removeObjectAtIndex:p.index+1+a.row]; [q insertObject:x atIndex:p.index+1+b.row]; p.queue = q;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i { Player *p = [Player shared]; [p play:p.queue at:p.index+1+i.row]; [t reloadData]; }
@end
static void Enqueue(NSArray *tracks, BOOL next) {
  Player *p = [Player shared];
  if (!p.track) { [p play:tracks at:0]; return; }
  NSMutableArray *q = [p.queue mutableCopy];
  [q insertObjects:tracks atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(next ? p.index+1 : q.count, tracks.count)]];
  p.queue = q;
}

static void Sheet(UIViewController *vc, NSString *title, NSArray *names, void (^pick)(NSString *)) {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  for (NSString *n in names) [a addAction:[UIAlertAction actionWithTitle:n style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { pick(n); }]];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [vc presentViewController:a animated:YES completion:nil];
}
@interface NowVC : UIViewController <UIGestureRecognizerDelegate>
@end
@implementation NowVC { UIImageView *back, *art, *thumb; UILabel *title, *artist, *line, *gone, *left, *head; CAGradientLayer *grad; UISlider *bar; NSTimer *timer; UIButton *play, *star, *lyr, *que, *shuf, *rep; NSDictionary *shown; NSArray *lines; UITableViewController *panel; BOOL sideways; }
- (UILabel *)label:(CGRect)f size:(CGFloat)z alpha:(CGFloat)a {
  UILabel *l = [[UILabel alloc] initWithFrame:f]; l.font = [UIFont systemFontOfSize:z]; l.textColor = [UIColor colorWithWhite:1 alpha:a]; [self.view addSubview:l]; return l;
}
- (UIButton *)icon:(NSString *)n size:(CGFloat)z x:(CGFloat)x y:(CGFloat)y action:(SEL)a {
  return Button(self.view, [@"@" stringByAppendingString:n], z, CGRectMake(x-28, y-22, 56, 44), self, a);
}
- (void)viewDidLoad {
  [super viewDidLoad];
  CGRect r = UIScreen.mainScreen.bounds; CGFloat w = r.size.width, h = r.size.height;
  self.view.backgroundColor = [UIColor darkGrayColor]; self.view.tintColor = [UIColor whiteColor];
  grad = [CAGradientLayer layer]; grad.frame = r; [self.view.layer addSublayer:grad];
  UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(w/2-18, 32, 36, 5)]; grab.backgroundColor = [UIColor colorWithWhite:1 alpha:.5]; grab.layer.cornerRadius = 2.5; [self.view addSubview:grab];
  art = Cover(CGRectMake((w-196)/2, 48, 196, 196)); [self.view addSubview:art];
  thumb = Cover(CGRectMake(20, 46, 48, 48)); [self.view addSubview:thumb];
  head = [self label:CGRectMake(78, 46, w-98, 48) size:15 alpha:1]; head.numberOfLines = 2;
  CGFloat y = h - 244;
  title = [self label:CGRectMake(20, y-62, w-120, 22) size:17 alpha:1]; title.font = [UIFont boldSystemFontOfSize:17];
  artist = [self label:CGRectMake(20, y-41, w-120, 20) size:15 alpha:.7];
  line = [self label:CGRectMake(20, y-20, w-40, 20) size:14 alpha:.9];
  star = [self icon:@"heart2" size:22 x:w-72 y:y-40 action:@selector(love)];
  [self icon:@"more" size:22 x:w-30 y:y-40 action:@selector(more)];
  bar = [[UISlider alloc] initWithFrame:CGRectMake(18, y+2, w-36, 24)]; bar.minimumTrackTintColor = [UIColor whiteColor]; bar.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:.25];
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(9, 9), NO, 0); [[UIColor whiteColor] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0,0,9,9)] fill];
  UIImage *dot = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); [bar setThumbImage:dot forState:UIControlStateNormal]; [bar addTarget:self action:@selector(seek) forControlEvents:UIControlEventValueChanged]; [self.view addSubview:bar];
  gone = [self label:CGRectMake(20, y+25, 60, 16) size:11 alpha:.7];
  left = [self label:CGRectMake(w-80, y+25, 60, 16) size:11 alpha:.7]; left.textAlignment = NSTextAlignmentRight;
  [self icon:@"prev" size:34 x:w*.22 y:y+72 action:@selector(prev)];
  play = [self icon:@"play" size:42 x:w*.5 y:y+72 action:@selector(toggle)];
  [self icon:@"next" size:34 x:w*.78 y:y+72 action:@selector(next)];
  for (int i = 0; i < 2; i++) { UIImageView *v = [[UIImageView alloc] initWithImage:Icon(i ? @"vol1" : @"vol0", 14)]; v.center = CGPointMake(i ? w-24 : 24, y+128); [self.view addSubview:v]; }
  MPVolumeView *vol = [[MPVolumeView alloc] initWithFrame:CGRectMake(42, y+118, w-84, 22)]; vol.showsRouteButton = NO; [vol setVolumeThumbImage:dot forState:UIControlStateNormal]; [self.view addSubview:vol];
  shuf = [self icon:@"shuffle" size:20 x:w*.12 y:y+178 action:@selector(shuf)];
  lyr = [self icon:@"lyrics" size:22 x:w*.31 y:y+178 action:@selector(lyrics)];
  MPVolumeView *air = [[MPVolumeView alloc] initWithFrame:CGRectMake(w/2-18, y+162, 36, 36)]; air.showsVolumeSlider = NO; air.tintColor = [UIColor whiteColor]; [self.view addSubview:air];
  que = [self icon:@"queue" size:22 x:w*.69 y:y+178 action:@selector(queue)];
  rep = [self icon:@"repeat" size:20 x:w*.88 y:y+178 action:@selector(again)];
  for (UIButton *b in @[shuf, lyr, que, rep]) { b.bounds = CGRectMake(0, 0, 38, 38); b.layer.cornerRadius = 19; }
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]; pan.delegate = self; [self.view addGestureRecognizer:pan];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:@"track" object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; timer = [NSTimer scheduledTimerWithTimeInterval:.3 target:self selector:@selector(update) userInfo:nil repeats:YES]; [self update]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [timer invalidate]; }
// Background from the average colour of the cover's top and bottom halves.
- (void)colour:(UIImage *)image {
  unsigned char px[8] = {60,60,60,255, 30,30,30,255};
  if (image) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(px, 1, 2, 8, 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextSetInterpolationQuality(c, kCGInterpolationMedium);
    CGContextDrawImage(c, CGRectMake(0, 0, 1, 2), image.CGImage);
    CGContextRelease(c); CGColorSpaceRelease(cs);
  }
  NSMutableArray *m = [NSMutableArray array];
  for (int i = 0; i < 2; i++) { // darkened so white text stays readable
    CGFloat k = (i ? .35 : .65) / 255;
    [m addObject:(id)[UIColor colorWithRed:px[i*4]*k green:px[i*4+1]*k blue:px[i*4+2]*k alpha:1].CGColor];
  }
  grad.colors = m;
}
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (void)update {
  Player *p = [Player shared]; NSDictionary *t = p.track;
  if (![shown isEqual:t]) {
    BOOL animate = shown && t;
    shown = t; art.image = thumb.image = Art(t); lines = @[];
    title.text = t[@"title"] ?: @"Not Playing"; artist.text = t[@"artist"]; head.text = [NSString stringWithFormat:@"%@\n%@", title.text, t[@"artist"] ?: @""];
    if (animate) Slide(@[art, title, artist]);
    // Large cover and lyrics load off the main thread so the slide stays smooth.
    static dispatch_queue_t load; if (!load) load = dispatch_queue_create("nowplaying", NULL);
    dispatch_async(load, ^{
      UIImage *big = FullArt(t); NSString *s = LyricText(t); NSArray *parsed = s.length ? ParseLyrics(s) : @[];
      dispatch_async(dispatch_get_main_queue(), ^{
        if (shown != t) return;
        art.image = thumb.image = big; [self colour:big]; lines = parsed;
        if ([panel isKindOfClass:[LyricsVC class]]) { [self closePanel]; [self lyrics]; }
      });
    });
    [panel.tableView reloadData];
  }
  double time = CMTimeGetSeconds(p.av.currentTime), d = [t[@"duration"] doubleValue]; if (isnan(time)) time = 0;
  if (!bar.tracking) { bar.maximumValue = d; bar.value = time; }
  gone.text = [NSString stringWithFormat:@"%d:%02d", (int)time/60, (int)time%60];
  int rest = MAX(0, d-time); left.text = [NSString stringWithFormat:@"-%d:%02d", rest/60, rest%60];
  NSString *now = @""; for (NSDictionary *l in lines) if ([l[@"t"] doubleValue] >= 0 && [l[@"t"] doubleValue] <= time) now = l[@"s"];
  line.text = now.length ? [now stringByAppendingString:@"  ›"] : @"";
  [play setImage:Icon(p.track && !p.paused ? @"pause" : @"play", 42) forState:UIControlStateNormal];
  BOOL saved = [[D arrayForKey:@"loved"] containsObject:Id(t) ?: @""];
  for (NSArray *ids in [D dictionaryForKey:@"playlists"].allValues) if (Id(t) && [ids containsObject:Id(t)]) saved = YES;
  [star setImage:Icon(saved ? @"heartfill" : @"heart2", 22) forState:UIControlStateNormal];
  CGAffineTransform want = p.track && !p.paused ? CGAffineTransformIdentity : CGAffineTransformMakeScale(.72, .72);
  if (!CGAffineTransformEqualToTransform(art.transform, want)) [UIView animateWithDuration:.3 animations:^{ art.transform = want; }];
  art.hidden = title.hidden = artist.hidden = line.hidden = star.hidden = panel != nil;
  thumb.hidden = head.hidden = panel == nil;
  BOOL ly = [panel isKindOfClass:[LyricsVC class]];
  [lyr setImage:Icon(ly ? @"lyricsfill" : @"lyrics", 22) forState:UIControlStateNormal];
  NSArray *states = @[@[shuf, @(p.shuffle)], @[lyr, @(ly)], @[que, @([panel isKindOfClass:[QueueVC class]])], @[rep, @(p.again)]];
  for (NSArray *x in states) ((UIButton *)x[0]).backgroundColor = [x[1] boolValue] ? Accent() : [UIColor clearColor];
}
- (void)closePanel { [panel willMoveToParentViewController:nil]; [panel.view removeFromSuperview]; [panel removeFromParentViewController]; panel = nil; }
- (void)show:(UITableViewController *)v top:(CGFloat)top {
  BOOL same = [panel isKindOfClass:[v class]]; [self closePanel];
  if (!same) {
    panel = v; [self addChildViewController:v];
    v.view.frame = CGRectMake(0, top, self.view.bounds.size.width, self.view.bounds.size.height-250-top);
    v.view.alpha = 0; [self.view addSubview:v.view]; [v didMoveToParentViewController:self];
    [UIView animateWithDuration:.25 animations:^{ v.view.alpha = 1; }];
  }
  [self update];
}
- (void)lyrics { LyricsVC *v = [LyricsVC new]; v.lines = lines.count ? lines : ParseLyrics(@"No lyrics in this file."); [self show:v top:104]; }
- (void)queue { [self show:[QueueVC new] top:104]; }
- (void)shuf { [[Player shared] toggleShuffle]; [panel.tableView reloadData]; [self update]; }
- (void)again { [Player shared].again = ![Player shared].again; [self update]; }
- (void)love {
  if (!shown) return;
  NSString *x = Id(shown); NSArray *l = [D arrayForKey:@"loved"] ?: @[];
  NSString *lv = [l containsObject:x] ? @"Remove from Loved" : @"Loved";
  NSArray *names = [@[lv] arrayByAddingObjectsFromArray:[Playlists().allKeys arrayByAddingObject:@"New Playlist…"]];
  Sheet(self, @"Add to Playlist", names, ^(NSString *n) {
    void (^add)(NSString *) = ^(NSString *p) {
      NSArray *have = Playlists()[p] ?: @[];
      if (![have containsObject:x]) { // keep any iTunes songs already in the list
        NSMutableDictionary *m = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy];
        m[p] = [have arrayByAddingObject:x]; [D setObject:m forKey:@"playlists"];
      }
      Toast([@"Added to " stringByAppendingString:p]); [self update];
    };
    if ([n isEqual:lv]) {
      [D setObject:[l containsObject:x] ? [l filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", x]] : [l arrayByAddingObject:x] forKey:@"loved"];
      [self update];
    } else if ([n isEqual:@"New Playlist…"]) {
      UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
      [a addTextFieldWithConfigurationHandler:nil];
      [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *u) { if (a.textFields[0].text.length) add(a.textFields[0].text); }]];
      [self presentViewController:a animated:YES completion:nil];
    } else add(n);
  });
}
- (void)more {
  if (!shown) return; NSDictionary *t = shown;
  CardVC *c = [CardVC new]; c.name = t[@"title"]; c.image = Art(t); c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  c.items = @[@[@"Play Next", @"next", ^{ Enqueue(@[t], YES); }], @[@"Add to Queue", @"queue", ^{ Enqueue(@[t], NO); }], @[@"Sleep Timer", @"moon", ^{ [self sleep]; }]];
  [self presentViewController:c animated:YES completion:nil];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
  return ![t.view isKindOfClass:[UISlider class]] && !(panel && [t.view isDescendantOfView:panel.view]);
}
- (void)drag:(UIPanGestureRecognizer *)g {
  CGPoint m = [g translationInView:self.view.window], v = [g velocityInView:self.view.window];
  if (g.state == UIGestureRecognizerStateBegan) sideways = !panel && fabs(v.x) > fabs(v.y) && CGRectContainsPoint(art.frame, [g locationInView:self.view]);
  CGFloat y = MAX(0, m.y);
  if (sideways) {
    CGAffineTransform rest = [Player shared].paused ? CGAffineTransformMakeScale(.72, .72) : CGAffineTransformIdentity;
    if (g.state == UIGestureRecognizerStateChanged) art.transform = CGAffineTransformConcat(rest, CGAffineTransformMakeTranslation(m.x, 0));
    else if (g.state >= UIGestureRecognizerStateEnded) {
      if (g.state == UIGestureRecognizerStateEnded && (m.x < -60 || v.x < -600)) { art.transform = rest; [[Player shared] next]; }
      else if (g.state == UIGestureRecognizerStateEnded && (m.x > 60 || v.x > 600)) { art.transform = rest; [[Player shared] last]; }
      else [UIView animateWithDuration:.25 animations:^{ art.transform = rest; }];
    }
  } else if (g.state == UIGestureRecognizerStateChanged) self.view.transform = CGAffineTransformMakeTranslation(0, y);
  else if (g.state == UIGestureRecognizerStateEnded && (y > 140 || v.y > 800)) [self dismissViewControllerAnimated:YES completion:nil];
  else if (g.state >= UIGestureRecognizerStateEnded) [UIView animateWithDuration:.2 animations:^{ self.view.transform = CGAffineTransformIdentity; }];
}
- (void)seek { [[Player shared].av seekToTime:CMTimeMakeWithSeconds(bar.value, 600)]; }
- (void)prev { [[Player shared] prev]; }
- (void)next { [[Player shared] next]; }
- (void)toggle { [[Player shared] toggle]; }
- (void)sleep {
  Sheet(self, @"Sleep Timer", @[@"15 minutes", @"30 minutes", @"60 minutes", @"Off"], ^(NSString *n) {
    [Player shared].sleepAt = n.intValue ? [NSDate dateWithTimeIntervalSinceNow:n.intValue*60] : nil;
    Toast(n.intValue ? [@"Sleeping in " stringByAppendingString:n] : @"Sleep timer off");
  });
}
@end

@interface Mini : NSObject
@end
@implementation Mini { UIImageView *art; UILabel *label; UIButton *play; __weak UIViewController *host; }
- (instancetype)initIn:(UIViewController *)h {
  self = [super init]; host = h;
  CGRect r = UIScreen.mainScreen.bounds;
  UIVisualEffectView *v = Frost(CGRectMake(0, r.size.height-105, r.size.width, 56));
  Button(v.contentView, @"", 1, v.bounds, self, @selector(open));
  art = Cover(CGRectMake(12, 6, 44, 44)); [v.contentView addSubview:art];
  label = [[UILabel alloc] initWithFrame:CGRectMake(68, 6, r.size.width-170, 44)]; [v.contentView addSubview:label];
  play = Button(v.contentView, @"@play", 26, CGRectMake(r.size.width-96, 6, 44, 44), [Player shared], @selector(toggle));
  Button(v.contentView, @"@next", 24, CGRectMake(r.size.width-50, 6, 44, 44), [Player shared], @selector(next));
  for (NSNumber *dir in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
    UISwipeGestureRecognizer *g = [[UISwipeGestureRecognizer alloc] initWithTarget:[Player shared] action:dir.integerValue == UISwipeGestureRecognizerDirectionLeft ? @selector(next) : @selector(last)];
    g.direction = dir.integerValue; [v addGestureRecognizer:g];
  }
  [h.view addSubview:v];
  [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(update) userInfo:nil repeats:YES];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:@"track" object:nil];
  return self;
}
- (void)update { NSDictionary *t = [Player shared].track; if (![label.text isEqual:t[@"title"] ?: @"Not Playing"] || !art.image) {   BOOL changed = ![label.text isEqual:t[@"title"] ?: @"Not Playing"];
  label.text = t[@"title"] ?: @"Not Playing"; art.image = Art(t); if (changed && t) Slide(@[art, label]); } [play setImage:Icon([Player shared].track && ![Player shared].paused ? @"pause" : @"play", 26) forState:UIControlStateNormal]; }
- (void)open { NowVC *n = [NowVC new]; n.modalPresentationStyle = UIModalPresentationOverFullScreen; n.modalPresentationCapturesStatusBarAppearance = YES; [host presentViewController:n animated:YES completion:nil]; }
@end

static void Push(UIViewController *from, UIViewController *to) { [from.navigationController pushViewController:to animated:YES]; }
static void AddTo(NSString *name, NSString *ident) {
  NSMutableDictionary *p = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy];
  p[name] = [(p[name] ?: @[]) arrayByAddingObject:ident]; [D setObject:p forKey:@"playlists"];
}

static NSArray *Names(NSString *key) {
  if ([key isEqual:@"artist"]) {
    NSMutableSet *all = [NSMutableSet set];
    for (NSDictionary *t in Library) [all addObjectsFromArray:Artists(t)];
    return [all.allObjects sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
  }
  return [[[NSSet setWithArray:[Library valueForKey:key] ?: @[]] allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

@interface PickVC : UITableViewController
@property NSString *list;
@end
@implementation PickVC
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Add Songs"; self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return Library.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  c.textLabel.text = Library[i.row][@"title"]; c.detailTextLabel.text = Library[i.row][@"artist"];
  if ([Playlists()[self.list] containsObject:Id(Library[i.row])]) c.accessoryType = UITableViewCellAccessoryCheckmark;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  if (![Playlists()[self.list] containsObject:Id(Library[i.row])]) AddTo(self.list, Id(Library[i.row]));
  [t reloadData];
}
@end

// Any list of songs; source() supplies them. header = playlist/album/artist page.
@interface SongsVC : UITableViewController <UISearchBarDelegate>
@property (copy) NSArray *(^source)(NSString *query);
@property BOOL search, header, album, person;
@end
static SongsVC *Group(NSString *key, NSString *value);
@implementation SongsVC { NSArray *rows; NSString *query; BOOL built; UIColor *tinted; }
- (void)viewDidLoad {
  [super viewDidLoad];
  if (self.search) { UISearchBar *s = [UISearchBar new]; s.delegate = self; s.placeholder = @"Your Library"; s.showsCancelButton = YES; self.navigationItem.titleView = s; self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag; }
  for (NSNumber *d in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
    UISwipeGestureRecognizer *g = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)]; g.direction = d.integerValue; [self.tableView addGestureRecognizer:g];
  }
  [self.tableView addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hold:)]];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:@"lib" object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self reload]; }
- (void)searchBar:(UISearchBar *)b textDidChange:(NSString *)s { query = s; built = NO; [self reload]; }
- (void)searchBarCancelButtonClicked:(UISearchBar *)b { b.text = query = @""; [b resignFirstResponder]; built = NO; [self reload]; self.tabBarController.selectedIndex = 0; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)b { [b resignFirstResponder]; }
- (void)reload {
  NSArray *now = self.source(query ?: @"");
  if (built && [now isEqual:rows] && [tinted isEqual:Accent()]) return;
  tinted = Accent();
  built = YES; rows = now;
  self.tableView.tableHeaderView = self.search ? [self matches] : [self top];
  self.tableView.tableFooterView = self.album || self.person ? [self others] : [[UIView alloc] initWithFrame:CGRectMake(0,0,1,56)];
  [self.tableView reloadData];
}
- (UIView *)top {
  CGFloat y = self.header ? 152 : 8;
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0,0,320,y+46)];
  if (self.header) {
    UIImageView *c = Cover(CGRectMake(14,10,132,132)); c.image = Collage(rows); [v addSubview:c];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(160,12,148,52)]; l.text = self.title; l.numberOfLines = 2; l.font = [UIFont boldSystemFontOfSize:19]; [v addSubview:l];
    if (self.album) { UILabel *a = [[UILabel alloc] initWithFrame:CGRectMake(160,66,148,22)]; a.text = rows.firstObject[@"artist"]; a.textColor = self.view.tintColor; [v addSubview:a]; Button(v, @"", 1, a.frame, self, @selector(artistPage)); }
    UIButton *more = Button(v, @"•••", 13, CGRectMake(276,112,30,30), self, @selector(more));
    more.backgroundColor = self.view.tintColor; more.tintColor = [UIColor whiteColor]; more.layer.cornerRadius = 15;
  }
  NSArray *b = @[@[@"Play", @"play", NSStringFromSelector(@selector(playAll))], @[@"Shuffle", @"shuffle", NSStringFromSelector(@selector(shuffleAll))]];
  for (int i = 0; i < 2; i++) {
    UIButton *x = Button(v, b[i][0], 15, CGRectMake(14+i*150, y, 142, 34), self, NSSelectorFromString(b[i][2]));
    [x setImage:Icon(b[i][1], 18) forState:UIControlStateNormal];
    x.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 0); x.backgroundColor = [UIColor colorWithWhite:.94 alpha:1]; x.layer.cornerRadius = 8;
  }
  return v;
}
- (void)playAll { [Player shared].shuffle = NO; if (rows.count) [[Player shared] play:rows at:0]; }
- (UIView *)strip:(NSString *)heading names:(NSArray *)names key:(NSString *)key y:(CGFloat)y {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0,y,320,212)];
  UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(14,12,292,28)]; h.text = heading; h.font = [UIFont boldSystemFontOfSize:20]; [v addSubview:h];
  UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0,46,320,160)]; [v addSubview:sc];
  NSUInteger n = MIN(names.count, 10); sc.contentSize = CGSizeMake(14+n*134, 160);
  for (NSUInteger i = 0; i < n; i++) {
    UIButton *b = Button(sc, @"", 1, CGRectMake(14+i*134,0,122,150), self, @selector(other:));
    b.accessibilityLabel = names[i]; b.accessibilityValue = key;
    UIImageView *c = Cover(CGRectMake(0,0,122,122)); c.image = Art([Library filteredArrayUsingPredicate:Match(key, names[i])].firstObject); [b addSubview:c];
    if ([key isEqual:@"artist"]) c.layer.cornerRadius = 61;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0,126,122,20)]; l.text = names[i]; l.font = [UIFont systemFontOfSize:13]; [b addSubview:l];
  }
  return v;
}
- (UIView *)others {
  NSString *artist = self.person ? self.title : Artists(rows.firstObject).firstObject;
  NSMutableArray *names = [[[NSSet setWithArray:[[Library filteredArrayUsingPredicate:Match(@"artist", artist ?: @"")] valueForKey:@"album"]] allObjects] mutableCopy];
  if (self.album) [names removeObject:self.title];
  BOOL same = names.count > 0;
  if (!same) { [names addObjectsFromArray:Names(@"album")]; [names removeObject:self.title]; }
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0,0,320,268)];
  [v addSubview:[self strip:self.person ? @"Albums" : same ? [@"More by " stringByAppendingString:artist] : @"Other Albums" names:names key:@"album" y:0]];
  return v;
}
- (UIView *)matches {
  if (!query.length) return nil;
  UIView *v = [UIView new]; CGFloat y = 0;
  for (NSString *key in @[@"artist", @"album"]) {
    NSArray *m = [Names(key) filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self CONTAINS[cd] %@", query]];
    if (!m.count) continue;
    [v addSubview:[self strip:[key isEqual:@"artist"] ? @"Artists" : @"Albums" names:m key:key y:y]]; y += 212;
  }
  v.frame = CGRectMake(0, 0, 320, y); return v;
}
- (void)other:(UIButton *)b { [self.navigationController pushViewController:Group(b.accessibilityValue, b.accessibilityLabel) animated:YES]; }
- (void)goArtist:(NSDictionary *)t {
  NSArray *names = Artists(t);
  void (^go)(NSString *) = ^(NSString *n) { [self.navigationController pushViewController:Group(@"artist", n) animated:YES]; };
  if (names.count == 1) go(names[0]); else Sheet(self, @"Artists", names, go);
}
- (void)artistPage { [self goArtist:rows.firstObject]; }
- (BOOL)isList { return !self.search && !self.album && !self.person && Playlists()[self.title] != nil; }
- (void)seed {
  NSMutableDictionary *p = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy];
  p[self.title] = [rows valueForKeyPath:@"url.absoluteString"]; [D setObject:p forKey:@"playlists"];
}
- (void)editLayout {
  [self seed]; [self.tableView setEditing:YES animated:YES];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(finish)];
}
- (void)finish { [self seed]; [self.tableView setEditing:NO animated:YES]; self.navigationItem.rightBarButtonItem = nil; built = NO; [self reload]; }
- (void)addSongs {
  [self seed]; PickVC *v = [PickVC new]; v.list = self.title;
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)i { return t.editing ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)i { return t.editing; }
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
  NSMutableArray *m = [rows mutableCopy]; id x = m[a.row]; [m removeObjectAtIndex:a.row]; [m insertObject:x atIndex:b.row]; rows = m;
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)i {
  NSMutableArray *m = [rows mutableCopy]; [m removeObjectAtIndex:i.row]; rows = m;
  [t deleteRowsAtIndexPaths:@[i] withRowAnimation:UITableViewRowAnimationAutomatic];
}
- (void)alert:(NSString *)title message:(NSString *)msg actions:(NSArray *)actions {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
  for (UIAlertAction *x in actions) [a addAction:x];
  [self presentViewController:a animated:YES completion:nil];
}
- (void)convert:(NSDictionary *)t remove:(BOOL)remove {
  UIAlertController *wait = [UIAlertController alertControllerWithTitle:@"Converting…" message:@"Keep the app open." preferredStyle:UIAlertControllerStyleAlert];
  [self presentViewController:wait animated:YES completion:^{
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    ConvertTrack(t[@"url"], ^(NSString *path) {
      [UIApplication sharedApplication].idleTimerDisabled = NO;
      [wait dismissViewControllerAnimated:YES completion:^{
        if (!path) { [self alert:@"Conversion failed" message:@"Your original file was not touched." actions:@[[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]]]; return; }
        NSMutableDictionary *n = [t mutableCopy]; n[@"url"] = [NSURL fileURLWithPath:path];
        if (remove) {
          NSString *a = Id(t), *b = Id(n);
          NSArray *(^swap)(NSArray *) = ^(NSArray *ids) { NSMutableArray *m = [ids ?: @[] mutableCopy]; for (NSUInteger k = 0; k < m.count; k++) if ([m[k] isEqual:a]) m[k] = b; return (NSArray *)m; };
          NSMutableDictionary *p = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy];
          for (NSString *k in p.allKeys) p[k] = swap(p[k]);
          [D setObject:p forKey:@"playlists"]; [D setObject:swap([D arrayForKey:@"loved"]) forKey:@"loved"];
          [[NSFileManager defaultManager] removeItemAtURL:t[@"url"] error:nil];
        }
        [[Player shared] play:@[n] at:0]; Scan(NO);
      }];
    });
  }];
}
- (void)choose:(NSInteger)row {
  NSDictionary *t = rows[row]; NSURL *u = t[@"url"]; NSString *ext = u.pathExtension.lowercaseString;
  if (!u.isFileURL || !([ext isEqual:@"flac"] || [ext isEqual:@"opus"])) { [[Player shared] play:rows at:row]; return; }
  NSArray *list = rows;
  [self alert:@"Convert this song?" message:@"AAC 320 kbps (.m4a) plays natively on this iPhone. It is lossy, so some FLAC quality is lost for good if you delete the original." actions:@[
    [UIAlertAction actionWithTitle:@"Convert and Delete Original" style:UIAlertActionStyleDestructive handler:^(id x) { [self convert:t remove:YES]; }],
    [UIAlertAction actionWithTitle:@"Convert and Keep Original" style:UIAlertActionStyleDefault handler:^(id x) { [self convert:t remove:NO]; }],
    [UIAlertAction actionWithTitle:@"Play Without Converting" style:UIAlertActionStyleDefault handler:^(id x) { [[Player shared] play:list at:row]; }],
    [UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]]];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return rows.count; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { return 60; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"s"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"s"];
  NSDictionary *x = rows[i.row];
  c.contentView.transform = CGAffineTransformIdentity;
  c.imageView.image = Row(x); c.textLabel.text = x[@"title"]; c.detailTextLabel.text = x[@"artist"]; c.detailTextLabel.textColor = [UIColor grayColor];
  return c;
}
- (void)shuffleAll {
  NSMutableArray *a = [rows mutableCopy];
  for (NSUInteger i = a.count; i > 1; i--) [a exchangeObjectAtIndex:i-1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
  [Player shared].shuffle = YES; if (a.count) [[Player shared] play:a at:0];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  [self choose:i.row];
}
- (void)swiped:(UISwipeGestureRecognizer *)g {
  NSIndexPath *i = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (!i || self.tableView.editing) return;
  BOOL next = g.direction == UISwipeGestureRecognizerDirectionRight;
  Enqueue(@[rows[i.row]], next);
  UITableViewCell *c = [self.tableView cellForRowAtIndexPath:i];
  UILabel *tag = [[UILabel alloc] initWithFrame:CGRectMake(next ? 0 : c.bounds.size.width-110, 0, 110, c.bounds.size.height)];
  tag.text = next ? @"Play Next" : @"Add to Queue"; tag.textAlignment = NSTextAlignmentCenter; tag.textColor = [UIColor whiteColor]; tag.font = [UIFont boldSystemFontOfSize:13];
  tag.backgroundColor = next ? [UIColor colorWithRed:.37 green:.34 blue:.84 alpha:1] : [UIColor colorWithRed:.95 green:.62 blue:.07 alpha:1];
  [c insertSubview:tag belowSubview:c.contentView]; c.contentView.backgroundColor = [UIColor whiteColor];
  [UIView animateWithDuration:.2 animations:^{ c.contentView.transform = CGAffineTransformMakeTranslation(next ? 110 : -110, 0); } completion:^(BOOL f) {
    [UIView animateWithDuration:.25 delay:.25 options:0 animations:^{ c.contentView.transform = CGAffineTransformIdentity; } completion:^(BOOL g) { [tag removeFromSuperview]; }];
  }];
  Toast(next ? @"Playing next" : @"Added to queue");
}
- (void)card:(NSString *)name tracks:(NSArray *)tracks {
  if (!tracks.count && ![self isList]) return;
  NSString *ident = tracks.count ? Id(tracks[0]) : @""; BOOL one = tracks.count == 1;
  NSArray *loved = [D arrayForKey:@"loved"] ?: @[]; BOOL is = [loved containsObject:ident];
  NSMutableArray *items = [@[@[@"Play", @"play", ^{ [[Player shared] play:tracks at:0]; }],
    @[@"Play Next", @"next", ^{ Enqueue(tracks, YES); }], @[@"Add to Queue", @"queue", ^{ Enqueue(tracks, NO); }],
    @[@"Add to a Playlist…", @"library", ^{
      Sheet(self, @"Add to Playlist", [([[D dictionaryForKey:@"playlists"] allKeys] ?: @[]) arrayByAddingObject:@"New Playlist…"], ^(NSString *n) {
        void (^add)(NSString *) = ^(NSString *p) { for (NSDictionary *t in tracks) AddTo(p, Id(t)); };
        if (![n isEqual:@"New Playlist…"]) { add(n); return; }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:nil];
        [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { if (a.textFields[0].text.length) add(a.textFields[0].text); }]];
        [self presentViewController:a animated:YES completion:nil];
      });
    }]] mutableCopy];
  if (one) [items addObject:@[is ? @"Unlove" : @"Love", @"heart", ^{
    [D setObject:is ? [loved filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", ident]] : [loved arrayByAddingObject:ident] forKey:@"loved"]; [self reload]; }]];
  if (one) [items addObject:@[@"Go to Artist", @"search", ^{ [self goArtist:tracks[0]]; }]];
  if (!one && [self isList]) [items addObjectsFromArray:@[@[@"Edit Layout", @"settings", ^{ [self editLayout]; }], @[@"Add Songs", @"addlist", ^{ [self addSongs]; }]]];
  CardVC *c = [CardVC new]; c.name = name; c.image = Collage(tracks); c.items = items;
  c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  [self.tabBarController presentViewController:c animated:YES completion:nil];
}
- (void)more { [self card:self.title tracks:rows]; }
- (void)hold:(UILongPressGestureRecognizer *)g {
  NSIndexPath *i = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (g.state == UIGestureRecognizerStateBegan && i) [self card:rows[i.row][@"title"] tracks:@[rows[i.row]]];
}
@end
static SongsVC *Songs(NSString *title, NSArray *(^source)(NSString *)) { SongsVC *v = [SongsVC new]; v.title = title; v.source = source; v.header = ![@[@"Songs", @"Search", @"Recently Added"] containsObject:title]; return v; }
static SongsVC *Group(NSString *key, NSString *value) {
  SongsVC *v = Songs(value, ^(NSString *q) { return [Library filteredArrayUsingPredicate:Match(key, value)]; });
  v.header = YES; v.album = [key isEqual:@"album"]; v.person = [key isEqual:@"artist"]; return v;
}

@interface AlbumsVC : UICollectionViewController
@end
@implementation AlbumsVC { NSArray *names; }
- (instancetype)init {
  UICollectionViewFlowLayout *l = [UICollectionViewFlowLayout new];
  l.itemSize = CGSizeMake(138, 176); l.sectionInset = UIEdgeInsetsMake(14, 14, 70, 14); l.minimumLineSpacing = 14;
  return [super initWithCollectionViewLayout:l];
}
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Albums"; self.collectionView.backgroundColor = [UIColor whiteColor]; [self.collectionView registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"a"]; names = Names(@"album"); }
- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)s { return names.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)i {
  UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"a" forIndexPath:i];
  [cell.contentView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
  UIImageView *v = Cover(CGRectMake(0, 0, 138, 138));
  v.image = Art([Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"album == %@", names[i.item]]].firstObject);
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 142, 138, 30)]; l.text = names[i.item]; l.font = [UIFont systemFontOfSize:14];
  [cell.contentView addSubview:v]; [cell.contentView addSubview:l]; return cell;
}
- (void)collectionView:(UICollectionView *)c didSelectItemAtIndexPath:(NSIndexPath *)i { Push(self, Group(@"album", names[i.item])); }
@end

// Library menu, artist list and playlist list.
@interface MenuVC : UITableViewController
@property NSString *kind;
@end
@implementation MenuVC { NSArray *rows; NSMutableArray *taps; NSString *stamp; }
- (void)viewDidLoad { [super viewDidLoad]; [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:@"lib" object:nil]; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { return [self.kind isEqual:@"Playlists"] ? 68 : 44; }
- (void)tile:(UIButton *)b { Push(self, taps[b.tag]); }
- (CGFloat)section:(NSString *)title items:(NSArray *)items in:(UIView *)box y:(CGFloat)y {
  UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(14, y+16, 290, 30)]; h.text = title; h.font = [UIFont boldSystemFontOfSize:22]; [box addSubview:h];
  y += 56;
  for (NSUInteger i = 0; i < items.count; i++) {
    NSDictionary *x = items[i];
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(14 + (i%2)*154, y + (i/2)*174, 138, 168);
    UIImageView *c = Cover(CGRectMake(0, 0, 138, 138)); c.image = x[@"art"]; [b addSubview:c];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 142, 138, 22)]; l.text = x[@"name"]; l.font = [UIFont systemFontOfSize:14]; [b addSubview:l];
    b.tag = taps.count; [taps addObject:x[@"page"]];
    [b addTarget:self action:@selector(tile:) forControlEvents:UIControlEventTouchUpInside]; [box addSubview:b];
  }
  return y + ((items.count+1)/2)*174;
}
- (void)refresh {
  if ([self.kind isEqual:@"Artists"]) rows = Names(@"artist");
  else if ([self.kind isEqual:@"Playlists"]) rows = [Playlists().allKeys sortedArrayUsingSelector:@selector(compare:)];
  else rows = @[@"Playlists", @"Loved", @"Artists", @"Albums", @"Songs"];
  NSString *now = [NSString stringWithFormat:@"%p %@ %@", Library, Playlists(), Accent()];
  if ([now isEqual:stamp]) return;
  stamp = now;
  [self.tableView reloadData];
  if (self.kind) return;
  taps = [NSMutableArray array];
  NSMutableArray *recent = [NSMutableArray array], *lists = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
  for (NSDictionary *t in [Library sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"added" ascending:NO]]]) {
    if (recent.count == 6) break;
    if ([seen containsObject:t[@"album"]]) continue;
    [seen addObject:t[@"album"]];
    [recent addObject:@{@"name": t[@"album"], @"art": Art(t) ?: [UIImage new], @"page": Group(@"album", t[@"album"])}];
  }
  for (NSString *n in [Playlists().allKeys sortedArrayUsingSelector:@selector(compare:)])
    [lists addObject:@{@"name": n, @"art": Collage(Tracks(Playlists()[n])) ?: [UIImage new],
      @"page": Songs(n, ^(NSString *q) { return Tracks(Playlists()[n]); })}];
  UIView *box = [UIView new];
  CGFloat y = [self section:@"Recently Added" items:recent in:box y:0];
  y = [self section:@"Playlists" items:lists in:box y:y];
  box.frame = CGRectMake(0, 0, 320, y + 66);
  self.tableView.tableFooterView = box;
}
- (void)viewWillAppear:(BOOL)a {
  [super viewWillAppear:a];
  [self refresh];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = rows[i.row]; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  if ([self.kind isEqual:@"Playlists"]) c.imageView.image = Fit(Collage(Tracks(Playlists()[rows[i.row]])), 56);
  if (!self.kind) { c.textLabel.font = [UIFont systemFontOfSize:21]; c.textLabel.textColor = t.tintColor; }
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  NSString *n = rows[i.row];
  if ([self.kind isEqual:@"Artists"]) Push(self, Group(@"artist", n));
  else if ([self.kind isEqual:@"Playlists"]) Push(self, Songs(n, ^(NSString *q) { return Tracks(Playlists()[n]); }));
  else if ([n isEqual:@"Playlists"] || [n isEqual:@"Artists"]) { MenuVC *v = [MenuVC new]; v.kind = v.title = n; Push(self, v); }
  else if ([n isEqual:@"Albums"]) Push(self, [AlbumsVC new]);
  else if ([n isEqual:@"Loved"]) Push(self, Songs(n, ^(NSString *q) { return Tracks([D arrayForKey:@"loved"]); }));
  else if ([n isEqual:@"Songs"]) Push(self, Songs(n, ^(NSString *q) { return (NSArray *)Library; }));
  else Push(self, Songs(n, ^(NSString *q) {
    NSArray *a = [Library sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"added" ascending:NO]]];
    return [a subarrayWithRange:NSMakeRange(0, MIN(a.count, 50))];
  }));
}
@end

@interface FolderVC : UITableViewController
@property NSString *path;
@end
@implementation FolderVC { NSMutableArray *dirs; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = self.path.lastPathComponent; dirs = [NSMutableArray array];
  for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.path error:nil]) {
    BOOL d = NO; [[NSFileManager defaultManager] fileExistsAtPath:[self.path stringByAppendingPathComponent:n] isDirectory:&d];
    if (d) [dirs addObject:n];
  }
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Use this" style:UIBarButtonItemStyleDone target:self action:@selector(use)];
}
- (void)use { [D setObject:[([D arrayForKey:@"folders"] ?: @[]) arrayByAddingObject:self.path] forKey:@"folders"]; LoadLibrary(); [self.navigationController popToRootViewControllerAnimated:YES]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return dirs.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = dirs[i.row]; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  FolderVC *v = [FolderVC new]; v.path = [self.path stringByAppendingPathComponent:dirs[i.row]];
  [self.navigationController pushViewController:v animated:YES];
}
@end

@interface SettingsVC : UITableViewController
@end
@implementation SettingsVC
- (NSArray *)items { return @[@"Add music folder", @"Last.fm API key and secret", @"Last.fm login", @"ListenBrainz token", @"Remove all folders", @"Rescan library", @"Force rescan (rebuild cache)", @"Accent color"]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 8; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = [self items][i.row]; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  if (i.row == 0) { FolderVC *v = [FolderVC new]; v.path = @"/var/mobile"; [self.navigationController pushViewController:v animated:YES]; return; }
  if (i.row == 7) {
    Sheet(self, @"Accent color", AccentNames(), ^(NSString *n) {
      [D setInteger:[AccentNames() indexOfObject:n] forKey:@"accent"];
      [UIApplication sharedApplication].keyWindow.tintColor = Accent();
      [[NSNotificationCenter defaultCenter] postNotificationName:@"lib" object:nil];
    });
    return;
  }
  if (i.row >= 4) { if (i.row == 4) [D removeObjectForKey:@"folders"]; Scan(i.row == 6); return; }
  UIAlertController *a = [UIAlertController alertControllerWithTitle:[self items][i.row] message:nil preferredStyle:UIAlertControllerStyleAlert];
  NSArray *hints = i.row == 1 ? @[@"API key", @"Shared secret"] : i.row == 2 ? @[@"Username", @"Password"] : @[@"User token"];
  for (NSString *h in hints) [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = h; f.secureTextEntry = [h isEqual:@"Password"]; f.autocorrectionType = UITextAutocorrectionTypeNo; f.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
    NSString *one = a.textFields[0].text, *two = a.textFields.count > 1 ? a.textFields[1].text : @"";
    if (i.row == 1) { [D setObject:one forKey:@"key"]; [D setObject:two forKey:@"secret"]; }
    else if (i.row == 3) { [D setObject:one forKey:@"lb"]; FlushScrobbles(); }
    else LastFMLogin(one, two, ^(BOOL ok) {
      UIAlertController *r = [UIAlertController alertControllerWithTitle:ok ? @"Logged in" : @"Login failed" message:nil preferredStyle:UIAlertControllerStyleAlert];
      [r addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
      [self presentViewController:r animated:YES completion:nil];
    });
  }]];
  [self presentViewController:a animated:YES completion:nil];
}
@end

@interface App : UIResponder <UIApplicationDelegate>
@property UIWindow *window;
@end
@implementation App
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)o {
  [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
  [[AVAudioSession sharedInstance] setActive:YES error:nil];
  [app beginReceivingRemoteControlEvents];
  Library = [NSMutableArray array];
  SongsVC *search = Songs(@"Search", ^(NSString *q) { return [Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"title CONTAINS[cd] %@ OR artist CONTAINS[cd] %@ OR album CONTAINS[cd] %@", q, q, q]]; });
  search.search = YES;
  MenuVC *lib = [MenuVC new]; lib.title = @"Library";
  SettingsVC *set = [SettingsVC new]; set.title = @"Settings";
  NSMutableArray *tabs = [NSMutableArray array];
  for (UIViewController *v in @[lib, search, set]) [tabs addObject:[[UINavigationController alloc] initWithRootViewController:v]];
  UITabBarController *tc = [UITabBarController new]; tc.viewControllers = tabs;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.tintColor = Accent();
  self.window.rootViewController = tc; [self.window makeKeyAndVisible];
  NSArray *icons = @[@"library", @"search", @"settings"];
  for (int i = 0; i < 3; i++) ((UIViewController *)tabs[i]).tabBarItem = [[UITabBarItem alloc] initWithTitle:@[@"Library", @"Search", @"Settings"][i] image:Icon(icons[i], 25) tag:i];
  for (NSNumber *dir in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
    UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipe:)];
    sw.direction = dir.integerValue; sw.delegate = (id<UIGestureRecognizerDelegate>)self; [tc.view addGestureRecognizer:sw];
  }
  static Mini *mini; mini = [[Mini alloc] initIn:tc];
  [MPMediaLibrary requestAuthorization:^(MPMediaLibraryAuthorizationStatus s) { LoadLibrary(); }];
  FlushScrobbles();
  return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
  BOOL cell = NO;
  for (UIView *v = touch.view; v; v = v.superview) if ([v isKindOfClass:[UIVisualEffectView class]]) return NO;
  for (UIView *v = touch.view; v; v = v.superview) {
    if ([v isKindOfClass:[UIScrollView class]] && v.frame.size.height == 160) return NO;
    if ([v isKindOfClass:[UITableViewCell class]]) cell = YES;
    if (cell && [v isKindOfClass:[UITableView class]]) return ![((UITableView *)v).dataSource isKindOfClass:[SongsVC class]];
  }
  return YES;
}
- (void)swipe:(UISwipeGestureRecognizer *)g {
  UITabBarController *tc = (UITabBarController *)self.window.rootViewController;
  NSInteger n = tc.selectedIndex + (g.direction == UISwipeGestureRecognizerDirectionLeft ? 1 : -1);
  if (tc.presentedViewController || n < 0 || n >= (NSInteger)tc.viewControllers.count) return;
  [UIView transitionWithView:tc.view duration:.2 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ tc.selectedIndex = n; } completion:nil];
}
@end
int main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"App"); } }
