#import "../RTLCSharedProfile.h"
#import "../RTLCLanguage.h"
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
        NSArray<NSString *> *systemChinese = @[@"zh-Hans-CN"];
        check(RTLCResolveLanguage(@[@"en-CN"], systemChinese) == RTLCLanguageEnglish, "host English overrides process Chinese");
        check(RTLCResolveLanguage(@[@"ja-CN"], systemChinese) == RTLCLanguageJapanese, "host Japanese overrides process Chinese");
        check(RTLCResolveLanguage(@[@"zh-Hant-CN"], systemChinese) == RTLCLanguageTraditionalChinese, "explicit Hant wins over region CN");
        check(RTLCResolveLanguage(@"zh_Hans_HK", @[@"en"]) == RTLCLanguageSimplifiedChinese, "explicit Hans wins over region HK");
        check(RTLCResolveLanguage(@"zh-TW", @[@"en"]) == RTLCLanguageTraditionalChinese, "Traditional Chinese region fallback");
        check(RTLCResolveLanguage(@"ko-KR", systemChinese) == RTLCLanguageKorean, "Korean tag");
        check(RTLCResolveLanguage(@[@"fr-FR", @"zh-Hans"], systemChinese) == RTLCLanguageEnglish, "unsupported host choice falls back to English");
        check(RTLCResolveLanguage(nil, systemChinese) == RTLCLanguageSimplifiedChinese, "missing host preference follows process");
        check(RTLCResolveLanguage(@[], @[@"de-DE"]) == RTLCLanguageEnglish, "unsupported process choice falls back to English");

        NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                              URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        check([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:NO
                  attributes:nil error:NULL], "create temporary fixture");
        NSURL *url = [directory URLByAppendingPathComponent:@"shared.plist"];
        NSDictionary *appA = @{@"size": @90, @"position": @0.2};
        NSMutableDictionary *appB = [@{@"size": @110, @"position": @0.7} mutableCopy];

        check(!RTLCSharedEnabled(RTLCSharedRead(url)), "off by default");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, YES, appA, @"A");
        }), "enable from App A");
        NSDictionary *shared = RTLCSharedRead(url);
        check(RTLCSharedApplies(shared, @"A") && RTLCSharedApplies(shared, @"B"), "both apps follow global");
        check([shared[RTLCSharedProfileKey] isEqual:appA], "seed copies chosen appearance and position");

        check(RTLCSharedIsLastEditor(shared, @"A") && !RTLCSharedIsLastEditor(shared, @"B"), "seeding App A owns the notice state");
        check(!RTLCSharedIsLastEditor(@{RTLCSharedEnabledKey: @YES}, @"A"), "legacy state does not guess the editor");

        NSDictionary *edit = @{@"position": @0.4};
        [appB addEntriesFromDictionary:edit];
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedPatch(state, @"B", edit, YES);
        }), "edit in included app saves shared fields");
        shared = RTLCSharedRead(url);
        check([shared[RTLCSharedProfileKey] isEqual:@{@"size": @90, @"position": @0.4}], "patch keeps unrelated shared fields");
        check(RTLCSharedIsLastEditor(shared, @"B") && !RTLCSharedIsLastEditor(shared, @"A"), "successful edit transfers last editor to B");
        NSMutableDictionary *probe = [shared mutableCopy];
        check(RTLCSharedPatch(probe, @"A", edit, YES) && RTLCSharedIsLastEditor(probe, @"B"), "same-value edit does not transfer last editor");
        check(RTLCSharedPatch(probe, @"A", @{@"position": @0.5}, NO) && RTLCSharedIsLastEditor(probe, @"B"), "automatic migration does not transfer last editor");
        check(RTLCSharedResetKeys(probe, @"A", @[@"size"]) && RTLCSharedIsLastEditor(probe, @"A"), "category reset with a change transfers last editor");
        check([appB isEqual:@{@"size": @110, @"position": @0.4}], "only explicitly edited fields affect local copy");

        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetExcluded(state, @"B", YES);
        }), "set B excluded");
        shared = RTLCSharedRead(url);
        check(RTLCSharedApplies(shared, @"A") && !RTLCSharedApplies(shared, @"B"), "other apps stay included");
        check(!RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedPatch(state, @"B", @{@"size": @81}, YES);
        }), "excluded app cannot edit shared copy");

        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, NO, @{}, @"A");
        }), "disable");
        shared = RTLCSharedRead(url);
        check(!RTLCSharedApplies(shared, @"A") && !RTLCSharedApplies(shared, @"B"), "global off selects local");
        check(!shared[RTLCSharedLastEditorKey], "disabling clears last editor");
        check([appA[@"position"] isEqual:@0.2] && [appB[@"position"] isEqual:@0.4], "each local profile remains separate");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, YES, appB, @"B");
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
