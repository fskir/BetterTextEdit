// Process-local event and document checks. Never send input to another app.
#import "App.m"
#import "Editor.m"
#import <objc/runtime.h>
static NSUInteger checks,quitCount;
#define VERIFY(...) do { checks++; if (!(__VA_ARGS__)) { fprintf(stderr,"FAIL %d %s\n",__LINE__,#__VA_ARGS__); exit(1); } } while (0)
static void pump(NSTimeInterval seconds) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:seconds];
    do @autoreleasepool {
        NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:deadline inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
    } while (deadline.timeIntervalSinceNow>0);
}
static BOOL until(BOOL (^condition)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:3];
    while (!condition() && deadline.timeIntervalSinceNow>0) pump(.02);
    return condition();
}
static void press(NSWindow *w,NSString *chars,unsigned short keyCode,NSEventModifierFlags modifiers) {
    VERIFY(w && [NSApp.windows containsObject:w]);
    NSEvent *event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:modifiers
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil
        characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:keyCode];
    [NSApp postEvent:event atStart:YES];pump(.08);
}
static NSEvent *click(NSWindow *w,NSPoint point,NSUInteger count,NSEventModifierFlags flags) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:flags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:1 clickCount:count pressure:1];
}
static CTTextDocument *document(NSString *text, BOOL md) {
    CTTextDocument *d=[[CTTextDocument alloc]initWithType:md?@"Markdown":@"public.plain-text" error:nil];
    VERIFY(d);
    [NSDocumentController.sharedDocumentController addDocument:d];
    [d makeWindowControllers];
    [d.editor replaceSourceText:text];
    [d showWindows];
    if (!NSApp.active) [NSApp activateIgnoringOtherApps:YES];
    [d.windowForSheet makeKeyAndOrderFront:nil];
    return d;
}
@interface CTInteractionDelegate : CTApplicationDelegate
@end
@implementation CTInteractionDelegate
- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)app { return NO; }
// Observe the real close decision without ending the test process.
- (void)document:(NSDocument *)document shouldQuit:(BOOL)shouldQuit contextInfo:(void *)context {
    if (shouldQuit) { [document close]; quitCount++; }
}
@end

static void closing(CTInteractionDelegate *delegate) {
    NSDocumentController *dc=NSDocumentController.sharedDocumentController;
    VERIFY(!dc.documents.count);
    CTTextDocument *empty=document(@"",NO);
    NSWindow *w=empty.windowForSheet;
    VERIFY(until(^BOOL{return w.isKeyWindow;}));
    press(w,@"w",13,NSEventModifierFlagCommand);
    VERIFY(until(^BOOL{return !dc.documents.count && quitCount==1;}));
    puts("PASS last empty Command-W immediately requests quit");
    for (int i=0;i<2;i++) @autoreleasepool {
        CTTextDocument *d=document(@"",NO);
        CTDocumentWindow *window=(id)d.windowForSheet;
        VERIFY(until(^BOOL{return window.isKeyWindow;}));
        [d.editor.textView insertText:@"do not revive" replacementRange:NSMakeRange(0,0)];
        pump(.04);
        VERIFY(d.isDocumentEdited);
        [window togglePin:nil];
        press(window,@"w",13,NSEventModifierFlagCommand);
        VERIFY(dc.documents.count==1 && !window.attachedSheet);
        [window togglePin:nil];
        press(window,@"w",13,NSEventModifierFlagCommand);
        VERIFY(until(^BOOL{return window.attachedSheet.keyWindow;}));
        NSWindow *sheet=window.attachedSheet;
        VERIFY(sheet && window.sheets.count==1);
        press(sheet,@"\e",53,0);
        VERIFY(until(^BOOL{return !window.attachedSheet;}));
        VERIFY([d.editor.sourceText isEqual:@"do not revive"] && d.isDocumentEdited && dc.documents.count==1);
        press(window,@"w",13,NSEventModifierFlagCommand);
        VERIFY(until(^BOOL{return window.attachedSheet.keyWindow;}));
        press(window.attachedSheet,i?@" ":@"\r",i?49:36,0);
        VERIFY(until(^BOOL{return dc.documents.count==0;}));
        VERIFY(CTClosedTabs.count==0 && quitCount==i+2);
    }
    puts("PASS pin guard, single sheet, Esc cancel, Return and Space discard, no reopen");
    CTTextDocument *first=document(@"one",NO),*second=document(@"two",NO);
    CTDocumentWindow *w2=(id)second.windowForSheet;
    VERIFY(until(^BOOL{return w2.keyWindow && w2.tabGroup.windows.count==2;}));
    press(w2,@"w",13,NSEventModifierFlagCommand);
    VERIFY(until(^BOOL{return dc.documents.count==1;}));
    VERIFY(quitCount==3 && [dc.documents.firstObject isEqual:first]);
    [delegate reopenTab:nil];
    VERIFY(until(^BOOL{return dc.documents.count==2;}));
    second=(id)dc.documents.lastObject;
    VERIFY([second.editor.sourceText isEqual:@"two"] && second.isDocumentEdited);
    [second close];[first close];
    puts("PASS multi-tab Command-W, reopen, dirty state");
}

static void interceptedActions(void) {
    // Replace these methods only inside the synthetic process. Even a failed
    // link test cannot open a browser, reveal real files or change the clipboard.
    NSPasteboard *pasteboard=[NSPasteboard pasteboardWithUniqueName];
    Method board=class_getClassMethod(NSPasteboard.class,@selector(generalPasteboard));
    IMP oldBoard=method_setImplementation(board,imp_implementationWithBlock(^NSPasteboard *(id obj){return pasteboard;}));
    __block NSURL *opened=nil,*revealed=nil;
    Method open=class_getInstanceMethod(NSWorkspace.sharedWorkspace.class,@selector(openURL:));
    IMP oldOpen=method_setImplementation(open,imp_implementationWithBlock(^BOOL(id obj,NSURL *url){opened=url;return YES;}));
    Method show=class_getInstanceMethod(NSWorkspace.sharedWorkspace.class,@selector(activateFileViewerSelectingURLs:));
    IMP oldShow=method_setImplementation(show,imp_implementationWithBlock(^(id obj,NSArray *urls){revealed=urls.firstObject;}));
    VERIFY(NSPasteboard.generalPasteboard==pasteboard);
    CTTextDocument *d=document(@"prefix [Site](https://example.invalid/path)\n\n~~~text\nabc\n~~~\n",YES);
    CTDocumentWindow *w=(id)d.windowForSheet;
    VERIFY(until(^BOOL{return w.keyWindow;}));
    CTTextView *tv=(id)d.editor.textView;
    [w displayIfNeeded];
    NSUInteger pos=[tv.string rangeOfString:@"Site"].location;
    NSRect rect=[tv editorRect:NSMakeRange(pos,1)];
    NSPoint pt=[tv convertPoint:NSMakePoint(NSMinX(rect)+1,NSMidY(rect)) toView:nil];
    [tv mouseDown:click(w,pt,1,NSEventModifierFlagCommand)];
    VERIFY([opened.host isEqual:@"example.invalid"] && tv.activeRanges.count==1);
    rect=[tv editorRect:NSMakeRange(3,1)];
    pt=[tv convertPoint:NSMakePoint(NSMinX(rect)+1,NSMidY(rect)) toView:nil];
    [tv mouseDown:click(w,pt,1,NSEventModifierFlagCommand)];
    VERIFY(tv.activeRanges.count==2);
    [tv cancelOperation:nil];VERIFY(tv.activeRanges.count==1);
    NSButton *button=[NSButton new];button.tag=[tv.string rangeOfString:@"abc"].location;
    [tv copyBlock:button];VERIFY([[pasteboard stringForType:NSPasteboardTypeString] isEqual:@"abc\n"]);
    [d.editor replaceSourceText:@"abcd\nefgh"];d.editor.markdownMode=NO;
    [tv installCarets:@[[NSValue valueWithRange:NSMakeRange(0,2)],[NSValue valueWithRange:NSMakeRange(5,2)]]];
    [tv copy:nil];VERIFY([[pasteboard stringForType:NSPasteboardTypeString] isEqual:@"abef"]);
    [pasteboard clearContents];[pasteboard setString:@"漢\n" forType:NSPasteboardTypeString];
    [tv paste:nil];VERIFY([d.editor.sourceText isEqual:@"漢\ncd\n漢\ngh"]);
    [d.editor.editorUndoManager undo];VERIFY([d.editor.sourceText isEqual:@"abcd\nefgh"]);
    [d.editor replaceSourceText:@"start "];tv.selectedRange=NSMakeRange(6,0);
    NSAttributedString *bold=[[NSAttributedString alloc] initWithString:@"B" attributes:@{NSFontAttributeName:[NSFont boldSystemFontOfSize:14]}];
    [pasteboard clearContents];[pasteboard setData:[bold RTFFromRange:NSMakeRange(0,1) documentAttributes:@{}] forType:NSPasteboardTypeRTF];
    [d.editor pasteStyled:nil];VERIFY([d.editor.sourceText isEqual:@"start **B**"]);
    [d close];
    NSURL *dir=[[NSURL fileURLWithPath:NSHomeDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    VERIFY([NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:nil]);
    NSURL *url=[dir URLByAppendingPathComponent:@"Notes.18.11.2026.txt"];
    VERIFY([@"user-independent" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    d=[[CTTextDocument alloc]initWithContentsOfURL:url ofType:@"public.plain-text" error:nil];
    [NSDocumentController.sharedDocumentController addDocument:d];[d makeWindowControllers];[d showWindows];
    w=(id)d.windowForSheet;
    [w copyTabPath:nil];VERIFY([[pasteboard stringForType:NSPasteboardTypeString] isEqual:url.path]);
    [w revealTab:nil];VERIFY([revealed isEqual:url]);
    [w toggleDocumentFormat:nil];
    VERIFY([d.fileURL.lastPathComponent isEqual:@"Notes.18.11.2026.md"] && d.editor.markdownMode);
    [w toggleDocumentFormat:nil];
    VERIFY([d.fileURL isEqual:url] && !d.editor.markdownMode);
    VERIFY([[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] isEqual:@"user-independent"]);
    [d close];[NSFileManager.defaultManager removeItemAtURL:url error:nil];
    method_setImplementation(show,oldShow);method_setImplementation(open,oldOpen);method_setImplementation(board,oldBoard);
    [pasteboard releaseGlobally];
    puts("PASS Cmd-click link versus extra caret, private clipboard, styled paste, copy path, Finder dispatch, extension");
}
static void renameAndEdit(CTInteractionDelegate *delegate) {
    NSUserDefaults *ud=NSUserDefaults.standardUserDefaults;
    [ud setBool:YES forKey:@"AutomaticName"];
    CTTextDocument *doc=document(@"",NO);
    CTDocumentWindow *w=(id)doc.windowForSheet;
    VERIFY(until(^BOOL{return w.keyWindow;}));
    CTTextView *tv=(id)doc.editor.textView;
    [tv insertText:@"One:two/three\nbody" replacementRange:NSMakeRange(0,0)];
    VERIFY([doc.automaticName isEqual:@"One-two-three"]);
    [w.contentView.superview layoutSubtreeIfNeeded];
    [w displayIfNeeded];
    NSView *strip=w.titlebarAccessoryViewControllers.firstObject.view;
    NSRect box=[strip convertRect:strip.bounds toView:nil];
    NSPoint location=NSMakePoint(NSMinX(box)+55,NSHeight(w.frame)-20);
    NSView *hit=[w.contentView.superview hitTest:location];
    VERIFY([hit.accessibilitySubrole isEqual:NSAccessibilityTabButtonSubrole]);
    [w sendEvent:click(w,location,2,0)];
    VERIFY(until(^BOOL{return w.nameField.currentEditor!=nil;}));
    [w.nameField.currentEditor setString:@"Note 22.11.2026"];
    press(w,@"\r",36,0);
    VERIFY(until(^BOOL{return w.nameField==nil;}));
    VERIFY([doc.displayName isEqual:@"Note 22.11.2026"] && !doc.fileURL);
    [w makeFirstResponder:tv];
    [doc.editor replaceSourceText:@"test"];tv.selectedRange=NSMakeRange(4,0);
    press(w,@"\r",36,NSEventModifierFlagShift);VERIFY([doc.editor.sourceText isEqual:@"test\u2028"]);
    press(w,@"\r",36,0);VERIFY([doc.editor.sourceText isEqual:@"test\u2028\n"]);
    [doc duplicateTab:nil];
    CTTextDocument *duplicate=(id)NSDocumentController.sharedDocumentController.documents.lastObject;
    VERIFY(duplicate!=doc && !duplicate.fileURL && duplicate.isDocumentEdited && [doc.editor.sourceText isEqual:duplicate.editor.sourceText]);
    [duplicate close];[doc close];
    puts("PASS automatic title, double click, date in name, Shift-Return, Return, Duplicate");
}
static void statusNavigation(void) {
    NSString *text=@"a\r\n👩🏽‍💻e\u0301!\r\n\n";
    NSUInteger last=[text rangeOfString:@"!"].location;
    VERIFY(CTColumnOffset(text,3,1)==3);
    VERIFY(CTColumnOffset(text,3,2)==last-2);
    VERIFY(CTColumnOffset(text,3,3)==last);
    VERIFY(CTColumnOffset(text,3,4)==last+1);
    VERIFY(CTColumnOffset(text,3,5)==NSNotFound);
    VERIFY(CTColumnOffset(text,3,0)==NSNotFound);
    VERIFY(CTColumnOffset(text,text.length-1,2)==NSNotFound);
    VERIFY(CTColumnOffset(text,text.length,1)==text.length);
    VERIFY(CTColumnOffset(@"",0,1)==0);
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"StatusBar"];
    CTTextDocument *doc=document(text,NO);
    NSTextView *tv=doc.editor.textView;
    tv.selectedRange=NSMakeRange(3,0);
    NSScrollView *status=[doc.editor valueForKey:@"status"];
    VERIFY(until(^BOOL{return status.documentView.subviews.count==7;}));
    NSArray<NSButton *> *buttons=status.documentView.subviews;
    for (NSInteger tag=1;tag>=0;tag--) {
        VERIFY([buttons[tag].toolTip isEqual:CTLocalized(tag ? @"Go to Column" : @"Go to Line")]);
        NSTimer *timer=[NSTimer timerWithTimeInterval:.15 repeats:NO block:^(NSTimer *timer) {
            NSWindow *modal=NSApp.modalWindow;
            VERIFY(modal && [modal.firstResponder isKindOfClass:NSTextView.class]);
            NSTextView *field=(id)modal.firstResponder;
            [field insertText:tag ? @"3" : @"1" replacementRange:NSMakeRange(0,field.string.length)];
            [modal.defaultButtonCell performClick:nil];
        }];
        [NSRunLoop.currentRunLoop addTimer:timer forMode:NSModalPanelRunLoopMode];
        [buttons[tag] performClick:nil];
        VERIFY(tv.selectedRange.location==(tag ? last : 0));
    }
    for (NSInteger tag=2;tag<=3;tag++) {
        [buttons[tag] performClick:nil];
        NSWindow *panel=tv.window.attachedSheet;
        VERIFY([[panel valueForKey:@"values"] count]==(tag==3 ? 9 : 3));
        [tv.window endSheet:panel];
        VERIFY(until(^BOOL{return !tv.window.attachedSheet;}));
    }
    [doc close];
    puts("PASS status line, Unicode column, word count and detailed statistics");
}
// Exercise AppKit's real argv delivery, including a repeated path.
static NSUInteger presentations;
@interface CTTextDocument (LaunchProbe)
- (void)probeShowWindows;
@end
@implementation CTTextDocument (LaunchProbe)
- (void)probeShowWindows {
    presentations++;
    [self probeShowWindows];
}
@end

static void verifyLaunch(void) {
    NSDocumentController *dc=NSDocumentController.sharedDocumentController;
    BOOL ready=until(^BOOL{return dc.documents.count==10 && dc.documents.firstObject.windowForSheet.tabGroup.windows.count==10;});
    printf("argv documents=%lu grouped=%lu presentations=%lu\n",dc.documents.count,
        dc.documents.firstObject.windowForSheet.tabGroup.windows.count,presentations);
    VERIFY(ready);
    VERIFY(presentations==1);
    NSArray *docs=[dc.documents copy];
    NSUInteger loaded=0;
    for (CTTextDocument *d in docs) loaded+=d.editor.editorViewLoaded;
    VERIFY(loaded==1);
    for (CTTextDocument *d in docs) {
        CTDocumentWindow *w=(id)d.windowForSheet;
        w.tabGroup.selectedWindow=w;
        [w restoreEditorIfSelected];
        VERIFY([d.editor.textView.string isEqual:d.fileURL.lastPathComponent]);
        VERIFY(!d.isDocumentEdited);
    }
    VERIFY(until(^BOOL{
        NSUInteger count=0;
        for (CTTextDocument *d in docs) count+=d.editor.editorViewLoaded;
        return count==1;
    }));
    for (CTTextDocument *d in docs) [d close];
    printf("PASS batch argv, duplicate path, one presentation, ten tabs and inactive release (%lu checks)\n",checks);
    exit(0);
}

int main(void) {
    @autoreleasepool {
        setbuf(stdout,NULL);
        VERIFY([NSBundle.mainBundle.bundleIdentifier isEqual:@"local.bte.audit192.interaction"]);
        VERIFY([NSHomeDirectory() isEqual:NSProcessInfo.processInfo.environment[@"CFFIXED_USER_HOME"]]);
        if (getenv("CT_TEST_BATCH_LAUNCH")) {
            method_exchangeImplementations(class_getInstanceMethod(CTTextDocument.class,@selector(showWindows)),
                                           class_getInstanceMethod(CTTextDocument.class,@selector(probeShowWindows)));
            [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification
                object:nil queue:nil usingBlock:^(NSNotification *note) {
                    [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:NO block:^(NSTimer *timer){ verifyLaunch(); }];
                }];
            return ct_app_run();
        }
        CTApplication *app=CTApplication.sharedApplication;
        CTInteractionDelegate *delegate=[CTInteractionDelegate new];app.delegate=delegate;CTBuildMenu(delegate);
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app finishLaunching];[app activateIgnoringOtherApps:YES];pump(.25);
        closing(delegate);
        interceptedActions();
        renameAndEdit(delegate);
        statusNavigation();
        CTTextDocument *sample=document(@"aa bb aa",NO);
        NSTextView *tv=sample.editor.textView;
        tv.selectedRange=NSMakeRange(0,5);
        NSMenuItem *find=[NSMenuItem new];
        find.tag=NSTextFinderActionShowFindInterface;
        [sample advancedFind:find];
        CTSearchBar *bar=(id)tv.enclosingScrollView.findBarView;
        bar.query.stringValue=@"aa";
        VERIFY([bar matches].count==1);
        [bar next:nil];
        VERIFY(NSEqualRanges(bar.scope,NSMakeRange(0,5)));
        [tv.window makeFirstResponder:tv];
        tv.selectedRange=NSMakeRange(6,0);
        press(tv.window,@"\uF703",124,NSEventModifierFlagShift|NSEventModifierFlagFunction);
        press(tv.window,@"\uF703",124,NSEventModifierFlagShift|NSEventModifierFlagFunction);
        VERIFY(NSEqualRanges(bar.scope,NSMakeRange(6,2)));
        VERIFY([bar matches].count==1);
        [bar done:nil];
        [sample close];
        dispatch_sync(CTHistoryQueue(), ^{});
        printf("PASS %lu interaction checks\n",checks);
    }
}
