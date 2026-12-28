#import "App.m"
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        NSHashTable *docs=[NSHashTable weakObjectsHashTable];
        NSHashTable *editors=[NSHashTable weakObjectsHashTable];
        NSHashTable *views=[NSHashTable weakObjectsHashTable];
        for (int i=0;i<32;i++) @autoreleasepool {
            CTTextDocument *d=[[CTTextDocument alloc] initWithType:i%2 ? @"Markdown":@"Plain Text" error:nil];
            [d makeWindowControllers];
            [docs addObject:d];
            [editors addObject:d.editor];
            NSTextView *t=d.editor.textView;
            [views addObject:t];
            [t insertText:@"**пример**\n" replacementRange:NSMakeRange(0,0)];
            [d changeMetadata:@{@"author":@"test"}];
            [d close];
        }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.2]];
        printf("live documents=%lu editors=%lu views=%lu\n",docs.allObjects.count,editors.allObjects.count,views.allObjects.count);
        return (docs.allObjects.count || editors.allObjects.count || views.allObjects.count) ? 1:0;
    }
}
