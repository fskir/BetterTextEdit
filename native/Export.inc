@interface CTExport : NSObject <NSFilePromiseProviderDelegate, NSDraggingSource>
@property(copy) NSString *name;
@property(copy) NSData *bytes;
@end
@implementation CTExport
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type { return self.name; }
- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url completionHandler:(void (^)(NSError *))completion {
    NSError *error=nil;
    [self.bytes writeToURL:url options:NSDataWritingWithoutOverwriting error:&error];
    completion(error);
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context { return NSDragOperationCopy; }
+ (void)drag:(CTTextDocument *)doc event:(NSEvent *)event view:(NSView *)view {
    CTExport *export=[CTExport new];
    export.bytes=[doc.editor.sourceText dataUsingEncoding:NSUTF8StringEncoding];
    if (!export.bytes) return;
    NSString *name=(doc.fileURL.lastPathComponent ?: doc.displayName).lastPathComponent;
    NSString *ext=doc.editor.markdownMode?@"md":@"txt";
    export.name=[name.pathExtension.lowercaseString isEqual:ext]?name:[name stringByAppendingPathExtension:ext];
    NSFilePromiseProvider *provider=[[NSFilePromiseProvider alloc] initWithFileType:[UTType typeWithFilenameExtension:ext].identifier delegate:export];
    provider.userInfo=export;
    NSDraggingItem *item=[[NSDraggingItem alloc] initWithPasteboardWriter:provider];
    NSPoint pos=[view convertPoint:event.locationInWindow fromView:nil];
    [item setDraggingFrame:NSMakeRect(pos.x-16,pos.y-16,32,32) contents:[NSWorkspace.sharedWorkspace iconForContentType:UTTypePlainText]];
    [view beginDraggingSessionWithItems:@[item] event:event source:export];
}
@end
