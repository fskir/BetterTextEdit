#import "App.m"
#define CHECK(x) do { if (!(x)) { NSLog(@"failed at %d", __LINE__); exit(1); } } while (0)
static void waitUI(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.4]]; }
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        CTApplicationDelegate *delegate = [CTApplicationDelegate new];
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults removeObjectForKey:CTDefaultMetadataKey];
        CTTextDocument *before = [[CTTextDocument alloc] initWithType:@"Plain Text" error:NULL];
        [delegate showSettings:nil];
        waitUI();
        NSView *view = delegate.settingsWindow.contentView;
        for (NSView *child in view.subviews) CHECK(NSContainsRect(view.bounds, child.frame));
        delegate.themeControl.selectedSegment = 1;
        [delegate.themeControl sendAction:delegate.themeControl.action to:delegate];
        CHECK([defaults integerForKey:@"Appearance"] == 1);
        delegate.widthControl.selectedSegment = 2;
        [delegate.widthControl sendAction:delegate.widthControl.action to:delegate];
        CHECK([defaults integerForKey:CTTabWidthKey] == 8);
        NSInteger wrap = delegate.wrapControl.state;
        [delegate toggleLineWrapping:nil];
        CHECK(delegate.wrapControl.state != wrap);
        [delegate toggleLineWrapping:nil];
        [defaults removeObjectForKey:@"Appearance"];
        [defaults removeObjectForKey:CTTabWidthKey];
        [delegate editDefaultMetadata:nil];
        waitUI();
        NSWindow *sheet = delegate.settingsWindow.attachedSheet;
        NSDictionary *fields = [sheet valueForKey:@"fields"];
        CHECK(fields.count == 20);
        [fields[@"Author"] setStringValue:@"Автор"];
        [sheet performSelector:@selector(accept:) withObject:nil];
        waitUI();
        CHECK(!before.metadata.count);
        for (NSString *type in @[@"Plain Text", @"Markdown"]) {
            CTTextDocument *doc = [[CTTextDocument alloc] initWithType:type error:NULL];
            CHECK([doc.metadata[@"Author"] isEqual:@"Автор"]);
            CHECK(!doc.isDocumentEdited && [doc.metadata isEqual:doc.initialMetadata]);
            [doc makeWindowControllers];
            NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
            CHECK([doc writeSafelyToURL:url ofType:type forSaveOperation:NSSaveAsOperation error:NULL]);
            CHECK([CTReadMetadata(url) isEqual:doc.metadata]);
            [doc close];
            CHECK(CTWriteMetadata(url, @{}));
            doc = [[CTTextDocument alloc] initWithContentsOfURL:url ofType:type error:NULL];
            CHECK(doc && !doc.metadata.count);
            [doc close];
            CHECK([NSFileManager.defaultManager removeItemAtURL:url error:NULL]);
        }
        [delegate editDefaultMetadata:nil];
        waitUI();
        sheet = delegate.settingsWindow.attachedSheet;
        [sheet performSelector:@selector(clearFields:) withObject:nil];
        [sheet performSelector:@selector(accept:) withObject:nil];
        waitUI();
        CHECK(![defaults objectForKey:CTDefaultMetadataKey]);
        NSLog(@"PASS settings");
    }
}
