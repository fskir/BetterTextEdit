// Capture only the test ruler, independent of the desktop and window position.
#import "Editor.h"
#import <QuartzCore/QuartzCore.h>
int main(int argc, char **argv) {
    if (argc!=2) return 2;
    @autoreleasepool {
        [NSApplication sharedApplication]; [NSApp finishLaunching];
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        [defaults setBool:YES forKey:@"LineNumbers"];
        NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,660,440) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        CTEditor *ed=[[CTEditor alloc] initWithSourceText:@""];
        w.contentViewController=ed;
        NSTextView *tv=ed.textView;
        [w makeKeyAndOrderFront:nil];
        [w makeFirstResponder:tv];
        int i=0;
        for (NSString *s in @[@"a\n\nb\n",@"אבג\r\nабв\r\n\n123\n",@"# Title\n\n**bold** and `code`\n\n```\nlet a = 1;\n```\n",
                             [@"" stringByPaddingToLength:8200 withString:@"Строка — «пример» 1234567890\n" startingAtIndex:0],
                             [@"" stringByPaddingToLength:12000 withString:@"Lorem ipsum dolor sit amet, consectetur adipiscing elit. Donec sed lorem ut lectus aliquam cursus.\n" startingAtIndex:0]]) {
            for (int wrap=0;wrap<=1;wrap++) @autoreleasepool {
                [defaults setBool:!wrap forKey:CTDisableLineWrapKey];
                [ed updateLineWrapping];
                ed.markdownMode=[s hasPrefix:@"#"];
                [ed replaceSourceText:s];
                [ed resetZoom:nil];
                for (int pos=0;pos<3;pos++) {
                    if (pos==2) [ed zoomIn:nil];
                    [tv scrollPoint:NSMakePoint(0,pos*124)];
                    [w.contentView layoutSubtreeIfNeeded];
                    [w displayIfNeeded]; [CATransaction flush];
                    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.07]];
                    NSRulerView *r=tv.enclosingScrollView.verticalRulerView;
                    NSBitmapImageRep *bmp=[r bitmapImageRepForCachingDisplayInRect:r.bounds];
                    [r cacheDisplayInRect:r.bounds toBitmapImageRep:bmp];
                    NSString *path=[NSString stringWithFormat:@"%s/%02d.rgba",argv[1],i++];
                    assert([[NSData dataWithBytes:bmp.bitmapData length:bmp.bytesPerRow*bmp.pixelsHigh] writeToFile:path atomically:YES]);
                }
            }
        }
    }
}
