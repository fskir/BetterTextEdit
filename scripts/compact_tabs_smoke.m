#import "App.m"

static void settle(void) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
    [NSApp updateWindows];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

static int failures;
static BOOL expectSpace;
static void checkTabs(CTDocumentWindow *w, NSUInteger count) {
    settle();
    NSTitlebarAccessoryViewController *strip = w.titlebarAccessoryViewControllers.firstObject;
    NSRect rect = [strip.view convertRect:strip.view.bounds toView:nil];
    NSView *drop=strip.view.subviews.lastObject;
    if (![drop isKindOfClass:CTTabDropView.class] || !NSEqualRects(drop.frame,strip.view.bounds) ||
        ![drop.registeredDraggedTypes containsObject:NSPasteboardTypeFileURL]) { NSLog(@"DROP FAIL %@ %@ %@ %@",drop.class,NSStringFromRect(drop.frame),NSStringFromRect(strip.view.bounds),drop.registeredDraggedTypes); failures++; }
    CGFloat height = NSHeight(w.frame) - NSMaxY(w.contentLayoutRect);
    for (NSNumber *kind in @[@(NSWindowCloseButton),@(NSWindowMiniaturizeButton),@(NSWindowZoomButton)]) {
        NSButton *button=[w standardWindowButton:kind.integerValue];
        NSRect bounds=[button convertRect:button.bounds toView:nil];
        if (!button || button.hidden || NSMaxX(bounds)>=NSMinX(rect) ||
            NSMidY(bounds)<NSMinY(rect) || NSMidY(bounds)>NSMaxY(rect)) failures++;
    }
    NSView *hit = [w.contentView.superview hitTest:NSMakePoint(NSMinX(rect)+55, NSHeight(w.frame)-20)];
    NSLog(@"tabs %lu visible %d title %ld width %.0f height %.0f strip %@ hit %@ %@", w.tabGroup.windows.count,
        w.tabGroup.isTabBarVisible, w.titleVisibility, NSWidth(w.frame), height, NSStringFromRect(rect), hit.class, hit.accessibilitySubrole);
    if (w.tabGroup.windows.count != count || w.titleVisibility != NSWindowTitleHidden ||
        height > 48 || NSMinX(rect) < 70 || NSMaxX(rect) > NSWidth(w.frame) + (expectSpace ? 0 : 2) ||
        ![hit.accessibilitySubrole isEqual:NSAccessibilityTabButtonSubrole]) failures++;
    NSView *plus = [w.contentView.superview hitTest:NSMakePoint(NSMaxX(rect)-14, NSHeight(w.frame)-20)];
    CGFloat scale = w.backingScaleFactor;
    for (NSView *control in @[hit, plus]) {
        NSRect frame = [control convertRect:control.bounds toView:nil];
        CGFloat top = (NSHeight(w.frame) - 1 - NSMaxY(frame)) * scale;
        CGFloat bottom = (NSMinY(frame) - NSMaxY(w.contentLayoutRect)) * scale;
        if (fabs(top - bottom) > (scale == 1 ? 1 : 0.01)) {
            NSLog(@"Unequal vertical gaps %@: %.1f and %.1f px", NSStringFromRect(frame), top, bottom);
            failures++;
        }
    }
    CGFloat gap = NSWidth(w.frame) - NSMaxX([plus convertRect:plus.bounds toView:nil]);
    if (expectSpace) gap -= 27;
    else {
        CGFloat top=NSHeight(w.frame)-NSMaxY([plus convertRect:plus.bounds toView:nil]);
        NSLog(@"Plus gaps %.2f %.2f",top,gap);
        if (fabs(top-gap)*scale>0.51) failures++;
    }
    if (![plus isKindOfClass:NSButton.class] || gap < 4 || gap > 12) {
        NSLog(@"Unexpected add button %@, right inset %.1f", plus, gap);
        failures++;
    }
}

static void setClassic(NSSwitch *style, BOOL enabled, CTDocumentWindow *w) {
    NSRect frame = w.frame;
    style.state = enabled;
    [style sendAction:style.action to:style.target];
    settle();
    if (!NSEqualRects(frame, w.frame)) { NSLog(@"Frame changed %@ -> %@", NSStringFromRect(frame), NSStringFromRect(w.frame)); failures++; }
    if (enabled) {
        CGFloat height = NSHeight(w.frame) - NSMaxY(w.contentLayoutRect);
        NSLog(@"classic %.0f, title %ld, tabs %lu", height, w.titleVisibility, w.tabGroup.windows.count);
        if (w.toolbar || w.titleVisibility != NSWindowTitleVisible ||
            (w.tabGroup.windows.count > 1 ? height < 60 : height > 40)) failures++;
    }
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        if (![NSProcessInfo.processInfo.arguments containsObject:@"--expect-off"])
            [NSUserDefaults.standardUserDefaults removeObjectForKey:CTTabDragSpaceKey];
        CTApplicationDelegate *delegate = [CTApplicationDelegate new];
        [delegate showSettings:nil];
        NSSwitch *space = nil, *style = nil;
        for (NSView *view in delegate.settingsWindow.contentView.subviews)
            if ([view.identifier isEqual:CTTabDragSpaceKey]) space = (NSSwitch *)view;
            else if ([view.identifier isEqual:CTClassicTabsKey]) style = (NSSwitch *)view;
        if (!style || style.state || !space.enabled) return 3;
        expectSpace = ![NSProcessInfo.processInfo.arguments containsObject:@"--expect-off"];
        if (!space || space.state != expectSpace) return 2;
        [delegate.settingsWindow orderOut:nil];
        CTTextDocument *a = [[CTTextDocument alloc] initWithType:@"Plain Text" error:NULL];
        CTTextDocument *b = [[CTTextDocument alloc] initWithType:@"Plain Text" error:NULL];
        [a makeWindowControllers];
        [b makeWindowControllers];
        CTDocumentWindow *first = (id)a.windowControllers.firstObject.window;
        CTDocumentWindow *second = (id)b.windowControllers.firstObject.window;
        [a showWindows];
        checkTabs(first, 1);
        b.displayName = @"Заморозка добавления новых функций";
        [second.windowController synchronizeWindowTitleWithDocumentName];
        [b updateChangeCount:NSChangeDone];
        [b showWindows];
        checkTabs(second, 2);
        CTTextDocument *c = [[CTTextDocument alloc] initWithType:@"Plain Text" error:NULL];
        [c makeWindowControllers];
        c.displayName=@"1.1.0–";
        [c showWindows];
        CTDocumentWindow *third=(id)c.windowControllers.firstObject.window;
        [third setFrame:NSMakeRect(100, 200, 917, 500) display:YES];
        checkTabs(third, 3);
        [c close];
        [second makeKeyAndOrderFront:nil];
        checkTabs(second, 2);
        [second setFrame:NSMakeRect(100, 200, 360, 400) display:YES];
        checkTabs(second, 2);
        CTChangeTab(second, NO);
        checkTabs(first, 2);
        [first setFrame:NSMakeRect(100, 200, 850, 500) display:YES];
        checkTabs(first, 2);
        CTChangeTab(first, NO);
        checkTabs(second, 2);
        setClassic(style, YES, second);
        if (space.enabled) failures++;
        CTChangeTab(second, NO);
        setClassic(style, YES, first);
        setClassic(style, NO, first);
        if (!space.enabled || space.state != expectSpace) failures++;
        checkTabs(first, 2);
        CTChangeTab(first, NO);
        checkTabs(second, 2);
        [second togglePin:nil];
        checkTabs(second, 2);
        [second moveTabToNewWindow:nil];
        checkTabs(second, 1);
        checkTabs(first, 1);
        setClassic(style, YES, first);
        setClassic(style, NO, first);
        checkTabs(first, 1);
        checkTabs(second, 1);
        expectSpace = !expectSpace;
        space.state = expectSpace;
        [space sendAction:space.action to:space.target];
        checkTabs(first, 1);
        checkTabs(second, 1);
        [NSUserDefaults.standardUserDefaults synchronize];
        return failures ? 1 : 0;
    }
}
