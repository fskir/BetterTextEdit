// Service requests use the caller's pasteboard, never the global clipboard.
static NSArray<NSURL *> *CTServiceFiles(NSPasteboard *pb) {
    return [pb readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}] ?: @[];
}
static NSArray *CTFolderFiles(NSURL *folder,NSError **error) {
    NSArray *urls=[NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:@[NSURLIsRegularFileKey,NSURLIsSymbolicLinkKey,NSURLContentTypeKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:error];
    NSMutableArray *out=[NSMutableArray array];
    for (NSURL *url in urls) {
        NSDictionary *v=[url resourceValuesForKeys:@[NSURLIsRegularFileKey,NSURLIsSymbolicLinkKey,NSURLContentTypeKey] error:nil];
        if ([v[NSURLIsRegularFileKey] boolValue] && ![v[NSURLIsSymbolicLinkKey] boolValue] &&
            ([v[NSURLContentTypeKey] conformsToType:UTTypeText] || [@[@"log",@"md",@"ini",@"conf",@"txt"] containsObject:url.pathExtension.lowercaseString])) [out addObject:url];
    }
    return [out sortedArrayUsingComparator:^NSComparisonResult(NSURL *a,NSURL *b){return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];}];
}
static NSString *CTMerge(NSArray *urls,NSError **error) {
    NSMutableArray *parts=[NSMutableArray array];
    for (NSURL *url in urls) {
        NSData *bytes=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
        if (!bytes) return nil;
        CTTextFormat format;
        NSString *s=CTDecodeText(bytes,0,CTEncodingHint(url),&format);
        if (!s || [s containsString:@"\0"]) {
            if (error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{NSURLErrorKey:url}];
            return nil;
        }
        [parts addObject:s];
    }
    return [parts componentsJoinedByString:@"\n\n"];
}
static NSURL *CTCreateTXT(NSURL *folder,NSError **error) {
    for (NSUInteger i=1;i<=10000;i++) {
        NSString *name=i==1?@"Untitled.txt":[NSString stringWithFormat:@"Untitled %lu.txt",i];
        NSURL *url=[folder URLByAppendingPathComponent:name];
        NSError *failure=nil;
        if ([NSData.data writeToURL:url options:NSDataWritingWithoutOverwriting error:&failure]) return url;
        if (failure.code!=NSFileWriteFileExistsError) { if (error) *error=failure; return nil; }
    }
    return nil;
}
static NSArray *CTFormats(void) { return @[@"txt",@"md",@"log",@"json",@"csv",@"xml",@"yaml",@"html"]; }
@implementation CTApplicationDelegate (Integration)
// Only intercept custom URL events. Implementing application:openURLs:
// makes AppKit bypass application:openFiles: for document batches, causing
// every background tab to be presented and laid out during launch.
- (void)handleCommandURL:(NSAppleEventDescriptor *)event reply:(NSAppleEventDescriptor *)reply {
    NSString *value=[event paramDescriptorForKeyword:keyDirectObject].stringValue;
    NSURL *url=value.length?[NSURL URLWithString:value]:nil;
    if (![url.scheme.lowercaseString isEqual:@"bettertextedit"] || ![url.host.lowercaseString isEqual:@"new"]) return;
    [self interruptWelcome];
    [self newWindowForTab:nil];
}
- (void)finderAction:(NSPasteboard *)pb userData:(NSString *)action error:(NSString **)message {
    [self interruptWelcome];
    NSArray *urls=CTServiceFiles(pb);
    NSError *error=nil;
    if ([action isEqual:@"new"] && urls.count==1) {
        NSURL *url=CTCreateTXT(urls.firstObject,&error);
        urls=url?@[url]:@[];
    } else if ([action isEqual:@"folder"] && urls.count==1) {
        urls=CTFolderFiles(urls.firstObject,&error);
        if (urls.count>25) {
            NSAlert *a=[NSAlert new]; a.messageText=[NSString stringWithFormat:@"%@ (%lu)",CTLocalized(@"Open Folder as Tabs"),urls.count];
            [a addButtonWithTitle:CTLocalized(@"Cancel")]; [a addButtonWithTitle:CTLocalized(@"Open…")];
            if ([a runModal]!=NSAlertSecondButtonReturn) return;
        }
    } else if ([action isEqual:@"merge"] && urls.count) {
        NSString *s=CTMerge(urls,&error);
        if (s) {
            CTTextDocument *d=(id)[NSDocumentController.sharedDocumentController openUntitledDocumentAndDisplay:YES error:&error];
            if (d) { [d.editor.textView insertText:s replacementRange:NSMakeRange(0,0)]; [NSApp activate]; return; }
        }
        urls=@[];
    } else if (![action isEqual:@"open"]) urls=@[];
    if (!urls.count) { if (message) *message=error.localizedDescription ?: CTLocalized(@"No matches"); return; }
    [NSApp activate];
    [self openPaths:[urls valueForKey:@"path"] replyingTo:nil];
}
- (void)quickEdit:(NSPasteboard *)pb userData:(NSString *)action error:(NSString **)message {
    [self interruptWelcome];
    NSString *s=[pb stringForType:NSPasteboardTypeString];
    if (!s) return;
    if ([action isEqual:@"drop"]) {
        CTTextDocument *d=(id)[NSDocumentController.sharedDocumentController openUntitledDocumentAndDisplay:YES error:nil];
        [d.editor.textView insertText:s replacementRange:NSMakeRange(0,0)];
        [NSApp activate]; return;
    }
    NSAlert *a=[NSAlert new];
    a.messageText=CTLocalized(@"Quick Edit");
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,580,310)];
    scroll.hasVerticalScroller=YES;
    NSTextView *tv=[[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    tv.minSize=NSMakeSize(0,NSHeight(scroll.contentView.bounds));
    tv.maxSize=NSMakeSize(CGFLOAT_MAX,CGFLOAT_MAX);
    tv.verticallyResizable=YES; tv.horizontallyResizable=NO;
    tv.autoresizingMask=NSViewWidthSizable;
    tv.textContainer.widthTracksTextView=YES;
    tv.richText=NO; tv.allowsUndo=YES; tv.textContainerInset=NSMakeSize(6,6);
    tv.font=[NSFont userFixedPitchFontOfSize:15]; tv.string=s;
    scroll.documentView=tv; a.accessoryView=scroll;
    [a addButtonWithTitle:CTLocalized(@"Apply")]; [a addButtonWithTitle:CTLocalized(@"Cancel")];
    a.window.initialFirstResponder=tv;
    [NSApp activate];
    if ([a runModal]==NSAlertFirstButtonReturn) s=tv.string;
    else { if (message) *message=CTLocalized(@"Cancel"); return; }
    [pb clearContents]; [pb setString:s forType:NSPasteboardTypeString];
}
- (void)updateMenuIcon {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"MenuIcon"]) {
        if (self.menuIcon) [NSStatusBar.systemStatusBar removeStatusItem:self.menuIcon];
        self.menuIcon=nil; return;
    }
    if (self.menuIcon) return;
    self.menuIcon=[NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.menuIcon.button.image=[NSImage imageWithSystemSymbolName:@"square.and.pencil" accessibilityDescription:@"BetterTextEdit"];
    NSMenu *m=[NSMenu new];
    CTItem(m,CTLocalized(@"New"),@selector(newWindowForTab:),@"",0,self);
    CTItem(m,CTLocalized(@"New Markdown Document"),@selector(newMarkdownDocument:),@"",0,self);
    CTItem(m,CTLocalized(@"Open…"),@selector(openDocument:),@"",0,NSDocumentController.sharedDocumentController);
    CTItem(m,CTLocalized(@"Reopen Closed Tab"),@selector(reopenTab:),@"",0,self);
    CTSeparator(m);
    CTItem(m,CTLocalized(@"Settings…"),@selector(showSettings:),@"",0,self);
    CTItem(m,CTLocalized(@"Quit BetterTextEdit"),@selector(quit:),@"",0,self);
    self.menuIcon.menu=m;
}
- (void)refreshFormat:(NSButton *)box {
    UTType *type=[UTType typeWithFilenameExtension:box.title];
    NSURL *handler=type?[NSWorkspace.sharedWorkspace URLForApplicationToOpenContentType:type]:nil;
    BOOL ours=[handler isEqual:NSBundle.mainBundle.bundleURL];
    NSString *key=[@"PreviousHandler." stringByAppendingString:type.identifier ?: @""];
    box.toolTip=handler.lastPathComponent;
    box.enabled=type && !type.dynamic && (!ours || [NSUserDefaults.standardUserDefaults URLForKey:key]!=nil);
    box.state=ours;
}
- (void)changeFormat:(NSButton *)box {
    [self changeFormat:box completion:nil];
}
- (void)changeFormat:(NSButton *)box completion:(void (^)(void))completion {
    UTType *type=[UTType typeWithFilenameExtension:box.title];
    if (!type || type.dynamic) { [self refreshFormat:box]; if (completion) completion(); return; }
    NSWorkspace *ws=NSWorkspace.sharedWorkspace;
    NSURL *app=NSBundle.mainBundle.bundleURL;
    NSUserDefaults *prefs=NSUserDefaults.standardUserDefaults;
    NSString *key=[@"PreviousHandler." stringByAppendingString:type.identifier];
    NSURL *previous=[ws URLForApplicationToOpenContentType:type];
    BOOL restore=box.state==NSControlStateValueOff;
    NSURL *target=restore?[prefs URLForKey:key]:app;
    if (!target || [previous isEqual:target] || (restore && ![previous isEqual:app])) {
        [self refreshFormat:box]; if (completion) completion(); return;
    }
    box.enabled=NO;
    [ws setDefaultApplicationAtURL:target toOpenContentType:type completionHandler:^(NSError *err){
        dispatch_async(dispatch_get_main_queue(),^{
            if (!err) {
                if (restore) [prefs removeObjectForKey:key];
                else if (previous) [prefs setURL:previous forKey:key];
            }
            [self refreshFormat:box];
            if (err && !([err.domain isEqual:NSCocoaErrorDomain] && err.code==NSUserCancelledError)) [NSApp presentError:err];
            if (completion) completion();
        });
    }];
}
- (NSView *)integrationControls {
    NSView *body=[[NSView alloc] initWithFrame:NSMakeRect(0,0,410,126)];
    NSArray *formats=CTFormats();
    for (NSUInteger i=0;i<formats.count;i++) {
        NSButton *b=[NSButton checkboxWithTitle:formats[i] target:self action:@selector(changeFormat:)];
        b.frame=NSMakeRect(i%4*101,94-(i/4)*30,100,26);
        [self refreshFormat:b];
        [body addSubview:b];
    }
    NSButton *icon=[NSButton checkboxWithTitle:CTLocalized(@"Show in Menu Bar") target:self action:@selector(integrationToggle:)];
    icon.identifier=@"MenuIcon";
    icon.state=[NSUserDefaults.standardUserDefaults boolForKey:icon.identifier];
    icon.frame=NSMakeRect(0,10,410,26);
    [body addSubview:icon];
    return body;
}
- (void)integrationSettings:(id)sender {
    NSAlert *a=[NSAlert new]; a.messageText=CTLocalized(@"System Integration");
    a.informativeText=[NSString stringWithFormat:@"%@\n%@\n%@",CTLocalized(@"Default editor for selected formats"),
        CTLocalized(@"Suggested: TXT, MD, LOG, JSON, CSV, XML, YAML"), CTLocalized(@"Check to assign. Uncheck to restore the previous app.")];
    a.accessoryView=[self integrationControls];
    [a addButtonWithTitle:CTLocalized(@"Done")];
    [a runModal];
}
- (void)integrationToggle:(NSButton *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state forKey:sender.identifier];
    [self updateMenuIcon];
}
@end
