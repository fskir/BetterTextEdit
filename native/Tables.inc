// Display tabs replace pipes one-for-one. The document still owns every source byte.
- (NSString *)tableProjection:(NSString *)text {
    _tables=nil;
    if (!_markdownMode || !_document) return text;
    size_t count=0;
    const CTSpan *spans=ct_tables(_document,&count);
    if (!count) return text;
    _tables=[NSData dataWithBytes:spans length:count*sizeof(CTSpan)];
    NSMutableData *buffer=[NSMutableData dataWithLength:text.length*sizeof(unichar)];
    unichar *units=buffer.mutableBytes;
    [text getCharacters:units range:NSMakeRange(0,text.length)];
    for (size_t i=0;i<count;i++) {
        NSRange range=NSMakeRange(spans[i].location,spans[i].length);
        BOOL escaped=NO;
        for (NSUInteger j=range.location;j<NSMaxRange(range);j++) {
            unichar c=units[j];
            if (c=='|' && !escaped) units[j]='\t';
            escaped=c=='\\' && !escaped;
        }
    }
    return [NSString stringWithCharacters:units length:text.length];
}

// A changed cell can resize all columns of its table. Reuse other tables
// only if the previous and current boundaries outside the edit still agree.
static BOOL CTTablesMatchOutside(NSData *before, NSData *after, NSRange edit, NSUInteger inserted) {
    if (!before.length && !after.length) return YES;
    if (before.length!=after.length || (!edit.length && !inserted)) return NO;
    const CTSpan *old=before.bytes, *next=after.bytes;
    NSUInteger left=edit.location, a=NSMaxRange(edit), b=left+inserted;
    for (NSUInteger i=0;i<before.length/sizeof(CTSpan);i++) {
        NSUInteger u=old[i].location, v=next[i].location;
        if (MIN(u,left)!=MIN(v,left) || MAX(u,a)-a!=MAX(v,b)-b) return NO;
        u+=old[i].length;
        v+=next[i].length;
        if (MIN(u,left)!=MIN(v,left) || MAX(u,a)-a!=MAX(v,b)-b) return NO;
    }
    return YES;
}
static NSArray *CTCells(NSString *line,NSString *delimiter) {
    NSMutableArray *cells=[[line componentsSeparatedByString:delimiter] mutableCopy];
    if (cells.count>1 && ![cells.firstObject length]) [cells removeObjectAtIndex:0];
    if (cells.count>1 && ![cells.lastObject length]) [cells removeLastObject];
    return cells;
}
- (void)styleTables:(NSTextStorage *)storage font:(NSFont *)font dirty:(NSRange)dirty {
    if (!_tables.length) return;
    const CTSpan *spans=_tables.bytes;
    NSUInteger count=_tables.length/sizeof(CTSpan);
    NSFont *bold=[NSFontManager.sharedFontManager convertFont:font toHaveTrait:NSBoldFontMask];
    NSParagraphStyle *base=[self tabParagraphStyle];
    NSDictionary *regularAttributes=@{NSFontAttributeName:font}, *headerAttributes=@{NSFontAttributeName:bold};
    for (NSUInteger i=CTFirstPossibleSpan(spans,count,dirty.location);i<count;i++) @autoreleasepool {
        CTSpan table=spans[i];
        if (table.location>=NSMaxRange(dirty)) break;
        if (table.location+table.length<=dirty.location) continue;
        NSUInteger sep=NSMaxRange([_source lineRangeForRange:NSMakeRange(table.style,0)]);
        NSString *rule=[_source substringWithRange:[_source lineRangeForRange:NSMakeRange(sep,0)]];
        NSCharacterSet *space=NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSArray *rules=CTCells([rule stringByTrimmingCharactersInSet:space],@"|");
        NSMutableArray *widths=[NSMutableArray array],*rows=[NSMutableArray array];
        for (NSUInteger j=0;j<rules.count;j++) [widths addObject:@48];
        for (NSUInteger p=table.location;p<table.location+table.length;) {
            NSUInteger end,body;
            [_displayed getLineStart:NULL end:&end contentsEnd:&body forRange:NSMakeRange(p,0)];
            NSRange range=NSMakeRange(p,body-p);
            NSString *line=[_displayed substringWithRange:range];
            NSArray *cells=CTCells(line,@"\t");
            NSMutableArray *sizes=[NSMutableArray array];
            for (NSUInteger j=0;j<MIN(cells.count,rules.count);j++) {
                CGFloat width=ceil([cells[j] sizeWithAttributes:rows.count ? regularAttributes : headerAttributes].width);
                [sizes addObject:@(width)];
                widths[j]=@(MAX([widths[j] doubleValue],width+24));
            }
            [rows addObject:@[[NSValue valueWithRange:range],sizes,@([line hasPrefix:@"\t"])]];
            if (end<=p) break;
            p=end;
        }
        for (NSArray *row in rows) {
            NSRange r=[row[0] rangeValue];
            if (!r.length) continue;
            NSMutableParagraphStyle *style=[base mutableCopy];
            NSMutableArray *stops=[NSMutableArray array];
            CGFloat left=6;
            for (NSUInteger j=0;j<[row[1] count];j++) {
                NSString *ruleCell=[rules[j] stringByTrimmingCharactersInSet:space];
                CGFloat fraction=[ruleCell hasSuffix:@":"] ? ([ruleCell hasPrefix:@":"] ? .5 : 1) : 0;
                CGFloat x=left+fraction*([widths[j] doubleValue]-[row[1][j] doubleValue]-24);
                if (!j && ![row[2] boolValue]) style.firstLineHeadIndent=x;
                else [stops addObject:[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:x options:@{}]];
                left+=[widths[j] doubleValue];
            }
            [stops addObject:[[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:left options:@{}]];
            style.tabStops=stops;
            style.paragraphSpacing=3;
            [storage addAttribute:NSParagraphStyleAttributeName value:style range:r];
            if (row==rows.firstObject) {
                [storage addAttribute:NSFontAttributeName value:bold range:r];
                [storage addAttribute:NSBackgroundColorAttributeName value:NSColor.quaternaryLabelColor range:r];
            }
        }
    }
}
static NSArray<NSValue *> *CTCellRanges(NSString *text, NSRange line, unichar delimiter) {
    NSMutableArray *cells=[NSMutableArray array];
    BOOL escaped=NO;
    NSUInteger start=line.location;
    for (NSUInteger i=start;i<=NSMaxRange(line);i++) {
        BOOL last=i==NSMaxRange(line);
        unichar c=last ? 0 : [text characterAtIndex:i];
        if (last || (c==delimiter && !escaped)) {
            NSRange r=NSMakeRange(start,i-start);
            BOOL edge=(start==line.location || last) && ![[[text substringWithRange:r]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] length];
            if (!edge || (!last && start!=line.location))
                [cells addObject:[NSValue valueWithRange:r]];
            start=i+1;
        }
        escaped=c=='\\' && !escaped;
    }
    return cells;
}
- (CTSpan)tableAt:(NSUInteger)pos {
    const CTSpan *spans=_tables.bytes;
    NSUInteger count=_tables.length/sizeof(CTSpan);
    for (NSUInteger i=CTFirstPossibleSpan(spans,count,pos);i<count;i++) {
        CTSpan s=spans[i];
        if (s.location>pos) break;
        if (pos>=s.location && (pos<s.location+s.length ||
            (pos && pos==_displayed.length && pos==s.location+s.length &&
             ![NSCharacterSet.newlineCharacterSet characterIsMember:[_displayed characterAtIndex:pos-1]]))) return s;
    }
    return (CTSpan){0};
}
- (NSArray *)tableCells:(CTSpan)table current:(NSUInteger)pos row:(NSUInteger *)row column:(NSUInteger *)column {
    NSMutableArray *all=[NSMutableArray array];
    NSUInteger number=0;
    for (NSUInteger p=table.location;p<table.location+table.length;) {
        NSUInteger end,body;
        [_displayed getLineStart:NULL end:&end contentsEnd:&body forRange:NSMakeRange(p,0)];
        NSArray *cells=CTCellRanges(_displayed,NSMakeRange(p,body-p),'\t');
        if (pos>=p && pos<=body && cells.count) {
            *row=number;
            *column=cells.count-1;
            for (NSUInteger c=0;c<cells.count;c++)
                if (pos<=NSMaxRange([cells[c] rangeValue])) { *column=c; break; }
        }
        [all addObject:cells];
        number++;
        if (end<=p) break;
        p=end;
    }
    return all;
}
- (BOOL)nextCell:(BOOL)back {
    if (!_tables || _textView.hasMarkedText || _textView.activeRanges.count!=1) return NO;
    NSUInteger pos=_textView.selectedRange.location,row=NSNotFound,col=0;
    CTSpan table=[self tableAt:pos];
    if (!table.length) return NO;
    NSArray *rows=[self tableCells:table current:pos row:&row column:&col];
    if (row==NSNotFound) return NO;
    if (back) {
        if (col) col--;
        else if (row) { row--; col=[rows[row] count]-1; }
        else return YES;
    } else if (++col>=[rows[row] count]) { row++; col=0; }
    if (row>=rows.count || col>=[rows[row] count]) return YES;
    NSRange r=[rows[row][col] rangeValue];
    while (r.length && [_displayed characterAtIndex:r.location]==' ') { r.location++; r.length--; }
    while (r.length && [_displayed characterAtIndex:NSMaxRange(r)-1]==' ') r.length--;
    _textView.selectedRange=r;
    [_textView scrollRangeToVisible:r];
    return YES;
}
- (void)editTable:(NSMenuItem *)item {
    if (!_textView.isEditable || _textView.hasMarkedText) return;
    NSUInteger pos=[item.representedObject unsignedIntegerValue],row=NSNotFound,col=0;
    CTSpan table=[self tableAt:pos];
    if (!table.length) return;
    NSArray *rows=[self tableCells:table current:pos row:&row column:&col];
    if (row==NSNotFound) return;
    NSUInteger columns=[rows[0] count];
    if (!columns || (item.tag==1 && !row) || (item.tag==3 && columns==1)) { NSBeep(); return; }
    NSUInteger start=table.style,p=start;
    NSMutableArray *lines=[NSMutableArray array], *endings=[NSMutableArray array];
    for (NSUInteger j=0;j<=rows.count && p<_source.length;j++) {
        NSUInteger end,body;
        [_source getLineStart:NULL end:&end contentsEnd:&body forRange:NSMakeRange(p,0)];
        [lines addObject:[_source substringWithRange:NSMakeRange(p,body-p)]];
        [endings addObject:[_source substringWithRange:NSMakeRange(body,end-body)]];
        p=end;
    }
    if (lines.count!=rows.count+1) return;
    if (item.tag==0) {
        NSMutableString *blank=[NSMutableString stringWithString:@"|"];
        for (NSUInteger i=0;i<columns;i++) [blank appendString:@"   |"];
        [lines insertObject:blank atIndex:row+2];
        NSString *previous=endings[row+1];
        if (!previous.length) endings[row+1]=endings.firstObject;
        [endings insertObject:previous atIndex:row+2];
    } else if (item.tag==1) {
        [lines removeObjectAtIndex:row+1];
        if (![endings[row+1] length]) endings[row]=@"";
        [endings removeObjectAtIndex:row+1];
    } else {
        for (NSUInteger j=0;j<lines.count;j++) {
            NSString *line=lines[j];
            NSArray *cells=CTCellRanges(line,NSMakeRange(0,line.length),'|');
            if (cells.count!=columns || col>=columns) { NSBeep(); return; }
            NSRange cell=[cells[col] rangeValue];
            if (item.tag==2)
                lines[j]=[line stringByReplacingCharactersInRange:NSMakeRange(NSMaxRange(cell),0) withString:j==1 ? @"| --- " : @"|   "];
            else {
                if (col+1<columns) cell.length++;
                else { cell.location--; cell.length++; }
                lines[j]=[line stringByReplacingCharactersInRange:cell withString:@""];
            }
        }
    }
    NSMutableString *replacement=[NSMutableString stringWithCapacity:p-start];
    for (NSUInteger i=0;i<lines.count;i++) {
        [replacement appendString:lines[i]];
        [replacement appendString:endings[i]];
    }
    NSString *old=_source;
    NSRange selection=_textView.selectedRange,range=NSMakeRange(start,p-start);
    [self setSourceString:[old stringByReplacingCharactersInRange:range withString:replacement]];
    [self renderAtSelection:NSMakeRange(pos,0)];
    [self recordChangeFrom:old range:range replacement:replacement oldSelection:selection];
}
