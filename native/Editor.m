#import "Localization.h"
#import "Editor.h"
#import "core.h"

NSString *const CTTabWidthKey = @"TabWidth";
NSString *const CTDisableLineWrapKey = @"DisableLineWrap";

static double CTLinearSRGB(double component) {
    return component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4);
}

static NSColor *CTCodeFill(NSColor *background, NSAppearance *appearance) {
    __block NSColor *rgb;
    [appearance performAsCurrentDrawingAppearance:^{
        rgb = [background colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    }];
    if (!rgb) return nil;
    BOOL dark = [[appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]]
        isEqualToString:NSAppearanceNameDarkAqua];
    // Convert relative sRGB luminance to CIE L*, then back to a neutral sRGB gray.
    const double epsilon = 216.0 / 24389.0, kappa = 24389.0 / 27.0;
    double y = 0.2126 * CTLinearSRGB(rgb.redComponent) + 0.7152 * CTLinearSRGB(rgb.greenComponent) +
        0.0722 * CTLinearSRGB(rgb.blueComponent);
    double lightness = y > epsilon ? 116 * cbrt(y) - 16 : kappa * y;
    lightness = fmax(0, fmin(100, lightness + (dark ? 11 : -11)));
    y = lightness > 8 ? pow((lightness + 16) / 116, 3) : lightness / kappa;
    double gray = y <= 0.0031308 ? 12.92 * y : 1.055 * pow(y, 1.0 / 2.4) - 0.055;
    return [NSColor colorWithSRGBRed:gray green:gray blue:gray alpha:1];
}

@interface CTEditor () <NSTextViewDelegate>
- (void)alignParagraph:(NSMenuItem *)sender;
- (void)commitTextChanges;
- (void)transformVisible:(NSString *(^)(NSString *, BOOL))transform;
- (void)editSourceLines:(void (^)(void))action;
- (void)refreshAppearance;
- (BOOL)deleteTrailingCodeFenceLine;
- (BOOL)exitOpenCodeFence;
@end

static NSRect CTCodeBlockRect(NSRect line, NSRect bounds, CGFloat inset) {
    line.origin.x = NSMinX(bounds) + inset;
    line.size.width = NSWidth(bounds) - 2 * inset;
    return line;
}

@interface CTTextView : NSTextView
@property (nonatomic, copy) NSArray<NSValue *> *carets;
@property (nonatomic, weak) CTEditor *editor;
@property (nonatomic) BOOL usedDocumentServices;
@property (nonatomic) NSUInteger longestLine;
@property (nonatomic) CGFloat columnBound;
- (void)trackLineWidthsInRange:(NSRange)range;
@property (nonatomic, strong) NSData *codeSpans;
- (BOOL)caretIsOnTrailingCodeLine;
@end

static NSUInteger CTLineOffset(NSString *s, NSInteger number) {
    if (number<1) return NSNotFound;
    NSUInteger i=0;
    while (--number) {
        if (i>=s.length) return NSNotFound;
        NSUInteger body,end;
        [s getLineStart:NULL end:&end contentsEnd:&body forRange:NSMakeRange(i,0)];
        if (body==end) return NSNotFound;
        i=end;
    }
    return i;
}

@interface CTLineRuler : NSRulerView
@property(nonatomic) NSUInteger cachedStart;
@property(nonatomic) NSUInteger cachedLine;
@end
@implementation CTLineRuler
- (BOOL)isFlipped { return YES; }
- (void)drawHashMarksAndLabelsInRect:(NSRect)rect {
    NSTextView *tv=(NSTextView *)self.clientView;
    if (!tv.window) return;
    NSString *s=tv.string;
    NSRect visible=tv.visibleRect;
    // The ruler can put visible.origin in the left or top inset. TextKit
    // may return EOF there, making us count the entire file and draw nothing.
    NSPoint top=visible.origin;
    top.x=MAX(top.x,tv.textContainerInset.width+tv.textContainer.lineFragmentPadding);
    NSUInteger first=top.y<=tv.textContainerInset.height ? 0 : [tv characterIndexForInsertionAtPoint:top];
    NSUInteger last=[tv characterIndexForInsertionAtPoint:NSMakePoint(NSMaxX(visible),NSMaxY(visible))];
    if (first>s.length) return;
    NSUInteger start=[s lineRangeForRange:NSMakeRange(first,0)].location;
    // Nearby scrolls only cross a handful of logical lines. Keep one anchor,
    // invalidated by storage edits at or before it (including a changed CRLF).
    NSUInteger p = self.cachedStart, line = self.cachedLine ?: 1;
    if (p > s.length || start < p/2) { p=0; line=1; }
    while (p > start) { p=[s lineRangeForRange:NSMakeRange(p-1,0)].location; line--; }
    while (p < start) { p=NSMaxRange([s lineRangeForRange:NSMakeRange(p,0)]); line++; }
    self.cachedStart=start;
    self.cachedLine=line;
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular],
                           NSForegroundColorAttributeName:NSColor.secondaryLabelColor};
    NSUInteger current=[s lineRangeForRange:NSMakeRange(MIN(tv.selectedRange.location,s.length),0)].location;
    NSDictionary *active=@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold],
                           NSForegroundColorAttributeName:NSColor.labelColor};
    // A hit below the viewport can return EOF. Use TextKit's local
    // coordinates: firstRectForCharacterRange can return an empty screen
    // rect for offscreen lines, hiding the point where we should stop.
    NSTextLayoutManager *layout=tv.textLayoutManager;
    NSTextContentManager *content=layout.textContentManager;
    id<NSTextLocation> base=content.documentRange.location;
    NSPoint origin=tv.textContainerOrigin;
    while (start<=MIN(last,s.length)) {
        id<NSTextLocation> loc=[content locationFromLocation:base withOffset:start];
        __block NSRect box=NSZeroRect;
        if (loc) {
            NSTextRange *caret=[[NSTextRange alloc] initWithLocation:loc endLocation:loc];
            [layout enumerateTextSegmentsInRange:caret type:NSTextLayoutManagerSegmentTypeStandard options:NSTextLayoutManagerSegmentOptionsRangeNotRequired usingBlock:^BOOL(NSTextRange *r, CGRect frame, CGFloat y, NSTextContainer *tc) {
                box=NSOffsetRect(frame,origin.x,origin.y);
                return NO;
            }];
        }
        if (NSHeight(box)>0 && NSMinY(box)>=NSMaxY(visible)) break;
        box=[self convertRect:box fromView:tv];
        NSString *label=@(line++).stringValue;
        NSSize size=[label sizeWithAttributes:attrs];
        if (box.size.height>0) [label drawAtPoint:NSMakePoint(self.bounds.size.width-size.width-6,NSMidY(box)-size.height/2) withAttributes:start==current ? active : attrs];
        NSUInteger end,body;
        [s getLineStart:NULL end:&end contentsEnd:&body forRange:NSMakeRange(start,0)];
        if (end==body) break;
        start=end;
    }
}
@end

@implementation CTTextView
+ (BOOL)isCompatibleWithResponsiveScrolling { return NO; }

// AppKit determines the horizontal origin of an unwrapped container by
// laying out the entire document. The insets are exact when all lines fit.
// Keep a conservative upper bound for simple fixed-pitch text only.
- (void)trackLineWidthsInRange:(NSRange)range {
    NSString *s = self.textStorage.string;
    BOOL all = range.location == 0 && range.length == s.length;
    if (all) self.longestLine = 0;
    if (!self.horizontallyResizable || self.richText || !self.columnBound) {
        self.longestLine = NSNotFound;
        return;
    }
    NSUInteger longest = self.longestLine;
    if (longest == NSNotFound) return;
    // Deleting a separator can join two lines. Include both edited edges.
    if (!all) range = [s lineRangeForRange:range];
    unichar buffer[1024];
    CGFloat width = self.columnBound, limit = NSWidth(self.bounds);
    NSUInteger columns = 0;
    for (NSUInteger pos = range.location; pos < NSMaxRange(range); ) {
        NSUInteger count = MIN(NSMaxRange(range) - pos, 1024);
        [s getCharacters:buffer range:NSMakeRange(pos, count)];
        for (NSUInteger i = 0; i < count; i++) {
            unichar c = buffer[i];
            if (c == '\n' || c == '\r') columns = 0;
            else if ((c >= 32 && c <= 126) || (c >= 0x410 && c <= 0x44f) || c == 0x401 || c == 0x451 ||
                     (c >= 0x2010 && c <= 0x2015) || (c >= 0x2018 && c <= 0x201f) ||
                     c == 0x2026 || c == 0xab || c == 0xbb) {
                columns++;
                // Once a line is too wide, stop scanning until the next
                // full replacement or change to unwrapped mode.
                if (columns * width >= limit) {
                    self.longestLine = NSNotFound;
                    return;
                }
                longest = MAX(longest, columns);
            } else {
                // Tabs, bidi text, fallback fonts and complex clusters need AppKit.
                self.longestLine = NSNotFound;
                return;
            }
        }
        pos += count;
    }
    self.longestLine = longest;
}

- (NSPoint)textContainerOrigin {
    if (self.horizontallyResizable && !self.richText && self.columnBound > 0 &&
        self.longestLine != NSNotFound && self.textStorage.length >= 4096) {
        NSSize inset = self.textContainerInset;
        CGFloat margin = inset.width + self.textContainer.lineFragmentPadding;
        if (self.longestLine * self.columnBound + 2 * margin < NSWidth(self.bounds))
            return NSMakePoint(inset.width, inset.height);
    }
    return [super textContainerOrigin];
}
- (void)goToLine:(id)sender {
    NSAlert *prompt=[NSAlert new];
    prompt.messageText=CTLocalized(@"Go to Line");
    NSTextField *field=[[NSTextField alloc] initWithFrame:NSMakeRect(0,0,220,24)];
    field.placeholderString=CTLocalized(@"Line number");
    prompt.accessoryView=field;
    prompt.window.initialFirstResponder=field;
    [prompt addButtonWithTitle:CTLocalized(@"Go")];
    [prompt addButtonWithTitle:CTLocalized(@"Cancel")];
    if ([prompt runModal]!=NSAlertFirstButtonReturn) return;
    NSUInteger p=CTLineOffset(self.string,field.integerValue);
    if (p==NSNotFound) { NSBeep(); return; }
    self.selectedRange=NSMakeRange(p,0);
    [self scrollRangeToVisible:self.selectedRange];
}
- (void)cleanWithMask:(NSUInteger)mask {
    NSArray *patterns=@[@"[\u00A0\u2000-\u200A\u202F\u3000]",@"[\u200B\uFEFF]",@" {2,}",@"(?m)[ \\t]+$", @"(\\r\\n|\\n|\\r)\\1{2,}"];
    NSArray *values=@[@" ",@"",@" ",@"",@"$1$1"];
    [self.editor transformVisible:^NSString *(NSString *s, BOOL endsLine) {
        for (NSUInteger i=0;i<patterns.count;i++) if (mask & (1<<i)) {
            // A hidden delimiter or the selection boundary is not a line ending.
            NSString *pattern=(i==3 && !endsLine) ? @"[ \\t]+(?=\\R)" : patterns[i];
            s=[s stringByReplacingOccurrencesOfString:pattern withString:values[i] options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
        }
        return s;
    }];
}
- (void)smartClean:(id)sender {
    NSAlert *alert=[NSAlert new];
    alert.messageText=CTLocalized(@"Smart Clean");
    alert.informativeText=self.selectedRange.length ? CTLocalized(@"Clean selected text") : CTLocalized(@"Clean entire document");
    [alert addButtonWithTitle:CTLocalized(@"Clean")];
    [alert addButtonWithTitle:CTLocalized(@"Cancel")];
    NSView *options=[[NSView alloc] initWithFrame:NSMakeRect(0,0,400,140)];
    NSArray *titles=@[CTLocalized(@"Normalize unusual spaces"),CTLocalized(@"Remove zero-width spaces and BOM"),CTLocalized(@"Collapse repeated spaces"),CTLocalized(@"Trim trailing whitespace"),CTLocalized(@"Keep at most one blank line")];
    for (NSInteger i=0;i<5;i++) {
        NSButton *box=[NSButton checkboxWithTitle:titles[i] target:nil action:nil];
        box.frame=NSMakeRect(0,112-i*28,400,26);
        box.state=NSControlStateValueOn;
        box.tag=i;
        [options addSubview:box];
    }
    alert.accessoryView=options;
    if ([alert runModal]!=NSAlertFirstButtonReturn) return;
    NSUInteger mask=0;
    for (NSButton *box in options.subviews) if (box.state) mask |= 1<<box.tag;
    [self cleanWithMask:mask];
}
- (void)transformSelection:(NSMenuItem *)item {
    NSInteger op = item.tag;
    if (op < 5) {
        __block BOOL first=YES;
        NSCharacterSet *letters=NSCharacterSet.letterCharacterSet;
        NSCharacterSet *ends=[NSCharacterSet characterSetWithCharactersInString:@".!?\r\n…"];
        [self.editor transformVisible:^NSString *(NSString *s, BOOL endsLine) {
            if (op==0) return s.uppercaseString;
            if (op==1) return s.lowercaseString;
            if (op==3) return s.capitalizedString;
            if (op==2) {
                NSString *lower=s.lowercaseString;
                NSMutableString *out=[NSMutableString stringWithCapacity:lower.length];
                NSUInteger pos=0, start=0;
                while (pos<lower.length) {
                    NSRange match=[lower rangeOfCharacterFromSet:first ? letters : ends options:0
                        range:NSMakeRange(pos,lower.length-pos)];
                    if (match.location==NSNotFound) break;
                    if (first) {
                        [out appendString:[lower substringWithRange:NSMakeRange(start,match.location-start)]];
                        [out appendString:[lower substringWithRange:match].uppercaseString];
                        start=NSMaxRange(match);
                    }
                    first=!first;
                    pos=NSMaxRange(match);
                }
                [out appendString:[lower substringFromIndex:start]];
                return out;
            }
            NSMutableString *out=[NSMutableString stringWithCapacity:s.length];
            [s enumerateSubstringsInRange:NSMakeRange(0,s.length) options:NSStringEnumerationByComposedCharacterSequences
                usingBlock:^(NSString *c, NSRange range, NSRange enclosing, BOOL *stop) {
                [out appendString:[c isEqual:c.lowercaseString] ? c.uppercaseString : c.lowercaseString];
            }];
            return out;
        }];
        return;
    }
    [self.editor editSourceLines:^{
        NSRange r=self.selectedRange;
        if (!r.length) r=NSMakeRange(0,self.string.length);
        else r=[self.string lineRangeForRange:r];
        NSString *s=[self.string substringWithRange:r];
        NSString *sep=[s containsString:@"\r\n"] ? @"\r\n" : [s containsString:@"\r"] ? @"\r" : @"\n";
        NSMutableArray *lines=[[s componentsSeparatedByString:sep] mutableCopy];
        BOOL trailing=[s hasSuffix:sep];
        if (trailing) [lines removeLastObject];
        if (op==5) lines=[NSOrderedSet orderedSetWithArray:lines].array.mutableCopy;
        else [lines sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSString *a,NSString *b) {
            NSComparisonResult order = [a localizedCaseInsensitiveCompare:b];
            if (op>=8) {
                double x,y;
                BOOL left=[[NSScanner scannerWithString:a] scanDouble:&x];
                BOOL right=[[NSScanner scannerWithString:b] scanDouble:&y];
                if (left != right) order=left ? NSOrderedAscending : NSOrderedDescending;
                else if (left) order=[@(x) compare:@(y)];
                else order=[a localizedStandardCompare:b];
            }
            return op%2 ? -order : order;
        }];
        if (trailing) [lines addObject:@""];
        NSString *result=[lines componentsJoinedByString:sep];
        if (![result isEqual:s]) [self replacePart:r with:result select:NSMakeRange(r.location,result.length)];
    }];
}
- (void)changeScript:(NSMenuItem *)item { [self.editor changeScript:item]; }
- (NSArray *)activeRanges { return self.carets ?: self.selectedRanges; }
- (void)setSelectedRange:(NSRange)range {
    if (self.carets) { self.carets = nil; self.needsDisplay = YES; }
    [super setSelectedRange:range];
}
- (void)drawRect:(NSRect)dirty {
    [super drawRect:dirty];
    if (!self.carets || !self.window) return;
    [self.insertionPointColor setFill];
    for (NSUInteger i=1;i<self.carets.count;i++) {
        NSRange r = self.carets[i].rangeValue;
        if (NSMaxRange(r)>self.string.length) continue;
        NSRect rect = [self firstRectForCharacterRange:r actualRange:NULL];
        rect = [self convertRect:[self.window convertRectFromScreen:rect] fromView:nil];
        rect.size.width = 2;
        NSRectFill(rect);
    }
}
- (void)copy:(id)sender {
    if (!self.carets) { [super copy:sender]; return; }
    NSMutableArray *lines = [NSMutableArray array];
    for (NSValue *v in self.carets) {
        NSRange r = v.rangeValue;
        [lines addObject:[self.string substringWithRange:r.length ? r : [self.string lineRangeForRange:r]]];
    }
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[lines componentsJoinedByString:@""] forType:NSPasteboardTypeString];
}
- (void)moveUp:(id)sender {
    if (![self eachCaret:^{ [super moveUp:sender]; }]) [super moveUp:sender];
}
- (void)moveLeft:(id)sender {
    if (![self eachCaret:^{ [super moveLeft:sender]; }]) [super moveLeft:sender];
}
- (void)moveRight:(id)sender {
    if (![self eachCaret:^{ [super moveRight:sender]; }]) [super moveRight:sender];
}
- (void)deleteForward:(id)sender {
    if (![self eachCaret:^{ [super deleteForward:sender]; }]) [super deleteForward:sender];
}

- (void)installCarets:(NSArray<NSValue *> *)values {
    NSMutableArray *ranges = [NSMutableArray array];
    for (NSValue *v in [values sortedArrayUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
        return [@(a.rangeValue.location) compare:@(b.rangeValue.location)];
    }]) {
        NSValue *prev = ranges.lastObject;
        if (NSMaxRange(v.rangeValue) <= self.string.length &&
            (!prev || (NSMaxRange(prev.rangeValue) <= v.rangeValue.location && ![prev isEqual:v])))
            [ranges addObject:v];
    }
    if (ranges.count) { self.selectedRange = [ranges.firstObject rangeValue]; self.carets = ranges.count > 1 ? ranges : nil; self.needsDisplay = YES; }
}
- (void)mouseDown:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagCommand) {
        NSUInteger p = [self characterIndexForInsertionAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
        NSMutableArray *ranges = self.activeRanges.mutableCopy;
        for (NSValue *v in ranges.copy) {
            if (v.rangeValue.location == p || NSLocationInRange(p,v.rangeValue)) {
                if (ranges.count > 1) [ranges removeObject:v];
                [self installCarets:ranges];
                return;
            }
        }
        [ranges addObject:[NSValue valueWithRange:NSMakeRange(p,0)]];
        [self installCarets:ranges];
        return;
    }
    if (self.carets) {
        self.carets=nil;
        self.needsDisplay=YES;
    }
    [super mouseDown:event];
}
- (void)cancelOperation:(id)sender {
    if (self.activeRanges.count > 1) self.selectedRange = self.selectedRange;
    else [super cancelOperation:sender];
}
// Apply from the end so earlier UTF-16 offsets remain valid.
- (BOOL)eachCaret:(void (^)(void))action {
    NSArray *original = self.activeRanges;
    if (original.count < 2 || self.hasMarkedText) return NO;
    NSMutableArray *result = [NSMutableArray array];
    // Store positions relative to the end. Earlier edits shift both by
    // the same amount, avoiding quadratic updates to later carets.
    for (NSValue *v in original.reverseObjectEnumerator) {
        if (NSMaxRange(v.rangeValue)>self.string.length) continue;
        self.selectedRange = v.rangeValue;
        action();
        NSRange r=self.selectedRange;
        r.location=self.string.length-r.location;
        [result addObject:[NSValue valueWithRange:r]];
    }
    for (NSUInteger i=0;i<result.count;i++) {
        NSRange r=[result[i] rangeValue];
        r.location=self.string.length-MIN(self.string.length,r.location);
        result[i]=[NSValue valueWithRange:r];
    }
    [self installCarets:result];
    return YES;
}
- (void)insertText:(id)text replacementRange:(NSRange)range {
    if (range.location == NSNotFound && [self eachCaret:^{ [super insertText:text replacementRange:self.selectedRange]; }]) return;
    NSClipView *clip=self.enclosingScrollView.contentView;
    CGFloat x=clip.bounds.origin.x;
    [super insertText:text replacementRange:range];
    if (self.isHorizontallyResizable && clip) {
        if ([NSUserDefaults.standardUserDefaults boolForKey:@"DisableHorizontalFollow"]) {
            [clip scrollToPoint:NSMakePoint(x,clip.bounds.origin.y)];
        } else [self scrollRangeToVisible:self.selectedRange];
    }
}
- (void)pasteAsPlainText:(id)sender {
    if (self.activeRanges.count > 1) {
        NSString *s = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
        if (s) [self insertText:s replacementRange:NSMakeRange(NSNotFound,0)];
    } else [super pasteAsPlainText:sender];
}
- (void)replacePart:(NSRange)range with:(NSString *)text select:(NSRange)next {
    if (!self.isEditable || self.hasMarkedText) return;
    [self insertText:text replacementRange:range];
    if (NSMaxRange(next) <= self.string.length) {
        self.selectedRange = next;
        [self scrollRangeToVisible:next];
    }
}
- (void)duplicateLine:(id)sender {
    if ([self eachCaret:^{ [self duplicateLine:sender]; }]) return;
    if (self.editor.markdownMode && !self.selectedRange.length) {
        [self.editor editSourceLines:^{ [self duplicateLine:sender]; }];
        return;
    }
    NSRange r = self.selectedRange;
    NSString *s = self.string;
    NSUInteger end = NSMaxRange(r);
    NSString *copy;
    if (r.length) copy = [s substringWithRange:r];
    else {
        NSUInteger start;
        [s getLineStart:&start end:NULL contentsEnd:&end forRange:r];
        NSString *separator = [s containsString:@"\r\n"] ? @"\r\n" : @"\n";
        copy = [separator stringByAppendingString:[s substringWithRange:NSMakeRange(start,end-start)]];
    }
    r.location += copy.length;
    [self replacePart:NSMakeRange(end,0) with:copy select:r];
}
- (void)moveLines:(NSMenuItem *)sender {
    if ([self eachCaret:^{ [self moveLines:sender]; }]) return;
    if (self.editor.markdownMode) {
        [self.editor editSourceLines:^{ [self moveLines:sender]; }];
        return;
    }
    NSString *s = self.string;
    NSRange r = self.selectedRange;
    NSUInteger start,end,body;
    [s getLineStart:&start end:&end contentsEnd:&body forRange:r];
    BOOL up = sender.tag < 0;
    if (up ? !start : end == body) return;
    NSUInteger a,b;
    [s getLineStart:&a end:NULL contentsEnd:&b forRange:NSMakeRange(up ? start-1 : end,0)];
    NSUInteger left = MIN(start,a), mid = up ? b : body, right = MAX(start,a), last = up ? body : b;
    NSString *result = [NSString stringWithFormat:@"%@%@%@",[s substringWithRange:NSMakeRange(right,last-right)],
        [s substringWithRange:NSMakeRange(mid,right-mid)], [s substringWithRange:NSMakeRange(left,mid-left)]];
    r.location = up ? r.location-(start-a) : r.location+(last-mid);
    r.length = MIN(r.length,s.length-r.location);
    [self replacePart:NSMakeRange(left,last-left) with:result select:r];
}
- (void)moveDown:(id)sender {
    if ([self eachCaret:^{ [self moveDown:sender]; }]) return;
    if (self.isEditable && !self.hasMarkedText && self.activeRanges.count == 1) {
        NSRange caret = self.selectedRange;
        NSData *decorations = self.codeSpans;
        NSUInteger count = decorations.length / sizeof(CTSpan);
        if (!caret.length && count) {
            const CTSpan *spans = decorations.bytes;
            CTSpan last = spans[count - 1];
            if (last.style == CT_STYLE_CODE_BLOCK &&
                last.location + last.length == self.textStorage.length &&
                [self caretIsOnLastVisualLine:caret] &&
                [self.editor exitOpenCodeFence]) return;
        }
    }
    [super moveDown:sender];
}

- (BOOL)caretIsOnLastVisualLine:(NSRange)caret {
    NSUInteger end = self.textStorage.length;
    if (caret.location == end && self.selectionAffinity == NSSelectionAffinityDownstream) return YES;
    NSTextLayoutManager *layout = self.textLayoutManager;
    NSTextRange *viewport = layout.textViewportLayoutController.viewportRange;
    id<NSTextLocation> documentEnd = layout.textContentManager.documentRange.endLocation;
    if (!viewport || !documentEnd || [viewport.endLocation compare:documentEnd] != NSOrderedSame) return NO;
    NSRect current = [self firstRectForCharacterRange:caret actualRange:NULL];
    NSRect last = [self firstRectForCharacterRange:NSMakeRange(end, 0) actualRange:NULL];
    return current.size.height > 0 && last.size.height > 0 && fabs(NSMinY(current) - NSMinY(last)) < 0.5;
}

- (BOOL)caretIsOnTrailingCodeLine {
    NSData *decorations = self.codeSpans;
    NSUInteger count = decorations.length / sizeof(CTSpan);
    if (!count || self.hasMarkedText) return NO;
    const CTSpan *spans = decorations.bytes;
    CTSpan last = spans[count - 1];
    return !last.length && NSEqualRanges(self.selectedRange, NSMakeRange(last.location, 0));
}

- (void)toggleLists:(id)sender {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setBool:![d boolForKey:@"DisableLists"] forKey:@"DisableLists"];
}
- (BOOL)handleList:(BOOL)enter {
    NSRange r = self.selectedRange;
    if (r.length || self.activeRanges.count != 1 || self.hasMarkedText ||
        [NSUserDefaults.standardUserDefaults boolForKey:@"DisableLists"]) return NO;
    NSUInteger start,end;
    [self.string getLineStart:&start end:NULL contentsEnd:&end forRange:r];
    if (r.location < start+2) return NO;
    const CTSpan *spans = self.codeSpans.bytes;
    for (NSUInteger i=0; i<self.codeSpans.length/sizeof(CTSpan); i++) {
        if (spans[i].location>start) break;
        if ((spans[i].style & CT_STYLE_CODE_BLOCK) && start<spans[i].location+spans[i].length) return NO;
    }
    static NSRegularExpression *pattern;
    if (!pattern) pattern = [NSRegularExpression regularExpressionWithPattern:@"^([ \\t]*)(?:[-*+•]|([0-9]{1,9})[.)])[ \\t]+" options:0 error:nil];
    NSTextCheckingResult *m = [pattern firstMatchInString:self.string options:NSMatchingAnchored range:NSMakeRange(start,r.location-start)];
    if (!m) return NO;
    if (NSMaxRange(m.range)==end) {
        [self replacePart:m.range with:@"" select:NSMakeRange(start,0)];
        return YES;
    }
    if (!enter) return NO;
    NSMutableString *prefix = [[self.string substringWithRange:m.range] mutableCopy];
    NSRange n = [m rangeAtIndex:2];
    if (n.location != NSNotFound) {
        NSInteger value = [self.string substringWithRange:n].integerValue;
        n.location -= start;
        [prefix replaceCharactersInRange:n withString:@(value+1).stringValue];
    }
    NSString *separator = [self.string containsString:@"\r\n"] ? @"\r\n" : @"\n";
    [self insertText:[separator stringByAppendingString:prefix] replacementRange:r];
    return YES;
}
- (void)insertNewline:(id)sender {
    if ([self eachCaret:^{ [self insertNewline:sender]; }]) return;
    if (![self handleList:YES]) [super insertNewline:sender];
}
- (void)deleteBackward:(id)sender {
    if ([self eachCaret:^{ [self deleteBackward:sender]; }]) return;
    if ([self handleList:NO]) return;
    if (![self caretIsOnTrailingCodeLine] || ![self.editor deleteTrailingCodeFenceLine])
        [super deleteBackward:sender];
}

- (void)drawViewBackgroundInRect:(NSRect)dirtyRect {
    [super drawViewBackgroundInRect:dirtyRect];
    NSData *decorations = self.codeSpans;
    if (!decorations.length) return;
    NSTextLayoutManager *layout = self.textLayoutManager;
    NSTextRange *viewport = layout.textViewportLayoutController.viewportRange;
    NSTextContentManager *content = layout.textContentManager;
    if (!viewport || !content) return;
    id<NSTextLocation> start = content.documentRange.location;
    NSInteger first = [content offsetFromLocation:start toLocation:viewport.location];
    NSInteger end = [content offsetFromLocation:start toLocation:viewport.endLocation];
    if (first < 0 || end < first) return;

    const CTSpan *spans = decorations.bytes;
    NSUInteger count = decorations.length / sizeof(CTSpan);
    CTSpan last = spans[count - 1];
    BOOL trailingLineVisible = !last.length && last.location == (NSUInteger)end;
    if (!last.length) count--;
    NSUInteger low = 0, high = count;
    while (low < high) {
        NSUInteger mid = low + (high - low) / 2;
        if (spans[mid].location + spans[mid].length <= (NSUInteger)first) low = mid + 1;
        else high = mid;
    }
    if (!trailingLineVisible && (low == count || spans[low].location >= (NSUInteger)end)) return;
    NSColor *fill = CTCodeFill(self.backgroundColor, self.effectiveAppearance);
    if (!fill) return;
    [fill setFill];
    NSPoint origin = self.textContainerOrigin;
    NSRect bounds = self.bounds;
    CGFloat inset = self.textContainerInset.width;
    __block NSRect trailingRect = NSZeroRect;
    if (trailingLineVisible) {
        NSTextRange *caretRange = [[NSTextRange alloc] initWithLocation:viewport.endLocation endLocation:viewport.endLocation];
        [layout enumerateTextSegmentsInRange:caretRange type:NSTextLayoutManagerSegmentTypeStandard
            options:NSTextLayoutManagerSegmentOptionsNone
            usingBlock:^BOOL(NSTextRange *segment, CGRect frame, CGFloat baseline, NSTextContainer *container) {
                trailingRect = CTCodeBlockRect(NSOffsetRect(frame, origin.x, origin.y), bounds, inset);
                return NO;
            }];
    }
    for (NSUInteger i = low; i < count && spans[i].location < (NSUInteger)end; i++) {
        CTSpan span = spans[i];
        NSUInteger from = MAX(span.location, (NSUInteger)first);
        NSUInteger to = MIN(span.location + span.length, (NSUInteger)end);
        id<NSTextLocation> a = [content locationFromLocation:start withOffset:from];
        id<NSTextLocation> b = [content locationFromLocation:start withOffset:to];
        if (!a || !b) continue;
        NSTextRange *range = [[NSTextRange alloc] initWithLocation:a endLocation:b];
        BOOL block = span.style == CT_STYLE_CODE_BLOCK;
        __block NSRect blockRect = NSZeroRect;
        [layout enumerateTextSegmentsInRange:range
            type:block ? NSTextLayoutManagerSegmentTypeSelection : NSTextLayoutManagerSegmentTypeStandard
            options:NSTextLayoutManagerSegmentOptionsRangeNotRequired
            usingBlock:^BOOL(NSTextRange *segment, CGRect frame, CGFloat baseline, NSTextContainer *container) {
                NSRect rect = NSOffsetRect(frame, origin.x, origin.y);
                if (block && rect.size.height > 0) {
                    blockRect = NSUnionRect(blockRect, CTCodeBlockRect(rect, bounds, inset));
                } else if (!block && !NSIsEmptyRect(rect)) {
                    rect = NSInsetRect(rect, -2.5, 1);
                    if (NSIntersectsRect(rect, dirtyRect))
                        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:4 yRadius:4] fill];
                }
                return YES;
            }];
        if (block && !NSIsEmptyRect(blockRect)) {
            if (!NSIsEmptyRect(trailingRect) && to == last.location) {
                blockRect = NSUnionRect(blockRect, trailingRect);
                trailingRect = NSZeroRect;
            }
            // Keep the rounded ends offscreen when a block spans the viewport.
            if (from > span.location) {
                blockRect.origin.y -= 6;
                blockRect.size.height += 6;
            }
            if (to < span.location + span.length) blockRect.size.height += 6;
            if (NSIntersectsRect(blockRect, dirtyRect))
                [[NSBezierPath bezierPathWithRoundedRect:blockRect xRadius:6 yRadius:6] fill];
        }
    }
    if (NSIntersectsRect(trailingRect, dirtyRect))
        [[NSBezierPath bezierPathWithRoundedRect:trailingRect xRadius:6 yRadius:6] fill];
}

// Source-level undo spans both modes. Prevent NSTextView from registering
// independent undo operations against its projected character ranges.
- (NSUndoManager *)undoManager { return nil; }
- (void)undo:(id)sender { [self.editor.editorUndoManager undo]; }
- (void)redo:(id)sender { [self.editor.editorUndoManager redo]; }
- (void)paste:(id)sender { [self pasteAsPlainText:sender]; }
- (void)pasteStyled:(id)sender { [self.editor pasteStyled:sender]; }
- (void)toggleMarkdown:(id)sender { [self.editor toggleMarkdown:sender]; }
- (void)zoomIn:(id)sender { [self.editor zoomIn:sender]; }
- (void)zoomOut:(id)sender { [self.editor zoomOut:sender]; }
- (void)resetZoom:(id)sender { [self.editor resetZoom:sender]; }
- (void)toggleBold:(id)sender { [self.editor toggleBold:sender]; }
- (void)toggleItalic:(id)sender { [self.editor toggleItalic:sender]; }
- (void)toggleCode:(id)sender { [self.editor toggleCode:sender]; }
- (void)toggleStrike:(id)sender { [self.editor toggleStrike:sender]; }
- (void)toggleHeading:(id)sender { [self.editor toggleHeading:sender]; }
- (void)toggleQuote:(id)sender { [self.editor toggleQuote:sender]; }
- (void)toggleList:(id)sender { [self.editor toggleList:sender]; }
- (void)performTextFinderAction:(id)sender {
    self.usedDocumentServices = YES;
    [super performTextFinderAction:sender];
}
- (void)ignoreSpelling:(id)sender {
    self.usedDocumentServices = YES;
    [super ignoreSpelling:sender];
}
- (void)checkSpelling:(id)sender {
    self.usedDocumentServices = YES;
    [super checkSpelling:sender];
}
- (void)showGuessPanel:(id)sender {
    self.usedDocumentServices = YES;
    [super showGuessPanel:sender];
}
- (void)setSpellingState:(NSInteger)value range:(NSRange)range {
    if (value) self.usedDocumentServices = YES;
    [super setSpellingState:value range:range];
}
- (void)alignParagraph:(NSMenuItem *)sender { [self.editor alignParagraph:sender]; }
- (void)keyDown:(NSEvent *)event {
    NSEventModifierFlags modifiers = event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagControl |
        NSEventModifierFlagOption | NSEventModifierFlagCommand);
    if (self.carets && !modifiers && event.keyCode == 53) { [self cancelOperation:nil]; return; }
    if (!self.hasMarkedText && modifiers == NSEventModifierFlagShift && (event.keyCode == 36 || event.keyCode == 76)) {
        [self insertText:@"\u2028" replacementRange:NSMakeRange(NSNotFound, 0)];
        return;
    }
    [super keyDown:event];
}
- (void)indentLines:(BOOL)remove {
    if (self.editor.markdownMode) {
        [self.editor editSourceLines:^{ [self indentLines:remove]; }];
        return;
    }
    NSRange r = self.selectedRange, lines = [self.string lineRangeForRange:r];
    NSMutableString *out = [NSMutableString string];
    NSUInteger first = r.location, last = NSMaxRange(r);
    NSInteger shift = 0;
    for (NSUInteger i = lines.location; i < NSMaxRange(lines); ) {
        NSRange line = [self.string lineRangeForRange:NSMakeRange(i,0)];
        NSInteger delta = remove ? ([self.string characterAtIndex:i] == '\t' ? -1 : 0) : 1;
        if (delta > 0) [out appendString:@"\t"];
        if (i < r.location) first += delta;
        if (i < NSMaxRange(r)) last += delta;
        i = NSMaxRange(line);
        if (delta < 0) { line.location++; line.length--; }
        shift += delta;
        [out appendString:[self.string substringWithRange:line]];
    }
    if (shift) [self replacePart:lines with:out select:NSMakeRange(first,last-first)];
}
- (void)insertTab:(id)sender {
    if ([self eachCaret:^{ [self insertTab:sender]; }]) return;
    if (self.selectedRange.length) [self indentLines:NO];
    else [self insertText:@"\t" replacementRange:NSMakeRange(NSNotFound, 0)];
}
- (void)insertBacktab:(id)sender {
    if (![self eachCaret:^{ [self indentLines:YES]; }]) [self indentLines:YES];
}
- (void)setMarkedText:(id)text selectedRange:(NSRange)selection replacementRange:(NSRange)range {
    self.usedDocumentServices = YES;
    [super setMarkedText:text selectedRange:selection replacementRange:range];
}
- (void)unmarkText {
    [super unmarkText];
    [self.editor commitTextChanges];
    [self.editor updateTabWidth];
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}
- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item {
    SEL action = item.action;
    if (action == @selector(changeScript:)) return self.isEditable && self.selectedRange.length && !self.hasMarkedText;
    if (action == @selector(duplicateLine:) && [(id)item isKindOfClass:NSMenuItem.class]) {
        [(NSMenuItem *)item setTitle:self.selectedRange.length ? CTLocalized(@"Duplicate Selection") : CTLocalized(@"Duplicate Line")];
        return self.isEditable && !self.hasMarkedText;
    }
    if (action == @selector(copy:) && self.carets) return YES;
    if (action == @selector(toggleLists:)) {
        [(NSMenuItem *)item setState:![NSUserDefaults.standardUserDefaults boolForKey:@"DisableLists"]];
        return YES;
    }
    if (action == @selector(alignParagraph:)) return self.isEditable && !self.hasMarkedText;
    if (action == @selector(undo:)) return self.editor.editorUndoManager.canUndo;
    if (action == @selector(redo:)) return self.editor.editorUndoManager.canRedo;
    if (action == @selector(toggleMarkdown:)) {
        if ([(id)item isKindOfClass:NSMenuItem.class]) [(NSMenuItem *)item setState:self.editor.markdownMode ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    }
    if (action == @selector(toggleBold:) || action == @selector(toggleItalic:) ||
        action == @selector(toggleCode:) || action == @selector(toggleStrike:) ||
        action == @selector(toggleHeading:) || action == @selector(toggleQuote:) ||
        action == @selector(toggleList:) || action == @selector(zoomIn:) ||
        action == @selector(zoomOut:) || action == @selector(resetZoom:)) return YES;
    if (action == @selector(pasteStyled:)) return NSPasteboard.generalPasteboard.types.count > 0;
    return [super validateUserInterfaceItem:item];
}
@end

// Compare literal UTF-16 in blocks. Avoid one Objective-C dispatch per code unit
// on long unchanged prefixes and suffixes (including projected Undo).
static NSUInteger MatchingUnits(NSString *a, NSString *b, NSUInteger limit, BOOL suffix) {
    unichar x[1024], y[1024];
    NSUInteger matched=0;
    while (matched<limit) {
        NSUInteger n=MIN(limit-matched,1024);
        [a getCharacters:x range:NSMakeRange(suffix ? a.length-matched-n : matched,n)];
        [b getCharacters:y range:NSMakeRange(suffix ? b.length-matched-n : matched,n)];
        if (memcmp(x,y,n*sizeof(unichar))) {
            for (NSUInteger i=0;i<n;i++) {
                NSUInteger j=suffix ? n-1-i : i;
                if (x[j]!=y[j]) return matched+i;
            }
        }
        matched+=n;
    }
    return matched;
}

// NSTextStorage can expose a fragmented NSBigMutableString. Compare its
// literal code units directly rather than invoking a locale-aware scan.
static BOOL SameText(NSString *a, NSString *b) {
    if (a == b) return YES;
    NSUInteger length = a.length;
    return length == b.length && MatchingUnits(a,b,length,NO) == length;
}

// Generate a minimal contiguous edit, keeping surrogate pairs intact.
static NSRange Difference(NSString *before, NSString *after, NSString **replacement) {
    NSUInteger a = before.length, b = after.length;
    NSUInteger shared = MIN(a, b), start = 0, tail = 0;
    start = MatchingUnits(before, after, shared, NO);
    if (start > 0 && start < shared &&
        CFStringIsSurrogateHighCharacter([before characterAtIndex:start - 1])) start--;
    tail = MatchingUnits(before, after, shared - start, YES);
    if (tail > 0 && tail < a && tail < b &&
        CFStringIsSurrogateLowCharacter([before characterAtIndex:a - tail])) tail--;
    *replacement = [after substringWithRange:NSMakeRange(start, b - start - tail)];
    return NSMakeRange(start, a - start - tail);
}

// NSString copies the borrowed UTF-8 data before the next Rust mutation.
static NSString *SourceString(CTDocument *document) {
    size_t length = 0;
    const uint8_t *bytes = ct_source_bytes(document, &length);
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

static NSString *ProjectionString(CTDocument *document, NSString *source) {
    size_t length = 0;
    const uint8_t *bytes = ct_projection_bytes(document, &length);
    size_t sourceLength = 0;
    const uint8_t *original = ct_source_bytes(document, &sourceLength);
    if (length == sourceLength && (!length || !memcmp(bytes, original, length))) return source;
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

static NSString *EscapeLinkText(NSString *s) {
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"[" withString:@"\\["];
    return [s stringByReplacingOccurrencesOfString:@"]" withString:@"\\]"];
}

static NSString *StyledMarkdown(NSAttributedString *attributed) {
    NSMutableString *result = [NSMutableString string];
    [attributed enumerateAttributesInRange:NSMakeRange(0, attributed.length) options:0
                              usingBlock:^(NSDictionary<NSAttributedStringKey,id> *attrs, NSRange range, BOOL *stop) {
        NSString *s = [attributed.string substringWithRange:range];
        // Do not embed binary attachments in text documents.
        s = [s stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];
        if (!s.length) return;
        NSFont *font = attrs[NSFontAttributeName];
        NSFontTraitMask traits = font ? [NSFontManager.sharedFontManager traitsOfFont:font] : 0;
        BOOL bold = (traits & NSBoldFontMask) != 0;
        BOOL italic = (traits & NSItalicFontMask) != 0;
        BOOL strike = [attrs[NSStrikethroughStyleAttributeName] integerValue] != 0;
        id link = attrs[NSLinkAttributeName];
        NSString *url = [link isKindOfClass:NSURL.class] ? [link absoluteString] :
                        ([link isKindOfClass:NSString.class] ? link : nil);
        // Markdown emphasis delimiters must not be separated from their content by whitespace.
        NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSUInteger first = 0, end = s.length;
        while (first < end && [space characterIsMember:[s characterAtIndex:first]]) first++;
        while (end > first && [space characterIsMember:[s characterAtIndex:end - 1]]) end--;
        if (first == end) { [result appendString:s]; return; }
        [result appendString:[s substringToIndex:first]];
        NSString *piece = [s substringWithRange:NSMakeRange(first, end - first)];
        if (url.length) {
            NSString *safeURL = [[url stringByReplacingOccurrencesOfString:@" " withString:@"%20"] stringByReplacingOccurrencesOfString:@")" withString:@"%29"];
            piece = [NSString stringWithFormat:@"[%@](%@)", EscapeLinkText(piece), safeURL];
        }
        if (bold) piece = [NSString stringWithFormat:@"**%@**", piece];
        if (italic) piece = [NSString stringWithFormat:@"*%@*", piece];
        if (strike) piece = [NSString stringWithFormat:@"~~%@~~", piece];
        [result appendString:piece];
        [result appendString:[s substringFromIndex:end]];
    }];
    return result;
}

// Keep at most one empty layout network during a burst of tab switches.
// A one-shot expiry returns it to AppKit once the burst settles. Main thread only.
static NSScrollView *CTSpareEditorScrollView;
static NSUInteger CTSpareEditorGeneration;
static const NSUInteger CTMaximumReusableTextLength = 256 * 1024;

static const CGFloat CTDefaultFontSize = 18.0;

@implementation CTEditor {
    CTTextView *_textView;
    NSScrollView *_scrollView;
    NSUndoManager *_editorUndoManager;
    CTDocument *_document;
    // Sparse source paragraph starts survive projection changes and view recycling.
    NSMutableDictionary<NSNumber *, NSNumber *> *_alignments;
    NSDictionary *_priorScripts, *_priorAlignments;
    NSString *_source;
    NSString *_displayed;
    CGFloat _fontSize;
    BOOL _rendering;
    BOOL _markdownMode;
    NSRange _pendingRange;
    NSRange _pendingSelection;
    NSString *_pendingReplacement;
    NSUInteger _storageEditCount;
    NSRange _storageEditedRange;
    NSInteger _storageLengthDelta;
    NSArray<NSValue *> *_savedSelectedRanges;
    NSSelectionAffinity _savedSelectionAffinity;
    NSPoint _savedScrollOrigin;
    NSUInteger _savedScrollAnchor;
}

- (instancetype)initWithSourceData:(NSData *)data {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return [self initWithSourceText:text ?: @""];
}

- (instancetype)initWithSourceText:(NSString *)text {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _source = [text copy];
        _displayed = _source;
        _fontSize = CTDefaultFontSize;
        _editorUndoManager = [[NSUndoManager alloc] init];
        _editorUndoManager.levelsOfUndo = 200;
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_document) ct_document_free(_document);
}

- (NSUndoManager *)editorUndoManager { return _editorUndoManager; }
- (NSTextView *)textView { [self restoreEditorView]; return _textView; }
- (BOOL)isEditorViewLoaded { return _textView != nil; }

- (void)loadView {
    // Keep a lightweight root attached to the native window even while an
    // inactive tab's scroll view, text view and layout network are released.
    self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 480)];
}

- (NSRange)editorSelection {
    return _textView ? _textView.selectedRange : (_savedSelectedRanges.firstObject ? _savedSelectedRanges.firstObject.rangeValue : NSMakeRange(0, 0));
}

- (void)restoreEditorView {
    if (_textView) return;
    NSView *root = self.view;
    _rendering = YES;
    if (CTSpareEditorScrollView) {
        _scrollView = CTSpareEditorScrollView;
        _textView = (CTTextView *)_scrollView.documentView;
        CTSpareEditorScrollView = nil;
        ++CTSpareEditorGeneration;
    } else {
        _scrollView = [[NSScrollView alloc] initWithFrame:root.bounds];
        _textView = [[CTTextView alloc] initUsingTextLayoutManager:YES];
    }
    _scrollView.frame = root.bounds;
    _scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.autohidesScrollers = YES;
    _scrollView.borderType = NSNoBorder;
    _scrollView.drawsBackground = YES;
    _textView.frame = (NSRect){NSZeroPoint, _scrollView.contentSize};
    _textView.editor = self;
    _textView.delegate = self;
    _textView.autoresizingMask = NSViewWidthSizable;
    _textView.minSize = NSMakeSize(0, _scrollView.contentSize.height);
    _textView.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    _textView.verticallyResizable = YES;
    _textView.horizontallyResizable = NO;
    _textView.textContainer.widthTracksTextView = YES;
    _textView.textContainer.containerSize = NSMakeSize(_scrollView.contentSize.width, CGFLOAT_MAX);
    [self updateLineWrapping];
    _textView.textContainerInset = NSMakeSize(5, 5);
    _textView.richText = NO;
    _textView.importsGraphics = NO;
    _textView.allowsImageEditing = NO;
    _textView.allowsUndo = NO;
    _textView.usesFindBar = YES;
    _textView.incrementalSearchingEnabled = YES;
    _textView.automaticQuoteSubstitutionEnabled = NO;
    _textView.automaticDashSubstitutionEnabled = NO;
    _textView.automaticTextReplacementEnabled = NO;
    _textView.automaticLinkDetectionEnabled = NO;
    _textView.automaticDataDetectionEnabled = NO;
    _textView.automaticSpellingCorrectionEnabled = NO;
    _textView.automaticTextCompletionEnabled = NO;
    _textView.smartInsertDeleteEnabled = NO;
    _textView.continuousSpellCheckingEnabled = NO;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(storageWillProcessEditing:)
                                               name:NSTextStorageWillProcessEditingNotification object:_textView.textStorage];
    _scrollView.documentView = _textView;
    [self updateNumbers];
    [_scrollView.contentView scrollToPoint:NSZeroPoint];
    [_scrollView reflectScrolledClipView:_scrollView.contentView];
    [root addSubview:_scrollView];
    NSArray<NSValue *> *savedRanges = _savedSelectedRanges;
    NSRange selection = savedRanges.firstObject ? savedRanges.firstObject.rangeValue : NSMakeRange(0, 0);
    [self renderAtSelection:selection];
    if (savedRanges.count) {
        NSUInteger length = _textView.string.length;
        BOOL valid = YES;
        for (NSValue *value in savedRanges) {
            NSRange range = value.rangeValue;
            if (range.location > length || range.length > length - range.location) { valid = NO; break; }
        }
        if (valid && savedRanges.count > 1) [_textView installCarets:savedRanges];
        else if (valid) [_textView setSelectedRanges:savedRanges affinity:_savedSelectionAffinity stillSelecting:NO];
        if (!NSEqualPoints(_savedScrollOrigin, NSZeroPoint)) {
            // Make the old visible character layout before restoring the
            // clip's exact origin; otherwise long text can clamp to the top.
            [_textView scrollRangeToVisible:NSMakeRange(MIN(_savedScrollAnchor, length), 0)];
            [root layoutSubtreeIfNeeded];
            [_scrollView.contentView scrollToPoint:_savedScrollOrigin];
            [_scrollView reflectScrolledClipView:_scrollView.contentView];
        }
    }
    _savedSelectedRanges = nil;
}

// The exact clip origin is restored separately. Use the already laid out
// viewport as a scroll hint instead of hit-testing an occluded document.
- (NSUInteger)scrollAnchor {
    if (NSEqualPoints(_scrollView.contentView.bounds.origin, NSZeroPoint)) return 0;
    NSTextLayoutManager *layout = _textView.textLayoutManager;
    NSTextRange *viewport = layout.textViewportLayoutController.viewportRange;
    NSTextContentManager *content = layout.textContentManager;
    if (viewport && content) {
        NSInteger offset = [content offsetFromLocation:content.documentRange.location toLocation:viewport.location];
        if (offset >= 0 && (NSUInteger)offset <= _textView.string.length) return (NSUInteger)offset;
    }
    return [_textView characterIndexForInsertionAtPoint:_scrollView.documentVisibleRect.origin];
}

- (NSDictionary *)readingPosition {
    NSPoint origin=_textView ? _scrollView.contentView.bounds.origin : _savedScrollOrigin;
    NSUInteger anchor=_textView ? [self scrollAnchor] : _savedScrollAnchor;
    return @{@"caret":@([self editorSelection].location),@"anchor":@(anchor),
             @"x":@(origin.x),@"y":@(origin.y),@"markdown":@(_markdownMode)};
}
- (void)restoreReadingPosition:(NSDictionary *)position {
    if (!position || [position[@"markdown"] boolValue]!=_markdownMode) return;
    NSUInteger caret=[position[@"caret"] unsignedIntegerValue];
    NSPoint origin=NSMakePoint([position[@"x"] doubleValue],[position[@"y"] doubleValue]);
    if (caret>_source.length || !isfinite(origin.x) || !isfinite(origin.y)) return;
    _savedScrollAnchor=[position[@"anchor"] unsignedIntegerValue];
    _savedScrollOrigin=origin;
    NSRange selection=NSMakeRange(caret,0);
    if (!_textView) { _savedSelectedRanges=@[[NSValue valueWithRange:selection]]; return; }
    if (caret>_textView.string.length) return;
    _textView.selectedRange=selection;
    [_textView scrollRangeToVisible:NSMakeRange(MIN(_savedScrollAnchor,_textView.string.length),0)];
    [self.view layoutSubtreeIfNeeded];
    [_scrollView.contentView scrollToPoint:origin];
    [_scrollView reflectScrolledClipView:_scrollView.contentView];
}
- (BOOL)releaseEditorView {
    if (!_textView) return YES;
    // A find bar can retain per-view incremental search state even hidden.
    if (_textView.hasMarkedText || _textView.writingToolsActive || _scrollView.findBarVisible || _scrollView.findBarView) return NO;
    NSWindow *window = _textView.window;
    if (window.isKeyWindow) return NO;
    [self commitTextChanges];
    _savedSelectedRanges = _textView.activeRanges;
    _savedSelectionAffinity = _textView.selectionAffinity;
    _savedScrollOrigin = _scrollView.contentView.bounds.origin;
    _savedScrollAnchor = [self scrollAnchor];
    BOOL reusable = _markdownMode && !CTSpareEditorScrollView && !_textView.usedDocumentServices &&
        !_textView.continuousSpellCheckingEnabled && !_textView.automaticSpellingCorrectionEnabled &&
        _textView.string.length <= CTMaximumReusableTextLength;
    // Never move a former window's first responder into another window.
    // A non-key window can keep a reference to its selected responder.
    if (reusable && window.firstResponder == _textView) {
        reusable = [window makeFirstResponder:window] && window.firstResponder != _textView;
    }
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSTextStorageWillProcessEditingNotification object:_textView.textStorage];
    _textView.delegate = nil;
    _textView.editor = nil;
    [_scrollView removeFromSuperview];
    if (reusable) {
        // Clear all document-owned content and style before the pair can be
        // acquired by another document.
        _textView.codeSpans = nil;
        _textView.selectedRange = NSMakeRange(0, 0);
        [_textView.textStorage setAttributedString:[[NSAttributedString alloc] initWithString:@""]];
        _textView.typingAttributes = @{};
        _textView.richText = NO;
        [_scrollView.contentView scrollToPoint:NSZeroPoint];
        CTSpareEditorScrollView = _scrollView;
        NSUInteger generation = ++CTSpareEditorGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (generation == CTSpareEditorGeneration) CTSpareEditorScrollView = nil;
        });
    } else {
        _scrollView.documentView = nil;
    }
    _textView = nil;
    _scrollView = nil;
    if (_markdownMode) {
        _displayed = nil;
        if (_document) ct_document_free(_document);
        _document = NULL;
    }
    return YES;
}

- (NSFont *)baseFont {
    return [NSFont userFixedPitchFontOfSize:_fontSize] ?: [NSFont monospacedSystemFontOfSize:_fontSize weight:NSFontWeightRegular];
}

- (NSUInteger)mapPosition:(NSUInteger)position fromMarkdown:(BOOL)fromMarkdown {
    size_t location = position, length = 0;
    if (_markdownMode && _document)
        ct_document_map_selection(_document, fromMarkdown, !fromMarkdown, &location, &length);
    return location;
}

- (void)restoreScripts:(NSDictionary *)scripts {
    [[_editorUndoManager prepareWithInvocationTarget:self] restoreScripts:self.scripts ?: @{}];
    self.scripts = scripts;
    [self refreshAppearance];
}
- (void)changeScript:(NSMenuItem *)item {
    NSRange selected = _textView.selectedRange;
    if (!selected.length) return;
    NSUInteger a = [self mapPosition:selected.location fromMarkdown:YES];
    NSUInteger b = [self mapPosition:NSMaxRange(selected) fromMarkdown:YES];
    if (b<=a) return;
    NSMutableDictionary *next = [NSMutableDictionary dictionary];
    BOOL toggle = NO;
    for (NSString *key in self.scripts) {
        NSRange r = NSRangeFromString(key);
        if (!NSIntersectionRange(r,NSMakeRange(a,b-a)).length) { next[key]=self.scripts[key]; continue; }
        if (r.location<=a && NSMaxRange(r)>=b && self.scripts[key].integerValue==item.tag) toggle=YES;
        if (r.location<a) next[NSStringFromRange(NSMakeRange(r.location,a-r.location))]=self.scripts[key];
        if (NSMaxRange(r)>b) next[NSStringFromRange(NSMakeRange(b,NSMaxRange(r)-b))]=self.scripts[key];
    }
    if (!toggle) next[NSStringFromRange(NSMakeRange(a,b-a))]=@(item.tag);
    [self restoreScripts:next];
}
- (void)applyScripts {
    NSTextStorage *storage = _textView.textStorage;
    for (NSString *key in self.scripts) {
        NSRange r = NSRangeFromString(key);
        if (r.location>_source.length || r.length>_source.length-r.location) continue;
        NSUInteger a=[self mapPosition:r.location fromMarkdown:NO], b=[self mapPosition:NSMaxRange(r) fromMarkdown:NO];
        if (b>a && b<=storage.length) {
            NSFont *font = [[NSFontManager sharedFontManager] convertFont:self.baseFont toSize:_fontSize*.75];
            [storage addAttributes:@{NSFontAttributeName:font, NSBaselineOffsetAttributeName:@(_fontSize*(self.scripts[key].integerValue>0?.35:-.2))} range:NSMakeRange(a,b-a)];
        }
    }
}
- (NSDictionary *)paragraphAlignments { return [_alignments copy] ?: @{}; }

- (void)restoreParagraphAlignments:(NSDictionary *)styles {
    _alignments = [styles mutableCopy];
    [self updateLineWrapping];
    if (self.scripts.count) [self refreshAppearance];
    else [self updateTabWidth];
}

- (void)changeParagraphAlignments:(NSDictionary *)styles {
    [[_editorUndoManager prepareWithInvocationTarget:self] changeParagraphAlignments:self.paragraphAlignments];
    [self restoreParagraphAlignments:styles];
    if (self.changeHandler) self.changeHandler();
}

- (void)alignParagraph:(NSMenuItem *)sender {
    if (!_textView || _textView.hasMarkedText) return;
    [self commitTextChanges];
    NSMutableDictionary *styles = [self.paragraphAlignments mutableCopy];
    for (NSValue *value in _textView.activeRanges) {
        NSRange paragraphs = [_displayed paragraphRangeForRange:value.rangeValue];
        NSUInteger pos = paragraphs.location;
        do {
            NSUInteger source = [self mapPosition:pos fromMarkdown:YES];
            NSUInteger start = [_source paragraphRangeForRange:NSMakeRange(source, 0)].location;
            styles[@(start)] = @(sender.tag);
            pos = NSMaxRange([_displayed paragraphRangeForRange:NSMakeRange(pos, 0)]);
        } while (pos < NSMaxRange(paragraphs));
    }
    if ([styles isEqualToDictionary:_alignments]) return;
    [self changeParagraphAlignments:styles];
    [_textView scrollRangeToVisible:_textView.selectedRange];
}

// New paragraphs use the default alignment. Existing paragraph starts follow edits.
- (void)adjustAlignmentsFrom:(NSString *)old range:(NSRange)range inserted:(NSUInteger)length {
    _priorScripts = self.scripts;
    _priorAlignments = _alignments;
    if (range.length==length && (_alignments.count || self.scripts.count)) {
        // Preserve source attributes across same-width transforms (e.g. case).
        BOOL sameBreaks=YES;
        for (NSUInteger i=range.location;i<NSMaxRange(range);i++) {
            unichar a=[old characterAtIndex:i], b=[_source characterAtIndex:i];
            if (a!=b && ([NSCharacterSet.newlineCharacterSet characterIsMember:a] ||
                         [NSCharacterSet.newlineCharacterSet characterIsMember:b])) { sameBreaks=NO; break; }
        }
        if (sameBreaks) return;
    }
    if (self.scripts.count) {
        NSMutableDictionary *runs = [NSMutableDictionary dictionary];
        for (NSString *key in self.scripts) {
            NSRange r = NSRangeFromString(key);
            NSUInteger a = r.location, b = NSMaxRange(r);
            if (a >= NSMaxRange(range)) a += length-range.length;
            else if (a > range.location) a = range.location;
            if (b > NSMaxRange(range)) b += length-range.length;
            else if (b > range.location) b = range.location;
            if (b>a) runs[NSStringFromRange(NSMakeRange(a,b-a))]=self.scripts[key];
        }
        if (![self.scripts isEqual:runs]) self.scripts = runs;
    }
    if (!_alignments.count) return;
    NSMutableDictionary *updated = [NSMutableDictionary dictionary];
    for (NSNumber *key in _alignments) {
        NSUInteger pos = key.unsignedIntegerValue;
        if (pos <= range.location) updated[key] = _alignments[key];
        else if (pos > NSMaxRange(range)) updated[@(pos - range.length + length)] = _alignments[key];
    }
    if (![_alignments isEqual:updated]) _alignments = updated;
}

- (void)adjustAlignmentsFrom:(NSString *)old {
    if (!_alignments.count && !self.scripts.count) return;
    NSString *replacement;
    NSRange changed = Difference(old, _source, &replacement);
    [self adjustAlignmentsFrom:old range:changed inserted:replacement.length];
}

- (void)applyParagraphStyles:(NSParagraphStyle *)base {
    NSTextStorage *storage = _textView.textStorage;
    [storage beginEditing];
    NSParagraphStyle *typingStyle = base;
    if (storage.length) [storage addAttribute:NSParagraphStyleAttributeName value:base range:NSMakeRange(0, storage.length)];
    NSMutableDictionary *styles = [NSMutableDictionary dictionary];
    for (NSNumber *key in _alignments) {
        NSUInteger pos = [self mapPosition:key.unsignedIntegerValue fromMarkdown:NO];
        NSRange paragraph = [_displayed paragraphRangeForRange:NSMakeRange(pos, 0)];
        NSNumber *alignment = _alignments[key];
        if (!styles[alignment]) {
            NSMutableParagraphStyle *style = [base mutableCopy];
            style.alignment = alignment.integerValue;
            styles[alignment] = style;
        }
        if (paragraph.length) [storage addAttribute:NSParagraphStyleAttributeName value:styles[alignment] range:paragraph];
        if (NSLocationInRange(_textView.selectedRange.location, paragraph) || _textView.selectedRange.location == paragraph.location)
            typingStyle = styles[alignment];
    }
    [storage endEditing];
    NSMutableDictionary *typing = [_textView.typingAttributes mutableCopy];
    typing[NSParagraphStyleAttributeName] = typingStyle;
    _textView.typingAttributes = typing;
}

- (NSParagraphStyle *)tabParagraphStyle {
    NSInteger width = [NSUserDefaults.standardUserDefaults integerForKey:CTTabWidthKey];
    if (width != 2 && width != 4 && width != 8) width = 4;
    NSFont *font = [NSFont userFixedPitchFontOfSize:_fontSize] ?: [NSFont monospacedSystemFontOfSize:_fontSize weight:NSFontWeightRegular];
    CGFloat spaceWidth = [@" " sizeWithAttributes:@{NSFontAttributeName: font}].width;
    NSMutableParagraphStyle *style = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    style.tabStops = @[];
    style.defaultTabInterval = spaceWidth * width;
    return style;
}

- (NSString *)sourceText {
    if (_textView && !_textView.hasMarkedText) [self commitTextChanges];
    return _source;
}

- (NSData *)sourceData {
    return [self.sourceText dataUsingEncoding:NSUTF8StringEncoding];
}

- (void)setSourceString:(NSString *)source {
    NSString *old = _source;
    _source = [source copy];
    [self adjustAlignmentsFrom:old];
    if (_document) {
        ct_document_free(_document);
        _document = NULL;
    }
}

- (void)ensureMarkdownDocument {
    if (_markdownMode && !_document) {
        NSData *data = [_source dataUsingEncoding:NSUTF8StringEncoding];
        _document = ct_document_new(data.bytes, data.length);
    }
}

- (void)replaceSourceText:(NSString *)source {
    self.scripts = @{};
    _alignments = nil;
    [self setSourceString:source];
    [_editorUndoManager removeAllActions];
    [self renderAtSelection:NSMakeRange(0, 0)];
}

- (BOOL)markdownMode { return _markdownMode; }
- (void)setMarkdownMode:(BOOL)value {
    if (_markdownMode == value) return;
    if (_textView.hasMarkedText) [_textView unmarkText];
    [self commitTextChanges];
    NSRange selection = [self editorSelection];
    // The initial caret maps to zero when entering the projected view.
    // Keep the parsed model for rendering instead of parsing the same file twice.
    if (!value || selection.location || selection.length) {
        if (!_document) {
            NSData *data = [_source dataUsingEncoding:NSUTF8StringEncoding];
            _document = ct_document_new(data.bytes, data.length);
        }
        size_t location = selection.location, length = selection.length;
        if (_document && ct_document_map_selection(_document, _markdownMode, value, &location, &length)) {
            selection = NSMakeRange(location, length);
        }
    }
    _markdownMode = value;
    if (_document && (!value || !_textView)) {
        ct_document_free(_document);
        _document = NULL;
    }
    [self renderAtSelection:selection];
}

- (NSDictionary *)attributesForStyle:(uint32_t)style baseFont:(NSFont *)font {
    CGFloat size = font.pointSize;
    if (style & CT_STYLE_HEADING1) size *= 1.8;
    else if (style & CT_STYLE_HEADING2) size *= 1.55;
    else if (style & CT_STYLE_HEADING3) size *= 1.35;
    else if (style & (CT_STYLE_HEADING4|CT_STYLE_HEADING5|CT_STYLE_HEADING6)) size *= 1.15;
    BOOL heading = (style & (CT_STYLE_HEADING1|CT_STYLE_HEADING2|CT_STYLE_HEADING3|CT_STYLE_HEADING4|CT_STYLE_HEADING5|CT_STYLE_HEADING6)) != 0;
    NSFont *styled = heading ? [font fontWithSize:size] : font;
    if (heading || (style & CT_STYLE_BOLD)) styled = [NSFontManager.sharedFontManager convertFont:styled toHaveTrait:NSBoldFontMask];
    if (style & CT_STYLE_ITALIC) styled = [NSFontManager.sharedFontManager convertFont:styled toHaveTrait:NSItalicFontMask];
    NSMutableDictionary *attributes = [@{NSFontAttributeName: styled,
        NSForegroundColorAttributeName: NSColor.textColor} mutableCopy];
    if (style & CT_STYLE_STRIKE) attributes[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
    if (style & CT_STYLE_LINK) {
        attributes[NSForegroundColorAttributeName] = NSColor.linkColor;
        attributes[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    } else if (style & CT_STYLE_QUOTE) {
        attributes[NSForegroundColorAttributeName] = NSColor.secondaryLabelColor;
    }
    return [attributes copy];
}

- (void)renderAtSelection:(NSRange)selection {
    if (!_textView) {
        _savedSelectedRanges = @[[NSValue valueWithRange:selection]];
        _savedSelectionAffinity = NSSelectionAffinityDownstream;
        _displayed = _markdownMode ? nil : _source;
        return;
    }
    [self ensureMarkdownDocument];
    _displayed = (_markdownMode && _document) ? ProjectionString(_document, _source) : _source;
    [self applyTextAttributesAtSelection:selection];
}

// A borrowed pointer cannot survive ct_document_edit. Keep only the old
// styles for this transaction, never the source, parse tree or layout.
- (NSData *)styleSnapshot {
    if (!_document || !_markdownMode || !_textView || self.scripts.count || _alignments.count) return nil;
    size_t count = 0;
    const CTSpan *spans = ct_document_spans(_document, &count);
    return [NSData dataWithBytes:spans length:count * sizeof(CTSpan)];
}

// Clamping both ends of each span to the unchanged prefix and comparing
// distances from the unchanged suffix proves all outside styles still match.
// Be conservative about split/merged runs or remote Markdown effects.
static BOOL SameOutside(NSData *snapshot, CTDocument *document, NSRange before, NSUInteger inserted) {
    size_t count = 0;
    const CTSpan *next = ct_document_spans(document, &count);
    if (count != snapshot.length / sizeof(CTSpan)) return NO;
    const CTSpan *old = snapshot.bytes;
    NSUInteger left = before.location, a = NSMaxRange(before), b = left + inserted;
    for (size_t i = 0; i < count; i++) {
        CTSpan x = old[i], y = next[i];
        if (x.style != y.style) return NO;
        NSUInteger u = x.location, v = y.location;
        if (MIN(u,left) != MIN(v,left) || MAX(u,a)-a != MAX(v,b)-b) return NO;
        u += x.length;
        v += y.length;
        if (MIN(u,left) != MIN(v,left) || MAX(u,a)-a != MAX(v,b)-b) return NO;
    }
    return YES;
}

- (void)renderMarkdownEdit:(NSRange)selection previous:(NSData *)snapshot
                   changed:(NSRange)changed inserted:(NSUInteger)inserted undo:(BOOL)undo {
    if (!snapshot || self.scripts.count || _alignments.count) {
        [self renderAtSelection:selection];
        return;
    }
    [self ensureMarkdownDocument];
    if (!_document) { [self renderAtSelection:selection]; return; }
    NSString *next = ProjectionString(_document, _source);
    NSTextStorage *storage = _textView.textStorage;
    NSString *patch = nil;
    BOOL matches = SameText(storage.string, undo ? _displayed : next);
    if (undo && matches) {
        changed = Difference(_displayed, next, &patch);
        inserted = patch.length;
    }
    _displayed = next;
    if (!matches || !next.length || !storage.length || !SameOutside(snapshot, _document, changed, inserted)) {
        [self applyTextAttributesAtSelection:selection];
        return;
    }
    NSRange dirty = [next paragraphRangeForRange:NSMakeRange(changed.location, inserted)];
    [self applyTextAttributesAtSelection:selection dirty:dirty replacing:changed with:patch];
}

- (void)applyTextAttributesAtSelection:(NSRange)selection {
    [self applyTextAttributesAtSelection:selection dirty:NSMakeRange(NSNotFound, 0)
                               replacing:NSMakeRange(0, 0) with:nil];
}

- (void)applyTextAttributesAtSelection:(NSRange)selection dirty:(NSRange)dirty
                             replacing:(NSRange)changed with:(NSString *)patch {
    BOOL full = dirty.location == NSNotFound;
    _rendering = YES;
    _pendingReplacement = nil;
    _storageEditCount = 0;
    if (full) {
        _textView.richText = _markdownMode;
        if (_textView.horizontallyResizable) [self updateColumnBound];
    }
    NSFont *font = [self baseFont];
    // Setting font on a populated rich text view rewrites every run. The
    // storage and typing attributes below already supply all fonts there.
    if (full && (!_markdownMode || !_textView.string.length || !_displayed.length)) _textView.font = font;
    NSParagraphStyle *paragraphStyle = [self tabParagraphStyle];
    NSDictionary *base = @{NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.textColor,
                           NSParagraphStyleAttributeName: paragraphStyle};
    NSTextStorage *storage = _textView.textStorage;
    NSMutableData *codeSpans = nil;
    [storage beginEditing];
    if (full) {
        if (!SameText(storage.string, _displayed))
            [storage replaceCharactersInRange:NSMakeRange(0, storage.length) withString:_displayed];
        dirty = NSMakeRange(0, storage.length);
    } else if (patch) {
        [storage replaceCharactersInRange:changed withString:patch];
    }
    if (dirty.length) [storage setAttributes:base range:dirty];
    if (_markdownMode && _document) {
        size_t count = 0;
        const CTSpan *spans = ct_document_spans(_document, &count);
        NSMutableDictionary *styles = [NSMutableDictionary dictionary];
        for (size_t i = 0; i < count; i++) {
            CTSpan span = spans[i];
            if (span.location > storage.length || span.length > storage.length - span.location) continue;
            uint32_t style = span.style;
            NSRange range = NSMakeRange(span.location, span.length);
            uint32_t codeStyle = style & (CT_STYLE_CODE | CT_STYLE_CODE_BLOCK);
            if (codeStyle) {
                if (!codeSpans) codeSpans = [NSMutableData data];
                CTSpan decoration = {span.location, span.length, codeStyle};
                [codeSpans appendBytes:&decoration length:sizeof(decoration)];
            }
            range = NSIntersectionRange(range, dirty);
            if (!range.length) continue;
            NSDictionary *attributes = styles[@(style)];
            if (!attributes) {
                attributes = [self attributesForStyle:style baseFont:font];
                styles[@(style)] = attributes;
            }
            [storage addAttributes:attributes range:range];
        }
    }


    [self applyScripts];
    BOOL redrawCode = _textView.codeSpans.length || codeSpans.length;
    _textView.codeSpans = codeSpans;
    [storage endEditing];
    _textView.typingAttributes = base;
    _textView.backgroundColor = NSColor.textBackgroundColor;
    _textView.insertionPointColor = NSColor.textColor;
    _scrollView.backgroundColor = NSColor.textBackgroundColor;
    NSUInteger location = MIN(selection.location, storage.length);
    _textView.selectedRange = NSMakeRange(location, MIN(selection.length, storage.length - location));
    if (_alignments.count) [self applyParagraphStyles:paragraphStyle];
    if (redrawCode) [_textView setNeedsDisplay:YES];
    _rendering = NO;
}

- (void)refreshAppearance {
    if (!_textView || _textView.hasMarkedText || _rendering) return;
    NSArray *carets = _textView.carets;
    [self applyTextAttributesAtSelection:_textView.selectedRange];
    if (carets) [_textView installCarets:carets];
}
- (void)updateTabWidth {
    if (!_textView || _textView.hasMarkedText || _rendering) return;
    NSParagraphStyle *style = [self tabParagraphStyle];
    _rendering = YES;
    [self applyParagraphStyles:style];
    _rendering = NO;
}
- (void)updateNumbers {
    if (!_scrollView) return;
    BOOL show=[NSUserDefaults.standardUserDefaults boolForKey:@"LineNumbers"];
    if (show && ![_scrollView.verticalRulerView isKindOfClass:CTLineRuler.class]) {
        CTLineRuler *ruler=[[CTLineRuler alloc] initWithScrollView:_scrollView orientation:NSVerticalRuler];
        ruler.clientView=_textView;
        ruler.ruleThickness=54;
        _scrollView.verticalRulerView=ruler;
    }
    if (show) {
        CTLineRuler *ruler=(CTLineRuler *)_scrollView.verticalRulerView;
        ruler.cachedStart=0;
        ruler.cachedLine=1;
    }
    _scrollView.hasHorizontalRuler=NO;
    _scrollView.hasVerticalRuler=show;
    _scrollView.rulersVisible=show;
}
- (void)updateColumnBound {
    NSFont *font = self.baseFont;
    // Only use the face's maximum advance if it covers the full set.
    // Unknown fonts keep the system layout path, including fallback glyphs.
    static NSCharacterSet *simple;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(32,95)];
        [set addCharactersInRange:NSMakeRange(0x410,64)];
        [set addCharactersInString:@"Ёё‐‑‒–—―‘’‚‛“”„‟…«»"];
        simple = [set copy];
    });
    _textView.columnBound = !_markdownMode && !self.scripts.count && !_alignments.count &&
        font.fixedPitch && [font.coveredCharacterSet isSupersetOfSet:simple]
        ? ceil(font.maximumAdvancement.width) : 0;
}

- (void)updateLineWrapping {
    if (!_textView) return;
    BOOL wrap = ![NSUserDefaults.standardUserDefaults boolForKey:CTDisableLineWrapKey];
    // A non-left paragraph needs a finite right edge even in an unwrapped document.
    for (NSNumber *alignment in _alignments.objectEnumerator) {
        if (alignment.integerValue != NSTextAlignmentLeft) { wrap = YES; break; }
    }
    _scrollView.hasHorizontalScroller = !wrap;
    BOOL enteringUnwrapped = !wrap && !_textView.horizontallyResizable;
    _textView.horizontallyResizable = !wrap;
    if (enteringUnwrapped) {
        [self updateColumnBound];
        [_textView trackLineWidthsInRange:NSMakeRange(0, _textView.textStorage.length)];
    }
    _textView.autoresizingMask = wrap ? NSViewWidthSizable : NSViewNotSizable;
    _textView.textContainer.widthTracksTextView = wrap;
    _textView.textContainer.containerSize = NSMakeSize(wrap ? _scrollView.contentSize.width : 10000000.0, CGFLOAT_MAX);
    if (wrap) {
        NSSize size = _textView.frame.size;
        size.width = _scrollView.contentSize.width;
        [_textView setFrameSize:size];
    }
}
- (void)setEditorAppearance:(NSAppearance *)appearance { self.view.appearance = appearance; }

- (void)recordChangeFrom:(NSString *)oldSource range:(NSRange)changed replacement:(NSString *)replacement oldSelection:(NSRange)selection {
    NSString *removed = [oldSource substringWithRange:changed];
    [self recordInverseAtLocation:changed.location removed:removed insertedLength:replacement.length oldSelection:selection];
}

- (void)recordInverseAtLocation:(NSUInteger)location removed:(NSString *)removed insertedLength:(NSUInteger)insertedLength oldSelection:(NSRange)selection {
    if (!removed.length && !insertedLength) return;
    NSRange inverse = NSMakeRange(location, insertedLength);
    [[_editorUndoManager prepareWithInvocationTarget:self] applyUndoRange:inverse replacement:removed selection:selection
        scripts:_priorScripts alignments:_priorAlignments];
    _priorScripts=nil;
    _priorAlignments=nil;
    if (self.changeHandler) self.changeHandler();
}

- (void)recordChangeFrom:(NSString *)oldSource oldSelection:(NSRange)selection {
    NSString *replacement;
    NSRange changed = Difference(oldSource, _source, &replacement);
    [self recordChangeFrom:oldSource range:changed replacement:replacement oldSelection:selection];
}

- (void)applyUndoRange:(NSRange)range replacement:(NSString *)replacement selection:(NSRange)selection
                scripts:(NSDictionary *)scripts alignments:(NSDictionary *)alignments {
    if (NSMaxRange(range) > _source.length) return;
    NSData *snapshot = [self styleSnapshot];
    NSString *old = _source;
    NSRange oldSelection = [self editorSelection];
    _priorScripts=self.scripts;
    _priorAlignments=_alignments;
    _source=[old stringByReplacingCharactersInRange:range withString:replacement];
    if (_document) { ct_document_free(_document); _document=NULL; }
    self.scripts=scripts ?: @{};
    _alignments=[alignments mutableCopy];
    if (snapshot && !_alignments.count && !self.scripts.count) {
        [self renderMarkdownEdit:selection previous:snapshot changed:NSMakeRange(0,0) inserted:0 undo:YES];
    } else {
        [self updateLineWrapping];
        [self renderAtSelection:selection];
    }
    [self recordChangeFrom:old range:range replacement:replacement oldSelection:oldSelection];
}

- (BOOL)textView:(NSTextView *)textView shouldChangeTextInRange:(NSRange)affectedCharRange replacementString:(NSString *)replacementString {
    if (!_rendering && !textView.hasMarkedText && replacementString) {
        _pendingRange = affectedCharRange;
        _pendingReplacement = [replacementString copy];
        _pendingSelection = textView.selectedRange;
    } else {
        _pendingReplacement = nil;
    }
    return YES;
}

- (void)storageWillProcessEditing:(NSNotification *)notification {
    NSTextStorage *storage = notification.object;
    if (!(storage.editedMask & NSTextStorageEditedCharacters)) return;
    if (_textView.horizontallyResizable) [_textView trackLineWidthsInRange:storage.editedRange];
    if (_scrollView.rulersVisible) {
        CTLineRuler *ruler=(CTLineRuler *)_scrollView.verticalRulerView;
        if (storage.editedRange.location <= ruler.cachedStart) {
            ruler.cachedStart=0;
            ruler.cachedLine=1;
        }
        ruler.needsDisplay=YES;
    }
    if (_rendering) return;
    if (_storageEditCount < 2) _storageEditCount++;
    _storageEditedRange = storage.editedRange;
    _storageLengthDelta = storage.changeInLength;
}

- (void)commitTextChanges {
    if (_rendering || !_textView) return;
    if (_textView.hasMarkedText) {
        _pendingReplacement = nil;
        return;
    }
    NSString *current = _textView.textStorage.string;
    NSString *old = _source;
    NSString *replacement = _pendingReplacement;
    NSRange changed = _pendingRange;
    NSRange oldSelection = _pendingSelection;
    _pendingReplacement = nil;
    NSUInteger storageEditCount = _storageEditCount;
    _storageEditCount = 0;
    // NSTextStorageWillProcessEditingNotification records every character
    // mutation, including IME commits. Reading unchanged text is constant time.
    if (!replacement && !storageEditCount) return;
    // Validate the delegate's proposed replacement against the actual
    // NSTextStorage character edit before trusting it. Multiple processed
    // edits or a wider changed range require an exact difference instead.
    BOOL valid = replacement && changed.location <= _displayed.length &&
        changed.length <= _displayed.length - changed.location &&
        current.length == _displayed.length - changed.length + replacement.length &&
        storageEditCount == 1 &&
        NSEqualRanges(_storageEditedRange, NSMakeRange(changed.location, replacement.length)) &&
        _storageLengthDelta == (NSInteger)replacement.length - (NSInteger)changed.length;
    if (valid) valid = [[current substringWithRange:NSMakeRange(changed.location, replacement.length)] isEqualToString:replacement];
    if (!valid) {
        changed = Difference(_displayed, current, &replacement);
        oldSelection = changed;
    }
    if (!changed.length && !replacement.length) return;
    if (changed.length == replacement.length &&
        [[_displayed substringWithRange:changed] isEqualToString:replacement]) return;
    if (_markdownMode) {
        [self ensureMarkdownDocument];
        if (!_document) {
            [self renderAtSelection:NSMakeRange(changed.location, 0)];
            NSBeep();
            return;
        }
        NSData *data = [replacement dataUsingEncoding:NSUTF8StringEncoding];
        NSData *snapshot = valid ? [self styleSnapshot] : nil;
        size_t cursor = changed.location;
        if (!data || !ct_document_edit(_document, true, changed.location, changed.length, data.bytes, data.length, &cursor)) {
            [self renderAtSelection:NSMakeRange(changed.location, 0)];
            NSBeep();
            return;
        }
        // The source edit can include hidden Markdown delimiters. Use the
        // actual patch instead of scanning both strings for a common suffix.
        size_t start, removed, inserted;
        BOOL havePatch = ct_last_edit(_document, &start, &removed, &inserted) &&
            start <= old.length && removed <= old.length - start;
        // Rust appends retained delimiters after the replacement. Equal
        // UTF-16 lengths mean the replacement alone is the exact patch.
        _source = havePatch && inserted == replacement.length
            ? [old stringByReplacingCharactersInRange:NSMakeRange(start, removed) withString:replacement]
            : SourceString(_document);
        if (havePatch && _source.length == old.length - removed + inserted) {
            [self adjustAlignmentsFrom:old range:NSMakeRange(start, removed) inserted:inserted];
            [self renderMarkdownEdit:NSMakeRange(cursor, 0) previous:snapshot
                             changed:changed inserted:replacement.length undo:NO];
            NSString *deleted = [old substringWithRange:NSMakeRange(start, removed)];
            [self recordInverseAtLocation:start removed:deleted insertedLength:inserted oldSelection:oldSelection];
        } else {
            [self adjustAlignmentsFrom:old];
            [self renderAtSelection:NSMakeRange(cursor, 0)];
            [self recordChangeFrom:old oldSelection:oldSelection];
        }
    } else {
        _source = [_textView.string copy];
        _displayed = _source;
        [self adjustAlignmentsFrom:old range:changed inserted:replacement.length];
        if (_alignments.count && replacement.length &&
            [_source paragraphRangeForRange:NSMakeRange(changed.location + replacement.length, 0)].location > changed.location) {
            // AppKit copies the preceding style into the new paragraph, including an empty last line.
            [self updateTabWidth];
        } else if (_alignments.count) {
            // In plain text AppKit keeps attributes outside the edited paragraphs.
            NSRange affected = [_source paragraphRangeForRange:NSMakeRange(changed.location, replacement.length)];
            NSMutableParagraphStyle *style = [[self tabParagraphStyle] mutableCopy];
            NSNumber *alignment = _alignments[@(affected.location)];
            if (alignment) style.alignment = alignment.integerValue;
            if (affected.length) [_textView.textStorage addAttribute:NSParagraphStyleAttributeName value:style range:affected];
            NSMutableDictionary *typing = [_textView.typingAttributes mutableCopy];
            typing[NSParagraphStyleAttributeName] = style;
            _textView.typingAttributes = typing;
        }
        if (self.scripts.count || _priorScripts.count || (_alignments.count && changed.length)) [self refreshAppearance];
        [self recordChangeFrom:old range:changed replacement:replacement oldSelection:oldSelection];
    }
}

- (void)textViewDidChangeSelection:(NSNotification *)notification {
    if (_scrollView.rulersVisible) _scrollView.verticalRulerView.needsDisplay=YES;
}

- (void)textDidChange:(NSNotification *)notification {
    [self commitTextChanges];

}

- (BOOL)deleteTrailingCodeFenceLine {
    // At the last blank line, remove the source line break. The first
    // break is hidden, and the last visible one may be the entire projection.
    NSString *old = _source;
    NSUInteger length = [old hasSuffix:@"\r\n"] ? 2 : ([old hasSuffix:@"\n"] || [old hasSuffix:@"\r"]);
    if (!length) return NO;
    NSRange selection = [self editorSelection];
    NSRange removed = NSMakeRange(old.length - length, length);
    [self setSourceString:[old substringToIndex:removed.location]];
    [self renderAtSelection:NSMakeRange(NSUIntegerMax, 0)];
    [self recordChangeFrom:old range:removed replacement:@"" oldSelection:selection];
    return YES;
}

- (BOOL)exitOpenCodeFence {
    if (!_markdownMode || _rendering) return NO;
    size_t length = 0;
    char *bytes = ct_document_fence_exit_suffix(_document, &length);
    if (!bytes) return NO;
    NSString *suffix = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    ct_string_free(bytes, length);
    if (!suffix.length) return NO;
    NSString *old = _source;
    NSRange selection = [self editorSelection];
    [self setSourceString:[old stringByAppendingString:suffix]];
    [self renderAtSelection:NSMakeRange(NSUIntegerMax, 0)];
    [_textView scrollRangeToVisible:_textView.selectedRange];
    [self recordChangeFrom:old range:NSMakeRange(old.length, 0) replacement:suffix oldSelection:selection];
    return YES;
}

// Structural operations move complete source lines, including hidden Markdown.
- (void)editSourceLines:(void (^)(void))action {
    if (!_textView.isEditable || _textView.hasMarkedText) return;
    if (!_markdownMode) { action(); return; }
    NSRange selection=_textView.selectedRange;
    BOOL all=selection.length && selection.length==_displayed.length;
    self.markdownMode=NO;
    if (all) _textView.selectedRange=NSMakeRange(0,_source.length);
    @try { action(); }
    @finally { self.markdownMode=YES; }
}

// Transform only visible runs. Keep delimiters and link destinations byte-for-byte.
- (void)transformVisible:(NSString *(^)(NSString *, BOOL))transform {
    if (!_textView.isEditable || _textView.hasMarkedText) return;
    NSRange selected=_textView.selectedRange;
    NSRange target=selected.length ? selected : NSMakeRange(0,_displayed.length);
    if (!target.length) return;
    if (!_markdownMode) {
        NSString *input=[_displayed substringWithRange:target];
        NSUInteger end=NSMaxRange(target);
        BOOL endsLine=end==_displayed.length || [NSCharacterSet.newlineCharacterSet characterIsMember:[_displayed characterAtIndex:end]];
        NSString *result=transform(input,endsLine);
        if (![result isEqual:input])
            [_textView replacePart:target with:result select:NSMakeRange(target.location,result.length)];
        return;
    }
    size_t count=ct_visible_ranges(_document,NULL,0);
    NSMutableData *data=[NSMutableData dataWithLength:count*2*sizeof(size_t)];
    size_t *pairs=data.mutableBytes;
    ct_visible_ranges(_document,pairs,count);
    NSString *old=_source;
    NSMutableString *result=[NSMutableString stringWithCapacity:old.length];
    NSUInteger offset=0, cursor=0, length=0;
    for (size_t i=0; i<count && offset<NSMaxRange(target); i++) {
        NSRange visible=NSMakeRange(offset,pairs[2*i+1]);
        offset=NSMaxRange(visible);
        NSRange part=NSIntersectionRange(target,visible);
        if (!part.length) continue;
        NSUInteger start=pairs[2*i]+part.location-visible.location;
        [result appendString:[old substringWithRange:NSMakeRange(cursor,start-cursor)]];
        BOOL endsLine=NSMaxRange(part)==_displayed.length ||
            [NSCharacterSet.newlineCharacterSet characterIsMember:[_displayed characterAtIndex:NSMaxRange(part)]];
        NSString *newText=transform([_displayed substringWithRange:part],endsLine);
        [result appendString:newText];
        length+=newText.length;
        cursor=start+part.length;
    }
    [result appendString:[old substringFromIndex:cursor]];
    if ([old isEqual:result]) return;
    [self setSourceString:result];
    [self renderAtSelection:NSMakeRange(target.location,length)];
    [self recordChangeFrom:old oldSelection:selected];
}
- (void)insertMarkup:(NSString *)markup {
    if (_textView.hasMarkedText) [_textView unmarkText];
    [self commitTextChanges];
    [_textView insertText:markup replacementRange:_textView.selectedRange];
}

- (void)pasteStyled:(id)sender {
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    NSData *rtf = [pasteboard dataForType:NSPasteboardTypeRTF];
    NSAttributedString *attributed = rtf ? [[NSAttributedString alloc] initWithRTF:rtf documentAttributes:NULL] : nil;
    if (!attributed.length) {
        NSData *rtfd = [pasteboard dataForType:NSPasteboardTypeRTFD];
        if (rtfd) attributed = [[NSAttributedString alloc] initWithRTFD:rtfd documentAttributes:NULL];
    }
    if (attributed.length) [self insertMarkup:StyledMarkdown(attributed)];
    else [_textView pasteAsPlainText:sender];
}

- (void)formatWithStyle:(uint32_t)style {
    if (_textView.hasMarkedText) [_textView unmarkText];
    [self commitTextChanges];
    NSRange selected = _textView.selectedRange;
    NSString *old = _source;
    BOOL temporary = !_document;
    CTDocument *document = _document;
    if (temporary) {
        NSData *data = [_source dataUsingEncoding:NSUTF8StringEncoding];
        document = ct_document_new(data.bytes, data.length);
    }
    if (!document) return;
    size_t location = selected.location, length = selected.length;
    if (ct_document_format(document, _markdownMode, location, length, style, &location, &length)) {
        NSString *formatted = SourceString(document);
        _source = formatted;
        [self adjustAlignmentsFrom:old];
        [self renderAtSelection:NSMakeRange(location, length)];
        [self recordChangeFrom:old oldSelection:selected];
    } else NSBeep();
    if (temporary) ct_document_free(document);
}

- (void)toggleMarkdown:(id)sender { self.markdownMode = !_markdownMode; }
- (void)toggleBold:(id)sender { [self formatWithStyle:CT_STYLE_BOLD]; }
- (void)toggleItalic:(id)sender { [self formatWithStyle:CT_STYLE_ITALIC]; }
- (void)toggleCode:(id)sender { [self formatWithStyle:CT_STYLE_CODE]; }
- (void)toggleStrike:(id)sender { [self formatWithStyle:CT_STYLE_STRIKE]; }
- (void)toggleHeading:(id)sender { [self formatWithStyle:CT_STYLE_HEADING1]; }
- (void)toggleQuote:(id)sender { [self formatWithStyle:CT_STYLE_QUOTE]; }
- (void)toggleList:(id)sender { [self formatWithStyle:CT_STYLE_LIST]; }
- (void)zoomIn:(id)sender { _fontSize = MIN(96, _fontSize + 1); [self refreshAppearance]; }
- (void)zoomOut:(id)sender { _fontSize = MAX(6, _fontSize - 1); [self refreshAppearance]; }
- (void)resetZoom:(id)sender { _fontSize = CTDefaultFontSize; [self refreshAppearance]; }

@end
