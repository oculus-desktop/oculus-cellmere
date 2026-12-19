//! What the grid needs to draw: line sizes, the visible cells with their resolved look, and
//! charts as drawing instructions.
//!
//! GridCraft draws its grid in its egui user interface, which Cellmere does not use. The cell look
//! and display text below follow `crates/ui-egui/src/grid/cell_paint.rs` (`look`,
//! `display_text`) at the pinned GridCraft commit; compare them again when bumping it.

use std::collections::{BTreeSet, HashMap};
use std::sync::{Arc, Weak};

use gridcraft_chart::ApproxMeasure;
use gridcraft_engine::cf::{CfCache, CfLook};
use gridcraft_engine::core::{CellRef, MAX_COLS, MAX_ROWS, Value as CellValue};
use gridcraft_engine::model::{BorderLine, Color, HAlign, LineIndex, PatternType, Sheet, Style, Underline, VAlign, Workbook};
use serde_json::{Value, json};

use crate::session::Workbench;

/// A request may not ask for more than a few screens of cells.
const MAX_PANE_ROWS: u32 = 600;
const MAX_PANE_COLS: u32 = 200;
/// How far outside a pane to look for text that spills into it.
const OVERFLOW_REACH: u32 = 20;

#[derive(Default)]
pub struct ViewCache {
    /// The workbook the cached statistics belong to. Any change gives the workbook a new address.
    wb: Weak<Workbook>,
    sheet: usize,
    cf: CfCache,
    lines: Option<(LineIndex, LineIndex)>,
}

pub fn hex(c: [u8; 3]) -> String {
    format!("#{:02x}{:02x}{:02x}", c[0], c[1], c[2])
}

fn color(c: Color, wb: &Workbook) -> Option<String> {
    c.resolve(&wb.theme).map(hex)
}

fn sheet_of(wb: &Workbook, sheet: usize) -> Result<&Sheet, String> {
    wb.sheets.get(sheet).map(|s| s.as_ref()).ok_or_else(|| "no such sheet".to_owned())
}

/// `{count, default, lines: [[index, size], …]}`: only lines that differ from the default size;
/// hidden lines have size 0.
pub fn axis(bench: &mut Workbench, sheet: usize, columns: bool) -> Result<Value, String> {
    let doc = bench.doc()?;
    let sh = sheet_of(&doc.wb, sheet)?;
    let (map, default, count) =
        if columns { (&sh.cols, sh.default_col_width, MAX_COLS) } else { (&sh.rows, sh.default_row_height, MAX_ROWS) };
    let lines: Vec<Value> = map
        .iter()
        .filter_map(|(&i, info)| {
            let size = if info.hidden { 0.0 } else { info.size.unwrap_or(default).max(0.0) };
            (size != default).then(|| json!([i, size]))
        })
        .collect();
    let used = sh.used_range().map(|r| if columns { r.end.col } else { r.end.row });
    let outline: Vec<Value> = map
        .iter()
        .filter(|(_, info)| sh.show_outline_symbols && (info.outline > 0 || info.collapsed))
        .map(|(&i, info)| json!([i, info.outline, info.collapsed]))
        .collect();
    // Lines the user (or the file) sized: number formats no longer widen those columns.
    let sized: Vec<u32> = map.iter().filter(|(_, info)| info.custom).map(|(&i, _)| i).collect();
    let below = if columns { sh.summary_right } else { sh.summary_below };
    Ok(json!({"count": count, "default": default, "lines": lines, "used": used, "outline": outline, "below": below, "sized": sized}))
}

/// The look of one cell after table styles and conditional formats.
fn look(wb: &Workbook, si: usize, sh: &Sheet, c: CellRef, cf: &mut CfCache) -> (Style, Option<CfLook>) {
    let mut style = wb.styles.get(sh.style_id(c)).clone();
    if let Some(t) = sh.table_at(c) {
        style = gridcraft_engine::tables::table_cell_shown_style(wb, si, t, cf.table_edges(sh, t), c);
    }
    let cfl = cf.look(wb, si, c);
    if let Some(st) = cfl.as_ref().and_then(|l| l.style.as_ref()) {
        if st.fill.pattern != PatternType::None {
            style.fill = st.fill;
        }
        if st.font.color != Color::Auto {
            style.font.color = st.font.color;
        }
        style.font.bold |= st.font.bold;
        style.font.italic |= st.font.italic;
        style.font.strike |= st.font.strike;
        if st.font.underline != Underline::None {
            style.font.underline = st.font.underline;
        }
        // In a differential style General means "not set".
        if st.num_fmt.as_str() != "General" {
            style.num_fmt = st.num_fmt.clone();
        }
        let b = &st.borders;
        for (dst, src) in [
            (&mut style.borders.left, b.left),
            (&mut style.borders.right, b.right),
            (&mut style.borders.top, b.top),
            (&mut style.borders.bottom, b.bottom),
        ] {
            if !src.is_none() {
                *dst = src;
            }
        }
    }
    (style, cfl)
}

struct Shown {
    text: String,
    color: Option<String>,
    numeric: bool,
    /// A `*x` number format: the character to repeat and where.
    fill: Option<(char, usize)>,
}

fn display(wb: &Workbook, sh: &Sheet, c: CellRef, v: &CellValue, st: &Style, width: f32, digit_width: f32) -> Shown {
    let plain = |text: String, numeric| Shown { text, color: None, numeric, fill: None };
    if sh.show_formulas
        && let Some(f) = sh.cell(c).and_then(|x| x.formula.as_ref())
    {
        return plain(format!("={}", f.text), false);
    }
    let code = st.num_fmt.as_str();
    if (!sh.show_zeros && v.as_f64() == Some(0.0)) || matches!(v, CellValue::Empty) {
        return plain(String::new(), false);
    }
    if code == "General"
        && let CellValue::Number(n) = v
    {
        // Digits scale with the font; `digit_width` is for the 11 pt default.
        let char_width = (digit_width * st.font.size / 11.0).max(1.0);
        let max = ((width - 4.0) / char_width).floor().max(1.0) as usize;
        return match gridcraft_engine::numfmt::format_general_fit(*n, max.min(11)) {
            Some(t) => plain(t, true),
            None => plain("#".repeat(max), true),
        };
    }
    let f = gridcraft_engine::display::format(v, code, wb);
    Shown { text: f.text, color: f.color.and_then(|c| c.rgb()).map(hex), numeric: f.numeric, fill: f.fill }
}

fn border(line: BorderLine, wb: &Workbook) -> Value {
    if line.is_none() {
        return Value::Null;
    }
    json!([format!("{:?}", line.style).to_lowercase(), color(line.color, wb)])
}

fn style_json(wb: &Workbook, st: &Style, fill: Option<String>) -> Value {
    let a = &st.align;
    json!({
        "font": st.font.name,
        "size": st.font.size,
        "bold": st.font.bold,
        "italic": st.font.italic,
        "underline": st.font.underline != Underline::None,
        "strike": st.font.strike,
        "color": color(st.font.color, wb),
        "fill": fill,
        "borders": [border(st.borders.left, wb), border(st.borders.top, wb), border(st.borders.right, wb), border(st.borders.bottom, wb)],
        "h": match a.h { HAlign::Left => "left", HAlign::Center => "center", HAlign::Right => "right", HAlign::Fill => "fill",
                         HAlign::Justify | HAlign::Distributed => "justify", HAlign::CenterAcross => "across", HAlign::General => "general" },
        "v": match a.v { VAlign::Top => "top", VAlign::Center => "center", _ => "bottom" },
        "wrap": a.wrap,
        "shrink": a.shrink,
        "indent": a.indent,
    })
}

fn fill_of(wb: &Workbook, st: &Style, cfl: Option<&CfLook>) -> Option<String> {
    if let Some(rgb) = cfl.and_then(|l| l.scale_fill) {
        return Some(hex(rgb));
    }
    match st.fill.pattern {
        PatternType::None => None,
        PatternType::Solid => color(st.fill.fg, wb),
        _ => {
            // Patterns are approximated by a blend of foreground and background.
            let fg = st.fill.fg.resolve(&wb.theme).unwrap_or([0, 0, 0]);
            let bg = st.fill.bg.resolve(&wb.theme).unwrap_or([255, 255, 255]);
            let mix = |i: usize| ((u16::from(fg[i]) + u16::from(bg[i]) * 3) / 4) as u8;
            Some(hex([mix(0), mix(1), mix(2)]))
        }
    }
}

/// The parts of a text cell that have their own font, as `[startByte, length, {overrides}]`, while
/// what the cell shows is the text they describe.
fn runs(wb: &Workbook, sh: &Sheet, at: CellRef, value: &CellValue, shown: &str) -> Option<Value> {
    let cell = sh.cell_runs.get(&at)?;
    let CellValue::Text(text) = value else { return None };
    if shown != &text[..] || !cell.valid_for(text) {
        return None;
    }
    let list = cell.runs.iter().map(|run| {
        let f = &run.font;
        let mut font = serde_json::Map::new();
        let mut put = |name: &str, value: Option<Value>| {
            if let Some(value) = value {
                font.insert(name.to_owned(), value);
            }
        };
        put("font", f.name.clone().map(Value::from));
        put("size", f.size.map(Value::from));
        put("bold", f.bold.map(Value::from));
        put("italic", f.italic.map(Value::from));
        put("underline", f.underline.map(|u| (u != Underline::None).into()));
        put("strike", f.strike.map(Value::from));
        // "Automatic" in a run means black again, whatever the cell's own colour.
        put("color", f.color.map(|c| c.resolve(&wb.theme).map_or_else(|| "#000000".into(), |rgb| hex(rgb).into())));
        put("vert", f.vert.map(|v| format!("{v:?}").to_lowercase().into()));
        json!([run.start, run.len, font])
    });
    Some(list.collect::<Vec<_>>().into())
}

struct Pane {
    r0: u32,
    c0: u32,
    r1: u32,
    c1: u32,
}

fn pane(v: &Value) -> Option<Pane> {
    let a = v.as_array()?;
    let at = |i: usize| a.get(i).and_then(Value::as_u64).map(|n| n.min(u64::from(u32::MAX)) as u32);
    let r0 = at(0)?.min(MAX_ROWS - 1);
    let c0 = at(1)?.min(MAX_COLS - 1);
    let r1 = at(2)?.clamp(r0, MAX_ROWS - 1);
    let c1 = at(3)?.clamp(c0, MAX_COLS - 1);
    Some(Pane { r0, c0, r1, c1 })
}

/// Request `{sheet, panes: [[r0,c0,r1,c1], …], digitWidth}`. Reply
/// `{generation, gridlines, headings, styles, cells, merges, charts, buttons, sparklines}`; `cells` lists only
/// cells that show something, with `s` indexing `styles`.
pub fn viewport(bench: &mut Workbench, request: &Value) -> Result<Value, String> {
    let generation = bench.generation();
    let wb = bench.doc()?.wb.clone();
    let si = request.get("sheet").and_then(Value::as_u64).map_or_else(|| wb.active_sheet(), |n| n as usize);
    let sh = sheet_of(&wb, si)?;
    let digit_width = request.get("digitWidth").and_then(Value::as_f64).unwrap_or(7.0) as f32;
    let panes: Vec<Pane> = request.get("panes").and_then(Value::as_array).map(|a| a.iter().filter_map(pane).take(4).collect()).unwrap_or_default();

    let cache = &mut bench.cache;
    if cache.sheet != si || !cache.wb.upgrade().is_some_and(|old| Arc::ptr_eq(&old, &wb)) {
        *cache = ViewCache { wb: Arc::downgrade(&wb), sheet: si, cf: CfCache::default(), lines: None };
    }
    let (rows, cols) = cache.lines.get_or_insert_with(|| {
        (LineIndex::new(&sh.rows, sh.default_row_height, MAX_ROWS), LineIndex::new(&sh.cols, sh.default_col_width, MAX_COLS))
    });

    let mut wanted: BTreeSet<(u32, u32)> = BTreeSet::new();
    let mut merges = Vec::new();
    for p in &panes {
        let shown_cols: Vec<u32> = cols.visible(p.c0, p.c1).take(MAX_PANE_COLS as usize).collect();
        for r in rows.visible(p.r0, p.r1).take(MAX_PANE_ROWS as usize) {
            wanted.extend(shown_cols.iter().map(|&c| (r, c)));
            // The nearest content on either side may spill text into the pane.
            let occupied = |c: &u32| sh.value(CellRef::new(r, *c)) != CellValue::Empty;
            wanted.extend((p.c0.saturating_sub(OVERFLOW_REACH)..p.c0).rev().find(occupied).map(|c| (r, c)));
            wanted.extend((p.c1 + 1..(p.c1 + 1 + OVERFLOW_REACH).min(MAX_COLS)).find(occupied).map(|c| (r, c)));
        }
        for m in &sh.merges {
            if m.start.row <= p.r1 && m.end.row >= p.r0 && m.start.col <= p.c1 && m.end.col >= p.c0 {
                let range = json!([m.start.row, m.start.col, m.end.row, m.end.col]);
                if !merges.contains(&range) {
                    merges.push(range);
                    wanted.insert((m.start.row, m.start.col));
                }
            }
        }
    }

    let plain = Style::default();
    let mut styles: Vec<Value> = Vec::new();
    let mut style_ids: HashMap<String, usize> = HashMap::new();
    let mut cells = Vec::new();
    for &(r, c) in &wanted {
        let at = CellRef::new(r, c);
        let value = sh.value(at);
        let (style, cfl) = look(&wb, si, sh, at, &mut cache.cf);
        let comment = sh.comments.contains_key(&at);
        // Stored links and `HYPERLINK` formulas alike.
        let link = gridcraft_engine::links::cell_link(&wb, si, at).is_some();
        let formula_shown = sh.show_formulas && sh.cell(at).is_some_and(|x| x.formula.is_some());
        let button = crate::filter::header(sh, at);
        if value == CellValue::Empty && !formula_shown && cfl.is_none() && !comment && !link && button.is_none() && style == plain {
            continue;
        }
        let merged = sh.merge_at(at);
        let width = match merged {
            Some(m) => (cols.start(m.end.col + 1) - cols.start(m.start.col)) as f32,
            None => sh.col_width(c),
        };
        let hidden = cfl.as_ref().is_some_and(|l| l.hide_value);
        let shown = display(&wb, sh, at, &value, &style, width, digit_width);
        let runs = runs(&wb, sh, at, &value, &shown.text);
        let json_style = style_json(&wb, &style, fill_of(&wb, &style, cfl.as_ref()));
        let id = *style_ids.entry(json_style.to_string()).or_insert_with(|| {
            styles.push(json_style);
            styles.len() - 1
        });
        let mut cell = json!({"r": r, "c": c, "s": id});
        if let Some(o) = cell.as_object_mut() {
            if !hidden && !shown.text.is_empty() {
                o.insert("t".into(), shown.text.into());
            }
            // A General number with decimals can be rounded further to fit what the grid's font takes.
            if !hidden
                && style.num_fmt.as_str() == "General"
                && let CellValue::Number(n) = &value
                && n.fract() != 0.0
            {
                o.insert("x".into(), (*n).into());
            }
            if let Some(runs) = runs.filter(|_| !hidden) {
                o.insert("runs".into(), runs);
            }
            if shown.numeric {
                o.insert("n".into(), true.into());
            }
            // Booleans and errors are centred under General alignment.
            if matches!(value, CellValue::Bool(_) | CellValue::Error(_)) {
                o.insert("m".into(), true.into());
            }
            if let Some(color) = shown.color {
                o.insert("color".into(), color.into());
            }
            if let Some((ch, index)) = shown.fill {
                o.insert("repeat".into(), json!([ch.to_string(), index]));
            }
            if let Some((fraction, rgb, gradient)) = cfl.as_ref().and_then(|l| l.bar) {
                o.insert("bar".into(), json!([fraction, hex(rgb), gradient]));
            }
            if let Some((set, index)) = cfl.as_ref().and_then(|l| l.icon.as_ref()) {
                o.insert("icon".into(), json!([set, index, gridcraft_engine::cf::icon_count(set)]));
            }
            if let Some(comment) = sh.comments.get(&at) {
                o.insert("comment".into(), true.into());
                let thread = std::iter::once((&comment.author, &comment.text)).chain(comment.replies.iter().map(|(a, t)| (a, t)));
                let text: Vec<String> =
                    thread.map(|(author, text)| if author.is_empty() { text.clone() } else { format!("{author}: {text}") }).collect();
                o.insert("note".into(), text.join("\n").into());
            }
            if link {
                o.insert("link".into(), true.into());
            }
            if let Some(button) = button {
                o.insert("filter".into(), button.filtered.into());
            }
        }
        cells.push(cell);
    }

    let charts: Vec<Value> = sh
        .charts
        .iter()
        .map(|ch| {
            let a = &ch.anchor;
            json!({"id": ch.id, "r": a.cell.row, "c": a.cell.col, "dx": a.dx, "dy": a.dy, "w": a.width, "h": a.height})
        })
        .collect();

    let pictures: Vec<Value> = sh
        .images
        .iter()
        .map(|p| {
            let a = &p.anchor;
            json!({"id": p.id, "r": a.cell.row, "c": a.cell.col, "dx": a.dx, "dy": a.dy, "w": a.width, "h": a.height})
        })
        .collect();

    // Sparklines in the requested cells, as drawing primitives inset 3 points from the cell edges.
    let sparks: Vec<Value> = sh
        .sparklines
        .iter()
        .filter(|sp| wanted.contains(&(sp.cell.row, sp.cell.col)))
        .take(512)
        .map(|sp| {
            let values: Vec<Option<f64>> = match gridcraft_engine::calc::evaluate(&wb, si, sp.cell, &sp.source) {
                CellValue::Array(a) => a.data.iter().map(CellValue::as_f64).collect(),
                value => vec![value.as_f64()],
            };
            let [r, g, b] = sp.color.resolve(&wb.theme).unwrap_or([0x2B, 0x7C, 0xD3]);
            let width = sh.col_width(sp.cell.col) - 6.0;
            let height = sh.row_height(sp.cell.row) - 6.0;
            let primitives = gridcraft_chart::render_sparkline(sp.kind, &values, [r, g, b, 255], sp.markers, width, height);
            json!({"r": sp.cell.row, "c": sp.cell.col, "primitives": primitives})
        })
        .collect();

    // Shapes that run a macro, drawn as buttons.
    let buttons: Vec<Value> = sh
        .shapes
        .iter()
        .filter(|shape| shape.on_action.is_some())
        .take(256)
        .map(|shape| {
            let a = &shape.anchor;
            json!({"id": shape.id, "r": a.cell.row, "c": a.cell.col, "dx": a.dx, "dy": a.dy, "w": a.width, "h": a.height,
                   "text": shape.text})
        })
        .collect();

    // WordArt: decorative text, drawn by the front end from the shape's text properties.
    let word_art: Vec<Value> = sh
        .shapes
        .iter()
        .filter(|shape| shape.kind == gridcraft_engine::model::ShapeKind::WordArt)
        .take(256)
        .map(|shape| {
            let a = &shape.anchor;
            let f = &shape.format;
            let align = match f.align {
                Some(gridcraft_engine::model::ShapeTextAlign::Left) => "left",
                Some(gridcraft_engine::model::ShapeTextAlign::Right) => "right",
                _ => "center",
            };
            json!({"id": shape.id, "r": a.cell.row, "c": a.cell.col, "dx": a.dx, "dy": a.dy, "w": a.width, "h": a.height,
                   "text": shape.text, "size": f.font_size.unwrap_or(36.0), "bold": f.bold, "italic": f.italic, "font": f.font,
                   "fill": f.text_color.and_then(|c| color(c, &wb)),
                   "outline": f.text_outline.and_then(|(c, w)| color(c, &wb).map(|c| json!({"color": c, "width": w}))),
                   "shadow": f.text_shadow.and_then(|c| color(c, &wb)),
                   "align": align, "rotation": shape.rotation})
        })
        .collect();

    Ok(json!({
        "generation": generation,
        "sheet": si,
        "gridlines": sh.show_gridlines,
        "headings": sh.show_headings,
        "styles": styles,
        "cells": cells,
        "merges": merges,
        "charts": charts,
        "pictures": pictures,
        "buttons": buttons,
        "wordArt": word_art,
        "sparklines": sparks,
    }))
}

/// `{primitives: […]}` for one chart, drawn at the given size.
pub fn chart(bench: &mut Workbench, sheet: usize, id: u32, width: f32, height: f32) -> Result<Value, String> {
    let wb = bench.doc()?.wb.clone();
    let sh = sheet_of(&wb, sheet)?;
    let chart = sh.charts.iter().find(|c| c.id == id).ok_or("no such chart")?;
    let data = gridcraft_chart::resolve(&wb, sheet, chart);
    let prims = gridcraft_chart::render(chart, &data, width.clamp(1.0, 4000.0), height.clamp(1.0, 4000.0), &ApproxMeasure);
    let prims = serde_json::to_value(prims).map_err(|e| e.to_string())?;
    Ok(json!({"primitives": prims}))
}
