//! Native keyboard (`VICTORY_NATIVE_KEYS=1`; off by default): each key
//! stands for the title's own actions (`INPUT_SPRINT`, `INPUT_AIM`, ...), as
//! a PC game binds them, instead of a fixed button of the stand-in pad.
//!
//! The title's input devices each broadcast their events (`{source = code
//! << 8 | device, kind 7 pressed / 11 released / 3 axis, 0, value}`) to the
//! subscribers on a list at device `+0x08`: nodes `{object, handler, next}`,
//! null-terminated. The title subscribes one handler (an event buffer, code
//! at `+0x41c94d0`) to the first pad and none to the keyboard (registry slot
//! 0), so the keyboard's events, which it makes in full from `gameinput`'s
//! keyboard readings, go nowhere.
//!
//! We subscribe [`relay`] to the keyboard. A key's event is looked up in the
//! key table ([`DEFAULT_KEYS`], or `VICTORY_NATIVE_KEYS_FILE=<file>`, read
//! once at start): of the key's actions, the first the title has on right
//! now (action `+0x158` bit 2) that a pad input drives is taken, and that
//! pad input (a button, a trigger or an axis, from the action's own binding
//! records) is pressed in the title's buffer as the first pad's event. So a
//! key does in each place what the controller does there for that action:
//! Shift is whatever sprint is on the pad, W is the stick up on foot and the
//! gas in a car. The raw key event goes on to the buffer as well.
//!
//! The actions live in the input system (count at `+0xab77bd4`, array of
//! `0x160`-byte actions at `+0xab77bd8`; id at `+0x128` = `joaat` of the
//! `INPUT_*` name). A thread looks every 50 ms whether the title is in a
//! menu (`INPUT_MOVE_UP_ONLY` off) or a vehicle (`INPUT_VEH_ACCELERATE` on):
//! entering a menu lets go of every held key's input, getting in or out of
//! a vehicle moves held keys to their new actions (W held: from the stick to
//! the gas).
//!
//! `gameinput` feeds the mouse buttons as keys F13..F17 and the wheel as
//! F18/F19 (`LeftClick` ... `WheelDown` in the table) and takes keys off the
//! stand-in pad while this is on. The mouse look stays where it is
//! (`crate::mousehook` or the stick).
//!
//! Only with the retail build: the buffer handler's bytes are checked before
//! anything starts, and the pad's subscriber must be that handler and the
//! keyboard's list empty (else: logged, left alone). The in-run A/B
//! (`VICTORY_AB`) can turn the effect off and on; the subscription stays.
//!
//! (Ported from the xmem fork's `keyboard_events`, written again here. Not
//! ported: its `VICTORY_KEY_BINDS` (keyboard records written into the
//! title's own binding arrays), its steering ramp and walk keys, live
//! reload of the key file.)

use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{LazyLock, Mutex, MutexGuard, OnceLock};
use std::time::Duration;

use crate::modules::gameinput;

/// Registry slots 0 (keyboard) and 1 (first pad), RVAs.
const KEYBOARD_SLOT: usize = 0x09ab_14c8;
const PAD_SLOT: usize = 0x09ab_14d0;
/// The title's event buffer handler, expected on the pad's list.
const BUFFER_HANDLER: usize = 0x041c_94d0;
/// Its first bytes in the retail build (`push rsi; push rdi; push rbx;
/// sub rsp, 0x20; lea rsi, [rcx+8]`: it locks the buffer first).
const BUFFER_HANDLER_BYTES: [u8; 11] = [0x56, 0x57, 0x53, 0x48, 0x83, 0xEC, 0x20, 0x48, 0x8D, 0x71, 0x08];
/// The buffer's event count (`u16`) in its object, for the log.
const BUFFER_COUNT: usize = 0x26b8;
/// The input system's actions: count and array, RVAs.
const ACTION_COUNT: usize = 0x0ab7_7bd4;
const ACTION_ARRAY: usize = 0x0ab7_7bd8;
const ACTION_SIZE: usize = 0x160;
/// The chord binding entry's vtable (all its pad inputs held together, e.g.
/// `INPUT_SPECIAL_ABILITY` = L3 + R3), RVA.
const CHORD_ENTRY_VTABLE: usize = 0x065b_4e00;
/// The highest RVA read: the image must reach past it.
const HIGHEST_RVA: usize = ACTION_ARRAY + 8;
/// The first pad's index in the device registry: the low byte of its events' source.
const PAD_INDEX: u32 = 1;

/// Event kinds.
const PRESSED: u32 = 7;
const RELEASED: u32 = 11;
const AXIS: u32 = 3;

/// On in play, off in the pause menu and the like (seen by the fork: 0x0a in
/// play, 0x08 in a menu).
const PLAY_ACTION: u32 = joaat("INPUT_MOVE_UP_ONLY");
/// On only in a vehicle.
const VEHICLE_ACTION: u32 = joaat("INPUT_VEH_ACCELERATE");

/// The built-in key table (`nativekeys-default.txt`): a common PC keyboard layout.
pub const DEFAULT_KEYS: &str = include_str!("nativekeys-default.txt");

type Handler = unsafe extern "system" fn(*mut c_void, *const Event);

#[repr(C)]
#[derive(Clone, Copy)]
struct Event {
    source: u32,
    kind: u32,
    extra: u32,
    value: f32,
}

/// What [`relay`] is given as its object: the title's buffer and handler.
#[repr(C)]
struct Relay {
    object: *mut c_void,
    handler: Handler,
}

/// A key, the actions it stands for in play, and those it stands for in
/// menus, each in order of preference.
type KeyEntry = (u32, Vec<u32>, Vec<u32>);

/// One held key and the pad input it holds.
#[derive(Clone, Copy, Debug, PartialEq)]
struct HeldKey {
    key: u32,
    source: u32,
    axis: bool,
    value: f32,
}

/// The image's base once started (0: not).
static BASE: AtomicUsize = AtomicUsize::new(0);
/// The relay is on the keyboard's list.
static SUBSCRIBED: AtomicBool = AtomicBool::new(false);
/// The switch is on now (set by `gameinput` each poll).
static ON: AtomicBool = AtomicBool::new(false);
/// The key table, from start on.
static KEYS: OnceLock<Vec<KeyEntry>> = OnceLock::new();
/// The title's buffer and handler, once subscribed.
static TARGET: Mutex<Option<(usize, Handler)>> = Mutex::new(None);
/// Keys down now and what each holds.
static HELD: Mutex<Vec<HeldKey>> = Mutex::new(Vec::new());
static SEEN: AtomicU64 = AtomicU64::new(0);
static TAKEN: AtomicU64 = AtomicU64::new(0);

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

/// `VICTORY_NATIVE_KEYS=1` was asked for (read once).
pub fn asked() -> bool {
    static ON: LazyLock<bool> = LazyLock::new(|| {
        std::env::var("VICTORY_NATIVE_KEYS").is_ok_and(|v| matches!(v.trim(), "1" | "true" | "yes" | "on"))
    });
    *ON
}

/// Keys go to the title's actions now: on, and the relay is in.
pub fn live() -> bool {
    ON.load(Ordering::Relaxed) && SUBSCRIBED.load(Ordering::Acquire)
}

/// The switch as `gameinput` reads it, each poll. Turned off: every held
/// key's input is let go.
pub fn set_on(on: bool) {
    if ON.swap(on, Ordering::Relaxed) != on && SUBSCRIBED.load(Ordering::Acquire) {
        tracing::info!(on, "native keys switched");
        if !on {
            release_all_held();
        }
    }
}

/// The title's name hash (Jenkins one-at-a-time, lower case): the actions' ids.
pub const fn joaat(name: &str) -> u32 {
    let bytes = name.as_bytes();
    let mut h: u32 = 0;
    let mut i = 0;
    while i < bytes.len() {
        h = h.wrapping_add(bytes[i].to_ascii_lowercase() as u32);
        h = h.wrapping_add(h << 10);
        h ^= h >> 6;
        i += 1;
    }
    h = h.wrapping_add(h << 3);
    h ^= h >> 11;
    h.wrapping_add(h << 15)
}

/// A key name of the table as the virtual key the title's keyboard gets.
/// The mouse buttons come as F13..F17 and the wheel as F18/F19 (`gameinput`).
fn key_code(name: &str) -> Option<u32> {
    let named = match name.trim().to_ascii_lowercase().as_str() {
        "space" => 0x20,
        "shift" => 0xA0,
        "rightshift" => 0xA1,
        "ctrl" => 0xA2,
        "rightctrl" => 0xA3,
        "alt" => 0xA4,
        "rightalt" => 0xA5,
        "tab" => 0x09,
        "esc" => 0x1B,
        "enter" => 0x0D,
        "backspace" => 0x08,
        "capslock" => 0x14,
        "insert" => 0x2D,
        "delete" => 0x2E,
        "home" => 0x24,
        "end" => 0x23,
        "pageup" => 0x21,
        "pagedown" => 0x22,
        "arrowup" => 0x26,
        "arrowdown" => 0x28,
        "arrowleft" => 0x25,
        "arrowright" => 0x27,
        "comma" => 0xBC,
        "period" => 0xBE,
        "minus" => 0xBD,
        "equals" => 0xBB,
        "leftbracket" => 0xDB,
        "rightbracket" => 0xDD,
        "semicolon" => 0xBA,
        "quote" => 0xDE,
        "slash" => 0xBF,
        "backslash" => 0xDC,
        "backquote" => 0xC0,
        "leftclick" => 0x7C,
        "rightclick" => 0x7D,
        "middleclick" => 0x7E,
        "mouse4" => 0x7F,
        "mouse5" => 0x80,
        "wheelup" => 0x81,
        "wheeldown" => 0x82,
        _ => 0,
    };
    if named != 0 {
        return Some(named);
    }
    let up = name.trim().to_ascii_uppercase();
    if up.len() == 1 && up.as_bytes()[0].is_ascii_alphanumeric() {
        return Some(u32::from(up.as_bytes()[0]));
    }
    if let Some(f) = up.strip_prefix('F').and_then(|d| d.parse::<u32>().ok()).filter(|f| (1..=12).contains(f)) {
        return Some(0x6F + f);
    }
    if let Some(d) = up.strip_prefix("NUMPAD").and_then(|d| d.parse::<u32>().ok()).filter(|d| *d <= 9) {
        return Some(0x60 + d);
    }
    None
}

/// The key table: lines `KEY = INPUT_ACTION, ... | INPUT_MENU_ACTION, ...`
/// (`#` starts a comment); the actions after `|` are for menus only. Lines
/// not understood are left out.
fn parse_keys(text: &str) -> Vec<KeyEntry> {
    let ids = |s: &str| -> Vec<u32> { s.split(',').map(str::trim).filter(|a| !a.is_empty()).map(joaat).collect() };
    text.lines()
        .map(|l| l.split('#').next().unwrap_or(""))
        .filter_map(|l| {
            let (key, actions) = l.split_once('=')?;
            let key = key_code(key)?;
            let (play, menu) = actions.split_once('|').unwrap_or((actions, ""));
            let (play, menu) = (ids(play), ids(menu));
            (!play.is_empty() || !menu.is_empty()).then_some((key, play, menu))
        })
        .collect()
}

/// A pad input that is an axis (sticks and triggers), not a button.
fn is_axis(source: u32) -> bool {
    matches!(source, 0x3009 | 0x300C | 0x3010..=0x3013)
}

/// A trigger (0 to 1), not a stick (-1 to 1).
fn is_trigger(source: u32) -> bool {
    matches!(source, 0x3009 | 0x300C)
}

/// What the held keys put on an axis together (W and S cancel, and W comes
/// back when S is let go).
fn axis_value(held: &[HeldKey], source: u32) -> f32 {
    let sum: f32 = held.iter().filter(|h| h.source == source).map(|h| h.value).sum();
    if is_trigger(source) { sum.clamp(0.0, 1.0) } else { sum.clamp(-1.0, 1.0) }
}

fn button_down(held: &[HeldKey], source: u32) -> bool {
    held.iter().any(|h| h.source == source)
}

/// `key` goes down holding `sources`: an axis is sent its new sum, a button
/// a press if no other key holds it already.
fn apply_press(held: &mut Vec<HeldKey>, key: u32, sources: &[(u32, bool, f32)], mut emit: impl FnMut(u32, u32, f32)) {
    if held.iter().any(|h| h.key == key) || sources.is_empty() {
        return;
    }
    for &(source, axis, value) in sources {
        if axis {
            let before = axis_value(held, source);
            held.push(HeldKey { key, source, axis, value });
            let after = axis_value(held, source);
            if (after - before).abs() > 1e-4 {
                emit(source, AXIS, after);
            }
        } else {
            let was_down = button_down(held, source);
            held.push(HeldKey { key, source, axis, value });
            if !was_down {
                emit(source, PRESSED, 1.0);
            }
        }
    }
}

/// `key` comes up: what it held is let go (an axis to what the other keys
/// still put on it, a button only once no key holds it).
fn apply_release(held: &mut Vec<HeldKey>, key: u32, mut emit: impl FnMut(u32, u32, f32)) {
    // Each input the key holds: (source, axis, value before, was down).
    let mut touched: Vec<(u32, bool, f32, bool)> = Vec::new();
    for h in held.iter().filter(|h| h.key == key) {
        if !touched.iter().any(|t| t.0 == h.source) {
            let before = if h.axis { axis_value(held, h.source) } else { 0.0 };
            let was_down = !h.axis && button_down(held, h.source);
            touched.push((h.source, h.axis, before, was_down));
        }
    }
    if touched.is_empty() {
        return;
    }
    held.retain(|h| h.key != key);
    for (source, axis, before, was_down) in touched {
        if axis {
            let after = axis_value(held, source);
            if (after - before).abs() > 1e-4 {
                emit(source, AXIS, after);
            }
        } else if was_down && !button_down(held, source) {
            emit(source, RELEASED, 0.0);
        }
    }
}

fn read32(at: usize) -> u32 {
    // SAFETY: the callers read the title's image and its input objects only.
    unsafe { std::ptr::read_volatile(at as *const u32) }
}

fn read(at: usize) -> usize {
    // SAFETY: as above.
    unsafe { std::ptr::read_volatile(at as *const usize) }
}

/// The action with id `id`, 0 if none (yet). `cached` is the last one found.
fn find_action(base: usize, id: u32, cached: &mut usize) -> usize {
    let count = read32(base + ACTION_COUNT) as usize;
    let array = read(base + ACTION_ARRAY);
    if count == 0 || array == 0 {
        return 0;
    }
    if *cached == 0 || read32(*cached + 0x128) != id {
        *cached = (0..count).map(|i| array + i * ACTION_SIZE).find(|&a| read32(a + 0x128) == id).unwrap_or(0);
    }
    *cached
}

fn action_active(action: usize) -> bool {
    action != 0 && read32(action + 0x158) & 2 != 0
}

/// The title is in a menu: [`PLAY_ACTION`] exists and is off.
fn in_menu(base: usize) -> bool {
    let mut cached = 0;
    let play = find_action(base, PLAY_ACTION, &mut cached);
    play != 0 && !action_active(play)
}

/// Of `actions`, the first the title has on now that pad inputs drive
/// (`0x3000..=0x3013`): its id and its pad inputs `(source, axis, value)`,
/// one, or all of a chord's.
fn resolve_active_sources(base: usize, actions: &[u32]) -> Option<(u32, Vec<(u32, bool, f32)>)> {
    let count = read32(base + ACTION_COUNT) as usize;
    let array = read(base + ACTION_ARRAY);
    if count == 0 || array == 0 {
        return None;
    }
    for &id in actions {
        let Some(action) = (0..count).map(|i| array + i * ACTION_SIZE).find(|&a| read32(a + 0x128) == id) else {
            continue;
        };
        // On, with a binding entry.
        if read32(action + 0x158) & 2 == 0 || read32(action + 4) == 0 || read(action + 8) == 0 {
            continue;
        }
        let entry = read(read(action + 8));
        let desc = if entry == 0 { 0 } else { read(entry + 0x10) };
        let records = if desc == 0 { 0 } else { read32(desc + 4) as usize };
        if records == 0 {
            continue;
        }
        let chord = read(entry) == base + CHORD_ENTRY_VTABLE;
        let at = read(desc + 8);
        let mut out: Vec<(u32, bool, f32)> = Vec::new();
        // Records of 12 bytes: source, second source, flags (1: the axis's
        // negative half).
        for r in 0..records {
            let rec = at + r * 12;
            let (source, flags) = (read32(rec), read32(rec + 8) & 0xFF);
            if !(0x3000..=0x3013).contains(&source) || out.iter().any(|&(s, _, _)| s == source) {
                continue;
            }
            let axis = is_axis(source);
            let value = if axis && flags == 1 { -1.0 } else { 1.0 };
            out.push((source, axis, value));
            if !chord {
                break;
            }
        }
        if !out.is_empty() {
            return Some((id, out));
        }
    }
    None
}

/// Sends a pad input's event to the title's buffer, as the first pad's.
fn send_pad_event(object: usize, handler: Handler, source: u32, kind: u32, value: f32) {
    let event = Event { source: source << 8 | PAD_INDEX, kind, extra: 0, value };
    // SAFETY: the title's own handler and buffer; the handler takes the
    // buffer's lock (`object + 8`) before it appends.
    unsafe { handler(object as *mut c_void, &event) };
}

/// Lets go of every held key's input (entering a menu, the switch off).
fn release_all_held() {
    let Some((object, handler)) = *lock(&TARGET) else {
        return;
    };
    let mut held = lock(&HELD);
    let keys: Vec<u32> = held.iter().map(|h| h.key).collect();
    for key in keys {
        apply_release(&mut held, key, |source, kind, value| send_pad_event(object, handler, source, kind, value));
    }
}

/// Moves held keys to the actions they stand for now (getting in or out of
/// a vehicle with W held: from the stick to the gas).
fn retranslate_held(base: usize, menu: bool) {
    let Some((object, handler)) = *lock(&TARGET) else {
        return;
    };
    let Some(table) = KEYS.get() else {
        return;
    };
    let mut held = lock(&HELD);
    let mut keys: Vec<u32> = Vec::new();
    for h in held.iter() {
        if !keys.contains(&h.key) {
            keys.push(h.key);
        }
    }
    let send = |source, kind, value| send_pad_event(object, handler, source, kind, value);
    for key in keys {
        let Some((_, play, menu_actions)) = table.iter().find(|(k, _, _)| *k == key) else {
            continue;
        };
        let actions: Vec<u32> = if menu { menu_actions.iter().chain(play).copied().collect() } else { play.clone() };
        let Some((_, now)) = resolve_active_sources(base, &actions) else {
            continue;
        };
        let was: Vec<(u32, bool, f32)> = held.iter().filter(|h| h.key == key).map(|h| (h.source, h.axis, h.value)).collect();
        let same = was.len() == now.len()
            && was.iter().zip(&now).all(|(a, b)| a.0 == b.0 && a.1 == b.1 && (a.2 - b.2).abs() <= 1e-4);
        if !same {
            apply_release(&mut held, key, send);
            apply_press(&mut held, key, &now, send);
        }
    }
}

/// A key event as the action it stands for (see the module). Runs on the
/// title's thread, inside the keyboard's broadcast.
fn translate(me: &Relay, e: &Event) {
    let key = e.source >> 8;
    let Some((_, play, menu)) = KEYS.get().and_then(|t| t.iter().find(|(k, _, _)| *k == key)) else {
        return;
    };
    let base = BASE.load(Ordering::Relaxed);
    // In play only the play actions; in a menu the menu actions first.
    let in_menu = in_menu(base);
    let actions: Vec<u32> = if in_menu { menu.iter().chain(play).copied().collect() } else { play.clone() };
    let send = |source, kind, value| send_pad_event(me.object as usize, me.handler, source, kind, value);
    let mut held = lock(&HELD);
    match e.kind {
        PRESSED => {
            if held.iter().any(|h| h.key == key) {
                return;
            }
            if let Some((id, sources)) = resolve_active_sources(base, &actions) {
                apply_press(&mut held, key, &sources, send);
                static SAID: AtomicU64 = AtomicU64::new(0);
                if SAID.fetch_add(1, Ordering::Relaxed) < 200 {
                    tracing::info!(
                        key = format_args!("{key:#x}"),
                        action = format_args!("{id:#010x}"),
                        source = format_args!("{:#x}", sources[0].0),
                        value = sources[0].2,
                        chord = sources.len(),
                        in_menu,
                        "native key sent as its active action's pad input"
                    );
                }
            }
        }
        RELEASED => apply_release(&mut held, key, send),
        _ => {}
    }
}

/// The keyboard's subscriber: the key as its action, then the raw event on
/// to the title's buffer.
unsafe extern "system" fn relay(me: *mut c_void, event: *const Event) {
    if !ON.load(Ordering::Relaxed) {
        return;
    }
    // SAFETY: `me` is our leaked `Relay`; `event` the title's, for this call.
    let (me, e) = unsafe { (&*me.cast::<Relay>(), *event) };
    // (A panic must not unwind into the title's frames.)
    let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| translate(me, &e)));
    let count = (me.object as usize + BUFFER_COUNT) as *const u16;
    // SAFETY: the buffer's count, read without its lock, for the log only.
    let before = unsafe { count.read_volatile() };
    // SAFETY: the title's handler with its own object and the event it was given.
    unsafe { (me.handler)(me.object, event) };
    // SAFETY: as above.
    let took = unsafe { count.read_volatile() } != before;
    let taken = if took { TAKEN.fetch_add(1, Ordering::Relaxed) + 1 } else { TAKEN.load(Ordering::Relaxed) };
    let n = SEEN.fetch_add(1, Ordering::Relaxed) + 1;
    if n <= 32 || n.is_power_of_two() {
        tracing::info!(
            n,
            taken,
            took,
            key = format_args!("{:#x}", e.source >> 8),
            kind = e.kind,
            "native keys: keyboard event (raw event on to the title's buffer)"
        );
    }
}

/// Every 50 ms: menu or play, vehicle or not; on a change the held keys are
/// let go (a menu) or moved to their new actions (a vehicle).
fn watch(base: usize) {
    let (mut play, mut vehicle) = (0usize, 0usize);
    let (mut was_menu, mut was_vehicle) = (false, false);
    loop {
        std::thread::sleep(Duration::from_millis(50));
        if !ON.load(Ordering::Relaxed) {
            continue;
        }
        let play_action = find_action(base, PLAY_ACTION, &mut play);
        if play_action == 0 {
            continue;
        }
        let menu = !action_active(play_action);
        let in_vehicle = !menu && action_active(find_action(base, VEHICLE_ACTION, &mut vehicle));
        if menu != was_menu || in_vehicle != was_vehicle {
            tracing::info!(menu, in_vehicle, "native keys: input context changed");
        }
        if menu != was_menu {
            release_all_held();
        } else if in_vehicle != was_vehicle {
            retranslate_held(base, menu);
        }
        (was_menu, was_vehicle) = (menu, in_vehicle);
    }
}

/// The key table: `VICTORY_NATIVE_KEYS_FILE`, else the built-in one.
fn load_keys() -> Vec<KeyEntry> {
    if let Some(file) = std::env::var_os("VICTORY_NATIVE_KEYS_FILE") {
        match std::fs::read_to_string(&file) {
            Ok(text) => {
                let keys = parse_keys(&text);
                tracing::info!(keys = keys.len(), file = %std::path::Path::new(&file).display(), "native keys: key table read");
                return keys;
            }
            Err(error) => {
                tracing::warn!(%error, file = %std::path::Path::new(&file).display(), "native keys: key table not read; the built-in one is used")
            }
        }
    }
    let keys = parse_keys(DEFAULT_KEYS);
    tracing::info!(keys = keys.len(), "native keys: built-in key table (common PC layout)");
    keys
}

/// Starts the subscriber if asked for and the image is the retail build
/// (`size` its size). Logged either way.
///
/// # Safety
/// `base` is the mapped title image (no title thread needs to run yet).
pub unsafe fn start(base: usize, size: usize) {
    if !gameinput::native_keys_asked() {
        return;
    }
    if size < HIGHEST_RVA + 1 {
        tracing::warn!(size, "native keys not started: the image is too small to be the retail build");
        return;
    }
    // SAFETY: inside the mapped image (`size` checked).
    let found = unsafe { std::slice::from_raw_parts((base + BUFFER_HANDLER) as *const u8, BUFFER_HANDLER_BYTES.len()) };
    if found != BUFFER_HANDLER_BYTES {
        tracing::warn!(found = ?found, "native keys not started: the title's event buffer is not the retail build's; keys stay on the stand-in pad");
        return;
    }
    let _ = KEYS.set(load_keys());
    BASE.store(base, Ordering::Relaxed);
    let spawned = std::thread::Builder::new().name("native keys".into()).spawn(move || {
        // Wait for both devices and the title's subscriber on the first pad.
        let (keyboard, object, handler) = loop {
            let keyboard = read(base + KEYBOARD_SLOT);
            let pad = read(base + PAD_SLOT);
            if keyboard != 0 && pad != 0 {
                let node = read(pad + 8);
                if node != 0 {
                    break (keyboard, read(node), read(node + 8));
                }
            }
            std::thread::sleep(Duration::from_millis(500));
        };
        if handler != base + BUFFER_HANDLER {
            tracing::warn!(handler = format_args!("+{:#x}", handler.wrapping_sub(base)), "native keys: the pad's subscriber is not the expected buffer; left alone");
            return;
        }
        if read(keyboard + 8) != 0 {
            tracing::warn!("native keys: the keyboard already has a subscriber; left alone");
            return;
        }
        // SAFETY: the title's handler, checked above.
        let handler = unsafe { std::mem::transmute::<usize, Handler>(handler) };
        *lock(&TARGET) = Some((object, handler));
        let me = Box::leak(Box::new(Relay { object: object as *mut c_void, handler }));
        // A node as the title makes them: object, handler, next (null ends
        // the list), and room.
        let node: &'static mut [usize; 8] = Box::leak(Box::new([0usize; 8]));
        node[0] = std::ptr::from_mut(me) as usize;
        node[1] = relay as Handler as usize;
        SUBSCRIBED.store(true, Ordering::Release);
        // SAFETY: the keyboard's list head (empty, checked), one pointer store.
        unsafe { std::ptr::write_volatile((keyboard + 8) as *mut usize, node.as_ptr() as usize) };
        tracing::info!(
            keyboard = format_args!("{keyboard:#x}"),
            buffer = format_args!("{object:#x}"),
            on = ON.load(Ordering::Relaxed),
            "native keys: the keyboard's events now reach the title's actions (VICTORY_NATIVE_KEYS)"
        );
        watch(base);
    });
    if let Err(error) = spawned {
        tracing::warn!(%error, "native keys did not start");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Ids read from the title's action table by the fork.
    #[test]
    fn names_hash_to_the_titles_action_ids() {
        assert_eq!(joaat("INPUT_MOVE_UD"), 0xfda8_3190);
        assert_eq!(joaat("INPUT_VEH_ACCELERATE"), 0x5b9f_d4e2);
        assert_eq!(joaat("input_jump"), 0xd9d0_e1c0);
        assert_eq!(PLAY_ACTION, 0x8fd0_15d8);
    }

    #[test]
    fn key_lines_parse() {
        let map = parse_keys(
            "# c\nW = INPUT_VEH_ACCELERATE, INPUT_MOVE_UP_ONLY\nLeftClick = INPUT_ATTACK | INPUT_JUMP\nWheelUp = INPUT_GAME_MENU_UP\nWheelDown = INPUT_GAME_MENU_DOWN\nF5 = INPUT_X\nHome = | INPUT_X\nbad\nNope = INPUT_X\n",
        );
        assert_eq!(map[0], (0x57, vec![0x5b9f_d4e2, 0x8fd0_15d8], vec![]));
        assert_eq!(map[1], (0x7C, vec![joaat("INPUT_ATTACK")], vec![0xd9d0_e1c0]));
        assert_eq!((map[2].0, map[3].0, map[4].0), (0x81, 0x82, 0x74));
        assert_eq!(map[5], (0x24, vec![], vec![joaat("INPUT_X")]));
        assert_eq!(map.len(), 6);
    }

    #[test]
    fn the_built_in_table_binds_the_pc_keys() {
        let map = parse_keys(DEFAULT_KEYS);
        let has = |key: u32, action: &str| map.iter().any(|(k, play, _)| *k == key && play.contains(&joaat(action)));
        assert!(has(b'W'.into(), "INPUT_MOVE_UP_ONLY") && has(b'S'.into(), "INPUT_MOVE_DOWN_ONLY"));
        assert!(has(b'A'.into(), "INPUT_MOVE_LEFT_ONLY") && has(b'D'.into(), "INPUT_MOVE_RIGHT_ONLY"));
        assert!(has(0xA0, "INPUT_SPRINT") && has(0x20, "INPUT_JUMP") && has(0xA2, "INPUT_DUCK"));
        assert!(has(0x7C, "INPUT_ATTACK") && has(0x7D, "INPUT_AIM") && has(b'R'.into(), "INPUT_RELOAD"));
        assert!(has(b'F'.into(), "INPUT_ENTER") && has(b'E'.into(), "INPUT_CONTEXT") && has(b'Q'.into(), "INPUT_COVER"));
        assert!(has(0x09, "INPUT_OPEN_WHEEL_MENU") && has(0x1B, "INPUT_FRONTEND_PAUSE"));
        // On foot Q is cover before the emote wheel.
        let q = &map.iter().find(|(k, _, _)| *k == u32::from(b'Q')).unwrap().1;
        let at = |a: &str| q.iter().position(|&x| x == joaat(a)).unwrap();
        assert!(at("INPUT_COVER") < at("INPUT_OPEN_EMOTE_WHEEL"));
        // Every line understood.
        let lines = DEFAULT_KEYS.lines().filter(|l| l.split('#').next().unwrap_or("").contains('=')).count();
        assert_eq!(map.len(), lines);
    }

    #[test]
    fn opposing_axis_keys_combine_and_come_back() {
        let mut held = Vec::new();
        let mut events = Vec::new();
        let mut emit = |s, k, v| events.push((s, k, v));
        apply_press(&mut held, u32::from(b'W'), &[(0x3011, true, -1.0)], &mut emit);
        apply_press(&mut held, u32::from(b'S'), &[(0x3011, true, 1.0)], &mut emit);
        apply_release(&mut held, u32::from(b'S'), &mut emit);
        apply_release(&mut held, u32::from(b'W'), &mut emit);
        assert_eq!(events, vec![(0x3011, AXIS, -1.0), (0x3011, AXIS, 0.0), (0x3011, AXIS, -1.0), (0x3011, AXIS, 0.0)]);
    }

    #[test]
    fn a_shared_button_stays_down_until_the_last_key_is_up() {
        let mut held = Vec::new();
        let mut events = Vec::new();
        let mut emit = |s, k, v| events.push((s, k, v));
        apply_press(&mut held, 0x20, &[(0x3006, false, 1.0)], &mut emit);
        apply_press(&mut held, 0x0D, &[(0x3006, false, 1.0)], &mut emit);
        // The same key again (a repeat) adds nothing.
        apply_press(&mut held, 0x20, &[(0x3006, false, 1.0)], &mut emit);
        apply_release(&mut held, 0x20, &mut emit);
        apply_release(&mut held, 0x0D, &mut emit);
        assert_eq!(events, vec![(0x3006, PRESSED, 1.0), (0x3006, RELEASED, 0.0)]);
        assert!(held.is_empty());
    }

    #[test]
    fn a_chord_key_holds_all_its_buttons() {
        let mut held = Vec::new();
        let mut events = Vec::new();
        let mut emit = |s, k, v| events.push((s, k, v));
        apply_press(&mut held, 0x14, &[(0x300A, false, 1.0), (0x300D, false, 1.0)], &mut emit);
        apply_press(&mut held, 0xA0, &[(0x300A, false, 1.0)], &mut emit);
        apply_release(&mut held, 0x14, &mut emit);
        apply_release(&mut held, 0xA0, &mut emit);
        assert_eq!(
            events,
            vec![(0x300A, PRESSED, 1.0), (0x300D, PRESSED, 1.0), (0x300D, RELEASED, 0.0), (0x300A, RELEASED, 0.0)]
        );
    }

    #[test]
    fn triggers_add_up_to_one_at_most() {
        let mut held = Vec::new();
        let mut events = Vec::new();
        let mut emit = |s, k, v| events.push((s, k, v));
        apply_press(&mut held, 1, &[(0x300C, true, 1.0)], &mut emit);
        apply_press(&mut held, 2, &[(0x300C, true, 1.0)], &mut emit);
        apply_release(&mut held, 1, &mut emit);
        apply_release(&mut held, 2, &mut emit);
        assert_eq!(events, vec![(0x300C, AXIS, 1.0), (0x300C, AXIS, 0.0)]);
        assert!(!live());
    }
}
