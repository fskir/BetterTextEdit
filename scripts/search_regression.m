#import "App.m"
#include <sys/resource.h>

static int failures;
#define CHECK(test) do { \
    if (!(test)) { fprintf(stderr, "FAIL %d %s\n", __LINE__, #test); failures++; } \
} while (0)
#define EQ(actual, expected) do { \
    id a_=(actual), e_=(expected); \
    if (![a_ isEqual:e_]) { \
        fprintf(stderr, "FAIL %d %s: got <%s>, expected <%s>\n", __LINE__, #actual, \
                [[a_ description] UTF8String] ?: "(nil)", [[e_ description] UTF8String] ?: "(nil)"); \
        failures++; \
    } \
} while (0)

@interface NSTextView (CTSearchRegression)
- (void)transformSelection:(NSMenuItem *)item;
- (void)cleanWithMask:(NSUInteger)mask;
- (void)installCarets:(NSArray *)ranges;
- (NSArray<NSValue *> *)activeRanges;
@end
@interface CTEditor (CTSearchRegression)
- (void)focusMarkup;
- (void)toggleFold:(NSNumber *)identifier;
@end

static CTTextDocument *document(NSString *source, BOOL markdown) {
    CTTextDocument *doc=[[CTTextDocument alloc] initWithType:markdown?CTMarkdownType:@"public.plain-text" error:nil];
    [NSDocumentController.sharedDocumentController addDocument:doc];
    [doc makeWindowControllers];
    [doc.editor replaceSourceText:source];
    return doc;
}

static CTSearchBar *search(CTTextDocument *doc, NSString *query, NSString *replacement) {
    CTSearchBar *bar=[CTSearchBar new];
    bar.text=doc.editor.textView;
    bar.query.stringValue=query;
    bar.value.stringValue=replacement;
    return bar;
}

static void testSearchCommands(void) {
    CTApplicationDelegate *delegate=[CTApplicationDelegate new];
    CTBuildMenu(delegate);
    NSMenu *edit=[NSApp.mainMenu itemWithTitle:CTLocalized(@"Edit")].submenu;
    NSMenu *find=[edit itemWithTitle:CTLocalized(@"Find")].submenu;
    NSMenuItem *show=[find itemWithTitle:CTLocalized(@"Find…")];
    NSMenuItem *replace=[find itemWithTitle:CTLocalized(@"Find and Replace…")];
    CHECK([show.keyEquivalent isEqualToString:@"f"] && show.keyEquivalentModifierMask==NSEventModifierFlagCommand);
    CHECK([replace.keyEquivalent isEqualToString:@"g"] && replace.keyEquivalentModifierMask==NSEventModifierFlagCommand);
    CTTextDocument *doc=document(@"cat and cat",NO);
    [doc advancedFind:show];
    NSTextView *text=doc.editor.textView;
    CTSearchBar *bar=(CTSearchBar *)text.enclosingScrollView.findBarView;
    CHECK([bar isKindOfClass:CTSearchBar.class] && text.enclosingScrollView.findBarVisible && !bar.replace.state);
    [doc advancedFind:replace];
    CHECK(bar.replace.state && text.enclosingScrollView.findBarVisible);
    bar.query.stringValue=@"cat";
    bar.value.stringValue=@"lynx";
    bar.regex.state=NSControlStateValueOn;
    [bar done:nil];
    CHECK(!text.enclosingScrollView.findBarVisible);
    CHECK([doc.editor releaseEditorView]);
    CHECK(!doc.editor.editorViewLoaded);
    [doc advancedFind:show];
    bar=(CTSearchBar *)doc.editor.textView.enclosingScrollView.findBarView;
    CHECK([bar.query.stringValue isEqual:@"cat"] && [bar.value.stringValue isEqual:@"lynx"]);
    CHECK(bar.regex.state==NSControlStateValueOn && [bar matches].count==2);
    [bar done:nil];
    [doc close];
}

static void testSearch(void) {
    CTTextDocument *doc=document(@"alpha\r\nα🧪 alpha\nalpha",NO);
    CTSearchBar *bar=search(doc,@"alpha",@"");
    CHECK([bar matches].count==3);
    [bar move:NO];
    CHECK(NSEqualRanges(bar.text.selectedRange,NSMakeRange(0,5)));
    [bar move:NO];
    CHECK(bar.text.selectedRange.location>0);
    [bar move:YES];
    CHECK(NSEqualRanges(bar.text.selectedRange,NSMakeRange(0,5)));
    @autoreleasepool {
        bar.scope=NSMakeRange(7,10);
    }
    CHECK([bar matches].count==1);
    [bar apply:[bar matches]];
    EQ(doc.editor.sourceText,@"alpha\r\nα🧪 \nalpha");
    CHECK(bar.scope.length==5);
    bar.scope=NSMakeRange(0,0);
    [doc.editor replaceSourceText:@"foo\nbar foo\nbar"];
    bar.regex.state=1;
    bar.query.stringValue=@"(foo)\\s+(bar)";
    bar.value.stringValue=@"$2:$1";
    [doc.editor.editorUndoManager removeAllActions];
    [bar apply:[bar matches]];
    EQ(doc.editor.sourceText,@"bar:foo bar:foo");
    [doc.editor.editorUndoManager undo];
    EQ(doc.editor.sourceText,@"foo\nbar foo\nbar");
    [doc.editor.editorUndoManager redo];
    EQ(doc.editor.sourceText,@"bar:foo bar:foo");
    bar.query.stringValue=@"[";
    CHECK([bar matches].count==0);
    CHECK(bar.info.stringValue.length>0);
    bar.query.stringValue=@"";
    CHECK([bar matches].count==0);
    CHECK(!bar.info.stringValue.length);
    bar.regex.state=0;
    bar.escapes.state=1;
    bar.query.stringValue=@"\\nbar";
    [doc.editor replaceSourceText:@"foo\nbar"];
    CHECK([bar matches].count==1);
    bar.escapes.state=0;
    bar.regex.state=1;
    bar.query.stringValue=@"(?=(..))";
    bar.value.stringValue=@"<$1>";
    [doc.editor replaceSourceText:@"abc"];
    NSArray *lookahead=[bar plan];
    CHECK(lookahead.count==1 && [lookahead.firstObject[@"hits"] count]==2);
    [bar executePlan:lookahead];
    EQ(doc.editor.sourceText,@"<ab>a<bc>bc");
    bar.query.stringValue=@"x";
    bar.value.stringValue=@"y";
    [doc.editor replaceSourceText:@"x x"];
    NSArray *frozen=[bar plan];
    bar.value.stringValue=@"z";
    [bar executePlan:frozen];
    EQ(doc.editor.sourceText,@"y y");
    [doc.editor replaceSourceText:@"x x"];
    NSArray *stale=[bar plan];
    [doc.editor replaceSourceText:@"x a"];
    [bar executePlan:stale];
    EQ(doc.editor.sourceText,@"x a");
    [doc.editor replaceSourceText:@"e\u0301 🧪"];
    bar.query.stringValue=@"🧪|e\\p{M}";
    CHECK([bar matches].count==2);
    [doc.editor replaceSourceText:@"no"];
    [doc.editor.editorUndoManager removeAllActions];
    bar.query.stringValue=@"no";
    bar.value.stringValue=@"no";
    [bar apply:[bar matches]];
    CHECK(!doc.editor.editorUndoManager.canUndo);

    CTTextDocument *other=document(@"match",NO);
    [doc.editor replaceSourceText:@"match"];
    bar.query.stringValue=@"match";
    bar.value.stringValue=@"changed";
    bar.allTabs.state=1;
    CHECK([other.editor releaseEditorView]);
    CHECK(!other.editor.editorViewLoaded);
    NSArray *plan=[bar plan];
    CHECK(plan.count==2);
    CHECK(!other.editor.editorViewLoaded);
    [other close];
    [bar executePlan:plan];
    EQ(doc.editor.sourceText,@"match");
    EQ(other.editor.sourceText,@"match");
    [doc close];

    doc=document(@"**cat** and [cat](https://example.invalid)\n\ncat",YES);
    doc.editor.markdownMode=YES;
    bar=search(doc,@"cat",@"dog");
    [bar.text installCarets:@[[NSValue valueWithRange:NSMakeRange(0,0)],
                              [NSValue valueWithRange:NSMakeRange(5,0)]]];
    CHECK([bar matches].count==3);
    [doc.editor.editorUndoManager removeAllActions];
    [bar executePlan:[bar plan]];
    EQ(doc.editor.sourceText,@"**dog** and [dog](https://example.invalid)\n\ndog");
    [doc.editor.editorUndoManager undo];
    EQ(doc.editor.sourceText,@"**cat** and [cat](https://example.invalid)\n\ncat");
    [doc.editor.editorUndoManager redo];
    EQ(doc.editor.sourceText,@"**dog** and [dog](https://example.invalid)\n\ndog");
    CHECK(NSMaxRange(bar.text.selectedRange)<=bar.text.string.length);
    [doc close];
}

static void testSearchInteractions(void) {
    CTTextDocument *a=document(@"first x\nsecond z",NO);
    CTTextDocument *b=document(@"**x** [label](https://x.invalid)\n\n| x | two |\n| --- | --- |\n| x | y |",YES);
    b.editor.markdownMode=YES;
    CHECK([b.editor releaseEditorView]);
    CTSearchBar *bar=search(a,@"x",@"aaaa");
    bar.allTabs.state=1;
    NSRange script=[a.editor.sourceText rangeOfString:@"second"];
    NSDictionary *styles=@{NSStringFromRange(script):@1};
    a.editor.scripts=styles;
    NSDictionary *alignments=@{@8:@(NSTextAlignmentCenter)};
    [a.editor restoreParagraphAlignments:alignments];
    NSArray *parked=[bar plan];
    CHECK(parked.count==2);
    CHECK(!b.editor.editorViewLoaded);
    [bar executePlan:parked];
    EQ(a.editor.sourceText,@"first aaaa\nsecond z");
    EQ(b.editor.sourceText,@"**aaaa** [label](https://x.invalid)\n\n| aaaa | two |\n| --- | --- |\n| aaaa | y |");
    CHECK(!b.editor.editorViewLoaded);
    EQ(a.editor.scripts,(@{NSStringFromRange(NSMakeRange(11,6)):@1}));
    EQ(a.editor.paragraphAlignments,(@{@11:@(NSTextAlignmentCenter)}));
    [a.editor.editorUndoManager undo];
    [b.editor.editorUndoManager undo];
    EQ(a.editor.sourceText,@"first x\nsecond z");
    EQ(a.editor.scripts,styles);
    EQ(a.editor.paragraphAlignments,alignments);
    EQ(b.editor.sourceText,@"**x** [label](https://x.invalid)\n\n| x | two |\n| --- | --- |\n| x | y |");
    [a.editor.editorUndoManager redo];
    EQ(a.editor.sourceText,@"first aaaa\nsecond z");
    EQ(a.editor.scripts,(@{NSStringFromRange(NSMakeRange(11,6)):@1}));
    CHECK(!b.editor.editorViewLoaded);

    bar.query.stringValue=@"second|label";
    bar.regex.state=1;
    NSArray *stale=[bar plan];
    CHECK(stale.count==2);
    [b.editor replaceSourceText:@"**x** [label](https://hidden-only.invalid)\n\n| x | two |\n| --- | --- |\n| x | y |"];
    [bar executePlan:stale];
    EQ(a.editor.sourceText,@"first aaaa\nsecond z");
    CHECK(!b.editor.editorViewLoaded);
    NSArray *staleMode=[bar plan];
    b.editor.markdownMode=NO;
    [bar executePlan:staleMode];
    EQ(a.editor.sourceText,@"first aaaa\nsecond z");
    [b close];

    bar.allTabs.state=0;
    bar.regex.state=0;
    bar.escapes.state=1;
    bar.query.stringValue=@"🧪\\n";
    bar.value.stringValue=@"🧬\\t";
    [a.editor replaceSourceText:@"keep 🧪\n"];
    CHECK([bar matches].count==1);
    [bar executePlan:[bar plan]];
    EQ(a.editor.sourceText,@"keep 🧬\t");

    [a.editor replaceSourceText:@"a b"];
    bar.escapes.state=0;
    bar.scope=NSMakeRange(0,1);
    [a.editor replaceSourceText:@"b a"];
    bar.query.stringValue=@"b";
    CHECK([bar matches].count==0);
    bar.scope=NSMakeRange(0,0);
    bar.regex.state=1;
    bar.query.stringValue=@"(?=b)";
    bar.value.stringValue=@"";
    [a.editor.editorUndoManager removeAllActions];
    [bar executePlan:[bar plan]];
    EQ(a.editor.sourceText,@"b a");
    CHECK(!a.editor.editorUndoManager.canUndo);
    [a close];
}

static void testProjectionChanges(void) {
    for (int parked=0;parked<=1;parked++) @autoreleasepool {
        CTTextDocument *doc=document(@"a **marked** xyz target\n\nnext",YES);
        CTEditor *ed=doc.editor;
        ed.textView.selectedRange=NSMakeRange(4,0);
        [ed focusMarkup];
        EQ(ed.textView.string,ed.sourceText);
        NSUInteger start=[ed.textView.string rangeOfString:@"xyz"].location;
        [ed.textView installCarets:@[[NSValue valueWithRange:NSMakeRange(start,0)],
                                     [NSValue valueWithRange:NSMakeRange(start+2,0)]]];
        CTTextDocument *owner=parked ? document(@"target",NO) : doc;
        CTSearchBar *bar=search(owner,@"target",@"new");
        bar.allTabs.state=parked;
        if (parked) CHECK([ed releaseEditorView]);
        CHECK([bar executePlan:[bar plan]]);
        if (parked) CHECK(!ed.editorViewLoaded);
        start=[ed.textView.string rangeOfString:@"xyz"].location;
        NSArray<NSValue *> *carets=ed.textView.activeRanges;
        CHECK(carets.count==2 && carets[0].rangeValue.location==start && carets[1].rangeValue.location==start+2);
        [doc close];
        if (parked) [owner close];
    }
    CTTextDocument *doc=document(@"cat then xyz next",YES);
    doc.editor.textView.selectedRange=NSMakeRange(9,0);
    CTSearchBar *bar=search(doc,@"cat",@"**dog**");
    CHECK([bar executePlan:[bar plan]]);
    CHECK(doc.editor.textView.selectedRange.location==[doc.editor.textView.string rangeOfString:@"xyz"].location);
    [doc.editor replaceSourceText:@"token\n\n# Hidden\nsecret\n\n# Visible\ntext"];
    [doc.editor toggleFold:@0];
    bar.query.stringValue=@"token";
    bar.value.stringValue=@"# Added\nparagraph";
    CHECK([bar executePlan:[bar plan]]);
    CHECK(![doc.editor.searchText containsString:@"secret"] && [doc.editor.searchText containsString:@"paragraph"]);
    [doc.editor.editorUndoManager undo];
    CHECK(![doc.editor.searchText containsString:@"secret"]);
    [doc.editor.editorUndoManager redo];
    CHECK(![doc.editor.searchText containsString:@"secret"] && [doc.editor.searchText containsString:@"paragraph"]);
    [doc close];
    doc=document(@"start aXbYc end",NO);
    doc.editor.scripts=@{NSStringFromRange(NSMakeRange(7,1)):@1,NSStringFromRange(NSMakeRange(9,1)):@(-1)};
    bar=search(doc,@"aXbYc",@"neutral");
    CHECK([bar executePlan:[bar plan]]);
    CHECK(!doc.editor.scripts.count);
    [doc.editor.editorUndoManager undo];
    CHECK(doc.editor.scripts.count==2);
    [doc.editor.editorUndoManager redo];
    CHECK(!doc.editor.scripts.count);
    [doc close];
}

static void testSearchSequence(void) {
    CTTextDocument *doc=document(@"cat",NO);
    CTSearchBar *bar=search(doc,@"cat",@"犬");
    uint32_t seed=0x9b7c03d1;
    NSArray *chunks=@[@"cat",@"🧪",@"cat cat",@"a\r\ncat",@"犬",@"e\u0301",@" ",@"\n"];
    for (NSUInteger i=0;i<120;i++) {
        @autoreleasepool {
            NSMutableString *input=[NSMutableString string];
            for (NSUInteger j=0;j<20;j++) {
                seed=seed*1664525u+1013904223u;
                [input appendString:chunks[(seed>>16)%chunks.count]];
            }
            [doc.editor replaceSourceText:input];
            bar.query.stringValue=chunks[(seed>>20)%chunks.count];
            bar.value.stringValue=seed&1 ? @"犬" : @"";
            NSString *expected=[input stringByReplacingOccurrencesOfString:bar.query.stringValue
                withString:bar.value.stringValue options:NSLiteralSearch range:NSMakeRange(0,input.length)];
            [bar executePlan:[bar plan]];
            EQ(doc.editor.sourceText,expected);
            CHECK(NSMaxRange(bar.text.selectedRange)<=bar.text.string.length);
            EQ(doc.editor.sourceText,bar.text.string);
            if (![expected isEqualToString:input]) {
                [doc.editor.editorUndoManager undo];
                EQ(doc.editor.sourceText,input);
                [doc.editor.editorUndoManager redo];
                EQ(doc.editor.sourceText,expected);
            }
        }
    }
    [doc close];
}

static void testBulkSearch(void) {
    NSString *input=[@"" stringByPaddingToLength:120000 withString:@"x line" startingAtIndex:0];
    CTTextDocument *doc=document(input,NO);
    CTSearchBar *bar=search(doc,@"x",@"XYZ");
    CFAbsoluteTime start=CFAbsoluteTimeGetCurrent();
    NSArray *plan=[bar plan];
    CHECK([plan.firstObject[@"count"] unsignedIntegerValue]==20000 && [plan.firstObject[@"hits"] count]==1000);
    [bar executePlan:plan];
    fprintf(stderr,"bulk replace %.3fs\n",CFAbsoluteTimeGetCurrent()-start);
    CHECK([doc.editor.sourceText isEqualToString:[input stringByReplacingOccurrencesOfString:@"x" withString:@"XYZ"]]);
    [doc.editor.editorUndoManager undo];
    CHECK([doc.editor.sourceText isEqualToString:input]);
    input=[@"" stringByPaddingToLength:1100000 withString:@"x line" startingAtIndex:0];
    [doc.editor replaceSourceText:input];
    [bar move:NO];
    CHECK(NSEqualRanges(bar.text.selectedRange,NSMakeRange(0,1)));
    [bar move:YES];
    CHECK(NSEqualRanges(bar.text.selectedRange,[input rangeOfString:@"x" options:NSBackwardsSearch]));
    bar.text.selectedRange=NSMakeRange(6,0);
    plan=[bar plan];
    CHECK([plan.firstObject[@"count"] unsignedIntegerValue]==183334);
    CHECK([bar executePlan:plan]);
    CHECK([doc.editor.sourceText isEqualToString:[input stringByReplacingOccurrencesOfString:@"x" withString:@"XYZ"]]);
    CHECK(bar.text.selectedRange.location==11);
    [doc.editor.editorUndoManager undo];
    EQ(doc.editor.sourceText,input);
    [doc close];
}

static void testTools(void) {
    EQ(CTUtility(@"[link](https://example.invalid/a_(b)) https://[::1]:8000/x.",0),
       @"https://example.invalid/a_(b)\nhttps://[::1]:8000/x");
    EQ(CTUtility(@"before<br title=\"a>b\" />after",3),@"before\nafter");
    EQ(CTUtility(@"https://example.org! ftp://a.test/x",0),@"https://example.org\nftp://a.test/x");
    EQ(CTUtility(@"a+b@example.org and есть@почта.рф",1),@"a+b@example.org\nесть@почта.рф");
    EQ(CTUtility(@"-2 and 3.14 and +2e-7",2),@"-2\n3.14\n+2e-7");
    EQ(CTUtility(@"<b>hello</b><br />world<script>drop</script>",3),@"hello\nworld");
    EQ(CTUtility(@"**bold** and [text](https://example.invalid)",4),@"bold and text");
    EQ(CTUtility(@"Ghbdtn 🧪",5),@"Привет 🧪");
    EQ(CTUtility(@"Привет 🧪",5),@"Ghbdtn 🧪");
    EQ(CTUtility(@"\"текст\"",8),@"«текст»");
    EQ(CTUtility(@"a - b",9),@"a — b");
    EQ(CTUtility(@"в доме 2 кг",10),@"в\u00a0доме 2\u00a0кг");
    EQ(CTUtility(@"Ну...",11),@"Ну…");
    NSString *formatted=@"{\"z\":900719925474099312345678,\"z\":-1.234567890123456789e-200,\"a\":[[],{}, {\"s\":\"a b 🧪\\n\\t\\\"\\\\\"}]}";
    NSString *minimal=@"{\"z\":900719925474099312345678,\"z\":-1.234567890123456789e-200,\"a\":[[],{},{\"s\":\"a b 🧪\\n\\t\\\"\\\\\"}]}";
    EQ(CTUtility(formatted,6),minimal);
    NSString *pretty=CTUtility(formatted,7);
    CHECK(pretty!=nil);
    if (pretty) {
        EQ(CTUtility(pretty,6),minimal);
        EQ(CTUtility(pretty,7),pretty);
    }
    EQ(CTUtility(@" {\"n\":1e1000, \"small\":1e-1000} ",6),@"{\"n\":1e1000,\"small\":1e-1000}");
    EQ(CTUtility(@"[{},[]]",7),@"[\n  {},\n  []\n]");
    for (NSString *invalid in @[@"", @"[1,]", @"{\"x\":1,}", @"01", @"[1e]", @"[.1]", @"{\"val\":\"\\x\"}", @"[\u00a01]"])
        CHECK(CTUtility(invalid,6)==nil);
    for (NSInteger op=0;op<12;op++) if (op!=6 && op!=7) EQ(CTUtility(@"",op),@"");

    CTTextDocument *doc=document(@"one TWO",NO);
    NSTextView *tv=doc.editor.textView;
    tv.selectedRange=NSMakeRange(0,3);
    NSMenuItem *item=[NSMenuItem new];
    [doc.editor.editorUndoManager removeAllActions];
    for (NSInteger op=0;op<5;op++) {
        [doc.editor replaceSourceText:@"oNe TWO"];
        tv.selectedRange=NSMakeRange(0,3);
        item.tag=op;
        [tv transformSelection:item];
        EQ(doc.editor.sourceText,(@[@"ONE TWO",@"one TWO",@"One TWO",@"One TWO",@"OnE TWO"][op]));
    }
    [doc.editor replaceSourceText:@"next\r\nfirst\r\nfirst\r\n"];
    item.tag=5;
    [tv transformSelection:item];
    EQ(doc.editor.sourceText,@"next\r\nfirst\r\n");
    [doc.editor replaceSourceText:@"z\r\na\nb\r\n"];
    item.tag=6;
    [tv transformSelection:item];
    EQ(doc.editor.sourceText,@"a\r\nb\nz\r\n");
    [doc.editor replaceSourceText:@"10\r\n2\r\n2.5\r\n"];
    item.tag=8;
    [tv transformSelection:item];
    EQ(doc.editor.sourceText,@"2\r\n2.5\r\n10\r\n");
    for (NSInteger op=6;op<=9;op++) {
        [doc.editor replaceSourceText:@"10\n2\n"];
        item.tag=op;
        [tv transformSelection:item];
        EQ(doc.editor.sourceText,(@[@"10\n2\n",@"2\n10\n",@"2\n10\n",@"10\n2\n"][op-6]));
    }
    [doc.editor replaceSourceText:@"one\u00a0 \u200b two \r\n\r\n\r\nend"];
    [doc.editor.editorUndoManager removeAllActions];
    [tv cleanWithMask:31];
    EQ(doc.editor.sourceText,@"one two\r\n\r\nend");
    [doc.editor.editorUndoManager undo];
    EQ(doc.editor.sourceText,@"one\u00a0 \u200b two \r\n\r\n\r\nend");
    [doc.editor replaceSourceText:@"a--b [текст](https://example.invalid/a--b)"];
    doc.editor.markdownMode=YES;
    tv.selectedRange=NSMakeRange(0,0);
    item.tag=9;
    [doc runUtility:item];
    EQ(doc.editor.sourceText,@"a—b [текст](https://example.invalid/a--b)");
    [doc close];
}

static void testDiff(void) {
    struct comparison { __unsafe_unretained NSString *left,*right,*part; } cases[]={
        {@"a",@"a",@"  a"}, {@"a\nx\nc",@"a\nc",@"− x"},
        {@"a\nx\nc",@"a\nz\nc",@"+ z"}, {@"a\na\nb",@"b\na\na",@"+ b"},
        {@"",@"α🧪",@"+ α🧪"}, {@"a\r\nb",@"a\nb",@"− a␍"},
        {@"a\rb",@"a\rc",@"  a␍"}, {@"a\rb",@"a\r\nb",@"+ a␍␊"},
        {@"a",@"a\n",@"+ a␊"},
    };
    for (NSUInteger i=0;i<sizeof(cases)/sizeof(cases[0]);i++)
        CHECK([CTDiff(cases[i].left,cases[i].right).string containsString:cases[i].part]);
    NSAttributedString *diff=CTDiff(@"same a😀 suffix",@"same a🧪 suffix");
    NSRange range=[diff.string rangeOfString:@"🧪"];
    NSRange colored;
    CHECK([diff attribute:NSBackgroundColorAttributeName atIndex:range.location effectiveRange:&colored]);
    EQ([diff.string substringWithRange:colored],@"🧪");
}

static void testDiffStress(void) {
    NSMutableString *a=[NSMutableString string],*b=[NSMutableString string];
    for (NSUInteger i=0;i<12000;i++) {
        [a appendFormat:@"old_%lu\n",i]; [b appendFormat:@"new_%lu\n",i];
    }
    CFAbsoluteTime start=CFAbsoluteTimeGetCurrent();
    NSAttributedString *diff=CTDiff(a,b);
    fprintf(stderr,"diff stress %.3fs %lu characters\n",CFAbsoluteTimeGetCurrent()-start,diff.length);
    CHECK([diff.string containsString:@"− old_11999"] && [diff.string containsString:@"+ new_11999"]);
    NSString *repeated=[@"" stringByPaddingToLength:4*8000 withString:@"dup\n" startingAtIndex:0];
    NSString *old=[NSString stringWithFormat:@"before\n%@after",repeated];
    NSString *next=[NSString stringWithFormat:@"new before\n%@new after",repeated];
    CHECK([CTDiff(old,next).string containsString:@"  dup\n"]);
}

static void testRegexStress(void) {
    CTTextDocument *doc=document([@"" stringByPaddingToLength:40 withString:@"a" startingAtIndex:0],NO);
    CTSearchBar *bar=search(doc,@"(a+)+b",@"");
    bar.regex.state=1;
    CFAbsoluteTime start=CFAbsoluteTimeGetCurrent();
    CHECK([bar matches].count==0);
    double elapsed=CFAbsoluteTimeGetCurrent()-start;
    fprintf(stderr,"regex stress %.3fs %s\n",elapsed,bar.info.stringValue.UTF8String);
    CHECK(elapsed<1.0);
    [doc.editor replaceSourceText:[@"hit " stringByAppendingString:[@"" stringByPaddingToLength:40 withString:@"a" startingAtIndex:0]]];
    bar.query.stringValue=@"hit|(a+)+b";
    bar.value.stringValue=@"changed";
    NSArray *partial=[bar plan];
    CHECK(partial.count==0);
    [bar executePlan:partial];
    CHECK([doc.editor.sourceText hasPrefix:@"hit "]);
    [doc close];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK([NSBundle.mainBundle.bundleIdentifier isEqual:@"local.bte.audit192.search"]);
        if (failures) return 1;
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSString *mode=argc>1?[NSString stringWithUTF8String:argv[1]]:@"";
        if ([mode isEqual:@"regex"]) testRegexStress();
        else if ([mode isEqual:@"diff"]) testDiffStress();
        else if ([mode isEqual:@"bulk"]) testBulkSearch();
        else {
            testTools();
            testDiff();
            testSearchCommands();
            testSearch();
            testSearchInteractions();
            testProjectionChanges();
            testSearchSequence();
        }
        struct rusage usage;
        if (getrusage(RUSAGE_SELF,&usage)==0) fprintf(stderr,"peak resident %ld bytes\n",usage.ru_maxrss);
        fprintf(stderr,"%d failures\n",failures);
        return failures ? 1 : 0;
    }
}
