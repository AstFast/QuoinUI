//! Explicit, persisted interface language; never changes guest font selection.
use std::sync::{
    atomic::{AtomicU8, Ordering},
    OnceLock,
};
static CURRENT: AtomicU8 = AtomicU8::new(1);
pub fn preference(index: i32) -> &'static str {
    match index {
        1 => "zh-CN",
        2 => "en",
        3 => "ja",
        4 => "ko",
        _ => "auto",
    }
}
pub fn index(value: Option<&str>) -> i32 {
    match value {
        Some("zh-CN") | Some("zh") => 1,
        Some("en") => 2,
        Some("ja") => 3,
        Some("ko") => 4,
        _ => 0,
    }
}
pub fn resolve(index: i32, system: &str) -> &'static str {
    if (1..=4).contains(&index) {
        return preference(index);
    }
    let tag = system.to_ascii_lowercase();
    if tag.starts_with("zh") {
        "zh-CN"
    } else if tag.starts_with("ja") {
        "ja"
    } else if tag.starts_with("ko") {
        "ko"
    } else {
        "en"
    }
}
pub fn set(locale: &str) {
    CURRENT.store(index(Some(locale)).max(1) as u8, Ordering::Relaxed);
}
pub fn locale() -> &'static str {
    preference(CURRENT.load(Ordering::Relaxed) as i32)
}
pub fn text(source: &str) -> String {
    if locale() == "zh-CN" {
        return source.to_owned();
    }
    static CATALOG: OnceLock<serde_json::Value> = OnceLock::new();
    let data = CATALOG.get_or_init(|| {
        serde_json::from_str(include_str!("../i18n/catalog.json"))
            .expect("validated interface translations")
    });
    data[source][locale()].as_str().unwrap_or(source).to_owned()
}
pub fn render(source: &str, args: &[String]) -> String {
    let mut value = text(source);
    for (i, arg) in args.iter().enumerate() {
        value = value.replace(&format!("{{{i}}}"), arg);
    }
    value
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn known_preferences_and_system_locales_resolve() {
        assert_eq!(resolve(0, "ja-JP"), "ja");
        assert_eq!(resolve(0, "ko_KR"), "ko");
        assert_eq!(resolve(0, "zh-Hant-TW"), "zh-CN");
        assert_eq!(resolve(0, "fr-FR"), "en");
        assert_eq!(resolve(2, "ja-JP"), "en");
        assert_eq!(index(Some("unknown")), 0);
        for i in 0..5 {
            assert_eq!(index(Some(preference(i))), i);
        }
    }
}
