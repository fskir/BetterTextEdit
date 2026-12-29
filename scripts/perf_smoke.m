#import "core.h"
#import "Editor.h"
#import <AppKit/AppKit.h>

#define CHECK(x) do { if (!(x)) { NSLog(@"failed %d at step %d: %@",__LINE__,step,ed.sourceText); exit(1); } } while (0)
static int step;
static void checkFull(CTEditor *ed) {
    step++;
    CTEditor *full = [[CTEditor alloc] initWithSourceText:ed.sourceText];
    full.markdownMode = YES;
    NSTextView *a=ed.textView, *b=full.textView;
    CHECK([a.string isEqualToString:b.string]);
    CHECK([a.textStorage isEqualToAttributedString:b.textStorage]);
    NSData *x=[a valueForKey:@"codeSpans"], *y=[b valueForKey:@"codeSpans"];
    CHECK(x.length==y.length);
    // Compare the three fields, ignoring struct padding.
    for (NSUInteger i=0;i<x.length;i+=sizeof(CTSpan)) {
        const CTSpan *u=(const CTSpan *)((const char *)x.bytes+i);
        const CTSpan *v=(const CTSpan *)((const char *)y.bytes+i);
        CHECK(u->location==v->location && u->length==v->length && u->style==v->style);
    }
    CHECK(NSMaxRange(a.selectedRange)<=a.string.length);
    CHECK([ed.sourceData isEqual:[full.sourceText dataUsingEncoding:NSUTF8StringEncoding]]);
}
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSArray *fixtures=@[@"", @"**привет** e\u0301 😀\r\n**two**\nend", @"# Heading\n\n[one][id]\n\n[id]: https://a.b\n",
            @"```rs\n*bold*\n```\n\n> x\n", @"- **one**\n  - two\n\n~~~\nopen\n",
            @"one \n---\n\n***word*** [**x**](a)\n\n## title\n", @"**unfinished\n\ninline `code`\n\n\n",
            @"я\u2028X\n\n\tа\r\n[Э](y) ~~s~~\n", @"👩‍💻 **bold** 👩‍💻\n\n> x\n",
            @"| A | B |\n| --- | ---: |\n| tea | 3 |\n\nother\n\n| C | D |\n| --- | ---: |\n| coffee | 4 |",
            @"preamble\r\n\r\nA | B\r\n:--- | ---:\r\nx | y\r\ncat | dog\r\n",
            @"# Title\r\n\r\n| Русский | 日本語 |\n| --- | --- |\n| 👋 | **word** |\n\n`inline`\n"];
        NSArray *input=@[@"я",@"a",@"**",@"\n",@"```\n",@"",@"👋",@"# ",@"\r\n",@"*",@"",@"\u0301",@"\n---\n",@"[id]: z\n"];
        uint32_t seed=718;
        for (NSString *s in fixtures) @autoreleasepool {
            CTEditor *ed=[[CTEditor alloc] initWithSourceText:s];
            ed.markdownMode=YES;
            NSUndoManager *undo=ed.editorUndoManager;
            undo.groupsByEvent=NO;
            for (NSUInteger i=0;i<80;i++) @autoreleasepool {
                NSTextView *tv=ed.textView;
                NSString *before=ed.sourceText;
                NSString *v=input[i%input.count];
                NSUInteger n=tv.string.length;
                seed=1664525*seed+1013904223;
                NSUInteger pos=i%7==0 ? n : i%5==0 ? 0 : seed%(n+1);
                NSRange r=pos==n ? NSMakeRange(n,0) : [tv.string rangeOfComposedCharacterSequenceAtIndex:pos];
                if (v.length && i%4) r.length=0;
                tv.selectedRange=r;
                [undo beginUndoGrouping];
                [tv insertText:v replacementRange:r];
                [undo endUndoGrouping];
                checkFull(ed);
                NSString *after=ed.sourceText;
                if ([before isEqual:after]) continue;
                // Independently apply the edit to a fresh Rust model and
                // compare exported bytes, including any retained delimiters.
                NSData *inputBytes=[before dataUsingEncoding:NSUTF8StringEncoding];
                NSData *replacement=[v dataUsingEncoding:NSUTF8StringEncoding];
                CTDocument *model=ct_document_new(inputBytes.bytes,inputBytes.length);
                size_t cursor, length;
                CHECK(ct_document_edit(model,true,r.location,r.length,replacement.bytes,replacement.length,&cursor));
                const uint8_t *bytes=ct_source_bytes(model,&length);
                CHECK([ed.sourceData isEqual:[NSData dataWithBytes:bytes length:length]]);
                ct_document_free(model);
                if (i%9==0) {
                    CHECK([ed releaseEditorView]);
                    [ed restoreEditorView];
                    checkFull(ed);
                }
                [undo undo];
                CHECK([ed.sourceText isEqual:before]);
                checkFull(ed);
                [undo redo];
                CHECK([ed.sourceText isEqual:after]);
                checkFull(ed);
                if (i%11==0) {
                    ed.markdownMode=NO;
                    CHECK([ed.textView.string isEqual:after]);
                    ed.markdownMode=YES;
                    checkFull(ed);
                }
            }
        }
        printf("PASS %d comparisons with full projection, attributes, code spans and source bytes\n",step);
    }
}
