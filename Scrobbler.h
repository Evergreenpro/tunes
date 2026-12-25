#import <Foundation/Foundation.h>
void Scrobble(NSDictionary *track, long started);
void FlushScrobbles(void);
void LastFMLogin(NSString *user, NSString *pass, void (^done)(BOOL));
