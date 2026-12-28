#ifndef COOLTEXTEDIT_CORE_H
#define COOLTEXTEDIT_CORE_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CTDocument CTDocument;
typedef struct CTSpan {
    size_t location;
    size_t length;
    uint32_t style;
} CTSpan;

enum {
    CT_STYLE_BOLD = 1, CT_STYLE_ITALIC = 2, CT_STYLE_CODE = 4,
    CT_STYLE_STRIKE = 8, CT_STYLE_HEADING1 = 16, CT_STYLE_HEADING2 = 32,
    CT_STYLE_HEADING3 = 64, CT_STYLE_HEADING4 = 128, CT_STYLE_HEADING5 = 256,
    CT_STYLE_HEADING6 = 512, CT_STYLE_QUOTE = 1024, CT_STYLE_LINK = 2048,
    CT_STYLE_LIST = 4096, CT_STYLE_CODE_BLOCK = 8192
};

/* The input is copied. Invalid UTF-8 returns NULL. All document operations
 * must run sequentially on the document's owning thread. */
CTDocument *ct_document_new(const uint8_t *bytes, size_t len);
void ct_document_free(CTDocument *doc);
/* Returned strings include a trailing NUL; len excludes this terminator.
 * Embedded NUL is supported. Release returned strings with ct_string_free. */
char *ct_document_source(CTDocument *doc, size_t *len);
char *ct_document_projection(CTDocument *doc, bool markdown, size_t *len);
void ct_string_free(char *bytes, size_t len);
/* Byte buffers are borrowed, read-only and not NUL terminated. Do not retain
 * them beyond the next mutation, projection update or document free.
 * ct_projection_bytes prepares the Markdown projection. */
const uint8_t *ct_source_bytes(const CTDocument *doc, size_t *len);
const uint8_t *ct_projection_bytes(CTDocument *doc, size_t *len);
/* Projection offsets/lengths are UTF-16 code units. A final zero-length code
 * block span marks the extra editable line of an open fence. Borrowed until mutation. */
const CTSpan *ct_document_spans(const CTDocument *doc, size_t *count);
/* Number of visible source ranges in the current Markdown projection.
 * With capacity >= count, writes count pairs of UTF-16 (location, length).
 * Pass NULL, 0 to query the count. */
size_t ct_visible_ranges(const CTDocument *doc, size_t *pairs, size_t capacity);
/* Text to append to exit an open top-level fence at EOF, or NULL.
 * The current Markdown projection must already exist. Free with ct_string_free. */
char *ct_document_fence_exit_suffix(const CTDocument *doc, size_t *len);
bool ct_document_edit(CTDocument *doc, bool markdown, size_t location, size_t length,
                      const uint8_t *replacement, size_t replacement_len, size_t *cursor);
/* Exact pre-edit source range and inserted length in UTF-16 units for the
 * last successful Markdown edit. Failed edits and formatting invalidate it. */
bool ct_last_edit(const CTDocument *doc, size_t *loc, size_t *removed, size_t *inserted);
/* Translate a selection between source and Markdown view. */
bool ct_document_map_selection(CTDocument *doc, bool from_markdown, bool to_markdown,
                               size_t *location, size_t *length);
bool ct_document_format(CTDocument *doc, bool markdown, size_t location, size_t length,
                        uint32_t style, size_t *new_loc, size_t *new_len);
#ifdef __cplusplus
}
#endif
#endif
