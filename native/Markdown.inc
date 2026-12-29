// Rust emits sorted, non-overlapping display spans. Keep a possible hit
// exactly at the right edge, as code-block copy includes that insertion point.
static NSUInteger CTFirstPossibleSpan(const CTSpan *spans, NSUInteger count, NSUInteger pos) {
    NSUInteger lo=0, hi=count;
    while (lo<hi) {
        NSUInteger mid=lo+(hi-lo)/2;
        if (spans[mid].location+spans[mid].length<pos) lo=mid+1; else hi=mid;
    }
    return lo;
}

- (BOOL)codeAt:(NSUInteger)pos {
    const CTSpan *spans=self.codeSpans.bytes;
    NSUInteger count=self.codeSpans.length/sizeof(CTSpan);
    for (NSUInteger i=CTFirstPossibleSpan(spans,count,pos);i<count;i++) {
        if (spans[i].location>pos) break;
        if (pos<spans[i].location+spans[i].length) return YES;
    }
    return NO;
}
- (BOOL)toggleTaskAt:(NSUInteger)pos {
    if (!self.editor.markdownMode || pos>=self.string.length || [self codeAt:pos]) return NO;
    NSRange line=[self.string lineRangeForRange:NSMakeRange(pos,0)];
    NSRange marker=[self.string rangeOfString:@"^[ \\t]*(?:(?:[-*+]|[0-9]+[.)])[ \\t]+)?\\[[ xX]\\](?=\\s|$)"
        options:NSRegularExpressionSearch|NSMatchingAnchored range:line];
    if (marker.location==NSNotFound || pos<NSMaxRange(marker)-3 || pos>=NSMaxRange(marker)) return NO;
    NSUInteger index=NSMaxRange(marker)-2;
    [self replacePart:NSMakeRange(index,1) with:[self.string characterAtIndex:index]==' ' ? @"x" : @" " select:self.selectedRange];
    return YES;
}
- (NSRect)editorRect:(NSRange)range {
    NSRect rect=[self firstRectForCharacterRange:range actualRange:NULL];
    return [self convertRect:[self.window convertRectFromScreen:rect] fromView:nil];
}
- (void)drawMarkdownInRect:(NSRect)dirty {
    if (!self.editor.markdownMode || !self.window) return;
    NSTextLayoutManager *layout=self.textLayoutManager;
    NSTextRange *visible=layout.textViewportLayoutController.viewportRange;
    NSTextContentManager *content=layout.textContentManager;
    if (!visible || !content) return;
    id<NSTextLocation> start=content.documentRange.location;
    NSInteger a=[content offsetFromLocation:start toLocation:visible.location];
    NSInteger b=[content offsetFromLocation:start toLocation:visible.endLocation];
    if (a<0 || b<=a || b>(NSInteger)self.string.length) return;
    [self.textStorage enumerateAttribute:@"CTBlock" inRange:NSMakeRange(a,b-a) options:0
        usingBlock:^(NSNumber *value, NSRange range, BOOL *stop) {
        if (!value) return;
        id<NSTextLocation> left=[content locationFromLocation:start withOffset:range.location];
        id<NSTextLocation> right=[content locationFromLocation:start withOffset:NSMaxRange(range)];
        if (!left || !right) return;
        NSTextRange *block=[[NSTextRange alloc] initWithLocation:left endLocation:right];
        [layout enumerateTextSegmentsInRange:block type:NSTextLayoutManagerSegmentTypeStandard options:0
            usingBlock:^BOOL(NSTextRange *segment, CGRect frame, CGFloat baseline, NSTextContainer *container) {
            CGFloat top=frame.origin.y+self.textContainerOrigin.y;
            [NSColor.separatorColor setFill];
            if (value.intValue<0) {
                NSRectFill(NSMakeRect(10,round(top+frame.size.height/2),MAX(0,self.visibleRect.size.width-20),1));
            } else {
                for (NSInteger i=0;i<value.integerValue;i++)
                    NSRectFill(NSMakeRect(8+i*10,top,2,frame.size.height));
            }
            return YES;
        }];
    }];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.codeTracking) [self removeTrackingArea:self.codeTracking];
    self.codeTracking=nil;
    if (!self.codeSpans.length) return;
    self.codeTracking=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingInVisibleRect|
        NSTrackingMouseMoved|NSTrackingMouseEnteredAndExited|NSTrackingActiveInKeyWindow owner:self userInfo:nil];
    [self addTrackingArea:self.codeTracking];
}
- (NSRange)blockAt:(NSUInteger)pos {
    const CTSpan *spans=self.codeSpans.bytes;
    NSUInteger count=self.codeSpans.length/sizeof(CTSpan);
    for (NSUInteger i=CTFirstPossibleSpan(spans,count,pos);i<count;i++) {
        CTSpan s=spans[i];
        if (s.location>pos) break;
        if (s.style==CT_STYLE_CODE_BLOCK && pos<=s.location+s.length && s.length)
            return NSMakeRange(s.location,s.length);
    }
    return NSMakeRange(NSNotFound,0);
}
- (void)mouseExited:(NSEvent *)event {
    if (event.trackingArea==self.codeTracking) self.blockCopyButton.hidden=YES;
    else [super mouseExited:event];
}
- (void)mouseMoved:(NSEvent *)event {
    [super mouseMoved:event];
    if (!self.codeSpans.length) return;
    NSPoint pt=[self convertPoint:event.locationInWindow fromView:nil];
    NSRange r=[self blockAt:[self characterIndexForInsertionAtPoint:pt]];
    if (!r.length || NSMaxRange(r)>self.string.length) { self.blockCopyButton.hidden=YES; return; }
    NSRect first=[self editorRect:NSMakeRange(r.location,1)];
    NSRect last=[self editorRect:NSMakeRange(NSMaxRange(r)-1,1)];
    if (pt.y<NSMinY(first) || pt.y>NSMaxY(last)) { self.blockCopyButton.hidden=YES; return; }
    if (!self.blockCopyButton) {
        NSImage *icon=[NSImage imageWithSystemSymbolName:@"doc.on.doc" accessibilityDescription:CTLocalized(@"Copy")];
        self.blockCopyButton=[NSButton buttonWithImage:icon target:self action:@selector(copyBlock:)];
        self.blockCopyButton.bezelStyle=NSBezelStyleAccessoryBarAction;
        self.blockCopyButton.toolTip=CTLocalized(@"Copy");
        [self addSubview:self.blockCopyButton];
    }
    self.blockCopyButton.tag=r.location;
    self.blockCopyButton.frame=NSMakeRect(NSMaxX(self.visibleRect)-40,MAX(NSMinY(first),NSMinY(self.visibleRect)),28,21);
    self.blockCopyButton.hidden=NO;
}
- (void)copyBlock:(NSButton *)button {
    NSRange r=[self blockAt:button.tag];
    if (!r.length || NSMaxRange(r)>self.string.length) return;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[self.string substringWithRange:r] forType:NSPasteboardTypeString];
}
- (NSNumber *)headingAtPoint:(NSPoint)pt draw:(BOOL)draw {
    if (!self.headings.length || !self.window) return nil;
    const CTSpan *titles=self.headings.bytes;
    NSRect visible=self.visibleRect;
    NSUInteger a=[self characterIndexForInsertionAtPoint:NSMakePoint(12,NSMinY(visible)+6)];
    NSUInteger b=[self characterIndexForInsertionAtPoint:NSMakePoint(NSMaxX(visible)-8,NSMaxY(visible)-6)];
    NSUInteger count=self.headings.length/sizeof(CTSpan);
    for (NSUInteger i=CTFirstPossibleSpan(titles,count,a);i<count;i++) {
        CTSpan title=titles[i];
        if (title.location<a || title.location>self.string.length) continue;
        if (title.location>b) break;
        NSRect end=[self editorRect:NSMakeRange(title.location,0)];
        NSRect rect=NSMakeRect(MIN(NSMaxX(end)+5,NSMaxX(visible)-23),NSMidY(end)-10,20,20);
        NSNumber *key=@(title.style);
        if (!draw && NSPointInRect(pt,rect)) return key;
        if (draw) {
            BOOL closed=[self.editor.foldedHeadings containsObject:key];
            CGFloat x=NSMidX(rect),y=NSMidY(rect);
            NSBezierPath *path=[NSBezierPath bezierPath];
            path.lineWidth=1.8;
            path.lineCapStyle=NSLineCapStyleRound;
            path.lineJoinStyle=NSLineJoinStyleRound;
            [path moveToPoint:closed ? NSMakePoint(x-2,y-5) : NSMakePoint(x-5,y-2)];
            [path lineToPoint:closed ? NSMakePoint(x+3,y) : NSMakePoint(x,y+3)];
            [path lineToPoint:closed ? NSMakePoint(x-2,y+5) : NSMakePoint(x+5,y-2)];
            [NSColor.secondaryLabelColor setStroke];
            [path stroke];
        }
    }
    return nil;
}
