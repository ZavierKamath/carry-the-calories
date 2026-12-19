use crate::{api::Api, diary::*, field::Field, paper::*, voice::Recording};
use anyhow::{Result, ensure};
use chrono::{Days, Local, TimeZone};
use gpui::{prelude::*, *};
use std::time::Duration;
use uuid::Uuid;

#[path = "recipes.rs"]
mod recipes;
#[path = "view.rs"]
mod view;

#[derive(Clone, Copy, PartialEq)]
enum Page {
    Note,
    Past,
    Book,
    Portion,
    Compose,
    Reply,
    Settings,
    Batch,
    Ingredient,
    Review,
    Edit,
}

#[derive(Clone, Copy)]
enum Action {
    Settings,
    Theme(Appearance),
    Undo,
    Batch,
    Remake,
    Ingredient(usize),
    RemoveIngredient,
    CheckLabels,
    Lookup,
    RecordReply,
    Day(Day),
    Past,
    Range(u64),
    Protein(bool),
    Refresh,
    Dictate(bool),
    Type(bool),
    Stop,
    Book,
    Portion(usize),
    Edit(Uuid),
    Manual,
    Delete,
    Back,
    Next,
    ChangeText,
    Revise,
}

pub struct Notebook {
    focus: FocusHandle,
    appearance: Appearance,
    undo: Vec<Entry>,
    foods: ScrollHandle,
    batch: Option<Recipe>,
    batch_origin: Page,
    ingredient: usize,
    lookup: Option<Ingredient>,
    page: Page,
    day: Day,
    current: Day,
    period: u64,
    protein: bool,
    diary: Diary,
    loaded: bool,
    syncing: bool,
    active: bool,
    retry_delay: u64,
    retry: Option<Task<()>>,
    revision: u64,
    sync_error: Option<String>,
    notice: Option<String>,
    busy: Option<&'static str>,
    recording: Option<Recording>,
    recipe: bool,
    transcript: String,
    fields: Vec<Entity<Field>>,
    draft: Commit,
    voice: Option<VoiceReview>,
    editing: Option<Entry>,
    confirming: bool,
    book: Vec<Recipe>,
    selected: usize,
}

impl Notebook {
    pub fn new(start: Option<bool>, w: &mut Window, cx: &mut Context<Self>) -> Self {
        let focus = cx.focus_handle();
        w.focus(&focus, cx);
        w.set_window_title("Carry the Calories");
        let current = today();
        let mut s = Self {
            focus,
            appearance: Appearance::load(),
            undo: vec![],
            foods: ScrollHandle::new(),
            batch: None,
            batch_origin: Page::Book,
            ingredient: 0,
            lookup: None,
            page: Page::Note,
            day: current,
            current,
            period: 7,
            protein: false,
            diary: Diary::default(),
            loaded: false,
            syncing: false,
            active: w.is_window_active(),
            retry_delay: 2,
            retry: None,
            revision: 0,
            sync_error: None,
            notice: None,
            busy: None,
            recording: None,
            recipe: false,
            transcript: String::new(),
            fields: vec![],
            draft: Commit::default(),
            voice: None,
            editing: None,
            confirming: false,
            book: vec![],
            selected: 0,
        };
        cx.observe_window_appearance(w, |_, _, cx| cx.notify())
            .detach();
        cx.observe_window_activation(w, |s, w, cx| {
            s.active = w.is_window_active();
            if !s.active {
                s.retry = None;
                s.retry_delay = 2;
            } else if matches!(s.page, Page::Note | Page::Past) || s.sync_error.is_some() {
                s.sync_error = None;
                s.refresh(cx);
            }
        })
        .detach();
        cx.spawn(async move |this, cx| {
            loop {
                let now = Local::now();
                let next = (diary_day(now) + Days::new(1))
                    .and_hms_opt(4, 0, 0)
                    .unwrap();
                let wait = Local
                    .from_local_datetime(&next)
                    .earliest()
                    .and_then(|t| (t - now).to_std().ok())
                    .unwrap_or(Duration::from_secs(60));
                cx.background_executor().timer(wait).await;
                if this
                    .update(cx, |s, cx| {
                        s.roll();
                        cx.notify();
                    })
                    .is_err()
                {
                    break;
                }
            }
        })
        .detach();
        let cache = cx.background_spawn(async { Diary::cached() });
        cx.spawn(async move |this, cx| {
            if let Ok(diary) = cache.await {
                let _ = this.update(cx, |s, cx| {
                    if !s.loaded && s.revision == 0 {
                        s.diary = diary;
                        s.loaded = true;
                        cx.notify();
                    }
                });
            }
        })
        .detach();
        s.refresh(cx);
        if let Some(recipe) = start {
            s.action(Action::Dictate(recipe), w, cx);
        }
        s
    }

    fn roll(&mut self) {
        let new = today();
        if self.day == self.current && matches!(self.page, Page::Note | Page::Past) {
            self.day = new;
        }
        self.current = new;
    }
    fn refresh(&mut self, cx: &mut Context<Self>) {
        self.roll();
        if self.syncing {
            return;
        }
        self.retry = None;
        self.syncing = true;
        let revision = self.revision;
        let job = cx.background_spawn(async {
            let diary = Api::connect()?.logs()?;
            let _ = diary.save_cache();
            Ok::<_, anyhow::Error>(diary)
        });
        cx.spawn(async move |this, cx| {
            let result = job.await;
            let _ = this.update(cx, |s, cx| {
                s.syncing = false;
                if revision != s.revision {
                    s.refresh(cx);
                    return;
                }
                match result {
                    Ok(rows) => {
                        s.loaded = true;
                        s.sync_error = None;
                        s.retry_delay = 2;
                        s.diary = rows;
                    }
                    Err(e) => {
                        let delay = s.retry_delay;
                        if delay > 2 || !s.active {
                            s.sync_error = Some(e.to_string());
                        }
                        if s.active {
                            s.retry_delay = (delay * 2).min(30);
                            s.retry = Some(cx.spawn(async move |this, cx| {
                                cx.background_executor()
                                    .timer(Duration::from_secs(delay))
                                    .await;
                                let _ = this.update(cx, |s, cx| s.refresh(cx));
                            }));
                        }
                    }
                }
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }
    fn run<T: Send + 'static>(
        &mut self,
        label: &'static str,
        w: &Window,
        cx: &mut Context<Self>,
        work: impl FnOnce() -> Result<T> + Send + 'static,
        done: impl FnOnce(&mut Self, T, &mut Window, &mut Context<Self>) + 'static,
    ) {
        self.busy = Some(label);
        let job = cx.background_spawn(async move { work() });
        cx.spawn_in(w, async move |this, cx| {
            let result = job.await;
            let _ = this.update_in(cx, |s, w, cx| {
                s.busy = None;
                match result {
                    Ok(v) => done(s, v, w, cx),
                    Err(err) => {
                        s.notice = Some(err.to_string());
                        if label == "Undoing…" {
                            s.refresh(cx);
                        }
                        if let Some(field) = s.fields.first() {
                            w.focus(&field.read(cx).focus.clone(), cx);
                        }
                    }
                }
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }
    fn change(&mut self, page: Page, w: &mut Window, cx: &mut Context<Self>) {
        self.page = page;
        self.confirming = false;
        self.recording = None;
        self.fields.clear();
        w.focus(&self.focus, cx);
        if page == Page::Review && self.voice.is_none() {
            for row in &self.draft.rows {
                for value in [row.calories, row.protein] {
                    let field = self.live_field(value.to_string(), "", cx);
                    field.update(cx, |f, _| f.numeric = true);
                    self.fields.push(field);
                }
            }
        }
        if page == Page::Book {
            self.fields
                .push(self.live_field(String::new(), "Find a recipe or variation", cx));
        }
        if page == Page::Note {
            self.batch = None;
            self.editing = None;
            self.voice = None;
            self.transcript.clear();
            self.draft = Commit::default();
            self.book.clear();
        }
        cx.notify();
    }
    fn live_field(
        &self,
        text: String,
        hint: &'static str,
        cx: &mut Context<Self>,
    ) -> Entity<Field> {
        let field = Field::new(text, hint, cx);
        cx.observe(&field, |_, _, cx| cx.notify()).detach();
        field
    }

    fn reviewed(&self, cx: &App) -> Result<Commit> {
        let mut draft = self.draft.clone();
        for (row, pair) in draft.rows.iter_mut().zip(self.fields.as_chunks::<2>().0) {
            let parse = |field: &Entity<Field>, max| -> Result<f64> {
                let n = field
                    .read(cx)
                    .text
                    .trim()
                    .replace(',', ".")
                    .parse::<f64>()
                    .unwrap_or(f64::NAN);
                ensure!((0.0..=max).contains(&n), "Check the calories and protein.");
                Ok(n)
            };
            row.update_amounts(parse(&pair[0], 100000.)?, parse(&pair[1], 10000.)?);
        }
        Ok(draft)
    }

    fn fields(
        &mut self,
        items: impl IntoIterator<Item = (String, &'static str)>,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.fields = items
            .into_iter()
            .map(|(text, hint)| Field::new(text, hint, cx))
            .collect();
        w.focus(&self.fields[0].read(cx).focus.clone(), cx);
    }
    fn value(&self, i: usize, cx: &App) -> String {
        self.fields[i].read(cx).text.trim().to_owned()
    }
    fn compose(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        self.change(Page::Compose, w, cx);
        let hint = if self.recipe {
            "My soup has 300 g of beans and…"
        } else {
            "Two eggs and a slice of toast…"
        };
        self.fields([(self.transcript.clone(), hint)], w, cx);
    }
    fn edit(&mut self, row: Entry, w: &mut Window, cx: &mut Context<Self>) {
        self.change(Page::Edit, w, cx);
        let empty = row.name.is_empty();
        let amount = |n: f64| if empty { String::new() } else { n.to_string() };
        self.fields(
            [
                (row.name.clone(), "Food name"),
                (amount(row.calories), "Calories"),
                (amount(row.protein), "Protein"),
                (
                    row.grams.map(|g| g.to_string()).unwrap_or_default(),
                    "Optional",
                ),
            ],
            w,
            cx,
        );
        self.editing = Some(row);
    }
    fn can_undo(&self) -> bool {
        !self.undo.is_empty()
            && self
                .undo
                .iter()
                .all(|row| self.diary.on(self.day).iter().any(|e| e.same_food(row)))
    }

    fn undo_additions(&mut self, w: &Window, cx: &mut Context<Self>) {
        if !self.can_undo() {
            return;
        }
        let rows = std::mem::take(&mut self.undo);
        self.run(
            "Undoing…",
            w,
            cx,
            move || {
                let api = Api::connect()?;
                let current = api.logs()?;
                ensure!(
                    rows.iter()
                        .all(|row| current.on(row.day()).iter().any(|e| e.same_food(row))),
                    "Entries changed. Refresh before undoing."
                );
                for row in rows {
                    api.delete(row.id)?;
                }
                Ok(())
            },
            |s, (), _, cx| {
                s.revision += 1;
                s.refresh(cx);
            },
        );
    }

    fn save(&mut self, commit: Commit, delete: Option<Uuid>, w: &Window, cx: &mut Context<Self>) {
        let adding =
            self.page == Page::Review || self.editing.as_ref().is_some_and(|e| e.name.is_empty());
        self.run(
            if delete.is_some() {
                "Deleting…"
            } else {
                "Saving…"
            },
            w,
            cx,
            move || {
                let api = Api::connect()?;
                if let Some(id) = delete {
                    api.delete(id)?;
                } else {
                    api.save(&commit)?;
                }
                Ok(commit)
            },
            move |s, commit, w, cx| {
                s.revision += 1;
                s.undo.clear();
                if adding && !commit.rows.is_empty() {
                    s.undo = commit.rows.clone();
                    let revision = s.revision;
                    cx.spawn(async move |this, cx| {
                        cx.background_executor().timer(Duration::from_secs(5)).await;
                        let _ = this.update(cx, |s, cx| {
                            if s.revision == revision {
                                s.undo.clear();
                                cx.notify();
                            }
                        });
                    })
                    .detach();
                    s.foods.scroll_to_bottom();
                }
                s.diary.apply(s.day, commit.rows, delete);
                s.notice = commit.batch.map(|b| format!("Saved {}", b.name));
                s.change(Page::Note, w, cx);
                s.refresh(cx);
            },
        );
    }
    fn edited(&self, cx: &App) -> Result<Entry> {
        let mut row = self.editing.clone().unwrap();
        row.name = self.value(0, cx);
        ensure!(
            !row.name.is_empty() && row.name.len() <= 512,
            "Enter the food name."
        );
        let parse = |i, limit| -> Result<f64> {
            let n = self.value(i, cx).parse::<f64>().unwrap_or(f64::NAN);
            ensure!(
                (0.0..=limit).contains(&n),
                "Check the calories, protein and weight."
            );
            Ok(n)
        };
        let original = self.editing.as_ref().unwrap();
        row.update_amounts(parse(1, 100000.)?, parse(2, 10000.)?);
        let grams = if self.value(3, cx).is_empty() {
            None
        } else {
            Some(parse(3, 100000.)?)
        };
        if grams != original.grams {
            row.grams = grams;
            if let Some(g) = grams {
                row.name = format!(
                    "{} · {} g",
                    row.name.split(" · ").next().unwrap(),
                    number(g)
                );
            }
        } else if row.name != original.name {
            row.grams = row
                .name
                .trim_end_matches('g')
                .split_whitespace()
                .last()
                .filter(|_| row.name.ends_with('g'))
                .and_then(|n| n.parse::<f64>().ok())
                .filter(|g| *g > 0. && *g <= 100000.);
        }
        if &row != original {
            row.batch_id = None;
        }
        Ok(row)
    }
    fn check(&mut self, text: String, w: &Window, cx: &mut Context<Self>) -> Result<()> {
        ensure!(
            !text.is_empty() && text.len() <= 5000,
            "Enter a request in up to 5,000 bytes, including any replies."
        );
        let recipe = self.recipe;
        let first = Entry::new(self.day, self.diary.on(self.day));
        if self.page == Page::Reply && self.voice.is_none() && self.draft.batch.is_none() {
            let draft = self.draft.clone();
            self.run(
                "Correcting…",
                w,
                cx,
                move || Ok((Api::connect()?.correct(&text, draft, first)?, text)),
                |s, (draft, text), w, cx| {
                    s.transcript.push_str(&format!("\nFollow-up: {text}"));
                    s.draft = draft;
                    s.change(Page::Review, w, cx);
                },
            );
            return Ok(());
        }
        self.run(
            "Checking…",
            w,
            cx,
            move || Ok((Api::connect()?.interpret(&text, recipe, first)?, text)),
            |s, (review, text), w, cx| {
                s.transcript = text;
                match review {
                    Review::Meal(draft) => {
                        s.voice = None;
                        s.draft = draft;
                        s.change(Page::Review, w, cx);
                    }
                    Review::Voice(plan) => {
                        let needs_reply = plan.id.is_none() && plan.question.is_some();
                        s.draft = Commit::default();
                        s.voice = Some(plan);
                        s.change(Page::Review, w, cx);
                        if needs_reply {
                            s.revise(w, cx);
                        }
                    }
                }
            },
        );
        Ok(())
    }
    fn revise(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        self.change(Page::Reply, w, cx);
        self.fields([(String::new(), "Type a reply or correction…")], w, cx);
    }
    fn submit_review(&mut self, w: &mut Window, cx: &mut Context<Self>) -> Result<()> {
        let Some(plan) = &self.voice else {
            self.save(self.reviewed(cx)?, None, w, cx);
            return Ok(());
        };
        let Some(id) = plan.id else { return Ok(()) };
        if plan.destructive && !self.confirming {
            self.confirming = true;
            return Ok(());
        }
        self.confirming = false;
        self.undo.clear();
        self.run(
            "Saving…",
            w,
            cx,
            move || Api::connect()?.apply_voice(id),
            |s, (), w, cx| {
                // A plan can edit or remove entries across multiple days.
                s.revision += 1;
                s.change(Page::Note, w, cx);
                s.refresh(cx);
            },
        );
        Ok(())
    }
    fn submit(&mut self, w: &mut Window, cx: &mut Context<Self>) -> Result<()> {
        match self.page {
            Page::Batch | Page::Ingredient => self.submit_recipe(w, cx)?,
            Page::Reply => {
                let reply = self.value(0, cx);
                ensure!(!reply.is_empty(), "Type a reply or correction first.");
                let text = if let Some(plan) = &self.voice {
                    plan.follow_up(&self.transcript, &reply)
                } else if self.draft.batch.is_some() {
                    format!("{}\nFollow-up: {reply}", self.transcript)
                } else {
                    reply
                };
                self.check(text, w, cx)?;
            }
            Page::Compose => self.check(self.value(0, cx), w, cx)?,
            Page::Review => self.submit_review(w, cx)?,
            Page::Edit => {
                let entry = self.edited(cx)?;
                if let Some(draft) = self.draft.rows.iter_mut().find(|e| e.id == entry.id) {
                    *draft = entry;
                    self.change(Page::Review, w, cx);
                } else {
                    self.save(
                        Commit {
                            rows: vec![entry],
                            ..Default::default()
                        },
                        None,
                        w,
                        cx,
                    );
                }
            }
            Page::Portion => {
                let recipe = &self.book[self.selected];
                let grams = recipe.parse_weight(&self.value(0, cx))?;
                let row = recipe.portion(Entry::new(self.day, self.diary.on(self.day)), grams)?;
                self.draft = Commit::default();
                self.draft
                    .portions
                    .insert(row.id, Portion::weighed(recipe.clone(), grams));
                self.draft.rows.push(row);
                self.recipe = false;
                self.change(Page::Review, w, cx);
            }
            _ => (),
        }
        Ok(())
    }
    fn action(&mut self, a: Action, w: &mut Window, cx: &mut Context<Self>) {
        if self.busy.is_some() {
            return;
        }
        self.notice = None;
        if self.page == Page::Review
            && self.voice.is_none()
            && matches!(a, Action::Edit(_) | Action::Revise | Action::Batch)
        {
            match self.reviewed(cx) {
                Ok(draft) => self.draft = draft,
                Err(e) => {
                    self.notice = Some(e.to_string());
                    cx.notify();
                    return;
                }
            }
        }
        match a {
            Action::Settings => self.change(Page::Settings, w, cx),
            Action::Theme(mode) => {
                self.appearance = mode;
                if let Err(e) = mode.save() {
                    self.notice = Some(e.to_string());
                }
            }
            Action::Undo => self.undo_additions(w, cx),
            Action::Batch
            | Action::Remake
            | Action::Ingredient(_)
            | Action::RemoveIngredient
            | Action::Lookup
            | Action::CheckLabels => {
                if let Err(e) = self.recipe_action(a, w, cx) {
                    self.notice = Some(e.to_string());
                }
            }
            Action::RecordReply => match Recording::start() {
                Ok(r) => {
                    self.recording = Some(r);
                    w.focus(&self.focus, cx);
                }
                Err(e) => self.notice = Some(e.to_string()),
            },
            Action::Day(day) => {
                self.day = day;
                self.change(Page::Note, w, cx);
                self.refresh(cx);
            }
            Action::Past => self.change(Page::Past, w, cx),
            Action::Range(period) => self.period = period,
            Action::Protein(protein) => self.protein = protein,
            Action::Refresh => self.refresh(cx),
            Action::Manual => self.edit(Entry::new(self.day, self.diary.on(self.day)), w, cx),
            Action::Edit(id) => {
                if let Some(e) = self
                    .draft
                    .rows
                    .iter()
                    .chain(self.diary.on(self.day))
                    .find(|e| e.id == id)
                {
                    self.edit(e.clone(), w, cx);
                }
            }
            Action::Delete => {
                let id = self.editing.as_ref().unwrap().id;
                if self.draft.rows.iter().any(|e| e.id == id) {
                    self.draft.rows.retain(|e| e.id != id);
                    if self.draft.rows.is_empty() && self.draft.batch.is_none() {
                        self.change(Page::Note, w, cx);
                    } else {
                        self.change(Page::Review, w, cx);
                    }
                } else if self.confirming {
                    self.save(Commit::default(), Some(id), w, cx);
                } else {
                    self.confirming = true;
                }
            }
            Action::Book => self.run(
                "Opening recipes…",
                w,
                cx,
                || Api::connect()?.recipes(),
                |s, book, w, cx| {
                    s.book = book;
                    s.change(Page::Book, w, cx);
                },
            ),
            Action::Portion(index) => {
                self.selected = index;
                self.change(Page::Portion, w, cx);
                self.fields([(String::new(), "Grams or a fraction, e.g. 1/4")], w, cx);
            }
            Action::Dictate(recipe) | Action::Type(recipe) => {
                if self.page == Page::Past {
                    self.day = today();
                }
                self.recipe = recipe;
                self.compose(w, cx);
                if matches!(a, Action::Dictate(_)) {
                    match Recording::start() {
                        Ok(recording) => {
                            self.recording = Some(recording);
                            w.focus(&self.focus, cx);
                        }
                        Err(e) => self.notice = Some(e.to_string()),
                    }
                }
            }
            Action::Stop => {
                if let Some(rec) = self.recording.take() {
                    self.run(
                        "Transcribing…",
                        w,
                        cx,
                        move || rec.transcribe(),
                        |s, text, w, cx| {
                            if s.page == Page::Reply {
                                s.fields([(text, "Reply")], w, cx);
                            } else {
                                s.transcript = text;
                                s.compose(w, cx);
                            }
                            s.action(Action::Next, w, cx);
                        },
                    );
                }
            }
            Action::Revise => self.revise(w, cx),
            Action::ChangeText => {
                self.draft = Commit::default();
                self.compose(w, cx);
            }
            Action::Next => {
                if let Err(e) = self.submit(w, cx) {
                    self.notice = Some(e.to_string());
                }
            }
            Action::Back => match self.page {
                Page::Reply => self.change(Page::Review, w, cx),
                Page::Ingredient => self.show_batch(w, cx),
                Page::Batch => self.leave_batch(w, cx),
                Page::Edit if !self.draft.rows.is_empty() => self.change(Page::Review, w, cx),
                Page::Portion => self.change(Page::Book, w, cx),
                Page::Past => {
                    self.day = today();
                    self.change(Page::Note, w, cx);
                }
                _ => self.change(Page::Note, w, cx),
            },
        }
        cx.notify();
    }
    fn key(&mut self, e: &KeyDownEvent, w: &mut Window, cx: &mut Context<Self>) {
        let k = &e.keystroke;
        let ctrl = k.modifiers.control;
        if self.busy.is_some() || e.is_held {
            return;
        }
        let action = match (ctrl, k.key.as_str()) {
            (true, "q" | "w") => {
                w.remove_window();
                return;
            }
            (_, "escape") if self.page != Page::Note => Action::Back,
            (true, "z") if self.page == Page::Note => Action::Undo,
            (true, ",") if self.page == Page::Note => Action::Settings,
            (true, "r") if self.page == Page::Note => Action::Refresh,
            (true, "n") if self.page == Page::Note => Action::Manual,
            (true, "d") if self.page == Page::Note => Action::Dictate(false),
            (true, "t") if self.page == Page::Note => Action::Type(false),
            (_, "enter") if self.recording.is_some() => Action::Stop,
            (_, "enter") => Action::Next,
            (_, "tab") if !self.fields.is_empty() => {
                let n = self.fields.len();
                let i = self
                    .fields
                    .iter()
                    .position(|f| f.read(cx).focus.is_focused(w))
                    .unwrap_or(0);
                let next = if k.modifiers.shift {
                    (i + n - 1) % n
                } else {
                    (i + 1) % n
                };
                w.focus(&self.fields[next].read(cx).focus.clone(), cx);
                cx.stop_propagation();
                return;
            }
            _ => return,
        };
        cx.stop_propagation();
        self.action(action, w, cx);
    }
}
