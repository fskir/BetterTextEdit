#import <AppKit/AppKit.h>
#import "TextEncoding.h"

NSDictionary *CTReadMetadata(NSURL *url);
BOOL CTWriteMetadata(NSURL *url, NSDictionary *values);
void CTShowMetadata(NSWindow *parent, NSString *name, NSURL *url, NSString *text,
                    CTTextFormat format, NSDictionary *values, void (^apply)(NSDictionary *));
void CTShowWordCount(NSTextView *view);
