//! The title's hang watchdog, made harmless (`VICTORY_HANG_WATCHDOG_OFF=1`;
//! off by default: the watchdog stays as the title has it).
//!
//! A thread of the title (title+0x2215a60; its threads start at
//! title+0x2215eca) wakes every second and compares the time each of the
//! title's other threads last reported (a table of 64 groups) with now: one
//! that has not reported for 300 seconds, in a group the title watches,
//! ends the process on purpose. It calls a hook that decodes an error code
//! (0x4d8bd421) and writes to address 0 (title+0x23cf683), or, before the
//! hook is set, writes to address 0 itself (title+0x2215c35). Crash #5
//! (2026-12-01 21:12, bench run while a new area loaded: write of 0 at
//! title+0x23cf683) was this.
//!
//! While the table of 64 groups is not in use yet, the same thread watches
//! a progress count of the title instead, and when that count has not
//! moved for 30 of its one-second rounds it ends the process the same way
//! (title+0x2215c35 by way of 0x2215c76, and in the thread's other form
//! title+0x2215da9 by way of 0x2215d8a).
//!
//! Three branches are taken out (two `nop`s each): the heartbeat
//! comparison's `jae` to the end, and each countdown's `je` at its zero
//! (the count goes on below zero and never reaches zero again). The
//! watchdog still runs and looks; it no longer ends the game. A thread that
//! stalls stays stalled: this hides a hang, it does not cure one.
//!
//! Only with the retail build (b99f876b): every site's bytes are checked
//! before any is changed; another build is logged and left as it is. Read
//! from the fluxer fork's `victory-loader/src/watchdog.rs` (there it is on
//! by default) and checked byte for byte against our
//! the title executable (file offset = RVA - 0xc00).

/// Where the branches are, the bytes around each and the branch's place
/// among them: the heartbeat comparison (`vucomiss xmm8, xmm7; jae +0x2e;
/// inc rdi; cmp r14, rdi`), and the two progress countdowns (`mov ebx/eax,
/// 30; cmp r15, rax/rcx; jne; dec ebp; je +4; mov ebx/eax, ebp`).
const SITES: [(usize, [u8; 12], usize); 3] = [
    (0x2215bd8, [0xc5, 0x78, 0x2e, 0xc7, 0x73, 0x2e, 0x48, 0xff, 0xc7, 0x49, 0x39, 0xfe], 4),
    (0x2215c64, [0xbb, 0x1e, 0x00, 0x00, 0x00, 0x49, 0x39, 0xc7, 0x75, 0xd6, 0xff, 0xcd], 12),
    (0x2215d78, [0xb8, 0x1e, 0x00, 0x00, 0x00, 0x49, 0x39, 0xcf, 0x75, 0x38, 0xff, 0xcd], 12),
];
/// The branch each site takes out: `jae rel8` (0x73) or `je rel8` (0x74).
const BRANCHES: [[u8; 2]; 3] = [[0x73, 0x2e], [0x74, 0x04], [0x74, 0x04]];

/// `VICTORY_HANG_WATCHDOG_OFF=1` was asked for (read once; the image is
/// changed before the title runs, so not an A/B switch).
pub fn asked() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        std::env::var("VICTORY_HANG_WATCHDOG_OFF").is_ok_and(|v| matches!(v.trim(), "1" | "true" | "yes" | "on"))
    })
}

/// The first site whose bytes are not the retail build's, if any. `read`
/// gives `len` bytes at an RVA below `size`.
fn first_mismatch<'a>(size: usize, read: impl Fn(usize, usize) -> &'a [u8]) -> Option<usize> {
    for ((site, expected, branch), bytes) in SITES.iter().zip(&BRANCHES) {
        // (The heartbeat's branch lies inside the 12 bytes checked, the
        // countdowns' right after them: both bounds kept.)
        if site + expected.len() > size || site + branch + 2 > size {
            return Some(*site);
        }
        if read(*site, expected.len()) != expected || read(site + branch, 2) != bytes {
            return Some(*site);
        }
    }
    None
}

/// Takes the watchdog's end of the game out of the title image of `size`
/// bytes at `base`, if asked for and its bytes are the expected ones.
///
/// # Safety
/// The image stays mapped and nothing of it runs yet.
pub unsafe fn apply(base: usize, size: usize) {
    use windows_sys::Win32::System::Diagnostics::Debug::FlushInstructionCache;
    use windows_sys::Win32::System::Memory::{PAGE_EXECUTE_READWRITE, VirtualProtect};
    use windows_sys::Win32::System::Threading::GetCurrentProcess;
    if !asked() {
        return;
    }
    // All sites are checked before any is changed: another build is left
    // as it is.
    // SAFETY: only RVAs below `size` (checked first) of the mapped image.
    let read = |rva: usize, len: usize| unsafe { std::slice::from_raw_parts((base + rva) as *const u8, len) };
    if let Some(site) = first_mismatch(size, read) {
        tracing::warn!(
            site = format_args!("{site:#x}"),
            "the title's hang watchdog: its bytes are not the retail build's; left as it is (VICTORY_HANG_WATCHDOG_OFF)"
        );
        return;
    }
    for (site, _, branch) in SITES {
        let at = base + site + branch;
        let mut old = 0;
        // SAFETY: two bytes of the image's code, made writable and put
        // back; nothing runs them yet.
        unsafe {
            if VirtualProtect(at as *const _, 2, PAGE_EXECUTE_READWRITE, &mut old) == 0 {
                // (Checked before the first write: a later site failing
                // would leave the earlier ones out, which is still safe.)
                tracing::warn!("the title's hang watchdog: Windows would not make its code writable; left as it is");
                return;
            }
            std::ptr::write_bytes(at as *mut u8, 0x90, 2);
            VirtualProtect(at as *const _, 2, old, &mut old);
            FlushInstructionCache(GetCurrentProcess(), at as *const _, 2);
        }
    }
    tracing::info!(
        sites = ?SITES.iter().map(|(s, _, b)| format!("{:#x}", s + b)).collect::<Vec<_>>(),
        "the title's hang watchdog no longer ends the game (VICTORY_HANG_WATCHDOG_OFF=1): a title thread that does not report for 300 s, or a start with no progress for 30 s, is left to it"
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A fake image with the retail bytes at the three sites and their
    /// branches.
    fn retail() -> Vec<u8> {
        let mut image = vec![0u8; 0x2216000];
        for ((site, bytes, branch), jump) in SITES.iter().zip(&BRANCHES) {
            image[*site..site + bytes.len()].copy_from_slice(bytes);
            image[site + branch..site + branch + 2].copy_from_slice(jump);
        }
        image
    }

    #[test]
    fn the_retail_bytes_match() {
        let image = retail();
        assert_eq!(first_mismatch(image.len(), |at, len| &image[at..at + len]), None);
        // The heartbeat's branch is one of its checked bytes, as read from
        // the retail file.
        assert_eq!(&SITES[0].1[SITES[0].2..SITES[0].2 + 2], &BRANCHES[0]);
    }

    #[test]
    fn another_build_is_left_alone() {
        let mut image = retail();
        // A countdown's branch already gone (two nops): left alone.
        image[0x2215c64 + 12] = 0x90;
        assert_eq!(first_mismatch(image.len(), |at, len| &image[at..at + len]), Some(0x2215c64));
        // Another byte of the heartbeat's site.
        let mut image = retail();
        image[0x2215bd8] = 0xc4;
        assert_eq!(first_mismatch(image.len(), |at, len| &image[at..at + len]), Some(0x2215bd8));
        // A smaller image: the first site is past its end.
        let small = vec![0u8; 0x1000];
        assert_eq!(first_mismatch(small.len(), |at, len| &small[at..at + len]), Some(0x2215bd8));
    }
}
