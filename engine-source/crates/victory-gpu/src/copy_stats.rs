//! Patch 17, a diagnostic only (`VICTORY_COPY_STATS=1`, off by default):
//! what the frame-rate line's "copies N ms M MB" is made of, as one more
//! line every 5 s. Nothing here changes what is copied or when.
//!
//! The "copies" of that line are `crate::host::PREPARING[0]` (time) and
//! `[1]` (bytes). Its bytes are the refreshes of host copies of title
//! memory (`Batch::update` -> `Shadow::update`), and the title's buffer
//! copies, fills and copies at their place done on the CPU at submission
//! (`HostList::run_deferred`, `Batch::fill`). Here they are taken apart:
//!
//! - every refresh (`refreshed`, from `Batch::update`) by the size of its
//!   buffer, the size of the range, what kind of copy it is (in the PC's
//!   memory, two-sided in the card's memory, the card's side alone, a window
//!   outside buffers, in place), what bound the buffer (`Shadow::note_source`
//!   at the bind sites; a buffer is counted under each it was bound as), and
//!   why it is not in place (`crate::inplace::cover` of its 64 KiB pages,
//!   looked at once per copy);
//! - inside `Shadow::update`: the write-watch / guard asking, the page walk,
//!   the copying, pages never taken (or held in part) against pages written
//!   since, and with the compare (`VICTORY_COPY_STATS=1`; `=2` leaves it
//!   out) how many of the bytes copied were the same as the copy held
//!   (wasted reads);
//! - per buffer: refreshes a frame, and the five that copied the most;
//! - the rest of the "copies" time on the submitting thread (wall): the
//!   refreshes in front, ahead, the flushes, the fills, the title's copies,
//!   and the part of the steps' time that the flushes inside them already
//!   counted (it is in the frame line's copies twice).
//!
//! Off, every hook is one load of [`NOW`] and a branch. The switch is read
//! once per submission ([`arm`]), with `VICTORY_AB` naming it too.

use std::fmt::Write as _;
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU32, AtomicU64, Ordering::Relaxed};
use std::sync::{Arc, Mutex, OnceLock};

/// Whether the stats are taken now (set once per submission by [`arm`]).
static NOW: AtomicBool = AtomicBool::new(false);
/// Whether the bytes copied are compared with what the copy held first
/// (`VICTORY_COPY_STATS=1`; `=2`: not, so that the times are as without).
static COMPARE: AtomicBool = AtomicBool::new(false);

/// Whether the stats are taken now: the one check on the hot paths.
#[inline]
pub(crate) fn on() -> bool {
    NOW.load(Relaxed)
}

/// Whether [`compare`] runs (only while [`on`]).
#[inline]
pub(crate) fn compare_on() -> bool {
    COMPARE.load(Relaxed)
}

/// Reads the switch, once per submission: `VICTORY_COPY_STATS` (unset or
/// `0`: off; `2`: on without the compare; anything else: on), or its phase
/// when `VICTORY_AB` names it.
pub(crate) fn arm() {
    static ENV: OnceLock<(bool, bool)> = OnceLock::new();
    let (env_on, compare) = *ENV.get_or_init(|| {
        let v = std::env::var("VICTORY_COPY_STATS").unwrap_or_default();
        let v = v.trim();
        (!v.is_empty() && v != "0", v != "2")
    });
    let on = crate::ab::pick("VICTORY_COPY_STATS").unwrap_or(env_on);
    if NOW.load(Relaxed) != on {
        NOW.store(on, Relaxed);
    }
    let compare = on && compare;
    if COMPARE.load(Relaxed) != compare {
        COMPARE.store(compare, Relaxed);
    }
}

// The plain counters ([`add`]), since the last line.
/// Refreshes (`Batch::update` calls), those that copied nothing, the bytes
/// of their ranges, the bytes copied, nanoseconds (threads summed).
pub(crate) const REFRESHES: usize = 0;
pub(crate) const EMPTY: usize = 1;
pub(crate) const CHECKED: usize = 2;
pub(crate) const COPIED: usize = 3;
pub(crate) const UPDATE_NS: usize = 4;
/// In `Shadow::update_free`: the asking (`watch::writes`), `copy_stale` in
/// all (its walk and its `take_all`), `take_all` alone.
pub(crate) const ASK_NS: usize = 5;
pub(crate) const STALE_NS: usize = 6;
pub(crate) const TAKE_NS: usize = 7;
/// In `Shadow::copy`: the copying itself (`copy_mapped`), its bytes; bytes
/// of copies whose CPU side is the card's alone (nothing copied here, the
/// send up reads title memory later); bytes copied whole because the memory
/// is not watched.
pub(crate) const COPY_NS: usize = 8;
pub(crate) const COPY_BYTES: usize = 9;
pub(crate) const DIRECT_BYTES: usize = 10;
pub(crate) const WHOLE_BYTES: usize = 11;
/// Of `copy_stale`'s runs: pages never taken (or held in part, which are
/// never noted as taken), pages taken and written since; the latter after
/// they are cut to their written 4 KiB parts (`by_parts`).
pub(crate) const FIRST_BYTES: usize = 12;
pub(crate) const KNOWN_BYTES: usize = 13;
pub(crate) const PARTS_BYTES: usize = 14;
/// The compare: bytes compared, of them in 4 KiB pieces the same as the
/// copy held, in pieces that differ, of those in 8-byte words that differ;
/// bytes that could not be read; nanoseconds of our compare.
pub(crate) const CMP_BYTES: usize = 15;
pub(crate) const SAME_BYTES: usize = 16;
pub(crate) const DIFF_BYTES: usize = 17;
pub(crate) const WORD_BYTES: usize = 18;
pub(crate) const UNREAD_BYTES: usize = 19;
pub(crate) const CMP_NS: usize = 20;
/// On the submitting thread, wall: `Batch::refresh_spans` (the refreshes in
/// front), the texture refreshes it moved out of the textures' time
/// (threads summed), `Batch::refresh_ahead`, `Batch::flush` (all the
/// refreshes pending), of it the copies told nothing new and the asking
/// ahead, `Batch::flush_one`, `Batch::fill` and the bytes it filled.
pub(crate) const SPANS_NS: usize = 21;
pub(crate) const SPANS_TEXTURE_NS: usize = 22;
pub(crate) const AHEAD_NS: usize = 23;
pub(crate) const FLUSH_NS: usize = 24;
pub(crate) const RETAIN_NS: usize = 25;
pub(crate) const ASK_AHEAD_NS: usize = 26;
pub(crate) const ONE_NS: usize = 27;
pub(crate) const FILL_NS: usize = 28;
pub(crate) const FILL_BYTES: usize = 29;
/// The steps of `run_deferred` (count, bytes, nanoseconds): title buffer
/// copies, fills done in place, copies at their place, and fills left to
/// `Batch::fill` (count, bytes). Then the part of the copies' and copies at
/// their place's time that went to the fills and flushes before them.
pub(crate) const STEP_COPY: usize = 30;
pub(crate) const STEP_FILL: usize = 33;
pub(crate) const STEP_PLACED: usize = 36;
pub(crate) const STEP_WIDE_FILL: usize = 39;
pub(crate) const NESTED_NS: usize = 41;
const COUNT: usize = 42;

static N: [AtomicU64; COUNT] = [const { AtomicU64::new(0) }; COUNT];

/// Adds `n` to counter `which`.
#[inline]
pub(crate) fn add(which: usize, n: u64) {
    if n != 0 {
        N[which].fetch_add(n, Relaxed);
    }
}

/// A step of `run_deferred` (`STEP_COPY`, `STEP_FILL`, `STEP_PLACED`).
pub(crate) fn step(which: usize, bytes: u64, ns: u64) {
    add(which, 1);
    add(which + 1, bytes);
    add(which + 2, ns);
}

// What bound a buffer (a bit each; [`PerCopy::note`]).
pub(crate) const ROOT_CBV: u32 = 1 << 0;
pub(crate) const ROOT_SRV: u32 = 1 << 1;
pub(crate) const ROOT_UAV: u32 = 1 << 2;
pub(crate) const CBV_PAGES: u32 = 1 << 3;
pub(crate) const VERTEX: u32 = 1 << 4;
pub(crate) const INDEX: u32 = 1 << 5;
pub(crate) const SRV_TABLE: u32 = 1 << 6;
pub(crate) const HEAP: u32 = 1 << 7;
pub(crate) const INDIRECT: u32 = 1 << 8;
pub(crate) const TABLE_VIEW: u32 = 1 << 9;
pub(crate) const RAW: u32 = 1 << 10;
pub(crate) const CARD_STEP: u32 = 1 << 11;
pub(crate) const PLACE: u32 = 1 << 12;
const SOURCES: usize = 13;
const SOURCE_NAMES: [&str; SOURCES] = [
    "root CBV (C)",
    "root SRV (S)",
    "root UAV (U)",
    "CBV pages (P)",
    "vertex (V)",
    "index (I)",
    "root SRV table (T)",
    "heap buffer views (H)",
    "indirect args (A)",
    "views in tables (W)",
    "raw memory of RT (R)",
    "card steps (K)",
    "title copies (Y)",
];
const SOURCE_LETTERS: [char; SOURCES] = ['C', 'S', 'U', 'P', 'V', 'I', 'T', 'H', 'A', 'W', 'R', 'K', 'Y'];

// What kind of copy ([`PerCopy::place`]).
pub(crate) const IN_PC: u8 = 0;
pub(crate) const CARD: u8 = 1;
pub(crate) const CARD_DIRECT: u8 = 2;
pub(crate) const WINDOW: u8 = 3;
pub(crate) const IN_PLACE: u8 = 4;
/// Patch 18: in place on the mapped part of a holed window
/// (`VICTORY_PLACE_HOLES`). In place too: from [`IN_PLACE`] on, nothing is
/// copied.
pub(crate) const PIECE: u8 = 5;
const PLACES: usize = 6;
const PLACE_NAMES: [&str; PLACES] = [
    "host copies in PC memory",
    "two-sided copies in card memory",
    "card side only (sent up later)",
    "windows outside buffers",
    "in place (nothing copied)",
    "in place on the mapped part of a holed window (patch 18, nothing copied; MB = ranges looked at)",
];
const PLACE_SHORT: [&str; PLACES] = ["pc", "card", "direct", "window", "inplace", "piece"];

// Why a copy is not in place ([`why_not_in_place`]).
const WHYS: usize = 6;
const WHY_UNKNOWN: u8 = u8::MAX;
const WHY_NAMES: [&str; WHYS] = [
    "port 1 does not take it (off, or above 4 GiB without PORT_ALL)",
    "no view of ours there",
    "views with holes (one mapped run, then unmapped to the end)",
    "several sections or places (SECTION_MB cuts / separate maps)",
    "one stretch (placeable now: refused or made before)",
    "views with holes (mapped again after a hole; patch 18 split)",
];
const WHY_SHORT: [&str; WHYS] = ["unwanted", "noview", "holes", "sections", "stretch", "midholes"];

const CLASSES: usize = 4;
const CLASS_NAMES: [&str; CLASSES] = ["<64K", "64K-1M", "1-16M", ">16M"];

fn class(len: u64) -> usize {
    if len < (64 << 10) {
        0
    } else if len < (1 << 20) {
        1
    } else if len <= (16 << 20) {
        2
    } else {
        3
    }
}

/// By the size of the buffer: refreshes, bytes, nanoseconds.
static BY_SIZE: [[AtomicU64; 3]; CLASSES] = [const { [const { AtomicU64::new(0) }; 3] }; CLASSES];
/// By the size of the range refreshed: refreshes, bytes.
static BY_RANGE: [[AtomicU64; 2]; CLASSES] = [const { [const { AtomicU64::new(0) }; 2] }; CLASSES];
/// By the kind of copy: refreshes, bytes, nanoseconds.
static BY_PLACE: [[AtomicU64; 3]; PLACES] = [const { [const { AtomicU64::new(0) }; 3] }; PLACES];
/// By why it is not in place: bytes, nanoseconds.
static BY_WHY: [[AtomicU64; 2]; WHYS] = [const { [const { AtomicU64::new(0) }; 2] }; WHYS];
/// By what bound the buffer (and one more: nothing noted): bytes, nanoseconds.
static BY_SOURCE: [[AtomicU64; 2]; SOURCES + 1] = [const { [const { AtomicU64::new(0) }; 2] }; SOURCES + 1];

/// The window the per-copy counters are of; copies refreshed in it.
static EPOCH: AtomicU64 = AtomicU64::new(0);
static TOUCHED: Mutex<Vec<Arc<PerCopy>>> = Mutex::new(Vec::new());

/// A host copy's own counters, made the first time it is seen with the
/// stats on (`Shadow::copy_stats`). Holds no resource of the copy's.
pub(crate) struct PerCopy {
    id: u64,
    start: u64,
    len: u64,
    place: u8,
    /// [`why_not_in_place`], once looked at.
    why: AtomicU8,
    /// What bound it, a bit each, since it was made.
    sources: AtomicU32,
    /// The window it was last put into [`TOUCHED`] in.
    epoch: AtomicU64,
    /// Since the last line: refreshes, bytes copied, nanoseconds, bytes
    /// compared, of them the same.
    c: [AtomicU64; 5],
}

impl PerCopy {
    pub(crate) fn new(id: u64, start: u64, len: u64, place: u8) -> Arc<PerCopy> {
        Arc::new(PerCopy {
            id,
            start,
            len,
            place,
            why: AtomicU8::new(WHY_UNKNOWN),
            sources: AtomicU32::new(0),
            epoch: AtomicU64::new(u64::MAX),
            c: [const { AtomicU64::new(0) }; 5],
        })
    }

    /// It was bound as `source`.
    pub(crate) fn note(&self, source: u32) {
        if self.sources.load(Relaxed) & source != source {
            self.sources.fetch_or(source, Relaxed);
        }
    }

    fn why(&self) -> usize {
        let why = self.why.load(Relaxed);
        if why != WHY_UNKNOWN {
            return usize::from(why);
        }
        let why = why_not_in_place(self.start, self.len);
        self.why.store(why, Relaxed);
        usize::from(why)
    }

    /// Put among those of this window, once per window.
    fn touch(self: &Arc<Self>) {
        let epoch = EPOCH.load(Relaxed);
        if self.epoch.swap(epoch, Relaxed) != epoch {
            TOUCHED.lock().unwrap_or_else(|e| e.into_inner()).push(self.clone());
        }
    }
}

/// Why title memory `[start, start + len)` is a copy and not in place, as
/// renderer port 1 would see its 64 KiB pages now (`crate::port::place_in`).
fn why_not_in_place(start: u64, len: u64) -> u8 {
    if !crate::port::wanted(start, len) {
        return 0;
    }
    const K64: u64 = 64 << 10;
    let at = start & !(K64 - 1);
    let end = (start + len.max(1)).next_multiple_of(K64);
    match crate::inplace::cover(at as usize, (end - at) as usize) {
        crate::inplace::Cover::None => 1,
        // (Patch 18: a hole at the end only, or more mapped after one.)
        crate::inplace::Cover::Holes if crate::inplace::shown_runs(at as usize, (end - at) as usize).len() > 1 => 5,
        crate::inplace::Cover::Holes => 2,
        crate::inplace::Cover::Scattered => 3,
        crate::inplace::Cover::Run(..) => 4,
    }
}

/// A refresh of `[from, to)` of a copy (`Batch::update`): `copied` bytes in
/// `ns` nanoseconds (on one thread).
pub(crate) fn refreshed(copy: &Arc<PerCopy>, from: usize, to: usize, copied: usize, ns: u64) {
    let (copied, range) = (copied as u64, to.saturating_sub(from) as u64);
    add(REFRESHES, 1);
    if copied == 0 {
        add(EMPTY, 1);
    }
    add(CHECKED, range);
    add(COPIED, copied);
    add(UPDATE_NS, ns);
    let size = &BY_SIZE[class(copy.len)];
    size[0].fetch_add(1, Relaxed);
    size[1].fetch_add(copied, Relaxed);
    size[2].fetch_add(ns, Relaxed);
    let ranged = &BY_RANGE[class(range)];
    ranged[0].fetch_add(1, Relaxed);
    ranged[1].fetch_add(copied, Relaxed);
    let place = &BY_PLACE[usize::from(copy.place).min(PLACES - 1)];
    place[0].fetch_add(1, Relaxed);
    // (Patch 18: of a piece, nothing is copied; its MB are the ranges an old
    // copy of its window would have looked at.)
    place[1].fetch_add(if copy.place == PIECE { range } else { copied }, Relaxed);
    place[2].fetch_add(ns, Relaxed);
    if copy.place < IN_PLACE {
        let why = &BY_WHY[copy.why()];
        why[0].fetch_add(copied, Relaxed);
        why[1].fetch_add(ns, Relaxed);
    }
    let sources = copy.sources.load(Relaxed);
    if sources == 0 {
        BY_SOURCE[SOURCES][0].fetch_add(copied, Relaxed);
        BY_SOURCE[SOURCES][1].fetch_add(ns, Relaxed);
    } else {
        for (i, source) in BY_SOURCE.iter().take(SOURCES).enumerate() {
            if sources >> i & 1 != 0 {
                source[0].fetch_add(copied, Relaxed);
                source[1].fetch_add(ns, Relaxed);
            }
        }
    }
    copy.c[0].fetch_add(1, Relaxed);
    copy.c[1].fetch_add(copied, Relaxed);
    copy.c[2].fetch_add(ns, Relaxed);
    copy.touch();
}

/// `copy_stale`'s runs (from, to, known), before (`parted` false) and after
/// they are cut to their written parts.
pub(crate) fn runs(runs: &[(usize, usize, bool)], parted: bool) {
    let (mut first, mut known) = (0u64, 0u64);
    for &(from, to, k) in runs {
        let n = to.saturating_sub(from) as u64;
        if k {
            known += n;
        } else {
            first += n;
        }
    }
    if parted {
        add(PARTS_BYTES, known);
    } else {
        add(FIRST_BYTES, first);
        add(KNOWN_BYTES, known);
    }
}

/// Before `held` (the copy's CPU side of title memory at `from`) is
/// written over: how much of title memory there is the same already.
/// Reads title memory once more (the time is counted apart, `CMP_NS`).
pub(crate) fn compare(copy: &PerCopy, from: usize, held: &[u8]) {
    thread_local! {
        static TITLE: std::cell::RefCell<Vec<u8>> = const { std::cell::RefCell::new(Vec::new()) };
    }
    const CHUNK: usize = 64 << 10;
    const PIECE: usize = 4 << 10;
    let started = std::time::Instant::now();
    let (mut same, mut differ, mut words, mut unread) = (0u64, 0u64, 0u64, 0u64);
    TITLE.with_borrow_mut(|title| {
        title.resize(CHUNK, 0);
        let mut at = 0;
        while at < held.len() {
            let n = CHUNK.min(held.len() - at);
            let now = &mut title[..n];
            if crate::host::read_into((from + at) as *const u8, now) {
                for (a, b) in now.chunks(PIECE).zip(held[at..at + n].chunks(PIECE)) {
                    if a == b {
                        same += a.len() as u64;
                    } else {
                        differ += a.len() as u64;
                        words += differing(a, b);
                    }
                }
            } else {
                unread += n as u64;
            }
            at += n;
        }
    });
    compared(copy, same + differ, same, differ, words);
    add(UNREAD_BYTES, unread);
    add(CMP_NS, started.elapsed().as_nanos() as u64);
}

/// Bytes of `a` in 8-byte words (and the tail) that differ from `b`'s.
fn differing(a: &[u8], b: &[u8]) -> u64 {
    let mut n = 0u64;
    let (mut x, mut y) = (a.chunks_exact(8), b.chunks_exact(8));
    for (p, q) in (&mut x).zip(&mut y) {
        if p != q {
            n += 8;
        }
    }
    if x.remainder() != y.remainder() {
        n += x.remainder().len() as u64;
    }
    n
}

/// Bytes compared (by us, or by the copy's own compare: copies in the
/// card's memory that send only changes, pages a landing may have written):
/// in all, the same, in pieces that differ, in words that differ.
pub(crate) fn compared(copy: &PerCopy, total: u64, same: u64, differ: u64, words: u64) {
    add(CMP_BYTES, total);
    add(SAME_BYTES, same);
    add(DIFF_BYTES, differ);
    add(WORD_BYTES, words);
    copy.c[3].fetch_add(total, Relaxed);
    copy.c[4].fetch_add(same, Relaxed);
}

/// The line, every 5 s with the counters line, over `frames` frames.
pub(crate) fn line(frames: f64) {
    let frames = frames.max(1.0);
    let n: [u64; COUNT] = std::array::from_fn(|i| N[i].swap(0, Relaxed));
    let size: [[u64; 3]; CLASSES] = std::array::from_fn(|i| std::array::from_fn(|j| BY_SIZE[i][j].swap(0, Relaxed)));
    let range: [[u64; 2]; CLASSES] = std::array::from_fn(|i| std::array::from_fn(|j| BY_RANGE[i][j].swap(0, Relaxed)));
    let place: [[u64; 3]; PLACES] = std::array::from_fn(|i| std::array::from_fn(|j| BY_PLACE[i][j].swap(0, Relaxed)));
    let why: [[u64; 2]; WHYS] = std::array::from_fn(|i| std::array::from_fn(|j| BY_WHY[i][j].swap(0, Relaxed)));
    let source: [[u64; 2]; SOURCES + 1] = std::array::from_fn(|i| std::array::from_fn(|j| BY_SOURCE[i][j].swap(0, Relaxed)));
    // A new window; the copies of the one ending, with their counters.
    EPOCH.fetch_add(1, Relaxed);
    let touched = std::mem::take(&mut *TOUCHED.lock().unwrap_or_else(|e| e.into_inner()));
    if !on() && n[REFRESHES] == 0 && touched.is_empty() {
        return;
    }
    let mb = |bytes: u64| bytes as f64 / 1e6 / frames;
    let ms = |ns: u64| ns as f64 / 1e6 / frames;
    let per = |count: u64| count as f64 / frames;
    let pct = |part: u64, all: u64| if all == 0 { 0.0 } else { 100.0 * part as f64 / all as f64 };
    let mut s = String::with_capacity(4096);
    let _ = write!(
        s,
        "copy stats (VICTORY_COPY_STATS, patch 17) per frame over {frames:.0} frames: {:.0} refreshes ({:.0} copied nothing) \
         over {:.1} MB of ranges, {:.2} MB copied, {:.2} ms (threads summed); inside them: asking the watch/guards {:.2} ms, \
         copy_stale {:.2} ms of which take_all {:.2} ms (so the page walk {:.2} ms), copying {:.2} ms for {:.2} MB, \
         card side only (not copied here) {:.2} MB, whole for want of a watch {:.2} MB; pages never taken or held in part \
         {:.2} MB, written since {:.2} MB, cut to written 4 KiB parts {:.2} MB",
        per(n[REFRESHES]),
        per(n[EMPTY]),
        mb(n[CHECKED]),
        mb(n[COPIED]),
        ms(n[UPDATE_NS]),
        ms(n[ASK_NS]),
        ms(n[STALE_NS]),
        ms(n[TAKE_NS]),
        ms(n[STALE_NS].saturating_sub(n[TAKE_NS])),
        ms(n[COPY_NS]),
        mb(n[COPY_BYTES]),
        mb(n[DIRECT_BYTES]),
        mb(n[WHOLE_BYTES]),
        mb(n[FIRST_BYTES]),
        mb(n[KNOWN_BYTES]),
        mb(n[PARTS_BYTES]),
    );
    let _ = write!(
        s,
        "; compared {:.2} MB: the same {:.2} MB ({:.0}%), in 4 KiB pieces that differ {:.2} MB, of them 8-byte words that differ \
         {:.3} MB; not readable {:.2} MB; our compare {:.2} ms (in the ms above; =2 leaves it out)",
        mb(n[CMP_BYTES]),
        mb(n[SAME_BYTES]),
        pct(n[SAME_BYTES], n[CMP_BYTES]),
        mb(n[DIFF_BYTES]),
        mb(n[WORD_BYTES]),
        mb(n[UNREAD_BYTES]),
        ms(n[CMP_NS]),
    );
    s.push_str("; by buffer size (refreshes/MB/ms)");
    for (i, c) in size.iter().enumerate() {
        let _ = write!(s, " {} {:.0}/{:.2}/{:.2}", CLASS_NAMES[i], per(c[0]), mb(c[1]), ms(c[2]));
    }
    s.push_str("; by range size (refreshes/MB)");
    for (i, c) in range.iter().enumerate() {
        let _ = write!(s, " {} {:.0}/{:.2}", CLASS_NAMES[i], per(c[0]), mb(c[1]));
    }
    s.push_str("; by copy (refreshes/MB/ms)");
    for (i, c) in place.iter().enumerate() {
        let _ = write!(s, "{} {}: {:.0}/{:.2}/{:.2}", if i == 0 { "" } else { "," }, PLACE_NAMES[i], per(c[0]), mb(c[1]), ms(c[2]));
    }
    s.push_str("; by what bound it (MB/ms, a buffer under each)");
    for (i, c) in source.iter().enumerate() {
        if c[0] == 0 && c[1] == 0 {
            continue;
        }
        let name = SOURCE_NAMES.get(i).copied().unwrap_or("nothing noted");
        let _ = write!(s, " {name} {:.2}/{:.2}", mb(c[0]), ms(c[1]));
    }
    s.push_str("; not in place because (MB/ms)");
    for (i, c) in why.iter().enumerate() {
        let _ = write!(s, "{} {}: {:.2}/{:.2}", if i == 0 { "" } else { "," }, WHY_NAMES[i], mb(c[0]), ms(c[1]));
    }
    // Per buffer: refreshes a frame, and the five that copied the most.
    struct Row {
        copy: Arc<PerCopy>,
        c: [u64; 5],
    }
    let mut rows: Vec<Row> = touched
        .into_iter()
        .map(|copy| {
            let c = std::array::from_fn(|i| copy.c[i].swap(0, Relaxed));
            Row { copy, c }
        })
        .filter(|row| row.c[0] != 0)
        .collect();
    let refreshes: u64 = rows.iter().map(|row| row.c[0]).sum();
    // Buffers by refreshes a frame: up to 1, 1-2, 2-4, more; and their bytes.
    let mut rates = [[0u64; 2]; 4];
    for row in &rows {
        let rate = row.c[0] as f64 / frames;
        let k = if rate <= 1.0 {
            0
        } else if rate <= 2.0 {
            1
        } else if rate <= 4.0 {
            2
        } else {
            3
        };
        rates[k][0] += 1;
        rates[k][1] += row.c[1];
    }
    let _ = write!(
        s,
        "; buffers refreshed in the 5 s: {} ({:.1} refreshes each over the 5 s); by refreshes a frame (buffers/MB a frame): \
         up to 1 {}/{:.2}, 1-2 {}/{:.2}, 2-4 {}/{:.2}, over 4 {}/{:.2}",
        rows.len(),
        refreshes as f64 / rows.len().max(1) as f64,
        rates[0][0],
        mb(rates[0][1]),
        rates[1][0],
        mb(rates[1][1]),
        rates[2][0],
        mb(rates[2][1]),
        rates[3][0],
        mb(rates[3][1]),
    );
    rows.sort_unstable_by(|a, b| b.c[1].cmp(&a.c[1]));
    s.push_str("; top 5 by bytes (copy start+MB kind why [bound as] refreshes/MB/ms a frame, same %)");
    for row in rows.iter().take(5) {
        let copy = &row.copy;
        let sources = copy.sources.load(Relaxed);
        let letters: String = (0..SOURCES).filter(|i| sources >> i & 1 != 0).map(|i| SOURCE_LETTERS[i]).collect();
        let why = if copy.place >= IN_PLACE { "-" } else { WHY_SHORT[copy.why()] };
        let same = if row.c[3] == 0 { "-".to_string() } else { format!("{:.0}%", pct(row.c[4], row.c[3])) };
        let _ = write!(
            s,
            " #{} {:#x}+{:.1}MB {} {} [{}] {:.1}/{:.2}/{:.2} {};",
            copy.id,
            copy.start,
            copy.len as f64 / f64::from(1u32 << 20),
            PLACE_SHORT[usize::from(copy.place).min(PLACES - 1)],
            why,
            letters,
            per(row.c[0]),
            mb(row.c[1]),
            ms(row.c[2]),
            same,
        );
    }
    let _ = write!(
        s,
        " the rest of the frame line's copies (submitting thread, wall ms): refreshes in front {:.2} (with {:.2} ms of texture \
         refreshes, threads summed, moved there out of the textures' time), refreshes ahead {:.2}, flushes {:.2} (of them told \
         nothing new {:.2}, asking ahead {:.2}), one copy before shader writes {:.2}, fills {:.2} for {:.2} MB; steps: title \
         copies {:.1} {:.2} MB {:.2} ms, fills {:.1} {:.2} MB {:.2} ms, copies at their place {:.1} {:.2} MB {:.2} ms, fills \
         left to the batch {:.1} {:.2} MB; of the steps' ms, fills and flushes counted already {:.2} (twice in the frame line)",
        ms(n[SPANS_NS]),
        ms(n[SPANS_TEXTURE_NS]),
        ms(n[AHEAD_NS]),
        ms(n[FLUSH_NS]),
        ms(n[RETAIN_NS]),
        ms(n[ASK_AHEAD_NS]),
        ms(n[ONE_NS]),
        ms(n[FILL_NS]),
        mb(n[FILL_BYTES]),
        per(n[STEP_COPY]),
        mb(n[STEP_COPY + 1]),
        ms(n[STEP_COPY + 2]),
        per(n[STEP_FILL]),
        mb(n[STEP_FILL + 1]),
        ms(n[STEP_FILL + 2]),
        per(n[STEP_PLACED]),
        mb(n[STEP_PLACED + 1]),
        ms(n[STEP_PLACED + 2]),
        per(n[STEP_WIDE_FILL]),
        mb(n[STEP_WIDE_FILL + 1]),
        ms(n[NESTED_NS]),
    );
    tracing::info!("{s}");
}
