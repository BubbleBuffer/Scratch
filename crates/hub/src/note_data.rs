//! A shared page as the page program's request (`version` 1): plain data,
//! built from the blocks themselves rather than through markdown, so colours,
//! callouts, columns and widths survive. What is shown is what
//! [`crate::render`] shows: the same link and attachment rules, the same
//! database rows, and the title of a linked page exactly where its markdown
//! names it.

use std::collections::{BTreeSet, HashMap};
use std::io::Read;

use pulldown_cmark::{Alignment, Event, LinkType, Options, Parser, Tag, TagEnd};
use serde_json::{json, Map, Value};
use vault_core::{Block, BlockKind, Mark, MarkKind, Page, Vault};

use crate::render::{self, RenderOpts};

/// Read of a picture to find its size.
const HEAD_BYTES: u64 = 256 << 10;

/// The request for a share of `page` at `<base>/s/<token>`: the reader,
/// links, files and preview of the share the hub writes itself.
pub(crate) fn share_request(v: &Vault, page: &Page, base: &str, token: &str) -> Vec<u8> {
    let asset_base = format!("/s/{token}/a");
    let opts = RenderOpts {
        asset_base: &asset_base,
        link_pages: false,
    };
    let mut preview = json!({
        "url": format!("{base}/s/{token}"),
        "site": "Scratch",
        "icon": { "url": format!("{base}/icon-192.png"), "width": 192, "height": 192 },
    });
    if let Some(id) = render::first_image(&page.blocks) {
        preview["image"] = picture(v, page, &id, format!("{base}{asset_base}/{id}"));
    }
    let mut out = json!({
        "version": 1,
        "note": note(v, page, &opts),
        "page": {
            "icon": "/icon.png",
            "fonts": "/fonts",
            "from": { "label": "Scratch", "url": null },
            "meta": [
                { "name": "robots", "content": "noindex" },
                { "name": "referrer", "content": "no-referrer" },
            ],
            "preview": preview,
        },
    });
    let description = render::description(&page.blocks);
    if !description.is_empty() {
        out["page"]["description"] = description.into();
    }
    out.to_string().into_bytes()
}

/// The note's own picture for the preview: its size when the file says it at
/// once, its caption as the words for it.
fn picture(v: &Vault, page: &Page, id: &str, url: String) -> Value {
    fn caption<'a>(blocks: &'a [Block], id: &str) -> Option<&'a str> {
        blocks.iter().find_map(|b| {
            let this = b.kind == BlockKind::Image && b.target.as_deref() == Some(id);
            this.then_some(b.text.as_str())
                .or_else(|| caption(&b.children, id))
        })
    }
    let mut out = json!({ "url": url });
    let mut head = Vec::new();
    let read = v
        .attachment_path(id.to_string())
        .ok()
        .and_then(|path| std::fs::File::open(path).ok())
        .and_then(|file| file.take(HEAD_BYTES).read_to_end(&mut head).ok());
    if let Some((width, height)) = read.and_then(|_| image_size(&head)) {
        out["width"] = width.into();
        out["height"] = height.into();
    }
    if let Some(alt) = caption(&page.blocks, id).filter(|c| !c.is_empty()) {
        out["alt"] = alt.into();
    }
    out
}

/// The shown size of a PNG, GIF or JPEG, from its first bytes. A JPEG with
/// Exif data may be turned by it, so its size counts as unknown.
fn image_size(b: &[u8]) -> Option<(u32, u32)> {
    let two = |i: usize| -> Option<[u8; 2]> { b.get(i..i + 2)?.try_into().ok() };
    let be16 = |i: usize| two(i).map(|n| u32::from(u16::from_be_bytes(n)));
    let le16 = |i: usize| two(i).map(|n| u32::from(u16::from_le_bytes(n)));
    let be32 = |i: usize| Some(u32::from_be_bytes(b.get(i..i + 4)?.try_into().ok()?));
    if b.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Some((be32(16)?, be32(20)?));
    }
    if b.starts_with(b"GIF8") {
        return Some((le16(6)?, le16(8)?));
    }
    if !b.starts_with(b"\xff\xd8") {
        return None;
    }
    let mut i = 2;
    while *b.get(i)? == 0xff {
        let marker = *b.get(i + 1)?;
        match marker {
            0xe1 if b.get(i + 4..i + 8) == Some(b"Exif") => return None,
            // Start of frame: height, then width.
            0xc0..=0xcf if !matches!(marker, 0xc4 | 0xc8 | 0xcc) => {
                return Some((be16(i + 7)?, be16(i + 5)?));
            }
            _ => i += 2 + be16(i + 2)? as usize,
        }
    }
    None
}

/// The request's `note`: title, icon, properties and blocks.
pub(crate) fn note(v: &Vault, page: &Page, opts: &RenderOpts) -> Value {
    let w = Writer {
        v,
        assets: render::page_assets(page),
        opts,
    };
    // Linked pages are named over each run of blocks between databases, as
    // the markdown writer does.
    let mut blocks = Vec::new();
    let mut run = 0;
    for i in 0..=page.blocks.len() {
        let database = page.blocks.get(i).and_then(|b| match b.kind {
            BlockKind::Database => b.target.as_deref().map(|db| (b, db)),
            _ => None,
        });
        if i < page.blocks.len() && database.is_none() {
            continue;
        }
        let part = &page.blocks[run..i];
        let names = render::link_targets(v, part)
            .into_iter()
            .map(|(name, id)| (id, name))
            .collect();
        blocks.extend(w.blocks(part, &names));
        if let Some((b, db)) = database {
            blocks.extend(w.database(db).map(|d| coloured(d, b)));
        }
        run = i + 1;
    }
    if page.is_database() {
        blocks.extend(w.database(&page.id));
    }
    let mut note = Map::new();
    note.insert("title".into(), render::display_title(page).into());
    if let Some(icon) = page.icon.as_deref().filter(|i| !i.trim().is_empty()) {
        note.insert("icon".into(), icon.into());
    }
    note.insert("properties".into(), w.properties(page).into());
    note.insert("blocks".into(), blocks.into());
    Value::Object(note)
}

fn coloured(mut block: Value, b: &Block) -> Value {
    if let Some(c) = &b.color {
        block["color"] = c.as_str().into();
    }
    block
}

/// A span of text with no marks, or no spans for no text.
fn plain(text: &str) -> Vec<Value> {
    if text.is_empty() {
        Vec::new()
    } else {
        vec![json!({ "text": text })]
    }
}

struct Writer<'a> {
    v: &'a Vault,
    /// The attachments the page may show ([`render::page_assets`]).
    assets: BTreeSet<String>,
    opts: &'a RenderOpts<'a>,
}

impl Writer<'_> {
    /// `names`: linked page id → how the page names it.
    fn blocks(&self, blocks: &[Block], names: &HashMap<String, String>) -> Vec<Value> {
        let mut out = Vec::new();
        let mut previous = None;
        for b in blocks {
            let first = previous != Some(&BlockKind::Numbered);
            previous = Some(&b.kind);
            let Some(mut block) = self.block(b, names) else {
                continue;
            };
            if b.kind == BlockKind::Numbered && first {
                if let Some(start) = b.numbered_start {
                    block["start"] = start.into();
                }
            }
            if !b.children.is_empty() {
                block["children"] = self.blocks(&b.children, names).into();
            }
            out.push(coloured(block, b));
        }
        out
    }

    fn block(&self, b: &Block, names: &HashMap<String, String>) -> Option<Value> {
        let target = b.target.as_deref().unwrap_or("");
        let asset = self.assets.contains(target).then_some(target);
        let mut out = Map::new();
        let mut set = |key: &str, value: Value| {
            out.insert(key.into(), value);
        };
        let spans = || self.spans(&b.text, &b.marks);
        let mut kind = b.kind.as_str();
        match &b.kind {
            BlockKind::Paragraph
            | BlockKind::Heading1
            | BlockKind::Heading2
            | BlockKind::Heading3
            | BlockKind::Bulleted
            | BlockKind::Numbered
            | BlockKind::Quote
            | BlockKind::Toggle
            | BlockKind::ToggleHeading1
            | BlockKind::ToggleHeading2
            | BlockKind::ToggleHeading3 => set("spans", spans().into()),
            BlockKind::Todo => {
                set("spans", spans().into());
                set("checked", b.checked.into());
            }
            BlockKind::Callout => {
                set("spans", spans().into());
                if !target.is_empty() {
                    set("icon", target.into());
                }
            }
            BlockKind::Divider | BlockKind::TableOfContents | BlockKind::Column => {}
            BlockKind::ColumnList => kind = "columns",
            BlockKind::Code => {
                set("text", b.text.as_str().into());
                // The rest of the info string is flags, not the language.
                if let Some(language) = target.split_whitespace().next() {
                    set("language", language.into());
                }
            }
            BlockKind::Query | BlockKind::View => {
                kind = "code";
                set("text", b.text.as_str().into());
                set("language", b.kind.as_str().into());
            }
            BlockKind::Table => return Some(self.table(b, names)),
            // A database below the top level, like a link to a page, shows
            // only that page's name.
            BlockKind::LinkToPage | BlockKind::Database => {
                let id = b.target.as_deref()?;
                kind = "page";
                let name = names.get(id).map(String::as_str).unwrap_or(id);
                set("title", name.into());
                if let Some((url, icon)) = self.open(id) {
                    set("url", url.into());
                    if let Some(icon) = icon {
                        set("icon", icon.into());
                    }
                }
            }
            BlockKind::Image => {
                set("spans", spans().into());
                if let Some(id) = asset {
                    set("url", self.asset_url(id).into());
                }
                if let Some(width) = b.width.filter(|w| (1..100).contains(w)) {
                    set("width", width.into());
                }
            }
            BlockKind::File => {
                set("name", b.text.as_str().into());
                if let Some(id) = asset {
                    set("url", self.asset_url(id).into());
                    if let Ok(info) = self.v.attachment_info(id.to_string()) {
                        set("size", info.size.into());
                    }
                }
            }
            BlockKind::Bookmark => {
                set("spans", spans().into());
                if render::safe_url(target) {
                    set("url", target.trim().into());
                } else if !target.is_empty() {
                    set("title", target.into());
                }
            }
            BlockKind::Embed => {
                kind = "quote";
                let title = b
                    .target
                    .clone()
                    .and_then(|id| self.v.load_page(id).ok())
                    .map(|p| p.title.replace(['\r', '\n'], " "))
                    .unwrap_or_default();
                set("spans", plain(&title).into());
            }
            BlockKind::ChatRef | BlockKind::Unknown(_) => {
                kind = "quote";
                set("spans", spans().into());
            }
        }
        out.insert("kind".into(), kind.into());
        Some(Value::Object(out))
    }

    fn asset_url(&self, id: &str) -> String {
        format!("{}/{id}", self.opts.asset_base)
    }

    /// The viewer's address of page `id` and its icon, when this reader may
    /// open it.
    fn open(&self, id: &str) -> Option<(String, Option<String>)> {
        if !self.opts.link_pages {
            return None;
        }
        let page = render::live_page(self.v, id)?;
        Some((format!("/open/{id}"), page.icon))
    }

    /// Text and its marks as spans that do not overlap.
    fn spans(&self, text: &str, marks: &[Mark]) -> Vec<Value> {
        let chars: Vec<char> = text.chars().collect();
        let len = chars.len() as u32;
        let mut bounds: BTreeSet<u32> = marks
            .iter()
            .flat_map(|m| [m.start.min(len), m.end.min(len)])
            .collect();
        bounds.extend([0, len]);
        let bounds: Vec<u32> = bounds.into_iter().collect();
        bounds
            .windows(2)
            .map(|w| {
                let (start, end) = (w[0], w[1]);
                let mut span = Map::new();
                let part: String = chars[start as usize..end as usize].iter().collect();
                span.insert("text".into(), part.into());
                let (mut link, mut mention) = (None, None);
                for m in marks.iter().filter(|m| m.start <= start && m.end >= end) {
                    let flag = match &m.kind {
                        MarkKind::Bold => "bold",
                        MarkKind::Italic => "italic",
                        MarkKind::Strike => "strike",
                        MarkKind::Code => "code",
                        MarkKind::Underline => "underline",
                        MarkKind::Date(_) => "date",
                        MarkKind::Color(c) => {
                            span.insert("color".into(), c.as_str().into());
                            continue;
                        }
                        MarkKind::Link(url) => {
                            link = Some(url.as_str());
                            continue;
                        }
                        MarkKind::PageLink(id) => {
                            mention = Some(id.as_str());
                            continue;
                        }
                        // A search chip shows its label only.
                        MarkKind::Query(_) => continue,
                    };
                    span.insert(flag.into(), true.into());
                }
                let url = link.and_then(|dest| match render::blob_of(dest) {
                    Some(id) => self.assets.contains(id).then(|| self.asset_url(id)),
                    None => render::safe_url(dest).then(|| dest.trim().to_string()),
                });
                match (url, mention) {
                    (Some(url), _) => {
                        span.insert("url".into(), url.into());
                    }
                    (None, Some(id)) => {
                        span.insert("page".into(), true.into());
                        if let Some((url, _)) = self.open(id) {
                            span.insert("url".into(), url.into());
                        }
                    }
                    (None, None) => {}
                }
                Value::Object(span)
            })
            .collect()
    }

    /// A table block keeps its markdown: its cells are parsed as the markdown
    /// writer parses them.
    fn table(&self, b: &Block, names: &HashMap<String, String>) -> Value {
        let source: Vec<&str> = b.text.lines().map(str::trim_start).collect();
        let source = source.join("\n");
        let options = Options::ENABLE_TABLES
            | Options::ENABLE_STRIKETHROUGH
            | Options::ENABLE_TASKLISTS
            | Options::ENABLE_WIKILINKS;
        // Linked pages by the name the table writes.
        let ids: HashMap<&str, &str> = names
            .iter()
            .map(|(id, name)| (name.as_str(), id.as_str()))
            .collect();
        let mention = |span: &mut Map<String, Value>, name: &str| {
            span.insert("page".into(), true.into());
            if let Some((url, _)) = ids.get(name).and_then(|id| self.open(id)) {
                span.insert("url".into(), url.into());
            }
        };
        let (mut align, mut head, mut rows) = (Vec::new(), Vec::new(), Vec::new());
        let (mut row, mut cell) = (Vec::new(), Vec::<Value>::new());
        let (mut bold, mut italic, mut strike) = (0u32, 0u32, 0u32);
        // What the open link or image adds to the spans inside it.
        let mut around = Map::new();
        for event in Parser::new_ext(&source, options) {
            let (text, code) = match event {
                Event::Text(t) => (t, false),
                Event::Code(t) => (t, true),
                // As on the markdown page: comments are dropped, any other
                // HTML is text.
                Event::Html(h) | Event::InlineHtml(h) => {
                    let t = h.trim();
                    if t.starts_with("<!--") && t.ends_with("-->") {
                        continue;
                    }
                    (h, false)
                }
                Event::Start(Tag::Table(columns)) => {
                    align = columns
                        .iter()
                        .map(|a| match a {
                            Alignment::Center => "center",
                            Alignment::Right => "end",
                            Alignment::None | Alignment::Left => "start",
                        })
                        .collect();
                    continue;
                }
                Event::Start(Tag::Strong) => {
                    bold += 1;
                    continue;
                }
                Event::End(TagEnd::Strong) => {
                    bold -= 1;
                    continue;
                }
                Event::Start(Tag::Emphasis) => {
                    italic += 1;
                    continue;
                }
                Event::End(TagEnd::Emphasis) => {
                    italic -= 1;
                    continue;
                }
                Event::Start(Tag::Strikethrough) => {
                    strike += 1;
                    continue;
                }
                Event::End(TagEnd::Strikethrough) => {
                    strike -= 1;
                    continue;
                }
                Event::Start(Tag::Link {
                    link_type,
                    dest_url,
                    ..
                })
                | Event::Start(Tag::Image {
                    link_type,
                    dest_url,
                    ..
                }) => {
                    if matches!(link_type, LinkType::WikiLink { .. }) {
                        mention(&mut around, &dest_url);
                    } else if let Some(id) = render::blob_of(&dest_url) {
                        if self.assets.contains(id) {
                            around.insert("url".into(), self.asset_url(id).into());
                        }
                    } else if render::safe_url(&dest_url) {
                        around.insert("url".into(), dest_url.trim().into());
                    }
                    continue;
                }
                Event::End(TagEnd::Link | TagEnd::Image) => {
                    around = Map::new();
                    continue;
                }
                Event::End(TagEnd::TableCell) => {
                    row.push(std::mem::take(&mut cell));
                    continue;
                }
                Event::End(TagEnd::TableHead) => {
                    head = std::mem::take(&mut row);
                    continue;
                }
                Event::End(TagEnd::TableRow) => {
                    rows.push(std::mem::take(&mut row));
                    continue;
                }
                _ => continue,
            };
            let mut span = around.clone();
            for (on, flag) in [
                (bold > 0, "bold"),
                (italic > 0, "italic"),
                (strike > 0, "strike"),
                (code, "code"),
            ] {
                if on {
                    span.insert(flag.into(), true.into());
                }
            }
            // The parser splits text at escapes: join what looks the same.
            if let Some(Value::Object(last)) = cell.last_mut() {
                let mut rest = last.clone();
                if let Some(Value::String(before)) = rest.remove("text") {
                    if rest == span && !span.contains_key("page") {
                        last.insert("text".into(), (before + &text).into());
                        continue;
                    }
                }
            }
            span.insert("text".into(), text.into_string().into());
            cell.push(span.into());
        }
        if head.is_empty() {
            // Not a table after all: its words.
            return json!({ "kind": "paragraph", "spans": cell });
        }
        json!({ "kind": "table", "head": head, "rows": rows, "align": align })
    }

    /// The rows and columns of the markdown page's database table.
    fn database(&self, db: &str) -> Option<Value> {
        let db_page = render::live_page(self.v, db)?;
        let schema = self.v.get_schema(db.to_string()).unwrap_or_default();
        let (rows, total) = self
            .v
            .query(Some(db.to_string()), None, vec![], 0, render::MAX_ROWS)
            .map(|r| (r.rows, r.total))
            .unwrap_or_default();
        let mut head = vec![plain("Name")];
        head.extend(schema.iter().map(|d| plain(&d.name)));
        let cells: Vec<Vec<Vec<Value>>> = rows
            .iter()
            .map(|row| {
                let title = if row.title.trim().is_empty() {
                    "Untitled"
                } else {
                    &row.title
                };
                let mut name = json!({ "text": title, "page": true });
                if let Some((url, _)) = self.open(&row.id) {
                    name["url"] = url.into();
                }
                let mut cells = vec![vec![name]];
                cells.extend(schema.iter().map(|d| {
                    let value = row
                        .properties
                        .iter()
                        .find(|p| p.key == d.key)
                        .map(|p| vault_tools::props::display(self.v, &p.value, Some(d)))
                        .unwrap_or_default();
                    plain(&value)
                }));
                cells
            })
            .collect();
        let mut out = json!({
            "kind": "database",
            "title": render::display_title(&db_page),
            "head": head,
            "rows": cells,
        });
        if total > rows.len() as u32 {
            out["total"] = total.into();
        }
        Some(out)
    }

    fn properties(&self, page: &Page) -> Vec<Value> {
        if page.properties.is_empty() {
            return Vec::new();
        }
        let schema = render::schema_of(self.v, page);
        page.properties
            .iter()
            .filter(|p| !p.key.starts_with('$'))
            .map(|p| {
                let def = schema.iter().find(|d| d.key == p.key);
                let name = def.map(|d| d.name.as_str()).unwrap_or(&p.key);
                let value = vault_tools::props::display(self.v, &p.value, def);
                json!({ "name": name, "value": value })
            })
            .collect()
    }
}
