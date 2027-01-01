//! Normalized, orientation-specific controller layouts. Editing always operates on a draft.
use serde_json::{json, Value};

pub const CODES: [u32; 20] = [
    0xe031, 0xe032, 0xe033, 0xe034, 0xe035, 0xe030, 0xe036, 0xe037, 0xe022, 0xe023, 0xe024, 0xe025,
    0xe026, 0xe027, 0xe028, 0xe029, 0xe02a, 0xe02b, 0xe021, 0xe02c,
];
pub const LABELS: [&str; 20] = [
    "↑", "↓", "←", "→", "OK", "CLR", "L", "R", "1", "2", "3", "4", "5", "6", "7", "8", "9", "*",
    "0", "#",
];

/// Drag coordinates belong to the stationary canvas, never to the moving button.
#[derive(Clone)]
pub struct Drag { start:(f32,f32), centre:(f32,f32), extent:(f32,f32) }
impl Drag {
    pub fn new(x:f32,y:f32,cx:f32,cy:f32,width:f32,height:f32)->Self {
        Self {start:(x,y),centre:(cx,cy),extent:(width.max(1.),height.max(1.))}
    }
    pub fn position(&self,x:f32,y:f32)->(f32,f32) {
        (self.centre.0+(x-self.start.0)/self.extent.0,self.centre.1+(y-self.start.1)/self.extent.1)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Key {
    pub x: f32,
    pub y: f32,
    pub scale: f32,
    pub opacity: f32,
    pub visible: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Layouts {
    pub enabled: bool,
    pub screens: [Vec<Key>; 2],
}

impl Default for Layouts {
    fn default() -> Self {
        Self {
            enabled: false,
            screens: [preset(0, 0), preset(0, 1)],
        }
    }
}

pub fn preset(kind: i32, orientation: usize) -> Vec<Key> {
    (0..20)
        .map(|i| {
            let (mut x, y) = match i {
                0 => (0.23, 0.63),
                1 => (0.23, 0.89),
                2 => (0.08, 0.76),
                3 => (0.38, 0.76),
                4 => (0.23, 0.76),
                5 => (0.08, 0.89),
                6 => (0.09, 0.47),
                7 => (0.91, 0.47),
                _ => (
                    0.58 + ((i - 8) % 3) as f32 * 0.16,
                    0.55 + ((i - 8) / 3) as f32 * 0.12,
                ),
            };
            if kind == 2 {
                x = 1.0 - x;
            }
            // Landscape keeps the centre of the display clear.
            if orientation == 1 {
                x = if x < 0.5 {
                    x * 0.72
                } else {
                    1.0 - (1.0 - x) * 0.72
                };
            }
            Key {
                x,
                y,
                scale: if orientation == 1 { 0.85 } else { 1.0 },
                opacity: 0.8,
                visible: kind != 1 || i < 8,
            }
        })
        .collect()
}

fn number(value: &Value, fallback: f32, low: f32, high: f32) -> f32 {
    value
        .as_f64()
        .filter(|n| n.is_finite())
        .map(|n| (n as f32).clamp(low, high))
        .unwrap_or(fallback)
}

/// Missing mode keeps the pre-option behavior: presets below, custom overlaid.
pub fn display_mode(value: Option<i64>, custom: bool) -> i32 {
    match value {
        Some(0) => 0,
        Some(1) => 1,
        _ => i32::from(custom),
    }
}

impl Layouts {
    /// One effective model for floating presets and user layouts.
    pub fn active(&self, screen: usize, kind: i32, scale: f32, opacity: f32) -> Vec<Key> {
        if self.enabled {
            return self.screens[screen.min(1)].clone();
        }
        let mut keys = preset(kind.clamp(0, 2), screen.min(1));
        for key in &mut keys {
            key.scale *= scale.clamp(80., 130.) / 100.;
            key.opacity = opacity.clamp(40., 100.) / 100.;
        }
        keys
    }

    pub fn editor_draft(&self, kind: i32, scale: f32, opacity: f32) -> Self {
        Self {
            enabled: true,
            screens: [
                self.active(0, kind, scale, opacity),
                self.active(1, kind, scale, opacity),
            ],
        }
    }

    pub fn load(value: &Value) -> Self {
        let mut result = Self::default();
        if value["version"].as_u64() != Some(1) {
            return result;
        }
        result.enabled = value["enabled"].as_bool().unwrap_or(false);
        for screen in 0..2 {
            if let Some(items) = value["screens"][screen].as_array() {
                // Stable codes, never array order, identify a button in saved settings.
                for (i, code) in CODES.iter().enumerate() {
                    if let Some(item) = items
                        .iter()
                        .find(|k| k["code"].as_u64() == Some(*code as u64))
                    {
                        let key = &mut result.screens[screen][i];
                        key.x = number(&item["x"], key.x, 0.03, 0.97);
                        key.y = number(&item["y"], key.y, 0.03, 0.97);
                        key.scale = number(&item["scale"], 1.0, 0.6, 1.8);
                        key.opacity = number(&item["opacity"], 0.8, 0.15, 1.0);
                        key.visible = item["visible"].as_bool().unwrap_or(true);
                    }
                }
            }
        }
        result
    }

    pub fn save(&self) -> Value {
        json!({"version":1,"enabled":self.enabled,"screens":self.screens.iter().map(|keys|
            keys.iter().zip(CODES).map(|(k,code)|json!({"code":code,"x":k.x,"y":k.y,"scale":k.scale,"opacity":k.opacity,"visible":k.visible})).collect::<Vec<_>>()
        ).collect::<Vec<_>>()})
    }
}

pub fn move_key(key: &mut Key, x: f32, y: f32, snap: bool) {
    if !x.is_finite() || !y.is_finite() {
        return;
    }
    let align = |v: f32| if snap { (v * 40.0).round() / 40.0 } else { v };
    key.x = align(x).clamp(0.03, 0.97);
    key.y = align(y).clamp(0.03, 0.97);
}

pub fn nudge_key(key: &mut Key, direction: i32, snap: bool) {
    let step = if snap { 0.025 } else { 0.01 };
    let (dx, dy) = match direction {
        0 => (-step, 0.), 1 => (step, 0.), 2 => (0., -step), 3 => (0., step),
        _ => return,
    };
    let align = |v:f32| if snap { (v*40.).round()/40. } else { v };
    // A directional adjustment must not snap the untouched axis.
    let x=if dx==0. {key.x} else {align(key.x+dx)};
    let y=if dy==0. {key.y} else {align(key.y+dy)};
    move_key(key, x, y, false);
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn display_mode_migrates_both_old_behaviors_and_keeps_explicit_choice() {
        assert_eq!(display_mode(None, false), 0);
        assert_eq!(display_mode(None, true), 1);
        assert_eq!(display_mode(Some(0), true), 0);
        assert_eq!(display_mode(Some(1), false), 1);
        assert_eq!(display_mode(Some(9), false), 0);
    }
    #[test]
    fn editor_starts_from_effective_preset_and_roundtrips_without_global_double_scaling() {
        let saved = Layouts::default();
        for kind in 0..3 {
            let draft = saved.editor_draft(kind, 120., 55.);
            for screen in 0..2 {
                let active = saved.active(screen, kind, 120., 55.);
                assert_eq!(draft.screens[screen], active);
                assert_eq!(draft.active(screen, 2, 80., 100.), active);
                assert_eq!(
                    active.iter().filter(|k| k.visible).count(),
                    if kind == 1 { 8 } else { 20 }
                );
                assert!(active.iter().all(|k| (k.opacity - 0.55).abs() < 0.0001));
            }
            assert_eq!(Layouts::load(&draft.save()), draft);
        }
        assert_eq!(saved, Layouts::default());
    }
    #[test]
    fn custom_editor_ignores_preset_controls_and_preserves_other_orientation() {
        let mut saved = Layouts::default();
        saved.enabled = true;
        saved.screens[0][0].x = 0.6;
        saved.screens[1][4].visible = false;
        assert_eq!(saved.editor_draft(2, 130., 40.), saved);
    }
    #[test]
    fn nudge_uses_grid_or_fine_steps_and_clamps_edges() {
        let mut key = preset(0, 0)[0].clone();
        key.x = 0.5;key.y = 0.5;
        nudge_key(&mut key, 1, true);
        assert!((key.x - 0.525).abs() < 0.0001);
        nudge_key(&mut key, 2, false);
        assert!((key.y - 0.49).abs() < 0.0001);
        for _ in 0..100 { nudge_key(&mut key, 0, false);nudge_key(&mut key, 3, true); }
        assert_eq!((key.x,key.y), (0.03,0.97));
        let previous=key.clone();nudge_key(&mut key, 99, true);assert_eq!(key,previous);
    }
    #[test]
    fn nudging_a_draft_keeps_saved_and_other_orientation_unchanged() {
        let saved=Layouts::default();let mut draft=saved.clone();
        nudge_key(&mut draft.screens[0][0],1,false);
        assert_ne!(draft.screens[0],saved.screens[0]);
        assert_eq!(draft.screens[1],saved.screens[1]);
        assert_eq!(saved,Layouts::default());
        assert_eq!(Layouts::load(&draft.save()),draft);
    }
    #[test] fn drag_tracks_entire_path_after_repeated_updates() {
        let drag=Drag::new(100.,200.,0.2,0.6,1000.,500.);
        for i in 1..=60 {let (x,y)=drag.position(100.+i as f32*10.,200.-i as f32*2.);assert!((x-(0.2+i as f32*0.01)).abs()<0.0001);assert!(y<=0.6);}
        let (x,y)=drag.position(700.,100.);assert!((x-0.8).abs()<0.0001 && (y-0.4).abs()<0.0001);
    }
    #[test]
    fn roundtrip_and_orientation_isolation() {
        let mut layouts = Layouts::default();
        layouts.enabled = true;
        layouts.screens[0][0].x = 0.66;
        assert_ne!(layouts.screens[0][0].x, layouts.screens[1][0].x);
        assert_eq!(Layouts::load(&layouts.save()), layouts);
    }
    #[test]
    fn migration_uses_defaults_and_rejects_future_schema() {
        assert_eq!(Layouts::load(&Value::Null), Layouts::default());
        assert_eq!(
            Layouts::load(&json!({"version":2,"enabled":true})),
            Layouts::default()
        );
    }
    #[test]
    fn codes_survive_reordering_and_unknown_buttons() {
        let mut v = Layouts::default().save();
        v["screens"][0].as_array_mut().unwrap().reverse();
        v["screens"][0]
            .as_array_mut()
            .unwrap()
            .push(json!({"code":123,"x":0.9}));
        assert_eq!(Layouts::load(&v), Layouts::default());
    }
    #[test]
    fn imported_values_are_bounded() {
        let v = json!({"version":1,"screens":[[{"code":0xe031,"x":-100,"y":999,"scale":0,"opacity":5}]]});
        let k = Layouts::load(&v).screens[0][0].clone();
        assert_eq!((k.x, k.y, k.scale, k.opacity), (0.03, 0.97, 0.6, 1.0));
    }
    #[test]
    fn dragging_snaps_and_rejects_nan() {
        let mut key = preset(0, 0)[0].clone();
        move_key(&mut key, 0.614, 1.4, true);
        assert!((key.x - 0.625).abs() < 0.001);
        assert_eq!(key.y, 0.97);
        let before = key.clone();
        move_key(&mut key, f32::NAN, 0.5, false);
        assert_eq!(key, before);
    }
    #[test]
    fn hidden_keys_keep_identity_and_presets_are_complete() {
        for orientation in 0..2 {
            for kind in 0..3 {
                let keys = preset(kind, orientation);
                assert_eq!(keys.len(), CODES.len());
                assert_eq!(
                    keys.iter().filter(|k| k.visible).count(),
                    if kind == 1 { 8 } else { 20 }
                );
            }
        }
    }
}
