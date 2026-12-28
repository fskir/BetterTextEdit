#import "App.m"

#define CHECK(test) do { if (!(test)) { NSLog(@"failed at line %d", __LINE__); exit(1); } } while (0)

static CTTextDocument *openTest(NSURL *url, NSString *type) {
    CTTextDocument *doc = [[CTTextDocument alloc] initWithContentsOfURL:url ofType:type error:NULL];
    CHECK(doc);
    [doc makeWindowControllers];
    return doc;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSURL *dir = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
        for (NSString *ext in @[@"txt", @"md"]) {
            NSString *type = [ext isEqual:@"txt"] ? @"Plain Text" : @"Markdown";
            NSURL *url = [[dir URLByAppendingPathComponent:NSUUID.UUID.UUIDString] URLByAppendingPathExtension:ext];
            NSData *bytes = [@"**Привет** 🌞\nтест\u2028строка" dataUsingEncoding:NSUTF8StringEncoding];
            CHECK([bytes writeToURL:url options:NSDataWritingWithoutOverwriting error:NULL]);
            CTTextDocument *doc = openTest(url, type);
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Align" action:@selector(alignParagraph:) keyEquivalent:@""];
            for (NSNumber *style in @[@(NSTextAlignmentCenter), @(NSTextAlignmentRight)]) {
                NSTextView *view = doc.editor.textView;
                view.selectedRange = NSMakeRange(view.string.length, 0);
                item.tag = style.integerValue;
                doc.undoManager.groupsByEvent = NO;
                [doc.undoManager beginUndoGrouping];
                CHECK([NSApp sendAction:item.action to:view from:item]);
                [doc.undoManager endUndoGrouping];
                // NSDocument processes undo-group notifications on the next run-loop turn.
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
                CHECK(doc.isDocumentEdited || doc.hasUnautosavedChanges);
                CHECK([doc writeSafelyToURL:url ofType:type forSaveOperation:NSSaveOperation error:NULL]);
                CHECK([[NSData dataWithContentsOfURL:url] isEqual:bytes]);
                [doc close];
                doc = openTest(url, type);
                view = doc.editor.textView;
                NSParagraphStyle *ps = [view.textStorage attribute:NSParagraphStyleAttributeName atIndex:view.string.length-1 effectiveRange:NULL];
                CHECK(ps.alignment == item.tag);
            }
            [doc close];
            CHECK([[@"**ПРИВЕТ** 🌞\nтест\u2028строка" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:url atomically:NO]);
            CHECK(getxattr(url.fileSystemRepresentation, CTAlignmentAttribute, NULL, 0, 0, 0) > 0);
            doc = openTest(url, type);
            CHECK(!doc.editor.paragraphAlignments.count);
            [doc close];
            CHECK(setxattr(url.fileSystemRepresentation, CTAlignmentAttribute, "bad", 3, 0, 0) == 0);
            doc = openTest(url, type);
            CHECK(!doc.editor.paragraphAlignments.count);
            [doc close];
            CHECK([NSFileManager.defaultManager removeItemAtURL:url error:NULL]);
            NSLog(@"PASS %@", type);
        }
    }
}
