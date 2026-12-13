mod api;
mod app;
mod diary;
mod field;
mod paper;
mod voice;

use api::Api;
use gpui::{App, AppContext, Bounds, WindowBounds, WindowOptions, px, size};

fn main() -> anyhow::Result<()> {
    run(std::env::args().nth(1).as_deref())
}

#[test]
#[ignore = "Run via tests/window.py under Xvfb"]
fn window_fixture() {
    assert!(std::env::var("CARRY_TEST_PORT").is_ok());
    run(None).unwrap();
}

fn run(mode: Option<&str>) -> anyhow::Result<()> {
    match mode {
        Some("--summary") => {
            let total = Api::connect()?.summary()?;
            println!("{}", serde_json::to_string(&total)?);
        }
        Some("--help") => println!("carry [--dictate | --recipe | --summary]"),
        mode @ (None | Some("--dictate" | "--recipe")) => {
            let start = mode.map(|s| s == "--recipe");
            gpui_platform::application()
                .with_assets(paper::Artwork)
                .run(move |cx: &mut App| {
                    cx.on_window_closed(|cx, _| cx.quit()).detach();
                    let bounds = Bounds::centered(None, size(px(480.), px(715.)), cx);
                    let options = WindowOptions {
                        titlebar: None,
                        app_id: Some("carry".into()),
                        window_bounds: Some(WindowBounds::Windowed(bounds)),
                        window_min_size: Some(size(px(360.), px(440.))),
                        ..Default::default()
                    };
                    let task = cx.open_window(options, move |w, cx| {
                        cx.new(|cx| app::Notebook::new(start, w, cx))
                    });
                    cx.spawn(async move |cx| {
                        if let Err(error) = task.await {
                            eprintln!("Unable to open Carry: {error:#}");
                            cx.update(|cx| cx.quit());
                        }
                    })
                    .detach();
                });
        }
        _ => anyhow::bail!("Run carry --help for usage."),
    }
    Ok(())
}
