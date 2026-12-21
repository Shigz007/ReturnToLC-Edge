#import "../RTLCSharedProfile.h"
#include <stdio.h>
#include <stdlib.h>

static void check(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "shared profile: %s\n", message);
        abort();
    }
}

int main(void) {
    @autoreleasepool {
        NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                              URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        check([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:NO
                  attributes:nil error:NULL], "create temporary fixture");
        NSURL *url = [directory URLByAppendingPathComponent:@"shared.plist"];
        NSDictionary *appA = @{@"size": @90, @"position": @0.2};
        NSMutableDictionary *appB = [@{@"size": @110, @"position": @0.7} mutableCopy];

        check(!RTLCSharedEnabled(RTLCSharedRead(url)), "off by default");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, YES, appA);
        }), "enable from App A");
        NSDictionary *shared = RTLCSharedRead(url);
        check(RTLCSharedApplies(shared, @"A") && RTLCSharedApplies(shared, @"B"), "both apps follow global");
        check([shared[RTLCSharedProfileKey] isEqual:appA], "seed copies chosen appearance and position");

        NSDictionary *edit = @{@"position": @0.4};
        [appB addEntriesFromDictionary:edit];
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedPatch(state, @"B", edit);
        }), "edit in included app saves shared fields");
        shared = RTLCSharedRead(url);
        check([shared[RTLCSharedProfileKey] isEqual:@{@"size": @90, @"position": @0.4}], "patch keeps unrelated shared fields");
        check([appB isEqual:@{@"size": @110, @"position": @0.4}], "only explicitly edited fields affect local copy");

        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetExcluded(state, @"B", YES);
        }), "set B excluded");
        shared = RTLCSharedRead(url);
        check(RTLCSharedApplies(shared, @"A") && !RTLCSharedApplies(shared, @"B"), "other apps stay included");
        check(!RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedPatch(state, @"B", @{@"size": @81});
        }), "excluded app cannot edit shared copy");

        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, NO, @{});
        }), "disable");
        shared = RTLCSharedRead(url);
        check(!RTLCSharedApplies(shared, @"A") && !RTLCSharedApplies(shared, @"B"), "global off selects local");
        check([appA[@"position"] isEqual:@0.2] && [appB[@"position"] isEqual:@0.4], "each local profile remains separate");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, YES, appB);
        }), "enable again");
        shared = RTLCSharedRead(url);
        check([shared[RTLCSharedProfileKey] isEqual:appB] && RTLCSharedExcluded(shared, @"B"), "reseed on enable; preserve exclusions");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetExcluded(state, @"B", NO);
        }), "rejoin from exclusion");
        check(RTLCSharedApplies(RTLCSharedRead(url), @"B"), "B follows shared again");

        check([NSFileManager.defaultManager removeItemAtURL:directory error:NULL], "remove fixture");
        puts("shared profile tests passed");
    }
    return 0;
}
