// A standalone window keeps examples out of the document lifecycle.
#include "Tour.inc"
@protocol CTTaskAction
- (BOOL)toggleTaskAt:(NSUInteger)pos;
@end
typedef NS_ENUM(NSInteger, CTWelcomePage) { CTIntro, CTMove, CTCopy, CTList, CTResume, CTFormatsPage, CTFinished };
@interface CTWelcome : NSWindowController <NSWindowDelegate>
@property(weak) CTApplicationDelegate *host;
@property CTWelcomePage page;
@property(strong) NSStackView *stack;
@property(strong) NSMutableArray<NSButton *> *formats;
@property(strong) NSSwitch *draftSwitch;
@property BOOL applying;
@property(strong) CTEditor *demo;
@property(strong) NSTextField *feedbackLabel;
@property(weak) NSTextField *sessionSample;
@property(strong) NSButton *keyButton;
@property(copy) NSString *goal,*hint,*reward;
@end
@implementation CTWelcome
- (instancetype)initWithOwner:(CTApplicationDelegate *)owner {
    CTTourWindow *w=[[CTTourWindow alloc] initWithContentRect:NSMakeRect(0,0,670,462)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    if ((self=[super initWithWindow:w])) {
        _host=owner;
        w.title=CTLocalized(@"Welcome to BetterTextEdit");
        w.tabbingMode=NSWindowTabbingModeDisallowed;
        w.restorable=NO;
        w.releasedWhenClosed=NO;
        w.delegate=self;
        __weak CTWelcome *weak=self;
        w.shortcut=^BOOL(NSEvent *event){ return [weak handleKey:event]; };
        [w center];
        [self render];
    }
    return self;
}
- (void)windowWillClose:(NSNotification *)note {
    self.host.welcome=nil;
}
- (void)cancelOperation:(id)sender { [self close]; }
- (NSButton *)button:(NSString *)title action:(SEL)action {
    NSButton *b=[NSButton buttonWithTitle:title target:self action:action];
    b.bezelStyle=NSBezelStyleRounded;
    return b;
}
- (NSTextField *)label:(NSString *)s size:(CGFloat)size {
    NSTextField *label=[NSTextField wrappingLabelWithString:s];
    label.font=[NSFont systemFontOfSize:size weight:size>=22?NSFontWeightSemibold:NSFontWeightRegular];
    label.textColor=size>=22?NSColor.labelColor:NSColor.secondaryLabelColor;
    label.alignment=NSTextAlignmentCenter;
    label.preferredMaxLayoutWidth=590;
    [label.widthAnchor constraintEqualToConstant:590].active=YES;
    [self.stack addArrangedSubview:label];
    return label;
}
- (void)back:(id)sender { if (self.applying) return; self.page--; [self render]; }
- (void)next:(id)sender { self.page++; [self render]; }
- (void)finish:(id)sender {
    if (self.applying && sender) { [self close]; return; }
    if (self.page!=CTFormatsPage || !CTMotion()) { [self close]; return; }
    self.page=CTFinished;
    [self render];
    __weak CTWelcome *weak=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,950*NSEC_PER_MSEC),dispatch_get_main_queue(),^{ [weak close]; });
}
- (void)resetExample:(id)sender { [self render]; }
- (BOOL)handleKey:(NSEvent *)e {
    NSUInteger mods=e.modifierFlags & (NSEventModifierFlagCommand|NSEventModifierFlagShift|NSEventModifierFlagControl|NSEventModifierFlagOption);
    if (self.demo.textView.hasMarkedText) return NO;
    if (self.page==CTFinished && !mods && e.keyCode==36) { [self close]; return YES; }
    if (!mods && e.keyCode==53) { [self close]; return YES; }
    if (!self.demo) return NO;
    if (mods==NSEventModifierFlagCommand && e.keyCode==36) { [self next:nil]; return YES; }
    if ((self.page==CTMove && mods==NSEventModifierFlagOption && e.keyCode==126) ||
        (self.page==CTCopy && mods==NSEventModifierFlagCommand && e.keyCode==2) ||
        (self.page==CTList && mods==(NSEventModifierFlagCommand|NSEventModifierFlagShift) && e.keyCode==46)) {
        [self tryExample:nil]; return YES;
    }
    return NO;
}
- (void)tryExample:(id)sender {
    NSTextView *text=self.demo.textView;
    [self.window makeFirstResponder:text];
    if (self.page==CTList) {
        if (sender && self.demo.markdownMode) {
            NSUInteger pos=[text.string rangeOfString:@"[ ]"].location;
            if (pos!=NSNotFound) [(id<CTTaskAction>)text toggleTaskAt:pos];
        } else [self.demo toggleMarkdown:nil];
    } else {
        NSMenuItem *item=[NSMenuItem new]; item.tag=-1;
        [NSApp sendAction:self.page==CTMove?@selector(moveLines:):@selector(duplicateLine:) to:text from:item];
    }
    CTAnimate(self.keyButton,@"transform.scale",@[@1,@.92,@1],.18);
    [self feedback];
}
- (void)feedback {
    if (!self.demo) return;
    NSString *text=self.demo.sourceText;
    BOOL success=[text isEqual:self.goal];
    if (self.page==CTMove && !success) {
        NSMutableArray *lines=[[self.goal componentsSeparatedByString:@"\n"] mutableCopy];
        [lines exchangeObjectAtIndex:2 withObjectAtIndex:3];
        success=[text isEqual:[lines componentsJoinedByString:@"\n"]];
    }
    if (self.page==CTList) {
        BOOL visual=self.demo.markdownMode;
        success=visual && [text.lowercaseString componentsSeparatedByString:@"[x]"].count>2;
        self.keyButton.title=visual?CTLocalized(@"Check off a task"):@"⌘  ⇧  M";
        [self.keyButton setAccessibilityLabel:visual?self.keyButton.title:[NSString stringWithFormat:@"%@ · %@",self.hint,self.keyButton.title]];
    }
    NSString *message=success?self.reward:self.hint;
    if (![self.feedbackLabel.stringValue isEqual:message]) {
        self.feedbackLabel.stringValue=message;
        self.feedbackLabel.textColor=success?NSColor.labelColor:NSColor.secondaryLabelColor;
        CTAnimate(self.feedbackLabel,@"opacity",@[@0,@1],.2);
        if (success) NSAccessibilityPostNotificationWithUserInfo(self.window,NSAccessibilityAnnouncementRequestedNotification,
            @{NSAccessibilityAnnouncementKey:message,NSAccessibilityPriorityKey:@(NSAccessibilityPriorityMedium)});
    }
}
- (void)practice {
    BOOL move=self.page==CTMove, list=self.page==CTList;
    NSString *title=move?CTLocalized(@"Coffee first"):list?CTLocalized(@"Weekend trip"):CTLocalized(@"Why type it twice?");
    [self label:[NSString stringWithFormat:@"%ld / 3     %@",(long)self.page,title] size:22];
    NSArray *lines=move?@[CTLocalized(@"Weekend plans"),@"",CTLocalized(@"Buy groceries"),CTLocalized(@"Clean the apartment"),CTLocalized(@"Get coffee")]:
        list?@[[@"# " stringByAppendingString:title],@"",[@"- [x] " stringByAppendingString:CTLocalized(@"Buy tickets")],
               [@"- [ ] " stringByAppendingString:CTLocalized(@"Pack a bag")],[@"- [ ] " stringByAppendingString:CTLocalized(@"Charge the phone")]]:
        @[CTLocalized(@"Shopping list"),@"",CTLocalized(@"Milk"),CTLocalized(@"Bread"),CTLocalized(@"Chocolate")];
    NSMutableArray *result=[lines mutableCopy];
    if (move) [result exchangeObjectAtIndex:3 withObjectAtIndex:4];
    else [result addObject:lines.lastObject];
    self.goal=[result componentsJoinedByString:@"\n"];
    self.hint=move?CTLocalized(@"Move coffee up without cutting and pasting."):list?CTLocalized(@"Turn plain text into a checklist."):CTLocalized(@"Duplicate the last line.");
    self.reward=[@"✓  " stringByAppendingString:move?CTLocalized(@"Now the weekend can start."):list?CTLocalized(@"Still plain text. Just easier."):CTLocalized(@"Never too much chocolate!")];
    self.feedbackLabel=[self label:self.hint size:15];
    NSString *source=[lines componentsJoinedByString:@"\n"];
    self.demo=[[CTEditor alloc] initWithSourceText:source];
    NSView *card=[NSView new];
    [card.widthAnchor constraintEqualToConstant:540].active=YES;
    [card.heightAnchor constraintEqualToConstant:185].active=YES;
    card.wantsLayer=YES; card.layer.cornerRadius=12; card.layer.masksToBounds=YES;
    [self.stack addArrangedSubview:card];
    NSView *editor=self.demo.view;
    editor.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    editor.frame=card.bounds;
    [card addSubview:editor];
    NSString *notice=CTLocalized(@"Practice only. Changes here aren’t saved.");
    [self label:notice size:13];
    [self.demo.textView setAccessibilityLabel:notice];
    self.demo.textView.selectedRange=NSMakeRange(list?title.length+3:source.length,0);
    self.keyButton=[self button:move?@"⌥  ↑":list?@"⌘  ⇧  M":@"⌘  D" action:@selector(tryExample:)];
    [self.keyButton setAccessibilityLabel:[NSString stringWithFormat:@"%@ · %@",self.hint,self.keyButton.title]];
    [self.stack addArrangedSubview:[NSStackView stackViewWithViews:@[self.keyButton,[self button:CTLocalized(@"Reset") action:@selector(resetExample:)]]]];
    __weak CTWelcome *weak=self;
    self.demo.changeHandler=^{ dispatch_async(dispatch_get_main_queue(),^{ [weak feedback]; }); };
}

- (void)previewTab:(NSSegmentedControl *)tabs {
    NSArray *examples=@[CTLocalized(@"Get coffee"),CTLocalized(@"Milk"),CTLocalized(@"Pack a bag")];
    self.sessionSample.stringValue=[examples[tabs.selectedSegment] stringByAppendingString:@" ▏"];
}
- (void)toggle:(NSSwitch *)sender {
    [self.host toggleGeneral:sender];
    self.draftSwitch.enabled=CTSessionEnabled();
}
- (void)option:(NSString *)title key:(NSString *)key indent:(CGFloat)indent {
    NSSwitch *control=[NSSwitch new];
    control.identifier=key;
    control.target=self; control.action=@selector(toggle:);
    control.state=[NSUserDefaults.standardUserDefaults boolForKey:key];
    [control setAccessibilityLabel:title];
    NSTextField *label=[NSTextField labelWithString:title];
    NSStackView *row=[NSStackView stackViewWithViews:@[[NSView new],label,[NSView new],control]];
    [row.arrangedSubviews.firstObject.widthAnchor constraintEqualToConstant:indent].active=YES;
    [row.widthAnchor constraintEqualToConstant:480].active=YES;
    if (indent) { self.draftSwitch=control; control.enabled=CTSessionEnabled(); }
    [self.stack addArrangedSubview:row];
}
- (void)apply:(id)sender {
    if (self.applying) return;
    self.applying=YES;
    for (NSButton *b in self.formats.copy)
        if (!b.enabled || !b.state) [self.formats removeObject:b];
    for (NSView *v in self.stack.arrangedSubviews) {
        if ([v isKindOfClass:NSButton.class]) [(NSButton *)v setTitle:CTLocalized(@"Cancel")];
        for (NSView *b in v.subviews) if ([b isKindOfClass:NSButton.class]) [(NSButton *)b setEnabled:NO];
    }
    [self applyNext];
}
- (void)applyNext {
    if (self.host.welcome!=self) return;
    while (self.formats.count) {
        NSButton *b=self.formats.firstObject;
        [self.formats removeObjectAtIndex:0];
        __weak CTWelcome *weak=self;
        [self.host changeFormat:b completion:^{ [weak applyNext]; }];
        return;
    }
    [self finish:nil];
}
- (void)render {
    self.demo.changeHandler=nil;
    self.feedbackLabel=nil;
    self.keyButton=nil;
    self.draftSwitch=nil;
    self.formats=nil;
    self.demo=nil;
    self.window.defaultButtonCell=nil;
    NSView *body=[[NSView alloc] initWithFrame:self.window.contentView.bounds];
    self.window.contentView=body;
    self.stack=[NSStackView stackViewWithViews:@[]];
    self.stack.orientation=NSUserInterfaceLayoutOrientationVertical;
    self.stack.alignment=NSLayoutAttributeCenterX;
    self.stack.spacing=(self.page>=CTMove && self.page<=CTList)?12:18;
    self.stack.translatesAutoresizingMaskIntoConstraints=NO;
    [body addSubview:self.stack];
    [NSLayoutConstraint activateConstraints:@[
        [self.stack.centerXAnchor constraintEqualToAnchor:body.centerXAnchor],
        [self.stack.centerYAnchor constraintEqualToAnchor:body.centerYAnchor]]];
    BOOL intro=self.page==CTIntro, last=self.page==CTFormatsPage;
    if (self.page==CTFinished) {
        NSView *spark=[NSView new];
        [spark.widthAnchor constraintEqualToConstant:465].active=YES;
        [spark.heightAnchor constraintEqualToConstant:210].active=YES;
        [self.stack addArrangedSubview:spark];
        [self label:CTLocalized(@"You're all set.") size:26];
        [self label:CTLocalized(@"What's on your mind?") size:17];
        [body layoutSubtreeIfNeeded];
        CTPlusBurst(spark);
        return;
    }
    if (intro) {
        NSString *theme=[[NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua]?@"Dark":@"Light";
        NSImageView *icon=[NSImageView imageViewWithImage:[NSImage imageNamed:theme] ?: NSApp.applicationIconImage];
        [icon.widthAnchor constraintEqualToConstant:108].active=YES;
        [icon.heightAnchor constraintEqualToConstant:108].active=YES;
        [icon setAccessibilityElement:NO];
        [self.stack addArrangedSubview:icon];
        CTAnimate(icon,@"transform.scale",@[@.84,@1.05,@1],.48);
        [self label:CTLocalized(@"Welcome to BetterTextEdit") size:26];
        [self label:CTLocalized(@"Feels familiar. Does more.") size:17];
    } else if (self.page<CTResume) {
        [self practice];
    } else if (self.page==CTResume) {
        [self label:CTLocalized(@"Pick up where you left off") size:25];
        [self label:CTLocalized(@"Reopen your tabs at launch. Drafts stay on this Mac until you discard them.") size:15];
        NSSegmentedControl *tabs=[NSSegmentedControl segmentedControlWithLabels:@[CTLocalized(@"Weekend plans"),CTLocalized(@"Shopping list"),CTLocalized(@"Weekend trip")] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(previewTab:)];
        tabs.selectedSegment=1;
        NSTextField *sample=[NSTextField labelWithString:@""];
        self.sessionSample=sample;
        [self previewTab:tabs];
        sample.font=[NSFont monospacedSystemFontOfSize:14 weight:NSFontWeightRegular];
        NSStackView *preview=[NSStackView stackViewWithViews:@[tabs,sample]];
        preview.orientation=NSUserInterfaceLayoutOrientationVertical;
        preview.alignment=NSLayoutAttributeCenterX;
        preview.edgeInsets=NSEdgeInsetsMake(10,14,12,14);
        preview.wantsLayer=YES;
        preview.layer.cornerRadius=10;
        preview.layer.backgroundColor=NSColor.textBackgroundColor.CGColor;
        [self.stack addArrangedSubview:preview];
        CTAnimate(preview,@"opacity",@[@1,@1,@.22,@1,@1],1.25);
        CTAnimate(preview,@"transform.scale",@[@1,@1,@.94,@1,@1],1.25);
        [self option:CTLocalized(@"Restore previous session") key:@"RestoreSession" indent:0];
        [self option:CTLocalized(@"Include unsaved documents") key:@"RestoreDrafts" indent:24];
    } else if (last) {
        [self label:CTLocalized(@"Default editor for selected formats") size:23];
        [self label:CTLocalized(@"Choose which files open in BetterTextEdit from Finder. You can change this later in Settings.") size:15];
        self.formats=[NSMutableArray array];
        for (NSString *ext in CTFormats()) {
            NSButton *box=[NSButton checkboxWithTitle:ext target:nil action:nil];
            [self.host refreshFormat:box];
            if (box.state) box.enabled=NO;
            else box.state=box.enabled && ![ext isEqual:@"html"];
            [box.widthAnchor constraintEqualToConstant:98].active=YES;
            [self.formats addObject:box];
            if (!(self.formats.count%4))
                [self.stack addArrangedSubview:[NSStackView stackViewWithViews:[self.formats subarrayWithRange:NSMakeRange(self.formats.count-4,4)]]];
        }
    }
    NSButton *primary=[self button:intro?CTLocalized(@"Take a quick tour"):last?CTLocalized(@"Use BetterTextEdit"):CTLocalized(@"Continue")
                          action:last?@selector(apply:):@selector(next:)];
    NSButton *skip=[self button:last?CTLocalized(@"Keep current apps"):CTLocalized(@"Start writing") action:@selector(finish:)];
    skip.keyEquivalent=@"\e";
    if (self.demo) {
        primary.title=[primary.title stringByAppendingString:@"  ⌘↩"];
        primary.keyEquivalent=@"\r";
        primary.keyEquivalentModifierMask=NSEventModifierFlagCommand;
    } else if (!last) primary.keyEquivalent=@"\r";
    NSStackView *buttons=[NSStackView stackViewWithViews:intro?@[primary]:@[[self button:CTLocalized(@"Back") action:@selector(back:)],primary]];
    [self.stack addArrangedSubview:buttons];
    [self.stack addArrangedSubview:skip];
    [body layoutSubtreeIfNeeded];
    if (self.demo) [self.window makeFirstResponder:self.demo.textView];
    CTAnimate(self.stack,@"opacity",@[@.35,@1],.2);
}
@end
