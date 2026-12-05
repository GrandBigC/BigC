//! Clocks and a temperature for the `vice` panel (`VICTORY_PANEL_SENSORS`;
//! off by default): `1` reads the processor's clock from the system's
//! performance counters (`pdh.dll`, what Task Manager shows); `2` also the
//! card's temperature, clocks and load from AMD's driver library
//! (`atiadlxx.dll` in System32, the readings HWiNFO shows), when there is
//! one. A thread of its own reads them once a second while the panel is
//! shown and the panel takes the latest, so the frame never waits. What
//! cannot be read is left out of the box, never shown as 0.

use std::ffi::{CStr, c_void};
use std::sync::atomic::Ordering;
use std::sync::{Mutex, OnceLock};
use std::time::Duration;

use windows_sys::Win32::System::LibraryLoader::{GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW};

/// The latest readings; `None` where there is none.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) struct Readings {
    pub(super) cpu_mhz: Option<u32>,
    pub(super) gpu_temp_c: Option<u32>,
    pub(super) gpu_mhz: Option<u32>,
    pub(super) mem_mhz: Option<u32>,
    pub(super) gpu_load: Option<u32>,
}

static LATEST: Mutex<Readings> =
    Mutex::new(Readings { cpu_mhz: None, gpu_temp_c: None, gpu_mhz: None, mem_mhz: None, gpu_load: None });

/// What is asked for (`VICTORY_PANEL_SENSORS=1|2`), read once.
pub(super) fn level() -> u8 {
    static LEVEL: OnceLock<u8> = OnceLock::new();
    *LEVEL.get_or_init(|| match std::env::var("VICTORY_PANEL_SENSORS").as_deref().map(str::trim) {
        Ok("1") => 1,
        Ok("2") => 2,
        _ => 0,
    })
}

pub(super) fn latest() -> Readings {
    *LATEST.lock().unwrap_or_else(|e| e.into_inner())
}

/// Starts the reading thread, once; nothing when not asked for.
pub(super) fn start() {
    static STARTED: OnceLock<()> = OnceLock::new();
    STARTED.get_or_init(|| {
        let level = level();
        if level == 0 {
            return;
        }
        let spawned = std::thread::Builder::new().name("panel sensors".into()).spawn(move || run(level));
        if let Err(err) = spawned {
            tracing::warn!(%err, "panel: the sensors thread did not start");
        }
    });
}

fn run(level: u8) {
    // SAFETY: the libraries and handles are this thread's alone.
    let mut cpu = unsafe { Cpu::open() };
    let mut gpu = if level >= 2 { unsafe { Gpu::open() } } else { None };
    tracing::info!(
        "panel sensors: processor clock {}, card readings {}",
        if cpu.is_some() { "from the performance counters" } else { "not available" },
        match (level >= 2, gpu.is_some()) {
            (false, _) => "not asked for",
            (true, true) => "from the AMD driver library",
            (true, false) => "not available (no AMD driver library, or no card it knows)",
        }
    );
    loop {
        if super::shown().load(Ordering::Relaxed) {
            let mut r = Readings::default();
            if let Some(cpu) = cpu.as_mut() {
                // SAFETY: an open query of ours.
                r.cpu_mhz = unsafe { cpu.read() };
            }
            if let Some(gpu) = gpu.as_mut() {
                // SAFETY: a live context and a buffer with room.
                unsafe { gpu.read(&mut r) };
            }
            *LATEST.lock().unwrap_or_else(|e| e.into_inner()) = r;
        }
        std::thread::sleep(Duration::from_secs(1));
    }
}

/// A system library, loaded from System32 only, never unloaded.
struct Lib(*mut c_void);

impl Lib {
    fn load(name: &str) -> Option<Lib> {
        let wide: Vec<u16> = name.encode_utf16().chain([0]).collect();
        // SAFETY: a NUL-terminated name; System32 only.
        let module = unsafe { LoadLibraryExW(wide.as_ptr(), std::ptr::null_mut(), LOAD_LIBRARY_SEARCH_SYSTEM32) };
        (!module.is_null()).then_some(Lib(module))
    }

    /// The export `name` as a function of type `T` (a function pointer).
    ///
    /// # Safety
    /// `T` must be the export's true signature.
    unsafe fn sym<T: Copy>(&self, name: &CStr) -> Option<T> {
        // SAFETY: a loaded module and a NUL-terminated name; the caller
        // vouches for the type.
        unsafe {
            let p = GetProcAddress(self.0, name.as_ptr().cast())? as *const c_void;
            Some(std::mem::transmute_copy::<*const c_void, T>(&p))
        }
    }
}

// Performance counters: `\Processor Information(_Total)\% Processor
// Performance` (the clock over the nominal one, in percent) times the
// nominal clock the system notes at boot (`~MHz` in the registry).
type PdhOpen = unsafe extern "system" fn(*const u16, usize, *mut isize) -> i32;
type PdhAdd = unsafe extern "system" fn(isize, *const u16, usize, *mut isize) -> i32;
type PdhCollect = unsafe extern "system" fn(isize) -> i32;
type PdhGet = unsafe extern "system" fn(isize, u32, *mut u32, *mut PdhValue) -> i32;

/// `PDH_FMT_COUNTERVALUE` with its union as a double.
#[repr(C)]
struct PdhValue {
    status: u32,
    _pad: u32,
    value: f64,
}

const PDH_FMT_DOUBLE: u32 = 0x200;

struct Cpu {
    _lib: Lib,
    query: isize,
    counter: isize,
    collect: PdhCollect,
    get: PdhGet,
    nominal_mhz: f64,
}

impl Cpu {
    unsafe fn open() -> Option<Cpu> {
        let nominal_mhz = f64::from(nominal_mhz()?);
        let lib = Lib::load("pdh.dll")?;
        // SAFETY: the documented signatures of these exports.
        unsafe {
            let open: PdhOpen = lib.sym(c"PdhOpenQueryW")?;
            let add: PdhAdd = lib.sym(c"PdhAddEnglishCounterW")?;
            let collect: PdhCollect = lib.sym(c"PdhCollectQueryData")?;
            let get: PdhGet = lib.sym(c"PdhGetFormattedCounterValue")?;
            let mut query = 0isize;
            if open(std::ptr::null(), 0, &mut query) != 0 {
                return None;
            }
            let path: Vec<u16> = "\\Processor Information(_Total)\\% Processor Performance".encode_utf16().chain([0]).collect();
            let mut counter = 0isize;
            if add(query, path.as_ptr(), 0, &mut counter) != 0 {
                return None;
            }
            // A rate needs two samples: the first now.
            let _ = collect(query);
            Some(Cpu { _lib: lib, query, counter, collect, get, nominal_mhz })
        }
    }

    unsafe fn read(&mut self) -> Option<u32> {
        // SAFETY: the query and counter are open; the value is ours.
        unsafe {
            if (self.collect)(self.query) != 0 {
                return None;
            }
            let mut value = PdhValue { status: 0, _pad: 0, value: 0.0 };
            if (self.get)(self.counter, PDH_FMT_DOUBLE, std::ptr::null_mut(), &mut value) != 0 || value.status > 1 {
                return None;
            }
            let mhz = self.nominal_mhz * value.value / 100.0;
            (mhz.is_finite() && mhz > 100.0 && mhz < 20_000.0).then(|| mhz.round() as u32)
        }
    }
}

/// The processor's nominal clock in MHz, as the system notes it at boot.
fn nominal_mhz() -> Option<u32> {
    use windows_sys::Win32::System::Registry::{HKEY_LOCAL_MACHINE, RRF_RT_REG_DWORD, RegGetValueW};
    let key: Vec<u16> = "HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0".encode_utf16().chain([0]).collect();
    let name: Vec<u16> = "~MHz".encode_utf16().chain([0]).collect();
    let mut mhz = 0u32;
    let mut size = size_of::<u32>() as u32;
    // SAFETY: NUL-terminated names; a sized out variable.
    let got = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            key.as_ptr(),
            name.as_ptr(),
            RRF_RT_REG_DWORD,
            std::ptr::null_mut(),
            (&mut mhz as *mut u32).cast(),
            &mut size,
        )
    };
    (got == 0 && mhz > 100).then_some(mhz)
}

// AMD's driver library: `ADL2_New_QueryPMLogData_Get` fills a table of
// sensors (supported, value) by a fixed numbering.
type AdlAlloc = unsafe extern "system" fn(i32) -> *mut c_void;
type AdlCreate = unsafe extern "system" fn(Option<AdlAlloc>, i32, *mut *mut c_void) -> i32;
type AdlAdapters = unsafe extern "system" fn(*mut c_void, *mut i32) -> i32;
type AdlPmLog = unsafe extern "system" fn(*mut c_void, i32, *mut c_void) -> i32;

const ADL_OK: i32 = 0;
/// The sensors' numbers (`ADL_PMLOG_SENSORS`).
const SENSOR_GFXCLK: usize = 1;
const SENSOR_MEMCLK: usize = 2;
const SENSOR_TEMPERATURE_EDGE: usize = 8;
const SENSOR_ACTIVITY_GFX: usize = 19;
const SENSOR_TEMPERATURE_HOTSPOT: usize = 27;
/// The table: a size, then 256 pairs of (supported, value), 2,052 bytes.
/// The buffer given is many times that, against a driver that writes more.
const PMLOG_WORDS: usize = 16 * 1024 / 8;

/// Memory the library asks for (it keeps what it gets; nothing is freed).
unsafe extern "system" fn adl_alloc(size: i32) -> *mut c_void {
    let Ok(layout) = std::alloc::Layout::from_size_align(size.max(1) as usize, 16) else {
        return std::ptr::null_mut();
    };
    // SAFETY: a non-zero layout.
    unsafe { std::alloc::alloc_zeroed(layout).cast() }
}

struct Gpu {
    _lib: Lib,
    context: *mut c_void,
    adapter: i32,
    pm_log: AdlPmLog,
    table: Vec<u64>,
}

impl Gpu {
    unsafe fn open() -> Option<Gpu> {
        let lib = Lib::load("atiadlxx.dll")?;
        // SAFETY: the library's documented signatures (ADL SDK).
        unsafe {
            let create: AdlCreate = lib.sym(c"ADL2_Main_Control_Create")?;
            let adapters: AdlAdapters = lib.sym(c"ADL2_Adapter_NumberOfAdapters_Get")?;
            let pm_log: AdlPmLog = lib.sym(c"ADL2_New_QueryPMLogData_Get")?;
            let mut context = std::ptr::null_mut();
            if create(Some(adl_alloc), 1, &mut context) != ADL_OK || context.is_null() {
                return None;
            }
            let mut count = 0i32;
            if adapters(context, &mut count) != ADL_OK {
                return None;
            }
            let mut gpu = Gpu { _lib: lib, context, adapter: -1, pm_log, table: vec![0; PMLOG_WORDS] };
            // The first adapter whose table has the card's clock.
            for adapter in 0..count.clamp(0, 64) {
                gpu.adapter = adapter;
                if gpu.fetch() && gpu.sensor(SENSOR_GFXCLK).is_some() {
                    return Some(gpu);
                }
            }
            None
        }
    }

    /// Fills the table for the adapter.
    unsafe fn fetch(&mut self) -> bool {
        self.table.fill(0);
        // SAFETY: a live context; the buffer is far larger than the table.
        unsafe { (self.pm_log)(self.context, self.adapter, self.table.as_mut_ptr().cast()) == ADL_OK }
    }

    /// Sensor `id`'s value, if the driver marks it supported.
    fn sensor(&self, id: usize) -> Option<i32> {
        let bytes: &[u8] = as_bytes(&self.table);
        let at = 4 + id * 8;
        let word = |o: usize| bytes.get(o..o + 4).map(|b| i32::from_le_bytes([b[0], b[1], b[2], b[3]]));
        (word(at)? != 0).then(|| word(at + 4)).flatten()
    }

    unsafe fn read(&mut self, r: &mut Readings) {
        // SAFETY: the caller's.
        if !unsafe { self.fetch() } {
            return;
        }
        let within = |v: Option<i32>, lo: i32, hi: i32| v.filter(|v| (lo..=hi).contains(v)).map(|v| v as u32);
        r.gpu_temp_c = within(self.sensor(SENSOR_TEMPERATURE_EDGE).or_else(|| self.sensor(SENSOR_TEMPERATURE_HOTSPOT)), 1, 150);
        r.gpu_mhz = within(self.sensor(SENSOR_GFXCLK), 1, 10_000);
        r.mem_mhz = within(self.sensor(SENSOR_MEMCLK), 1, 10_000);
        r.gpu_load = within(self.sensor(SENSOR_ACTIVITY_GFX), 0, 100);
    }
}

/// The words as bytes.
fn as_bytes(words: &[u64]) -> &[u8] {
    // SAFETY: u64 to u8 of the same memory, read only.
    unsafe { std::slice::from_raw_parts(words.as_ptr().cast::<u8>(), words.len() * 8) }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The sensor table is read by the library's numbering: a value only
    /// where its support flag is set.
    #[test]
    fn sensors_are_read_by_number() {
        let mut gpu = Gpu {
            _lib: Lib(std::ptr::null_mut()),
            context: std::ptr::null_mut(),
            adapter: 0,
            pm_log: unsupported,
            table: vec![0; PMLOG_WORDS],
        };
        let bytes = unsafe { std::slice::from_raw_parts_mut(gpu.table.as_mut_ptr().cast::<u8>(), PMLOG_WORDS * 8) };
        let put = |bytes: &mut [u8], id: usize, supported: i32, value: i32| {
            bytes[4 + id * 8..8 + id * 8].copy_from_slice(&supported.to_le_bytes());
            bytes[8 + id * 8..12 + id * 8].copy_from_slice(&value.to_le_bytes());
        };
        put(bytes, SENSOR_GFXCLK, 1, 2450);
        put(bytes, SENSOR_TEMPERATURE_EDGE, 0, 99);
        put(bytes, SENSOR_TEMPERATURE_HOTSPOT, 1, 71);
        put(bytes, SENSOR_ACTIVITY_GFX, 1, 100);
        assert_eq!(gpu.sensor(SENSOR_GFXCLK), Some(2450));
        assert_eq!(gpu.sensor(SENSOR_TEMPERATURE_EDGE), None);
        assert_eq!(gpu.sensor(SENSOR_TEMPERATURE_HOTSPOT), Some(71));
        assert_eq!(gpu.sensor(SENSOR_MEMCLK), None);
        assert_eq!(gpu.sensor(1000), None);
        assert!(level() <= 2);
    }

    unsafe extern "system" fn unsupported(_: *mut c_void, _: i32, _: *mut c_void) -> i32 {
        -1
    }
}
