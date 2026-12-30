//! Session drawer decisions use the real pause state. Opening/closing never toggles it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Operation {
    None,
    Rotate,
    Screenshot,
    EditPad,
    Settings,
    Diagnostics,
    Exit,
    SavePreferences,
}
#[derive(Debug, PartialEq)]
pub struct Decision {
    pub open: bool,
    pub pause: Option<bool>,
    pub operation: Operation,
}
pub fn decide(action: i32, open: bool, paused: bool) -> Option<Decision> {
    use Operation::*;
    if action > 1 && !open {
        return Option::None;
    }
    let (open, pause, operation) = match action {
        0 => (true, Option::None, None),
        1 => (false, Option::None, None),
        2 => (!paused, Some(!paused), None),
        3 => (true, Option::None, Rotate),
        4 => (false, Some(true), Screenshot),
        5 => (true, Option::None, SavePreferences),
        6 => (false, Some(true), EditPad),
        7 => (false, Some(true), Settings),
        8 => (false, Some(true), Diagnostics),
        9 => (false, Some(true), Exit),
        10..=13 => (true, Option::None, SavePreferences),
        _ => return Option::None,
    };
    Some(Decision {
        open,
        pause,
        operation,
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn opening_and_dismissing_preserve_pause_state() {
        for paused in [false, true] {
            let show = decide(0, false, paused).unwrap();
            assert!(show.open);
            assert_eq!(show.pause, None);
            let hide = decide(1, true, paused).unwrap();
            assert!(!hide.open);
            assert_eq!(hide.pause, None);
        }
    }
    #[test]
    fn pause_stays_visible_and_explicit_resume_returns_to_game() {
        assert_eq!(
            decide(2, true, false),
            Some(Decision {
                open: true,
                pause: Some(true),
                operation: Operation::None
            })
        );
        assert_eq!(
            decide(2, true, true),
            Some(Decision {
                open: false,
                pause: Some(false),
                operation: Operation::None
            })
        );
    }
    #[test]
    fn editing_settings_exports_and_exit_are_paused() {
        for action in [4, 6, 7, 8, 9] {
            let d = decide(action, true, false).unwrap();
            assert!(!d.open);
            assert_eq!(d.pause, Some(true));
        }
    }
    #[test]
    fn quick_preferences_preserve_pause_and_keep_drawer_open() {
        for action in [3, 5, 10, 11, 12, 13] {
            for paused in [false, true] {
                let d = decide(action, true, paused).unwrap();
                assert!(d.open);
                assert_eq!(d.pause, None);
            }
        }
    }
    #[test]
    fn late_clicks_after_closing_are_ignored() {
        for action in 2..=13 {
            assert_eq!(decide(action, false, false), None);
        }
    }
    #[test]
    fn unknown_actions_do_nothing() {
        assert_eq!(decide(-1, true, false), None);
        assert_eq!(decide(99, true, true), None);
    }
}
