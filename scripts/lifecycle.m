// Run in an isolated profile. No global input or real documents are used.
#import "App.m"
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <sys/sysctl.h>
#import <QuartzCore/QuartzCore.h>

@interface CTLifecycleDelegate : NSObject <NSApplicationDelegate>
@end
@implementation CTLifecycleDelegate
- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)app { return NO; }
@end

static NSHashTable *docs,*windows,*editors,*views,*panels;
static NSUInteger checks;
#define REQUIRE(...) do { checks++; if (!(__VA_ARGS__)) { fprintf(stderr,"FAIL %d %s\n",__LINE__,#__VA_ARGS__); exit(1); } } while (0)
static void settle(NSTimeInterval seconds) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:seconds];
    do @autoreleasepool {
        NSEvent *event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:deadline
                                             inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
    } while (deadline.timeIntervalSinceNow>0);
}
static void memory(const char *scenario, int i) {
    @autoreleasepool {
        task_vm_info_data_t vm={0};
        mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
        REQUIRE(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
        malloc_statistics_t stats={0};
        malloc_zone_statistics(NULL,&stats);
        printf("%s,%d,%llu,%llu,%llu,%llu,%llu,%llu,%llu,%llu,%zu,%zu,%lu,%lu,%lu,%lu,%lu,%lu\n",
            scenario,i,vm.phys_footprint,vm.resident_size,vm.resident_size_peak,vm.internal,vm.external,vm.compressed,
            vm.virtual_size,vm.device,stats.size_in_use,stats.size_allocated,docs.allObjects.count,windows.allObjects.count,
            editors.allObjects.count,views.allObjects.count,panels.allObjects.count,CTClosedTabs.count);
        int pressure=0; size_t len=sizeof pressure;
        sysctlbyname("kern.memorystatus_vm_pressure_level",&pressure,&len,NULL,0);
        if (vm.phys_footprint>512*1048576ULL || pressure>=4 || NSProcessInfo.processInfo.thermalState>=2) exit(77);
    }
}
static void track(CTTextDocument *doc) {
    [docs addObject:doc]; [editors addObject:doc.editor];
    [windows addObject:doc.windowForSheet];[views addObject:doc.editor.textView];
}
static CTTextDocument *makeDocument(NSString *text,BOOL md) {
    CTTextDocument *doc=[[CTTextDocument alloc]initWithType:md?@"Markdown":@"public.plain-text" error:nil];
    REQUIRE(doc);
    [NSDocumentController.sharedDocumentController addDocument:doc];
    [doc makeWindowControllers];
    [doc.editor replaceSourceText:text]; track(doc);
    return doc;
}
static void closing(void) {
    NSString *source=@"# Title\n**Жирный** 👩🏽‍💻 漢字\n\n- [x] One\n- [ ] Two\n";
    NSURL *url=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:
        [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"md"]];
    NSData *utf8=[source dataUsingEncoding:NSUTF8StringEncoding];
    REQUIRE([utf8 writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]);
    for (NSInteger file=0;file<=1;file++) {
        for (int i=1;i<=100;i++) {
            @autoreleasepool {
                CTTextDocument *d;
                if (file) {
                    d=[[CTTextDocument alloc] initWithContentsOfURL:url ofType:@"Markdown" error:nil];
                    REQUIRE(d);
                    [NSDocumentController.sharedDocumentController addDocument:d];
                    [d makeWindowControllers];track(d);
                    REQUIRE([d.editor.sourceText isEqual:source]);
                } else {
                    d=makeDocument(source,i%2);
                    [d.editor.textView insertText:@"x" replacementRange:NSMakeRange(1,0)];
                    [d changeMetadata:@{@"Title":@"Draft"}];
                }
                [d close];
            }
            if (i%20==0) {
                dispatch_sync(CTHistoryQueue(), ^{});
                settle(.08);
                memory(file?"file":"draft",i);
                REQUIRE(CTClosedTabs.count<=15);
                REQUIRE(!NSDocumentController.sharedDocumentController.documents.count);
            }
        }
        settle(.5);
        memory(file?"file_settled":"draft_settled",100);
    }
    REQUIRE([utf8 isEqual:[NSData dataWithContentsOfURL:url]]);
    REQUIRE([NSFileManager.defaultManager removeItemAtURL:url error:nil]);
}
static void switches(void) {
    @autoreleasepool {
        NSMutableArray<CTTextDocument *> *group=[NSMutableArray array];
        for(int i=0;i<5;i++){
            CTTextDocument *doc=makeDocument([NSString stringWithFormat:@"# Tab %d\n\n**abc** é\n\nline 4\n",i],i%2);
            [group addObject:doc];
            if (!i) [doc showWindows];
            else [group[i-1].windowForSheet addTabbedWindow:doc.windowForSheet ordered:NSWindowAbove];
        }
        settle(.2);
        REQUIRE(group[0].windowForSheet.tabGroup.windows.count==5);
        NSUserDefaults *ud=NSUserDefaults.standardUserDefaults;
        [ud setBool:YES forKey:@"LineNumbers"];
        for (int i=1;i<=500;i++) @autoreleasepool {
            CTTextDocument *doc=group[i%5];
            NSWindow *w=doc.windowForSheet;
            w.tabGroup.selectedWindow=w;
            [(CTDocumentWindow *)w restoreEditorIfSelected];
            REQUIRE(w.tabGroup.selectedWindow==w && doc.editor.editorViewLoaded);
            NSString *before=doc.editor.sourceText;
            REQUIRE([before hasPrefix:[NSString stringWithFormat:@"# Tab %d",i%5]]);
            if (i%5==0) {
                doc.editor.markdownMode=!doc.editor.markdownMode;
                [ud setBool:![ud boolForKey:CTDisableLineWrapKey] forKey:CTDisableLineWrapKey];
                [doc.editor updateNumbers];
                [doc.editor updateLineWrapping];
                [w setContentSize:NSMakeSize(i%10?360:790,i%10?290:550)];
                [doc.editor.textView selectAll:nil];
                [w.contentView layoutSubtreeIfNeeded];
                [w displayIfNeeded];
                REQUIRE([before isEqual:doc.editor.sourceText]);
            }
            if(i%100==0) { settle(.55);memory("switch",i); }
        }
        for (CTTextDocument *d in group.reverseObjectEnumerator) [d close];
    }
    settle(.6);memory("tabs_closed",500);
}
static void auxiliary(void) {
    @autoreleasepool {
        CTApplicationDelegate *delegate=[CTApplicationDelegate new];
        CTTextDocument *doc=makeDocument(@"one two\nthree\n",NO);
        [doc showWindows];settle(.1);
        NSWindow *w=doc.windowForSheet;
        NSMenuItem *find=[NSMenuItem new];find.tag=NSTextFinderActionShowReplaceInterface;
        for(int i=1;i<=100;i++) @autoreleasepool {
            switch(i%5) {
                case 0: [delegate showSettings:nil];REQUIRE(delegate.settingsWindow.visible);[delegate.settingsWindow close];break;
                case 1: [doc showStatistics:nil];break;
                case 2: [doc showMetadata:nil];break;
                case 3: [doc showWordCount:nil];break;
                case 4: {
                    [doc advancedFind:find];
                    CTSearchBar *bar=(id)doc.editor.textView.enclosingScrollView.findBarView;
                    REQUIRE([bar isKindOfClass:CTSearchBar.class]);
                    bar.query.stringValue=@"one";bar.value.stringValue=@"ONE";
                    REQUIRE([bar matches].count==1);
                    [bar apply:[bar matches]];
                    REQUIRE([doc.editor.sourceText isEqual:@"ONE two\nthree\n"]);
                    [doc.editor.editorUndoManager undo];
                    REQUIRE([doc.editor.sourceText isEqual:@"one two\nthree\n"]);
                    [bar done:nil];
                    break;
                }
            }
            if (i%5>=1 && i%5<=3) {
                NSWindow *panel=w.attachedSheet;
                REQUIRE(panel);
                [panels addObject:panel];
                [panel cancelOperation:nil];
                NSTimeInterval end=NSProcessInfo.processInfo.systemUptime+2;
                while(w.attachedSheet && NSProcessInfo.processInfo.systemUptime<end) settle(.015);
                REQUIRE(!w.attachedSheet);
            }
            if(i%20==0) { settle(.15);memory("auxiliary",i); }
        }
        NSUndoManager *undo=doc.editor.editorUndoManager;
        for (int i=1;i<=100;i++) @autoreleasepool {
            NSString *before=doc.editor.sourceText;
            NSString *next=[NSString stringWithFormat:@"%d\nother\n",i];
            NSDictionary *snapshot=@{@"text":next,@"date":NSDate.date};
            [doc restoreSnapshot:snapshot newTab:NO];
            REQUIRE([doc.editor.sourceText isEqual:next]);
            REQUIRE([CTDiff(before,next).string containsString:@"other"]);
            [undo undo]; REQUIRE([doc.editor.sourceText isEqual:before]);
            if (i%20==0) memory("restore_diff",i);
        }
        [doc close];
    }
    settle(.55);memory("aux_closed",100);
}
int main(void) {
    @autoreleasepool {
        setbuf(stdout,NULL);
        REQUIRE([NSBundle.mainBundle.bundleIdentifier hasPrefix:@"local.bte.audit192.life"]);
        REQUIRE([NSHomeDirectory() isEqual:NSProcessInfo.processInfo.environment[@"CFFIXED_USER_HOME"]]);
        [NSApplication sharedApplication];
        __attribute__((objc_precise_lifetime)) CTLifecycleDelegate *owner=[CTLifecycleDelegate new];
        NSApp.delegate=owner;
        [NSApp finishLaunching];
        REQUIRE(NSDocumentController.sharedDocumentController.documents.count==0);
        docs=[NSHashTable weakObjectsHashTable];windows=[NSHashTable weakObjectsHashTable];
        editors=[NSHashTable weakObjectsHashTable];views=[NSHashTable weakObjectsHashTable];panels=[NSHashTable weakObjectsHashTable];
        puts("stage,n,phys,rss,peak_rss,internal,external,compressed,virtual,device,live_malloc,allocated,docs,windows,editors,views,panels,closed_tabs");
        memory("start",0);
        closing();switches();auxiliary();
        for(int i=1;i<=3;i++) { settle(1);memory("idle",i); }
        if(getenv("CT_PROFILE_PID")) { fprintf(stderr,"PROFILE %d\n",getpid());getchar(); }
        fprintf(stderr,"%lu checks before final weak assertions\n",checks);
        REQUIRE(!docs.allObjects.count && !editors.allObjects.count && !views.allObjects.count);
        REQUIRE(!windows.allObjects.count && !panels.allObjects.count);
    }
}
