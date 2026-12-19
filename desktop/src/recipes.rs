use super::*;

fn amount(text: &str) -> Result<f64> {
    let value = text.replace(',', ".").parse::<f64>().unwrap_or(f64::NAN);
    ensure!(
        (0.001..=100000.).contains(&value),
        "Check the weight in grams."
    );
    Ok(value)
}

impl Notebook {
    pub(super) fn show_batch(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        self.change(Page::Batch, w, cx);
        let r = self.batch.as_ref().unwrap();
        self.fields(
            [
                (r.name.clone(), "Recipe name"),
                (r.variant.clone(), "Variation (optional)"),
                (
                    r.weight_g.map(|g| g.to_string()).unwrap_or_default(),
                    "Use ingredient weights",
                ),
            ],
            w,
            cx,
        );
    }
    pub(super) fn leave_batch(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        self.batch = None;
        if self.batch_origin == Page::Portion {
            self.action(Action::Portion(self.selected), w, cx);
        } else {
            self.change(self.batch_origin, w, cx);
        }
    }
    fn batch_fields(&mut self, cx: &App) -> Result<()> {
        let r = self.batch.as_mut().unwrap();
        r.name = self.fields[0].read(cx).text.trim().into();
        r.variant = self.fields[1].read(cx).text.trim().into();
        let g = self.fields[2].read(cx).text.trim();
        r.weight_g = if g.is_empty() { None } else { Some(amount(g)?) };
        Ok(())
    }
    pub(super) fn recipe_action(
        &mut self,
        a: Action,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) -> Result<()> {
        match a {
            Action::Batch | Action::Remake => {
                self.batch_origin = self.page;
                self.batch = Some(match self.page {
                    Page::Review => self.draft.batch.clone().unwrap(),
                    Page::Portion => {
                        let mut r = self.book[self.selected].clone();
                        if matches!(a, Action::Remake) {
                            r.id = Uuid::new_v4();
                            r.variant.clear();
                            r.weight_g = None;
                            r.saved_at = None;
                        }
                        r
                    }
                    _ => Recipe {
                        id: Uuid::new_v4(),
                        name: String::new(),
                        variant: String::new(),
                        weight_g: None,
                        saved_at: None,
                        ingredients: vec![],
                    },
                });
                self.show_batch(w, cx);
            }
            Action::Ingredient(i) => {
                self.batch_fields(cx)?;
                self.ingredient = i;
                self.lookup = None;
                self.change(Page::Ingredient, w, cx);
                let item = self.batch.as_ref().unwrap().ingredients.get(i);
                self.fields(
                    [
                        (
                            item.map(|v| v.name.clone()).unwrap_or_default(),
                            "Name and brand",
                        ),
                        (
                            item.map(|v| v.grams.to_string()).unwrap_or_default(),
                            "Grams used",
                        ),
                        (
                            item.map_or("100".into(), |v| v.basis_g.to_string()),
                            "Per (g)",
                        ),
                        (
                            item.map(|v| v.calories.to_string()).unwrap_or_default(),
                            "Calories",
                        ),
                        (
                            item.map(|v| v.protein_g.to_string()).unwrap_or_default(),
                            "Protein (g)",
                        ),
                    ],
                    w,
                    cx,
                );
            }
            Action::RemoveIngredient => {
                self.batch
                    .as_mut()
                    .unwrap()
                    .ingredients
                    .remove(self.ingredient);
                self.show_batch(w, cx);
            }
            Action::Lookup => {
                let name = self.value(0, cx);
                ensure!(
                    !name.is_empty() && name.len() <= 240,
                    "Enter an ingredient first."
                );
                let can_estimate = (3..=4)
                    .all(|i| self.value(i, cx).is_empty() || self.value(i, cx).parse() == Ok(0.));
                self.run(
                    "Looking up nutrition…",
                    w,
                    cx,
                    move || Api::connect()?.lookup(name, can_estimate),
                    |s, item, _, cx| {
                        if item.name != s.value(0, cx) {
                            return;
                        }
                        for (i, v) in [item.basis_g, item.calories, item.protein_g]
                            .into_iter()
                            .enumerate()
                        {
                            s.fields[i + 2] = Field::new(v.to_string(), "", cx);
                        }
                        s.lookup = Some(item);
                    },
                );
            }
            Action::CheckLabels => {
                self.batch_fields(cx)?;
                let r = self.batch.clone().unwrap();
                ensure!(
                    !r.name.is_empty() && !r.ingredients.is_empty(),
                    "Enter a recipe name and ingredients."
                );
                self.run(
                    "Checking labels…",
                    w,
                    cx,
                    move || Api::connect()?.check_recipe(r),
                    |s, r, w, cx| {
                        s.batch.as_mut().unwrap().ingredients = r.ingredients;
                        s.show_batch(w, cx);
                    },
                );
            }
            _ => unreachable!(),
        }
        Ok(())
    }

    pub(super) fn submit_recipe(&mut self, w: &mut Window, cx: &mut Context<Self>) -> Result<()> {
        if self.page == Page::Ingredient {
            let name = self.value(0, cx);
            let grams = amount(&self.value(1, cx))?;
            let basis_g = amount(&self.value(2, cx))?;
            let parse = |i| {
                self.value(i, cx)
                    .replace(',', ".")
                    .parse::<f64>()
                    .unwrap_or(f64::NAN)
            };
            let calories = parse(3);
            let protein_g = parse(4);
            ensure!(
                !name.is_empty()
                    && name.len() <= 240
                    && (0.0..=basis_g * 10.).contains(&calories)
                    && (0.0..=basis_g * 1.1).contains(&protein_g),
                "Check the name and nutrition per serving."
            );
            let ingredients = &mut self.batch.as_mut().unwrap().ingredients;
            let old = ingredients.get(self.ingredient);
            let same = self.lookup.as_ref().or(old).filter(|v| {
                v.name == name
                    && v.basis_g == basis_g
                    && v.calories == calories
                    && v.protein_g == protein_g
            });
            let source = match same {
                Some(i) => i.source.clone(),
                None => Some("Your label".into()),
            };
            let item = Ingredient {
                name,
                grams,
                basis_g,
                calories,
                protein_g,
                source,
                state: old.and_then(|v| v.state.clone()),
            };
            if self.ingredient == ingredients.len() {
                ingredients.push(item)
            } else {
                ingredients[self.ingredient] = item;
            }
            self.show_batch(w, cx);
            return Ok(());
        }
        self.batch_fields(cx)?;
        let r = self.batch.clone().unwrap();
        ensure!(
            !r.name.is_empty()
                && r.name.len() <= 180
                && r.variant.len() <= 200
                && (1..=64).contains(&r.ingredients.len()),
            "Enter a recipe name and 1 to 64 ingredients."
        );
        match self.batch_origin {
            Page::Review => {
                let mut draft = self.draft.clone();
                draft.revise_batch(r)?;
                self.draft = draft;
                self.leave_batch(w, cx);
            }
            Page::Portion if r.id == self.book[self.selected].id => {
                let before = self.book[self.selected].clone();
                self.run(
                    "Saving recipe…",
                    w,
                    cx,
                    move || {
                        Api::connect()?.edit_recipe(before, r.clone())?;
                        Ok(r)
                    },
                    |s, r, w, cx| {
                        s.book[s.selected] = r;
                        s.leave_batch(w, cx);
                    },
                );
            }
            _ => self.save(
                Commit {
                    batch: Some(r),
                    ..Default::default()
                },
                None,
                w,
                cx,
            ),
        }
        Ok(())
    }
}
