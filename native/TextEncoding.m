#import "TextEncoding.h"
#import <sys/xattr.h>

NSStringEncoding CTMacCyrillic(void) {
    return CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingMacCyrillic);
}

static const char *CTEncodingAttribute = "com.apple.TextEncoding";

NSStringEncoding CTEncodingHint(NSURL *url) {
    if (!url.isFileURL) return 0;
    char value[256];
    ssize_t length = getxattr(url.fileSystemRepresentation, CTEncodingAttribute, value, sizeof(value), 0, 0);
    if (length <= 0) return 0;
    NSString *label = [[NSString alloc] initWithBytes:value length:length encoding:NSASCIIStringEncoding];
    if (!label.length) return 0;
    NSArray *parts = [label componentsSeparatedByString:@";"];
    CFStringEncoding encoding = CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)parts.firstObject);
    if (encoding == kCFStringEncodingInvalidId && parts.count > 1) {
        NSScanner *scanner = [NSScanner scannerWithString:parts[1]];
        long long number;
        if ([scanner scanLongLong:&number] && scanner.isAtEnd && number >= 0 && number <= UINT32_MAX)
            encoding = (CFStringEncoding)number;
    }
    if (encoding == kCFStringEncodingInvalidId || !CFStringIsEncodingAvailable(encoding)) return 0;
    return CFStringConvertEncodingToNSStringEncoding(encoding);
}

BOOL CTWriteEncodingHint(NSURL *url, NSStringEncoding encoding) {
    if (!url.isFileURL) return NO;
    CFStringEncoding cf = CFStringConvertNSStringEncodingToEncoding(encoding);
    NSString *name = (__bridge NSString *)CFStringConvertEncodingToIANACharSetName(cf);
    if (!name) return NO;
    NSString *label = [NSString stringWithFormat:@"%@;%u", name, cf];
    return setxattr(url.fileSystemRepresentation, CTEncodingAttribute, label.UTF8String, strlen(label.UTF8String), 0, 0) == 0;
}

typedef struct {
    NSStringEncoding encoding;
    NSUInteger length;
    unsigned char bytes[4];
} CTSignature;

static const CTSignature signatures[] = {
    {NSUTF32LittleEndianStringEncoding, 4, {0xff, 0xfe, 0, 0}},
    {NSUTF32BigEndianStringEncoding, 4, {0, 0, 0xfe, 0xff}},
    {NSUTF8StringEncoding, 3, {0xef, 0xbb, 0xbf}},
    {NSUTF16LittleEndianStringEncoding, 2, {0xff, 0xfe}},
    {NSUTF16BigEndianStringEncoding, 2, {0xfe, 0xff}}
};

NSString *CTUTF8String(const void *bytes, NSUInteger length) {
    if (!length) return @"";
    NSString *text = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    // Foundation consumes one leading U+FEFF even when decoding a payload.
    if (text && length >= 3 && !memcmp(bytes, "\xef\xbb\xbf", 3)) return [@"\uFEFF" stringByAppendingString:text];
    return text;
}

static BOOL CTValidUnicode(NSString *text) {
    // NSString accepts unpaired UTF-16 surrogates, which cannot enter the Rust model.
    CFIndex n = (CFIndex)text.length;
    return text && CFStringGetBytes((__bridge CFStringRef)text, CFRangeMake(0,n),
        kCFStringEncodingUTF8, 0, false, NULL, 0, NULL) == n;
}

static NSString *CTDecodeExact(NSData *data, NSStringEncoding encoding) {
    if (!encoding) return nil;
    if (encoding == NSUTF8StringEncoding) return CTUTF8String(data.bytes, data.length);
    NSString *text = [[NSString alloc] initWithData:data encoding:encoding];
    if (!CTValidUnicode(text)) return nil;
    return [[text dataUsingEncoding:encoding allowLossyConversion:NO] isEqualToData:data] ? text : nil;
}

// The two Cyrillic code pages share most lowercase letters. Look for
// Russian capitals, misplaced capitals, and symbols inside words.
static NSInteger CTRussianScore(NSString *text) {
    if (!text) return NSIntegerMin;
    NSInteger score = 0;
    BOOL lowerBefore = NO;
    NSUInteger limit = MIN(text.length, 32768);
    for (NSUInteger i = 0; i < limit; i++) {
        unichar c = [text characterAtIndex:i];
        BOOL lower = (c >= 0x0430 && c <= 0x044f) || c == 0x0451;
        BOOL upper = (c >= 0x0410 && c <= 0x042f) || c == 0x0401;
        if (lower) score += 2;
        else if (upper) score += lowerBefore ? -5 : 2;
        else if ((c == 0x2013 || c == 0x2014) && i && i + 1 < limit &&
                 [text characterAtIndex:i - 1] == ' ' && [text characterAtIndex:i + 1] == ' ') score += 4;
        else if (c >= 0x80 && c != 0xa0 && c != 0xab && c != 0xbb && c != 0x2116 &&
                 !(c >= 0x2010 && c <= 0x2026)) score -= 3;
        if (c == 0x0401 || c == 0x0451) score++;
        lowerBefore = lower;
    }
    return score;
}

NSString *CTDecodeText(NSData *data, NSStringEncoding forced, NSStringEncoding hint, CTTextFormat *format) {
    if (!data) return nil;
    for (NSUInteger i = 0; i < sizeof(signatures)/sizeof(signatures[0]); i++) {
        CTSignature sig = signatures[i];
        if (data.length < sig.length || memcmp(data.bytes, sig.bytes, sig.length)) continue;
        BOOL generic16 = forced == NSUTF16StringEncoding && sig.length == 2;
        BOOL generic32 = forced == NSUTF32StringEncoding && sig.length == 4;
        if (forced && forced != sig.encoding && !generic16 && !generic32) continue;
        if (!forced && sig.encoding == NSUTF32LittleEndianStringEncoding &&
            (hint == NSUTF16LittleEndianStringEncoding || hint == NSUTF16StringEncoding)) continue;
        *format = (CTTextFormat){sig.encoding, sig.length};
        const char *payload = (const char *)data.bytes + sig.length;
        NSUInteger size = data.length - sig.length;
        if (sig.encoding == NSUTF8StringEncoding) return CTUTF8String(payload, size);
        NSUInteger unitWidth=(sig.encoding==NSUTF32LittleEndianStringEncoding || sig.encoding==NSUTF32BigEndianStringEncoding) ? 4 : 2;
        NSString *text = size % unitWidth ? nil : [[NSString alloc] initWithBytes:payload length:size encoding:sig.encoding];
        if (CTValidUnicode(text)) return text;
        // FF FE 00 00 may also be UTF-16LE followed by a literal NUL.
        if (forced || sig.encoding != NSUTF32LittleEndianStringEncoding || hint == sig.encoding) return nil;
    }
    *format = (CTTextFormat){forced ?: NSUTF8StringEncoding, 0};
    if (forced) return CTDecodeExact(data, forced);
    if (hint && hint != NSUTF8StringEncoding) {
        NSString *hinted = CTDecodeExact(data, hint);
        if (hinted) {
            format->encoding = hint;
            return hinted;
        }
    }
    // NUL is a legal UTF-8 scalar. Sending a valid text to the general
    // encoding detector can reinterpret it and allocate several full copies.
    NSString *utf8 = CTDecodeExact(data, NSUTF8StringEncoding);
    if (utf8) return utf8;
    BOOL hasNul = data.length && memchr(data.bytes, 0, data.length);
    if (!hasNul) {
        NSString *windows = CTDecodeExact(data, NSWindowsCP1251StringEncoding);
        NSString *mac = CTDecodeExact(data, CTMacCyrillic());
        NSInteger winScore = CTRussianScore(windows), macScore = CTRussianScore(mac);
        if (MAX(winScore, macScore) > 0) {
            format->encoding = macScore > winScore ? CTMacCyrillic() : NSWindowsCP1251StringEncoding;
            return macScore > winScore ? mac : windows;
        }
    }
    NSStringEncoding detected = [NSString stringEncodingForData:data
        encodingOptions:@{NSStringEncodingDetectionAllowLossyKey:@NO} convertedString:NULL usedLossyConversion:NULL];
    NSString *text = CTDecodeExact(data, detected);
    if (hasNul && (!text || [text rangeOfString:@"\0"].location != NSNotFound)) return nil;
    format->encoding = detected;
    return text;
}

NSData *CTEncodeText(NSString *text, CTTextFormat format) {
    NSData *data = [text dataUsingEncoding:format.encoding allowLossyConversion:NO];
    if (!data) return nil;
    if (format.encoding != NSUTF8StringEncoding) {
        NSString *decoded = [[NSString alloc] initWithData:data encoding:format.encoding];
        if (![decoded isEqualToString:text]) return nil;
    }
    // Without a signature a literal initial U+FEFF would be consumed as one
    // on reopen. Generic UTF-16/32 already include their own signature.
    BOOL literalBOM=text.length && [text characterAtIndex:0]==0xfeff;
    if (!format.bomLength && (!literalBOM || format.encoding==NSUTF16StringEncoding ||
        format.encoding==NSUTF32StringEncoding)) return data;
    for (NSUInteger i = 0; i < sizeof(signatures)/sizeof(signatures[0]); i++) {
        CTSignature sig = signatures[i];
        if (sig.encoding != format.encoding) continue;
        NSMutableData *output = [NSMutableData dataWithCapacity:sig.length + data.length];
        [output appendBytes:sig.bytes length:sig.length];
        [output appendData:data];
        return output;
    }
    return format.bomLength ? nil : data;
}
