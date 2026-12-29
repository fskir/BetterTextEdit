// Keep the full terminator in the comparison key. In particular, CR and
// CRLF must remain distinct even though both end a displayed line.
static NSArray<NSString *> *CTDiffLines(NSString *text) {
    NSMutableArray *lines=[NSMutableArray array];
    NSUInteger pos=0, len=text.length;
    while (pos<len) {
        NSUInteger end;
        [text getLineStart:NULL end:&end contentsEnd:NULL forRange:NSMakeRange(pos,0)];
        [lines addObject:[text substringWithRange:NSMakeRange(pos,end-pos)]];
        pos=end;
    }
    return lines;
}

static NSUInteger CTDiffBodyEnd(NSString *line) {
    NSUInteger end;
    [line getLineStart:NULL end:NULL contentsEnd:&end forRange:NSMakeRange(0,0)];
    return end;
}

static NSString *CTDiffDisplayLine(NSString *line, NSUInteger end, BOOL showLF) {
    if (end==line.length) return line;
    NSString *body=[line substringToIndex:end];
    NSMutableString *markers=[NSMutableString string];
    for (NSUInteger i=end;i<line.length;i++) {
        unichar c=[line characterAtIndex:i];
        if (c=='\r') [markers appendString:@"␍"];
        else if (c=='\n') {
            if (showLF) [markers appendString:@"␊"];
        } else [markers appendString:@"⏎"];
    }
    return [body stringByAppendingString:markers];
}

// Keep repeated common lines in a large gap even when there are no unique
// anchors. The first unused right occurrence gives a bounded ordered match.
static void CTDiffMarkRepeated(NSArray<NSString *> *a, NSRange left, NSArray<NSString *> *b, NSRange right,
                               NSMutableIndexSet *removed, NSMutableIndexSet *added) {
    NSMutableDictionary<NSString *, NSMutableIndexSet *> *positions=[NSMutableDictionary dictionary];
    for (NSUInteger j=right.location;j<NSMaxRange(right);j++) {
        NSMutableIndexSet *indices=positions[b[j]];
        if (!indices) positions[b[j]]=indices=[NSMutableIndexSet indexSet];
        [indices addIndex:j];
    }
    NSUInteger before=left.location, after=right.location;
    for (NSUInteger i=before;i<NSMaxRange(left) && after<NSMaxRange(right);i++) {
        NSIndexSet *indices=positions[a[i]];
        if (!indices) continue;
        NSUInteger j=[indices indexGreaterThanOrEqualToIndex:after];
        if (j==NSNotFound) continue;
        [removed addIndexesInRange:NSMakeRange(before,i-before)];
        [added addIndexesInRange:NSMakeRange(after,j-after)];
        before=i+1; after=j+1;
    }
    [removed addIndexesInRange:NSMakeRange(before,NSMaxRange(left)-before)];
    [added addIndexesInRange:NSMakeRange(after,NSMaxRange(right)-after)];
}

// Solve small gaps exactly. Large gaps use an ordered set of unique common
// lines as anchors so a completely different pair needs only linear storage.
static void CTDiffMark(NSArray<NSString *> *a, NSRange left, NSArray<NSString *> *b, NSRange right,
                       NSMutableIndexSet *removed, NSMutableIndexSet *added, NSUInteger *work, BOOL anchors) {
    while (left.length && right.length && [a[left.location] isEqualToString:b[right.location]]) {
        left.location++; left.length--;
        right.location++; right.length--;
    }
    while (left.length && right.length && [a[NSMaxRange(left)-1] isEqualToString:b[NSMaxRange(right)-1]]) {
        left.length--; right.length--;
    }
    if (!left.length || !right.length) {
        [removed addIndexesInRange:left];
        [added addIndexesInRange:right];
        return;
    }
    if (left.length+right.length<=2048 && left.length<=*work/right.length) {
        *work-=left.length*right.length;
        NSOrderedCollectionDifference *diff=[[b subarrayWithRange:right] differenceFromArray:[a subarrayWithRange:left]];
        for (NSOrderedCollectionChange *change in diff.removals) [removed addIndex:left.location+change.index];
        for (NSOrderedCollectionChange *change in diff.insertions) [added addIndex:right.location+change.index];
        return;
    }
    if (!anchors) {
        CTDiffMarkRepeated(a,left,b,right,removed,added);
        return;
    }
    NSMutableDictionary<NSString *, NSNumber *> *l=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *r=[NSMutableDictionary dictionary];
    for (NSUInteger i=left.location;i<NSMaxRange(left);i++) l[a[i]]=l[a[i]] ? @(NSNotFound) : @(i);
    BOOL intersects=NO;
    for (NSUInteger j=right.location;j<NSMaxRange(right);j++) {
        NSNumber *index=l[b[j]];
        if (!index) continue;
        intersects=YES;
        if (index.unsignedIntegerValue!=NSNotFound) r[b[j]]=r[b[j]] ? @(NSNotFound) : @(j);
    }
    if (!intersects) {
        [removed addIndexesInRange:left];
        [added addIndexesInRange:right];
        return;
    }
    typedef struct { NSUInteger left, right, previous; } CTDiffAnchor;
    NSMutableData *pairs=[NSMutableData dataWithLength:r.count*sizeof(CTDiffAnchor)];
    NSMutableData *tails=[NSMutableData dataWithLength:r.count*sizeof(NSUInteger)];
    CTDiffAnchor *pair=pairs.mutableBytes;
    NSUInteger *tail=tails.mutableBytes, count=0, length=0;
    for (NSUInteger i=left.location;i<NSMaxRange(left);i++) {
        NSNumber *index=r[a[i]];
        if (!index || index.unsignedIntegerValue==NSNotFound) continue;
        NSUInteger j=index.unsignedIntegerValue, lo=0, hi=length;
        while (lo<hi) {
            NSUInteger mid=lo+(hi-lo)/2;
            if (pair[tail[mid]].right<j) lo=mid+1; else hi=mid;
        }
        pair[count]=(CTDiffAnchor){i,j,lo ? tail[lo-1] : NSNotFound};
        tail[lo]=count++;
        if (lo==length) length++;
    }
    NSUInteger endLeft=NSMaxRange(left), endRight=NSMaxRange(right);
    NSUInteger current=length ? tail[length-1] : NSNotFound;
    while (current!=NSNotFound) {
        CTDiffAnchor p=pair[current];
        CTDiffMark(a,NSMakeRange(p.left+1,endLeft-p.left-1),b,NSMakeRange(p.right+1,endRight-p.right-1),
                   removed,added,work,NO);
        endLeft=p.left; endRight=p.right;
        current=p.previous;
    }
    CTDiffMark(a,NSMakeRange(left.location,endLeft-left.location),b,NSMakeRange(right.location,endRight-right.location),
               removed,added,work,NO);
}

// Compare ordered lines, retaining repeated lines and highlighting paired replacements.
static NSAttributedString *CTDiff(NSString *left,NSString *right) {
    NSArray *a=CTDiffLines(left),*b=CTDiffLines(right);
    NSMutableIndexSet *removed=[NSMutableIndexSet indexSet],*added=[NSMutableIndexSet indexSet];
    // Bound the cumulative input product sent to Foundation's exact diff.
    NSUInteger work=1000000;
    CTDiffMark(a,NSMakeRange(0,a.count),b,NSMakeRange(0,b.count),removed,added,&work,YES);
    NSMutableAttributedString *result=[NSMutableAttributedString new];
    NSFont *font=[NSFont monospacedSystemFontOfSize:13 weight:0];
    void (^line)(NSString *,NSString *,NSColor *,NSString *)=^(NSString *prefix,NSString *text,NSColor *color,NSString *pair){
        NSUInteger end=CTDiffBodyEnd(text), pairEnd=pair ? CTDiffBodyEnd(pair) : 0;
        BOOL showLF=pair && end==pairEnd &&
            [text compare:[pair substringToIndex:pairEnd] options:NSLiteralSearch range:NSMakeRange(0,end)]==NSOrderedSame;
        text=CTDiffDisplayLine(text,end,showLF);
        if (pair) pair=CTDiffDisplayLine(pair,pairEnd,showLF);
        NSString *value=[NSString stringWithFormat:@"%@ %@\n",prefix,text];
        NSMutableAttributedString *row=[[NSMutableAttributedString alloc] initWithString:value attributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:NSColor.textColor}];
        if (color) [row addAttribute:NSBackgroundColorAttributeName value:[color colorWithAlphaComponent:.19] range:NSMakeRange(0,row.length)];
        if (pair) {
            NSUInteger start=[text commonPrefixWithString:pair options:NSLiteralSearch].length;
            NSString *rest=[text substringFromIndex:start];
            NSUInteger suffix=0;
            while (suffix<rest.length && suffix<pair.length-start &&
                [text characterAtIndex:text.length-1-suffix]==[pair characterAtIndex:pair.length-1-suffix]) suffix++;
            if (rest.length>suffix) {
                NSRange r=[text rangeOfComposedCharacterSequencesForRange:NSMakeRange(start,rest.length-suffix)];
                r.location+=2;
                [row addAttribute:NSBackgroundColorAttributeName value:[NSColor.systemOrangeColor colorWithAlphaComponent:.4] range:r];
            }
        }
        [result appendAttributedString:row];
    };
    NSUInteger i=0,j=0;
    while (i<a.count || j<b.count) {
        NSUInteger x=i,y=j;
        while ([removed containsIndex:i]) i++;
        while ([added containsIndex:j]) j++;
        for (NSUInteger k=0;k<i-x;k++) line(@"−",a[x+k],NSColor.systemRedColor,k<j-y?b[y+k]:nil);
        for (NSUInteger k=0;k<j-y;k++) line(@"+",b[y+k],NSColor.systemGreenColor,k<i-x?a[x+k]:nil);
        if (i<a.count && j<b.count) { line(@" ",a[i],nil,nil); i++; j++; }
        else if (i==x && j==y) break;
    }
    return result;
}
// Keep both the attributed text and the line-matching work bounded when
// inspecting a large document. A window advances even inside a long line.
enum { CTDiffWindowUnits=32*1024, CTDiffWindowLines=512 };

static BOOL CTDiffLineBreak(unichar c) {
    return c=='\r' || c=='\n' || c==0x0085 || c==0x2028 || c==0x2029;
}

static NSRange CTDiffWindow(NSString *text, NSUInteger start) {
    NSUInteger count=MIN(text.length-start,(NSUInteger)CTDiffWindowUnits);
    if (!count) return NSMakeRange(start,0);
    unichar units[CTDiffWindowUnits+1];
    BOOL more=count<text.length-start;
    [text getCharacters:units range:NSMakeRange(start,count+more)];
    NSUInteger lines=0, boundary=0;
    for (NSUInteger i=0;i<count;i++) {
        unichar c=units[i];
        if (!CTDiffLineBreak(c)) continue;
        if (c=='\r' && i+1<count+more && units[i+1]=='\n') {
            if (i+1==count) break;
            i++;
        }
        boundary=i+1;
        if (++lines==CTDiffWindowLines) return NSMakeRange(start,boundary);
    }
    if (!more) return NSMakeRange(start,count);
    if (boundary) return NSMakeRange(start,boundary);
    if ((units[count-1]=='\r' && units[count]=='\n') ||
        (CFStringIsSurrogateHighCharacter(units[count-1]) && CFStringIsSurrogateLowCharacter(units[count])))
        count--;
    return NSMakeRange(start,count);
}

typedef struct { NSUInteger left, right; } CTDiffOffsets;

static NSDictionary<NSString *, NSNumber *> *CTDiffTail(NSString *text, NSRange range) {
    NSArray<NSString *> *lines=CTDiffLines([text substringWithRange:range]);
    NSMutableDictionary<NSString *, NSNumber *> *ends=[NSMutableDictionary dictionary];
    NSUInteger offset=0;
    for (NSString *line in lines) {
        NSUInteger start=offset;
        offset+=line.length;
        // A window can start mid-line after a forced split. Only index full
        // lines, and only use boundaries far enough into the window to advance.
        if (!start && range.location && !CTDiffLineBreak([text characterAtIndex:range.location-1])) continue;
        if (!CTDiffLineBreak([line characterAtIndex:line.length-1])) continue;
        ends[line]=ends[line] ? @(NSNotFound) : @(offset);
    }
    return ends;
}

static CTDiffOffsets CTDiffPageEnd(NSString *left, NSString *right, CTDiffOffsets start) {
    NSRange a=CTDiffWindow(left,start.left), b=CTDiffWindow(right,start.right);
    if (a.length && b.length && (NSMaxRange(a)<left.length || NSMaxRange(b)<right.length)) {
        NSDictionary<NSString *, NSNumber *> *l=CTDiffTail(left,a), *r=CTDiffTail(right,b);
        NSUInteger best=0, leftEnd=0, rightEnd=0;
        for (NSString *line in l) {
            NSUInteger x=l[line].unsignedIntegerValue, y=r[line].unsignedIntegerValue;
            if (x==NSNotFound || y==NSNotFound || x<a.length/2 || y<b.length/2 || !y) continue;
            // Minimize the larger unused suffix, with a deterministic tie break.
            NSUInteger score=MIN(x*CTDiffWindowUnits/a.length,y*CTDiffWindowUnits/b.length);
            if (score>best || (score==best && x>leftEnd)) {
                best=score; leftEnd=x; rightEnd=y;
            }
        }
        if (best) { a.length=leftEnd; b.length=rightEnd; }
    }
    return (CTDiffOffsets){NSMaxRange(a),NSMaxRange(b)};
}

@interface CTDiffBrowser : NSObject
@property(nonatomic, readonly) NSView *body;
@property(nonatomic, readonly) NSTextView *textView;
@property(nonatomic, readonly) BOOL paged;
- (instancetype)initWithLeft:(NSString *)left right:(NSString *)right;
- (void)previousPart:(id)sender;
- (void)nextPart:(id)sender;
@end

@implementation CTDiffBrowser {
    NSString *_left, *_right;
    NSMutableData *_starts;
    CTDiffOffsets _end;
    NSTextField *_position;
    NSButton *_previous, *_next;
}

- (instancetype)initWithLeft:(NSString *)left right:(NSString *)right {
    if (!(self=[super init])) return nil;
    // Callers pass the source snapshots for this comparison. Retain them
    // directly so opening the window never duplicates either entire document.
    _left=left;
    _right=right;
    _paged=NSMaxRange(CTDiffWindow(left,0))<left.length || NSMaxRange(CTDiffWindow(right,0))<right.length;
    NSScrollView *scroll=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,_paged?60:0,720,420)];
    scroll.hasVerticalScroller=YES;
    _textView=[[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
    _textView.editable=NO;
    _textView.verticallyResizable=YES;
    _textView.autoresizingMask=NSViewWidthSizable;
    _textView.textContainer.widthTracksTextView=YES;
    scroll.documentView=_textView;
    if (!_paged) {
        _body=scroll;
        [_textView.textStorage setAttributedString:CTDiff(left,right)];
        return self;
    }
    _body=[[NSView alloc] initWithFrame:NSMakeRect(0,0,720,480)];
    [_body addSubview:scroll];
    _position=[NSTextField labelWithString:@""];
    _position.frame=NSMakeRect(0,34,720,22);
    _position.lineBreakMode=NSLineBreakByTruncatingTail;
    [_body addSubview:_position];
    _previous=[NSButton buttonWithTitle:CTLocalized(@"Previous Part") target:self action:@selector(previousPart:)];
    _next=[NSButton buttonWithTitle:CTLocalized(@"Next Part") target:self action:@selector(nextPart:)];
    _previous.frame=NSMakeRect(0,0,MAX(100,ceil(_previous.fittingSize.width)+8),28);
    _next.frame=NSMakeRect(NSMaxX(_previous.frame)+8,0,MAX(100,ceil(_next.fittingSize.width)+8),28);
    [_body addSubview:_previous];
    [_body addSubview:_next];
    _starts=[NSMutableData dataWithLength:sizeof(CTDiffOffsets)];
    [self showPart];
    return self;
}

- (void)showPart {
    @autoreleasepool {
        NSUInteger part=_starts.length/sizeof(CTDiffOffsets);
        const CTDiffOffsets *starts=_starts.bytes;
        CTDiffOffsets start=starts[part-1];
        _end=CTDiffPageEnd(_left,_right,start);
        NSString *left=[_left substringWithRange:NSMakeRange(start.left,_end.left-start.left)];
        NSString *right=[_right substringWithRange:NSMakeRange(start.right,_end.right-start.right)];
        [_textView.textStorage setAttributedString:CTDiff(left,right)];
        _textView.selectedRange=NSMakeRange(0,0);
        [_textView scrollRangeToVisible:_textView.selectedRange];
        _position.stringValue=[NSString stringWithFormat:
            CTLocalized(@"Part %lu · Left %lu–%lu / %lu · Right %lu–%lu / %lu"),
            part,start.left,_end.left,_left.length,start.right,_end.right,_right.length];
        _position.toolTip=_position.stringValue;
        _previous.enabled=part>1;
        _next.enabled=_end.left<_left.length || _end.right<_right.length;
    }
}

- (void)previousPart:(id)sender {
    if (!_previous.enabled) return;
    _starts.length-=sizeof(CTDiffOffsets);
    [self showPart];
}

- (void)nextPart:(id)sender {
    if (!_next.enabled) return;
    [_starts appendBytes:&_end length:sizeof(_end)];
    [self showPart];
}
@end

static void CTCompare(NSString *left,NSString *right,NSString *title) {
    NSAlert *alert=[NSAlert new];
    alert.messageText=title;
    __attribute__((objc_precise_lifetime)) CTDiffBrowser *browser=[[CTDiffBrowser alloc] initWithLeft:left ?: @"" right:right ?: @""];
    NSString *legend=CTLocalized(@"− Removed     + Added     Orange · changed text");
    if (browser.paged) {
        alert.informativeText=[NSString stringWithFormat:@"%@\n%@",legend,
            CTLocalized(@"Changes are calculated within each part. Long lines may span parts. Positions are UTF-16 offsets.")];
    } else alert.informativeText=[left isEqual:right]?CTLocalized(@"Identical text"):legend;
    alert.accessoryView=browser.body;
    [alert runModal];
}
