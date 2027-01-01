#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <CommonCrypto/CommonDigest.h>
#import "Audio.h"
#import "Scrobbler.h"
#import "Convert.h"
#import "KDE.h"
#import "mp4audio.h"
static void CountTag(void *c, const char *k, const char *v, size_t l) {}
#define D [NSUserDefaults standardUserDefaults]
static NSMutableArray *Library;
static NSDictionary *OpenMusicLists;
static NSDictionary *Playlists(void) {
  NSMutableDictionary *m = [OpenMusicLists ?: @{} mutableCopy];
  [m removeObjectsForKeys:[D arrayForKey:@"hidden"] ?: @[]];
  [m addEntriesFromDictionary:[D dictionaryForKey:@"playlists"] ?: @{}];
  return m;
}
// Cupertino icons (MIT) for playback, Material Symbols (Apache 2.0) for the rest.
static NSArray *AccentNames(void) { return @[@"Red", @"Pink", @"Orange", @"Green", @"Blue", @"Purple", @"Baby Blue", @"From Cover"]; }
static UIColor *CoverAccent;
static NSInteger Theme(void);
static UIColor *RGB(int v);
static int Pal[5];
static UIColor *Accent(void) {
  if (Theme() >= 6) return RGB(Pal[4]);
  float c[7][3] = {{1,.18,.33},{1,.4,.7},{1,.55,0},{.16,.72,.35},{0,.48,1},{.58,.34,.92},{.627,.706,.941}};
  NSInteger i = MIN(MAX([D integerForKey:@"accent"], 0), 7);
  if (i == 7) return CoverAccent ?: [UIColor colorWithRed:1 green:.18 blue:.33 alpha:1];
  return [UIColor colorWithRed:c[i][0] green:c[i][1] blue:c[i][2] alpha:1];
}
static UIColor *Vivid(UIImage *image) {
  unsigned char px[4] = {0};
  CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), image.CGImage); CGContextRelease(c); CGColorSpaceRelease(cs);
  CGFloat h, sat, b, a;
  [[UIColor colorWithRed:px[0]/255.0 green:px[1]/255.0 blue:px[2]/255.0 alpha:1] getHue:&h saturation:&sat brightness:&b alpha:&a];
  return [UIColor colorWithHue:h saturation:MAX(sat, .5) brightness:.8 alpha:1];
}
static NSArray *ThemeNames(void) { return @[@"Light", @"Dark", @"AMOLED Black", @"Auto (dark at night)", @"Midnight Blue", @"Wine", @"Auto (from cover)", @"Custom"]; }
static NSInteger Theme(void) {
  NSInteger m = [D objectForKey:@"theme"] ? [D integerForKey:@"theme"] : ([D boolForKey:@"dark"] ? 1 : 0);
  if (m != 3) return m;
  NSInteger h = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
  return h >= 19 || h < 7 ? 1 : 0;
}
static UIColor *RGB(int v) { return [UIColor colorWithRed:((v>>16)&255)/255.0 green:((v>>8)&255)/255.0 blue:(v&255)/255.0 alpha:1]; }
static int Pal[5]; // background, surface, text, subdued text, accent
static double Lum(int c) { return (.2126*((c>>16)&255) + .7152*((c>>8)&255) + .0722*(c&255)) / 255; }
static int Mix(int a, int b, double t) {
  int r = 0; for (int sh = 0; sh <= 16; sh += 8) r |= (int)(((a>>sh)&255)*(1-t) + ((b>>sh)&255)*t) << sh; return r;
}
static int HSV(CGFloat h, CGFloat sat, CGFloat v) {
  CGFloat r, g, b; [[UIColor colorWithHue:h saturation:sat brightness:v alpha:1] getRed:&r green:&g blue:&b alpha:NULL];
  return ((int)(r*255)<<16) | ((int)(g*255)<<8) | (int)(b*255);
}
static void LoadPalette(void) {
  static const int start[5] = {0x121212, 0x1f1f1f, 0xffffff, 0xb3b3b3, 0x1ed760};
  NSArray *custom = [D arrayForKey:@"custom"];
  for (int i = 0; i < 5; i++) Pal[i] = custom.count == 5 ? [custom[i] intValue] : start[i];
  if ([D integerForKey:@"theme"] != 6) return;
  int base = [D objectForKey:@"coverrgb"] ? (int)[D integerForKey:@"coverrgb"] : 0x5e2750;
  NSInteger mode = [D objectForKey:@"autostyle"] ? [D integerForKey:@"autostyle"] : 1; // light, neutral, dark
  CGFloat h, sat, v; [RGB(base) getHue:&h saturation:&sat brightness:&v alpha:NULL];
  if (mode == 0) { sat = MIN(sat, .42); v = MAX(v, .90); }
  else if (mode == 2) { sat = MAX(sat, .30); v = MIN(v, .24); }
  else { sat = MAX(sat, .18); v = MAX(.16, MIN(v, .86)); }
  int bg = HSV(h, sat, v), text = Lum(bg) > .55 ? 0x000000 : 0xffffff;
  double av = mode == 0 ? MIN(MAX(v, .52), .68) : mode == 2 ? MAX(v, .78) : (Lum(bg) < .42 ? MAX(v, .76) : MIN(v, .48));
  int accent = HSV(h, MAX(sat, .48), av);
  for (int k = 0; k < 10 && fabs(Lum(accent) - Lum(bg)) < .3; k++) accent = Mix(accent, text, .15);
  Pal[0] = bg; Pal[1] = Mix(bg, text, mode == 0 ? .035 : mode == 2 ? .09 : .07); Pal[2] = text; Pal[3] = Mix(text, bg, .32); Pal[4] = accent;
}
@interface OMFont : NSObject
+ (UIFont *)plain:(CGFloat)z;
+ (UIFont *)bold:(CGFloat)z;
@end
@implementation OMFont
// The bundled rounded font, unless the person chose the system font.
+ (UIFont *)custom:(CGFloat)z {
  if ([D boolForKey:@"sysfont"]) return nil;
  static NSArray *fd; if (!fd) fd = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)[[NSBundle mainBundle] URLForResource:@"AppFont" withExtension:@"ttf"])) ?: @[];
  return fd.count ? CFBridgingRelease(CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)fd[0], z, NULL)) : nil;
}
+ (UIFont *)plain:(CGFloat)z { return [self custom:z] ?: [UIFont systemFontOfSize:z]; }
+ (UIFont *)bold:(CGFloat)z { return [self custom:z] ?: [UIFont boldSystemFontOfSize:z]; }
@end
static BOOL Dark(void) { return Theme() >= 6 ? Lum(Pal[0]) < .55 : Theme() != 0; }
static UIColor *Ink(void) { return Theme() >= 6 ? RGB(Pal[2]) : Dark() ? [UIColor whiteColor] : [UIColor blackColor]; }
static UIColor *Subdued(void) { return Theme() >= 6 ? RGB(Pal[3]) : [UIColor grayColor]; }
static UIColor *Paper(void) { if (Theme() >= 6) return RGB(Pal[0]); int c[6] = {0xffffff, 0x121212, 0x000000, 0xffffff, 0x0d1626, 0x21121f}; return RGB(c[Theme()]); }
static UIColor *CardColor(void) { if (Theme() >= 6) return RGB(Pal[1]); int c[6] = {0xe6e6ec, 0x222224, 0x161618, 0xf1f1f4, 0x18253b, 0x321c30}; return RGB(c[Theme()]); }
static UIColor *SheetColor(void) { if (Theme() >= 6) return RGB(Mix(Pal[0], Pal[2], .06)); int c[6] = {0xf7f7f9, 0x1d1d1f, 0x131315, 0xf7f7f9, 0x142038, 0x2c192a}; return RGB(c[Theme()]); }
static UIColor *SheetCard(void) { if (Theme() >= 6) return RGB(Mix(Pal[0], Pal[2], .13)); int c[6] = {0xe7e7ed, 0x2d2d30, 0x222225, 0xe7e7ed, 0x22304d, 0x3d253a}; return RGB(c[Theme()]); }
static BOOL InSheet(UIViewController *v) { return v.navigationController.presentingViewController != nil; }
static UILabel *InkLabel(CGRect f) { UILabel *l = [[UILabel alloc] initWithFrame:f]; l.textColor = Ink(); l.font = [OMFont plain:17]; return l; }
static BOOL Scanning; static NSUInteger ScanCount;
static BOOL CanRotate;
#define VERSION @"1.2.4"

// iOS's own transliteration, shown under non-Latin lyric lines.
static NSString *MakeRoman(NSString *s);
static NSString *Roman(NSString *s) { // worked out once per line
  static NSCache *kept; if (!kept) kept = [NSCache new];
  if (!s) return nil;
  id hit = [kept objectForKey:s];
  if (!hit) { hit = MakeRoman(s) ?: (id)[NSNull null]; [kept setObject:hit forKey:s]; }
  return hit == [NSNull null] ? nil : hit;
}
static NSString *MakeRoman(NSString *s) {
  if ([s rangeOfString:@"[\\u0370-\\u1FFF\\u3040-\\u9FFF\\uAC00-\\uD7AF]" options:NSRegularExpressionSearch].location == NSNotFound) return nil;
  NSMutableString *m = [s mutableCopy];
  CFStringTransform((__bridge CFMutableStringRef)m, NULL, kCFStringTransformToLatin, false);
  CFStringTransform((__bridge CFMutableStringRef)m, NULL, kCFStringTransformStripCombiningMarks, false);
  return m;
}
static NSArray *MenuNames(void) { return @[@"Playlists", @"Loved", @"Artists", @"Albums", @"Tracks", @"Folders", @"Shuffle Library"]; }
static NSString *MenuIcon(NSString *n) { return @{@"Playlists": @"addlist", @"Loved": @"heartfill", @"Artists": @"artist", @"Albums": @"album", @"Tracks": @"note", @"Folders": @"folder", @"Shuffle Library": @"shuffle"}[n]; }
static void Open(UIViewController *from, NSString *name);
static NSString *PhotoPath(void) { return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"openmusic-profile.jpg"]; }
@interface OMCell : UITableViewCell
@end
@implementation OMCell
- (instancetype)initWithStyle:(UITableViewCellStyle)st reuseIdentifier:(NSString *)r {
  self = [super initWithStyle:st reuseIdentifier:r];
  self.backgroundColor = Paper(); self.textLabel.textColor = Ink();
  UIView *pressed = [UIView new]; pressed.backgroundColor = [UIColor colorWithWhite:.5 alpha:.22]; self.selectedBackgroundView = pressed; self.detailTextLabel.textColor = Subdued();
  self.textLabel.font = [OMFont plain:17]; self.detailTextLabel.font = [OMFont plain:st == UITableViewCellStyleSubtitle ? 12 : 17];
  return self;
}
@end
static UIImage *Icon(NSString *n, CGFloat size) {
  static NSCache *made; static NSDictionary *cup, *mat; static NSMutableDictionary *fonts;
  if (!made) { made = [NSCache new]; fonts = [NSMutableDictionary dictionary];
    cup = @{@"order":@0xf51f, @"az":@0xf85e, @"person":@0xf47d, @"clock":@0xf4be, @"calendar":@0xf5b0, @"check":@0xf3fd, @"sliders":@0xf7dc, @"home":@0xf447, @"artist":@0xf725, @"album":@0xf3c9, @"note":@0xf46b, @"folder":@0xf434, @"heart2":@0xf442, @"heartfill":@0xf443, @"lyricsfill":@0xf796, @"play":@0xf488, @"pause":@0xf478, @"next":@0xf683, @"prev":@0xf57c, @"shuffle":@0xf4a9, @"repeat":@0xf7bf, @"lyrics":@0xf795, @"queue":@0xf6e8, @"star":@0xf81f, @"starfill":@0xf822, @"more":@0xf46a, @"vol0":@0xf3b8, @"vol1":@0xf3ba};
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
// The title with its explicit mark attached, so the two scroll together.
static NSAttributedString *Titled(NSDictionary *t, UIFont *font, UIColor *colour) {
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:t[@"title"] ?: @"" attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: colour}];
  if (![t[@"x"] boolValue]) return a;
  static UIImage *mark;
  if (!mark) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(14, 14), NO, 0);
    [[UIColor colorWithWhite:.6 alpha:1] setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 14, 14) cornerRadius:3] fill];
    [@"E" drawAtPoint:CGPointMake(3.5, 1) withAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:10], NSForegroundColorAttributeName: [UIColor colorWithWhite:.1 alpha:1]}];
    mark = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  }
  NSTextAttachment *box = [NSTextAttachment new]; box.image = mark; box.bounds = CGRectMake(0, -2, 14, 14);
  [a appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]]; [a appendAttributedString:[NSAttributedString attributedStringWithAttachment:box]];
  return a;
}
// "chrmng,, milo" is the artists "chrmng," and "milo".
static NSArray *Artists(NSDictionary *t) { return [t[@"artist"] componentsSeparatedByString:@", "]; }
static NSPredicate *Match(NSString *key, NSString *value) {
  if (![key isEqual:@"artist"]) return [NSPredicate predicateWithFormat:@"%K == %@", key, value];
  return [NSPredicate predicateWithBlock:^BOOL(NSDictionary *t, NSDictionary *b) { return [Artists(t) containsObject:value]; }];
}
static NSString *CachePath(NSString *name) {
  return [[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"OpenMusicCache"] stringByAppendingPathComponent:name];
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
    OpenMusicLists = lists; Library = [a mutableCopy];
    [Images() removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"lib" object:nil];
  });
}
static NSString *Loose(NSString *x) { return [[x.lowercaseString componentsSeparatedByCharactersInSet:[NSCharacterSet alphanumericCharacterSet].invertedSet] componentsJoinedByString:@""]; }
// Finds the songs of an m3u by name, wherever the files and the playlist are.
static NSArray *M3U(NSString *file, NSArray *tracks) {
  NSMutableDictionary *by = [NSMutableDictionary dictionary];
  for (NSDictionary *t in tracks) {
    NSURL *u = t[@"url"]; NSString *ident = u.absoluteString;
    by[Loose(t[@"title"])] = ident;
    by[Loose([NSString stringWithFormat:@"%@ %@", t[@"artist"], t[@"title"]])] = ident;
    by[Loose([NSString stringWithFormat:@"%@ %@", t[@"title"], t[@"artist"]])] = ident;
    if (u.isFileURL) by[Loose(u.lastPathComponent.stringByDeletingPathExtension)] = ident;
  }
  NSString *text = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil] ?: [NSString stringWithContentsOfFile:file encoding:NSWindowsCP1252StringEncoding error:nil];
  NSMutableArray *ids = [NSMutableArray array]; NSString *info = nil;
  for (NSString *raw in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
    NSString *e = [[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if ([e hasPrefix:@"#EXTINF"]) { NSRange c = [e rangeOfString:@","]; info = c.length ? [e substringFromIndex:c.location+1] : nil; continue; }
    if (!e.length || [e hasPrefix:@"#"]) continue;
    NSString *stem = (e.stringByRemovingPercentEncoding ?: e).lastPathComponent.stringByDeletingPathExtension;
    NSString *plain = [stem stringByReplacingOccurrencesOfString:@"^\\d+[ ._-]+" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, stem.length)];
    NSString *hit = by[Loose(stem)] ?: by[Loose(plain)] ?: (info ? by[Loose(info)] : nil);
    if (hit) [ids addObject:hit];
    info = nil;
  }
  return ids;
}
static void Scan(BOOL force) {
  static dispatch_queue_t q; if (!q) q = dispatch_queue_create("scan", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
  NSArray *off = [D arrayForKey:@"off"] ?: @[];
  NSArray *folders = [[D arrayForKey:@"folders"] ?: @[] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT (self IN %@)", off]];
  dispatch_async(q, ^{
    NSFileManager *fm = [NSFileManager defaultManager];
    if (force) [fm removeItemAtPath:CachePath(@"") error:nil];
    [fm createDirectoryAtPath:CachePath(@"") withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *old = [NSKeyedUnarchiver unarchiveObjectWithFile:CachePath(@"library2")];
    BOOL building = force || !old;
    dispatch_async(dispatch_get_main_queue(), ^{ Scanning = building; ScanCount = 0; });
    NSMutableDictionary *known = [NSMutableDictionary dictionary];
    for (NSDictionary *t in old[@"tracks"]) known[Id(t)] = t;
    if (old && !Library.count) Publish(old[@"tracks"], old[@"lists"]); // show the cache at once
    NSMutableDictionary *all = [NSMutableDictionary dictionary], *lists = [NSMutableDictionary dictionary];
    for (MPMediaItem *i in [MPMediaQuery songsQuery].items) @autoreleasepool {
      if (!i.assetURL || i.hasProtectedAsset) continue;
      NSDictionary *t = @{@"url": i.assetURL, @"pid": @(i.persistentID), @"title": i.title ?: @"Unknown", @"artist": i.artist ?: @"Unknown Artist",
        @"album": i.albumTitle ?: @"Unknown Album", @"duration": @(i.playbackDuration), @"added": i.dateAdded ?: [NSDate distantPast]};
      if (![fm fileExistsAtPath:ThumbPath(t)]) SaveThumb(t, [i.artwork imageWithSize:CGSizeMake(300, 300)]);
      { NSMutableDictionary *m = [t mutableCopy]; m[@"no"] = @(i.albumTrackNumber).stringValue; m[@"disc"] = @(i.discNumber).stringValue;
        if (i.releaseDate) m[@"date"] = [[i.releaseDate description] substringToIndex:10]; t = m; }
      if (i.explicitItem) { NSMutableDictionary *e = [t mutableCopy]; e[@"x"] = @YES; t = e; }
      if (i.genre) { NSMutableDictionary *g = [t mutableCopy]; g[@"genre"] = i.genre; t = g; }
      all[Id(t)] = t;
      if (building) dispatch_async(dispatch_get_main_queue(), ^{ ScanCount++; });
    }
    for (MPMediaPlaylist *pl in [MPMediaQuery playlistsQuery].collections) {
      NSString *name = [pl valueForProperty:MPMediaPlaylistPropertyName];
      if (name) lists[name] = [pl.items valueForKeyPath:@"assetURL.absoluteString"];
    }
    NSMutableArray *m3u = [NSMutableArray array];
    for (NSString *dir in folders) for (NSString *p in [fm enumeratorAtPath:dir]) @autoreleasepool {
      NSString *full = [dir stringByAppendingPathComponent:p];
      if ([full.pathExtension.lowercaseString hasPrefix:@"m3u"]) { [m3u addObject:full]; continue; }
      NSDate *date = [fm attributesOfItemAtPath:full error:nil].fileModificationDate ?: [NSDate distantPast];
      NSString *ident = [NSURL fileURLWithPath:full].absoluteString;
      if ([known[ident][@"added"] isEqual:date] && [known[ident][@"v"] intValue] >= 2) { all[ident] = known[ident]; continue; } // unchanged file
      NSMutableDictionary *t = [TrackFromFile(full) mutableCopy];
      if (!t) continue;
      t[@"added"] = date; if (!t[@"x"]) t[@"x"] = @NO;
      if (![fm fileExistsAtPath:ThumbPath(t)]) SaveThumb(t, t[@"art"] ? [UIImage imageWithData:t[@"art"]] : Folder(t[@"url"]));
      [t removeObjectForKey:@"art"]; [t removeObjectForKey:@"lyrics"];
      all[Id(t)] = t;
      if (building) dispatch_async(dispatch_get_main_queue(), ^{ ScanCount++; });
    }
    NSMutableDictionary *art = [NSMutableDictionary dictionary], *files = [NSMutableDictionary dictionary];
    for (NSString *file in m3u) {
      files[file.lastPathComponent.stringByDeletingPathExtension] = file;
      NSString *name = file.lastPathComponent.stringByDeletingPathExtension;
      NSArray *ids = M3U(file, all.allValues);
      if (ids.count) lists[name] = ids;
      for (NSString *ext in @[@"jpg", @"jpeg", @"png", @"JPG", @"PNG"]) {
        NSString *pic = [file.stringByDeletingPathExtension stringByAppendingPathExtension:ext];
        if ([fm fileExistsAtPath:pic]) art[name] = pic;
      }
    }
    [D setObject:art forKey:@"m3uart"]; [D setObject:files forKey:@"m3ufiles"];
    NSArray *a = [all.allValues sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]]];
    dispatch_async(dispatch_get_main_queue(), ^{ Scanning = NO; });
    [NSKeyedArchiver archiveRootObject:@{@"tracks": a, @"lists": lists} toFile:CachePath(@"library2")];
    if (![old[@"tracks"] isEqual:a] || ![old[@"lists"] isEqual:lists] || force) Publish(a, lists);
  });
}
static void LoadLibrary(void) { Scan(NO); }
static NSArray *Tracks(NSArray *ids) {
  NSDictionary *m = [NSDictionary dictionaryWithObjects:Library forKeys:[Library valueForKeyPath:@"url.absoluteString"]];
  return [[m objectsForKeys:ids ?: @[] notFoundMarker:@0] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != 0"]];
}

static void Toast(NSString *text);
@interface Player : NSObject
@property AVPlayer *av; @property NSArray *queue; @property NSInteger index;
@property double played; @property long started; @property BOOL done, shuffle, again, backwards, paused, wasPlaying; @property NSInteger gen; @property NSDate *sleepAt;
@end
@implementation Player
+ (Player *)shared { static Player *p; if (!p) p = [Player new]; return p; }
- (instancetype)init {
  self = [super init];
  self.av = [AVPlayer new];
  [[NSRunLoop mainRunLoop] addTimer:[NSTimer timerWithTimeInterval:1 target:self selector:@selector(tick) userInfo:nil repeats:YES] forMode:NSRunLoopCommonModes];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(ended) name:AVPlayerItemDidPlayToEndTimeNotification object:nil];
  MPRemoteCommandCenter *c = [MPRemoteCommandCenter sharedCommandCenter];
  [c.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { [self resume:YES]; return MPRemoteCommandHandlerStatusSuccess; }];
  [c.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *e) { [self resume:NO]; return MPRemoteCommandHandlerStatusSuccess; }];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(interrupted:) name:AVAudioSessionInterruptionNotification object:nil];
  [c.togglePlayPauseCommand addTarget:self action:@selector(toggle)];
  [c.nextTrackCommand addTarget:self action:@selector(next)];
  [c.previousTrackCommand addTarget:self action:@selector(prev)];
  return self;
}
- (NSDictionary *)track { return self.queue.count ? self.queue[self.index] : nil; }
- (void)play:(NSArray *)q at:(NSInteger)i {
  self.queue = q; self.index = i; self.paused = NO;
  if (self.track) { NSString *ident = Id(self.track);
    NSArray *old = [([D arrayForKey:@"recent"] ?: @[]) filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", ident]];
    [D setObject:[[@[ident] arrayByAddingObjectsFromArray:old] subarrayWithRange:NSMakeRange(0, MIN(old.count+1, 30))] forKey:@"recent"];
    NSMutableDictionary *n = [[D dictionaryForKey:@"plays"] ?: @{} mutableCopy]; n[ident] = @([n[ident] intValue]+1); [D setObject:n forKey:@"plays"]; }
  [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil];
  [self.av pause];
  self.played = 0; self.done = NO; self.started = time(NULL); NowPlayingSend(self.track);
  static dispatch_queue_t work; if (!work) work = dispatch_queue_create("decode", NULL);
  NSInteger g = ++self.gen; NSURL *src = self.track[@"url"];
  UIBackgroundTaskIdentifier bg = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:nil];
  if (!NeedsDecode(src)) { // plays straight away, so iOS never sees a silent app
    [self.av replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithURL:src]]; [self.av play]; [self info]; [self save];
    [[UIApplication sharedApplication] endBackgroundTask:bg];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil]; return;
  }
  [self.av replaceCurrentItemWithPlayerItem:nil];
  if (NeedsDecode(src)) Toast(@"Preparing this song…");
  dispatch_async(work, ^{
    NSURL *u = g == self.gen ? PlayableURL(src) : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g == self.gen && !u) Toast(@"This file couldn't be decoded");
      if (g == self.gen && u) { [self.av replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithURL:u]]; if (!self.paused) [self.av play]; [self info]; [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil]; }
      [self save]; [[UIApplication sharedApplication] endBackgroundTask:bg];
    });
  });
}
- (void)step:(NSInteger)n {
  NSInteger c = self.queue.count; if (!c) return;
  [self play:self.queue at:(self.index + n + c) % c];
}
- (void)next { self.backwards = NO; [self step:1]; }
- (void)save {
  if (!self.track) return;
  double at = CMTimeGetSeconds(self.av.currentTime);
  [D setObject:@{@"ids": [self.queue valueForKeyPath:@"url.absoluteString"], @"index": @(self.index), @"now": [self.track[@"url"] absoluteString],
    @"at": @(isnan(at) ? 0 : at), @"shuffle": @(self.shuffle), @"again": @(self.again)} forKey:@"last"];
}
- (void)restore {
  NSDictionary *last = [D dictionaryForKey:@"last"];
  if (self.queue.count || !last || !Library.count) return;
  NSArray *q = Tracks(last[@"ids"]);
  if (!q.count) return;
  NSUInteger i = [[q valueForKeyPath:@"url.absoluteString"] indexOfObject:last[@"now"]];
  BOOL found = i != NSNotFound;
  self.queue = q; self.index = found ? i : 0; self.paused = YES; self.shuffle = [last[@"shuffle"] boolValue]; self.again = [last[@"again"] boolValue];
  self.played = 0; self.done = NO; self.started = time(NULL);
  NSInteger g = ++self.gen; NSURL *src = self.track[@"url"]; double at = found ? [last[@"at"] doubleValue] : 0;
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSURL *u = PlayableURL(src);
    dispatch_async(dispatch_get_main_queue(), ^{
      if (g != self.gen || !u) return;
      [self.av replaceCurrentItemWithPlayerItem:[AVPlayerItem playerItemWithURL:u]];
      [self.av seekToTime:CMTimeMakeWithSeconds(at, 600)]; [self info];
    });
  });
  [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil];
}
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
- (void)resume:(BOOL)play {
  if (!self.track) return;
  self.paused = !play;
  if (play) { [[AVAudioSession sharedInstance] setActive:YES error:nil]; [self.av play]; } else [self.av pause];
  [self info]; [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil];
}
- (void)interrupted:(NSNotification *)n {
  if ([n.userInfo[AVAudioSessionInterruptionTypeKey] intValue] == AVAudioSessionInterruptionTypeBegan) { self.wasPlaying = !self.paused; [self resume:NO]; }
  else if (self.wasPlaying && ([n.userInfo[AVAudioSessionInterruptionOptionKey] intValue] & AVAudioSessionInterruptionOptionShouldResume)) [self resume:YES];
}
- (void)toggle {
  self.paused = !self.paused; if (!self.paused) [[AVAudioSession sharedInstance] setActive:YES error:nil]; if (self.paused) [self.av pause]; else [self.av play];
  [self info]; [[NSNotificationCenter defaultCenter] postNotificationName:@"track" object:nil];
}
- (void)tick {
  static int beat; if (++beat % 5 == 0 && self.av.currentItem) { [self save]; if (!self.paused) KDEPublish(); }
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

@interface Scroller : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSAttributedString *rich;
@property (nonatomic) UIFont *font;
@property (nonatomic) UIColor *textColor;
@property double wait;
@end
@implementation Scroller { UIView *strip; UILabel *a, *b; BOOL dirty; }
- (instancetype)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f]; self.clipsToBounds = YES; self.wait = 3;
  strip = [[UIView alloc] initWithFrame:self.bounds]; a = [UILabel new]; b = [UILabel new]; [strip addSubview:a]; [strip addSubview:b]; [self addSubview:strip];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(run) name:UIApplicationWillEnterForegroundNotification object:nil];
  return self;
}
- (void)setText:(NSString *)t { if ([t isEqual:_text]) return; _text = [t copy]; a.text = b.text = t; [self run]; }
- (void)setRich:(NSAttributedString *)r { if ([r.string isEqual:_rich.string] && [r isEqualToAttributedString:_rich]) return; _rich = [r copy]; _text = r.string; a.attributedText = b.attributedText = r; [self run]; }
- (void)setFont:(UIFont *)f { _font = f; a.font = b.font = f; [self run]; }
- (void)setTextColor:(UIColor *)c { _textColor = c; a.textColor = b.textColor = c; }
- (void)setFrame:(CGRect)f { CGFloat w = self.frame.size.width; [super setFrame:f]; if (w != f.size.width) [self run]; }
- (void)didMoveToWindow { if (self.window) [self run]; }
- (void)run {
  if (!strip) return;
  [strip.layer removeAllAnimations];
  CGFloat box = self.bounds.size.width, h = self.bounds.size.height, w = ceil([a sizeThatFits:CGSizeMake(3000, h)].width);
  a.frame = CGRectMake(0, 0, MAX(w, box), h); b.hidden = w <= box + 1;
  if (b.hidden || !self.window) return;
  CGFloat travel = w + 32; a.frame = CGRectMake(0, 0, w, h); b.frame = CGRectMake(travel, 0, w, h);
  double move = travel / 28, total = self.wait + move;
  CAKeyframeAnimation *m = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
  m.values = @[@0, @0, @(-travel)]; m.keyTimes = @[@0, @(self.wait / total), @1]; m.duration = total; m.repeatCount = HUGE_VALF; m.removedOnCompletion = NO;
  [strip.layer addAnimation:m forKey:@"run"];
}
@end
static void Slide(NSArray *views) {
  for (UIView *v in views) {
    CATransition *f = [CATransition animation]; f.type = kCATransitionFade; f.duration = .35; [v.layer addAnimation:f forKey:@"fade"];
  }
}
static UIVisualEffectView *Frost(CGRect f) {
  UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:Dark() ? UIBlurEffectStyleDark : UIBlurEffectStyleExtraLight]];
  v.frame = f; return v;
}
static UIImageView *Cover(CGRect f) {
  UIImageView *v = [[UIImageView alloc] initWithFrame:f];
  v.backgroundColor = [UIColor colorWithWhite:Dark() ? .18 : .9 alpha:1]; v.contentMode = UIViewContentModeScaleAspectFill; v.clipsToBounds = YES; v.layer.cornerRadius = 5;
  return v;
}
static UIButton *Button(UIView *in, NSString *s, CGFloat size, CGRect f, id target, SEL a) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = f; if ([s hasPrefix:@"@"]) [b setImage:Icon([s substringFromIndex:1], size) forState:UIControlStateNormal]; else [b setTitle:s forState:UIControlStateNormal]; b.titleLabel.font = [OMFont plain:size];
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

static NSString *CoverFile(NSString *name) {
  NSString *key = [[[name dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
  return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:[NSString stringWithFormat:@"openmusic-cover-%@.jpg", key]];
}
static UIImage *Square(NSString *path) { // the middle of the picture, shrunk
  NSString *key = [@"sq" stringByAppendingString:path ?: @""];
  UIImage *hit = [Images() objectForKey:key]; if (hit) return hit;
  UIImage *i = path ? [UIImage imageWithContentsOfFile:path] : nil; if (!i) return nil;
  CGFloat side = MIN(i.size.width, i.size.height), k = 300 / side;
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(300, 300), YES, 1);
  [i drawInRect:CGRectMake((300 - i.size.width*k)/2, (300 - i.size.height*k)/2, i.size.width*k, i.size.height*k)];
  UIImage *o = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  [Images() setObject:o forKey:key]; return o;
}
// Your own picture first, then the one beside the m3u, then a collage.
static UIImage *PlaylistArt(NSString *name, NSArray *tracks) { return [UIImage imageWithContentsOfFile:CoverFile(name)] ?: Square([D dictionaryForKey:@"m3uart"][name]) ?: Collage(tracks); }

// Bottom card like the stock action sheet. Each item: @[title, icon, block].
static UIButton *CloseButton(id target, SEL action);
@interface CardVC : UIViewController
@property NSDictionary *song;
@property NSString *name, *ticked; @property UIImage *image; @property NSArray *items;
@end
@implementation CardVC
- (void)viewDidLoad {
  [super viewDidLoad];
  CGSize z = UIScreen.mainScreen.bounds.size; CGFloat w = z.width-16, row = MIN(44, (z.height-190) / MAX(self.items.count, 1)), h = 90 + self.items.count*row;
  self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:.3];
  Button(self.view, @"", 1, self.view.bounds, self, @selector(close));
  UIVisualEffectView *card = Frost(CGRectMake(8, z.height-h-70, w, h)), *no = Frost(CGRectMake(8, z.height-62, w, 54));
  for (UIView *v in @[card, no]) { v.layer.cornerRadius = 12; v.clipsToBounds = YES; [self.view addSubview:v]; }
  UIImageView *c = Cover(CGRectMake(14, 12, 66, 66)); c.image = self.image; c.hidden = !self.image; [card.contentView addSubview:c];
  UILabel *l = InkLabel(CGRectMake(self.image ? 94 : 18, 20, w - (self.image ? 138 : 62), 50)); l.text = self.name; l.font = [OMFont bold:18]; l.numberOfLines = 2; if (self.song) l.attributedText = Titled(self.song, l.font, Ink()); [card.contentView addSubview:l];
  for (NSUInteger i = 0; i < self.items.count; i++) {
    UIButton *b = Button(card.contentView, self.items[i][0], 19, CGRectMake(0, 90+i*row, w, row), self, @selector(tap:));
    if ([self.items[i][0] hasPrefix:@"Delete"]) b.tintColor = [UIColor redColor];
    b.tag = i; b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft; b.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 0);
    UIImageView *ic = [[UIImageView alloc] initWithImage:[self.items[i][1] length] ? Icon(self.items[i][1], 26) : nil]; ic.frame = CGRectMake(w-44, (row-26)/2, 26, 26); [b addSubview:ic];
    if (self.ticked) b.tintColor = ic.tintColor = [self.items[i][0] isEqual:self.ticked] ? Accent() : Ink();
    if ([self.items[i] count] > 3) { ic.image = self.items[i][3]; ic.layer.cornerRadius = 13; ic.clipsToBounds = YES; }
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, .5)]; line.backgroundColor = [UIColor lightGrayColor]; [b addSubview:line];
  }
  Button(no.contentView, @"Cancel", 20, no.bounds, self, @selector(close));
  UIButton *x = CloseButton(self, @selector(close)); x.center = CGPointMake(w - 24, 24); [card.contentView addSubview:x];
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
static NSArray *ParseLyrics(NSString *text);
typedef struct { double pos, vel, damp, freq; } Sprung;
static double Chase(Sprung *s, double goal, double dt) {
  double w = s->freq * 2 * M_PI, d = s->damp, off = s->pos - goal, v = s->vel, decay = exp(-d*w*dt);
  double c = sqrt(1 - d*d), i = cos(w*c*dt), j = sin(w*c*dt), z = j / c, y = j / (w*c);
  s->pos = (off*(i + d*z) + v*y) * decay + goal;
  s->vel = (v*(i - z*d) - off*(z*w)) * decay;
  return s->pos;
}
static double Curve(const double *xs, const double *ys, int n, double x) {
  double a[4] = {0}, b[4], c[4] = {0}, r[4] = {0}, k[4];
  for (int i = 0; i < n; i++) {
    double l = i ? 1/(xs[i]-xs[i-1]) : 0, h = i < n-1 ? 1/(xs[i+1]-xs[i]) : 0;
    a[i] = l; c[i] = h; b[i] = 2*(l + h);
    r[i] = 3*((i ? (ys[i]-ys[i-1])*l*l : 0) + (i < n-1 ? (ys[i+1]-ys[i])*h*h : 0));
  }
  for (int i = 1; i < n; i++) { double m = a[i]/b[i-1]; b[i] -= m*c[i-1]; r[i] -= m*r[i-1]; }
  k[n-1] = r[n-1]/b[n-1];
  for (int i = n-2; i >= 0; i--) k[i] = (r[i] - c[i]*k[i+1])/b[i];
  int i = 1; while (i < n-1 && xs[i] < x) i++;
  double dx = xs[i]-xs[i-1], t = (x-xs[i-1])/dx, p = k[i-1]*dx - (ys[i]-ys[i-1]), q = -k[i]*dx + (ys[i]-ys[i-1]);
  return (1-t)*ys[i-1] + t*ys[i] + t*(1-t)*(p*(1-t) + q*t);
}
@interface KWord : NSObject { @public double start, end, lit; BOOL dot; int settled; Sprung grow, lift, glow; UIView *box; CAGradientLayer *fill; CGFloat em; }
@end
@implementation KWord
@end
@interface Kara : UIView
@property NSString *key; @property CGFloat used, tall, box;
- (instancetype)initWithLine:(NSDictionary *)l width:(CGFloat)w font:(UIFont *)f;
- (CGFloat)at:(double)time;
@end
@implementation Kara { NSMutableArray *words; CADisplayLink *link; CFTimeInterval last; CAGradientLayer *sweeper; double from, length; }
- (instancetype)initWithLine:(NSDictionary *)l width:(CGFloat)w font:(UIFont *)f {
  self = [super initWithFrame:CGRectMake(0, 0, w, 10)]; self.userInteractionEnabled = NO;
  self.key = l[@"s"]; words = [NSMutableArray array];
  if (NO) {
    for (int i = 0; i < 3; i++) {
      CALayer *d = [CALayer layer]; d.frame = CGRectMake(2+i*20, 8, 11, 11); d.cornerRadius = 5.5; d.backgroundColor = [UIColor whiteColor].CGColor; [self.layer addSublayer:d];
      CABasicAnimation *up = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; up.fromValue = @3; up.toValue = @-5;
      CABasicAnimation *lit = [CABasicAnimation animationWithKeyPath:@"opacity"]; lit.fromValue = @.3; lit.toValue = @1;
      CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[up, lit]; g.duration = .7; g.autoreverses = YES; g.repeatCount = HUGE_VALF; g.removedOnCompletion = NO; g.beginTime = CACurrentMediaTime() + i*.22; g.fillMode = kCAFillModeBackwards; [d addAnimation:g forKey:@"float"];
    }
    self.tall = 28; self.used = 62; return self;
  }
  NSInteger mode = [D integerForKey:@"roman"]; // both, only romanised, off
  [self row:l font:f width:w romanised:mode == 1];
  if (mode == 0 && w < 2000 && Roman(self.key)) [self row:l font:[OMFont plain:14] width:w romanised:YES];
  return self;
}
// Line-timed lyrics: the light travels down the whole line while it is sung.
- (void)sweep:(NSDictionary *)l font:(UIFont *)f width:(CGFloat)w {
  NSString *text = [D integerForKey:@"roman"] == 1 ? (Roman(self.key) ?: self.key) : self.key;
  if ([D integerForKey:@"roman"] == 0 && Roman(self.key)) text = [NSString stringWithFormat:@"%@\n%@", text, Roman(self.key)];
  UILabel *dim = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, w, 10)], *lit;
  dim.numberOfLines = 0; dim.font = f; dim.text = text; dim.textColor = [UIColor whiteColor]; [dim sizeToFit];
  lit = [[UILabel alloc] initWithFrame:dim.frame]; lit.numberOfLines = 0; lit.font = f; lit.text = text; lit.textColor = [UIColor whiteColor]; dim.alpha = .4;
  UIView *glow = [[UIView alloc] initWithFrame:dim.frame]; [glow addSubview:lit];
  glow.layer.shadowColor = [UIColor whiteColor].CGColor; glow.layer.shadowOffset = CGSizeZero; glow.layer.shadowRadius = 5; glow.layer.shadowOpacity = .5;
  CAGradientLayer *g = [CAGradientLayer layer]; g.frame = lit.bounds; g.colors = @[(id)[UIColor whiteColor].CGColor, (id)[UIColor clearColor].CGColor]; g.locations = @[@0, @.05]; lit.layer.mask = g;
  [self addSubview:dim]; [self addSubview:glow]; self.tall = dim.bounds.size.height; self.used = dim.bounds.size.width;
  sweeper = g; from = [l[@"t"] doubleValue]; length = MAX(.4, MIN([l[@"end"] doubleValue] - from, 8));
}
- (void)row:(NSDictionary *)l font:(UIFont *)f width:(CGFloat)w romanised:(BOOL)latin {
  CGFloat x = 0, y = self.tall, h = ceil(f.lineHeight);
  NSArray *marks = l[@"w"]; NSUInteger len = self.key.length;
  NSString *(^shown)(NSString *) = ^(NSString *part) {
    NSString *r = latin ? Roman(part) : nil;
    if (!r) return part;
    return [part hasSuffix:@" "] && ![r hasSuffix:@" "] ? [r stringByAppendingString:@" "] : r;
  };
  for (NSUInteger i = 0; i < marks.count; i++) {
    NSUInteger from = i ? [marks[i][1] unsignedIntegerValue] : 0, to = i+1 < marks.count ? [marks[i+1][1] unsignedIntegerValue] : len;
    if (to <= from || to > len) continue;
    NSString *text = shown([self.key substringWithRange:NSMakeRange(from, to-from)]);
    CGFloat ww = [text sizeWithAttributes:@{NSFontAttributeName: f}].width;
    BOOL wordStart = !from || [self.key characterAtIndex:from-1] == ' '; // wrap only between words
    if (wordStart) {
      NSRange gap = [self.key rangeOfString:@" " options:0 range:NSMakeRange(from, len-from)];
      NSString *whole = shown([self.key substringWithRange:NSMakeRange(from, (gap.length ? gap.location : len) - from)]);
      if (x > 0 && x + [whole sizeWithAttributes:@{NSFontAttributeName: f}].width > w) { x = 0; y += h; }
    }
    double s0 = [marks[i][0] doubleValue], s1 = i+1 < marks.count ? [marks[i+1][0] doubleValue] : [l[@"end"] doubleValue];
    NSMutableArray *parts = [NSMutableArray array];
    if (s1 - s0 >= 1 && ![l[@"dots"] boolValue]) [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *c, NSRange r, NSRange e, BOOL *stop) { [parts addObject:c]; }];
    else [parts addObject:text];
    CGFloat at = x;
    for (NSUInteger p = 0; p < parts.count; p++) {
      BOOL slow = s1 - s0 >= 1 && ![l[@"dots"] boolValue]; NSString *piece = parts[p];
      CGFloat pw = [piece sizeWithAttributes:@{NSFontAttributeName: f}].width;
      KWord *o = [KWord new];
      o->dot = [l[@"dots"] boolValue];
      o->start = s0 + (slow ? (s1 - s0) * p / parts.count : 0); o->end = s1; o->lit = slow ? (s1 - s0) / parts.count : 0; o->em = f.pointSize;
      o->grow = (Sprung){1, 0, .6, .7}; o->lift = (Sprung){0, 0, .5, 1.1}; o->glow = (Sprung){0, 0, .5, 1};
      UIView *box = [[UIView alloc] initWithFrame:CGRectMake(at, y, ceil(pw), h)];
      UILabel *dim = [[UILabel alloc] initWithFrame:box.bounds], *lit = [[UILabel alloc] initWithFrame:box.bounds];
      for (UILabel *u in @[dim, lit]) { u.text = piece; u.font = f; u.textColor = [UIColor whiteColor]; [box addSubview:u]; }
      dim.alpha = .33; lit.hidden = YES;
      CAGradientLayer *g = [CAGradientLayer layer]; g.frame = lit.bounds; g.startPoint = CGPointMake(0, .5); g.endPoint = CGPointMake(1, .5);
      g.colors = @[(id)[UIColor whiteColor].CGColor, (id)[UIColor clearColor].CGColor]; g.locations = @[@0, @0]; lit.layer.mask = g;
      box.layer.shadowColor = [UIColor whiteColor].CGColor; box.layer.shadowOffset = CGSizeZero; box.layer.shadowOpacity = 0;
      o->box = box; o->fill = g; [self addSubview:box]; [words addObject:o];
      at += pw;
    }
    x += ww; self.used = MAX(self.used, x);
  }
  self.tall = y + h;
}
- (void)didMoveToWindow {
  [link invalidate]; link = nil; last = 0;
  if (self.window) { link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)]; link.frameInterval = 2; [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes]; }
}
- (void)step:(CADisplayLink *)l {
  double dt = last ? MIN(.1, l.timestamp - last) : 0; last = l.timestamp;
  double now = CMTimeGetSeconds([Player shared].av.currentTime);
  [CATransaction begin]; [CATransaction setDisableActions:YES];
  if (sweeper) { double x = (now - from) / length * 1.25; sweeper.locations = @[@(MIN(1, MAX(0, x - .25))), @(MIN(1, MAX(.001, x)))]; }
  for (KWord *o in words) {
    // words at rest cost nothing
    if ((now < o->start - .1 || now > o->end + 1.2) && o->settled == (now > o->end ? 2 : 1)) continue;
    o->settled = now < o->start - .1 ? 1 : now > o->end + 1.2 ? 2 : 0;
    o->box.subviews.lastObject.hidden = now < o->start;
    double len = MAX(.0001, o->end - o->start), t = MIN(MAX((now - o->start) / len, 0), 1); BOOL big = o->lit > 0;
    static const double sx[] = {0, .7, 1}, sy[] = {1, 1.03, 1}, bx[] = {0, .5, 1}, by[] = {1, 1.07, 1},
      yx[] = {0, .9, 1}, yy[] = {.01, -1.0/60, 0}, gx[] = {0, .15, .6, 1}, gy[] = {0, 1, 1, 0};
    double scale = Chase(&o->grow, Curve(big ? bx : sx, big ? by : sy, 3, t), dt);
    double lift = Chase(&o->lift, Curve(yx, yy, 3, t) * (big ? 3.4 : 1), dt);
    double glow = MAX(0, Chase(&o->glow, Curve(gx, gy, 4, t) * (big ? 1.6 : 1), dt));
    double fill = MIN(1, (-10 + 110*(big ? MIN(MAX((now - o->start) / o->lit, 0), 1) : t)) / 100);
    if (o->dot) { lift *= 14; scale = 1 + (scale - 1) * 6; }
    o->box.transform = CGAffineTransformMake(scale, 0, 0, scale, 0, lift * o->em);
    o->box.layer.shadowRadius = glow * 4; o->box.layer.shadowOpacity = MIN(glow, 1) * .85;
    o->fill.locations = @[@(MAX(0, fill)), @(MIN(1, MAX(0, fill + .2)))];
  }
  if (self.box > 0) { // glide so the word being sung stays in view
    double head = 0; for (KWord *o in words) if (now >= o->start) head = o->box.center.x + (MIN(1, (now - o->start) / MAX(.05, o->end - o->start)) - .5) * o->box.bounds.size.width;
    CGFloat goal = -MAX(0, MIN(self.used - self.box, head - self.box * .5)), x = self.frame.origin.x;
    self.frame = CGRectMake(x + (goal - x) * MIN(1, dt * 5), self.frame.origin.y, self.frame.size.width, self.frame.size.height);
  }
  [CATransaction commit];
}
- (CGFloat)at:(double)time {
  CGFloat reach = 0;
  for (KWord *o in words) if (time >= o->start) reach = o->box.center.x;
  return reach;
}
@end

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
    BOOL blank = tags.count && ![out stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].length;
    if (blank) { for (NSTextCheckingResult *m in tags) [timed addObject:@{@"t": @(Secs(r, m)), @"s": @"• • •", @"w": @[], @"dots": @YES}]; continue; }
    for (NSTextCheckingResult *m in tags) [timed addObject:@{@"t": @(Secs(r, m)), @"s": out.length ? out : @"• • •", @"w": marks}];
    if (!tags.count && out.length && ![out hasPrefix:@"["]) [plain addObject:@{@"t": @-1, @"s": out, @"w": @[]}];
  }
  [timed sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"t" ascending:YES]]];
  // Each line remembers when the next one starts, to close its last word.
  NSMutableArray *done = [NSMutableArray array];
  for (NSUInteger i = 0; i < timed.count; i++) {
    NSMutableDictionary *n = [timed[i] mutableCopy];
    n[@"end"] = i+1 < timed.count ? timed[i+1][@"t"] : @([n[@"t"] doubleValue] + 4);
    [done addObject:n];
  }
  // keep the dots only for real breaks, and add them before a late first line
  for (NSInteger i = (NSInteger)done.count-1; i >= 0; i--)
    if (done[i][@"dots"] && [done[i][@"end"] doubleValue] - [done[i][@"t"] doubleValue] < 3) [done removeObjectAtIndex:i];
  if (done.count && [done[0][@"t"] doubleValue] > 4) [done insertObject:@{@"t": @0, @"end": done[0][@"t"], @"s": @"• • •", @"w": @[], @"dots": @YES} atIndex:0];
  // each dot takes a third of the break and bounces once, like a sung syllable
  for (NSUInteger i = 0; i < done.count; i++) if (done[i][@"dots"]) {
    double a = [done[i][@"t"] doubleValue], third = ([done[i][@"end"] doubleValue] - a) / 3;
    NSMutableDictionary *d = [done[i] mutableCopy]; d[@"s"] = @"● ● ●"; d[@"w"] = @[@[@(a), @0], @[@(a + third), @2], @[@(a + 2*third), @4]]; done[i] = d;
  }
  return timed.count ? done : plain;
}

static NSString *LyricText(NSDictionary *t) {
  NSURL *u = t[@"url"];
  NSString *s = u.isFileURL ? TrackFromFile(u.path)[@"lyrics"] : nil;
  if (!s.length && u) s = [AVURLAsset assetWithURL:u].lyrics;
  if (!s.length && u.isFileURL) s = [NSString stringWithContentsOfFile:[u.path.stringByDeletingPathExtension stringByAppendingPathExtension:@"lrc"] encoding:NSUTF8StringEncoding error:nil];
  return s;
}
@interface LyricsVC : UITableViewController
@property BOOL away;
@property NSArray *lines;
@end
@implementation LyricsVC { NSInteger current; NSTimer *timer; BOOL placed; }
- (void)viewDidLoad {
  [super viewDidLoad]; current = -1; self.tableView.backgroundColor = [UIColor clearColor];
  self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; self.tableView.estimatedRowHeight = 0;
}
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)i { t.backgroundColor = c.backgroundColor = c.contentView.backgroundColor = [UIColor clearColor]; }
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; timer = [NSTimer scheduledTimerWithTimeInterval:.1 target:self selector:@selector(tick) userInfo:nil repeats:YES]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [timer invalidate]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.lines.count; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i {
  if (self.lines[i.row][@"dots"]) return i.row == current ? 44 : .5; // gone once the break ends
  NSString *text = self.lines[i.row][@"s"], *r = [D integerForKey:@"roman"] == 2 ? nil : Roman(text);
  if (r && [D integerForKey:@"roman"] == 1) { text = r; r = nil; }
  static NSCache *tall; if (!tall) tall = [NSCache new];
  NSString *ck = [NSString stringWithFormat:@"%ld %g %@", (long)[D integerForKey:@"roman"], t.bounds.size.width, self.lines[i.row][@"s"]];
  if ([tall objectForKey:ck]) return [[tall objectForKey:ck] doubleValue];
  CGSize box = CGSizeMake(t.bounds.size.width - 32, 2000);
  CGFloat h = [text boundingRectWithSize:box options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName: [OMFont bold:20]} context:nil].size.height;
  if (r) h += [r boundingRectWithSize:box options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName: [OMFont plain:14]} context:nil].size.height;
  [tall setObject:@(ceil(h) + 24) forKey:ck]; return ceil(h) + 24;
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews]; self.tableView.backgroundColor = [UIColor clearColor];
  if (placed || !self.lines.count || self.tableView.bounds.size.height < 50) return;
  placed = YES;
  double time = CMTimeGetSeconds([Player shared].av.currentTime); NSInteger n = -1;
  for (NSInteger k = 0; k < (NSInteger)self.lines.count; k++) { double at = [self.lines[k][@"t"] doubleValue]; if (at >= 0 && at <= time) n = k; }
  current = n; [self.tableView reloadData];
  if (n >= 0) [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:n inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
}
- (void)style:(UITableViewCell *)c row:(NSInteger)i {
  NSDictionary *l = self.lines[i]; BOOL now = i == current, synced = [l[@"t"] doubleValue] >= 0;
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:l[@"s"] attributes:@{NSForegroundColorAttributeName: !synced || now ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:.35]}];
  
  NSInteger mode = [D integerForKey:@"roman"]; // both, only romanized, off
  NSString *r = mode == 2 ? nil : Roman(l[@"s"]);
  if (r && mode == 1) {
    NSMutableAttributedString *only = [[NSMutableAttributedString alloc] initWithString:r attributes:[a attributesAtIndex:0 effectiveRange:NULL]];
    a = only; r = nil;
  }
  if (r) [a appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:r] attributes:@{NSFontAttributeName: [OMFont plain:14], NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:now ? .8 : .3]}]];
  c.textLabel.attributedText = a; c.textLabel.hidden = l[@"dots"] != nil; c.clipsToBounds = YES;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.backgroundColor = [UIColor clearColor]; c.textLabel.numberOfLines = 0; c.textLabel.font = [OMFont bold:20]; c.selectionStyle = UITableViewCellSelectionStyleNone;
  [self style:c row:i.row]; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  double s = [self.lines[i.row][@"t"] doubleValue];
  self.away = NO;
  if (s >= 0) [[Player shared].av seekToTime:CMTimeMakeWithSeconds(s, 600) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL ok) { dispatch_async(dispatch_get_main_queue(), ^{ [self tick]; }); }];
}
- (void)bounce {
  double time = CMTimeGetSeconds([Player shared].av.currentTime);
  BOOL on = ![D boolForKey:@"nobounce"];
  for (NSIndexPath *p in self.tableView.indexPathsForVisibleRows) {
    UITableViewCell *c = [self.tableView cellForRowAtIndexPath:p]; Kara *k = (Kara *)[c.contentView viewWithTag:77];
    if (p.row == current && ((on && [self.lines[p.row][@"w"] count]) || self.lines[p.row][@"dots"]) && c.textLabel.bounds.size.width > 0) {
      if (!k) { k = [[Kara alloc] initWithLine:self.lines[p.row] width:c.textLabel.bounds.size.width font:c.textLabel.font]; k.tag = 77; k.frame = CGRectMake(c.textLabel.frame.origin.x, MAX(0, (c.contentView.bounds.size.height - k.tall) / 2), c.textLabel.bounds.size.width, k.tall); [c.contentView addSubview:k]; }
      c.textLabel.alpha = 0;
    } else if (k) {
      k.tag = 0; [UIView animateWithDuration:.45 animations:^{ k.alpha = 0; c.textLabel.alpha = 1; } completion:^(BOOL f) { [k removeFromSuperview]; }];
    } else c.textLabel.alpha = 1;
  }
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)s { self.away = YES; }
- (void)recentre { self.away = NO; current = -1; }
- (void)tick {
  // after you scroll away it only follows again once the sung line is back near the middle
  if (self.away && !self.tableView.dragging && !self.tableView.decelerating && current >= 0 && current < (NSInteger)self.lines.count) {
    CGFloat mid = CGRectGetMidY([self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:current inSection:0]]) - self.tableView.contentOffset.y, h = self.tableView.bounds.size.height;
    if (mid > h*.15 && mid < h*.75) self.away = NO;
  }
  [self performSelector:@selector(bounce) withObject:nil afterDelay:0];
  double time = CMTimeGetSeconds([Player shared].av.currentTime); NSInteger n = -1;
  for (NSInteger k = 0; k < (NSInteger)self.lines.count; k++) { double s = [self.lines[k][@"t"] doubleValue]; if (s >= 0 && s <= time) n = k; }
  if (n == current) return;
  NSInteger old = current; current = n;
  if ((old >= 0 && old < (NSInteger)self.lines.count && self.lines[old][@"dots"]) || (n >= 0 && self.lines[n][@"dots"])) { [self.tableView beginUpdates]; [self.tableView endUpdates]; }
  for (NSIndexPath *p in self.tableView.indexPathsForVisibleRows) if (p.row == n || p.row == old) {
    UITableViewCell *c = [self.tableView cellForRowAtIndexPath:p];
    CATransition *f = [CATransition animation]; f.type = kCATransitionFade; f.duration = .45; [c.textLabel.layer addAnimation:f forKey:@"fade"];
    [self style:c row:p.row];
  }
  if (n >= 0 && !self.tableView.dragging && !self.away) {
    CGRect row = [self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:n inSection:0]];
    CGFloat h = self.tableView.bounds.size.height, top = -self.tableView.contentInset.top;
    CGFloat y = MAX(top, MIN(CGRectGetMidY(row) - h*.42, MAX(top, self.tableView.contentSize.height - h)));
    CGFloat dy = y - self.tableView.contentOffset.y;
    self.tableView.contentOffset = CGPointMake(0, y); [self.tableView layoutIfNeeded];
    NSInteger k = 0;
    for (UITableViewCell *c in self.tableView.visibleCells) { // each line follows a moment after the one above
      c.transform = CGAffineTransformMakeTranslation(0, dy);
      [UIView animateWithDuration:.7 delay:MIN(k++, 7) * .04 usingSpringWithDamping:.92 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ c.transform = CGAffineTransformIdentity; } completion:nil];
    }
  }
  [self bounce];
}
@end

static void Toast(NSString *text) {
  UIWindow *w = [UIApplication sharedApplication].keyWindow; CGSize z = w.bounds.size;
  UIVisualEffectView *v = Frost(CGRectMake(12, z.height-172, z.width-24, 48)); v.layer.cornerRadius = 14; v.clipsToBounds = YES;
  UILabel *l = InkLabel(CGRectMake(16, 0, z.width-90, 48)); l.text = text; [v.contentView addSubview:l];
  Button(v.contentView, @"✕\uFE0E", 17, CGRectMake(z.width-72, 2, 44, 44), v, @selector(removeFromSuperview));
  [w addSubview:v];
  v.transform = CGAffineTransformMakeTranslation(0, 24); v.alpha = 0;
  [UIView animateWithDuration:.3 animations:^{ v.transform = CGAffineTransformIdentity; v.alpha = 1; }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2*NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [v removeFromSuperview]; });
}
@interface QueueVC : UITableViewController
@end
@implementation QueueVC { UITableViewCell *held; UILabel *tag; }
- (void)viewDidLoad {
  [super viewDidLoad]; CGFloat w = UIScreen.mainScreen.bounds.size.width;
  self.tableView.backgroundColor = [UIColor clearColor]; self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; self.tableView.rowHeight = 56; self.tableView.allowsSelectionDuringEditing = YES;
  UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 36)];
  UILabel *l = InkLabel(CGRectMake(16, 0, 220, 36)); l.text = @"Continue Playing"; l.textColor = [UIColor whiteColor]; l.font = [OMFont bold:17]; [h addSubview:l];
  l.frame = CGRectMake(16, 0, 160, 36); Button(h, @"Clear", 14, CGRectMake(w-68, 0, 60, 36), self, @selector(clear));
  if ([D boolForKey:@"inqueue"]) {
    h.frame = CGRectMake(0, 0, w, 76);
    for (UIView *x in h.subviews) x.frame = CGRectOffset(x.frame, 0, 40);
    for (int k = 0; k < 2; k++) { UIButton *b = Button(h, k ? @"@repeat" : @"@shuffle", 20, CGRectMake(16+k*(w/2-8), 4, w/2-24, 32), self, @selector(mode:)); b.tag = k; b.layer.cornerRadius = 16; [self paint:b]; }
  }
  self.tableView.tableHeaderView = h; self.tableView.editing = YES;
  UIPanGestureRecognizer *p = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pull:)]; p.delegate = (id<UIGestureRecognizerDelegate>)self; [self.tableView addGestureRecognizer:p];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; self.tableView.backgroundColor = [UIColor clearColor]; }
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)i {
  t.backgroundColor = c.backgroundColor = c.contentView.backgroundColor = [UIColor clearColor]; c.textLabel.textColor = [UIColor whiteColor];
  for (UIView *v in c.subviews) if ([NSStringFromClass([v class]) containsString:@"Reorder"])
    for (UIImageView *m in v.subviews) if ([m isKindOfClass:[UIImageView class]]) { m.image = [m.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]; m.tintColor = [UIColor lightGrayColor]; }
}
- (void)paint:(UIButton *)b { BOOL on = b.tag ? [Player shared].again : [Player shared].shuffle; b.backgroundColor = [UIColor colorWithWhite:1 alpha:on ? .35 : .12]; }
- (void)mode:(UIButton *)b { Player *p = [Player shared]; if (b.tag) p.again = !p.again; else [p toggleShuffle]; [self paint:b]; [self.tableView reloadData]; }
- (void)clear { Player *p = [Player shared]; if (p.queue.count) p.queue = [p.queue subarrayWithRange:NSMakeRange(0, p.index+1)]; [self.tableView reloadData]; }
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)g {
  CGPoint v = [g velocityInView:self.tableView];
  return v.x < 0 && -v.x > fabs(v.y);
}
- (void)pull:(UIPanGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) {
    held = [self.tableView cellForRowAtIndexPath:[self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]]];
    if (!held) return;
    tag = InkLabel(CGRectMake(held.bounds.size.width, 0, 0, held.bounds.size.height));
    tag.text = @"Remove"; tag.textAlignment = NSTextAlignmentCenter; tag.textColor = [UIColor whiteColor]; tag.font = [OMFont bold:13];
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
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  c.backgroundColor = [UIColor clearColor]; c.textLabel.textColor = [UIColor whiteColor]; c.detailTextLabel.textColor = [UIColor lightGrayColor];
  c.backgroundColor = Paper(); c.textLabel.textColor = Ink(); c.imageView.image = Row(x); c.textLabel.attributedText = Titled(x, [OMFont plain:17], Ink()); c.detailTextLabel.text = x[@"artist"]; return c;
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

static void Pick(UIViewController *vc, NSString *title, NSArray *names, NSString *ticked, void (^pick)(NSString *)) {
  NSMutableArray *items = [NSMutableArray array];
  for (NSString *n in names) [items addObject:@[n, [n isEqual:ticked] ? @"check" : @"", ^{ pick(n); }]];
  CardVC *c = [CardVC new]; c.name = title; c.items = items; c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  [vc.tabBarController ?: vc presentViewController:c animated:YES completion:nil];
}
static void Sheet(UIViewController *vc, NSString *title, NSArray *names, void (^pick)(NSString *)) { Pick(vc, title, names, nil, pick); }
static void Stamp(NSString *list, NSString *ident);
@interface PickListVC : UITableViewController
@property NSString *song;
@end
@implementation PickListVC { NSArray *names; }
- (void)viewDidLoad {
  [super viewDidLoad]; self.title = @"Playlists";
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
  [self reload];
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)reload { names = [@[@"Loved"] arrayByAddingObjectsFromArray:[Playlists().allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]]; [self.tableView reloadData]; }
- (NSArray *)ids:(NSString *)n { return ([n isEqual:@"Loved"] ? [D arrayForKey:@"loved"] : Playlists()[n]) ?: @[]; }
- (void)save:(NSArray *)ids to:(NSString *)n {
  if ([ids containsObject:self.song] && ids.count > [self ids:n].count) Stamp(n, self.song);
  if ([n isEqual:@"Loved"]) [D setObject:ids forKey:@"loved"];
  else { NSMutableDictionary *m = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy]; m[n] = ids; [D setObject:m forKey:@"playlists"]; }
  [self reload];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return names.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
  NSUInteger n = 0; for (NSString *x in [self ids:names[i.row]]) if ([x isEqual:self.song]) n++;
  c.textLabel.text = names[i.row];
  if (n) c.accessoryType = UITableViewCellAccessoryCheckmark;
  if (n > 1) c.detailTextLabel.text = [NSString stringWithFormat:@"×%lu", (unsigned long)n];
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  NSString *n = names[i.row]; NSArray *ids = [self ids:n];
  if (![ids containsObject:self.song]) { [self save:[ids arrayByAddingObject:self.song] to:n]; return; }
  Sheet(self, [@"Already in " stringByAppendingString:n], @[@"Add as Duplicate", @"Remove"], ^(NSString *pick) {
    if ([pick isEqual:@"Remove"]) [self save:[ids filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", self.song]] to:n];
    else [self save:[ids arrayByAddingObject:self.song] to:n];
  });
}
- (void)add {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
  [a addTextFieldWithConfigurationHandler:nil];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { NSString *n = a.textFields[0].text; if (n.length) [self save:[[self ids:n] arrayByAddingObject:self.song] to:n]; }]];
  [self presentViewController:a animated:YES completion:nil];
}
@end

@class SongsVC;
static SongsVC *Group(NSString *key, NSString *value);
@interface DetailsVC : UITableViewController
@property NSDictionary *track;
@end
@implementation DetailsVC { NSMutableArray *rows; }
- (void)viewDidLoad {
  [super viewDidLoad]; self.title = @"Details"; NSDictionary *t = self.track; NSURL *u = t[@"url"];
  self.navigationController.navigationBar.barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
  self.tableView.backgroundColor = Paper();
  rows = [NSMutableArray array];
  void (^add)(NSString *, NSString *) = ^(NSString *k, NSString *v) { if (v.length) [rows addObject:@[k, v]]; };
  add(@"Title", t[@"title"]); add(@"Artist", t[@"artist"]); add(@"Album", t[@"album"]); add(@"Genre", t[@"genre"]);
  AVURLAsset *a = [AVURLAsset assetWithURL:u];
  NSDictionary *want = @{@"aART":@"Album Artist", @"TPE2":@"Album Artist", @"%A9wrt":@"Composer", @"TCOM":@"Composer", @"%A9day":@"Date", @"TDRC":@"Date", @"TYER":@"Date",
    @"trkn":@"Track #", @"TRCK":@"Track #", @"disk":@"Disc #", @"TPOS":@"Disc #", @"ISRC":@"ISRC", @"TSRC":@"ISRC", @"TPUB":@"Label", @"LABEL":@"Label", @"cprt":@"Copyright", @"TCOP":@"Copyright"};
  NSMutableSet *seen = [NSMutableSet set];
  for (NSString *fmt in a.availableMetadataFormats) for (AVMetadataItem *m in [a metadataForFormat:fmt]) {
    NSString *key = [m.identifier componentsSeparatedByString:@"/"].lastObject;
    NSString *name = want[[key componentsSeparatedByString:@":"].lastObject];
    if (!name || [seen containsObject:name]) continue;
    NSString *v = m.stringValue ?: m.numberValue.stringValue;
    if (!v && m.dataValue.length >= 4) { const unsigned char *b = m.dataValue.bytes; v = [NSString stringWithFormat:@"%d", (b[2]<<8)|b[3]]; }
    if (v.length) { [seen addObject:name]; add(name, v); }
  }
  add(@"Format", u.pathExtension.uppercaseString);
  if (u.isFileURL) { int found = vorbis_tags(u.path.fileSystemRepresentation, CountTag, NULL); if (found) add(@"Tags in file", @(found).stringValue); }
  AVAssetTrack *tr = [a tracksWithMediaType:AVMediaTypeAudio].firstObject;
  if (tr.formatDescriptions.count) {
    const AudioStreamBasicDescription *d = CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMAudioFormatDescriptionRef)tr.formatDescriptions[0]);
    if (d) { add(@"Codec", d->mFormatID == kAudioFormatMPEG4AAC ? @"AAC" : d->mFormatID == kAudioFormatAppleLossless ? @"ALAC" : d->mFormatID == kAudioFormatMPEGLayer3 ? @"MP3" : @"PCM");
      add(@"Sample Rate", [NSString stringWithFormat:@"%g kHz", d->mSampleRate/1000]); }
  }
  int sec = [t[@"duration"] intValue]; add(@"Length", [NSString stringWithFormat:@"%d:%02d", sec/60, sec%60]);
  if (u.isFileURL) {
    double size = [[[NSFileManager defaultManager] attributesOfItemAtPath:u.path error:nil] fileSize];
    if (sec) add(@"Bitrate", [NSString stringWithFormat:@"%.0f kbps", size*8/sec/1000]);
    add(@"Size", [NSString stringWithFormat:@"%.1f MB", size/1048576]); add(@"Path", u.path);
  }
  UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 100)];
  UIImageView *c = Cover(CGRectMake(16, 12, 76, 76)); c.image = Art(t); [h addSubview:c];
  UILabel *l = InkLabel(CGRectMake(106, 22, 200, 56)); l.numberOfLines = 2; l.font = [OMFont bold:18]; l.attributedText = Titled(t, l.font, Ink()); [h addSubview:l];
  self.tableView.tableHeaderView = h;
}
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return rows.count; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { return 58; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  c.textLabel.text = rows[i.row][0]; c.textLabel.font = [OMFont plain:12]; c.textLabel.textColor = Subdued();
  c.detailTextLabel.text = rows[i.row][1]; c.detailTextLabel.font = [OMFont plain:16]; c.detailTextLabel.textColor = Ink(); c.detailTextLabel.adjustsFontSizeToFitWidth = YES; c.detailTextLabel.minimumScaleFactor = .6;
  return c;
}
@end
static void ShowDetails(UIViewController *from, NSDictionary *t) {
  DetailsVC *v = [DetailsVC new]; v.track = t;
  [from presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}
static NSString *Badge(NSDictionary *t) {
  NSURL *u = t[@"url"]; if (!u.isFileURL) return @"iTunes";
  AVAssetTrack *tr = [[AVURLAsset assetWithURL:u] tracksWithMediaType:AVMediaTypeAudio].firstObject;
  const AudioStreamBasicDescription *d = tr.formatDescriptions.count ? CMAudioFormatDescriptionGetStreamBasicDescription((__bridge CMAudioFormatDescriptionRef)tr.formatDescriptions[0]) : NULL;
  double size = [[[NSFileManager defaultManager] attributesOfItemAtPath:u.path error:nil] fileSize], sec = [t[@"duration"] doubleValue];
  return [NSString stringWithFormat:@"%@%@ · %.0f kbps", u.pathExtension.uppercaseString, d ? [NSString stringWithFormat:@" · %g kHz", d->mSampleRate/1000] : @"", sec ? size*8/sec/1000 : 0];
}

static void MergeWith(UINavigationBar *b, UIColor *colour) {
  UIGraphicsBeginImageContext(CGSizeMake(1, 1)); [colour setFill]; UIRectFill(CGRectMake(0, 0, 1, 1));
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
  b.translucent = NO; [b setBackgroundImage:i forBarMetrics:UIBarMetricsDefault]; b.shadowImage = [UIImage new];
}
static void Merge(UINavigationBar *b) { MergeWith(b, Paper()); }
static MPVolumeView *SharedVolume(BOOL route) {
  static MPVolumeView *v[2];
  if (!v[route]) { v[route] = [[MPVolumeView alloc] initWithFrame:CGRectMake(0, 0, 36, 36)]; v[route].showsRouteButton = route; v[route].showsVolumeSlider = !route; [v[route] layoutIfNeeded]; }
  return v[route];
}
static UIButton *CloseButton(id target, SEL action) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(0, 0, 26, 26); b.layer.cornerRadius = 13;
  b.backgroundColor = Accent(); [b setTitle:@"✕" forState:UIControlStateNormal]; b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
  [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside]; return b;
}
@interface CardSheet : UIViewController <UIGestureRecognizerDelegate>
@property UINavigationController *inner;
@end
@implementation CardSheet
- (void)viewDidLoad {
  [super viewDidLoad]; self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:.45];
  [self addChildViewController:self.inner];
  CGRect r = self.view.bounds; UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 26, r.size.width, r.size.height - 26)]; card.backgroundColor = SheetColor(); card.tag = 5;
  self.inner.view.frame = CGRectMake(0, 14, r.size.width, card.bounds.size.height - 14); // breathing room above the title
  CAShapeLayer *top = [CAShapeLayer layer]; top.path = [UIBezierPath bezierPathWithRoundedRect:card.bounds byRoundingCorners:UIRectCornerTopLeft|UIRectCornerTopRight cornerRadii:CGSizeMake(26, 26)].CGPath; card.layer.mask = top;
  [card addSubview:self.inner.view]; [self.view addSubview:card];
  UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(r.size.width/2 - 18, 7, 36, 5)]; grab.backgroundColor = [UIColor colorWithWhite:.55 alpha:.6]; grab.layer.cornerRadius = 2.5; [card addSubview:grab];
  self.inner.delegate = (id<UINavigationControllerDelegate>)self; [self.inner didMoveToParentViewController:self];
  UIPanGestureRecognizer *g = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]; [self.inner.navigationBar addGestureRecognizer:g];
}
- (void)navigationController:(UINavigationController *)n willShowViewController:(UIViewController *)v animated:(BOOL)animated {
  if (v == n.viewControllers.firstObject) return;
  UIBarButtonItem *(^gap)(void) = ^{ UIBarButtonItem *g = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil]; g.width = 6; return g; };
  if (!v.navigationItem.leftBarButtonItems.count) v.navigationItem.leftBarButtonItems = @[gap(), [[UIBarButtonItem alloc] initWithTitle:@"‹ Back" style:UIBarButtonItemStylePlain target:self action:@selector(pop)]];
  if (v.navigationItem.rightBarButtonItems.count == 1) v.navigationItem.rightBarButtonItems = @[gap(), v.navigationItem.rightBarButtonItem];
}
- (void)pop { [self.inner popViewControllerAnimated:YES]; }
- (void)drag:(UIPanGestureRecognizer *)g {
  CGFloat y = MAX(0, [g translationInView:self.view].y);
  if (g.state == UIGestureRecognizerStateChanged) [self.view viewWithTag:5].transform = CGAffineTransformMakeTranslation(0, y);
  else if (g.state == UIGestureRecognizerStateEnded && (y > 120 || [g velocityInView:self.view].y > 700)) [self dismissViewControllerAnimated:YES completion:nil];
  else if (g.state >= UIGestureRecognizerStateEnded) [UIView animateWithDuration:.3 delay:0 usingSpringWithDamping:.8 initialSpringVelocity:0 options:0 animations:^{ [self.view viewWithTag:5].transform = CGAffineTransformIdentity; } completion:nil];
}
@end
static void DeleteSong(UIViewController *from, NSDictionary *t) {
  NSURL *u = t[@"url"];
  if (!u.isFileURL) { Toast(@"iTunes songs can't be deleted here"); return; }
  UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Delete this song?" message:[NSString stringWithFormat:@"%@ will be removed from your phone for good.", u.lastPathComponent] preferredStyle:UIAlertControllerStyleAlert];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(id x) {
    if (![[NSFileManager defaultManager] removeItemAtURL:u error:nil]) { Toast(@"Couldn't delete the file"); return; }
    Player *p = [Player shared];
    if (p.queue.count) {
      BOOL current = [Id(p.track) isEqual:Id(t)];
      NSMutableArray *q = [p.queue mutableCopy]; NSUInteger before = 0;
      for (NSInteger i = 0; i < p.index; i++) if ([Id(q[i]) isEqual:Id(t)]) before++;
      [q filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *o, NSDictionary *b) { return ![Id(o) isEqual:Id(t)]; }]];
      p.queue = q; p.index = MIN(MAX(p.index - (NSInteger)before, 0), MAX((NSInteger)q.count - 1, 0));
      if (current) { if (q.count) [p play:q at:p.index]; else [p.av replaceCurrentItemWithPlayerItem:nil]; }
    }
    Library = [[Library filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *o, NSDictionary *b) { return ![Id(o) isEqual:Id(t)]; }]] mutableCopy];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"lib" object:nil];
    Scan(NO); Toast(@"Song deleted");
  }]];
  [from presentViewController:a animated:YES completion:nil];
}
@interface NowVC : UIViewController <UIGestureRecognizerDelegate>
@end
@implementation NowVC { UIImageView *back, *art, *thumb; UILabel *title, *artist, *line, *gone, *left, *head; CAGradientLayer *grad; UISlider *bar; NSTimer *timer; UIButton *play, *star, *lyr, *que, *shuf, *rep; NSDictionary *shown; NSArray *lines; UITableViewController *panel; BOOL sideways, morphing; UILabel *nap; UIButton *chevron; UIView *names, *wctl; UIImageView *wbg, *wart; UILabel *wt, *wa; UISlider *wbar; UILabel *wgone, *wleft, *wbadge; LyricsVC *wly; UIButton *dots; UIView *clip, *landView; UILabel *chev; }
- (UILabel *)label:(CGRect)f size:(CGFloat)z alpha:(CGFloat)a {
  UILabel *l = [[UILabel alloc] initWithFrame:f]; l.font = [OMFont plain:z]; l.textColor = [UIColor colorWithWhite:1 alpha:a]; [self.view addSubview:l]; return l;
}
- (UIButton *)icon:(NSString *)n size:(CGFloat)z x:(CGFloat)x y:(CGFloat)y action:(SEL)a {
  UIButton *b = Button(self.view, [@"@" stringByAppendingString:n], z, CGRectMake(x-28, y-22, 56, 44), self, a);
  [b addTarget:self action:@selector(press:) forControlEvents:UIControlEventTouchDown];
  return b;
}
- (void)press:(UIButton *)b {
  b.transform = CGAffineTransformMakeScale(.75, .75);
  [UIView animateWithDuration:.4 delay:.05 usingSpringWithDamping:.55 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ b.transform = CGAffineTransformIdentity; } completion:nil];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  CGRect r = UIScreen.mainScreen.bounds; CGFloat w = r.size.width, h = r.size.height;
  self.view.backgroundColor = [UIColor darkGrayColor]; self.view.tintColor = [UIColor whiteColor];
  grad = [CAGradientLayer layer]; grad.frame = r; [self.view.layer addSublayer:grad];
  UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(w/2-18, 30, 36, 5)]; grab.backgroundColor = [UIColor colorWithWhite:1 alpha:.5]; grab.layer.cornerRadius = 2.5; [self.view addSubview:grab];
  BOOL novol = [D boolForKey:@"novol"]; CGFloat low = novol ? 36 : 0;
  art = Cover(CGRectMake((w-252-low)/2, 46, 252+low, 252+low)); [self.view addSubview:art];
  thumb = Cover(CGRectMake(20, 46, 48, 48)); [self.view addSubview:thumb];
  head = [self label:CGRectMake(78, 46, w-98, 48) size:15 alpha:1]; head.numberOfLines = 2;
  CGFloat y = h - (novol ? 160 : 196);
  nap = [self label:CGRectMake(w-98, y-19, 82, 18) size:11 alpha:.85]; nap.textAlignment = NSTextAlignmentRight; nap.userInteractionEnabled = YES; [nap addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sleep)]];
  names = [[UIView alloc] initWithFrame:CGRectMake(20, y-62, w-120, 42)]; names.clipsToBounds = YES; [self.view addSubview:names];
  title = (id)[[Scroller alloc] initWithFrame:CGRectMake(0, 0, w-120, 22)]; title.textColor = [UIColor whiteColor]; title.font = [OMFont bold:16];
  [names addSubview:title];
  artist = (id)[[Scroller alloc] initWithFrame:CGRectMake(0, 21, w-120, 20)]; artist.textColor = [UIColor colorWithWhite:1 alpha:.7]; artist.font = [OMFont plain:13]; ((Scroller *)(id)artist).wait = 4.6; [names addSubview:artist];
  artist.userInteractionEnabled = YES; [artist addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(artistMenu)]];
  clip = [[UIView alloc] initWithFrame:CGRectMake(20, y-20, w-58, 20)]; clip.clipsToBounds = YES; [self.view addSubview:clip];
  line = [self label:clip.bounds size:13 alpha:.9]; [clip addSubview:line];
  chev = [self label:CGRectMake(w-32, y-21, 14, 20) size:17 alpha:.6]; chev.text = @"›";
  star = [self icon:@"heart2" size:22 x:w-72 y:y-40 action:@selector(love)];
  dots = [self icon:@"more" size:22 x:w-30 y:y-40 action:@selector(more)];
  bar = [[UISlider alloc] initWithFrame:CGRectMake(18, y+2, w-36, 24)]; bar.minimumTrackTintColor = [UIColor whiteColor]; bar.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:.25];
  UIGraphicsBeginImageContextWithOptions(CGSizeMake(9, 9), NO, 0); [[UIColor whiteColor] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0,0,9,9)] fill];
  UIImage *dot = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext(); [bar setThumbImage:dot forState:UIControlStateNormal]; [bar addTarget:self action:@selector(seek) forControlEvents:UIControlEventValueChanged];
  [bar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(jump:)]];
  [clip addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openLine)]]; [self.view addSubview:bar];
  gone = [self label:CGRectMake(20, y+22, 60, 14) size:11 alpha:.7];
  left = [self label:CGRectMake(w-80, y+22, 60, 14) size:11 alpha:.7]; left.textAlignment = NSTextAlignmentRight;
  [self icon:@"prev" size:28 x:w*.22 y:y+56 action:@selector(prev)];
  play = [self icon:@"play" size:34 x:w*.5 y:y+56 action:@selector(toggle)];
  [self icon:@"next" size:28 x:w*.78 y:y+56 action:@selector(next)];
  for (int i = 0; i < 2; i++) { UIImageView *v = [[UIImageView alloc] initWithImage:Icon(i ? @"vol1" : @"vol0", 14)]; v.center = CGPointMake(i ? w-24 : 24, y+102); v.hidden = novol; [self.view addSubview:v]; }
  MPVolumeView *vol = SharedVolume(NO); vol.frame = CGRectMake(42, y+92, w-84, 22); vol.hidden = novol; vol.showsRouteButton = NO; [vol setVolumeThumbImage:dot forState:UIControlStateNormal]; [self.view addSubview:vol];
  shuf = [self icon:@"shuffle" size:18 x:w*.12 y:y+156-low action:@selector(shuf)];
  lyr = [self icon:@"lyrics" size:19 x:w*.31 y:y+156-low action:@selector(lyrics)];
  MPVolumeView *air = SharedVolume(YES); air.frame = CGRectMake(w/2-18, y+138-low, 36, 36); air.tintColor = [UIColor whiteColor]; [self.view addSubview:air];
  que = [self icon:@"queue" size:19 x:w*.69 y:y+156-low action:@selector(queue)];
  rep = [self icon:@"repeat" size:18 x:w*.88 y:y+156-low action:@selector(again)];
  shuf.hidden = rep.hidden = [D boolForKey:@"inqueue"];
  for (UIButton *b in @[shuf, lyr, que, rep]) { b.bounds = CGRectMake(0, 0, 38, 38); b.layer.cornerRadius = 19; }
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]; pan.delegate = self; [self.view addGestureRecognizer:pan];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:@"track" object:nil];
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; CanRotate = YES; [UIViewController attemptRotationToDeviceOrientation]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [[UIApplication sharedApplication] setStatusBarStyle:UIStatusBarStyleLightContent]; timer = [NSTimer scheduledTimerWithTimeInterval:.3 target:self selector:@selector(update) userInfo:nil repeats:YES]; [self update]; }
- (void)viewWillDisappear:(BOOL)a {
  [super viewWillDisappear:a]; [timer invalidate];
  if (self.isBeingDismissed) { [[UIApplication sharedApplication] setStatusBarStyle:Dark() ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault]; [[UIApplication sharedApplication] setStatusBarHidden:NO]; CanRotate = NO; [UIApplication sharedApplication].idleTimerDisabled = NO; [[UIDevice currentDevice] setValue:@(UIInterfaceOrientationPortrait) forKey:@"orientation"]; }
}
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
    shown = t; lines = @[];
    UIImage *small = Art(t);
    if (animate) { CATransition *f = [CATransition animation]; f.type = kCATransitionFade; f.duration = .45; [art.layer addAnimation:f forKey:@"fade"]; }
    art.image = small;
    thumb.image = small;
    if (animate) {
      CGRect home = names.frame; names.alpha = 0; names.frame = CGRectOffset(home, [Player shared].backwards ? -30 : 30, 0);
      [UIView animateWithDuration:.3 delay:0 options:UIViewAnimationOptionCurveEaseOut|UIViewAnimationOptionBeginFromCurrentState animations:^{ names.frame = CGRectMake(20, home.origin.y, home.size.width, home.size.height); names.alpha = 1; } completion:nil];
    }
    if (t) ((Scroller *)(id)title).rich = Titled(t, [OMFont bold:16], [UIColor whiteColor]); else title.text = @"Not Playing";
    artist.text = t[@"artist"]; NSMutableAttributedString *two = [Titled(t ?: @{@"title": @"Not Playing"}, [OMFont plain:15], [UIColor whiteColor]) mutableCopy];
    [two appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:t[@"artist"] ?: @""] attributes:@{NSFontAttributeName: [OMFont plain:14], NSForegroundColorAttributeName: [UIColor whiteColor]}]]; head.attributedText = two;
    
    // Large cover and lyrics load off the main thread so the slide stays smooth.
    static dispatch_queue_t load; if (!load) load = dispatch_queue_create("nowplaying", NULL);
    dispatch_async(load, ^{
      UIImage *big = FullArt(t); NSString *s = LyricText(t); NSArray *parsed = s.length ? ParseLyrics(s) : @[];
      if ([D integerForKey:@"roman"] != 2) for (NSDictionary *x in parsed) Roman(x[@"s"]); // ready before the lyrics are opened
      dispatch_async(dispatch_get_main_queue(), ^{
        if (shown != t) return;
        CATransition *f = [CATransition animation]; f.type = kCATransitionFade; f.duration = .3; [art.layer addAnimation:f forKey:@"fade"];
        art.image = thumb.image = big;
        [CATransaction begin]; [CATransaction setAnimationDuration:.7]; [self colour:big]; [CATransaction commit]; lines = parsed;
        if ([panel isKindOfClass:[LyricsVC class]]) { ((LyricsVC *)panel).lines = lines.count ? lines : ParseLyrics(@"No lyrics in this file."); [panel.tableView reloadData]; }
        if (landView) [self fillWide];
      });
    });
    [panel.tableView reloadData];
  }
  double time = CMTimeGetSeconds(p.av.currentTime), d = [t[@"duration"] doubleValue]; if (isnan(time)) time = 0;
  if (!bar.tracking) { bar.maximumValue = d; bar.value = time; }
  if (!wbar.tracking) { wbar.maximumValue = d; wbar.value = time; }
  wgone.text = [NSString stringWithFormat:@"%d:%02d", (int)time/60, (int)time%60]; wleft.text = [NSString stringWithFormat:@"-%d:%02d", (int)MAX(0, d-time)/60, (int)MAX(0, d-time)%60];
  [(UIButton *)[wctl viewWithTag:9] setImage:Icon(p.paused ? @"play" : @"pause", 34) forState:UIControlStateNormal];
  gone.text = [NSString stringWithFormat:@"%d:%02d", (int)time/60, (int)time%60];
  int rest = MAX(0, d-time); left.text = [NSString stringWithFormat:@"-%d:%02d", rest/60, rest%60];
  NSString *now = @""; for (NSDictionary *l in lines) if ([l[@"t"] doubleValue] >= 0 && [l[@"t"] doubleValue] <= time) now = l[@"s"];
  if (![([D integerForKey:@"roman"] == 1 ? (Roman(now) ?: now) : now) isEqual:line.text ?: @""]) {
    [line.layer removeAllAnimations]; line.transform = CGAffineTransformIdentity;
    line.text = [D integerForKey:@"roman"] == 1 ? (Roman(now) ?: now) : now;
    CGFloat full = [line sizeThatFits:CGSizeMake(2000, 20)].width, over = full - clip.bounds.size.width;
    line.frame = CGRectMake(0, 0, MAX(full, clip.bounds.size.width), 20);
    line.alpha = 0; line.transform = CGAffineTransformMakeTranslation(0, 9);
    [UIView animateWithDuration:.2 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ line.alpha = 1; line.transform = CGAffineTransformIdentity; } completion:^(BOOL f) {
      if (f && over > 0) [UIView animateWithDuration:over/45 delay:.6 options:UIViewAnimationOptionCurveLinear animations:^{ line.transform = CGAffineTransformMakeTranslation(-over, 0); } completion:nil];
    }];
  }
  NSTimeInterval rest_ = [Player shared].sleepAt.timeIntervalSinceNow;
  nap.text = [Player shared].sleepAt ? [NSString stringWithFormat:@"☾ %d min left", (int)ceil(MAX(0, rest_) / 60)] : @""; nap.hidden = panel != nil;
  CGRect cf = clip.frame; cf.size.width = self.view.bounds.size.width - ([Player shared].sleepAt ? 122 : 58); clip.frame = cf;
  chev.hidden = !now.length || [Player shared].sleepAt; clip.hidden = [D boolForKey:@"nolyric"]; if (clip.hidden) chev.hidden = YES;
  NSDictionary *cur = nil; for (NSDictionary *l in lines) if ([l[@"t"] doubleValue] >= 0 && [l[@"t"] doubleValue] <= time) cur = l;
  NSArray *words = cur[@"w"];
  Kara *k = (Kara *)[clip viewWithTag:77];
  if (words.count && ![D boolForKey:@"nobounce"]) {
    if (!k || ![k.key isEqual:cur[@"s"]]) { [k removeFromSuperview]; k = [[Kara alloc] initWithLine:cur width:4000 font:[OMFont plain:13]]; k.tag = 77; [clip addSubview:k]; }
    CGFloat at = [k at:time], over = k.used - clip.bounds.size.width;
    k.box = clip.bounds.size.width; line.hidden = YES; (void)at; (void)over;
    if (k.frame.size.width != 4000 || k.frame.origin.y != 1) k.frame = CGRectMake(k.frame.origin.x, 1, 4000, 19);
  } else { [k removeFromSuperview]; line.hidden = NO; }
  [play setImage:Icon(p.track && !p.paused ? @"pause" : @"play", 34) forState:UIControlStateNormal];
  BOOL saved = [[D arrayForKey:@"loved"] containsObject:Id(t) ?: @""];
  for (NSArray *ids in Playlists().allValues) if (Id(t) && [ids containsObject:Id(t)]) saved = YES;
  [star setImage:Icon(saved ? @"heartfill" : @"heart2", 22) forState:UIControlStateNormal];
  CGAffineTransform want = p.track && !p.paused ? CGAffineTransformIdentity : CGAffineTransformMakeScale(.8, .8);
  if (!CGAffineTransformEqualToTransform(art.transform, want)) [UIView animateWithDuration:.55 delay:0 usingSpringWithDamping:.68 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ art.transform = want; } completion:nil];
  if (!morphing) {
    art.alpha = panel ? 0 : 1; thumb.alpha = head.alpha = panel ? 1 : 0;
    for (UIView *x in @[title, artist, clip, star, dots, chev]) x.alpha = panel ? 0 : 1;
  }
    BOOL ly = [panel isKindOfClass:[LyricsVC class]];
  [lyr setImage:Icon(ly ? @"lyricsfill" : @"lyrics", 19) forState:UIControlStateNormal];
  NSArray *states = @[@[shuf, @(p.shuffle)], @[lyr, @(ly)], @[que, @([panel isKindOfClass:[QueueVC class]])], @[rep, @(p.again)]];
  for (NSArray *x in states) ((UIButton *)x[0]).backgroundColor = [x[1] boolValue] ? [UIColor colorWithWhite:1 alpha:.18] : [UIColor clearColor];
}
- (void)closePanel { [panel willMoveToParentViewController:nil]; [panel.view removeFromSuperview]; [panel removeFromParentViewController]; panel = nil; }
- (void)show:(UITableViewController *)v top:(CGFloat)top {
  if (morphing) return;
  UITableViewController *old = panel; BOOL same = [old isKindOfClass:[v class]], opening = !old, closing = same;
  [old willMoveToParentViewController:nil];
  panel = same ? nil : v;
  if ([old isKindOfClass:[LyricsVC class]]) old.view.hidden = YES; // no lingering highlight
  if (panel) {
    [self addChildViewController:v];
    v.view.frame = CGRectMake(0, top, self.view.bounds.size.width, self.view.bounds.size.height-200-top);
    v.view.alpha = 0; v.view.transform = CGAffineTransformMakeTranslation(0, 22);
    [self.view addSubview:v.view]; [v didMoveToParentViewController:self];
  }
  UIImageView *ghost = nil;
  if (opening || closing) {
    ghost = Cover(opening ? art.frame : thumb.frame); ghost.image = art.image; [self.view addSubview:ghost];
    art.alpha = thumb.alpha = 0;
  }
  morphing = YES;
  CGRect to = opening ? thumb.frame : art.frame;
  [UIView animateWithDuration:.5 delay:0 usingSpringWithDamping:.86 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
    ghost.frame = to;
    old.view.alpha = 0; old.view.transform = CGAffineTransformMakeTranslation(0, closing ? 70 : 0);
    if (panel) { panel.view.alpha = 1; panel.view.transform = CGAffineTransformIdentity; }
    for (UIView *x in @[title, artist, clip, star, dots, chev]) x.alpha = panel ? 0 : 1;
    head.alpha = panel ? 1 : 0;
  } completion:^(BOOL f) {
    [old.view removeFromSuperview]; [old removeFromParentViewController];
    [ghost removeFromSuperview]; morphing = NO; [self update];
  }];
  [self update];
}
- (void)lyrics { LyricsVC *v = [LyricsVC new]; v.lines = lines.count ? lines : ParseLyrics(@"No lyrics in this file."); [self show:v top:104]; }
- (void)queue { [self show:[QueueVC new] top:104]; }
- (void)shuf { [[Player shared] toggleShuffle]; [panel.tableView reloadData]; [self update]; }
- (void)again { [Player shared].again = ![Player shared].again; [self update]; }
- (void)love {
  if (!shown) return;
  PickListVC *v = [PickListVC new]; v.song = Id(shown);
  [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil];
}
// Landscape: drifting blurred cover, art on the left, synced lyrics on the right.
- (void)landscape:(CGSize)z {
  [wly.view removeFromSuperview]; [wly removeFromParentViewController]; wly = nil;
  [landView removeFromSuperview]; landView = nil;
  [[UIApplication sharedApplication] setStatusBarHidden:z.width > z.height];
  [UIApplication sharedApplication].idleTimerDisabled = z.width > z.height; // stay awake in landscape
  if (z.width < z.height) return;
  landView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, z.width, z.height)]; landView.clipsToBounds = YES; landView.backgroundColor = [UIColor blackColor]; [self.view addSubview:landView];
  wbg = [[UIImageView alloc] initWithFrame:landView.bounds]; wbg.alpha = .5; [landView addSubview:wbg];
  BOOL nobar = [D boolForKey:@"nolandbar"]; CGFloat art_ = nobar ? 236 : 222;
  wart = Cover(CGRectMake((264-art_)/2, nobar ? 8 : 4, art_, art_)); [landView addSubview:wart];
  UIButton *over = Button(landView, @"", 1, wart.frame, self, @selector(showControls));
  wctl = [[UIView alloc] initWithFrame:wart.frame]; wctl.layer.cornerRadius = wart.layer.cornerRadius; wctl.clipsToBounds = YES; wctl.backgroundColor = [UIColor colorWithWhite:0 alpha:.55]; wctl.alpha = 0; [landView addSubview:wctl];
  Player *p = [Player shared];
  Button(wctl, @"@prev", 24, CGRectMake(art_*.18-26, art_-52, 52, 48), p, @selector(prev));
  Button(wctl, @"@play", 28, CGRectMake(art_*.5-26, art_-52, 52, 48), p, @selector(toggle)).tag = 9;
  Button(wctl, @"@next", 24, CGRectMake(art_*.82-26, art_-52, 52, 48), p, @selector(next));
  for (UIView *v in @[over, wctl]) for (NSNumber *d in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
    UISwipeGestureRecognizer *g = [[UISwipeGestureRecognizer alloc] initWithTarget:p action:d.integerValue == UISwipeGestureRecognizerDirectionLeft ? @selector(next) : @selector(last)];
    g.direction = d.integerValue; [v addGestureRecognizer:g];
  }
  wt = [self label:CGRectZero size:16 alpha:1]; wa = [self label:CGRectZero size:13 alpha:.7];
  wt.frame = CGRectMake(22, nobar ? 260 : 228, 220, 20); wa.frame = CGRectMake(22, nobar ? 281 : 248, 220, 18);
  for (UILabel *l in @[wt, wa]) { l.textAlignment = NSTextAlignmentCenter; [landView addSubview:l]; }
  wbar = [[UISlider alloc] initWithFrame:CGRectMake(30, 267, 204, 24)]; wbar.minimumTrackTintColor = [UIColor whiteColor];
  [wbar setThumbImage:[bar thumbImageForState:UIControlStateNormal] forState:UIControlStateNormal];
  [wbar addTarget:self action:@selector(wseek) forControlEvents:UIControlEventValueChanged]; [landView addSubview:wbar];
  wgone = [self label:CGRectZero size:11 alpha:.8]; wleft = [self label:CGRectZero size:11 alpha:.8]; wbadge = [self label:CGRectZero size:10 alpha:.8];
  wgone.frame = CGRectMake(30, 292, 36, 18); wleft.frame = CGRectMake(196, 292, 40, 18); wleft.textAlignment = NSTextAlignmentRight;
  wbadge.frame = CGRectMake(68, 292, 126, 18); wbadge.textAlignment = NSTextAlignmentCenter; wbadge.adjustsFontSizeToFitWidth = YES; wbadge.minimumScaleFactor = .6;
  wbadge.backgroundColor = [UIColor colorWithWhite:1 alpha:.12]; wbadge.layer.cornerRadius = 4; wbadge.clipsToBounds = YES;
  for (UIView *v in @[wbar, wgone, wleft, wbadge]) { if (v != wbar) [landView addSubview:v]; v.hidden = nobar; }
  wbadge.hidden = YES;
  chevron = Button(landView, @"⌄", 22, CGRectMake(wart.frame.origin.x, wart.frame.origin.y - 4, 36, 36), self, @selector(upright)); chevron.alpha = 0;
  wly = [LyricsVC new]; wly.lines = @[]; [self addChildViewController:wly]; wly.view.frame = CGRectMake(252, 0, z.width-262, z.height); [landView addSubview:wly.view]; [wly didMoveToParentViewController:self];
  [self fillWide]; [self update];
}
- (void)fillWide {
  wart.image = art.image; wbg.image = art.image && [D boolForKey:@"landblur"] ? Fit(art.image, 8) : nil;
  if (![D boolForKey:@"landblur"]) { CAGradientLayer *g = [CAGradientLayer layer]; g.frame = wbg.bounds; g.colors = grad.colors; [wbg.layer.sublayers makeObjectsPerformSelector:@selector(removeFromSuperlayer)]; [wbg.layer addSublayer:g]; wbg.alpha = 1; } if (shown) wt.attributedText = Titled(shown, wt.font, [UIColor whiteColor]); else wt.text = @""; wa.text = artist.text; wbadge.text = shown ? Badge(shown) : @"";
  wly.lines = lines.count ? lines : ParseLyrics(@"No lyrics in this file."); [wly.tableView reloadData];
}
- (void)showControls {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideControls) object:nil];
  [self update]; [UIView animateWithDuration:.25 animations:^{ wctl.alpha = 1; chevron.alpha = 1; }];
  [self performSelector:@selector(hideControls) withObject:nil afterDelay:2];
}
- (void)hideControls { [UIView animateWithDuration:.4 animations:^{ wctl.alpha = 0; chevron.alpha = 0; }]; }
- (void)upright { [[UIDevice currentDevice] setValue:@(UIInterfaceOrientationPortrait) forKey:@"orientation"]; }
- (void)wseek { [[Player shared].av seekToTime:CMTimeMakeWithSeconds(wbar.value, 600)]; }
- (void)viewWillTransitionToSize:(CGSize)z withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  [super viewWillTransitionToSize:z withTransitionCoordinator:c];
  self.view.transform = CGAffineTransformIdentity; [self landscape:z];
  if ([panel isKindOfClass:[LyricsVC class]]) [panel performSelector:@selector(recentre)];
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (BOOL)prefersStatusBarHidden { return landView != nil; }
- (void)more {
  if (!shown) return; NSDictionary *t = shown;
  CardVC *c = [CardVC new]; c.name = t[@"title"]; c.song = t; c.image = Art(t); c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  c.items = @[@[@"Play Next", @"next", ^{ Enqueue(@[t], YES); }], @[@"Add to a Playlist…", @"addlist", ^{ PickListVC *v = [PickListVC new]; v.song = Id(t); [self presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil]; }],
    @[@"Add to Queue", @"queue", ^{ Enqueue(@[t], NO); }], @[@"Go to Album", @"album", ^{ [self open:@"album" value:t[@"album"]]; }], @[@"Go to Artist", @"artist", ^{ [self goArtist]; }], @[@"Details", @"note", ^{ ShowDetails(self, t); }], @[@"Delete Song", @"folder", ^{ DeleteSong(self, t); }], @[@"Sleep Timer", @"moon", ^{ [self sleep]; }]];
  [self presentViewController:c animated:YES completion:nil];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
  return !landView && ![t.view isKindOfClass:[UISlider class]] && !(panel && [t.view isDescendantOfView:panel.view]);
}
- (void)drag:(UIPanGestureRecognizer *)g {
  CGPoint m = [g translationInView:self.view.window], v = [g velocityInView:self.view.window];
  if (g.state == UIGestureRecognizerStateBegan) sideways = !panel && fabs(v.x) > fabs(v.y) && CGRectContainsPoint(art.frame, [g locationInView:self.view]);
  CGFloat y = MAX(0, m.y);
  if (sideways) {
    if (g.state == UIGestureRecognizerStateEnded) {
      if (m.x < -60 || v.x < -600) [[Player shared] next];
      else if (m.x > 60 || v.x > 600) [[Player shared] last];
    }
  } else if (g.state == UIGestureRecognizerStateChanged) self.view.transform = CGAffineTransformMakeTranslation(0, y);
  else if (g.state == UIGestureRecognizerStateEnded && (y > 140 || v.y > 800)) [self dismissViewControllerAnimated:YES completion:nil];
  else if (g.state >= UIGestureRecognizerStateEnded) [UIView animateWithDuration:.2 animations:^{ self.view.transform = CGAffineTransformIdentity; }];
}
- (void)jump:(UITapGestureRecognizer *)g {
  if (bar.maximumValue <= 0) return;
  [bar setValue:[g locationInView:bar].x / bar.bounds.size.width * bar.maximumValue animated:YES]; [self seek];
}
- (void)open:(NSString *)key value:(NSString *)value {
  UITabBarController *tc = (UITabBarController *)[UIApplication sharedApplication].keyWindow.rootViewController;
  [tc dismissViewControllerAnimated:YES completion:^{ UINavigationController *n = (UINavigationController *)tc.selectedViewController; [n popToRootViewControllerAnimated:NO]; [n pushViewController:(UIViewController *)(id)Group(key, value) animated:YES]; }];
}
- (void)goArtist {
  NSArray *a = Artists(shown);
  if (a.count == 1) [self open:@"artist" value:a[0]];
  else if (a.count) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *n in a) {
      UIImage *pic = Art([Library filteredArrayUsingPredicate:Match(@"artist", n)].firstObject);
      [items addObject:@[n, @"artist", ^{ [self open:@"artist" value:n]; }, pic ?: [UIImage new]]];
    }
    CardVC *c = [CardVC new]; c.name = @"Go to Artist"; c.image = art.image; c.items = items; c.modalPresentationStyle = UIModalPresentationOverFullScreen;
    [self presentViewController:c animated:YES completion:nil];
  }
}
- (void)artistMenu {
  if (shown) Sheet(self, shown[@"title"], @[@"Go to Album", @"Go to Artist"], ^(NSString *n) {
    if ([n hasSuffix:@"Album"]) [self open:@"album" value:shown[@"album"]]; else [self goArtist];
  });
}
- (void)openLine { [self press:lyr]; [self lyrics]; }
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
@implementation Mini { NSTimer *clock; UILabel *wait; UIImageView *art; UILabel *label; UIButton *play; UIVisualEffectView *pill, *tabs; NSMutableArray *items; __weak UIViewController *host; }
- (instancetype)initIn:(UIViewController *)h {
  self = [super init]; host = h;
  CGRect r = UIScreen.mainScreen.bounds; CGFloat w = r.size.width-20;
  NSInteger bs = [D integerForKey:@"barstyle"]; // float, normal, curved
  BOOL classic = bs == 1, flat = bs == 1 && [D integerForKey:@"pillstyle"] == 1;
  ((UITabBarController *)h).tabBar.alpha = classic ? 1 : 0; // still reserves its space
  CGFloat top = r.size.height - (bs == 0 ? 56 : bs == 1 ? 49 : 58);
  if (flat) w = r.size.width;
  pill = Frost(flat ? CGRectMake(0, top-58, w, 58) : CGRectMake(10, top-64, w, 58)); CGFloat radius = [D objectForKey:@"radius"] ? MIN(MAX([D floatForKey:@"radius"], 0), 29) : 29;
  pill.layer.cornerRadius = flat ? 0 : radius; pill.clipsToBounds = YES;
  pill.effect = [UIBlurEffect effectWithStyle:Dark() ? UIBlurEffectStyleDark : UIBlurEffectStyleLight];
  Button(pill.contentView, @"", 1, pill.bounds, self, @selector(open));
  art = Cover(CGRectMake(12, 8, 42, 42)); art.layer.cornerRadius = 10; [pill.contentView addSubview:art];
  label = InkLabel(CGRectMake(64, 9, w-166, 40)); label.numberOfLines = 2; [pill.contentView addSubview:label];
  play = Button(pill.contentView, @"@play", 24, CGRectMake(w-96, 7, 44, 44), [Player shared], @selector(toggle));
  Button(pill.contentView, @"@next", 22, CGRectMake(w-50, 7, 44, 44), [Player shared], @selector(next));
  for (NSNumber *dir in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
    UISwipeGestureRecognizer *g = [[UISwipeGestureRecognizer alloc] initWithTarget:[Player shared] action:dir.integerValue == UISwipeGestureRecognizerDirectionLeft ? @selector(next) : @selector(last)];
    g.direction = dir.integerValue; [pill addGestureRecognizer:g];
  }
  tabs = Frost(CGRectMake(10, r.size.height-56, w, 50)); tabs.layer.cornerRadius = MIN(radius, 25); tabs.clipsToBounds = YES;
  items = [NSMutableArray array];
  NSInteger count = ((UITabBarController *)h).viewControllers.count;
  for (int i = 0; i < count; i++) {
    UITabBarItem *item = ((UIViewController *)((UITabBarController *)h).viewControllers[i]).tabBarItem;
    UIButton *b = Button(tabs.contentView, @"", 1, CGRectMake(4+i*(w-8)/count, 4, (w-8)/count, 42), self, @selector(tab:)); b.tag = i; b.layer.cornerRadius = 21;
    UIImageView *ic = [[UIImageView alloc] initWithImage:item.image]; ic.frame = CGRectMake(b.bounds.size.width/2-11, 4, 22, 22); [b addSubview:ic];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 26, b.bounds.size.width, 13)]; l.text = item.title; l.textAlignment = NSTextAlignmentCenter; l.font = [OMFont plain:10]; l.textColor = Ink(); [b addSubview:l];
    [items addObject:b];
  }
  tabs.hidden = classic;
  if (bs == 2) {
    CGFloat full = r.size.width;
    tabs.frame = CGRectMake(0, top, full, 58); tabs.layer.cornerRadius = 0; tabs.effect = nil; tabs.contentView.backgroundColor = CardColor();
    for (UIButton *b in items) { b.frame = CGRectMake(4+b.tag*(full-8)/count, 6, (full-8)/count, 46); }
    CAShapeLayer *m = [CAShapeLayer layer]; m.path = [UIBezierPath bezierPathWithRoundedRect:tabs.bounds byRoundingCorners:UIRectCornerTopLeft|UIRectCornerTopRight cornerRadii:CGSizeMake(22, 22)].CGPath; tabs.layer.mask = m;
  }
  if ([D boolForKey:@"rim"]) {
    CGFloat px = [D objectForKey:@"rimw"] ? MIN(MAX([D floatForKey:@"rimw"], .5), 4) : 1;
    for (UIVisualEffectView *v in @[pill, tabs]) if (v == pill ? !flat : bs == 0) {
      CGFloat lw = px / UIScreen.mainScreen.scale;
      CAShapeLayer *edge = [CAShapeLayer layer]; edge.frame = v.bounds; edge.contentsScale = UIScreen.mainScreen.scale;
      edge.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(v.bounds, lw, lw) cornerRadius:MAX(v.layer.cornerRadius - lw, 0)].CGPath;
      edge.fillColor = nil; edge.strokeColor = [UIColor blackColor].CGColor; edge.lineWidth = lw;
      CAGradientLayer *shine = [CAGradientLayer layer]; shine.frame = v.bounds; shine.mask = edge; // brighter on top, like glass
      CGFloat white = Dark() ? 1 : 0;
      shine.colors = @[(id)[UIColor colorWithWhite:white alpha:.5].CGColor, (id)[UIColor colorWithWhite:white alpha:.12].CGColor, (id)[UIColor colorWithWhite:white alpha:.3].CGColor];
      UIView *over = [[UIView alloc] initWithFrame:v.bounds]; over.userInteractionEnabled = NO; [over.layer addSublayer:shine]; [v.contentView addSubview:over];
    }
  }
  [h.view addSubview:pill]; [h.view addSubview:tabs];
  
  clock = [NSTimer scheduledTimerWithTimeInterval:.25 target:self selector:@selector(update) userInfo:nil repeats:YES];
  wait = InkLabel(CGRectMake(24, 180, r.size.width-48, 130)); wait.numberOfLines = 0; wait.textAlignment = NSTextAlignmentCenter; wait.hidden = YES; [h.view addSubview:wait];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(update) name:@"track" object:nil];
  [self update];
  return self;
}
- (void)stop { [clock invalidate]; [[NSNotificationCenter defaultCenter] removeObserver:self]; [pill removeFromSuperview]; [tabs removeFromSuperview]; [wait removeFromSuperview]; }
- (void)tab:(UIButton *)b {
  UITabBarController *tc = (UITabBarController *)host;
  if (tc.selectedIndex == b.tag) [(UINavigationController *)tc.selectedViewController popToRootViewControllerAnimated:YES];
  else { tc.selectedIndex = b.tag; UIView *v = tc.selectedViewController.view; v.alpha = 0; v.transform = CGAffineTransformMakeTranslation(0, 14);
    [UIView animateWithDuration:.22 delay:0 options:UIViewAnimationOptionCurveEaseOut|UIViewAnimationOptionAllowUserInteraction animations:^{ v.alpha = 1; v.transform = CGAffineTransformIdentity; } completion:nil]; }
  [self update];
}
- (void)update {
  NSDictionary *t = [Player shared].track;
  NSInteger on = ((UITabBarController *)host).selectedIndex;
  for (UIButton *b in items) {
    BOOL sel = b.tag == on; b.backgroundColor = sel ? [Ink() colorWithAlphaComponent:.12] : [UIColor clearColor];
    b.tintColor = sel ? Accent() : Ink();
  }
  pill.hidden = !t && !Scanning;
  wait.hidden = !(Scanning && !Library.count); wait.textColor = Ink();
  wait.text = [NSString stringWithFormat:@"Building your library…\n%lu songs so far\n\nThis takes a while the first time. Please wait and don't close the app.", (unsigned long)ScanCount];
  NSString *name = t ? t[@"title"] : [NSString stringWithFormat:@"Building cache… %lu", (unsigned long)ScanCount];
  NSString *by = t[@"artist"] ?: @"", *both = [NSString stringWithFormat:@"%@\n%@", name, by];
  CGRect box = label.frame;
  if (!label.tag) { // two clipped rows in place of the old two-line label
    label.tag = 1; label.textColor = [UIColor clearColor]; label.clipsToBounds = YES;
    for (int i = 0; i < 2; i++) { Scroller *l = [[Scroller alloc] initWithFrame:CGRectMake(0, i*21, box.size.width, i ? 17 : 20)]; l.tag = 10+i; l.wait = i ? 4.6 : 3; [label addSubview:l]; }
  }
  BOOL changed = ![label.accessibilityLabel isEqual:both];
  for (int i = 0; i < 2; i++) {
    Scroller *l = (Scroller *)[label viewWithTag:10+i];
    l.textColor = i ? Subdued() : Ink(); if (!l.font || changed) l.font = i ? [OMFont plain:12] : [OMFont bold:14];
    if (!i && t) l.rich = Titled(t, [OMFont bold:14], Ink()); else l.text = i ? by : name;
  }
  if (changed) { CATransition *f = [CATransition animation]; f.type = kCATransitionFade; f.duration = .35; [label.layer addAnimation:f forKey:@"fade"]; [art.layer addAnimation:f forKey:@"fade"]; }
  label.accessibilityLabel = both; art.image = Art(t);
  [play setImage:Icon(t && ![Player shared].paused ? @"pause" : @"play", 24) forState:UIControlStateNormal];
}
- (void)open { NowVC *n = [NowVC new]; n.modalPresentationStyle = UIModalPresentationOverFullScreen; n.modalPresentationCapturesStatusBarAppearance = YES; [host presentViewController:n animated:YES completion:nil]; }
@end

static void Push(UIViewController *from, UIViewController *to) { [from.navigationController pushViewController:to animated:YES]; }
static void Stamp(NSString *list, NSString *ident) {
  NSMutableDictionary *all = [[D dictionaryForKey:@"stamps"] ?: @{} mutableCopy], *m = [all[list] ?: @{} mutableCopy];
  m[ident] = @([NSDate date].timeIntervalSince1970); all[list] = m; [D setObject:all forKey:@"stamps"];
}
static void AddTo(NSString *name, NSString *ident) {
  Stamp(name, ident);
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
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  c.textLabel.attributedText = Titled(Library[i.row], [OMFont plain:17], Ink()); c.detailTextLabel.text = Library[i.row][@"artist"];
  if ([Playlists()[self.list] containsObject:Id(Library[i.row])]) c.accessoryType = UITableViewCellAccessoryCheckmark;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  if (![Playlists()[self.list] containsObject:Id(Library[i.row])]) AddTo(self.list, Id(Library[i.row]));
  [t reloadData];
}
@end

static NSArray *SortNames(void) { return @[@"Custom Order", @"Title (A-Z)", @"Artist (A-Z)", @"Album (A-Z)", @"Latest", @"Release Date (Newest)"]; }
static NSArray *Sorted(NSArray *tracks, NSInteger how) {
  if (!how) return tracks;
  NSComparisonResult (^text)(id, id) = ^(id a, id b) { return [(a ?: @"") localizedCaseInsensitiveCompare:(b ?: @"")]; };
  NSComparisonResult (^inAlbum)(NSDictionary *, NSDictionary *) = ^(NSDictionary *a, NSDictionary *b) {
    NSComparisonResult r = text(a[@"album"], b[@"album"]);
    for (NSString *k in @[@"disc", @"no"]) if (!r) { int x = [a[k] intValue], y = [b[k] intValue]; r = x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame; }
    return r ?: text(a[@"title"], b[@"title"]);
  };
  return [tracks sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
    if (how == 1) return text(a[@"title"], b[@"title"]);
    if (how == 2) return text(a[@"artist"], b[@"artist"]) ?: inAlbum(a, b);
    if (how == 3) return inAlbum(a, b);
    if (how == 4) return [b[@"added"] compare:a[@"added"]];
    return text(b[@"date"], a[@"date"]) ?: inAlbum(a, b);
  }];
}

// Any list of songs; source() supplies them. header = playlist/album/artist page.
// Each song's text is folded once, so typing only compares plain strings.
static NSArray *Find(NSString *q) {
  static NSArray *from; static NSMutableArray *keys;
  if (from != Library) {
    from = Library; keys = [NSMutableArray arrayWithCapacity:from.count];
    for (NSDictionary *t in from) [keys addObject:[[NSString stringWithFormat:@"%@\n%@\n%@", t[@"title"], t[@"artist"], t[@"album"]] stringByFoldingWithOptions:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch locale:nil]];
  }
  NSString *f = [q stringByFoldingWithOptions:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch locale:nil];
  NSMutableArray *out = [NSMutableArray array];
  if (f.length) for (NSUInteger i = 0; i < from.count && out.count < 100; i++) if ([keys[i] rangeOfString:f options:NSLiteralSearch].location != NSNotFound) [out addObject:from[i]];
  return out;
}
@interface SongsVC : UITableViewController <UISearchBarDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (copy) NSArray *(^source)(NSString *query);
@property BOOL search, header, album, person;
@end
static SongsVC *Group(NSString *key, NSString *value);
static SongsVC *Songs(NSString *title, NSArray *(^source)(NSString *));
@implementation SongsVC { UISearchBar *bar; NSArray *rows; NSString *query; BOOL built; NSString *tinted; UITableViewCell *held; UILabel *badge; UIView *lift, *shot; }
- (void)viewDidLoad {
  [super viewDidLoad];
  if (self.search) { UISearchBar *s = [UISearchBar new]; s.delegate = self; s.placeholder = @"Your Library"; s.searchBarStyle = UISearchBarStyleMinimal; s.backgroundColor = Paper(); bar = s; self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UITapGestureRecognizer *away = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(hideKeys)]; away.cancelsTouchesInView = NO; [self.tableView addGestureRecognizer:away]; }
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(pan:)]; pan.delegate = (id<UIGestureRecognizerDelegate>)self; [self.tableView addGestureRecognizer:pan];
  [self.tableView addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hold:)]];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:@"lib" object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self reload]; }
- (void)searchBar:(UISearchBar *)b textDidChange:(NSString *)s {
  query = s; [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(run) object:nil]; [self performSelector:@selector(run) withObject:nil afterDelay:.3]; }
- (void)run { built = NO; [self reload]; }
- (void)hideKeys { [bar resignFirstResponder]; }
- (void)searchBarCancelButtonClicked:(UISearchBar *)b { b.text = query = @""; [b resignFirstResponder]; built = NO; [self reload]; }
- (void)searchBarTextDidBeginEditing:(UISearchBar *)b { [b setShowsCancelButton:YES animated:YES]; [self.navigationController setNavigationBarHidden:YES animated:YES]; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)s { return self.search ? 44 : 0; }
- (UIView *)tableView:(UITableView *)t viewForHeaderInSection:(NSInteger)s { return self.search ? bar : nil; }
- (void)searchBarTextDidEndEditing:(UISearchBar *)b { [b setShowsCancelButton:NO animated:YES]; [self.navigationController setNavigationBarHidden:NO animated:YES]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)b { [b resignFirstResponder]; }
- (void)reload {
  NSArray *now = self.source(query ?: @"");
  if (self.header && !self.album && !self.person && !self.tableView.editing) {
    NSNumber *chosen = [D dictionaryForKey:@"sorts"][self.title]; NSInteger how = chosen ? chosen.integerValue : 4;
    if (how != 4) now = Sorted(now, how);
    else if ([self.title isEqual:@"Loved"]) now = now.reverseObjectEnumerator.allObjects;
    else { // what you added comes first, the rest keeps the .m3u8 order
      NSDictionary *when = [D dictionaryForKey:@"stamps"][self.title];
      now = [now sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double x = [when[Id(a)] doubleValue], y = [when[Id(b)] doubleValue];
        return x > y ? NSOrderedAscending : x < y ? NSOrderedDescending : NSOrderedSame; }];
    }
  }
  if (self.search && query.length) { // title matches first, then album or artist matches
    NSPredicate *p = [NSPredicate predicateWithFormat:@"title CONTAINS[cd] %@", query];
    now = [[now filteredArrayUsingPredicate:p] arrayByAddingObjectsFromArray:[now filteredArrayUsingPredicate:[NSCompoundPredicate notPredicateWithSubpredicate:p]]];
  }
  if (built && [now isEqual:rows] && [tinted isEqualToString:[NSString stringWithFormat:@"%@%@%@", Accent(), Paper(), Ink()]]) return;
  tinted = [NSString stringWithFormat:@"%@%@%@", Accent(), Paper(), Ink()];
  built = YES; rows = self.search && !query.length ? @[] : now;
  self.tableView.tableHeaderView = self.search ? nil : [self top];
  self.tableView.tableFooterView = self.album || self.person ? [self others] : [[UIView alloc] initWithFrame:CGRectMake(0,0,1,56)];
  if (self.search) { UIView *m = [self matches]; CGRect f = m.frame; f.size.height += 66; m.frame = f; self.tableView.tableFooterView = m; }
  [self.tableView reloadData];
}
- (UIView *)top {
  CGFloat y = self.header ? 152 : 8;
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0,0,320,y+46)];
  if (self.header) {
    UIImageView *c = Cover(CGRectMake(14,10,132,132)); c.image = !self.album && !self.person && Playlists()[self.title] ? PlaylistArt(self.title, rows) : Collage(rows); [v addSubview:c];
    UILabel *l = InkLabel(CGRectMake(160,12,148,52)); l.text = self.title; l.numberOfLines = 2; l.font = [OMFont bold:19]; [v addSubview:l];
    if (self.album) { UILabel *a = InkLabel(CGRectMake(160,66,148,22)); a.text = rows.firstObject[@"artist"]; a.textColor = self.view.tintColor; [v addSubview:a]; Button(v, @"", 1, a.frame, self, @selector(artistPage)); }
    UIButton *more = Button(v, @"•••", 13, CGRectMake(276,112,30,30), self, @selector(more));
    more.backgroundColor = self.view.tintColor; more.tintColor = [UIColor whiteColor]; more.layer.cornerRadius = 15;
  }
  NSArray *b = @[@[@"Play", @"play", NSStringFromSelector(@selector(playAll))], @[@"Shuffle", @"shuffle", NSStringFromSelector(@selector(shuffleAll))]];
  for (int i = 0; i < 2; i++) {
    UIButton *x = Button(v, b[i][0], 15, CGRectMake(14+i*150, y, 142, 34), self, NSSelectorFromString(b[i][2]));
    [x setImage:Icon(b[i][1], 18) forState:UIControlStateNormal];
    x.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 0); x.backgroundColor = [UIColor colorWithWhite:Dark() ? .15 : .94 alpha:1]; x.layer.cornerRadius = 8;
  }
  return v;
}
- (void)playAll { [Player shared].shuffle = NO; if (rows.count) [[Player shared] play:rows at:0]; }
- (UIView *)strip:(NSString *)heading names:(NSArray *)names key:(NSString *)key y:(CGFloat)y {
  UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0,y,320,212)];
  UILabel *h = InkLabel(CGRectMake(14,12,292,28)); h.text = heading; h.font = [OMFont bold:20]; [v addSubview:h];
  UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0,46,320,160)]; [v addSubview:sc];
  NSUInteger n = MIN(names.count, 10); sc.contentSize = CGSizeMake(14+n*134, 160);
  for (NSUInteger i = 0; i < n; i++) {
    UIButton *b = Button(sc, @"", 1, CGRectMake(14+i*134,0,122,150), self, @selector(other:));
    b.accessibilityLabel = names[i]; b.accessibilityValue = key;
    UIImageView *c = Cover(CGRectMake(0,0,122,122)); c.image = [key isEqual:@"playlist"] ? PlaylistArt(names[i], Tracks(Playlists()[names[i]])) : Art([Library filteredArrayUsingPredicate:Match(key, names[i])].firstObject); [b addSubview:c];
    if ([key isEqual:@"artist"]) c.layer.cornerRadius = 61;
    UILabel *l = InkLabel(CGRectMake(0,126,122,20)); l.text = names[i]; l.font = [OMFont plain:13]; [b addSubview:l];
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
  UIView *v = [UIView new]; CGFloat y = 0;
  if (query.length == 1) return v;
  if (!query.length) {
    for (NSString *n in MenuNames()) {
      UIButton *b = Button(v, n, 19, CGRectMake(0, y, 320, 48), self, @selector(shortcut:));
      [b setImage:Icon(MenuIcon(n), 24) forState:UIControlStateNormal]; b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
      b.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 0); b.titleEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 0); b.accessibilityValue = n; y += 48;
    }
    v.frame = CGRectMake(0, 0, 320, y); return v;
  }
  NSArray *lists = [Playlists().allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self CONTAINS[cd] %@", query]];
  if (lists.count) { [v addSubview:[self strip:@"Playlists" names:lists key:@"playlist" y:y]]; y += 212; }
  for (NSString *key in @[@"artist", @"album"]) {
    NSArray *m = [Names(key) filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self CONTAINS[cd] %@", query]];
    if (!m.count) continue;
    [v addSubview:[self strip:[key isEqual:@"artist"] ? @"Artists" : @"Albums" names:m key:key y:y]]; y += 212;
  }
  v.frame = CGRectMake(0, 0, 320, y); return v;
}
- (void)shortcut:(UIButton *)b { Open(self, b.accessibilityValue); }
- (void)other:(UIButton *)b {
  NSString *n = b.accessibilityLabel;
  if ([b.accessibilityValue isEqual:@"playlist"]) Push(self, Songs(n, ^(NSString *q) { return Tracks(Playlists()[n]); }));
  else [self.navigationController pushViewController:Group(b.accessibilityValue, n) animated:YES];
}
- (void)goArtist:(NSDictionary *)t {
  NSArray *names = Artists(t);
  void (^go)(NSString *) = ^(NSString *n) { [self.navigationController pushViewController:Group(@"artist", n) animated:YES]; };
  if (names.count == 1) go(names[0]); else Sheet(self, @"Artists", names, go);
}
- (void)artistPage { [self goArtist:rows.firstObject]; }
- (BOOL)isList { return !self.search && !self.album && !self.person && Playlists()[self.title] != nil; }
- (void)seed {
  NSMutableDictionary *p = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy];
  p[self.title] = self.tableView.editing ? [rows valueForKeyPath:@"url.absoluteString"] : Playlists()[self.title] ?: [rows valueForKeyPath:@"url.absoluteString"]; [D setObject:p forKey:@"playlists"];
}
- (void)sort {
  NSNumber *chosen = [D dictionaryForKey:@"sorts"][self.title]; NSInteger now = chosen ? chosen.integerValue : 4; NSArray *icons = @[@"order", @"az", @"person", @"album", @"clock", @"calendar"];
  NSMutableArray *items = [NSMutableArray array];
  for (int i = 0; i < 6; i++) [items addObject:@[SortNames()[i], icons[i], ^{
    NSMutableDictionary *m = [[D dictionaryForKey:@"sorts"] ?: @{} mutableCopy]; m[self.title] = @(i); [D setObject:m forKey:@"sorts"]; built = NO; [self reload]; }]];
  CardVC *c = [CardVC new]; c.name = @"Sort by"; c.items = items; c.ticked = SortNames()[MIN(MAX(now, 0), 5)]; c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  [self.tabBarController presentViewController:c animated:YES completion:nil];
}
- (void)overwrite {
  NSString *file = [D dictionaryForKey:@"m3ufiles"][self.title];
  [self alert:@"Overwrite the playlist file?" message:[NSString stringWithFormat:@"%@ will be replaced with the order on screen. iTunes songs can't be written to it.", file.lastPathComponent] actions:@[
    [UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil],
    [UIAlertAction actionWithTitle:@"Overwrite" style:UIAlertActionStyleDestructive handler:^(id x) {
      NSMutableString *out = [NSMutableString stringWithString:@"#EXTM3U\n"]; NSString *dir = [file.stringByDeletingLastPathComponent stringByAppendingString:@"/"]; NSUInteger n = 0;
      for (NSDictionary *t in rows) {
        NSURL *u = t[@"url"]; if (!u.isFileURL) continue;
        [out appendFormat:@"#EXTINF:%d,%@ - %@\n%@\n", [t[@"duration"] intValue], t[@"artist"], t[@"title"], [u.path hasPrefix:dir] ? [u.path substringFromIndex:dir.length] : u.path]; n++;
      }
      BOOL ok = n && [out writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
      Toast(ok ? @"Playlist file updated" : @"Couldn't write the file");
    }]]];
}
- (void)editLayout {
  // editing works on your own order
  NSMutableDictionary *m = [[D dictionaryForKey:@"sorts"] ?: @{} mutableCopy]; m[self.title] = @0; [D setObject:m forKey:@"sorts"]; built = NO; [self reload];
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
  if (!NeedsDecode(u)) { [[Player shared] play:rows at:row]; return; }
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
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"s"] ?: [[OMCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"s"];
  NSDictionary *x = rows[i.row];
  c.contentView.transform = CGAffineTransformIdentity;
  c.imageView.image = Row(x); c.textLabel.attributedText = Titled(x, [OMFont plain:17], [UIColor whiteColor]); c.detailTextLabel.text = x[@"artist"]; c.detailTextLabel.textColor = Subdued();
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
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (![g isKindOfClass:[UIPanGestureRecognizer class]] || g == self.tableView.panGestureRecognizer) return YES;
  CGPoint v = [(UIPanGestureRecognizer *)g velocityInView:self.tableView];
  return !self.tableView.editing && fabs(v.x) > fabs(v.y);
}
- (void)pan:(UIPanGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) {
    held = [self.tableView cellForRowAtIndexPath:[self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]]];
    if (!held) return;
    lift = [[UIView alloc] initWithFrame:held.frame]; lift.clipsToBounds = YES; lift.backgroundColor = Paper();
    badge = [UILabel new]; badge.numberOfLines = 2; badge.textAlignment = NSTextAlignmentCenter; badge.textColor = [UIColor whiteColor]; badge.font = [OMFont bold:12]; badge.clipsToBounds = YES;
    shot = [held snapshotViewAfterScreenUpdates:NO];
    [lift addSubview:badge]; [lift addSubview:shot]; [self.tableView addSubview:lift];
  }
  if (!held) return;
  CGFloat x = [g translationInView:self.tableView].x, w = lift.bounds.size.width, h = lift.bounds.size.height; BOOL next = x > 0;
  if (g.state == UIGestureRecognizerStateChanged) {
    shot.center = CGPointMake(w/2+x, h/2);
    badge.text = next ? @"Play\nNext" : @"Add to\nQueue";
    badge.backgroundColor = next ? RGB(0x5e57d6) : RGB(0xf29e12);
    badge.frame = CGRectMake(next ? 0 : w+x, 0, fabs(x), h);
  } else if (g.state >= UIGestureRecognizerStateEnded) {
    UIView *box = lift, *pic = shot; UILabel *b = badge; NSIndexPath *i = [self.tableView indexPathForCell:held]; held = nil; lift = nil;
    if (g.state == UIGestureRecognizerStateEnded && fabs(x) > 80 && i) { Enqueue(@[rows[i.row]], next); Toast(next ? @"Playing next" : @"Added to queue"); }
    [UIView animateWithDuration:.3 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ pic.center = CGPointMake(w/2, h/2); b.frame = CGRectMake(next ? 0 : w, 0, 0, h); } completion:^(BOOL f) { [box removeFromSuperview]; }];
  }
}
- (void)card:(NSString *)name tracks:(NSArray *)tracks {
  if (!tracks.count && ![self isList]) return;
  NSString *ident = tracks.count ? Id(tracks[0]) : @""; BOOL one = tracks.count == 1;
  NSArray *loved = [D arrayForKey:@"loved"] ?: @[]; BOOL is = [loved containsObject:ident];
  NSMutableArray *items = [@[@[@"Play", @"play", ^{ [[Player shared] play:tracks at:0]; }],
    @[@"Play Next", @"next", ^{ Enqueue(tracks, YES); }], @[@"Add to a Playlist…", @"addlist", ^{
      if (one) { PickListVC *v = [PickListVC new]; v.song = ident; [self.tabBarController presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil]; return; }
      Sheet(self, @"Add to Playlist", [([[D dictionaryForKey:@"playlists"] allKeys] ?: @[]) arrayByAddingObject:@"New Playlist…"], ^(NSString *n) {
        void (^add)(NSString *) = ^(NSString *p) { for (NSDictionary *t in tracks) AddTo(p, Id(t)); };
        if (![n isEqual:@"New Playlist…"]) { add(n); return; }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"New Playlist" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:nil];
        [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { if (a.textFields[0].text.length) add(a.textFields[0].text); }]];
        [self presentViewController:a animated:YES completion:nil];
      });
    }], @[@"Add to Queue", @"queue", ^{ Enqueue(tracks, NO); }]] mutableCopy];
  if (one) [items addObject:@[is ? @"Unlove" : @"Love", @"heart", ^{
    [D setObject:is ? [loved filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", ident]] : [loved arrayByAddingObject:ident] forKey:@"loved"]; [self reload]; }]];
  if (one) [items addObject:@[@"Go to Artist", @"search", ^{ [self goArtist:tracks[0]]; }]];
  if (!one && [self isList]) [items addObjectsFromArray:@[@[@"Edit Layout", @"settings", ^{ [self editLayout]; }], @[@"Add Songs", @"addlist", ^{ [self addSongs]; }], @[@"Change Cover", @"album", ^{ [self pickCover]; }]]];
  if (!one && [self isList] && [[NSFileManager defaultManager] fileExistsAtPath:CoverFile(self.title)]) [items addObject:@[@"Reset Cover", @"folder", ^{ [[NSFileManager defaultManager] removeItemAtPath:CoverFile(self.title) error:nil]; [self coverChanged]; }]];
  if (one) [items addObject:@[@"Details", @"note", ^{ ShowDetails(self.tabBarController, tracks[0]); }]];
  if (one) [items addObject:@[@"Delete Song", @"folder", ^{ DeleteSong(self.tabBarController, tracks[0]); }]];
  if (!one && [self isList]) { NSArray *pins = [D arrayForKey:@"pins"] ?: @[]; BOOL pinned = [pins containsObject:self.title];
    [items addObject:@[pinned ? @"Unpin from Home" : @"Pin to Home", @"home", ^{ [D setObject:pinned ? [pins filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self != %@", self.title]] : [pins arrayByAddingObject:self.title] forKey:@"pins"]; }]]; }
  if (!one && [self isList]) [items addObject:@[@"Delete Playlist", @"folder", ^{ [self deleteList]; }]];
  if (!one && self.header && !self.album && !self.person) [items addObject:@[@"Sort by", @"order", ^{ [self sort]; }]];
  if (!one && [self isList] && [D dictionaryForKey:@"m3ufiles"][self.title]) [items addObject:@[@"Overwrite .m3u8", @"order", ^{ [self overwrite]; }]];
  CardVC *c = [CardVC new]; c.name = name; c.image = Collage(tracks); c.items = items; if (tracks.count == 1) c.song = tracks[0];
  c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  [self.tabBarController presentViewController:c animated:YES completion:nil];
}
- (void)more { [self card:self.title tracks:rows]; }
- (void)deleteList {
  [self alert:@"Delete this playlist?" message:@"Your songs are kept." actions:@[[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil],
    [UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(id x) {
      NSMutableDictionary *m = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy]; [m removeObjectForKey:self.title]; [D setObject:m forKey:@"playlists"];
      [D setObject:[([D arrayForKey:@"hidden"] ?: @[]) arrayByAddingObject:self.title] forKey:@"hidden"];
      [self.navigationController popViewControllerAnimated:YES];
    }]]];
}
- (void)pickCover {
  UIImagePickerController *p = [UIImagePickerController new]; p.delegate = self; p.allowsEditing = YES;
  [self presentViewController:p animated:YES completion:nil];
}
- (void)coverChanged { [D setInteger:[D integerForKey:@"coverv"]+1 forKey:@"coverv"]; built = NO; [self reload]; }
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *i = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
  [UIImageJPEGRepresentation(Fit(i, 150), .9) writeToFile:CoverFile(self.title) atomically:YES];
  [p dismissViewControllerAnimated:YES completion:nil]; [self coverChanged];
}
- (void)hold:(UILongPressGestureRecognizer *)g {
  NSIndexPath *i = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
  if (g.state == UIGestureRecognizerStateBegan && i) [self card:rows[i.row][@"title"] tracks:@[rows[i.row]]];
}
@end
static SongsVC *Songs(NSString *title, NSArray *(^source)(NSString *)) { SongsVC *v = [SongsVC new]; v.title = title; v.source = source; v.header = ![@[@"Tracks", @"Search", @"Recently Added"] containsObject:title]; return v; }
static NSArray *HomeKeys(void) {
  NSArray *all = @[@"Pinned", @"Continue listening", @"Recently played", @"Quick play", @"Recently added", @"Playlists"];
  NSArray *saved = [D arrayForKey:@"homeorder"]; return saved.count == all.count ? saved : all;
}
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
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Albums"; self.collectionView.backgroundColor = Paper(); [self.collectionView registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"a"]; names = Names(@"album"); }
- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)s { return names.count; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)i {
  UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"a" forIndexPath:i];
  [cell.contentView.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
  UIImageView *v = Cover(CGRectMake(0, 0, 138, 138));
  v.image = Art([Library filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"album == %@", names[i.item]]].firstObject);
  UILabel *l = InkLabel(CGRectMake(0, 142, 138, 30)); l.text = names[i.item]; l.font = [OMFont plain:14];
  [cell.contentView addSubview:v]; [cell.contentView addSubview:l]; return cell;
}
- (void)collectionView:(UICollectionView *)c didSelectItemAtIndexPath:(NSIndexPath *)i { Push(self, Group(@"album", names[i.item])); }
@end

// Library menu, artist list and playlist list.
@interface ImportVC : UITableViewController
@property NSString *path;
@end
@implementation ImportVC { NSMutableArray *names; }
- (void)viewDidLoad {
  [super viewDidLoad]; self.title = self.path.lastPathComponent; names = [NSMutableArray array];
  for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.path error:nil]) {
    BOOL dir = NO; [[NSFileManager defaultManager] fileExistsAtPath:[self.path stringByAppendingPathComponent:n] isDirectory:&dir];
    if (dir) [names addObject:[n stringByAppendingString:@"/"]]; else if ([n.pathExtension.lowercaseString hasPrefix:@"m3u"]) [names addObject:n];
  }
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return names.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i { UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil]; c.textLabel.text = names[i.row]; return c; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  NSString *n = names[i.row], *full = [self.path stringByAppendingPathComponent:n];
  if ([n hasSuffix:@"/"]) { ImportVC *v = [ImportVC new]; v.path = full; [self.navigationController pushViewController:v animated:YES]; return; }
  NSArray *ids = M3U(full, Library);
  if (ids.count) {
    NSMutableDictionary *m = [[D dictionaryForKey:@"playlists"] ?: @{} mutableCopy]; m[n.stringByDeletingPathExtension] = ids; [D setObject:m forKey:@"playlists"];
    [self.navigationController popToRootViewControllerAnimated:YES];
  }
  Toast(ids.count ? [NSString stringWithFormat:@"Imported %lu songs", (unsigned long)ids.count] : @"No songs in it match your library");
}
@end
@interface MenuVC : UITableViewController
@property NSString *kind;
@end
@implementation MenuVC { NSArray *rows; NSMutableArray *taps; NSString *stamp; }
- (void)viewDidLoad { [super viewDidLoad]; [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:@"lib" object:nil];
  if ([self.kind isEqual:@"Playlists"]) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Import" style:UIBarButtonItemStylePlain target:self action:@selector(importList)]; }
- (void)importList { ImportVC *v = [ImportVC new]; v.path = @"/var/mobile"; Push(self, v); }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { return [self.kind isEqual:@"Playlists"] ? 68 : 44; }
- (void)tile:(UIButton *)b { Push(self, taps[b.tag]); }
- (void)settings { UIViewController *v = [NSClassFromString(@"SettingsVC") new]; v.title = @"Settings"; Push(self, v); }
- (CGFloat)section:(NSString *)title items:(NSArray *)items in:(UIView *)box y:(CGFloat)y {
  UILabel *h = InkLabel(CGRectMake(14, y+16, 290, 30)); h.text = title; h.font = [OMFont bold:22]; [box addSubview:h];
  y += 56;
  for (NSUInteger i = 0; i < items.count; i++) {
    NSDictionary *x = items[i];
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(14 + (i%2)*154, y + (i/2)*174, 138, 168);
    UIImageView *c = Cover(CGRectMake(0, 0, 138, 138)); c.image = x[@"art"]; [b addSubview:c];
    UILabel *l = InkLabel(CGRectMake(0, 142, 138, 22)); l.text = x[@"name"]; l.font = [OMFont plain:14]; [b addSubview:l];
    b.tag = taps.count; [taps addObject:x[@"page"]];
    [b addTarget:self action:@selector(tile:) forControlEvents:UIControlEventTouchUpInside]; [box addSubview:b];
  }
  return y + ((items.count+1)/2)*174;
}
- (void)refresh {
  if ([self.kind isEqual:@"Artists"]) rows = Names(@"artist");
  else if ([self.kind isEqual:@"Playlists"]) rows = [Playlists().allKeys sortedArrayUsingSelector:@selector(compare:)];
  else rows = MenuNames();
  NSString *now = [NSString stringWithFormat:@"%p %@ %@ %@ %ld", Library, Playlists(), Accent(), Paper(), (long)[D integerForKey:@"coverv"]];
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
    [lists addObject:@{@"name": n, @"art": PlaylistArt(n, Tracks(Playlists()[n])) ?: [UIImage new],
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
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = rows[i.row]; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  if ([self.kind isEqual:@"Playlists"]) c.imageView.image = Fit(PlaylistArt(rows[i.row], Tracks(Playlists()[rows[i.row]])), 56);
  if (!self.kind) { c.textLabel.font = [OMFont plain:20]; c.imageView.image = Icon(MenuIcon(rows[i.row]), 26); }
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  NSString *n = rows[i.row];
  if ([self.kind isEqual:@"Artists"]) Push(self, Group(@"artist", n));
  else if ([self.kind isEqual:@"Playlists"]) Push(self, Songs(n, ^(NSString *q) { return Tracks(Playlists()[n]); }));
  else Open(self, n);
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
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:[self added:self.path] ? @"Added ✓" : @"Use this" style:UIBarButtonItemStyleDone target:self action:@selector(use)];
}
- (BOOL)added:(NSString *)p { for (NSString *f in [D arrayForKey:@"folders"]) if ([f.stringByStandardizingPath isEqual:p.stringByStandardizingPath]) return YES; return NO; }
- (void)use {
  if ([self added:self.path]) { Toast(@"That folder is already added"); return; }
  [D setObject:[([D arrayForKey:@"folders"] ?: @[]) arrayByAddingObject:self.path.stringByStandardizingPath] forKey:@"folders"]; LoadLibrary(); [self.navigationController popToRootViewControllerAnimated:YES];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return dirs.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = dirs[i.row];
  c.accessoryType = [self added:[self.path stringByAppendingPathComponent:dirs[i.row]]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone; return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  FolderVC *v = [FolderVC new]; v.path = [self.path stringByAppendingPathComponent:dirs[i.row]];
  [self.navigationController pushViewController:v animated:YES];
}
@end

@interface FoldersVC : UITableViewController
@end
@implementation FoldersVC
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Folders"; self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (void)add { FolderVC *v = [FolderVC new]; v.path = @"/var/mobile"; Push(self, v); }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [D arrayForKey:@"folders"].count; }
- (NSArray *)inside:(NSString *)p {
  NSString *prefix = [p stringByAppendingString:@"/"];
  return [Library filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *x, NSDictionary *b) { return [[x[@"url"] path] hasPrefix:prefix]; }]];
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { return 64; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  NSString *p = [D arrayForKey:@"folders"][i.row];
  c.textLabel.text = p.lastPathComponent; c.detailTextLabel.text = [NSString stringWithFormat:@"%lu tracks · %@", (unsigned long)[self inside:p].count, p];
  c.imageView.image = Icon(@"folder", 30);
  UISwitch *w = [UISwitch new]; w.on = ![[D arrayForKey:@"off"] containsObject:p]; w.tag = i.row; [w addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged]; c.accessoryView = w;
  return c;
}
- (void)flip:(UISwitch *)w {
  NSString *p = [D arrayForKey:@"folders"][w.tag];
  NSMutableArray *off = [[D arrayForKey:@"off"] ?: @[] mutableCopy];
  if (w.on) [off removeObject:p]; else [off addObject:p];
  [D setObject:off forKey:@"off"]; Scan(NO);
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  NSString *p = [D arrayForKey:@"folders"][i.row];
  Push(self, Songs(p.lastPathComponent, ^(NSString *q) { return [self inside:p]; }));
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)i {
  NSMutableArray *f = [[D arrayForKey:@"folders"] mutableCopy]; [f removeObjectAtIndex:i.row];
  [D setObject:f forKey:@"folders"]; [t reloadData]; Scan(NO);
}
@end

@interface LBVC : UITableViewController
@end
@implementation LBVC
- (instancetype)init { self = [super initWithStyle:UITableViewStyleGrouped]; self.title = @"ListenBrainz"; return self; }
- (BOOL)on { return [D stringForKey:@"lb"].length > 0; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return self.on ? 4 : 1; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { return 68; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return [NSString stringWithFormat:@"%lu listens waiting to be sent. They are sent over Wi-Fi while the app is running. %@", (unsigned long)[D arrayForKey:@"qlb"].count, [D stringForKey:@"lblast"] ?: @""];
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
  NSArray *a = self.on ? @[@[[D stringForKey:@"lbuser"] ?: @"Connected", @"Track your listening on ListenBrainz."], @[@"Scrobbling", @"Send the songs you listen to."],
    @[@"Show Now Playing", @"Show the current song on your profile."], @[@"Disconnect ListenBrainz", @""]] : @[@[@"Connect ListenBrainz", @"Track your listening and show what is playing."]];
  c.textLabel.text = a[i.row][0]; c.detailTextLabel.text = a[i.row][1]; c.detailTextLabel.textColor = [UIColor grayColor];
  if (self.on && (i.row == 1 || i.row == 2)) {
    UISwitch *w = [UISwitch new]; w.on = ![D boolForKey:i.row == 1 ? @"lboff" : @"npoff"]; w.tag = i.row;
    [w addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged]; c.accessoryView = w;
  } else if (!self.on || i.row == 3) c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  return c;
}
- (void)flip:(UISwitch *)w { [D setBool:!w.on forKey:w.tag == 1 ? @"lboff" : @"npoff"]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  if (self.on) { if (i.row == 3) { [D removeObjectForKey:@"lb"]; [D removeObjectForKey:@"lbuser"]; [t reloadData]; } return; }
  UIAlertController *a = [UIAlertController alertControllerWithTitle:@"ListenBrainz" message:@"Paste your user token from listenbrainz.org/settings" preferredStyle:UIAlertControllerStyleAlert];
  [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"User token"; f.autocorrectionType = UITextAutocorrectionTypeNo; f.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:@"Connect" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
    ListenBrainzConnect(a.textFields[0].text, ^(NSString *error) { if (error) Toast(error); [t reloadData]; });
  }]];
  [self presentViewController:a animated:YES completion:nil];
}
@end
static void Open(UIViewController *from, NSString *n) {
  if ([n isEqual:@"Shuffle Library"]) {
    NSMutableArray *a = [Library mutableCopy];
    for (NSUInteger i = a.count; i > 1; i--) [a exchangeObjectAtIndex:i-1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
    [Player shared].shuffle = YES; if (a.count) [[Player shared] play:a at:0]; return;
  }
  if ([n isEqual:@"Playlists"] || [n isEqual:@"Artists"]) { MenuVC *v = [MenuVC new]; v.kind = v.title = n; Push(from, v); }
  else if ([n isEqual:@"Albums"]) Push(from, [AlbumsVC new]);
  else if ([n isEqual:@"Folders"]) Push(from, [FoldersVC new]);
  else if ([n isEqual:@"Loved"]) Push(from, Songs(n, ^(NSString *q) { return Tracks([D arrayForKey:@"loved"]); }));
  else Push(from, Songs(n, ^(NSString *q) { return (NSArray *)Library; }));
}

@interface ColorsVC : UITableViewController
@end
@implementation ColorsVC
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Custom theme"; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 6; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
  if (i.row == 5) { c.textLabel.text = @"Use this theme"; c.textLabel.textColor = t.tintColor; return c; }
  LoadPalette();
  NSArray *now = [D arrayForKey:@"custom"]; int rgb = now.count == 5 ? [now[i.row] intValue] : (int[5]){0x121212, 0x1f1f1f, 0xffffff, 0xb3b3b3, 0x1ed760}[i.row];
  c.textLabel.text = @[@"Background", @"Surface", @"Text", @"Secondary text", @"Accent"][i.row];
  c.detailTextLabel.text = [NSString stringWithFormat:@"#%06X", rgb];
  UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)]; dot.backgroundColor = RGB(rgb); dot.layer.cornerRadius = 13; dot.layer.borderWidth = 1; dot.layer.borderColor = [UIColor grayColor].CGColor; c.accessoryView = dot;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  if (i.row == 5) { [D setInteger:7 forKey:@"theme"]; [(id)[UIApplication sharedApplication].delegate performSelector:@selector(build)]; return; }
  UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Hex color" message:@"Six characters, like A0B4F0" preferredStyle:UIAlertControllerStyleAlert];
  [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.autocorrectionType = UITextAutocorrectionTypeNo; }];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
    NSString *hex = [a.textFields[0].text stringByReplacingOccurrencesOfString:@"#" withString:@""]; unsigned v = 0;
    if (hex.length != 6 || ![[NSScanner scannerWithString:hex] scanHexInt:&v]) return;
    NSArray *now = [D arrayForKey:@"custom"];
    NSMutableArray *m = [now.count == 5 ? now : @[@0x121212, @0x1f1f1f, @0xffffff, @0xb3b3b3, @0x1ed760] mutableCopy];
    m[i.row] = @(v); [D setObject:m forKey:@"custom"]; [t reloadData];
  }]];
  [self presentViewController:a animated:YES completion:nil];
}
@end

static NSArray *RomanModes(void) { return @[@"Show Both", @"Only Show Romanization", @"Disable Romanization"]; }

@interface HomeEditVC : UITableViewController
@end
@implementation HomeEditVC { NSMutableArray *keys; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Edit Home"; keys = [HomeKeys() mutableCopy]; self.tableView.editing = YES; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return keys.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  c.textLabel.text = keys[i.row];
  UISwitch *w = [UISwitch new]; w.on = ![[D arrayForKey:@"homeoff"] containsObject:keys[i.row]]; w.accessibilityLabel = keys[i.row];
  [w addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged]; c.editingAccessoryView = w; return c;
}
- (void)flip:(UISwitch *)w {
  NSMutableArray *off = [[D arrayForKey:@"homeoff"] ?: @[] mutableCopy];
  if (w.on) [off removeObject:w.accessibilityLabel]; else [off addObject:w.accessibilityLabel];
  [D setObject:off forKey:@"homeoff"];
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)i { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)t shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)i { return NO; }
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)i { return YES; }
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
  NSString *k = keys[a.row]; [keys removeObjectAtIndex:a.row]; [keys insertObject:k atIndex:b.row]; [D setObject:keys forKey:@"homeorder"];
}
@end

@interface HomeVC : UITableViewController
@end
@implementation HomeVC { NSMutableArray *taps; NSMutableDictionary *held; }
- (void)hold:(UILongPressGestureRecognizer *)g {
  NSDictionary *t = held[@(g.view.tag)];
  if (g.state != UIGestureRecognizerStateBegan || !t) return;
  CardVC *c = [CardVC new]; c.name = t[@"title"]; c.song = t; c.image = Art(t); c.modalPresentationStyle = UIModalPresentationOverFullScreen;
  void (^go)(NSString *, NSString *) = ^(NSString *k, NSString *v) { Push(self, Group(k, v)); };
  c.items = @[@[@"Play", @"play", ^{ [[Player shared] play:@[t] at:0]; }], @[@"Play Next", @"next", ^{ Enqueue(@[t], YES); }], @[@"Add to a Playlist…", @"addlist", ^{ PickListVC *v = [PickListVC new]; v.song = Id(t); [self.tabBarController presentViewController:[[UINavigationController alloc] initWithRootViewController:v] animated:YES completion:nil]; }],
    @[@"Add to Queue", @"queue", ^{ Enqueue(@[t], NO); }],
    @[@"Go to Album", @"album", ^{ go(@"album", t[@"album"]); }], @[@"Go to Artist", @"artist", ^{ NSArray *a = Artists(t); if (a.count == 1) go(@"artist", a[0]); else Sheet(self, @"Artists", a, ^(NSString *n) { go(@"artist", n); }); }],
    @[@"Details", @"note", ^{ ShowDetails(self.tabBarController, t); }], @[@"Delete Song", @"folder", ^{ DeleteSong(self.tabBarController, t); }]];
  [self.tabBarController presentViewController:c animated:YES completion:nil];
}
- (void)viewDidLoad { [super viewDidLoad]; self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone; [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:@"lib" object:nil]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self refresh]; }
- (void)tile:(UIButton *)b { void (^run)(void) = taps[b.tag]; run(); }
- (void)edit { Push(self, [HomeEditVC new]); }
- (void)refresh {
  taps = [NSMutableArray array]; held = [NSMutableDictionary dictionary];
  UIView *v = [UIView new]; CGFloat y = 0;
  NSArray *recent = Tracks([D arrayForKey:@"recent"]);
  NSDictionary *plays = [D dictionaryForKey:@"plays"];
  NSArray *most = Tracks([[plays keysSortedByValueUsingSelector:@selector(compare:)] reverseObjectEnumerator].allObjects);
  NSArray *added = [Library sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"added" ascending:NO]]];
  for (NSString *k in HomeKeys()) {
    if ([[D arrayForKey:@"homeoff"] containsObject:k]) continue;
    BOOL lists = [k isEqual:@"Playlists"] || [k isEqual:@"Pinned"];
    NSArray *items = [k isEqual:@"Pinned"] ? [D arrayForKey:@"pins"] : lists ? [Playlists().allKeys sortedArrayUsingSelector:@selector(compare:)] : [k isEqual:@"Continue listening"] ? [recent subarrayWithRange:NSMakeRange(0, MIN(recent.count, 1))] : [k isEqual:@"Recently played"] ? recent : [k isEqual:@"Quick play"] ? most : added;
    if (!items.count) continue;
    UILabel *h = InkLabel(CGRectMake(14, y+12, 292, 28)); h.text = k; h.font = [OMFont bold:20]; [v addSubview:h];
    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0, y+46, 320, 160)]; [v addSubview:sc];
    NSUInteger n = MIN(items.count, 12); sc.contentSize = CGSizeMake(14+n*134, 160);
    for (NSUInteger i = 0; i < n; i++) {
      id x = items[i];
      UIButton *b = Button(sc, @"", 1, CGRectMake(14+i*134, 0, 122, 150), self, @selector(tile:)); b.tag = taps.count;
      UIImageView *c = Cover(CGRectMake(0, 0, 122, 122)); c.image = lists ? PlaylistArt(x, Tracks(Playlists()[x])) : Art(x); [b addSubview:c];
      UILabel *l = InkLabel(CGRectMake(0, 126, 122, 20)); l.font = [OMFont plain:13]; if (lists) l.text = x; else l.attributedText = Titled(x, l.font, Ink()); [b addSubview:l];
      if (lists) [taps addObject:^{ Push(self, Songs(x, ^(NSString *q) { return Tracks(Playlists()[x]); })); }];
      else { held[@(b.tag)] = x; [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hold:)]]; [taps addObject:^{ [[Player shared] play:items at:i]; }]; }
    }
    y += 208;
  }
  UIButton *ed = Button(v, @"Edit Home", 16, CGRectMake(80, y+10, 160, 36), self, @selector(edit)); [ed setImage:Icon(@"sliders", 20) forState:UIControlStateNormal]; ed.titleEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 0);
  v.frame = CGRectMake(0, 0, 320, y+180); self.tableView.tableHeaderView = v;
}
@end

// Settings rows drawn as rounded cards.
@interface RoundCell : OMCell
@end
@implementation RoundCell
- (void)setFrame:(CGRect)f { f.origin.x += 12; f.size.width -= 24; [super setFrame:f]; }
@end

// Looks at the latest GitHub release of evergreenpro/openmusic.
static void CheckUpdate(UIViewController *from, BOOL asked) {
  if (!asked && [D boolForKey:@"noupdate"]) return;
  [[[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:@"https://api.github.com/repos/evergreenpro/openmusic/releases/latest"] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
    NSDictionary *j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    NSString *tag = [j isKindOfClass:[NSDictionary class]] ? [j[@"tag_name"] description] : nil;
    NSString *latest = [tag stringByTrimmingCharactersInSet:[NSCharacterSet letterCharacterSet]];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!latest || [latest compare:VERSION options:NSNumericSearch] != NSOrderedDescending) { if (asked) Toast(e ? @"Couldn't check for updates" : @"You're up to date"); return; }
      UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Update available" message:[NSString stringWithFormat:@"Version %@ is out.", latest] preferredStyle:UIAlertControllerStyleAlert];
      [a addAction:[UIAlertAction actionWithTitle:@"Install" style:UIAlertActionStyleDefault handler:^(id x) { [[UIApplication sharedApplication] openURL:[NSURL URLWithString:j[@"html_url"]] options:@{} completionHandler:nil]; }]];
      [a addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:nil]];
      [a addAction:[UIAlertAction actionWithTitle:@"Don't show again" style:UIAlertActionStyleDefault handler:^(id x) { [D setBool:YES forKey:@"noupdate"]; }]];
      [from presentViewController:a animated:YES completion:nil];
    });
  }] resume];
}
@interface KDEVC : UITableViewController
@end
@implementation KDEVC { NSArray *found; }
- (instancetype)init { self = [super initWithStyle:UITableViewStyleGrouped]; self.title = @"KDE Connect"; return self; }
- (void)viewDidLoad {
  [super viewDidLoad]; self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 130)];
  [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:@"kde" object:nil];
  if ([D boolForKey:@"kde"]) KDEAnnounce();
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; self.tableView.backgroundColor = InSheet(self) ? SheetColor() : Paper(); [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { if (s) found = KDEDevices(); return s == 0 ? 1 : found.count + 1; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s ? @"Devices" : nil; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
  return s ? @"Use the same Wi-Fi, and keep KDE Connect running on the computer. Controls work while OpenMusic is open or playing." : KDEStatus();
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[OMCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil]; c.backgroundColor = CardColor();
  if (!i.section) {
    c.textLabel.text = @"Media control"; UISwitch *w = [UISwitch new]; w.on = [D boolForKey:@"kde"]; [w addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged]; c.accessoryView = w;
  } else if (i.row >= (NSInteger)found.count) {
    c.textLabel.text = @"Find devices"; c.textLabel.textColor = Accent();
  } else {
    NSDictionary *d = found[i.row];
    c.textLabel.text = d[@"name"];
    c.detailTextLabel.text = [d[@"paired"] boolValue] ? @"Paired · tap to unpair" : [d[@"incoming"] boolValue] ? [@"Wants to pair · code " stringByAppendingString:d[@"code"]] : [d[@"waiting"] boolValue] ? [@"Accept on the computer · code " stringByAppendingString:d[@"code"]] : @"Tap to pair";
  }
  return c;
}
- (void)flip:(UISwitch *)w { KDESetEnabled(w.on); }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  if (!i.section) return;
  NSArray *all = found;
  if (i.row >= (NSInteger)all.count) { if (![D boolForKey:@"kde"]) KDESetEnabled(YES); else KDEAnnounce(); [t reloadData]; return; }
  NSDictionary *d = all[i.row];
  if ([d[@"paired"] boolValue]) Sheet(self, d[@"name"], @[@"Unpair"], ^(NSString *x) { KDEPair(d[@"id"], NO); });
  else if ([d[@"incoming"] boolValue]) Sheet(self, [@"Code " stringByAppendingString:d[@"code"]], @[@"Accept", @"Reject"], ^(NSString *x) { KDEPair(d[@"id"], [x isEqual:@"Accept"]); });
  else KDEPair(d[@"id"], YES);
}
@end

@interface NowCard : UIView
@end
@implementation NowCard { UIImageView *art; UILabel *title, *artist, *gone, *len; UIProgressView *bar; NSMutableArray *bars; NSTimer *timer; }
- (instancetype)initWithFrame:(CGRect)f {
  self = [super initWithFrame:f]; self.userInteractionEnabled = NO; CGFloat w = f.size.width;
  art = Cover(CGRectMake(12, 12, 46, 46)); [self addSubview:art];
  title = InkLabel(CGRectMake(70, 14, w-112, 22)); title.font = [OMFont bold:15]; artist = InkLabel(CGRectMake(70, 36, w-112, 18)); artist.font = [OMFont plain:12]; artist.textColor = Subdued();
  bar = [[UIProgressView alloc] initWithFrame:CGRectMake(12, 70, w-24, 3)]; bar.progressTintColor = Accent();
  gone = InkLabel(CGRectMake(12, 76, 60, 16)); len = InkLabel(CGRectMake(w-72, 76, 60, 16)); len.textAlignment = NSTextAlignmentRight;
  for (UILabel *l in @[gone, len]) { l.font = [OMFont plain:11]; l.textColor = Subdued(); }
  for (UIView *v in @[title, artist, bar, gone, len]) [self addSubview:v];
  bars = [NSMutableArray array];
  for (int i = 0; i < 3; i++) { CALayer *b = [CALayer layer]; b.backgroundColor = Accent().CGColor; b.anchorPoint = CGPointMake(.5, 1); b.bounds = CGRectMake(0, 0, 3, 16); b.position = CGPointMake(w-30+i*6, 43); b.cornerRadius = 1; [self.layer addSublayer:b]; [bars addObject:b]; }
  return self;
}
- (void)tick {
  Player *p = [Player shared]; NSDictionary *t = p.track; double at = CMTimeGetSeconds(p.av.currentTime), d = [t[@"duration"] doubleValue]; if (isnan(at)) at = 0;
  art.image = Art(t); title.attributedText = t ? Titled(t, title.font, Ink()) : nil; artist.text = t[@"artist"]; bar.progress = d ? at/d : 0;
  gone.text = [NSString stringWithFormat:@"%d:%02d", (int)at/60, (int)at%60]; len.text = [NSString stringWithFormat:@"%d:%02d", (int)d/60, (int)d%60];
  for (int i = 0; i < 3; i++) {
    CALayer *b = bars[i];
    if (p.paused) { [b removeAllAnimations]; b.transform = CATransform3DMakeScale(1, .25, 1); continue; }
    if ([b animationForKey:@"beat"]) continue;
    b.transform = CATransform3DIdentity;
    CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"transform.scale.y"]; m.fromValue = @.25; m.toValue = @1; m.duration = .32 + i*.09; m.autoreverses = YES; m.repeatCount = HUGE_VALF; [b addAnimation:m forKey:@"beat"];
  }
}
- (void)didMoveToWindow {
  [timer invalidate]; timer = nil;
  if (self.window) { [self tick]; timer = [NSTimer scheduledTimerWithTimeInterval:.5 target:self selector:@selector(tick) userInfo:nil repeats:YES]; }
}
@end

@interface SettingsVC : UITableViewController <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property NSString *page;
@end
@implementation SettingsVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }
- (void)viewDidLoad {
  [super viewDidLoad]; if (self.page) self.title = self.page;
  if (self.page && InSheet(self)) {
    UIButton *back = CloseButton(self, @selector(goBack)); [back setTitle:@"‹" forState:UIControlStateNormal]; back.titleLabel.font = [UIFont boldSystemFontOfSize:20];
    UIBarButtonItem *gap = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil]; gap.width = 4;
    self.navigationItem.leftBarButtonItems = @[gap, [[UIBarButtonItem alloc] initWithCustomView:back]];
  }
  self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 130)]; self.tableView.separatorColor = [UIColor colorWithWhite:.5 alpha:.25];
  [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:@"lib" object:nil];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; self.tableView.backgroundColor = InSheet(self) ? SheetColor() : Paper(); [self.tableView reloadData]; }
// Each section: @[header, rows]
- (NSArray *)sections {
  if ([self.page isEqual:@"Library"]) return @[@[@"Music", @[@"Media library access", @"Add music folder", @"Music folders"]], @[@"Maintenance", @[@"Rescan library", @"Force rescan (rebuild cache)", @"Remove all folders"]]];
  if ([self.page isEqual:@"Appearance"]) return @[@[@"Theme", @[@"Theme", @"Accent color", @"Auto theme style", @"Custom theme colors", @"Use system font"]],
    @[@"Lyrics", @[@"Lyrics in Now Playing", @"Romanization", @"Word-by-word bounce", @"Progress bar in landscape", @"Blurred landscape background"]],
    @[@"Navigation", @[@"Navigation bar", @"Now playing pill", @"Shuffle and repeat in queue", @"Rim", @"Rim size", @"Pill radius"]], @[@"Other", @[@"Hide volume bar", @"Hide Home tab", @"Profile on top", @"Hide headers"]]];
  if ([self.page isEqual:@"Playback"]) return @[@[@"Scrobbling", @[@"ListenBrainz", @"Last.fm API key and secret", @"Last.fm login", @"Libre.fm login"]], @[@"Remote control", @[@"KDE Connect"]]];
  if (self.navigationController.presentingViewController && [Player shared].track) return @[@[@"", @[@"profile"]], @[@"Now playing", @[@"nowplaying"]], @[@"Your collection", @[@"stats"]], @[@"", @[@"Library", @"Appearance", @"Playback"]], @[@"About", @[@"about", @"Check for updates"]]];
  return @[@[@"", @[@"profile"]], @[@"Your collection", @[@"stats"]], @[@"", @[@"Library", @"Appearance", @"Playback"]], @[@"About", @[@"about", @"Check for updates"]]];
}
// key, choices, default index
- (NSArray *)option:(NSString *)n {
  NSDictionary *flags = @{@"Use system font": @"sysfont", @"Rim": @"rim", @"Hide volume bar": @"novol", @"Hide Home tab": @"nohome", @"Profile on top": @"avatar", @"Hide headers": @"hidehead", @"Blurred landscape background": @"landblur", @"Shuffle and repeat in queue": @"inqueue"};
  if (flags[n]) return @[flags[n], @[@"Off", @"On"]];
  NSDictionary *inverse = @{@"Lyrics in Now Playing": @"nolyric", @"Word-by-word bounce": @"nobounce", @"Progress bar in landscape": @"nolandbar"};
  if (inverse[n]) return @[inverse[n], @[@"On", @"Off"]];
  if ([n isEqual:@"Theme"]) return @[@"theme", ThemeNames()];
  if ([n isEqual:@"Accent color"]) return @[@"accent", AccentNames()];
  if ([n isEqual:@"Auto theme style"]) return @[@"autostyle", @[@"Light", @"Neutral", @"Dark"], @1];
  if ([n isEqual:@"Romanization"]) return @[@"roman", RomanModes()];
  if ([n isEqual:@"Navigation bar"]) return @[@"barstyle", @[@"Floating", @"Normal", @"Curved"]];
  if ([n isEqual:@"Now playing pill"]) return @[@"pillstyle", @[@"Floating", [D integerForKey:@"barstyle"] == 1 ? @"Normal" : @"Normal (changes nav bar)"]];
  return nil;
}
- (NSString *)value:(NSArray *)o {
  NSInteger i = [D objectForKey:o[0]] ? [D integerForKey:o[0]] : (o.count > 2 ? [o[2] intValue] : 0);
  return o[1][MIN(MAX(i, 0), (NSInteger)[o[1] count]-1)];
}
- (NSString *)photo { return PhotoPath(); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return [self sections].count; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [[self sections][s][1] count]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return [self sections][s][0]; }
- (CGFloat)tableView:(UITableView *)t heightForHeaderInSection:(NSInteger)sec { return sec == 0 && !self.page ? 8 : 34; }
- (NSString *)row:(NSIndexPath *)i { return [self sections][i.section][1][i.row]; }
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)i { NSString *n = [self row:i]; return [n isEqual:@"nowplaying"] ? 100 : [n isEqual:@"profile"] ? 84 : [n isEqual:@"stats"] ? 196 : [n isEqual:@"about"] ? [self aboutHeight] + 152 : 48; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
  UITableViewCell *c = [[RoundCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
  c.backgroundColor = InSheet(self) ? SheetCard() : CardColor(); NSString *n = [self row:i];
  if ([n isEqual:@"nowplaying"]) { [c.contentView addSubview:[[NowCard alloc] initWithFrame:CGRectMake(0, 0, t.bounds.size.width-24, 100)]]; return c; }
  if ([n isEqual:@"profile"]) {
    UIImageView *v = Cover(CGRectMake(14, 12, 60, 60)); v.image = [UIImage imageWithContentsOfFile:[self photo]]; v.layer.cornerRadius = 30; [c.contentView addSubview:v];
    UILabel *l = InkLabel(CGRectMake(88, 28, 165, 28)); l.text = [D stringForKey:@"name"] ?: @"Your name"; l.font = [OMFont bold:20]; [c.contentView addSubview:l];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  } else if ([n isEqual:@"stats"]) {
    NSMutableSet *genres = [NSMutableSet set];
    for (NSDictionary *x in Library) if (x[@"genre"]) [genres addObject:x[@"genre"]];
    NSArray *st = @[@[@"Tracks", @(Library.count)], @[@"Albums", @(Names(@"album").count)], @[@"Genres", @(genres.count)], @[@"Loved", @([[D arrayForKey:@"loved"] count])], @[@"Playlists", @(Playlists().count)], @[@"Artists", @(Names(@"artist").count)]];
    for (int k = 0; k < 6; k++) {
      UILabel *big = InkLabel(CGRectMake(18+(k%2)*140, 12+(k/2)*60, 120, 28)); big.font = [OMFont bold:22]; big.text = [st[k][1] description];
      UILabel *small = InkLabel(CGRectMake(18+(k%2)*140, 40+(k/2)*60, 120, 18)); small.text = st[k][0]; small.textColor = Subdued(); small.font = [OMFont plain:13];
      [c.contentView addSubview:big]; [c.contentView addSubview:small];
    }
  } else if ([n isEqual:@"about"]) {
    UILabel *l = InkLabel(CGRectMake(16, 12, 264, [self aboutHeight])); l.numberOfLines = 0; l.font = [OMFont plain:14];
    l.text = [NSString stringWithFormat:@"OpenMusic\nVersion %@\nDeveloper: evergreenpro\n\nThe fully fledged modern music player for old iPhones. Your own music, lyrics, playlists and scrobbling.", VERSION];
    [c.contentView addSubview:l];
    UIButton *give = Button(c.contentView, @"Donate", 18, CGRectMake(16, [self aboutHeight] + 22, 264, 40), self, @selector(donate));
    UILabel *note = InkLabel(CGRectMake(16, [self aboutHeight] + 70, 264, 74)); note.numberOfLines = 0; note.font = [OMFont plain:13]; note.textColor = Subdued(); note.adjustsFontSizeToFitWidth = YES;
    note.text = @"No data is collected and all data stays on your device unless you connect apps.\n\nOpenMusic is fully open source."; [c.contentView addSubview:note];
    give.backgroundColor = Accent(); give.tintColor = [UIColor whiteColor]; give.layer.cornerRadius = 12;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
  } else {
    c.textLabel.text = n; c.textLabel.adjustsFontSizeToFitWidth = YES; c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    NSUInteger k = [@[@"Library", @"Appearance", @"Playback"] indexOfObject:n];
    if (!self.page && k != NSNotFound) {
      c.imageView.image = Icon(@[@"folder", @"settings", @"play"][k], 24); c.imageView.tintColor = RGB(k == 0 ? 0x5ab0f5 : k == 1 ? 0xbf6bd0 : 0x7c87d6);
    } else { NSArray *o = [self option:n]; if (o) c.detailTextLabel.text = [self value:o];
      if ([n isEqual:@"Rim size"]) c.detailTextLabel.text = [NSString stringWithFormat:@"%g px", [D objectForKey:@"rimw"] ? [D floatForKey:@"rimw"] : 1];
      if ([n isEqual:@"Pill radius"]) c.detailTextLabel.text = [NSString stringWithFormat:@"%g pt", [D objectForKey:@"radius"] ? [D floatForKey:@"radius"] : 29]; }
  }
  return c;
}
- (void)tableView:(UITableView *)t willDisplayCell:(UITableViewCell *)c forRowAtIndexPath:(NSIndexPath *)i {
  UIRectCorner k = 0; if (!i.row) k |= UIRectCornerTopLeft|UIRectCornerTopRight;
  if (i.row == [t numberOfRowsInSection:i.section]-1) k |= UIRectCornerBottomLeft|UIRectCornerBottomRight;
  CAShapeLayer *m = [CAShapeLayer layer]; m.path = [UIBezierPath bezierPathWithRoundedRect:c.bounds byRoundingCorners:k cornerRadii:CGSizeMake(18, 18)].CGPath; c.layer.mask = m;
}
- (void)tableView:(UITableView *)t willDisplayHeaderView:(UIView *)v forSection:(NSInteger)s { ((UITableViewHeaderFooterView *)v).textLabel.font = [OMFont plain:13]; }
- (CGFloat)aboutHeight {
  NSString *t = [NSString stringWithFormat:@"OpenMusic\nVersion %@\nDeveloper: evergreenpro\n\nThe fully fledged modern music player for old iPhones. Your own music, lyrics, playlists and scrobbling.", VERSION];
  return ceil([t boundingRectWithSize:CGSizeMake(264, 1000) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName: [OMFont plain:14]} context:nil].size.height) + 2;
}
- (void)goBack { [self.navigationController popViewControllerAnimated:YES]; }
- (void)donate {
  Sheet(self, @"Support OpenMusic", @[@"Buy Me a Coffee", @"UPI"], ^(NSString *x) {
    if (![x isEqual:@"UPI"]) { [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://buymeacoffee.com/evergreenpro"] options:@{} completionHandler:nil]; return; }
    Sheet(self, @"ashtonlezz@okaxis", @[@"Copy UPI ID", @"Open a UPI app"], ^(NSString *y) {
      if ([y hasPrefix:@"Copy"]) { [UIPasteboard generalPasteboard].string = @"ashtonlezz@okaxis"; Toast(@"UPI ID copied"); }
      else [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"upi://pay?pa=ashtonlezz@okaxis&pn=evergreenpro"] options:@{} completionHandler:^(BOOL ok) { if (!ok) Toast(@"No UPI app found"); }];
    });
  });
}
- (void)rebuild { [(id)[UIApplication sharedApplication].delegate performSelector:@selector(build)]; }
- (void)ask:(NSString *)title fields:(NSArray *)hints done:(void (^)(NSString *, NSString *))done {
  UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
  for (NSString *h in hints) [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = h; f.secureTextEntry = [h isEqual:@"Password"]; f.autocorrectionType = UITextAutocorrectionTypeNo; }];
  [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
  [a addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { done(a.textFields[0].text, a.textFields.count > 1 ? a.textFields[1].text : @""); }]];
  [self presentViewController:a animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info {
  UIImage *i = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
  [UIImageJPEGRepresentation(Fit(i, 120), .85) writeToFile:[self photo] atomically:YES];
  [p dismissViewControllerAnimated:YES completion:nil]; [self rebuild]; [self.tableView reloadData];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
  [t deselectRowAtIndexPath:i animated:YES];
  NSString *n = [self row:i];
  if ([@[@"stats", @"about"] containsObject:n]) return;
  if ([n isEqual:@"nowplaying"]) { NowVC *v = [NowVC new]; v.modalPresentationStyle = UIModalPresentationOverFullScreen; v.modalPresentationCapturesStatusBarAppearance = YES; [self.navigationController presentViewController:v animated:YES completion:nil]; return; }
  if ([n isEqual:@"Check for updates"]) { CheckUpdate(self, YES); return; }
  if ([n isEqual:@"profile"]) {
    Sheet(self, @"Profile", @[@"Change name", @"Change picture"], ^(NSString *x) {
      if ([x isEqual:@"Change name"]) { [self ask:x fields:@[@"Name"] done:^(NSString *one, NSString *two) { [D setObject:one forKey:@"name"]; [self rebuild]; [t reloadData]; }]; return; }
      UIImagePickerController *p = [UIImagePickerController new]; p.delegate = self; p.allowsEditing = YES; [self presentViewController:p animated:YES completion:nil];
    });
  } else if (!self.page) { SettingsVC *v = [SettingsVC new]; v.page = n; Push(self, v); }
  else if ([self option:n]) {
    NSArray *o = [self option:n];
    Pick(self, n, o[1], [self value:o], ^(NSString *x) { NSInteger pick = [o[1] indexOfObject:x]; [D setInteger:pick forKey:o[0]];
      if ([o[0] isEqual:@"pillstyle"] && pick) [D setInteger:1 forKey:@"barstyle"];
      [D synchronize]; [self rebuild]; [t reloadData]; });
  }
  else if ([n isEqual:@"Rim size"] || [n isEqual:@"Pill radius"]) {
    BOOL rim = [n hasPrefix:@"Rim"];
    [self ask:n fields:@[rim ? @"Pixels, 0.5 to 4" : @"Points, 0 to 29"] done:^(NSString *one, NSString *two) { if (one.length) { [D setFloat:one.floatValue forKey:rim ? @"rimw" : @"radius"]; [D synchronize]; [self rebuild]; } }];
  }
  else if ([n isEqual:@"Media library access"]) [MPMediaLibrary requestAuthorization:^(MPMediaLibraryAuthorizationStatus st) { dispatch_async(dispatch_get_main_queue(), ^{ Toast(st == MPMediaLibraryAuthorizationStatusAuthorized ? @"Allowed" : @"Access not allowed"); Scan(NO); }); }];
  else if ([n isEqual:@"Add music folder"]) { FolderVC *v = [FolderVC new]; v.path = @"/var/mobile"; Push(self, v); }
  else if ([n isEqual:@"Music folders"]) Push(self, [FoldersVC new]);
  else if ([n isEqual:@"Rescan library"]) Scan(NO);
  else if ([n hasPrefix:@"Force"]) Scan(YES);
  else if ([n hasPrefix:@"Remove"]) { [D removeObjectForKey:@"folders"]; Scan(NO); }
  else if ([n isEqual:@"Custom theme colors"]) Push(self, [ColorsVC new]);
  else if ([n isEqual:@"ListenBrainz"]) Push(self, [LBVC new]);
  else if ([n isEqual:@"KDE Connect"]) Push(self, [KDEVC new]);
  else if ([n hasPrefix:@"Last.fm API"]) [self ask:n fields:@[@"API key", @"Shared secret"] done:^(NSString *one, NSString *two) { [D setObject:one forKey:@"key"]; [D setObject:two forKey:@"secret"]; }];
  else {
    BOOL libre = [n hasPrefix:@"Libre"];
    [self ask:n fields:@[@"Username", @"Password"] done:^(NSString *one, NSString *two) {
      void (^done)(BOOL) = ^(BOOL ok) { Toast(ok ? @"Logged in" : @"Login failed"); };
      if (libre) LibreFMLogin(one, two, done); else LastFMLogin(one, two, done);
    }];
  }
}
@end

@interface App : UIResponder <UIApplicationDelegate>
@property UIWindow *window;
@end
@implementation App
- (void)build {
  LoadPalette();
  [UITableView appearance].backgroundColor = Paper();
  [UINavigationBar appearance].barTintColor = Paper(); [UITabBar appearance].barTintColor = Paper(); [UINavigationBar appearance].titleTextAttributes = @{NSForegroundColorAttributeName: Ink(), NSFontAttributeName: [OMFont bold:17]};
  [[UIBarButtonItem appearance] setTitleTextAttributes:@{NSFontAttributeName: [OMFont plain:17]} forState:UIControlStateNormal];
  [[UITabBarItem appearance] setTitleTextAttributes:@{NSFontAttributeName: [OMFont plain:10]} forState:UIControlStateNormal];
  
  [UINavigationBar appearance].barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault;
  [UITabBar appearance].barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault;
  [UISearchBar appearance].barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault;
  static UINavigationController *navs[4]; static Mini *mini; static UITabBarController *tc;
  if (!tc) {
    SongsVC *search = Songs(@"Search", ^(NSString *q) { return Find(q); });
    search.search = YES;
    NSArray *roots = @[[HomeVC new], [MenuVC new], search, [SettingsVC new]], *names = @[@"Home", @"Library", @"Search", @"Settings"], *icons = @[@"home", @"library", @"search", @"settings"];
    for (int i = 0; i < 4; i++) {
      UIViewController *v = roots[i]; v.title = names[i];
      navs[i] = [[UINavigationController alloc] initWithRootViewController:v]; navs[i].delegate = (id<UINavigationControllerDelegate>)self;
      v.tabBarItem = [[UITabBarItem alloc] initWithTitle:names[i] image:Icon(icons[i], 25) tag:i];
    }
    tc = [UITabBarController new];
    for (NSNumber *dir in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
      UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipe:)];
      sw.direction = dir.integerValue; sw.delegate = (id<UIGestureRecognizerDelegate>)self; [tc.view addGestureRecognizer:sw];
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(tintFromCover) name:@"track" object:nil];
  }
  NSMutableArray *tabs = [NSMutableArray array];
  if (![D boolForKey:@"nohome"]) [tabs addObject:navs[0]];
  [tabs addObject:navs[1]]; [tabs addObject:navs[2]];
  // Settings stays a tab while its pages are open, so the person isn't moved.
  BOOL moved = [D boolForKey:@"avatar"] && tc.selectedViewController == navs[3];
  if (![D boolForKey:@"avatar"]) [tabs addObject:navs[3]];
  if (![tc.viewControllers isEqual:tabs]) { UIViewController *was = tc.selectedViewController; tc.viewControllers = tabs; if ([tabs containsObject:was]) tc.selectedViewController = was; }
  [[UIApplication sharedApplication] setStatusBarStyle:Dark() ? UIStatusBarStyleLightContent : UIStatusBarStyleDefault];
  if (moved) { [navs[3] popToRootViewControllerAnimated:NO]; tc.selectedViewController = navs[1]; dispatch_async(dispatch_get_main_queue(), ^{ [self profile]; }); }
  self.window.tintColor = Accent();
  self.window.backgroundColor = tc.view.backgroundColor = Paper();
  if (self.window.rootViewController != tc) self.window.rootViewController = tc;
  for (UINavigationController *n in tabs) {
    Merge(n.navigationBar); n.navigationBar.tintColor = Accent();
    n.navigationBar.barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault;
    n.navigationBar.titleTextAttributes = @{NSForegroundColorAttributeName: Ink(), NSFontAttributeName: [OMFont bold:17]};
    for (UIViewController *v in n.viewControllers) {
      if (v == n.viewControllers.firstObject) (void)v.view; // build each tab early so switching is instant
      if ([v isKindOfClass:[SongsVC class]]) { [v setValue:nil forKey:@"tinted"]; UISearchBar *sb = [v valueForKey:@"bar"]; sb.barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault; sb.backgroundColor = Paper(); ((UITextField *)[sb valueForKey:@"searchField"]).textColor = Ink(); }
      if ([v isKindOfClass:[MenuVC class]]) [v setValue:nil forKey:@"stamp"];
      if (!v.isViewLoaded) continue;
      if ([v isKindOfClass:[UITableViewController class]]) { UITableView *t = ((UITableViewController *)v).tableView; t.backgroundColor = Paper(); t.tintColor = Accent(); [t reloadData]; }
      if ([v isKindOfClass:[UICollectionViewController class]]) { ((UICollectionViewController *)v).collectionView.backgroundColor = Paper(); [((UICollectionViewController *)v).collectionView reloadData]; }
    }
    [self navigationController:n willShowViewController:n.topViewController animated:NO];
  }
  if ([tc.presentedViewController isKindOfClass:[CardSheet class]]) { // the settings sheet follows the theme too
    UINavigationController *n = ((CardSheet *)tc.presentedViewController).inner; MergeWith(n.navigationBar, SheetColor()); n.navigationBar.tintColor = Accent(); n.navigationBar.barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault;
    for (UIViewController *v in n.viewControllers) if (v.isViewLoaded && [v isKindOfClass:[UITableViewController class]]) { ((UITableViewController *)v).tableView.backgroundColor = SheetColor(); [((UITableViewController *)v).tableView reloadData]; }
  }
  [mini stop]; mini = [[Mini alloc] initIn:tc];
  [[NSNotificationCenter defaultCenter] postNotificationName:@"lib" object:nil];
}
- (void)upload { FlushScrobbles(); }
- (void)share { dispatch_async(dispatch_get_main_queue(), ^{ KDEPublish(); }); }
- (void)navigationController:(UINavigationController *)n willShowViewController:(UIViewController *)v animated:(BOOL)a {
  BOOL root = v == n.viewControllers.firstObject, avatar = [D boolForKey:@"avatar"];
  [n setNavigationBarHidden:root && !avatar && [D boolForKey:@"hidehead"] animated:a];
  if (!root || !avatar) return;
  UILabel *l = InkLabel(CGRectMake(0, 0, 200, 34)); l.text = v.tabBarItem.title; l.font = [OMFont bold:24];
  v.navigationItem.titleView = [UIView new]; v.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:l];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(0, 0, 38, 38); b.layer.cornerRadius = 19; b.clipsToBounds = YES;
  UIImage *photo = [UIImage imageWithContentsOfFile:PhotoPath()];
  if (photo) [b setImage:photo forState:UIControlStateNormal];
  else { b.backgroundColor = Accent(); [b setTitle:[[([D stringForKey:@"name"] ?: @"O") substringToIndex:1] uppercaseString] forState:UIControlStateNormal]; }
  [b addTarget:self action:@selector(profile) forControlEvents:UIControlEventTouchUpInside];
  v.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:b];
}
- (void)profile {
  SettingsVC *v = [SettingsVC new]; v.title = @"Settings";
  v.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"✕" style:UIBarButtonItemStylePlain target:self action:@selector(closeSettings)];
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:v];
  MergeWith(n.navigationBar, SheetColor()); n.navigationBar.barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault;
  CardSheet *sheet = [CardSheet new]; sheet.inner = n; sheet.modalPresentationStyle = UIModalPresentationOverFullScreen;
  UILabel *head = InkLabel(CGRectMake(0, 0, 200, 32)); head.text = @"Settings"; head.font = [OMFont bold:24];
  v.navigationItem.titleView = [UIView new]; v.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:head];
  UIBarButtonItem *gap = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFixedSpace target:nil action:nil]; gap.width = 4;
  v.navigationItem.rightBarButtonItems = @[gap, [[UIBarButtonItem alloc] initWithCustomView:CloseButton(self, @selector(closeSettings))]];
  [self.window.rootViewController presentViewController:sheet animated:YES completion:nil];
}
- (void)closeSettings { [self.window.rootViewController dismissViewControllerAnimated:YES completion:nil]; }
- (void)applicationWillEnterForeground:(UIApplication *)a { if ([D boolForKey:@"kde"] && [Player shared].paused) KDEWake(); } // sockets die while asleep
- (void)resume { [[Player shared] restore]; }
- (void)applicationDidEnterBackground:(UIApplication *)a { [[Player shared] save]; [D synchronize]; }
- (void)applicationWillTerminate:(UIApplication *)a { [[Player shared] save]; [D synchronize]; }
- (void)repaint {
  LoadPalette(); self.window.tintColor = Accent();
  [UITableView appearance].backgroundColor = Paper();
  UITabBarController *tc = (UITabBarController *)self.window.rootViewController;
  tc.tabBar.barTintColor = Paper();
  for (UINavigationController *n in tc.viewControllers) {
    Merge(n.navigationBar); n.navigationBar.barTintColor = Paper(); n.navigationBar.barStyle = Dark() ? UIBarStyleBlack : UIBarStyleDefault; n.navigationBar.titleTextAttributes = @{NSForegroundColorAttributeName: Ink(), NSFontAttributeName: [OMFont bold:17]};
    for (UIViewController *v in n.viewControllers) {
      if ([v isKindOfClass:[UITableViewController class]]) { UITableView *t = ((UITableViewController *)v).tableView; t.backgroundColor = Paper(); [t reloadData]; }
      if ([v isKindOfClass:[UICollectionViewController class]]) { UICollectionView *c = ((UICollectionViewController *)v).collectionView; c.backgroundColor = Paper(); [c reloadData]; }
    }
  }
  [[NSNotificationCenter defaultCenter] postNotificationName:@"lib" object:nil];
}
- (void)tintFromCover {
  UIImage *i = Art([Player shared].track);
  if (i) {
    CoverAccent = Vivid(i);
    CGFloat r, g, b; [CoverAccent getRed:&r green:&g blue:&b alpha:NULL];
    [D setInteger:((int)(r*255)<<16) | ((int)(g*255)<<8) | (int)(b*255) forKey:@"coverrgb"];
  }
  if (Theme() == 6) [self repaint];
  else if ([D integerForKey:@"accent"] == 7) self.window.tintColor = Accent();
}
- (void)applicationDidBecomeActive:(UIApplication *)a {
  if ([D boolForKey:@"kde"]) { KDESetEnabled(YES); KDEAnnounce(); }
  FlushScrobbles();
  // Ask once the app is on screen, and rescan after access is switched on.
  static BOOL scanned;
  if (!scanned) [MPMediaLibrary requestAuthorization:^(MPMediaLibraryAuthorizationStatus st) {
    if (st == MPMediaLibraryAuthorizationStatusAuthorized) { scanned = YES; LoadLibrary(); }
  }];
}
- (UIInterfaceOrientationMask)application:(UIApplication *)a supportedInterfaceOrientationsForWindow:(UIWindow *)w { return CanRotate ? UIInterfaceOrientationMaskAllButUpsideDown : UIInterfaceOrientationMaskPortrait; }
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)o {
  [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
  [[AVAudioSession sharedInstance] setActive:YES error:nil];
  [app beginReceivingRemoteControlEvents];
  Library = [NSMutableArray array];
  NSDictionary *old = [D persistentDomainForName:@"com.example.tunes"];
  if (old && ![D boolForKey:@"moved"]) { for (NSString *k in old) [D setObject:old[k] forKey:k]; [D setBool:YES forKey:@"moved"]; }
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  NSMutableArray *unique = [NSMutableArray array]; // drop folders that were added twice
  for (NSString *f in [D arrayForKey:@"folders"]) if (![unique containsObject:f.stringByStandardizingPath]) [unique addObject:f.stringByStandardizingPath];
  [D setObject:unique forKey:@"folders"];
  [D registerDefaults:@{@"hidehead": @YES, @"rim": @YES}];
  [D removeObjectForKey:@"crash"]; SharedVolume(NO); SharedVolume(YES);
  dispatch_async(dispatch_get_main_queue(), ^{ SharedVolume(NO).frame = CGRectMake(-500, -500, 100, 20); [self.window addSubview:SharedVolume(NO)]; });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4*NSEC_PER_SEC), dispatch_get_main_queue(), ^{ CheckUpdate(self.window.rootViewController, NO); });
  [self build]; [self.window makeKeyAndVisible];
  KDEHandlers(^NSDictionary *{
    Player *p = [Player shared]; NSDictionary *t = p.track; double at = CMTimeGetSeconds(p.av.currentTime);
    return @{@"albumArtUrl": t ? [@"file:///openmusic/" stringByAppendingString:[ThumbPath(t).lastPathComponent stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]]] : @"", @"player": @"OpenMusic", @"title": t[@"title"] ?: @"", @"artist": t[@"artist"] ?: @"", @"album": t[@"album"] ?: @"",
      @"isPlaying": @(t && !p.paused), @"volume": @((int)([AVAudioSession sharedInstance].outputVolume * 100 + .5f)), @"canPlay": @YES, @"canPause": @YES, @"canGoNext": @YES, @"canGoPrevious": @YES, @"canSeek": @YES,
      @"pos": @((long)((isnan(at) ? 0 : at) * 1000)), @"length": @((long)([t[@"duration"] doubleValue] * 1000))};
  }, ^(NSString *a, double v) {
    Player *p = [Player shared]; if ([a isEqual:@"Volume"]) { for (UIView *x in SharedVolume(NO).subviews) if ([x isKindOfClass:[UISlider class]]) { [(UISlider *)x setValue:v animated:NO]; [(UISlider *)x sendActionsForControlEvents:UIControlEventTouchUpInside]; } return; }
    if (!p.track) return;
    if ([a isEqual:@"Next"]) [p next];
    else if ([a isEqual:@"Previous"]) [p prev];
    else if ([a isEqual:@"PlayPause"] || ([a isEqual:@"Play"] && p.paused) || (([a isEqual:@"Pause"] || [a isEqual:@"Stop"]) && !p.paused)) [p toggle];
    else if ([a isEqual:@"SetPosition"]) [p.av seekToTime:CMTimeMakeWithSeconds(v, 600)];
    else if ([a isEqual:@"Seek"]) [p.av seekToTime:CMTimeMakeWithSeconds(CMTimeGetSeconds(p.av.currentTime) + v, 600)];
  });
  KDECover(^NSData *{ NSDictionary *t = [Player shared].track; return t ? [NSData dataWithContentsOfFile:ThumbPath(t)] : nil; });
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(share) name:@"track" object:nil];
  if ([D boolForKey:@"kde"]) KDESetEnabled(YES);
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(resume) name:@"lib" object:nil];
  [NSTimer scheduledTimerWithTimeInterval:60 target:self selector:@selector(upload) userInfo:nil repeats:YES];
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
  for (UIViewController *v in ((UINavigationController *)tc.selectedViewController).viewControllers) if ([v isKindOfClass:[SettingsVC class]] && v != ((UINavigationController *)tc.selectedViewController).viewControllers.firstObject) return;
  if (tc.presentedViewController || n < 0 || n >= (NSInteger)tc.viewControllers.count) return;
  tc.selectedIndex = n; UIView *v = tc.selectedViewController.view; v.transform = CGAffineTransformMakeTranslation(g.direction == UISwipeGestureRecognizerDirectionLeft ? 40 : -40, 0); v.alpha = .3;
  [UIView animateWithDuration:.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ v.transform = CGAffineTransformIdentity; v.alpha = 1; } completion:nil];
}
@end
int main(int argc, char *argv[]) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"App"); } }
