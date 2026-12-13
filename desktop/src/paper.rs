use crate::diary::{Entry, Total, number};
use gpui::{prelude::*, *};
use std::borrow::Cow;

pub const PAPER: u32 = 0xfffcf4;
pub const INK: u32 = 0x29261f;
pub const BLUE: u32 = 0x2954cc;
pub const RUST: u32 = 0xbf4d2e;
pub const MUTED: u32 = 0x6e6b63;
pub const RULE: u32 = 0xd9dfe0;

// The same pen paths as NotebookIcon.swift and Gram.swift, over the original PNG.
pub struct Artwork;
impl AssetSource for Artwork {
    fn load(&self, path: &str) -> anyhow::Result<Option<Cow<'static, [u8]>>> {
        let (view, stroke, paths) = match path {
            "Gram.png" => return Ok(Some(Cow::Borrowed(include_bytes!("../../iphone/Gram.png")))),
            "page" => (
                24,
                1.8,
                r#"<rect x='4' y='3' width='16' height='18' rx='2.5'/><path d='M2 7h4M2 12h4M2 17h4M9 8l7 -.4M9 12l5 -.2'/>"#,
            ),
            "past" => (
                24,
                1.8,
                r#"<rect x='2.5' y='5' width='19' height='16' rx='3'/><path d='M3 10l18 -.4M7 2v5M17 2v5M6 14h1M11 14h1M16 14h1M6 17.5h1M11 17.5h1'/>"#,
            ),
            "mic" => (
                24,
                1.8,
                r#"<rect x='8' y='2' width='8' height='13' rx='4'/><path d='M8 7h2M8 10h2M4.5 11C4.5 21 19.5 21 19.5 11M12 19v3M8 22h8M2 5l2 1.5M20 6.5l2 -1.5'/>"#,
            ),
            "pencil" => (
                24,
                1.8,
                r#"<path fill='#ffcf5c' stroke='#514b40' d='M2.5 20.5l2 -6 12 -12 4.5 4.5 -12 12Z M5 14.5l4 4M14 5l4.5 4.5M12 21l9 -.5'/>"#,
            ),
            "book" => (
                24,
                1.8,
                r#"<path stroke='#2954cc' d='M12 6Q8 2.8 2 4V19Q8 18 12 21V6Q16 2.8 22 4V19Q16 18 12 21M5 9l4 .5M5 13l3 .3'/><path fill='#bf4d2e' stroke='none' d='M15 4v9l2 -2 2 2V4Z'/>"#,
            ),
            "sync" => (
                24,
                1.8,
                r#"<path d='M4 10a8 8 0 0 1 14 -4l2 3M20 4v5h-5M20 14a8 8 0 0 1 -14 4l-2 -3M4 20v-5h5'/>"#,
            ),
            "chef" => (
                460,
                11.,
                r#"<path fill='#fffcf4' stroke='#322c25' d='M178 143L174 98C115 61 169 0 222 35C243 -2 304 3 320 42C377 22 394 94 344 112L334 154C294 132 222 123 178 143ZM176 113C223 93 296 103 341 125'/>"#,
            ),
            "review" => (
                460,
                11.,
                r#"<g stroke='#2954cc'><circle cx='191' cy='198' r='39'/><circle cx='284' cy='207' r='39'/><path d='M130 175l22 13M230 197l15 1M323 205l42 -18'/></g>"#,
            ),
            "listen" => (
                460,
                11.,
                r#"<g stroke='#322c25'><path d='M119 191C123 3 386 13 388 202'/><rect fill='#2954cc' x='101' y='153' width='55' height='90' rx='24'/><rect fill='#2954cc' x='354' y='174' width='55' height='90' rx='24'/></g>"#,
            ),
            _ => return Ok(None),
        };
        let h = if view == 460 { 400 } else { view };
        Ok(Some(Cow::Owned(format!(r#"<svg xmlns='http://www.w3.org/2000/svg' width='{view}' height='{h}' viewBox='0 0 {view} {h}' fill='none' stroke='black' stroke-width='{stroke}' stroke-linecap='round' stroke-linejoin='round'>{paths}</svg>"#).into_bytes())))
    }
    fn list(&self, _: &str) -> anyhow::Result<Vec<SharedString>> {
        Ok(vec![])
    }
}

pub fn icon(name: &'static str, color: u32, side: f32) -> impl IntoElement {
    svg().path(name).size(px(side)).text_color(rgb(color))
}
pub fn row() -> Div {
    div().flex().items_center().w_full()
}
pub fn col() -> Div {
    div().flex().flex_col().w_full()
}
pub fn written(size: f32) -> Div {
    div()
        .font_family("Liberation Serif")
        .text_size(px(size))
        .line_height(px(size * 1.15))
}
pub fn small() -> Div {
    div()
        .text_size(px(14.))
        .line_height(px(20.))
        .text_color(rgb(MUTED))
}
pub fn caption() -> Div {
    div()
        .text_size(px(12.))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(MUTED))
}

pub fn heading(date: String, title: String, role: &'static str, sync: bool) -> Div {
    row()
        .relative()
        .h(px(108.))
        .flex_none()
        .gap_2()
        .child(
            div()
                .absolute()
                .bottom(px(13.))
                .left_0()
                .right(px(if sync { 134. } else { 99. }))
                .h(px(2.))
                .bg(rgb(BLUE))
                .rounded_full(),
        )
        .child(
            col()
                .flex_1()
                .min_w_0()
                .pb(px(10.))
                .child(small().truncate().child(date))
                .child(
                    written(if title.len() > 9 { 38. } else { 52. })
                        .truncate()
                        .child(title),
                ),
        )
        .child(
            div()
                .relative()
                .w(px(110.))
                .h(px(96.))
                .flex_none()
                .child(img("Gram.png").size_full())
                .when(!role.is_empty(), |d| {
                    d.child(img(role).absolute().inset_0().size_full())
                }),
        )
}

fn numeric(label: String, color: u32) -> Div {
    div()
        .w(px(85.))
        .flex_none()
        .text_right()
        .text_color(rgb(color))
        .child(label)
}
pub fn labels(first: &'static str) -> Div {
    row()
        .h(px(38.))
        .flex_none()
        .border_b_1()
        .border_color(rgb(0xaaa9a2))
        .text_size(px(12.))
        .font_weight(FontWeight::SEMIBOLD)
        .child(caption().flex_1().child(first))
        .child(numeric("KCAL".into(), BLUE))
        .child(numeric("PROTEIN".into(), RUST))
}
pub fn line(name: String, note: String, t: Total) -> Div {
    row()
        .min_h(px(49.))
        .py(px(6.))
        .border_b_1()
        .border_color(rgb(RULE))
        .child(
            col()
                .flex_1()
                .min_w_0()
                .child(div().truncate().child(name))
                .when(!note.is_empty(), |d| {
                    d.child(small().truncate().child(note))
                }),
        )
        .child(numeric(number(t.calories), 0x514f48))
        .child(numeric(format!("{}g", number(t.protein)), 0x514f48))
}
pub fn food(e: &Entry) -> Div {
    let (name, note) = match e.name.split_once(" · ") {
        Some((name, note)) => (name.to_owned(), note.to_owned()),
        None => (
            e.name.clone(),
            e.grams
                .filter(|g| *g > 0.)
                .map(|g| format!("{} g", number(g)))
                .unwrap_or_default(),
        ),
    };
    line(
        name,
        note,
        Total {
            calories: e.calories,
            protein: e.protein,
        },
    )
}
pub fn total(t: Total) -> Div {
    row()
        .h(px(59.))
        .flex_none()
        .border_t_1()
        .border_color(rgb(0x56544e))
        .text_size(px(19.))
        .font_weight(FontWeight::SEMIBOLD)
        .child(
            written(29.)
                .font_weight(FontWeight::NORMAL)
                .flex_1()
                .child("Total"),
        )
        .child(numeric(number(t.calories), BLUE))
        .child(numeric(format!("{}g", number(t.protein)), RUST))
}
pub fn scroll(id: &'static str) -> Stateful<Div> {
    col()
        .id(id)
        .flex_1()
        .min_h_0()
        .overflow_y_scroll()
        .items_start()
}
