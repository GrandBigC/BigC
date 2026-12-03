//! Patch 11: the title's waits for a counter the card's work moves, met
//! when it moves (`VICTORY_FENCE_WAIT=1`; off by default; A/B-able with
//! `VICTORY_AB=..,VICTORY_FENCE_WAIT`).
//!
//! The title waits for such counters (56 bits of a 64-bit value in memory:
//! a fence's value, which `ID3D12Fence::GetGPUVirtualAddress` hands it, or
//! one its lists write when they have run) in a routine of its own
//! (title+0x4fb0ad0 in the retail build b99f876b): it watches the value's
//! cache line (`monitorx`), waits for a write to it or a short time
//! (`mwaitx`), and if the value is still short of what it wants, calls
//! `Sleep(0)` (title+0x4fb0c22, by way of a stub at title+0x4fb0e90 that
//! zeroes `ecx` and jumps through the import of `Sleep`) and goes round
//! again. On the console the title has its cores to itself and `Sleep(0)`
//! gives nothing away. Here each `Sleep(0)` may hand the processor to
//! another thread, and the routine spins round meanwhile.
//!
//! So, with the switch, the title's import of `Sleep` is bound to [`sleep`];
//! called with 0 from that one place in the routine (its return address,
//! title+0x4fb0c27, the bytes there checked at start to be the routine's,
//! [`install`]), it waits on the value's address itself (`WaitOnAddress`;
//! the routine keeps the address in `rdi` and the value it wants in `rsi`,
//! which a call leaves as they are) until the value changes, or a
//! millisecond at most. Everything of ours that writes such a value wakes
//! those waits at once ([`wrote`]: `crate::fence::set` and the values lists
//! write when they have run, `crate::queue::Written::write`). Only values
//! ours wrote before are waited for this way: a value only the title's own
//! code writes is slept for as before. Every other call of `Sleep` is the
//! system's, as it was.
//!
//! Read from ReZOnGithub/VIctory-lap (e97ed59f, `fencewait.rs`, and its
//! measurements in 40218aec) and typed again here. Their numbers, on an
//! RTX 5070 with all sixteen processors busy, 7 s phases inside one run:
//! the frame -0.51 +-0.30 ms median at the boat, the process's processors
//! -23 +-16 ms a frame at a busy interior spot (16 to 24 such waits a frame, 12 to
//! 17 of them running out their millisecond). An earlier plain run there
//! had looked worse; returning from the `Sleep(0)` at once was worse
//! (+1.41 ms) and is not ported.
//!
//! Checked by hand against our copy of the title executable (file offset =
//! RVA - 0xc00): RVA 0x4fb0c22 `e8 69 02 00 00` (call 0x4fb0e90); the stub
//! `31 c9 48 ff 25 ..` jumps through RVA 0x6793b98, the import address
//! table entry of `Sleep` of `api-ms-win-core-synch-l1-2-0.dll`; before the
//! call, `mov rdx, [rdi]; ... sub rdx, rsi; test rdx, r13` with r13 =
//! 1 << 55, and `cmp rdx, -1` for a failed value.

use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering::Relaxed};
use std::sync::{Mutex, OnceLock};

/// The `Sleep` the title's import had (the system's, or the timeline's
/// wrapper of it).
static REAL: AtomicUsize = AtomicUsize::new(0);

/// The routine's `Sleep(0)` return address in this process, once checked
/// ([`install`]); 0: not known, every call is the system's.
static SITE: AtomicUsize = AtomicUsize::new(0);

/// The routine's call of the stub (5 bytes, `e8 rel32`) and the stub, as
/// RVAs of the retail build; the call returns to `ROUTINE_SLEEP_RETURN`.
const ROUTINE_SLEEP_CALL: usize = 0x04fb_0c22;
const ROUTINE_SLEEP_RETURN: usize = 0x04fb_0c27;
const SLEEP_STUB: usize = 0x04fb_0e90;

/// Since the last line: waits made here, those that ended with the value
/// changed, those that ran out, and microseconds waited.
static WAITS: [AtomicU64; 4] = [const { AtomicU64::new(0) }; 4];

type Addresses = std::collections::HashSet<usize, std::hash::BuildHasherDefault<crate::host::AddressHash>>;

/// Addresses ours wrote a counter at: only those are waited for here.
static OURS: Mutex<Option<Addresses>> = Mutex::new(None);

/// Whether the switch may be on at some time in this run (set, or named
/// in `VICTORY_AB`): only then is the import bound to ours at all.
fn may() -> bool {
    crate::ab::bit("VICTORY_FENCE_WAIT").is_some() || env_on()
}

fn env_on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var("VICTORY_FENCE_WAIT").is_ok_and(|v| v.trim() == "1"))
}

/// Whether it is on now.
fn on() -> bool {
    crate::ab::pick("VICTORY_FENCE_WAIT").unwrap_or_else(env_on)
}

/// What the title's import of `Sleep` (the host's, at `real`) is bound to.
pub fn sleep_import(real: usize) -> usize {
    if !may() {
        return real;
    }
    if REAL.load(Relaxed) == 0 {
        REAL.store(real, Relaxed);
    }
    sleep as *const () as usize
}

/// The title's `Sleep`: the caller's return address and its `rdi` and
/// `rsi` go to [`sleep_with`] (the routine's value's address and the value
/// it wants, where it is the caller). A jump, so [`sleep_with`] returns to
/// the title itself, on the title's stack and shadow space; `ecx` (the
/// milliseconds) is left as it is.
#[unsafe(naked)]
unsafe extern "system" fn sleep(_ms: u32) {
    core::arch::naked_asm!(
        "mov rdx, [rsp]",
        "mov r8, rdi",
        "mov r9, rsi",
        "jmp {with}",
        with = sym sleep_with,
    )
}

unsafe extern "system" fn sleep_with(ms: u32, back: usize, at: usize, wanted: usize) {
    if ms == 0 && back == SITE.load(Relaxed) && back != 0 && on() && waited(at, wanted as u64) {
        return;
    }
    // SAFETY: the function the import had, with the title's own argument.
    unsafe {
        let real: unsafe extern "system" fn(u32) = std::mem::transmute(REAL.load(Relaxed));
        real(ms);
    }
}

/// Whether the image (`read` gives `len` bytes at an RVA below `size`)
/// has the routine's call of the stub and the stub where the retail build
/// has them.
fn site_known<'a>(size: usize, read: impl Fn(usize, usize) -> &'a [u8]) -> bool {
    if ROUTINE_SLEEP_CALL + 5 > size || SLEEP_STUB + 5 > size {
        return false;
    }
    let call = read(ROUTINE_SLEEP_CALL, 5);
    let rel = i32::from_le_bytes([call[1], call[2], call[3], call[4]]);
    let target = ROUTINE_SLEEP_RETURN.wrapping_add_signed(rel as isize);
    let head = read(SLEEP_STUB, 5);
    // `call stub`; the stub is `xor ecx, ecx; jmp [rip+...]` (31 c9 48 ff
    // 25 in the retail build: the jump with a REX prefix).
    let stub_known = head[..2] == [0x31, 0xc9] && (head[2..] == [0x48, 0xff, 0x25] || head[2..4] == [0xff, 0x25]);
    call[0] == 0xe8 && target == SLEEP_STUB && stub_known
}

/// Finds the routine in the title image of `size` bytes at `base`, if the
/// switch may be on: its bytes checked, its `Sleep(0)` return address kept.
///
/// # Safety
/// The image stays mapped.
pub unsafe fn install(base: usize, size: usize) {
    if !may() {
        return;
    }
    // SAFETY: only RVAs below `size` (checked first) of the mapped image.
    let read = |rva: usize, len: usize| unsafe { std::slice::from_raw_parts((base + rva) as *const u8, len) };
    if REAL.load(Relaxed) == 0 {
        tracing::warn!("the title's counter waits are slept for as they were: its Sleep import was not bound to ours (VICTORY_FENCE_WAIT)");
        return;
    }
    if !site_known(size, read) {
        tracing::warn!("the title's counter waits are slept for as they were: the routine is not where the retail build has it (VICTORY_FENCE_WAIT)");
        return;
    }
    SITE.store(base + ROUTINE_SLEEP_RETURN, Relaxed);
    tracing::info!(
        site = format_args!("{:#x}", base + ROUTINE_SLEEP_RETURN),
        on_now = on(),
        "the title's counter waits found (VICTORY_FENCE_WAIT): its Sleep(0) there waits on the value's address, at most 1 ms"
    );
}

/// Whether the 64-bit value `now` is where the routine wants it, as it
/// compares (56 bits; `u64::MAX` meaning failed, which it takes as there).
fn reached(now: u64, wanted: u64) -> bool {
    const REACHED_MASK: u64 = 1 << 55;
    now == u64::MAX || now.wrapping_sub(wanted) & REACHED_MASK == 0
}

/// The routine wants the 64-bit value at `at` to reach `wanted`: waits
/// until the value changes or a millisecond has passed. False if this is
/// not a wait to make here (an address ours never wrote a value at).
fn waited(at: usize, wanted: u64) -> bool {
    if at == 0 || !at.is_multiple_of(8) {
        return false;
    }
    if !OURS.lock().unwrap_or_else(|e| e.into_inner()).as_ref().is_some_and(|ours| ours.contains(&at)) {
        return false;
    }
    // SAFETY: the address the title's routine reads the value at, aligned;
    // read as it reads it.
    let now = unsafe { std::ptr::read_volatile(at as *const u64) };
    if reached(now, wanted) {
        // (There already: back to the routine, which sees it.)
        return true;
    }
    let began = std::time::Instant::now();
    let _waiting = crate::timeline::span("the title's counter wait, met when it moves");
    // SAFETY: an aligned value of 8 bytes, compared with what was read.
    let woken = unsafe {
        windows_sys::Win32::System::Threading::WaitOnAddress(at as *const _, (&raw const now).cast(), 8, 1)
    } != 0;
    WAITS[0].fetch_add(1, Relaxed);
    // SAFETY: as above.
    let after = unsafe { std::ptr::read_volatile(at as *const u64) };
    if after != now {
        WAITS[1].fetch_add(1, Relaxed);
    } else if !woken {
        WAITS[2].fetch_add(1, Relaxed);
    }
    WAITS[3].fetch_add(began.elapsed().as_micros() as u64, Relaxed);
    true
}

/// Ours wrote a counter at `at` (a fence's value, or a value a list writes
/// when it has run): waits on it end now.
pub(crate) fn wrote(at: usize) {
    if SITE.load(Relaxed) == 0 || !at.is_multiple_of(8) || !on() {
        return;
    }
    {
        let mut ours = OURS.lock().unwrap_or_else(|e| e.into_inner());
        let ours = ours.get_or_insert_with(Default::default);
        if ours.len() >= 1 << 16 {
            ours.clear();
        }
        ours.insert(at);
    }
    // SAFETY: wakes threads waiting on that address; nothing is read.
    unsafe { windows_sys::Win32::System::Threading::WakeByAddressAll(at as *const _) };
}

/// For the counters' line every 5 s: the waits per frame, if any.
pub(crate) fn line(frames: f64) {
    let [waits, moved, ran_out, us] = [0, 1, 2, 3].map(|i| WAITS[i].swap(0, Relaxed));
    if waits == 0 || frames <= 0.0 {
        return;
    }
    tracing::info!(
        "the title's counter waits met when they move (VICTORY_FENCE_WAIT) per frame: {:.1} waits, {:.1} ended with the value moved, {:.1} ran out, {:.2} ms waited",
        waits as f64 / frames,
        moved as f64 / frames,
        ran_out as f64 / frames,
        us as f64 / 1e3 / frames
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A fake image with the retail bytes at the call and the stub.
    fn retail() -> Vec<u8> {
        let mut image = vec![0u8; SLEEP_STUB + 0x20];
        let rel = (SLEEP_STUB as i64 - ROUTINE_SLEEP_RETURN as i64) as i32;
        image[ROUTINE_SLEEP_CALL] = 0xe8;
        image[ROUTINE_SLEEP_CALL + 1..ROUTINE_SLEEP_CALL + 5].copy_from_slice(&rel.to_le_bytes());
        image[SLEEP_STUB..SLEEP_STUB + 7].copy_from_slice(&[0x31, 0xc9, 0x48, 0xff, 0x25, 0xff, 0x2c]);
        image
    }

    #[test]
    fn the_retail_bytes_match() {
        let image = retail();
        // As read from the retail file: `e8 69 02 00 00`.
        assert_eq!(&image[ROUTINE_SLEEP_CALL..ROUTINE_SLEEP_CALL + 5], &[0xe8, 0x69, 0x02, 0x00, 0x00]);
        assert!(site_known(image.len(), |at, len| &image[at..at + len]));
    }

    #[test]
    fn another_build_is_left_alone() {
        let mut image = retail();
        image[ROUTINE_SLEEP_CALL + 1] ^= 1;
        assert!(!site_known(image.len(), |at, len| &image[at..at + len]));
        let mut image = retail();
        image[SLEEP_STUB] = 0x90;
        assert!(!site_known(image.len(), |at, len| &image[at..at + len]));
        let image = retail();
        assert!(!site_known(SLEEP_STUB + 2, |at, len| &image[at..at + len]));
    }

    #[test]
    fn reached_as_the_routine_compares() {
        assert!(reached(10, 10));
        assert!(reached(11, 10));
        assert!(!reached(9, 10));
        assert!(reached(u64::MAX, 10));
        // Only 56 bits count: a value that wrapped past is there.
        assert!(reached(5, (1 << 56) - 3));
    }
}
