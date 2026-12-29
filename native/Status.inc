- (void)updateStatusBar {
    if (!_textView) return;
    BOOL show=[NSUserDefaults.standardUserDefaults boolForKey:@"StatusBar"];
    if (show && !_status) {
        _status=[[NSScrollView alloc] initWithFrame:NSMakeRect(0,0,self.view.bounds.size.width,27)];
        _status.autoresizingMask=NSViewWidthSizable|NSViewMaxYMargin;
        _status.drawsBackground=YES;
        _status.backgroundColor=NSColor.windowBackgroundColor;
        _status.documentView=[[NSView alloc] initWithFrame:_status.bounds];
        [self.view addSubview:_status];
    } else if (!show) {
        [self cancelStatus];
        [_status removeFromSuperview];
        _status=nil;
    }
    NSRect frame=self.view.bounds;
    frame.origin.y=show ? 27 : 0;
    frame.size.height-=frame.origin.y;
    _scrollView.frame=frame;
    [self scheduleStatus];
}
- (void)cancelStatus {
    ++_statusTicket;
    [_statusJob cancel];
    _statusJob=nil;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshStatus) object:nil];
}
- (void)scheduleStatus {
    if (!_status) return;
    [self cancelStatus];
    [self performSelector:@selector(refreshStatus) withObject:nil afterDelay:0.09];
}
- (void)refreshStatus {
    if (!_status || !_textView) return;
    NSString *text=[_displayed copy] ?: [_textView.string copy];
    NSMutableArray *parts=[NSMutableArray array];
    for (NSValue *value in _textView.activeRanges) {
        NSRange r=value.rangeValue;
        if (r.length && NSMaxRange(r)<=text.length) [parts addObject:[text substringWithRange:r]];
    }
    NSString *sample=parts.count ? [parts componentsJoinedByString:@"\n"] : text;
    NSUInteger pos=MIN(_textView.selectedRange.location,text.length);
    NSUInteger ticket=++_statusTicket;
    NSArray *cached=sample==_statusText ? _statusCounts : nil;
    __weak CTEditor *weak=self;
    NSBlockOperation *job=[NSBlockOperation new];
    _statusJob=job;
    __weak NSBlockOperation *weakJob=job;
    [job addExecutionBlock:^{
        NSOperation *operation=weakJob;
        NSUInteger start=[text lineRangeForRange:NSMakeRange(pos,0)].location;
        NSUInteger line=1+CTBreaksInRange(text,0,start);
        if (operation.cancelled) return;
        __block NSUInteger column=1;
        [text enumerateSubstringsInRange:NSMakeRange(start,pos-start)
            options:NSStringEnumerationByComposedCharacterSequences|NSStringEnumerationSubstringNotRequired
            usingBlock:^(NSString *s, NSRange r, NSRange enclosing,BOOL *stop){
                if ((++column & 1023)==0 && operation.cancelled) *stop=YES;
            }];
        if (operation.cancelled) return;
        NSArray *counts=cached ?: CTCountsWhileActive(sample,operation);
        if (!counts || operation.cancelled) return;
        dispatch_async(dispatch_get_main_queue(),^{
            CTEditor *editor=weak;
            if (editor && editor->_status && ticket==editor->_statusTicket) {
                editor->_statusJob=nil;
                if (sample==text) { editor->_statusText=text; editor->_statusCounts=counts; }
                [editor displayStatus:@[@(line),@(column),counts[0],counts[1]]];
            }
        });
    }];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{ [job start]; });
}
- (void)displayStatus:(NSArray *)values {
    id<CTStatusDocument> doc=_textView.window.windowController.document;
    _statusValues=values;
    _statusWidth=NSWidth(_status.bounds);
    values=[values arrayByAddingObjectsFromArray:@[[doc statusEncoding] ?: @"UTF-8",[NSString stringWithFormat:@"%.0f%%",100*_fontSize/CTDefaultFontSize],_markdownMode ? @"MD" : @"TXT"]];
    NSArray *labels=@[CTLocalized(@"Ln"),CTLocalized(@"Col"),CTLocalized(@"Words"),CTLocalized(@"Characters")];
    NSArray *actions=@[CTLocalized(@"Go to Line"),CTLocalized(@"Go to Column"),CTLocalized(@"Word Count"),
        CTLocalized(@"Statistics"),CTLocalized(@"Encoding"),CTLocalized(@"Zoom"),CTLocalized(@"Format")];
    NSView *row=_status.documentView;
    CGFloat x=5;
    for (NSUInteger i=0;i<values.count;i++) {
        NSButton *button=i<row.subviews.count ? (id)row.subviews[i] : nil;
        if (!button) {
            button=[NSButton buttonWithTitle:@"" target:self action:@selector(statusAction:)];
            button.tag=i;
            button.bordered=NO;
            button.font=[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
            [row addSubview:button];
        }
        button.title=i>=labels.count ? values[i] : [NSString stringWithFormat:@"%@ %@",labels[i],values[i]];
        button.toolTip=actions[i];
        button.accessibilityLabel=[NSString stringWithFormat:@"%@ · %@",actions[i],button.title];
        CGFloat width=ceil(button.intrinsicContentSize.width)+12;
        button.frame=NSMakeRect(x,2,width,23);
        x+=width;
    }
    if (x+5>_statusWidth) {
        x=3;
        for (NSButton *button in row.subviews) {
            NSInteger i=button.tag;
            if (i==2 || i==3)
                button.title=[NSString stringWithFormat:@"%@ %@",CTLocalized(i==2?@"Wds.":@"Chars."),values[i]];
            CGFloat width=ceil(button.intrinsicContentSize.width)+6;
            button.frame=NSMakeRect(x,2,width,23);
            x+=width;
        }
    }
    row.frame=NSMakeRect(0,0,x+3,27);
}
- (void)selectZoom:(NSMenuItem *)item {
    _fontSize=CTDefaultFontSize*item.tag/100.0;
    [self refreshAppearance];
    [self scheduleStatus];
}
- (void)statusAction:(NSButton *)button {
    if (!button.tag) [_textView goToLine:nil];
    else if (button.tag==1) [_textView goToColumn:nil];
    else if (button.tag==3) [NSApp sendAction:@selector(showStatistics:) to:_textView.window.windowController.document from:button];
    else if (button.tag==6) [NSApp sendAction:@selector(toggleDocumentFormat:) to:_textView.window from:button];
    else if (button.tag<4) CTShowWordCount(_textView);
    else {
        NSMenu *menu=[NSMenu new];
        if (button.tag==4) {
            for (NSNumber *e in @[@(NSUTF8StringEncoding),@(NSWindowsCP1251StringEncoding),@(CTMacCyrillic()),@(NSUTF16StringEncoding)]) {
                NSMenuItem *i=[menu addItemWithTitle:[NSString localizedNameOfStringEncoding:e.unsignedIntegerValue] action:@selector(selectEncoding:) keyEquivalent:@""];
                i.tag=e.integerValue;
                i.target=_textView.window.windowController.document;
            }
        } else {
            for (NSInteger n=45;n<=150;n+=5) {
                NSString *title=n==45 ? CTLocalized(@"Actual Size") : [NSString stringWithFormat:@"%ld%%",n];
                NSMenuItem *i=[menu addItemWithTitle:title action:@selector(selectZoom:) keyEquivalent:@""];
                i.target=self;
                i.tag=n==45 ? 100 : n;
                if (n==45) [menu addItem:NSMenuItem.separatorItem];
                else if (fabs(100*_fontSize/CTDefaultFontSize-n)<.01) i.state=NSControlStateValueOn;
            }
        }
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,button.bounds.size.height) inView:button];
    }
}
