#import "../RTLCSharedProfile.h"
#import "../RTLCLanguage.h"
#import "../RTLCStrings.h"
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

        for (NSInteger lang = RTLCLanguageEnglish; lang <= RTLCLanguageKorean; ++lang) {
            for (NSUInteger i = 0; i < RTLC_S_COUNT; ++i) {
                NSString *value = RTLCStringForLanguage(i, (RTLCLanguage)lang);
                check(value != nil, "localized string decoded");
                if (i != RTLC_S_WORD_SPACE) check(value.length > 0, "localized string non-empty");
            }
        }
        check([RTLCStringForLanguage(RTLC_S_DOUBLE_TAP, RTLCLanguageEnglish) isEqualToString:@"Double-Tap"], "en first string");
        check([RTLCStringForLanguage(RTLC_S_DOUBLE_TAP, RTLCLanguageSimplifiedChinese) isEqualToString:@"双击"], "zh-Hans first string");
        check([RTLCStringForLanguage(RTLC_S_DOUBLE_TAP, RTLCLanguageTraditionalChinese) isEqualToString:@"點兩下"], "zh-Hant first string");
        check([RTLCStringForLanguage(RTLC_S_DOUBLE_TAP, RTLCLanguageJapanese) isEqualToString:@"ダブルタップ"], "ja first string");
        check([RTLCStringForLanguage(RTLC_S_DOUBLE_TAP, RTLCLanguageKorean) isEqualToString:@"두 번 탭"], "ko first string");
        check([RTLCStringForLanguage(RTLC_S_WORD_SPACE, RTLCLanguageEnglish) isEqualToString:@" "], "en word space");
        check([RTLCStringForLanguage(RTLC_S_WORD_SPACE, RTLCLanguageSimplifiedChinese) isEqualToString:@""], "zh word space empty");
        check([RTLCStringForLanguage(RTLC_S_RETURN_FAIL_MSG, RTLCLanguageEnglish) isEqualToString:@"This app couldn't open the LiveContainer return link."], "en last string");
        check([RTLCStringForLanguage(RTLC_S_RETURN_FAIL_MSG, RTLCLanguageKorean) isEqualToString:@"이 앱에서 LiveContainer 돌아가기 링크를 열 수 없습니다."], "ko last string");

        NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                              URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        check([NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:NO
                  attributes:nil error:NULL], "create temporary fixture");
        NSURL *url = [directory URLByAppendingPathComponent:@"shared.plist"];
        NSDictionary *appA = @{@"size": @90, @"position": @0.2};
        NSDictionary *appB = @{@"size": @110, @"position": @0.7};
        NSString *suiteA = [@"ReturnToLC-test-A-" stringByAppendingString:NSUUID.UUID.UUIDString];
        NSString *suiteB = [@"ReturnToLC-test-B-" stringByAppendingString:NSUUID.UUID.UUIDString];
        NSUserDefaults *localA = [[NSUserDefaults alloc] initWithSuiteName:suiteA];
        NSUserDefaults *localB = [[NSUserDefaults alloc] initWithSuiteName:suiteB];
        [localA setPersistentDomain:appA forName:suiteA];
        [localB setPersistentDomain:appB forName:suiteB];

        check(!RTLCSharedEnabled(RTLCSharedRead(url)), "off by default");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            state[@"lastEditor"] = @"legacy";
            return RTLCSharedSetEnabled(state, YES);
        }), "enable from App A");
        NSDictionary *shared = RTLCSharedRead(url);
        check(RTLCSharedApplies(shared, @"A") && RTLCSharedApplies(shared, @"B"), "both apps follow global");
        check(RTLCSharedHasProfile(shared) && [shared[RTLCSharedProfileKey] isEqual:@{}], "first enable uses defaults, not A local values");
        check([[localA persistentDomainForName:suiteA] isEqual:appA] && [[localB persistentDomainForName:suiteB] isEqual:appB], "first enable preserves both local profiles");
        check(!shared[@"lastEditor"], "obsolete editor marker cleared");

        check(RTLCWriteEffectivePatch(url, @"A", YES, localA, @{@"size": @90}), "edit shared size from A");
        check(RTLCWriteEffectivePatch(url, @"B", YES, localB, @{@"position": @0.4}), "edit shared position from B");
        shared = RTLCSharedRead(url);
        check([shared[RTLCSharedProfileKey] isEqual:@{@"size": @90, @"position": @0.4}], "patch keeps unrelated shared fields");
        check([[localB persistentDomainForName:suiteB] isEqual:appB], "shared change never updates B local profile");
        check([[localA persistentDomainForName:suiteA] isEqual:appA], "shared change never updates A local profile");
        check(RTLCResetEffectiveKeys(url, @"B", YES, localB, @[@"size"]), "shared partial reset");
        shared = RTLCSharedRead(url);
        check([shared[RTLCSharedProfileKey] isEqual:@{@"position": @0.4}], "only selected shared category reset");
        check([[localB persistentDomainForName:suiteB] isEqual:appB], "shared reset never updates local profile");

        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetExcluded(state, @"B", YES);
        }), "set B excluded");
        shared = RTLCSharedRead(url);
        check(RTLCSharedApplies(shared, @"A") && !RTLCSharedApplies(shared, @"B"), "other apps stay included");
        check(!RTLCWriteEffectivePatch(url, @"B", YES, localB, @{@"size": @81}), "stale shared write cannot fall back to local");
        check([[localB persistentDomainForName:suiteB] isEqual:appB], "failed shared write preserves local");
        check(RTLCWriteEffectivePatch(url, @"B", NO, localB, @{@"size": @81}), "excluded B edits its local settings");
        check([RTLCSharedRead(url)[RTLCSharedProfileKey] isEqual:shared[RTLCSharedProfileKey]], "excluded edit does not affect global");
        check([[localB persistentDomainForName:suiteB] isEqual:@{@"size": @81, @"position": @0.7}], "excluded edit stays local");
        check(RTLCResetEffectiveKeys(url, @"B", NO, localB, @[@"size"]), "excluded partial reset");
        check([[localB persistentDomainForName:suiteB] isEqual:@{@"position": @0.7}], "partial reset only clears local category");
        check([RTLCSharedRead(url)[RTLCSharedProfileKey] isEqual:shared[RTLCSharedProfileKey]], "excluded reset leaves global unchanged");

        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, NO);
        }), "disable");
        shared = RTLCSharedRead(url);
        check(!RTLCSharedApplies(shared, @"A") && !RTLCSharedApplies(shared, @"B"), "global off selects local");
        check([[localA persistentDomainForName:suiteA] isEqual:appA] &&
              [[localB persistentDomainForName:suiteB] isEqual:@{@"position": @0.7}], "local positions stay separate after disable");
        NSDictionary *seedB = [localB persistentDomainForName:suiteB];
        NSDictionary *savedGlobal = shared[RTLCSharedProfileKey];
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, YES);
        }), "enable again");
        shared = RTLCSharedRead(url);
        check([shared[RTLCSharedProfileKey] isEqual:savedGlobal] && RTLCSharedExcluded(shared, @"B"), "resume previous global; preserve exclusions");
        check(!RTLCCopySharedToLocal(shared, @"B", localB, @[@"size", @"position"]), "excluded app cannot copy global to local");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedReplaceFromLocal(state, @"B", seedB);
        }), "excluded B explicitly copies local to global");
        shared = RTLCSharedRead(url);
        check(RTLCSharedEnabled(shared) && RTLCSharedExcluded(shared, @"B") &&
            [shared[RTLCSharedProfileKey] isEqual:seedB], "copy preserves switch and exclusion");
        check([[localA persistentDomainForName:suiteA] isEqual:appA], "copy to global preserves A local");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetExcluded(state, @"B", NO);
        }), "rejoin from exclusion");
        shared = RTLCSharedRead(url);
        check(RTLCSharedApplies(shared, @"B"), "B follows shared again");
        check([[localB persistentDomainForName:suiteB] isEqual:seedB], "rejoin preserves B local");
        check(!RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedReplaceFromLocal(state, @"A", appA);
        }), "included A cannot copy local to global");
        check(RTLCCopySharedToLocal(shared, @"A", localA, @[@"size", @"position"]), "included A explicitly copies global to local");
        check([[localA persistentDomainForName:suiteA] isEqual:seedB], "overwrite removes obsolete local keys");
        check([[localB persistentDomainForName:suiteB] isEqual:seedB] &&
            [RTLCSharedRead(url)[RTLCSharedProfileKey] isEqual:seedB], "copy to A does not affect B or global");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, NO);
        }), "disable again");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedReplaceFromLocal(state, @"A", @{});
        }), "sync local default profile while disabled");
        shared = RTLCSharedRead(url);
        check(!RTLCSharedEnabled(shared) && RTLCSharedHasProfile(shared) &&
            [shared[RTLCSharedProfileKey] isEqual:@{}], "manual sync does not enable global and preserves empty profile");
        check(RTLCSharedWrite(url, ^BOOL(NSMutableDictionary *state) {
            return RTLCSharedSetEnabled(state, YES);
        }), "resume manually synced empty profile");
        check([RTLCSharedRead(url)[RTLCSharedProfileKey] isEqual:@{}], "empty profile is not treated as unsaved");

        NSMutableDictionary *fresh = [NSMutableDictionary dictionary];
        check(RTLCSharedReplaceFromLocal(fresh, @"A", appA), "explicit sync before first enable");
        check(!RTLCSharedEnabled(fresh), "sync does not enable global");
        check(RTLCSharedSetEnabled(fresh, YES) && [fresh[RTLCSharedProfileKey] isEqual:appA], "first enable uses explicitly synced profile if present");
        [fresh removeAllObjects];
        check(RTLCSharedSetEnabled(fresh, YES) && [fresh[RTLCSharedProfileKey] isEqual:@{}], "first enable after full reset returns to defaults");
        [localA removePersistentDomainForName:suiteA];
        [localB removePersistentDomainForName:suiteB];
        check([NSFileManager.defaultManager removeItemAtURL:directory error:NULL], "remove fixture");
        puts("shared profile tests passed");
    }
    return 0;
}
