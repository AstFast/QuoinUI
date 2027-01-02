//! Shareable diagnostics retain guest execution evidence, never host identifiers.
use regex::{Captures, Regex};
use std::{collections::HashMap, sync::OnceLock};

pub const MAX_LINE: usize = 16_384;
pub const MAX_INPUT: usize = 1024 * 1024;
const MARKER: &str = "\n[truncated]\n";
const EXT: &str = "mod|mif|bar|sig|dat|bin|sav|save|zip|bbf|json|lua|png|jpg|jpeg|mp3|wav|mmf|txt|log|rs|cpp|h|c|qml|js|mjs|wasm|dll|so|exe";

struct Rules {
    credentials: Regex,
    url: Regex,
    quoted: Regex,
    path: Regex,
    boundary: Regex,
    extension: Regex,
    ending: Regex,
    file: Regex,
    email: Regex,
    ipv4: Regex,
    ipv6: Regex,
    symbol: Regex,
    pointer: Regex,
    lifecycle: Regex,
    alias: Regex,
    named_path: Regex,
}
fn rules() -> &'static Rules {
    static RULES: OnceLock<Rules> = OnceLock::new();
    RULES.get_or_init(|| Rules {
        credentials: Regex::new(r#"(?im)["']?\b(?:authorization|cookie|set-cookie|x-api-key)["']?[ \t]*[:=][ \t]*(?:"(?:\\.|[^"\\\r\n])*(?:"|$)|'(?:\\.|[^'\\\r\n])*(?:'|$)|[^\r\n]*)|["']?\b(?:password|passwd|token|secret|api[_-]?key|access_token|refresh_token)["']?[ \t]*[:=][ \t]*(?:"(?:\\.|[^"\\\r\n])*(?:"|$)|'(?:\\.|[^'\\\r\n])*(?:'|$)|[^\s,;]+)"#).unwrap(),
        url: Regex::new(r#"(?i)\b(?:https?|wss?|ftp|file|content)://[^\s<>"']+"#).unwrap(),
        quoted: Regex::new(r#"(?m)"[^"\r\n]*(?:"|$)|'[^'\r\n]*(?:'|$)"#).unwrap(),
        path: Regex::new(r#"(?im)(^|[\s=(:<\[])((?:[a-z]:[\\/]|\\\\|/)[^\r\n"'<>;,]*)"#).unwrap(),
        boundary: Regex::new(r"(?i)\s+[a-z_][a-z0-9_.-]*\s*=|:\s+|\s+\((?:os error|error|code)\b|\s+(?:failed|permission denied|not found|access denied)\b").unwrap(),
        extension: Regex::new(&format!(r"(?i)\.({EXT})\b(?::[0-9]+(?::[0-9]+)?)?")).unwrap(),
        ending: Regex::new(&format!(r"(?i)\.({EXT})(?P<location>:[0-9]+(?::[0-9]+)?)?$")).unwrap(),
        file: Regex::new(&format!(r#"<(?:path|file|application)#(?:[0-9]+|overflow)(?:\.(?:{EXT}))?>|[^\s"'<>;:,()=]+"#)).unwrap(),
        email: Regex::new(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}").unwrap(),
        ipv4: Regex::new(r"\b(?:[0-9]{1,3}\.){3}[0-9]{1,3}\b").unwrap(),
        ipv6: Regex::new(r"[0-9a-fA-F:.]+(?:%[A-Za-z0-9_.-]+)?").unwrap(),
        symbol: Regex::new(r"\b[A-Za-z_][A-Za-z_0-9]*(?:::[A-Za-z_][A-Za-z_0-9]*)+").unwrap(),
        pointer: Regex::new(r"(?i)\b0x[0-9a-f]{9,}\b").unwrap(),
        lifecycle: Regex::new(r"(?m)^(Starting |Guest session started: |HLE core took over: |Game exited: |Scanning the library: )([^\r\n]*)").unwrap(),
        alias: Regex::new(&format!(r"^<(?:path|file|application)#(?:[0-9]+|overflow)(?:\.(?:{EXT}))?>$")).unwrap(),
        named_path: Regex::new(r#"(?im)(\b(?:unsafe path|linked directory entry|unsafe directory entry):[ \t]*)([^"'\r\n<>;]+)"#).unwrap(),
    })
}

/// Aliases are local to a recorder and bounded; they are never persisted as a lookup table.
#[derive(Default)]
pub struct Filter {
    aliases: HashMap<String, usize>,
    bytes: usize,
}
impl Filter {
    pub fn clear(&mut self) {
        self.aliases.clear();
        self.bytes = 0;
    }

    fn alias(&mut self, kind: &str, value: &str) -> String {
        let key = format!("{kind}:{value}");
        let id = if let Some(id) = self.aliases.get(&key) {
            id.to_string()
        } else if self.aliases.len() < 256 && self.bytes + key.len() <= 64 * 1024 {
            let id = self.aliases.len() + 1;
            self.bytes += key.len();
            self.aliases.insert(key, id);
            id.to_string()
        } else {
            "overflow".into()
        };
        let end = rules().ending.captures(value);
        let extension = end
            .as_ref()
            .map(|c| format!(".{}", c[1].to_ascii_lowercase()))
            .unwrap_or_default();
        let location = end
            .as_ref()
            .and_then(|c| c.name("location"))
            .map(|m| m.as_str())
            .unwrap_or("");
        format!("<{kind}#{id}{extension}>{location}")
    }

    pub fn redact(&mut self, text: &str) -> String {
        let r = rules();
        // Bound work before regex processing. Discard an incomplete final line so a
        // cut through a quoted credential cannot make its suffix appear as plain text.
        let oversized = text.len() > MAX_INPUT;
        let input = if oversized {
            let end = floor_boundary(text, MAX_INPUT);
            &text[..text[..end].rfind('\n').unwrap_or(0)]
        } else {
            text
        };
        let input = input.replace("\r\n", "\n").replace('\r', "\n");
        let mut value: String = input
            .chars()
            .filter(|c| !c.is_control() || *c == '\n' || *c == '\t')
            .collect();
        value = r
            .credentials
            .replace_all(&value, "<credentials>")
            .into_owned();
        value = r.url.replace_all(&value, "<url>").into_owned();
        value = r.named_path.replace_all(&value, |c: &Captures| {
            let end = r.boundary.find(&c[2]).map(|m|m.start()).unwrap_or(c[2].len());
            format!("{}{}{}", &c[1], self.alias("path", &c[2][..end]), &c[2][end..])
        }).into_owned();
        value = r
            .lifecycle
            .replace_all(&value, |c: &Captures| {
                let body = &c[2];
                let end = body.find(" · ").unwrap_or(body.len());
                let kind = if c[1].starts_with("Scanning") {
                    "path"
                } else {
                    "application"
                };
                if r.alias.is_match(&body[..end]) {
                    return c[0].to_owned();
                }
                format!(
                    "{}{}{}",
                    &c[1],
                    self.alias(kind, &body[..end]),
                    &body[end..]
                )
            })
            .into_owned();
        value = r
            .quoted
            .replace_all(&value, |c: &Captures| {
                let text = &c[0];
                let end = if text.len() > 1 && text.ends_with(text.chars().next().unwrap()) {
                    text.len() - 1
                } else {
                    text.len()
                };
                let inner = &text[1..end];
                if inner.starts_with('/')
                    || inner.starts_with("\\\\")
                    || inner.as_bytes().get(1) == Some(&b':')
                {
                    format!("\"{}\"", self.alias("path", inner))
                } else if r.ending.is_match(inner) {
                    format!("\"{}\"", self.alias("file", inner))
                } else {
                    text.to_owned()
                }
            })
            .into_owned();
        let mut paths = String::new();
        let mut offset = 0;
        while let Some(c) = r.path.captures(&value[offset..]) {
            let whole = c.get(0).unwrap();
            paths.push_str(&value[offset..offset + whole.start()]);
            let path = &c[2];
            let mut end = r
                .boundary
                .find(path)
                .map(|m| m.start())
                .unwrap_or(path.len());
            for m in r.extension.find_iter(path) {
                if path[m.end()..]
                    .chars()
                    .next()
                    .is_none_or(|c| c.is_whitespace() || c == ')')
                {
                    end = end.min(m.end());
                    break;
                }
            }
            let path_end = path[..end].trim_end().len();
            paths.push_str(&c[1]);
            paths.push_str(&self.alias("path", &path[..path_end]));
            offset += c.get(2).unwrap().start() + path_end;
        }
        paths.push_str(&value[offset..]);
        value = paths;
        value = r.email.replace_all(&value, "<email>").into_owned();
        // Qualified service names can contain valid IPv6 fragments such as `::f`.
        // Only protect names with non-hex letters; actual hex-only addresses still redact.
        let symbols: Vec<_> = r.symbol.find_iter(&value)
            .filter(|m| m.as_str().bytes().any(|b| b != b':' && !b.is_ascii_hexdigit()))
            .map(|m| m.range()).collect();
        let mut symbol = 0;
        value = r
            .ipv6
            .replace_all(&value, |c: &Captures| {
                let span = c.get(0).unwrap();
                while symbols.get(symbol).is_some_and(|s| s.end <= span.start()) {
                    symbol += 1;
                }
                if symbols.get(symbol).is_some_and(|s| s.start <= span.start() && span.end() <= s.end) {
                    return c[0].to_owned();
                }
                let value = &c[0];
                let address = value.split('%').next().unwrap_or(value);
                if address.parse::<std::net::Ipv6Addr>().is_ok() {
                    "<ip>".into()
                } else {
                    value.to_owned()
                }
            })
            .into_owned();
        value = r.ipv4.replace_all(&value, "<ip>").into_owned();
        value = r
            .pointer
            .replace_all(&value, |c: &Captures| {
                if c[0][2..].trim_start_matches('0').len() > 8 {
                    "<host-address>".into()
                } else {
                    c[0].to_owned()
                }
            })
            .into_owned();
        value = r
            .file
            .replace_all(&value, |c: &Captures| {
                if c[0].starts_with('<') || !r.extension.is_match(&c[0]) {
                    c[0].to_owned()
                } else {
                    self.alias("file", &c[0])
                }
            })
            .into_owned();
        if oversized {
            value.push_str("\n[input truncated]");
        }
        truncate(&value)
    }
}

fn floor_boundary(text: &str, mut end: usize) -> usize {
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    end
}

/// Apply after filtering: joining raw fragments could expose part of a secret.
pub fn truncate(text: &str) -> String {
    if text.len() <= MAX_LINE {
        return text.to_owned();
    }
    let budget = MAX_LINE - MARKER.len();
    let head_budget = budget * 3 / 4;
    let head = floor_boundary(text, head_budget);
    let mut tail = text.len() - (budget - head_budget);
    while !text.is_char_boundary(tail) {
        tail += 1;
    }
    format!("{}{MARKER}{}", &text[..head], &text[tail..])
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn shared_privacy_cases() {
        let cases: serde_json::Value =
            serde_json::from_str(include_str!("privacy-cases.json")).unwrap();
        for case in cases.as_array().unwrap() {
            let mut filter = Filter::default();
            let clean = filter.redact(case["input"].as_str().unwrap());
            for text in case["keep"].as_array().unwrap() {
                assert!(
                    clean.contains(text.as_str().unwrap()),
                    "{}: {clean}",
                    case["name"]
                );
            }
            for text in case["hide"].as_array().unwrap() {
                assert!(
                    !clean.contains(text.as_str().unwrap()),
                    "{}: {clean}",
                    case["name"]
                );
            }
        }
    }
    #[test]
    fn aliases_are_bounded_resettable_and_distinct() {
        let mut filter = Filter::default();
        let a = filter.redact("a.mod");
        assert_eq!(a, filter.redact("a.mod"));
        assert_ne!(a, filter.redact("b.mod"));
        assert_eq!(a, filter.redact(&a));
        for i in 0..1000 {
            filter.redact(&format!("{i}.mod"));
        }
        assert!(filter.aliases.len() <= 256 && filter.bytes <= 64 * 1024);
        filter.clear();
        assert_eq!(a, filter.redact("b.mod"));
    }
    #[test]
    fn bounded_utf8_keeps_the_fault_tail_after_redaction() {
        let mut filter = Filter::default();
        let text = format!(
            "{} password=private\nfailed_hle=IFile_Read pc=0x10001234",
            "字".repeat(20000)
        );
        let clean = filter.redact(&text);
        assert!(clean.len() <= MAX_LINE && clean.contains(MARKER));
        assert!(clean.ends_with("failed_hle=IFile_Read pc=0x10001234"));
        assert!(!clean.contains("private"));
        assert!(filter
            .redact(&"x".repeat(MAX_INPUT + 1))
            .contains("[input truncated]"));
    }
}
