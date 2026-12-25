#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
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
// Own line icons, drawn on a 24pt grid.
static UIImage *Icon(NSString *n, CGFloat size) {
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
  CGContextScaleCTM(UIGraphicsGetCurrentContext(), size/24, size/24);
  UIBezierPath *p = [UIBezierPath bezierPath]; p.lineWidth = 2; p.lineCapStyle = kCGLineCapRound; p.lineJoinStyle = kCGLineJoinRound;
  void (^line)(CGFloat,CGFloat,CGFloat,CGFloat) = ^(CGFloat a, CGFloat b, CGFloat c, CGFloat d) { [p moveToPoint:CGPointMake(a,b)]; [p addLineToPoint:CGPointMake(c,d)]; };
  void (^tri)(CGFloat,CGFloat) = ^(CGFloat x, CGFloat w) { UIBezierPath *t = [UIBezierPath bezierPath]; [t moveToPoint:CGPointMake(x,5)]; [t addLineToPoint:CGPointMake(x+w,12)]; [t addLineToPoint:CGPointMake(x,19)]; [t closePath]; [t fill]; };
  if ([n isEqual:@"play"]) tri(7, 12);
  else if ([n isEqual:@"pause"]) { UIRectFill(CGRectMake(6,5,4,14)); UIRectFill(CGRectMake(14,5,4,14)); }
  else if ([n isEqual:@"next"]) { tri(2, 10); tri(12, 10); }
  else if ([n isEqual:@"prev"]) { tri(22, -10); tri(12, -10); }
  else if ([n isEqual:@"shuffle"]) { line(3,7,8,7); line(8,7,15,17); line(15,17,21,17); line(3,17,8,17); line(8,17,15,7); line(15,7,21,7); line(19,5,21,7); line(21,7,19,9); line(19,15,21,17); line(21,17,19,19); }
  else if ([n isEqual:@"lyrics"]) { [p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3,4,18,13) cornerRadius:3]]; line(7,9,17,9); line(7,13,13,13); line(8,17,8,21); line(8,21,12,17); }
  else if ([n isEqual:@"moon"]) { [p moveToPoint:CGPointMake(20,15)]; [p addCurveToPoint:CGPointMake(9,4) controlPoint1:CGPointMake(13,17) controlPoint2:CGPointMake(7,11)]; [p addCurveToPoint:CGPointMake(20,15) controlPoint1:CGPointMake(-1,8) controlPoint2:CGPointMake(8,27)]; }
  else if ([n isEqual:@"search"]) { [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(4,4,12,12)]]; line(15,15,20,20); }
  else if ([n isEqual:@"library"]) { line(4,5,4,19); line(9,5,9,19); line(14,5,20,19); }
  else { line(3,7,21,7); line(3,17,21,17); [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6,4.5,5,5)]]; [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(13,14.5,5,5)]]; }
  [p stroke];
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
  [MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = @{MPMediaItemPropertyTitle: self.track[@"title"], MPMediaItemPropertyArtist: self.track[@"artist"],
    MPMediaItemPropertyPlaybackDuration: self.track[@"duration"], MPNowPlayingInfoPropertyElapsedPlaybackTime: @(MAX(0, CMTimeGetSeconds(self.av.currentTime) ?: 0)),
    MPNowPlayingInfoPropertyPlaybackRate: @(self.av.rate)};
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
  Button(self.view, @"@lyrics", 24, CGRectMake(w/2-50, r.size.height-40, 100, 34), self, @selector(lyrics));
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
  s = [s stringByReplacingOccurrencesOfString:@"\\[[^\\]]*\\]" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, s.length)];
  UIViewController *v = [UIViewController new]; v.title = @"Lyrics";
  UITextView *tv = [UITextView new]; tv.editable = NO; tv.font = [UIFont boldSystemFontOfSize:22]; tv.textContainerInset = UIEdgeInsetsMake(20, 14, 20, 14); tv.text = s.length ? s : @"No lyrics in this file."; v.view = tv;
  v.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}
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

// Any list of songs; source() supplies them.
@interface SongsVC : UITableViewController <UISearchBarDelegate>
@property (copy) NSArray *(^source)(NSString *query);
@property BOOL search;
@end
@implementation SongsVC { NSArray *rows; NSString *query; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 56)];
  if (self.search) { UISearchBar *s = [UISearchBar new]; s.delegate = self; s.placeholder = @"Your Library"; self.navigationItem.titleView = s; }
  [self.tableView addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hold:)]];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:@"lib" object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self reload]; }
- (void)searchBar:(UISearchBar *)b textDidChange:(NSString *)s { query = s; [self reload]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)b { [b resignFirstResponder]; }
- (void)reload { rows = self.source(query ?: @""); [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
  c.textLabel.text = rows[i.row][@"title"]; c.detailTextLabel.text = rows[i.row][@"artist"]; c.detailTextLabel.textColor = [UIColor grayColor];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i { [t deselectRowAtIndexPath:i animated:YES]; [[Player shared] play:rows at:i.row]; }
- (void)hold:(UILongPressGestureRecognizer *)g {
  NSIndexPath *i = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (g.state != UIGestureRecognizerStateBegan || !i) return;
  NSDictionary *t = rows[i.row]; NSString *ident = Id(t);
  NSArray *loved = [D arrayForKey:@"loved"] ?: @[];
  Sheet(self, t[@"title"], @[[loved containsObject:ident] ? @"Unlove" : @"Love", @"Play Next", @"Add to Playlist"], ^(NSString *n) {
    Player *p = [Player shared];
    if ([n isEqual:@"Play Next"]) {
      if (!p.track) { [p play:@[t] at:0]; return; }
      NSMutableArray *q = [p.queue mutableCopy]; [q insertObject:t atIndex:p.index+1]; p.queue = q;
    } else if ([n isEqual:@"Add to Playlist"]) {
      Sheet(self, n, [[[D dictionaryForKey:@"playlists"] allKeys] ?: @[] arrayByAddingObject:@"New Playlist…"], ^(NSString *name) {
        if (![name isEqual:@"New Playlist…"]) { AddTo(name, ident); return; }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:nil];
        [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { if (a.textFields[0].text.length) AddTo(a.textFields[0].text, ident); }]];
        [self presentViewController:a animated:YES completion:nil];
      });
    } else {
      [D setObject:[n isEqual:@"Love"] ? [loved arrayByAddingObject:ident] : [loved filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", ident]] forKey:@"loved"];
      [self reload];
    }
  });
}
@end
static SongsVC *Songs(NSString *title, NSArray *(^source)(NSString *)) { SongsVC *v = [SongsVC new]; v.title = title; v.source = source; return v; }
static SongsVC *Group(NSString *key, NSString *value) {
  return Songs(value, ^(NSString *q) { return [Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"%K == %@", key, value]]; });
}
static NSArray *Names(NSString *key) {
  return [[[NSSet setWithArray:[Library valueForKey:key] ?: @[]] allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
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
    [lists addObject:@{@"name": n, @"art": Art(Tracks(Playlists()[n]).firstObject) ?: [UIImage new],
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
    sw.direction = dir.integerValue; [tc.view addGestureRecognizer:sw];
  }
  static Mini *mini; mini = [[Mini alloc] initIn:tc];
  [MPMediaLibrary requestAuthorization:^(MPMediaLibraryAuthorizationStatus s) { LoadLibrary(); }];
  FlushScrobbles();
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
