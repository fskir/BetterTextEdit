#import "App.m"

static NSUInteger failures;

#define EXPECT(condition, scenario) do { \
    BOOL passed = (condition); \
    fprintf(stderr, "%s %s\n", passed ? "PASS" : "FAIL", scenario); \
    failures += !passed; \
} while (0)

static NSData *Plist(id value) {
    return [NSPropertyListSerialization dataWithPropertyList:value
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
}

static NSArray *Groups(NSDictionary *tab) {
    return @[@{@"tabs":@[tab], @"frame":NSStringFromRect(NSMakeRect(10, 10, 720, 540)), @"main":@YES}];
}

static void TestSessionPackets(void) {
    NSURL *url = CTSessionURL();
    NSArray *valid = Groups(@{@"text":@"# recovery", @"md":@YES, @"pin":@YES, @"selected":@YES});
    EXPECT(CTWriteSession(valid, nil) && [CTLatestSession() isEqual:valid], "verified session round trip");
    EXPECT([Plist(valid) writeToURL:CTBackupURL() atomically:YES], "legacy session fixture written");
    EXPECT([@"truncated" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]
        && [CTLatestSession() isEqual:valid], "truncation falls back to original unwrapped session");
    NSData *bad = Plist(@{@"tabs":@"wrong root type"});
    EXPECT([Plist(@{@"data":bad, @"digest":CTDigest(bad)}) writeToURL:url atomically:YES]
        && [CTLatestSession() isEqual:valid], "wrapped session rejects non-array payload");
    bad = Plist(Groups(@{@"text":@"safe body", @"folds":@"invalid", @"scripts":@[@1]}));
    BOOL written = [Plist(@{@"data":bad, @"digest":CTDigest(bad)}) writeToURL:url atomically:YES];
    NSArray *tabs = CTLatestSession().firstObject[@"tabs"];
    NSDictionary *state = tabs.firstObject;
    EXPECT(written && [state[@"text"] isEqual:@"safe body"] && !state[@"folds"] && !state[@"scripts"],
        "invalid draft properties are rejected without discarding the text");
    NSDictionary *boundary=CTSessionTab(@{@"text":@"a😀b",@"scripts":@{@"{1, 1}":@1,@"{2, 1}":@(-1),@"{3, 1}":@1}});
    EXPECT([boundary[@"scripts"] count]==1 && [boundary[@"scripts"][@"{3, 1}"] isEqual:@1],
        "attributes cannot style only half of a surrogate pair");

    NSURL *profile = url.URLByDeletingLastPathComponent;
    NSURL *savedProfile = [profile URLByAppendingPathExtension:@"fixture"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    EXPECT([fm moveItemAtURL:profile toURL:savedProfile error:&error]
        && [@"file blocks support directory" writeToURL:profile atomically:YES encoding:NSUTF8StringEncoding error:&error],
        "session write obstruction fixture");
    error = nil;
    EXPECT(!CTWriteSession(valid, &error) && error, "session write error is returned");
    [fm removeItemAtURL:profile error:nil];
    EXPECT([fm moveItemAtURL:savedProfile toURL:profile error:nil], "session fixture restored");
}

static CTTextDocument *SyntheticDocument(NSURL *url, NSString *text) {
    CTTextDocument *doc = [[CTTextDocument alloc] initWithType:@"public.plain-text" error:nil];
    doc.fileURL = url;
    doc.editor = [[CTEditor alloc] initWithSourceText:text];
    return doc;
}

static BOOL ContainsVersion(NSArray *entries, NSString *text) {
    for (id entry in entries) if ([CTVersion(entry)[@"text"] isEqual:text]) return YES;
    return NO;
}

static NSURL *LegacyHistoryFolder(NSURL *file) {
    NSData *digest = CTDigest([file.standardizedURL.path dataUsingEncoding:NSUTF8StringEncoding]);
    NSString *key = [[digest base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [[CTSessionURL().URLByDeletingLastPathComponent URLByAppendingPathComponent:@"History"]
        URLByAppendingPathComponent:key isDirectory:YES];
}

static void TestHistorySave(NSURL *files) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *file = [files URLByAppendingPathComponent:@"saved-and-moved.txt"];
    NSURL *saveAs = [files URLByAppendingPathComponent:@"save-as.txt"];
    EXPECT([@"pre-save" writeToURL:file atomically:NO encoding:NSUTF8StringEncoding error:nil], "safe save fixture");
    CTTextDocument *document = [[CTTextDocument alloc] initWithContentsOfURL:file
        ofType:@"public.plain-text" error:nil];
    [document makeWindowControllers];
    [document snapshot];
    EXPECT(ContainsVersion(document.history, @"pre-save"), "real document open captures history");
    [document.editor replaceSourceText:@"new saved contents"];
    NSError *error = nil;
    EXPECT([document writeSafelyToURL:file ofType:document.fileType forSaveOperation:NSSaveOperation error:&error]
        && [[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil] isEqual:@"new saved contents"],
        "atomic save writes file");
    [document snapshot];
    EXPECT(ContainsVersion(document.history, @"pre-save") && ContainsVersion(document.history, @"new saved contents"),
        "atomic save carries original history forward");
    EXPECT([document writeSafelyToURL:saveAs ofType:document.fileType forSaveOperation:NSSaveAsOperation error:&error],
        "Save As writes separate file");
    document.fileURL = saveAs;
    [document snapshot];
    EXPECT(!ContainsVersion(document.history, @"pre-save") && ContainsVersion(document.history, @"new saved contents"),
        "Save As starts separate history");

    NSURL *legacy = LegacyHistoryFolder(saveAs);
    [fm createDirectoryAtURL:legacy withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *version = [legacy URLByAppendingPathComponent:@"0001.plist"];
    NSData *archived = Plist(@{@"date":NSDate.date, @"text":@"unverified path-based record"});
    EXPECT([archived writeToURL:version atomically:YES] && !ContainsVersion(document.history, @"unverified path-based record")
        && [[NSData dataWithContentsOfURL:version] isEqual:archived],
        "legacy history is preserved byte for byte and excluded from automatic history");

    EXPECT([fm removeItemAtURL:saveAs error:nil], "external delete fixture");
    [document.editor replaceSourceText:@"still-open editor"];
    [document snapshot];
    EXPECT(ContainsVersion(document.history, @"new saved contents") && ContainsVersion(document.history, @"still-open editor"),
        "open document retains its own history after external deletion");
    EXPECT([@"external replacement" writeToURL:saveAs atomically:NO encoding:NSUTF8StringEncoding error:nil], "external replacement fixture");
    CTTextDocument *replacement = [[CTTextDocument alloc] initWithContentsOfURL:saveAs ofType:@"public.plain-text" error:nil];
    [replacement makeWindowControllers];
    EXPECT(!ContainsVersion(replacement.history, @"still-open editor")
        && ContainsVersion(replacement.history, @"external replacement"),
        "reopened replacement sees only its own versions");
    [replacement close];
    [document close];
}

static void TestHistory(NSURL *files) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *file = [files URLByAppendingPathComponent:@"unique-source.txt"];
    NSURL *target = [files URLByAppendingPathComponent:@"renamed.md"];
    NSString *baseline = @"text specific to the original document";
    NSString *next = @"latest original document version";
    EXPECT([baseline writeToURL:file atomically:NO encoding:NSUTF8StringEncoding error:nil], "original file fixture");
    CTTextDocument *original = SyntheticDocument(file, baseline);
    [original snapshot];
    [original.editor replaceSourceText:next];
    [original snapshot];
    [original snapshot];
    EXPECT(original.history.count == 2 && ContainsVersion(original.history, baseline), "history deduplicates adjacent snapshots");
    EXPECT([fm moveItemAtURL:file toURL:target error:nil], "rename and extension fixture");
    original.fileURL = target;
    EXPECT(ContainsVersion(original.history, baseline), "history follows same file through rename and extension change");

    EXPECT([baseline writeToURL:file atomically:NO encoding:NSUTF8StringEncoding error:nil], "same-path replacement with identical bytes");
    CTTextDocument *replacement = SyntheticDocument(file, baseline);
    EXPECT(!ContainsVersion(replacement.history, next), "new file at reused path cannot read old history");
    [replacement snapshot];
    EXPECT(replacement.history.count == 1, "new file has its own retention count");
    EXPECT(ContainsVersion(original.history, baseline), "replacement cannot interfere with renamed file history");

    for (NSUInteger i = 0; i < 100; i++) {
        @autoreleasepool {
            [original.editor replaceSourceText:[NSString stringWithFormat:@"stress-%03lu", i]];
            [original snapshot];
        }
    }
    NSArray *versions = original.history;
    EXPECT(versions.count == 30 && ContainsVersion(versions, @"stress-099")
        && !ContainsVersion(versions, @"stress-069"), "100 ordered edits keep exactly 30 recent versions");
    if ([versions.firstObject isKindOfClass:NSURL.class]) {
        [@"broken" writeToURL:versions.firstObject atomically:YES encoding:NSUTF8StringEncoding error:nil];
        EXPECT(!CTVersion(versions.firstObject) && ContainsVersion(original.history, @"stress-098"),
            "corrupt history entry does not hide other versions");
    }
}

static void TestDraft(NSURL *files) {
    NSDocumentController *dc = NSDocumentController.sharedDocumentController;
    CTTextDocument *draft = SyntheticDocument(nil, @"Synthetic draft with cursor");
    draft.draftName = @"Draft.txt";
    [dc addDocument:draft];
    [draft loadDraft:@{@"text":draft.editor.sourceText, @"name":@"Draft.txt",
        @"metadata":@{@"title":@"Recovery metadata"}, @"scripts":@{@"{0, 1}":@1}, @"styles":@{@"0":@1}}];
    [draft makeWindowControllers];
    [draft.editor restoreReadingPosition:@{@"caret":@9,@"markdown":@NO,@"anchor":@0,@"x":@0,@"y":@0}];
    [draft updateChangeCount:NSChangeDone];
    NSArray *snapshot = CTSessionSnapshot(@[draft]);
    NSArray *draftTabs = snapshot.firstObject[@"tabs"];
    NSDictionary *state = draftTabs.firstObject;
    EXPECT([state[@"text"] isEqual:@"Synthetic draft with cursor"], "unsaved draft snapshot keeps source text");
    EXPECT([state[@"position"][@"caret"] isEqual:@9], "unsaved draft session keeps cursor position");

    CTRestoreSession(snapshot);
    CTTextDocument *restored = (id)dc.documents.lastObject;
    EXPECT(restored != draft && [restored.editor.sourceText isEqual:draft.editor.sourceText]
        && [restored.metadata isEqual:draft.metadata]
        && [restored.editor.scripts isEqual:draft.editor.scripts]
        && [restored.editor.paragraphAlignments isEqual:draft.editor.paragraphAlignments],
        "restored draft retains source, metadata, scripts and alignment");
    EXPECT([restored.editor.readingPosition[@"caret"] isEqual:@9], "restored draft applies cursor position");
    EXPECT([restored discardUnsavedDraftWithError:nil], "restored draft can be discarded");
    [restored close];

    NSFileManager *fm = NSFileManager.defaultManager;
    CTCheckpoint(NO);
    dispatch_sync(CTSessionQueue(), ^{});
    [fm removeItemAtURL:CTBackupURL() error:nil];
    BOOL obstructed = [fm createDirectoryAtURL:CTBackupURL() withIntermediateDirectories:YES attributes:nil error:nil]
        && [@"synthetic obstruction" writeToURL:[CTBackupURL() URLByAppendingPathComponent:@"lock"]
            atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSError *discardError = nil;
    EXPECT(obstructed && ![draft discardUnsavedDraftWithError:&discardError] && discardError
        && [dc.documents containsObject:draft] && CTLatestSession().count == 1,
        "failed durable discard leaves the draft recoverable and open");
    [fm removeItemAtURL:CTBackupURL() error:nil];
    EXPECT([Plist(snapshot) writeToURL:CTBackupURL() atomically:YES], "stale draft backup fixture");
    EXPECT([draft discardUnsavedDraftWithError:nil], "explicit draft discard succeeds");
    [draft close];
    EXPECT(!CTClosedTabs.count, "discarded draft cannot be reopened from recently closed");
    EXPECT(!CTLatestSession().count, "discarded draft is excluded from session");
    [@"truncated" writeToURL:CTSessionURL() atomically:YES encoding:NSUTF8StringEncoding error:nil];
    EXPECT(!CTLatestSession().count, "corruption after discard cannot restore a stale draft");

    NSURL *savedURL = [files URLByAppendingPathComponent:@"already-saved.txt"];
    EXPECT([@"on disk" writeToURL:savedURL atomically:NO encoding:NSUTF8StringEncoding error:nil], "saved recovery fixture");
    CTTextDocument *saved = SyntheticDocument(savedURL, @"in memory");
    [saved loadDraft:@{@"text":@"in memory"}];
    [dc addDocument:saved];
    [saved makeWindowControllers];
    [saved updateChangeCount:NSChangeDone];
    NSArray *tabs = CTSessionSnapshot(@[saved]).firstObject[@"tabs"];
    EXPECT(tabs.count == 2 && [tabs.firstObject[@"path"] isEqual:savedURL.path]
        && [tabs.lastObject[@"text"] isEqual:@"in memory"], "edited file gets independent recovery copy");
    [saved close];

    NSArray *missing = Groups(@{@"path":[files URLByAppendingPathComponent:@"missing-file.txt"].path, @"md":@NO});
    NSUInteger before = dc.documents.count;
    CTRestoreSession(missing);
    EXPECT(dc.documents.count == before, "session skips a missing file");
}

static void TestSavedPosition(NSURL *files) {
    NSDocumentController *dc = NSDocumentController.sharedDocumentController;
    NSURL *path = [files URLByAppendingPathComponent:@"saved-position.txt"];
    [@"position fingerprint" writeToURL:path atomically:NO encoding:NSUTF8StringEncoding error:nil];
    CTTextDocument *document = [[CTTextDocument alloc] initWithContentsOfURL:path ofType:@"public.plain-text" error:nil];
    [dc addDocument:document];
    [document makeWindowControllers];
    [document.editor restoreReadingPosition:@{@"caret":@5,@"markdown":@NO,@"anchor":@0,@"x":@0,@"y":@0}];
    NSArray *state = CTSessionSnapshot(@[document]);
    [document close];
    removexattr(path.fileSystemRepresentation, CTPositionKey, 0);
    CTRestoreSession(state);
    document = (id)[dc documentForURL:path];
    EXPECT(document && [document.editor.readingPosition[@"caret"] isEqual:@5], "saved session restores cursor with matching file bytes");
    [document close];
    [@"changed external data" writeToURL:path atomically:NO encoding:NSUTF8StringEncoding error:nil];
    CTRestoreSession(state);
    document = (id)[dc documentForURL:path];
    EXPECT(document && [document.editor.readingPosition[@"caret"] isEqual:@0]
        && [document.editor.sourceText isEqual:@"changed external data"],
        "saved session skips stale cursor when file bytes changed");
    [document close];
}

static void TestCheckpointQueue(void) {
    NSDocumentController *dc = NSDocumentController.sharedDocumentController;
    CTTextDocument *document = [[CTTextDocument alloc] initWithType:@"public.plain-text" error:nil];
    [document loadDraft:@{@"text":@"checkpoint queue fixture"}];
    [dc addDocument:document];
    [document makeWindowControllers];
    NSString *padding = [@"" stringByPaddingToLength:128 * 1024 withString:@"abcdef" startingAtIndex:0];
    dispatch_semaphore_t resume = dispatch_semaphore_create(0);
    dispatch_async(CTSessionQueue(), ^{
        dispatch_semaphore_wait(resume, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
    });
    for (NSUInteger i = 0; i < 40; i++) {
        @autoreleasepool {
            [document.editor replaceSourceText:[NSString stringWithFormat:@"%02lu %@", i, padding]];
            CTCheckpoint(NO);
        }
    }
    NSTimeInterval start = NSDate.timeIntervalSinceReferenceDate;
    dispatch_semaphore_signal(resume);
    dispatch_sync(CTSessionQueue(), ^{});
    NSTimeInterval elapsed = NSDate.timeIntervalSinceReferenceDate - start;
    NSArray *tabs = CTLatestSession().firstObject[@"tabs"];
    NSDictionary *state = tabs.firstObject;
    EXPECT([state[@"text"] isEqual:document.editor.sourceText], "latest of 40 blocked 128 KiB checkpoints is persisted");
    fprintf(stderr, "INFO session queue drain %.1f ms\n", elapsed * 1000);
    [document close];
    CTClosedTabs = nil;
}

static void TestRepeatRecovery(void) {
    NSDocumentController *dc=NSDocumentController.sharedDocumentController;
    NSUserDefaults *ud=NSUserDefaults.standardUserDefaults;
    [ud setBool:NO forKey:@"RestoreDrafts"];
    CTRestoreSession(Groups(@{@"recovered":@"note.md",@"text":@"# Still unsaved",@"md":@YES}));
    CTTextDocument *copy=(id)dc.documents.lastObject;
    EXPECT(copy && copy.isDocumentEdited && !copy.fileURL, "recover changes without enabling general draft storage");
    CTCheckpoint(NO);
    dispatch_sync(CTSessionQueue(),^{});
    NSDictionary *tab=[CTLatestSession().firstObject[@"tabs"] firstObject];
    EXPECT([tab[@"text"] isEqual:@"# Still unsaved"] && [tab[@"recovered"] isEqual:@"note.md"],
        "second crash retains the unconfirmed recovered file");
    EXPECT([copy discardUnsavedDraftWithError:nil], "confirmed removal clears the recovered copy");
    [copy close];
    [ud setBool:YES forKey:@"RestoreDrafts"];
    NSFileManager *fm=NSFileManager.defaultManager;
    EXPECT([fm createDirectoryAtURL:CTBackupURL() withIntermediateDirectories:YES attributes:nil error:nil],
        "only previous session path is obstructed");
    NSArray *latest=Groups(@{@"text":@"primary update"});
    EXPECT(CTWriteSession(latest,nil) && [CTLatestSession() isEqual:latest],
        "rotating a broken backup cannot prevent a primary checkpoint");
    [fm removeItemAtURL:CTBackupURL() error:nil];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *home = [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES];
        if (argc != 2 || ![NSBundle.mainBundle.bundleIdentifier isEqual:@"local.bte.audit192.recovery"] ||
            ![home.path isEqual:@(argv[1])] || ![CTSessionURL().path hasPrefix:[home.path stringByAppendingString:@"/"]]) return 2;
        CTApplication *app = CTApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setBool:YES forKey:@"RestoreSession"];
        [defaults setBool:YES forKey:@"RestoreDrafts"];
        [defaults setBool:YES forKey:@"RememberPosition"];
        NSURL *files = [home URLByAppendingPathComponent:@"fixtures"];
        if (![fm createDirectoryAtURL:files withIntermediateDirectories:YES attributes:nil error:nil]) return 2;
        TestSessionPackets();
        TestCheckpointQueue();
        TestHistory(files);
        TestDraft(files);
        TestSavedPosition(files);
        TestHistorySave(files);
        TestRepeatRecovery();
        return failures ? 1 : 0;
    }
}
