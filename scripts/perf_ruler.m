#import "Editor.m"
#import <QuartzCore/QuartzCore.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1); } } while (0)
static void draw(NSWindow *w) {
    [w.contentView layoutSubtreeIfNeeded];
    [w displayIfNeeded];
    [CATransaction flush];
}
static void checkAnchor(NSTextView *tv, NSUInteger offset, NSUInteger line) {
    CTLineRuler *ruler=(id)tv.enclosingScrollView.verticalRulerView;
    ruler.needsDisplay=YES;
    draw(tv.window);
    printf("%lu,%lu,%lu,%lu,%.1f\n",offset,line,ruler.cachedStart,ruler.cachedLine,tv.visibleRect.origin.y);
    CHECK(ruler.cachedStart==offset && ruler.cachedLine==line);
}
int main(void) {
    setbuf(stdout,NULL);
    @autoreleasepool {
        [NSApplication sharedApplication]; [NSApp finishLaunching];
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        [defaults setBool:YES forKey:@"LineNumbers"];
        NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,787,673) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        CTEditor *ed=[[CTEditor alloc] initWithSourceText:@""];
        w.contentViewController=ed;
        NSTextView *tv=ed.textView;
        [w makeKeyAndOrderFront:nil];
        [w makeFirstResponder:tv];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.2]];
        for (int unwrapped=1;unwrapped>=0;unwrapped--) {
            [defaults setBool:unwrapped forKey:CTDisableLineWrapKey];
            [ed updateLineWrapping];
            for (NSString *sep in @[@"\n",@"\r\n",@"\r",@"\u2028",@"\u2029"]) @autoreleasepool {
                NSString *row=[@"abcdefgh 012345" stringByAppendingString:sep];
                NSString *s=[@"" stringByPaddingToLength:row.length*320 withString:row startingAtIndex:0];
                [ed replaceSourceText:s];
                [tv scrollPoint:NSZeroPoint];
                draw(w);
                checkAnchor(tv,0,1);
                for (NSNumber *i in @[@5,@126,@120,@4]) {
                    NSUInteger idx=i.unsignedIntegerValue;
                    NSRange r=NSMakeRange(idx*row.length,0);
                    [tv scrollRangeToVisible:r];
                    draw(w);
                    NSRect rect=[tv convertRect:[w convertRectFromScreen:[tv firstRectForCharacterRange:r actualRange:NULL]] fromView:nil];
                    CHECK(rect.size.height>0);
                    [tv scrollPoint:NSMakePoint(0,NSMidY(rect))];
                    checkAnchor(tv,r.location,idx+1);
                }
                [tv scrollPoint:NSZeroPoint];
                tv.selectedRange=NSMakeRange(1,0);
                [tv insertText:@"x" replacementRange:tv.selectedRange];
                checkAnchor(tv,0,1);
                CHECK([ed.sourceText isEqual:[s stringByReplacingCharactersInRange:NSMakeRange(1,0) withString:@"x"]]);
            }
        }
        // Verify that the native Find and Replace interface is present.
        // Exercise the NSTextView replacement callbacks on synthetic matches.
        [ed replaceSourceText:@"foo\nраз foo"];
        NSMenuItem *item=[NSMenuItem new];
        item.tag=NSTextFinderActionShowReplaceInterface;
        [tv performTextFinderAction:item];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]];
        CHECK(tv.enclosingScrollView.findBarVisible);
        NSArray *matches=@[[NSValue valueWithRange:NSMakeRange(0,3)],[NSValue valueWithRange:NSMakeRange(8,3)]];
        CHECK([tv shouldChangeTextInRanges:matches replacementStrings:(@[@"ok",@"ok"])]);
        for (NSValue *r in matches.reverseObjectEnumerator)
            [tv.textStorage replaceCharactersInRange:r.rangeValue withString:@"ok"];
        [tv didChangeText];
        CHECK([ed.sourceText isEqual:@"ok\nраз ok"]);
        [ed.editorUndoManager undo];
        CHECK([ed.sourceText isEqual:@"foo\nраз foo"]);
        puts("PASS");
    }
}
