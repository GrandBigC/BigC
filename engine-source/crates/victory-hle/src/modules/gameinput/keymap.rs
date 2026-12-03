//! The player's own keyboard and mouse bindings for the stand-in pad
//! (`VICTORY_KEYMAP=<file>`), over the built-in table. Read once, at the
//! first poll. A line is `KEY=TARGET`; `#` or `;` starts a comment. A key
//! named in the file loses all its built-in bindings and gets the file's
//! (one a line; `KEY=NONE` leaves it unbound); keys the file does not name
//! keep theirs. A line that is not understood is logged once and skipped.
//!
//! Keys: letters, digits, `F1`..`F12`, `NUMPAD0`..`NUMPAD9`, `SPACE`,
//! `ENTER`, `ESC`, `TAB`, `BACKSPACE`, `LSHIFT`, `RSHIFT`, `LCTRL`, `RCTRL`,
//! `LALT`, `RALT`, `CAPSLOCK`, `UP`, `DOWN`, `LEFT`, `RIGHT`, `INSERT`,
//! `DELETE`, `HOME`, `END`, `PAGEUP`, `PAGEDOWN`, `GRAVE`, `MINUS`,
//! `EQUALS`, `LBRACKET`, `RBRACKET`, `BACKSLASH`, `SEMICOLON`,
//! `APOSTROPHE`, `COMMA`, `PERIOD`, `SLASH`, `MOUSE1`..`MOUSE5` (left,
//! right, middle, back, forward), or `VK_<hex>` for any virtual key.
//! Targets: `MENU` (`START`), `VIEW` (`BACK`), `A`, `B`, `X`, `Y`, `UP`,
//! `DOWN`, `LEFT`, `RIGHT` (the D-pad, `DPAD_` allowed in front), `LB`,
//! `RB`, `L3`, `R3`, `LT`, `RT`, `LSTICK_UP` / `_DOWN` / `_LEFT` / `_RIGHT`,
//! `RSTICK_UP` / `_DOWN` / `_LEFT` / `_RIGHT`, `NONE`.
//!
//! What the layer does with a key besides stays: Esc and P free the mouse,
//! F2 and `~` toggle mouse look, F3 the panel, the key bound to Y flips
//! the vehicle keys, the wheel is not a key.

use std::sync::LazyLock;

use super::{
    A, B, DOWN, FALLBACK_BUTTONS, LEFT, LEFT_SHOULDER, LEFT_STICK, MENU, PC_BUTTONS, PadState, RIGHT, RIGHT_SHOULDER,
    RIGHT_STICK, UP, VIEW, X, Y,
};

/// The mouse buttons as virtual keys: left, right, middle, back, forward.
pub(super) const MOUSE_KEYS: [u8; 5] = [0x01, 0x02, 0x04, 0x05, 0x06];

/// What a key does on the pad.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(super) enum Target {
    Button(u32),
    /// The left (`false`) or right (`true`) trigger, fully pulled.
    Trigger(bool),
    /// An axis (0 left X, 1 left Y, 2 right X, 3 right Y) pushed that way.
    Axis(u8, f32),
}

/// The bindings: a key may have several, a target several keys.
#[derive(Clone, Debug, PartialEq)]
pub(super) struct Keymap {
    binds: Vec<(u8, Target)>,
}

/// The sticks' keys of both built-in tables: W/A/S/D left, I/J/K/L right.
const STICK_KEYS: [(u8, Target); 8] = [
    (b'W', Target::Axis(1, 1.0)),
    (b'S', Target::Axis(1, -1.0)),
    (b'D', Target::Axis(0, 1.0)),
    (b'A', Target::Axis(0, -1.0)),
    (b'I', Target::Axis(3, 1.0)),
    (b'K', Target::Axis(3, -1.0)),
    (b'L', Target::Axis(2, 1.0)),
    (b'J', Target::Axis(2, -1.0)),
];

impl Keymap {
    /// The built-in bindings: the PC table with the mouse buttons (left RT,
    /// right LT, middle R3), or the plain one with Z and C as triggers.
    pub(super) fn defaults(pc_mode: bool) -> Keymap {
        let table: &[(u8, u32)] = if pc_mode { &PC_BUTTONS } else { &FALLBACK_BUTTONS };
        let mut binds: Vec<(u8, Target)> = table.iter().map(|&(vk, bit)| (vk, Target::Button(bit))).collect();
        binds.extend(STICK_KEYS);
        if pc_mode {
            binds.push((MOUSE_KEYS[0], Target::Trigger(true)));
            binds.push((MOUSE_KEYS[1], Target::Trigger(false)));
            binds.push((MOUSE_KEYS[2], Target::Button(RIGHT_STICK)));
        } else {
            binds.push((b'Z', Target::Trigger(false)));
            binds.push((b'C', Target::Trigger(true)));
        }
        Keymap { binds }
    }

    /// `text` over `base`. Returns the map and the lines not understood
    /// (numbered from 1, with why).
    pub(super) fn parse(text: &str, base: Keymap) -> (Keymap, Vec<String>) {
        let mut map = base;
        let mut bad = Vec::new();
        let mut named: Vec<u8> = Vec::new();
        for (n, raw) in text.lines().enumerate() {
            let line = raw.split(['#', ';']).next().unwrap_or_default().trim();
            if line.is_empty() {
                continue;
            }
            let Some((key, target)) = line.split_once('=') else {
                bad.push(format!("line {}: no '=' in {raw:?}", n + 1));
                continue;
            };
            let Some(vk) = key_code(key.trim()) else {
                bad.push(format!("line {}: unknown key {:?}", n + 1, key.trim()));
                continue;
            };
            let target = target.trim().to_ascii_uppercase();
            let target = match target.as_str() {
                "NONE" => None,
                t => match target_of(t) {
                    Some(t) => Some(t),
                    None => {
                        bad.push(format!("line {}: unknown target {target:?}", n + 1));
                        continue;
                    }
                },
            };
            if !named.contains(&vk) {
                named.push(vk);
                map.binds.retain(|(k, _)| *k != vk);
            }
            if let Some(target) = target {
                map.binds.push((vk, target));
            }
        }
        (map, bad)
    }

    /// The pad for the keys `down` says are held: buttons together,
    /// triggers pulled, an axis the sum of its keys (W and S cancel out).
    pub(super) fn pad(&self, down: impl Fn(u8) -> bool) -> PadState {
        let mut pad = PadState::default();
        let mut axes = [0.0f32; 4];
        for &(_, target) in self.binds.iter().filter(|(vk, _)| down(*vk)) {
            match target {
                Target::Button(bit) => pad.buttons |= bit,
                Target::Trigger(false) => pad.left_trigger = 1.0,
                Target::Trigger(true) => pad.right_trigger = 1.0,
                Target::Axis(axis, way) => axes[usize::from(axis)] += way,
            }
        }
        [pad.left_x, pad.left_y, pad.right_x, pad.right_y] = axes.map(|v| v.clamp(-1.0, 1.0));
        pad
    }

    /// Whether a key bound to `button` is down.
    pub(super) fn any_down(&self, button: u32, down: impl Fn(u8) -> bool) -> bool {
        self.binds.iter().any(|&(vk, t)| t == Target::Button(button) && down(vk))
    }

    pub(super) fn count(&self) -> usize {
        self.binds.len()
    }
}

/// Names of keys that are not a single character.
const KEY_NAMES: [(&str, u8); 37] = [
    ("SPACE", 0x20),
    ("ENTER", 0x0D),
    ("RETURN", 0x0D),
    ("ESC", 0x1B),
    ("ESCAPE", 0x1B),
    ("TAB", 0x09),
    ("BACKSPACE", 0x08),
    ("LSHIFT", 0xA0),
    ("RSHIFT", 0xA1),
    ("LCTRL", 0xA2),
    ("RCTRL", 0xA3),
    ("LALT", 0xA4),
    ("RALT", 0xA5),
    ("CAPSLOCK", 0x14),
    ("UP", 0x26),
    ("DOWN", 0x28),
    ("LEFT", 0x25),
    ("RIGHT", 0x27),
    ("INSERT", 0x2D),
    ("DELETE", 0x2E),
    ("HOME", 0x24),
    ("END", 0x23),
    ("PAGEUP", 0x21),
    ("PAGEDOWN", 0x22),
    ("GRAVE", 0xC0),
    ("MINUS", 0xBD),
    ("EQUALS", 0xBB),
    ("LBRACKET", 0xDB),
    ("RBRACKET", 0xDD),
    ("BACKSLASH", 0xDC),
    ("SEMICOLON", 0xBA),
    ("APOSTROPHE", 0xDE),
    ("COMMA", 0xBC),
    ("PERIOD", 0xBE),
    ("SLASH", 0xBF),
    ("MOUSE4", 0x05),
    ("MOUSE5", 0x06),
];

/// The virtual key a name stands for.
fn key_code(name: &str) -> Option<u8> {
    let name = name.to_ascii_uppercase();
    let bytes = name.as_bytes();
    if bytes.len() == 1 && bytes[0].is_ascii_alphanumeric() {
        return Some(bytes[0]);
    }
    if let Some(n) = name.strip_prefix('F').and_then(|n| n.parse::<u8>().ok()) {
        return (1..=12).contains(&n).then(|| 0x6F + n);
    }
    if let Some(n) = name.strip_prefix("NUMPAD").and_then(|n| n.parse::<u8>().ok()) {
        return (n <= 9).then(|| 0x60 + n);
    }
    if let Some(n) = name.strip_prefix("MOUSE").and_then(|n| n.parse::<usize>().ok()) {
        return (1..=MOUSE_KEYS.len()).contains(&n).then(|| MOUSE_KEYS[n - 1]);
    }
    if let Some(hex) = name.strip_prefix("VK_") {
        return u8::from_str_radix(hex.trim_start_matches("0X"), 16).ok().filter(|vk| *vk != 0);
    }
    KEY_NAMES.iter().find(|(n, _)| *n == name).map(|&(_, vk)| vk)
}

/// What an upper-case target name stands for.
fn target_of(name: &str) -> Option<Target> {
    Some(match name.strip_prefix("DPAD_").unwrap_or(name) {
        "MENU" | "START" => Target::Button(MENU),
        "VIEW" | "BACK" | "SELECT" => Target::Button(VIEW),
        "A" => Target::Button(A),
        "B" => Target::Button(B),
        "X" => Target::Button(X),
        "Y" => Target::Button(Y),
        "UP" => Target::Button(UP),
        "DOWN" => Target::Button(DOWN),
        "LEFT" => Target::Button(LEFT),
        "RIGHT" => Target::Button(RIGHT),
        "LB" => Target::Button(LEFT_SHOULDER),
        "RB" => Target::Button(RIGHT_SHOULDER),
        "L3" => Target::Button(LEFT_STICK),
        "R3" => Target::Button(RIGHT_STICK),
        "LT" => Target::Trigger(false),
        "RT" => Target::Trigger(true),
        "LSTICK_UP" => Target::Axis(1, 1.0),
        "LSTICK_DOWN" => Target::Axis(1, -1.0),
        "LSTICK_LEFT" => Target::Axis(0, -1.0),
        "LSTICK_RIGHT" => Target::Axis(0, 1.0),
        "RSTICK_UP" => Target::Axis(3, 1.0),
        "RSTICK_DOWN" => Target::Axis(3, -1.0),
        "RSTICK_LEFT" => Target::Axis(2, -1.0),
        "RSTICK_RIGHT" => Target::Axis(2, 1.0),
        _ => return None,
    })
}

/// The player's bindings (`VICTORY_KEYMAP=<file>`), `None` unset or
/// unreadable (then the built-in table stays, and the log says so).
pub(super) fn keymap() -> Option<&'static Keymap> {
    static MAP: LazyLock<Option<Keymap>> = LazyLock::new(|| {
        let path = std::env::var_os("VICTORY_KEYMAP")?;
        let path = std::path::PathBuf::from(path);
        let text = match std::fs::read_to_string(&path) {
            Ok(text) => text,
            Err(error) => {
                tracing::warn!(path = %path.display(), %error, "VICTORY_KEYMAP: not read; the built-in bindings stay");
                return None;
            }
        };
        let (map, bad) = Keymap::parse(&text, Keymap::defaults(super::pc_kbm()));
        for line in &bad {
            tracing::warn!(path = %path.display(), "VICTORY_KEYMAP: {line}: skipped");
        }
        tracing::info!(path = %path.display(), bindings = map.count(), skipped = bad.len(), "keyboard and mouse bindings (VICTORY_KEYMAP)");
        Some(map)
    });
    MAP.as_ref()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn held(keys: &[u8]) -> impl Fn(u8) -> bool + '_ {
        move |vk| keys.contains(&vk)
    }

    #[test]
    fn the_defaults_are_the_built_in_tables() {
        let pc = Keymap::defaults(true);
        let pad = pc.pad(held(&[b'W', b'D', 0xA0, 0x20, b'F', 0x01, 0x02, 0x04]));
        assert_eq!(pad.buttons, A | X | Y | RIGHT_STICK);
        assert_eq!((pad.left_x, pad.left_y, pad.left_trigger, pad.right_trigger), (1.0, 1.0, 1.0, 1.0));
        // W and S together cancel out, as the old table's difference did.
        assert_eq!(pc.pad(held(&[b'W', b'S'])).left_y, 0.0);
        assert!(pc.any_down(Y, held(&[b'F'])));
        assert!(!pc.any_down(Y, held(&[b'E'])));
        let plain = Keymap::defaults(false);
        let pad = plain.pad(held(&[b'Z', b'C', 0x0D, b'L']));
        assert_eq!((pad.buttons, pad.left_trigger, pad.right_trigger, pad.right_x), (A, 1.0, 1.0, 1.0));
        assert_eq!(plain.pad(held(&[0x01])), PadState::default());
    }

    #[test]
    fn a_file_rebinds_named_keys_only() {
        let text = "# comment\r\nspace = A   ; jump is sprint now\r\nSPACE=X\r\nf=none\r\nmouse1=LB\r\nnumpad2=lstick_down\r\nvk_0x4B=rt\r\n\r\nwhat\r\nnokey=A\r\nQ=nothing\r\n";
        let (map, bad) = Keymap::parse(text, Keymap::defaults(true));
        assert_eq!(bad.len(), 3, "{bad:?}");
        assert!(bad[0].starts_with("line 9: no '='"));
        assert!(bad[1].starts_with("line 10: unknown key"));
        assert!(bad[2].starts_with("line 11: unknown target"));
        // Space: the file's two targets. F: nothing. Mouse 1: LB, not RT.
        let pad = map.pad(held(&[0x20, b'F', 0x01]));
        assert_eq!((pad.buttons, pad.right_trigger), (A | X | LEFT_SHOULDER, 0.0));
        assert_eq!(map.pad(held(&[0x62])).left_y, -1.0);
        assert_eq!(map.pad(held(&[b'K'])).right_trigger, 1.0);
        assert_eq!(map.pad(held(&[b'K'])).right_y, 0.0);
        // Keys the file does not name keep the built-in bindings.
        assert_eq!(map.pad(held(&[b'W', b'E'])).buttons, RIGHT);
        assert_eq!(map.pad(held(&[b'W'])).left_y, 1.0);
        assert_eq!((key_code("F12"), key_code("F13"), key_code("lctrl")), (Some(0x7B), None, Some(0xA2)));
        assert_eq!((key_code("mouse5"), key_code("mouse6"), key_code("VK_00")), (Some(0x06), None, None));
        assert_eq!(target_of("DPAD_UP"), Some(Target::Button(UP)));
    }
}
