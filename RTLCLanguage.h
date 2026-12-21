#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, RTLCLanguage) {
    RTLCLanguageEnglish, RTLCLanguageSimplifiedChinese, RTLCLanguageTraditionalChinese,
    RTLCLanguageJapanese, RTLCLanguageKorean
};

static NSString *RTLCFirstLanguageTag(id raw) {
    if ([raw isKindOfClass:NSArray.class]) raw = [raw firstObject];
    if (![raw isKindOfClass:NSString.class]) return nil;
    NSString *tag = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!tag.length || tag.length > 64) return nil;
    return [tag.lowercaseString stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
}

static RTLCLanguage RTLCResolveLanguage(id hostPreference, NSArray<NSString *> *processPreferences) {
    // When LiveContainer explicitly picks an unsupported language, show English
    // rather than unexpectedly following the guest process.
    NSString *tag = RTLCFirstLanguageTag(hostPreference) ?: RTLCFirstLanguageTag(processPreferences);
    NSArray<NSString *> *parts = [tag componentsSeparatedByString:@"-"];
    NSString *language = parts.firstObject;
    if ([language isEqualToString:@"ja"]) return RTLCLanguageJapanese;
    if ([language isEqualToString:@"ko"]) return RTLCLanguageKorean;
    if ([language isEqualToString:@"zh"] || [language isEqualToString:@"yue"]) {
        if ([parts containsObject:@"hans"]) return RTLCLanguageSimplifiedChinese;
        if ([parts containsObject:@"hant"] || [parts containsObject:@"tw"] ||
            [parts containsObject:@"hk"] || [parts containsObject:@"mo"] ||
            [language isEqualToString:@"yue"]) return RTLCLanguageTraditionalChinese;
        return RTLCLanguageSimplifiedChinese;
    }
    return RTLCLanguageEnglish;
}
