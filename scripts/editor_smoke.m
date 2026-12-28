#import <AppKit/AppKit.h>
#import "Editor.h"

static void check(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        exit(1);
    }
    printf("PASS: %s\n", message.UTF8String);
}
static NSData *bytes(NSString *string) { return [string dataUsingEncoding:NSUTF8StringEncoding]; }
static NSString *source(CTEditor *editor) { return [[NSString alloc] initWithData:editor.sourceData encoding:NSUTF8StringEncoding]; }
static NSUInteger lineCount(NSTextView *view) {
    NSTextLayoutManager *layout = view.textLayoutManager;
    [layout ensureLayoutForRange:layout.textContentManager.documentRange];
    __block NSUInteger count = 0;
    [layout enumerateTextLayoutFragmentsFromLocation:nil options:0 usingBlock:^BOOL(NSTextLayoutFragment *fragment) {
        count += fragment.textLineFragments.count;
        return YES;
    }];
    return count;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        id previousWrap = [defaults objectForKey:CTDisableLineWrapKey];
        [defaults setBool:NO forKey:CTDisableLineWrapKey];
        CTEditor *aligned = [[CTEditor alloc] initWithSourceText:@"one\u2028two\nthree\nfour"];
        NSTextView *av = aligned.textView;
        NSMenuItem *align = [[NSMenuItem alloc] initWithTitle:@"Center" action:@selector(alignParagraph:) keyEquivalent:@"e"];
        align.tag = NSTextAlignmentCenter;
        av.selectedRange = NSMakeRange(5, 0);
        [NSApp sendAction:align.action to:av from:align];
        NSTextAlignment (^alignmentAt)(NSUInteger) = ^(NSUInteger index) {
            NSParagraphStyle *style = [aligned.textView.textStorage attribute:NSParagraphStyleAttributeName atIndex:index effectiveRange:NULL];
            return style.alignment;
        };
        check(alignmentAt(0) == NSTextAlignmentCenter && alignmentAt(5) == NSTextAlignmentCenter &&
            alignmentAt(8) != NSTextAlignmentCenter, @"soft break stays inside aligned paragraph");
        av.selectedRange = NSMakeRange(8, 7);
        align.tag = NSTextAlignmentRight;
        [NSApp sendAction:align.action to:av from:align];
        check(alignmentAt(8) == NSTextAlignmentRight && alignmentAt(14) == NSTextAlignmentRight &&
            alignmentAt(0) == NSTextAlignmentCenter, @"align selected paragraphs independently");
        aligned.markdownMode = YES;
        [aligned.textView insertText:@"!" replacementRange:NSMakeRange(0, 0)];
        [aligned zoomIn:nil];
        check(alignmentAt(9) == NSTextAlignmentRight && alignmentAt(0) == NSTextAlignmentCenter,
            @"WYSIWYG edits and zoom retain alignment");
        aligned.markdownMode = NO;
        check([aligned releaseEditorView] && alignmentAt(9) == NSTextAlignmentRight &&
            [aligned.sourceText isEqual:@"!one\u2028two\nthree\nfour"], @"tab restoration retains alignment without adding markup");
        [aligned replaceSourceText:@""];
        av = aligned.textView;
        [NSApp sendAction:align.action to:av from:align];
        [av insertText:@"first" replacementRange:NSMakeRange(0, 0)];
        [av insertNewline:nil];
        align.tag = NSTextAlignmentJustified;
        [NSApp sendAction:align.action to:av from:align];
        [av insertText:@"second" replacementRange:av.selectedRange];
        check(alignmentAt(0) == NSTextAlignmentRight && alignmentAt(6) == NSTextAlignmentJustified,
            @"empty paragraph accepts alignment and Enter separates styles");
        for (NSNumber *markdown in @[@NO, @YES]) {
            [aligned replaceSourceText:@"first"];
            aligned.markdownMode = markdown.boolValue;
            av.selectedRange = NSMakeRange(5, 0);
            align.tag = NSTextAlignmentCenter;
            [NSApp sendAction:align.action to:av from:align];
            [av insertNewline:nil];
            NSParagraphStyle *typing = av.typingAttributes[NSParagraphStyleAttributeName];
            check(typing.alignment == NSParagraphStyle.defaultParagraphStyle.alignment, @"Enter resets empty paragraph alignment");
            [av insertText:@"next" replacementRange:av.selectedRange];
            check(alignmentAt(0) == NSTextAlignmentCenter && alignmentAt(6) == NSParagraphStyle.defaultParagraphStyle.alignment,
                @"typing after Enter keeps only the original paragraph centered");
        }
        CTEditor *wrapEditor = [[CTEditor alloc] initWithSourceText:[@"long line " stringByPaddingToLength:4000 withString:@"long line " startingAtIndex:0]];
        NSTextView *wrapView = wrapEditor.textView;
        NSScrollView *wrapScroll = (NSScrollView *)wrapView.enclosingScrollView;
        check(wrapView.textContainer.widthTracksTextView && !wrapScroll.hasHorizontalScroller, @"line wrapping enabled by default");
        NSUInteger wrappedLines = lineCount(wrapView);
        [defaults setBool:YES forKey:CTDisableLineWrapKey];
        [wrapEditor updateLineWrapping];
        check(!wrapView.textContainer.widthTracksTextView && wrapView.horizontallyResizable && wrapScroll.hasHorizontalScroller && wrapView.textContainer.containerSize.width > 100000, @"disabling wrapping enables horizontal layout and scrolling");
        check(wrappedLines > 1 && lineCount(wrapView) == 1, @"long line actually wraps only when wrapping is enabled");
        check([wrapEditor releaseEditorView], @"release editor with wrapping disabled");
        [wrapEditor restoreEditorView];
        wrapView = wrapEditor.textView;
        check(!wrapView.textContainer.widthTracksTextView && wrapView.enclosingScrollView.hasHorizontalScroller, @"restored editor retains wrapping preference");
        [defaults setBool:NO forKey:CTDisableLineWrapKey];
        [wrapEditor updateLineWrapping];
        check(wrapView.textContainer.widthTracksTextView && !wrapView.enclosingScrollView.hasHorizontalScroller, @"enabling wrapping restores window-width layout");
        if (previousWrap) [defaults setObject:previousWrap forKey:CTDisableLineWrapKey];
        else [defaults removeObjectForKey:CTDisableLineWrapKey];
        id previousTabWidth = [defaults objectForKey:CTTabWidthKey];
        [defaults setInteger:0 forKey:CTTabWidthKey];
        for (NSNumber *width in @[@2, @4, @8]) {
            [defaults setInteger:width.integerValue forKey:CTTabWidthKey];
            CTEditor *tabEditor = [[CTEditor alloc] initWithSourceText:@"x"];
            NSTextView *tabView = tabEditor.textView;
            tabView.selectedRange = NSMakeRange(1, 0);
            [tabView insertTab:nil];
            check([source(tabEditor) isEqualToString:@"x\t"], @"configured Tab inserts one tab character");
            NSParagraphStyle *style = tabView.typingAttributes[NSParagraphStyleAttributeName];
            NSFont *font = [NSFont userFixedPitchFontOfSize:18] ?: [NSFont monospacedSystemFontOfSize:18 weight:NSFontWeightRegular];
            CGFloat expected = [@" " sizeWithAttributes:@{NSFontAttributeName: font}].width * width.integerValue;
            check(fabs(style.defaultTabInterval - expected) < 0.01 && style.tabStops.count == 0, @"tab interval follows selected width");
            [tabView deleteBackward:nil];
            check([source(tabEditor) isEqualToString:@"x"], @"one Backspace deletes the entire tab");
        }
        [defaults setInteger:2 forKey:CTTabWidthKey];
        CTEditor *liveEditor = [[CTEditor alloc] initWithSourceText:@"\ttext"];
        NSTextView *liveView = liveEditor.textView;
        CGFloat before = [liveView.textStorage attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] ?
            [(NSParagraphStyle *)[liveView.textStorage attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] defaultTabInterval] : 0;
        [defaults setInteger:8 forKey:CTTabWidthKey];
        [liveEditor updateTabWidth];
        NSParagraphStyle *liveStyle = [liveView.textStorage attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL];
        check(before > 0 && fabs(liveStyle.defaultTabInterval - 4 * before) < 0.01 && [source(liveEditor) isEqualToString:@"\ttext"], @"changing tab width updates existing text without changing source");
        [liveEditor zoomIn:nil];
        NSParagraphStyle *zoomStyle = [liveView.textStorage attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL];
        check(zoomStyle.defaultTabInterval > liveStyle.defaultTabInterval, @"tab interval scales with zoom");
        liveEditor.markdownMode = YES;
        check([liveView.textStorage attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] != nil, @"Markdown rendering retains tab stops");
        [defaults setInteger:0 forKey:CTTabWidthKey];
        NSString *fixture = @"# Heading\n\n**bold** and *italic* — Ё😀\n";
        CTEditor *editor = [[CTEditor alloc] initWithSourceData:bytes(fixture)];
        check(!editor.editorViewLoaded && [source(editor) isEqualToString:fixture], @"source available before editor view creation");
        [editor setEditorAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
        check(!editor.editorViewLoaded, @"appearance does not materialize inactive editor");
        NSTextView *view = editor.textView;
        check([view.string isEqualToString:fixture], @"plain source display");
        check([view.typingAttributes[NSFontAttributeName] pointSize] == 18.0, @"default font size matches TextEdit setting");
        check(view.textLayoutManager != nil, @"TextKit 2 active");
        editor.markdownMode = YES;
        check([view.string containsString:@"bold and italic"] && ![view.string containsString:@"**"], @"Markdown projection");
        check([source(editor) isEqualToString:fixture], @"Markdown exact source round trip");
        editor.markdownMode = NO;
        check([view.string isEqualToString:fixture], @"source restored on mode switch");
        view.selectedRange = NSMakeRange(view.string.length, 0);
        [editor.editorUndoManager beginUndoGrouping];
        [view insertTab:nil];
        [view insertText:@"test" replacementRange:view.selectedRange];
        [editor.editorUndoManager endUndoGrouping];
        check([source(editor) hasSuffix:@"\ttest"], @"Tab inserts a real tab and typing updates document");
        if (previousTabWidth) [defaults setObject:previousTabWidth forKey:CTTabWidthKey];
        else [defaults removeObjectForKey:CTTabWidthKey];
        [editor.editorUndoManager undo];
        check([source(editor) isEqualToString:fixture], @"undo returns to original source");
        [editor.editorUndoManager redo];
        check([source(editor) hasSuffix:@"\ttest"], @"redo restores text");
        editor.markdownMode = YES;
        NSRange bold = [view.string rangeOfString:@"bold"];
        view.selectedRange = bold;
        [editor.editorUndoManager beginUndoGrouping];
        [view insertText:@"changed" replacementRange:bold];
        [editor.editorUndoManager endUndoGrouping];
        check([source(editor) containsString:@"**changed**"], @"edit in WYSIWYG retains Markdown delimiters");
        [editor.editorUndoManager undo];
        check([source(editor) containsString:@"**bold**"], @"WYSIWYG edit undo preserves Markdown");
        CGFloat previous = view.typingAttributes[NSFontAttributeName] ? [view.typingAttributes[NSFontAttributeName] pointSize] : 0;
        [editor zoomIn:nil];
        check([view.typingAttributes[NSFontAttributeName] pointSize] > previous, @"Zoom increases font size");
        [editor resetZoom:nil];
        check([view.typingAttributes[NSFontAttributeName] pointSize] == previous, @"Reset zoom");
        [editor setEditorAppearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]];
        check([editor.view.appearance.name isEqualToString:NSAppearanceNameDarkAqua], @"Dark appearance");
        [editor setEditorAppearance:nil];
        check(editor.view.appearance == nil, @"Automatic appearance");
        view.selectedRange = NSMakeRange(2, 3);
        NSString *savedMarkdown = source(editor);
        check([editor releaseEditorView] && !editor.editorViewLoaded, @"release unused editor layout");
        check([source(editor) isEqualToString:savedMarkdown] && !editor.editorViewLoaded && editor.markdownMode, @"released source and Markdown mode persist without loading view");
        [editor restoreEditorView];
        view = editor.textView;
        check(NSEqualRanges(view.selectedRange, NSMakeRange(2, 3)), @"reload preserves selection");
        NSRange reloadedBold = [view.string rangeOfString:@"bold"];
        [editor.editorUndoManager beginUndoGrouping];
        [view insertText:@"again" replacementRange:reloadedBold];
        [editor.editorUndoManager endUndoGrouping];
        check([source(editor) containsString:@"**again**"], @"editing reactivated Markdown rebuilds projection mapping");
        [editor.editorUndoManager undo];
        check([source(editor) isEqualToString:savedMarkdown], @"reactivated Markdown undo restores exact source");
        [editor.editorUndoManager undo];
        check([source(editor) isEqualToString:fixture], @"undo history survives editor release and mode toggle");
        [editor.editorUndoManager removeAllActions];

        // The layout network must be reusable across distinct documents.
        [editor zoomIn:nil];
        view.selectedRange = NSMakeRange(2, 3);
        view.automaticQuoteSubstitutionEnabled = YES;
        CGFloat documentZoom = [view.typingAttributes[NSFontAttributeName] pointSize];
        check([editor releaseEditorView], @"release Markdown document to reuse pool");
        check(view.string.length == 0, @"pooled layout contains no document text");
        CTEditor *other = [[CTEditor alloc] initWithSourceData:bytes(@"ordinary text")];
        NSTextView *otherView = other.textView;
        check(otherView == view, @"distinct document reuses detached TextKit network");
        check([otherView.string isEqualToString:@"ordinary text"] && !otherView.richText,
              @"reuse does not carry over Markdown text or mode");
        check([otherView.typingAttributes[NSFontAttributeName] pointSize] == 18.0 && !otherView.automaticQuoteSubstitutionEnabled,
              @"reuse resets zoom and text substitutions for new document");
        check(NSEqualRanges(otherView.selectedRange, NSMakeRange(0, 0)), @"reuse does not carry over selection");
        [other.editorUndoManager beginUndoGrouping];
        [otherView insertText:@"new " replacementRange:NSMakeRange(0, 0)];
        [other.editorUndoManager endUndoGrouping];
        [other.editorUndoManager undo];
        check([source(other) isEqualToString:@"ordinary text"] && [source(editor) isEqualToString:fixture],
              @"reused view records undo in its current document only");
        [other.editorUndoManager removeAllActions];
        check([other releaseEditorView], @"release plain document without retaining its layout");
        [editor restoreEditorView];
        view = editor.textView;
        check(view != otherView && editor.markdownMode && NSEqualRanges(view.selectedRange, NSMakeRange(2, 3)) &&
              fabs([view.typingAttributes[NSFontAttributeName] pointSize] - documentZoom) < 0.1,
              @"reuse restores original document selection, mode and zoom");

        @autoreleasepool {
            NSString *large = [@"" stringByPaddingToLength:1024 * 1024 withString:@"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ\n" startingAtIndex:0];
            large = [large stringByAppendingString:@" — Ё😀"];
            CTEditor *big = [[CTEditor alloc] initWithSourceData:bytes(large)];
            NSTextView *bigView = big.textView;
            NSMutableString *expected = [large mutableCopy];
            [big.editorUndoManager beginUndoGrouping];
            for (NSUInteger i = 0; i < 24; i++) {
                NSRange range = NSMakeRange(320 + i * 8192, 1);
                NSString *inserted = i % 2 == 0 ? @"Ж" : @"😀";
                [expected replaceCharactersInRange:range withString:inserted];
                [bigView insertText:inserted replacementRange:range];
            }
            [big.editorUndoManager endUndoGrouping];
            check([source(big) isEqualToString:expected], @"large UTF-8 document incremental edits match exact source");
            [big.editorUndoManager undo];
            check([source(big) isEqualToString:large], @"large document undo restores exact source");
            [big.editorUndoManager redo];
            check([source(big) isEqualToString:expected], @"large document redo restores exact UTF-8 source");
            // AppKit multi-range edit can match a delegate's pending range yet
            // change a different range too. Regression: preserve both changes.
            [big.editorUndoManager beginUndoGrouping];
            NSRange first = NSMakeRange(1, 1);
            check([bigView shouldChangeTextInRange:first replacementString:@"B"], @"large multi-range edit starts");
            [bigView.textStorage beginEditing];
            [bigView.textStorage replaceCharactersInRange:first withString:@"B"];
            [bigView.textStorage replaceCharactersInRange:NSMakeRange(700, 1) withString:@"C"];
            [bigView.textStorage endEditing];
            [bigView didChangeText];
            [big.editorUndoManager endUndoGrouping];
            NSMutableString *changed = [expected mutableCopy];
            [changed replaceCharactersInRange:first withString:@"B"];
            [changed replaceCharactersInRange:NSMakeRange(700, 1) withString:@"C"];
            check([source(big) isEqualToString:changed], @"fallback preserves additional changed range");
            [big.editorUndoManager undo];
            check([source(big) isEqualToString:expected], @"fallback undo preserves both ranges");
            bigView.selectedRange = NSMakeRange(300, 6);
            [bigView scrollRangeToVisible:NSMakeRange(14000, 0)];
            NSPoint origin = bigView.enclosingScrollView.contentView.bounds.origin;
            check(origin.y > 0, @"large document is scrolled away from top");
            check([big releaseEditorView] && !big.editorViewLoaded, @"release large inactive view");
            [big restoreEditorView];
            bigView = big.textView;
            NSPoint restored = bigView.enclosingScrollView.contentView.bounds.origin;
            check(fabs(origin.y - restored.y) <= 1, @"reload restores large document scroll position");
            check(NSEqualRanges(bigView.selectedRange, NSMakeRange(300, 6)), @"reload preserves offscreen selection");
            check([source(big) isEqualToString:expected], @"release/reload preserves large source");
            [big.editorUndoManager removeAllActions];
        }
    }
    return 0;
}
