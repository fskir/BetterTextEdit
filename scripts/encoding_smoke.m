#import "../native/TextEncoding.h"

static void check(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
}

int main(void) {
    @autoreleasepool {
        for (NSNumber *number in @[@(NSUTF8StringEncoding), @(NSWindowsCP1251StringEncoding), @(CTMacCyrillic())]) {
            NSStringEncoding encoding = number.unsignedIntegerValue;
            for (NSString *sample in @[@"Привет, мир!", @"Съешь ещё этих мягких французских булок, да выпей чаю.",
                     @"Заголовок\r\n**Жирный** текст\tи строка\n", @"Тест", @"Ёжик в тумане — это я!", @"Я", @"ПРИВЕТ МИР"]) {
                NSData *input = [sample dataUsingEncoding:encoding];
                CTTextFormat format;
                NSString *decoded = CTDecodeText(input, 0, 0, &format);
                check([decoded isEqualToString:sample], [NSString stringWithFormat:@"%@ decoded as %@",sample,decoded]);
                check(format.encoding == encoding, @"source encoding");
                check([input isEqualToData:CTEncodeText(decoded, format)], @"exact round trip");
            }
        }
        CTTextFormat format;
        for (NSString *sample in @[@"", @"Plain text", @"Русский 😀 日本語"]) {
            NSData *data = [sample dataUsingEncoding:NSUTF8StringEncoding];
            check([CTDecodeText(data, 0, 0, &format) isEqualToString:sample] && format.encoding == NSUTF8StringEncoding, @"default UTF-8");
        }
        for (NSNumber *enc in @[@(NSUTF8StringEncoding), @(NSUTF16LittleEndianStringEncoding), @(NSUTF32BigEndianStringEncoding)]) {
            NSData *bytes = CTEncodeText(@"Тест 😀", (CTTextFormat){enc.unsignedIntegerValue, 1});
            NSString *text = CTDecodeText(bytes, 0, 0, &format);
            check([text isEqualToString:@"Тест 😀"] && [CTEncodeText(text, format) isEqualToData:bytes], @"BOM retained");
        }
        NSData *ambiguous = [@"текст" dataUsingEncoding:CTMacCyrillic()];
        check([CTDecodeText(ambiguous, 0, CTMacCyrillic(), &format) isEqualToString:@"текст"] &&
              format.encoding == CTMacCyrillic(), @"honor encoding metadata");
        check([CTDecodeText(ambiguous, NSWindowsCP1251StringEncoding, CTMacCyrillic(), &format) isEqualToString:@"текст"] &&
              format.encoding == NSWindowsCP1251StringEncoding, @"manual choice overrides metadata");
        check(!CTEncodeText(@"😀", format), @"no lossy conversion");
        puts("PASS: encoding detection, exact round trips, signatures, manual override and unsupported characters");
    }
}
