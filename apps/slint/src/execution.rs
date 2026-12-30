use quoin::cpu::{backend::Interpreter, Cpu};

pub const AVAILABLE: bool = cfg!(all(
    feature = "native-jit",
    any(target_arch = "aarch64", target_arch = "x86_64")
));

pub const TURN_COMPILE_BUDGET: u32 = 32;

/// Runtime is constructed with the interpreter, before the launch callback selects JIT.
/// Set its quota explicitly so first-use compilation cannot consume an unbounded turn.
pub fn compile_budget(cpu: &Cpu) -> Option<u32> {
    cpu.default_compile_budget().map(|n| n.min(TURN_COMPILE_BUDGET))
}

pub fn index(value: Option<i64>) -> i32 {
    match value {
        Some(1) => 1,
        _ => 0,
    }
}

pub fn selected(default: i32, enabled: bool, saved: Option<i64>) -> i32 {
    index(if enabled {
        saved.or(Some(default as i64))
    } else {
        Some(default as i64)
    })
}

/// Per-application picker: zero inherits the global preference. Existing stored 0/1
/// retain their meaning; missing values no longer freeze a copied global setting.
pub fn override_index(saved: Option<i64>) -> i32 {
    match saved { Some(0)=>1, Some(1)=>2, _=>0 }
}

pub fn override_value(picker: i32) -> Option<i64> {
    match picker { 1=>Some(0), 2=>Some(1), _=>None }
}

/// Apply before loading guest modules. Never replay a running guest after a native failure.
pub fn configure(cpu: &mut Cpu, requested: i32) -> Option<&'static str> {
    if requested != 1 {
        cpu.set_backend(Box::new(Interpreter));
        return None;
    }
    #[cfg(feature = "native-jit")]
    if AVAILABLE {
        cpu.enable_jit();
        if let Some(status) = cpu.native_jit_status() {
            if status.enabled && status.capacity > 0 {
                return None;
            }
        }
        cpu.set_backend(Box::new(Interpreter));
        return Some("原生 JIT 不可用，已在初始化前回退到解释器");
    }
    cpu.set_backend(Box::new(Interpreter));
    Some("此构建不包含原生 JIT，已使用解释器")
}

pub fn label(status: Option<quoin::cpu::backend::NativeJitStatus>, blocks: Option<u32>) -> String {
    match status {
        None => "解释器".into(),
        Some(s) if !s.enabled || s.capacity == 0 => "解释器 · JIT 不可用".into(),
        Some(_) if blocks.unwrap_or(0) > 0 => "原生 JIT · 已生成代码".into(),
        Some(_) => "原生 JIT · 等待编译".into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn application_override_can_inherit_and_preserves_old_explicit_choices() {
        for saved in [None,Some(0),Some(1)] {
            assert_eq!(override_value(override_index(saved)),saved);
        }
        assert_eq!(selected(1,true,override_value(0)),1);
        assert_eq!(selected(0,true,override_value(0)),0);
        assert_eq!(selected(1,true,override_value(1)),0);
        assert_eq!(selected(0,true,override_value(2)),1);
        assert_eq!(override_index(Some(99)),0);
    }
    #[test]
    fn old_or_invalid_preferences_keep_interpreter() {
        for v in [None, Some(-1), Some(2), Some(i64::MAX)] {
            assert_eq!(index(v), 0);
        }
        assert_eq!(index(Some(1)), 1);
    }
    #[test]
    fn choice_is_applied_before_the_first_instruction() {
        let mut cpu = Cpu::new(quoin::Mem::new());
        configure(&mut cpu, 0);
        assert_eq!(cpu.backend_name(), "interpreter");
        assert!(cpu.native_jit_status().is_none());
        assert_eq!(compile_budget(&cpu), None);
        let fallback = configure(&mut cpu, 1);
        if AVAILABLE {
            assert!(fallback.is_none());
            assert!(cpu
                .native_jit_status()
                .is_some_and(|s| s.enabled && s.capacity > 0));
            assert_eq!(compile_budget(&cpu), Some(TURN_COMPILE_BUDGET));
        } else {
            assert!(fallback.is_some());
        }
        configure(&mut cpu, 0);
        assert_eq!(cpu.backend_name(), "interpreter");
        assert_eq!(cpu.jit_cached_blocks(), None);
    }
    #[test]
    fn waiting_for_code_is_distinct_from_unavailable() {
        use quoin::cpu::backend::NativeJitStatus;
        let ready = NativeJitStatus {
            enabled: true,
            capacity: 4096,
            dual_mapped: true,
        };
        assert!(label(Some(ready), Some(0)).contains("等待编译"));
        assert!(label(Some(ready), Some(3)).contains("已生成代码"));
        assert!(label(
            Some(NativeJitStatus {
                capacity: 0,
                ..ready
            }),
            Some(0)
        )
        .contains("不可用"));
    }
    #[test]
    fn per_game_choice_overrides_only_when_enabled() {
        assert_eq!(selected(1, false, Some(0)), 1);
        assert_eq!(selected(1, true, Some(0)), 0);
        assert_eq!(selected(0, true, Some(1)), 1);
        assert_eq!(selected(1, true, None), 1);
        assert_eq!(selected(0, true, Some(9)), 0);
    }
    #[cfg(feature = "native-jit")]
    #[test]
    fn unavailable_native_memory_falls_back_before_running_guest_code() {
        #[derive(Debug)]
        struct Unavailable;
        impl quoin::cpu::backend::Backend for Unavailable {
            fn as_any(&self) -> &dyn std::any::Any {
                self
            }
            fn name(&self) -> &'static str {
                "unavailable-test"
            }
            fn translating(&self) -> bool {
                true
            }
            fn run(&mut self, _: &mut Cpu, _: u64) -> quoin::cpu::Stop {
                panic!("configuration must not run the guest")
            }
            fn native_jit_status(&self) -> Option<quoin::cpu::backend::NativeJitStatus> {
                Some(quoin::cpu::backend::NativeJitStatus {
                    enabled: true,
                    capacity: 0,
                    dual_mapped: false,
                })
            }
        }
        let mut cpu = Cpu::new(quoin::Mem::new());
        cpu.set_backend(Box::new(Unavailable));
        assert!(configure(&mut cpu, 1).is_some());
        assert_eq!(cpu.backend_name(), "interpreter");
        assert_eq!(cpu.steps, 0);
    }
}
