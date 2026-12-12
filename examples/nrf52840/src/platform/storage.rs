//! Settings flash in the region Meshtastic uses for its LittleFS
//! (0xED000..0xF4000, 7 pages of 4 KiB), below the UF2 bootloader.
//!
//! Erase/write go through the MPSL timeslot API (`nrf_mpsl::Flash`): a plain
//! NVMC erase stalls the CPU for ~85 ms, which would break a BLE connection
//! the SoftDevice Controller is running. The async operations are driven to
//! completion with `block_on` (the timeslot callbacks run in interrupts), so
//! the result is a blocking `embedded_storage::nor_flash::NorFlash`, wrapped
//! in `RmwNorFlashStorage` for byte-addressed `embedded_storage::Storage`
//! (read-modify-write of the 4 KiB page, like `esp_storage::FlashStorage`).
//!
//! Addresses are absolute flash addresses; anything outside the region is
//! refused, so a bad record address can never touch the application,
//! SoftDevice or bootloader.

use embassy_sync::blocking_mutex::raw::CriticalSectionRawMutex;
use embassy_sync::signal::Signal;
use embedded_storage::nor_flash::{ErrorType, NorFlash, NorFlashError, NorFlashErrorKind, ReadNorFlash, RmwNorFlashStorage};

/// First byte of the data region (Meshtastic LittleFS start).
pub const REGION_START: u32 = 0xED000;
/// One past the last byte (UF2 bootloader start).
pub const REGION_END: u32 = 0xF4000;
pub const PAGE_SIZE: u32 = 4096;

/// Record addresses, the same layout as the ESP32 firmware: one 4 KiB page
/// holds the seed and the small records at fixed offsets, the peer tables and
/// the radio settings get a page each. Pages are taken from the top of the
/// region down, like the ESP32 build takes them from the top of its flash.
#[derive(Clone, Copy, Debug)]
pub struct StorageMap {
    /// "MSS1" + 32 byte identity seed (page base).
    pub seed: u32,
    /// Settings record "MSC1" (seed + 0x100).
    pub settings: u32,
    /// Wi-Fi credentials (seed + 0x200; unused on nRF52, kept for layout parity).
    pub wifi: u32,
    /// Repeat config "MSR2" (seed + 0x300).
    pub repeat: u32,
    /// Screen timeout "MSD1" (seed + 0x380).
    pub screen: u32,
    /// Position config "MSP1" (seed + 0x400).
    pub position: u32,
    /// MeshCore peer keys "MSK1" (own page).
    pub mc_peers: u32,
    /// Meshtastic peer keys "MTK1" (own page).
    pub mt_peers: u32,
    /// Radio config "MRC1" (own page).
    pub radio: u32,
    /// Free page for platform diagnostics (boot counter of the bring-up build).
    pub diag: u32,
}

impl StorageMap {
    /// Layout with the record page at `seed` and the others below it, as on
    /// the ESP32 (seed 0x7FF000, peers 0x7FE000, MT peers 0x7FD000, radio 0x7FC000).
    pub const fn from_seed_page(seed: u32) -> Self {
        Self {
            seed,
            settings: seed + 0x100,
            wifi: seed + 0x200,
            repeat: seed + 0x300,
            screen: seed + 0x380,
            position: seed + 0x400,
            mc_peers: seed - PAGE_SIZE,
            mt_peers: seed - 2 * PAGE_SIZE,
            radio: seed - 3 * PAGE_SIZE,
            diag: REGION_START,
        }
    }
}

/// nRF52840: records page 0xF3000, MeshCore peers 0xF2000, Meshtastic peers
/// 0xF1000, radio 0xF0000, diagnostics 0xED000 (0xEE000/0xEF000 free).
pub const MAP: StorageMap = StorageMap::from_seed_page(REGION_END - PAGE_SIZE);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FlashError {
    /// Outside 0xED000..0xF4000.
    OutOfRegion,
    /// The MPSL flash driver reported an error (alignment, timeslot).
    Driver,
}

impl NorFlashError for FlashError {
    fn kind(&self) -> NorFlashErrorKind {
        match self {
            FlashError::OutOfRegion => NorFlashErrorKind::OutOfBounds,
            FlashError::Driver => NorFlashErrorKind::Other,
        }
    }
}

/// Erase/write requests for [`flash_task`]. The MPSL's flash state is shared
/// with its low-priority processing (`mpsl.run()` on the interrupt executor):
/// driving the operation from thread mode lets that processing preempt it
/// inside its RefCell ("already borrowed" panic). So the operation itself runs
/// as a task on the same executor; the caller blocks until it is done.
#[derive(Clone, Copy)]
enum Req {
    Erase(u32, u32),
    Write(u32, *const u8, usize),
}
unsafe impl Send for Req {}
static REQ: Signal<CriticalSectionRawMutex, Req> = Signal::new();
static DONE: Signal<CriticalSectionRawMutex, bool> = Signal::new();

/// Runs the flash operations; spawn on the executor that runs `mpsl.run()`.
#[embassy_executor::task]
pub async fn flash_task(mut flash: nrf_mpsl::Flash<'static>) {
    loop {
        let ok = match REQ.wait().await {
            Req::Erase(from, to) => flash.erase(from, to).await.is_ok(),
            Req::Write(off, ptr, len) => {
                // SAFETY: the requester blocks in `run` until DONE, keeping the buffer alive.
                let data = unsafe { core::slice::from_raw_parts(ptr, len) };
                flash.write(off, data).await.is_ok()
            }
        };
        DONE.signal(ok);
    }
}

fn run(req: Req) -> Result<(), FlashError> {
    DONE.reset();
    REQ.signal(req);
    loop {
        if let Some(ok) = DONE.try_take() {
            return if ok { Ok(()) } else { Err(FlashError::Driver) };
        }
        cortex_m::asm::nop();
    }
}

/// Blocking NOR flash limited to the data region (operations run in [`flash_task`]).
pub struct RegionFlash {
    _p: (),
}

impl RegionFlash {
    pub fn new() -> Self {
        Self { _p: () }
    }

    fn check(offset: u32, len: usize) -> Result<(), FlashError> {
        let end = offset as u64 + len as u64;
        if offset < REGION_START || end > REGION_END as u64 {
            Err(FlashError::OutOfRegion)
        } else {
            Ok(())
        }
    }
}

impl ErrorType for RegionFlash {
    type Error = FlashError;
}

impl ReadNorFlash for RegionFlash {
    const READ_SIZE: usize = 1;

    fn read(&mut self, offset: u32, bytes: &mut [u8]) -> Result<(), FlashError> {
        Self::check(offset, bytes.len())?;
        // Memory-mapped: read directly.
        for (i, b) in bytes.iter_mut().enumerate() {
            *b = unsafe { core::ptr::read_volatile((offset as usize + i) as *const u8) };
        }
        Ok(())
    }

    /// The addressable space is the whole flash; only the region is accessible.
    fn capacity(&self) -> usize {
        REGION_END as usize
    }
}

impl NorFlash for RegionFlash {
    const WRITE_SIZE: usize = 4;
    const ERASE_SIZE: usize = PAGE_SIZE as usize;

    fn erase(&mut self, from: u32, to: u32) -> Result<(), FlashError> {
        Self::check(from, to.saturating_sub(from) as usize)?;
        run(Req::Erase(from, to))
    }

    fn write(&mut self, offset: u32, bytes: &[u8]) -> Result<(), FlashError> {
        Self::check(offset, bytes.len())?;
        run(Req::Write(offset, bytes.as_ptr(), bytes.len()))
    }
}

/// Byte-addressed storage (`embedded_storage::{ReadStorage, Storage}`) over
/// [`RegionFlash`]: what the runtime's storage helpers take.
pub type Storage = RmwNorFlashStorage<'static, RegionFlash>;

/// Build the storage. Call once; it keeps a 4 KiB merge buffer.
pub fn storage(flash: RegionFlash) -> Storage {
    static BUF: static_cell::StaticCell<[u8; PAGE_SIZE as usize]> = static_cell::StaticCell::new();
    let buf = BUF.init([0u8; PAGE_SIZE as usize]);
    RmwNorFlashStorage::new(flash, buf)
}
