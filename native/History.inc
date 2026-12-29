static dispatch_queue_t CTHistoryQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once,^{queue=dispatch_queue_create("local.bte.history",DISPATCH_QUEUE_SERIAL);});
    return queue;
}
#include <sys/stat.h>

static NSURL *CTHistoryRoot(void) {
    NSURL *base=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    base=[base URLByAppendingPathComponent:NSBundle.mainBundle.bundleIdentifier ?: @"local.ct.test"];
    return [base URLByAppendingPathComponent:@"History" isDirectory:YES];
}

static NSString *CTHistoryKey(NSString *value) {
    NSData *digest=CTDigest([value dataUsingEncoding:NSUTF8StringEncoding]);
    return [[digest base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
}

static NSString *CTHistoryIdentity(NSURL *url) {
    struct stat status;
    if (!url.isFileURL || stat(url.fileSystemRepresentation,&status) || !S_ISREG(status.st_mode) ||
        status.st_birthtimespec.tv_sec<=0 || !status.st_ino) return nil;
    NSString *volume;
    [url getResourceValue:&volume forKey:NSURLVolumeUUIDStringKey error:nil];
    return CTHistoryKey([NSString stringWithFormat:@"%@:%llu:%lld:%ld",
        volume ?: [NSString stringWithFormat:@"device:%d",status.st_dev],status.st_ino,
        (long long)status.st_birthtimespec.tv_sec,status.st_birthtimespec.tv_nsec]);
}

static NSURL *CTHistoryFolderForIdentity(NSString *identity) {
    return identity ? [CTHistoryRoot() URLByAppendingPathComponent:[@"file-" stringByAppendingString:identity]
        isDirectory:YES] : nil;
}

static NSURL *CTPathHistoryFolder(NSURL *url) {
    NSString *key=CTHistoryKey(url.standardizedURL.path);
    return [CTHistoryRoot() URLByAppendingPathComponent:key isDirectory:YES];
}

static void CTHistoryContinue(NSString *identity, NSURL *url) {
    NSString *next=CTHistoryIdentity(url);
    if (!identity || !next || [identity isEqual:next]) return;
    dispatch_async(CTHistoryQueue(), ^{
        NSURL *from=CTHistoryFolderForIdentity(identity);
        NSURL *to=CTHistoryFolderForIdentity(next);
        NSError *error=nil;
        if (![NSFileManager.defaultManager moveItemAtURL:from toURL:to error:&error] &&
            !([error.domain isEqual:NSCocoaErrorDomain] &&
              (error.code==NSFileNoSuchFileError || error.code==NSFileReadNoSuchFileError)))
            NSLog(@"BetterTextEdit: could not carry history forward after save (%@/%ld)",error.domain,(long)error.code);
    });
}

static NSArray *CTFiles(NSURL *folder) {
    if (!folder) return @[];
    NSArray *names=[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:nil];
    return [[names filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF ENDSWITH '.plist'"]]
        sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b){return [b compare:a];}];
}
static NSDictionary *CTVersion(id entry) {
    NSDictionary *d;
    if ([entry isKindOfClass:NSDictionary.class]) d=entry;
    else if ([entry isKindOfClass:NSURL.class]) d=[NSDictionary dictionaryWithContentsOfURL:entry];
    else return nil;
    return [d[@"text"] isKindOfClass:NSString.class] && [d[@"date"] isKindOfClass:NSDate.class] ? d : nil;
}
static NSArray *CTHistoryEntries(NSURL *folder) {
    if (!folder) return @[];
    NSMutableArray *entries=[NSMutableArray array];
    dispatch_sync(CTHistoryQueue(),^{
        for (NSString *name in CTFiles(folder)) [entries addObject:[folder URLByAppendingPathComponent:name]];
    });
    return entries;
}

static NSURL *CTDocumentHistoryFolder(CTTextDocument *document) {
    // An open editor still owns its original history when the path is removed
    // or replaced. Reloading or opening the replacement binds a new identity.
    NSString *identity=document.historyIdentity ?: CTHistoryIdentity(document.fileURL);
    return CTHistoryFolderForIdentity(identity);
}

@implementation CTTextDocument (History)
- (void)snapshot {
    if (!self.editor) return;
    NSString *text=[self.editor.sourceText copy];
    NSDictionary *version=@{@"text":text,@"date":NSDate.date};
    if (!CTSavedDocument(self)) {
        if (!self.draftHistory) self.draftHistory=[NSMutableArray array];
        if (![self.draftHistory.firstObject[@"text"] isEqual:text]) [self.draftHistory insertObject:version atIndex:0];
        if (self.draftHistory.count>30) [self.draftHistory removeLastObject];
        return;
    }
    NSURL *folder=CTDocumentHistoryFolder(self);
    if (!folder) return;
    dispatch_async(CTHistoryQueue(), ^{
        @autoreleasepool {
            NSFileManager *fm=NSFileManager.defaultManager;
            NSError *error=nil;
            if (![fm createDirectoryAtURL:folder withIntermediateDirectories:YES
                attributes:@{NSFilePosixPermissions:@0700} error:&error]) {
                NSLog(@"BetterTextEdit: could not prepare history (%@/%ld)",error.domain,(long)error.code);
                return;
            }
            NSArray *names=CTFiles(folder);
            if (names.count && [CTVersion([folder URLByAppendingPathComponent:names.firstObject])[@"text"] isEqual:text]) return;
            NSString *name=[NSString stringWithFormat:@"%020.6f-%@.plist",NSDate.date.timeIntervalSince1970,NSUUID.UUID.UUIDString];
            NSData *bytes=[NSPropertyListSerialization dataWithPropertyList:version format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
            if (![bytes writeToURL:[folder URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:&error]) {
                NSLog(@"BetterTextEdit: could not write history (%@/%ld)",error.domain,(long)error.code);
                return;
            }
            for (NSUInteger i=29;i<names.count;i++)
                [fm removeItemAtURL:[folder URLByAppendingPathComponent:names[i]] error:nil];
        }
    });
}
- (NSArray *)history {
    if (!CTSavedDocument(self)) return self.draftHistory.copy ?: @[];
    return CTHistoryEntries(CTDocumentHistoryFolder(self));
}
- (void)restoreSnapshot:(id)entry newTab:(BOOL)newTab {
    if (!newTab && [entry isKindOfClass:NSURL.class] &&
        ![[(NSURL *)entry URLByDeletingLastPathComponent] isEqual:CTDocumentHistoryFolder(self)]) {
        NSBeep();
        return;
    }
    NSString *text=CTVersion(entry)[@"text"];
    if (!text) { NSBeep(); return; }
    CTTextDocument *d=self;
    if (newTab) d=(id)[NSDocumentController.sharedDocumentController openUntitledDocumentAndDisplay:YES error:nil];
    else [self snapshot];
    if (!d) return;
    BOOL md=self.editor.markdownMode;
    d.editor.markdownMode=NO;
    NSTextView *tv=d.editor.textView;
    [tv insertText:text replacementRange:NSMakeRange(0,tv.string.length)];
    d.editor.markdownMode=md;
}
- (void)previewVersion:(NSPopUpButton *)menu {
    NSTextView *preview=(id)[(NSScrollView *)menu.superview.subviews.firstObject documentView];
    preview.string=CTVersion(menu.selectedItem.representedObject)[@"text"] ?: CTLocalized(@"Unavailable");
    [preview scrollRangeToVisible:NSMakeRange(0,0)];
}
- (void)showHistoryEntries:(NSArray *)entries archived:(BOOL)archived legacy:(NSArray *)legacy {
    NSAlert *a=[NSAlert new]; a.messageText=self.displayName;
    a.informativeText=CTLocalized(@"Local text history · newest first");
    NSView *body=[[NSView alloc] initWithFrame:NSMakeRect(0,0,600,390)];
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,600,350)];
    scroll.hasVerticalScroller=YES;
    NSTextView *preview=[[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    preview.editable=NO; scroll.documentView=preview;
    [body addSubview:scroll];
    NSPopUpButton *menu=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,356,600,30)];
    [body addSubview:menu];
    for (id entry in entries) {
        NSDate *date=[entry isKindOfClass:NSURL.class]?[NSFileManager.defaultManager attributesOfItemAtPath:[entry path] error:nil].fileModificationDate:CTVersion(entry)[@"date"];
        if (!date) continue;
        [menu addItemWithTitle:[NSString stringWithFormat:@"%ld · %@",menu.numberOfItems+1,[NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle timeStyle:NSDateFormatterMediumStyle]]];
        menu.lastItem.representedObject=entry;
    }
    if (!menu.numberOfItems && !legacy.count) { NSBeep(); return; }
    menu.target=self; menu.action=@selector(previewVersion:); [self previewVersion:menu];
    a.accessoryView=body;
    [a addButtonWithTitle:CTLocalized(@"Cancel")];
    [a addButtonWithTitle:CTLocalized(@"Open in New Tab")].enabled=menu.numberOfItems>0;
    if (!archived) [a addButtonWithTitle:CTLocalized(@"Restore")].enabled=menu.numberOfItems>0;
    if (legacy.count) [a addButtonWithTitle:CTLocalized(@"Previous Path-Based History…")];
    NSInteger r=[a runModal];
    if (r==NSAlertSecondButtonReturn || (!archived && r==NSAlertThirdButtonReturn)) {
        [self restoreSnapshot:menu.selectedItem.representedObject newTab:r==NSAlertSecondButtonReturn];
    } else if (legacy.count && r==NSAlertThirdButtonReturn+1) {
        NSAlert *warning=[NSAlert new];
        warning.messageText=CTLocalized(@"Open previous path-based history?");
        warning.informativeText=CTLocalized(@"These versions were stored by path and may belong to a different file.");
        [warning addButtonWithTitle:CTLocalized(@"Cancel")];
        [warning addButtonWithTitle:CTLocalized(@"Previous Path-Based History…")];
        if ([warning runModal]==NSAlertSecondButtonReturn) [self showHistoryEntries:legacy archived:YES legacy:nil];
    }
}
- (void)showHistory:(id)sender {
    [self snapshot];
    NSArray *legacy=CTSavedDocument(self) ? CTHistoryEntries(CTPathHistoryFolder(self.fileURL)) : nil;
    [self showHistoryEntries:self.history archived:NO legacy:legacy];
}
@end
