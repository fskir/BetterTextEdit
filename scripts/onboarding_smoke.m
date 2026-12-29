#import "App.m"
#define CHECK(x) do { if (!(x)) { NSLog(@"failed %d %s",__LINE__,#x); exit(1); } } while(0)
static void settle(double s) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:s]]; }
static void capture(CTWelcome *tour) {
    if (!getenv("CT_TOUR_SHOTS")) return;
    settle(.5);
    NSView *body=tour.window.contentView;
    NSBitmapImageRep *rep=[body bitmapImageRepForCachingDisplayInRect:body.bounds];
    [body cacheDisplayInRect:body.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithFormat:@"build/tour%ld.png",tour.page] atomically:YES];
}
int main(void) {
 @autoreleasepool {
    [NSApplication sharedApplication]; [NSApp finishLaunching];
    CTApplicationDelegate *app=[CTApplicationDelegate new];
    CTBuildMenu(app);
    NSUInteger count=NSDocumentController.sharedDocumentController.documents.count;
    __weak CTEditor *editor;
    __weak CTWelcome *old;
    @autoreleasepool {
        [app welcomeTour:nil];
        CTWelcome *tour=app.welcome;
        old=tour;
        capture(tour);
        for (int i=CTMove;i<=CTList;i++) {
            [tour next:nil];
            CHECK(tour.demo.textView.window==tour.window);
            CHECK(tour.demo.textView.accessibilityLabel.length);
            CHECK(tour.keyButton.accessibilityLabel.length);
            editor=tour.demo;
            capture(tour);
            NSUInteger flags=i==CTMove?NSEventModifierFlagOption:NSEventModifierFlagCommand;
            if (i==CTList) flags|=NSEventModifierFlagShift;
            NSEvent *e=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:tour.window.windowNumber context:nil characters:@"й" charactersIgnoringModifiers:@"й" isARepeat:NO keyCode:i==CTMove?126:i==CTCopy?2:46];
            CHECK([tour.window performKeyEquivalent:e]);
            if (i==CTList) {
                CHECK(tour.demo.markdownMode);
                [tour tryExample:tour.keyButton];
            }
            CHECK([tour.feedbackLabel.stringValue hasPrefix:@"✓"]);
            [tour resetExample:nil];
            CHECK(![tour.feedbackLabel.stringValue hasPrefix:@"✓"]);
        }
        [tour next:nil]; capture(tour);
        CHECK(tour.draftSwitch.enabled==CTSessionEnabled());
        [tour back:nil];
        CHECK(tour.page==CTList && tour.demo && !tour.demo.markdownMode);
        [tour next:nil];
        CHECK([tour.sessionSample.stringValue hasPrefix:CTLocalized(@"Milk")]);
        NSSegmentedControl *tabs=(id)tour.sessionSample.superview.subviews.firstObject;
        CHECK([tabs isKindOfClass:NSSegmentedControl.class]);
        tabs.selectedSegment=2;
        [tabs sendAction:tabs.action to:tabs.target];
        CHECK([tour.sessionSample.stringValue hasPrefix:CTLocalized(@"Pack a bag")]);
        [tour next:nil]; capture(tour);
        CHECK(tour.formats.count==8);
        for (NSButton *box in tour.formats) box.state=NO;
        [tour apply:nil];
        settle(1.4);
        CHECK(!app.welcome);
    }
    settle(.25);
    CHECK(!editor && !old);
    for (int i=0;i<20;i++) @autoreleasepool {
        [app welcomeTour:nil]; [app.welcome next:nil]; [app interruptWelcome];
        CHECK(!app.welcome);
    }
    CHECK(count==NSDocumentController.sharedDocumentController.documents.count);
    puts("welcome passed");
 }
}
