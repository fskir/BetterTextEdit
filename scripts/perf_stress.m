#import "App.m"
#import <mach/mach.h>
#import <sys/sysctl.h>
static void sample(const char *scenario,int i) {
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    int pressure=0;
    size_t size=sizeof pressure;
    sysctlbyname("kern.memorystatus_vm_pressure_level",&pressure,&size,NULL,0);
    printf("%s,%d,%llu,%llu,%llu,%llu,%d,%ld\n",scenario,i,vm.phys_footprint,
           vm.resident_size,vm.resident_size_peak,vm.compressed,pressure,NSProcessInfo.processInfo.thermalState);
    fflush(stdout);
    if (pressure>=4 || NSProcessInfo.processInfo.thermalState>=2 || vm.phys_footprint>512*1048576ULL) exit(77);
}
static void edit(CTEditor *ed, BOOL remove) {
    ed.textView.selectedRange=NSMakeRange(ed.textView.string.length,0);
    [ed.editorUndoManager beginUndoGrouping];
    if (remove) [ed.textView deleteBackward:nil];
    else [ed.textView insertText:@"я" replacementRange:NSMakeRange(ed.textView.string.length,0)];
    [ed.editorUndoManager endUndoGrouping];
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        sample("empty",0);
        for (int md=0;md<=1;md++) @autoreleasepool {
            NSString *line=@"**абв** *é* 🌿 [ссылка](https://a.b) `код`\n\n";
            NSString *s=[@"" stringByPaddingToLength:line.length*(md?1300:20000) withString:line startingAtIndex:0];
            CTEditor *ed=[[CTEditor alloc] initWithSourceText:s];
            ed.markdownMode=md;
            NSUndoManager *undo=ed.editorUndoManager;
            undo.groupsByEvent=NO;
            for (int i=0;i<600;i++) @autoreleasepool {
                edit(ed,i%100>=50);
                if (i%50==49) sample(md?"markdown":"txt",i+1);
                if (i%100==99) {
                    assert([ed.sourceText isEqual:s]);
                    assert([ed releaseEditorView]);
                    [ed restoreEditorView];
                }
            }
            int count=0;
            while (undo.canUndo) @autoreleasepool { [undo undo]; count++; }
            assert(count==200 && [ed.sourceText isEqual:s]);
            sample("undone",count);
            while (undo.canRedo) @autoreleasepool { [undo redo]; count--; }
            assert(!count && [ed.sourceText isEqual:s]);
            sample("redone",200);
            if (md) for (int i=0;i<40;i++) @autoreleasepool {
                ed.markdownMode=NO;
                assert([ed.textView.string isEqual:s]);
                ed.markdownMode=YES;
                if (i%10==9) sample("toggle",i+1);
            }
            [undo removeAllActions];
        }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.2]];
        sample("released",0);
    }
}
