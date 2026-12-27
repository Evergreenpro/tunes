#import <Foundation/Foundation.h>
// KDE Connect (protocol 8), media control only: the PC controls this phone's player.
// Posts "kde" when the device list changes.
void KDEHandlers(NSDictionary *(^state)(void), void (^command)(NSString *action, double value));
void KDESetEnabled(BOOL on);
void KDEPublish(void);            // send the current song to paired devices
void KDEAnnounce(void);           // look for devices now
NSArray *KDEDevices(void);        // @{id, name, paired, code, incoming, waiting}
void KDEPair(NSString *ident, BOOL yes); // ask, accept (yes) or reject/unpair (no)
NSString *KDEStatus(void);
void KDECover(NSData *(^art)(void)); // JPEG of the current cover
void KDEWake(void);                 // reopen connections after the app was asleep
