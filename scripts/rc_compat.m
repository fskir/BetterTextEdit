#import "App.m"
#define CHECK(v) do { if (!(v)) { NSLog(@"failed: %d",__LINE__); exit(1); } } while (0)
// Compile separately against both versions. Use a unique scratch directory.
int main(int argc, const char **argv) {
    if (argc!=3) return 2;
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *name=[NSString stringWithUTF8String:argv[1]];
        NSURL *url=[NSURL fileURLWithPath:name];
        NSString *text=@"Заметка 123\r\nвторая строка";
        NSData *bytes=CTEncodeText(text,(CTTextFormat){NSWindowsCP1251StringEncoding,0});
        BOOL create=strcmp(argv[2],"write")==0;
        if (create) CHECK([bytes writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]);
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        [defaults setBool:YES forKey:@"RememberPosition"];
        [defaults setInteger:8 forKey:CTTabWidthKey];
        CTTextDocument *doc=[[CTTextDocument alloc] initWithContentsOfURL:url ofType:@"Plain Text" error:nil];
        CHECK(doc);
        [doc makeWindowControllers];
        NSDictionary *metadata=@{@"Author":@"Кирилл",@"Title":@"Пример"};
        NSDictionary *scripts=@{NSStringFromRange(NSMakeRange(8,3)):@(-1)};
        NSDictionary *alignments=@{@0:@(NSTextAlignmentCenter)};
        if (create) {
            doc.metadata=metadata;
            doc.editor.scripts=scripts;
            [doc.editor restoreParagraphAlignments:alignments];
            doc.editor.textView.selectedRange=NSMakeRange(3,0);
            CHECK([doc writeSafelyToURL:url ofType:doc.fileType forSaveOperation:NSSaveOperation error:nil]);
            [doc savePosition:nil];
        } else {
            CHECK([doc.metadata isEqual:metadata]);
            CHECK([doc.editor.scripts isEqual:scripts]);
            CHECK([doc.editor.paragraphAlignments isEqual:alignments]);
            CHECK(doc.editor.textView.selectedRange.location==3);
            NSNumber *offset=[doc.editor.textView.textStorage attribute:NSBaselineOffsetAttributeName atIndex:8 effectiveRange:NULL];
            CHECK(offset.doubleValue<0);
            CHECK(CTEncodingHint(url)==NSWindowsCP1251StringEncoding);
        }
        CHECK([doc.editor.sourceText isEqual:text]);
        CHECK([[NSData dataWithContentsOfURL:url] isEqual:bytes]);
        [doc close];
        [defaults removeObjectForKey:@"RememberPosition"];
        [defaults removeObjectForKey:CTTabWidthKey];
        puts("PASS CP1251, CRLF, metadata, alignment, baseline, caret");
    }
}
