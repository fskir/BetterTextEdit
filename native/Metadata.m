#import "Localization.h"
#import "Metadata.h"
#import <sys/xattr.h>

static const char *CTMetadataKey = "com.cooltextedit.metadata.v1";
static const NSUInteger CTMaxMetadataSize = 65536;

static NSData *CTMetadataData(NSDictionary *values) {
    return [NSPropertyListSerialization dataWithPropertyList:values format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
}

NSDictionary *CTReadMetadata(NSURL *url) {
    if (!url.isFileURL) return @{};
    ssize_t size = getxattr(url.fileSystemRepresentation, CTMetadataKey, NULL, 0, 0, 0);
    if (size <= 0 || size > (ssize_t)CTMaxMetadataSize) return @{};
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (getxattr(url.fileSystemRepresentation, CTMetadataKey, data.mutableBytes, size, 0, 0) != size) return @{};
    NSDictionary *fields = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
    if (![fields isKindOfClass:NSDictionary.class]) return @{};
    for (id key in fields)
        if (![key isKindOfClass:NSString.class] || ![fields[key] isKindOfClass:NSString.class]) return @{};
    return fields;
}

BOOL CTWriteMetadata(NSURL *url, NSDictionary *values) {
    if (!url.isFileURL) return NO;
    if (!values.count) return removexattr(url.fileSystemRepresentation, CTMetadataKey, 0) == 0 || errno == ENOATTR;
    NSData *data = CTMetadataData(values);
    return data.length && data.length <= CTMaxMetadataSize &&
        setxattr(url.fileSystemRepresentation, CTMetadataKey, data.bytes, data.length, 0, 0) == 0;
}

@interface CTMetadataPanel : NSPanel
@property(nonatomic,strong) NSMutableDictionary<NSString *, NSTextField *> *fields;
@property(nonatomic,strong) NSTextField *hint;
@end

@implementation CTMetadataPanel
- (void)cancelOperation:(id)sender { [self.sheetParent endSheet:self returnCode:NSModalResponseCancel]; }
- (void)clearFields:(id)sender {
    [self makeFirstResponder:nil];
    for (NSTextField *field in self.fields.objectEnumerator) field.stringValue = @"";
    self.hint.stringValue = CTLocalized(@"Apply to clear all editable fields. Cancel keeps the previous values.");
}
- (NSDictionary *)values {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *key in self.fields) {
        NSString *value = self.fields[key].stringValue;
        if (value.length) values[key] = value;
    }
    return values;
}
- (void)accept:(id)sender {
    [self makeFirstResponder:nil];
    if (CTMetadataData(self.values).length > CTMaxMetadataSize) {
        self.hint.stringValue = CTLocalized(@"Metadata exceeds 64 KB. Shorten the entries before applying.");
        return;
    }
    [self.sheetParent endSheet:self returnCode:NSModalResponseOK];
}
@end

static NSTextField *CTLabel(NSView *view, NSString *string, NSRect frame) {
    NSTextField *label = [NSTextField labelWithString:string];
    label.frame = frame;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.textColor = NSColor.secondaryLabelColor;
    [view addSubview:label];
    return label;
}

static NSUInteger CTWords(NSString *text) {
    __block NSUInteger words = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0,text.length) options:NSStringEnumerationByWords | NSStringEnumerationSubstringNotRequired
        usingBlock:^(NSString *s, NSRange r, NSRange enclosing, BOOL *stop) { words++; }];
    return words;
}

static NSArray *CTFileInfo(NSURL *url, NSString *text, CTTextFormat format) {
    NSDictionary *info = [url resourceValuesForKeys:@[NSURLFileSizeKey, NSURLCreationDateKey, NSURLContentModificationDateKey, NSURLTagNamesKey] error:NULL];
    NSDateFormatter *date = [NSDateFormatter new];
    date.dateStyle = NSDateFormatterMediumStyle;
    date.timeStyle = NSDateFormatterShortStyle;
    NSUInteger words = CTWords(text);
    __block NSUInteger paragraphs = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0,text.length) options:NSStringEnumerationByParagraphs | NSStringEnumerationSubstringNotRequired
        usingBlock:^(NSString *s, NSRange r, NSRange enclosing, BOOL *stop) { paragraphs++; }];
    NSString *tags = [info[NSURLTagNamesKey] componentsJoinedByString:@", "];
    return @[
        @[CTLocalized(@"Location"), url.path ?: CTLocalized(@"Not saved yet")],
        @[CTLocalized(@"Size on disk"), info[NSURLFileSizeKey] ? [NSByteCountFormatter stringFromByteCount:[info[NSURLFileSizeKey] longLongValue] countStyle:NSByteCountFormatterCountStyleFile] : @"—"],
        @[CTLocalized(@"Created"), [date stringFromDate:info[NSURLCreationDateKey]] ?: @"—"],
        @[CTLocalized(@"Modified"), [date stringFromDate:info[NSURLContentModificationDateKey]] ?: @"—"],
        @[CTLocalized(@"Finder tags"), tags.length ? tags : @"—"],
        @[CTLocalized(@"Encoding"), [[NSString localizedNameOfStringEncoding:format.encoding] stringByAppendingString:format.bomLength ? @" · BOM" : @""]],
        @[CTLocalized(@"Current text"), [NSString stringWithFormat:CTLocalized(@"%lu words   ·   %lu paragraphs"), words, paragraphs]]
    ];
}

void CTShowMetadata(NSWindow *parent, NSString *name, NSURL *url, NSString *text,
                    CTTextFormat format, NSDictionary *values, void (^apply)(NSDictionary *)) {
    if (!parent || parent.attachedSheet) return;
    CTMetadataPanel *panel = [[CTMetadataPanel alloc] initWithContentRect:NSMakeRect(0,0,600,490)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    panel.fields = [NSMutableDictionary dictionary];
    NSView *root = panel.contentView;
    NSTextField *heading = CTLabel(root, name ? [CTLocalized(@"Metadata") stringByAppendingFormat:@"  ·  %@",name] : CTLocalized(@"Default Metadata"), NSMakeRect(24,444,552,24));
    heading.font = [NSFont boldSystemFontOfSize:17];
    heading.textColor = NSColor.labelColor;
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(18,96,564,340)];
    [root addSubview:tabs];
    NSMutableArray *pages = [@[
        @[@"Description", @[@"Title", @"Subject", @"Description", @"Keywords", @"Category", @"Language", @"Source URL"]],
        @[@"Authorship", @[@"Author", @"Coauthors", @"Organization", @"Contact", @"Copyright", @"License"]],
        @[@"Workflow", @[@"Project", @"Status", @"Version", @"Owner", @"Priority", @"Due date", @"Comment"]],
    ] mutableCopy];
    if (name) [pages addObject:@[@"File Info", CTFileInfo(url, text, format)]];
    else [pages exchangeObjectAtIndex:0 withObjectAtIndex:1];
    for (NSArray *page in pages) {
        NSTabViewItem *tab = [[NSTabViewItem alloc] initWithIdentifier:page[0]];
        tab.label = CTLocalized(page[0]);
        NSView *view = [[NSView alloc] initWithFrame:tabs.contentRect];
        tab.view = view;
        [tabs addTabViewItem:tab];
        CGFloat y = NSHeight(view.bounds) - 48;
        for (id row in page[1]) {
            BOOL readOnly = [row isKindOfClass:NSArray.class];
            NSString *key = readOnly ? row[0] : row;
            CTLabel(view, readOnly ? key : CTLocalized(key), NSMakeRect(6,y+3,158,20)).alignment = NSTextAlignmentRight;
            NSRect frame = NSMakeRect(176,y,NSWidth(view.bounds)-198,26);
            if (readOnly) {
                NSTextField *label = CTLabel(view, row[1], NSOffsetRect(frame,0,-3));
                label.textColor = NSColor.labelColor;
                label.selectable = YES;
                label.toolTip = row[1];
            } else {
                NSTextField *field = [NSTextField textFieldWithString:[values[key] isKindOfClass:NSString.class] ? values[key] : @""];
                field.frame = frame;
                field.accessibilityLabel = CTLocalized(key);
                field.bezelStyle = NSTextFieldRoundedBezel;
                field.usesSingleLineMode = YES;
                field.placeholderString = @{@"Keywords":CTLocalized(@"Separate with commas"), @"Source URL":@"https://",
                    @"Status":CTLocalized(@"Draft, in review, final…"), @"Due date":CTLocalized(@"YYYY-MM-DD")}[key];
                panel.fields[key] = field;
                [view addSubview:field];
            }
            y -= 37;
        }
    }
    panel.hint = CTLabel(root, name ? CTLocalized(@"Saved with the document as extended attributes. Some services may strip them.") : CTLocalized(@"Only new documents inherit these fields. Existing files stay unchanged."), NSMakeRect(25,53,550,37));
    panel.hint.maximumNumberOfLines = 2;
    panel.hint.lineBreakMode = NSLineBreakByWordWrapping;
    panel.hint.font = [NSFont systemFontOfSize:12];
    for (NSArray *spec in @[@[CTLocalized(@"Clear Fields"), @"clearFields:", @20, @180, @""],
                            @[CTLocalized(@"Cancel"), @"cancelOperation:", @376, @98, @"\e"],
                            @[CTLocalized(@"Apply"), @"accept:", @478, @102, @"\r"]]) {
        NSButton *button = [NSButton buttonWithTitle:spec[0] target:panel action:NSSelectorFromString(spec[1])];
        button.frame = NSMakeRect([spec[2] doubleValue],16,[spec[3] doubleValue],34);
        button.keyEquivalent = spec[4];
        [root addSubview:button];
    }
    panel.initialFirstResponder = panel.fields[name ? @"Title" : @"Author"];
    [parent beginSheet:panel completionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK) apply(panel.values);
    }];
}

static NSArray<NSNumber *> *CTCounts(NSString *text) {
    __block NSUInteger characters = 0, nonspace = 0;
    NSCharacterSet *breaks = NSCharacterSet.newlineCharacterSet;
    NSCharacterSet *spaces = NSCharacterSet.whitespaceCharacterSet;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
        options:NSStringEnumerationByComposedCharacterSequences | NSStringEnumerationSubstringNotRequired
        usingBlock:^(NSString *s, NSRange r, NSRange enclosing, BOOL *stop) {
            unichar c = [text characterAtIndex:r.location];
            if ([breaks characterIsMember:c]) return;
            characters++;
            if (![spaces characterIsMember:c]) nonspace++;
        }];
    return @[@(CTWords(text)), @(characters), @(nonspace)];
}

@interface CTCountPanel : NSPanel
@end
@implementation CTCountPanel
- (void)cancelOperation:(id)sender { [self.sheetParent endSheet:self]; }
@end

void CTShowWordCount(NSTextView *view) {
    NSWindow *parent = view.window;
    if (!parent || parent.attachedSheet) return;
    NSString *text = view.string;
    NSArray *total = CTCounts(text);
    NSMutableArray *parts = [NSMutableArray array];
    for (NSValue *value in view.selectedRanges) {
        if (value.rangeValue.length) [parts addObject:[text substringWithRange:value.rangeValue]];
    }
    NSArray *selected = parts.count ? CTCounts([parts componentsJoinedByString:@"\n"]) : nil;
    CTCountPanel *panel = [[CTCountPanel alloc] initWithContentRect:NSMakeRect(0, 0, 510, 234)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    NSView *root = panel.contentView;
    NSTextField *title = CTLabel(root, CTLocalized(@"Word Count"), NSMakeRect(24, 186, 380, 26));
    title.font = [NSFont boldSystemFontOfSize:18];
    title.textColor = NSColor.labelColor;
    NSArray *labels = @[CTLocalized(@"Words"), CTLocalized(@"Characters"), CTLocalized(@"Characters excluding spaces")];
    for (NSUInteger i = 0; i < labels.count; i++) {
        CGFloat y = 145 - 34 * i;
        CTLabel(root, labels[i], NSMakeRect(24, y, 241, 21));
        NSString *count = [NSNumberFormatter localizedStringFromNumber:total[i] numberStyle:NSNumberFormatterDecimalStyle];
        if (selected) count = [NSString stringWithFormat:CTLocalized(@"%@ of %@"),
            [NSNumberFormatter localizedStringFromNumber:selected[i] numberStyle:NSNumberFormatterDecimalStyle], count];
        NSTextField *value = CTLabel(root, count, NSMakeRect(268, y, 218, 21));
        value.alignment = NSTextAlignmentRight;
        value.font = [NSFont monospacedDigitSystemFontOfSize:14 weight:NSFontWeightMedium];
        value.textColor = NSColor.labelColor;
        value.selectable = YES;
        value.toolTip = count;
    }
    NSButton *done = [NSButton buttonWithTitle:CTLocalized(@"Done") target:panel action:@selector(cancelOperation:)];
    done.frame = NSMakeRect(368, 16, 122, 34);
    done.keyEquivalent = @"\r";
    [root addSubview:done];
    [parent beginSheet:panel completionHandler:nil];
}
