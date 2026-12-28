#import "Editor.h"
#import <AppKit/AppKit.h>
static void flushWindow(NSWindow *w) {
    [w.contentView layoutSubtreeIfNeeded];
    [w displayIfNeeded];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:CTDisableLineWrapKey];
        NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,660,440) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        NSString *longLine=[@"" stringByPaddingToLength:4000 withString:@"Текст X 123 " startingAtIndex:0];
        NSString *shortLines=[@"" stringByPaddingToLength:12000 withString:@"123\n" startingAtIndex:0];
        for (NSString *s in @[@"",@"abc", @"אבגדה", @"# Heading\n\n`abc`\n\n```\nTest\n```\n",longLine, shortLines,
                              [shortLines stringByAppendingString:@"אבגדה"],
                              [shortLines stringByAppendingString:@"\t😀"],
                              [shortLines stringByAppendingString:longLine],[longLine stringByAppendingString:shortLines]]) @autoreleasepool {
            CTEditor *ed=[[CTEditor alloc] initWithSourceText:s];
            ed.markdownMode=[s hasPrefix:@"#"];
            w.contentViewController=ed;
            NSTextView *tv=ed.textView;
            [w makeKeyAndOrderFront:nil];
            [w makeFirstResponder:tv];
            for (int i=0;i<4;i++) {
                if (i==1) [ed zoomIn:nil];
                if (i==2) [w setContentSize:NSMakeSize(540,370)];
                if (i==3) [w setContentSize:NSMakeSize(660,440)];
                flushWindow(w);
                NSPoint p=tv.textContainerOrigin;
                NSRect first=[tv firstRectForCharacterRange:NSMakeRange(0,0) actualRange:NULL];
                NSRange r=NSMakeRange([s hasPrefix:longLine]?4000:tv.string.length,0);
                tv.selectedRange=r;
                [tv scrollRangeToVisible:r];
                flushWindow(w);
                NSRect last=[tv firstRectForCharacterRange:r actualRange:NULL];
                NSRect rect=[tv convertRect:[w convertRectFromScreen:last] fromView:nil];
                printf("%lu,%d,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f\n",s.length,i,p.x,p.y,tv.frame.size.width,tv.frame.size.height,first.origin.x,first.origin.y,rect.origin.x,rect.origin.y,tv.visibleRect.origin.x,tv.visibleRect.origin.y);
                fflush(stdout);
                [tv scrollRangeToVisible:NSMakeRange(0,0)];
            }
            [w orderOut:nil];
            w.contentViewController=nil;
        }
    }
}
