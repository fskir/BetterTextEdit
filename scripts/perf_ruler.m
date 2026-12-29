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
static void clickLine(CTLineRuler *ruler, NSEventType type, NSUInteger start) {
    NSRect box=[ruler convertRect:[ruler lineBoxAt:start] fromView:ruler.clientView];
    NSPoint pt=[ruler convertPoint:NSMakePoint(NSMidX(ruler.bounds),NSMidY(box)) toView:nil];
    NSEvent *event=[NSEvent mouseEventWithType:type location:pt modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
        windowNumber:ruler.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
    [NSApp sendEvent:event];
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
        CTLineRuler *ruler=(id)tv.enclosingScrollView.verticalRulerView;
        // Include the editor inset between the ruler and the actual insertion point.
        for (NSString *input in @[@"",@"цв"]) {
            if (input.length) [tv insertText:input replacementRange:tv.selectedRange];
            draw(w);
            NSBitmapImageRep *bitmap=[ruler bitmapImageRepForCachingDisplayInRect:ruler.bounds];
            [ruler cacheDisplayInRect:ruler.bounds toBitmapImageRep:bitmap];
            CGFloat background=[[[bitmap colorAtX:0 y:0] colorUsingColorSpace:NSColorSpace.sRGBColorSpace] redComponent];
            NSInteger left=bitmap.pixelsWide,right=-1;
            for (NSInteger y=0;y<MIN(80,bitmap.pixelsHigh);y++) {
                for (NSInteger x=0;x<bitmap.pixelsWide;x++) {
                    NSColor *color=[[bitmap colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                    if (fabs(color.redComponent-background)>0.16) { left=MIN(left,x); right=MAX(right,x); }
                }
            }
            NSRect caret=[tv convertRect:[w convertRectFromScreen:[tv firstRectForCharacterRange:NSMakeRange(0,0) actualRange:NULL]] fromView:nil];
            CGFloat textStart=[ruler convertRect:caret fromView:tv].origin.x;
            NSInteger pixels=lround(textStart*bitmap.pixelsWide/NSWidth(ruler.bounds));
            CHECK(right>=left && labs(left-(pixels-1-right))<=1);
        }
        CGFloat previous=0;
        for (NSNumber *n in @[@9,@10,@100,@1000,@10000]) {
            NSString *source=[@"" stringByPaddingToLength:(n.integerValue-1)*3 withString:@"x\r\n" startingAtIndex:0];
            [ed replaceSourceText:source];
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
            CHECK(ruler.lineCount==n.integerValue && ruler.ruleThickness>previous);
            previous=ruler.ruleThickness;
        }
        [ed replaceSourceText:@"1\n2\n3\n4\n5\n6\n7\n8\n9"];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.42]];
        CGFloat narrow=ruler.ruleThickness;
        CHECK(narrow>=18 && narrow<25);
        tv.selectedRange=NSMakeRange(tv.string.length,0);
        [tv insertNewline:nil];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
        CHECK(ruler.lineCount==10 && ruler.ruleThickness>narrow);
        if (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            CHECK([ruler.layer animationForKey:@"BTEColumnGrowth"] && [tv.layer animationForKey:@"BTEColumnGrowth"]);
        }
        [tv deleteBackward:nil];
        CHECK(ruler.lineCount==9 && ruler.ruleThickness>narrow);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.42]];
        CHECK(ruler.ruleThickness==narrow);
        [ed replaceSourceText:@"a\r\nb"];
        [tv insertText:@"X" replacementRange:NSMakeRange(2,0)];
        CHECK(ruler.lineCount==3);
        [tv insertText:@"" replacementRange:NSMakeRange(2,1)];
        CHECK(ruler.lineCount==2);
        [ed replaceSourceText:@"# ловлюа\nh\n\n\n\n\n\n\n\n\n\n\n"];
        draw(w);
        CGFloat y11=NSMidY([ruler lineBoxAt:tv.string.length-2]);
        CGFloat y12=NSMidY([ruler lineBoxAt:tv.string.length-1]);
        CGFloat y13=NSMidY([ruler lineBoxAt:tv.string.length]);
        CHECK(fabs((y13-y12)-(y12-y11))<1);
        clickLine(ruler,NSEventTypeLeftMouseDown,tv.string.length);
        CHECK(NSEqualRanges(tv.selectedRange,NSMakeRange(tv.string.length,0)));
        clickLine(ruler,NSEventTypeLeftMouseUp,tv.string.length);
        for (NSString *sep in @[@"\n",@"\r\n",@"\u2028"]) {
            NSString *longRow=[@"🙂" stringByPaddingToLength:155 withString:@"text " startingAtIndex:0];
            NSString *s=[@[@"first",longRow,@"",@"last"] componentsJoinedByString:sep];
            [ed replaceSourceText:s];
            draw(w);
            NSUInteger second=5+sep.length, last=s.length-4;
            clickLine(ruler,NSEventTypeLeftMouseDown,second);
            CHECK(NSEqualRanges(tv.selectedRange,NSMakeRange(second,longRow.length+sep.length)));
            clickLine(ruler,NSEventTypeLeftMouseDragged,last);
            CHECK(NSEqualRanges(tv.selectedRange,NSMakeRange(second,s.length-second)));
            clickLine(ruler,NSEventTypeLeftMouseDragged,0);
            CHECK(NSEqualRanges(tv.selectedRange,NSMakeRange(0,second+longRow.length+sep.length)));
            clickLine(ruler,NSEventTypeLeftMouseUp,0);
            CHECK([ed.sourceText isEqual:s]);
        }
        for (int wrap=0;wrap<=1;wrap++) {
            [defaults setBool:!wrap forKey:CTDisableLineWrapKey];
            [ed updateLineWrapping];
            for (NSUInteger limit=100;limit<=1000;limit*=10) {
                NSString *row=@"\tTest text\n";
                NSString *head=[@"" stringByPaddingToLength:row.length*(limit-34) withString:row startingAtIndex:0];
                NSString *tail=[@"" stringByPaddingToLength:32 withString:@"\n" startingAtIndex:0];
                [ed replaceSourceText:[head stringByAppendingString:tail]];
                tv.selectedRange=NSMakeRange(tv.string.length,0);
                [tv scrollRangeToVisible:tv.selectedRange];
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.44]];
                draw(w);
                for (int j=0;j<3;j++) {
                    if (j==0) [tv scrollRangeToVisible:tv.selectedRange];
                    if (j==1) [tv insertNewline:nil];
                    if (j==2) [tv deleteBackward:nil];
                    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:j==2 ? .43 : .08]];
                    draw(w);
                    __block NSUInteger first=0,last=0;
                    [ruler enumerateVisibleLines:^BOOL(NSUInteger n,NSRange range, NSRect box) {
                        if (!first) first=n;
                        last=n;
                        return YES;
                    }];
                    NSLog(@"wrap %d count %lu visible %@ first %lu last %lu width %.1f",wrap,ruler.lineCount,NSStringFromRect(tv.visibleRect),first,last,ruler.ruleThickness);
                    CHECK(first && last==limit-(j!=1) && last==ruler.lineCount && last-first>=15);
                    // Reproduce a stale hit on the penultimate row at the top edge.
                    NSUInteger late=[ruler firstLineForHit:tv.string.length-1 visible:tv.visibleRect];
                    CHECK(late==ruler.cachedStart);
                    if (j==1) {
                        // Check the drawn pixels too, including the blank lines.
                        NSBitmapImageRep *image=[ruler bitmapImageRepForCachingDisplayInRect:ruler.bounds];
                        [ruler cacheDisplayInRect:ruler.bounds toBitmapImageRep:image];
                        CGFloat background=[[[image colorAtX:0 y:0] colorUsingColorSpace:NSColorSpace.sRGBColorSpace] redComponent];
                        NSInteger runs=0;
                        BOOL ink=NO;
                        for (NSInteger y=0;y<image.pixelsHigh;y++) {
                            BOOL row=NO;
                            for (NSInteger x=0;x<image.pixelsWide;x++) {
                                NSColor *color=[[image colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                                if (fabs(color.redComponent-background)>0.16) { row=YES; break; }
                            }
                            if (row && !ink) runs++;
                            ink=row;
                        }
                        CHECK(runs>=last-first-1);
                    }
                    CHECK(NSMidY([ruler lineBoxAt:tv.string.length])<=NSMaxY(tv.visibleRect));
                }
            }
        }
        // A wider ruler forces these lines to wrap on the 99 -> 100 transition.
        [w setContentSize:NSMakeSize(645,480)];
        NSString *wide=[[@"" stringByPaddingToLength:55 withString:@"a" startingAtIndex:0] stringByAppendingString:@"\n"];
        [ed replaceSourceText:[@"" stringByPaddingToLength:98*wide.length withString:wide startingAtIndex:0]];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.45]];
        tv.selectedRange=NSMakeRange(tv.string.length,0);
        [tv scrollRangeToVisible:tv.selectedRange];
        draw(w);
        [tv insertNewline:nil];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.15]];
        CHECK(NSMidY([ruler lineBoxAt:tv.string.length])<=NSMaxY(tv.visibleRect));
        CHECK(ruler.cachedLine>0 && ruler.cachedLine<95);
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
        // A multiline paste expands the ruler while a long line expands the document.
        [defaults setBool:YES forKey:CTDisableLineWrapKey];
        [ed updateLineWrapping];
        [ed replaceSourceText:@""];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.45]];
        NSString *pasteLine=[@"" stringByPaddingToLength:300 withString:@"text " startingAtIndex:0];
        NSString *paste=[NSString stringWithFormat:@"1.5.0:\n\t* text\n\n\n\n1.5.1:\n%@\na\nb\nc\nd",pasteLine];
        [tv insertText:paste replacementRange:tv.selectedRange];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
        CHECK(ruler.lineCount==11);
        for (NSNumber *unwrapped in @[@YES,@NO,@YES]) {
            [defaults setBool:unwrapped.boolValue forKey:CTDisableLineWrapKey];
            [ed updateLineWrapping];
            draw(w);
            NSRect first=[w convertRectFromScreen:[tv firstRectForCharacterRange:NSMakeRange(0,0) actualRange:NULL]];
            NSRect sixth=[w convertRectFromScreen:[tv firstRectForCharacterRange:NSMakeRange([paste rangeOfString:@"1.5.1"].location,0) actualRange:NULL]];
            CGFloat start=NSMaxX([ruler convertRect:ruler.bounds toView:nil])+tv.textContainerInset.width+tv.textContainer.lineFragmentPadding;
            CHECK(fabs(first.origin.x-start)<0.5 && fabs(sixth.origin.x-start)<0.5);
        }
        NSRange end=NSMakeRange(NSMaxRange([paste rangeOfString:pasteLine]),0);
        [tv scrollRangeToVisible:end];
        draw(w);
        NSRect last=[w convertRectFromScreen:[tv firstRectForCharacterRange:end actualRange:NULL]];
        CHECK(last.size.height>0 && NSMinX(last)<NSMaxX(w.contentView.bounds) && NSMinX(last)>ruler.ruleThickness);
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
