#import <Foundation/Foundation.h>
void Scrobble(NSDictionary *track, long started);
void NowPlayingSend(NSDictionary *track);
void FlushScrobbles(void);
void LastFMLogin(NSString *user, NSString *pass, void (^done)(BOOL));
void ListenBrainzConnect(NSString *token, void (^done)(NSString *error));
void LibreFMLogin(NSString *user, NSString *pass, void (^done)(BOOL));
