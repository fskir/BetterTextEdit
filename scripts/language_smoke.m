#import "App.m"
#define CHECK(v) do { if (!(v)) { NSLog(@"failed: %d",__LINE__); exit(1); } } while (0)
int main(int argc, char **argv) {
 @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp finishLaunching];
    CTApplicationDelegate *d=[CTApplicationDelegate new];
    CTBuildMenu(d);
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
    CHECK([[NSApp.mainMenu itemAtIndex:1].title isEqual:CTLocalized(@"File")]);
    CHECK([d.settingsWindow.title isEqual:CTLocalized(@"Settings")]);
    for (NSView *v in d.settingsWindow.contentView.subviews) {
        CHECK(NSContainsRect(d.settingsWindow.contentView.bounds,v.frame));
        if ([v isKindOfClass:NSTextField.class] && v.fittingSize.width>NSWidth(v.frame)+2) NSLog(@"long %@",[(NSTextField *)v stringValue]);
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
    [sheet cancelOperation:nil];
 }
}
