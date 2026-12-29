// Session order is window group order, then tab order within each group.
static BOOL CTSessionEnabled(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:@"RestoreSession"];
}
static NSURL *CTSessionURL(void) {
    NSURL *base=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[base URLByAppendingPathComponent:NSBundle.mainBundle.bundleIdentifier ?: @"local.ct.test"] URLByAppendingPathComponent:@"Session.plist"];
}
static void CTSessionStoreDraft(NSMutableDictionary *tab, CTTextDocument *document) {
    if (document.recoveryOrigin && !CTSavedDocument(document)) tab[@"recovered"]=document.recoveryOrigin;
    tab[@"text"]=document.editor.sourceText;
    tab[@"scripts"]=document.editor.scripts ?: @{};
    tab[@"metadata"]=document.metadata ?: @{};
    if (document.draftName) tab[@"name"]=document.draftName;
    NSMutableDictionary *styles=[NSMutableDictionary dictionary];
    NSDictionary *alignments=document.editor.paragraphAlignments;
    for (NSNumber *key in alignments) styles[key.stringValue]=alignments[key];
    tab[@"styles"]=styles;
}

static void CTSessionStorePosition(NSMutableDictionary *tab, CTTextDocument *document) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"RememberPosition"]) return;
    if (tab[@"path"]) {
        NSData *digest=document.diskDigest;
        if (!digest) return;
        tab[@"content"]=digest;
    }
    tab[@"position"]=document.editor.readingPosition;
}

static void CTSessionUpdateQuitTab(NSMutableDictionary *tab, CTTextDocument *document) {
    if (!tab) return;
    for (NSString *key in tab.allKeys)
        if (![key isEqual:@"pin"] && ![key isEqual:@"selected"]) [tab removeObjectForKey:key];
    tab[@"md"]=@(document.editor.markdownMode);
    tab[@"folds"]=document.editor.foldedHeadings;
    if (CTSavedDocument(document)) {
        tab[@"path"]=document.fileURL.path;
        if (!document.isDocumentEdited && !document.hasUnautosavedChanges) CTSessionStorePosition(tab,document);
    } else if ([NSUserDefaults.standardUserDefaults boolForKey:@"RestoreDrafts"]) {
        CTSessionStoreDraft(tab,document);
        CTSessionStorePosition(tab,document);
    }
}

static NSArray *CTSessionCollect(NSArray *documents, NSMapTable *quitTabs) {
    NSMutableArray *groups=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    BOOL restoreDrafts=[NSUserDefaults.standardUserDefaults boolForKey:@"RestoreDrafts"];
    for (CTTextDocument *doc in documents) {
        NSWindow *front=doc.windowControllers.firstObject.window;
        if (!front || [seen containsObject:front]) continue;
        front=front.tabGroup.selectedWindow ?: front;
        NSMutableArray *tabs=[NSMutableArray array];
        for (CTDocumentWindow *w in front.tabGroup.windows ?: @[front]) {
            [seen addObject:w];
            CTTextDocument *d=w.windowController.document;
            if (![d isKindOfClass:CTTextDocument.class] || ![documents containsObject:d]) continue;
            NSMutableDictionary *tab=[@{@"pin":@(w.pinned),@"selected":@(w==front),@"md":@(d.editor.markdownMode)} mutableCopy];
            if (quitTabs) {
                // Keep one slot per window even if an untitled draft can only
                // enter the final session after being saved during review.
                [quitTabs setObject:tab forKey:d];
                [tabs addObject:tab];
                continue;
            }
            if (d.editor.foldedHeadings.count) tab[@"folds"]=d.editor.foldedHeadings;
            if (CTSavedDocument(d)) tab[@"path"]=d.fileURL.path;
            if (tab[@"path"] && (d.isDocumentEdited || d.hasUnautosavedChanges)) {
                // A crash copy must never overwrite a file modified outside the editor.
                [tabs addObject:[tab copy]];
                [tab removeObjectForKey:@"path"];
                tab[@"recovered"]=d.fileURL.lastPathComponent;
            } else if (tab[@"path"]) {
                CTSessionStorePosition(tab,d);
                [tabs addObject:tab];
                continue;
            }
            if (!tab[@"recovered"] && !d.recoveryOrigin && !restoreDrafts) continue;
            CTSessionStoreDraft(tab,d);
            CTSessionStorePosition(tab,d);
            [tabs addObject:tab];
        }
        if (tabs.count) [groups addObject:@{@"tabs":tabs,@"frame":NSStringFromRect(front.frame),@"main":@(front==NSApp.mainWindow)}];
    }
    return groups;
}

static NSArray *CTSessionSnapshot(NSArray *documents) {
    return CTSessionCollect(documents,nil);
}

static NSURL *CTBackupURL(void) { return [CTSessionURL() URLByAppendingPathExtension:@"previous"]; }

static NSData *CTDigest(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_CTX state;
    CC_SHA256_Init(&state);
    for (NSUInteger offset=0;offset<data.length;) {
        CC_LONG size=(CC_LONG)MIN(data.length-offset,UINT32_MAX);
        CC_SHA256_Update(&state,(const char *)data.bytes+offset,size);
        offset+=size;
    }
    CC_SHA256_Final(hash,&state);
    return [NSData dataWithBytes:hash length:sizeof(hash)];
}

static BOOL CTSessionNumber(id value) {
    return [value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]);
}

static BOOL CTSessionUnsigned(id value, NSUInteger maximum) {
    if (!CTSessionNumber(value)) return NO;
    double number=[value doubleValue];
    return number>=0 && floor(number)==number && [value unsignedLongLongValue]<=maximum;
}

static BOOL CTSessionPosition(id value) {
    if (![value isKindOfClass:NSDictionary.class]) return NO;
    return CTSessionUnsigned(value[@"caret"],NSUIntegerMax) && CTSessionUnsigned(value[@"anchor"],NSUIntegerMax) &&
        CTSessionNumber(value[@"x"]) && CTSessionNumber(value[@"y"]) && CTSessionNumber(value[@"markdown"]) &&
        (!value[@"markupAnchor"] || CTSessionUnsigned(value[@"markupAnchor"],NSUIntegerMax));
}

static NSDictionary *CTSessionTab(id input) {
    if (![input isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *tab=[input mutableCopy];
    if (![tab[@"path"] isKindOfClass:NSString.class] || ![tab[@"path"] isAbsolutePath]) [tab removeObjectForKey:@"path"];
    if (![tab[@"text"] isKindOfClass:NSString.class]) [tab removeObjectForKey:@"text"];
    if (!tab[@"path"] && !tab[@"text"]) return nil;
    for (NSString *key in @[@"recovered",@"name"])
        if (tab[key] && ![tab[key] isKindOfClass:NSString.class]) [tab removeObjectForKey:key];
    for (NSString *key in @[@"pin",@"selected",@"md"])
        if (tab[key] && !CTSessionNumber(tab[key])) [tab removeObjectForKey:key];

    NSArray *folds=[tab[@"folds"] isKindOfClass:NSArray.class] ? tab[@"folds"] : nil;
    for (id fold in folds) if (!CTSessionUnsigned(fold,UINT32_MAX)) { folds=nil; break; }
    if (!folds) [tab removeObjectForKey:@"folds"];
    if (!CTSessionPosition(tab[@"position"])) [tab removeObjectForKey:@"position"];
    if (![tab[@"content"] isKindOfClass:NSData.class] || [tab[@"content"] length]!=CC_SHA256_DIGEST_LENGTH)
        [tab removeObjectForKey:@"content"];

    NSString *text=tab[@"text"];
    for (NSString *field in @[@"metadata",@"styles",@"scripts"]) {
        NSDictionary *items=[tab[field] isKindOfClass:NSDictionary.class] ? tab[field] : nil;
        NSMutableDictionary *valid=[NSMutableDictionary dictionary];
        for (NSString *key in items) {
            id value=items[key];
            if ([field isEqual:@"metadata"]) {
                if ([value isKindOfClass:NSString.class]) valid[key]=value;
            } else if ([field isEqual:@"styles"]) {
                if (key.length>20) continue;
                NSUInteger offset=key.longLongValue;
                if ([key isEqual:[@(offset) stringValue]] && offset<=text.length &&
                    [text paragraphRangeForRange:NSMakeRange(offset,0)].location==offset &&
                    CTSessionUnsigned(value,NSTextAlignmentJustified)) valid[key]=value;
            } else {
                if (key.length>64) continue;
                NSRange range=NSRangeFromString(key);
                if (range.length && range.location<=text.length && range.length<=text.length-range.location &&
                    !CFStringIsSurrogateLowCharacter([text characterAtIndex:range.location]) &&
                    !CFStringIsSurrogateHighCharacter([text characterAtIndex:NSMaxRange(range)-1]) &&
                    [NSStringFromRange(range) isEqual:key] && ([value isEqual:@1] || [value isEqual:@(-1)])) valid[key]=value;
            }
        }
        if (items) tab[field]=valid;
        else [tab removeObjectForKey:field];
    }
    return tab;
}

static NSArray *CTDecodeSession(NSData *bytes) {
    if (!bytes) return nil;
    id root=[NSPropertyListSerialization propertyListWithData:bytes options:0 format:nil error:nil];
    if ([root isKindOfClass:NSDictionary.class]) {
        NSData *payload=root[@"data"];
        if (![payload isKindOfClass:NSData.class] || ![CTDigest(payload) isEqual:root[@"digest"]]) return nil;
        root=[NSPropertyListSerialization propertyListWithData:payload options:0 format:nil error:nil];
    }
    if (![root isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *groups=[NSMutableArray array];
    for (id input in root) {
        if (![input isKindOfClass:NSDictionary.class] || ![input[@"tabs"] isKindOfClass:NSArray.class]) continue;
        NSMutableArray *tabs=[NSMutableArray array];
        for (id item in input[@"tabs"]) {
            NSDictionary *tab=CTSessionTab(item);
            if (tab) [tabs addObject:tab];
        }
        if (tabs.count || ![input[@"tabs"] count]) {
            NSMutableDictionary *group=[input mutableCopy];
            group[@"tabs"]=tabs;
            if (![group[@"frame"] isKindOfClass:NSString.class]) [group removeObjectForKey:@"frame"];
            if (!CTSessionNumber(group[@"main"])) [group removeObjectForKey:@"main"];
            [groups addObject:group];
        }
    }
    return groups.count || ![root count] ? groups : nil;
}

static NSArray *CTReadSnapshot(NSURL *url) {
    return CTDecodeSession([NSData dataWithContentsOfURL:url]);
}

static NSArray *CTLatestSession(void) {
    return CTReadSnapshot(CTSessionURL()) ?: CTReadSnapshot(CTBackupURL());
}

static BOOL CTWriteSessionCopies(NSArray *groups, BOOL replaceBackup, NSError **error) {
    NSURL *url=CTSessionURL();
    NSFileManager *fm=NSFileManager.defaultManager;
    if (![fm createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:groups format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if (!data) return NO;
    NSData *packet=[NSPropertyListSerialization dataWithPropertyList:@{@"data":data,@"digest":CTDigest(data)}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if (!packet) return NO;
    NSURL *backup=CTBackupURL();
    NSData *previous=replaceBackup ? packet : [NSData dataWithContentsOfURL:url];
    if (replaceBackup || CTDecodeSession(previous)) {
        NSError *backupError=nil;
        if (![previous writeToURL:backup options:NSDataWritingAtomic error:&backupError]) {
            if (replaceBackup) { if (error) *error=backupError; return NO; }
            // A blocked backup must not prevent a newer primary checkpoint.
            NSLog(@"BetterTextEdit: could not rotate session backup (%@/%ld)",backupError.domain,(long)backupError.code);
        }
    }
    if (![packet writeToURL:url options:NSDataWritingAtomic error:error]) return NO;
    // Both files now exclude closed documents. An unsuccessful removal cannot revive one.
    if (replaceBackup) [fm removeItemAtURL:backup error:nil];
    return YES;
}

static BOOL CTWriteSession(NSArray *groups, NSError **error) {
    return CTWriteSessionCopies(groups,NO,error);
}

static dispatch_queue_t CTSessionQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once,^{ queue=dispatch_queue_create("local.ct.session",DISPATCH_QUEUE_SERIAL); });
    return queue;
}
static BOOL CTQuitting;
static NSArray *CTLastSnapshot;
static NSArray *CTPendingSnapshot;
static BOOL CTSessionWriterRunning;

static void CTScheduleSessionWrite(NSArray *groups) {
    dispatch_queue_t queue=CTSessionQueue();
    @synchronized (queue) {
        CTPendingSnapshot=groups;
        if (CTSessionWriterRunning) return;
        CTSessionWriterRunning=YES;
    }
    dispatch_async(queue, ^{
        for (;;) {
            @autoreleasepool {
                NSArray *pending;
                @synchronized (queue) {
                    pending=CTPendingSnapshot;
                    CTPendingSnapshot=nil;
                    if (!pending) { CTSessionWriterRunning=NO; return; }
                }
                NSError *error=nil;
                if (!CTWriteSession(pending,&error)) {
                    NSLog(@"BetterTextEdit: could not checkpoint session (%@/%ld)",error.domain,(long)error.code);
                    __weak NSArray *failed=pending;
                    dispatch_async(dispatch_get_main_queue(),^{ if (CTLastSnapshot==failed) CTLastSnapshot=nil; });
                }
            }
        }
    });
}

static BOOL CTCommitSession(NSArray *groups, BOOL replaceBackup, NSError **error) {
    dispatch_queue_t queue=CTSessionQueue();
    @synchronized (queue) { CTPendingSnapshot=nil; }
    __block BOOL written;
    __block NSError *failure;
    dispatch_sync(queue, ^{ written=CTWriteSessionCopies(groups,replaceBackup,&failure); });
    CTLastSnapshot=written ? groups : nil;
    if (!written && error) *error=failure;
    return written;
}

static void CTCheckpoint(BOOL discard) {
    if (CTQuitting || !CTSessionEnabled()) return;
    NSArray *groups=CTSessionSnapshot(NSDocumentController.sharedDocumentController.documents);
    if (!discard && [groups isEqual:CTLastSnapshot]) return;
    if (discard) {
        NSError *error=nil;
        if (!CTCommitSession(groups,YES,&error))
            NSLog(@"BetterTextEdit: could not checkpoint closed documents (%@/%ld)",error.domain,(long)error.code);
    } else {
        CTLastSnapshot=groups;
        CTScheduleSessionWrite(groups);
    }
}

static BOOL CTCommitDraftDiscard(CTTextDocument *document, NSError **error) {
    if (!CTSessionEnabled()) return YES;
    NSMutableArray *documents=[NSDocumentController.sharedDocumentController.documents mutableCopy];
    [documents removeObjectIdenticalTo:document];
    return CTCommitSession(CTSessionSnapshot(documents),YES,error);
}

static void CTRestoreSession(NSArray *groups) {
    NSDocumentController *dc=NSDocumentController.sharedDocumentController;
    NSWindow *main=nil;
    for (NSDictionary *group in groups) {
        NSWindow *first=nil,*last=nil,*selected=nil;
        for (NSDictionary *tab in group[@"tabs"]) {
            CTTextDocument *d=nil;
            if (tab[@"path"]) {
                NSURL *url=[NSURL fileURLWithPath:tab[@"path"]];
                if ([dc documentForURL:url]) continue;
                NSString *type=[dc typeForContentsOfURL:url error:nil];
                if (type) d=[dc makeDocumentWithContentsOfURL:url ofType:type error:nil];
            } else if (tab[@"text"] && (tab[@"recovered"] || [NSUserDefaults.standardUserDefaults boolForKey:@"RestoreDrafts"])) {
                d=[[CTTextDocument alloc] initWithType:[tab[@"md"] boolValue] ? CTMarkdownType : @"public.plain-text" error:nil];
                [d loadDraft:tab];
                if (tab[@"recovered"]) d.displayName=tab[@"recovered"];
            }
            if (!d) continue;
            [dc addDocument:d];
            [d makeWindowControllers];
            d.editor.foldedHeadings=tab[@"folds"];
            if (tab[@"md"]) d.editor.markdownMode=[tab[@"md"] boolValue];
            if ([NSUserDefaults.standardUserDefaults boolForKey:@"RememberPosition"] && tab[@"position"] &&
                (!tab[@"path"] || [tab[@"content"] isEqual:d.diskDigest]))
                [d.editor restoreReadingPosition:tab[@"position"]];
            if (tab[@"text"]) {
                [d updateAutomaticName];
                if (d.editor.sourceText.length || d.draftName || d.metadata.count) [d updateChangeCount:NSChangeDone];
            }
            CTDocumentWindow *w=(id)d.windowControllers.firstObject.window;
            if (!first) {
                first=w;
                w.tabbingMode=NSWindowTabbingModeDisallowed;
                NSRect frame=group[@"frame"] ? NSRectFromString(group[@"frame"]) : NSZeroRect;
                if (isfinite(frame.origin.x) && isfinite(frame.origin.y) && isfinite(frame.size.width) &&
                    isfinite(frame.size.height) && !NSIsEmptyRect(frame))
                    [w setFrame:[w constrainFrameRect:frame toScreen:w.screen] display:NO];
                [w orderFront:nil];
                w.tabbingMode=NSWindowTabbingModePreferred;
            } else [last addTabbedWindow:w ordered:NSWindowAbove];
            last=w;
            if ([tab[@"pin"] boolValue]) {
                // Pinned tabs already have the saved order, including manual moves.
                w.pinned=YES;
                w.tab.accessoryView=[NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"pin.fill" accessibilityDescription:CTLocalized(@"Pinned")]];
            }
            if ([tab[@"selected"] boolValue]) selected=w;
        }
        selected=selected ?: first;
        first.tabGroup.selectedWindow=selected;
        [selected makeKeyAndOrderFront:nil];
        [(CTDocumentWindow *)selected restoreEditorIfSelected];
        if ([group[@"main"] boolValue]) main=selected;
    }
    [main makeKeyAndOrderFront:nil];
}
static NSArray *CTQuittingSnapshot;
static NSMapTable *CTQuittingTabs;

static void CTCaptureSessionBeforeQuitClose(CTTextDocument *document) {
    if (!CTQuitting || !CTSessionEnabled()) return;
    if (!CTQuittingSnapshot) {
        NSArray *documents=NSDocumentController.sharedDocumentController.documents;
        CTQuittingTabs=[NSMapTable weakToStrongObjectsMapTable];
        CTQuittingSnapshot=CTSessionCollect(documents,CTQuittingTabs);
        for (CTTextDocument *open in documents)
            CTSessionUpdateQuitTab([CTQuittingTabs objectForKey:open],open);
    }
    // AppKit reviews and closes documents one at a time. A later Save As may
    // change a tab's path after the layout was captured at the first close.
    if (document) {
        CTSessionUpdateQuitTab([CTQuittingTabs objectForKey:document],document);
        [CTQuittingTabs removeObjectForKey:document];
    }
}

static void CTFinalizeSessionOnQuit(void) {
    if (!CTQuitting || !CTSessionEnabled()) return;
    CTCaptureSessionBeforeQuitClose(nil);
    for (NSDictionary *group in CTQuittingSnapshot) {
        NSMutableArray *tabs=group[@"tabs"];
        [tabs filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *tab, NSDictionary *bindings) {
            return tab[@"path"] || tab[@"text"];
        }]];
    }
    NSError *error=nil;
    if (!CTCommitSession(CTQuittingSnapshot,YES,&error))
        NSLog(@"BetterTextEdit: could not finalize session on quit (%@/%ld)",error.domain,(long)error.code);
}

@interface CTApplication : NSApplication
@end
@implementation CTApplication
- (void)terminate:(id)sender {
    if (CTQuitting) return;
    BOOL restore=CTSessionEnabled();
    if (restore) {
        NSError *error=nil;
        NSArray *groups=CTSessionSnapshot(NSDocumentController.sharedDocumentController.documents);
        // Keep crash recovery until AppKit has finished all save decisions.
        if (!CTCommitSession(groups,NO,&error)) {
            [self presentError:error];
            return;
        }
    }
    NSMutableArray *drafts=[NSMutableArray array];
    if (restore && [NSUserDefaults.standardUserDefaults boolForKey:@"RestoreDrafts"]) {
        for (CTTextDocument *d in NSDocumentController.sharedDocumentController.documents)
            if ((!d.fileURL || d.isDraft) && d.isDocumentEdited) {
                [drafts addObject:d];
                [d updateChangeCount:NSChangeCleared];
            }
    }
    CTQuitting=YES;
    [super terminate:sender];
    CTQuitting=NO;
    BOOL closedDuringReview=CTQuittingSnapshot!=nil;
    CTQuittingSnapshot=nil;
    CTQuittingTabs=nil;
    // AppKit returned instead of exiting (e.g. cancelled save review).
    for (CTTextDocument *d in drafts) if (d.windowControllers.count) [d updateChangeCount:NSChangeDone];
    if (restore) CTCheckpoint(closedDuringReview);
}
@end
