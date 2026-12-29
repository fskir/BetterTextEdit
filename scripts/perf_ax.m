// xcrun clang -O2 -fobjc-arc scripts/perf_ax.m -framework AppKit -framework ApplicationServices -o build/performance/ax
// One fresh instance and one uniquely named temporary document per run.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <libproc.h>
#import <mach/mach_time.h>
#import <signal.h>
static double ms(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC)/1e6; }
static id attr(id object, NSString *key) {
    if (!object) return nil;
    CFTypeRef value=NULL;
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)object,(__bridge CFStringRef)key,&value);
    return CFBridgingRelease(value);
}
static struct rusage_info_v0 usage(pid_t pid) {
    struct rusage_info_v0 r={0};
    if (proc_pid_rusage(pid,RUSAGE_INFO_V0,(rusage_info_t *)&r)) { perror("proc_pid_rusage"); r.ri_phys_footprint=0; }
    return r;
}
int main(int argc, char **argv) {
    if (argc!=3 && argc!=5) return 2;
    @autoreleasepool {
        NSURL *app=[NSURL fileURLWithPath:@(argv[1])];
        NSString *stem=NSUUID.UUID.UUIDString;
        NSURL *file=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[stem stringByAppendingPathExtension:@"txt"]];
        NSUInteger n=atoi(argv[2])*1024;
        NSString *line=n>1048576 ? [[@"" stringByPaddingToLength:127 withString:@"abcdefg " startingAtIndex:0] stringByAppendingString:@"\n"] : @"abcdefgh 012345\n";
        NSString *text=[@"" stringByPaddingToLength:n withString:line startingAtIndex:0];
        assert([text writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        NSWorkspaceOpenConfiguration *config=NSWorkspaceOpenConfiguration.configuration;
        config.createsNewApplicationInstance=YES;
        config.addsToRecentItems=NO;
        config.arguments=@[@"-ApplePersistenceIgnoreState",@"YES"];
        NSString *profile=NSProcessInfo.processInfo.environment[@"CT_PERF_PROFILE"];
        if (profile.length) {
            config.environment=@{@"CFFIXED_USER_HOME":profile, @"HOME":profile};
            config.arguments=[config.arguments arrayByAddingObjectsFromArray:@[@"-RestoreSession",@"NO",@"-RestoreDrafts",@"NO"]];
        }
        if (argc==5) config.arguments=[config.arguments arrayByAddingObjectsFromArray:@[@"-LineNumbers",@(argv[3]),@"-DisableLineWrap",@(argv[4])]];
        // Argument-domain override applies only to this test process.
        NSString *frame=NSProcessInfo.processInfo.environment[@"CT_COMPARE_FRAME"];
        if (frame && [app.lastPathComponent isEqual:@"BetterTextEdit.app"])
            config.arguments=[config.arguments arrayByAddingObjectsFromArray:@[@"-NSWindow Frame CoolTextEditEditor",frame]];
        NSMutableSet *prior=[NSMutableSet set];
        for (NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications) [prior addObject:@(a.processIdentifier)];
        __block NSRunningApplication *proc=nil;
        __block NSError *err=nil;
        double start=ms();
        [NSWorkspace.sharedWorkspace openURLs:@[file] withApplicationAtURL:app configuration:config
            completionHandler:^(NSRunningApplication *a,NSError *error) {proc=a;err=error;}];
        while (!proc && !err && ms()-start<10000) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
        if (!proc || [prior containsObject:@(proc.processIdentifier)]) {NSLog(@"No new instance %@",err);return 3;}
        pid_t pid=proc.processIdentifier;
        fprintf(stderr,"%d\n",pid); fflush(stderr);
        id ax=CFBridgingRelease(AXUIElementCreateApplication(pid)), window=nil, focus=nil;
        double launched=ms()-start, visible=-1,ready=-1;
        for (int i=0;i<1000 && ms()-start<15000;i++) @autoreleasepool {
            window=attr(ax,@"AXFocusedWindow");
            if ([attr(window,@"AXTitle") containsString:stem]) {
                if (visible<0) visible=ms()-start;
                focus=attr(ax,@"AXFocusedUIElement");
                if ([attr(focus,@"AXRole") isEqual:@"AXTextArea"] && [attr(focus,@"AXNumberOfCharacters") unsignedIntegerValue]==n) {
                    ready=ms()-start;
                    break;
                }
            }
            usleep(5000);
        }
        int result=0;
        if (ready<0) {
            NSLog(@"missing focused temporary document window=%.1f role=%@ count=%@",visible,attr(focus,@"AXRole"),attr(focus,@"AXNumberOfCharacters"));
            result=4;
        } else {
            CGSize size={0};
            id value=attr(window,@"AXSize");
            if (value) AXValueGetValue((__bridge AXValueRef)value,kAXValueCGSizeType,&size);
            if (frame) {
                CFRange r=CFRangeMake(0,1);
                AXValueRef param=AXValueCreate(kAXValueCFRangeType,&r);
                CFTypeRef resultString=NULL;
                AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)focus,
                    kAXAttributedStringForRangeParameterizedAttribute,param,&resultString);
                CFRelease(param);
                NSAttributedString *sample=CFBridgingRelease(resultString);
                if (sample.length) fprintf(stderr,"first glyph %s\n",[[sample attributesAtIndex:0 effectiveRange:nil].description UTF8String]);
            }
            usleep(1200000);
            struct rusage_info_v0 before=usage(pid);
            usleep(2000000);
            struct rusage_info_v0 after=usage(pid);
            mach_timebase_info_data_t clock;
            mach_timebase_info(&clock);
            double scale=(double)clock.numer/clock.denom/1e6;
            double idle=(!before.ri_phys_footprint || !after.ri_phys_footprint) ? NAN : ((after.ri_user_time-before.ri_user_time)+(after.ri_system_time-before.ri_system_time))*scale;
            printf("launch,%.3f,%.3f,%.3f,%.0f,%.0f,%llu,%llu,%.4f,%llu\n",launched,visible,ready,
                   size.width,size.height,after.ri_phys_footprint,after.ri_resident_size,idle/20.,after.ri_interrupt_wkups-before.ri_interrupt_wkups);
            for (int i=0;i<12;i++) {
                if (![attr(window,@"AXTitle") containsString:stem] ||
                    ![focus isEqual:attr(ax,@"AXFocusedUIElement")] || ![attr(focus,@"AXNumberOfCharacters") isEqual:@(n+i)]) {result=5; break;}
                double t=ms();
                AXError e=AXUIElementSetAttributeValue((__bridge AXUIElementRef)focus,kAXSelectedTextAttribute,CFSTR("x"));
                if (e || ![attr(focus,@"AXNumberOfCharacters") isEqual:@(n+i+1)]) {fprintf(stderr,"AX insert failed %d\n",e);result=6;break;}
                printf("edit,%.4f\n",ms()-t);
            }
            struct rusage_info_v0 done=usage(pid);
            printf("cpu,%.5f\n",((done.ri_user_time-after.ri_user_time)+(done.ri_system_time-after.ri_system_time))*scale);
        }
        if (!proc.terminated) kill(pid,SIGTERM);
        [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        return result;
    }
}
