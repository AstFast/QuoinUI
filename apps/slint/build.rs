fn main() {
    let config = slint_build::CompilerConfiguration::new().with_style("fluent-dark".into())
        .with_default_translation_context(slint_build::DefaultTranslationContext::None)
        .with_bundled_translations("translations");
    slint_build::compile_with_config("ui/mobile.slint", config).expect("Slint UI");
}
