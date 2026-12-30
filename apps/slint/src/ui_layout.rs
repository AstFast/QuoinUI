//! Migrate the former cover gallery to a manager without overwriting later view choices.
pub fn library_view(stored: Option<i64>, version: Option<u64>) -> i32 {
    if version.unwrap_or(0) < 2 {
        return 1;
    }
    stored.unwrap_or(1).clamp(0, 1) as i32
}
pub fn density(stored: Option<i64>) -> i32 {
    stored.unwrap_or(0).clamp(0, 1) as i32
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn old_gallery_preferences_migrate_to_list() {
        assert_eq!(library_view(None, None), 1);
        assert_eq!(library_view(Some(0), Some(1)), 1);
    }
    #[test]
    fn explicit_new_grid_and_list_choices_survive_restart() {
        assert_eq!(library_view(Some(0), Some(2)), 0);
        assert_eq!(library_view(Some(1), Some(2)), 1);
    }
    #[test]
    fn missing_and_invalid_view_values_are_safe() {
        assert_eq!(library_view(None, Some(2)), 1);
        assert_eq!(library_view(Some(100), Some(2)), 1);
        assert_eq!(library_view(Some(-10), Some(2)), 0);
    }
    #[test]
    fn density_defaults_to_compact_and_preserves_comfortable() {
        assert_eq!(density(None), 0);
        assert_eq!(density(Some(1)), 1);
        assert_eq!(density(Some(-1)), 0);
        assert_eq!(density(Some(100)), 1);
    }
}
