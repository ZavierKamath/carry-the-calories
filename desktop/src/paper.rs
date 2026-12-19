use crate::diary::{Entry, Total, number};
use gpui::{prelude::*, *};
use std::borrow::Cow;

#[derive(Clone, Copy, PartialEq)]
pub enum Appearance {
    Dark,
    Light,
    System,
}

impl Appearance {
    pub fn load() -> Self {
        let value = std::env::home_dir()
            .and_then(|p| std::fs::read_to_string(p.join(".local/state/carry/appearance")).ok());
        match value.as_deref() {
            Some("Light") => Self::Light,
            Some("System") => Self::System,
            _ => Self::Dark,
        }
    }
    pub fn label(self) -> &'static str {
        match self {
            Self::Dark => "Dark",
            Self::Light => "Light",
            Self::System => "System",
        }
    }
    pub fn save(self) -> anyhow::Result<()> {
        let dir = std::env::home_dir()
            .ok_or_else(|| anyhow::anyhow!("Missing home directory"))?
            .join(".local/state/carry");
        std::fs::create_dir_all(&dir)?;
        std::fs::write(dir.join("appearance"), self.label())?;
        Ok(())
    }
    pub fn apply(self, w: &Window) {
        let dark = self == Self::Dark
            || (self == Self::System
                && matches!(
                    w.appearance(),
                    WindowAppearance::Dark | WindowAppearance::VibrantDark
                ));
        DARK.set(dark);
    }
}

// Carry has one window. Fields render separately on the same UI thread.
thread_local! { static DARK: std::cell::Cell<bool> = const { std::cell::Cell::new(true) }; }
pub struct Palette {
    pub paper: u32,
    pub ink: u32,
    pub blue: u32,
    pub rust: u32,
    pub muted: u32,
    pub rule: u32,
    pub highlight: u32,
    pub selection: u32,
}
pub fn palette() -> Palette {
    if DARK.get() {
        Palette {
            paper: 0x16181f,
            ink: 0xf7f2e6,
            blue: 0x8fbaff,
            rust: 0xff9e75,
            muted: 0xb8b5ad,
            rule: 0x454d5c,
            highlight: 0x3f331b,
            selection: 0x334f79,
        }
    } else {
        Palette {
            paper: 0xfffcf4,
            ink: 0x29261f,
            blue: 0x2954cc,
            rust: 0xbf4d2e,
            muted: 0x6e6b63,
            rule: 0xd4dbe0,
            highlight: 0xffedb2,
            selection: 0xcdddff,
        }
    }
}

// The same pen paths as NotebookIcon.swift and Gram.swift, over the original PNG.
pub struct Artwork;
impl AssetSource for Artwork {
    fn load(&self, path: &str) -> anyhow::Result<Option<Cow<'static, [u8]>>> {
        let (view, stroke, paths) = match path {
            "GramDark.png" => {
                return Ok(Some(Cow::Borrowed(include_bytes!(
                    "../../iphone/GramDark.png"
                ))));
            }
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
            "pencil-dark" => (
                24,
                1.8,
                r#"<path fill='#ffcf5c' stroke='#ffcf5c' d='M2.5 20.5l2 -6 12 -12 4.5 4.5 -12 12Z'/><path stroke='#16181f' d='M4.5 14.5L9 19M14 5l4.5 4.5'/><path stroke='#b8b5ad' d='M12 21l9 -.5'/>"#,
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
                r#"<path fill='#fffcf4' stroke='#322c25' d='M154 149V104C96 83 131 1 207 35C235 -3 307 7 325 48C393 17 440 108 389 130L382 172C324 143 214 129 154 149ZM154 117Q254 96 387 141'/>"#,
            ),
            "saved" => (
                460,
                11.,
                r#"<g stroke='#322c25' stroke-width='8'><ellipse cx='195' cy='195' rx='13' ry='16' fill='#f0e6d4' stroke='none'/><ellipse cx='278' cy='205' rx='13' ry='16' fill='#f0e6d4' stroke='none'/><path d='M185 198Q195 185 205 199M268 208Q278 195 288 209'/></g><path stroke='#49b687' d='M368 103l16 16 31 -36'/>"#,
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

pub fn pencil() -> impl IntoElement {
    img(if DARK.get() { "pencil-dark" } else { "pencil" }).size(px(21.))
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
        .font_family("Carry Pantry")
        .font_weight(FontWeight::BOLD)
        .text_size(px(size))
        .line_height(px(size * 1.15))
}
pub fn small() -> Div {
    div()
        .text_size(px(14.))
        .line_height(px(20.))
        .text_color(rgb(palette().muted))
}
pub fn caption() -> Div {
    div()
        .text_size(px(12.))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(palette().muted))
}

pub fn heading(date: String, title: String, role: &'static str, sync: bool) -> Div {
    row()
        .relative()
        .h(px(108.))
        .flex_none()
        .gap_2()
        .child(
            // The curl is baked into Gram's artwork, at (55, 360) on its 460 × 400 canvas.
            canvas(
                |_, _, _| (),
                |bounds, _, w, _| {
                    let end = bounds.bottom_right() - point(px(0.), px(3.));
                    let mut line = PathBuilder::stroke(px(2.3));
                    line.move_to(point(bounds.left() + px(1.), end.y + px(2.)));
                    line.curve_to(
                        end,
                        point(bounds.left() + bounds.size.width * 0.45, end.y - px(5.)),
                    );
                    if let Ok(path) = line.build() {
                        w.paint_path(
                            path,
                            rgb(if DARK.get() { palette().blue } else { 0x325ac5 }),
                        );
                    }
                },
            )
            .absolute()
            .bottom(px(12.6))
            .left_0()
            .right(px(if sync { 132. } else { 97. }))
            .h(px(10.)),
        )
        .child(
            col()
                .flex_1()
                .min_w_0()
                .pb(px(10.))
                .child(small().truncate().child(date))
                .child(
                    written(if title.len() > 7 { 36. } else { 50. })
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
                .child(
                    img(if DARK.get() {
                        "GramDark.png"
                    } else {
                        "Gram.png"
                    })
                    .size_full(),
                )
                .when(matches!(role, "saved" | "chef"), |d| {
                    d.child(
                        div()
                            .absolute()
                            .left(px(87.))
                            .top(px(18.))
                            .size(px(14.))
                            .bg(rgb(palette().paper)),
                    )
                })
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
        .border_color(rgb(palette().rule))
        .text_size(px(12.))
        .font_weight(FontWeight::SEMIBOLD)
        .child(caption().flex_1().child(first))
        .child(numeric("KCAL".into(), palette().blue))
        .child(numeric("PROTEIN".into(), palette().rust))
}
pub fn line(name: String, note: String, t: Total) -> Div {
    row()
        .min_h(px(49.))
        .py(px(6.))
        .border_b_1()
        .border_color(rgb(palette().rule))
        .child(
            col()
                .flex_1()
                .min_w_0()
                .child(div().truncate().child(name))
                .when(!note.is_empty(), |d| {
                    d.child(small().truncate().child(note))
                }),
        )
        .child(numeric(number(t.calories), palette().ink))
        .child(numeric(format!("{}g", number(t.protein)), palette().ink))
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
    total_line(t, false)
}
pub fn total_line(t: Total, highlight: bool) -> Div {
    row()
        .h(px(59.))
        .flex_none()
        .border_t_1()
        .border_color(rgb(palette().muted))
        .text_size(px(19.))
        .font_weight(FontWeight::SEMIBOLD)
        .child(
            written(29.)
                .font_weight(FontWeight::BOLD)
                .flex_1()
                .child("Total"),
        )
        .child(
            row()
                .w(px(170.))
                .flex_none()
                .py_1()
                .when(highlight, |d| d.bg(rgb(palette().highlight)))
                .child(numeric(number(t.calories), palette().blue))
                .child(numeric(format!("{}g", number(t.protein)), palette().rust)),
        )
}
pub fn scroll(id: &'static str) -> Stateful<Div> {
    col()
        .id(id)
        .flex_1()
        .min_h_0()
        .overflow_y_scroll()
        .items_start()
}
