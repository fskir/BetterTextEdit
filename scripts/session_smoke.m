#import "App.m"
#define VERIFY(x) do { if (!(x)) { NSLog(@"failed: %s (%d)",#x,__LINE__); exit(1); } } while(0)
int main(int argc, char **argv) {
 @autoreleasepool {
    VERIFY([NSBundle.mainBundle.bundleIdentifier isEqual:@"local.ct.sessiontest64"]);
    CTApplication *app=CTApplication.sharedApplication;
    VERIFY([app isKindOfClass:CTApplication.class]);
    NSUserDefaults *ud=NSUserDefaults.standardUserDefaults;
    [ud setBool:YES forKey:@"RestoreSession"];
    [ud setBool:YES forKey:@"RestoreDrafts"];
    [ud setBool:YES forKey:@"StatusBar"];
    [ud synchronize];
    CTApplicationDelegate *delegate=[CTApplicationDelegate new];
    app.delegate=delegate;
    CTBuildMenu(delegate);
    NSDocumentController *dc=NSDocumentController.sharedDocumentController;
    NSString *phase=@(getenv("PHASE"));
    if ([phase isEqual:@"start"]) {
        [NSFileManager.defaultManager removeItemAtURL:CTSessionURL() error:nil];
        [NSFileManager.defaultManager removeItemAtURL:CTBackupURL() error:nil];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{
        NSLog(@"%@ docs %lu %@",phase,dc.documents.count,dc.documents);
        VERIFY(dc.documents.count==1);
        CTTextDocument *d=(id)dc.documents.firstObject;
        if ([phase isEqual:@"start"]) {
            d.draftName=@"Test.md";
            d.displayName=d.draftName;
            d.editor.markdownMode=YES;
            [d.editor.textView insertText:@"# Test\n\n> One\n> > Two\n\n---\n\n| abc | price |\n| --- | ---: |\n| Eggs | 10 |\n\n~~~rust\n123\n~~~" replacementRange:NSMakeRange(0,0)];
            [d updateChangeCount:NSChangeDone];
        } else {
            VERIFY([d.draftName isEqual:@"Test.md"] && [d.editor.sourceText containsString:@"Eggs"]);
            VERIFY(d.editor.markdownMode && d.isDocumentEdited);
            if ([phase isEqual:@"crash"]) {
                [d.editor.textView insertText:@"Crash " replacementRange:NSMakeRange(0,0)];
                CTCheckpoint(NO);
                dispatch_sync(CTSessionQueue(),^{});
                _exit(33);
            }
            if ([phase isEqual:@"recover"]) VERIFY([d.editor.sourceText containsString:@"Crash"]);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/2),dispatch_get_main_queue(),^{
            NSView *view=d.editor.view;
            NSScrollView *bar=[d.editor valueForKey:@"status"];
            VERIFY(d.editor.editorViewLoaded && [bar.documentView subviews].count==7);
            [view displayIfNeeded];
            if ([phase isEqual:@"recover"]) {
                [d close];
                VERIFY(CTLatestSession().count==0);
                VERIFY(![NSFileManager.defaultManager fileExistsAtPath:CTBackupURL().path]);
            }
            [delegate quit:nil];
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,6*NSEC_PER_SEC),dispatch_get_main_queue(),^{ NSLog(@"timeout"); exit(2); });
    [app run];
 }
}
