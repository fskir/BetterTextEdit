// Use a native find-bar container so the editor retains its scroll geometry.
static NSString *CTUnescape(NSString *s) {
    NSUInteger plain=0;
    NSMutableString *out=nil;
    for (NSUInteger i=0;i+1<s.length;i++) {
        if ([s characterAtIndex:i]!='\\') continue;
        NSString *literal;
        switch ([s characterAtIndex:i+1]) {
            case 'n': literal=@"\n"; break;
            case 'r': literal=@"\r"; break;
            case 't': literal=@"\t"; break;
            case '\\': literal=@"\\"; break;
            default: continue;
        }
        if (!out) out=[NSMutableString stringWithCapacity:s.length];
        [out appendString:[s substringWithRange:NSMakeRange(plain,i-plain)]];
        [out appendString:literal];
        plain=++i+1;
    }
    if (!out) return s;
    [out appendString:[s substringFromIndex:plain]];
    return out;
}
// A plan keeps capture ranges and replacements in memory until confirmation.
static const NSUInteger CTSearchCaptureBudget=100000;
static const NSUInteger CTSearchReplacementBudget=16*1024*1024;

@interface CTSearchBar : NSView <NSTextFieldDelegate>
@property(nonatomic,strong) NSButton *prevButton,*nextButton,*doneButton,*oneButton,*allButton;
@property(nonatomic,weak) NSTextView *text;
@property(nonatomic) NSRange scope,lastHit;
@property(nonatomic,readonly) BOOL limited;
@property(nonatomic,weak) NSString *scopeText;
@property(nonatomic,strong) NSTextField *query,*value,*info;
@property(nonatomic,strong) NSButton *replace,*regex,*escapes,*allTabs;
@property(nonatomic,strong) NSRegularExpression *pattern;
@end
@implementation CTSearchBar
@synthesize scope=_scope;
@synthesize text=_text;
- (void)setText:(NSTextView *)text {
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSTextViewDidChangeSelectionNotification object:_text];
    _text=text;
    if (text) [center addObserver:self selector:@selector(editorSelectionChanged:) name:NSTextViewDidChangeSelectionNotification object:text];
}
- (void)editorSelectionChanged:(NSNotification *)note {
    // A user selection in the editor retargets Find. Find's own highlights
    // and edits made while the search fields have focus keep the scope.
    if (!_text.window || _text.window.firstResponder!=_text || !_text.enclosingScrollView.findBarVisible ||
        _text.hasMarkedText || NSEqualRanges(_text.selectedRange,_lastHit)) return;
    NSEventType event=NSApp.currentEvent.type;
    if (event!=NSEventTypeLeftMouseDown && event!=NSEventTypeLeftMouseUp &&
        event!=NSEventTypeLeftMouseDragged && event!=NSEventTypeKeyDown) return;
    self.scope=_text.selectedRange;
    if (_scope.length) _allTabs.state=NSControlStateValueOff;
    [self showInfo:@""];
}
- (BOOL)isOpaque { return YES; }
- (void)drawRect:(NSRect)dirty {
    // Recent AppKit versions overlay the find bar on the clip view.
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(NSIntersectionRect(dirty,self.bounds));
    [NSColor.separatorColor setFill];
    NSRectFillUsingOperation(NSMakeRect(0,0,NSWidth(self.bounds),1/MAX(1,self.window.backingScaleFactor)),
                            NSCompositingOperationSourceOver);
}
- (NSButton *)button:(NSString *)title x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width action:(SEL)action {
    title=CTLocalized(title);
    NSButton *b=action ? [NSButton buttonWithTitle:title target:self action:action] :
        [NSButton checkboxWithTitle:title target:nil action:nil];
    b.frame=NSMakeRect(x,y,width,25);
    b.font=[NSFont systemFontOfSize:12];
    [self addSubview:b];
    return b;
}
- (instancetype)init {
    if (!(self=[super initWithFrame:NSMakeRect(0,0,620,97)])) return nil;
    self.clipsToBounds=YES;
    self.autoresizingMask=NSViewWidthSizable;
    _query=[[NSTextField alloc] initWithFrame:NSMakeRect(10,66,250,24)];
    _query.accessibilityLabel=CTLocalized(@"Find");
    _query.delegate=self;
    _query.cell.scrollable=YES;
    _query.placeholderString=CTLocalized(@"Find"); _query.target=self; _query.action=@selector(next:);
    _value=[[NSTextField alloc] initWithFrame:NSMakeRect(10,36,250,24)];
    _value.accessibilityLabel=CTLocalized(@"Replace with");
    _value.delegate=self; _value.cell.scrollable=YES;
    _value.placeholderString=CTLocalized(@"Replace with");
    [self addSubview:_query]; [self addSubview:_value];
    _prevButton=[self button:@"‹" x:265 y:65 width:32 action:@selector(previous:)];
    _nextButton=[self button:@"›" x:297 y:65 width:32 action:@selector(next:)];
    for (NSButton *arrow in @[_prevButton,_nextButton]) {
        arrow.controlSize=NSControlSizeSmall;
        arrow.bezelStyle=NSBezelStyleSmallSquare;
        arrow.font=[NSFont systemFontOfSize:14];
    }
    _prevButton.accessibilityLabel=_prevButton.toolTip=CTLocalized(@"Previous match");
    _nextButton.accessibilityLabel=_nextButton.toolTip=CTLocalized(@"Next match");
    _replace=[self button:@"Replace" x:333 y:65 width:83 action:NULL];
    _replace.target=self; _replace.action=@selector(resize:);
    _regex=[self button:@"RegEx" x:419 y:65 width:75 action:NULL];
    _doneButton=[self button:@"Done" x:498 y:65 width:65 action:@selector(done:)];
    _oneButton=[self button:@"Replace action" x:265 y:35 width:88 action:@selector(one:)];
    _allButton=[self button:@"Replace All" x:355 y:35 width:110 action:@selector(replaceAll:)];
    _escapes=[self button:@"Escapes" x:125 y:5 width:158 action:NULL];
    _regex.toolTip=CTLocalized(@"Regular expressions");
    _regex.accessibilityLabel=_regex.toolTip;
    _escapes.toolTip=[CTLocalized(@"Escapes") stringByAppendingString:@" (\\n, \\t, \\r)"];
    _info=[NSTextField labelWithString:@""];
    _allTabs=[self button:@"All Tabs" x:282 y:5 width:85 action:NULL];

    _info.frame=NSMakeRect(374,8,183,19);
    [self addSubview:_info];
    return self;
}
- (void)resize:(id)sender {
    self.needsLayout=YES;
    [self layoutSubtreeIfNeeded];
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)action {
    if (action==@selector(cancelOperation:)) { [self done:nil]; return YES; }
    if (action==@selector(insertNewlineIgnoringFieldEditor:)) {
        [view insertText:@"\n" replacementRange:view.selectedRange]; return YES;
    }
    return NO;
}
- (void)layout {
    [super layout];
    CGFloat width=NSWidth(self.bounds);
    CGFloat (^fit)(NSButton *)=^CGFloat(NSButton *b){ return ceil(b.fittingSize.width)+4; };
    CGFloat done=fit(_doneButton), toggle=fit(_replace), regex=fit(_regex);
    CGFloat one=fit(_oneButton), all=fit(_allButton);
    CGFloat escapes=fit(_escapes), tabs=fit(_allTabs);
    CGFloat info=_info.stringValue.length?ceil(_info.fittingSize.width)+6:0;
    CGFloat group1=toggle+regex+6, group2=escapes+tabs+6;
    CGFloat room=width-18;
    CGFloat actions=54+done;
    CGFloat minQuery=MAX(85,ceil([_query.placeholderString sizeWithAttributes:@{NSFontAttributeName:_query.font}].width)+16);
    BOOL wrap=room-actions-group1-group2-18<minQuery;
    BOOL split=wrap && room-actions-group1-12<minQuery;
    BOOL third=split && group1+group2+6>room;
    CGFloat field=room-actions-(split?0:group1+6)-(wrap?0:group2+6);
    BOOL replace=_replace.state;
    CGFloat minField=ceil([_value.placeholderString sizeWithAttributes:@{NSFontAttributeName:_value.font}].width)+18;
    BOOL separate=replace && room-one-all-10<MAX(90,minField);
    CGFloat free=wrap?room-group2-(split&&!third?group1+6:0):field-minQuery;
    BOOL infoBelow=info && free<info+8;
    if (!wrap && !infoBelow && info) field-=info+8;
    CGFloat rows=1+replace+separate+wrap+third+infoBelow;
    NSScrollView *scroll=_text.enclosingScrollView;
    CGFloat step=scroll && NSHeight(scroll.bounds)<30*rows+40 ? 27 : 30;
    CGFloat height=7+step*rows;
    if (NSHeight(self.frame)!=height) {
        NSClipView *clip=scroll.contentView;
        BOOL atTop=NSMinY(clip.bounds)+clip.contentInsets.top<=.5;
        [self setFrameSize:NSMakeSize(width,height)];
        [scroll findBarViewDidChangeHeight];
        if (atTop && scroll.findBarVisible) {
            [clip scrollToPoint:NSMakePoint(NSMinX(clip.bounds),-height)];
            [scroll reflectScrolledClipView:clip];
        }
    }
    CGFloat y=height-31;
    _query.frame=NSMakeRect(9,y,field,24);
    _prevButton.frame=NSMakeRect(field+13,y+2,23,20);
    _nextButton.frame=NSMakeRect(field+36,y+2,23,20);
    _doneButton.frame=NSMakeRect(width-9-done,y,done,25);
    CGFloat tx=split?9:field+63, ty=split?y-step:y;
    _replace.frame=NSMakeRect(tx,ty,toggle,25);
    _regex.frame=NSMakeRect(tx+toggle+6,ty,regex,25);
    CGFloat ex=wrap&&(!split||third)?9:tx+group1+6;
    CGFloat ey=y-step*(wrap+third);
    _escapes.frame=NSMakeRect(ex,ey,escapes,25);
    _allTabs.frame=NSMakeRect(ex+escapes+6,ey,tabs,25);
    CGFloat iy=ey-step*infoBelow;
    _info.hidden=!info;
    _info.frame=NSMakeRect(infoBelow?9:ex+group2+6,iy+3,info,19);
    _value.hidden=_oneButton.hidden=_allButton.hidden=!replace;
    _value.frame=NSMakeRect(9,iy-step,separate?room:room-one-all-10,24);
    _oneButton.frame=NSMakeRect(width-14-one-all,iy-step*(1+separate),one,25);
    _allButton.frame=NSMakeRect(width-9-all,iy-step*(1+separate),all,25);
}
- (void)showInfo:(NSString *)message {
    _info.stringValue=message;
    _info.toolTip=message;
    self.needsLayout=YES;
}
- (void)done:(id)sender {
    NSTextView *text=_text;
    NSScrollView *scroll=text.enclosingScrollView;
    if (scroll.findBarView==self) {
        [self currentDocument].lastSearch=@{@"query":_query.stringValue, @"value":_value.stringValue,
            @"regex":@(_regex.state), @"escapes":@(_escapes.state), @"allTabs":@(_allTabs.state)};
        scroll.findBarVisible=NO;
        scroll.findBarView=nil;
    }
    [text.window makeFirstResponder:text];
}
// Use the regex engine's progress callback to stop a difficult expression
// before it ties up the main thread. A stopped scan never returns partial hits.
static uint64_t CTSearchDeadline(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)+250*NSEC_PER_MSEC;
}

static BOOL CTSearchSame(NSString *left, NSString *right) {
    return left==right || (left && right && left.length==right.length &&
        [left compare:right options:NSLiteralSearch]==NSOrderedSame);
}

- (BOOL)compilePattern {
    NSString *q=_query.stringValue;
    if (!q.length) {
        _pattern=nil;
        [self showInfo:@""];
        return NO;
    }
    if (!_regex.state) q=[NSRegularExpression escapedPatternForString:_escapes.state?CTUnescape(q):q];
    _pattern=[NSRegularExpression regularExpressionWithPattern:q options:NSRegularExpressionAnchorsMatchLines error:nil];
    if (!_pattern) [self showInfo:CTLocalized(@"Invalid expression")];
    return _pattern!=nil;
}

- (NSArray<NSTextCheckingResult *> *)matchesInText:(NSString *)text range:(NSRange)range
                                           deadline:(uint64_t)deadline budget:(NSUInteger *)available {
    NSMutableArray *results=[NSMutableArray array];
    __block NSUInteger remaining=*available;
    __block BOOL abandoned=NO;
    [_pattern enumerateMatchesInString:text options:NSMatchingReportProgress range:range
                            usingBlock:^(NSTextCheckingResult *result, NSMatchingFlags flags, BOOL *stop) {
        if (flags & NSMatchingInternalError || (result && result.numberOfRanges>remaining) ||
            clock_gettime_nsec_np(CLOCK_UPTIME_RAW)>=deadline) {
            abandoned=YES;
            *stop=YES;
        } else if (result) {
            remaining-=result.numberOfRanges;
            [results addObject:result];
        }
    }];
    if (abandoned) {
        [self showInfo:CTLocalized(@"Search limit exceeded")];
        return nil;
    }
    *available=remaining;
    return results;
}

- (NSArray<NSTextCheckingResult *> *)matches {
    if (![self compilePattern] || !_text) return @[];
    NSString *text=[_text.string copy];
    NSRange range=self.limited?_scope:NSMakeRange(0,text.length);
    if (range.location>text.length || range.length>text.length-range.location ||
        (self.limited && !CTSearchSame(text,self.scopeText))) {
        [self showInfo:CTLocalized(@"Select text again")];
        return @[];
    }
    NSUInteger budget=CTSearchCaptureBudget;
    NSArray *hits=[self matchesInText:text range:range deadline:CTSearchDeadline() budget:&budget];
    if (hits) [self showInfo:[NSString stringWithFormat:CTLocalized(@"Matches: %lu"),hits.count]];
    return hits ?: @[];
}

- (void)setScope:(NSRange)scope {
    _scope=scope;
    self.lastHit=NSMakeRange(NSNotFound,0);
    self.scopeText=scope.length ? [self currentDocument].editor.searchText : nil;
}

- (void)move:(BOOL)back {
    if (!_regex.state && _text.string.length>=CTSearchCaptureBudget) {
        NSString *text=[_text.string copy];
        NSString *literal=_escapes.state ? CTUnescape(_query.stringValue) : _query.stringValue;
        if (!literal.length) { [self showInfo:@""]; return; }
        NSRange scope=self.limited ? _scope : NSMakeRange(0,text.length);
        if (scope.location>text.length || scope.length>text.length-scope.location ||
            (self.limited && !CTSearchSame(text,self.scopeText))) {
            [self showInfo:CTLocalized(@"Select text again")]; return;
        }
        NSRange current=_text.selectedRange;
        NSUInteger point=MIN(NSMaxRange(scope),MAX(scope.location,back ? current.location : NSMaxRange(current)));
        NSRange region=back ? NSMakeRange(scope.location,point-scope.location) : NSMakeRange(point,NSMaxRange(scope)-point);
        NSStringCompareOptions options=NSLiteralSearch | (back ? NSBackwardsSearch : 0);
        NSRange hit=[text rangeOfString:literal options:options range:region];
        if (hit.location==NSNotFound) hit=[text rangeOfString:literal options:options range:scope];
        if (hit.location==NSNotFound) { [self showInfo:CTLocalized(@"No matches")]; NSBeep(); return; }
        [self showInfo:@""];
        self.lastHit=hit;
        _text.selectedRange=hit;
        [_text scrollRangeToVisible:hit];
        [_text showFindIndicatorForRange:hit];
        return;
    }
    NSArray *a=[self matches]; if (!a.count) { NSBeep(); return; }
    NSRange current=_text.selectedRange;
    NSTextCheckingResult *hit=back?a.lastObject:a.firstObject;
    for (NSTextCheckingResult *m in back?a.reverseObjectEnumerator:a.objectEnumerator) {
        if (back ? m.range.location<current.location : m.range.location>=NSMaxRange(current) && !NSEqualRanges(m.range,current)) { hit=m; break; }
    }
    self.lastHit=hit.range;
    _text.selectedRange=hit.range;
    [_text scrollRangeToVisible:hit.range];
    [_text showFindIndicatorForRange:hit.range];
}
- (BOOL)limited { return _scope.length && !_allTabs.state; }
- (void)next:(id)sender { if (_allTabs.state) [self review:NO]; else [self move:NO]; }
- (void)previous:(id)sender { if (_allTabs.state) [self review:NO]; else [self move:YES]; }

- (CTTextDocument *)currentDocument {
    for (NSDocument *d in NSDocumentController.sharedDocumentController.documents) {
        if (![d isKindOfClass:CTTextDocument.class]) continue;
        CTTextDocument *document=(CTTextDocument *)d;
        if (document.editor.editorViewLoaded && document.editor.textView==_text) return document;
    }
    return nil;
}

- (NSDictionary *)planRow:(CTTextDocument *)doc source:(NSString *)source text:(NSString *)text
        hits:(NSArray<NSTextCheckingResult *> *)hits replacement:(NSString *)value budget:(NSUInteger *)available {
    NSMutableDictionary *row=[@{@"doc":doc, @"editor":doc.editor, @"source":source,
                                @"markdown":@(doc.editor.markdownMode), @"text":text, @"hits":hits} mutableCopy];
    if (!value) return row;
    NSMutableArray *ranges=[NSMutableArray array], *values=[NSMutableArray array], *preview=[NSMutableArray array];
    BOOL groupReferences=_regex.state && [value containsString:@"$"];
    for (NSTextCheckingResult *hit in hits) {
        @autoreleasepool {
            if (groupReferences && value.length) {
                NSUInteger largest=0;
                for (NSUInteger i=0;i<hit.numberOfRanges;i++) largest=MAX(largest,[hit rangeAtIndex:i].length);
                // Bound expansion before asking Foundation to allocate it.
                if (largest>=*available/value.length) return nil;
            }
            NSString *replacement=_regex.state ? [_pattern replacementStringForResult:hit inString:text offset:0 template:value] : value;
            if (replacement.length>*available) return nil;
            *available-=replacement.length;
            [preview addObject:replacement];
            if (hit.range.length==replacement.length &&
                [text compare:replacement options:NSLiteralSearch range:hit.range]==NSOrderedSame) continue;
            [ranges addObject:[NSValue valueWithRange:hit.range]];
            [values addObject:replacement];
        }
    }
    row[@"preview"]=preview;
    row[@"ranges"]=ranges;
    row[@"values"]=values;
    return row;
}

- (NSArray *)buildPlanReplacing:(BOOL)replace {
    if (![self compilePattern]) return @[];
    NSMutableArray *plan=[NSMutableArray array];
    CTTextDocument *current=[self currentDocument];
    NSArray *documents=_allTabs.state ? NSDocumentController.sharedDocumentController.documents : (current ? @[current] : @[]);
    NSUInteger matchBudget=CTSearchCaptureBudget, replacementBudget=CTSearchReplacementBudget;
    uint64_t deadline=CTSearchDeadline();
    NSString *value=replace ? (_escapes.state?CTUnescape(_value.stringValue):_value.stringValue) : nil;
    NSUInteger total=0;
    for (NSDocument *entry in documents) {
        @autoreleasepool {
            if (![entry isKindOfClass:CTTextDocument.class]) continue;
            CTTextDocument *doc=(CTTextDocument *)entry;
            CTEditor *editor=doc.editor;
            if (!editor) continue;
            NSString *source=editor.sourceText, *text=editor.searchText;
            BOOL selected=self.limited;
            NSRange range=selected?_scope:NSMakeRange(0,text.length);
            if (range.location>text.length || range.length>text.length-range.location ||
                (selected && !CTSearchSame(text,self.scopeText))) {
                [self showInfo:CTLocalized(@"Select text again")];
                return @[];
            }
            if (!_regex.state && range.length>=CTSearchCaptureBudget && !editor.markdownMode &&
                !editor.scripts.count && !editor.paragraphAlignments.count && !editor.foldedHeadings.count) {
                NSString *literal=_escapes.state ? CTUnescape(_query.stringValue) : _query.stringValue;
                if (!literal.length) return @[];
                NSUInteger found=0, end=NSMaxRange(range);
                NSMutableArray *preview=[NSMutableArray array], *hits=[NSMutableArray array];
                // Retain only the rows shown by the preview. The exact same
                // literal and scope are replayed on the verified immutable text.
                for (NSUInteger pos=range.location;pos<end;) {
                    NSRange match=[text rangeOfString:literal options:NSLiteralSearch range:NSMakeRange(pos,end-pos)];
                    if (match.location==NSNotFound) break;
                    if (found<1000) {
                        [hits addObject:[NSTextCheckingResult regularExpressionCheckingResultWithRanges:&match
                            count:1 regularExpression:_pattern]];
                        if (value) [preview addObject:value];
                    }
                    found++;
                    pos=NSMaxRange(match);
                }
                if (found) {
                    NSUInteger growth=value.length>literal.length ? value.length-literal.length : 0;
                    if (growth && found>replacementBudget/growth) {
                        [self showInfo:CTLocalized(@"Search limit exceeded")]; return @[];
                    }
                    replacementBudget-=found*growth;
                    [plan addObject:@{@"doc":doc,@"editor":editor,@"markdown":@NO,@"text":text,@"source":source,
                        @"literal":literal,@"scope":[NSValue valueWithRange:range],@"count":@(found),
                        @"value":value ?: @"",@"hits":hits,@"preview":preview}];
                    total+=found;
                }
                continue;
            }
            NSArray *hits=[self matchesInText:text range:range deadline:deadline budget:&matchBudget];
            if (!hits) return @[];
            if (hits.count) {
                NSDictionary *row=[self planRow:doc source:source text:text hits:hits replacement:value budget:&replacementBudget];
                if (!row || clock_gettime_nsec_np(CLOCK_UPTIME_RAW)>=deadline) {
                    [self showInfo:CTLocalized(@"Search limit exceeded")];
                    return @[];
                }
                [plan addObject:row];
                total+=hits.count;
            }
        }
    }
    [self showInfo:[NSString stringWithFormat:CTLocalized(@"Matches: %lu"),total]];
    return plan;
}

- (NSArray *)plan { return [self buildPlanReplacing:YES]; }

- (BOOL)isCurrentRow:(NSDictionary *)row {
    CTTextDocument *doc=row[@"doc"];
    CTEditor *editor=row[@"editor"];
    return [NSDocumentController.sharedDocumentController.documents indexOfObjectIdenticalTo:doc]!=NSNotFound &&
        doc.editor==editor && editor.markdownMode==[row[@"markdown"] boolValue] &&
        CTSearchSame(editor.sourceText,row[@"source"]) && CTSearchSame(editor.searchText,row[@"text"]);
}

- (BOOL)executePlan:(NSArray *)plan {
    if (!plan.count) return NO;
    NSMutableArray<NSDictionary *> *changes=[NSMutableArray array];
    uint64_t deadline=CTSearchDeadline();
    for (NSDictionary *row in plan) {
        if (![self isCurrentRow:row]) {
            [self showInfo:CTLocalized(@"Text changed. Search again.")];
            NSBeep();
            return NO;
        }
        CTEditor *editor=row[@"editor"];
        NSArray *ranges=row[@"ranges"], *values=row[@"values"];
        NSDictionary *change=row[@"literal"] ? [editor prepareLiteralReplacement:row[@"literal"] with:row[@"value"]
            inText:row[@"text"] range:[row[@"scope"] rangeValue] count:[row[@"count"] unsignedIntegerValue]]
            : ranges.count ? [editor prepareSearchReplacementInText:row[@"text"]
            ranges:ranges replacements:values deadline:deadline] : @{};
        if (!change || (!row[@"literal"] && clock_gettime_nsec_np(CLOCK_UPTIME_RAW)>=deadline)) {
            [self showInfo:CTLocalized(@"Cannot safely replace these matches")];
            NSBeep();
            return NO;
        }
        [changes addObject:change];
    }
    for (NSUInteger i=0;i<plan.count;i++) {
        NSDictionary *change=changes[i];
        if (!change.count) continue;
        NSDictionary *row=plan[i];
        CTEditor *editor=row[@"editor"];
        [editor applySearchReplacement:change];
        if (self.limited && editor.editorViewLoaded && editor.textView==_text) {
            NSString *before=row[@"text"], *after=editor.searchText;
            NSUInteger end=NSMaxRange(_scope), tail=before.length-end;
            if (after.length>=_scope.location+tail &&
                [after compare:[before substringToIndex:_scope.location] options:NSLiteralSearch
                    range:NSMakeRange(0,_scope.location)]==NSOrderedSame &&
                [after compare:[before substringFromIndex:end] options:NSLiteralSearch
                    range:NSMakeRange(after.length-tail,tail)]==NSOrderedSame) {
                self.scope=NSMakeRange(_scope.location,after.length-_scope.location-tail);
            } else {
                self.scope=NSMakeRange(0,0);
            }
        } else if (editor.editorViewLoaded && editor.textView==_text) {
            self.scope=NSMakeRange(0,0);
        }
    }
    return YES;
}

- (BOOL)apply:(NSArray<NSTextCheckingResult *> *)hits {
    CTTextDocument *doc=[self currentDocument];
    if (!doc || !hits.count) return NO;
    NSUInteger budget=CTSearchReplacementBudget;
    NSString *value=_escapes.state?CTUnescape(_value.stringValue):_value.stringValue;
    NSDictionary *row=[self planRow:doc source:doc.editor.sourceText text:doc.editor.searchText
                               hits:hits replacement:value budget:&budget];
    if (row) return [self executePlan:@[row]];
    [self showInfo:CTLocalized(@"Search limit exceeded")];
    return NO;
}

- (void)one:(id)sender {
    if (!_regex.state && _text.string.length>=CTSearchCaptureBudget) {
        if (![self compilePattern]) return;
        NSRange r=_text.selectedRange;
        if (self.limited && !CTSearchSame(_text.string,self.scopeText)) {
            [self showInfo:CTLocalized(@"Select text again")]; return;
        }
        if (r.length && (!self.limited || NSEqualRanges(NSIntersectionRange(_scope,r),r))) {
            NSTextCheckingResult *hit=[_pattern firstMatchInString:_text.string options:NSMatchingAnchored range:r];
            if (hit && NSEqualRanges(hit.range,r) && ![self apply:@[hit]]) return;
        }
        [self next:nil];
        return;
    }
    for (NSTextCheckingResult *m in [self matches]) {
        if (!NSEqualRanges(m.range,_text.selectedRange)) continue;
        if (![self apply:@[m]]) return;
        break;
    }
    [self next:nil];
}

static NSString *CTSearchPreviewText(NSString *s, NSRange range) {
    NSUInteger count=MIN(range.length,120);
    if (count && range.location+count<s.length && CFStringIsSurrogateHighCharacter([s characterAtIndex:range.location+count-1])) count--;
    NSString *truncated=[s substringWithRange:NSMakeRange(range.location,count)];
    return count<range.length ? [truncated stringByAppendingString:@"…"] : truncated;
}

- (void)review:(BOOL)replace {
    NSArray *plan=[self buildPlanReplacing:replace];
    if (!plan.count) { NSBeep(); return; }
    NSAlert *a=[NSAlert new];
    a.messageText=replace?CTLocalized(@"Preview replacements"):CTLocalized(@"Find in Open Tabs");
    NSView *body=[[NSView alloc] initWithFrame:NSMakeRect(0,0,580,358)];
    NSPopUpButton *jump=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,328,575,28)];
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,580,320)];
    NSTextView *view=[[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    view.editable=NO; scroll.hasVerticalScroller=YES; scroll.documentView=view;
    NSMutableString *preview=[NSMutableString string];
    NSUInteger total=0, shown=0;
    for (NSDictionary *row in plan) {
        CTTextDocument *doc=row[@"doc"];
        NSString *s=row[@"text"];
        NSArray<NSTextCheckingResult *> *hits=row[@"hits"];
        NSUInteger count=row[@"count"] ? [row[@"count"] unsignedIntegerValue] : hits.count;
        total+=count;
        if (shown>=1000) continue;
        [preview appendFormat:@"%@  (%lu)\n",doc.displayName,count];
        NSRange line=NSMakeRange(0,0);
        for (NSUInteger i=0;i<hits.count && shown<1000;i++) {
            NSTextCheckingResult *hit=hits[i];
            shown++;
            if (!NSLocationInRange(hit.range.location,line))
                line=[s lineRangeForRange:NSMakeRange(hit.range.location,0)];
            NSRange excerptRange=line;
            if (hit.range.location-line.location>100) {
                excerptRange.location=hit.range.location;
                excerptRange.length=NSMaxRange(line)-hit.range.location;
            }
            NSString *excerpt=CTSearchPreviewText(s,excerptRange);
            if (replace) {
                NSString *value=row[@"preview"][i];
                [preview appendFormat:@"  %@  → %@\n",excerpt,CTSearchPreviewText(value,NSMakeRange(0,value.length))];
            } else {
                [preview appendFormat:@"  %@\n",excerpt];
                [jump addItemWithTitle:[NSString stringWithFormat:@"%lu · %@ — %@",shown,doc.displayName,excerpt]];
                jump.lastItem.representedObject=@[row,hit];
            }
        }
    }
    view.string=preview;
    [body addSubview:scroll]; if (!replace) [body addSubview:jump];
    a.informativeText=[NSString stringWithFormat:CTLocalized(@"Matches: %lu · Tabs: %lu%@"),total,plan.count,total>1000?[@" " stringByAppendingString:CTLocalized(@"(first 1000 shown)")]:@""];
    a.accessoryView=body;
    [a addButtonWithTitle:CTLocalized(@"Cancel")]; [a addButtonWithTitle:replace?CTLocalized(@"Replace All"):CTLocalized(@"Show")];
    if ([a runModal]!=NSAlertSecondButtonReturn) return;
    if (replace) [self executePlan:plan];
    else {
        NSArray *pair=jump.selectedItem.representedObject;
        NSDictionary *row=pair.firstObject;
        if (!row || ![self isCurrentRow:row]) {
            [self showInfo:CTLocalized(@"Text changed. Search again.")];
            NSBeep();
            return;
        }
        CTTextDocument *doc=row[@"doc"];
        [doc showWindows];
        NSTextView *text=doc.editor.textView;
        if (!CTSearchSame(text.string,row[@"text"])) return;
        NSRange range=[(NSTextCheckingResult *)pair[1] range];
        text.selectedRange=range;
        [text scrollRangeToVisible:range];
        [text showFindIndicatorForRange:range];
    }
}
- (void)replaceAll:(id)sender {
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"PreviewAll"] || (NSApp.currentEvent.modifierFlags & NSEventModifierFlagOption)) {
        [self review:YES]; return;
    }
    if (![self executePlan:self.plan]) NSBeep();
}
@end
