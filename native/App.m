#import "Localization.h"
#import <AppKit/AppKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <sys/xattr.h>
#import <CommonCrypto/CommonDigest.h>
#import "Editor.h"
#import "Metadata.h"

static NSString *const CTDefaultMetadataKey = @"DefaultDocumentMetadata";
static NSDictionary *CTDefaultMetadata(NSUserDefaults *defaults) {
    NSDictionary *values = [defaults dictionaryForKey:CTDefaultMetadataKey];
    for (id key in values) {
        if (![key isKindOfClass:NSString.class] || ![values[key] isKindOfClass:NSString.class]) return @{};
    }
    return values ?: @{};
}
static NSString *const CTMarkdownType = @"Markdown";
static NSString *const CTTabIdentifier = @"local.cooltextedit.documents";
static NSWindowFrameAutosaveName const CTEditorFrameName = @"CoolTextEditEditor";
static NSUInteger CTTabSelectionGeneration;

@interface CTTextDocument : NSDocument
@property(nonatomic, strong) CTEditor *editor;
- (NSData *)headerForText:(NSString *)text;
@property(nonatomic, copy) NSString *draftName;
@property(nonatomic, copy) NSString *automaticName;
@property(nonatomic, copy) NSString *originalName;
@property(nonatomic, copy) NSDictionary *metadata;
@property(nonatomic, copy) NSDictionary *initialMetadata;
- (void)showAsTabBelow:(NSWindow *)front;
- (IBAction)showMetadata:(id)sender;
- (IBAction)showWordCount:(id)sender;
- (IBAction)reopenWithEncoding:(NSMenuItem *)sender;
- (void)confirmCloseForWindowController:(NSWindowController *)controller quitting:(BOOL)quitting
    delegate:(id)delegate selector:(SEL)selector contextInfo:(void *)context;
@end

@interface CTDocumentWindow : NSWindow <NSTextFieldDelegate>
@property(nonatomic) BOOL pinned;
@property(nonatomic, strong) NSTextField *nameField;
@property(nonatomic, weak) NSTextField *hiddenTitle;
@property(nonatomic) NSTimeInterval lastTabClick;
@property(nonatomic) NSPoint lastTabPoint;
- (void)rememberFrame:(NSNotification *)notification;
- (void)prepareEditorForSelection;
- (void)restoreEditorIfSelected;
- (void)editorOcclusionChanged:(NSNotification *)notification;
@end

@interface CTApplicationDelegate : NSObject <NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate>
@property(nonatomic, copy) NSArray<NSString *> *launchPaths;
- (IBAction)quit:(id)sender;
@property(nonatomic, strong) NSWindow *settingsWindow;
@property(nonatomic, weak) NSMenu *otherEncodings;
@property(nonatomic, strong) NSSegmentedControl *themeControl, *widthControl;
@property(nonatomic, strong) NSSwitch *wrapControl;
@property(nonatomic, strong) NSPopUpButton *languageControl;
@property(nonatomic, strong) NSTextField *metadataSummary;
- (IBAction)showSettings:(id)sender;
- (IBAction)newMarkdownDocument:(id)sender;
- (IBAction)newWindowForTab:(id)sender;
- (IBAction)setTheme:(id)sender;
- (IBAction)setTabWidth:(id)sender;
- (IBAction)toggleLineWrapping:(id)sender;
- (IBAction)showHelp:(id)sender;
@end

static NSURL *CTCloudDriveURL(void) {
    NSURL *url = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:
        @"Library/Mobile Documents/com~apple~CloudDocs"] isDirectory:YES];
    BOOL directory = NO;
    if ([[NSFileManager defaultManager] fileExistsAtPath:url.path isDirectory:&directory] && directory) {
        return url;
    }
    return nil;
}

static BOOL CTMarkdownName(NSString *type, NSURL *url) {
    NSString *extension = url.pathExtension.lowercaseString;
    return [type isEqualToString:CTMarkdownType] || [type isEqualToString:@"net.daringfireball.markdown"] ||
        [@[@"md", @"markdown", @"mdown", @"mkd"] containsObject:extension ?: @""];
}

static BOOL CTTextExtension(NSString *extension) {
    if (!extension.length || [extension rangeOfCharacterFromSet:
        NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound) return NO;
    static NSSet<NSString *> *common;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        common = [NSSet setWithArray:@[@"txt", @"text", @"md", @"markdown", @"mdown", @"mkd",
            @"json", @"jsonl", @"yaml", @"yml", @"toml", @"ini", @"cfg", @"conf", @"log",
            @"html", @"htm", @"xml", @"csv", @"tsv", @"sql", @"env", @"rst"]];
    });
    return [common containsObject:extension.lowercaseString] ||
        [[UTType typeWithFilenameExtension:extension] conformsToType:UTTypeText];
}

static BOOL CTSavedDocument(NSDocument *document) {
    return document.fileURL && !document.isDraft;
}

@implementation CTDocumentWindow
- (NSUInteger)styleNameExtension {
    NSTextView *editor = (NSTextView *)self.nameField.currentEditor;
    NSString *name = editor.string;
    NSString *extension = name.pathExtension;
    NSLayoutManager *layout = editor.layoutManager;
    [layout removeTemporaryAttribute:NSForegroundColorAttributeName forCharacterRange:NSMakeRange(0, name.length)];
    if (!extension.length || (!CTSavedDocument(self.windowController.document) &&
        !CTTextExtension(extension))) return name.length;
    NSUInteger start = name.length - extension.length - 1;
    NSColor *color = [self.nameField.textColor colorWithAlphaComponent:0.6];
    [layout addTemporaryAttribute:NSForegroundColorAttributeName value:color
        forCharacterRange:NSMakeRange(start, name.length - start)];
    return start;
}
- (void)controlTextDidChange:(NSNotification *)notification {
    [self styleNameExtension];
}
- (void)beginRenamingInView:(NSView *)view {
    if (self.nameField || self.attachedSheet || view.window != self) return;
    NSDocument *document = self.windowController.document;
    NSRect frame = NSInsetRect(view.bounds, 16, 0);
    if (frame.size.width < 60) frame = view.bounds;
    frame.origin.y = floor(NSMidY(frame) - 8);
    frame.size.height = 16;
    NSTextField *field = [[NSTextField alloc] initWithFrame:frame];
    field.bordered = NO;
    field.bezeled = NO;
    field.drawsBackground = NO;
    field.focusRingType = NSFocusRingTypeNone;
    field.autoresizingMask = NSViewWidthSizable;
    field.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    field.alignment = NSTextAlignmentCenter;
    field.usesSingleLineMode = YES;
    field.stringValue = CTSavedDocument(document) ? document.fileURL.lastPathComponent : document.displayName;
    field.delegate = self;
    self.nameField = field;
    if ([view isKindOfClass:NSTextField.class]) {
        self.hiddenTitle = (NSTextField *)view;
        field.frame = view.frame;
        field.font = self.hiddenTitle.font;
        field.alignment = self.hiddenTitle.alignment;
        [view.superview addSubview:field];
        view.alphaValue = 0;
    } else {
        self.tab.attributedTitle = [[NSAttributedString alloc] initWithString:self.tab.title
            attributes:@{NSForegroundColorAttributeName:NSColor.clearColor}];
        [view addSubview:field];
    }
    [field selectText:self];
    NSTextView *editor = (NSTextView *)field.currentEditor;
    editor.selectedRange = NSMakeRange(0, [self styleNameExtension]);
}
- (void)removeNameField {
    NSTextView *editor = (NSTextView *)self.nameField.currentEditor;
    [editor.layoutManager removeTemporaryAttribute:NSForegroundColorAttributeName
        forCharacterRange:NSMakeRange(0, editor.string.length)];
    self.hiddenTitle.alphaValue = 1;
    self.hiddenTitle = nil;
    self.tab.attributedTitle = nil;
    self.nameField.delegate = nil;
    [self.nameField removeFromSuperview];
    self.nameField = nil;
}
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)action {
    if (action != @selector(cancelOperation:)) return NO;
    [self removeNameField];
    [self makeFirstResponder:((CTEditor *)self.contentViewController).textView];
    return YES;
}
- (void)controlTextDidEndEditing:(NSNotification *)notification {
    NSString *name = [self.nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self removeNameField];
    if ([notification.userInfo[@"NSTextMovement"] integerValue] == NSReturnTextMovement)
        [self makeFirstResponder:((CTEditor *)self.contentViewController).textView];
    if (!name.length) return;
    if ([name containsString:@"/"] || [name containsString:@":"] ||
        [name isEqual:@"."] || [name isEqual:@".."]) {
        NSBeep();
        return;
    }
    CTTextDocument *document = self.windowController.document;
    NSURL *source = document.fileURL;
    if (!source || document.isDraft) {
        document.automaticName = nil;
        document.draftName = name;
        document.displayName = name;
        if (CTTextExtension(name.pathExtension)) {
            BOOL markdown = CTMarkdownName(nil, [NSURL fileURLWithPath:name]);
            document.fileType = markdown ? CTMarkdownType : @"public.plain-text";
        }
        [self.windowController synchronizeWindowTitleWithDocumentName];
        return;
    }
    if ([name isEqual:source.lastPathComponent]) return;
    NSURL *target = [source.URLByDeletingLastPathComponent URLByAppendingPathComponent:name];
    // NSDocument's moveToURL replaces existing files. Use a non-overwriting move.
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:document];
    NSError *coordinationError = nil;
    __block NSError *moveError = nil;
    [coordinator coordinateWritingItemAtURL:source options:NSFileCoordinatorWritingForMoving
        writingItemAtURL:target options:0 error:&coordinationError byAccessor:^(NSURL *from, NSURL *to) {
            if ([NSFileManager.defaultManager moveItemAtURL:from toURL:to error:&moveError]) {
                [coordinator itemAtURL:from didMoveToURL:to];
                document.fileURL = to;
                if ([from.pathExtension caseInsensitiveCompare:to.pathExtension] != NSOrderedSame)
                    document.fileType = CTMarkdownName(nil, to) ? CTMarkdownType : @"public.plain-text";
            }
        }];
    NSError *error = coordinationError ?: moveError;
    if (error) [self presentError:error];
}
- (void)togglePin:(id)sender {
    self.pinned=!self.pinned;
    self.tab.accessoryView=self.pinned ? [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"pin.fill" accessibilityDescription:CTLocalized(@"Pinned")]] : nil;
    NSWindowTabGroup *group=self.tabGroup;
    NSUInteger index=0;
    for (CTDocumentWindow *w in group.windows)
        if (w!=self && [w isKindOfClass:CTDocumentWindow.class] && w.pinned) index++;
    if (group.windows.count>1 && [group.windows indexOfObject:self]!=index) {
        [group insertWindow:self atIndex:index];
        group.selectedWindow=self;
    }
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action==@selector(togglePin:)) {
        item.title=self.pinned ? CTLocalized(@"Unpin Tab") : CTLocalized(@"Pin Tab");
        return YES;
    }
    return [super validateMenuItem:item];
}
- (void)performClose:(id)sender {
    if (self.pinned) { NSBeep(); return; }
    [super performClose:sender];
}
- (void)revealTab:(id)sender {
    NSDocument *doc=self.windowController.document;
    if (CTSavedDocument(doc)) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[doc.fileURL]];
}
- (void)sendEvent:(NSEvent *)event {
    if (event.type==NSEventTypeRightMouseDown && !self.attachedSheet &&
        event.locationInWindow.y>=NSMaxY(self.contentLayoutRect)) {
        NSView *hit=[self.contentView.superview hitTest:event.locationInWindow];
        if ([[hit accessibilitySubrole] isEqual:NSAccessibilityTabButtonSubrole]) {
            NSWindowTabGroup *group=self.tabGroup;
            if (![[hit accessibilityValue] boolValue] && ![hit accessibilityPerformPress]) return;
            CTDocumentWindow *selected=(CTDocumentWindow *)group.selectedWindow;
            if (![selected isKindOfClass:CTDocumentWindow.class]) return;
            NSMenu *menu=[NSMenu new];
            menu.autoenablesItems=NO;
            [menu addItemWithTitle:selected.pinned ? CTLocalized(@"Unpin Tab") : CTLocalized(@"Pin Tab") action:@selector(togglePin:) keyEquivalent:@""].target=selected;
            [menu addItem:NSMenuItem.separatorItem];
            [menu addItemWithTitle:CTLocalized(@"Duplicate") action:@selector(duplicateTab:) keyEquivalent:@""].target=selected.windowController.document;
            NSMenuItem *finder=[menu addItemWithTitle:CTLocalized(@"Show in Finder") action:@selector(revealTab:) keyEquivalent:@""];
            finder.target=selected;
            finder.enabled=CTSavedDocument(selected.windowController.document);
            [NSMenu popUpContextMenu:menu withEvent:event forView:self.contentView];
            return;
        }
    }
    if (event.type == NSEventTypeLeftMouseDown && !self.attachedSheet &&
        !self.nameField && event.locationInWindow.y >= NSMaxY(self.contentLayoutRect)) {
        NSPoint point = [self convertPointToScreen:event.locationInWindow];
        NSView *hit = [self.contentView.superview hitTest:event.locationInWindow];
        if ([[hit accessibilitySubrole] isEqual:NSAccessibilityTabButtonSubrole]) {
            NSWindowTabGroup *group = self.tabGroup;
            // AppKit resets clickCount when a tab switch changes the event window.
            CTDocumentWindow *previous = nil;
            for (CTDocumentWindow *window in group.windows) {
                if ([window isKindOfClass:CTDocumentWindow.class] && window.lastTabClick > previous.lastTabClick)
                    previous = window;
            }
            BOOL doubleClick = event.clickCount == 2 || (previous &&
                event.timestamp - previous.lastTabClick <= NSEvent.doubleClickInterval &&
                fabs(point.x - previous.lastTabPoint.x) < 4 && fabs(point.y - previous.lastTabPoint.y) < 4);
            previous.lastTabClick = 0;
            if (!doubleClick) {
                self.lastTabClick = event.timestamp;
                self.lastTabPoint = point;
                [super sendEvent:event];
                return;
            }
            if (![[hit accessibilityValue] boolValue]) [hit accessibilityPerformPress];
            dispatch_async(dispatch_get_main_queue(), ^{
                CTDocumentWindow *selected = (CTDocumentWindow *)group.selectedWindow;
                NSView *button = [selected.contentView.superview hitTest:[selected convertPointFromScreen:point]];
                if ([selected isKindOfClass:CTDocumentWindow.class] && [button isKindOfClass:NSView.class] &&
                    [[button accessibilitySubrole] isEqual:NSAccessibilityTabButtonSubrole] &&
                    [[button accessibilityValue] boolValue]) [selected beginRenamingInView:button];
            });
            return;
        }
        if (event.clickCount == 2 && !self.tabGroup.isTabBarVisible && [hit isKindOfClass:NSTextField.class]) {
            [self beginRenamingInView:hit];
            return;
        }
    }
    [super sendEvent:event];
}
- (void)rememberFrame:(NSNotification *)notification {
    if ((self.styleMask & NSWindowStyleMaskFullScreen) || !self.screen) return;
    if (self.tabGroup.selectedWindow && self.tabGroup.selectedWindow != self) return;
    [self saveFrameUsingName:CTEditorFrameName];
}
- (void)prepareEditorForSelection {
    CTEditor *editor = (CTEditor *)self.contentViewController;
    BOOL needsView = !editor.isEditorViewLoaded;
    [editor restoreEditorView];
    NSResponder *responder = self.firstResponder;
    if (needsView || !responder || responder == self || responder == self.contentView ||
        ([responder isKindOfClass:NSView.class] && ((NSView *)responder).window != self)) {
        [self makeFirstResponder:editor.textView];
    }
}
- (void)restoreEditorIfSelected {
    NSWindowTabGroup *group = self.tabGroup;
    if (group.windows.count > 1 && group.selectedWindow != self) return;
    [self prepareEditorForSelection];
}
- (void)becomeKeyWindow {
    [self prepareEditorForSelection];
    [super becomeKeyWindow];
    [self prepareEditorForSelection];
    // Allow the native tab transition to finish. A burst of switches keeps
    // its recent layouts until selection settles, then releases inactive ones.
    if (self.tabGroup.windows.count < 2) return;
    NSUInteger generation = ++CTTabSelectionGeneration;
    __weak CTDocumentWindow *weakWindow = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        CTDocumentWindow *selected = weakWindow;
        if (generation != CTTabSelectionGeneration || !selected.isKeyWindow) return;
        [selected restoreEditorIfSelected];
        NSWindowTabGroup *group = selected.tabGroup;
        if (group.selectedWindow != selected) return;
        for (NSWindow *window in group.windows) {
            if (window == selected || window.isKeyWindow || window.attachedSheet ||
                ![window isKindOfClass:CTDocumentWindow.class]) continue;
            CTEditor *editor = (CTEditor *)window.contentViewController;
            [editor releaseEditorView];
        }
    });
}
- (void)editorOcclusionChanged:(NSNotification *)notification {
    // An inactive tab can become an independent visible window by dragging it.
    if (self.occlusionState & NSWindowOcclusionStateVisible) {
        [self restoreEditorIfSelected];
    }
}
// The native tab strip remains fully usable. There is intentionally no thumbnail overview.
- (void)toggleTabOverview:(id)sender {}
- (void)newWindowForTab:(id)sender {
    [(CTApplicationDelegate *)NSApp.delegate newWindowForTab:sender];
}
@end

static const char *CTAlignmentAttribute = "com.cooltextedit.alignment";
// Version 1: SHA-256 of decoded UTF-8 text, then little-endian UTF-16
// paragraph offsets with the alignment in the low two bits.
static const NSUInteger CTAlignmentHeader = 1 + CC_SHA256_DIGEST_LENGTH;
static const NSUInteger CTAlignmentLimit = 1024 * 1024;

static NSData *CTAlignmentHeaderForText(NSString *text) {
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *header = [NSMutableData dataWithLength:CTAlignmentHeader];
    unsigned char *bytes = header.mutableBytes;
    bytes[0] = 1;
    CC_SHA256_CTX hash;
    CC_SHA256_Init(&hash);
    for (NSUInteger pos = 0; pos < utf8.length;) {
        CC_LONG size = (CC_LONG)MIN(utf8.length - pos, UINT32_MAX);
        CC_SHA256_Update(&hash, (const char *)utf8.bytes + pos, size);
        pos += size;
    }
    CC_SHA256_Final(bytes + 1, &hash);
    return header;
}

static NSDictionary *CTReadAlignments(CTTextDocument *doc, NSURL *url, NSString *text) {
    if (!url.isFileURL) return nil;
    const char *path = url.fileSystemRepresentation;
    ssize_t size = getxattr(path, CTAlignmentAttribute, NULL, 0, 0, 0);
    if (size <= (ssize_t)CTAlignmentHeader || size > (ssize_t)CTAlignmentLimit ||
        (size - CTAlignmentHeader) % sizeof(uint64_t)) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (getxattr(path, CTAlignmentAttribute, data.mutableBytes, size, 0, 0) != size ||
        memcmp(data.bytes, [doc headerForText:text].bytes, CTAlignmentHeader)) return nil;
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (NSUInteger i = CTAlignmentHeader; i < data.length; i += sizeof(uint64_t)) {
        uint64_t entry;
        [data getBytes:&entry range:NSMakeRange(i, sizeof(entry))];
        entry = CFSwapInt64LittleToHost(entry);
        NSUInteger pos = entry >> 2;
        if (pos > text.length || result[@(pos)] ||
            [text paragraphRangeForRange:NSMakeRange(pos, 0)].location != pos) return nil;
        result[@(pos)] = @(entry & 3);
    }
    return result;
}

static BOOL CTRemoveAttribute(const char *path, const char *key) {
    if (getxattr(path, key, NULL, 0, 0, 0) < 0 && (errno == ENOATTR || errno == ENOTSUP)) return YES;
    return removexattr(path, key, 0) == 0 || errno == ENOATTR;
}

static BOOL CTWriteAlignments(CTTextDocument *doc, NSURL *url, NSString *text, NSDictionary *alignments) {
    if (!url.isFileURL) return !alignments.count;
    const char *path = url.fileSystemRepresentation;
    if (alignments.count && alignments.count <= (CTAlignmentLimit - CTAlignmentHeader) / sizeof(uint64_t)) {
        NSMutableData *data = [[doc headerForText:text] mutableCopy];
        for (NSNumber *key in alignments) {
            uint64_t entry = CFSwapInt64HostToLittle((key.unsignedLongLongValue << 2) | [alignments[key] unsignedIntegerValue]);
            [data appendBytes:&entry length:sizeof(entry)];
        }
        return setxattr(path, CTAlignmentAttribute, data.bytes, data.length, 0, 0) == 0;
    }
    if (alignments.count) return NO;
    return CTRemoveAttribute(path, CTAlignmentAttribute);
}

static const char *CTPositionKey="com.cooltextedit.position.v1";
static NSDictionary *CTReadPosition(CTTextDocument *doc, NSURL *url, NSString *text) {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"RememberPosition"] || !url.isFileURL) return nil;
    uint8_t bytes[1024];
    ssize_t n=getxattr(url.fileSystemRepresentation,CTPositionKey,bytes,sizeof(bytes),0,0);
    if (n<=(ssize_t)CTAlignmentHeader || memcmp(bytes,[doc headerForText:text].bytes,CTAlignmentHeader)) return nil;
    NSData *payload=[NSData dataWithBytes:bytes+CTAlignmentHeader length:n-CTAlignmentHeader];
    NSDictionary *pos=[NSPropertyListSerialization propertyListWithData:payload options:0 format:NULL error:nil];
    if (![pos isKindOfClass:NSDictionary.class]) return nil;
    for (NSString *key in @[@"caret",@"anchor",@"x",@"y",@"markdown"])
        if (![pos[key] isKindOfClass:NSNumber.class]) return nil;
    return pos;
}
static const char *CTScriptsKey = "com.cooltextedit.scripts.v1";
static NSDictionary *CTReadScripts(CTTextDocument *doc, NSURL *url, NSString *text) {
    const char *path=url.fileSystemRepresentation;
    ssize_t n=getxattr(path,CTScriptsKey,NULL,0,0,0);
    if (n<=(ssize_t)CTAlignmentHeader || n>(ssize_t)CTAlignmentLimit) return @{};
    NSMutableData *data=[NSMutableData dataWithLength:n];
    if (getxattr(path,CTScriptsKey,data.mutableBytes,n,0,0)!=n ||
        memcmp(data.bytes,[doc headerForText:text].bytes,CTAlignmentHeader)) return @{};
    NSDictionary *runs=[NSPropertyListSerialization propertyListWithData:[data subdataWithRange:NSMakeRange(CTAlignmentHeader,n-CTAlignmentHeader)] options:0 format:NULL error:nil];
    if (![runs isKindOfClass:NSDictionary.class]) return @{};
    for (NSString *key in runs) {
        if (![key isKindOfClass:NSString.class] || key.length > 64) return @{};
        NSRange r=NSRangeFromString(key);
        if (!r.length || ![NSStringFromRange(r) isEqual:key] ||
            (![runs[key] isEqual:@1] && ![runs[key] isEqual:@(-1)])) return @{};
        if (![runs[key] isKindOfClass:NSNumber.class] || r.location>text.length || r.length>text.length-r.location) return @{};
    }
    return runs;
}
@implementation CTTextDocument {
    NSDictionary *_initialScripts;
    NSDictionary *_initialAlignments;
    NSString *_initialText;
    BOOL _presented;
    BOOL _cloudSaveRequested;
    BOOL _closePromptPending;
    CTTextFormat _format;
    NSStringEncoding _encodingHint;
    NSStringEncoding _forcedEncoding;
    BOOL _savingUTF8;
    BOOL _encodingPromptPending;
    BOOL _keepOriginalEncoding;
    __weak NSString *_headerSource;
    NSData *_textHeader;
}
// The editor and decoder expose immutable snapshots. Share the 33-byte
// header across xattrs without retaining an old document or its UTF-8 data.
- (NSData *)headerForText:(NSString *)text {
    // CF-backed immutable and mutable strings can share a class. A copy
    // returning another object cannot safely act as an identity key.
    if (!text || [text copy] != text) return CTAlignmentHeaderForText(text);
    @synchronized (self) {
        if (_headerSource != text) {
            _textHeader = CTAlignmentHeaderForText(text);
            _headerSource = text;
        }
        return _textHeader;
    }
}
- (instancetype)initWithType:(NSString *)type error:(NSError **)error {
    self = [super initWithType:type error:error];
    if (self) {
        _initialMetadata = CTDefaultMetadata(NSUserDefaults.standardUserDefaults);
        _metadata = _initialMetadata;
    }
    return self;
}
+ (BOOL)autosavesInPlace { return YES; }
+ (BOOL)canConcurrentlyReadDocumentsOfType:(NSString *)typeName { return NO; }
- (BOOL)readFromURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    _encodingHint = CTEncodingHint(url);
    BOOL success = [super readFromURL:url ofType:type error:error];
    _encodingHint = 0;
    if (success) {
        self.metadata = CTReadMetadata(url);
        _initialScripts = CTReadScripts(self, url,self.editor.sourceText ?: _initialText);
        if (self.editor) {
            self.editor.scripts = _initialScripts;
            _initialScripts = nil;
        }
        NSDictionary *styles = CTReadAlignments(self, url, self.editor.sourceText ?: _initialText);
        if (self.editor) [self.editor restoreParagraphAlignments:styles];
        else _initialAlignments = styles;
    }
    return success;
}
- (BOOL)readFromData:(NSData *)data ofType:(NSString *)type error:(NSError **)error {
    CTTextFormat format;
    NSString *text = CTDecodeText(data, _forcedEncoding, _encodingHint, &format);
    if (!text) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadInapplicableStringEncodingError
            userInfo:@{NSLocalizedDescriptionKey: CTLocalized(@"The file could not be decoded without losing text.")}];
        return NO;
    }
    _initialAlignments = nil;
    _initialScripts = nil;
    self.metadata = @{};
    _format = format;
    _keepOriginalEncoding = NO;
    if (self.editor) {
        [self.editor replaceSourceText:text];
    } else {
        _initialText = text;
    }
    return YES;
}
- (void)savePosition:(NSNotification *)note {
    if (!self.editor || !CTSavedDocument(self) || ![NSUserDefaults.standardUserDefaults boolForKey:@"RememberPosition"]) return;
    NSMutableData *data=[[self headerForText:self.editor.sourceText] mutableCopy];
    [data appendData:[NSPropertyListSerialization dataWithPropertyList:self.editor.readingPosition format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]];
    setxattr(self.fileURL.fileSystemRepresentation,CTPositionKey,data.bytes,data.length,0,0);
}
- (void)close {
    [self savePosition:nil];
    [self.editor.editorUndoManager removeAllActions];
    [super close];
}
- (BOOL)needsFirstSaveClosePrompt {
    return self.isDraft || (!self.fileURL && self.isDocumentEdited);
}
- (BOOL)discardUnsavedDraftWithError:(NSError **)error {
    NSURL *url = self.fileURL;
    if (!url) return YES;
    if (!self.isDraft || !url.isFileURL) return NO;

    // AppKit may already have written an untitled draft to disk. Only
    // discard that draft; ordinary files go through NSDocument's close path.
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:self];
    NSError *coordinationError = nil;
    __block NSError *deletionError = nil;
    [coordinator coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForDeleting
        error:&coordinationError byAccessor:^(NSURL *draftURL) {
            [NSFileManager.defaultManager removeItemAtURL:draftURL error:&deletionError];
        }];
    NSError *failure = coordinationError ?: deletionError;
    if (!failure || ([failure.domain isEqualToString:NSCocoaErrorDomain] &&
        (failure.code == NSFileNoSuchFileError || failure.code == NSFileReadNoSuchFileError))) return YES;
    if (error) *error = failure;
    return NO;
}
- (void)shouldCloseWindowController:(NSWindowController *)controller delegate:(id)delegate
    shouldCloseSelector:(SEL)selector contextInfo:(void *)context {
    if (self.windowControllers.count != 1 || !controller.window || ![self needsFirstSaveClosePrompt]) {
        [super shouldCloseWindowController:controller delegate:delegate shouldCloseSelector:selector contextInfo:context];
        return;
    }
    [self confirmCloseForWindowController:controller quitting:NO delegate:delegate selector:selector contextInfo:context];
}

- (void)confirmCloseForWindowController:(NSWindowController *)controller quitting:(BOOL)quitting
    delegate:(id)delegate selector:(SEL)selector contextInfo:(void *)context {
    void (^reply)(BOOL) = ^(BOOL shouldClose) {
        if (delegate && selector)
            ((void (*)(id, SEL, NSDocument *, BOOL, void *))objc_msgSend)(delegate, selector, self, shouldClose, context);
    };
    if (_closePromptPending) {
        reply(NO);
        return;
    }
    _closePromptPending = YES;
    [self performActivityWithSynchronousWaiting:NO usingBlock:^(void (^finish)(void)) {
        if (!quitting && ![self needsFirstSaveClosePrompt]) {
            self->_closePromptPending = NO;
            finish();
            [super shouldCloseWindowController:controller delegate:delegate shouldCloseSelector:selector contextInfo:context];
            return;
        }

        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = quitting ? [NSString stringWithFormat:CTLocalized(@"Close “%@” and quit?"), self.displayName] :
            [NSString stringWithFormat:CTLocalized(@"Do you want to keep “%@”?"), self.displayName];
        alert.informativeText = self.fileURL && !self.isDraft ?
            CTLocalized(@"Discard edits. The saved file stays on disk.") :
            CTLocalized(@"Deleting this unsaved document will discard its contents.");
        // A destructive-role button cannot be AppKit's Return default.
        // The confirmation text describes the effect of this default action.
        NSButton *deleteButton = [alert addButtonWithTitle:CTLocalized(@"Delete")];
        [alert addButtonWithTitle:CTLocalized(@"Save…")];
        [alert addButtonWithTitle:CTLocalized(@"Cancel")];
        id spaceMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
            NSEventModifierFlags modifiers = NSEventModifierFlagCommand | NSEventModifierFlagControl |
                NSEventModifierFlagOption | NSEventModifierFlagShift | NSEventModifierFlagFunction;
            if (event.window != alert.window || !alert.window.isKeyWindow || (event.modifierFlags & modifiers) ||
                ![event.charactersIgnoringModifiers isEqualToString:@" "]) return event;
            if (!event.isARepeat) [deleteButton performClick:nil];
            return nil;
        }];
        [alert beginSheetModalForWindow:controller.window completionHandler:^(NSModalResponse response) {
            [NSEvent removeMonitor:spaceMonitor];
            self->_closePromptPending = NO;
            if (response == NSAlertSecondButtonReturn) {
                finish();
                // The save and close callbacks have the same signature.
                [self saveDocumentWithDelegate:delegate didSaveSelector:selector contextInfo:context];
                return;
            }
            NSError *error = nil;
            BOOL shouldClose = NO;
            if (response == NSAlertFirstButtonReturn) {
                BOOL hasSavedFile = self.fileURL && !self.isDraft;
                shouldClose = (quitting && hasSavedFile) || [self discardUnsavedDraftWithError:&error];
            }
            reply(shouldClose);
            finish();
            if (error) [self presentError:error];
        }];
    }];
}
- (CTTextFormat)outputFormat {
    return _savingUTF8 || !_format.encoding ? (CTTextFormat){NSUTF8StringEncoding, 0} : _format;
}
- (NSData *)dataOfType:(NSString *)type error:(NSError **)error {
    CTTextFormat format = self.outputFormat;
    NSData *data = CTEncodeText(self.editor.sourceText ?: _initialText ?: @"", format);
    if (!data && error) {
        NSString *name = [NSString localizedNameOfStringEncoding:format.encoding];
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInapplicableStringEncodingError
            userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:CTLocalized(@"Some characters cannot be saved in %@."), name],
                       NSLocalizedRecoverySuggestionErrorKey:CTLocalized(@"Choose File > Save and select UTF-8 to keep every character.")}];
    }
    return data;
}
- (BOOL)writeToURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error {
    if (![super writeToURL:url ofType:type error:error]) return NO;
    if (self.metadata.count && !CTWriteMetadata(url, self.metadata)) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
            userInfo:@{NSLocalizedDescriptionKey: CTLocalized(@"Cannot save metadata. Clear it or choose a volume supporting extended attributes.")}];
        return NO;
    }
    NSDictionary *runs = self.editor ? self.editor.scripts : _initialScripts;
    if (runs.count) {
        NSMutableData *data=[[self headerForText:self.editor.sourceText ?: _initialText] mutableCopy];
        [data appendData:[NSPropertyListSerialization dataWithPropertyList:runs format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]];
        if (data.length>CTAlignmentLimit || setxattr(url.fileSystemRepresentation,CTScriptsKey,data.bytes,data.length,0,0)) {
            if (error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
            return NO;
        }
    }
    CTWriteEncodingHint(url, self.outputFormat.encoding);
    if (!CTWriteAlignments(self, url, self.editor.sourceText ?: _initialText,
        self.editor ? self.editor.paragraphAlignments : _initialAlignments)) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
            userInfo:@{NSLocalizedDescriptionKey: CTLocalized(@"Cannot save alignment. Reset it or choose a volume supporting extended attributes.")}];
        return NO;
    }
    return YES;
}
- (BOOL)writeSafelyToURL:(NSURL *)url ofType:(NSString *)type forSaveOperation:(NSSaveOperationType)operation error:(NSError **)error {
    if (![super writeSafelyToURL:url ofType:type forSaveOperation:operation error:error]) return NO;
    NSDictionary *styles = self.editor ? self.editor.paragraphAlignments : _initialAlignments;
    NSDictionary *runs = self.editor ? self.editor.scripts : _initialScripts;
    const char *path = url.fileSystemRepresentation;
    if (url.isFileURL && ((!styles.count && !CTRemoveAttribute(path, CTAlignmentAttribute)) ||
                          (!runs.count && !CTRemoveAttribute(path, CTScriptsKey)))) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
            userInfo:@{NSLocalizedDescriptionKey:CTLocalized(@"Text saved, but old formatting could not be removed.")}];
        return NO;
    }
    // AppKit merges missing xattrs from the original during atomic replacement.
    if (!self.metadata.count && !CTWriteMetadata(url, @{}) && CTReadMetadata(url).count) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
            userInfo:@{NSLocalizedDescriptionKey: CTLocalized(@"Text saved, but old metadata could not be removed.")}];
        return NO;
    }
    return YES;
}
- (void)changeMetadata:(NSDictionary *)values {
    if ([values isEqualToDictionary:self.metadata ?: @{}]) return;
    [[self.undoManager prepareWithInvocationTarget:self] changeMetadata:self.metadata ?: @{}];
    [self.undoManager setActionName:CTLocalized(@"Edit Metadata")];
    self.metadata = values;
}
- (IBAction)showWordCount:(id)sender {
    CTShowWordCount(self.editor.textView);
}
- (IBAction)showMetadata:(id)sender {
    CTShowMetadata(self.windowForSheet, self.displayName, self.isDraft ? nil : self.fileURL,
        self.editor.sourceText, self.outputFormat, self.metadata, ^(NSDictionary *values) {
            [self changeMetadata:values];
        });
}
- (IBAction)reopenWithEncoding:(NSMenuItem *)sender {
    if (!self.fileURL || self.isDocumentEdited || self.hasUnautosavedChanges || self.isDraft) return;
    _forcedEncoding = sender.tag;
    NSError *error = nil;
    BOOL success = [self revertToContentsOfURL:self.fileURL ofType:self.fileType error:&error];
    _forcedEncoding = 0;
    if (!success && error) [self presentError:error];
}
- (BOOL)validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item {
    if (item.action == @selector(reopenWithEncoding:)) {
        if ([(id)item isKindOfClass:NSMenuItem.class]) {
            ((NSMenuItem *)item).state = (NSStringEncoding)item.tag == self.outputFormat.encoding ?
                NSControlStateValueOn : NSControlStateValueOff;
        }
        return self.fileURL && !self.isDraft && !self.isDocumentEdited && !self.hasUnautosavedChanges;
    }
    if (item.action == @selector(saveDocument:) && self.outputFormat.encoding != NSUTF8StringEncoding)
        return !_encodingPromptPending && !_savingUTF8;
    return [super validateUserInterfaceItem:item];
}
- (void)document:(NSDocument *)document didSaveAsUTF8:(BOOL)saved contextInfo:(void *)context {
    if (saved) _format = (CTTextFormat){NSUTF8StringEncoding, 0};
    _savingUTF8 = NO;
}
- (IBAction)saveDocument:(id)sender {
    if (_encodingPromptPending || _savingUTF8) return;
    if (self.outputFormat.encoding == NSUTF8StringEncoding || !self.windowForSheet) {
        [super saveDocument:sender];
        return;
    }
    _encodingPromptPending = YES;
    NSString *name = [NSString localizedNameOfStringEncoding:_format.encoding];
    BOOL canKeep = CTEncodeText(self.editor.sourceText, _format) != nil;
    if (_keepOriginalEncoding && canKeep) {
        _encodingPromptPending = NO;
        [super saveDocument:sender];
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:CTLocalized(@"How should “%@” be saved?"), self.displayName];
    alert.informativeText = canKeep ?
        [NSString stringWithFormat:CTLocalized(@"Current encoding: %@. UTF-8 is recommended unless an older device needs the original encoding."), name] :
        [NSString stringWithFormat:CTLocalized(@"%@ cannot represent all the characters in this document. Save as UTF-8 to keep them."), name];
    [alert addButtonWithTitle:CTLocalized(@"Save as UTF-8")];
    if (canKeep) [alert addButtonWithTitle:[NSString stringWithFormat:CTLocalized(@"Keep %@"), name]];
    [alert addButtonWithTitle:CTLocalized(@"Cancel")];
    [alert beginSheetModalForWindow:self.windowForSheet completionHandler:^(NSModalResponse response) {
        self->_encodingPromptPending = NO;
        if (canKeep && response == NSAlertSecondButtonReturn) {
            self->_keepOriginalEncoding = YES;
            [super saveDocument:sender];
        } else if (response == NSAlertFirstButtonReturn) {
            self->_savingUTF8 = YES;
            [self saveDocumentWithDelegate:self didSaveSelector:@selector(document:didSaveAsUTF8:contextInfo:) contextInfo:NULL];
        }
    }];
}
- (void)updateAutomaticName {
    if (self.draftName || CTSavedDocument(self)) return;
    NSString *name=nil;
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"AutomaticName"]) {
        NSString *s=self.editor.sourceText;
        NSUInteger end = MIN(180, s.length);
        NSRange newline = [s rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet options:0 range:NSMakeRange(0,end)];
        if (newline.location != NSNotFound) end = newline.location;
        if (end < s.length && end) end = [s rangeOfComposedCharacterSequenceAtIndex:end].location;
        NSCharacterSet *illegal=[NSCharacterSet characterSetWithCharactersInString:@"/:\0"];
        name=[[[[s substringToIndex:end] componentsSeparatedByCharactersInSet:illegal]
            componentsJoinedByString:@"-"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        while ([name lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>180)
            name=[name substringToIndex:[name rangeOfComposedCharacterSequenceAtIndex:name.length-1].location];
        if (!name.length || [name isEqual:@"."] || [name isEqual:@".."]) name=nil;
    }
    if ((!name && !self.automaticName) || [name isEqual:self.automaticName]) return;
    if (!self.originalName) self.originalName=self.displayName;
    self.automaticName=name;
    self.displayName=name ?: self.originalName;
    for (NSWindowController *controller in self.windowControllers) [controller synchronizeWindowTitleWithDocumentName];
}
- (CTTextDocument *)duplicateDraft {
    CTTextDocument *doc=[[CTTextDocument alloc] initWithType:self.fileType ?: @"public.plain-text" error:nil];
    if (!doc) return nil;
    doc->_initialText=[self.editor.sourceText copy] ?: @"";
    doc->_initialAlignments=self.editor.paragraphAlignments;
    doc->_initialScripts=self.editor.scripts;
    doc.metadata=self.metadata;
    doc.draftName=[self.displayName stringByAppendingString:[NSString stringWithFormat:@" (%@)", CTLocalized(@"Duplicate copy")]];
    doc.displayName=doc.draftName;
    return doc;
}
- (void)duplicateTab:(id)sender {
    CTTextDocument *doc=[self duplicateDraft];
    if (!doc) { NSBeep(); return; }
    [NSDocumentController.sharedDocumentController addDocument:doc];
    [doc makeWindowControllers];
    doc.editor.markdownMode=self.editor.markdownMode;
    [doc updateChangeCount:NSChangeDone];
    [doc showWindows];
}
- (void)makeWindowControllers {
    if (self.windowControllers.count) return;
    self.editor = [[CTEditor alloc] initWithSourceText:_initialText ?: @""];
    self.editor.scripts = _initialScripts ?: @{};
    _initialScripts = nil;
    [self.editor restoreParagraphAlignments:_initialAlignments];
    _initialAlignments = nil;
    _initialText = nil;
    self.editor.markdownMode = CTMarkdownName(self.fileType, self.fileURL);
    __weak CTTextDocument *weakDocument=self;
    self.editor.changeHandler=^{ [weakDocument updateAutomaticName]; };
    self.undoManager = self.editor.editorUndoManager;
    CTDocumentWindow *window = [[CTDocumentWindow alloc] initWithContentRect:NSMakeRect(0, 0, 720, 540)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:YES];
    window.animationBehavior = NSWindowAnimationBehaviorNone;
    window.minSize = NSMakeSize(360, 240);
    window.tabbingIdentifier = CTTabIdentifier;
    window.tabbingMode = NSWindowTabbingModePreferred;
    window.contentViewController = self.editor;
    [self.editor restoreReadingPosition:CTReadPosition(self, self.fileURL,self.editor.sourceText)];

    if (![window setFrameUsingName:CTEditorFrameName]) [window center];
    NSWindowController *controller = [[NSWindowController alloc] initWithWindow:window];
    controller.shouldCascadeWindows = NO;
    [self addWindowController:controller];
    [NSNotificationCenter.defaultCenter addObserver:window selector:@selector(rememberFrame:)
        name:NSWindowWillCloseNotification object:window];
    [NSNotificationCenter.defaultCenter addObserver:window selector:@selector(rememberFrame:)
        name:NSWindowWillEnterFullScreenNotification object:window];
    [NSNotificationCenter.defaultCenter addObserver:window selector:@selector(editorOcclusionChanged:)
        name:NSWindowDidChangeOcclusionStateNotification object:window];
}
- (void)showAsTabBelow:(NSWindow *)front {
    if (!self.windowControllers.count) [self makeWindowControllers];
    NSWindow *window = self.windowControllers.firstObject.window;
    if (!_presented && !window.visible && window && front && window.tabGroup.windows.count <= 1) {
        [front addTabbedWindow:window ordered:NSWindowBelow];
        if ([front.tabGroup.windows containsObject:window]) {
            _presented = YES;
            return;
        }
    }
    // A window that AppKit could not group must still be reachable.
    [self showWindows];
}
- (void)showWindows {
    // Launch Services can open several files before any window becomes key.
    static __weak CTDocumentWindow *lastPresented;
    NSWindow *previous = NSApp.keyWindow ?: NSApp.mainWindow;
    if (![previous isKindOfClass:CTDocumentWindow.class] && lastPresented.windowController.document) {
        previous = lastPresented;
    }
    NSWindow *window = self.windowControllers.firstObject.window;
    if (!_presented && window) {
        _presented = YES;
        if ([previous isKindOfClass:CTDocumentWindow.class] && previous != window &&
            ![previous.tabGroup.windows containsObject:window]) {
            [previous addTabbedWindow:window ordered:NSWindowAbove];
        }
    }
    lastPresented = (CTDocumentWindow *)window;
    [super showWindows];
    [(CTDocumentWindow *)window restoreEditorIfSelected];
}
- (BOOL)prepareSavePanel:(NSSavePanel *)panel {
    if (![super prepareSavePanel:panel]) return NO;
    if (_cloudSaveRequested) {
        NSURL *url = CTCloudDriveURL();
        if (url) panel.directoryURL = url;
        _cloudSaveRequested = NO;
    }
    if (!CTSavedDocument(self) && (self.draftName.length || self.automaticName.length)) {
        NSString *name = self.draftName ?: self.automaticName;
        if (!CTTextExtension(name.pathExtension)) {
            name = [name stringByAppendingPathExtension:CTMarkdownName(self.fileType, nil) ? @"md" : @"txt"];
        }
        UTType *type = [UTType typeWithFilenameExtension:name.pathExtension];
        if (type) panel.allowedContentTypes = @[type];
        panel.extensionHidden = NO;
        panel.nameFieldStringValue = name;
    }
    panel.canCreateDirectories = YES;
    return YES;
}
- (IBAction)saveToCloudDrive:(id)sender {
    if (!CTCloudDriveURL()) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = CTLocalized(@"iCloud Drive is unavailable");
        alert.informativeText = CTLocalized(@"Enable iCloud Drive in System Settings to save and synchronize documents there.");
        [alert beginSheetModalForWindow:self.windowControllers.firstObject.window completionHandler:nil];
        return;
    }
    _cloudSaveRequested = YES;
    [self saveDocumentAs:sender];
}
- (NSPrintOperation *)printOperationWithSettings:(NSDictionary<NSPrintInfoAttributeKey,id> *)settings error:(NSError **)error {
    NSTextView *printView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 500, 300)];
    printView.string = self.editor.sourceText;
    printView.font = self.editor.textView.font;
    printView.textColor = NSColor.blackColor;
    printView.drawsBackground = NO;
    [printView setVerticallyResizable:YES];
    NSPrintInfo *info = [self.printInfo copy];
    [info.dictionary addEntriesFromDictionary:settings];
    return [NSPrintOperation printOperationWithView:printView printInfo:info];
}
@end

static NSMenuItem *CTItem(NSMenu *menu, NSString *title, SEL action, NSString *key, NSEventModifierFlags modifiers, id target) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.keyEquivalentModifierMask = modifiers;
    item.target = target;
    [menu addItem:item];
    return item;
}
static void CTSeparator(NSMenu *menu) { [menu addItem:NSMenuItem.separatorItem]; }
static NSMenu *CTSubmenu(NSMenu *menu, NSString *title) {
    NSMenuItem *root = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
    root.submenu = submenu;
    [menu addItem:root];
    return submenu;
}

static void CTBuildMenu(CTApplicationDelegate *delegate) {
    const NSEventModifierFlags cmd = NSEventModifierFlagCommand;
    const NSEventModifierFlags shift = NSEventModifierFlagShift;
    const NSEventModifierFlags ctrl = NSEventModifierFlagControl;
    const NSEventModifierFlags opt = NSEventModifierFlagOption;
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app = CTSubmenu(bar, @"BetterTextEdit");
    CTItem(app, CTLocalized(@"About BetterTextEdit"), @selector(orderFrontStandardAboutPanel:), @"", 0, NSApp);
    CTSeparator(app);
    CTItem(app, CTLocalized(@"Settings…"), @selector(showSettings:), @",", cmd, delegate);
    CTSeparator(app);
    NSMenu *services = CTSubmenu(app, CTLocalized(@"Services"));
    NSApp.servicesMenu = services;
    CTSeparator(app);
    CTItem(app, CTLocalized(@"Hide BetterTextEdit"), @selector(hide:), @"h", cmd, NSApp);
    CTItem(app, CTLocalized(@"Hide Others"), @selector(hideOtherApplications:), @"h", cmd|opt, NSApp);
    CTItem(app, CTLocalized(@"Show All"), @selector(unhideAllApplications:), @"", 0, NSApp);
    CTSeparator(app);
    CTItem(app, CTLocalized(@"Quit BetterTextEdit"), @selector(quit:), @"q", cmd, delegate);

    NSMenu *file = CTSubmenu(bar, CTLocalized(@"File"));
    CTItem(file, CTLocalized(@"New"), @selector(newDocument:), @"n", cmd, nil);
    CTItem(file, CTLocalized(@"New Markdown Document"), @selector(newMarkdownDocument:), @"n", cmd|shift, delegate);
    CTItem(file, CTLocalized(@"New Tab"), @selector(newWindowForTab:), @"t", cmd, delegate);
    CTSeparator(file);
    CTItem(file, CTLocalized(@"Save…"), @selector(saveDocument:), @"s", cmd, nil);
    CTItem(file, CTLocalized(@"Duplicate"), @selector(duplicateTab:), @"", 0, nil);
    CTItem(file, CTLocalized(@"Save As…"), @selector(saveDocumentAs:), @"s", cmd|opt|shift, nil);
    CTItem(file, CTLocalized(@"Save to iCloud Drive…"), @selector(saveToCloudDrive:), @"", 0, nil);
    CTSeparator(file);
    CTItem(file, CTLocalized(@"Open…"), @selector(openDocument:), @"o", cmd, nil);
    NSMenu *encodings = CTSubmenu(file, CTLocalized(@"Reopen with Encoding"));
    CTItem(encodings, CTLocalized(@"Automatic"), @selector(reopenWithEncoding:), @"", 0, nil);
    NSArray *preferred = @[@(NSUTF8StringEncoding), @(NSWindowsCP1251StringEncoding), @(CTMacCyrillic())];
    for (NSNumber *number in preferred) {
        NSStringEncoding encoding = number.unsignedIntegerValue;
        CTItem(encodings, [NSString localizedNameOfStringEncoding:encoding], @selector(reopenWithEncoding:), @"", 0, nil).tag = encoding;
    }
    NSMenu *other = CTSubmenu(encodings, CTLocalized(@"Other Encodings"));
    delegate.otherEncodings = other;
    other.delegate = delegate;
    // Keep the submenu discoverable before its first update.
    [other addItemWithTitle:CTLocalized(@"Loading…") action:NULL keyEquivalent:@""];
    CTSeparator(file);
    CTItem(file, CTLocalized(@"Close"), @selector(performClose:), @"w", cmd, nil);
    CTItem(file, CTLocalized(@"Rename…"), @selector(renameDocument:), @"", 0, nil);
    CTItem(file, CTLocalized(@"Move To…"), @selector(moveDocument:), @"", 0, nil);
    CTItem(file, CTLocalized(@"Metadata…"), @selector(showMetadata:), @"", 0, nil);
    CTItem(file, CTLocalized(@"Revert To Saved…"), @selector(revertDocumentToSaved:), @"", 0, nil);
    CTSeparator(file);
    CTItem(file, CTLocalized(@"Page Setup…"), @selector(runPageLayout:), @"p", cmd|shift, nil);
    CTItem(file, CTLocalized(@"Print…"), @selector(printDocument:), @"p", cmd, nil);

    NSMenu *edit = CTSubmenu(bar, CTLocalized(@"Edit"));
    CTItem(edit, CTLocalized(@"Undo"), @selector(undo:), @"z", cmd, nil);
    CTItem(edit, CTLocalized(@"Redo"), @selector(redo:), @"z", cmd|shift, nil);
    CTSeparator(edit);
    CTItem(edit, CTLocalized(@"Cut"), @selector(cut:), @"x", cmd, nil);
    CTItem(edit, CTLocalized(@"Copy"), @selector(copy:), @"c", cmd, nil);
    CTItem(edit, CTLocalized(@"Duplicate Line"), @selector(duplicateLine:), @"d", cmd, nil);
    CTItem(edit, CTLocalized(@"Paste"), @selector(pasteAsPlainText:), @"v", cmd, nil);
    CTItem(edit, CTLocalized(@"Paste as Markdown"), @selector(pasteStyled:), @"v", cmd|shift, nil);
    CTItem(edit, CTLocalized(@"Delete"), @selector(delete:), @"", 0, nil);
    CTItem(edit, CTLocalized(@"Select All"), @selector(selectAll:), @"a", cmd, nil);
    CTSeparator(edit);
    CTItem(edit, CTLocalized(@"Move Line Up"), @selector(moveLines:), @"\uF700", opt, nil).tag = -1;
    CTItem(edit, CTLocalized(@"Move Line Down"), @selector(moveLines:), @"\uF701", opt, nil).tag = 1;
    CTSeparator(edit);
    CTItem(edit, CTLocalized(@"Continue Lists Automatically"), @selector(toggleLists:), @"", 0, nil);
    CTSeparator(edit);
    CTItem(edit, CTLocalized(@"Word Count…"), @selector(showWordCount:), @"c", cmd|shift, nil);
    NSMenu *find = CTSubmenu(edit, CTLocalized(@"Find"));
    CTItem(find, CTLocalized(@"Find…"), @selector(performTextFinderAction:), @"f", cmd, nil).tag = NSTextFinderActionShowFindInterface;
    CTItem(find, CTLocalized(@"Find and Replace…"), @selector(performTextFinderAction:), @"g", cmd, nil).tag = NSTextFinderActionShowReplaceInterface;
    CTItem(find, CTLocalized(@"Use Selection for Find"), @selector(performTextFinderAction:), @"e", cmd|opt, nil).tag = NSTextFinderActionSetSearchString;
    CTItem(find, CTLocalized(@"Jump to Selection"), @selector(centerSelectionInVisibleArea:), @"j", cmd|opt, nil);
    CTItem(edit, CTLocalized(@"Go to Line…"), @selector(goToLine:), @"", 0, nil);
    CTSeparator(edit);
    NSMenu *spelling = CTSubmenu(edit, CTLocalized(@"Spelling and Grammar"));
    CTItem(spelling, CTLocalized(@"Show Spelling and Grammar"), @selector(showGuessPanel:), @":", cmd, nil);
    CTItem(spelling, CTLocalized(@"Check Document Now"), @selector(checkSpelling:), @";", cmd, nil);
    CTItem(spelling, CTLocalized(@"Check Spelling While Typing"), @selector(toggleContinuousSpellChecking:), @"", 0, nil);
    NSMenu *substitutions = CTSubmenu(edit, CTLocalized(@"Substitutions"));
    CTItem(substitutions, CTLocalized(@"Smart Quotes"), @selector(toggleAutomaticQuoteSubstitution:), @"", 0, nil);
    CTItem(substitutions, CTLocalized(@"Smart Dashes"), @selector(toggleAutomaticDashSubstitution:), @"", 0, nil);
    CTItem(substitutions, CTLocalized(@"Text Replacement"), @selector(toggleAutomaticTextReplacement:), @"", 0, nil);
    CTSeparator(edit);
    CTItem(edit, CTLocalized(@"Start Dictation"), @selector(startDictation:), @"", 0, nil);
    CTItem(edit, CTLocalized(@"Emoji & Symbols"), @selector(orderFrontCharacterPalette:), @" ", cmd|ctrl, NSApp);

    NSMenu *tools = CTSubmenu(bar, CTLocalized(@"Tools"));
    NSMenu *cases = CTSubmenu(tools, CTLocalized(@"Change Case"));
    NSInteger operation = 0;
    for (NSString *title in @[CTLocalized(@"Uppercase"), CTLocalized(@"Lowercase"), CTLocalized(@"Sentence case"), CTLocalized(@"Title Case"), CTLocalized(@"Invert Case")])
        CTItem(cases,title,@selector(transformSelection:),@"",0,nil).tag = operation++;
    CTItem(tools,CTLocalized(@"Remove Duplicate Lines"),@selector(transformSelection:),@"",0,nil).tag = operation++;
    NSMenu *sort = CTSubmenu(tools, CTLocalized(@"Sort Lines"));
    for (NSString *title in @[CTLocalized(@"Alphabetical ↑"), CTLocalized(@"Alphabetical ↓"), CTLocalized(@"Numeric ↑"), CTLocalized(@"Numeric ↓")])
        CTItem(sort,title,@selector(transformSelection:),@"",0,nil).tag = operation++;
    CTSeparator(tools);
    CTItem(tools, CTLocalized(@"Smart Clean…"), @selector(smartClean:), @"", 0, nil);
    NSMenu *format = CTSubmenu(bar, CTLocalized(@"Format"));
    CTItem(format, CTLocalized(@"Markdown WYSIWYG"), @selector(toggleMarkdown:), @"m", cmd|shift, nil);
    CTSeparator(format);
    CTItem(format, CTLocalized(@"Bold"), @selector(toggleBold:), @"b", cmd, nil);
    CTItem(format, CTLocalized(@"Italic"), @selector(toggleItalic:), @"i", cmd, nil);
    CTItem(format, CTLocalized(@"Inline Code"), @selector(toggleCode:), @"`", cmd, nil);
    CTItem(format, CTLocalized(@"Strikethrough"), @selector(toggleStrike:), @"x", cmd|shift, nil);
    CTItem(format, CTLocalized(@"Heading"), @selector(toggleHeading:), @"1", cmd|opt, nil);
    CTItem(format, CTLocalized(@"Quote"), @selector(toggleQuote:), @"'", cmd|opt, nil);
    CTItem(format, CTLocalized(@"List"), @selector(toggleList:), @"l", cmd|opt, nil);

    CTSeparator(format);
    CTItem(format, CTLocalized(@"Superscript"), @selector(changeScript:), @"", 0, nil).tag = 1;
    CTItem(format, CTLocalized(@"Subscript"), @selector(changeScript:), @"", 0, nil).tag = -1;
    CTSeparator(format);
    CTItem(format, CTLocalized(@"Align Left"), @selector(alignParagraph:), @"l", cmd, nil).tag = NSTextAlignmentLeft;
    CTItem(format, CTLocalized(@"Center"), @selector(alignParagraph:), @"e", cmd, nil).tag = NSTextAlignmentCenter;
    CTItem(format, CTLocalized(@"Align Right"), @selector(alignParagraph:), @"r", cmd, nil).tag = NSTextAlignmentRight;
    CTItem(format, CTLocalized(@"Justify"), @selector(alignParagraph:), @"j", cmd, nil).tag = NSTextAlignmentJustified;

    NSMenu *view = CTSubmenu(bar, CTLocalized(@"View"));
    CTItem(view, CTLocalized(@"Pin Tab"), @selector(togglePin:), @"", 0, nil);
    CTSeparator(view);
    CTItem(view, CTLocalized(@"Show Line Numbers"), @selector(toggleNumbers:), @"", 0, delegate);
    CTItem(view, CTLocalized(@"Wrap Lines"), @selector(toggleLineWrapping:), @"", 0, delegate);
    CTItem(view, CTLocalized(@"Auto-Scroll Horizontally"), @selector(toggleFollow:), @"", 0, delegate);
    CTSeparator(view);
    CTItem(view, CTLocalized(@"Actual Size"), @selector(resetZoom:), @"0", cmd, nil);
    CTItem(view, CTLocalized(@"Zoom In"), @selector(zoomIn:), @"=", cmd, nil);
    CTItem(view, CTLocalized(@"Zoom Out"), @selector(zoomOut:), @"-", cmd, nil);
    CTSeparator(view);
    NSMenu *theme = CTSubmenu(view, CTLocalized(@"Appearance"));
    CTItem(theme, CTLocalized(@"System"), @selector(setTheme:), @"", 0, delegate).tag = 0;
    CTItem(theme, CTLocalized(@"Light"), @selector(setTheme:), @"", 0, delegate).tag = 1;
    CTItem(theme, CTLocalized(@"Dark"), @selector(setTheme:), @"", 0, delegate).tag = 2;
    CTSeparator(view);
    CTItem(view, CTLocalized(@"Enter Full Screen"), @selector(toggleFullScreen:), @"f", cmd|ctrl, nil);

    NSMenu *window = CTSubmenu(bar, CTLocalized(@"Window"));
    NSApp.windowsMenu = window;
    CTItem(window, CTLocalized(@"Minimize"), @selector(performMiniaturize:), @"m", cmd, nil);
    CTItem(window, CTLocalized(@"Zoom"), @selector(performZoom:), @"", 0, nil);
    CTSeparator(window);
    CTItem(window, CTLocalized(@"Show Next Tab"), @selector(selectNextTab:), @"\t", ctrl, nil);
    CTItem(window, CTLocalized(@"Show Previous Tab"), @selector(selectPreviousTab:), @"\t", ctrl|shift, nil);
    CTItem(window, CTLocalized(@"Move Tab to New Window"), @selector(moveTabToNewWindow:), @"", 0, nil);
    CTItem(window, CTLocalized(@"Merge All Windows"), @selector(mergeAllWindows:), @"", 0, nil);
    CTSeparator(window);
    CTItem(window, CTLocalized(@"Bring All to Front"), @selector(arrangeInFront:), @"", 0, NSApp);
    NSMenu *help = CTSubmenu(bar, CTLocalized(@"Help"));
    NSApp.helpMenu = help;
    CTItem(help, CTLocalized(@"BetterTextEdit Help"), @selector(showHelp:), @"?", cmd, delegate);
    NSApp.mainMenu = bar;
}

static BOOL CTChangeTab(NSWindow *window, BOOL backwards) {
    NSArray<NSWindow *> *windows = window.tabGroup.windows;
    if (windows.count < 2) return NO;
    NSUInteger current = [windows indexOfObjectIdenticalTo:window];
    if (current == NSNotFound) return NO;
    NSUInteger next = (current + (backwards ? windows.count - 1 : 1)) % windows.count;
    NSWindow *target = windows[next];
    if ([target isKindOfClass:CTDocumentWindow.class]) [(CTDocumentWindow *)target prepareEditorForSelection];
    window.tabGroup.selectedWindow = target;
    if (!target.isKeyWindow) [target makeKeyWindow];
    if ([target isKindOfClass:CTDocumentWindow.class]) [(CTDocumentWindow *)target restoreEditorIfSelected];
    return YES;
}

@implementation CTApplicationDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != self.otherEncodings) return;
    menu.delegate = nil;
    [menu removeAllItems];
    for (const NSStringEncoding *e = NSString.availableStringEncodings; *e; e++) {
        if (*e != NSUTF8StringEncoding && *e != NSWindowsCP1251StringEncoding && *e != CTMacCyrillic())
            CTItem(menu, [NSString localizedNameOfStringEncoding:*e], @selector(reopenWithEncoding:), @"", 0, nil).tag = *e;
    }
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    [NSApp removeObserver:self forKeyPath:@"effectiveAppearance" context:&CTIconContext];
    for (CTTextDocument *doc in NSDocumentController.sharedDocumentController.documents) [doc savePosition:nil];
    NSWindow *window = NSApp.mainWindow;
    if ([window isKindOfClass:CTDocumentWindow.class])
        [(CTDocumentWindow *)window rememberFrame:notification];
}
- (IBAction)quit:(id)sender {
    NSWindow *window = NSApp.mainWindow;
    if ([window isKindOfClass:CTDocumentWindow.class])
        [(CTDocumentWindow *)window rememberFrame:nil];
    NSArray<NSDocument *> *documents = NSDocumentController.sharedDocumentController.documents;
    CTTextDocument *document = (CTTextDocument *)documents.firstObject;
    if (documents.count != 1 || ![document isKindOfClass:CTTextDocument.class]) {
        [NSApp terminate:sender];
        return;
    }

    // Intercept the menu action before AppKit starts reviewing documents.
    // With several documents, leave that entire review to AppKit.
    NSWindowController *controller = document.windowControllers.firstObject;
    if (!controller.window) {
        [NSApp terminate:sender];
        return;
    }
    if (controller.window.attachedSheet) return;
    if (!document.fileURL && (!document.metadata.count || [document.metadata isEqual:document.initialMetadata]) && !document.editor.textView.hasMarkedText && document.editor.sourceText.length == 0) {
        [self document:document shouldQuit:YES contextInfo:NULL];
        return;
    }
    [document confirmCloseForWindowController:controller quitting:YES delegate:self
        selector:@selector(document:shouldQuit:contextInfo:) contextInfo:NULL];
}
- (void)document:(NSDocument *)document shouldQuit:(BOOL)shouldQuit contextInfo:(void *)context {
    if (!shouldQuit) return;
    [document close];
    dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
}
// A fresh multi-file open needs only one visible editor. Keep NSDocument's
// reading and error handling, then attach the other windows as inactive tabs.
- (void)application:(NSApplication *)app openFiles:(NSArray<NSString *> *)paths {
    NSDocumentController *controller = NSDocumentController.sharedDocumentController;
    BOOL batch = paths.count > 1 && !controller.documents.count;
    NSMutableOrderedSet<NSDocument *> *opened = [NSMutableOrderedSet orderedSet];
    __block NSUInteger remaining = paths.count;
    __block NSApplicationDelegateReply reply = NSApplicationDelegateReplySuccess;
    if (!remaining) { [app replyToOpenOrPrint:NSApplicationDelegateReplyFailure]; return; }
    for (NSString *path in paths) {
        [controller openDocumentWithContentsOfURL:[NSURL fileURLWithPath:path] display:!batch
            completionHandler:^(NSDocument *doc, BOOL already, NSError *error) {
                if (batch && doc) [opened addObject:doc];
                if (!doc) {
                    if ([error.domain isEqual:NSCocoaErrorDomain] && error.code == NSUserCancelledError) {
                        if (reply == NSApplicationDelegateReplySuccess) reply = NSApplicationDelegateReplyCancel;
                    } else {
                        reply = NSApplicationDelegateReplyFailure;
                        if (error) [app presentError:error];
                    }
                }
                if (--remaining) return;
                NSWindow *front = nil;
                for (NSDocument *item in opened.reverseObjectEnumerator) {
                    if (![controller.documents containsObject:item]) continue;
                    if (front && [item isKindOfClass:CTTextDocument.class]) {
                        [(CTTextDocument *)item showAsTabBelow:front];
                    } else {
                        if (!item.windowControllers.count) [item makeWindowControllers];
                        [item showWindows];
                        NSWindow *window = item.windowControllers.firstObject.window;
                        if ([window isKindOfClass:CTDocumentWindow.class]) front = window;
                    }
                }
                [app replyToOpenOrPrint:reply];
            }];
    }
}
- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)sender { return self.launchPaths.count == 0; }
static char CTIconContext;
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != &CTIconContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    [self updateDockIcon];
}
- (void)updateDockIcon {
    NSString *match = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    NSString *name = [match isEqual:NSAppearanceNameDarkAqua] ? @"Dark" : @"Light";
    NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:@"png"];
    if (!url) return;
    NSDockTile *tile = NSApp.dockTile;
    NSImageView *view = [NSImageView imageViewWithImage:[[NSImage alloc] initWithContentsOfURL:url]];
    view.frame = (NSRect){NSZeroPoint, tile.size};
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    tile.contentView = view;
    [tile display];
}

- (void)applicationWillFinishLaunching:(NSNotification *)notification {
    NSInteger theme = [NSUserDefaults.standardUserDefaults integerForKey:@"Appearance"];
    [self applyTheme:theme];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp addObserver:self forKeyPath:@"effectiveAppearance" options:0 context:&CTIconContext];
    // Let AppKit start opening the launch documents before drawing the Dock tile.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateDockIcon]; });
    if (!NSApp.active) [NSApp activate];
    for (NSString *path in self.launchPaths) {
        [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:[NSURL fileURLWithPath:path]
            display:YES completionHandler:^(NSDocument *doc, BOOL already, NSError *error) {
                if (error) [NSApp presentError:error];
            }];
    }
    self.launchPaths = @[];
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        if (![event.window isKindOfClass:CTDocumentWindow.class] || event.window.attachedSheet) return event;
        NSEventModifierFlags modifiers = event.modifierFlags & (NSEventModifierFlagControl | NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption);
        if (modifiers == (NSEventModifierFlagCommand | NSEventModifierFlagShift) &&
            (event.keyCode == 8 || [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"c"])) {
            if (!event.isARepeat) [event.window.windowController.document showWordCount:nil];
            return nil;
        }
        // Recognize Command-W on the Russian layout too.
        if (modifiers == NSEventModifierFlagCommand &&
            (event.keyCode == 13 || [event.charactersIgnoringModifiers isEqualToString:@"w"])) {
            if (event.isARepeat) return nil;
            if ([(CTDocumentWindow *)event.window pinned]) { NSBeep(); return nil; }
            NSArray *documents = NSDocumentController.sharedDocumentController.documents;
            if (documents.count == 1 && documents.firstObject == event.window.windowController.document)
                [self quit:event.window];
            else
                [event.window performClose:nil];
            return nil;
        }
        if ((modifiers & NSEventModifierFlagControl) && !(modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagOption))) {
            // Physical Tab also produces a Backtab character with Shift held.
            if (event.keyCode == 48) {
                CTChangeTab(event.window, (modifiers & NSEventModifierFlagShift) != 0);
                return nil;
            }
        }
        if ((modifiers & NSEventModifierFlagCommand) && !(modifiers & (NSEventModifierFlagControl | NSEventModifierFlagOption))) {
            NSString *key = event.charactersIgnoringModifiers ?: @"";
            SEL action = NULL;
            if ([key isEqualToString:@"+"] || [key isEqualToString:@"="] || event.keyCode == 24 || event.keyCode == 69) action = @selector(zoomIn:);
            else if ([key isEqualToString:@"-"] || event.keyCode == 27 || event.keyCode == 78) action = @selector(zoomOut:);
            else if ([key isEqualToString:@"0"]) action = @selector(resetZoom:);
            if (action) {
                [NSApp sendAction:action to:nil from:nil];
                return nil;
            }
        }
        return event;
    }];
}
- (IBAction)newWindowForTab:(id)sender {
    [NSDocumentController.sharedDocumentController newDocument:sender];
}
- (IBAction)newMarkdownDocument:(id)sender {
    NSDocumentController *controller = NSDocumentController.sharedDocumentController;
    NSError *error = nil;
    NSDocument *document = [controller openUntitledDocumentAndDisplay:NO error:&error];
    if (!document) {
        if (error) [NSApp presentError:error];
        return;
    }
    document.fileType = CTMarkdownType;
    [document makeWindowControllers];
    [(CTTextDocument *)document editor].markdownMode = YES;
    [document showWindows];
}
// AppKit reads the app-specific language preference when launching. Removing
// the local override returns to the user's ordered list of system languages.
- (void)changeLanguage:(NSPopUpButton *)sender {
    NSString *code=sender.selectedItem.representedObject;
    if (code.length) [NSUserDefaults.standardUserDefaults setObject:@[code] forKey:@"AppleLanguages"];
    else [NSUserDefaults.standardUserDefaults removeObjectForKey:@"AppleLanguages"];
}
- (void)refreshSettings {
    if (!self.settingsWindow) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSInteger theme = [defaults integerForKey:@"Appearance"];
    NSString *identifier=NSBundle.mainBundle.bundleIdentifier;
    NSArray *override=identifier ? [defaults persistentDomainForName:identifier][@"AppleLanguages"] : nil;
    NSInteger index=[override isKindOfClass:NSArray.class] && override.count ?
        [self.languageControl indexOfItemWithRepresentedObject:override.firstObject] : 0;
    [self.languageControl selectItemAtIndex:MAX(0,index)];
    self.themeControl.selectedSegment = theme >= 0 && theme <= 2 ? theme : 0;
    NSInteger width = [defaults integerForKey:CTTabWidthKey];
    self.widthControl.selectedSegment = width == 2 ? 0 : width == 8 ? 2 : 1;
    self.wrapControl.state = [defaults boolForKey:CTDisableLineWrapKey] ? NSControlStateValueOff : NSControlStateValueOn;
    NSUInteger count = CTDefaultMetadata(defaults).count;
    self.metadataSummary.stringValue = count ? [NSString stringWithFormat:CTLocalized(@"%lu of 20 fields set"), count] : CTLocalized(@"No default values");
}
- (IBAction)editDefaultMetadata:(id)sender {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    CTShowMetadata(self.settingsWindow, nil, nil, nil, (CTTextFormat){0},
        CTDefaultMetadata(defaults), ^(NSDictionary *values) {
            if (values.count) [defaults setObject:values forKey:CTDefaultMetadataKey];
            else [defaults removeObjectForKey:CTDefaultMetadataKey];
            [self refreshSettings];
        });
}
- (void)toggleGeneral:(NSSwitch *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.state==NSControlStateValueOn forKey:sender.identifier];
    if ([sender.identifier isEqual:@"AutomaticName"])
        for (CTTextDocument *doc in NSDocumentController.sharedDocumentController.documents) [doc updateAutomaticName];
}
- (IBAction)showSettings:(id)sender {
    if (!self.settingsWindow) {
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,560,540)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.settingsWindow = window;
        window.releasedWhenClosed = NO;
        window.title = CTLocalized(@"Settings");
        window.tabbingMode = NSWindowTabbingModeDisallowed;
        [window center];
        NSView *root = window.contentView;
        NSTextField *(^label)(NSString *, CGFloat, BOOL) = ^NSTextField *(NSString *title, CGFloat y, BOOL heading) {
            NSTextField *field = [NSTextField labelWithString:title];
            field.frame = NSMakeRect(heading ? 24 : 38, y, heading ? 510 : 260, 20);
            if (heading) {
                field.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
                field.textColor = NSColor.labelColor;
            }
            [root addSubview:field];
            return field;
        };
        label(CTLocalized(@"General"), 502, YES);
        label(CTLocalized(@"Language"), 463, NO);
        self.languageControl=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(235,457,295,30) pullsDown:NO];
        self.languageControl.accessibilityLabel=CTLocalized(@"Language");
        [self.languageControl addItemWithTitle:CTLocalized(@"System Default")];
        [self.languageControl.menu addItem:NSMenuItem.separatorItem];
        for (NSArray *lang in @[@[@"de",@"Deutsch"], @[@"en",@"English"], @[@"es",@"Español"],
                @[@"fr",@"Français"], @[@"it",@"Italiano"], @[@"pt-BR",@"Português (Brasil)"],
                @[@"ru",@"Русский"], @[@"zh-Hans",@"简体中文"], @[@"ja",@"日本語"], @[@"ko",@"한국어"]]) {
            [self.languageControl addItemWithTitle:lang[1]];
            self.languageControl.lastItem.representedObject=lang[0];
        }
        self.languageControl.target=self;
        self.languageControl.action=@selector(changeLanguage:);
        [root addSubview:self.languageControl];
        NSTextField *hint=label(CTLocalized(@"Language changes take effect after relaunch."),433,NO);
        hint.frame=NSMakeRect(38,433,490,20);
        hint.font=[NSFont systemFontOfSize:12];
        hint.textColor=NSColor.secondaryLabelColor;
        void (^option)(NSString *,NSString *,CGFloat)=^(NSString *title, NSString *key, CGFloat y) {
            NSTextField *caption=label(title,y,NO);
            caption.frame=NSMakeRect(38,y,428,20);
            NSSwitch *control=[[NSSwitch alloc] initWithFrame:NSMakeRect(479,y-3,40,26)];
            control.identifier=key;
            control.accessibilityLabel=title;
            control.state=[NSUserDefaults.standardUserDefaults boolForKey:key];
            control.target=self;
            control.action=@selector(toggleGeneral:);
            [root addSubview:control];
        };
        option(CTLocalized(@"Restore cursor and scroll position"),@"RememberPosition",390);
        option(CTLocalized(@"Use the first line as the tab name"),@"AutomaticName",350);
        NSBox *generalDivider=[[NSBox alloc] initWithFrame:NSMakeRect(24,329,512,1)];
        generalDivider.boxType=NSBoxSeparator;
        [root addSubview:generalDivider];
        label(CTLocalized(@"Editor"), 299, YES);
        label(CTLocalized(@"Appearance"), 259, NO);
        label(CTLocalized(@"Tab width"), 213, NO);
        label(CTLocalized(@"Wrap lines"), 165, NO);
        self.themeControl = [NSSegmentedControl segmentedControlWithLabels:@[CTLocalized(@"System"), CTLocalized(@"Light"), CTLocalized(@"Dark")]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(setTheme:)];
        self.widthControl = [NSSegmentedControl segmentedControlWithLabels:@[CTLocalized(@"2 spaces"), CTLocalized(@"4 spaces"), CTLocalized(@"8 spaces")]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(setTabWidth:)];
        self.themeControl.accessibilityLabel = CTLocalized(@"Appearance");
        self.widthControl.accessibilityLabel = CTLocalized(@"Tab width");
        self.themeControl.frame = NSMakeRect(206,253,320,30);
        self.widthControl.frame = NSMakeRect(206,207,320,30);
        [root addSubview:self.themeControl];
        [root addSubview:self.widthControl];
        self.wrapControl = [[NSSwitch alloc] initWithFrame:NSMakeRect(479,162,40,26)];
        self.wrapControl.accessibilityLabel = CTLocalized(@"Wrap lines");
        self.wrapControl.target = self;
        self.wrapControl.action = @selector(toggleLineWrapping:);
        [root addSubview:self.wrapControl];
        NSBox *separator = [[NSBox alloc] initWithFrame:NSMakeRect(24,141,512,1)];
        separator.boxType = NSBoxSeparator;
        [root addSubview:separator];
        label(CTLocalized(@"New Documents"), 104, YES);
        label(CTLocalized(@"Default metadata"), 70, NO);
        self.metadataSummary = label(@"", 49, NO);
        self.metadataSummary.textColor = NSColor.secondaryLabelColor;
        self.metadataSummary.font = [NSFont systemFontOfSize:12];
        NSButton *edit = [NSButton buttonWithTitle:CTLocalized(@"Edit Defaults…") target:self action:@selector(editDefaultMetadata:)];
        edit.frame = NSMakeRect(336,55,190,34);
        [root addSubview:edit];
        NSTextField *note = label(CTLocalized(@"Existing documents keep their own metadata."), 17, NO);
        note.frame = NSMakeRect(38,17,490,20);
        note.textColor = NSColor.secondaryLabelColor;
        note.font = [NSFont systemFontOfSize:12];
    }
    [self refreshSettings];
    [self.settingsWindow makeKeyAndOrderFront:nil];
}
- (void)applyTheme:(NSInteger)theme {
    NSAppearance *appearance = nil;
    if (theme == 1) appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    else if (theme == 2) appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    NSApp.appearance = appearance;
    for (CTTextDocument *document in NSDocumentController.sharedDocumentController.documents) {
        [document.editor setEditorAppearance:appearance];
    }
}
- (IBAction)setTheme:(NSMenuItem *)sender {
    NSInteger theme = sender == (id)self.themeControl ? self.themeControl.selectedSegment : sender.tag;
    [NSUserDefaults.standardUserDefaults setInteger:theme forKey:@"Appearance"];
    [self applyTheme:theme];
    [self refreshSettings];
}
- (IBAction)setTabWidth:(NSSegmentedControl *)sender {
    [NSUserDefaults.standardUserDefaults setInteger:(2 << sender.selectedSegment) forKey:CTTabWidthKey];
    for (CTTextDocument *document in NSDocumentController.sharedDocumentController.documents) {
        [document.editor updateTabWidth];
    }
}
- (IBAction)toggleLineWrapping:(id)sender {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:![defaults boolForKey:CTDisableLineWrapKey] forKey:CTDisableLineWrapKey];
    [self refreshSettings];
    for (CTTextDocument *document in NSDocumentController.sharedDocumentController.documents) {
        [document.editor updateLineWrapping];
    }
}
- (void)toggleFollow:(id)sender {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    [d setBool:![d boolForKey:@"DisableHorizontalFollow"] forKey:@"DisableHorizontalFollow"];
}
- (void)toggleNumbers:(id)sender {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    [d setBool:![d boolForKey:@"LineNumbers"] forKey:@"LineNumbers"];
    for (CTTextDocument *doc in NSDocumentController.sharedDocumentController.documents) [doc.editor updateNumbers];
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action==@selector(toggleFollow:)) {
        item.state=![NSUserDefaults.standardUserDefaults boolForKey:@"DisableHorizontalFollow"];
        return [NSUserDefaults.standardUserDefaults boolForKey:CTDisableLineWrapKey];
    }
    if (item.action==@selector(toggleNumbers:)) item.state=[NSUserDefaults.standardUserDefaults boolForKey:@"LineNumbers"];
    if (item.action == @selector(toggleLineWrapping:)) {
        item.state = [NSUserDefaults.standardUserDefaults boolForKey:CTDisableLineWrapKey] ? NSControlStateValueOff : NSControlStateValueOn;
    }
    if (item.action == @selector(setTheme:)) {
        item.state = item.tag == [NSUserDefaults.standardUserDefaults integerForKey:@"Appearance"] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return YES;
}
- (IBAction)showHelp:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"BetterTextEdit";
    alert.informativeText = [NSString stringWithFormat:@"%@\n%@ → %@\n%@\n\n⌘⇧M   %@\n⌃Tab   %@\n⌘+   %@\n⌘−   %@\n⌘V   %@\n⌘⇧V   %@",
        CTLocalized(@"New documents use UTF-8."), CTLocalized(@"File"), CTLocalized(@"Reopen with Encoding"),
        CTLocalized(@"Choose File > Save and select UTF-8 to keep every character."),
        CTLocalized(@"Markdown WYSIWYG"), CTLocalized(@"Show Next Tab"), CTLocalized(@"Zoom In"),
        CTLocalized(@"Zoom Out"), CTLocalized(@"Paste"), CTLocalized(@"Paste as Markdown")];
    if (NSApp.keyWindow) [alert beginSheetModalForWindow:NSApp.keyWindow completionHandler:nil];
    else [alert runModal];
}
@end

int ct_app_run(void) {
    NSApplication *application;
    // NSApplication's delegate reference is weak. Keep it alive while the
    // startup pool drains and throughout the event loop.
    __attribute__((objc_precise_lifetime)) CTApplicationDelegate *delegate;
    @autoreleasepool {
        application = NSApplication.sharedApplication;
        if (application.activationPolicy != NSApplicationActivationPolicyRegular)
            [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        delegate = [[CTApplicationDelegate alloc] init];
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        for (NSUInteger index = 1; index < args.count; index++) {
            NSString *argument = args[index];
            if ([argument hasPrefix:@"-"]) continue;
            if ([[NSFileManager defaultManager] fileExistsAtPath:argument]) [paths addObject:argument];
        }
        delegate.launchPaths = paths;
        application.delegate = delegate;
        CTBuildMenu(delegate);
        (void)NSDocumentController.sharedDocumentController;
    }
    @autoreleasepool {
        [application run];
    }
    return 0;
}
