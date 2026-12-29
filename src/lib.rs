#[cfg(target_os = "macos")]
mod large_buffers;

use pulldown_cmark::{CodeBlockKind, Event, Options, Parser, Tag};
use std::borrow::Cow;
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
const RULE: u32 = 16384;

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
    text: Option<String>,
    identity_ascii: bool,
    prose: bool,
    segments: Vec<Segment>,
    spans: Vec<CTSpan>,
    inline_wrappers: Vec<(Range<usize>, Range<usize>, u32)>,
    active_inline_wrapper: Option<(Range<usize>, Range<usize>, u32)>,
    links: Vec<(Range<usize>, String)>,
    tables: Vec<CTSpan>,
    table_separators: Vec<(Range<usize>, Range<usize>)>,
    headings: Vec<CTSpan>,
    collapsed: Vec<Range<usize>>,
    elements: Vec<Range<usize>>,
    rules: Vec<Range<usize>>,
    terminal_fence: bool,
    closed_terminal_fence: bool,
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
    if value.is_ascii() {
        return value.len();
    }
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

// Markdown recognizes LF, CRLF and lone CR without normalizing source bytes.
fn markdown_lines(mut source: &str) -> impl Iterator<Item = &str> {
    std::iter::from_fn(move || {
        if source.is_empty() {
            return None;
        }
        let end = source.find(['\n', '\r']).map_or(source.len(), |line_end| {
            line_end
                + if source[line_end..].starts_with("\r\n") {
                    2
                } else {
                    1
                }
        });
        let (line, remainder) = source.split_at(end);
        source = remainder;
        Some(line)
    })
}

fn markdown_parser_input(source: &str) -> Cow<'_, str> {
    let mut lone_cr = source.match_indices('\r').filter_map(|(index, _)| {
        (source.as_bytes().get(index + 1) != Some(&b'\n')).then_some(index)
    });
    let Some(first) = lone_cr.next() else {
        return Cow::Borrowed(source);
    };

    // The parser handles some lone-CR lines as part of fenced-code info strings.
    // Present LF in those positions, keeping every offset aligned to the original.
    let mut normalized = String::with_capacity(source.len());
    let mut start = 0;
    for end in std::iter::once(first).chain(lone_cr) {
        normalized.push_str(&source[start..end]);
        normalized.push('\n');
        start = end + 1;
    }
    normalized.push_str(&source[start..]);
    Cow::Owned(normalized)
}

fn inline_code_body(raw: &str, ticks: usize) -> Range<usize> {
    let mut body = ticks..raw.len() - ticks;
    let text = &raw[body.clone()];
    // Padding separates a literal backtick from the delimiter. As in
    // CommonMark, ignore one space at each edge unless the body is all spaces.
    if text.starts_with(' ') && text.ends_with(' ') && text.bytes().any(|b| b != b' ') {
        body.start += 1;
        body.end -= 1;
    }
    body
}

impl Projection {
    fn text<'a>(&'a self, source: &'a str) -> &'a str {
        self.text.as_deref().unwrap_or(source)
    }

    fn set_identity(&mut self, bytes: usize, units: usize) {
        self.identity_ascii = units == bytes;
        if bytes == 0 {
            self.segments.clear();
        } else if let Some(segment) = self.segments.last_mut() {
            segment.source.end = bytes;
            segment.display.end = units;
        } else {
            self.segments.push(Segment {
                source: 0..bytes,
                display: 0..units,
            });
        }
    }

    fn is_prose(source: &str) -> bool {
        // With no Markdown punctuation, tabs or indentation, only plain
        // paragraphs and line breaks can be parsed. Neither changes rendering.
        let mut line_start = true;
        for byte in source.bytes() {
            match byte {
                b'\r' | b'\n' => line_start = true,
                b' ' if !line_start => {}
                b'A'..=b'Z'
                | b'a'..=b'z'
                | b'.'
                | b','
                | b'!'
                | b'?'
                | b'\''
                | b'"'
                | 0x80..=0xff => {
                    line_start = false;
                }
                _ => return false,
            }
        }
        true
    }

    fn keeps_prose(&self, source: &str, range: &Range<usize>, replacement: &str) -> bool {
        let ordinary_text = |b: u8| b.is_ascii_alphabetic() || !b.is_ascii();
        self.prose
            && source[range.clone()].bytes().all(ordinary_text)
            && replacement.bytes().all(ordinary_text)
            && (!replacement.is_empty()
                || range.start > 0 && !matches!(source.as_bytes()[range.start - 1], b'\r' | b'\n')
                || source.as_bytes().get(range.end) != Some(&b' '))
    }

    #[cfg(test)]
    fn build(source: &str, markdown: bool) -> Self {
        Self::focused(source, markdown, None, &[])
    }
    fn focused(source: &str, markdown: bool, focus: Option<&Range<usize>>, folded: &[u32]) -> Self {
        let mut projection = Self {
            prose: markdown && Self::is_prose(source),
            ..Self::default()
        };
        if !markdown || projection.prose {
            projection.set_identity(source.len(), utf16_len(source));
            return projection;
        }

        let mut headings = Vec::new();
        let mut frames: Vec<Frame> = Vec::new();
        let mut hidden: Vec<Range<usize>> = Vec::new();
        let mut styles: Vec<(Range<usize>, u32)> = Vec::new();
        let mut trailing_code_line = false;
        let mut outer_quote: Option<(usize, Vec<Range<usize>>)> = None;
        let parser_input = markdown_parser_input(source);
        for (event, range) in Parser::new_ext(
            &parser_input,
            Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TABLES,
        )
        .into_offset_iter()
        {
            if !matches!(event, Event::End(_)) {
                if let Some(parent) = frames.last_mut() {
                    parent.child(&range);
                }
            }
            match event {
                Event::Start(tag) => {
                    if matches!(tag, Tag::Table(_)) && frames.is_empty() {
                        let mut lines = markdown_lines(&source[range.clone()]);
                        if let (Some(header), Some(rule)) = (lines.next(), lines.next()) {
                            let start = range.start + header.len();
                            let separator = start..start + rule.len();
                            hidden.push(separator.clone());
                            projection.table_separators.push((range.clone(), separator));
                        }
                    }
                    if let Tag::Heading { level, .. } = &tag {
                        headings.push((range.clone(), *level as u32));
                    }
                    if let Tag::Link { dest_url, .. } = &tag {
                        projection.links.push((range.clone(), dest_url.to_string()));
                    }
                    if matches!(tag, Tag::BlockQuote(_)) {
                        if let Some((_, nested)) = &mut outer_quote {
                            nested.push(range.clone());
                        } else {
                            outer_quote = Some((frames.len(), Vec::new()));
                        }
                    }
                    frames.push(Frame::new(tag, range));
                }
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
                    if terminal_fence {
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
                        if open && frames.is_empty() {
                            projection.open_fence_start = Some(frame.range.start);
                        }
                        projection.closed_terminal_fence |=
                            !open && source[frame.range.clone()].contains(['\n', '\r']);
                    }
                    if frame.style == QUOTE {
                        // Only the outer frame owns the line prefixes. Hiding them a
                        // second time in a parent would mask the active nested line.
                        if outer_quote
                            .as_ref()
                            .is_some_and(|(index, _)| *index == frames.len())
                        {
                            let (_, nested) = outer_quote.take().unwrap();
                            let mut nested = nested.into_iter().peekable();
                            let mut ends = Vec::new();
                            let mut pos = frame.range.start;
                            for line in markdown_lines(&source[frame.range.clone()]) {
                                while ends.last().is_some_and(|end| *end <= pos) {
                                    ends.pop();
                                }
                                while nested
                                    .peek()
                                    .is_some_and(|range| range.start < pos + line.len())
                                {
                                    let range = nested.next().unwrap();
                                    while ends.last().is_some_and(|end| *end <= range.start) {
                                        ends.pop();
                                    }
                                    ends.push(range.end);
                                }
                                let mut body = line;
                                for _ in 0..=ends.len() {
                                    let prefix = body.trim_start_matches([' ', '\t']);
                                    let Some(rest) = prefix.strip_prefix('>') else {
                                        break;
                                    };
                                    body = rest.strip_prefix(' ').unwrap_or(rest);
                                }
                                if body.len() < line.len() {
                                    let element =
                                        pos..pos + line.trim_end_matches(['\r', '\n']).len();
                                    if focus != Some(&element) {
                                        hidden.push(pos..pos + line.len() - body.len());
                                    }
                                    projection.elements.push(element);
                                }
                                pos += line.len();
                            }
                        }
                        styles.push((frame.range, QUOTE));
                        continue;
                    }
                    let mut wrapped = false;
                    if let Some(children) = frame.children {
                        if frame.hide_edges
                            && frame.range.start <= children.start
                            && children.end <= frame.range.end
                        {
                            let mut element = frame.range.clone();
                            while element.end > element.start
                                && matches!(source.as_bytes()[element.end - 1], b'\r' | b'\n')
                            {
                                element.end -= 1;
                            }
                            if frame.style != CODE_BLOCK {
                                projection.elements.push(element.clone());
                                if focus == Some(&element) {
                                    if frame.inline && frame.range != children {
                                        projection.active_inline_wrapper =
                                            Some((frame.range.clone(), children, frame.style));
                                    }
                                    styles.push((frame.range, frame.style));
                                    continue;
                                }
                            }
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
                Event::Rule => {
                    let end = range.start + source[range.clone()].trim_end().len();
                    let rule = range.start..end;
                    projection.rules.push(rule.clone());
                    if focus != Some(&rule) {
                        styles.push((rule, RULE));
                    }
                }
                Event::Code(_) => {
                    let raw = &source[range.clone()];
                    let ticks = raw.bytes().take_while(|b| *b == b'`').count();
                    if ticks > 0 && raw.len() >= 2 * ticks {
                        projection.elements.push(range.clone());
                        let body = inline_code_body(raw, ticks);
                        let inner = range.start + body.start..range.start + body.end;
                        if focus == Some(&range) {
                            projection.active_inline_wrapper = Some((range.clone(), inner, CODE));
                            styles.push((range, CODE));
                            continue;
                        }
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
        // A collapsed section ends at the next heading of equal or higher rank.
        let mut covered = 0;
        let mut controls = Vec::new();
        for (i, (heading, level)) in headings.iter().enumerate() {
            if heading.start < covered {
                continue;
            }
            let end = headings[i + 1..]
                .iter()
                .find(|(_, l)| l <= level)
                .map_or(source.len(), |(r, _)| r.start);
            if heading.end >= end {
                continue;
            }
            let Ok(id) = u32::try_from(i) else { break };
            let title_end = heading.start + source[heading.clone()].trim_end().len();
            controls.push((title_end, id));
            if folded.binary_search(&id).is_ok() {
                covered = end;
                hidden.push(heading.end..end);
                projection.collapsed.push(heading.end..end);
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
        if visible_bytes == source.len() {
            projection.set_identity(source.len(), utf16_len(source));
        } else {
            let mut text = String::with_capacity(visible_bytes);
            projection.segments.reserve_exact(visible_segments);
            let mut start = 0;
            for range in hidden {
                if range.is_empty() || range.end <= start {
                    continue;
                }
                if range.start > start {
                    projection.push_segment(source, start..range.start, &mut text);
                }
                start = range.end;
            }
            projection.push_segment(source, start..source.len(), &mut text);
            projection.text = Some(text);
        }

        let (mut cursor, mut units) = (0, 0);
        for (table, _) in &projection.table_separators {
            units += utf16_len(&source[cursor..table.start]);
            cursor = table.start;
            let location = projection.display_offset(source, table.start);
            let end = projection.display_offset(source, table.end);
            if let Ok(source_offset) = u32::try_from(units) {
                if end > location {
                    projection.tables.push(CTSpan {
                        location,
                        length: end - location,
                        style: source_offset,
                    });
                }
            }
        }
        for (end, id) in controls {
            let location = projection.display_offset(source, end);
            projection.headings.push(CTSpan {
                location,
                length: 0,
                style: id,
            });
        }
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
        let mut counts = [0isize; RULE.trailing_zeros() as usize + 1];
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
                    style: active
                        | ((counts[QUOTE.trailing_zeros() as usize].clamp(0, 16) as u32) << 16),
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

    fn push_segment(&mut self, source: &str, range: Range<usize>, text: &mut String) {
        if range.is_empty() {
            return;
        }
        let start = self
            .segments
            .last()
            .map_or(0, |segment| segment.display.end);
        let value = &source[range.clone()];
        let end = start + utf16_len(value);
        text.push_str(value);
        self.segments.push(Segment {
            source: range,
            display: start..end,
        });
    }

    fn display_offset(&self, source: &str, byte: usize) -> usize {
        if self.identity_ascii {
            return byte;
        }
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
        if self.identity_ascii {
            return (offset <= source.len()).then_some(offset);
        }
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

    fn crosses_hidden_block(&self, range: &Range<usize>, allow_whole_table: bool) -> bool {
        let collapsed = self
            .collapsed
            .partition_point(|fold| fold.end <= range.start);
        if self
            .collapsed
            .get(collapsed)
            .is_some_and(|fold| fold.start < range.end)
        {
            return true;
        }
        let table_index = self
            .table_separators
            .partition_point(|(_, separator)| separator.end <= range.start);
        self.table_separators[table_index..]
            .iter()
            .take_while(|(_, separator)| separator.start < range.end)
            .any(|(table, _)| {
                !allow_whole_table || range.start > table.start || range.end < table.end
            })
    }

    fn source_range(&self, source: &str, location: usize, length: usize) -> Option<Range<usize>> {
        if self.terminal_fence
            && length == 0
            && self.segments.last().map_or(0, |s| s.display.end) == location
        {
            return Some(source.len()..source.len());
        }
        let mut start = self.source_offset(source, location, length != 0)?;
        // At a new line the left edge can precede a hidden heading marker,
        // table alignment row or folded body. Insert on the visible line.
        if length == 0
            && start > 0
            && matches!(source.as_bytes()[start - 1], b'\n' | b'\r')
            && self
                .segments
                .last()
                .is_some_and(|s| location < s.display.end)
        {
            start = self.source_offset(source, location, true)?;
        }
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
    folded: Vec<u32>,
    focus: Option<Range<usize>>,
    last_edit: Option<(usize, usize, usize)>,
}

impl CTDocument {
    fn new(source: String) -> Self {
        Self {
            source,
            projection: None,
            folded: Vec::new(),
            focus: None,
            last_edit: None,
        }
    }

    fn ensure_projection(&mut self, markdown: bool) {
        if !matches!(&self.projection, Some((mode, _)) if *mode == markdown) {
            self.projection = Some((
                markdown,
                Projection::focused(&self.source, markdown, self.focus.as_ref(), &self.folded),
            ));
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
            self.focus = None;
            self.projection = None;
            return Some(location + utf16_len(replacement));
        }
        self.ensure_projection(markdown);
        let projection = &mut self.projection.as_mut()?.1;
        let mut range = projection.source_range(&self.source, location, length)?;
        if projection.keeps_prose(&self.source, &range, replacement) {
            let previous_units = projection.segments.last().map_or(0, |s| s.display.end);
            let inserted = utf16_len(replacement);
            self.last_edit = Some((location, length, inserted));
            self.source.replace_range(range, replacement);
            projection.set_identity(self.source.len(), previous_units - length + inserted);
            return Some(location + inserted);
        }
        let replacing_wrapped = !replacement.is_empty()
            && (projection.segments.len() == 1 && projection.segments[0].source == range
                || projection
                    .inline_wrappers
                    .iter()
                    .any(|(_, inner, _)| *inner == range));
        if location == 0
            && !replacing_wrapped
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
        if projection.crosses_hidden_block(&range, true) {
            return None;
        }
        let source_location = if projection.identity_ascii {
            range.start
        } else {
            utf16_len(&self.source[..range.start])
        };
        let removed = if projection.identity_ascii {
            range.len()
        } else {
            utf16_len(&self.source[range.clone()])
        };
        let separator = if range.is_empty()
            && range.end == self.source.len()
            && projection.closed_terminal_fence
            && !replacement.is_empty()
            && !replacement.starts_with(['\r', '\n'])
        {
            // The final hidden delimiter still needs its own physical line.
            let previous_break = self.source.rfind(['\r', '\n']).unwrap();
            let start = if self.source[..=previous_break].ends_with("\r\n") {
                previous_break - 1
            } else {
                previous_break
            };
            &self.source[start..=previous_break]
        } else {
            ""
        };
        let separator_len = separator.len();
        let before_len = self.source.len();
        let after = range.start + separator.len() + replacement.len();
        let inserted = if retained_edges.is_empty() && separator.is_empty() {
            self.source.replace_range(range, replacement);
            utf16_len(replacement)
        } else {
            retained_edges.sort_by_key(|edge| edge.start);
            let insertion_bytes = separator.len()
                + replacement.len()
                + retained_edges.iter().map(|edge| edge.len()).sum::<usize>();
            let mut insertion = String::with_capacity(insertion_bytes);
            insertion.push_str(separator);
            insertion.push_str(replacement);
            for edge in retained_edges {
                insertion.push_str(&self.source[edge]);
            }
            let inserted = utf16_len(&insertion);
            self.source.replace_range(range, &insertion);
            inserted
        };
        if let Some(active) = &mut self.focus {
            let start = after - replacement.len() - separator_len;
            if active.start <= start && start <= active.end {
                active.end = active
                    .end
                    .saturating_add_signed(self.source.len() as isize - before_len as isize);
            } else {
                self.focus = None;
            }
        }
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
        let (replace, replacement, selection_start, selection_end) =
            if let Some(delimiter) = wrapper {
                let selection = &self.source[range.clone()];
                let existing = self.projection.as_ref().and_then(|(_, projection)| {
                    projection
                        .inline_wrappers
                        .iter()
                        .chain(projection.active_inline_wrapper.iter())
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
                    let (delimiter, padding) = if style == CODE {
                        let mut longest_run = 0;
                        let mut run = 0;
                        for byte in selection.bytes() {
                            run = if byte == b'`' { run + 1 } else { 0 };
                            longest_run = longest_run.max(run);
                        }
                        let padding = selection.starts_with('`')
                            || selection.ends_with('`')
                            || selection.starts_with(' ')
                                && selection.ends_with(' ')
                                && selection.bytes().any(|b| b != b' ');
                        (
                            Cow::Owned("`".repeat(longest_run + 1)),
                            if padding { " " } else { "" },
                        )
                    } else {
                        (Cow::Borrowed(delimiter), "")
                    };
                    let edge_len = delimiter.len() + padding.len();
                    let start = range.start + edge_len;
                    let mut replacement = String::with_capacity(selection.len() + 2 * edge_len);
                    replacement.push_str(&delimiter);
                    replacement.push_str(padding);
                    replacement.push_str(selection);
                    replacement.push_str(padding);
                    replacement.push_str(&delimiter);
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
                let line_anchor = if self.source.as_bytes().get(range.start) == Some(&b'\n')
                    && self.source[..range.start].ends_with('\r')
                {
                    range.start - 1
                } else {
                    range.start
                };
                let start = self.source[..line_anchor]
                    .rfind(['\n', '\r'])
                    .map_or(0, |byte| byte + 1);
                // A selection ending just after a newline doesn't include the next paragraph.
                let before_end = &self.source[..range.end];
                let last = if range.is_empty() {
                    line_anchor
                } else if before_end.ends_with("\r\n") {
                    range.end - 2
                } else if before_end.ends_with(['\n', '\r']) {
                    range.end - 1
                } else {
                    range.end
                };
                let end = self.source[last..]
                    .find(['\n', '\r'])
                    .map_or(self.source.len(), |byte| last + byte);
                let selected = &self.source[start..end];
                let lines = || markdown_lines(selected).chain(selected.is_empty().then_some(""));
                let remove_prefix = lines().all(|line| line.starts_with(prefix));
                let extra = if remove_prefix {
                    0
                } else {
                    lines().count().checked_mul(prefix.len())?
                };
                let mut replacement = String::with_capacity(selected.len().checked_add(extra)?);
                for line in lines() {
                    if remove_prefix {
                        replacement.push_str(line.strip_prefix(prefix)?);
                    } else {
                        replacement.push_str(prefix);
                        replacement.push_str(line);
                    }
                }
                let new_end = start + replacement.len();
                (start..end, replacement, start, new_end)
            };
        if markdown
            && self
                .projection
                .as_ref()?
                .1
                .crosses_hidden_block(&replace, false)
        {
            return None;
        }
        self.source.replace_range(replace, &replacement);
        self.focus = None;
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
    len.write(value.len());
    let mut bytes = Vec::with_capacity(value.len() + 1);
    bytes.extend_from_slice(value.as_bytes());
    bytes.push(0);
    Box::into_raw(bytes.into_boxed_slice()) as *mut c_char
}

/// # Safety
/// A non-null document must be live and accessed on its owning thread.
/// A non-null `count` must point to writable, aligned `usize` storage
/// outside the document. The returned array is borrowed until mutation.
#[no_mangle]
pub unsafe extern "C" fn ct_tables(doc: *const CTDocument, count: *mut usize) -> *const CTSpan {
    if count.is_null() {
        return std::ptr::null();
    }
    count.write(0);
    if let Some((true, p)) = doc.as_ref().and_then(|d| d.projection.as_ref()) {
        count.write(p.tables.len());
        return p.tables.as_ptr();
    }
    std::ptr::null()
}

/// # Safety
/// A non-null document must be live and accessed on its owning thread.
/// A non-null `count` must point to writable, aligned `usize` storage
/// outside the document. The returned array is borrowed until mutation.
#[no_mangle]
pub unsafe extern "C" fn ct_headings(doc: *const CTDocument, count: *mut usize) -> *const CTSpan {
    if count.is_null() {
        return std::ptr::null();
    }
    count.write(0);
    if let Some((true, p)) = doc.as_ref().and_then(|d| d.projection.as_ref()) {
        count.write(p.headings.len());
        return p.headings.as_ptr();
    }
    std::ptr::null()
}

/// Return source UTF-16 offsets of all headings, including nested and hidden
/// headings. Call only when rebasing existing folds across a structural edit.
///
/// # Safety
/// The UTF-8 input must be readable for the call (NULL allowed for zero bytes).
/// A non-null output must address capacity aligned writable usize values,
/// disjoint from the input. Writes up to capacity and returns the total count.
#[no_mangle]
pub unsafe extern "C" fn ct_heading_offsets(
    bytes: *const u8,
    len: usize,
    out: *mut usize,
    capacity: usize,
) -> usize {
    let Some(source) = utf8(bytes, len) else {
        return 0;
    };
    let input = markdown_parser_input(source);
    let parser = Parser::new_ext(
        &input,
        Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TABLES,
    );
    let (mut count, mut last, mut units) = (0, 0, 0);
    for (event, range) in parser.into_offset_iter() {
        if matches!(event, Event::Start(Tag::Heading { .. })) {
            if count < capacity && !out.is_null() {
                units += utf16_len(&source[last..range.start]);
                last = range.start;
                out.add(count).write(units);
            }
            count += 1;
        }
    }
    count
}

/// # Safety
/// A non-null document must be live and exclusive. If `ids` is non-null and
/// `count` is nonzero, it must address `count` initialized `u32`s in one
/// allocation outside the document, aligned and unchanged during this call.
#[no_mangle]
pub unsafe extern "C" fn ct_set_folds(doc: *mut CTDocument, ids: *const u32, count: usize) {
    let Some(doc) = doc.as_mut() else { return };
    let ids = if count == 0 {
        &[]
    } else if ids.is_null() || count > isize::MAX as usize / size_of::<u32>() {
        return;
    } else {
        std::slice::from_raw_parts(ids, count)
    };
    if ids == doc.folded {
        return;
    }
    let mut folded = ids.to_vec();
    folded.sort_unstable();
    folded.dedup();
    if folded != doc.folded {
        doc.folded = folded;
        doc.projection = None;
    }
}

/// Return the Markdown destination for a visible character, if present.
///
/// # Safety
/// A non-null document must be live and accessed on its owning thread.
/// A non-null `len` must point to writable, aligned `usize` storage outside
/// the document. Release the result with [ct_string_free].
#[no_mangle]
pub unsafe extern "C" fn ct_link(
    doc: *const CTDocument,
    index: usize,
    len: *mut usize,
) -> *mut c_char {
    if len.is_null() {
        return std::ptr::null_mut();
    }
    len.write(0);
    let Some(doc) = doc.as_ref() else {
        return std::ptr::null_mut();
    };
    let Some((true, p)) = &doc.projection else {
        return std::ptr::null_mut();
    };
    if !p
        .segments
        .last()
        .is_some_and(|segment| index < segment.display.end)
    {
        return std::ptr::null_mut();
    }
    if let Some(byte) = p.source_offset(&doc.source, index, true) {
        for (range, url) in &p.links {
            if range.contains(&byte) {
                return export(url, len);
            }
        }
    }
    std::ptr::null_mut()
}

/// Return the source UTF-16 anchor of the currently exposed delimiters.
///
/// # Safety
/// The document must be live. The result is usize::MAX when nothing is exposed.
#[no_mangle]
pub unsafe extern "C" fn ct_focus_anchor(doc: *const CTDocument) -> usize {
    let Some(doc) = doc.as_ref() else {
        return usize::MAX;
    };
    doc.focus
        .as_ref()
        .and_then(|r| doc.source.get(..r.start))
        .map_or(usize::MAX, utf16_len)
}

/// Reveal the innermost editable element at the source caret.
///
/// # Safety
/// The document must be live and exclusively borrowed during this call.
#[no_mangle]
pub unsafe extern "C" fn ct_focus(doc: *mut CTDocument, position: usize) -> bool {
    let Some(doc) = doc.as_mut() else {
        return false;
    };
    doc.ensure_projection(true);
    let p = &doc.projection.as_ref().unwrap().1;
    if p.elements.is_empty() && p.rules.is_empty() && doc.focus.is_none() {
        return false;
    }
    let next = byte_at_utf16(&doc.source, position).and_then(|byte| {
        p.elements
            .iter()
            .filter(|r| r.start <= byte && byte <= r.end)
            .chain(p.rules.iter().filter(|r| r.contains(&byte)))
            .min_by_key(|r| r.len())
            .cloned()
    });
    if next == doc.focus {
        return false;
    }
    doc.focus = next;
    doc.projection = None;
    doc.ensure_projection(true);
    true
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
    if len.is_null() {
        return std::ptr::null_mut();
    }
    len.write(0);
    let Some(doc) = doc.as_ref() else {
        return std::ptr::null_mut();
    };
    export(&doc.source, len)
}

fn plain_markdown(source: &str) -> String {
    use pulldown_cmark::TagEnd;
    let options =
        Options::ENABLE_STRIKETHROUGH | Options::ENABLE_TABLES | Options::ENABLE_TASKLISTS;
    let mut out = String::new();
    let parser_input = markdown_parser_input(source);
    for event in Parser::new_ext(&parser_input, options) {
        match event {
            Event::Text(s) | Event::Code(s) => out.push_str(&s),
            Event::SoftBreak | Event::HardBreak => out.push('\n'),
            Event::End(TagEnd::TableCell) => out.push('\t'),
            Event::End(TagEnd::TableHead | TagEnd::TableRow) => {
                if out.ends_with('\t') {
                    out.pop();
                }
                out.push('\n');
            }
            Event::End(
                TagEnd::Item | TagEnd::Paragraph | TagEnd::Heading(_) | TagEnd::CodeBlock,
            ) if !out.ends_with('\n') => {
                out.push('\n');
            }
            Event::Html(s) | Event::InlineHtml(s) => out.push_str(&s),
            Event::TaskListMarker(done) => out.push_str(if done { "☑ " } else { "☐ " }),
            _ => {}
        }
    }
    if !source.ends_with(['\n', '\r']) && out.ends_with('\n') {
        out.pop();
    }
    out
}

/// Return plain text without Markdown delimiters.
///
/// # Safety
/// Same pointer, lifetime and output requirements as [ct_document_source].
#[no_mangle]
pub unsafe extern "C" fn ct_plain_markdown(doc: *const CTDocument, len: *mut usize) -> *mut c_char {
    if len.is_null() {
        return std::ptr::null_mut();
    }
    len.write(0);
    let Some(doc) = doc.as_ref() else {
        return std::ptr::null_mut();
    };
    export(&plain_markdown(&doc.source), len)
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
    if len.is_null() {
        return std::ptr::null_mut();
    }
    len.write(0);
    let Some(doc) = doc.as_mut() else {
        return std::ptr::null_mut();
    };
    if !markdown {
        doc.projection = None;
        return export(&doc.source, len);
    }
    doc.ensure_projection(markdown);
    export(doc.projection.as_ref().unwrap().1.text(&doc.source), len)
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
    let text = doc.projection.as_ref().unwrap().1.text(&doc.source);
    *len = text.len();
    text.as_ptr()
}

/// Release an owned string exported by the document API.
///
/// # Safety
/// A non-null `bytes` must be the exact pointer returned by a string-exporting
/// function in this API, with the original reported byte length `len`.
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
    let mut previous = 0;
    let mut offset = 0;
    for (index, segment) in projection.segments.iter().enumerate() {
        offset += utf16_len(&doc.source[previous..segment.source.start]);
        let pair = pairs.add(index * 2);
        pair.write(offset);
        pair.add(1).write(segment.display.len());
        offset += segment.display.len();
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
    if len.is_null() {
        return std::ptr::null_mut();
    }
    len.write(0);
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
    let Some(replacement) = utf8(replacement, replacement_len) else {
        return false;
    };
    if cursor.is_null() {
        return false;
    };
    let Some(position) = doc.edit(markdown, location, length, replacement) else {
        return false;
    };
    cursor.write(position);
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
    let Some(doc) = doc.as_ref() else {
        return false;
    };
    if loc.is_null() || removed.is_null() || inserted.is_null() {
        return false;
    }
    let Some((old_location, old_length, new_length)) = doc.last_edit else {
        return false;
    };
    loc.write(old_location);
    removed.write(old_length);
    inserted.write(new_length);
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
        let text = if from_markdown {
            doc.ensure_projection(true);
            doc.projection.as_ref().unwrap().1.text(&doc.source)
        } else {
            &doc.source
        };
        return byte_at_utf16(text, *location).is_some()
            && location
                .checked_add(*length)
                .is_some_and(|end| byte_at_utf16(text, end).is_some());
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
/// Non-null `new_loc` and `new_len` must each point to distinct, writable,
/// aligned `usize` storage outside the document.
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
    if new_loc.is_null() || new_len.is_null() {
        return false;
    }
    let Some((location, length)) = doc.format(markdown, location, length, style) else {
        return false;
    };
    new_loc.write(location);
    new_len.write(length);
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
            p.text(src),
            "Заголовок\n\nbold italic and code\n\nlink\n\n- item\n"
        );
        assert!(p.spans.iter().any(|span| span.style == BOLD | ITALIC));
        doc.ensure_projection(false);
        assert_eq!(doc.projection.as_ref().unwrap().1.text(&doc.source), src);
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
                assert_eq!(p.text(&doc.source), expected);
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
        assert_eq!(p.text("~~~rust\r\n"), "");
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
                .edit(true, utf16_len(p.text(&closed.source)), 0, "Outside")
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
        assert_eq!(
            doc.projection.as_ref().unwrap().1.text(&doc.source),
            "😀zbc x yes"
        );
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
    fn markdown_conversion_keeps_code_literal() {
        assert_eq!(
            plain_markdown("# Title\n\n- **one**\n- [two](url)\n\n```\n- literal\n```"),
            "Title\none\ntwo\n- literal"
        );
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
            let projected = doc.projection.as_ref().unwrap().1.text(&doc.source);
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
    fn quote_depth_and_rule() {
        let p = Projection::build("> A\n> B\n> > C\n\n---", true);
        assert_eq!(p.text("> A\n> B\n> > C\n\n---"), "A\nB\nC\n\n---");
        assert!(p.spans.iter().any(|s| s.style >> 16 == 2));
        assert!(p.spans.iter().any(|s| s.style & RULE != 0));
    }
    #[test]
    fn heading_offsets_keep_utf16_and_skip_code() {
        let s = "😀\r\n# First\n\n```\n# not a heading\n```\n\nTitle\n---\n\n## Last\n";
        let mut offsets = [usize::MAX; 3];
        unsafe {
            assert_eq!(
                ct_heading_offsets(s.as_ptr(), s.len(), std::ptr::null_mut(), 0),
                3
            );
            assert_eq!(
                ct_heading_offsets(s.as_ptr(), s.len(), offsets.as_mut_ptr(), 1),
                3
            );
            assert_eq!(offsets, [4, usize::MAX, usize::MAX]);
            assert_eq!(
                ct_heading_offsets(s.as_ptr(), s.len(), offsets.as_mut_ptr(), 3),
                3
            );
        }
        for (i, title) in ["# First", "Title", "## Last"].iter().enumerate() {
            assert_eq!(
                offsets[i],
                s[..s.find(title).unwrap()].encode_utf16().count()
            );
        }
    }

    #[test]
    fn nested_folding() {
        let s = "# A\nintro\n## B\nbody\n# C\nend";
        assert_eq!(
            Projection::focused(s, true, None, &[0, 1]).text(s),
            "A\nC\nend"
        );
        assert_eq!(
            Projection::focused(s, true, None, &[1]).text(s),
            "A\nintro\nB\nC\nend"
        );
    }
    #[test]
    fn table_preserves_source() {
        let s = "| 名 | value |\n| :--- | ---: |\n| ø | 10 |";
        let p = Projection::build(s, true);
        assert_eq!(p.tables.len(), 1);
        assert_eq!(p.text(s), "| 名 | value |\n| ø | 10 |");
        assert_eq!(p.tables[0].length, utf16_len(p.text(s)));
    }
    #[test]
    fn edit_first_table_cell_after_hidden_separator() {
        let mut doc = CTDocument::new("A | B\n--- | ---\nfoo | bar".into());
        assert_eq!(doc.edit(true, 6, 0, "1"), Some(7));
        assert_eq!(doc.source, "A | B\n--- | ---\n1foo | bar");
    }

    #[test]
    fn replacing_single_styled_word_keeps_the_wrapper() {
        for (src, want) in [
            ("**Жук**", "**ёж**"),
            ("[Жук](url)", "[ёж](url)"),
            ("§ Жук", "ёж"),
        ] {
            let mut d = CTDocument::new(src.into());
            let len = utf16_len(Projection::build(src, true).text(src));
            d.edit(true, 0, len, "ёж").unwrap();
            assert_eq!(d.source, want);
        }
    }

    #[test]
    fn nested_quote_focus_keeps_neighbouring_lines_clean() {
        let s = "> One\n> > Two\n> > Three\n\nend";
        let mut d = CTDocument::new(s.into());
        unsafe {
            assert!(ct_focus(&mut d, 11));
        }
        assert_eq!(
            d.projection.as_ref().unwrap().1.text(&d.source),
            "One\n> > Two\nThree\n\nend"
        );
    }

    #[test]
    fn rule_at_end_of_line_remains_visible() {
        let mut d = CTDocument::new("---".into());
        unsafe {
            ct_focus(&mut d, 3);
        }
        assert!(d
            .projection
            .as_ref()
            .unwrap()
            .1
            .spans
            .iter()
            .any(|s| s.style == RULE));
        unsafe {
            ct_focus(&mut d, 1);
        }
        assert!(d.projection.as_ref().unwrap().1.spans.is_empty());
    }

    #[test]
    fn active_markup() {
        let mut d = CTDocument::new("## A\n**ё** and _b_".into());
        unsafe {
            assert!(ct_focus(&mut d, 7));
        }
        assert_eq!(
            d.projection.as_ref().unwrap().1.text(&d.source),
            "A\n**ё** and b"
        );
        assert_eq!(d.edit(true, 5, 0, "!"), Some(6));
        assert_eq!(d.source, "## A\n**ё!** and _b_");
        unsafe {
            assert!(ct_focus(&mut d, 2));
        }
        assert_eq!(
            d.projection.as_ref().unwrap().1.text(&d.source),
            "## A\nё! and b"
        );
    }

    #[test]
    fn plain_mode_unicode() {
        let mut doc = CTDocument::new("Ж😀x\0".to_owned());
        assert_eq!(doc.edit(false, 2, 1, "a"), None);
        assert_eq!(doc.edit(false, 1, 2, "я"), Some(2));
        assert_eq!(doc.source, "Жяx\0");
    }
}

#[cfg(test)]
mod audit_regressions {
    use super::*;

    #[test]
    fn replace_single_visible_structural_block_keeps_delimiters() {
        for (src, replacement, expected) in [
            ("## Old", "New", "## New"),
            ("> Old", "New", "> New"),
            ("```\nold\n```", "new\n", "```\nnew\n```"),
        ] {
            let mut doc = CTDocument::new(src.into());
            let len = utf16_len(Projection::build(src, true).text(src));
            assert!(doc.edit(true, 0, len, replacement).is_some());
            assert_eq!(doc.source, expected);
        }
    }

    #[test]
    fn insertion_at_closed_fence_eof_keeps_closing_delimiter() {
        let mut doc = CTDocument::new("```\nold\n```".into());
        let len = utf16_len(Projection::build(&doc.source, true).text(&doc.source));
        assert!(doc.edit(true, len, 0, "x").is_some());
        assert_eq!(doc.source, "```\nold\n```\nx");
    }

    #[test]
    fn markdown_removal_retains_inline_html() {
        assert_eq!(
            plain_markdown("**before** <span>text</span>"),
            "before <span>text</span>"
        );
    }

    #[test]
    fn markdown_projection_supports_cr_line_breaks() {
        assert_eq!(
            Projection::build("> A\r> B\r", true).text("> A\r> B\r"),
            "A\rB\r"
        );
        assert_eq!(
            Projection::build("A | B\r--- | ---\rfoo | bar", true)
                .text("A | B\r--- | ---\rfoo | bar"),
            "A | B\rfoo | bar"
        );
    }

    #[test]
    fn formatting_supports_cr_line_breaks() {
        let mut doc = CTDocument::new("a\rb\rc".into());
        assert!(doc.format(false, 2, 1, LIST).is_some());
        assert_eq!(doc.source, "a\r- b\rc");
    }

    #[test]
    fn folded_source_stays_out_of_block_formatting() {
        let mut doc = CTDocument::new("# A\nsecret\n# B\nvisible".into());
        doc.folded.push(0);
        let source = doc.source.clone();
        assert_eq!(
            Projection::build(&source, true).text(&source),
            "A\nsecret\nB\nvisible"
        );
        assert_eq!(doc.format(true, 0, 3, LIST), None);
        assert_eq!(doc.source, source);
    }

    #[test]
    fn formatting_uses_distinct_ticks_when_content_contains_backticks() {
        let mut doc = CTDocument::new("a`b".into());
        assert_eq!(doc.format(true, 0, 3, CODE), Some((0, 3)));
        assert_eq!(doc.source, "``a`b``");
        assert!(doc
            .projection
            .as_ref()
            .unwrap()
            .1
            .spans
            .iter()
            .any(|s| s.style == CODE));
    }

    #[test]
    fn audit_seeded_projection_operations() {
        let mut state = 0xcafe_1234_5678_beef_u64;
        let mut sample = |n: usize| {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
            ((state >> 32) as usize) % n
        };
        let alphabet = [
            "a", "😎", "\r", "\n", ">", " ", "-", "*", "\t", "#", "`", "[", "]", "(", ")", "أ",
            "e\u{301}", "\0", "|", "~", "\\",
        ];
        for _ in 0..300 {
            let mut source = String::new();
            for _ in 0..128 {
                source.push_str(alphabet[sample(alphabet.len())]);
            }
            let mut doc = CTDocument::new(source);
            for _ in 0..15 {
                doc.ensure_projection(true);
                let projection = &doc.projection.as_ref().unwrap().1;
                let text = projection.text(&doc.source);
                let units = utf16_len(text);
                for span in &projection.spans {
                    assert!(span.length <= units - span.location);
                }
                let boundaries: Vec<_> = text
                    .char_indices()
                    .map(|(i, _)| utf16_len(&text[..i]))
                    .chain(std::iter::once(units))
                    .collect();
                let a = boundaries[sample(boundaries.len())];
                let b = boundaries[sample(boundaries.len())];
                let (start, end) = (a.min(b), a.max(b));
                let old = doc.source.clone();
                let updated = match sample(4) {
                    0 => doc
                        .edit(true, start, end - start, alphabet[sample(alphabet.len())])
                        .map(|pos| (pos, 0)),
                    1 => doc.edit(true, start, end - start, "").map(|pos| (pos, 0)),
                    2 => doc.format(
                        true,
                        start,
                        end - start,
                        [BOLD, ITALIC, CODE, LIST][sample(4)],
                    ),
                    _ => {
                        unsafe {
                            ct_focus(&mut doc, sample(utf16_len(&old) + 1));
                        }
                        continue;
                    }
                };
                if let Some((pos, count)) = updated {
                    let projection = &doc.projection.as_ref().unwrap().1;
                    assert!(byte_at_utf16(projection.text(&doc.source), pos).is_some());
                    assert!(byte_at_utf16(projection.text(&doc.source), pos + count).is_some());
                    if let Some((loc, removed, inserted)) = doc.last_edit {
                        let old: Vec<_> = old.encode_utf16().collect();
                        let new: Vec<_> = doc.source.encode_utf16().collect();
                        assert_eq!(old[..loc], new[..loc]);
                        assert_eq!(old[loc + removed..], new[loc + inserted..]);
                    }
                } else {
                    assert_eq!(doc.source, old);
                }
            }
        }
    }

    #[test]
    fn nested_quote_projection_preserves_literal_gt_in_fence() {
        for (src, expected) in [
            ("> ```\n> > literal\n> ```\n", "> literal\n\n"),
            (">  > a\r\n>  > b", "a\r\nb"),
        ] {
            assert_eq!(Projection::build(src, true).text(src), expected);
        }
    }

    #[test]
    fn active_inline_content_can_toggle_its_formatting() {
        let mut doc = CTDocument::new("x **bold** y".into());
        unsafe {
            assert!(ct_focus(&mut doc, 4));
        }
        assert_eq!(doc.format(true, 4, 4, BOLD), Some((2, 4)));
        assert_eq!(doc.source, "x bold y");
    }

    #[test]
    fn edit_and_reverse_patch_preserve_table_folds_and_active_markdown() {
        let mut doc = CTDocument::new(
            "# A\r\nsecret 😀\r\n# B\r\n\r\nA | B\r\n--- | ---\r\n**猫** | ok\r\n\r\nend".into(),
        );
        unsafe {
            ct_set_folds(&mut doc, [0].as_ptr(), 1);
            let active = utf16_len(doc.source.split_once("猫").unwrap().0);
            assert!(ct_focus(&mut doc, active));
        }
        let original = doc.source.clone();
        let display = doc.projection.as_ref().unwrap().1.text(&doc.source);
        let location = utf16_len(display.split_once("猫").unwrap().0);
        let cursor = doc.edit(true, location, 1, "👩‍💻").unwrap();
        assert_eq!(doc.source, original.replace("猫", "👩‍💻"));
        let (start, removed, inserted) = doc.last_edit.unwrap();
        let old_range = byte_at_utf16(&original, start).unwrap()
            ..byte_at_utf16(&original, start + removed).unwrap();
        assert!(doc
            .edit(false, start, inserted, &original[old_range])
            .is_some());
        assert_eq!(doc.source, original);
        doc.ensure_projection(true);
        assert!(doc
            .projection
            .as_ref()
            .unwrap()
            .1
            .text(&doc.source)
            .contains("猫 | ok"));
        assert!(!doc
            .projection
            .as_ref()
            .unwrap()
            .1
            .text(&doc.source)
            .contains("secret"));
        assert!(cursor > location);
    }

    #[test]
    fn partial_edit_across_hidden_table_separator_preserves_source() {
        let source = "A | B\n--- | ---\nfoo | bar";
        let mut doc = CTDocument::new(source.into());
        assert_eq!(doc.edit(true, 4, 4, "X"), None);
        assert_eq!(doc.source, source);
        assert!(doc
            .edit(true, 0, utf16_len("A | B\nfoo | bar"), "")
            .is_some());
        assert!(doc.source.is_empty());
    }

    #[test]
    fn code_padding_and_crlf_boundary_stay_reversible() {
        let mut code = CTDocument::new("`x`".into());
        let original = code.source.clone();
        assert!(code.format(false, 0, 3, CODE).is_some());
        assert_eq!(code.source, "`` `x` ``");
        code.ensure_projection(true);
        assert_eq!(
            code.projection.as_ref().unwrap().1.text(&code.source),
            original
        );
        assert_eq!(code.format(true, 0, 3, CODE), Some((0, 1)));
        assert_eq!(code.source, original);
        let mut doc = CTDocument::new("a\r\nb\r\nc".into());
        assert!(doc.format(false, 2, 0, LIST).is_some());
        assert_eq!(doc.source, "- a\r\nb\r\nc");
    }

    #[test]
    fn prose_incremental_path_matches_fresh_parser_projection() {
        let mut doc = CTDocument::new("Hello, world!\r\nCafé?\n".replace("é", "e"));
        doc.ensure_projection(true);
        for (location, length, replacement) in [(0, 1, "h"), (9, 0, "X"), (4, 1, ""), (0, 0, "😀")]
        {
            assert!(doc.edit(true, location, length, replacement).is_some());
            let cached = &doc.projection.as_ref().unwrap().1;
            assert!(cached.prose);
            let actual = cached.text(&doc.source);
            let mut independently_visible = String::new();
            for event in Parser::new(&doc.source) {
                match event {
                    Event::Text(text) => independently_visible.push_str(&text),
                    Event::SoftBreak | Event::HardBreak => independently_visible.push('\n'),
                    Event::End(pulldown_cmark::TagEnd::Paragraph) => {
                        independently_visible.push('\n')
                    }
                    Event::Start(Tag::Paragraph) => {}
                    other => panic!("prose became markup: {other:?}"),
                }
            }
            assert_eq!(actual, doc.source);
            assert_eq!(actual.replace("\r\n", "\n"), independently_visible);
        }
        assert!(doc.edit(true, 0, 0, "    ").is_some());
        assert!(!doc.projection.as_ref().unwrap().1.prose);
        assert!(doc
            .projection
            .as_ref()
            .unwrap()
            .1
            .spans
            .iter()
            .any(|span| span.style == CODE_BLOCK));
    }

    #[test]
    fn prose_cache_rebuilds_for_markers_setext_and_fences() {
        let mut quote = CTDocument::new("Before\rAfter".into());
        quote.ensure_projection(true);
        assert!(quote.projection.as_ref().unwrap().1.prose);
        assert_eq!(quote.edit(true, 7, 0, "> "), Some(7));
        let p = &quote.projection.as_ref().unwrap().1;
        assert!(!p.prose);
        assert_eq!(p.text(&quote.source), "Before\rAfter");
        assert!(p.spans.iter().any(|span| span.style & QUOTE != 0));

        let mut heading = CTDocument::new("Heading\r\n\r\nBody".into());
        heading.ensure_projection(true);
        assert!(heading.projection.as_ref().unwrap().1.prose);
        assert!(heading.edit(true, 7, 0, "\r\n---").is_some());
        let p = &heading.projection.as_ref().unwrap().1;
        assert!(!p.prose);
        assert_eq!(p.text(&heading.source), "Heading\r\n\r\nBody");
        assert!(p.spans.iter().any(|span| span.style == HEADING1 << 1));

        let mut empty = CTDocument::new(String::new());
        empty.ensure_projection(true);
        assert!(empty.projection.as_ref().unwrap().1.prose);
        assert_eq!(empty.edit(true, 0, 0, "```"), Some(3));
        assert_eq!(empty.edit(true, 3, 0, "\r"), Some(0));
        assert_eq!(empty.edit(true, 0, 0, "x"), Some(1));
        assert_eq!(empty.source, "```\rx");
        assert_eq!(plain_markdown(&empty.source), "x");
        let p = &empty.projection.as_ref().unwrap().1;
        assert!(!p.prose);
        assert_eq!(p.text(&empty.source), "x");
        assert!(p.spans.iter().any(|span| span.style == CODE_BLOCK));
    }

    #[test]
    fn link_lookup_requires_a_visible_character() {
        let mut doc = CTDocument::new("[😀](https://example.test)".into());
        doc.ensure_projection(true);
        unsafe {
            let mut len = 0;
            let link = ct_link(&doc, 0, &mut len);
            assert!(!link.is_null());
            assert_eq!(
                std::slice::from_raw_parts(link.cast::<u8>(), len),
                b"https://example.test"
            );
            ct_string_free(link, len);
            assert!(ct_link(&doc, 2, &mut len).is_null());
            assert_eq!(len, 0);
        }
    }

    #[test]
    fn ffi_null_and_uninitialized_output_storage() {
        use std::{mem::MaybeUninit, ptr::null_mut};
        unsafe {
            let doc = ct_document_new(std::ptr::null(), 0);
            assert!(!doc.is_null());
            assert!(ct_document_new(std::ptr::null(), 1).is_null());
            assert!(ct_document_new([0xff].as_ptr(), 1).is_null());
            assert!(ct_tables(doc, null_mut()).is_null());
            assert!(ct_headings(doc, null_mut()).is_null());
            assert_eq!(ct_visible_ranges(doc, null_mut(), 0), 0);
            assert!(!ct_document_edit(
                doc,
                true,
                0,
                0,
                std::ptr::null(),
                0,
                null_mut()
            ));
            let mut cursor = MaybeUninit::uninit();
            let bytes = "😀\0".as_bytes();
            assert!(ct_document_edit(
                doc,
                true,
                0,
                0,
                bytes.as_ptr(),
                bytes.len(),
                cursor.as_mut_ptr()
            ));
            assert_eq!(cursor.assume_init(), 3);
            let mut loc = MaybeUninit::uninit();
            let mut removed = MaybeUninit::uninit();
            let mut inserted = MaybeUninit::uninit();
            assert!(ct_last_edit(
                doc,
                loc.as_mut_ptr(),
                removed.as_mut_ptr(),
                inserted.as_mut_ptr()
            ));
            assert_eq!(
                (
                    loc.assume_init(),
                    removed.assume_init(),
                    inserted.assume_init()
                ),
                (0, 0, 3)
            );
            let mut pairs = [MaybeUninit::<usize>::uninit(); 2];
            assert_eq!(ct_visible_ranges(doc, pairs.as_mut_ptr().cast(), 1), 1);
            assert_eq!((pairs[0].assume_init(), pairs[1].assume_init()), (0, 3));
            let mut count = 5;
            assert!(ct_headings(std::ptr::null(), &mut count).is_null());
            assert_eq!(count, 0);
            ct_set_folds(doc, std::ptr::null(), 1);
            assert!(!ct_document_edit(
                doc,
                false,
                1,
                0,
                std::ptr::null(),
                0,
                cursor.as_mut_ptr()
            ));
            assert!(!ct_document_edit(
                doc,
                true,
                usize::MAX,
                1,
                std::ptr::null(),
                0,
                cursor.as_mut_ptr()
            ));
            ct_document_free(doc);
            ct_document_free(null_mut());
            ct_string_free(null_mut(), usize::MAX);
        }
    }
}
