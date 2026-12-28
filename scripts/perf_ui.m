// Synthetic windows only. No system-wide keyboard/mouse events.
#import <QuartzCore/QuartzCore.h>
#import "App.m"
#import <mach/mach.h>
#import <sys/sysctl.h>
static void spin(double seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (deadline.timeIntervalSinceNow > 0) @autoreleasepool {
        NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:deadline
                                             inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
    }
}
static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1e6; }
static void logStep(const char *op, double start) {
    double elapsed=now()-start;
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    int pressure=0;
    size_t size=sizeof pressure;
    sysctlbyname("kern.memorystatus_vm_pressure_level",&pressure,&size,NULL,0);
    printf("%s,%.4f,%llu,%llu,%llu,%llu,%d,%ld\n",op,elapsed,vm.phys_footprint,
           vm.resident_size,vm.resident_size_peak,vm.compressed,pressure,NSProcessInfo.processInfo.thermalState);
    fflush(stdout);
    if (pressure>=4 || NSProcessInfo.processInfo.thermalState>=2) exit(77);
}
static CTTextDocument *document(NSString *type, NSString *text) {
    CTTextDocument *doc=[[CTTextDocument alloc] initWithType:type error:nil];
    [NSDocumentController.sharedDocumentController addDocument:doc];
    [doc makeWindowControllers];
    [doc.editor replaceSourceText:text];
    return doc;
}
static void draw(NSWindow *w) {
    [w.contentView layoutSubtreeIfNeeded];
    [w displayIfNeeded];
    [CATransaction flush];
}
int main(void) {
    @autoreleasepool {
        double t=now();
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp finishLaunching];
        [NSApp activateIgnoringOtherApps:YES];
        logStep("app",t);
        NSHashTable *weak=[NSHashTable weakObjectsHashTable];
        @autoreleasepool {
            t=now();
            CTTextDocument *first=document(@"Plain Text",@"");
            logStep("create",t);
            [weak addObject:first];
            NSWindow *w=first.windowControllers.firstObject.window;
            [w setContentSize:NSMakeSize(720,540)];
            t=now(); [first showWindows]; draw(w); logStep("show",t);
            t=now(); NSTextView *tv=first.editor.textView;
            assert([w makeFirstResponder:tv]);
            [tv insertText:@"x" replacementRange:NSMakeRange(0,0)];
            draw(w); assert([first.editor.sourceText isEqual:@"x"]); logStep("first_key",t);
            NSString *line=@"Строка 123456789 abcdefghijklmnop\n";
            NSString *txt=[@"" stringByPaddingToLength:line.length*3000 withString:line startingAtIndex:0];
            [first.editor replaceSourceText:txt];
            [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"LineNumbers"];
            t=now(); [first.editor updateNumbers]; draw(w); logStep("numbers",t);
            for (int i=0;i<15;i++) {
                t=now(); [tv scrollPageDown:nil]; draw(w); logStep("page",t);
            }
            if (getenv("CT_SCROLL_ONLY")) {
                assert(tv.visibleRect.origin.y>0 && tv.enclosingScrollView.rulersVisible);
                [first close];
                return 0;
            }
            t=now(); [tv scrollRangeToVisible:NSMakeRange(tv.string.length,0)]; draw(w); logStep("bottom",t);
            t=now(); [w setContentSize:NSMakeSize(560,420)]; draw(w); logStep("resize",t);
            for (int i=1;i>=0;i--) {
                [NSUserDefaults.standardUserDefaults setBool:i forKey:CTDisableLineWrapKey];
                t=now(); [first.editor updateLineWrapping]; draw(w); logStep("wrap",t);
            }
            [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"LineNumbers"];
            [first.editor updateNumbers];
            [tv scrollRangeToVisible:NSMakeRange(41000,0)];
            draw(w); spin(.1);
            NSPoint origin=tv.enclosingScrollView.contentView.bounds.origin;
            assert(origin.y>0);
            [w orderOut:nil];
            assert([first.editor releaseEditorView]);
            [first.editor restoreEditorView];
            tv=first.editor.textView;
            [w makeKeyAndOrderFront:nil]; draw(w); spin(.1);
            printf("scroll_y,%.3f,%.3f\n",origin.y,tv.enclosingScrollView.contentView.bounds.origin.y);
            assert(fabs(origin.y-tv.enclosingScrollView.contentView.bounds.origin.y)<2);
            assert([first.editor.sourceText isEqual:txt]);
            [first close];
            spin(.25);
            first=document(@"Plain Text",[txt substringToIndex:6000]);
            [weak addObject:first];
            [first showWindows];
            w=first.windowControllers.firstObject.window;
            spin(.3);
            NSMutableArray *docs=[NSMutableArray arrayWithObject:first];
            for (int i=2;i<=30;i++) @autoreleasepool {
                CTTextDocument *d=document(@"Plain Text",[txt substringToIndex:6000]);
                [weak addObject:d]; [docs addObject:d];
                [d showWindows];
                if (i==5 || i==10 || i==30) {
                    spin(.25);
                    spin(.65);
                    NSLog(@"group %lu expected %d active %d key %d",w.tabGroup.windows.count,i,NSApp.active,w.tabGroup.selectedWindow.keyWindow);
                    if (w.tabGroup.windows.count!=i) {
                        for (CTTextDocument *item in docs) NSLog(@"windows %lu group %lu",item.windowControllers.count,item.windowControllers.firstObject.window.tabGroup.windows.count);
                        return 2;
                    }
                    logStep(i==5?"tabs5":i==10?"tabs10":"tabs30",now());
                    NSLog(@"%d tabs, %lu loaded",i,[[docs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CTTextDocument *doc, NSDictionary *b){return doc.editor.editorViewLoaded;}]] count]);
                }
            }
            for (int j=1;j<=6;j++) {
                CTTextDocument *target=docs[j];
                NSWindow *next=target.windowControllers.firstObject.window;
                t=now(); w.tabGroup.selectedWindow=next;
                draw(next);
                assert(target.editor.editorViewLoaded && target.editor.sourceText.length==6000);
                logStep("switch",t);
                spin(.48);
            }
            for (CTTextDocument *doc in docs.reverseObjectEnumerator) [doc close];
        }
        spin(2.3); logStep("closed",now());
        printf("live,%lu\n",weak.allObjects.count);
        return weak.allObjects.count ? 1 : 0;
    }
}
