#[path = "../../../../shared/log-privacy.rs"]
mod privacy;
use std::{
    ffi::CString,
    os::raw::c_char,
    panic::{catch_unwind, AssertUnwindSafe},
};

pub struct LogFilter(privacy::Filter);

#[no_mangle]
pub extern "C" fn quoin_log_filter_new() -> *mut LogFilter {
    Box::into_raw(Box::new(LogFilter(privacy::Filter::default())))
}

#[no_mangle]
pub unsafe extern "C" fn quoin_log_filter_free(filter: *mut LogFilter) {
    if !filter.is_null() {
        drop(Box::from_raw(filter));
    }
}

#[no_mangle]
pub unsafe extern "C" fn quoin_log_filter_reset(filter: *mut LogFilter) {
    if let Some(filter) = filter.as_mut() {
        filter.0.clear();
    }
}

/// The UI owns the handle on its thread. An explicit byte count preserves text after NULs.
#[no_mangle]
pub unsafe extern "C" fn quoin_log_filter_text(
    filter: *mut LogFilter,
    text: *const u8,
    len: usize,
    enabled: bool,
) -> *mut c_char {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if text.is_null() || filter.is_null() || len > isize::MAX as usize {
            return "[log filtering failed]".into();
        }
        let input = std::slice::from_raw_parts(text, len.min(privacy::MAX_INPUT));
        let mut text = String::from_utf8_lossy(input).into_owned();
        if len > privacy::MAX_INPUT {
            text.truncate(text.rfind('\n').unwrap_or(0));
            text.push_str("\n[input truncated]");
        }
        if enabled {
            (*filter).0.redact(&text)
        } else {
            privacy::truncate(&text.replace('\0', ""))
        }
    }))
    .unwrap_or_else(|_| "[log filtering failed]".into());
    CString::new(result).unwrap_or_default().into_raw()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn ffi_keeps_diagnostics_after_nul_and_resets_aliases() {
        unsafe {
            let filter = quoin_log_filter_new();
            let text = b"open C:\\Users\\Alice\\data.dat\0 pc=0x10001234 failed_hle=IFile_Read";
            let result = quoin_log_filter_text(filter, text.as_ptr(), text.len(), true);
            let clean = std::ffi::CStr::from_ptr(result).to_str().unwrap();
            assert!(
                clean.contains("pc=0x10001234 failed_hle=IFile_Read") && !clean.contains("Alice")
            );
            crate::quoin_string_free(result);
            quoin_log_filter_reset(filter);
            let result = quoin_log_filter_text(filter, b"other.mod".as_ptr(), 9, true);
            assert_eq!(
                std::ffi::CStr::from_ptr(result).to_str().unwrap(),
                "<file#1.mod>"
            );
            crate::quoin_string_free(result);
            quoin_log_filter_free(filter);
        }
    }
}
