// Compile through perf-build.sh. Only synthetic windows in this process.
#import "App.m"
#import "Editor.m"
#import "Metadata.m"
#import <mach/mach.h>
#import <malloc/malloc.h>
#define REQUIRE(test) do { if (!(test)) { fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#test); exit(1); } } while (0)
static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1e6; }
static void spin(double seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (deadline.timeIntervalSinceNow>0) @autoreleasepool {
        NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:deadline inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
    }
}
static size_t liveBytes(void) {
    malloc_statistics_t stats;
    malloc_zone_statistics(NULL,&stats);
    return stats.size_in_use;
}
static void memory(const char *label,int i) {
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    REQUIRE(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    printf("%s,%d,%llu,%zu\n",label,i,vm.phys_footprint,liveBytes());
    if (vm.phys_footprint>384*1048576ULL || NSProcessInfo.processInfo.thermalState>=2) exit(77);
}
static double lightness(NSColor *color) {
    NSColor *rgb=[color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    REQUIRE(rgb!=nil);
    double Y=0, weights[]={.2126,.7152,.0722};
    double channels[]={rgb.redComponent,rgb.greenComponent,rgb.blueComponent};
    for (int i=0;i<3;i++) {
        double x=channels[i];
        Y+=weights[i]*(x<=0.04045 ? x/12.92 : pow((x+.055)/1.055,2.4));
    }
    return Y>pow(6./29,3) ? 116*cbrt(Y)-16 : Y*24389/27;
}
static void themes(CTEditor *ed) {
    [ed replaceSourceText:@"foo `a     b` end\n\n```\ncode\n```\n"];
    ed.markdownMode=YES;
    CTTextView *tv=(id)ed.textView;
    for (NSString *name in @[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]) {
        NSAppearance *theme=[NSAppearance appearanceNamed:name];
        tv.window.appearance=theme;
        [ed setEditorAppearance:theme];
        spin(.15);
        [theme performAsCurrentDrawingAppearance:^{
            NSColor *fill=CTCodeFill(tv.backgroundColor,tv.effectiveAppearance);
            double bg=lightness(tv.backgroundColor),fg=lightness(fill);
            printf("Lstar,%s,%.5f,%.5f\n",name.UTF8String,bg,fg);
            REQUIRE(fabs((fg-bg)-([name isEqual:NSAppearanceNameAqua]?-11:11))<.01);
            REQUIRE(tv.codeSpans.length==2*sizeof(CTSpan));
            NSBitmapImageRep *bitmap=[tv bitmapImageRepForCachingDisplayInRect:tv.bounds];
            [tv cacheDisplayInRect:tv.bounds toBitmapImageRep:bitmap];
            // Compare against a swatch rendered in the same color space as
            // the captured bitmap, including the bitmap's color conversion.
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
            [fill setFill];
            NSRectFill(NSMakeRect(0,0,6,6));
            [NSGraphicsContext restoreGraphicsState];
            double reference=lightness([bitmap colorAtX:1 y:bitmap.pixelsHigh-2]);
            printf("reference,%s,%.5f\n",bitmap.colorSpace.description.UTF8String,reference);
            const CTSpan *spans=tv.codeSpans.bytes;
            for (int i=0;i<2;i++) {
                REQUIRE(spans[i].style==(i?CT_STYLE_CODE_BLOCK:CT_STYLE_CODE));
                NSRect box=[tv firstRectForCharacterRange:NSMakeRange(spans[i].location+(i?0:3),0) actualRange:NULL];
                NSRect local=[tv convertRect:[tv.window convertRectFromScreen:box] fromView:nil];
                NSUInteger px=(i?NSMidX(tv.bounds):NSMinX(local))*bitmap.pixelsWide/NSWidth(tv.bounds);
                NSUInteger py=NSMidY(local)*bitmap.pixelsHigh/NSHeight(tv.bounds);
                REQUIRE(px<bitmap.pixelsWide && py<bitmap.pixelsHigh);
                double l=lightness([bitmap colorAtX:px y:py]);
                printf("bitmap,%d,%.5f\n",i,l);
                REQUIRE(fabs(l-reference)<1.0);
            }
        }];
    }
    [ed replaceSourceText:@"```\nhello\n"];
    [tv setSelectedRanges:@[[NSValue valueWithRange:NSMakeRange(tv.string.length,0)]] affinity:NSSelectionAffinityDownstream stillSelecting:NO];
    [tv moveDown:nil];
    REQUIRE([ed.sourceText isEqual:@"```\nhello\n```\n"]);
    REQUIRE(tv.selectedRange.location==tv.string.length);
    [ed.editorUndoManager undo];
    REQUIRE([ed.sourceText isEqual:@"```\nhello\n"]);
    ed.markdownMode=NO;
}
static void carets(CTEditor *ed) {
    [ed replaceSourceText:@"ab\ncd\nef\ngh\nij"];
    CTTextView *tv=(id)ed.textView;
    spin(.1);
    [tv installCarets:@[[NSValue valueWithRange:NSMakeRange(3,0)],[NSValue valueWithRange:NSMakeRange(9,0)]]];
    [tv moveRight:nil]; [tv moveDown:nil];
    REQUIRE(tv.activeRanges.count==2 && [tv.activeRanges.firstObject rangeValue].location==7);
    [tv moveUp:nil]; [tv moveLeft:nil];
    REQUIRE(tv.activeRanges.count==2 && [tv.activeRanges.lastObject rangeValue].location==9);
    NSPoint pt=[tv convertPoint:NSMakePoint(20,14) toView:nil];
    for (NSNumber *type in @[@(NSEventTypeLeftMouseUp),@(NSEventTypeLeftMouseDown)]) {
        NSEvent *evt=[NSEvent mouseEventWithType:type.integerValue location:pt modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:tv.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
        if (type.integerValue==NSEventTypeLeftMouseUp) [NSApp postEvent:evt atStart:YES];
        else [tv mouseDown:evt];
    }
    REQUIRE(tv.activeRanges.count==1 && [ed.sourceText isEqual:@"ab\ncd\nef\ngh\nij"]);
    NSMutableArray *ranges=[NSMutableArray array];
    NSString *s=[@"" stringByPaddingToLength:30000 withString:@"ab\n" startingAtIndex:0];
    [ed replaceSourceText:s];
    for (int i=0;i<20;i++) [ranges addObject:[NSValue valueWithRange:NSMakeRange(i*1500,0)]];
    [tv installCarets:ranges];
    double t=now();
    [tv insertText:@"я" replacementRange:NSMakeRange(NSNotFound,0)];
    printf("carets,20,%.4f\n",now()-t);
    REQUIRE(tv.activeRanges.count==20 && ed.sourceText.length==s.length+20);
    [tv cancelOperation:nil];
    REQUIRE(tv.activeRanges.count==1);
    [ed.editorUndoManager undo];
    REQUIRE([ed.sourceText isEqual:s]);
}
static void history(CTEditor *ed) {
    NSUndoManager *mgr=ed.editorUndoManager;
    mgr.groupsByEvent=NO;
    NSString *source=[@"" stringByPaddingToLength:65536 withString:@"abcde\n" startingAtIndex:0];
    for (int run=0;run<4;run++) {
        [ed replaceSourceText:source];
        if (run%2) {
            ed.scripts=@{NSStringFromRange(NSMakeRange(8,3)):@1};
            [ed restoreParagraphAlignments:@{@0:@(NSTextAlignmentCenter)}];
        }
        for (int i=0;i<200;i++) @autoreleasepool {
            [mgr beginUndoGrouping];
            [ed.textView insertText:@"z" replacementRange:NSMakeRange(0,0)];
            [mgr endUndoGrouping];
        }
        REQUIRE(ed.sourceText.length==source.length+200);
        size_t used=liveBytes();
        @autoreleasepool { [mgr removeAllActions]; }
        size_t after=liveBytes();
        printf("undo_bytes,%d,%ld,%.2f\n",run,(long)used-(long)after,((double)used-after)/200.);
    }
    mgr.groupsByEvent=YES;
}
static void panels(CTTextDocument *doc, CTApplicationDelegate *delegate) {
    [doc.editor replaceSourceText:@"one two\nthree"];
    NSArray *counts=CTCounts(doc.editor.sourceText);
    REQUIRE([counts isEqual:(@[@3,@12,@11])]);
    [doc showWordCount:nil]; spin(.25);
    NSWindow *sheet=doc.windowForSheet.attachedSheet;
    REQUIRE(sheet);
    [sheet cancelOperation:nil]; spin(.25);
    NSHashTable *panels=[NSHashTable weakObjectsHashTable];
    for (int i=1;i<=12;i++) @autoreleasepool {
        [delegate showSettings:nil]; spin(.06);
        REQUIRE(delegate.settingsWindow.visible);
        [delegate.settingsWindow close];
        [doc showMetadata:nil]; spin(.24);
        NSWindow *panel=doc.windowForSheet.attachedSheet;
        REQUIRE(panel && [[panel valueForKey:@"fields"] count]==20);
        [panels addObject:panel];
        [panel cancelOperation:nil]; spin(.25);
        REQUIRE(!doc.windowForSheet.attachedSheet);
        memory("panels",i);
    }
    spin(.5);
    printf("retained_panels,%lu\n",panels.allObjects.count);
    REQUIRE([doc.editor.sourceText isEqual:@"one two\nthree"]);
}
int main(void) {
    setbuf(stdout,NULL);
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        CTApplicationDelegate *delegate=[CTApplicationDelegate new];
        CTBuildMenu(delegate);
        CTTextDocument *doc=[[CTTextDocument alloc] initWithType:@"Plain Text" error:nil];
        [doc makeWindowControllers]; [doc showWindows]; spin(.2);
        themes(doc.editor);
        carets(doc.editor);
        spin(.1);
        history(doc.editor);
        panels(doc,delegate);
        [doc close];
        puts("PASS");
    }
}
