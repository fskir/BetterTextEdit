#import "App.m"
#include <sys/stat.h>
static NSUInteger checks, failed;
#define VERIFY(...) do { checks++; if (!(__VA_ARGS__)) { fprintf(stderr,"FAIL %d %s\n",__LINE__,#__VA_ARGS__); failed++; } } while (0)
static void pump(double seconds){
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}
static BOOL waitFor(BOOL (^condition)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:2.5];
    while (!condition() && deadline.timeIntervalSinceNow>0) pump(.02);
    return condition();
}
static BOOL writeFile(NSURL *url,NSString *text) {
    return [text writeToURL:url atomically:NO encoding:NSUTF8StringEncoding error:nil];
}
static CTTextDocument *openFile(NSURL *file) {
    CTTextDocument *doc=[[CTTextDocument alloc]initWithContentsOfURL:file ofType:@"public.plain-text" error:nil];
    VERIFY(doc);
    [NSDocumentController.sharedDocumentController addDocument:doc];
    [doc makeWindowControllers];[doc showWindows];
    return doc;
}
static void edits(NSURL *file) {
    VERIFY(writeFile(file,@"first"));
    CTTextDocument *doc=openFile(file);
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"ReloadExternal"];
    NSWindow *w=doc.windowForSheet;
    [doc showMetadata:nil];
    VERIFY(waitFor(^BOOL{return w.attachedSheet!=nil;}));
    VERIFY(writeFile(file,@"external during sheet"));
    [doc presentedItemDidChange];pump(.75);
    VERIFY([doc.editor.sourceText isEqual:@"first"]);
    [w.attachedSheet cancelOperation:nil];
    VERIFY(waitFor(^BOOL{return [doc.editor.sourceText isEqual:@"external during sheet"];}));
    VERIFY(!doc.isDocumentEdited && !doc.hasUnautosavedChanges);
    VERIFY(writeFile(file,@"second remote"));
    [doc presentedItemDidChange];
    VERIFY(waitFor(^BOOL{return [doc.editor.sourceText isEqual:@"second remote"];}));
    [doc.editor.textView insertText:@"!" replacementRange:NSMakeRange(doc.editor.textView.string.length,0)];
    [doc updateChangeCount:NSChangeDone];
    VERIFY(writeFile(file,@"third remote"));
    [doc presentedItemDidChange];
    VERIFY(waitFor(^BOOL{return w.attachedSheet!=nil;}));
    VERIFY([doc.editor.sourceText isEqual:@"second remote!"]);
    if (w.attachedSheet) [w endSheet:w.attachedSheet returnCode:NSAlertFirstButtonReturn];
    VERIFY(waitFor(^BOOL{return !w.attachedSheet;}));
    [doc presentedItemDidChange];pump(.25);VERIFY(!w.attachedSheet);
    NSError *error=nil;
    VERIFY(![doc writeSafelyToURL:file ofType:doc.fileType forSaveOperation:NSAutosaveInPlaceOperation error:&error] && error);
    VERIFY([[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil] isEqual:@"third remote"]);
    VERIFY(doc.isDocumentEdited);
    [doc close];
}
static void reopen(NSURL *file) {
    NSData *encoded=[@"Р°" dataUsingEncoding:NSWindowsCP1251StringEncoding];
    VERIFY([encoded writeToURL:file atomically:YES]);
    CTTextDocument *doc=openFile(file);
    VERIFY([doc.editor.sourceText isEqual:@"а"]);
    NSMenuItem *item=[NSMenuItem new];item.action=@selector(reopenWithEncoding:);
    item.tag=NSWindowsCP1251StringEncoding;
    VERIFY([doc validateUserInterfaceItem:item]);
    [doc reopenWithEncoding:item];
    VERIFY([doc.editor.sourceText isEqual:@"Р°"] && doc.outputFormat.encoding==NSWindowsCP1251StringEncoding);
    VERIFY([[NSData dataWithContentsOfURL:file] isEqual:encoded]);
    item.tag=NSUTF8StringEncoding;[doc selectEncoding:item];
    VERIFY(![doc validateUserInterfaceItem:item]);
    [doc reopenWithEncoding:item];
    VERIFY([doc.editor.sourceText isEqual:@"Р°"]);
    VERIFY([doc writeSafelyToURL:file ofType:doc.fileType forSaveOperation:NSSaveOperation error:nil]);
    VERIFY(CTEncodingHint(file)==NSUTF8StringEncoding && [[NSData dataWithContentsOfURL:file] isEqual:[@"Р°" dataUsingEncoding:NSUTF8StringEncoding]]);
    [doc close];
}
static void permissions(NSURL *folder) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *file=[folder URLByAppendingPathComponent:@"readonly.txt"];
    VERIFY(writeFile(file,@"unchanged"));
    CTTextDocument *doc=openFile(file);
    [doc.editor.textView insertText:@"new" replacementRange:NSMakeRange(0,0)];
    [doc updateChangeCount:NSChangeDone];
    VERIFY(!chmod(file.fileSystemRepresentation,0444) && !chmod(folder.fileSystemRepresentation,0555));
    @try {
        NSError *error=nil;
        BOOL ok=[doc writeSafelyToURL:file ofType:doc.fileType forSaveOperation:NSSaveOperation error:&error];
        fprintf(stderr,"permission result=%d domain=%s code=%ld\n",ok,error.domain.UTF8String ?: "-",error.code);
        VERIFY(!ok && error && doc.isDocumentEdited);
        VERIFY([[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil] isEqual:@"unchanged"]);
    } @finally {
        VERIFY(!chmod(folder.fileSystemRepresentation,0700));
        VERIFY(!chmod(file.fileSystemRepresentation,0600));
    }
    [doc close];[fm removeItemAtURL:file error:nil];
}
int main(void){ @autoreleasepool {
    if (![NSBundle.mainBundle.bundleIdentifier isEqual:@"local.bte.audit192.external"] ||
        ![NSHomeDirectory() isEqual:NSProcessInfo.processInfo.environment[@"CFFIXED_USER_HOME"]]) return 2;
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSURL *dir=[[NSURL fileURLWithPath:NSHomeDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:nil]) return 2;
    edits([dir URLByAppendingPathComponent:@"events.txt"]);
    reopen([dir URLByAppendingPathComponent:@"encoding.txt"]);
    permissions(dir);
    dispatch_sync(CTHistoryQueue(), ^{});
    fprintf(stderr,"%lu checks, %lu failures\n",checks,failed);
    return failed?1:0;
}}
