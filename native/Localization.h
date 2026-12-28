#pragma once
#import <Foundation/Foundation.h>

// Only localize display strings. Stored field names and preference keys remain stable.
static inline NSString *CTLocalized(NSString *key) {
    return [NSBundle.mainBundle localizedStringForKey:key value:key table:nil];
}
