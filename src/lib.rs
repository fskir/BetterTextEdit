use pulldown_cmark::{CodeBlockKind, Event, Options, Parser, Tag};
use std::ffi::c_char;
use std::ops::Range;

const BOLD: u32 = 1;
const ITALIC: u32 = 2;
const CODE: u32 = 4;
const STRIKE: u32 = 8;
const HEADING1: u32 = 16;
const QUOTE: u32 = 1024;
const LINK: u32 = 2048;
const LIST: u32 = 4096;
const CODE_BLOCK: u32 = 8192;

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CTSpan {
    location: usize,
    length: usize,
    style: u32,
}

#[derive(Debug)]
struct Segment {
    source: Range<usize>,
    display: Range<usize>,
}

#[derive(Default)]
struct Projection {
    text: String,
    segments: Vec<Segment>,
    spans: Vec<CTSpan>,
    inline_wrappers: Vec<(Range<usize>, Range<usize>, u32)>,
    terminal_fence: bool,
    open_fence_start: Option<usize>,
}

struct Frame {
    range: Range<usize>,
    children: Option<Range<usize>>,
    style: u32,
    hide_edges: bool,
    inline: bool,
    fenced: bool,
}

impl Frame {
    fn new(tag: Tag<'_>, range: Range<usize>) -> Self {
        let (style, hide_edges, inline, fenced) = match tag {
            Tag::Strong => (BOLD, true, true, false),
            Tag::Emphasis => (ITALIC, true, true, false),
            Tag::Strikethrough => (STRIKE, true, true, false),
            Tag::Heading { level, .. } => (HEADING1 << (level as u32 - 1), true, false, false),
            Tag::Link { .. } => (LINK, true, true, false),
            Tag::BlockQuote(_) => (QUOTE, true, false, false),
            Tag::CodeBlock(kind) => (
                CODE_BLOCK,
                true,
                false,
                matches!(kind, CodeBlockKind::Fenced(_)),
            ),
            Tag::Item => (LIST, false, false, false),
            _ => (0, false, false, false),
        };
        Self {
            range,
            children: None,
            style,
            hide_edges,
            inline,
            fenced,
        }
    }

    fn child(&mut self, range: &Range<usize>) {
        if let Some(children) = &mut self.children {
            children.start = children.start.min(range.start);
            children.end = children.end.max(range.end);
        } else {
            self.children = Some(range.clone());
        }
    }
}

fn utf16_len(value: &str) -> usize {
    // A validated UTF-8 scalar contributes one unit at its leading byte,
    // plus one more for four-byte scalars (a UTF-16 surrogate pair).
    value
        .bytes()
        .map(|b| usize::from((b as i8) >= -64) + usize::from(b >= 0xf0))
        .sum()
}

fn byte_at_utf16(value: &str, position: usize) -> Option<usize> {
    if position == 0 {
        return Some(0);
    }
    if position > value.len() {
        return None;
    }
    if value.as_bytes()[..position].is_ascii() {
        return Some(position);
    }
    let mut offset = 0;
    for (byte, ch) in value.char_indices() {
        if offset == position {
            return Some(byte);
        }
        offset += ch.len_utf16();
        if offset > position {
            return None;
        }
    }
    (offset == position).then_some(value.len())
}

impl Projection {
    fn build(source: &str, markdown: bool) -> Self {
        let mut projection = Self::default();
        if !markdown {
            projection.text.push_str(source);
            projection.segments.push(Segment {
                source: 0..source.len(),
                display: 0..utf16_len(source),
            });
            return projection;
        }

        let mut frames: Vec<Frame> = Vec::new();
        let mut hidden: Vec<Range<usize>> = Vec::new();
        let mut styles: Vec<(Range<usize>, u32)> = Vec::new();
        let mut trailing_code_line = false;
        for (event, range) in
            Parser::new_ext(source, Options::ENABLE_STRIKETHROUGH).into_offset_iter()
        {
            if !matches!(event, Event::End(_)) {
                if let Some(parent) = frames.last_mut() {
                    parent.child(&range);
                }
            }
            match event {
                Event::Start(tag) => frames.push(Frame::new(tag, range)),
                Event::End(_) => {
                    let Some(frame) = frames.pop() else {
                        continue;
                    };
                    // The parser's closing fence range ends before the line
                    // break. A fenced block reaching EOF with a line break
                    // therefore has an editable blank line after its text.
                    let terminal_fence = frame.fenced && frame.range.end == source.len();
                    let has_extra_line = terminal_fence && source.ends_with(['\n', '\r']);
                    trailing_code_line |= has_extra_line;
                    projection.terminal_fence |= terminal_fence;
                    if terminal_fence && frames.is_empty() {
                        // Only a top-level fence can be closed by appending an
                        // unindented delimiter at EOF. Closed fences end after
                        // their last child, or have a second line with no child.
                        let open = frame.children.as_ref().map_or_else(
                            || {
                                let raw = &source[frame.range.clone()];
                                has_extra_line
                                    && !raw.trim_end_matches(['\n', '\r']).contains(['\n', '\r'])
                            },
                            |body| body.end == source.len(),
                        );
                        if open {
                            projection.open_fence_start = Some(frame.range.start);
                        }
                    }
                    let mut wrapped = false;
                    if let Some(children) = frame.children {
                        if frame.hide_edges
                            && frame.range.start <= children.start
                            && children.end <= frame.range.end
                        {
                            hidden.push(frame.range.start..children.start);
                            let mut end = frame.range.end;
                            // Keep line separators outside block delimiters.
                            if !frame.inline {
                                while end > children.end
                                    && matches!(source.as_bytes()[end - 1], b'\r' | b'\n')
                                {
                                    end -= 1;
                                }
                            }
                            hidden.push(children.end..end);
                            if frame.inline && frame.range != children {
                                projection.inline_wrappers.push((
                                    frame.range.clone(),
                                    children,
                                    frame.style,
                                ));
                                wrapped = true;
                            }
                        }
                    } else if has_extra_line {
                        // Hide the opening fence as soon as its first line is complete.
                        hidden.push(frame.range.clone());
                    } else if frame.fenced && !source[frame.range.clone()].contains(['\n', '\r']) {
                        // Keep the fence editable until Return commits the opening line.
                        continue;
                    }
                    if frame.style != 0 && !wrapped {
                        styles.push((frame.range, frame.style));
                    }
                }
                Event::Code(_) => {
                    let raw = &source[range.clone()];
                    let ticks = raw.bytes().take_while(|b| *b == b'`').count();
                    if ticks > 0 && raw.len() >= 2 * ticks {
                        let inner = range.start + ticks..range.end - ticks;
                        hidden.push(range.start..inner.start);
                        hidden.push(inner.end..range.end);
                        projection.inline_wrappers.push((range, inner, CODE));
                    } else {
                        styles.push((range, CODE));
                    }
                }
                _ => {}
            }
        }
        // Display every byte outside hidden syntactic delimiters. Preserve
        // whitespace and unsupported syntax verbatim for exact round-trips.
        hidden.sort_unstable_by_key(|range| range.start);
        // Reserve the visible text and segment map once. The sorted hidden
        // ranges may overlap, so count only the part not already covered.
        let mut hidden_end = 0;
        let mut visible_bytes = source.len();
        let mut visible_segments = 0;
        for range in &hidden {
            if range.is_empty() || range.end <= hidden_end {
                continue;
            }
            if range.start > hidden_end {
                visible_segments += 1;
            }
            visible_bytes -= range.end - range.start.max(hidden_end);
            hidden_end = range.end;
        }
        if hidden_end < source.len() {
            visible_segments += 1;
        }
        projection.text.reserve_exact(visible_bytes);
        projection.segments.reserve_exact(visible_segments);
        let mut start = 0;
        for range in hidden {
            if range.is_empty() || range.end <= start {
                continue;
            }
            if range.start > start {
                projection.push_segment(source, start..range.start);
            }
            start = range.end;
        }
        projection.push_segment(source, start..source.len());

        // Inline wrappers already contain both their source range and style.
        // Reuse that data to avoid duplicating it during parsing.
        let mut source_edges =
            Vec::with_capacity((styles.len() + projection.inline_wrappers.len()) * 2);
        for (outer, _, style) in &projection.inline_wrappers {
            source_edges.push((outer.start, *style, true));
            source_edges.push((outer.end, *style, false));
        }
        for (range, style) in styles {
            source_edges.push((range.start, style, true));
            source_edges.push((range.end, style, false));
        }
        // Source-to-display offsets are monotonic. Signed counters tolerate
        // coincident closing and opening edges in either order; no interval
        // is emitted until the display offset advances.
        source_edges.sort_unstable_by_key(|edge| edge.0);
        let mut segment_index = 0;
        let mut byte = 0;
        let mut display = 0;
        let mut counts = [0isize; CODE_BLOCK.trailing_zeros() as usize + 1];
        let mut active = 0u32;
        let mut last = 0;
        for (offset, style, opening) in source_edges {
            while let Some(segment) = projection.segments.get(segment_index) {
                if offset <= segment.source.end {
                    if byte < segment.source.start {
                        byte = segment.source.start;
                        display = segment.display.start;
                    }
                    let clamped = offset.max(segment.source.start);
                    display += utf16_len(&source[byte..clamped]);
                    byte = clamped;
                    break;
                }
                display = segment.display.end;
                segment_index += 1;
            }
            let offset = display;
            if offset > last && active != 0 {
                projection.spans.push(CTSpan {
                    location: last,
                    length: offset - last,
                    style: active,
                });
            }
            last = offset;
            let index = style.trailing_zeros() as usize;
            counts[index] += if opening { 1 } else { -1 };
            if counts[index] > 0 {
                active |= style;
            } else {
                active &= !style;
            }
        }
        if trailing_code_line {
            projection.spans.push(CTSpan {
                location: projection.segments.last().map_or(0, |s| s.display.end),
                length: 0,
                style: CODE_BLOCK,
            });
        }
        projection
    }

    fn fence_exit_suffix(&self, source: &str) -> Option<String> {
        let open = &source[self.open_fence_start?..];
        let line_end = open.find(['\n', '\r'])?;
        let (newline, body) = if let Some(body) = open[line_end..].strip_prefix("\r\n") {
            ("\r\n", body)
        } else {
            (&open[line_end..line_end + 1], &open[line_end + 1..])
        };
        let delimiter = open.as_bytes()[0] as char;
        let fence_width = open.bytes().take_while(|&b| b == delimiter as u8).count();
        let mut suffix = String::with_capacity(fence_width + 2 * newline.len());
        // Give an empty block a real body line so it stays visible after exit.
        if body.is_empty() || !body.ends_with(['\n', '\r']) {
            suffix.push_str(newline);
        }
        suffix.extend(std::iter::repeat_n(delimiter, fence_width));
        suffix.push_str(newline);
        Some(suffix)
    }

    fn push_segment(&mut self, source: &str, range: Range<usize>) {
        if range.is_empty() {
            return;
        }
        let start = self
            .segments
            .last()
            .map_or(0, |segment| segment.display.end);
        let value = &source[range.clone()];
        let end = start + utf16_len(value);
        self.text.push_str(value);
        self.segments.push(Segment {
            source: range,
            display: start..end,
        });
    }

    fn display_offset(&self, source: &str, byte: usize) -> usize {
        let i = self
            .segments
            .partition_point(|segment| segment.source.end <= byte);
        if let Some(segment) = self.segments.get(i) {
            let clamped = byte.max(segment.source.start);
            if segment.source.end - clamped < clamped - segment.source.start {
                return segment.display.end - utf16_len(&source[clamped..segment.source.end]);
            }
            return segment.display.start + utf16_len(&source[segment.source.start..clamped]);
        }
        self.segments
            .last()
            .map_or(0, |segment| segment.display.end)
    }

    fn source_offset(&self, source: &str, offset: usize, right: bool) -> Option<usize> {
        if self.segments.is_empty() {
            return (offset == 0).then_some(source.len());
        }
        let i = self.segments.partition_point(|segment| {
            if right {
                segment.display.end <= offset
            } else {
                segment.display.end < offset
            }
        });
        if let Some(segment) = self.segments.get(i) {
            let within = offset.checked_sub(segment.display.start)?;
            if within == segment.display.len() {
                return Some(segment.source.end);
            }
            return byte_at_utf16(&source[segment.source.clone()], within)
                .map(|byte| segment.source.start + byte);
        }
        let segment = self.segments.last()?;
        (segment.display.end == offset).then_some(segment.source.end)
    }

    fn source_range(&self, source: &str, location: usize, length: usize) -> Option<Range<usize>> {
        if self.terminal_fence
            && length == 0
            && self.segments.last().map_or(0, |s| s.display.end) == location
        {
            return Some(source.len()..source.len());
        }
        let start = self.source_offset(source, location, length != 0)?;
        let end = if length == 0 {
            start
        } else {
            self.source_offset(source, location.checked_add(length)?, false)?
        };
        (start <= end).then_some(start..end)
    }
}

pub struct CTDocument {
    source: String,
    projection: Option<(bool, Projection)>,
    last_edit: Option<(usize, usize, usize)>,
}

impl CTDocument {
    fn new(source: String) -> Self {
        Self {
            source,
            projection: None,
            last_edit: None,
        }
    }

    fn ensure_projection(&mut self, markdown: bool) {
        if !matches!(&self.projection, Some((mode, _)) if *mode == markdown) {
            self.projection = Some((markdown, Projection::build(&self.source, markdown)));
        }
    }

    fn edit(
        &mut self,
        markdown: bool,
        location: usize,
        length: usize,
        replacement: &str,
    ) -> Option<usize> {
        self.last_edit = None;
        if !markdown {
            let start = byte_at_utf16(&self.source, location)?;
            let end = byte_at_utf16(&self.source, location.checked_add(length)?)?;
            self.source.replace_range(start..end, replacement);
            self.projection = None;
            return Some(location + utf16_len(replacement));
        }
        self.ensure_projection(markdown);
        let projection = &self.projection.as_ref()?.1;
        let mut range = projection.source_range(&self.source, location, length)?;
        if location == 0
            && length != 0
            && projection
                .segments
                .last()
                .is_some_and(|last| length == last.display.end)
        {
            range = 0..self.source.len();
        } else if length != 0 {
            // If all of an inline element is removed, remove its delimiters.
            // Replacements inside a single styled element retain that style.
            loop {
                let previous = range.clone();
                for (outer, inner, _) in &projection.inline_wrappers {
                    if range.start <= inner.start
                        && inner.end <= range.end
                        && outer.start < range.end
                        && range.start < outer.end
                        && (replacement.is_empty() || range != *inner)
                    {
                        range.start = range.start.min(outer.start);
                        range.end = range.end.max(outer.end);
                    }
                }
                if previous == range {
                    break;
                }
            }
        }
        // Keep delimiters crossing the edit boundary attached to untouched text.
        let mut retained_edges = Vec::new();
        if length != 0 {
            for (outer, inner, _) in &projection.inline_wrappers {
                if inner.start < range.start && range.start < inner.end && inner.end <= range.end {
                    if range.end >= outer.end {
                        retained_edges.push(inner.end..outer.end);
                    }
                } else if range.start <= outer.start
                    && range.end > inner.start
                    && range.end < inner.end
                {
                    retained_edges.push(outer.start..inner.start);
                }
            }
        }
        let source_location = utf16_len(&self.source[..range.start]);
        let removed = utf16_len(&self.source[range.clone()]);
        let after = range.start + replacement.len();
        let inserted = if retained_edges.is_empty() {
            self.source.replace_range(range, replacement);
            utf16_len(replacement)
        } else {
            retained_edges.sort_by_key(|edge| edge.start);
            let insertion_bytes =
                replacement.len() + retained_edges.iter().map(|edge| edge.len()).sum::<usize>();
            let mut insertion = String::with_capacity(insertion_bytes);
            insertion.push_str(replacement);
            for edge in retained_edges {
                insertion.push_str(&self.source[edge]);
            }
            let inserted = utf16_len(&insertion);
            self.source.replace_range(range, &insertion);
            inserted
        };
        self.last_edit = Some((source_location, removed, inserted));
        self.projection = None;
        self.ensure_projection(markdown);
        Some(
            self.projection
                .as_ref()?
                .1
                .display_offset(&self.source, after),
        )
    }

    fn format(
        &mut self,
        markdown: bool,
        location: usize,
        length: usize,
        style: u32,
    ) -> Option<(usize, usize)> {
        self.last_edit = None;
        let range = if markdown {
            self.ensure_projection(true);
            self.projection
                .as_ref()?
                .1
                .source_range(&self.source, location, length)?
        } else {
            self.projection = None;
            byte_at_utf16(&self.source, location)?
                ..byte_at_utf16(&self.source, location.checked_add(length)?)?
        };
        let wrapper = match style {
            BOLD => Some("**"),
            ITALIC => Some("*"),
            CODE => Some("`"),
            STRIKE => Some("~~"),
            _ => None,
        };
        let (replace, replacement, selection_start, selection_end) = if let Some(delimiter) =
            wrapper
        {
            let selection = &self.source[range.clone()];
            let existing = self.projection.as_ref().and_then(|(_, projection)| {
                projection
                    .inline_wrappers
                    .iter()
                    .find(|(_, inner, flag)| *flag == style && *inner == range)
            });
            if let Some((outer, _, _)) = existing {
                (
                    outer.clone(),
                    selection.to_owned(),
                    outer.start,
                    outer.start + selection.len(),
                )
            } else {
                let start = range.start + delimiter.len();
                let mut replacement = String::with_capacity(selection.len() + 2 * delimiter.len());
                replacement.push_str(delimiter);
                replacement.push_str(selection);
                replacement.push_str(delimiter);
                (range, replacement, start, start + selection.len())
            }
        } else {
            let prefix = match style {
                HEADING1 => "# ",
                32 => "## ",
                64 => "### ",
                128 => "#### ",
                256 => "##### ",
                512 => "###### ",
                QUOTE => "> ",
                LIST => "- ",
                _ => return None,
            };
            let start = self.source[..range.start]
                .rfind('\n')
                .map_or(0, |byte| byte + 1);
            // A selection ending just after a newline doesn't include the next paragraph.
            let last = if !range.is_empty() && self.source.as_bytes()[range.end - 1] == b'\n' {
                range.end - 1
            } else {
                range.end
            };
            let end = self.source[last..]
                .find('\n')
                .map_or(self.source.len(), |byte| last + byte);
            let selected = &self.source[start..end];
            let remove_prefix =
                !selected.is_empty() && selected.lines().all(|line| line.starts_with(prefix));
            let extra = if remove_prefix {
                0
            } else {
                let lines = selected.bytes().filter(|byte| *byte == b'\n').count() + 1;
                lines.checked_mul(prefix.len())?
            };
            let mut replacement = String::with_capacity(selected.len().checked_add(extra)?);
            for (index, line) in selected.split('\n').enumerate() {
                if index != 0 {
                    replacement.push('\n');
                }
                if remove_prefix {
                    replacement.push_str(line.strip_prefix(prefix).unwrap_or(line));
                } else {
                    replacement.push_str(prefix);
                    replacement.push_str(line);
                }
            }
            let new_end = start + replacement.len();
            (start..end, replacement, start, new_end)
        };
        self.source.replace_range(replace, &replacement);
        self.projection = None;
        if markdown {
            self.ensure_projection(true);
            let updated = &self.projection.as_ref()?.1;
            let loc = updated.display_offset(&self.source, selection_start);
            let end = updated.display_offset(&self.source, selection_end);
            Some((loc, end - loc))
        } else {
            Some((
                utf16_len(&self.source[..selection_start]),
                utf16_len(&self.source[selection_start..selection_end]),
            ))
        }
    }
}

// Input buffers are read only for the duration of a call; the document and
// returned byte arrays are owned by Rust until explicitly freed by the caller.
unsafe fn utf8<'a>(bytes: *const u8, len: usize) -> Option<&'a str> {
    if len == 0 {
        return Some("");
    }
    if bytes.is_null() || len > isize::MAX as usize {
        return None;
    }
    std::str::from_utf8(std::slice::from_raw_parts(bytes, len)).ok()
}

unsafe fn export(value: &str, len: *mut usize) -> *mut c_char {
    if len.is_null() {
        return std::ptr::null_mut();
    }
    *len = value.len();
    let mut bytes = Vec::with_capacity(value.len() + 1);
    bytes.extend_from_slice(value.as_bytes());
    bytes.push(0);
    Box::into_raw(bytes.into_boxed_slice()) as *mut c_char
}

/// Construct a document from a copied UTF-8 byte buffer.
///
/// # Safety
/// If non-null and `len` is nonzero, `bytes` must point to `len` initialized
/// bytes in a single allocation, readable for the call and not mutated concurrently.
/// Free the returned non-null document exactly once with [ct_document_free].
#[no_mangle]
pub unsafe extern "C" fn ct_document_new(bytes: *const u8, len: usize) -> *mut CTDocument {
    utf8(bytes, len)
        .map(|source| Box::into_raw(Box::new(CTDocument::new(source.to_owned()))))
        .unwrap_or(std::ptr::null_mut())
}

/// Release a document and its projection cache.
///
/// # Safety
/// A non-null `doc` must be a live pointer returned by [ct_document_new].
/// The caller must exclusively own it, with no pending access to the document
/// or borrowed spans; it must not be used or freed again after this call.
#[no_mangle]
pub unsafe extern "C" fn ct_document_free(doc: *mut CTDocument) {
    if !doc.is_null() {
        drop(Box::from_raw(doc));
    }
}

/// Return an owned copy of the original UTF-8 source, followed by NUL.
///
/// # Safety
/// A non-null `doc` must reference a live document from [ct_document_new],
/// used sequentially on its owning thread; `len`, if non-null, must point to
/// a writable, aligned `usize` outside the document. Free the returned
/// non-null buffer with [ct_string_free] and the reported byte length.
#[no_mangle]
pub unsafe extern "C" fn ct_document_source(doc: *mut CTDocument, len: *mut usize) -> *mut c_char {
    let Some(doc) = doc.as_ref() else {
        return std::ptr::null_mut();
    };
    export(&doc.source, len)
}

/// Return an owned UTF-8 display string and update the projection cache.
///
/// # Safety
/// A non-null `doc` must be a live document from [ct_document_new], exclusively
/// accessed on its owning thread with no outstanding use of borrowed spans.
/// Non-null `len` must point to a writable, aligned `usize` outside the document.
/// Free the resulting non-null buffer with [ct_string_free] and the reported byte length.
#[no_mangle]
pub unsafe extern "C" fn ct_document_projection(
    doc: *mut CTDocument,
    markdown: bool,
    len: *mut usize,
) -> *mut c_char {
    let Some(doc) = doc.as_mut() else {
        return std::ptr::null_mut();
    };
    if !markdown {
        doc.projection = None;
        return export(&doc.source, len);
    }
    doc.ensure_projection(markdown);
    export(&doc.projection.as_ref().unwrap().1.text, len)
}

/// Borrow the original UTF-8 bytes without allocating a C string.
///
/// # Safety
/// A non-null document must be live and accessed on its owning thread.
/// A non-null length pointer must be writable and outside the document.
/// The returned buffer is read-only and valid only until the next document
/// mutation, projection update, or free. It is not NUL terminated.
#[no_mangle]
pub unsafe extern "C" fn ct_source_bytes(doc: *const CTDocument, len: *mut usize) -> *const u8 {
    if len.is_null() {
        return std::ptr::null();
    }
    *len = 0;
    let Some(doc) = doc.as_ref() else {
        return std::ptr::null();
    };
    *len = doc.source.len();
    doc.source.as_ptr()
}

/// Borrow the rendered Markdown bytes, constructing the projection if needed.
///
/// # Safety
/// A non-null document must be live and exclusively accessed on its owning
/// thread, with no outstanding use of borrowed document buffers. A non-null
/// length pointer must be writable and outside the document. The buffer
/// is read-only, not NUL terminated, and valid until the next document
/// mutation, projection update, or free.
#[no_mangle]
pub unsafe extern "C" fn ct_projection_bytes(doc: *mut CTDocument, len: *mut usize) -> *const u8 {
    if len.is_null() {
        return std::ptr::null();
    }
    *len = 0;
    let Some(doc) = doc.as_mut() else {
        return std::ptr::null();
    };
    doc.ensure_projection(true);
    let text = &doc.projection.as_ref().unwrap().1.text;
    *len = text.len();
    text.as_ptr()
}

/// Release an owned string exported by the document API.
///
/// # Safety
/// A non-null `bytes` must be the exact pointer returned by [ct_document_source]
/// or [ct_document_projection], with the original reported byte length `len`.
/// The caller must own the allocation, with no outstanding readers. This
/// allocation must not be used or freed again after the call.
#[no_mangle]
pub unsafe extern "C" fn ct_string_free(bytes: *mut c_char, len: usize) {
    if !bytes.is_null() && len < isize::MAX as usize {
        let slice = std::ptr::slice_from_raw_parts_mut(bytes as *mut u8, len + 1);
        drop(Box::from_raw(slice));
    }
}

/// Borrow the current projection's style spans.
///
/// # Safety
/// A non-null `doc` must be a live document from [ct_document_new], accessed
/// sequentially on its owning thread. Non-null `count` must point to a
/// writable, aligned `usize` outside the document. If `count` is nonzero,
/// the returned pointer is borrowed for exactly that many elements, valid
/// until the next document mutation, projection update, or free. Do not write
/// through this pointer, free it, or access it during any document mutation.
#[no_mangle]
pub unsafe extern "C" fn ct_document_spans(
    doc: *const CTDocument,
    count: *mut usize,
) -> *const CTSpan {
    if count.is_null() {
        return std::ptr::null();
    }
    *count = 0;
    let Some((_, projection)) = doc.as_ref().and_then(|doc| doc.projection.as_ref()) else {
        return std::ptr::null();
    };
    *count = projection.spans.len();
    projection.spans.as_ptr()
}

/// Enumerate visible runs without repeatedly scanning the source prefix.
///
/// # Safety
/// A non-null document must be live and exclusively owned by this thread.
/// A non-null output must have room for 2 * capacity aligned usize values
/// outside the document, and be exclusively writable for this call.
#[no_mangle]
pub unsafe extern "C" fn ct_visible_ranges(
    doc: *const CTDocument,
    pairs: *mut usize,
    capacity: usize,
) -> usize {
    let Some(doc) = doc.as_ref() else { return 0 };
    let Some((true, projection)) = &doc.projection else {
        return 0;
    };
    let count = projection.segments.len();
    if pairs.is_null() || capacity < count {
        return count;
    }
    let out = std::slice::from_raw_parts_mut(pairs, count * 2);
    let mut previous = 0;
    let mut offset = 0;
    for (segment, pair) in projection.segments.iter().zip(out.as_chunks_mut::<2>().0) {
        offset += utf16_len(&doc.source[previous..segment.source.start]);
        pair[0] = offset;
        pair[1] = segment.display.len();
        offset += pair[1];
        previous = segment.source.end;
    }
    count
}

/// Return the text to append when exiting an open fence in the current projection.
///
/// # Safety
/// A non-null `doc` must be a live document accessed on its owning thread.
/// A non-null `len` must be writable and outside the document. Free a
/// non-null result with [ct_string_free] and the reported byte length.
#[no_mangle]
pub unsafe extern "C" fn ct_document_fence_exit_suffix(
    doc: *const CTDocument,
    len: *mut usize,
) -> *mut c_char {
    let Some(doc) = doc.as_ref() else {
        return std::ptr::null_mut();
    };
    let Some((true, projection)) = &doc.projection else {
        return std::ptr::null_mut();
    };
    projection
        .fence_exit_suffix(&doc.source)
        .map_or(std::ptr::null_mut(), |suffix| export(&suffix, len))
}

/// Apply a UTF-16 range edit using UTF-8 replacement text.
///
/// # Safety
/// A non-null `doc` must be a live document from [ct_document_new], exclusively
/// accessed on its owning thread with no outstanding readers of borrowed spans.
/// Non-null `replacement` with nonzero `replacement_len` must point to that many
/// initialized, readable bytes in a single allocation, immutable for this call.
/// Non-null `cursor` must point to a writable, aligned `usize`. The replacement,
/// cursor, and document storage must not overlap.
#[no_mangle]
pub unsafe extern "C" fn ct_document_edit(
    doc: *mut CTDocument,
    markdown: bool,
    location: usize,
    length: usize,
    replacement: *const u8,
    replacement_len: usize,
    cursor: *mut usize,
) -> bool {
    let Some(doc) = doc.as_mut() else {
        return false;
    };
    doc.last_edit = None;
    let (Some(replacement), Some(cursor)) = (utf8(replacement, replacement_len), cursor.as_mut())
    else {
        return false;
    };
    let Some(position) = doc.edit(markdown, location, length, replacement) else {
        return false;
    };
    *cursor = position;
    true
}

/// Return the most recent successful Markdown edit in source UTF-16 units.
///
/// # Safety
/// A non-null document must be live and accessed on its owning thread.
/// Each non-null output must point to a distinct aligned writable `usize`
/// outside the document. Outputs are left untouched when no edit is available.
#[no_mangle]
pub unsafe extern "C" fn ct_last_edit(
    doc: *const CTDocument,
    loc: *mut usize,
    removed: *mut usize,
    inserted: *mut usize,
) -> bool {
    let (Some(doc), Some(loc), Some(removed), Some(inserted)) = (
        doc.as_ref(),
        loc.as_mut(),
        removed.as_mut(),
        inserted.as_mut(),
    ) else {
        return false;
    };
    let Some((old_location, old_length, new_length)) = doc.last_edit else {
        return false;
    };
    *loc = old_location;
    *removed = old_length;
    *inserted = new_length;
    true
}

/// Translate a UTF-16 selection between source and Markdown view.
///
/// # Safety
/// A non-null `doc` must be a live document from [ct_document_new], exclusively
/// accessed on its owning thread with no outstanding readers of borrowed spans.
/// Non-null `location` and `length` must each point to distinct, initialized,
/// writable, aligned `usize` values outside the document.
#[no_mangle]
pub unsafe extern "C" fn ct_document_map_selection(
    doc: *mut CTDocument,
    from_markdown: bool,
    to_markdown: bool,
    location: *mut usize,
    length: *mut usize,
) -> bool {
    let (Some(doc), Some(location), Some(length)) =
        (doc.as_mut(), location.as_mut(), length.as_mut())
    else {
        return false;
    };
    if from_markdown == to_markdown {
        return true;
    }
    doc.ensure_projection(true);
    let p = &doc.projection.as_ref().unwrap().1;
    let mapped = if from_markdown {
        p.source_range(&doc.source, *location, *length)
            .map(|range| {
                (
                    utf16_len(&doc.source[..range.start]),
                    utf16_len(&doc.source[range]),
                )
            })
    } else {
        byte_at_utf16(&doc.source, *location)
            .zip(
                location
                    .checked_add(*length)
                    .and_then(|end| byte_at_utf16(&doc.source, end)),
            )
            .map(|(start, end)| {
                let display_start = p.display_offset(&doc.source, start);
                let display_end = p.display_offset(&doc.source, end);
                (display_start, display_end - display_start)
            })
    };
    let Some((new_location, new_length)) = mapped else {
        return false;
    };
    *location = new_location;
    *length = new_length;
    true
}

/// Apply or toggle Markdown formatting and return the updated UTF-16 selection.
///
/// # Safety
/// A non-null `doc` must be a live document from [ct_document_new], exclusively
/// accessed on its owning thread with no outstanding readers of borrowed spans.
/// Non-null `new_loc` and `new_len` must each point to distinct, initialized,
/// writable, aligned `usize` values outside the document.
#[no_mangle]
pub unsafe extern "C" fn ct_document_format(
    doc: *mut CTDocument,
    markdown: bool,
    location: usize,
    length: usize,
    style: u32,
    new_loc: *mut usize,
    new_len: *mut usize,
) -> bool {
    let Some(doc) = doc.as_mut() else {
        return false;
    };
    doc.last_edit = None;
    let (Some(new_loc), Some(new_len)) = (new_loc.as_mut(), new_len.as_mut()) else {
        return false;
    };
    let Some((location, length)) = doc.format(markdown, location, length, style) else {
        return false;
    };
    *new_loc = location;
    *new_len = length;
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exact_roundtrip_and_styles() {
        let src = "# Заголовок\n\n**bold _italic_** and `code`\n\n[link](https://example.com)\n\n- item\n";
        let mut doc = CTDocument::new(src.to_owned());
        doc.ensure_projection(true);
        let p = &doc.projection.as_ref().unwrap().1;
        assert_eq!(
            p.text,
            "Заголовок\n\nbold italic and code\n\nlink\n\n- item\n"
        );
        assert!(p.spans.iter().any(|span| span.style == BOLD | ITALIC));
        doc.ensure_projection(false);
        assert_eq!(doc.projection.as_ref().unwrap().1.text, src);
        assert_eq!(doc.source, src);
    }

    #[test]
    fn code_spans_distinguish_inline_and_block() {
        let body = "first\n\nlast\n";
        let source = format!("😀 `код`\n\n```text\n{body}```\n\nAfter");
        let p = Projection::build(&source, true);
        assert_eq!(
            p.spans,
            [
                CTSpan {
                    location: utf16_len("😀 "),
                    length: utf16_len("код"),
                    style: CODE,
                },
                CTSpan {
                    location: utf16_len("😀 код\n\n"),
                    length: utf16_len(body),
                    style: CODE_BLOCK,
                },
            ]
        );
    }

    #[test]
    fn open_fence_projects_the_trailing_editable_line() {
        for prefix in ["", "Before 😀\n\n"] {
            let mut doc = CTDocument::new(format!("{prefix}```"));
            doc.ensure_projection(true);
            assert!(doc.projection.as_ref().unwrap().1.spans.is_empty());
            let mut caret = utf16_len(&doc.source);
            for n in 0..3 {
                caret = doc.edit(true, caret, 0, "\n").unwrap();
                let p = &doc.projection.as_ref().unwrap().1;
                let expected = format!("{prefix}{}", "\n".repeat(n));
                assert_eq!(p.text, expected);
                assert_eq!(caret, utf16_len(&expected));
                assert_eq!(doc.source, format!("{prefix}```{}", "\n".repeat(n + 1)));
                assert_eq!(
                    p.spans.last(),
                    Some(&CTSpan {
                        location: caret,
                        length: 0,
                        style: CODE_BLOCK
                    })
                );
            }
            caret = doc.edit(true, caret, 0, "last\n").unwrap();
            caret = doc.edit(true, caret, 0, "```").unwrap();
            doc.edit(true, caret, 0, "\n").unwrap();
            let p = &doc.projection.as_ref().unwrap().1;
            assert!(p.spans.iter().all(|span| span.length > 0));
            assert_eq!(doc.source, format!("{prefix}```\n\n\nlast\n```\n"));
        }
        let p = Projection::build("~~~rust\r\n", true);
        assert_eq!(p.text, "");
        assert_eq!(p.spans.last().map(|span| span.length), Some(0));
    }

    #[test]
    fn exit_suffix_closes_the_open_fence_and_leaves_room_to_type() {
        for (src, suffix) in [
            ("```\n", "\n```\n"),
            ("```rust\nlet n = 1;\n", "```\n"),
            ("Before\n\n````\n```", "\n````\n"),
            ("~~~~\r\ncode", "\r\n~~~~\r\n"),
        ] {
            let p = Projection::build(src, true);
            assert_eq!(p.fence_exit_suffix(src).as_deref(), Some(suffix));
            let mut closed = CTDocument::new(format!("{src}{suffix}"));
            closed.ensure_projection(true);
            let p = &closed.projection.as_ref().unwrap().1;
            assert_eq!(p.fence_exit_suffix(&closed.source), None);
            assert!(p.spans.iter().all(|span| span.length > 0));
            assert!(closed
                .edit(true, utf16_len(&p.text), 0, "Outside")
                .is_some());
            assert_eq!(closed.source, format!("{src}{suffix}Outside"));
        }
        for source in [
            "```",
            "```\n```",
            "```\ncode\n```",
            "> ```\n> code\n",
            "    code\n",
        ] {
            assert_eq!(
                Projection::build(source, true).fence_exit_suffix(source),
                None
            );
        }
    }

    #[test]
    fn unicode_edits_and_markup_insertion() {
        let mut doc = CTDocument::new("**😀abc** x".to_owned());
        assert_eq!(doc.edit(true, 1, 0, "q"), None);
        assert_eq!(doc.edit(true, 2, 1, "z"), Some(3));
        assert_eq!(doc.source, "**😀zbc** x");
        assert_eq!(doc.edit(true, 7, 0, " *yes*"), Some(11));
        assert_eq!(doc.projection.as_ref().unwrap().1.text, "😀zbc x yes");
    }

    #[test]
    fn crossing_inline_boundary_keeps_delimiter() {
        let mut doc = CTDocument::new("**Hello** world".to_owned());
        assert_eq!(doc.edit(true, 3, 5, "X"), Some(4));
        assert_eq!(doc.source, "**HelX**rld");
        assert_eq!(doc.edit(true, 0, 7, ""), Some(0));
        assert_eq!(doc.source, "");
    }

    #[test]
    fn format_and_unformat() {
        let mut doc = CTDocument::new("hello world".to_owned());
        assert_eq!(doc.format(true, 0, 5, BOLD), Some((0, 5)));
        assert_eq!(doc.source, "**hello** world");
        assert_eq!(doc.format(true, 0, 5, BOLD), Some((0, 5)));
        assert_eq!(doc.source, "hello world");
    }

    #[test]
    fn selection_mapping_with_unicode_and_hidden_edges() {
        let source = "# Заголовок **😀xyz**";
        let mut doc = CTDocument::new(source.to_owned());
        let mut location = utf16_len("# Заголовок **");
        let mut length = 2;
        unsafe {
            assert!(ct_document_map_selection(
                &mut doc,
                false,
                true,
                &mut location,
                &mut length
            ));
            assert_eq!(location, utf16_len("Заголовок "));
            assert_eq!(length, 2);
            assert!(ct_document_map_selection(
                &mut doc,
                true,
                false,
                &mut location,
                &mut length
            ));
        }
        assert_eq!(location, utf16_len("# Заголовок **"));
        assert_eq!(length, 2);
    }

    #[test]
    fn malformed_markdown_does_not_destroy_source() {
        for source in [
            "***",
            "** **",
            "><",
            "~~~\n",
            "[]()",
            "**a *x* z**",
            "` a `",
            "> > x",
            "🇦🇺 café",
        ] {
            let mut doc = CTDocument::new(source.to_owned());
            doc.ensure_projection(true);
            let projected = &doc.projection.as_ref().unwrap().1.text;
            let position = utf16_len(projected);
            if position > 0 {
                assert!(doc.edit(true, 0, position, "").is_some());
                assert_eq!(doc.source, "");
            } else {
                assert_eq!(doc.source, source);
            }
        }
    }

    #[test]
    fn borrowed_bytes_match_owned_exports() {
        for source in ["", "**Ж😀**\0x", "[]() **a *x* z**", "> > x"] {
            let mut doc = CTDocument::new(source.to_owned());
            unsafe {
                let mut len = 0;
                let bytes = ct_source_bytes(&doc, &mut len);
                assert_eq!(std::slice::from_raw_parts(bytes, len), source.as_bytes());

                let expected = ct_document_projection(&mut doc, true, &mut len);
                let copy = std::slice::from_raw_parts(expected.cast::<u8>(), len).to_vec();
                ct_string_free(expected, len);
                let bytes = ct_projection_bytes(&mut doc, &mut len);
                assert_eq!(std::slice::from_raw_parts(bytes, len), copy);
            }
        }
    }

    #[test]
    fn markdown_edit_metadata_describes_exact_source_replacement() {
        for (source, location, length, replacement) in [
            ("Ж😀 **Hello** world", 7, 5, "X"),
            ("**😀abc** x", 2, 1, "z"),
            ("x **nested _style_** y", 4, 5, "😀"),
            ("**Hello** world", 3, 5, "X"),
            ("**hello**", 0, 5, ""),
            ("plain text", 4, 0, " **yes**"),
        ] {
            let mut doc = CTDocument::new(source.to_owned());
            assert!(doc.edit(true, location, length, replacement).is_some());
            let old: Vec<u16> = source.encode_utf16().collect();
            let new: Vec<u16> = doc.source.encode_utf16().collect();
            let (mut loc, mut removed, mut inserted) = (0, 0, 0);
            unsafe {
                assert!(ct_last_edit(&doc, &mut loc, &mut removed, &mut inserted));
            }
            assert_eq!(old.len() - removed + inserted, new.len());
            assert_eq!(old[..loc], new[..loc]);
            assert_eq!(old[loc + removed..], new[loc + inserted..]);
        }
        let mut doc = CTDocument::new("x".to_owned());
        assert!(doc.edit(true, 0, 0, "y").is_some());
        assert!(doc.edit(true, usize::MAX, 1, "").is_none());
        assert!(doc.last_edit.is_none());
        assert!(doc.edit(true, 0, 0, "z").is_some());
        assert!(doc.format(true, 0, 1, BOLD).is_some());
        assert!(doc.last_edit.is_none());
        assert!(doc.edit(true, 0, 0, "a").is_some());
        assert!(doc.edit(false, 0, 0, "b").is_some());
        assert!(doc.last_edit.is_none());
    }

    #[test]
    fn plain_format_maps_utf16_without_retaining_projection() {
        let mut doc = CTDocument::new("😀hello\nworld".to_owned());
        assert_eq!(doc.format(false, 2, 5, BOLD), Some((4, 5)));
        assert_eq!(doc.source, "😀**hello**\nworld");
        assert!(doc.projection.is_none());
        assert_eq!(doc.format(false, 2, 15, LIST), Some((0, 21)));
        assert_eq!(doc.source, "- 😀**hello**\n- world");
        assert!(doc.projection.is_none());
        assert_eq!(doc.format(false, 0, 21, LIST), Some((0, 17)));
        assert_eq!(doc.source, "😀**hello**\nworld");
        assert!(doc.projection.is_none());
    }

    #[test]
    fn visible_ranges_keep_hidden_links_and_utf16_boundaries() {
        let mut doc = CTDocument::new("**😀** [ёж](https://a)".into());
        doc.ensure_projection(true);
        let mut pairs = [0; 6];
        unsafe {
            assert_eq!(ct_visible_ranges(&doc, std::ptr::null_mut(), 0), 3);
            assert_eq!(ct_visible_ranges(&doc, pairs.as_mut_ptr(), 3), 3);
        }
        assert_eq!(pairs, [2, 2, 6, 1, 8, 2]);
        assert_eq!(byte_at_utf16("a😀", 2), None);
        assert_eq!(byte_at_utf16("a😀", 3), Some(5));
    }

    #[test]
    fn list_selection_ends_before_next_paragraph() {
        let mut doc = CTDocument::new("a\nb\nc".into());
        doc.format(false, 0, 4, LIST).unwrap();
        assert_eq!(doc.source, "- a\n- b\nc");
    }

    #[test]
    fn utf16_counts_and_offsets_match_standard_library() {
        let text = "aé日😀\u{10ffff}e\u{301}👩‍💻".repeat(900);
        let projection = Projection::build(&text, true);
        let mut units = 0;
        for (byte, ch) in text.char_indices() {
            if byte % 97 == 0 {
                assert_eq!(projection.display_offset(&text, byte), units);
                assert_eq!(projection.source_offset(&text, units, false), Some(byte));
                assert_eq!(
                    utf16_len(&text[..byte]),
                    text[..byte].encode_utf16().count()
                );
            }
            units += ch.len_utf16();
        }
        assert_eq!(
            projection.source_offset(&text, units, false),
            Some(text.len())
        );
        assert_eq!(projection.source_offset(&text, units - 1, false), None);
    }

    #[test]
    fn plain_mode_unicode() {
        let mut doc = CTDocument::new("Ж😀x\0".to_owned());
        assert_eq!(doc.edit(false, 2, 1, "a"), None);
        assert_eq!(doc.edit(false, 1, 2, "я"), Some(2));
        assert_eq!(doc.source, "Жяx\0");
    }
}
