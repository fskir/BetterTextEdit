#import "App.m"
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        CTApplicationDelegate *delegate = [CTApplicationDelegate new];
        [NSApp addObserver:delegate forKeyPath:@"effectiveAppearance" options:NSKeyValueObservingOptionInitial context:&CTIconContext];
        for (NSNumber *theme in @[@1,@2,@1]) {
            [delegate applyTheme:theme.integerValue];
            NSString *name = theme.integerValue == 2 ? @"Dark" : @"Light";
            NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:@"png"];
            NSImage *expected = [[NSImage alloc] initWithContentsOfURL:url];
            NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:[(NSImageView *)NSApp.dockTile.contentView image].TIFFRepresentation];
            NSColor *pixel = [[rep colorAtX:rep.pixelsWide/2 y:rep.pixelsHigh*2/5] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            NSLog(@"%@ %@",name,pixel);
            if (!expected || !pixel || (theme.integerValue == 2 ? pixel.redComponent > .35 : pixel.redComponent < .7)) return 1;
            NSLog(@"%@ OK",name);
        }
        [NSApp removeObserver:delegate forKeyPath:@"effectiveAppearance" context:&CTIconContext];
    }
}
