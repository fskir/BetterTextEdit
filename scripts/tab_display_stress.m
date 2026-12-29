#import "App.m"
#import "Editor.m"

static int cycle;
#define CHECK(x) do { if (!(x)) { NSLog(@"cycle %d failed at %d: %s",cycle,__LINE__,#x); exit(1); } } while(0)
@interface CTStressDrop : NSObject
@property NSPoint draggingLocation;
@property(strong) NSPasteboard *draggingPasteboard;
@end
@implementation CTStressDrop
@end

static void settle(double seconds) {
    NSDate *end=[NSDate dateWithTimeIntervalSinceNow:seconds];
    do {
        NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:end inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
    } while (end.timeIntervalSinceNow>0);
}

// Count independently hittable native controls, not just model objects.
static NSArray *buttons(NSWindow *w) {
    NSView *strip=w.titlebarAccessoryViewControllers.firstObject.view;
    NSRect bar=[strip convertRect:strip.bounds toView:nil];
    NSMutableArray *hits=[NSMutableArray array];
    for (CGFloat x=NSMinX(bar);x<NSMaxX(bar);x+=5) {
        NSView *hit=[w.contentView.superview hitTest:NSMakePoint(x,NSMidY(bar))];
        if ([hit.accessibilitySubrole isEqual:NSAccessibilityTabButtonSubrole] && ![hits containsObject:hit])
            [hits addObject:hit];
    }
    return hits;
}

int main(void) {
 @autoreleasepool {
    CTFileController *dc=[CTFileController new];
    [NSApplication sharedApplication];
    [NSApp finishLaunching];
    __attribute__((objc_precise_lifetime)) CTApplicationDelegate *delegate=[CTApplicationDelegate new]; NSApp.delegate=delegate;
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:CTTabDragSpaceKey];
    [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"RestoreSession"];
    NSURL *file=[NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"result.json"]];
    NSData *data=getenv("STRESS_JSON") ? [NSData dataWithContentsOfFile:@(getenv("STRESS_JSON"))] : [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK(data.length && [data writeToURL:file options:NSDataWritingWithoutOverwriting error:nil]);
    NSString *expected=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    CTStressDrop *drop=[CTStressDrop new];
    drop.draggingPasteboard=[NSPasteboard pasteboardWithUniqueName];
    CHECK([drop.draggingPasteboard writeObjects:@[file]]);
    // Keep a real key window for the never-key cases. With no other window,
    // AppKit may promote the receiver when the probe finishes launching.
    NSWindow *focus=[[NSWindow alloc] initWithContentRect:NSMakeRect(90,90,180,90)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    focus.tabbingMode=NSWindowTabbingModeDisallowed;
    focus.title=@"Tab stress control";
    for (int mode=0;mode<4;mode++) @autoreleasepool {
        if (mode<2) { [focus makeKeyAndOrderFront:nil]; settle(.15); }
        else [focus orderOut:nil];
        CTTextDocument *draft=(id)[dc openUntitledDocumentAndDisplay:NO error:nil];
        [draft makeWindowControllers];
        CTDocumentWindow *first=(id)draft.windowForSheet;
        BOOL dirty=mode%2;
        if (dirty) {
            [draft.editor.textView insertText:@"keep draft" replacementRange:NSMakeRange(0,0)];
            draft.editor.textView.selectedRange=NSMakeRange(2,3);
        }
        if (mode<2) [first orderFrontRegardless]; else [draft showWindows];
        settle(.2);
        if (mode<2) CHECK(!first.keyWindow);
        else CHECK(first.tabGroup.selectedWindow==first);
        NSLog(@"mode %d active=%d key=%d dirty=%d",mode,NSApp.active,first.keyWindow,dirty);
        for (int i=0;i<15;i++,cycle++) @autoreleasepool {
            NSRect frame=first.frame;
            frame.size.width=i%2?480:900;
            [first setFrame:frame display:YES];
            settle(.05);
            NSView *strip=first.titlebarAccessoryViewControllers.firstObject.view;
            NSRect bar=[strip convertRect:strip.bounds toView:nil];
            drop.draggingLocation=NSMakePoint(i%3?NSMidX(bar):NSMaxX(bar)-20,NSMidY(bar));
            CHECK([first performDragOperation:(id)drop]);
            settle(.25);
            if (![dc documentForURL:file].windowForSheet) settle(1);
            CTTextDocument *json=(id)[dc documentForURL:file];
            NSWindow *second=json.windowForSheet;
            CHECK(json && [json.editor.sourceText isEqual:expected]);
            CHECK(dc.documents.count==2 && first.tabGroup.windows.count==2);
            CHECK(first.tabGroup.windows.firstObject==first && first.tabGroup.selectedWindow==second);
            CHECK(second.visible && second.tabGroup.isTabBarVisible);
            NSArray *tabs=buttons(second);
            CHECK(tabs.count==2 && [[tabs.lastObject accessibilityValue] boolValue]);
            if (i%2) {
                CHECK([tabs.firstObject accessibilityPerformPress]);
                settle(.08);
                CHECK(first.visible && first.tabGroup.selectedWindow==first);
                CHECK([buttons(first).lastObject accessibilityPerformPress]);
                settle(.08);
                CHECK(second.visible && first.tabGroup.selectedWindow==second);
            }
            [second performClose:nil];
            settle(.2);
            CHECK(dc.documents.count==1 && dc.documents.firstObject==draft);
            CHECK(first.visible && first.tabGroup.windows.count==1 && buttons(first).count==1);
            CHECK(first.windowController.document==draft && [draft.editor.sourceText isEqual:dirty?@"keep draft":@""]);
            if (dirty) {
                CHECK(draft.isDocumentEdited && draft.editor.editorUndoManager.canUndo);
                CHECK(NSEqualRanges(draft.editor.textView.selectedRange,NSMakeRange(2,3)));
            }
        }
        if (dirty) {
            [draft.editor.editorUndoManager undo];
            CHECK(!draft.editor.sourceText.length);
        }
        [draft close];
        settle(.1);
        NSLog(@"mode %d passed, cycles %d",mode,cycle);
    }
    [drop.draggingPasteboard releaseGlobally];
    CHECK([[NSData dataWithContentsOfURL:file] isEqual:data]);
    CHECK([NSFileManager.defaultManager removeItemAtURL:file error:nil]);
 }
}
