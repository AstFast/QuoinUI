//! Persisted mobile resolution indices keep their original preset meanings.
pub const CUSTOM: i32 = 5;
pub const MAX_DIMENSION: i32 = 4096;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Selection {
    pub mode: i32,
    pub width: i32,
    pub height: i32,
}
impl Default for Selection {
    fn default() -> Self {
        Self {
            mode: 0,
            width: 240,
            height: 320,
        }
    }
}
impl Selection {
    pub fn load(
        mode: Option<i64>,
        width: Option<i64>,
        height: Option<i64>,
        fallback: Self,
    ) -> Self {
        let dimension = |value: Option<i64>, default| {
            value
                .filter(|v| (1..=MAX_DIMENSION as i64).contains(v))
                .map_or(default, |v| v as i32)
        };
        Self {
            mode: mode
                .filter(|v| (0..=CUSTOM as i64).contains(v))
                .map_or(fallback.mode, |v| v as i32),
            width: dimension(width, fallback.width),
            height: dimension(height, fallback.height),
        }
    }
    pub fn screen(self) -> Option<(u16, u16)> {
        match self.mode {
            1 => Some((240, 320)),
            2 => Some((320, 240)),
            3 => Some((240, 400)),
            4 => Some((176, 220)),
            CUSTOM => Some((self.width as u16, self.height as u16)),
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn existing_indices_and_missing_preferences_keep_their_meaning() {
        let base = Selection::default();
        assert_eq!(Selection::load(None, None, None, base), base);
        for (mode, expected) in [
            None,
            Some((240, 320)),
            Some((320, 240)),
            Some((240, 400)),
            Some((176, 220)),
        ]
        .into_iter()
        .enumerate()
        {
            assert_eq!(
                Selection::load(Some(mode as i64), Some(352), Some(416), base).screen(),
                expected
            );
        }
    }
    #[test]
    fn custom_dimensions_reach_the_guest_in_both_orientations() {
        for (w, h) in [(352, 416), (640, 360), (1, 1), (4096, 4096)] {
            assert_eq!(
                Selection::load(Some(5), Some(w), Some(h), Selection::default()).screen(),
                Some((w as u16, h as u16))
            );
        }
    }
    #[test]
    fn application_override_can_choose_automatic_or_an_independent_custom_size() {
        let global = Selection::load(Some(5), Some(352), Some(416), Selection::default());
        assert_eq!(Selection::load(None, None, None, global), global);
        assert_eq!(Selection::load(Some(0), None, None, global).screen(), None);
        assert_eq!(
            Selection::load(Some(5), Some(800), Some(480), global).screen(),
            Some((800, 480))
        );
        assert_eq!(global.screen(), Some((352, 416)));
    }
    #[test]
    fn malformed_or_out_of_range_preferences_use_valid_fallback_dimensions() {
        let base = Selection {
            mode: 5,
            width: 320,
            height: 480,
        };
        for value in [i64::MIN, -1, 0, 4097, 65536, i64::MAX] {
            assert_eq!(
                Selection::load(Some(5), Some(value), Some(value), base),
                base
            );
        }
        for mode in [i64::MIN, -1, 6, i64::MAX] {
            assert_eq!(Selection::load(Some(mode), None, None, base), base);
        }
    }
}
