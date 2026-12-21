#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

static NSString *const RTLCSharedEnabledKey = @"enabled";
static NSString *const RTLCSharedProfileKey = @"profile";
static NSString *const RTLCSharedExcludedKey = @"excluded";

static NSDictionary *RTLCSharedDictionary(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}

static BOOL RTLCSharedEnabled(NSDictionary *state) {
    id value = state[RTLCSharedEnabledKey];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

static BOOL RTLCSharedExcluded(NSDictionary *state, NSString *appID) {
    id value = appID.length ? RTLCSharedDictionary(state[RTLCSharedExcludedKey])[appID] : nil;
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

static BOOL RTLCSharedApplies(NSDictionary *state, NSString *appID) {
    return RTLCSharedEnabled(state) && !RTLCSharedExcluded(state, appID);
}

static NSMutableDictionary *RTLCSharedRead(NSURL *url) {
    return url ? [RTLCSharedDictionary([NSDictionary dictionaryWithContentsOfURL:url error:NULL]) mutableCopy]
               : [NSMutableDictionary dictionary];
}

// Lock writers across LiveContainer guest processes; atomic replacement keeps readers safe.
static BOOL RTLCSharedWrite(NSURL *url, BOOL (^edit)(NSMutableDictionary *state)) {
    if (!url) return NO;
    NSURL *lockURL = [url URLByAppendingPathExtension:@"lock"];
    int fd = open(lockURL.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return NO;
    BOOL wrote = NO;
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) {
        NSMutableDictionary *state = RTLCSharedRead(url);
        if (edit(state)) wrote = [state writeToURL:url error:NULL];
        flock(fd, LOCK_UN);
    }
    close(fd);
    return wrote;
}

static BOOL RTLCSharedSetEnabled(NSMutableDictionary *state, BOOL enabled, NSDictionary *seed) {
    if (enabled && !RTLCSharedEnabled(state)) state[RTLCSharedProfileKey] = [seed copy];
    state[RTLCSharedEnabledKey] = @(enabled);
    return YES;
}

static BOOL RTLCSharedSetExcluded(NSMutableDictionary *state, NSString *appID, BOOL excluded) {
    if (!appID.length || !RTLCSharedEnabled(state)) return NO;
    NSMutableDictionary *items = [RTLCSharedDictionary(state[RTLCSharedExcludedKey]) mutableCopy];
    if (excluded) items[appID] = @YES;
    else [items removeObjectForKey:appID];
    state[RTLCSharedExcludedKey] = items;
    return YES;
}

static BOOL RTLCSharedPatch(NSMutableDictionary *state, NSString *appID, NSDictionary *patch) {
    if (!RTLCSharedApplies(state, appID)) return NO;
    NSMutableDictionary *profile = [RTLCSharedDictionary(state[RTLCSharedProfileKey]) mutableCopy];
    [profile addEntriesFromDictionary:patch];
    state[RTLCSharedProfileKey] = profile;
    return YES;
}
