#import <AVFoundation/AVFoundation.h>
#define DR_FLAC_IMPLEMENTATION
#include "dr_flac.h"
#include <opusfile.h>
#import "Audio.h"

static void AddTag(NSMutableDictionary *t, const char *c, NSUInteger n) {
  NSString *s = [[NSString alloc] initWithBytes:c length:n encoding:NSUTF8StringEncoding];
  NSRange r = [s rangeOfString:@"="];
  if (!s || r.location == NSNotFound) return;
  NSString *k = [s substringToIndex:r.location].lowercaseString;
  if ([@[@"title", @"artist", @"album", @"genre", @"tracknumber", @"discnumber", @"date", @"lyrics", @"unsyncedlyrics"] containsObject:k]) t[[k isEqual:@"unsyncedlyrics"] ? @"lyrics" : k] = [s substringFromIndex:r.location + 1];
}
static void FlacMeta(void *u, drflac_metadata *m) {
  if (m->type == DRFLAC_METADATA_BLOCK_TYPE_PICTURE) { ((__bridge NSMutableDictionary *)u)[@"art"] = [NSData dataWithBytes:m->data.picture.pPictureData length:m->data.picture.pictureDataSize]; return; }
  if (m->type != DRFLAC_METADATA_BLOCK_TYPE_VORBIS_COMMENT) return;
  drflac_vorbis_comment_iterator it;
  drflac_init_vorbis_comment_iterator(&it, m->data.vorbis_comment.commentCount, m->data.vorbis_comment.pComments);
  const char *c; drflac_uint32 n;
  while ((c = drflac_next_vorbis_comment(&it, &n))) AddTag((__bridge NSMutableDictionary *)u, c, n);
}
NSDictionary *TrackFromFile(NSString *path) {
  NSString *ext = path.pathExtension.lowercaseString;
  if (![@[@"mp3", @"m4a", @"aac", @"wav", @"aif", @"aiff", @"flac", @"opus"] containsObject:ext]) return nil;
  NSURL *url = [NSURL fileURLWithPath:path];
  NSMutableDictionary *t = [@{@"url": url, @"title": path.lastPathComponent.stringByDeletingPathExtension,
    @"artist": @"Unknown Artist", @"album": @"Unknown Album", @"duration": @0} mutableCopy];
  if ([ext isEqual:@"flac"]) {
    drflac *f = drflac_open_file_with_metadata(path.fileSystemRepresentation, FlacMeta, (__bridge void *)t, NULL);
    if (f) { t[@"duration"] = @((double)f->totalPCMFrameCount / f->sampleRate); drflac_close(f); }
  } else if ([ext isEqual:@"opus"]) {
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
  NSString *ext = url.pathExtension.lowercaseString;
  BOOL flac = [ext isEqual:@"flac"], opus = [ext isEqual:@"opus"];
  NSString *out = dest.path;
  [[NSFileManager defaultManager] removeItemAtPath:out error:nil];
  drflac *d = flac ? drflac_open_file(url.path.fileSystemRepresentation, NULL) : NULL;
  OggOpusFile *o = opus ? op_open_file(url.path.fileSystemRepresentation, NULL) : NULL;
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
  NSString *ext = url.pathExtension.lowercaseString;
  if (!url.isFileURL || !([ext isEqual:@"flac"] || [ext isEqual:@"opus"])) return url;
  NSURL *out = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"now.wav"]];
  return DecodeTo(url, out) ? out : nil;
}
