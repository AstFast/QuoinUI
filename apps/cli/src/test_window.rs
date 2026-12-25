// Which window a command line gets, decided without loading a pack or opening one.

use crate::{window_for, Gui};

#[test]
fn a_plain_run_opens_the_egui_window() {
    assert!(
        matches!(window_for(None, false, false), Some(Gui::Egui)),
        "`quoin pack.mod` is a person playing, so the default is a window"
    );
}

#[test]
fn headless_and_serve_have_no_screen_unless_one_is_named() {
    assert!(window_for(None, true, false).is_none(), "--headless has no window");
    assert!(
        window_for(None, false, true).is_none(),
        "a served session is paced by its callers and has no screen of its own"
    );
    assert!(
        matches!(window_for(Some(Gui::Egui), false, true), Some(Gui::Egui)),
        "--serve --window is the pair the parser already documents: a served run in a window"
    );
}

#[test]
fn an_explicit_backend_is_the_one_used() {
    assert!(
        matches!(window_for(Some(Gui::Raw), false, false), Some(Gui::Raw)),
        "--window raw is not downgraded to the default"
    );
}

#[test]
fn a_build_without_the_window_crate_runs_headless() {
    // The one branch that is compile-time: `cfg!(feature = "ui")` is false in a build that
    // `--no-default-features` made, and that build must answer "no window" rather than fail.
    let decided = window_for(None, false, false);
    if cfg!(feature = "ui") {
        assert!(matches!(decided, Some(Gui::Egui)));
    } else {
        assert!(decided.is_none());
    }
}
