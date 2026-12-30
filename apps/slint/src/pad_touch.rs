use std::collections::BTreeMap;
#[derive(Clone, Copy)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}
impl Rect {
    fn contains(self, x: f32, y: f32, margin: f32) -> bool {
        x >= self.x - margin
            && x < self.x + self.w + margin
            && y >= self.y - margin
            && y < self.y + self.h + margin
    }
}
pub struct Pad {
    keys: Vec<(u32, Rect)>,
}
impl Pad {
    pub fn new(keys: Vec<(u32, Rect)>) -> Option<Self> {
        let keys: Vec<_> = keys
            .into_iter()
            .filter(|(_, r)| r.w > 0. && r.h > 0.)
            .collect();
        if keys.is_empty() {
            None
        } else {
            Some(Self { keys })
        }
    }
    fn hit(&self, x: f32, y: f32, old: Option<u32>) -> Option<u32> {
        if let Some(old) = old {
            if self
                .keys
                .iter()
                .any(|(c, r)| *c == old && r.contains(x, y, 4.))
            {
                return Some(old);
            }
        }
        self.keys
            .iter()
            .find(|(_, r)| r.contains(x, y, 0.))
            .map(|(c, _)| *c)
    }
}
#[derive(Default)]
pub struct PadTouches {
    active: bool,
    contacts: BTreeMap<i32, Option<u32>>,
}
impl PadTouches {
    pub fn handle(
        &mut self,
        pad: Option<Pad>,
        action: i32,
        index: usize,
        points: &[(i32, f32, f32)],
    ) -> Option<Vec<(u32, bool, i32)>> {
        if action == 0 && !self.active {
            self.active = points.first().is_some_and(|p| {
                pad.as_ref()
                    .is_some_and(|b| b.hit(p.1, p.2, None).is_some())
            });
        }
        if !self.active {
            return None;
        }
        let mut edges = vec![];
        if action == 3 || pad.is_none() {
            for (id, key) in std::mem::take(&mut self.contacts) {
                if let Some(key) = key {
                    edges.push((key, false, id + 1));
                }
            }
            if action == 3 || action == 1 {
                self.active = false;
            }
            return Some(edges);
        }
        let pad = pad.unwrap();
        if action == 0 || action == 5 || action == 2 {
            let samples: Vec<_> = if action == 2 {
                points
                    .iter()
                    .copied()
                    .filter(|p| self.contacts.contains_key(&p.0))
                    .collect()
            } else {
                points.get(index).copied().into_iter().collect()
            };
            for (id, x, y) in samples {
                let old = self.contacts.get(&id).copied().flatten();
                let next = pad.hit(x, y, old);
                if next != old {
                    if let Some(c) = old {
                        edges.push((c, false, id + 1));
                    }
                    if let Some(c) = next {
                        edges.push((c, true, id + 1));
                    }
                }
                self.contacts.insert(id, next);
            }
        }
        if action == 1 || action == 6 {
            if let Some((id, _, _)) = points.get(index) {
                if let Some(Some(c)) = self.contacts.remove(id) {
                    edges.push((c, false, id + 1));
                }
            }
            if action == 1 {
                self.active = false;
                for (id, key) in std::mem::take(&mut self.contacts) {
                    if let Some(c) = key {
                        edges.push((c, false, id + 1));
                    }
                }
            }
        }
        Some(edges)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn pad() -> Option<Pad> {
        Pad::new(vec![
            (
                42,
                Rect {
                    x: 20.,
                    y: 500.,
                    w: 50.,
                    h: 40.,
                },
            ),
            (
                43,
                Rect {
                    x: 80.,
                    y: 500.,
                    w: 50.,
                    h: 40.,
                },
            ),
        ])
    }
    #[test]
    fn second_finger_never_releases_first() {
        let a = (0, 30., 510.);
        let b = (1, 90., 510.);
        let mut t = PadTouches::default();
        assert_eq!(t.handle(pad(), 0, 0, &[a]), Some(vec![(42, true, 1)]));
        assert_eq!(t.handle(pad(), 5, 1, &[a, b]), Some(vec![(43, true, 2)]));
        assert_eq!(t.handle(pad(), 6, 0, &[a, b]), Some(vec![(42, false, 1)]));
        assert_eq!(t.handle(pad(), 1, 0, &[b]), Some(vec![(43, false, 2)]));
    }
    #[test]
    fn pause_and_cancel_release_all() {
        let pos = (4, 30., 510.);
        let mut t = PadTouches::default();
        t.handle(pad(), 0, 0, &[pos]);
        assert_eq!(t.handle(None, 2, 0, &[pos]), Some(vec![(42, false, 5)]));
        assert_eq!(t.handle(None, 1, 0, &[pos]), Some(vec![]));
        assert_eq!(t.handle(pad(), 2, 0, &[pos]), None);
    }
    #[test]
    fn outside_touches_stay_with_slint() {
        assert_eq!(
            PadTouches::default().handle(pad(), 0, 0, &[(0, 10., 10.)]),
            None
        );
    }
    #[test]
    fn empty_space_between_overlay_keys_reaches_game() {
        assert_eq!(
            PadTouches::default().handle(pad(), 0, 0, &[(0, 75., 510.)]),
            None
        );
    }
    #[test]
    fn edge_jitter_does_not_break_hold() {
        assert_eq!(pad().unwrap().hit(72., 510., Some(42)), Some(42));
        assert_eq!(pad().unwrap().hit(90., 510., Some(42)), Some(43));
    }
    #[test]
    fn same_key_has_two_owners() {
        let mut t = PadTouches::default();
        let a = (0, 30., 510.);
        let b = (1, 40., 510.);
        t.handle(pad(), 0, 0, &[a]);
        assert_eq!(t.handle(pad(), 5, 1, &[a, b]), Some(vec![(42, true, 2)]));
        assert_eq!(t.handle(pad(), 6, 0, &[a, b]), Some(vec![(42, false, 1)]));
        assert_eq!(t.handle(pad(), 3, 0, &[b]), Some(vec![(42, false, 2)]));
    }
}
