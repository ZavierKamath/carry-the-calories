use crate::paper::palette;
use gpui::{
    App, Bounds, ClipboardItem, Context, ElementInputHandler, Entity, EntityInputHandler,
    FocusHandle, HighlightStyle, KeyDownEvent, MouseButton, MouseDownEvent, MouseMoveEvent, Pixels,
    Point, StyledText, TextLayout, UTF16Selection, Window, canvas, div, fill, prelude::*, px, rgb,
    size,
};
use std::ops::Range;
use unicode_segmentation::UnicodeSegmentation;

/// A wrapping field. GPUI's text layout maps clicks and the caret to UTF-8 offsets;
/// the platform input handler exchanges UTF-16 ranges instead.
pub struct Field {
    pub focus: FocusHandle,
    pub text: String,
    pub numeric: bool,
    hint: &'static str,
    anchor: usize,
    cursor: usize,
    mark: Option<Range<usize>>,
    layout: Option<TextLayout>,
}

fn byte(text: &str, offset: usize) -> usize {
    let mut units = 0;
    for (i, c) in text.char_indices() {
        units += c.len_utf16();
        if units > offset {
            return i;
        }
    }
    text.len()
}

impl Field {
    pub fn new(text: String, hint: &'static str, cx: &mut App) -> Entity<Self> {
        cx.new(|cx| Self {
            focus: cx.focus_handle(),
            cursor: text.len(),
            anchor: text.len(),
            text,
            numeric: false,
            hint,
            mark: None,
            layout: None,
        })
    }
    fn selection(&self) -> Range<usize> {
        self.anchor.min(self.cursor)..self.anchor.max(self.cursor)
    }
    fn bytes(&self, r: Range<usize>) -> Range<usize> {
        byte(&self.text, r.start)..byte(&self.text, r.end)
    }
    fn units(&self, r: Range<usize>) -> Range<usize> {
        self.text[..r.start].encode_utf16().count()..self.text[..r.end].encode_utf16().count()
    }
    fn index(&self, p: Point<Pixels>) -> usize {
        self.layout
            .as_ref()
            .map(|l| l.index_for_position(p).unwrap_or_else(|i| i))
            .unwrap_or(0)
            .min(self.text.len())
    }
    fn select(&mut self, index: usize, extend: bool, window: &Window, cx: &mut Context<Self>) {
        self.cursor = index;
        if !extend {
            self.anchor = index;
        }
        window.notify_text_selection_changed(&self.focus);
        cx.notify();
    }
    fn key(&mut self, ev: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) {
        let k = &ev.keystroke;
        let shift = k.modifiers.shift;
        let left = self.text[..self.cursor]
            .grapheme_indices(true)
            .next_back()
            .map_or(0, |(i, _)| i);
        let right = self.cursor
            + self.text[self.cursor..]
                .graphemes(true)
                .next()
                .map_or(0, str::len);
        let selected = self.selection();
        match (k.modifiers.control, k.key.as_str()) {
            (true, "a") => {
                self.anchor = 0;
                self.select(self.text.len(), true, window, cx);
            }
            (true, "c" | "x") if !selected.is_empty() => {
                cx.write_to_clipboard(ClipboardItem::new_string(self.text[selected].into()));
                if k.key == "x" {
                    self.replace_text_in_range(None, "", window, cx);
                }
            }
            (true, "v") => {
                if let Some(item) = cx.read_from_clipboard() {
                    self.paste(item, window, cx);
                }
            }
            (false, "left") => self.select(
                if shift || selected.is_empty() {
                    left
                } else {
                    selected.start
                },
                shift,
                window,
                cx,
            ),
            (false, "right") => self.select(
                if shift || selected.is_empty() {
                    right
                } else {
                    selected.end
                },
                shift,
                window,
                cx,
            ),
            (false, "home") => self.select(0, shift, window, cx),
            (false, "end") => self.select(self.text.len(), shift, window, cx),
            (false, "backspace" | "delete") => {
                if selected.is_empty() {
                    self.anchor = if k.key == "delete" { right } else { left };
                }
                self.replace_text_in_range(None, "", window, cx);
            }
            _ => return,
        }
        cx.stop_propagation();
    }
}

impl EntityInputHandler for Field {
    fn text_for_range(
        &mut self,
        r: Range<usize>,
        actual: &mut Option<Range<usize>>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<String> {
        let bytes = self.bytes(r);
        *actual = Some(self.units(bytes.clone()));
        Some(self.text[bytes].to_owned())
    }
    fn selected_text_range(
        &mut self,
        _: bool,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<UTF16Selection> {
        Some(UTF16Selection {
            range: self.units(self.selection()),
            reversed: self.cursor < self.anchor,
        })
    }
    fn marked_text_range(&self, _: &mut Window, _: &mut Context<Self>) -> Option<Range<usize>> {
        self.mark.clone().map(|r| self.units(r))
    }
    fn unmark_text(&mut self, _: &mut Window, _: &mut Context<Self>) {
        self.mark = None;
    }
    fn replace_text_in_range(
        &mut self,
        r: Option<Range<usize>>,
        text: &str,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let r = r
            .map(|r| self.bytes(r))
            .or(self.mark.take())
            .unwrap_or_else(|| self.selection());
        let end = r.start + text.len();
        self.text
            .replace_range(r, &text.replace(['\n', '\r', '\t'], " "));
        self.select(end, false, w, cx);
        w.notify_text_input_changed(&self.focus);
    }
    fn replace_and_mark_text_in_range(
        &mut self,
        r: Option<Range<usize>>,
        text: &str,
        s: Option<Range<usize>>,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.replace_text_in_range(r, text, w, cx);
        let start = self.cursor - text.len();
        self.mark = (!text.is_empty()).then_some(start..self.cursor);
        if let Some(s) = s {
            self.anchor = start + byte(text, s.start);
            self.cursor = start + byte(text, s.end);
        }
    }
    fn bounds_for_range(
        &mut self,
        r: Range<usize>,
        _: Bounds<Pixels>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<Bounds<Pixels>> {
        let layout = self.layout.as_ref()?;
        Some(Bounds::new(
            layout.position_for_index(byte(&self.text, r.start))?,
            size(px(1.), layout.line_height()),
        ))
    }
    fn character_index_for_point(
        &mut self,
        p: Point<Pixels>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<usize> {
        Some(self.units(0..self.index(p)).end)
    }
}

impl Render for Field {
    fn render(&mut self, w: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let focus = self.focus.clone();
        let active = focus.is_focused(w);
        let selection = self.selection();
        let caret = self.cursor;
        let entity = cx.entity();
        let mut text = StyledText::new(if self.text.is_empty() {
            self.hint.to_string()
        } else {
            self.text.clone()
        });
        if active && !selection.is_empty() {
            text = text.with_highlights([(
                selection,
                HighlightStyle {
                    background_color: Some(rgb(palette().selection).into()),
                    ..Default::default()
                },
            )]);
        }
        let layout = text.layout().clone();
        self.layout = Some(layout.clone());
        div()
            .id("field")
            .relative()
            .w_full()
            .min_h(px(44.))
            .py(px(10.))
            .px(px(4.))
            .cursor_text()
            .border_b_1()
            .border_color(rgb(if active {
                palette().blue
            } else {
                palette().rule
            }))
            .track_focus(&focus)
            .text_size(px(if self.numeric { 16. } else { 17. }))
            .line_height(px(24.))
            .when(self.text.is_empty(), |d| d.text_color(rgb(palette().muted)))
            .on_mouse_down(
                MouseButton::Left,
                cx.listener(|s, e: &MouseDownEvent, w, cx| {
                    let select_all = s.numeric && !s.focus.is_focused(w);
                    w.focus(&s.focus, cx);
                    if select_all {
                        s.anchor = 0;
                        s.select(s.text.len(), true, w, cx);
                        return;
                    }
                    s.select(s.index(e.position), e.modifiers.shift, w, cx);
                }),
            )
            .on_mouse_move(cx.listener(|s, e: &MouseMoveEvent, w, cx| {
                if e.dragging() && s.focus.is_focused(w) {
                    s.select(s.index(e.position), true, w, cx);
                }
            }))
            .on_key_down(cx.listener(Self::key))
            .child(text)
            .child(
                canvas(
                    |_, _, _| (),
                    move |bounds, _, w, cx| {
                        w.handle_input(&focus, ElementInputHandler::new(bounds, entity), cx);
                        if focus.is_focused(w)
                            && let Some(p) = layout.position_for_index(caret)
                        {
                            w.paint_quad(fill(
                                Bounds::new(p, size(px(1.5), layout.line_height())),
                                rgb(palette().blue),
                            ));
                        }
                    },
                )
                .absolute()
                .inset_0(),
            )
    }
}

#[test]
fn maps_utf16_boundaries() {
    assert_eq!(byte("🍐 pie", 2), 4);
    assert_eq!(byte("🍐 pie", 1), 0);
    assert_eq!(byte("é", 1), 2);
}
