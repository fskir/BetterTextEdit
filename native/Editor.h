#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const CTTabWidthKey;
FOUNDATION_EXPORT NSString *const CTDisableLineWrapKey;

@interface CTEditor : NSViewController
- (instancetype)initWithSourceData:(NSData *)data;
- (instancetype)initWithSourceText:(NSString *)text;
@property (nonatomic, readonly) NSData *sourceData;
@property (nonatomic, readonly) NSString *sourceText;
@property (nonatomic, readonly) NSTextView *textView;
@property (nonatomic, readonly, getter=isEditorViewLoaded) BOOL editorViewLoaded;
- (BOOL)releaseEditorView;
- (NSTextView *)restoreEditorView;
- (NSTextView *)displayView;
@property (nonatomic, readonly) NSUndoManager *editorUndoManager;
@property (nonatomic) BOOL markdownMode;
@property(nonatomic, copy, nullable) NSArray<NSNumber *> *foldedHeadings;
@property (nonatomic, copy, nullable) void (^changeHandler)(void);
@property (nonatomic, readonly) NSDictionary<NSNumber *, NSNumber *> *paragraphAlignments;
- (void)restoreParagraphAlignments:(nullable NSDictionary<NSNumber *, NSNumber *> *)styles;
@property(nonatomic, copy) NSDictionary<NSString *, NSNumber *> *scripts;
- (void)changeScript:(NSMenuItem *)item;
- (void)replaceSourceText:(NSString *)text;
- (void)transformVisible:(NSString *(^)(NSString *, BOOL))transform;
- (void)setEditorAppearance:(nullable NSAppearance *)appearance;
- (void)refreshTypingMode;
- (void)updateTabWidth;
- (NSDictionary *)readingPosition;
- (void)restoreReadingPosition:(NSDictionary *)position;
- (void)updateStatusBar;
- (NSString *)searchText;
- (nullable NSDictionary *)prepareLiteralReplacement:(NSString *)literal with:(NSString *)value
    inText:(NSString *)text range:(NSRange)range count:(NSUInteger)count;
- (nullable NSDictionary *)prepareSearchReplacementInText:(NSString *)text
        ranges:(NSArray<NSValue *> *)ranges replacements:(NSArray<NSString *> *)replacements
        deadline:(uint64_t)deadline;
- (void)applySearchReplacement:(NSDictionary *)prepared;
- (void)updateNumbers;
- (void)updateLineWrapping;
- (IBAction)toggleMarkdown:(nullable id)sender;
- (IBAction)zoomIn:(nullable id)sender;
- (IBAction)zoomOut:(nullable id)sender;
- (IBAction)resetZoom:(nullable id)sender;
- (IBAction)pasteStyled:(nullable id)sender;
- (IBAction)toggleBold:(nullable id)sender;
- (IBAction)toggleItalic:(nullable id)sender;
- (IBAction)toggleCode:(nullable id)sender;
- (IBAction)toggleStrike:(nullable id)sender;
- (IBAction)toggleHeading:(nullable id)sender;
- (IBAction)toggleQuote:(nullable id)sender;
- (IBAction)toggleList:(nullable id)sender;
@end

NS_ASSUME_NONNULL_END
