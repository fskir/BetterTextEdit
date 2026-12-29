#import "App.m"
#define CHECK(v) do { if (!(v)) { NSLog(@"failed: %d",__LINE__); exit(1); } } while (0)
static int failures;
static void checkWidth(NSString *label,CGFloat needed,CGFloat available) {
    if (needed>available+1) {
        NSLog(@"CLIP %@ %.1f > %.1f",label,needed,available);
        failures++;
    }
}
static void checkControls(NSView *root) {
    for (NSView *v in root.subviews) {
        if (v.hidden) continue;
        if ([v isKindOfClass:NSTabView.class]) {
            NSTabView *tabs=(id)v;
            for (NSTabViewItem *tab in tabs.tabViewItems) checkControls(tab.view);
        } else if ([v isKindOfClass:NSTextField.class]) {
            NSTextField *f=(id)v;
            if (f.editable || (f.toolTip.length && ![root isKindOfClass:CTSearchBar.class])) continue;
            if (f.lineBreakMode==NSLineBreakByWordWrapping && f.maximumNumberOfLines!=1) {
                NSSize size=[f.cell cellSizeForBounds:NSMakeRect(0,0,NSWidth(f.bounds),1000)];
                checkWidth(f.stringValue,size.height,NSHeight(f.bounds));
            } else checkWidth(f.stringValue,f.intrinsicContentSize.width,NSWidth(f.frame));
        } else if ([v isKindOfClass:NSButton.class] && ![v isKindOfClass:NSPopUpButton.class]) {
            checkWidth([(NSButton *)v title],v.fittingSize.width,NSWidth(v.frame));
        } else if ([v isKindOfClass:NSSegmentedControl.class]) {
            checkWidth([(NSControl *)v accessibilityLabel],v.intrinsicContentSize.width,NSWidth(v.frame));
        }
    }
}
static void checkFind(NSString *lang) {
    CTSearchBar *bar=[CTSearchBar new];
    CHECK([bar.regex.title isEqual:@"RegEx"]);
    bar.wantsLayer=YES;
    bar.layer.backgroundColor=NSColor.windowBackgroundColor.CGColor;
    NSString *count=[NSString stringWithFormat:CTLocalized(@"Matches: %lu"),123456789UL];
    for (NSString *msg in @[@"",CTLocalized(@"Select text again"),CTLocalized(@"Invalid expression"),CTLocalized(@"Search limit exceeded"),CTLocalized(@"Text changed. Search again."),CTLocalized(@"Cannot safely replace these matches"),count]) {
        [bar showInfo:msg];
        for (NSInteger mode=0;mode<2;mode++) {
            bar.replace.state=mode;
            for (NSNumber *width in @[@360,@400,@480,@500,@560,@640,@720,@950]) {
                [bar setFrameSize:NSMakeSize(width.doubleValue,NSHeight(bar.frame))];
                [bar resize:nil];
                checkControls(bar);
                if (width.integerValue>=720 && !msg.length) CHECK(NSHeight(bar.frame)==(mode?67:37));
                for (NSTextField *field in @[bar.query,bar.value]) {
                    if (field.hidden) continue;
                    CGFloat needed=[field.placeholderString sizeWithAttributes:@{NSFontAttributeName:field.font}].width+16;
                    checkWidth(field.placeholderString,needed,NSWidth(field.frame));
                }
                if (width.integerValue==360 && mode && [msg isEqual:count]) {
                    NSBitmapImageRep *img=[bar bitmapImageRepForCachingDisplayInRect:bar.bounds];
                    [bar cacheDisplayInRect:bar.bounds toBitmapImageRep:img];
                    [[img representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                        writeToFile:[NSString stringWithFormat:@"build/language-tests/find-%@.png",lang] atomically:YES];
                }
                for (NSView *v in bar.subviews) {
                    if (v.hidden) continue;
                    CHECK(NSContainsRect(bar.bounds,v.frame));
                    for (NSView *other in bar.subviews) if (!other.hidden && v!=other) CHECK(!NSIntersectsRect(v.frame,other.frame));
                }
            }
        }
    }
}
int main(int argc, char **argv) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp finishLaunching];
    CTApplicationDelegate *d=[CTApplicationDelegate new];
    CTBuildMenu(d);
    [d welcomeTour:nil];
    CHECK(d.welcome.window.tabbingMode==NSWindowTabbingModeDisallowed);
    for (NSInteger page=CTIntro;page<=CTFormatsPage;page++) {
        if (page) [d.welcome next:nil];
        [d.welcome.window.contentView layoutSubtreeIfNeeded];
        NSStackView *stack=d.welcome.stack;
        checkControls(stack);
        CHECK(NSContainsRect(d.welcome.window.contentView.bounds,stack.frame));
        for (NSView *v in stack.arrangedSubviews) {
            if ([v isKindOfClass:NSStackView.class]) checkControls(v);
            if ([v isKindOfClass:NSTextField.class]) CHECK(NSHeight(v.frame)>0);
        }
    }
    CHECK(d.welcome.formats.count==8 && (!d.welcome.formats.lastObject.enabled || !d.welcome.formats.lastObject.state));
    [d interruptWelcome];
    CHECK(!d.welcome);
    [d showSettings:nil];
    NSPopUpButton *button=d.languageControl;
    NSString *actual=NSBundle.mainBundle.preferredLocalizations.firstObject;
    NSLog(@"lang=%@ choice=%@ file=%@ title=%@",actual,button.selectedItem.representedObject,[NSApp.mainMenu itemAtIndex:1].title,d.settingsWindow.title);
    CHECK(button.numberOfItems==12);
    NSString *expected=@(getenv("EXPECT_LANGUAGE"));
    if ([expected isEqual:@"auto"]) CHECK(button.indexOfSelectedItem==0);
    else {
        CHECK([expected isEqual:actual]);
        CHECK([button.selectedItem.representedObject isEqual:expected]);
    }
    NSView *root=d.settingsWindow.contentView;
    root.wantsLayer=YES;
    root.layer.backgroundColor=NSColor.windowBackgroundColor.CGColor;
    [root layoutSubtreeIfNeeded];
    NSBitmapImageRep *image=[root bitmapImageRepForCachingDisplayInRect:root.bounds];
    [root cacheDisplayInRect:root.bounds toBitmapImageRep:image];
    [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
        writeToFile:[NSString stringWithFormat:@"build/language-tests/%@.png",actual] atomically:YES];
    CHECK([CTLocalized(@"Replace action") length]>0);
    CHECK(![CTLocalized(@"Replace action") isEqual:@"Replace action"]);
    if (![actual isEqual:@"en"]) {
        for (NSString *key in @[@"Preview replacements",@"Select text again",@"No previous version",@"Local text history · newest first",@"Keep Local",@"Identical text",@"Invalid JSON",@"Find in Open Tabs",@"Compare…"])
            CHECK(![CTLocalized(key) isEqual:key]);
    }
    CHECK([[NSApp.mainMenu itemAtIndex:1].title isEqual:CTLocalized(@"File")]);
    CHECK([d.settingsWindow.title isEqual:CTLocalized(@"Settings")]);
    checkFind(actual);
    checkControls(root);
    for (NSView *v in d.settingsWindow.contentView.subviews) {
        CHECK(NSContainsRect(d.settingsWindow.contentView.bounds,v.frame));
    }
    if (getenv("NEXT_LANGUAGE")) {
        NSString *next=@(getenv("NEXT_LANGUAGE"));
        NSInteger index=[next isEqual:@"auto"] ? 0 : [button indexOfItemWithRepresentedObject:next];
        CHECK(index>=0);
        [button selectItemAtIndex:index];
        [button sendAction:button.action to:button.target];
        [NSUserDefaults.standardUserDefaults synchronize];
    }
    [d editDefaultMetadata:nil];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.25]];
    NSWindow *sheet=d.settingsWindow.attachedSheet;
    CHECK(sheet);
    NSDictionary *fields=[sheet valueForKey:@"fields"];
    CHECK(fields.count==20 && fields[@"Language"] && fields[@"Author"]);
    CHECK([[fields[@"Author"] accessibilityLabel] isEqual:CTLocalized(@"Author")]);
    checkControls(sheet.contentView);
    [sheet cancelOperation:nil];
    for (NSString *key in @[@"Line spacing (pt)",@"Paragraph spacing (pt)",@"Horizontal inset (pt)",@"Vertical inset (pt)",@"Wrap at columns (0 = window)",@"Characters excluding spaces",@"Speaking (≈ min)",@"Reading (≈ min)"]) {
        NSTextField *label=[NSTextField labelWithString:CTLocalized(key)];
        checkWidth(label.stringValue,label.fittingSize.width,241);
    }
    for (NSString *key in @[@"Normalize unusual spaces",@"Remove zero-width spaces and BOM",@"Collapse repeated spaces",@"Trim trailing whitespace",@"Keep at most one blank line"]) {
        NSButton *box=[NSButton checkboxWithTitle:CTLocalized(key) target:nil action:NULL];
        checkWidth(box.title,box.fittingSize.width,400);
    }
    for (NSInteger i=0;i<3;i++) {
        NSWindow *host=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,710,500) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        NSTextView *tv=[[NSTextView alloc] initWithFrame:host.contentView.bounds];
        host.contentView=tv;
        tv.string=@"One two three";
        tv.selectedRange=NSMakeRange(0,3);
        [host orderFront:nil];
        CTTextFormat format={NSUTF8StringEncoding,0};
        if (i==0) CTShowMetadata(host,@"Test",nil,tv.string,format,@{},^(NSDictionary *values){});
        else if (i==1) CTShowWordCount(tv);
        else CTShowStatistics(tv,tv.string,format);
        CHECK(host.attachedSheet);
        [host.attachedSheet.contentView layoutSubtreeIfNeeded];
        checkControls(host.attachedSheet.contentView);
        [host.attachedSheet cancelOperation:nil];
        [host orderOut:nil];
    }
    NSLog(@"overflows %d",failures);
    CHECK(failures==0);
 }
}
