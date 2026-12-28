#import <Foundation/Foundation.h>

typedef struct {
    NSStringEncoding encoding;
    NSUInteger bomLength;
} CTTextFormat;

NSStringEncoding CTMacCyrillic(void);
NSStringEncoding CTEncodingHint(NSURL *url);
void CTWriteEncodingHint(NSURL *url, NSStringEncoding encoding);
NSString *CTDecodeText(NSData *data, NSStringEncoding forced, NSStringEncoding hint, CTTextFormat *format);
NSData *CTEncodeText(NSString *text, CTTextFormat format);
