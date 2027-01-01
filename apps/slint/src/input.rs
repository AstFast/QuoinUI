use std::{
    collections::{BTreeMap, BTreeSet},
    time::{Duration, Instant},
};
pub const KEYS: [u32; 8] = [
    0xe031, 0xe032, 0xe033, 0xe034, 0xe035, 0xe030, 0xe036, 0xe037,
];
pub fn rotate(code: u32, turn: i32) -> u32 {
    let dirs = [0xe031, 0xe034, 0xe032, 0xe033];
    dirs.iter()
        .position(|&c| c == code)
        .map(|i| dirs[(i + 4 - turn.rem_euclid(4) as usize) % 4])
        .unwrap_or(code)
}
#[derive(Default)]
pub struct Holds {
    slots: BTreeMap<u64, u32>,
    due: BTreeMap<u32, Instant>,
    pub pointer: Option<(i32, i32)>,
    presses:u64, releases:u64,
}
// Owners below 65536 are touch contacts (0 is reserved); physical keys use higher owners.
pub fn slot(code:u32,owner:u32)->u64 {((owner as u64)<<32)|code as u64}
impl Holds {
    pub fn logical_down(&self,code:u32)->bool{self.slots.keys().any(|s|*s as u32==code)}
    pub fn counts(&self)->(u64,u64,usize){(self.presses,self.releases,self.slots.len())}
    pub fn cancel_touch(&mut self,code:u32)->Vec<u32>{
        let slots:Vec<_>=self.slots.keys().copied().filter(|s|(*s>>32)!=0 && (*s>>32)<65536 && *s as u32==code).collect();
        slots.into_iter().filter_map(|s|self.release(s)).collect()
    }

    pub fn press(&mut self, slot: u64, guest: u32) -> bool {
        if self.slots.contains_key(&slot) {
            return false;
        }
        let first = !self.slots.values().any(|&v| v == guest);
        self.slots.insert(slot, guest);
        if first {
            self.presses+=1;
            self.due
                .insert(guest, Instant::now() + Duration::from_millis(400));
        }
        first
    }
    pub fn release(&mut self, slot: u64) -> Option<u32> {
        let code = self.slots.remove(&slot)?;
        if self.slots.values().any(|&v| v == code) {
            None
        } else {
            self.due.remove(&code);
            self.releases+=1;
            Some(code)
        }
    }
    pub fn clear(&mut self) -> Vec<u32> {
        self.due.clear();
        let released:Vec<_>=std::mem::take(&mut self.slots)
            .into_values()
            .collect::<BTreeSet<_>>()
            .into_iter()
            .collect();
        self.releases+=released.len() as u64;
        released
    }
    pub fn repeats(&mut self, now: Instant) -> Vec<u32> {
        self.due
            .iter_mut()
            .filter_map(|(&code, due)| {
                if now >= *due {
                    *due = now + Duration::from_millis(90);
                    Some(code)
                } else {
                    None
                }
            })
            .collect()
    }
    pub fn labels(&self) -> String {
        self.slots
            .values()
            .copied()
            .collect::<BTreeSet<_>>()
            .into_iter()
            .map(|c| match c {
                0xe031 => "↑".into(),
                0xe032 => "↓".into(),
                0xe033 => "←".into(),
                0xe034 => "→".into(),
                0xe035 => "OK".into(),
                0xe030 => "CLR".into(),
                0xe036 => "L".into(),
                0xe037 => "R".into(),
                0xe021..=0xe02a => (c - 0xe021).to_string(),
                0xe02b => "*".into(),
                0xe02c => "#".into(),
                _ => crate::key_mapping::target(c).map(|key|key.glyph.to_owned()).unwrap_or_else(||format!("{c:x}")),
            })
            .collect::<Vec<_>>()
            .join("  ")
    }
}
#[cfg(test)]
pub fn point(
    x: f32,
    y: f32,
    area_w: f32,
    area_h: f32,
    w: u32,
    h: u32,
    turn: i32,
) -> Option<(i32, i32)> {
    point_scaled(x, y, area_w, area_h, w, h, turn, false, 1.)
}
#[allow(clippy::too_many_arguments)]
pub fn point_scaled(
    x: f32,
    y: f32,
    area_w: f32,
    area_h: f32,
    w: u32,
    h: u32,
    turn: i32,
    integer: bool,
    pixel_ratio: f32,
) -> Option<(i32, i32)> {
    if w == 0 || h == 0 || area_w <= 0. || area_h <= 0. {
        return None;
    }
    let quarter = turn.rem_euclid(2) == 1;
    let (screen_w, screen_h) = if quarter {
        (h as f32, w as f32)
    } else {
        (w as f32, h as f32)
    };
    let raw = (area_w / screen_w).min(area_h / screen_h);
    let ratio = pixel_ratio.max(0.1);
    let scale = if integer && raw * ratio >= 1. {
        (raw * ratio).floor() / ratio
    } else {
        raw
    };
    let u = (x - (area_w - screen_w * scale) / 2.) / (screen_w * scale);
    let v = (y - (area_h - screen_h * scale) / 2.) / (screen_h * scale);
    let (u, v) = match turn.rem_euclid(4) {
        1 => (v, 1. - u),
        2 => (1. - u, 1. - v),
        3 => (1. - v, u),
        _ => (u, v),
    };
    Some((
        (u * w as f32).round().clamp(0., w as f32 - 1.) as i32,
        (v * h as f32).round().clamp(0., h as f32 - 1.) as i32,
    ))
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn shared_guest_ownership() {
        let mut h = Holds::default();
        assert!(h.press(1, 42));
        assert!(!h.press(2, 42));
        assert_eq!(h.release(1), None);
        assert_eq!(h.release(2), Some(42));
    }
    #[test]
    fn rotation_preserves_non_directions() {
        assert_eq!(rotate(0xe031, 1), 0xe033);
        assert_eq!(rotate(0xe023, 3), 0xe023);
    }
    #[test]
    fn release_uses_captured_guest() {
        let mut h = Holds::default();
        h.press(0xe031, rotate(0xe031, 1));
        assert_eq!(h.release(0xe031), Some(0xe033));
    }
    #[test]
    fn repeats_stop_after_release() {
        let mut h = Holds::default();
        h.press(1, 42);
        assert!(h.repeats(Instant::now()).is_empty());
        assert_eq!(h.repeats(Instant::now() + Duration::from_secs(1)), vec![42]);
        h.release(1);
        assert!(h
            .repeats(Instant::now() + Duration::from_secs(2))
            .is_empty());
    }
    #[test]
    fn pointers_account_for_letterbox_and_rotation() {
        assert_eq!(point(400., 240., 800., 480., 240, 400, 1), Some((120, 200)));
        assert_eq!(point(0., 0., 800., 480., 240, 400, 1), Some((0, 399)));
        assert_eq!(point(0., 0., 0., 0., 240, 400, 0), None);
    }
}

#[cfg(test)]
mod integer_tests {
    use super::*;
    #[test]
    fn physical_integer_letterbox_uses_the_same_transform() {
        assert_eq!(
            point_scaled(280., 140., 800., 600., 240, 320, 0, true, 1.),
            Some((0, 0))
        );
        assert_eq!(
            point_scaled(400., 300., 800., 600., 240, 320, 0, true, 1.),
            Some((120, 160))
        );
        assert_eq!(
            point_scaled(220., 60., 800., 600., 240, 320, 0, true, 2.),
            Some((0, 0))
        );
    }
}

#[cfg(test)]mod edge_tests {
use super::*;
#[test]fn rapid_edges_are_not_collapsed(){let mut h=Holds::default();let mut edges=vec![];for _ in 0..200{if h.press(slot(42,1),42){edges.push(true);}if h.release(slot(42,1)).is_some(){edges.push(false);}}assert_eq!(edges.len(),400);assert!(h.labels().is_empty());assert_eq!(h.counts(),(200,200,0));}
#[test]fn two_fingers_on_same_key_release_independently(){let mut h=Holds::default();assert!(h.press(slot(42,1),42));assert!(!h.press(slot(42,2),42));assert_eq!(h.release(slot(42,1)),None);assert_eq!(h.labels(),"2a");assert_eq!(h.release(slot(42,2)),Some(42));}
#[test]fn keyboard_and_touch_do_not_release_each_other(){let mut h=Holds::default();h.press(slot(42,0),42);h.press(slot(42,1),42);assert!(h.cancel_touch(42).is_empty());assert_eq!(h.release(slot(42,0)),Some(42));}
#[test]fn cancelling_one_key_preserves_other_fingers(){let mut h=Holds::default();h.press(slot(42,1),42);h.press(slot(42,2),42);h.press(slot(43,3),43);assert_eq!(h.cancel_touch(42),vec![42]);assert_eq!(h.release(slot(43,3)),Some(43));}
#[test]fn captured_mapping_survives_cancel_and_rotation(){let mut h=Holds::default();let owner=slot(KEYS[0],1);h.press(owner,rotate(KEYS[0],1));assert_eq!(h.cancel_touch(KEYS[0]),vec![KEYS[2]]);assert!(h.repeats(Instant::now()+Duration::from_secs(1)).is_empty());}
}

#[cfg(test)]mod physical_alias_test{use super::*;#[test]fn physical_aliases_survive_touch_cancel(){let mut h=Holds::default();h.press(slot(42,65536+13),42);h.press(slot(42,65536+32),42);h.press(slot(42,1),42);assert!(h.cancel_touch(42).is_empty());assert_eq!(h.release(slot(42,65536+13)),None);assert_eq!(h.release(slot(42,65536+32)),Some(42));}}
