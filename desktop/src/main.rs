mod api;
mod app;
mod diary;
mod field;
mod paper;
mod voice;

use api::Api;
use gpui::{App, AppContext, Bounds, WindowBounds, WindowOptions, px, size};
use std::{env, os::unix::process::CommandExt, process::Command};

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
                    cx.text_system()
                        .add_fonts(vec![
                            std::borrow::Cow::Borrowed(include_bytes!(
                                "../../iphone/Fonts/CarryGramSoft-Regular.ttf"
                            )),
                            std::borrow::Cow::Borrowed(include_bytes!(
                                "../../iphone/Fonts/CarryGramSoft-Bold.ttf"
                            )),
                            std::borrow::Cow::Borrowed(include_bytes!(
                                "../../iphone/Fonts/CarryPantry-Bold.ttf"
                            )),
                        ])
                        .expect("bundled notebook fonts");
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
                            // Retry with GPUI's normal backend selection if the launcher
                            // skipped the EGL probe and Vulkan couldn't present a window.
                            if env::var_os("CARRY_VULKAN_FIRST").is_some()
                                && let Ok(executable) = env::current_exe()
                            {
                                let retry = Command::new(executable)
                                    .args(env::args_os().skip(1))
                                    .env_remove("CARRY_VULKAN_FIRST")
                                    .env_remove("__EGL_VENDOR_LIBRARY_FILENAMES")
                                    .exec();
                                eprintln!("Couldn't restart with EGL enabled: {retry}");
                            }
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
