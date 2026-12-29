// Compile with the release archive. Synthetic files, no system clipboard access.
#import "App.m"
#import "Editor.m"
#import <objc/runtime.h>
#import <sys/stat.h>

static int checks, failures;
#define CHECK(...) do { checks++; if (!(__VA_ARGS__)) { fprintf(stderr,"FAIL %d: %s\n", __LINE__, #__VA_ARGS__); failures++; } } while (0)
static NSString *const plainType=@"public.plain-text";
static NSData *bytes(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSURL *temporary(NSString *ext) {
    return [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:
        [NSUUID.UUID.UUIDString stringByAppendingPathExtension:ext]];
}
static void checkEncoding(void) {
    NSString *fixture=@"\0 Я E\u0301 é👩🏽‍💻 ❤️ 日本語 中文 한국어 \u05d0\u05d1 \r\n\r\nX\u2028Y\u2029Z\n\r";
    for (NSNumber *e in @[@(NSUTF8StringEncoding),@(NSUTF16LittleEndianStringEncoding),@(NSUTF16BigEndianStringEncoding),
                           @(NSUTF32LittleEndianStringEncoding),@(NSUTF32BigEndianStringEncoding)]) {
        for (NSString *s in @[@"",@"A",fixture,@"\ufeffstart",@"a\0b",@"\n\n\n"]) {
            CTTextFormat format={e.unsignedIntegerValue,1};
            NSData *d=CTEncodeText(s,format);
            CHECK(d!=nil);
            CTTextFormat detected;
            NSString *t=CTDecodeText(d,0,0,&detected);
            CHECK([t isEqual:s]);
            CHECK(detected.encoding==format.encoding && detected.bomLength);
            CHECK([CTEncodeText(t,detected) isEqual:d]);
        }
    }
    for (NSString *s in @[@"a\0b",@"\0",@"A\0B\0",@"Z\0\0\0",fixture,@"\u00e9e\u0301"]) {
        CTTextFormat f;
        NSString *read=CTDecodeText(bytes(s),NSUTF8StringEncoding,0,&f);
        CHECK([read isEqual:s] && [bytes(s) isEqual:CTEncodeText(read,f)]);
        CHECK([CTDecodeText(bytes(s),0,0,&f) isEqual:s] && f.encoding==NSUTF8StringEncoding);
    }
    const unsigned char broken[][8]={{0xef,0xbb,0xbf,0xff},{0xfe,0xff,0x88},{0xff,0xfe,0x00,0xd8},
        {0,0,0xfe,0xff,0,0x11,0,0},{0x80},{0xc0,0xaf}};
    const NSUInteger lengths[]={4,3,4,8,1,2};
    for (int i=0;i<6;i++) {
        CTTextFormat f;
        NSData *bad=[NSData dataWithBytes:broken[i] length:lengths[i]];
        CHECK(!CTDecodeText(bad,i>=4 ? NSUTF8StringEncoding : 0,0,&f));
    }
    NSUInteger supported=0;
    CTTextFormat ambiguous;
    NSData *legacy=[@"Р°" dataUsingEncoding:NSWindowsCP1251StringEncoding];
    CHECK([CTDecodeText(legacy,0,NSWindowsCP1251StringEncoding,&ambiguous) isEqual:@"Р°"]);
    CHECK([CTDecodeText(legacy,0,0,&ambiguous) isEqual:@"а"]);
    NSString *leading=@"\ufeffstart";
    NSData *escaped=CTEncodeText(leading,(CTTextFormat){NSUTF8StringEncoding,0});
    CHECK([CTDecodeText(escaped,0,0,&ambiguous) isEqual:leading]);
    CHECK([CTStatistics(leading,leading,(CTTextFormat){NSUTF8StringEncoding,0})[6] unsignedIntegerValue]==escaped.length);
    for (const NSStringEncoding *e=NSString.availableStringEncodings; *e; e++) @autoreleasepool {
        for (NSString *s in @[@"Hello 123!",@"Ёжик",fixture]) {
            CTTextFormat f={*e,0};
            NSData *encoded=CTEncodeText(s,f);
            if (!encoded) continue;
            NSString *decoded=CTDecodeText(encoded,*e,0,&f);
            if (![s isEqual:decoded] || ![CTEncodeText(decoded,f) isEqual:encoded])
                fprintf(stderr,"encoding roundtrip %lu input=%lu\n",(unsigned long)*e,s.length);
            CHECK([s isEqual:decoded] && [CTEncodeText(decoded,f) isEqual:encoded]);
            supported++;
        }
    }
    printf("exact system encoding round trips %lu\n",supported);
}

@interface CTWriteProbe : CTTextDocument
@property(nonatomic) BOOL changeWhileSaving;
@property(nonatomic,copy) NSURL *otherDestination;
@property(nonatomic) BOOL simulateFull;
@end
@implementation CTWriteProbe
- (BOOL)writeToURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    if (self.simulateFull) {
        if (error) *error=[NSError errorWithDomain:NSPOSIXErrorDomain code:ENOSPC userInfo:nil];
        return NO;
    }
    BOOL ok=[super writeToURL:url ofType:type error:error];
    if (ok && self.changeWhileSaving) {
        CHECK(![url isEqual:self.fileURL]);
        CHECK([bytes(@"changed during save") writeToURL:self.otherDestination ?: self.fileURL atomically:YES]);
    }
    return ok;
}
@end

static void checkFiles(void) {
    NSFileManager *fm=NSFileManager.defaultManager;
    for (int existing=0;existing<=1;existing++) @autoreleasepool {
        NSURL *url=temporary(@"txt"), *target=temporary(@"txt");
        CHECK([bytes(@"source") writeToURL:url atomically:YES]);
        if (existing) CHECK([bytes(@"old destination") writeToURL:target atomically:YES]);
        CTWriteProbe *doc=[[CTWriteProbe alloc] initWithContentsOfURL:url ofType:plainType error:nil];
        [doc makeWindowControllers];
        [doc.editor.textView insertText:@"!" replacementRange:NSMakeRange(6,0)];
        [doc updateChangeCount:NSChangeDone];
        doc.changeWhileSaving=YES;
        doc.otherDestination=target;
        __block BOOL done=NO;
        [doc saveToURL:target ofType:plainType forSaveOperation:NSSaveAsOperation completionHandler:^(NSError *error) {
            CHECK(error && [error.domain isEqual:@"local.cooltextedit.editor.FileConflict"]);
            CHECK([doc willPresentError:error].localizedRecoverySuggestion.length>0);
            CHECK(doc.isDocumentEdited && [doc.fileURL isEqual:url]);
            done=YES;
        }];
        NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:5];
        while (!done && limit.timeIntervalSinceNow>0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
        CHECK(done && [[NSData dataWithContentsOfURL:target] isEqual:bytes(@"changed during save")]);
        CHECK([[NSData dataWithContentsOfURL:url] isEqual:bytes(@"source")] && [doc.editor.sourceText isEqual:@"source!"]);
        [doc close];
        [fm removeItemAtURL:url error:nil];[fm removeItemAtURL:target error:nil];
    }
    for (NSNumber *op in @[@(NSSaveOperation),@(NSAutosaveInPlaceOperation)]) @autoreleasepool {
        NSURL *url=temporary(@"txt");
        NSData *original=bytes(@"original");
        CHECK([original writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]);
        CTWriteProbe *doc=[[CTWriteProbe alloc] initWithContentsOfURL:url ofType:plainType error:nil];
        CHECK(doc!=nil);
        [doc makeWindowControllers];
        [doc.editor.textView insertText:@"!" replacementRange:NSMakeRange(8,0)];
        [doc updateChangeCount:NSChangeDone];
        NSError *error=nil;
        doc.simulateFull=YES;
        CHECK(![doc writeSafelyToURL:url ofType:plainType forSaveOperation:op.integerValue error:&error] && error!=nil);
        CHECK([original isEqual:[NSData dataWithContentsOfURL:url]] && doc.isDocumentEdited);
        doc.simulateFull=NO;
        doc.changeWhileSaving=YES;
        error=nil;
        CHECK(![doc writeSafelyToURL:url ofType:plainType forSaveOperation:op.integerValue error:&error] && error!=nil);
        CHECK([[NSData dataWithContentsOfURL:url] isEqual:bytes(@"changed during save")]);
        CHECK([doc.editor.sourceText isEqual:@"original!"] && doc.isDocumentEdited);
        doc.changeWhileSaving=NO;
        CHECK([fm removeItemAtURL:url error:nil]);
        CHECK(![doc writeSafelyToURL:url ofType:plainType forSaveOperation:op.integerValue error:nil]);
        CHECK(![fm fileExistsAtPath:url.path]);
        [doc close];
    }
    NSURL *url=temporary(@"txt");
    NSString *source=@"A\r\n😀b\0c\u2028d\r\n";
    NSData *original=bytes(source);
    CHECK([original writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]);
    const char *foreign="org.bte.test.other";
    CHECK(!setxattr(url.fileSystemRepresentation,foreign,"abc",3,0,0));
    CTTextDocument *doc=[[CTTextDocument alloc] initWithContentsOfURL:url ofType:plainType error:nil];
    [doc makeWindowControllers];
    CHECK([doc.editor.sourceText isEqual:source]);
    doc.metadata=@{@"Title":@"Глава",@"Author":@"Author"};
    doc.editor.scripts=@{NSStringFromRange(NSMakeRange(3,2)):@1};
    [doc.editor restoreParagraphAlignments:@{@0:@2}];
    CHECK([doc writeSafelyToURL:url ofType:plainType forSaveOperation:NSSaveOperation error:nil]);
    CHECK([original isEqual:[NSData dataWithContentsOfURL:url]]);
    char buf[3]={0};
    CHECK(getxattr(url.fileSystemRepresentation,foreign,buf,3,0,0)==3 && !memcmp(buf,"abc",3));
    CHECK([CTReadMetadata(url) isEqual:doc.metadata]);
    CHECK([CTReadScripts(doc,url,source) isEqual:doc.editor.scripts]);
    CHECK([CTReadAlignments(doc,url,source) isEqual:doc.editor.paragraphAlignments]);
    CHECK(!CTReadScripts(doc,url,@"other").count && !CTReadAlignments(doc,url,@"other").count);
    [doc.editor.textView insertText:@"?" replacementRange:NSMakeRange(0,0)];
    doc.metadata=@{@"Title":[@"" stringByPaddingToLength:70000 withString:@"x" startingAtIndex:0]};
    NSError *error=nil;
    CHECK(![doc writeSafelyToURL:url ofType:plainType forSaveOperation:NSSaveOperation error:&error] && error);
    CHECK([original isEqual:[NSData dataWithContentsOfURL:url]]);
    CHECK([CTReadMetadata(url)[@"Title"] isEqual:@"Глава"]);
    doc.metadata=@{};
    CHECK(CTWriteMetadata(url,@{@"Author":@"Edited elsewhere"}));
    CHECK(![doc writeSafelyToURL:url ofType:plainType forSaveOperation:NSSaveOperation error:nil]);
    CHECK([CTReadMetadata(url)[@"Author"] isEqual:@"Edited elsewhere"]);
    CHECK([original isEqual:[NSData dataWithContentsOfURL:url]]);
    [doc close];
    [fm removeItemAtURL:url error:nil];
    url=temporary(@"txt");
    CHECK([bytes(@"one") writeToURL:url atomically:YES]);
    doc=[[CTTextDocument alloc] initWithContentsOfURL:url ofType:plainType error:nil];
    [doc makeWindowControllers];
    [doc.editor.textView insertText:@"!" replacementRange:NSMakeRange(0,0)];
    CHECK([bytes(@"one") writeToURL:url atomically:YES]);
    CHECK([doc externalChange]);
    CHECK(![doc writeSafelyToURL:url ofType:plainType forSaveOperation:NSSaveOperation error:nil]);
    CHECK([[NSData dataWithContentsOfURL:url] isEqual:bytes(@"one")]);
    [doc close];[fm removeItemAtURL:url error:nil];
    dispatch_sync(CTHistoryQueue(), ^{});
}

static void checkEditing(void) {
    CTEditor *ed=[[CTEditor alloc] initWithSourceText:@""];
    CTTextView *tv=(id)ed.textView;
    NSMenuItem *item=[NSMenuItem new];
    for (NSString *sep in @[@"\r",@"\n",@"\r\n",@"\u2028",@"\u2029"]) {
        NSString *source=[@"one" stringByAppendingFormat:@"%@two",sep];
        [ed replaceSourceText:source];
        tv.selectedRange=NSMakeRange(1,0);
        [tv duplicateLine:nil];
        CHECK([ed.sourceText isEqual:[@"one" stringByAppendingFormat:@"%@%@",sep,source]]);
        [ed.editorUndoManager undo];CHECK([ed.sourceText isEqual:source]);
        tv.selectedRange=NSMakeRange(0,0);
        item.tag=1;[tv moveLines:item];
        CHECK([ed.sourceText isEqual:[@"two" stringByAppendingFormat:@"%@one",sep]]);
        [ed.editorUndoManager undo];CHECK([ed.sourceText isEqual:source]);
    }
    [ed replaceSourceText:@"a\rb\rc"];tv.selectedRange=NSMakeRange(3,0);[tv insertNewline:nil];
    CHECK([ed.sourceText isEqual:@"a\rb\r\rc"]);
    [ed replaceSourceText:@"a\r\nb\r\nc"];tv.selectedRange=NSMakeRange(4,0);[tv insertNewline:nil];
    CHECK([ed.sourceText isEqual:@"a\r\nb\r\n\r\nc"]);
    [ed replaceSourceText:@"one\u2028two"];tv.selectedRange=NSMakeRange(3,0);[tv insertNewline:nil];
    CHECK([ed.sourceText isEqual:@"one\n\u2028two"]);
    [ed replaceSourceText:@"a\r- b\r"];tv.selectedRange=NSMakeRange(5,0);[tv insertNewline:nil];
    CHECK([ed.sourceText isEqual:@"a\r- b\r- \r"]);
    [ed replaceSourceText:@"A\rB\r\nB\nC\u2028A"];item.tag=5;[tv transformSelection:item];
    CHECK([ed.sourceText isEqual:@"A\rB\r\nC"]);
    [ed replaceSourceText:@"z\r\na\nb\r\n"];item.tag=6;[tv transformSelection:item];
    CHECK([ed.sourceText isEqual:@"a\r\nb\nz\r\n"]);
    NSString *table=@"| Title | Price |\n| :--- | ---: |\r\n| Tea | 45 |\r\n";
    [ed replaceSourceText:table]; ed.markdownMode=YES;
    item.tag=0;[tv transformSelection:item];
    CHECK([ed.sourceText isEqual:table.uppercaseString]);
    [ed.editorUndoManager undo];CHECK([ed.sourceText isEqual:table]);
    [ed replaceSourceText:table];[tv cleanWithMask:31];
    CHECK([ed.sourceText isEqual:table]);
    [ed replaceSourceText:table];item.tag=2;item.representedObject=@2;[ed editTable:item];
    CHECK([ed.sourceText containsString:@"\n| :--- | --- | ---: |\r\n"]);
    [ed.editorUndoManager undo];CHECK([ed.sourceText isEqual:table]);
    [ed replaceSourceText:@"# H\nbody\n# T\nend"];
    [ed toggleFold:@0];CHECK(![tv.string containsString:@"body"]);
    [ed replaceSourceText:@"# New document\nvisible"];
    CHECK([tv.string containsString:@"visible"]);
    ed.foldedHeadings=nil;
    [ed replaceSourceText:@"**abc** \n[Site](https://a.b)"];
    NSString *before=ed.sourceText;
    [tv setMarkedText:@"に" selectedRange:NSMakeRange(1,0) replacementRange:NSMakeRange(0,0)];
    CHECK(tv.hasMarkedText && [ed.sourceText isEqual:before] && ![ed releaseEditorView]);
    [tv setMarkedText:@"日本" selectedRange:NSMakeRange(2,0) replacementRange:NSMakeRange(NSNotFound,0)];
    [tv unmarkText];CHECK(!tv.hasMarkedText && [ed.sourceText containsString:@"日本"]);
    [ed.editorUndoManager undo];CHECK([ed.sourceText isEqual:before]);
    ed.markdownMode=NO;
    [ed replaceSourceText:@"a\nb\nc"];
    [ed restoreParagraphAlignments:@{@2:@2,@4:@1}];
    [tv insertText:@"x\n" replacementRange:NSMakeRange(0,2)];
    CHECK([ed.paragraphAlignments[@2] integerValue]==2 && [ed.paragraphAlignments[@4] integerValue]==1);
    [ed.editorUndoManager undo];
    [tv insertText:@"line\n" replacementRange:NSMakeRange(0,2)];
    CHECK([ed.paragraphAlignments[@5] integerValue]==2 && [ed.paragraphAlignments[@7] integerValue]==1);
    [ed.editorUndoManager undo];
    [ed replaceSourceText:@"x😀z"];
    [tv installCarets:@[[NSValue valueWithRange:NSMakeRange(1,0)],[NSValue valueWithRange:NSMakeRange(3,0)]]];
    [tv insertText:@"界" replacementRange:NSMakeRange(NSNotFound,0)];
    CHECK([ed.sourceText isEqual:@"x界😀界z"]);
    [ed.editorUndoManager undo];CHECK([ed.sourceText isEqual:@"x😀z"]);
}
static NSUInteger logicalLines(NSString *s) {
    NSUInteger count=0,pos=0;
    do {
        NSUInteger end,body;
        [s getLineStart:NULL end:&end contentsEnd:&body forRange:NSMakeRange(pos,0)];
        count++;
        if (body==end) break;
        pos=end;
    } while (pos<=s.length);
    return count;
}

static void checkCounts(void) {
    NSMutableString *all=[NSMutableString string];
    for(unichar i=0;i<128;i++) [all appendFormat:@"%C",i];
    NSArray *samples=@[@"",@"plain",@"x\r\ny\r\nz\r",@"x\u2028y\u2029z\xc2\x85",all,
        @"e\u0301\t👨‍👩‍👧‍👦\r\n東京 שלום\n",@"中\u3000文",[@"a" stringByPaddingToLength:2048 withString:@"e" startingAtIndex:0]];
    for (NSString *s in samples) {
        __block NSUInteger n=0,nonspace=0,words=0;
        [s enumerateSubstringsInRange:NSMakeRange(0,s.length) options:NSStringEnumerationByComposedCharacterSequences
            usingBlock:^(NSString *part,NSRange range,NSRange enclosing,BOOL *stop) {
                unichar c=[part characterAtIndex:0];
                if (![NSCharacterSet.newlineCharacterSet characterIsMember:c]) {
                    n++;if (![NSCharacterSet.whitespaceCharacterSet characterIsMember:c]) nonspace++;
                }
            }];
        [s enumerateSubstringsInRange:NSMakeRange(0,s.length) options:NSStringEnumerationByWords
            usingBlock:^(NSString *part,NSRange range,NSRange enclosing,BOOL *stop){words++;}];
        NSArray *counts=CTCounts(s);
        CHECK([counts isEqual:@[@(words),@(n),@(nonspace)]]);
        NSArray *stats=CTStatistics(s,s,(CTTextFormat){NSUTF8StringEncoding,0});
        CHECK([stats[3] unsignedIntegerValue]==logicalLines(s));
        CHECK([stats[6] unsignedIntegerValue]==bytes(s).length);
    }
    NSBlockOperation *cancelled=[NSBlockOperation new];[cancelled cancel];
    CHECK(CTCountsWhileActive(@"ab",cancelled)==nil);
}
static uint32_t nextRandom(uint32_t *seed) {
    *seed=*seed*1664525u+1013904223u;
    return *seed;
}
static void checkSequences(void) {
    uint32_t seed=0x192b0089;
    NSUserDefaults *ud=NSUserDefaults.standardUserDefaults;
    [ud setBool:YES forKey:@"LineNumbers"];
    NSArray *input=@[@"a",@"", @"👩🏽‍💻",@"e\u0301",@"Ё",@"\r\n",@"\t",@"## ",@"**x**",@"\u2028",@"\u2029",@"\r",@"\n",
                     @"\0",@"שלום ",@"中文",@"日本語",@"한국어",@"🇧🇷",@"> quote\n",@"[link](https://a.b)",@"~~~\n",@"- [x] "];
    NSUInteger edits=0, saves=0;
    for (int pass=0;pass<4;pass++) @autoreleasepool {
        NSURL *url=temporary(@"txt");
        NSMutableString *model=[@"Notes\r\n# Я\ntext\n" mutableCopy];
        CHECK([bytes(model) writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]);
        CTTextDocument *doc=[[CTTextDocument alloc]initWithContentsOfURL:url ofType:plainType error:nil];
        [doc makeWindowControllers];
        CTEditor *ed=doc.editor; NSUndoManager *undo=ed.editorUndoManager;
        undo.groupsByEvent=NO;
        for (int i=0;i<160;i++) @autoreleasepool {
            NSTextView *tv=ed.textView;
            NSUInteger p=nextRandom(&seed)%(model.length+1);
            NSRange r=p==model.length ? NSMakeRange(p,0) : [model rangeOfComposedCharacterSequenceAtIndex:p];
            if (nextRandom(&seed)%3) r.length=0;
            NSString *v=input[nextRandom(&seed)%input.count];
            NSString *old=model.copy;
            tv.selectedRange=r;
            [undo beginUndoGrouping];[tv insertText:v replacementRange:r];[undo endUndoGrouping];
            [model replaceCharactersInRange:r withString:v];
            if (!SameText(ed.sourceText,model)) {
                fprintf(stderr,"mismatch at %d/%d seed=%u old=%lu range=%lu+%lu inserted=%lu expected=%lu actual=%lu\n",
                    pass,i,seed,old.length,r.location,r.length,v.length,model.length,ed.sourceText.length);
                CHECK(NO);return;
            }
            CHECK([ed.sourceData isEqual:bytes(model)]);
            CHECK(NSMaxRange(tv.selectedRange)<=tv.string.length);
            CTLineRuler *ruler=(id)tv.enclosingScrollView.verticalRulerView;
            CHECK(ruler.lineCount==logicalLines(model));
            if (!SameText(old,model)) {
                edits++;
                if (i%7==0) {
                    [undo undo];CHECK(SameText(ed.sourceText,old));
                    [undo redo];CHECK(SameText(ed.sourceText,model));
                }
            }
            if (i%5==0) {
                ed.markdownMode=YES;
                CTEditor *fresh=[[CTEditor alloc]initWithSourceText:model];fresh.markdownMode=YES;
                CHECK(SameText(fresh.textView.string,ed.textView.string));
                CHECK([ed.sourceData isEqual:bytes(model)]);
                if (i%10==0) { CHECK([ed releaseEditorView]);[ed restoreEditorView];CHECK(SameText(fresh.textView.string,ed.textView.string)); }
                ed.markdownMode=NO;
                CHECK(SameText(ed.textView.string,model));
            }
            if (i%8==0) {
                [ud setBool:!(i%16) forKey:CTDisableLineWrapKey];
                [ud setInteger:(i/8)%5 forKey:@"LineGap"];
                [ud setInteger:i%16?40:56 forKey:@"MaxColumns"];
                [ed updateLineWrapping];[ed updateTabWidth];[ed zoomIn:nil];[ed resetZoom:nil];
                [doc.windowForSheet setContentSize:NSMakeSize(360+nextRandom(&seed)%740,260+nextRandom(&seed)%450)];
                CHECK([ed.sourceData isEqual:bytes(model)]);
            }
            if (i%31==0) {
                CHECK([doc writeSafelyToURL:url ofType:plainType forSaveOperation:i%2?NSSaveOperation:NSAutosaveInPlaceOperation error:nil]);
                CHECK([bytes(model) isEqual:[NSData dataWithContentsOfURL:url]]);
                CTTextDocument *again=[[CTTextDocument alloc]initWithContentsOfURL:url ofType:plainType error:nil];
                CHECK(again && [[again dataOfType:plainType error:nil] isEqual:bytes(model)]);
                [again close];saves++;
            }
        }
        [doc close];dispatch_sync(CTHistoryQueue(), ^{});
        CHECK([NSFileManager.defaultManager removeItemAtURL:url error:nil]);
    }
    printf("seed 0x192b0089, 640 operations, %lu edits, %lu save/reopen pairs\n",edits,saves);
}

int main(void) {
    @autoreleasepool {
        setbuf(stdout,NULL);
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        checkEncoding();
        checkFiles();
        checkEditing();
        checkCounts();
        checkSequences();
        printf("%d checks, %d failures\n",checks,failures);
        return failures ? 1 : 0;
    }
}
