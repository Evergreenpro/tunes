#import <AVFoundation/AVFoundation.h>
#define DR_FLAC_IMPLEMENTATION
#include "dr_flac.h"
#include <opusfile.h>
#include <opus_multistream.h>
#include "mp4audio.h"
#import "Audio.h"
#include <strings.h>

// Looks at what is inside, not at the name: 'f' FLAC, 'o' Ogg Opus, 'm' FLAC or Opus in MP4, 0 plays as it is.
static char Kind(NSString *path) {
  FILE *f = fopen(path.fileSystemRepresentation, "rb"); if (!f) return 0;
  uint8_t h[64] = {0}; size_t n = fread(h, 1, sizeof(h), f); fclose(f);
  if (n >= 4 && !memcmp(h, "fLaC", 4)) return 'f';
  if (n >= 36 && !memcmp(h, "OggS", 4)) return !memcmp(h + 28, "OpusHead", 8) ? 'o' : !memcmp(h + 29, "FLAC", 4) ? 'f' : 0;
  if ([path.pathExtension.lowercaseString isEqual:@"flac"]) return 'f';
  MP4Audio m; if (mp4_open(path.fileSystemRepresentation, &m)) { mp4_close(&m); return 'm'; }
  return 0;
}
BOOL NeedsDecode(NSURL *url) {
  if (!url.isFileURL) return NO;
  NSString *e = url.pathExtension.lowercaseString;
  return [@[@"flac", @"opus", @"ogg", @"oga"] containsObject:e] || ([@[@"m4a", @"mp4"] containsObject:e] && Kind(url.path));
}
static void Header(FILE *f, uint32_t rate, uint16_t ch, uint32_t bytes);
// FLAC inside MP4 becomes a plain .flac; Opus inside MP4 is decoded packet by packet.
static BOOL FromMP4(NSString *src, NSString *flacOut, NSString *wavOut, BOOL *wasFlac) {
  MP4Audio m; if (!mp4_open(src.fileSystemRepresentation, &m)) return NO;
  *wasFlac = !memcmp(m.codec, "fLaC", 4);
  FILE *in = fopen(src.fileSystemRepresentation, "rb"), *out = fopen((*wasFlac ? flacOut : wavOut).fileSystemRepresentation, "wb");
  OpusMSDecoder *dec = NULL; int ch = 2, skip = 0; uint32_t total = 0; uint8_t *packet = NULL; uint32_t room = 0;
  static const int LIMIT = 5760; int16_t *pcm = NULL;
  BOOL ok = in && out;
  if (ok && *wasFlac) ok = m.configLen > 4 && fwrite("fLaC", 1, 4, out) == 4 && fwrite(m.config + 4, 1, m.configLen - 4, out) == m.configLen - 4;
  else if (ok) {
    ch = m.config[1]; skip = m.config[2] << 8 | m.config[3];
    unsigned char map[2] = {0, 1}; int err = 0;
    ok = ch >= 1 && ch <= 2 && m.configLen >= 11;
    if (ok) { dec = opus_multistream_decoder_create(48000, ch, 1, ch - 1, map, &err); ok = dec != NULL; }
    pcm = malloc(LIMIT * 2 * sizeof(int16_t)); ok = ok && pcm;
    if (ok) Header(out, 48000, ch, 0);
  }
  for (uint32_t i = 0; ok && i < m.count; i++) {
    if (m.size[i] > room) { room = m.size[i]; packet = realloc(packet, room); if (!packet) { ok = NO; break; } }
    if (fseeko(in, m.offset[i], SEEK_SET) || fread(packet, 1, m.size[i], in) != m.size[i]) break;
    if (*wasFlac) { ok = fwrite(packet, 1, m.size[i], out) == m.size[i]; continue; }
    int n = opus_multistream_decode(dec, packet, m.size[i], pcm, LIMIT, 0);
    if (n <= 0) continue;
    int drop = skip < n ? skip : n; skip -= drop;
    fwrite(pcm + drop * ch, ch * 2, n - drop, out); total += (n - drop) * ch * 2;
  }
  if (ok && !*wasFlac) Header(out, 48000, ch, total);
  if (dec) opus_multistream_decoder_destroy(dec);
  free(pcm); free(packet); if (in) fclose(in); if (out) fclose(out); mp4_close(&m);
  return ok;
}
static void AddTag(NSMutableDictionary *t, const char *c, NSUInteger n) {
  NSString *s = [[NSString alloc] initWithBytes:c length:n encoding:NSUTF8StringEncoding];
  NSRange r = [s rangeOfString:@"="];
  if (!s || r.location == NSNotFound) return;
  NSString *k = [s substringToIndex:r.location].lowercaseString;
  if ([k isEqual:@"itunesadvisory"]) { int v = [s substringFromIndex:r.location + 1].intValue; t[@"x"] = @(v == 1 || v == 4); return; }
  if ([k rangeOfString:@"lyric"].location != NSNotFound) k = @"lyrics";
  if ([k isEqual:@"albumartist"] && [t[@"artist"] isEqual:@"Unknown Artist"]) k = @"artist";
  if ([@[@"title", @"artist", @"album", @"genre", @"tracknumber", @"discnumber", @"date", @"lyrics"] containsObject:k]) t[k] = [s substringFromIndex:r.location + 1];
}
static void FlacMeta(void *u, drflac_metadata *m) {
  if (m->type == DRFLAC_METADATA_BLOCK_TYPE_PICTURE) { ((__bridge NSMutableDictionary *)u)[@"art"] = [NSData dataWithBytes:m->data.picture.pPictureData length:m->data.picture.pictureDataSize]; return; }
  if (m->type != DRFLAC_METADATA_BLOCK_TYPE_VORBIS_COMMENT) return;
  drflac_vorbis_comment_iterator it;
  drflac_init_vorbis_comment_iterator(&it, m->data.vorbis_comment.commentCount, m->data.vorbis_comment.pComments);
  const char *c; drflac_uint32 n;
  while ((c = drflac_next_vorbis_comment(&it, &n))) AddTag((__bridge NSMutableDictionary *)u, c, n);
}
static void Mp4Tag(void *ctx, const char *name, const uint8_t *d, size_t len) {
  NSMutableDictionary *t = (__bridge NSMutableDictionary *)ctx;
  if (!memcmp(name, "rtng", 4) && len >= 1) { t[@"x"] = @(d[0] == 1 || d[0] == 4); return; }
  if (!memcmp(name, "covr", 4)) { t[@"art"] = [NSData dataWithBytes:d length:len]; return; }
  if (!memcmp(name, "trkn", 4) && len >= 4) { t[@"tracknumber"] = [NSString stringWithFormat:@"%d", d[2] << 8 | d[3]]; return; }
  NSString *key = !memcmp(name, "\xa9nam", 4) ? @"title" : !memcmp(name, "\xa9""ART", 4) ? @"artist" : !memcmp(name, "\xa9""alb", 4) ? @"album" : !memcmp(name, "\xa9gen", 4) ? @"genre" : !memcmp(name, "\xa9lyr", 4) ? @"lyrics" : nil;
  NSString *v = key ? [[NSString alloc] initWithBytes:d length:len encoding:NSUTF8StringEncoding] : nil;
  if (v.length) t[key] = v;
}
static void VorbisTag(void *ctx, const char *key, const char *value, size_t len) {
  NSMutableDictionary *t = (__bridge NSMutableDictionary *)ctx;
  if (!strcasecmp(key, "METADATA_BLOCK_PICTURE")) return;
  NSString *v = [[NSString alloc] initWithBytes:value length:len encoding:NSUTF8StringEncoding];
  if (!v.length) return;
  if (!strcasecmp(key, "ITUNESADVISORY")) { t[@"x"] = @(v.intValue == 1 || v.intValue == 4); return; }
  static const char *from[] = {"TITLE", "ARTIST", "ALBUM", "GENRE", "DATE", "TRACKNUMBER", "DISCNUMBER", "LYRICS", "UNSYNCEDLYRICS", "SYNCEDLYRICS"};
  NSString *to[] = {@"title", @"artist", @"album", @"genre", @"date", @"tracknumber", @"discnumber", @"lyrics", @"lyrics", @"lyrics"};
  for (int i = 0; i < 10; i++) if (!strcasecmp(key, from[i])) { t[to[i]] = v; return; }
  if (!strcasecmp(key, "ALBUMARTIST") && [t[@"artist"] isEqual:@"Unknown Artist"]) t[@"artist"] = v;
}
NSDictionary *TrackFromFile(NSString *path) {
  NSString *ext = path.pathExtension.lowercaseString;
  if (![@[@"mp3", @"m4a", @"mp4", @"aac", @"wav", @"aif", @"aiff", @"flac", @"opus", @"ogg", @"oga"] containsObject:ext]) return nil;
  NSURL *url = [NSURL fileURLWithPath:path];
  NSMutableDictionary *t = [@{@"url": url, @"title": path.lastPathComponent.stringByDeletingPathExtension,
    @"artist": @"Unknown Artist", @"album": @"Unknown Album", @"duration": @0} mutableCopy];
  char kind = Kind(path); // go by the contents, not the file name
  if (kind == 'f') {
    drflac *f = drflac_open_file_with_metadata(path.fileSystemRepresentation, FlacMeta, (__bridge void *)t, NULL);
    if (f) { t[@"duration"] = @((double)f->totalPCMFrameCount / f->sampleRate); drflac_close(f); }
  } else if (kind == 'o') {
    OggOpusFile *f = op_open_file(path.fileSystemRepresentation, NULL);
    if (f) {
      const OpusTags *g = op_tags(f, -1);
      for (int i = 0; g && i < g->comments; i++) AddTag(t, g->user_comments[i], g->comment_lengths[i]);
      const char *pic = opus_tags_query(g, "METADATA_BLOCK_PICTURE", 0); OpusPictureTag pt;
      if (pic && !opus_picture_tag_parse(&pt, pic)) { t[@"art"] = [NSData dataWithBytes:pt.data length:pt.data_length]; opus_picture_tag_clear(&pt); }
      t[@"duration"] = @(op_pcm_total(f, -1) / 48000.0); op_free(f);
    }
  } else {
    AVURLAsset *a = [AVURLAsset assetWithURL:url];
    for (AVMetadataItem *m in a.commonMetadata) {
      if ([m.commonKey isEqual:@"title"] && m.stringValue) t[@"title"] = m.stringValue;
      if ([m.commonKey isEqual:@"artist"] && m.stringValue) t[@"artist"] = m.stringValue;
      if ([m.commonKey isEqual:@"albumName"] && m.stringValue) t[@"album"] = m.stringValue;
      if ([m.commonKey isEqual:@"type"] && m.stringValue) t[@"genre"] = m.stringValue;
      if ([m.commonKey isEqual:@"artwork"] && m.dataValue) t[@"art"] = m.dataValue;
    }
    for (NSString *fmt in a.availableMetadataFormats) for (AVMetadataItem *m in [a metadataForFormat:fmt]) {
      NSString *k = [m.identifier componentsSeparatedByString:@"/"].lastObject;
      NSString *to = [@[@"trkn", @"TRCK"] containsObject:k] ? @"tracknumber" : [@[@"disk", @"TPOS"] containsObject:k] ? @"discnumber" : [@[@"%A9day", @"TDRC", @"TYER"] containsObject:k] ? @"date" : nil;
      if (!to) continue;
      NSString *v = m.stringValue;
      if (!v && m.dataValue.length >= 4) { const unsigned char *b = m.dataValue.bytes; v = [NSString stringWithFormat:@"%d", (b[2]<<8)|b[3]]; }
      if (v) t[to] = v;
    }
    double d = CMTimeGetSeconds(a.duration);
    if (d > 0) t[@"duration"] = @(d);
  }
  if (kind == 'f' || kind == 'o') vorbis_tags(path.fileSystemRepresentation, VorbisTag, (__bridge void *)t);
  t[@"v"] = @2;
  mp4_tags(path.fileSystemRepresentation, Mp4Tag, (__bridge void *)t); // does nothing unless it is an MP4
  if (t[@"tracknumber"]) t[@"no"] = t[@"tracknumber"];
  if (t[@"discnumber"]) t[@"disc"] = t[@"discnumber"];
  return t;
}
static void Header(FILE *f, uint32_t rate, uint16_t ch, uint32_t bytes) {
  uint32_t riff = bytes + 36, sixteen = 16, bps = rate * ch * 2; uint16_t pcm = 1, align = ch * 2, bits = 16;
  fseek(f, 0, SEEK_SET);
  fwrite("RIFF", 1, 4, f); fwrite(&riff, 4, 1, f); fwrite("WAVEfmt ", 1, 8, f); fwrite(&sixteen, 4, 1, f);
  fwrite(&pcm, 2, 1, f); fwrite(&ch, 2, 1, f); fwrite(&rate, 4, 1, f); fwrite(&bps, 4, 1, f);
  fwrite(&align, 2, 1, f); fwrite(&bits, 2, 1, f); fwrite("data", 1, 4, f); fwrite(&bytes, 4, 1, f);
}
// FLAC and Opus are decoded to a temporary WAV. Everything else plays directly.
BOOL DecodeTo(NSURL *url, NSURL *dest) {
  NSString *out = dest.path, *path = url.path;
  char kind = Kind(path);
  if (kind == 'm') {
    NSString *inner = [NSTemporaryDirectory() stringByAppendingPathComponent:[dest.lastPathComponent stringByAppendingString:@".flac"]];
    BOOL isFlac = NO;
    if (!FromMP4(path, inner, out, &isFlac)) return NO;
    if (!isFlac) return YES;
    path = inner; kind = 'f';
  }
  BOOL flac = kind == 'f', opus = kind == 'o';
  [[NSFileManager defaultManager] removeItemAtPath:out error:nil];
  drflac *d = flac ? drflac_open_file(path.fileSystemRepresentation, NULL) : NULL;
  OggOpusFile *o = opus ? op_open_file(path.fileSystemRepresentation, NULL) : NULL;
  if (!d && !o) return NO;
  FILE *f = fopen(out.fileSystemRepresentation, "wb");
  if (!f) { if (d) drflac_close(d); if (o) op_free(o); return NO; }
  uint32_t rate = d ? d->sampleRate : 48000, total = 0; uint16_t ch = d ? d->channels : 2;
  Header(f, rate, ch, 0);
  int16_t *buf = malloc(sizeof(int16_t) * 5760 * 8);
  for (;;) {
    long n = d ? (long)drflac_read_pcm_frames_s16(d, 4096, buf) : op_read_stereo(o, buf, 5760 * 2);
    if (n <= 0) break;
    fwrite(buf, ch * 2, n, f); total += n * ch * 2;
  }
  Header(f, rate, ch, total); fclose(f);
  if (d) drflac_close(d);
  if (o) op_free(o);
  free(buf);
  return YES;
}
NSURL *PlayableURL(NSURL *url) {
  if (!NeedsDecode(url)) return url;
  NSURL *out = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"now.wav"]];
  return DecodeTo(url, out) ? out : nil;
}
