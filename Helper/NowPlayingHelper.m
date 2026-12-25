// Runs inside /usr/bin/perl (an Apple program macOS still lets read "Now Playing").
// Macustomize talks to it over stdin/stdout, one line each way:
//   get            -> one line of JSON about what's playing ({} when nothing is)
//   cmd <n>        -> MediaRemote command (0 play, 1 pause, 2 toggle, 4 next, 5 previous)
//   seek <seconds> -> jump to a point
//   clients        -> the apps macOS currently lists as players (their app ids, space-separated)
//   app <n> <bundle id> -> command <n> to that app only (even when it isn't the one macOS lists as playing)
#import <AppKit/AppKit.h>
#include <dlfcn.h>
#include <stdio.h>

typedef void (*GetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*GetPID)(dispatch_queue_t, void (^)(int));
typedef void (*GetIsPlaying)(dispatch_queue_t, void (^)(Boolean));
static GetIsPlaying isPlayingFn = NULL;
typedef Boolean (*SendCmd)(int, id);
typedef void (*SetTime)(double);
typedef Boolean (*SendToApp)(int, id, id, id, int, dispatch_queue_t, void (^)(int, id));
typedef id (*LocalOrigin)(void);

static NSString *lastArt = nil;

static NSString *current(GetInfo info, GetPID pid) {
    __block NSDictionary *d = nil; __block int p = 0;
    dispatch_semaphore_t s = dispatch_semaphore_create(0);
    info(dispatch_get_global_queue(0, 0), ^(NSDictionary *i) { d = i; dispatch_semaphore_signal(s); });
    dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 1.5 * NSEC_PER_SEC));
    if (d.count == 0) return @"{}";
    pid(dispatch_get_global_queue(0, 0), ^(int x) { p = x; dispatch_semaphore_signal(s); });
    dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 1.5 * NSEC_PER_SEC));
    NSRunningApplication *app = p > 0 ? [NSRunningApplication runningApplicationWithProcessIdentifier:p] : nil;
    // Whether macOS lists the app as playing. Some players (Anghami) leave the play speed at 0 even
    // while playing, so this is the better answer for them.
    __block int playingFlag = -1;
    if (isPlayingFn) {
        isPlayingFn(dispatch_get_global_queue(0, 0), ^(Boolean b) { playingFlag = b ? 1 : 0; dispatch_semaphore_signal(s); });
        dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 1.5 * NSEC_PER_SEC));
    }

    NSMutableDictionary *o = [NSMutableDictionary dictionary];
    o[@"bundle"] = app.bundleIdentifier ?: @"";
    o[@"app"] = app.localizedName ?: @"";
    o[@"title"] = d[@"kMRMediaRemoteNowPlayingInfoTitle"] ?: @"";
    o[@"artist"] = d[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @"";
    o[@"duration"] = d[@"kMRMediaRemoteNowPlayingInfoDuration"] ?: @0;
    o[@"rate"] = d[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] ?: @0;
    if (playingFlag >= 0) o[@"isPlaying"] = @(playingFlag == 1);
    // elapsed time was true at "Timestamp": move it on to now
    double el = [d[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
    NSDate *ts = d[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    double rate = [o[@"rate"] doubleValue];
    if (ts && rate > 0) el += -[ts timeIntervalSinceNow] * rate;
    o[@"elapsed"] = @(el);
    NSData *art = d[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    NSString *artID = [NSString stringWithFormat:@"%@|%@", o[@"title"], d[@"kMRMediaRemoteNowPlayingInfoArtworkIdentifier"] ?: @(art.length)];
    o[@"artID"] = artID;
    if (art.length && ![artID isEqualToString:lastArt]) { // the picture only when it changes
        o[@"art"] = [art base64EncodedStringWithOptions:0];
        lastArt = artID;
    }
    NSData *j = [NSJSONSerialization dataWithJSONObject:o options:0 error:nil];
    return j ? [[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding] : @"{}";
}

__attribute__((visibility("default"))) void notchisland_nowplaying_loop(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    GetInfo info = (GetInfo)dlsym(h, "MRMediaRemoteGetNowPlayingInfo");
    GetPID pid = (GetPID)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationPID");
    isPlayingFn = (GetIsPlaying)dlsym(h, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    SendCmd cmd = (SendCmd)dlsym(h, "MRMediaRemoteSendCommand");
    SetTime seek = (SetTime)dlsym(h, "MRMediaRemoteSetElapsedTime");
    SendToApp toApp = (SendToApp)dlsym(h, "MRMediaRemoteSendCommandToApp");
    LocalOrigin origin = (LocalOrigin)dlsym(h, "MRMediaRemoteGetLocalOrigin");
    if (!info || !pid) { printf("{\"error\":\"unavailable\"}\n"); fflush(stdout); return; }
    char line[256];
    while (fgets(line, sizeof line, stdin)) {
        @autoreleasepool {
            NSString *l = [[NSString stringWithUTF8String:line] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if ([l isEqualToString:@"get"]) {
                printf("%s\n", current(info, pid).UTF8String);
            } else if ([l hasPrefix:@"cmd "] && cmd) {
                cmd([[l substringFromIndex:4] intValue], nil); printf("ok\n");
            } else if ([l hasPrefix:@"seek "] && seek) {
                seek([[l substringFromIndex:5] doubleValue]); printf("ok\n");
            } else if ([l hasPrefix:@"app "] && toApp) {
                NSArray *p = [l componentsSeparatedByString:@" "];
                if (p.count >= 3) toApp([p[1] intValue], nil, origin ? origin() : nil, p[2], 0, dispatch_get_global_queue(0, 0), ^(int e, id x) {});
                printf("ok\n");
            } else if ([l isEqualToString:@"clients"]) {
                typedef void (*GetClients)(dispatch_queue_t, void (^)(CFArrayRef));
                typedef CFStringRef (*ClientID)(id);
                GetClients gc = (GetClients)dlsym(h, "MRMediaRemoteGetNowPlayingClients");
                ClientID bid = (ClientID)dlsym(h, "MRNowPlayingClientGetBundleIdentifier");
                ClientID parent = (ClientID)dlsym(h, "MRNowPlayingClientGetParentAppBundleIdentifier");
                __block NSMutableArray *ids = [NSMutableArray array];
                if (gc && bid) {
                    dispatch_semaphore_t s = dispatch_semaphore_create(0);
                    gc(dispatch_get_global_queue(0, 0), ^(CFArrayRef a) {
                        for (id c in (__bridge NSArray *)a) {
                            NSString *p = parent ? (__bridge NSString *)parent(c) : nil;
                            NSString *b = (__bridge NSString *)bid(c);
                            if (p.length) [ids addObject:p]; else if (b.length) [ids addObject:b];
                        }
                        dispatch_semaphore_signal(s);
                    });
                    dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 1.5 * NSEC_PER_SEC));
                }
                printf("%s\n", [ids componentsJoinedByString:@" "].UTF8String);
            } else if ([l isEqualToString:@"forget"]) {
                lastArt = nil; printf("ok\n");
            } else {
                printf("?\n");
            }
            fflush(stdout);
        }
    }
}
