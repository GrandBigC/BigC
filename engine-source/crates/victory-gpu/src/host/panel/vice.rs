//! The `vice` look of the panel (`VICTORY_PANEL_STYLE=vice`): one wide box
//! like a monitoring overlay. Left, the API, the big fps, the frame time,
//! then GPU / MEM / CPU / RAM rows and a frame-time line; next, a core per
//! row; then the layer's own times; right, VRAM and temperature bars. Smooth
//! text from [`super::text`]. Painted on the CPU at most four times a
//! second into a picture with transparency: as glass over the game
//! (`VICTORY_PANEL_GLASS=1`, [`super::glass`]), or flattened onto a dark
//! gradient and copied like the other looks. `VICTORY_PANEL_SCALE=<percent>`
//! (65 unless set) sizes the box; `VICTORY_PANEL_ALPHA=<percent>` (40) is
//! the glass's opacity: both read once.

use super::Snapshot;
use super::text::{self, Face};

/// The box's size in logical pixels at a `VICTORY_PANEL_SCALE` of 100; the
/// picture is that times the zoom ([`zoom`]).
pub(super) const W: u32 = 1120;
pub(super) const H: u32 = 244;

/// The corners' radius and the border's width (logical pixels).
const RADIUS: f32 = 14.0;
const BORDER: f32 = 1.0;
/// How far the border's glow reaches out.
const GLOW: f32 = 3.0;
/// The shadow under the text on glass: its opacity and offset (logical px).
const SHADOW_ALPHA: u8 = 170;
const SHADOW_OFFSET: i32 = 1;

/// The box's size as a percentage of the drawn layout (`VICTORY_PANEL_SCALE`,
/// 40 to 150; 65 unless set: the full layout was too big on a 1440p screen).
/// Read once.
fn percent() -> u32 {
    static SET: std::sync::OnceLock<u32> = std::sync::OnceLock::new();
    *SET.get_or_init(|| {
        std::env::var("VICTORY_PANEL_SCALE").ok().and_then(|v| v.trim().parse::<u32>().ok()).unwrap_or(65).clamp(40, 150)
    })
}

/// The glass fill's opacity in percent (`VICTORY_PANEL_ALPHA`, 0 to 100; 40
/// unless set: the game shows through, the text and bars stay opaque). Read
/// once.
fn alpha_percent() -> u32 {
    static SET: std::sync::OnceLock<u32> = std::sync::OnceLock::new();
    *SET.get_or_init(|| std::env::var("VICTORY_PANEL_ALPHA").ok().and_then(|v| v.trim().parse::<u32>().ok()).unwrap_or(40).min(100))
}

/// Pixels per logical pixel of the layout: the swap chain's integer scale
/// (1x up to 1440p, 2x at 4K) times `VICTORY_PANEL_SCALE` / 100.
fn zoom(scale: u32) -> Zoom {
    Zoom(scale as f32 * percent() as f32 / 100.0)
}

/// A zoom: turns the layout's logical pixels into the picture's.
#[derive(Clone, Copy)]
struct Zoom(f32);

impl Zoom {
    /// `n` logical pixels, rounded.
    fn px(self, n: i32) -> i32 {
        (n as f32 * self.0).round() as i32
    }

    /// A hairline: one logical pixel, at least one pixel.
    fn hair(self) -> i32 {
        self.px(1).max(1)
    }

    /// A font's pixel size for `n` logical pixels (at least 6).
    fn font(self, n: u32) -> u32 {
        ((n as f32 * self.0).round() as u32).max(6)
    }
}

// Palette (sRGB 0..255).
const PINK: [u8; 3] = [240, 96, 222];
const CYAN: [u8; 3] = [92, 226, 242];
const WHITE: [u8; 3] = [246, 246, 252];
const UNIT: [u8; 3] = [214, 210, 232];
const LILAC: [u8; 3] = [198, 150, 238];
const SOFT: [u8; 3] = [206, 190, 232];
const GLASS: [u8; 3] = [22, 16, 38];
/// The flat look's gradient, top to bottom.
const FLAT_TOP: [u8; 3] = [38, 24, 66];
const FLAT_BOTTOM: [u8; 3] = [18, 12, 36];
const TRACK: [u8; 3] = [255, 255, 255];

/// The picture's size in pixels at `scale` (with `VICTORY_PANEL_SCALE`).
pub(super) fn size(scale: u32) -> (u32, u32) {
    let z = zoom(scale);
    (z.px(W as i32).max(1) as u32, z.px(H as i32).max(1) as u32)
}

/// A picture with transparency: premultiplied RGBA, 8 bits each.
#[derive(Clone)]
pub(super) struct Rgba {
    pub(super) w: usize,
    pub(super) h: usize,
    pub(super) px: Vec<[u8; 4]>,
    /// A dark shadow under the text, this many pixels down and right (0:
    /// none; set on glass, so the text reads over any game).
    shadow: i32,
}

impl Rgba {
    fn new(w: u32, h: u32) -> Rgba {
        Rgba { w: w as usize, h: h as usize, px: vec![[0; 4]; (w * h) as usize], shadow: 0 }
    }

    /// Puts `rgb` at opacity `a` over the pixel at `(x, y)`, if inside.
    fn over(&mut self, x: i32, y: i32, rgb: [u8; 3], a: u8) {
        if a == 0 || x < 0 || y < 0 || x as usize >= self.w || y as usize >= self.h {
            return;
        }
        let d = &mut self.px[y as usize * self.w + x as usize];
        let (a, inv) = (u32::from(a), 255 - u32::from(a));
        for i in 0..3 {
            d[i] = ((u32::from(rgb[i]) * a + u32::from(d[i]) * inv + 127) / 255) as u8;
        }
        d[3] = ((a * 255 + u32::from(d[3]) * inv + 127) / 255) as u8;
    }

    fn rect(&mut self, x: i32, y: i32, w: i32, h: i32, rgb: [u8; 3], a: u8) {
        for yy in y..y + h {
            for xx in x..x + w {
                self.over(xx, yy, rgb, a);
            }
        }
    }

    /// Draws `s` with its line's top left at `(x, y)`; the pen's x after.
    fn text(&mut self, face: &Face, x: i32, y: i32, rgb: [u8; 3], s: &str) -> i32 {
        if self.shadow > 0 {
            let d = self.shadow;
            face.draw(x + d, y + d, SHADOW_ALPHA, s, |px, py, a| self.over(px, py, [0, 0, 0], a));
        }
        face.draw(x, y, 255, s, |px, py, a| self.over(px, py, rgb, a))
    }

    /// Draws `s` ending at `right`; where it starts.
    fn text_right(&mut self, face: &Face, right: i32, y: i32, rgb: [u8; 3], s: &str) -> i32 {
        let x = right - face.width(s) as i32;
        self.text(face, x, y, rgb, s);
        x
    }

    /// The whole picture as a rounded box of glass: a translucent fill,
    /// a border with a glow outside it, transparent corners. `scale` is
    /// the pixels per logical pixel.
    fn glass(&mut self, scale: f32) {
        let (w, h) = (self.w as f32, self.h as f32);
        let (r, bw, glow) = (RADIUS * scale, BORDER * scale, GLOW * scale);
        let (hx, hy) = (w / 2.0, h / 2.0);
        let alpha = (alpha_percent() as f32 * 2.55).round().min(255.0);
        for y in 0..self.h {
            for x in 0..self.w {
                // Signed distance from the rounded edge: negative inside.
                let (px, py) = (x as f32 + 0.5 - hx, y as f32 + 0.5 - hy);
                let (qx, qy) = ((px.abs() - (hx - glow - r)).max(0.0), (py.abs() - (hy - glow - r)).max(0.0));
                let d = (qx * qx + qy * qy).sqrt() + (px.abs() - (hx - glow - r)).max(py.abs() - (hy - glow - r)).min(0.0) - r;
                let inside = (0.5 - d).clamp(0.0, 1.0);
                if inside > 0.0 {
                    // A slight tint from the top down, like light on glass.
                    let t = y as f32 / h;
                    let fill = [GLASS[0] + (18.0 * (1.0 - t)) as u8, GLASS[1] + (12.0 * (1.0 - t)) as u8, GLASS[2] + (26.0 * (1.0 - t)) as u8];
                    self.over(x as i32, y as i32, fill, (alpha * inside) as u8);
                }
                let band = (0.5 - ((d + bw * 0.5).abs() - bw * 0.5)).clamp(0.0, 1.0);
                if band > 0.0 {
                    self.over(x as i32, y as i32, LILAC, (230.0 * band) as u8);
                }
                if d > 0.0 && d < glow {
                    let g = 1.0 - d / glow;
                    self.over(x as i32, y as i32, LILAC, (70.0 * g * g) as u8);
                }
            }
        }
    }

    /// The whole picture as an opaque box: a dark gradient with a thin
    /// border, for the copy that cannot blend.
    fn flat(&mut self, scale: f32) {
        for y in 0..self.h {
            let t = y as f32 / self.h.max(1) as f32;
            let rgb: [u8; 3] = std::array::from_fn(|i| (f32::from(FLAT_TOP[i]) + (f32::from(FLAT_BOTTOM[i]) - f32::from(FLAT_TOP[i])) * t).round() as u8);
            self.px[y * self.w..(y + 1) * self.w].fill([rgb[0], rgb[1], rgb[2], 255]);
        }
        let bw = (BORDER * scale).round().max(1.0) as i32;
        let (w, h) = (self.w as i32, self.h as i32);
        self.rect(0, 0, w, bw, LILAC, 230);
        self.rect(0, h - bw, w, bw, LILAC, 230);
        self.rect(0, 0, bw, h, LILAC, 230);
        self.rect(w - bw, 0, bw, h, LILAC, 230);
    }

    /// The picture over `backdrop` (a colour per pixel), as a plain RGB
    /// canvas for the copy.
    pub(super) fn flatten(&self, backdrop: impl Fn(usize, usize) -> [u8; 3]) -> super::Canvas {
        let mut c = super::Canvas::new(self.w as u32, self.h as u32, [0, 0, 0]);
        for y in 0..self.h {
            for x in 0..self.w {
                let s = self.px[y * self.w + x];
                let b = backdrop(x, y);
                let inv = 255 - u32::from(s[3]);
                c.rgb[y * self.w + x] = std::array::from_fn(|i| (u32::from(s[i]) + (u32::from(b[i]) * inv + 127) / 255).min(255) as u8);
            }
        }
        c
    }

    /// The picture's rows as RGBA bytes, each row `pitch` bytes.
    pub(super) fn rows(&self, pitch: usize) -> Vec<u8> {
        let mut out = vec![0u8; pitch * self.h];
        for y in 0..self.h {
            let row = &self.px[y * self.w..(y + 1) * self.w];
            let dst = &mut out[y * pitch..y * pitch + self.w * 4];
            for (d, s) in dst.chunks_exact_mut(4).zip(row) {
                d.copy_from_slice(s);
            }
        }
        out
    }
}

/// The faces of one painting, at the scale.
struct Fonts {
    big: std::sync::Arc<Face>,
    api: std::sync::Arc<Face>,
    label: std::sync::Arc<Face>,
    value: std::sync::Arc<Face>,
    unit: std::sync::Arc<Face>,
    small: std::sync::Arc<Face>,
    small_value: std::sync::Arc<Face>,
    tiny: std::sync::Arc<Face>,
}

impl Fonts {
    fn at(z: Zoom) -> Option<Fonts> {
        Some(Fonts {
            big: text::face(z.font(44), true)?,
            api: text::face(z.font(30), true)?,
            label: text::face(z.font(26), true)?,
            value: text::face(z.font(26), false)?,
            unit: text::face(z.font(17), false)?,
            small: text::face(z.font(20), false)?,
            small_value: text::face(z.font(22), false)?,
            tiny: text::face(z.font(18), false)?,
        })
    }
}

/// A number ending at `right` with its unit after it, both on the value's
/// baseline; the unit's end.
fn value(c: &mut Rgba, f: &Fonts, right: i32, y: i32, number: &str, unit: &str, z: Zoom) -> i32 {
    c.text_right(&f.value, right, y, WHITE, number);
    if unit.is_empty() {
        return right;
    }
    let uy = y + (f.value.ascent as i32 - f.unit.ascent as i32);
    c.text(&f.unit, right + z.px(5), uy, UNIT, unit)
}

/// A smaller number ending at `right` with its unit after it.
fn small_value(c: &mut Rgba, f: &Fonts, right: i32, y: i32, number: &str, unit: &str, z: Zoom) -> i32 {
    c.text_right(&f.small_value, right, y, WHITE, number);
    if unit.is_empty() {
        return right;
    }
    let uy = y + (f.small_value.ascent as i32 - f.unit.ascent as i32);
    c.text(&f.unit, right + z.px(4), uy, UNIT, unit)
}

/// A horizontal bar `w` wide: a faint track, `fill` (0 to 1) of it in `rgb`.
fn bar(c: &mut Rgba, x: i32, y: i32, w: i32, h: i32, fill: f64, rgb: [u8; 3]) {
    c.rect(x, y, w, h, TRACK, 56);
    let filled = ((fill.clamp(0.0, 1.0) * f64::from(w)).round() as i32).clamp(0, w);
    c.rect(x, y, filled, h, rgb, 255);
}

/// The per-core column's cells: up to twelve, each a thread or, past
/// twelve threads, the mean of a group of them, with the label of its
/// first.
fn core_cells(cores: &[f32]) -> Vec<(String, Option<f32>)> {
    if cores.is_empty() {
        return (0..12).map(|i| (format!("CPU{i}"), None)).collect();
    }
    let group = cores.len().div_ceil(12).max(1);
    cores
        .chunks(group)
        .take(12)
        .enumerate()
        .map(|(i, part)| (format!("CPU{}", i * group), Some(part.iter().sum::<f32>() / part.len() as f32)))
        .collect()
}

/// The empty box at `scale`, as glass or flat: made once per size and
/// look (its rounded edge costs a square root a pixel) and copied.
fn background(scale: u32, glass: bool) -> Rgba {
    static MADE: std::sync::Mutex<Option<((u32, bool), Rgba)>> = std::sync::Mutex::new(None);
    let mut made = MADE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((key, picture)) = made.as_ref()
        && *key == (scale, glass)
    {
        return picture.clone();
    }
    let (w, h) = size(scale);
    let mut c = Rgba::new(w, h);
    if glass {
        c.glass(zoom(scale).0);
    } else {
        c.flat(zoom(scale).0);
    }
    *made = Some(((scale, glass), c.clone()));
    c
}

/// Paints the box at `scale` (pixels per logical pixel), as glass or flat.
/// `None` if the fonts could not be made.
pub(super) fn paint(s: &Snapshot, scale: u32, glass: bool) -> Option<Rgba> {
    let z = zoom(scale);
    let f = Fonts::at(z)?;
    let p = |n: i32| z.px(n);
    let mut c = background(scale, glass);
    c.shadow = if glass { p(SHADOW_OFFSET).max(1) } else { 0 };
    let x0 = p(28);

    // The header: API | fps FPS ms.
    let y = p(18);
    let x = c.text(&f.api, x0, y + (f.big.ascent as i32 - f.api.ascent as i32), PINK, "D3D12");
    c.rect(x + p(16), y + p(4), z.hair(), f.big.ascent as i32 - p(2), LILAC, 160);
    let shown_fps = s.fg_out_fps.unwrap_or(s.fps);
    let x = c.text(&f.big, x + p(34), y, WHITE, &format!("{:.0}", shown_fps.round()));
    let vy = y + (f.big.ascent as i32 - f.value.ascent as i32);
    let x = c.text(&f.value, x + p(10), vy, WHITE, "FPS");
    let x = c.text(&f.value, x + p(28), vy, WHITE, &format!("{:.1}", s.frame_ms));
    c.text(&f.unit, x + p(5), vy + (f.value.ascent as i32 - f.unit.ascent as i32), UNIT, "ms");

    // GPU / MEM / CPU / RAM rows: a temperature, a load or size, a clock.
    let rows = [70, 106, 142, 178].map(p);
    let (col_a, col_b, col_c) = (p(176), p(274), p(400));
    let r = &s.sensors;
    c.text(&f.label, x0, rows[0], CYAN, "GPU");
    if let Some(t) = r.gpu_temp_c {
        value(&mut c, &f, col_a, rows[0], &t.to_string(), "\u{B0}C", z);
    }
    value(&mut c, &f, col_b, rows[0], &r.gpu_load.unwrap_or(s.gpu_pct).to_string(), "%", z);
    if let Some(mhz) = r.gpu_mhz {
        value(&mut c, &f, col_c, rows[0], &mhz.to_string(), "MHz", z);
    }
    c.text(&f.label, x0, rows[1], CYAN, "MEM");
    if let Some((used, _)) = s.vram_local {
        value(&mut c, &f, col_b, rows[1], &(used >> 20).to_string(), "MB", z);
    }
    if let Some(mhz) = r.mem_mhz {
        value(&mut c, &f, col_c, rows[1], &mhz.to_string(), "MHz", z);
    }
    c.text(&f.label, x0, rows[2], CYAN, "CPU");
    value(&mut c, &f, col_b, rows[2], &format!("{:.0}", s.cpu_pct), "%", z);
    if let Some(mhz) = r.cpu_mhz {
        value(&mut c, &f, col_c, rows[2], &mhz.to_string(), "MHz", z);
    }
    c.text(&f.label, x0, rows[3], CYAN, "RAM");
    value(&mut c, &f, col_b, rows[3], &format!("{:.0}", s.proc_ram_gb * 1024.0), "MB", z);

    // The frame-time line (newest on the right, 33 ms at mid-height) and
    // its label.
    let (gx, gy, gw, gh) = (x0, p(214), p(200), p(16));
    c.rect(gx, gy + gh - z.hair(), gw, z.hair(), TRACK, 36);
    let n = s.history_ms.len();
    let mut last: Option<i32> = None;
    for x in 0..gw {
        let Some(&ms) = (n > 0).then(|| &s.history_ms[(x as usize * n / gw.max(1) as usize).min(n - 1)]) else { break };
        let frac = (ms / 66.7).clamp(0.0, 1.0);
        let y = gy + gh - 1 - (frac * (gh - 1) as f32) as i32;
        let (top, bottom) = last.map_or((y, y), |l| (l.min(y), l.max(y)));
        c.rect(gx + x, top, 1, bottom - top + z.hair(), PINK, 255);
        last = Some(y);
    }
    c.text(&f.tiny, gx + gw + p(16), gy - p(3), PINK, &format!("Frametime: {:.1} ms", s.frame_ms));

    // The dividers.
    let line = |c: &mut Rgba, x: i32| c.rect(x, p(20), z.hair(), p(H as i32 - 40), LILAC, 150);
    line(&mut c, p(468));
    line(&mut c, p(740));
    line(&mut c, p(948));

    // A core per row, six rows, then a second column.
    let cells = core_cells(&s.cores_pct);
    for (i, (name, pct)) in cells.iter().enumerate() {
        let cx = p(486) + (i / 6) as i32 * p(124);
        let cy = p(24) + (i % 6) as i32 * p(34);
        c.text(&f.small, cx, cy + (f.small_value.ascent as i32 - f.small.ascent as i32), SOFT, name);
        let shown = pct.map_or_else(|| "--".to_owned(), |p| format!("{p:.0}%"));
        c.text_right(&f.small_value, cx + p(108), cy, WHITE, &shown);
    }

    // The layer's own numbers per frame.
    let (fg_name, fg_number, fg_unit) = match s.fg_out_fps {
        Some(_) => ("REAL", format!("{:.0}", s.fps.round()), "fps"),
        None => ("FG", "OFF".to_owned(), ""),
    };
    let stats: [(&str, String, &str); 6] = [
        ("GPU", format!("{:.1}", s.gpu_ms), "ms"),
        ("PREP", format!("{:.1}", (s.submit_ms - s.back_ms).max(0.0)), "ms"),
        ("BACK", format!("{:.1}", s.back_ms), "ms"),
        ("1% LOW", format!("{:.0}", s.low1_fps.round()), "fps"),
        ("DRAWS", s.draws.to_string(), ""),
        (fg_name, fg_number, fg_unit),
    ];
    for (i, (name, number, unit)) in stats.iter().enumerate() {
        let (sx, sy) = (p(758), p(24) + i as i32 * p(34));
        c.text(&f.small, sx, sy + (f.small_value.ascent as i32 - f.small.ascent as i32), SOFT, name);
        small_value(&mut c, &f, sx + p(120), sy, number, unit, z);
    }

    // VRAM and temperature bars.
    let (bx, bw) = (p(966), p(134));
    c.text(&f.small, bx, p(22), WHITE, "VRAM");
    let capacity = s.vram_dedicated.or(s.vram_local.map(|v| v.1));
    let used = s.vram_local.map(|v| v.0);
    let fill = match (used, capacity) {
        (Some(u), Some(cap)) if cap > 0 => u as f64 / cap as f64,
        _ => 0.0,
    };
    bar(&mut c, bx, p(50), bw, p(8), fill, PINK);
    let gb = |b: Option<u64>| b.map_or_else(|| "?".to_owned(), |b| format!("{:.1}", b as f64 / f64::from(1u32 << 30)));
    c.text(&f.tiny, bx, p(66), WHITE, &format!("{} / {} GB", gb(used), gb(capacity)));
    match r.gpu_temp_c {
        Some(t) => {
            c.text(&f.small, bx, p(120), WHITE, "TEMP");
            bar(&mut c, bx, p(148), bw, p(8), f64::from(t) / 100.0, CYAN);
            c.text_right(&f.tiny, bx + bw, p(164), WHITE, &format!("{t}\u{B0}C"));
        }
        None => {
            c.text(&f.small, bx, p(120), WHITE, "COMMIT");
            let fill = if s.sys_commit_total_gb > 0.0 { s.sys_commit_gb / s.sys_commit_total_gb } else { 0.0 };
            bar(&mut c, bx, p(148), bw, p(8), fill, CYAN);
            c.text_right(&f.tiny, bx + bw, p(164), WHITE, &format!("{:.1} / {:.0} GB", s.sys_commit_gb, s.sys_commit_total_gb));
        }
    }
    Some(c)
}

/// An uncompressed 24-bit BMP of `rgb` (`w` by `h`, top row first).
#[cfg(test)]
pub(super) fn bmp(rgb: &[[u8; 3]], w: usize, h: usize) -> Vec<u8> {
    let stride = (w * 3).next_multiple_of(4);
    let size = 54 + stride * h;
    let mut out = Vec::with_capacity(size);
    out.extend_from_slice(b"BM");
    out.extend_from_slice(&(size as u32).to_le_bytes());
    out.extend_from_slice(&[0; 4]);
    out.extend_from_slice(&54u32.to_le_bytes());
    out.extend_from_slice(&40u32.to_le_bytes());
    out.extend_from_slice(&(w as i32).to_le_bytes());
    out.extend_from_slice(&(h as i32).to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&24u16.to_le_bytes());
    out.extend_from_slice(&[0; 24]);
    for y in (0..h).rev() {
        for x in 0..w {
            let [r, g, b] = rgb[y * w + x];
            out.extend_from_slice(&[b, g, r]);
        }
        out.resize(out.len() + stride - w * 3, 0);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A sunset like the game's sky, to see the glass against.
    fn backdrop(w: usize, h: usize) -> impl Fn(usize, usize) -> [u8; 3] {
        move |x, y| {
            let t = y as f32 / h.max(1) as f32;
            let u = x as f32 / w.max(1) as f32;
            [
                (120.0 + 110.0 * t + 20.0 * u) as u8,
                (140.0 + 20.0 * t - 30.0 * u) as u8,
                (210.0 - 60.0 * t) as u8,
            ]
        }
    }

    /// The box is its size at both scales; glass leaves the corners clear
    /// and its middle at `VICTORY_PANEL_ALPHA`; the flat look is opaque;
    /// both carry the pink of the look; the layout zooms by
    /// `VICTORY_PANEL_SCALE`.
    #[test]
    fn the_vice_box_is_painted_at_both_scales() {
        let snap = super::super::tests::test_snapshot();
        for k in [1u32, 2] {
            let Some(glass) = paint(&snap, k, true) else {
                eprintln!("skipping: no fonts here");
                return;
            };
            let (w, h) = size(k);
            assert_eq!((glass.w, glass.h), (w as usize, h as usize));
            assert_eq!(glass.px[0][3], 0, "the corner is clear");
            // A spot of bare glass: left of the first divider, under the
            // RAM row and above the frame-time label.
            let z = zoom(k);
            let mid = glass.px[z.px(200) as usize * glass.w + z.px(455) as usize];
            let want = (alpha_percent() as f32 * 2.55).round() as i32;
            assert!((i32::from(mid[3]) - want).abs() <= 2, "bare glass: {mid:?}, wanted alpha {want}");
            assert!(glass.px.iter().any(|p| p[3] == 255 && p[0] > 200 && p[2] > 180 && p[1] < 140), "pink text");
            let flat = paint(&snap, k, false).unwrap();
            assert!(flat.px.iter().all(|p| p[3] == 255));
            let canvas = flat.flatten(|_, _| [0, 0, 0]);
            assert_eq!(canvas.rgb.len(), glass.px.len());
            assert_eq!(glass.rows(w as usize * 4 + 64).len(), (w as usize * 4 + 64) * h as usize);
        }
        assert!(size(1).0 * 100 / W >= 40 && size(2).0 == zoom(2).px(W as i32) as u32);
        assert_eq!(Zoom(0.65).px(100), 65);
        assert_eq!(Zoom(0.65).hair(), 1);
        assert_eq!(Zoom(0.65).font(6), 6);
        assert_eq!(core_cells(&[]).len(), 12);
        assert_eq!(core_cells(&[1.0; 12]).len(), 12);
        let grouped = core_cells(&[10.0; 24]);
        assert_eq!(grouped.len(), 12);
        assert_eq!(grouped[1].0, "CPU2");
    }

    /// `VICTORY_PANEL_CHECK_DIR=<folder>`: writes the box as BMP files
    /// there, to look at (`VICTORY_PANEL_SCALE` and `VICTORY_PANEL_ALPHA`
    /// apply, as in the game).
    #[test]
    fn preview_files() {
        let Ok(dir) = std::env::var("VICTORY_PANEL_CHECK_DIR") else { return };
        let snap = super::super::tests::test_snapshot();
        for (name, k, glass) in [("vice2-glass-1x", 1u32, true), ("vice2-flat-1x", 1, false), ("vice2-glass-2x", 2, true)] {
            let Some(pic) = paint(&snap, k, glass) else { return };
            // The cost of a paint once the fonts and the box are made.
            let began = std::time::Instant::now();
            let again = paint(&snap, k, glass).unwrap();
            let painted = began.elapsed();
            let flattened = std::time::Instant::now();
            let _ = again.flatten(|_, _| [0, 0, 0]);
            eprintln!("{name}: paint {painted:?}, flatten {:?}", flattened.elapsed());
            let canvas = pic.flatten(backdrop(pic.w, pic.h));
            let file = std::path::Path::new(&dir).join(format!("{name}.bmp"));
            std::fs::write(&file, bmp(&canvas.rgb, canvas.w, canvas.h)).unwrap();
            eprintln!("wrote {}", file.display());
        }
    }
}
