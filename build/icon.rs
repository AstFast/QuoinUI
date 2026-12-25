// Shared by the two build scripts that need the application icon: the window (`apps/egui/`) wants
// the 256-pixel PNG eframe takes, and the executable (`apps/cli/`) wants a Windows ICO. Including
// one file keeps the SVG decode and the base64 reader in one place — a second copy of that is a
// second thing to get wrong about a picture nobody looks at until it is wrong.
//
// `include!`d, not a crate: a workspace member for fifty lines of icon assembly would be a dependency
// graph to read before anyone could see what it does.

use std::fs;
use std::path::Path;

/// The source SVG carries a PNG data URI. Decoding it here keeps the repository to one icon file
/// while still giving the window a raster icon it can use.
fn decode_base64(input: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(input.len() * 3 / 4);
    let mut buf = 0u32;
    let mut bits = 0u32;
    for &byte in input {
        let value = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'a'..=b'z' => byte - b'a' + 26,
            b'0'..=b'9' => byte - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' => break,
            b'\n' | b'\r' | b' ' | b'\t' => continue,
            _ => continue,
        };
        buf = (buf << 6) | value as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            out.push((buf >> bits) as u8);
        }
    }
    out
}

/// The SVG's embedded raster, resized to the 256 pixels both outputs want, as PNG bytes.
pub fn icon_png(svg_path: &Path) -> Vec<u8> {
    let svg = fs::read_to_string(svg_path).expect("read assets/app-icon.svg");
    let marker = "data:image/png;base64,";
    let start = svg
        .find(marker)
        .expect("app-icon.svg has an embedded PNG")
        + marker.len();
    let end = start
        + svg[start..]
            .find('"')
            .expect("the PNG data URI ends with a quote");
    let png = decode_base64(&svg.as_bytes()[start..end]);

    let image = image::load_from_memory(&png).expect("decode the embedded icon PNG");
    let icon = image.resize_exact(256, 256, image::imageops::FilterType::Lanczos3);
    let mut png_bytes = Vec::new();
    icon.write_to(&mut std::io::Cursor::new(&mut png_bytes), image::ImageFormat::Png)
        .expect("encode the 256px icon");
    png_bytes
}

/// A one-image ICO wrapping `png_bytes`: the shape `windres` accepts for an executable icon.
pub fn icon_ico(png_bytes: &[u8]) -> Vec<u8> {
    let mut ico = Vec::with_capacity(22 + png_bytes.len());
    ico.extend_from_slice(&[0, 0, 1, 0, 1, 0]); // ICONDIR: reserved, type=icon, count=1
    ico.extend_from_slice(&[0, 0, 0, 0, 1, 0, 32, 0]); // 256x256, 32bpp
    ico.extend_from_slice(&(png_bytes.len() as u32).to_le_bytes());
    ico.extend_from_slice(&22u32.to_le_bytes());
    ico.extend_from_slice(png_bytes);
    ico
}
