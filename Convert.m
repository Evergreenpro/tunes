#import <AVFoundation/AVFoundation.h>
#import "Audio.h"
#import "Convert.h"
static AVMetadataItem *Meta(NSString *space, NSString *key, id value) {
  AVMutableMetadataItem *m = [AVMutableMetadataItem metadataItem];
  m.keySpace = space; m.key = key; m.value = value; return m;
}
static BOOL Encode(NSURL *src, NSURL *wav, NSURL *tmp) {
  if (!DecodeTo(src, wav)) return NO;
  AVURLAsset *asset = [AVURLAsset assetWithURL:wav];
  AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
  AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:tmp fileType:AVFileTypeAppleM4A error:nil];
  NSArray *tracks = [asset tracksWithMediaType:AVMediaTypeAudio];
  if (!reader || !writer || !tracks.count) return NO;
  AVAssetReaderAudioMixOutput *out = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:tracks audioSettings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @44100, AVNumberOfChannelsKey: @2,
    AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO}];
  AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @44100, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @320000}];
  NSDictionary *t = TrackFromFile(src.path);
  NSMutableArray *tags = [@[Meta(AVMetadataKeySpaceiTunes, AVMetadataiTunesMetadataKeySongName, t[@"title"]), Meta(AVMetadataKeySpaceiTunes, AVMetadataiTunesMetadataKeyArtist, t[@"artist"]),
    Meta(AVMetadataKeySpaceiTunes, AVMetadataiTunesMetadataKeyAlbum, t[@"album"])] mutableCopy];
  if (t[@"art"]) [tags addObject:Meta(AVMetadataKeySpaceiTunes, AVMetadataiTunesMetadataKeyCoverArt, t[@"art"])];
  if (t[@"lyrics"]) [tags addObject:Meta(AVMetadataKeySpaceiTunes, AVMetadataiTunesMetadataKeyLyrics, t[@"lyrics"])];
  writer.metadata = tags;
  [reader addOutput:out]; [writer addInput:in];
  if (![reader startReading] || ![writer startWriting]) return NO;
  [writer startSessionAtSourceTime:kCMTimeZero];
  while (writer.status == AVAssetWriterStatusWriting) @autoreleasepool {
    if (!in.readyForMoreMediaData) { usleep(5000); continue; }
    CMSampleBufferRef b = [out copyNextSampleBuffer];
    if (!b) break;
    BOOL ok = [in appendSampleBuffer:b]; CFRelease(b);
    if (!ok) break;
  }
  if (reader.status != AVAssetReaderStatusCompleted) { [writer cancelWriting]; return NO; }
  [in markAsFinished];
  dispatch_semaphore_t s = dispatch_semaphore_create(0);
  [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(s); }];
  dispatch_semaphore_wait(s, DISPATCH_TIME_FOREVER);
  // Only report success if the new file is as long as the source.
  double a = CMTimeGetSeconds(asset.duration), c = CMTimeGetSeconds([AVURLAsset assetWithURL:tmp].duration);
  return writer.status == AVAssetWriterStatusCompleted && a > 0 && fabs(a - c) < 1;
}
void ConvertTrack(NSURL *src, void (^done)(NSString *)) {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = src.path.stringByDeletingPathExtension, *dst = [base stringByAppendingString:@".m4a"];
    if ([fm fileExistsAtPath:dst]) dst = [base stringByAppendingFormat:@" (AAC %ld).m4a", (long)time(NULL)];
    NSURL *wav = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"convert.wav"]];
    NSURL *tmp = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"convert.m4a"]];
    [fm removeItemAtURL:tmp error:nil];
    BOOL ok = Encode(src, wav, tmp) && [fm moveItemAtPath:tmp.path toPath:dst error:nil];
    [fm removeItemAtURL:wav error:nil]; [fm removeItemAtURL:tmp error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ done(ok ? dst : nil); });
  });
}
