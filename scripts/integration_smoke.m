#import "App.m"
#define CHECK(v) do { if (!(v)) { NSLog(@"failed: %d",__LINE__); exit(1); } } while(0)
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    NSString *domain=NSBundle.mainBundle.bundleIdentifier;
    CHECK([domain hasPrefix:@"local.ct."]);
    [prefs removePersistentDomainForName:domain];
    CTApplicationDelegate *d=[CTApplicationDelegate new];
    for (NSString *key in @[@"ReloadExternal",@"RestoreSession",@"RestoreDrafts",@"RememberPosition",@"AutomaticName",CTTabDragSpaceKey,@"DisableLists"])
        CHECK([prefs boolForKey:key]);
    for (NSString *key in @[@"StatusBar",CTClassicTabsKey,@"PreviewAll",@"Highlight Current Line",@"LineNumbers",CTDisableLineWrapKey,@"DisableHorizontalFollow"])
        CHECK(![prefs boolForKey:key]);
    [prefs setBool:NO forKey:@"ReloadExternal"];
    [prefs setBool:YES forKey:@"StatusBar"];
    d=[CTApplicationDelegate new];
    CHECK(![prefs boolForKey:@"ReloadExternal"] && [prefs boolForKey:@"StatusBar"]);
    [prefs removeObjectForKey:@"StatusBar"];
    // Keep the file-open delegate available for Launch Services batches.
    CHECK([d respondsToSelector:@selector(application:openFiles:)]);
    CHECK(![d respondsToSelector:@selector(application:openURLs:)]);
    NSAppleEventDescriptor *event=[NSAppleEventDescriptor appleEventWithEventClass:kInternetEventClass
        eventID:kAEGetURL targetDescriptor:nil returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    NSDocumentController *dc=NSDocumentController.sharedDocumentController;
    [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:@"https://new"] forKeyword:keyDirectObject];
    [d handleCommandURL:event reply:nil];
    CHECK(!dc.documents.count);
    [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithString:@"bettertextedit://new"] forKeyword:keyDirectObject];
    [d handleCommandURL:event reply:nil];
    CHECK(dc.documents.count==1 && !dc.documents.firstObject.fileURL);
    [dc.documents.firstObject close];
    NSUInteger formats=0;
    for (NSButton *box in [d integrationControls].subviews) {
        CHECK(![box.identifier isEqual:@"PreviewAll"]);
        if (box.action==@selector(changeFormat:)) {
            formats++;
            UTType *type=[UTType typeWithFilenameExtension:box.title];
            NSURL *owner=[NSWorkspace.sharedWorkspace URLForApplicationToOpenContentType:type];
            CHECK(box.state==[owner isEqual:NSBundle.mainBundle.bundleURL]);
            NSLog(@"format %@ type %@",box.title,type.identifier);
        }
    }
    CHECK(formats==8);
    [prefs setInteger:4 forKey:CTTabWidthKey];
    CHECK([CTUtility(@"    A     B",12) isEqual:@"\tA\t B"]);
    NSURL *folder=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;
    CHECK([fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:nil]);
    NSURL *a=CTCreateTXT(folder,nil);
    CHECK([@"Тест" writeToURL:a atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    NSURL *b=CTCreateTXT(folder,nil);
    CHECK(b && ![a isEqual:b]);
    CHECK([@"second" writeToURL:b atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    CHECK(CTFolderFiles(folder,nil).count==2);
    NSPasteboard *pb=[NSPasteboard pasteboardWithUniqueName];
    CHECK([pb writeObjects:(@[a,b])]);
    CHECK(CTServiceFiles(pb).count==2);
    NSString *error=nil;
    [d finderAction:pb userData:@"merge" error:&error];
    CTTextDocument *doc=NSDocumentController.sharedDocumentController.documents.lastObject;
    CHECK(!error && [doc.editor.sourceText isEqual:@"Тест\n\nsecond"]);
    CTExport *export=[CTExport new]; export.bytes=doc.editor.sourceData;
    NSFilePromiseProvider *provider=[[NSFilePromiseProvider alloc] initWithFileType:UTTypePlainText.identifier delegate:export];
    [export filePromiseProvider:provider writePromiseToURL:a completionHandler:^(NSError *err){CHECK(err);}];
    CHECK([[NSString stringWithContentsOfURL:a encoding:NSUTF8StringEncoding error:nil] isEqual:@"Тест"]);
    [pb clearContents]; [pb setString:@"from dock" forType:NSPasteboardTypeString];
    [d quickEdit:pb userData:@"drop" error:&error];
    CTTextDocument *drop=NSDocumentController.sharedDocumentController.documents.lastObject;
    CHECK([drop.editor.sourceText isEqual:@"from dock"]);
    dispatch_async(dispatch_get_main_queue(),^{
        NSWindow *w=NSApp.modalWindow;
        CHECK(w!=nil);
        NSTextView *tv=(id)w.firstResponder;
        CHECK([tv isKindOfClass:NSTextView.class] && tv.verticallyResizable && !tv.richText);
        tv.string=@"Edited in Quick Edit";
        [NSApp stopModalWithCode:NSAlertFirstButtonReturn];
    });
    [d quickEdit:pb userData:@"edit" error:&error];
    CHECK([[pb stringForType:NSPasteboardTypeString] isEqual:@"Edited in Quick Edit"]);
    [pb releaseGlobally];
    [prefs setBool:YES forKey:@"RestoreSession"];
    [d configureCheckpoints]; CHECK(d.checkpointTimer.valid);
    NSTimer *first=d.checkpointTimer; [d scheduleCheckpoint:nil]; CHECK(first==d.checkpointTimer);
    [prefs setBool:NO forKey:@"RestoreSession"]; [d configureCheckpoints]; CHECK(!first.valid);
    [prefs setBool:YES forKey:@"MenuIcon"]; [d updateMenuIcon]; CHECK(d.menuIcon.menu.numberOfItems>4);
    [prefs setBool:NO forKey:@"MenuIcon"]; [d updateMenuIcon]; CHECK(!d.menuIcon);
    CHECK([fm removeItemAtURL:folder error:nil]);
    puts("integration passed");
 }
}
