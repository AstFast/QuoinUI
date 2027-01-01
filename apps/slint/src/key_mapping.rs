//! Destination indices 0..16 are kept stable for existing mobile preferences.
#[derive(Clone, Copy, Debug)]
pub struct Target {
    pub code: u32,
    pub glyph: &'static str,
    pub label: &'static str,
    #[cfg(test)]
    pub avk: &'static str,
    pub group: i32,
}
pub const TARGETS: &[Target] = &[
    Target {
        code: 0xe031,
        glyph: "↑",
        label: "上",
        #[cfg(test)]
        avk: "AVK_UP",
        group: 0,
    },
    Target {
        code: 0xe032,
        glyph: "↓",
        label: "下",
        #[cfg(test)]
        avk: "AVK_DOWN",
        group: 0,
    },
    Target {
        code: 0xe033,
        glyph: "←",
        label: "左",
        #[cfg(test)]
        avk: "AVK_LEFT",
        group: 0,
    },
    Target {
        code: 0xe034,
        glyph: "→",
        label: "右",
        #[cfg(test)]
        avk: "AVK_RIGHT",
        group: 0,
    },
    Target {
        code: 0xe035,
        glyph: "OK",
        label: "确认",
        #[cfg(test)]
        avk: "AVK_SELECT",
        group: 0,
    },
    Target {
        code: 0xe030,
        glyph: "CLR",
        label: "清除",
        #[cfg(test)]
        avk: "AVK_CLR",
        group: 0,
    },
    Target {
        code: 0xe036,
        glyph: "L",
        label: "左软键",
        #[cfg(test)]
        avk: "AVK_SOFT1",
        group: 0,
    },
    Target {
        code: 0xe037,
        glyph: "R",
        label: "右软键",
        #[cfg(test)]
        avk: "AVK_SOFT2",
        group: 0,
    },
    Target {
        code: 0xe023,
        glyph: "2",
        label: "2",
        #[cfg(test)]
        avk: "AVK_2",
        group: 1,
    },
    Target {
        code: 0xe025,
        glyph: "4",
        label: "4",
        #[cfg(test)]
        avk: "AVK_4",
        group: 1,
    },
    Target {
        code: 0xe027,
        glyph: "6",
        label: "6",
        #[cfg(test)]
        avk: "AVK_6",
        group: 1,
    },
    Target {
        code: 0xe029,
        glyph: "8",
        label: "8",
        #[cfg(test)]
        avk: "AVK_8",
        group: 1,
    },
    Target {
        code: 0xe026,
        glyph: "5",
        label: "5",
        #[cfg(test)]
        avk: "AVK_5",
        group: 1,
    },
    Target {
        code: 0xe021,
        glyph: "0",
        label: "0",
        #[cfg(test)]
        avk: "AVK_0",
        group: 1,
    },
    Target {
        code: 0xe02b,
        glyph: "*",
        label: "*",
        #[cfg(test)]
        avk: "AVK_STAR",
        group: 1,
    },
    Target {
        code: 0xe02c,
        glyph: "#",
        label: "#",
        #[cfg(test)]
        avk: "AVK_POUND",
        group: 1,
    },
    Target {
        code: 0xe022,
        glyph: "1",
        label: "1",
        #[cfg(test)]
        avk: "AVK_1",
        group: 1,
    },
    Target {
        code: 0xe024,
        glyph: "3",
        label: "3",
        #[cfg(test)]
        avk: "AVK_3",
        group: 1,
    },
    Target {
        code: 0xe028,
        glyph: "7",
        label: "7",
        #[cfg(test)]
        avk: "AVK_7",
        group: 1,
    },
    Target {
        code: 0xe02a,
        glyph: "9",
        label: "9",
        #[cfg(test)]
        avk: "AVK_9",
        group: 1,
    },
    Target {
        code: 0xe038,
        glyph: "S3",
        label: "软键 3",
        #[cfg(test)]
        avk: "AVK_SOFT3",
        group: 2,
    },
    Target {
        code: 0xe039,
        glyph: "S4",
        label: "软键 4",
        #[cfg(test)]
        avk: "AVK_SOFT4",
        group: 2,
    },
    Target {
        code: 0xe02f,
        glyph: "SEND",
        label: "拨号键",
        #[cfg(test)]
        avk: "AVK_SEND",
        group: 2,
    },
    Target {
        code: 0xe02e,
        glyph: "END",
        label: "挂机键",
        #[cfg(test)]
        avk: "AVK_END",
        group: 2,
    },
    Target {
        code: 0xe03e,
        glyph: "MENU",
        label: "菜单键",
        #[cfg(test)]
        avk: "AVK_MENU",
        group: 2,
    },
    Target {
        code: 0xe03f,
        glyph: "INFO",
        label: "信息键",
        #[cfg(test)]
        avk: "AVK_INFO",
        group: 2,
    },
    Target {
        code: 0xe047,
        glyph: "VOL+",
        label: "音量加",
        #[cfg(test)]
        avk: "AVK_VOLUME_UP",
        group: 2,
    },
    Target {
        code: 0xe048,
        glyph: "VOL−",
        label: "音量减",
        #[cfg(test)]
        avk: "AVK_VOLUME_DOWN",
        group: 2,
    },
    Target {
        code: 0xe03a,
        glyph: "F1",
        label: "功能键 1",
        #[cfg(test)]
        avk: "AVK_FUNCTION1",
        group: 2,
    },
    Target {
        code: 0xe03b,
        glyph: "F2",
        label: "功能键 2",
        #[cfg(test)]
        avk: "AVK_FUNCTION2",
        group: 2,
    },
    Target {
        code: 0xe03c,
        glyph: "F3",
        label: "功能键 3",
        #[cfg(test)]
        avk: "AVK_FUNCTION3",
        group: 2,
    },
    Target {
        code: 0xe03d,
        glyph: "FN",
        label: "功能键",
        #[cfg(test)]
        avk: "AVK_FUNCTION",
        group: 2,
    },
    Target {
        code: 0xe06b,
        glyph: "CAM",
        label: "相机键",
        #[cfg(test)]
        avk: "AVK_CAMERA",
        group: 2,
    },
    Target {
        code: 0xe02d,
        glyph: "PWR",
        label: "电源键",
        #[cfg(test)]
        avk: "AVK_POWER",
        group: 2,
    },
    Target {
        code: 0xe063,
        glyph: "GP 1",
        label: "GP 1",
        #[cfg(test)]
        avk: "AVK_GP_1",
        group: 3,
    },
    Target {
        code: 0xe064,
        glyph: "GP 2",
        label: "GP 2",
        #[cfg(test)]
        avk: "AVK_GP_2",
        group: 3,
    },
    Target {
        code: 0xe065,
        glyph: "GP 3",
        label: "GP 3",
        #[cfg(test)]
        avk: "AVK_GP_3",
        group: 3,
    },
    Target {
        code: 0xe066,
        glyph: "GP 4",
        label: "GP 4",
        #[cfg(test)]
        avk: "AVK_GP_4",
        group: 3,
    },
    Target {
        code: 0xe067,
        glyph: "GP 5",
        label: "GP 5",
        #[cfg(test)]
        avk: "AVK_GP_5",
        group: 3,
    },
    Target {
        code: 0xe068,
        glyph: "GP 6",
        label: "GP 6",
        #[cfg(test)]
        avk: "AVK_GP_6",
        group: 3,
    },
    Target {
        code: 0xe069,
        glyph: "GP L",
        label: "GP L",
        #[cfg(test)]
        avk: "AVK_GP_SL",
        group: 3,
    },
    Target {
        code: 0xe06a,
        glyph: "GP R",
        label: "GP R",
        #[cfg(test)]
        avk: "AVK_GP_SR",
        group: 3,
    },
    Target {
        code: 0x0,
        glyph: "—",
        label: "禁用",
        #[cfg(test)]
        avk: "",
        group: 4,
    },
];
pub const SOURCES: [u32; 20] = [
    0xe031, 0xe032, 0xe033, 0xe034, 0xe035, 0xe030, 0xe036, 0xe037, 0xe022, 0xe023, 0xe024, 0xe025,
    0xe026, 0xe027, 0xe028, 0xe029, 0xe02a, 0xe02b, 0xe021, 0xe02c,
];
pub const DISPLAY_ORDER: [usize; 43] = [
    0, 1, 2, 3, 4, 5, 6, 7, 16, 8, 17, 9, 12, 10, 18, 11, 19, 14, 13, 15, 20, 21, 22, 23, 24, 25,
    26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42,
];
pub fn identity(slot: usize) -> i32 {
    TARGETS
        .iter()
        .position(|t| Some(&t.code) == SOURCES.get(slot))
        .unwrap_or(0) as i32
}
pub fn load(mut stored: impl FnMut(usize) -> Option<i64>) -> Vec<i32> {
    (0..SOURCES.len())
        .map(|i| {
            stored(i)
                .filter(|v| *v >= 0 && (*v as u64) < TARGETS.len() as u64)
                .map_or_else(|| identity(i), |v| v as i32)
        })
        .collect()
}
pub fn mapped(code: u32, mut selection: impl FnMut(usize) -> Option<i32>) -> Option<u32> {
    let mapped = SOURCES
        .iter()
        .position(|c| *c == code)
        .and_then(|i| selection(i))
        .and_then(|i| usize::try_from(i).ok())
        .and_then(|i| TARGETS.get(i))
        .map_or(code, |t| t.code);
    (mapped != 0).then_some(mapped)
}
pub fn target(code: u32) -> Option<&'static Target> {
    TARGETS.iter().find(|t| t.code == code)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn legacy_eight_entry_preferences_keep_every_destination_and_extend_identity() {
        let old = [8, 9, 10, 11, 12, 13, 14, 15];
        let loaded = load(|i| old.get(i).copied());
        assert_eq!(&loaded[..8], &old.map(|v| v as i32));
        for code in SOURCES.iter().skip(8) {
            assert_eq!(mapped(*code, |j| loaded.get(j).copied()), Some(*code));
        }
        assert_eq!(mapped(SOURCES[0], |i| loaded.get(i).copied()), Some(0xe023));
    }
    #[test]
    fn every_phone_key_can_map_to_every_supported_target_or_be_disabled() {
        for source in SOURCES {
            for (index, target) in TARGETS.iter().enumerate() {
                assert_eq!(
                    mapped(source, |_| Some(index as i32)),
                    (target.code != 0).then_some(target.code)
                );
            }
        }
    }
    #[test]
    fn malformed_saved_targets_preserve_identity_without_wrapping() {
        for invalid in [-1, i64::MIN, i64::MAX, TARGETS.len() as i64] {
            let loaded = load(|_| Some(invalid));
            for code in SOURCES {
                assert_eq!(mapped(code, |i| loaded.get(i).copied()), Some(code));
            }
        }
        assert_eq!(mapped(0x1234, |_| Some(42)), Some(0x1234));
    }
    #[test]
    fn display_order_and_catalog_are_complete_unique_and_include_all_digits() {
        use std::collections::BTreeSet;
        assert_eq!(
            DISPLAY_ORDER.into_iter().collect::<BTreeSet<_>>(),
            (0..TARGETS.len()).collect()
        );
        assert_eq!(
            TARGETS
                .iter()
                .map(|t| t.code)
                .collect::<BTreeSet<_>>()
                .len(),
            TARGETS.len()
        );
        for n in 0..10 {
            assert!(target(0xe021 + n).is_some());
        }
        let names: BTreeSet<_> = TARGETS
            .iter()
            .filter(|t| t.code != 0)
            .map(|t| t.avk)
            .collect();
        assert_eq!(names.len(), 42);
        assert!(names.iter().all(|name| name.starts_with("AVK_")));
        assert_eq!(load(|_| None).len(), 20);
    }
}
