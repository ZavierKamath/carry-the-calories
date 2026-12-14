use super::*;

fn tap(cx: &Context<Notebook>, id: impl Into<ElementId>, action: Action) -> Stateful<Div> {
    div()
        .id(id)
        .cursor_pointer()
        .flex_none()
        .hover(|d| d.bg(rgba(0x2954cc0d)))
        .on_click(cx.listener(move |s, _, w, cx| s.action(action, w, cx)))
}
fn link(cx: &Context<Notebook>, text: &'static str, action: Action) -> Stateful<Div> {
    tap(cx, text, action)
        .flex()
        .items_center()
        .gap_2()
        .px_1()
        .h(px(42.))
        .text_color(rgb(BLUE))
        .text_size(px(15.))
        .child(text)
}
fn primary(cx: &Context<Notebook>, text: &'static str, action: Action) -> Stateful<Div> {
    tap(cx, text, action)
        .flex()
        .flex_1()
        .min_w_0()
        .items_center()
        .justify_center()
        .gap_2()
        .h(px(52.))
        .rounded_full()
        .text_size(px(17.))
        .font_weight(FontWeight::SEMIBOLD)
        .text_color(rgb(0xffffff))
        .bg(rgb(BLUE))
        .hover(|d| d.bg(rgb(0x2047b9)))
        .active(|d| d.bg(rgb(0x193da5)))
        .when(matches!(action, Action::Dictate(_)), |d| {
            d.child(icon("mic", 0xffffff, 23.))
        })
        .child(text)
}
fn footer(cx: &Context<Notebook>, text: &'static str, action: Action) -> Div {
    row()
        .flex_none()
        .gap_6()
        .py_2()
        .child(link(cx, "Cancel", Action::Back).text_color(rgb(MUTED)))
        .child(primary(cx, text, action))
}
fn hint(s: &'static str) -> Div {
    written(19.)
        .w_full()
        .py_8()
        .text_center()
        .italic()
        .text_color(rgb(MUTED))
        .child(s)
}

impl Notebook {
    fn nav(&self, cx: &Context<Self>) -> Div {
        let tab = |title: &'static str, mark, active, action| {
            let color = if active { BLUE } else { MUTED };
            tap(cx, title, action)
                .w(px(62.))
                .flex()
                .flex_col()
                .items_center()
                .gap_1()
                .py_1()
                .text_color(rgb(color))
                .text_size(px(13.))
                .child(icon(mark, color, 26.))
                .child(title)
        };
        row()
            .gap_3()
            .py_2()
            .flex_none()
            .child(tab(
                "Today",
                "page",
                self.page == Page::Note && self.day == self.current,
                Action::Day(today()),
            ))
            .child(primary(cx, "Dictate", Action::Dictate(false)))
            .child(tab(
                "Past",
                "past",
                self.page == Page::Past || self.day != self.current,
                Action::Past,
            ))
    }
    fn note(&self, cx: &Context<Self>) -> Div {
        let mut list = scroll("foods");
        for (i, e) in self.diary.on(self.day).iter().enumerate() {
            list = list.child(
                tap(cx, ("log", i), Action::Edit(e.id))
                    .w_full()
                    .child(food(e)),
            );
        }
        if self.diary.on(self.day).is_empty() {
            list = list.child(hint(if self.loaded {
                "Tap Dictate and say what you ate."
            } else if self.syncing {
                "Opening your note…"
            } else {
                "Couldn't open your note."
            }));
        }
        let mut result = col().flex_1().min_h_0().child(labels("FOOD")).child(list);
        if self.loaded {
            result = result.child(total(
                self.diary
                    .totals
                    .get(&self.day)
                    .copied()
                    .unwrap_or_default(),
            ));
        }
        result
            .child(
                row()
                    .justify_between()
                    .flex_none()
                    .child(
                        tap(cx, "add", Action::Manual).child(
                            row()
                                .gap_2()
                                .h(px(42.))
                                .child(img("pencil").size(px(21.)))
                                .child(small().child("Add manually")),
                        ),
                    )
                    .child(
                        tap(cx, "recipes", Action::Book).child(
                            row()
                                .gap_2()
                                .h(px(42.))
                                .text_size(px(15.))
                                .text_color(rgb(BLUE))
                                .child(img("book").size(px(21.)))
                                .child("Recipes"),
                        ),
                    ),
            )
            .child(self.nav(cx))
    }
    fn history(&self, cx: &Context<Self>) -> Div {
        let bars = chart(&self.diary.totals, self.current, self.period);
        let mut list = scroll("history").child(row().justify_between().flex_none().children(
            [7, 14, 30].map(|n| {
                tap(cx, ("period", n as u64), Action::Range(n as u64))
                    .py_2()
                    .text_size(px(14.))
                    .text_color(rgb(if self.period == n as u64 { BLUE } else { MUTED }))
                    .child(format!("{n} days"))
            }),
        ));
        if !bars.is_empty() {
            let count = bars.len() as f64;
            let average = Total {
                calories: bars.iter().map(|(t, _)| t.calories).sum::<f64>() / count,
                protein: bars.iter().map(|(t, _)| t.protein).sum::<f64>() / count,
            };
            let peak = bars.iter().map(|(t, _)| t.calories).fold(1., f64::max);
            list = list
                .child(row().h(px(88.)).items_end().gap_1().flex_none().children(
                    bars.into_iter().map(|(t, estimate)| {
                        div()
                            .flex_1()
                            .h(px((80. * t.calories / peak) as f32))
                            .rounded_t_sm()
                            .bg(rgb(if estimate { 0xbac9f1 } else { BLUE }))
                    }),
                ))
                .child(
                    line(
                        "Daily average".into(),
                        "Pale bars include estimates".into(),
                        average,
                    )
                    .flex_none(),
                );
        }
        list = list.child(labels("DAY"));
        let mut dates: Vec<_> = (1..=self.period)
            .map(|i| self.current - Days::new(i))
            .collect();
        let last = *dates.last().unwrap();
        dates.extend(self.diary.totals.range(..last).rev().map(|(&d, _)| d));
        for (i, day) in dates.into_iter().enumerate() {
            let name = day
                .format(if (self.current - day).num_days() > 300 {
                    "%b %-d, %Y"
                } else {
                    "%a, %b %-d"
                })
                .to_string();
            let item = if let Some(t) = self.diary.totals.get(&day) {
                line(name, String::new(), *t)
            } else {
                row()
                    .h(px(46.))
                    .border_b_1()
                    .border_color(rgb(RULE))
                    .justify_between()
                    .child(name)
                    .child(small().child("Add food"))
            };
            list = list.child(tap(cx, ("past", i), Action::Day(day)).w_full().child(item));
        }
        col().flex_1().min_h_0().child(list).child(self.nav(cx))
    }
    fn book(&self, cx: &Context<Self>) -> Div {
        let mut list = scroll("book");
        if self.book.is_empty() {
            list = list.child(hint("Dictate a recipe to save your first batch."));
        }
        for (i, r) in self.book.iter().enumerate() {
            let date = r
                .saved_at
                .as_deref()
                .and_then(|d| d.get(..10))
                .unwrap_or_default();
            list = list.child(
                tap(cx, ("batch", i), Action::Portion(i))
                    .w_full()
                    .py_3()
                    .border_b_1()
                    .border_color(rgb(RULE))
                    .child(written(22.).child(r.label()))
                    .child(small().child(format!("{} g   ·   {date}", number(r.weight())))),
            );
        }
        col()
            .flex_1()
            .min_h_0()
            .child(list)
            .child(
                row()
                    .flex_none()
                    .justify_between()
                    .child(link(cx, "Back", Action::Back))
                    .child(link(cx, "Type recipe", Action::Type(true))),
            )
            .child(row().flex_none().py_2().child(primary(
                cx,
                "Dictate recipe",
                Action::Dictate(true),
            )))
    }
    fn recipe_detail(&self, r: &Recipe) -> Div {
        let t = r.nutrition();
        let mut detail = col()
            .flex_none()
            .py_3()
            .child(written(25.).child(r.label()))
            .child(small().child(format!(
                "Batch   ·   {} g   ·   {} kcal   ·   {}g protein",
                number(r.weight()),
                number(t.calories),
                number(t.protein)
            )))
            .child(labels("INGREDIENT"));
        for i in &r.ingredients {
            let estimated = matches!(i.source.as_deref(), None | Some("" | "Estimated by Carry"));
            let note = format!(
                "{} g{}",
                number(i.grams),
                if estimated { " · Estimated" } else { "" }
            );
            detail = detail.child(line(
                i.name.clone(),
                note,
                Total {
                    calories: i.calories * i.grams / i.basis_g,
                    protein: i.protein_g * i.grams / i.basis_g,
                },
            ));
        }
        detail
    }
    fn portion(&self, cx: &Context<Self>) -> Div {
        col()
            .flex_1()
            .min_h_0()
            .child(scroll("portion").child(self.recipe_detail(&self.book[self.selected])))
            .child(caption().child("YOUR PORTION"))
            .child(self.fields[0].clone())
            .child(footer(cx, "Review portion", Action::Next))
    }
    fn compose_view(&self, cx: &Context<Self>) -> Div {
        let listening = self.recording.is_some();
        let prompt = if self.recipe {
            "Tell me the recipe name, ingredients and amounts. Include the cooked weight if you know it."
        } else {
            "Say what you ate, ask about your diary or describe a change. For a recipe portion, include grams or a fraction."
        };
        let mut list = scroll("transcript").child(written(22.).py_5().flex_none().child(prompt));
        if listening {
            list=list.child(small().child("Up to 3 minutes. Finish sends audio to Superwhisper, which may use cloud transcription. Carry receives the text."))
                .child(link(cx,"Type instead",Action::Type(self.recipe)));
        } else if self.busy.is_none() {
            list = list.child(self.fields[0].clone());
        } else {
            list = list.child(small().child(self.value(0, cx)));
        }
        col().flex_1().min_h_0().child(list).child(if listening {
            footer(cx, "Finish", Action::Stop)
        } else {
            footer(cx, "Review", Action::Next)
        })
    }
    fn voice_review(&self, plan: &VoiceReview, cx: &Context<Self>) -> Div {
        let mut list = scroll("voice-review");
        if let Some(answer) = &plan.answer {
            list = list.child(
                written(22.)
                    .w_full()
                    .flex_none()
                    .py_3()
                    .child(answer.clone()),
            );
        }
        for line in &plan.lines {
            list = list.child(
                div()
                    .w_full()
                    .flex_none()
                    .py_3()
                    .border_b_1()
                    .border_color(rgb(RULE))
                    .child(line.clone()),
            );
        }
        if let Some(question) = &plan.question {
            list = list.child(
                written(22.)
                    .w_full()
                    .flex_none()
                    .py_3()
                    .text_color(rgb(BLUE))
                    .child(question.clone()),
            );
        }
        let body = col().flex_1().min_h_0().child(list);
        if let Some(field) = self.fields.first() {
            return body
                .child(
                    div()
                        .id("reply")
                        .w_full()
                        .flex_none()
                        .max_h(px(100.))
                        .overflow_y_scroll()
                        .child(field.clone()),
                )
                .child(footer(cx, "Send reply", Action::Next));
        }
        let buttons = row()
            .flex_none()
            .gap_3()
            .py_2()
            .child(link(cx, "Cancel", Action::Back).text_color(rgb(MUTED)))
            .child(link(cx, "Revise", Action::Revise));
        if self.confirming {
            body.child(
                small()
                    .flex_none()
                    .text_color(rgb(RUST))
                    .child("Apply these changes? This can't be undone."),
            )
            .child(
                buttons.child(
                    primary(cx, "Confirm changes", Action::Next)
                        .bg(rgb(RUST))
                        .hover(|d| d.bg(rgb(0xa43d25))),
                ),
            )
        } else {
            body.child(buttons.child(primary(cx, "Save changes", Action::Next)))
        }
    }
    fn review(&self, cx: &Context<Self>) -> Div {
        if let Some(plan) = &self.voice {
            return self.voice_review(plan, cx);
        }
        let mut list = scroll("review");
        if let Some(r) = &self.draft.batch {
            list = list.child(self.recipe_detail(r));
        }
        if !self.draft.rows.is_empty() {
            list = list.child(labels("ADD TO DIARY"));
            for (i, e) in self.draft.rows.iter().enumerate() {
                list = list.child(
                    tap(cx, ("draft", i), Action::Edit(e.id))
                        .w_full()
                        .child(food(e)),
                );
            }
        } else {
            list = list.child(
                small()
                    .py_2()
                    .child("Only the recipe will be saved. Nothing goes in your diary."),
            );
        }
        if !self.transcript.is_empty() {
            list = list.child(link(cx, "Revise description", Action::ChangeText));
        }
        let title = match (self.draft.batch.is_some(), self.draft.rows.is_empty()) {
            (true, true) => "Save recipe",
            (true, false) => "Save both",
            _ => "Add to diary",
        };
        col()
            .flex_1()
            .min_h_0()
            .child(list)
            .child(footer(cx, title, Action::Next))
    }
    fn editor(&self, cx: &Context<Self>) -> Div {
        let entry = self.editing.as_ref().unwrap();
        let mut list = scroll("editor");
        for (label, field) in ["FOOD", "KCAL", "PROTEIN (G)", "WEIGHT (G)"]
            .into_iter()
            .zip(&self.fields)
        {
            list = list.child(
                col()
                    .flex_none()
                    .pt_4()
                    .child(caption().child(label))
                    .child(field.clone()),
            );
        }
        if !entry.name.is_empty() {
            let text = if self.confirming {
                "Confirm deletion"
            } else if self.draft.rows.is_empty() {
                "Delete entry"
            } else {
                "Remove from draft"
            };
            list = list.child(link(cx, text, Action::Delete).text_color(rgb(RUST)));
        }
        col().flex_1().min_h_0().child(list).child(footer(
            cx,
            if self.draft.rows.is_empty() {
                "Save"
            } else {
                "Done"
            },
            Action::Next,
        ))
    }
}

impl Render for Notebook {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let mut date = self.day.format("%a, %B %-d").to_string();
        let (title, role) = match self.page {
            Page::Note => (
                if self.day == self.current {
                    "Today".into()
                } else {
                    self.day.format("%b %-d").to_string()
                },
                if !self.diary.on(self.day).is_empty() {
                    ""
                } else {
                    "chef"
                },
            ),
            Page::Past => {
                date = format!("Last {} days", self.period);
                ("Past".into(), "")
            }
            Page::Book => ("Recipes".into(), "chef"),
            Page::Portion => ("Portion".into(), "chef"),
            Page::Compose if self.recording.is_some() => ("Listening…".into(), "listen"),
            Page::Compose => (
                (if self.recipe { "Recipe" } else { "Diary" }).into(),
                "listen",
            ),
            Page::Review => ("Review".into(), "review"),
            Page::Edit => (
                if self.editing.as_ref().unwrap().name.is_empty() {
                    "Add food"
                } else {
                    "Edit food"
                }
                .into(),
                "review",
            ),
        };
        let mut head = heading(date, title, role, self.page == Page::Note);
        if self.page == Page::Note {
            head = head.child(tap(cx, "sync", Action::Refresh).p_1().child(icon(
                "sync",
                if self.syncing { BLUE } else { MUTED },
                19.,
            )));
        }
        let body = match self.page {
            Page::Note => self.note(cx),
            Page::Past => self.history(cx),
            Page::Book => self.book(cx),
            Page::Portion => self.portion(cx),
            Page::Compose => self.compose_view(cx),
            Page::Review => self.review(cx),
            Page::Edit => self.editor(cx),
        };
        let mut page = col()
            .size_full()
            .max_w(px(640.))
            .px(px(24.))
            .py(px(14.))
            .child(head);
        if let Some(busy) = self.busy {
            page = page.child(written(19.).py_2().text_color(rgb(BLUE)).child(busy));
        } else if let Some(message) = self
            .notice
            .as_ref()
            .or_else(|| self.sync_error.as_ref().filter(|_| self.page == Page::Note))
        {
            page = page.child(
                small()
                    .py_2()
                    .text_color(rgb(if message.starts_with("Saved ") {
                        BLUE
                    } else {
                        RUST
                    }))
                    .child(message.clone()),
            );
        }
        div()
            .size_full()
            .flex()
            .justify_center()
            .bg(rgb(PAPER))
            .text_color(rgb(INK))
            .font_family("Adwaita Sans")
            .text_size(px(16.))
            .line_height(px(22.))
            .track_focus(&self.focus)
            .on_key_down(cx.listener(Self::key))
            .child(page.child(body))
    }
}
