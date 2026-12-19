use super::*;

fn tap(cx: &Context<Notebook>, id: impl Into<ElementId>, action: Action) -> Stateful<Div> {
    div()
        .id(id)
        .cursor_pointer()
        .flex_none()
        .hover(|d| d.bg(rgba(0x7799dd20)))
        .on_click(cx.listener(move |s, _, w, cx| s.action(action, w, cx)))
}
fn link(cx: &Context<Notebook>, text: &'static str, action: Action) -> Stateful<Div> {
    tap(cx, text, action)
        .flex()
        .items_center()
        .gap_2()
        .px_1()
        .h(px(42.))
        .text_color(rgb(palette().blue))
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
        .text_color(rgb(palette().paper))
        .bg(rgb(palette().blue))
        .hover(|d| d.bg(rgb(palette().blue)).opacity(0.88))
        .active(|d| d.bg(rgb(palette().blue)).opacity(0.75))
        .when(matches!(action, Action::Dictate(_)), |d| {
            d.child(icon("mic", palette().paper, 23.))
        })
        .child(text)
}
fn footer(cx: &Context<Notebook>, text: &'static str, action: Action) -> Div {
    row()
        .flex_none()
        .gap_6()
        .py_2()
        .child(link(cx, "Cancel", Action::Back).text_color(rgb(palette().muted)))
        .child(primary(cx, text, action))
}
fn hint(s: &'static str) -> Div {
    written(19.)
        .w_full()
        .py_8()
        .text_center()
        .italic()
        .text_color(rgb(palette().muted))
        .child(s)
}

impl Notebook {
    fn nav(&self, cx: &Context<Self>) -> Div {
        let tab = |title: &'static str, mark, active, action| {
            let color = if active {
                palette().blue
            } else {
                palette().muted
            };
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
        let mut list = scroll("foods").track_scroll(&self.foods);
        for (i, e) in self.diary.on(self.day).iter().enumerate() {
            list = list.child(
                tap(cx, ("log", i), Action::Edit(e.id))
                    .w_full()
                    .when(self.undo.iter().any(|row| row.same_food(e)), |d| {
                        d.bg(rgb(palette().highlight))
                    })
                    .child(food(e)),
            );
        }
        if self.diary.on(self.day).is_empty() {
            list = list.child(hint(if self.loaded {
                "Tap Dictate and say what you ate."
            } else if self.syncing || self.sync_error.is_none() {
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
                                .child(pencil())
                                .child(small().child("Add manually")),
                        ),
                    )
                    .when(self.can_undo(), |r| r.child(link(cx, "Undo", Action::Undo)))
                    .child(
                        tap(cx, "recipes", Action::Book).child(
                            row()
                                .gap_2()
                                .h(px(42.))
                                .text_size(px(15.))
                                .text_color(rgb(palette().blue))
                                .child(icon("book", palette().blue, 21.))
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
                    .text_color(rgb(if self.period == n as u64 {
                        palette().blue
                    } else {
                        palette().muted
                    }))
                    .child(format!("{n} days"))
            }),
        ));
        let color = if self.protein {
            palette().rust
        } else {
            palette().blue
        };
        list = list.child(row().flex_none().justify_between().children(
            [("Calories", false), ("Protein", true)].map(|(label, protein)| {
                link(cx, label, Action::Protein(protein)).text_color(rgb(
                    if self.protein == protein {
                        color
                    } else {
                        palette().muted
                    },
                ))
            }),
        ));
        if bars.is_empty() {
            list = list.child(small().child("No complete days in this period."));
        } else {
            let count = bars.len();
            let values: Vec<_> = bars
                .iter()
                .map(|(t, _)| if self.protein { t.protein } else { t.calories })
                .collect();
            let avg = values.iter().sum::<f64>() / count as f64;
            let low = values.iter().copied().fold(f64::INFINITY, f64::min);
            let high = values.iter().copied().fold(0., f64::max);
            let mid = (high + low) / 2.;
            let span = (high - low).max(mid * 0.1).max(1.);
            let y = |value: f64| px((40. - 62. * (value - mid) / span) as f32);
            let offset = self.period as usize - count;
            let points: Vec<_> = values.iter().map(|&v| y(v)).collect();
            let columns = self.period as usize;
            let curve = canvas(
                |_, _, _| (),
                move |bounds, _, w, _| {
                    let mut path = PathBuilder::stroke(px(2.));
                    for (i, dy) in points.iter().enumerate() {
                        let p = bounds.origin
                            + point(
                                bounds.size.width * ((i + offset) as f32 + 0.5) / columns as f32,
                                *dy,
                            );
                        if i == 0 {
                            path.move_to(p)
                        } else {
                            path.line_to(p)
                        }
                    }
                    if let Ok(path) = path.build() {
                        w.paint_path(path, rgb(color));
                    }
                },
            )
            .absolute()
            .inset_0();
            let unit = if self.protein { "g protein" } else { "kcal" };
            list = list
                .child(
                    written(25.)
                        .text_color(rgb(color))
                        .child(format!("{} {unit} / day", number(avg.round()))),
                )
                .child(
                    row()
                        .relative()
                        .flex_none()
                        .h(px(104.))
                        .child(
                            div()
                                .absolute()
                                .w_full()
                                .top(y(avg))
                                .h(px(1.))
                                .bg(rgb(palette().rule)),
                        )
                        .child(curve)
                        .children((0..columns).map(|i| {
                            let day = self.current - Days::new((columns - i) as u64);
                            let mut cell = tap(cx, ("point", i), Action::Day(day))
                                .relative()
                                .flex_1()
                                .h_full()
                                .flex()
                                .flex_col()
                                .items_center()
                                .justify_end();
                            if i >= offset {
                                let j = i - offset;
                                cell = cell.child(
                                    div()
                                        .absolute()
                                        .top(y(values[j]) - px(4.))
                                        .size(px(8.))
                                        .rounded_full()
                                        .border_2()
                                        .border_color(rgb(color))
                                        .bg(rgb(if bars[j].1 { palette().paper } else { color })),
                                );
                            }
                            if columns <= 14 || (columns - 1 - i).is_multiple_of(7) {
                                let label = if columns <= 14 {
                                    day.format("%a").to_string()[..1].to_owned()
                                } else {
                                    day.format("%-d").to_string()
                                };
                                cell = cell.child(small().text_size(px(11.)).child(label));
                            }
                            cell
                        })),
                )
                .child(small().child("Hollow dots are estimates. The list shows actual logs."));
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
                    .border_color(rgb(palette().rule))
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
        let filter = self.value(0, cx).to_lowercase();
        for (i, r) in self.book.iter().enumerate() {
            if !format!("{} {}", r.name, r.variant)
                .to_lowercase()
                .contains(&filter)
            {
                continue;
            }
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
                    .border_color(rgb(palette().rule))
                    .child(written(22.).child(r.label()))
                    .child(small().child(format!(
                        "{} g   ·   {} kcal   ·   {}g protein   ·   {date}",
                        number(r.weight()),
                        number(r.nutrition().calories),
                        number(r.nutrition().protein)
                    ))),
            );
        }
        col()
            .flex_1()
            .min_h_0()
            .when(!self.book.is_empty(), |d| d.child(self.fields[0].clone()))
            .child(list)
            .child(
                row()
                    .flex_none()
                    .justify_between()
                    .child(link(cx, "Back", Action::Back))
                    .child(link(cx, "New by hand", Action::Batch))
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
            .child(
                scroll("portion")
                    .child(
                        row()
                            .justify_between()
                            .child(link(cx, "Edit batch", Action::Batch))
                            .child(link(cx, "Make again", Action::Remake)),
                    )
                    .child(self.recipe_detail(&self.book[self.selected])),
            )
            .child(caption().child("YOUR PORTION"))
            .child(self.fields[0].clone())
            .child(footer(cx, "Review portion", Action::Next))
    }
    fn recipe_editor(&self, cx: &Context<Self>) -> Div {
        let batch = self.batch.as_ref().unwrap();
        let mut list = scroll("recipe-editor");
        let labels: &[&str] = if self.page == Page::Batch {
            &["RECIPE", "VARIATION", "FINISHED WEIGHT (G)"]
        } else {
            &[
                "INGREDIENT",
                "GRAMS USED",
                "PER (G)",
                "CALORIES",
                "PROTEIN (G)",
            ]
        };
        for (label, f) in labels.iter().zip(&self.fields) {
            list = list.child(
                col()
                    .flex_none()
                    .pt_1()
                    .child(caption().child(*label))
                    .child(f.clone()),
            );
        }
        if self.page == Page::Batch {
            for (i, item) in batch.ingredients.iter().enumerate() {
                list = list.child(
                    tap(cx, ("ingredient", i), Action::Ingredient(i))
                        .w_full()
                        .child(line(
                            item.name.clone(),
                            format!(
                                "{} g · {}",
                                number(item.grams),
                                item.source.as_deref().unwrap_or("Estimated")
                            ),
                            Total {
                                calories: item.calories * item.grams / item.basis_g,
                                protein: item.protein_g * item.grams / item.basis_g,
                            },
                        )),
                );
            }
            list = list.child(
                row()
                    .flex_none()
                    .justify_between()
                    .child(link(
                        cx,
                        "Add ingredient",
                        Action::Ingredient(batch.ingredients.len()),
                    ))
                    .when(!batch.ingredients.is_empty(), |r| {
                        r.child(link(cx, "Check labels", Action::CheckLabels))
                    }),
            );
        } else {
            list = list.child(
                row()
                    .flex_none()
                    .justify_between()
                    .child(link(cx, "Look up nutrition", Action::Lookup))
                    .when(self.ingredient < batch.ingredients.len(), |r| {
                        r.child(
                            link(cx, "Remove ingredient", Action::RemoveIngredient)
                                .text_color(rgb(palette().rust)),
                        )
                    }),
            );
            if let Some(source) = self
                .lookup
                .as_ref()
                .or_else(|| batch.ingredients.get(self.ingredient))
                .and_then(|v| v.source.as_ref())
            {
                list = list.child(small().w_full().child(source.clone()));
            }
        }
        col().flex_1().min_h_0().child(list).child(footer(
            cx,
            if self.page == Page::Ingredient || self.batch_origin == Page::Review {
                "Done"
            } else {
                "Save recipe"
            },
            Action::Next,
        ))
    }

    fn reply(&self, cx: &Context<Self>) -> Div {
        let prompt = self
            .voice
            .as_ref()
            .and_then(|v| v.question.clone())
            .unwrap_or_else(|| "What should change?".into());
        let mut list = scroll("follow-up").child(written(24.).py_4().child(prompt));
        if self.recording.is_none() {
            list = list.child(self.fields[0].clone()).child(link(
                cx,
                "Dictate reply",
                Action::RecordReply,
            ));
        }
        col()
            .flex_1()
            .min_h_0()
            .child(list)
            .child(if self.recording.is_some() {
                footer(cx, "Finish", Action::Stop)
            } else {
                footer(cx, "Send reply", Action::Next)
            })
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
        for value in plan.lines.iter().flat_map(|line| line.lines()) {
            if let Some((head, protein)) = value
                .strip_suffix(" g protein")
                .and_then(|v| v.rsplit_once(" kcal, "))
                && let Some((title, kcal)) = head
                    .rsplit_once(" · ")
                    .filter(|(_, n)| n.parse::<f64>().is_ok())
                    .or_else(|| head.rsplit_once(": "))
                && let (Ok(calories), Ok(protein)) = (kcal.parse(), protein.parse())
            {
                list = list.child(
                    col()
                        .flex_none()
                        .py_2()
                        .gap_2()
                        .child(div().child(title.to_owned()))
                        .child(
                            row().gap_2().children(
                                [
                                    (calories, "Calories", palette().blue),
                                    (protein, "Protein (g)", palette().rust),
                                ]
                                .map(|(n, label, color)| {
                                    col()
                                        .flex_1()
                                        .items_center()
                                        .py_1()
                                        .rounded_lg()
                                        .bg(rgba((color << 8) | 0x18))
                                        .text_color(rgb(color))
                                        .child(
                                            div()
                                                .font_weight(FontWeight::BOLD)
                                                .text_size(px(20.))
                                                .child(number(n)),
                                        )
                                        .child(div().text_size(px(13.)).child(label))
                                }),
                            ),
                        ),
                );

                continue;
            }
            list = list.child(
                div()
                    .w_full()
                    .flex_none()
                    .py_3()
                    .border_b_1()
                    .border_color(rgb(palette().rule))
                    .child(value.to_owned()),
            );
        }
        if let Some(question) = &plan.question {
            list = list.child(
                written(22.)
                    .w_full()
                    .flex_none()
                    .py_3()
                    .text_color(rgb(palette().blue))
                    .child(question.clone()),
            );
        }
        let body = col().flex_1().min_h_0().child(list);
        let buttons = row()
            .flex_none()
            .gap_3()
            .py_2()
            .child(link(cx, "Cancel", Action::Back).text_color(rgb(palette().muted)))
            .child(link(cx, "Revise", Action::Revise));
        if plan.id.is_none() {
            return body.child(footer(cx, "Follow up", Action::Revise));
        }
        if self.confirming {
            body.child(
                small()
                    .flex_none()
                    .text_color(rgb(palette().rust))
                    .child("Apply these changes? This can't be undone."),
            )
            .child(
                buttons.child(
                    primary(cx, "Confirm changes", Action::Next)
                        .bg(rgb(palette().rust))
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
            list = list.child(
                tap(cx, "edit-batch", Action::Batch)
                    .w_full()
                    .child(written(24.).child(r.label()))
                    .child(small().child(format!(
                        "{} g · {} kcal · {}g protein · Edit recipe",
                        number(r.weight()),
                        number(r.nutrition().calories),
                        number(r.nutrition().protein)
                    ))),
            );
        }
        if !self.draft.rows.is_empty() {
            list = list.child(labels("FOOD"));
            for (i, e) in self.draft.rows.iter().enumerate() {
                let (name, note) = e.name.split_once(" · ").unwrap_or((&e.name, ""));
                let amount = |index: usize, color| {
                    div()
                        .w(px(85.))
                        .pl_2()
                        .flex_none()
                        .text_right()
                        .text_color(rgb(color))
                        .child(self.fields[index].clone())
                };
                list = list.child(
                    row()
                        .flex_none()
                        .min_h(px(52.))
                        .child(
                            tap(cx, ("draft", i), Action::Edit(e.id))
                                .flex_1()
                                .min_w_0()
                                .child(div().truncate().child(name.to_owned()))
                                .when(!note.is_empty(), |d| {
                                    d.child(small().truncate().child(note.to_owned()))
                                }),
                        )
                        .child(amount(2 * i, palette().blue))
                        .child(amount(2 * i + 1, palette().rust)),
                );
            }
        } else {
            list = list.child(
                small()
                    .py_2()
                    .child("Only the recipe will be saved. Nothing goes in your diary."),
            );
        }
        let title = match (self.draft.batch.is_some(), self.draft.rows.is_empty()) {
            (true, true) => "Save recipe",
            (true, false) => "Save both",
            _ => "Add to note",
        };
        let mut body = col().flex_1().min_h_0().child(list);
        if !self.draft.rows.is_empty() {
            if let Ok(draft) = self.reviewed(cx) {
                let mut sum = Total::default();
                for e in &draft.rows {
                    sum.add(e);
                }
                body = body.child(total_line(sum, true)).child(
                    small().child("Click a number to edit, or a food to change its portion."),
                );
            } else {
                body = body.child(
                    small()
                        .text_color(rgb(palette().rust))
                        .child("Enter a positive number or zero."),
                );
            }
        }
        body.when(!self.transcript.is_empty(), |d| {
            d.child(
                row()
                    .flex_none()
                    .justify_between()
                    .child(link(cx, "Revise transcript", Action::ChangeText))
                    .when(!self.recipe, |r| {
                        r.child(link(cx, "Follow up", Action::Revise))
                    }),
            )
        })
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
            list = list.child(link(cx, text, Action::Delete).text_color(rgb(palette().rust)));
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
    fn render(&mut self, w: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        self.appearance.apply(w);
        let mut date = self.day.format("%a, %B %-d").to_string();
        let (title, role) = match self.page {
            Page::Note => (
                if self.day == self.current {
                    "Today".into()
                } else {
                    self.day.format("%b %-d").to_string()
                },
                if self.can_undo() {
                    "saved"
                } else if !self.diary.on(self.day).is_empty() {
                    ""
                } else {
                    "chef"
                },
            ),
            Page::Past => {
                date = format!("Last {} days", self.period);
                ("Past".into(), "")
            }
            Page::Settings => ("Settings".into(), ""),
            Page::Batch => ("Recipe".into(), "chef"),
            Page::Ingredient => ("Ingredient".into(), "chef"),
            Page::Reply => ("Follow up".into(), "listen"),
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
            head = head.child(
                div()
                    .flex()
                    .flex_col()
                    .items_center()
                    .gap_2()
                    .child(
                        tap(cx, "settings", Action::Settings)
                            .text_color(rgb(palette().muted))
                            .font_family("Adwaita Sans")
                            .text_size(px(20.))
                            .child("⚙"),
                    )
                    .child(tap(cx, "sync", Action::Refresh).p_1().child(icon(
                        "sync",
                        if self.syncing {
                            palette().blue
                        } else {
                            palette().muted
                        },
                        19.,
                    ))),
            );
        }
        let body = match self.page {
            Page::Settings => col()
                .flex_1()
                .child(caption().child("APPEARANCE"))
                .child(row().justify_between().children(
                    [Appearance::Dark, Appearance::Light, Appearance::System].map(|mode| {
                        link(cx, mode.label(), Action::Theme(mode))
                            .when(self.appearance == mode, |d| {
                                d.bg(rgb(palette().highlight)).rounded_md()
                            })
                    }),
                ))
                .child(
                    small()
                        .py_4()
                        .child("Ctrl+D  Dictate     Ctrl+T  Type     Ctrl+N  Add manually"),
                )
                .child(link(cx, "Done", Action::Back)),
            Page::Batch | Page::Ingredient => self.recipe_editor(cx),
            Page::Reply => self.reply(cx),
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
            page = page.child(
                written(19.)
                    .py_2()
                    .text_color(rgb(palette().blue))
                    .child(busy),
            );
        } else if let Some(message) = self
            .notice
            .as_ref()
            .or_else(|| self.sync_error.as_ref().filter(|_| self.page == Page::Note))
        {
            page = page.child(
                small()
                    .py_2()
                    .text_color(rgb(if message.starts_with("Saved ") {
                        palette().blue
                    } else {
                        palette().rust
                    }))
                    .child(message.clone()),
            );
        }
        div()
            .size_full()
            .flex()
            .justify_center()
            .bg(rgb(palette().paper))
            .text_color(rgb(palette().ink))
            .font_family("Carry Gram Soft")
            .text_size(px(17.5))
            .line_height(px(22.))
            .track_focus(&self.focus)
            .on_key_down(cx.listener(Self::key))
            .child(page.child(body))
    }
}
