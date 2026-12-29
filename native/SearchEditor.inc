// Keep the parked editor's projection state while building a temporary model.
- (CTDocument *)copySearchMarkdownDocument {
    NSData *utf8=[_source dataUsingEncoding:NSUTF8StringEncoding];
    if (!utf8) return NULL;
    CTDocument *doc=ct_document_new(utf8.bytes,utf8.length);
    if (!doc) return NULL;
    CTDocument *current=_document;
    _document=doc;
    [self syncFolds];
    _document=current;
    NSNumber *focus=[self markupAnchor];
    if (focus) ct_focus(doc,focus.unsignedIntegerValue);
    return doc;
}

- (NSString *)searchProjection:(CTDocument *)doc source:(NSString *)source {
    CTDocument *current=_document;
    NSData *tables=_tables;
    _document=doc;
    NSString *text=[self tableProjection:ProjectionString(doc,source)];
    _document=current;
    _tables=tables;
    return text;
}

- (NSString *)searchText {
    NSString *source=self.sourceText;
    if (_textView) return _textView.hasMarkedText ? [_textView.string copy] : _displayed;
    if (!_markdownMode) return source;
    CTDocument *doc=[self copySearchMarkdownDocument];
    if (!doc) return source;
    NSString *text=[self searchProjection:doc source:source];
    ct_document_free(doc);
    return text;
}

// The original projection maps simple edits directly to source. For edits
// crossing Markdown delimiters, use the normal Rust edit on a temporary model.
// An earlier range must still describe the original text after a later edit.
- (BOOL)mapSearchRanges:(NSArray<NSValue *> **)ranges replacements:(NSArray<NSString *> **)values
                    text:(NSString *)text deadline:(uint64_t)deadline {
    CTDocument *doc=[self copySearchMarkdownDocument];
    if (!doc) return NO;
    NSString *projected=[self searchProjection:doc source:_source];
    BOOL valid=SameText(projected,text);
    if (!valid) { ct_document_free(doc); return NO; }
    size_t count=ct_visible_ranges(doc,NULL,0);
    NSMutableData *segments=[NSMutableData dataWithLength:count*2*sizeof(size_t)];
    size_t *pairs=segments.mutableBytes;
    ct_visible_ranges(doc,pairs,count);
    NSMutableArray *mapped=[NSMutableArray arrayWithCapacity:(*ranges).count];
    NSUInteger offset=0, segment=0;
    for (NSUInteger i=0;i<(*ranges).count;i++) {
        NSRange range=(*ranges)[i].rangeValue;
        while (segment<count && range.location>=offset+pairs[2*segment+1]) {
            offset+=pairs[2*segment+1];
            segment++;
        }
        // Insertions at an edge and deleting a complete inline run use the
        // regular edit semantics to decide which delimiters to keep.
        if (segment==count || NSMaxRange(range)>offset+pairs[2*segment+1] ||
            (!range.length && range.location==offset) ||
            (!(*values)[i].length && range.length==pairs[2*segment+1])) break;
        NSRange source=NSMakeRange(pairs[2*segment]+range.location-offset,range.length);
        [mapped addObject:[NSValue valueWithRange:source]];
    }
    if (mapped.count==(*ranges).count) {
        *ranges=mapped;
        ct_document_free(doc);
        return YES;
    }
    [mapped removeAllObjects];
    NSMutableArray<NSString *> *replacementStrings=[NSMutableArray arrayWithCapacity:(*ranges).count];
    NSString *source=_source;
    NSUInteger boundary=source.length;
    for (NSUInteger i=(*ranges).count;valid && i>0;i--) {
        @autoreleasepool {
            NSRange range=(*ranges)[i-1].rangeValue;
            if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW)>=deadline ||
                NSMaxRange(range)>projected.length ||
                [projected compare:[text substringToIndex:NSMaxRange(range)] options:NSLiteralSearch
                    range:NSMakeRange(0,NSMaxRange(range))]!=NSOrderedSame) {
                valid=NO;
                continue;
            }
            NSData *utf8=[(*values)[i-1] dataUsingEncoding:NSUTF8StringEncoding];
            size_t cursor=range.location, location, removed, inserted;
            if (!utf8 || !ct_document_edit(doc,true,range.location,range.length,utf8.bytes,utf8.length,&cursor) ||
                !ct_last_edit(doc,&location,&removed,&inserted) || location>boundary || removed>boundary-location) {
                valid=NO;
                continue;
            }
            source=SourceString(doc);
            if (location>source.length || inserted>source.length-location) {
                valid=NO;
                continue;
            }
            [mapped addObject:[NSValue valueWithRange:NSMakeRange(location,removed)]];
            [replacementStrings addObject:[source substringWithRange:NSMakeRange(location,inserted)]];
            boundary=location;
            if (i>1) projected=[self searchProjection:doc source:source];
        }
    }
    ct_document_free(doc);
    if (!valid) return NO;
    *ranges=mapped.reverseObjectEnumerator.allObjects;
    *values=replacementStrings.reverseObjectEnumerator.allObjects;
    return YES;
}

typedef struct {
    NSRange range;
    NSUInteger inserted;
    NSInteger shift;
} CTSearchPositionEdit;

static const CTSearchPositionEdit *CTSearchEditAt(const CTSearchPositionEdit *edits, NSUInteger count,
                                                   NSUInteger position, BOOL includeStart) {
    NSUInteger lo=0, hi=count;
    while (lo<hi) {
        NSUInteger mid=lo+(hi-lo)/2;
        NSUInteger start=edits[mid].range.location;
        if (start<position || (includeStart && start==position)) lo=mid+1; else hi=mid;
    }
    return lo ? &edits[lo-1] : NULL;
}

static NSUInteger CTSearchMapPosition(const CTSearchPositionEdit *edit, NSUInteger position, BOOL right) {
    if (!edit) return position;
    NSRange range=edit->range;
    if (position>NSMaxRange(range))
        return position+edit->shift+(NSInteger)edit->inserted-(NSInteger)range.length;
    return range.location+edit->shift+(right || position==NSMaxRange(range) ? edit->inserted : 0);
}

static NSData *CTSearchPositions(NSString *source, NSArray<NSValue *> *ranges, NSArray<NSString *> *values,
                                 BOOL keepEqualWidthStyles) {
    NSMutableData *data=[NSMutableData dataWithCapacity:ranges.count*sizeof(CTSearchPositionEdit)];
    NSInteger shift=0;
    for (NSUInteger i=0;i<ranges.count;i++) {
        NSRange range=ranges[i].rangeValue;
        NSString *value=values[i];
        if (keepEqualWidthStyles && range.length==value.length) {
            NSCharacterSet *lineEnd=NSCharacterSet.newlineCharacterSet;
            BOOL sameBreaks=YES;
            for (NSUInteger j=0;j<value.length;j++) {
                unichar a=[source characterAtIndex:range.location+j], b=[value characterAtIndex:j];
                if (a!=b && ([lineEnd characterIsMember:a] || [lineEnd characterIsMember:b])) {
                    sameBreaks=NO; break;
                }
            }
            if (sameBreaks) continue;
        }
        CTSearchPositionEdit edit={range,value.length,shift};
        [data appendBytes:&edit length:sizeof(edit)];
        shift+=(NSInteger)value.length-(NSInteger)range.length;
    }
    return data;
}

static NSRange CTSearchMapSelection(NSRange range, const CTSearchPositionEdit *edits, NSUInteger count) {
    NSUInteger end=NSMaxRange(range);
    const CTSearchPositionEdit *first=CTSearchEditAt(edits,count,range.location,YES);
    const CTSearchPositionEdit *last=CTSearchEditAt(edits,count,end,range.length==0);
    NSUInteger left=CTSearchMapPosition(first,range.location,!range.length);
    NSUInteger right=CTSearchMapPosition(last,end,YES);
    return NSMakeRange(left,MAX(left,right)-left);
}

// Plain, unstyled text needs neither per-hit objects nor a full projection.
// Track selection endpoints while advancing monotonically through the matches.
- (NSDictionary *)prepareLiteralReplacement:(NSString *)literal with:(NSString *)value
    inText:(NSString *)text range:(NSRange)range count:(NSUInteger)count {
    if (_markdownMode || self.scripts.count || _alignments.count || self.foldedHeadings.count ||
        (_textView && (!_textView.editable || _textView.hasMarkedText)) || !literal.length ||
        !SameText(self.sourceText,text)) return nil;
    if (SameText(literal,value)) return @{};
    NSArray *selections=_textView ? _textView.activeRanges : _savedSelectedRanges;
    if (!selections.count) selections=@[[NSValue valueWithRange:[self editorSelection]]];
    NSMutableArray *mapped=[NSMutableArray arrayWithCapacity:selections.count];
    NSUInteger cursor=range.location, end=NSMaxRange(range);
    NSInteger delta=(NSInteger)value.length-(NSInteger)literal.length, shift=0;
    NSRange hit=NSMakeRange(NSNotFound,0);
    for (NSValue *selection in selections) {
        NSRange r=selection.rangeValue;
        NSUInteger positions[]={r.location,NSMaxRange(r)};
        for (int i=0;i<2;i++) {
            NSUInteger p=positions[i];
            if (p>=end) { positions[i]=p+delta*(NSInteger)count; continue; }
            if (p<range.location) continue;
            while (cursor<end && cursor<=p) {
                if (hit.location==NSNotFound)
                    hit=[text rangeOfString:literal options:NSLiteralSearch range:NSMakeRange(cursor,end-cursor)];
                if (hit.location==NSNotFound) { cursor=end; break; }
                if (NSMaxRange(hit)>p) break;
                cursor=NSMaxRange(hit);
                hit=NSMakeRange(NSNotFound,0);
                shift+=delta;
            }
            if (hit.location<p || (hit.location==p && !r.length))
                positions[i]=hit.location+shift+(i || !r.length ? value.length : 0);
            else positions[i]=p+shift;
        }
        [mapped addObject:[NSValue valueWithRange:NSMakeRange(positions[0],positions[1]-positions[0])]];
    }
    NSMutableString *next=[text mutableCopy];
    if ([next replaceOccurrencesOfString:literal withString:value options:NSLiteralSearch range:range]!=count) return nil;
    return @{@"source":[next copy],@"selections":mapped,@"scripts":@{},@"alignments":@{},@"folds":@[]};
}

- (NSDictionary *)prepareSearchReplacementInText:(NSString *)text
        ranges:(NSArray<NSValue *> *)ranges replacements:(NSArray<NSString *> *)replacements
        deadline:(uint64_t)deadline {
    if (_textView && (!_textView.editable || _textView.hasMarkedText)) return nil;
    if (ranges.count!=replacements.count || !SameText(self.searchText,text)) return nil;
    NSUInteger consumed=0;
    for (NSValue *value in ranges) {
        NSRange range=value.rangeValue;
        if (range.location<consumed || range.location>text.length || range.length>text.length-range.location) return nil;
        consumed=NSMaxRange(range);
    }
    NSArray *sourceRanges=ranges,*sourceValues=replacements;
    if (_markdownMode && ![self mapSearchRanges:&sourceRanges replacements:&sourceValues text:text deadline:deadline]) return nil;
    NSMutableString *next=[NSMutableString stringWithCapacity:_source.length];
    consumed=0;
    for (NSUInteger i=0;i<sourceRanges.count;i++) {
        NSRange range=[sourceRanges[i] rangeValue];
        if (range.location<consumed || range.location>_source.length || range.length>_source.length-range.location) return nil;
        @autoreleasepool {
            [next appendString:[_source substringWithRange:NSMakeRange(consumed,range.location-consumed)]];
            [next appendString:sourceValues[i]];
        }
        consumed=NSMaxRange(range);
    }
    [next appendString:[_source substringFromIndex:consumed]];
    NSDictionary *scripts=self.scripts ?: @{}, *alignments=_alignments ?: @{};
    if (scripts.count || alignments.count) {
        NSData *positions=CTSearchPositions(_source,sourceRanges,sourceValues,YES);
        const CTSearchPositionEdit *edits=positions.bytes;
        NSUInteger count=positions.length/sizeof(*edits);
        NSMutableDictionary *nextScripts=[NSMutableDictionary dictionaryWithCapacity:scripts.count];
        for (NSString *key in scripts) {
            if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW)>=deadline) return nil;
            NSRange range=NSRangeFromString(key);
            NSUInteger end=NSMaxRange(range);
            if (range.location>_source.length || range.length>_source.length-range.location) continue;
            const CTSearchPositionEdit *first=CTSearchEditAt(edits,count,range.location,YES);
            const CTSearchPositionEdit *last=CTSearchEditAt(edits,count,end,NO);
            NSUInteger left=CTSearchMapPosition(first,range.location,first && !first->range.length);
            // Text replacing a deleted run does not inherit that run. Use the
            // same open-end rule as a normal editor edit, including exact ends.
            NSUInteger right=last && end<=NSMaxRange(last->range)
                ? last->range.location+last->shift : CTSearchMapPosition(last,end,NO);
            if (right>left) nextScripts[NSStringFromRange(NSMakeRange(left,right-left))]=scripts[key];
        }
        NSMutableDictionary *nextAlignments=[NSMutableDictionary dictionaryWithCapacity:alignments.count];
        for (NSNumber *key in alignments) {
            if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW)>=deadline) return nil;
            NSUInteger pos=key.unsignedIntegerValue;
            const CTSearchPositionEdit *edit=CTSearchEditAt(edits,count,pos,NO);
            if (edit && pos<NSMaxRange(edit->range)) continue;
            NSUInteger mapped=CTSearchMapPosition(edit,pos,NO);
            if (mapped<=next.length && [next paragraphRangeForRange:NSMakeRange(mapped,0)].location==mapped)
                nextAlignments[@(mapped)]=alignments[key];
        }
        scripts=nextScripts;
        alignments=nextAlignments;
    }
    NSData *positions=CTSearchPositions(_source,sourceRanges,sourceValues,NO);
    const CTSearchPositionEdit *edits=positions.bytes;
    NSUInteger count=positions.length/sizeof(*edits);
    NSArray *selections=_textView ? _textView.activeRanges : _savedSelectedRanges;
    if (!selections.count) selections=@[[NSValue valueWithRange:[self editorSelection]]];
    CTDocument *oldModel=_markdownMode ? (_document ?: [self copySearchMarkdownDocument]) : NULL;
    NSMutableArray *mappedSelections=[NSMutableArray arrayWithCapacity:selections.count];
    for (NSValue *value in selections) {
        NSRange range=value.rangeValue;
        if (_markdownMode && !ct_document_map_selection(oldModel,true,false,&range.location,&range.length)) break;
        [mappedSelections addObject:[NSValue valueWithRange:CTSearchMapSelection(range,edits,count)]];
    }
    if (oldModel && oldModel!=_document) ct_document_free(oldModel);
    if (mappedSelections.count!=selections.count) return nil;
    NSArray *folds=CTRebaseFolds(self.foldedHeadings,_source,next,^NSUInteger(NSUInteger pos) {
        const CTSearchPositionEdit *edit=CTSearchEditAt(edits,count,pos,YES);
        if (edit && edit->range.location<pos && pos<NSMaxRange(edit->range)) return NSNotFound;
        return CTSearchMapPosition(edit,pos,NO);
    });
    return @{@"source":[next copy], @"folds":folds ?: @[],
             @"selections":mappedSelections, @"scripts":scripts, @"alignments":alignments};
}

- (void)applySearchReplacement:(NSDictionary *)prepared {
    NSString *old=_source, *next=prepared[@"source"];
    if (SameText(old,next)) return;
    NSRange oldSelection=[self editorSelection];
    NSDictionary *oldScripts=self.scripts, *oldAlignments=_alignments;
    NSData *snapshot=[self styleSnapshot];
    _source=next;
    if (self.foldedHeadings.count && ![self.foldedHeadings isEqual:prepared[@"folds"]]) {
        _priorFolds=self.foldedHeadings;
        self.foldedHeadings=prepared[@"folds"];
    }
    self.scripts=prepared[@"scripts"];
    _alignments=[prepared[@"alignments"] mutableCopy];
    _savedMarkupAnchor=nil;
    if (_document) { ct_document_free(_document); _document=NULL; }
    [self updateLineWrapping];
    NSArray<NSValue *> *mapped=prepared[@"selections"];
    if (_markdownMode) {
        if (_textView) [self ensureMarkdownDocument];
        CTDocument *model=_document ?: [self copySearchMarkdownDocument];
        NSMutableArray *projected=[NSMutableArray arrayWithCapacity:mapped.count];
        for (NSValue *value in mapped) {
            NSRange r=value.rangeValue;
            if (ct_document_map_selection(model,false,true,&r.location,&r.length))
                [projected addObject:[NSValue valueWithRange:r]];
        }
        if (model!=_document) ct_document_free(model);
        mapped=projected;
    }
    NSRange selection=mapped.count ? mapped.firstObject.rangeValue : NSMakeRange(0,0);
    if (_textView && !_markdownMode && !oldScripts.count && !oldAlignments.count) {
        NSString *patch;
        NSRange change=Difference(old,next,&patch);
        _displayed=next;
        NSRange dirty=[next paragraphRangeForRange:NSMakeRange(change.location,patch.length)];
        [self applyTextAttributesAtSelection:selection dirty:dirty replacing:change with:patch];
    } else if (snapshot) {
        [self renderMarkdownEdit:selection previous:snapshot changed:NSMakeRange(0,0) inserted:0 undo:YES];
    } else [self renderAtSelection:selection];
    if (mapped.count>1) {
        NSMutableArray *valid=[NSMutableArray array];
        NSUInteger limit=_textView ? _textView.string.length : (_markdownMode ? self.searchText.length : next.length);
        for (NSValue *value in mapped) {
            if (NSMaxRange(value.rangeValue)<=limit && ![valid containsObject:value]) [valid addObject:value];
        }
        if (valid.count>1) {
            if (_textView) [_textView installCarets:valid];
            else _savedSelectedRanges=valid;
        }
    }
    [_editorUndoManager beginUndoGrouping];
    @try {
        _priorScripts=oldScripts;
        _priorAlignments=oldAlignments;
        [self recordChangeFrom:old oldSelection:oldSelection];
    } @finally {
        [_editorUndoManager endUndoGrouping];
    }
}
