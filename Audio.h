#import <Foundation/Foundation.h>
NSDictionary *TrackFromFile(NSString *path);
NSURL *PlayableURL(NSURL *url);
BOOL DecodeTo(NSURL *url, NSURL *dest);
BOOL NeedsDecode(NSURL *url);
