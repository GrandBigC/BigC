//! Native mouse look (`VICTORY_NATIVE_MOUSE=1`; off by default): the mouse's
//! counts go straight into the title's camera as radians, past the stick
//! and its acceleration, dead zone and smoothing.
//!
//! The title's `look_pull` (`0x140e4e3d0` in the retail build, RVA
//! `0xe4e3d0`) fills a `LookInputBlock` with the frame's heading and pitch
//! deltas (radians, `+0x00` and `+0x04`) for both cameras that look (the
//! orbit/aim rig and the first-person one). An entry hook takes its return:
//! when it comes back, the mouse's counts since the last frame, times the
//! sensitivity and the engine's own zoom scale (`+0x30`, `+0x34`), are
//! added to those deltas, and the block is marked as having fresh input
//! (`+0x8c`, `+0x90`, `+0x94`), as the NVIDIA fork found it.
//!
//! Only with the retail build: the prologue bytes are checked before the
//! hook goes in (differ: logged, nothing changed). The counts are those of
//! `gameinput`'s raw input while mouse look is locked; nothing moves in a
//! menu, on pause, on the map, in a shop or before a player exists, and in
//! the weapon wheel the mouse drives the stick instead (`gameinput`).
//!
//! Scale: `0.00075 * VICTORY_MOUSE_SENS` radians a count (the default 2.0:
//! 0.0015 rad = 0.086 degrees a count, about 13 cm a turn at 800 dpi),
//! `VICTORY_MOUSE_SENS_Y` times that for pitch, `VICTORY_MOUSE_INVERT_Y`.
//! Vehicles: the camera's own return to centre behind the car is left as
//! it is (the fork bypasses it; not ported).

use std::cell::RefCell;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{LazyLock, Mutex};
use std::time::{Duration, Instant};

use victory_loader::callhook::{self, Regs};

use crate::modules::gameinput;

const PREFERRED: usize = 0x1_4000_0000;
const LOOK_PULL: usize = 0x00e4_e3d0;
const LOOK_PULL_PROLOGUE: [u8; 8] = [0x41, 0x57, 0x41, 0x56, 0x56, 0x57, 0x55, 0x53];
/// Engine millisecond clock (`u32`), which `look_pull` reads itself.
const ENGINE_TIME_MS: usize = 0x0abb_ef40;
/// Frontend, pause and modal UI globals (RVAs).
const UI_FRONTEND_ACTIVE: usize = 0x0984_8c01;
const USER_PAUSE: usize = 0x0abb_e2e0;
const MENU_PAUSE: usize = 0x0abb_e2e1;
const SYS_PAUSE: usize = 0x0744_6278;
const EXTRA_PAUSE: usize = 0x0745_3ed0;
const UI_MODAL_MGR: usize = 0x09e2_4df8;
const LOCAL_PLAYER: usize = 0x0ab5_6e38;
const UI_HUD_MGR: usize = 0x0999_abd8;
/// The standard HUD component's state method, which tells a real component.
const HUD_STD_STATE_VFN: usize = 0x04df_8430;
/// HUD component name hashes (`joaat`): weapon/radio wheel, pause menu, shop.
const HUD_QUICK_SELECT: u32 = 0x2c79_0e9c;
const HUD_PAUSE_MENU: u32 = 0x01c4_6ad2;
const HUD_SHOP_MENU: u32 = 0x4ce0_2008;
/// The highest RVA read: the image must reach past it.
const HIGHEST_RVA: usize = ENGINE_TIME_MS + 4;

/// Radians a count at sensitivity 1.
const RAD_PER_COUNT: f32 = 0.00075;
/// A second camera reading its block this soon after the first gets the
/// same counts (the two blend during a camera change).
const BLEND: Duration = Duration::from_micros(1500);

/// The image's base once the hook is in (0: not).
static BASE: AtomicUsize = AtomicUsize::new(0);
/// The stub `look_pull` returns to.
static AFTER: AtomicUsize = AtomicUsize::new(0);

thread_local! {
    /// `look_pull` calls under way on this thread: the real return address
    /// and the block.
    static LOOK_CALLS: RefCell<Vec<(u64, u64)>> = const { RefCell::new(Vec::new()) };
}

/// The counts last handed out: to which block, when, what.
static LAST: Mutex<Option<(u64, Instant, (i32, i32))>> = Mutex::new(None);

/// `VICTORY_NATIVE_MOUSE=1` was asked for (read once).
pub fn asked() -> bool {
    static ON: LazyLock<bool> =
        LazyLock::new(|| std::env::var("VICTORY_NATIVE_MOUSE").is_ok_and(|v| matches!(v.trim(), "1" | "true" | "yes" | "on")));
    *ON
}

/// Whether the hook is in place (the retail build, the switch on at start).
pub fn active() -> bool {
    BASE.load(Ordering::Acquire) != 0
}

/// A plausible user-space pointer, 4-aligned.
fn ptr_ok(at: u64) -> bool {
    at >= 0x1_0000 && (at >> 47) == 0 && (at & 3) == 0
}

/// The thunk's routine at `look_pull`'s entry: notes the block (`rcx`) and
/// takes the return.
unsafe extern "C" fn look_entered(regs: *mut Regs) {
    // SAFETY: the thunk's saved registers.
    let regs = unsafe { &mut *regs };
    let block = regs.rcx;
    let after = AFTER.load(Ordering::Relaxed);
    if !ptr_ok(block) || after == 0 {
        return;
    }
    LOOK_CALLS.with(|c| c.borrow_mut().push((regs.ret, block)));
    regs.ret = after as u64;
}

/// `look_pull` returned: the mouse's counts go into the block's deltas.
unsafe extern "C" fn look_returned(_rax: u64, slot: *mut u64) {
    let Some((ret, block)) = LOOK_CALLS.with(|c| c.borrow_mut().pop()) else {
        // A return without an entry: the stack is not what we think.
        std::process::abort();
    };
    // SAFETY: the stub's slot for the real return address.
    unsafe { *slot = ret };
    if !gameinput::native_mouse() {
        return;
    }
    let (dx, dy) = take_delta(block);
    if dx == 0 && dy == 0 {
        return;
    }
    // (A panic must not unwind into the title's frames.)
    let _ = std::panic::catch_unwind(|| {
        let base = BASE.load(Ordering::Relaxed);
        let sens = gameinput::mouse_sens() * RAD_PER_COUNT;
        let sens_y = sens * gameinput::mouse_sens_y();
        let y_sign = if gameinput::mouse_invert_y() { 1.0 } else { -1.0 };
        // SAFETY: `block` is the live block the title's own code just
        // filled (`+0x00..+0x98`); `base + ENGINE_TIME_MS` is inside the
        // mapped image (checked at install).
        unsafe {
            let at = block as *mut u8;
            let zoom = |off: usize| {
                let z = at.add(off).cast::<f32>().read_unaligned();
                if z.is_finite() && (0.02..=2.0).contains(&z) { z } else { 1.0 }
            };
            let (zx, zy) = (zoom(0x30), zoom(0x34));
            // Z up, right handed: mouse right turns clockwise (heading
            // down), mouse up (dy negative) raises the pitch.
            let dh = -(dx as f32) * sens * zx;
            let dp = (dy as f32) * y_sign * sens_y * zy;
            let heading = at.cast::<f32>();
            let pitch = at.add(0x04).cast::<f32>();
            let h = heading.read_unaligned();
            let p = pitch.read_unaligned();
            heading.write_unaligned(if h.is_finite() { h + dh } else { dh });
            pitch.write_unaligned(if p.is_finite() { p + dp } else { dp });
            // Fresh look input this frame: magnitude, when, and that it is.
            let now_ms = ((base + ENGINE_TIME_MS) as *const u32).read_unaligned();
            at.add(0x8c).cast::<f32>().write_unaligned(1.0);
            at.add(0x90).cast::<u32>().write_unaligned(now_ms);
            at.add(0x94).write(1);
        }
    });
}

/// The counts for `block`'s frame: none unless mouse look is locked and the
/// game is playing (not a menu, not the weapon wheel); the same again for
/// another block within [`BLEND`].
fn take_delta(block: u64) -> (i32, i32) {
    if !gameinput::cursor_locked() || is_menu_or_paused() || is_radial_wheel_active() {
        gameinput::take_raw_counts();
        *LAST.lock().unwrap_or_else(|e| e.into_inner()) = None;
        return (0, 0);
    }
    take_delta_at(block, Instant::now(), gameinput::take_raw_counts)
}

fn take_delta_at(block: u64, now: Instant, counts: impl FnOnce() -> (i32, i32)) -> (i32, i32) {
    let mut last = LAST.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((last_block, at, delta)) = *last
        && last_block != block
        && now.saturating_duration_since(at) < BLEND
    {
        return delta;
    }
    let delta = counts();
    *last = Some((block, now, delta));
    delta
}

/// Whether the HUD component named `hash` is shown: a binary search of the
/// HUD manager's sorted table, as the title's own check reads it.
unsafe fn hud_comp_visible(base: usize, entries: u64, count: usize, hash: u32) -> bool {
    let (mut lo, mut hi) = (0usize, count);
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        let entry = entries + (mid * 16) as u64;
        // SAFETY: the caller checked `entries` and `count`; each entry is 16 bytes.
        let entry_hash = unsafe { (entry as *const u32).read_unaligned() };
        match entry_hash.cmp(&hash) {
            std::cmp::Ordering::Less => lo = mid + 1,
            std::cmp::Ordering::Greater => hi = mid,
            std::cmp::Ordering::Equal => {
                // SAFETY: as above; the pointers are checked before use.
                unsafe {
                    let comp = ((entry + 8) as *const u64).read_unaligned();
                    if !ptr_ok(comp) {
                        return false;
                    }
                    let vtbl = (comp as *const u64).read_unaligned();
                    if !ptr_ok(vtbl) || ((vtbl + 0x28) as *const u64).read_unaligned() != (base + HUD_STD_STATE_VFN) as u64 {
                        return false;
                    }
                    // Shown: state 2, not suppressed, visibility bits.
                    if ((comp + 0x3a) as *const u8).read() != 2 || ((comp + 0x38) as *const u16).read_unaligned() != 0 {
                        return false;
                    }
                    let vis = ((comp + 0x34) as *const u32).read_unaligned();
                    return (vis & 2) != 0 || (vis & 1) == 0;
                }
            }
        }
    }
    false
}

/// What the UI is doing, from the title's globals.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Ui {
    Playing,
    /// A menu, pause, the frontend, a shop, a modal, or no player yet.
    Menu,
    /// The weapon / radio wheel is open (the mouse picks on it).
    Wheel,
}

fn ui_state() -> Ui {
    let base = BASE.load(Ordering::Acquire);
    if base == 0 {
        return Ui::Playing;
    }
    // SAFETY: `BASE` is set only for the retail build whose globals these
    // are, all inside the mapped image; pointers read from them are checked.
    unsafe {
        if *((base + UI_FRONTEND_ACTIVE) as *const u8) != 0
            || *((base + USER_PAUSE) as *const u8) != 0
            || *((base + MENU_PAUSE) as *const u8) != 0
            || *((base + SYS_PAUSE) as *const u8) != 0
            || ((base + LOCAL_PLAYER) as *const u64).read_unaligned() == 0
        {
            return Ui::Menu;
        }
        let mgr = ((base + UI_HUD_MGR) as *const u64).read_unaligned();
        if ptr_ok(mgr) {
            let entries = ((mgr + 0x20) as *const u64).read_unaligned();
            let count = ((mgr + 0x28) as *const u16).read_unaligned() as usize;
            if (1..=4096).contains(&count) && ptr_ok(entries) {
                if hud_comp_visible(base, entries, count, HUD_PAUSE_MENU) || hud_comp_visible(base, entries, count, HUD_SHOP_MENU) {
                    return Ui::Menu;
                }
                if hud_comp_visible(base, entries, count, HUD_QUICK_SELECT) {
                    return Ui::Wheel;
                }
            }
        }
        if ((base + EXTRA_PAUSE) as *const u32).read_unaligned() != 0 {
            return Ui::Menu;
        }
        let modal = ((base + UI_MODAL_MGR) as *const u64).read_unaligned();
        if ptr_ok(modal) && ((modal + 0x14) as *const u32).read_unaligned() != 0 {
            return Ui::Menu;
        }
    }
    Ui::Playing
}

/// Whether the title is on a menu, paused, in a shop, in a modal, or has no
/// player yet (false while the hook is not in).
pub fn is_menu_or_paused() -> bool {
    ui_state() == Ui::Menu
}

/// Whether the weapon / radio wheel is open (false while the hook is not in).
pub fn is_radial_wheel_active() -> bool {
    ui_state() == Ui::Wheel
}

/// Puts the hook in, if asked for and the image is the retail build
/// (`size` its size). Logged either way.
///
/// # Safety
/// `base` is the mapped title image and no title thread runs yet.
pub unsafe fn install(base: usize, size: usize) {
    if !gameinput::native_mouse_asked() {
        return;
    }
    if size < HIGHEST_RVA + 1 {
        tracing::warn!(size, "native mouse look not installed: the image is too small to be the retail build");
        return;
    }
    let stub = match callhook::after_stub(look_returned) {
        Ok(stub) => stub,
        Err(error) => {
            tracing::warn!(%error, "native mouse look not installed: no return stub");
            return;
        }
    };
    AFTER.store(stub, Ordering::Relaxed);
    // SAFETY: the caller's promise; the prologue is checked first.
    match unsafe { callhook::hook_entry(base + LOOK_PULL, &LOOK_PULL_PROLOGUE, look_entered) } {
        Ok(()) => {
            BASE.store(base, Ordering::Release);
            tracing::info!(
                at = format_args!("{:#x}", PREFERRED + LOOK_PULL),
                sens = gameinput::mouse_sens(),
                sens_y = gameinput::mouse_sens_y(),
                invert_y = gameinput::mouse_invert_y(),
                "native mouse look installed (VICTORY_NATIVE_MOUSE; the mouse no longer drives the right stick except in the weapon wheel)"
            );
        }
        Err(error) => {
            tracing::warn!(%error, "native mouse look not installed: the code at 0x140e4e3d0 is not the retail build's; the mouse stays on the stick");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_second_camera_in_the_same_moment_gets_the_same_counts() {
        let t0 = Instant::now();
        *LAST.lock().unwrap() = None;
        assert_eq!(take_delta_at(0x1000, t0, || (24, -9)), (24, -9));
        // Another block right after: the same, nothing taken.
        assert_eq!(take_delta_at(0x2000, t0 + Duration::from_micros(500), || panic!("taken twice")), (24, -9));
        // The first block again, next frame: fresh counts.
        assert_eq!(take_delta_at(0x1000, t0 + Duration::from_millis(16), || (3, 4)), (3, 4));
        // The same block twice in a row takes fresh counts (a camera that reads twice is two frames).
        assert_eq!(take_delta_at(0x1000, t0 + Duration::from_millis(16) + Duration::from_micros(100), || (0, 0)), (0, 0));
        assert!(!active());
        assert_eq!(ui_state(), Ui::Playing);
        assert!(ptr_ok(0x1_4000_0000) && !ptr_ok(0x10) && !ptr_ok(0x1_4000_0002) && !ptr_ok(1 << 48));
    }
}
