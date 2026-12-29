#import <AppKit/AppKit.h>
#import "Localization.h"
#import "Diff.inc"
#include <sys/resource.h>
#include <mach/mach.h>

#define CHECK(test) do { if (!(test)) { fprintf(stderr,"FAIL %d %s\n",__LINE__,#test); exit(1); } } while (0)

static uint64_t footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)==KERN_SUCCESS);
    return info.phys_footprint;
}

static NSString *fixture(NSString *line,NSUInteger bytes) {
    return [@"" stringByPaddingToLength:bytes/line.length*line.length withString:line startingAtIndex:0];
}

static void testPages(void) {
    NSString *smallLeft=@"same\nold\nend", *smallRight=@"same\nnew\nend";
    CTDiffBrowser *small=[[CTDiffBrowser alloc] initWithLeft:smallLeft right:smallRight];
    CHECK(!small.paged);
    CHECK([small.textView.textStorage isEqualToAttributedString:CTDiff(smallLeft,smallRight)]);
    NSRange inner=[small.textView.string rangeOfString:@"new"], colored;
    CHECK(inner.location!=NSNotFound);
    CHECK([small.textView.textStorage attribute:NSBackgroundColorAttributeName atIndex:inner.location effectiveRange:&colored]);
    CHECK(NSEqualRanges(inner,colored));

    NSMutableString *a=[NSMutableString string], *b=[NSMutableString string];
    for (NSUInteger i=0;i<850;i++) {
        if (i==180) for (NSUInteger j=0;j<90;j++) [b appendFormat:@"insertion %lu\r\n",j];
        NSString *line=[NSString stringWithFormat:@"common %lu\r\n",i];
        [a appendString:line]; [b appendString:line];
    }
    CTDiffOffsets cursor={0,0};
    CTDiffOffsets end=CTDiffPageEnd(a,b,cursor);
    CHECK(end.left && end.right && end.left!=end.right);
    NSRange extra=[b rangeOfString:@"insertion 0"];
    CHECK(end.right>end.left+extra.length);
    NSString *left=[a substringToIndex:end.left], *right=[b substringToIndex:end.right];
    NSRange l=[left lineRangeForRange:NSMakeRange(left.length-1,1)];
    NSRange r=[right lineRangeForRange:NSMakeRange(right.length-1,1)];
    CHECK([[left substringWithRange:l] isEqualToString:[right substringWithRange:r]]);
    NSUInteger pages=0;
    while (cursor.left<a.length || cursor.right<b.length) {
        end=CTDiffPageEnd(a,b,cursor);
        CHECK(end.left>cursor.left || end.right>cursor.right);
        CHECK(end.left-cursor.left<=CTDiffWindowUnits && end.right-cursor.right<=CTDiffWindowUnits);
        CHECK(end.left<=a.length && end.right<=b.length);
        cursor=end;
        CHECK(++pages<20);
    }
    CHECK(cursor.left==a.length && cursor.right==b.length);

    NSString *longLine=[fixture(@"x",CTDiffWindowUnits-1) stringByAppendingString:@"🧪 tail\r\nnext"];
    CTDiffOffsets split=CTDiffPageEnd(longLine,@"",(CTDiffOffsets){0,0});
    CHECK(split.left==CTDiffWindowUnits-1 && !split.right);
    CHECK(CTDiffPageEnd(longLine,@"",split).left==longLine.length);
    NSString *crlf=[fixture(@"x",CTDiffWindowUnits-1) stringByAppendingString:@"\r\nnext"];
    CHECK(CTDiffPageEnd(crlf,@"",(CTDiffOffsets){0,0}).left==CTDiffWindowUnits-1);

    NSString *empty=@"";
    CTDiffBrowser *browser=[[CTDiffBrowser alloc] initWithLeft:a right:empty];
    CHECK(browser.paged && [browser.textView.string hasPrefix:@"− common 0"]);
    NSString *part1=[browser.textView.string copy];
    [browser nextPart:nil];
    CHECK([browser.textView.string containsString:@"common 849"]);
    [browser nextPart:nil];
    CHECK([browser.textView.string containsString:@"common 849"]);
    [browser previousPart:nil];
    CHECK([browser.textView.string isEqualToString:part1]);
}

static void testLarge(NSUInteger mib,BOOL longLines) {
    NSUInteger bytes=mib*1024*1024;
    NSString *a=fixture(longLines?@"a":@"Example left 0123456789 ABCDEFG\n",bytes);
    NSString *b=fixture(longLines?@"b":@"Different right 9876543210 QWERT\n",bytes);
    uint64_t before=footprint();
    CFAbsoluteTime start=CFAbsoluteTimeGetCurrent();
    CTDiffBrowser *browser=[[CTDiffBrowser alloc] initWithLeft:a right:b];
    CHECK(browser.paged);
    [browser.textView.layoutManager ensureLayoutForTextContainer:browser.textView.textContainer];
    double initial=CFAbsoluteTimeGetCurrent()-start;
    CHECK(browser.textView.string.length<3*CTDiffWindowUnits);
    CHECK([browser.textView.string containsString:longLines?@"− aaaa":@"− Example"]);
    CHECK([browser.textView.string containsString:longLines?@"+ bbbb":@"+ Different"]);
    double maximum=0;
    uint64_t maximumFootprint=footprint();
    for (NSUInteger i=0;i<20;i++) {
        @autoreleasepool {
            start=CFAbsoluteTimeGetCurrent();
            if (i%4==3) [browser previousPart:nil]; else [browser nextPart:nil];
            [browser.textView.layoutManager ensureLayoutForTextContainer:browser.textView.textContainer];
            maximum=MAX(maximum,CFAbsoluteTimeGetCurrent()-start);
            maximumFootprint=MAX(maximumFootprint,footprint());
            CHECK(browser.textView.string.length<3*CTDiffWindowUnits);
        }
    }
    struct rusage usage;
    CHECK(getrusage(RUSAGE_SELF,&usage)==0);
    printf("%lu MiB each, %s: first %.3f ms, worst of 20 transitions %.3f ms, footprint before %llu, observed max %llu, peak RSS %ld bytes\n",
           mib,longLines?"one line":"disjoint lines",initial*1000,maximum*1000,before,maximumFootprint,usage.ru_maxrss);
    CHECK(initial<0.7 && maximum<0.7);
    CHECK(maximumFootprint<=before+96*1024*1024);
}

int main(int argc,char **argv) {
    @autoreleasepool {
        (void)CTCompare;
        CHECK([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"local.bte.audit192.diff"]);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        if (argc>1) testLarge(strtoul(argv[1],NULL,10),argc>2);
        else testPages();
        puts("diff large smoke passed");
    }
}
