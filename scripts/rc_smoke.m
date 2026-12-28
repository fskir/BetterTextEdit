#import "App.m"
#define VERIFY(x) do { if (!(x)) { NSLog(@"FAIL %d: %s",__LINE__,#x); exit(1); } } while (0)
@interface NSTextView (RCCommands)
- (void)moveLines:(NSMenuItem *)item;
- (void)transformSelection:(NSMenuItem *)item;
- (void)cleanWithMask:(NSUInteger)mask;
- (void)duplicateLine:(id)sender;
- (void)installCarets:(NSArray *)values;
- (NSArray *)activeRanges;
@end

static void checkMarkdown(void) {
    NSString *source=@"**hello** 😀 [мир](https://Example.org)\n# title";
    CTEditor *ed=[[CTEditor alloc] initWithSourceText:source];
    ed.markdownMode=YES;
    NSTextView *tv=ed.textView;
    NSMenuItem *item=[NSMenuItem new];
    item.tag=0;
    [tv transformSelection:item];
    VERIFY([ed.sourceText isEqual:@"**HELLO** 😀 [МИР](https://Example.org)\n# TITLE"]);
    [ed.editorUndoManager undo];
    VERIFY([ed.sourceText isEqual:source]);
    tv.selectedRange=NSMakeRange(1,0);
    item.tag=1;
    [tv moveLines:item];
    VERIFY([ed.sourceText isEqual:@"# title\n**hello** 😀 [мир](https://Example.org)"]);
    [tv duplicateLine:nil];
    VERIFY([ed.sourceText hasSuffix:@"(https://Example.org)\n**hello** 😀 [мир](https://Example.org)"]);
    [ed replaceSourceText:@"a **тест  слова**  b"];
    [tv cleanWithMask:31];
    VERIFY([ed.sourceText isEqual:@"a **тест слова** b"]);
    [ed replaceSourceText:@"**тест  слова**"];
    [tv cleanWithMask:4];
    VERIFY([ed.sourceText isEqual:@"**тест слова**"]);
    [ed replaceSourceText:@"\x60\x60\x60\n- text\n\x60\x60\x60\n"];
    tv.selectedRange=NSMakeRange(6,0);
    [tv insertNewline:nil];
    VERIFY(![ed.sourceText containsString:@"text\n- "]);
    [ed replaceSourceText:@"ab\ncd"];
    [tv installCarets:@[[NSValue valueWithRange:NSMakeRange(0,0)], [NSValue valueWithRange:NSMakeRange(3,0)]]];
    VERIFY([ed releaseEditorView]);
    [ed restoreEditorView];
    VERIFY(ed.textView.activeRanges.count==2);
    [ed.textView insertText:@"😀" replacementRange:NSMakeRange(NSNotFound,0)];
    VERIFY([ed.sourceText isEqual:@"😀ab\n😀cd"]);
    puts("PASS Markdown transforms, lines, lists, caret restoration");
}
static void checkAttributes(void) {
    NSString *text=@"абв\nстрока 😀";
    NSData *utf8=[text dataUsingEncoding:NSUTF8StringEncoding];
    NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    VERIFY([utf8 writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]);
    NSString *type=@"Plain Text";
    CTTextDocument *doc=[[CTTextDocument alloc] initWithContentsOfURL:url ofType:type error:nil];
    [doc makeWindowControllers];
    CTEditor *ed=doc.editor;
    ed.scripts=@{NSStringFromRange(NSMakeRange(1,1)):@1};
    [ed restoreParagraphAlignments:@{@4:@(NSTextAlignmentRight)}];
    doc.metadata=@{@"Title":@"Образец"};
    VERIFY([doc writeSafelyToURL:url ofType:type forSaveOperation:NSSaveOperation error:nil]);
    VERIFY([CTReadScripts(doc,url,text) isEqual:ed.scripts]);
    VERIFY([CTReadAlignments(doc,url,text) isEqual:ed.paragraphAlignments]);
    VERIFY([CTReadMetadata(url) isEqual:doc.metadata]);
    VERIFY([CTReadScripts(doc,url,@"изменено") count]==0);
    [ed.textView transformSelection:[NSMenuItem new]];
    VERIFY(ed.scripts.count && ed.paragraphAlignments.count);
    [ed.editorUndoManager undo];
    VERIFY([ed.sourceText isEqual:text]);
    [ed.editorUndoManager removeAllActions];
    [ed.textView insertText:@"нет" replacementRange:NSMakeRange(0,text.length)];
    [ed.editorUndoManager undo];
    VERIFY([ed.sourceText isEqual:text] && ed.scripts.count && ed.paragraphAlignments.count);
    [ed.editorUndoManager redo];
    VERIFY([ed.sourceText isEqual:@"нет"] && !ed.scripts.count && !ed.paragraphAlignments.count);
    [ed.editorUndoManager undo];
    ed.scripts=@{};
    [ed restoreParagraphAlignments:@{}];
    doc.metadata=@{};
    VERIFY([doc writeSafelyToURL:url ofType:type forSaveOperation:NSSaveOperation error:nil]);
    VERIFY(!CTReadScripts(doc,url,text).count && !CTReadAlignments(doc,url,text).count && !CTReadMetadata(url).count);
    VERIFY([utf8 isEqual:[NSData dataWithContentsOfURL:url]]);
    CTDocumentWindow *window=(CTDocumentWindow *)doc.windowControllers.firstObject.window;
    NSURL *target=[url URLByAppendingPathExtension:@"md"];
    window.nameField=[NSTextField textFieldWithString:target.lastPathComponent];
    [window controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification object:window.nameField]];
    VERIFY([doc.fileURL.lastPathComponent isEqual:target.lastPathComponent]);
    VERIFY([utf8 isEqual:[NSData dataWithContentsOfURL:target]]);
    VERIFY(![NSFileManager.defaultManager fileExistsAtPath:url.path]);
    [doc close];
    VERIFY([NSFileManager.defaultManager removeItemAtURL:target error:nil]);
    puts("PASS xattr atomic replacement and undo/redo");
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        CTApplicationDelegate *delegate=[CTApplicationDelegate new];
        CTBuildMenu(delegate);
        [delegate menuNeedsUpdate:delegate.otherEncodings];
        VERIFY(delegate.otherEncodings.numberOfItems>5);
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        [defaults setObject:@{@"Title":@123} forKey:CTDefaultMetadataKey];
        VERIFY(!CTDefaultMetadata(defaults).count);
        [defaults removeObjectForKey:CTDefaultMetadataKey];
        CTTextDocument *draft=[[CTTextDocument alloc] initWithType:@"Plain Text" error:nil];
        [draft makeWindowControllers];
        CTDocumentWindow *window=(CTDocumentWindow *)draft.windowControllers.firstObject.window;
        window.nameField=[NSTextField textFieldWithString:@"Note 20.11.2026"];
        [window controlTextDidEndEditing:[NSNotification notificationWithName:NSControlTextDidEndEditingNotification object:window.nameField]];
        VERIFY([draft.draftName isEqual:@"Note 20.11.2026"] && !draft.fileURL);
        [draft close];
        checkMarkdown();
        checkAttributes();
    }
}
