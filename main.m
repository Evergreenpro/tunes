#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreText/CoreText.h>
#import "Audio.h"
#import "Scrobbler.h"
#define D [NSUserDefaults standardUserDefaults]
static NSMutableArray *Library;
static NSDictionary *TunesLists;
static NSDictionary *Playlists(void) {
  NSMutableDictionary *m = [TunesLists ?: @{} mutableCopy];
  [m addEntriesFromDictionary:[D dictionaryForKey:@"playlists"] ?: @{}];
  return m;
}
// Material Symbols Rounded (Apache 2.0), the subset Mornye ships.
static UIImage *Icon(NSString *n, CGFloat size) {
  NSDictionary *codes = @{@"play":@0xe037, @"pause":@0xe034, @"next":@0xe044, @"prev":@0xe045, @"shuffle":@0xe043, @"lyrics":@0xec0b, @"queue":@0xe03d, @"search":@0xef7a, @"library":@0xe030, @"settings":@0xe8b8, @"moon":@0xf159, @"heart":@0xe87e};
  static NSArray *fd; if (!fd) fd = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)[[NSBundle mainBundle] URLForResource:@"MornyeSymbolsRounded" withExtension:@"ttf"]));
  UIFont *f = CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)fd.firstObject, size*1.1, NULL));
  unichar c = [codes[n] unsignedShortValue];
  NSString *g = [NSString stringWithCharacters:&c length:1];
  NSDictionary *at = @{NSFontAttributeName: f};
  CGSize z = [g sizeWithAttributes:at];
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
  [g drawAtPoint:CGPointMake((size-z.width)/2, (size-z.height)/2) withAttributes:at];
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  return [i imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}
static void LoadLibrary(void) {
  NSArray *folders = [D arrayForKey:@"folders"];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (MPMediaItem *i in [MPMediaQuery songsQuery].items) {
      if (!i.assetURL || i.hasProtectedAsset) continue;
      NSMutableDictionary *t = [@{@"url": i.assetURL, @"title": i.title ?: @"Unknown", @"artist": i.artist ?: @"Unknown Artist",
        @"album": i.albumTitle ?: @"Unknown Album", @"duration": @(i.playbackDuration), @"added": i.dateAdded ?: [NSDate distantPast]} mutableCopy];
      if (i.artwork) t[@"item"] = i;
      all[i.assetURL.absoluteString] = t;
    }
    NSMutableDictionary *lists = [NSMutableDictionary dictionary];
    for (MPMediaPlaylist *pl in [MPMediaQuery playlistsQuery].collections) {
      NSString *name = [pl valueForProperty:MPMediaPlaylistPropertyName];
      if (name) lists[name] = [pl.items valueForKeyPath:@"assetURL.absoluteString"];
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in folders) for (NSString *p in [fm enumeratorAtPath:dir]) @autoreleasepool {
      NSString *full = [dir stringByAppendingPathComponent:p];
      NSMutableDictionary *t = [TrackFromFile(full) mutableCopy];
      if (!t) continue;
      t[@"added"] = [fm attributesOfItemAtPath:full error:nil].fileModificationDate ?: [NSDate distantPast];
      all[[t[@"url"] absoluteString]] = t;
    }
    NSArray *a = [all.allValues sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]]];
    dispatch_async(dispatch_get_main_queue(), ^{ TunesLists = lists; Library = [a mutableCopy]; [[NSNotificationCenter defaultCenter] postNotificationName:@"lib" object:nil]; });
  });
}
static NSString *Id(NSDictionary *t) { return [t[@"url"] absoluteString]; }
static UIImage *Art(NSDictionary *t) {
  if (!t) return nil;
  static NSCache *cache; if (!cache) { cache = [NSCache new]; cache.countLimit = 60; }
  UIImage *i = [cache objectForKey:Id(t)];
  if (i) return i;
  NSURL *u = t[@"url"];
  if (t[@"item"]) i = [((MPMediaItem *)t[@"item"]).artwork imageWithSize:CGSizeMake(500, 500)];
  else if (t[@"art"]) i = [UIImage imageWithData:t[@"art"]];
  else if (u.isFileURL) i = [UIImage imageWithContentsOfFile:[u.path.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"cover.jpg"]];
  if (i) [cache setObject:i forKey:Id(t)];
  return i;
}
static NSArray *Tracks(NSArray *ids) {
  NSDictionary *m = [NSDictionary dictionaryWithObjects:Library forKeys:[Library valueForKeyPath:@"url.absoluteString"]];
  return [[m objectsForKeys:ids ?: @[] notFoundMarker:@0] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != 0"]];
}

@interface Player : NSObject
@property AVPlayer *av; @property NSArray *queue; @property NSInteger index;
@property double played; @property long started; @property BOOL done, shuffle; @property NSInteger gen; @property NSDate *sleepAt;
@end
@implementation Player
+ (Player *)shared { static Player *p; if (!p) p = [Player new]; return p; }
- (instancetype)init {
  self = [super init];
  self.av = [AVPlayer new];
  [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(next) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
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
  self.queue = q; self.index = i;
  [self.av pause]; [self.av replaceCurrentItemWithPlayerItem:nil];
  self.played = 0; self.done = NO; self.started = time(NULL);
  static dispatch_queue_t work; if (!work) work = dispatch_queue_create("decode", NULL);
  NSInteger g = ++self.gen; NSURL *src = self.track[@"url"];
  UIBackgroundTaskIdentifier bg = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:nil];
  dispatch_async(work, ^{
    NSURL *u = g == self.gen ? PlayableURL(src) : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g == self.gen && u) { [self.av replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithURL:u]]; [self.av play]; [self info]; }
      [[UIApplication sharedApplication] endBackgroundTask:bg];
    });
  });
}
- (void)step:(NSInteger)n {
  NSInteger c = self.queue.count; if (!c) return;
  [self play:self.queue at:self.shuffle ? arc4random_uniform((uint32_t)c) : (self.index + n + c) % c];
}
- (void)next { [self step:1]; }
- (void)prev { [self step:-1]; }
- (void)toggle { if (self.av.rate > 0) [self.av pause]; else [self.av play]; [self info]; }
- (void)tick {
  if (self.sleepAt && self.sleepAt.timeIntervalSinceNow <= 0) { [self.av pause]; self.sleepAt = nil; }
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
  NSMutableArray *a = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
  for (NSDictionary *t in tracks) {
    if (a.count == 4) break;
    UIImage *i = [seen containsObject:t[@"album"]] ? nil : Art(t);
    if (i) { [a addObject:i]; [seen addObject:t[@"album"]]; }
  }
  if (a.count < 4) return a.firstObject;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(300,300), YES, 1);
  for (int i = 0; i < 4; i++) [a[i] drawInRect:CGRectMake((i%2)*150, (i/2)*150, 150, 150)];
  UIImage *o = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); return o;
}

// Bottom card like the stock action sheet. Each item: @[title, icon, block].
@interface CardVC : UIViewController
@property NSString *name; @property UIImage *image; @property NSArray *items;
@end
@implementation CardVC
- (void)viewDidLoad {
  [super viewDidLoad];
  CGSize z = UIScreen.mainScreen.bounds.size; CGFloat w = z.width-16, h = 90 + self.items.count*50;
  self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:.3];
  UIVisualEffectView *card = Frost(CGRectMake(8, z.height-h-70, w, h)), *no = Frost(CGRectMake(8, z.height-62, w, 54));
  for (UIView *v in @[card, no]) { v.layer.cornerRadius = 12; v.clipsToBounds = YES; [self.view addSubview:v]; }
  UIImageView *c = Cover(CGRectMake(14, 12, 66, 66)); c.image = self.image; [card.contentView addSubview:c];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(94, 20, w-104, 50)]; l.text = self.name; l.font = [UIFont boldSystemFontOfSize:18]; l.numberOfLines = 2; [card.contentView addSubview:l];
  for (NSUInteger i = 0; i < self.items.count; i++) {
    UIButton *b = Button(card.contentView, self.items[i][0], 19, CGRectMake(0, 90+i*50, w, 50), self, @selector(tap:));
    b.tag = i; b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft; b.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 0);
    UIImageView *ic = [[UIImageView alloc] initWithImage:Icon(self.items[i][1], 26)]; ic.frame = CGRectMake(w-44, 12, 26, 26); [b addSubview:ic];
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

@interface LyricsVC : UITableViewController
@property NSArray *lines;
@end
@implementation LyricsVC { NSInteger current; NSTimer *timer; }
- (void)viewDidLoad {
  [super viewDidLoad]; self.title = @"Lyrics"; current = -1;
  self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; self.tableView.estimatedRowHeight = 60; self.tableView.rowHeight = UITableViewAutomaticDimension;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; timer = [NSTimer scheduledTimerWithTimeInterval:.1 target:self selector:@selector(tick) userInfo:nil repeats:YES]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [timer invalidate]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.lines.count; }
- (void)style:(UITableViewCell *)c row:(NSInteger)i {
  NSDictionary *l = self.lines[i]; BOOL now = i == current, synced = [l[@"t"] doubleValue] >= 0;
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:l[@"s"] attributes:@{NSForegroundColorAttributeName: !synced || now ? [UIColor blackColor] : [UIColor colorWithWhite:.65 alpha:1]}];
  if (now && [l[@"w"] count]) {
    double time = CMTimeGetSeconds([Player shared].av.currentTime); NSUInteger sung = 0;
    NSArray *w = l[@"w"];
    for (NSUInteger k = 0; k < w.count; k++) if ([w[k][0] doubleValue] <= time) sung = k+1 < w.count ? [w[k+1][1] unsignedIntegerValue] : a.length;
    [a addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:.65 alpha:1] range:NSMakeRange(sung, a.length-sung)];
  }
  c.textLabel.attributedText = a;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.numberOfLines = 0; c.textLabel.font = [UIFont boldSystemFontOfSize:25]; c.selectionStyle = UITableViewCellSelectionStyleNone;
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

@interface QueueVC : UITableViewController
@end
@implementation QueueVC
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Up Next"; self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { Player *p = [Player shared]; return p.queue.count ? p.queue.count - p.index : 0; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  Player *p = [Player shared]; NSDictionary *x = p.queue[p.index+i.row];
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  c.imageView.image = Fit(Art(x), 44); c.textLabel.text = x[@"title"]; c.detailTextLabel.text = x[@"artist"]; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i { Player *p = [Player shared]; [p play:p.queue at:p.index+i.row]; [t reloadData]; }
@end
static void Enqueue(NSArray *tracks, BOOL next) {
  Player *p = [Player shared];
  if (!p.track) { [p play:tracks at:0]; return; }
  NSMutableArray *q = [p.queue mutableCopy];
  [q insertObjects:tracks atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(next ? p.index+1 : q.count, tracks.count)]];
  p.queue = q;
}

@interface NowVC : UIViewController <UIGestureRecognizerDelegate>
@end
@implementation NowVC { UIImageView *back, *art; UILabel *title, *artist; UISlider *bar; NSTimer *timer; UIButton *play; }
- (void)viewDidLoad {
  [super viewDidLoad];
  CGRect r = UIScreen.mainScreen.bounds; CGFloat w = r.size.width;
  self.view.backgroundColor = [UIColor whiteColor];
  back = [[UIImageView alloc] initWithFrame:r]; back.contentMode = UIViewContentModeScaleAspectFill; [self.view addSubview:back];
  [self.view addSubview:Frost(r)];
  UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(w/2-20, 28, 40, 5)]; grab.backgroundColor = [UIColor grayColor]; grab.layer.cornerRadius = 2.5; [self.view addSubview:grab];
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]; pan.delegate = self; [self.view addGestureRecognizer:pan];
  art = Cover(CGRectMake(40, 52, w-80, w-80)); [self.view addSubview:art];
  CGFloat y = w - 20;
  bar = [[UISlider alloc] initWithFrame:CGRectMake(24, y, w-48, 30)]; [bar addTarget:self action:@selector(seek) forControlEvents:UIControlEventValueChanged]; [self.view addSubview:bar];
  title = [[UILabel alloc] initWithFrame:CGRectMake(16, y+32, w-32, 24)]; title.font = [UIFont boldSystemFontOfSize:19];
  artist = [[UILabel alloc] initWithFrame:CGRectMake(16, y+56, w-32, 22)]; artist.textColor = self.view.tintColor;
  for (UILabel *l in @[title, artist]) { l.textAlignment = NSTextAlignmentCenter; [self.view addSubview:l]; }
  Player *p = [Player shared];
  Button(self.view, @"@prev", 34, CGRectMake(40, y+84, 70, 50), p, @selector(prev));
  play = Button(self.view, @"@play", 40, CGRectMake(w/2-35, y+84, 70, 50), p, @selector(toggle));
  Button(self.view, @"@next", 34, CGRectMake(w-110, y+84, 70, 50), p, @selector(next));
  [self.view addSubview:[[MPVolumeView alloc] initWithFrame:CGRectMake(30, y+144, w-60, 30)]];
  Button(self.view, @"@shuffle", 24, CGRectMake(10, r.size.height-40, 100, 34), self, @selector(shuf:));
  Button(self.view, @"@queue", 24, CGRectMake(w/2+5, r.size.height-40, 70, 34), self, @selector(queue));
  Button(self.view, @"@lyrics", 24, CGRectMake(w/2-85, r.size.height-40, 70, 34), self, @selector(lyrics));
  Button(self.view, @"@moon", 24, CGRectMake(w-110, r.size.height-40, 100, 34), self, @selector(sleep));
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; timer = [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(update) userInfo:nil repeats:YES]; [self update]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [timer invalidate]; }
- (void)update {
  Player *p = [Player shared];
  title.text = p.track[@"title"] ?: @"Not Playing"; artist.text = p.track[@"artist"];
  art.image = back.image = Art(p.track);
  [play setImage:Icon(p.av.rate > 0 ? @"pause" : @"play", 40) forState:UIControlStateNormal];
  if (!bar.tracking) { bar.maximumValue = [p.track[@"duration"] floatValue]; bar.value = CMTimeGetSeconds(p.av.currentTime); }
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t { return ![t.view isKindOfClass:[UISlider class]]; }
- (void)drag:(UIPanGestureRecognizer *)g {
  CGFloat y = MAX(0, [g translationInView:self.view.window].y);
  if (g.state == UIGestureRecognizerStateChanged) self.view.transform = CGAffineTransformMakeTranslation(0, y);
  else if (g.state == UIGestureRecognizerStateEnded && (y > 140 || [g velocityInView:self.view.window].y > 800)) [self dismissViewControllerAnimated:YES completion:nil];
  else if (g.state >= UIGestureRecognizerStateEnded) [UIView animateWithDuration:.2 animations:^{ self.view.transform = CGAffineTransformIdentity; }];
}
- (void)seek { [[Player shared].av seekToTime:CMTimeMakeWithSeconds(bar.value, 600)]; }
- (void)shuf:(UIButton *)b { Player *p = [Player shared]; p.shuffle = !p.shuffle; b.alpha = p.shuffle ? 1 : .4; }
- (void)sleep { [Player shared].sleepAt = [NSDate dateWithTimeIntervalSinceNow:1800]; }
- (void)lyrics {
  NSDictionary *t = [Player shared].track; NSURL *u = t[@"url"];
  NSString *s = t[@"lyrics"] ?: ((MPMediaItem *)t[@"item"]).lyrics;
  if (!s.length && u) s = [AVURLAsset assetWithURL:u].lyrics;
  if (!s.length && u.isFileURL) s = [NSString stringWithContentsOfFile:[u.path.stringByDeletingPathExtension stringByAppendingPathExtension:@"lrc"] encoding:NSUTF8StringEncoding error:nil];
  LyricsVC *v = [LyricsVC new]; v.lines = ParseLyrics(s.length ? s : @"No lyrics in this file.");
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}
- (void)queue { [self presentViewController:[[UINavigationController alloc] initWithRootViewController:[QueueVC new]] animated:YES completion:nil]; }
- (void)done { [self dismissViewControllerAnimated:YES completion:nil]; }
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
  [h.view addSubview:v];
  [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(update) userInfo:nil repeats:YES];
  return self;
}
- (void)update { NSDictionary *t = [Player shared].track; label.text = t[@"title"] ?: @"Not Playing"; art.image = Art(t); [play setImage:Icon([Player shared].av.rate > 0 ? @"pause" : @"play", 26) forState:UIControlStateNormal]; }
- (void)open { NowVC *n = [NowVC new]; n.modalPresentationStyle = UIModalPresentationOverFullScreen; [host presentViewController:n animated:YES completion:nil]; }
@end

static void Push(UIViewController *from, UIViewController *to) { [from.navigationController pushViewController:to animated:YES]; }
static void Sheet(UIViewController *vc, NSString *title, NSArray *names, void (^pick)(NSString *)) {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  for (NSString *n in names) [a addAction:[UIAlertAction actionWithTitle:n style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { pick(n); }]];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [vc presentViewController:a animated:YES completion:nil];
}
static void AddTo(NSString *name, NSString *ident) {
  NSMutableDictionary *p = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy];
  p[name] = [(p[name] ?: @[]) arrayByAddingObject:ident]; [D setObject:p forKey:@"playlists"];
}

static NSArray *Names(NSString *key) {
  return [[[NSSet setWithArray:[Library valueForKey:key] ?: @[]] allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

// Any list of songs; source() supplies them. header = playlist/album/artist page.
@interface SongsVC : UITableViewController <UISearchBarDelegate>
@property (copy) NSArray *(^source)(NSString *query);
@property BOOL search, header, album;
@end
@implementation SongsVC { NSArray *rows; NSString *query; }
- (void)viewDidLoad {
  [super viewDidLoad];
  if (self.search) { UISearchBar *s = [UISearchBar new]; s.delegate = self; s.placeholder = @"Your Library"; self.navigationItem.titleView = s; }
  for (NSNumber *d in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
    UISwipeGestureRecognizer *g = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)]; g.direction = d.integerValue; [self.tableView addGestureRecognizer:g];
  }
  [self.tableView addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hold:)]];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:@"lib" object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self reload]; }
- (void)searchBar:(UISearchBar *)b textDidChange:(NSString *)s { query = s; [self reload]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)b { [b resignFirstResponder]; }
- (void)reload {
  rows = self.source(query ?: @"");
  self.tableView.tableHeaderView = self.header ? [self top] : nil;
  self.tableView.tableFooterView = self.album ? [self others] : [[UIView alloc] initWithFrame:CGRectMake(0,0,1,56)];
  [self.tableView reloadData];
}
- (UIView *)top {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0,0,320,152)];
  UIImageView *c = Cover(CGRectMake(14,10,132,132)); c.image = Collage(rows); [v addSubview:c];
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(160,12,148,52)]; l.text = self.title; l.numberOfLines = 2; l.font = [UIFont boldSystemFontOfSize:19]; [v addSubview:l];
  if (self.album) { UILabel *a = [[UILabel alloc] initWithFrame:CGRectMake(160,66,148,22)]; a.text = rows.firstObject[@"artist"]; a.textColor = self.view.tintColor; [v addSubview:a]; }
  UIButton *more = Button(v, @"•••", 16, CGRectMake(266,104,38,38), self, @selector(more));
  more.backgroundColor = self.view.tintColor; more.tintColor = [UIColor whiteColor]; more.layer.cornerRadius = 19;
  return v;
}
- (UIView *)others {
  NSString *artist = rows.firstObject[@"artist"];
  NSMutableArray *names = [[[NSSet setWithArray:[[Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"artist == %@", artist ?: @""]] valueForKey:@"album"]] allObjects] mutableCopy];
  [names removeObject:self.title];
  BOOL same = names.count > 0;
  if (!same) { [names addObjectsFromArray:Names(@"album")]; [names removeObject:self.title]; }
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0,0,320,268)];
  UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(14,16,292,28)]; h.text = same ? [@"More by " stringByAppendingString:artist] : @"Other Albums"; h.font = [UIFont boldSystemFontOfSize:20]; [v addSubview:h];
  UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0,52,320,160)]; [v addSubview:sc];
  NSUInteger n = MIN(names.count, 10); sc.contentSize = CGSizeMake(14+n*134, 160);
  for (NSUInteger i = 0; i < n; i++) {
    UIButton *b = Button(sc, @"", 1, CGRectMake(14+i*134,0,122,150), self, @selector(other:));
    b.accessibilityLabel = names[i];
    UIImageView *c = Cover(CGRectMake(0,0,122,122)); c.image = Art([Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"album == %@", names[i]]].firstObject); [b addSubview:c];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0,126,122,20)]; l.text = names[i]; l.font = [UIFont systemFontOfSize:13]; [b addSubview:l];
  }
  return v;
}
- (void)other:(UIButton *)b {
  NSString *n = b.accessibilityLabel;
  SongsVC *v = [SongsVC new]; v.title = n; v.header = v.album = YES;
  v.source = ^(NSString *q) { return [Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"album == %@", n]]; };
  [self.navigationController pushViewController:v animated:YES];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return rows.count ? rows.count + 1 : 0; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { return 60; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  if (!i.row) { c.imageView.image = Icon(@"shuffle", 48); c.imageView.tintColor = [UIColor grayColor]; c.textLabel.text = @"Shuffle All"; return c; }
  NSDictionary *x = rows[i.row-1];
  c.imageView.image = Fit(Art(x), 48); c.textLabel.text = x[@"title"]; c.detailTextLabel.text = x[@"artist"]; c.detailTextLabel.textColor = [UIColor grayColor];
  return c;
}
- (void)shuffleAll {
  NSMutableArray *a = [rows mutableCopy];
  for (NSUInteger i = a.count; i > 1; i--) [a exchangeObjectAtIndex:i-1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
  [Player shared].shuffle = NO; if (a.count) [[Player shared] play:a at:0];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  if (i.row) [[Player shared] play:rows at:i.row-1]; else [self shuffleAll];
}
- (void)swiped:(UISwipeGestureRecognizer *)g {
  NSIndexPath *i = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (!i.row) return;
  BOOL next = g.direction == UISwipeGestureRecognizerDirectionRight;
  Enqueue(@[rows[i.row-1]], next);
  UITableViewCell *c = [self.tableView cellForRowAtIndexPath:i];
  c.detailTextLabel.text = next ? @"Playing next" : @"Added to queue"; c.detailTextLabel.textColor = self.view.tintColor;
  [UIView animateWithDuration:.2 animations:^{ c.contentView.transform = CGAffineTransformMakeTranslation(next ? 50 : -50, 0); } completion:^(BOOL f) {
    [UIView animateWithDuration:.3 animations:^{ c.contentView.transform = CGAffineTransformIdentity; }];
  }];
}
- (void)card:(NSString *)name tracks:(NSArray *)tracks {
  if (!tracks.count) return;
  NSString *ident = Id(tracks[0]); BOOL one = tracks.count == 1;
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
  CardVC *c = [CardVC new]; c.name = name; c.image = Collage(tracks); c.items = items;
  c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  [self.tabBarController presentViewController:c animated:YES completion:nil];
}
- (void)more { [self card:self.title tracks:rows]; }
- (void)hold:(UILongPressGestureRecognizer *)g {
  NSIndexPath *i = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (g.state == UIGestureRecognizerStateBegan && i.row) [self card:rows[i.row-1][@"title"] tracks:@[rows[i.row-1]]];
}
@end
static SongsVC *Songs(NSString *title, NSArray *(^source)(NSString *)) { SongsVC *v = [SongsVC new]; v.title = title; v.source = source; v.header = ![@[@"Songs", @"Search", @"Recently Added"] containsObject:title]; return v; }
static SongsVC *Group(NSString *key, NSString *value) {
  SongsVC *v = Songs(value, ^(NSString *q) { return [Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"%K == %@", key, value]]; });
  v.header = YES; v.album = [key isEqual:@"album"]; return v;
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
@implementation MenuVC { NSArray *rows; NSMutableArray *taps; }
- (void)viewDidLoad { [super viewDidLoad]; [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:@"lib" object:nil]; }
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
- (NSArray *)items { return @[@"Add music folder", @"Last.fm API key and secret", @"Last.fm login", @"ListenBrainz token", @"Remove all folders", @"Rescan library"]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 6; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = [self items][i.row]; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  if (i.row == 0) { FolderVC *v = [FolderVC new]; v.path = @"/var/mobile"; [self.navigationController pushViewController:v animated:YES]; return; }
  if (i.row >= 4) { if (i.row == 4) [D removeObjectForKey:@"folders"]; LoadLibrary(); return; }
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
  self.window.tintColor = [UIColor colorWithRed:1 green:.18 blue:.33 alpha:1];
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
