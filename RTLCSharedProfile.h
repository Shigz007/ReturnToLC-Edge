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

static BOOL RTLCSharedHasProfile(NSDictionary *state) {
    return [state[RTLCSharedProfileKey] isKindOfClass:NSDictionary.class];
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

static BOOL RTLCSharedSetEnabled(NSMutableDictionary *state, BOOL enabled) {
    if (enabled && !RTLCSharedHasProfile(state)) state[RTLCSharedProfileKey] = @{}; // Missing keys use the normal defaults.
    [state removeObjectForKey:@"lastEditor"]; // remove obsolete metadata on the next write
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
    [state removeObjectForKey:@"lastEditor"];
    return YES;
}

static BOOL RTLCSharedResetKeys(NSMutableDictionary *state, NSString *appID, NSArray<NSString *> *keys) {
    if (!RTLCSharedApplies(state, appID)) return NO;
    NSMutableDictionary *profile = [RTLCSharedDictionary(state[RTLCSharedProfileKey]) mutableCopy];
    [profile removeObjectsForKeys:keys];
    state[RTLCSharedProfileKey] = profile;
    [state removeObjectForKey:@"lastEditor"];
    return YES;
}

// Writes target only the effective profile. A failed shared write never falls back
// to local defaults, which would silently change the independent profile.
static BOOL RTLCWriteEffectivePatch(NSURL *url, NSString *appID, BOOL usingShared,
                                     NSUserDefaults *local, NSDictionary *patch) {
    if (!patch.count) return YES;
    if (usingShared) return RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
        return RTLCSharedPatch(state, appID, patch);
    });
    if (!local) return NO;
    for (NSString *key in patch) [local setObject:patch[key] forKey:key];
    return YES;
}

static BOOL RTLCResetEffectiveKeys(NSURL *url, NSString *appID, BOOL usingShared,
                                     NSUserDefaults *local, NSArray<NSString *> *keys) {
    if (usingShared) return RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
        return RTLCSharedResetKeys(state, appID, keys);
    });
    if (!local) return NO;
    for (NSString *key in keys) [local removeObjectForKey:key];
    return YES;
}

// Explicit copy inverts the ordinary write direction without changing enabled/excluded state.
static BOOL RTLCSharedReplaceFromLocal(NSMutableDictionary *state, NSString *appID, NSDictionary *localProfile) {
    if (!appID.length || RTLCSharedApplies(state, appID)) return NO;
    state[RTLCSharedProfileKey] = [localProfile copy];
    [state removeObjectForKey:@"lastEditor"];
    return YES;
}

static BOOL RTLCCopySharedToLocal(NSDictionary *state, NSString *appID, NSUserDefaults *local, NSArray<NSString *> *keys) {
    if (!local || !RTLCSharedApplies(state, appID) || !RTLCSharedHasProfile(state)) return NO;
    NSDictionary *profile = RTLCSharedDictionary(state[RTLCSharedProfileKey]);
    for (NSString *key in keys) {
        id value = profile[key];
        if ([value isKindOfClass:NSNumber.class]) [local setObject:value forKey:key];
        else [local removeObjectForKey:key];
    }
    return YES;
}
