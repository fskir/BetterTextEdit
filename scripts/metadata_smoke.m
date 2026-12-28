#import "App.m"
#define CHECK(x) do { if (!(x)) { NSLog(@"failed at %d", __LINE__); exit(1); } } while (0)
static void waitUI(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.45]]; }
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        CTTextDocument *doc = [CTTextDocument new];
        [doc makeWindowControllers];
        [doc showWindows];
        waitUI();
        [doc showMetadata:nil];
        waitUI();
        NSWindow *sheet = doc.windowForSheet.attachedSheet;
        NSDictionary *fields = [sheet valueForKey:@"fields"];
        CHECK(fields.count == 20);
        for (NSView *child in sheet.contentView.subviews) {
            if (![child isKindOfClass:NSTabView.class]) continue;
            NSTabView *tabs = (id)child;
            CHECK(tabs.numberOfTabViewItems == 4);
            for (NSTabViewItem *tab in tabs.tabViewItems) {
                [tabs selectTabViewItem:tab];
                for (NSView *row in tab.view.subviews) CHECK(NSContainsRect(tab.view.bounds,row.frame));
            }
        }
        [fields[@"Author"] setStringValue:@"Иван 🌍"];
        [sheet performSelector:@selector(accept:) withObject:nil];
        waitUI();
        CHECK([doc.metadata[@"Author"] isEqual:@"Иван 🌍"]);
        [doc.undoManager undo];
        CHECK(!doc.metadata.count);
        [doc.undoManager redo];
        CHECK(doc.metadata.count);
        [doc showMetadata:nil];
        waitUI();
        sheet = doc.windowForSheet.attachedSheet;
        [sheet performSelector:@selector(clearFields:) withObject:nil];
        [sheet cancelOperation:nil];
        waitUI();
        CHECK(doc.metadata.count);
        [doc close];
        for (NSString *ext in @[@"txt", @"md"]) {
            NSString *type = [ext isEqual:@"txt"] ? @"Plain Text" : @"Markdown";
            NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:ext]];
            NSData *bytes = [@"**Привет** 🌞" dataUsingEncoding:NSUTF8StringEncoding];
            CHECK([bytes writeToURL:url options:NSDataWritingWithoutOverwriting error:NULL]);
            for (NSDictionary *values in @[@{@"Author":@"Иван"}, @{@"Title":@"Test"}, @{}]) {
                doc = [[CTTextDocument alloc] initWithContentsOfURL:url ofType:type error:NULL];
                [doc makeWindowControllers];
                [doc changeMetadata:values];
                CHECK([doc writeSafelyToURL:url ofType:type forSaveOperation:NSSaveOperation error:NULL]);
                CHECK([[NSData dataWithContentsOfURL:url] isEqual:bytes]);
                CHECK([CTReadMetadata(url) isEqual:values]);
                [doc close];
            }
            CHECK([NSFileManager.defaultManager removeItemAtURL:url error:NULL]);
        }
        NSLog(@"PASS metadata");
    }
}
