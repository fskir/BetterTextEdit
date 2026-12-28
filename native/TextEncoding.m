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

void CTWriteEncodingHint(NSURL *url, NSStringEncoding encoding) {
    if (!url.isFileURL) return;
    CFStringEncoding cf = CFStringConvertNSStringEncodingToEncoding(encoding);
    NSString *name = (__bridge NSString *)CFStringConvertEncodingToIANACharSetName(cf);
    if (!name) return;
    NSString *label = [NSString stringWithFormat:@"%@;%u", name, cf];
    // Optional on filesystems without support for extended attributes.
    setxattr(url.fileSystemRepresentation, CTEncodingAttribute, label.UTF8String, strlen(label.UTF8String), 0, 0);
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

static NSString *CTDecodeExact(NSData *data, NSStringEncoding encoding) {
    if (!encoding) return nil;
    NSString *text = [[NSString alloc] initWithData:data encoding:encoding];
    if (!text || encoding == NSUTF8StringEncoding) return text;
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
    for (NSUInteger i = 0; i < sizeof(signatures)/sizeof(signatures[0]); i++) {
        CTSignature sig = signatures[i];
        if (data.length < sig.length || memcmp(data.bytes, sig.bytes, sig.length)) continue;
        if (forced && forced != sig.encoding) break;
        *format = (CTTextFormat){sig.encoding, sig.length};
        return [[NSString alloc] initWithBytes:(const char *)data.bytes + sig.length
            length:data.length - sig.length encoding:sig.encoding];
    }
    *format = (CTTextFormat){forced ?: NSUTF8StringEncoding, 0};
    if (forced) return CTDecodeExact(data, forced);
    NSString *utf8 = CTDecodeExact(data, NSUTF8StringEncoding);
    BOOL hasNul = data.length && memchr(data.bytes, 0, data.length);
    if (utf8 && !hasNul && (!hint || hint == NSUTF8StringEncoding || utf8.length < data.length)) return utf8;
    if (hint) {
        NSString *hinted = CTDecodeExact(data, hint);
        if (hinted) {
            format->encoding = hint;
            return hinted;
        }
    }
    if (utf8 && !hasNul) return utf8;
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
    if (hasNul && (!text || [text rangeOfString:@"\0"].location != NSNotFound)) return utf8;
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
    if (!format.bomLength) return data;
    for (NSUInteger i = 0; i < sizeof(signatures)/sizeof(signatures[0]); i++) {
        CTSignature sig = signatures[i];
        if (sig.encoding != format.encoding) continue;
        NSMutableData *output = [NSMutableData dataWithCapacity:sig.length + data.length];
        [output appendBytes:sig.bytes length:sig.length];
        [output appendData:data];
        return output;
    }
    return nil;
}
