#import <Foundation/Foundation.h>

typedef struct {
    NSStringEncoding encoding;
    NSUInteger bomLength;
} CTTextFormat;

NSStringEncoding CTMacCyrillic(void);
NSStringEncoding CTEncodingHint(NSURL *url);
BOOL CTWriteEncodingHint(NSURL *url, NSStringEncoding encoding);
// UTF-8 payload after file signatures have been handled, including Rust output.
NSString *CTUTF8String(const void *bytes, NSUInteger length);
NSString *CTDecodeText(NSData *data, NSStringEncoding forced, NSStringEncoding hint, CTTextFormat *format);
NSData *CTEncodeText(NSString *text, CTTextFormat format);
