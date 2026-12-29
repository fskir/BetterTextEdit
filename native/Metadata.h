#import <AppKit/AppKit.h>
#import "TextEncoding.h"

NSDictionary *CTReadMetadata(NSURL *url);
BOOL CTWriteMetadata(NSURL *url, NSDictionary *values);
void CTShowMetadata(NSWindow *parent, NSString *name, NSURL *url, NSString *text,
                    CTTextFormat format, NSDictionary *values, void (^apply)(NSDictionary *));
void CTShowWordCount(NSTextView *view);
NSArray<NSNumber *> *CTCounts(NSString *text);
NSArray<NSNumber *> *CTCountsWhileActive(NSString *text, NSOperation *operation);
NSArray *CTStatistics(NSString *text, NSString *source, CTTextFormat format);
void CTShowStatistics(NSTextView *view, NSString *source, CTTextFormat format);
