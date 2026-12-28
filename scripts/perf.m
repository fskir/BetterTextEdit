// One scenario per process. Measures synchronous work, excluding compositor latency.
#import "App.m"
#import "core.h"
#import <mach/mach.h>
#import <sys/sysctl.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1e6; }
static double cpu(void) { return clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)/1e6; }
static double t,c;
static void start(void) { c=cpu(); t=now(); }
static void measure(const char *op) {
    double ms=now()-t, used=cpu()-c;
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    assert(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    printf("%s,%.5f,%.5f,%llu,%llu,%llu,%llu,%llu\n",op,ms,used,vm.phys_footprint,
           vm.resident_size,vm.resident_size_peak,vm.internal,vm.compressed);
    fflush(stdout);
}
static NSString *fixture(NSString *line, NSUInteger bytes) {
    NSUInteger count=bytes/[line lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    return [@"" stringByPaddingToLength:count*line.length withString:line startingAtIndex:0];
}
int main(int argc, char **argv) {
    if (argc!=3) return 2;
    @autoreleasepool {
        int pressure=0;
        size_t size=sizeof pressure;
        sysctlbyname("kern.memorystatus_vm_pressure_level",&pressure,&size,NULL,0);
        NSInteger thermal=NSProcessInfo.processInfo.thermalState;
        NSUInteger kb=atoi(argv[2]);
        fprintf(stderr,"pressure=%d thermal=%ld\n",pressure,thermal);
        if (thermal>=2 || pressure>=4 || (kb>10240 && pressure!=1)) return 77;
        start();
        [NSApplication sharedApplication];
        measure("app");
        CTApplicationDelegate *delegate=[CTApplicationDelegate new];
        start(); CTBuildMenu(delegate); measure("menu");
        start(); (void)NSDocumentController.sharedDocumentController; measure("controller");
        start();
        CTEditor *ed=[[CTEditor alloc] initWithSourceText:@""];
        NSTextView *tv=ed.textView;
        measure("empty");
        NSString *kind=@(argv[1]);
        BOOL md=[kind hasPrefix:@"md"];
        NSDictionary *lines=@{@"txt":@"Строка 1234567890 abcdefghijklmnop\n",
            @"ascii":@"ABCDEFGH 012345\n", @"long":@"abcdefghijklmnop", @"short":@"x\n",
            @"unicode":@"е\u0301 🧑‍💻 Кириллица 😀 abc\r\n",
            @"md":@"# Title\n\n**bold** and *текст* with `code` and [link](https://a.b) abc.\n\n",
            @"mdplain":@"Строка 1234567890 abcdefghijklmnop\n\n",
            @"mdcode":@"- A\n  - **B**\n\n```rs\nlet a = 1;\n```\n\n",
            @"mdlinks":@"[A](x) [B](y) [C](z) [D](q)\n\n"};
        NSString *s=fixture(lines[kind],kb*1024);
        NSData *bytes=[s dataUsingEncoding:NSUTF8StringEncoding];
        fprintf(stderr,"bytes=%lu utf16=%lu\n",bytes.length,s.length);
        CTTextFormat fmt;
        start(); NSString *decoded=CTDecodeText(bytes,0,0,&fmt); measure("decode");
        assert([decoded isEqual:s]);
        if (md) {
            start(); CTDocument *d=ct_document_new(bytes.bytes,bytes.length); measure("ffi_new");
            size_t len,count,cursor;
            start(); ct_projection_bytes(d,&len); measure("projection");
            ct_document_spans(d,&count);
            fprintf(stderr,"spans=%zu projection=%zu\n",count,len);
            start(); assert(ct_document_edit(d,true,0,0,(const uint8_t *)"x",1,&cursor)); measure("rust_edit");
            ct_document_free(d);
        }
        start(); [ed replaceSourceText:decoded]; measure("load");
        if (md) { start(); ed.markdownMode=YES; measure("wysiwyg"); }
        NSString *original=[tv.string copy];
        NSUndoManager *undo=ed.editorUndoManager;
        undo.groupsByEvent=NO;
        int n=kb>10240 ? 2 : kb>=1024 ? 5 : 10;
        if (md && kb>=512) n=2;
        for (int j=0;j<3;j++) {
            NSUInteger pos=j==0 ? 0 : j==1 ? tv.string.length/2 : tv.string.length;
            if (pos<tv.string.length && CFStringIsSurrogateLowCharacter([tv.string characterAtIndex:pos])) pos--;
            for (int i=0;i<n;i++) @autoreleasepool {
                tv.selectedRange=NSMakeRange(pos,0);
                [undo beginUndoGrouping];
                start(); [tv insertText:@"я" replacementRange:NSMakeRange(pos,0)];
                measure(j==0?"start":j==1?"middle":"end");
                [undo endUndoGrouping];
                pos=tv.selectedRange.location;
                assert(pos>0 || md);
            }
        }
        NSString *edited=ed.sourceText;
        start(); [undo undo]; measure("undo");
        assert(![ed.sourceText isEqual:edited]);
        start(); [undo redo]; measure("redo");
        assert([ed.sourceText isEqual:edited]);
        start(); NSData *data=CTEncodeText(ed.sourceText,fmt); measure("encode");
        assert([data isEqual:[edited dataUsingEncoding:NSUTF8StringEncoding]]);
        if (kb<=1024) {
            start(); [ed zoomIn:nil]; measure("zoom");
            start(); assert([ed releaseEditorView]); measure("release");
            start(); tv=ed.textView; measure("restore");
            assert([ed.sourceText isEqual:edited]);
            start(); [tv selectAll:nil]; measure("select");
            [undo beginUndoGrouping];
            start(); [tv insertText:@"abc" replacementRange:tv.selectedRange]; measure("replace_all");
            [undo endUndoGrouping];
            [undo undo];
            assert([ed.sourceText isEqual:edited]);
            [undo beginUndoGrouping];
            tv.selectedRange=NSMakeRange(0,0);
            start(); [tv insertText:fixture(@"paste\n",102400) replacementRange:NSMakeRange(0,0)]; measure("paste");
            [undo endUndoGrouping];
            [undo undo];
            assert([ed.sourceText isEqual:edited]);
        }
        assert(original.length || !kb);
    }
}
