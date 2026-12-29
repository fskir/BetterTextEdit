// Mirror each primitive edit, including nested AppKit edit transactions, before
// TextKit coalesces their ranges. Synthetic line breaks belong only to layout.
@interface CTChunkStorage : NSTextStorage
@property(strong) NSMutableAttributedString *backing;
@property(copy) void (^change)(NSRange,NSString *);
@end
@implementation CTChunkStorage
- (instancetype)init {
    if ((self=[super init])) _backing=[NSMutableAttributedString new];
    return self;
}
- (NSString *)string { return _backing.string; }
- (NSDictionary *)attributesAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
    return [_backing attributesAtIndex:index effectiveRange:range];
}
- (void)setAttributes:(NSDictionary *)attributes range:(NSRange)range {
    [_backing setAttributes:attributes range:range];
    [self edited:NSTextStorageEditedAttributes range:range changeInLength:0];
}
- (void)replaceCharactersInRange:(NSRange)range withString:(NSString *)value {
    NSString *insert=[value copy];
    if (_change) _change(range,insert);
    [_backing replaceCharactersInRange:range withString:insert];
    [self edited:NSTextStorageEditedCharacters range:range changeInLength:(NSInteger)insert.length-(NSInteger)range.length];
}
@end

@interface CTEditor (LongLineEdits)
- (void)editSourceRange:(NSRange)range value:(NSString *)value selection:(NSRange)selection;
@end
@interface CTLongLineView : NSTextView
@property(copy) NSString *original;
@property(strong) NSMutableIndexSet *breaks;
@property(weak) CTEditor *editor;
@property BOOL loading,needsReflow;
- (void)loadText:(NSString *)source;
@end
@implementation CTLongLineView
- (void)connect:(CTEditor *)editor {
    self.editor=editor;
    CTChunkStorage *storage=[CTChunkStorage new];
    self.textContentStorage.textStorage=storage;
    __weak CTLongLineView *weak=self;
    storage.change=^(NSRange r,NSString *insert){
        CTLongLineView *view=weak;
        if (!view || view.loading) return;
        NSUInteger start=[view sourceOffset:r.location];
        NSRange source=NSMakeRange(start,[view sourceOffset:NSMaxRange(r)]-start);
        NSRange selection=view.sourceSelection;
        if (insert.length>2048 || [view.breaks countOfIndexesInRange:r]>0) view.needsReflow=YES;
        [view.breaks removeIndexesInRange:r];
        [view.breaks shiftIndexesStartingAtIndex:NSMaxRange(r) by:(NSInteger)insert.length-(NSInteger)r.length];
        if (!source.length && !insert.length) return;
        [view.editor editSourceRange:source value:insert selection:selection];
        view.original=view.editor.sourceText;
    };
}
- (void)didChangeText {
    [super didChangeText];
    if (self.loading || self.hasMarkedText) return;
    if (!self.needsReflow && self.selectedRange.location<=self.string.length) {
        NSRange line=[self.string lineRangeForRange:NSMakeRange(self.selectedRange.location,0)];
        self.needsReflow=line.length>4096;
    }
    if (self.needsReflow) {
        NSRange selection=self.sourceSelection;
        [self loadText:self.original];
        NSUInteger pos=[self displayOffset:selection.location];
        self.selectedRange=NSMakeRange(pos,[self displayOffset:NSMaxRange(selection)]-pos);
        [self scrollRangeToVisible:self.selectedRange];
    }
}
- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item {
    if (item.action==@selector(undo:)) return self.editor.editorUndoManager.canUndo;
    if (item.action==@selector(redo:)) return self.editor.editorUndoManager.canRedo;
    return [super validateUserInterfaceItem:item];
}
- (NSUndoManager *)undoManager { return nil; }
- (void)undo:(id)sender { [self.editor.editorUndoManager undo]; }
- (void)redo:(id)sender { [self.editor.editorUndoManager redo]; }
- (void)deleteBackward:(id)sender {
    NSRange r=self.selectedRange;
    if (!r.length && r.location && [self.breaks containsIndex:r.location-1])
        self.selectedRange=NSMakeRange(r.location-1,0);
    [super deleteBackward:sender];
}
- (void)deleteForward:(id)sender {
    NSRange r=self.selectedRange;
    if (!r.length && [self.breaks containsIndex:r.location])
        self.selectedRange=NSMakeRange(r.location+1,0);
    [super deleteForward:sender];
}
- (NSUInteger)sourceOffset:(NSUInteger)index {
    return index-[self.breaks countOfIndexesInRange:NSMakeRange(0,index)];
}
- (NSUInteger)displayOffset:(NSUInteger)index {
    NSUInteger lo=0, hi=self.string.length;
    while (lo<hi) {
        NSUInteger mid=lo+(hi-lo)/2;
        if ([self sourceOffset:mid]<index) lo=mid+1;
        else hi=mid;
    }
    return lo;
}
- (NSRange)sourceSelection {
    NSRange r=self.selectedRange;
    NSUInteger a=[self sourceOffset:r.location];
    return NSMakeRange(a,[self sourceOffset:NSMaxRange(r)]-a);
}
- (NSArray *)writablePasteboardTypes { return @[NSPasteboardTypeString]; }
- (BOOL)writeSelectionToPasteboard:(NSPasteboard *)pb type:(NSPasteboardType)type {
    if (![type isEqual:NSPasteboardTypeString]) return NO;
    return [pb setString:[self.original substringWithRange:self.sourceSelection] forType:type];
}
- (void)loadText:(NSString *)source {
    self.original=source;
    NSMutableIndexSet *breaks=[NSMutableIndexSet indexSet];
    NSMutableString *shown=[NSMutableString stringWithCapacity:source.length];
    [source enumerateSubstringsInRange:NSMakeRange(0,source.length) options:NSStringEnumerationByLines|NSStringEnumerationSubstringNotRequired usingBlock:^(NSString *line,NSRange range,NSRange full,BOOL *stop){
        NSUInteger pos=range.location;
        while (NSMaxRange(range)-pos>2048) {
            NSUInteger end=NSMaxRange([source rangeOfComposedCharacterSequenceAtIndex:pos+2047]);
            if (end>=NSMaxRange(range)) break;
            [shown appendString:[source substringWithRange:NSMakeRange(pos,end-pos)]];
            [breaks addIndex:shown.length];
            [shown appendString:@"\n"];
            pos=end;
        }
        [shown appendString:[source substringWithRange:NSMakeRange(pos,NSMaxRange(full)-pos)]];
    }];
    self.breaks=breaks;
    self.needsReflow=NO;
    self.loading=YES;
    @try { self.string=shown; }
    @finally { self.loading=NO; }
}
@end
