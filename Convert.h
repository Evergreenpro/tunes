#import <Foundation/Foundation.h>
// FLAC/Opus to AAC 320 kbps .m4a. done gets the new path, or nil on failure.
void ConvertTrack(NSURL *src, void (^done)(NSString *path));
