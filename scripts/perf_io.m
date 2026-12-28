#import "App.m"
#import <mach/mach.h>
static double ms(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1e6; }
static void report(const char *op, double start) {
    double elapsed=ms()-start;
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    printf("%s,%.4f,%llu,%llu\n",op,elapsed,vm.phys_footprint,vm.resident_size_peak);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"RememberPosition"];
        NSUInteger mb=argc>1 ? atoi(argv[1]) : 1;
        NSURL *url=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString *line=@"Заметка 123456 abcdefghijklmnop\r\n";
        NSString *s=[@"" stringByPaddingToLength:line.length*(mb*1048576/[line lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) withString:line startingAtIndex:0];
        NSData *bytes=[s dataUsingEncoding:NSUTF8StringEncoding];
        assert([bytes writeToURL:url options:NSDataWritingWithoutOverwriting error:nil]);
        NSString *type=@"Plain Text";
        NSDictionary *runs=@{NSStringFromRange(NSMakeRange(8,3)):@1};
        NSDictionary *alignment=@{@0:@(NSTextAlignmentCenter)};
        for (int i=0;i<4;i++) @autoreleasepool {
            double t=ms();
            CTTextDocument *doc=[[CTTextDocument alloc] initWithContentsOfURL:url ofType:type error:nil];
            report(i?"read_attrs":"read",t);
            assert(doc);
            t=ms(); [doc makeWindowControllers]; [doc.editor restoreEditorView];
            report(i?"window_attrs":"window",t);
            assert([doc.editor.sourceText isEqual:s]);
            if (!i) {
                t=ms(); assert([doc writeSafelyToURL:url ofType:type forSaveOperation:NSSaveOperation error:nil]); report("save",t);
                doc.editor.scripts=runs;
                [doc.editor restoreParagraphAlignments:alignment];
                doc.editor.textView.selectedRange=NSMakeRange(3,0);
            } else {
                assert([doc.editor.scripts isEqual:runs] && [doc.editor.paragraphAlignments isEqual:alignment]);
                assert(doc.editor.textView.selectedRange.location==3);
            }
            t=ms(); assert([doc writeSafelyToURL:url ofType:type forSaveOperation:NSSaveOperation error:nil]); report("save_attrs",t);
            t=ms(); [doc savePosition:nil]; report("position",t);
            assert([[NSData dataWithContentsOfURL:url] isEqual:bytes]);
            [doc close];
        }
        assert([NSFileManager.defaultManager removeItemAtURL:url error:nil]);
    }
}
