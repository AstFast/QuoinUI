// Optional integer-only display transforms. Original frames remain unchanged for screenshots.
pub fn apply(pixels: &mut [u8], preset: i32) {
    if preset == 0 {
        return;
    }
    for p in pixels.chunks_exact_mut(4) {
        let (r, g, b) = (p[0] as i32, p[1] as i32, p[2] as i32);
        let y = (r * 77 + g * 150 + b * 29) >> 8;
        let (r, g, b) = match preset {
            1 => {
                let color =
                    |v: i32| ((y + (v - y) * 120 / 100 - 128) * 110 / 100 + 128).clamp(0, 255);
                (color(r), color(g), color(b))
            }
            2 => (
                (r * 85 + 128 * 15) / 100,
                (g * 85 + 128 * 15) / 100,
                (b * 85 + 128 * 15) / 100,
            ),
            3 => (y, y, y),
            4 => (r * 85 / 100, g * 75 / 100, b * 55 / 100),
            _ => (r, g, b),
        };
        p[0] = r as u8;
        p[1] = g as u8;
        p[2] = b as u8;
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn original_and_alpha_are_preserved() {
        let mut p = vec![255, 20, 40, 80];
        let old = p.clone();
        apply(&mut p, 0);
        assert_eq!(p, old);
        apply(&mut p, 1);
        assert_eq!(p[3], 80);
    }
    #[test]
    fn grayscale_uses_same_channels() {
        let mut p = [255, 0, 0, 255];
        apply(&mut p, 3);
        assert_eq!(p[0], p[1]);
        assert_eq!(p[1], p[2]);
    }
    #[test]
    fn night_reduces_blue() {
        let mut p = [255, 255, 255, 255];
        apply(&mut p, 4);
        assert!(p[2] < p[1] && p[1] < p[0]);
    }
}
