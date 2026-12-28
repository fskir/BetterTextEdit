#import "App.m"
#import <mach/mach.h>
#import <time.h>
static double seconds(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1e9; }
static double cpu(void) { return clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)/1e9; }
static double footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count)!=KERN_SUCCESS) return -1;
    return info.phys_footprint/1048576.;
}
int main(void) {
    @autoreleasepool {
        double start=seconds();
        [NSApplication sharedApplication];
        CTApplicationDelegate *delegate=[CTApplicationDelegate new];
        double menu=seconds();
        CTBuildMenu(delegate);
        CTEditor *editor=[[CTEditor alloc] initWithSourceText:@""];
        NSTextView *tv=editor.textView;
        double ready=seconds();
        printf("init %.2f menu_editor %.2f empty_MiB %.2f ",1000*(ready-start),1000*(ready-menu),footprint());
        NSString *s=[@"Строка 1234567890 abcdefghijklmnop\n" stringByPaddingToLength:2100000 withString:@"Строка 1234567890 abcdefghijklmnop\n" startingAtIndex:0];
        double begin=seconds();
        [editor replaceSourceText:s];
        printf("load %.2f ",(seconds()-begin)*1000);
        begin=seconds();
        double c=cpu();
        for (int i=0;i<60;i++) @autoreleasepool {
            [tv insertText:@"я" replacementRange:NSMakeRange(tv.string.length-5,0)];
        }
        printf("edit %.2f edit_cpu %.2f large_MiB %.2f ",(seconds()-begin)*1000,(cpu()-c)*1000,footprint());
        if (editor.sourceText.length!=s.length+60) return 1;
        [editor replaceSourceText:[s substringToIndex:100000]];
        NSMenuItem *item=[NSMenuItem new];
        item.tag=2;
        begin=seconds();
        c=cpu();
        [NSApp sendAction:@selector(transformSelection:) to:tv from:item];
        printf("case %.2f case_cpu %.2f peak_case_MiB %.2f\n",(seconds()-begin)*1000,(cpu()-c)*1000,footprint());
        if (![editor.sourceText hasPrefix:@"Строка"]) return 2;
    }
}
