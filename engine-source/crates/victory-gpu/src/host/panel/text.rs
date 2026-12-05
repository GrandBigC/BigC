//! Smooth text for the `vice` look (`VICTORY_PANEL_STYLE=vice`): the
//! characters of a TrueType font drawn once by GDI into coverage bitmaps
//! (grayscale antialiasing, no ClearType), then blended onto the panel's
//! canvas by the CPU each time the panel is painted. Nothing here runs per
//! frame. Without GDI or any font, [`face`] is `None` and the panel keeps
//! its 5x7 glyphs.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};

use windows::Win32::Foundation::{COLORREF, SIZE};
use windows::Win32::Graphics::Gdi::*;
use windows::core::PCWSTR;

/// The characters drawn: printable ASCII, then the degree sign.
const FIRST: u8 = 32;
const LAST: u8 = 126;
const DEGREE: usize = (LAST - FIRST + 1) as usize;

/// Room left and right of a character's cell in the scratch bitmap, for
/// the parts of a glyph that reach past its advance.
const PAD: i32 = 4;

/// Faces tried in turn (`VICTORY_PANEL_FONT=<face>` first): monospace
/// faces keep the numbers steady while they change.
const FACES: [&str; 3] = ["Consolas", "Cascadia Mono", "Lucida Console"];

/// One character's picture: its coverage (0..255) in a bitmap of `w` by
/// `h`, whose left edge sits `left` pixels from the pen (negative: it
/// reaches back), and the pen's step to the next character.
struct Glyph {
    advance: i32,
    left: i32,
    w: usize,
    h: usize,
    cover: Vec<u8>,
}

/// A font face at one pixel size, bold or not.
pub(super) struct Face {
    /// The baseline's distance from the line's top.
    pub(super) ascent: u32,
    glyphs: Vec<Glyph>,
}

/// The face at `px` pixels (the em height), made once. `None` when GDI
/// gave no device context or bitmap: the caller falls back.
pub(super) fn face(px: u32, bold: bool) -> Option<Arc<Face>> {
    static FACES: OnceLock<Mutex<HashMap<(u32, bool), Option<Arc<Face>>>>> = OnceLock::new();
    let mut faces = FACES.get_or_init(Default::default).lock().unwrap_or_else(|e| e.into_inner());
    faces.entry((px.max(4), bold)).or_insert_with(|| Face::make(px.max(4), bold).map(Arc::new)).clone()
}

/// Whether smooth text can be made here at all (tried once).
pub(super) fn available() -> bool {
    static OK: OnceLock<bool> = OnceLock::new();
    *OK.get_or_init(|| face(16, false).is_some())
}

/// The faces to try: the one asked for, then the fixed list.
fn wanted() -> Vec<String> {
    let asked = std::env::var("VICTORY_PANEL_FONT").unwrap_or_default();
    let asked = asked.trim();
    let mut out = Vec::with_capacity(4);
    if !asked.is_empty() && asked.len() < 32 {
        out.push(asked.to_owned());
    }
    out.extend(FACES.iter().map(|s| (*s).to_owned()));
    out
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}

/// The index of `c`'s glyph, if it is drawn.
fn index(c: char) -> Option<usize> {
    match c {
        '\u{B0}' => Some(DEGREE),
        c if c.is_ascii() && (FIRST..=LAST).contains(&(c as u8)) => Some(c as usize - FIRST as usize),
        _ => None,
    }
}

impl Face {
    /// Draws every character once into a top-down 32-bit bitmap, white on
    /// black, and keeps the green channel as its coverage.
    fn make(px: u32, bold: bool) -> Option<Face> {
        // SAFETY: GDI objects made and freed here, on one thread; the
        // bitmap's memory is read only while the section is alive.
        unsafe {
            let dc = CreateCompatibleDC(None);
            if dc.is_invalid() {
                return None;
            }
            let made = Self::make_in(dc, px, bold);
            let _ = DeleteDC(dc);
            made
        }
    }

    unsafe fn make_in(dc: HDC, px: u32, bold: bool) -> Option<Face> {
        // SAFETY: the caller's: a device context of ours.
        unsafe {
            let weight = (if bold { FW_BOLD } else { FW_NORMAL }).0 as i32;
            let mut font = None;
            let mut old_font = HGDIOBJ(std::ptr::null_mut());
            for name in wanted() {
                let name_w = wide(&name);
                let made = CreateFontW(
                    -(px as i32),
                    0,
                    0,
                    0,
                    weight,
                    0,
                    0,
                    0,
                    DEFAULT_CHARSET,
                    OUT_TT_PRECIS,
                    CLIP_DEFAULT_PRECIS,
                    ANTIALIASED_QUALITY,
                    u32::from(DEFAULT_PITCH.0 | FF_MODERN.0),
                    PCWSTR(name_w.as_ptr()),
                );
                if made.is_invalid() {
                    continue;
                }
                let was = SelectObject(dc, made.into());
                if old_font.is_invalid() {
                    old_font = was;
                }
                // GDI substitutes a face it does not have: check the name.
                let mut got = [0u16; 64];
                let n = GetTextFaceW(dc, Some(&mut got)) as usize;
                let got = String::from_utf16_lossy(&got[..n.min(64)]);
                let matched = got.trim_end_matches('\0').eq_ignore_ascii_case(&name);
                if let Some(prev) = font.replace(made) {
                    let _ = DeleteObject(HGDIOBJ::from(prev));
                }
                if matched {
                    break;
                }
            }
            let font = font?;
            let mut tm: TEXTMETRICW = std::mem::zeroed();
            if !GetTextMetricsW(dc, &mut tm).as_bool() || tm.tmHeight <= 0 {
                let _ = SelectObject(dc, old_font);
                let _ = DeleteObject(HGDIOBJ::from(font));
                return None;
            }
            let height = tm.tmHeight.max(1);
            let cell_w = (tm.tmMaxCharWidth.max(tm.tmAveCharWidth).max(1) + 2 * PAD).max(8);
            let info = BITMAPINFO {
                bmiHeader: BITMAPINFOHEADER {
                    biSize: size_of::<BITMAPINFOHEADER>() as u32,
                    biWidth: cell_w,
                    biHeight: -height,
                    biPlanes: 1,
                    biBitCount: 32,
                    biCompression: BI_RGB.0,
                    ..Default::default()
                },
                bmiColors: [std::mem::zeroed()],
            };
            let mut bits: *mut std::ffi::c_void = std::ptr::null_mut();
            let bitmap = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut bits, None, 0).ok();
            let Some(bitmap) = bitmap.filter(|_| !bits.is_null()) else {
                let _ = SelectObject(dc, old_font);
                let _ = DeleteObject(HGDIOBJ::from(font));
                return None;
            };
            let old_bitmap = SelectObject(dc, bitmap.into());
            SetBkMode(dc, TRANSPARENT);
            SetTextColor(dc, COLORREF(0x00FF_FFFF));
            let (w, h) = (cell_w as usize, height as usize);
            let pixels = std::slice::from_raw_parts_mut(bits.cast::<u8>(), w * h * 4);
            let mut glyphs = Vec::with_capacity(DEGREE + 1);
            for c in (FIRST..=LAST).map(char::from).chain(['\u{B0}']) {
                let text = [c as u16];
                let mut size = SIZE::default();
                let advance = if GetTextExtentPoint32W(dc, &text, &mut size).as_bool() { size.cx.max(0) } else { 0 };
                pixels.fill(0);
                let _ = TextOutW(dc, PAD, 0, &text);
                let _ = GdiFlush();
                glyphs.push(Glyph::from_cell(pixels, w, h, advance));
            }
            let _ = SelectObject(dc, old_bitmap);
            let _ = SelectObject(dc, old_font);
            let _ = DeleteObject(HGDIOBJ::from(bitmap));
            let _ = DeleteObject(HGDIOBJ::from(font));
            Some(Face { ascent: tm.tmAscent.clamp(0, height) as u32, glyphs })
        }
    }

    /// The width of `text` in pixels (characters not drawn take a space).
    pub(super) fn width(&self, text: &str) -> u32 {
        text.chars().map(|c| self.glyphs[index(c).unwrap_or(0)].advance.max(0) as u32).sum()
    }

    /// Blends `text` at `(x, y)` (the line's top left) in `color` with
    /// opacity `alpha` by `put`, called with each covered pixel and its
    /// coverage times `alpha`. Returns the pen's x after the text.
    pub(super) fn draw(&self, x: i32, y: i32, alpha: u8, text: &str, mut put: impl FnMut(i32, i32, u8)) -> i32 {
        let mut pen = x;
        for c in text.chars() {
            let g = &self.glyphs[index(c).unwrap_or(0)];
            for row in 0..g.h {
                for col in 0..g.w {
                    let cover = g.cover[row * g.w + col];
                    if cover != 0 {
                        let a = (u32::from(cover) * u32::from(alpha) + 127) / 255;
                        put(pen + g.left + col as i32, y + row as i32, a as u8);
                    }
                }
            }
            pen += g.advance;
        }
        pen
    }
}

impl Glyph {
    /// The glyph in the scratch cell (BGRX rows), cut to its covered columns.
    fn from_cell(pixels: &[u8], w: usize, h: usize, advance: i32) -> Glyph {
        let cover_at = |x: usize, y: usize| pixels[(y * w + x) * 4 + 1];
        let (mut x0, mut x1) = (w, 0usize);
        for y in 0..h {
            for x in 0..w {
                if cover_at(x, y) != 0 {
                    x0 = x0.min(x);
                    x1 = x1.max(x + 1);
                }
            }
        }
        if x0 >= x1 {
            return Glyph { advance, left: 0, w: 0, h: 0, cover: Vec::new() };
        }
        let gw = x1 - x0;
        let mut cover = Vec::with_capacity(gw * h);
        for y in 0..h {
            for x in x0..x1 {
                cover.push(cover_at(x, y));
            }
        }
        Glyph { advance, left: x0 as i32 - PAD, w: gw, h, cover }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The characters are drawn smooth: digits have partly covered pixels,
    /// a space has none, and wider text measures wider.
    #[test]
    fn glyphs_are_antialiased_pictures() {
        let Some(face) = face(24, false) else {
            eprintln!("skipping: GDI made no font here");
            return;
        };
        assert!(face.ascent >= 16 && face.ascent <= 40, "ascent {}", face.ascent);
        let mut partial = 0;
        let mut any = 0;
        face.draw(0, 0, 255, "0123456789", |_, _, a| {
            any += 1;
            if a > 0 && a < 255 {
                partial += 1;
            }
        });
        assert!(any > 100, "{any} covered pixels");
        assert!(partial > 10, "{partial} partly covered pixels of {any}");
        let mut spaces = 0;
        face.draw(0, 0, 255, "   ", |_, _, _| spaces += 1);
        assert_eq!(spaces, 0);
        assert!(face.width("GPU") < face.width("GPU0"));
        assert!(face.width("\u{B0}C") > 0);
        assert_eq!(index('\u{B0}'), Some(DEGREE));
        assert_eq!(index('\u{E9}'), None);
    }
}
