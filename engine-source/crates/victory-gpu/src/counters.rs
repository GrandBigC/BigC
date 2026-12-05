//! Cheap counters that are always on: plain relaxed atomics, added to on the
//! recording threads and read every 5 s for one `counters:` line after the
//! frame-rate line (`host.rs`, `Meter::emit_window`). They cost nothing to
//! speak of, where the profiler (`phase2_prof`) costs a quarter of the frame.
//! Nothing here changes what is drawn: counting and logging only.
//!
//! Four things are counted: the descriptor tables a draw's `State::tables`
//! goes through (and whether a table missed only because the title put the
//! same records at a new address: the "ring" question of job C); the host
//! buffers made, by kind, with the time their creation took; the draws and
//! dispatches dropped, by reason (job E); and what rode along in a frame
//! longer than 100 ms (pipeline waits, texture bytes, buffers made, drops),
//! logged as a `slow frame:` line, four a second at most.

use std::sync::atomic::{AtomicU32, AtomicU64, Ordering::Relaxed};

/// `State::tables`: calls; groups that needed a snapshot and were looked up;
/// hits done at once (same reader, same write epoch); hits that walked their
/// entries again; misses; slots made on misses (the sum of `n`); misses that
/// found no dynamic slots; misses whose records were made in the list before
/// at another table address, with a constant buffer in the group and
/// without; misses whose `(n, hash)` was known with other records (a hash
/// collision); and clearings of the side map for want of room.
///
/// Then (job C-A, `VICTORY_DIRECT_CBV_TABLES`): misses of groups with a
/// constant buffer (the ones the switch can turn into direct tables);
/// tables with constant buffers bound where the title put them; those bound
/// afresh instead because a constant buffer was not in place, because its
/// title slot could not hold it (outside the host heap, no raw twin, not on
/// 16 bytes, no view), or because the slot's made view is of another host
/// copy than the one its memory has now.
///
/// Then (job C-B, counting only): draws and dispatches bound; those whose
/// bind state (pipeline, heaps, every root argument) equals the draw's
/// before with the list's write epoch unmoved, and with it moved.
pub(crate) static TABLES: [AtomicU64; 19] = [const { AtomicU64::new(0) }; 19];
pub(crate) const T_CALLS: usize = 0;
pub(crate) const T_GROUPS: usize = 1;
pub(crate) const T_HIT_DONE: usize = 2;
pub(crate) const T_HIT_RECHECK: usize = 3;
pub(crate) const T_MISS: usize = 4;
pub(crate) const T_MISS_SLOTS: usize = 5;
pub(crate) const T_ALLOC_FAIL: usize = 6;
pub(crate) const T_RING_CBV: usize = 7;
pub(crate) const T_RING_NO_CBV: usize = 8;
pub(crate) const T_RING_COLLIDE: usize = 9;
pub(crate) const T_RING_CLEARS: usize = 10;
pub(crate) const T_MISS_CBV: usize = 11;
pub(crate) const T_DIRECT_CBV: usize = 12;
pub(crate) const T_DIRECT_NO_PLACE: usize = 13;
pub(crate) const T_DIRECT_NO_SLOT: usize = 14;
pub(crate) const T_DIRECT_STALE: usize = 15;
pub(crate) const T_BINDS: usize = 16;
pub(crate) const T_BIND_SAME: usize = 17;
pub(crate) const T_BIND_SAME_ROOTS: usize = 18;

/// A list's table counts, kept as plain numbers on its `State` and added to
/// [`TABLES`] when the list has run (`State::tables_done`) or is dropped: one
/// atomic add per list instead of one per table on six threads.
#[derive(Default)]
pub(crate) struct TableCounts(pub(crate) [u64; 19]);

impl TableCounts {
    #[inline]
    pub(crate) fn add(&mut self, which: usize, n: u64) {
        self.0[which] += n;
    }

    /// Adds what was counted to [`TABLES`] and starts over.
    pub(crate) fn flush(&mut self) {
        for (i, n) in self.0.iter_mut().enumerate() {
            if *n != 0 {
                TABLES[i].fetch_add(*n, Relaxed);
                *n = 0;
            }
        }
    }
}

/// The ring side map holds this many tables at most before it is cleared
/// (and the clearing counted): a bound on its memory, like `fresh_tables`
/// it keeps its capacity after a clear, so no allocation per draw once warm.
pub(crate) const RING_CAP: usize = 8192;

/// A second hash of a table's record words, with other constants than
/// `RecordHash`, so that a table found under the same `(n, hash)` at another
/// address is a repeat of the same records and not a collision.
pub(crate) fn words_hash(words: &[[u32; 3]]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for [a, b, c] in words {
        for w in [*a, *b, *c] {
            h = (h ^ u64::from(w)).wrapping_mul(0x0000_0100_0000_01b3);
            h ^= h >> 29;
        }
    }
    h
}

/// Host buffers made since the last line, by kind: count, bytes and the
/// microseconds their creation (resource, residency, mapping) took.
pub(crate) static BUFFERS: [[AtomicU64; 3]; 4] = [const { [const { AtomicU64::new(0) }; 3] }; 4];
pub(crate) const B_UPLOAD: usize = 0;
pub(crate) const B_SHARED: usize = 1;
pub(crate) const B_CARD: usize = 2;
pub(crate) const B_UAV: usize = 3;
const BUFFER_KINDS: [&str; 4] = ["upload", "shared", "card", "uav"];

/// Counts a buffer of `kind` made, of `bytes`, in `us` microseconds.
pub(crate) fn buffer_made(kind: usize, bytes: u64, us: u64) {
    BUFFERS[kind][0].fetch_add(1, Relaxed);
    BUFFERS[kind][1].fetch_add(bytes, Relaxed);
    BUFFERS[kind][2].fetch_add(us, Relaxed);
    FRAME[F_BUFFERS].fetch_add(1, Relaxed);
    FRAME[F_BUFFER_US].fetch_add(us, Relaxed);
}

/// The buffer pools of `host.rs` (`VICTORY_BUFFER_POOL`): takes served from
/// the pool and takes that made a buffer, for a list's budget words in
/// memory the CPU maps, for their copy in the card's memory, and for the
/// scratch buffers of batched clamps. Counted whether or not the switch is
/// on, so a run without it shows what it would have served.
pub(crate) static POOL: [AtomicU64; 6] = [const { AtomicU64::new(0) }; 6];
pub(crate) const P_BUDGET_HIT: usize = 0;
pub(crate) const P_BUDGET_MISS: usize = 1;
pub(crate) const P_CARD_HIT: usize = 2;
pub(crate) const P_CARD_MISS: usize = 3;
pub(crate) const P_BATCH_HIT: usize = 4;
pub(crate) const P_BATCH_MISS: usize = 5;

/// One more take of `which` kind.
pub(crate) fn pool(which: usize) {
    POOL[which].fetch_add(1, Relaxed);
}

/// Why a draw, mesh dispatch or dispatch was not recorded on the host.
/// One counter each; the order is the `drops` text's.
pub(crate) static DROPS: [AtomicU64; 13] = [const { AtomicU64::new(0) }; 13];
pub(crate) const D_SKIPPED: usize = 0;
pub(crate) const D_PIPELINE_PENDING: usize = 1;
pub(crate) const D_PIPELINE_FAILED: usize = 2;
pub(crate) const D_KIND: usize = 3;
pub(crate) const D_DEPTH_TARGET: usize = 4;
pub(crate) const D_NO_SLOTS: usize = 5;
pub(crate) const D_MEMORY_VIEWS: usize = 6;
pub(crate) const D_ROOT_SRV: usize = 7;
pub(crate) const D_NO_INDEX: usize = 8;
pub(crate) const D_RECTS: usize = 9;
pub(crate) const D_MESH: usize = 10;
pub(crate) const D_BUILDER: usize = 11;
pub(crate) const D_INDIRECT_ARGS: usize = 12;
const DROP_NAMES: [&str; 13] = [
    "skipped",
    "pipeline_pending",
    "pipeline_failed",
    "kind",
    "depth_target",
    "no_slots",
    "memory_views",
    "root_srv",
    "no_index",
    "rects",
    "mesh",
    "builder_off",
    "indirect_args",
];

/// What the reason numbers mean, for the `dropped draw:` line.
const DROP_WHY: [&str; 13] = [
    "its shader is in VICTORY_SKIP_PIPELINES",
    "no host pipeline yet (being made, or the frame's wait budget ran out)",
    "no host pipeline (a shader does not translate, or the host refused it)",
    "a pipeline of another kind (compute for a draw, graphics for a dispatch, mesh or not)",
    "the depth target is smaller than the colour target",
    "its descriptor table found no free dynamic slots",
    "a shader reads title memory by address without a view heap to hold its views",
    "a root SRV could not be given a table",
    "its index buffer lies in no host copy",
    "its rectangles could not be expanded",
    "mesh draws are off, or no ID3D12GraphicsCommandList6",
    "a stage of the ray-tracing structure builder, which is off",
    "indirect arguments: outside title buffers, no host signature, or not bounded",
];

/// Counts a drop for reason `why` of the title pipeline `pipeline`, and logs
/// it, four a second at most over all reasons.
pub(crate) fn dropped(why: usize, pipeline: usize) {
    DROPS[why].fetch_add(1, Relaxed);
    FRAME[F_DROPPED].fetch_add(1, Relaxed);
    if !DROP_LIMIT.allow(4) {
        return;
    }
    let hashes = crate::pipeline::shader_hashes(pipeline as crate::object::This);
    tracing::info!(
        "dropped draw: {} ({}), pipeline {pipeline:#x} shaders {hashes}, frame {}",
        DROP_NAMES[why],
        DROP_WHY[why],
        crate::frame::current()
    );
}

/// So many of a line a second, over all threads: the second it counts
/// and how many it let through in it. A race at the turn of a second lets
/// one or two more through: a log line, nothing else.
pub(crate) struct Limit {
    second: AtomicU64,
    used: AtomicU32,
}

impl Limit {
    pub(crate) const fn new() -> Self {
        Limit { second: AtomicU64::new(u64::MAX), used: AtomicU32::new(0) }
    }

    /// Whether one more may go now, `per_second` a second. (The system's
    /// tick, a few nanoseconds: asked at every dropped draw.)
    pub(crate) fn allow(&self, per_second: u32) -> bool {
        let second = crate::host::coarse_ms() / 1000;
        if self.second.load(Relaxed) != second && self.second.swap(second, Relaxed) != second {
            self.used.store(0, Relaxed);
        }
        self.used.fetch_add(1, Relaxed) < per_second
    }
}

static DROP_LIMIT: Limit = Limit::new();
static SLOW_LIMIT: Limit = Limit::new();

/// What rode along in the frame under way, taken at each present:
/// microseconds waited for pipelines (summed over the threads that
/// waited), bytes of title memory read for textures, buffers made and the
/// microseconds that took, draws and dispatches dropped.
static FRAME: [AtomicU64; 5] = [const { AtomicU64::new(0) }; 5];
const F_PIPELINE_US: usize = 0;
const F_TEXTURE_BYTES: usize = 1;
const F_BUFFERS: usize = 2;
const F_BUFFER_US: usize = 3;
const F_DROPPED: usize = 4;

/// Since the last line: microseconds waited for pipelines (summed over
/// threads), frames longer than 100 ms, longer than 250 ms.
static WINDOW: [AtomicU64; 3] = [const { AtomicU64::new(0) }; 3];

/// A thread waited `us` microseconds for a host pipeline (`pipeline::make::wait`).
pub(crate) fn pipeline_waited(us: u64) {
    FRAME[F_PIPELINE_US].fetch_add(us, Relaxed);
    WINDOW[0].fetch_add(us, Relaxed);
}

/// `bytes` of title memory were read for a texture (`texture.rs`, `refresh`).
pub(crate) fn texture_read(bytes: u64) {
    FRAME[F_TEXTURE_BYTES].fetch_add(bytes, Relaxed);
}

/// Textures the card had no room for, by what became of them (job E, the
/// foxhound port): slots whose copy went into free space of a card block
/// (`VICTORY_PC_HOLES`), into the PC's memory (`VICTORY_TEXTURES_IN_PC`),
/// and slots that went on showing their old view instead of nothing
/// (`VICTORY_SHOWN_WHEN_FULL`). Since the last line.
pub(crate) static TEXTURES: [AtomicU64; 3] = [const { AtomicU64::new(0) }; 3];
pub(crate) const X_IN_HOLES: usize = 0;
pub(crate) const X_IN_PC: usize = 1;
pub(crate) const X_NULLS_AVOIDED: usize = 2;

/// The texture part of the line: what the no-room fallbacks did since the
/// last line (`holes` placed/none from `pool::texture_in_holes`, `real_no`
/// = room refused by `VICTORY_ROOM_REAL`, `in_pc` made, `back` let go to be
/// made on the card again), and what stands now (`in_pc alive`, the PC's
/// blocks, the reserve kept for targets).
#[cfg(windows)]
fn textures_text() -> String {
    static LAST: [AtomicU64; 8] = [const { AtomicU64::new(0) }; 8];
    let since = |i: usize, total: u64| total.saturating_sub(LAST[i].swap(total, Relaxed));
    let [holes, in_pc, nulls] = [X_IN_HOLES, X_IN_PC, X_NULLS_AVOIDED].map(|i| TEXTURES[i].swap(0, Relaxed));
    let holes_none = since(0, crate::pool::HOLES_USED[1].load(Relaxed));
    let holes_placed = since(1, crate::pool::HOLES_USED[0].load(Relaxed));
    let real_no = since(2, crate::resource::ROOM_REAL[1].load(Relaxed));
    let pc_made = since(3, crate::resource::IN_PC_MADE[0].load(Relaxed));
    let pc_made_mb = since(4, crate::resource::IN_PC_MADE[1].load(Relaxed)) >> 20;
    let back = since(5, crate::resource::IN_PC_BACK[0].load(Relaxed));
    let back_mb = since(6, crate::resource::IN_PC_BACK[1].load(Relaxed)) >> 20;
    let [alive, alive_bytes] = [0, 1].map(|i| crate::resource::IN_PC_ALIVE[i].load(Relaxed));
    format!(
        "; tex holes={holes_placed}/{holes_none} slots_in_holes={holes} real_no={real_no} in_pc made={pc_made}/{pc_made_mb}MB slots_in_pc={in_pc} alive={alive}/{}MB pc_blocks={}MB back={back}/{back_mb}MB nulls_avoided={nulls} targets_kept={}MB",
        alive_bytes >> 20,
        crate::pool::pc_memory_mb(),
        crate::resource::TARGETS_KEPT_NOW.load(Relaxed) >> 20
    )
}

#[cfg(not(windows))]
fn textures_text() -> String {
    String::new()
}

/// The present thread: a frame of `ms` (present to present) with `draws`
/// draws ended. Takes the frame's riders; a frame over 100 ms gets its
/// `slow frame:` line, four a second at most.
pub(crate) fn presented(ms: f64, draws: u64) {
    let [pipeline_us, texture_bytes, buffers, buffer_us, dropped] = [0, 1, 2, 3, 4].map(|i| FRAME[i].swap(0, Relaxed));
    if ms <= 100.0 {
        return;
    }
    WINDOW[1].fetch_add(1, Relaxed);
    if ms > 250.0 {
        WINDOW[2].fetch_add(1, Relaxed);
    }
    if !SLOW_LIMIT.allow(4) {
        return;
    }
    tracing::info!(
        "slow frame: {ms:.1} ms, frame {}: pipeline wait {:.1} ms (summed over threads), textures {:.1} MB, buffers made {buffers} in {:.1} ms, dropped draws {dropped}, draws {draws}",
        crate::frame::current(),
        pipeline_us as f64 / 1e3,
        texture_bytes as f64 / 1e6,
        buffer_us as f64 / 1e3
    );
}

/// The `counters:` line of every 5 s: `frames` frames since the last one,
/// `retired` objects let go since then (`host::retire`, `retire_resource`),
/// `lists` = host lists made since then, dropped since then (not kept for
/// use again: each took its budget buffers with it), and alive now;
/// `spare` = the buffers idle in the pools now (budget words, their card
/// copy, batch scratch). Table and drop counts are per frame; buffers,
/// retirements, pool takes and slow frames are totals over the window.
/// Since the last counters line, of the submitting thread and the thread
/// that sends published submissions (`host::split_send`, `host::off_line`,
/// `watch::first`): microseconds preparing on the line's thread (what the
/// split keeps there); microseconds of the sending half (heaps' records
/// waited for, waiting slots, slots off the line, the lists put on the queue
/// and signalled: on the line's thread without the split, on the sender
/// with it); submissions published; sent; microseconds the sender waited
/// for landings before recording (the compare's result area); microseconds
/// other submissions waited for published ones to be sent; submissions
/// whose slots the sender wrote, and microseconds that took; askings begun
/// beside the first steps, made again whole after a wait for flights, and
/// asked for more; published submissions sent on the line's thread after
/// all (no memory for their bytes).
pub(crate) static SPLIT: [AtomicU64; 12] = [const { AtomicU64::new(0) }; 12];
pub(crate) const S_PREP_US: usize = 0;
pub(crate) const S_SEND_US: usize = 1;
pub(crate) const S_PUBLISHED: usize = 2;
pub(crate) const S_SENT: usize = 3;
pub(crate) const S_SEND_WAIT_LAND_US: usize = 4;
pub(crate) const S_WAIT_SENT_US: usize = 5;
pub(crate) const S_SLOTS_OFF: usize = 6;
pub(crate) const S_SLOTS_US: usize = 7;
pub(crate) const S_ASK_FIRST: usize = 8;
pub(crate) const S_ASK_AGAIN: usize = 9;
pub(crate) const S_ASK_MORE: usize = 10;
pub(crate) const S_FELL_BACK: usize = 11;

/// Adds `n` to [`SPLIT`]'s `which`.
#[inline]
pub(crate) fn split(which: usize, n: u64) {
    SPLIT[which].fetch_add(n, Relaxed);
}

/// Job R: what the refreshes of host copies cost, since the last counters
/// line (all threads together; the frame line's "copies" ms is the wall
/// time of the same work). Refreshes done (`host::Batch::update`), and the
/// microseconds they took summed over threads; refreshes told to copy
/// nothing without asking anything (`Shadow::nothing_new`); ranges that
/// asked the write watch or the guards (`Shadow::update_free`), the bytes
/// they covered, and the 64 KiB pages walked for them (`copy_stale`);
/// ranges copied whole for want of a watch; bytes copied in all. Then the
/// kernel's askings (`watch::kernel_written`, `GetWriteWatch`): calls,
/// nanoseconds, 4 KiB pages found written. Then `Shadow::merge_under_writes`
/// (title bytes put in under flights' writes): calls, nanoseconds. Then of
/// copies in the card's memory refreshed by comparing (`Shadow::take`):
/// bytes compared, bytes found changed, changed runs. Then (the switches of
/// job R): looks at a copy's ranges that the 64-slot memo answered where the
/// two slots did not (`VICTORY_RANGE_MEMO`, `Shadow::ranged`), and 1 MiB
/// blocks of the journal passed over by their maximum instead of walked
/// (`VICTORY_NOTE_BLOCKS`, `watch::unwritten_by_blocks`).
pub(crate) static REFRESH: [AtomicU64; 18] = [const { AtomicU64::new(0) }; 18];
pub(crate) const R_UPDATES: usize = 0;
pub(crate) const R_UPDATE_US: usize = 1;
pub(crate) const R_SKIPPED: usize = 2;
pub(crate) const R_ASKED: usize = 3;
pub(crate) const R_CHECKED_BYTES: usize = 4;
pub(crate) const R_PAGES: usize = 5;
pub(crate) const R_WHOLE: usize = 6;
pub(crate) const R_COPIED_BYTES: usize = 7;
pub(crate) const R_WW_CALLS: usize = 8;
pub(crate) const R_WW_NS: usize = 9;
pub(crate) const R_WW_PAGES: usize = 10;
pub(crate) const R_MERGE_CALLS: usize = 11;
pub(crate) const R_MERGE_NS: usize = 12;
pub(crate) const R_CARD_CMP_BYTES: usize = 13;
pub(crate) const R_CARD_CHANGED_BYTES: usize = 14;
pub(crate) const R_CARD_RUNS: usize = 15;
pub(crate) const R_MEMO_HITS: usize = 16;
pub(crate) const R_BLOCK_SKIPS: usize = 17;

/// Adds `n` to [`REFRESH`]'s `which`.
#[inline]
pub(crate) fn refresh(which: usize, n: u64) {
    REFRESH[which].fetch_add(n, Relaxed);
}

/// Adds the nanoseconds since it was made to [`REFRESH`]'s `which` when
/// dropped, and one to `calls`: for functions with several returns.
pub(crate) struct Timed {
    which: usize,
    calls: usize,
    since: std::time::Instant,
}

impl Timed {
    pub(crate) fn new(which: usize, calls: usize) -> Timed {
        Timed { which, calls, since: std::time::Instant::now() }
    }
}

impl Drop for Timed {
    fn drop(&mut self) {
        REFRESH[self.which].fetch_add(self.since.elapsed().as_nanos() as u64, Relaxed);
        REFRESH[self.calls].fetch_add(1, Relaxed);
    }
}

/// Patches 28-34 (the final-release fixes, each behind its own switch,
/// default off): what each one saw and did since the last line, as plain
/// totals (not per frame: most are rare). Counted whether the switch is on
/// or off, so that an A/B shows both what the condition occurred and what
/// the fix did about it. Every index is named below; `fixes_text` prints
/// only the counters that are not zero, so the line stays short.
pub(crate) static FIXES: [AtomicU64; 20] = [const { AtomicU64::new(0) }; 20];
/// Patch 28 `VICTORY_PLACED_BY_VIEW`: placed buffer views whose resource
/// description has no width, whose view has elements (made by the view's
/// range with the switch on) and has none (null either way); and those the
/// switch made views of instead of null ("saved").
pub(crate) const X_PBV_WITH: usize = 0;
pub(crate) const X_PBV_WITHOUT: usize = 1;
pub(crate) const X_PBV_SAVED: usize = 2;
/// Patch 29 decals step 1: bake draws recognised by the four hashes known
/// before; bake draws recognised only by the program's name or the four
/// hashes found 2026-12-05 (`VICTORY_BAKE_BY_NAME=1` gives these the pre-bake
/// texture pass too); during a bake's pass, texture uploads refused for want
/// of card room and slots given the neutral stand-in (a source baked as
/// nothing); and placed views found at a host-written texture's address
/// with another description (the alias detector, `texture::host_written`).
pub(crate) const X_BAKE_KNOWN: usize = 3;
pub(crate) const X_BAKE_NAMED: usize = 4;
pub(crate) const X_BAKE_REFUSED: usize = 5;
pub(crate) const X_BAKE_NEUTRAL: usize = 6;
pub(crate) const X_ALIAS_PAIRS: usize = 7;
/// Patch 30 `VICTORY_WINDOW_SPARE_MB`: windows' shared buffers kept at their
/// drop for the next window of that length, and windows made from a kept
/// one instead of a new `CreateCommittedResource` (the `buffers/window
/// shared=` count beside it keeps counting the ones made anew).
pub(crate) const X_WINDOW_KEPT: usize = 8;
pub(crate) const X_WINDOW_SPARED: usize = 9;
/// Patch 32: waits for landings given up with nothing left to land
/// (`VICTORY_RELAY_IDLE_GIVEUP`); partly mapped textures read again the
/// next frame because the guards saw a write (`VICTORY_PARTIAL_WRITTEN`),
/// and those that would have been (the switch off).
pub(crate) const X_RELAY_GIVEUP: usize = 10;
pub(crate) const X_PARTIAL_SOON: usize = 11;
pub(crate) const X_PARTIAL_WOULD: usize = 12;
/// Patch 33 (counting only, the gates of two ReVIctory cac3d3c fixes not
/// ported yet): views of the title's CPU occlusion image (128x72 R32_FLOAT)
/// given the gray stand-in because its texture was not there
/// (`VICTORY_OCCLUSION_FAR` would give a far depth: gray reads as an
/// occluder nearer than anything, the whole scene culled for a frame);
/// descriptor tables with unordered access views, not indexed, under 256
/// slots, and those of them bound in place and not copied when recorded
/// (`VICTORY_SNAPSHOT_UAV_TABLES` would copy them: a culling pass writing
/// into the next frame's buffer).
pub(crate) const X_OCCLUSION_STANDIN: usize = 13;
pub(crate) const X_UAV_TABLES: usize = 14;
pub(crate) const X_UAV_TABLES_UNSNAPPED: usize = 15;
/// Patch 34 `VICTORY_PLACED_COPIED`: copies into a title texture made into
/// the textures of views placed over it too (`twin_copies`), copies left
/// out because the view's host copy does not hold the level or is laid out
/// otherwise, and twins found with the switch off (what it would copy).
pub(crate) const X_TWIN_COPIES: usize = 16;
pub(crate) const X_TWIN_LEFT_OUT: usize = 17;
pub(crate) const X_TWIN_WOULD: usize = 18;
const FIX_NAMES: [&str; 20] = [
    "pbv_with", "pbv_without", "pbv_saved", "bake_known", "bake_named", "bake_refused", "bake_neutral", "alias_pairs", "win_kept", "win_spared",
    "relay_giveup", "partial_soon", "partial_would", "occl_standin", "uav_tables", "uav_unsnapped", "twin_copies", "twin_left_out", "twin_would", "",
];

/// Adds `n` to [`FIXES`]'s `which`.
#[inline]
pub(crate) fn fix(which: usize, n: u64) {
    FIXES[which].fetch_add(n, Relaxed);
}

/// The fixes part of the line (see [`FIXES`]): only what was counted.
fn fixes_text() -> String {
    let mut text = String::new();
    for (i, name) in FIX_NAMES.iter().enumerate() {
        let n = FIXES[i].swap(0, Relaxed);
        if n != 0 && !name.is_empty() {
            if text.is_empty() {
                text.push_str("; fixes/5s");
            }
            text.push_str(&format!(" {name}={n}"));
        }
    }
    text
}

/// The refresh part of the line (see [`REFRESH`]), per frame.
fn refresh_text(frames: f64) -> String {
    let r: Vec<f64> = (0..REFRESH.len()).map(|i| REFRESH[i].swap(0, Relaxed) as f64 / frames).collect();
    let mb = |i: usize| r[i] / (1 << 20) as f64;
    format!(
        "; refresh/frame upd={:.0} skip={:.0} memo={:.0} blocks_skipped={:.0} asked={:.0} whole={:.0} chk_MB={:.1} pages={:.0} cp_MB={:.2} upd_ms_threads={:.1} ww={:.0}/{:.2}ms/{:.0}pg merge={:.1}/{:.2}ms card_cmp_MB={:.2} card_up_MB={:.3} runs={:.0}",
        r[R_UPDATES],
        r[R_SKIPPED],
        r[R_MEMO_HITS],
        r[R_BLOCK_SKIPS],
        r[R_ASKED],
        r[R_WHOLE],
        mb(R_CHECKED_BYTES),
        r[R_PAGES],
        mb(R_COPIED_BYTES),
        r[R_UPDATE_US] / 1e3,
        r[R_WW_CALLS],
        r[R_WW_NS] / 1e6,
        r[R_WW_PAGES],
        r[R_MERGE_CALLS],
        r[R_MERGE_NS] / 1e6,
        mb(R_CARD_CMP_BYTES),
        mb(R_CARD_CHANGED_BYTES),
        r[R_CARD_RUNS],
    )
}

pub(crate) fn line(frames: f64, retired: u64, lists: [u64; 3], spare: [usize; 3]) {
    let frames = frames.max(1.0);
    let s: Vec<u64> = (0..SPLIT.len()).map(|i| SPLIT[i].swap(0, Relaxed)).collect();
    let per_frame_ms = |i: usize| s[i] as f64 / 1e3 / frames;
    let per_frame = |i: usize| s[i] as f64 / frames;
    let p: Vec<u64> = (0..POOL.len()).map(|i| POOL[i].swap(0, Relaxed)).collect();
    let t: Vec<f64> = (0..TABLES.len()).map(|i| TABLES[i].swap(0, Relaxed) as f64 / frames).collect();
    let mut buffers = String::new();
    for (kind, name) in BUFFER_KINDS.iter().enumerate() {
        let [n, bytes, us] = [0, 1, 2].map(|i| BUFFERS[kind][i].swap(0, Relaxed));
        buffers.push_str(&format!(" {name}={n}/{}KB/{:.1}ms", bytes >> 10, us as f64 / 1e3));
    }
    let mut drops = String::new();
    let mut all = 0.0;
    for (why, name) in DROP_NAMES.iter().enumerate() {
        let n = DROPS[why].swap(0, Relaxed) as f64 / frames;
        all += n;
        drops.push_str(&format!(" {name}={n:.1}"));
    }
    let [pipeline_us, over100, over250] = [0, 1, 2].map(|i| WINDOW[i].swap(0, Relaxed));
    let textures = textures_text();
    let refresh = refresh_text(frames);
    let fixes = fixes_text();
    tracing::info!(
        "counters: frames={frames:.0}; tables/frame calls={:.0} groups={:.0} hit_done={:.0} hit_recheck={:.0} miss={:.0} miss_cbv={:.0} miss_slots={:.0} alloc_fail={:.1} ring_cbv={:.0} ring_nocbv={:.0} ring_collide={:.1} ring_clears={:.2} direct_cbv={:.0} direct_no=place/slot/stale={:.0}/{:.0}/{:.0}; binds/frame={:.0} same={:.0} same_roots={:.0}; buffers/window{buffers} retired={retired}; lists made={} dropped={} alive={}; pool budget hit/miss={}/{} card={}/{} batch={}/{} spare={}/{}/{}; drops/frame all={all:.1}{drops}; slow over100={over100} over250={over250} pipeline_wait_ms/frame={:.2}; split/frame prep_ms={:.1} send_ms={:.1} published={:.1} sent={:.1} send_wait_land_ms={:.2} wait_sent_ms={:.2} slots_off={:.1} slots_ms={:.2} ask_first={:.1} again={:.1} more={:.1} fell_back={}{textures}{refresh}{fixes}",
        t[T_CALLS],
        t[T_GROUPS],
        t[T_HIT_DONE],
        t[T_HIT_RECHECK],
        t[T_MISS],
        t[T_MISS_CBV],
        t[T_MISS_SLOTS],
        t[T_ALLOC_FAIL],
        t[T_RING_CBV],
        t[T_RING_NO_CBV],
        t[T_RING_COLLIDE],
        t[T_RING_CLEARS],
        t[T_DIRECT_CBV],
        t[T_DIRECT_NO_PLACE],
        t[T_DIRECT_NO_SLOT],
        t[T_DIRECT_STALE],
        t[T_BINDS],
        t[T_BIND_SAME],
        t[T_BIND_SAME_ROOTS],
        lists[0],
        lists[1],
        lists[2],
        p[P_BUDGET_HIT],
        p[P_BUDGET_MISS],
        p[P_CARD_HIT],
        p[P_CARD_MISS],
        p[P_BATCH_HIT],
        p[P_BATCH_MISS],
        spare[0],
        spare[1],
        spare[2],
        pipeline_us as f64 / 1e3 / frames,
        per_frame_ms(S_PREP_US),
        per_frame_ms(S_SEND_US),
        per_frame(S_PUBLISHED),
        per_frame(S_SENT),
        per_frame_ms(S_SEND_WAIT_LAND_US),
        per_frame_ms(S_WAIT_SENT_US),
        per_frame(S_SLOTS_OFF),
        per_frame_ms(S_SLOTS_US),
        per_frame(S_ASK_FIRST),
        per_frame(S_ASK_AGAIN),
        per_frame(S_ASK_MORE),
        s[S_FELL_BACK]
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn table_counts_flush_into_the_statics_and_start_over() {
        let mut c = TableCounts::default();
        c.add(T_MISS, 3);
        c.add(T_MISS_SLOTS, 7);
        let before = TABLES[T_MISS].load(Relaxed);
        c.flush();
        assert!(TABLES[T_MISS].load(Relaxed) >= before + 3);
        assert_eq!(c.0, [0; 19]);
    }

    #[test]
    fn the_words_hash_tells_records_apart() {
        let a = words_hash(&[[1, 2, 3], [4, 5, 6]]);
        let b = words_hash(&[[1, 2, 3], [4, 5, 7]]);
        let c = words_hash(&[[1, 2, 3]]);
        assert_ne!(a, b);
        assert_ne!(a, c);
        assert_eq!(a, words_hash(&[[1, 2, 3], [4, 5, 6]]));
    }

    #[test]
    fn a_limit_lets_so_many_through() {
        let limit = Limit::new();
        // (Up to twice as many if the second turns over meanwhile.)
        let through = (0..10).filter(|_| limit.allow(4)).count();
        assert!((4..=8).contains(&through), "{through}");
    }
}
