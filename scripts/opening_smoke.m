#import "App.m"
#import "Editor.m"
#define VERIFY(...) do { if (!(__VA_ARGS__)) { NSLog(@"failed: %d",__LINE__); exit(1); } } while(0)
@interface CTMockDrag : NSObject
@property NSPoint draggingLocation;
@property(strong) NSPasteboard *draggingPasteboard;
@end
@implementation CTMockDrag
@end
@interface CTPanelProbe : NSObject
@property(copy) NSArray *allowedContentTypes;
@property BOOL allowsMultipleSelection,canChooseDirectories;
@end
@implementation CTPanelProbe
- (void)beginWithCompletionHandler:(void (^)(NSInteger))block { block(NSModalResponseCancel); }
@end
int main(void) {
 @autoreleasepool {
    CTFileController *dc=[CTFileController new];
    [NSApplication sharedApplication]; [NSApp finishLaunching];
    VERIFY(dc==NSDocumentController.sharedDocumentController);
    CTPanelProbe *panel=[CTPanelProbe new];
    [dc beginOpenPanel:(id)panel forTypes:@[@"public.plain-text"] completionHandler:^(NSInteger response) { VERIFY(response==NSModalResponseCancel); }];
    VERIFY(panel.allowsMultipleSelection && [UTTypeJSON conformsToType:panel.allowedContentTypes.firstObject]);

    [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"RestoreSession"];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *base=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
    VERIFY([fm createDirectoryAtURL:base withIntermediateDirectories:YES attributes:nil error:nil]);
    NSString *s=[@"{\"val\":\"" stringByPaddingToLength:310000 withString:@"hello аб 🌟 " startingAtIndex:0];
    s=[s stringByAppendingString:@"\"}"];
    for (NSString *name in @[@"result.json",@"any.unknown123",@"doc.md",@"empty",@"notes.yaml"]) {
        NSURL *url=[base URLByAppendingPathComponent:name];
        NSString *str=[name isEqual:@"result.json"]?s:([name isEqual:@"empty"]?@"":@"текст");
        VERIFY([str writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        __block BOOL done=NO;
        [dc openDocumentWithContentsOfURL:url display:YES completionHandler:^(NSDocument *file,BOOL existing,NSError *error) {
            if (error) NSLog(@"%@",error);
            VERIFY(file && !error && !existing);
            CTTextDocument *doc=(id)file;
            VERIFY([doc.editor.sourceText isEqual:str]);
            VERIFY(doc.editor.markdownMode==[name hasSuffix:@".md"]);
            CTDocumentWindow *w=(id)doc.windowForSheet;
            NSPasteboard *pb=[NSPasteboard pasteboardWithUniqueName];
            if (str==s) {
                CTLongLineView *reader=(id)[doc.editor displayView];
                VERIFY([reader isKindOfClass:CTLongLineView.class]);
                VERIFY(reader.editable && NSEqualRanges(reader.selectedRange,NSMakeRange(0,0)));
                [reader selectAll:nil];
                VERIFY([reader writeSelectionToPasteboard:pb type:NSPasteboardTypeString]);
                VERIFY([[pb stringForType:NSPasteboardTypeString] isEqual:str]);
                VERIFY([[doc dataOfType:doc.fileType error:nil] isEqual:[str dataUsingEncoding:NSUTF8StringEncoding]]);
                reader.selectedRange=NSMakeRange(2046,18);
                NSRange r=reader.sourceSelection;
                VERIFY(reader.editable);
                NSUndoManager *undo=doc.editor.editorUndoManager;
                [undo beginUndoGrouping];
                [reader insertText:@"New\n🌟" replacementRange:reader.selectedRange];
                [undo endUndoGrouping];
                NSString *expected=[str stringByReplacingCharactersInRange:r withString:@"New\n🌟"];
                VERIFY([doc.editor.sourceText isEqual:expected]);
                VERIFY([doc.editor.sourceData isEqual:[expected dataUsingEncoding:NSUTF8StringEncoding]]);
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.03]];
                VERIFY(doc.isDocumentEdited);
                NSURL *out=[base URLByAppendingPathComponent:@"copy.json"];
                VERIFY([doc writeToURL:out ofType:doc.fileType error:nil]);
                VERIFY([[NSData dataWithContentsOfURL:out] isEqual:[expected dataUsingEncoding:NSUTF8StringEncoding]]);
                [undo undo]; VERIFY([doc.editor.sourceText isEqual:str]);
                [undo redo]; VERIFY([doc.editor.sourceText isEqual:expected]);
                [undo undo]; VERIFY([doc.editor.sourceText isEqual:str]);
                VERIFY(NSEqualRanges(reader.sourceSelection,r));
                for (int direction=0;direction<2;direction++) {
                    NSUInteger edge=reader.breaks.firstIndex;
                    NSUInteger offset=[reader sourceOffset:edge];
                    NSRange remove=[str rangeOfComposedCharacterSequenceAtIndex:offset-(direction?0:1)];
                    reader.selectedRange=NSMakeRange(edge+(direction?0:1),0);
                    if (direction) [reader deleteForward:nil]; else [reader deleteBackward:nil];
                    VERIFY([doc.editor.sourceText isEqual:[str stringByReplacingCharactersInRange:remove withString:@""]]);
                    [undo undo]; VERIFY([doc.editor.sourceText isEqual:str]);
                }
                NSString *addition=[@"" stringByPaddingToLength:15000 withString:@"a" startingAtIndex:0];
                [reader insertText:addition replacementRange:NSMakeRange(0,0)];
                VERIFY(reader.breaks.firstIndex==2048);
                VERIFY([doc.editor.sourceText isEqual:[addition stringByAppendingString:str]]);
                [undo undo];
                VERIFY([doc.editor displayView]==reader && [doc.editor.sourceText isEqual:str]);
            }
            [pb clearContents]; [pb writeObjects:@[url]];
            CTMockDrag *drag=[CTMockDrag new]; drag.draggingPasteboard=pb;
            VERIFY(CTDroppedPaths(pb).count==1);
            for (NSNumber *x in @[@125,@(NSWidth(w.frame)-22)]) {
                drag.draggingLocation=NSMakePoint(x.doubleValue,NSHeight(w.frame)-18);
                VERIFY([w draggingEntered:(id)drag]==NSDragOperationCopy);
            }
            drag.draggingLocation=NSMakePoint(150,90);
            VERIFY([w draggingEntered:(id)drag]==NSDragOperationNone);
            [pb releaseGlobally];
            [doc close];
            done=YES;
        }];
        NSDate *limit=[NSDate dateWithTimeIntervalSinceNow:8];
        while(!done && limit.timeIntervalSinceNow>0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
        VERIFY(done);
    }
    // The destination can be a visible window that never became key. A
    // different previously presented document must not receive its files.
    CTTextDocument *background=(id)[dc openUntitledDocumentAndDisplay:YES error:nil];
    NSWindow *unrelated=background.windowForSheet;
    CTTextDocument *draft=(id)[dc openUntitledDocumentAndDisplay:NO error:nil];
    [draft makeWindowControllers];
    CTDocumentWindow *original=(id)draft.windowForSheet;
    [original orderFrontRegardless];
    VERIFY(!original.isKeyWindow && original.tabGroup.windows.count==1);
    [draft.editor.textView insertText:@"keep draft" replacementRange:NSMakeRange(0,0)];
    draft.editor.textView.selectedRange=NSMakeRange(2,3);
    NSPasteboard *board=[NSPasteboard pasteboardWithUniqueName];
    NSURL *json=[base URLByAppendingPathComponent:@"result.json"];
    NSURL *other=[base URLByAppendingPathComponent:@"notes.yaml"];
    [board writeObjects:@[json,other]];
    CTMockDrag *drop=[CTMockDrag new];
    drop.draggingPasteboard=board;
    drop.draggingLocation=NSMakePoint(135,NSHeight(original.frame)-18);
    VERIFY([original performDragOperation:(id)drop]);
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
    VERIFY(dc.documents.count==4 && original.tabGroup.windows.count==3);
    VERIFY(original.tabGroup.windows.firstObject==original);
    VERIFY(unrelated.tabGroup.windows.count==1 && unrelated.windowController.document==background);
    CTTextDocument *file=(id)[dc documentForURL:other];
    VERIFY(file && [dc documentForURL:json]);
    [file.editor.textView insertText:@"local " replacementRange:NSMakeRange(0,0)];
    [board clearContents]; [board writeObjects:@[other]];
    VERIFY([original performDragOperation:(id)drop]);
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.15]];
    VERIFY(dc.documents.count==4 && [dc documentForURL:other]==file);
    VERIFY([file.editor.sourceText isEqual:@"local текст"]);
    VERIFY([[NSString stringWithContentsOfURL:other encoding:NSUTF8StringEncoding error:nil] isEqual:@"текст"]);
    original.tabGroup.selectedWindow=original;
    [original makeKeyAndOrderFront:nil];
    VERIFY(original.windowController.document==draft && draft.isDocumentEdited);
    VERIFY([draft.editor.sourceText isEqual:@"keep draft"]);
    VERIFY(NSEqualRanges(draft.editor.textView.selectedRange,NSMakeRange(2,3)));
    VERIFY(draft.editor.editorUndoManager.canUndo);
    [draft.editor.editorUndoManager undo];
    VERIFY(!draft.editor.sourceText.length);
    [board releaseGlobally];
    VERIFY(CTLikelyBinary([NSData dataWithBytes:"\x89PNG\r\n" length:6]));
    VERIFY([fm removeItemAtURL:base error:nil]);
    puts("open and long-line checks passed");
 }
}
