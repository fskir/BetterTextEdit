#import "App.m"
@interface NSTextView (RoadTest)
- (void)moveLines:(id)sender;
- (void)duplicateLine:(id)sender;
- (void)installCarets:(NSArray *)a;
- (NSArray *)activeRanges;
- (void)transformSelection:(id)item;
- (void)cleanWithMask:(NSUInteger)mask;
@end
#define CHECK(x) do { if (!(x)) { NSLog(@"failed at %d", __LINE__); exit(1); } } while (0)
static void verifyShortcuts(NSMenu *menu, NSMutableSet *keys) {
    for (NSMenuItem *i in menu.itemArray) {
        if (i.submenu) verifyShortcuts(i.submenu,keys);
        if (!i.keyEquivalent.length) continue;
        NSString *key=[NSString stringWithFormat:@"%lu:%@",i.keyEquivalentModifierMask,i.keyEquivalent];
        CHECK(![keys containsObject:key]);
        [keys addObject:key];
    }
}
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    CTEditor *ed = [[CTEditor alloc] initWithSourceText:@"a\nb"];
    (void)ed.view;
    id t = ed.textView;
    NSMenuItem *item = [NSMenuItem new];
    item.tag = 1;
    [t moveLines:item];
    CHECK([ed.sourceText isEqual:@"b\na"]);
    [t duplicateLine:nil];
    CHECK([ed.sourceText isEqual:@"b\na\na"]);
    [t setSelectedRange:NSMakeRange(0,3)];
    [t insertTab:nil];
    CHECK([ed.sourceText isEqual:@"\tb\n\ta\na"]);
    [t insertBacktab:nil];
    CHECK([ed.sourceText isEqual:@"b\na\na"] && [t selectedRange].length == 3);
    [ed replaceSourceText:@"  9. x"];
    [t setSelectedRange:NSMakeRange(6,0)];
    [t insertNewline:nil];
    CHECK([ed.sourceText hasSuffix:@"\n  10. "]);
    [t deleteBackward:nil];
    CHECK([ed.sourceText isEqual:@"  9. x\n"]);
    [ed replaceSourceText:@"ab\ncd"];
    NSTextView *tv = t;
    [t installCarets:@[[NSValue valueWithRange:NSMakeRange(0,0)], [NSValue valueWithRange:NSMakeRange(3,0)]]];
    [tv moveRight:nil];
    [tv insertText:@"!" replacementRange:NSMakeRange(NSNotFound,0)];
    CHECK([ed.sourceText isEqual:@"a!b\nc!d"]);
    [tv deleteBackward:nil];
    CHECK([ed.sourceText isEqual:@"ab\ncd"] && [[t activeRanges] count]==2);
    [tv cancelOperation:nil];
    CHECK([[t activeRanges] count]==1);
    tv.selectedRange=NSMakeRange(0,1);
    [ed changeScript:item];
    CHECK(ed.scripts.count==1 && [tv.textStorage attribute:NSBaselineOffsetAttributeName atIndex:0 effectiveRange:nil]);
    [ed changeScript:item];
    CHECK(!ed.scripts.count);
    [ed replaceSourceText:@"10\n2\n2\n"];
    item.tag=5; [t transformSelection:item];
    item.tag=8; [t transformSelection:item];
    CHECK([ed.sourceText isEqual:@"2\n10\n"]);
    [ed replaceSourceText:@"тЕСТ. еЩЁ"];
    item.tag=2; [t transformSelection:item];
    CHECK([ed.sourceText isEqual:@"Тест. Ещё"]);
    [ed replaceSourceText:@"a  b  \n\n\n\nc\u200B"];
    [t cleanWithMask:31];
    CHECK([ed.sourceText isEqual:@"a b\n\nc"]);
    [ed.editorUndoManager undo];
    CHECK([ed.sourceText isEqual:@"a  b  \n\n\n\nc\u200B"]);
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"LineNumbers"];
    [ed updateNumbers];
    CHECK(tv.enclosingScrollView.rulersVisible);
    [NSUserDefaults.standardUserDefaults removeObjectForKey:@"LineNumbers"];
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    [defaults setBool:YES forKey:CTDisableLineWrapKey];
    [ed updateLineWrapping];
    [defaults setBool:YES forKey:@"DisableHorizontalFollow"];
    CGFloat originalX=tv.enclosingScrollView.contentView.bounds.origin.x;
    [tv insertText:[@"x" stringByPaddingToLength:300 withString:@"x" startingAtIndex:0] replacementRange:NSMakeRange(NSNotFound,0)];
    CHECK(tv.isHorizontallyResizable && tv.enclosingScrollView.contentView.bounds.origin.x==originalX);
    [defaults removeObjectForKey:@"DisableHorizontalFollow"];
    [defaults removeObjectForKey:CTDisableLineWrapKey];
    CTTextDocument *doc=[[CTTextDocument alloc] initWithType:@"Plain Text" error:NULL];
    doc.editor=ed;
    doc.displayName=@"Original";
    doc.metadata=@{@"author":@"Alice"};
    CTTextDocument *duplicate=[doc duplicateDraft];
    NSString *expectedName=[NSString stringWithFormat:@"Original (%@)",CTLocalized(@"Duplicate copy")];
    CHECK(!duplicate.fileURL && [duplicate.draftName isEqual:expectedName] && [duplicate.metadata isEqual:doc.metadata]);
    CHECK([[duplicate dataOfType:@"Plain Text" error:NULL] isEqual:ed.sourceData]);
    CTDocumentWindow *window=[[CTDocumentWindow alloc] initWithContentRect:NSMakeRect(0,0,500,300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    [window togglePin:nil];
    CHECK(window.pinned);
    [window togglePin:nil];
    CHECK(!window.pinned);
    [defaults setBool:YES forKey:@"AutomaticName"];
    [ed replaceSourceText:@"My:Title/\nsecond"];
    [doc updateAutomaticName];
    CHECK([doc.automaticName isEqual:@"My-Title-"]);
    doc.draftName=@"Manual";
    doc.displayName=doc.draftName;
    [doc updateAutomaticName];
    CHECK([doc.displayName isEqual:@"Manual"]);
    [defaults removeObjectForKey:@"AutomaticName"];
    NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    CHECK([ed.sourceData writeToURL:url atomically:YES]);
    doc.fileURL=url;
    [defaults setBool:YES forKey:@"RememberPosition"];
    tv.selectedRange=NSMakeRange(3,0);
    [doc savePosition:nil];
    tv.selectedRange=NSMakeRange(0,0);
    [ed restoreReadingPosition:CTReadPosition(doc,url,ed.sourceText)];
    CHECK(tv.selectedRange.location==3 && !CTReadPosition(doc,url,@"external change"));
    [defaults removeObjectForKey:@"RememberPosition"];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    CTApplicationDelegate *delegate=[CTApplicationDelegate new];
    CTBuildMenu(delegate);
    verifyShortcuts(NSApp.mainMenu,[NSMutableSet set]);
    NSMenu *edit=[NSApp.mainMenu itemWithTitle:CTLocalized(@"Edit")].submenu;
    CHECK([edit indexOfItemWithTitle:CTLocalized(@"Duplicate Line")]==[edit indexOfItemWithTitle:CTLocalized(@"Copy")]+1);
    CHECK([edit indexOfItemWithTitle:CTLocalized(@"Go to Line…")]==[edit indexOfItemWithTitle:CTLocalized(@"Find")]+1);
    CTDocumentWindow *other=[[CTDocumentWindow alloc] initWithContentRect:window.frame styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    [window addTabbedWindow:other ordered:NSWindowAbove];
    [other togglePin:nil];
    CHECK(other.tabGroup.windows.count==2 && other.tabGroup.windows.firstObject==other);
    [ed replaceSourceText:@"alpha\r\nbeta"];
    [t duplicateLine:nil];
    CHECK([ed.sourceText isEqual:@"alpha\r\nalpha\r\nbeta"]);
    tv.selectedRange=NSMakeRange(0,2);
    item.tag=-1;
    [ed changeScript:item];
    CHECK([doc writeToURL:url ofType:@"Plain Text" error:NULL]);
    CHECK([CTReadScripts(doc,url,ed.sourceText) isEqual:ed.scripts]);
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
// next
 }
}
