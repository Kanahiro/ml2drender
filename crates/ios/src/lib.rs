//! C-ABI of the `ml2drender` renderer for iOS (a static library in an XCFramework, see
//! `scripts/build-ios.sh`; the header is `include/ml2drender.h`). The same sans-IO renderer as the
//! WASM and Node-API bindings: the host loops `needs` → fetch → `provide` and then `render`s.
//!
//! A renderer is used from one thread at a time. Byte results are owned `Ml2dBytes` the caller
//! frees with `ml2d_bytes_free`; a null `ptr` is an error, whose message `ml2d_last_error` returns.
//! Panics are caught and reported as errors (an app must not abort on one bad tile); free a
//! renderer that reported a panic.

use ml2drender::{Renderer, View};
use std::{
    cell::RefCell,
    ffi::{CString, c_char},
    panic::{AssertUnwindSafe, catch_unwind},
};

thread_local! {
    static LAST_ERROR: RefCell<CString> = RefCell::new(CString::default());
}

#[repr(C)]
pub struct Ml2dBytes {
    pub ptr: *mut u8,
    pub len: usize,
}

impl Ml2dBytes {
    fn ok(bytes: Vec<u8>) -> Self {
        let len = bytes.len();
        Self { ptr: Box::into_raw(bytes.into_boxed_slice()) as *mut u8, len }
    }

    fn err(message: String) -> Self {
        let message = CString::new(message.replace('\0', " ")).unwrap_or_default();
        LAST_ERROR.with(|e| *e.borrow_mut() = message);
        Self { ptr: std::ptr::null_mut(), len: 0 }
    }
}

/// Runs `f`, turning a panic into an error.
fn guard<T>(f: impl FnOnce() -> Result<T, String>) -> Result<T, String> {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or_else(|panic| {
        let message = panic.downcast_ref::<&str>().copied().or(panic.downcast_ref::<String>().map(|s| s.as_str()));
        Err(format!("panic: {}", message.unwrap_or("?")))
    })
}

fn bytes_result(f: impl FnOnce() -> Result<Vec<u8>, String>) -> Ml2dBytes {
    guard(f).map_or_else(Ml2dBytes::err, Ml2dBytes::ok)
}

unsafe fn bytes<'a>(ptr: *const u8, len: usize) -> &'a [u8] {
    if len == 0 { &[] } else { unsafe { std::slice::from_raw_parts(ptr, len) } }
}

/// The message of the last error on this thread; valid until the next error on it.
#[unsafe(no_mangle)]
pub extern "C" fn ml2d_last_error() -> *const c_char {
    LAST_ERROR.with(|e| e.borrow().as_ptr())
}

/// # Safety
/// `b` must come from this library and not be freed yet.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_bytes_free(b: Ml2dBytes) {
    if !b.ptr.is_null() {
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(b.ptr, b.len)) });
    }
}

/// A renderer of the style (JSON text), or null on error.
///
/// # Safety
/// `style`/`len` must describe readable memory.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_new(style: *const u8, len: usize) -> *mut Renderer {
    let style = String::from_utf8_lossy(unsafe { bytes(style, len) });
    match guard(|| Renderer::new(&style, View::tile(0, 0, 0, 256)).map_err(|e| e.to_string())) {
        Ok(r) => Box::into_raw(Box::new(r)),
        Err(e) => {
            Ml2dBytes::err(e);
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `r` must be a live renderer; it is invalid afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_free(r: *mut Renderer) {
    drop(unsafe { Box::from_raw(r) });
}

/// A Web Mercator camera (see `ml2drender::View`); `tiled` for a tile of a grid.
///
/// # Safety
/// `r` must be a live renderer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_set_view(
    r: *mut Renderer,
    lng: f64,
    lat: f64,
    zoom: f64,
    bearing: f64,
    width: u32,
    height: u32,
    pixel_ratio: f64,
    margin: u32,
    tiled: bool,
) {
    let view = View { center: [lng, lat], zoom, bearing, width, height, pixel_ratio, margin, tiled };
    unsafe { &mut *r }.set_view(view);
}

/// XYZ tile `z/x/y` of `tile_size` CSS pixels (see `View::tile`), drawn at `pixel_ratio`.
///
/// # Safety
/// `r` must be a live renderer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_set_tile(
    r: *mut Renderer,
    z: u8,
    x: u32,
    y: u32,
    tile_size: u32,
    pixel_ratio: f64,
) {
    unsafe { &mut *r }.set_view(View { pixel_ratio, ..View::tile(z, x, y, tile_size) });
}

/// See `Renderer::set_ticket`: for renders that overlap on one renderer.
///
/// # Safety
/// `r` must be a live renderer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_set_ticket(r: *mut Renderer, ticket: u64) {
    unsafe { &mut *r }.set_ticket(ticket);
}

/// The URLs still needed, newline-separated; empty when the renderer is ready to render.
///
/// # Safety
/// `r` must be a live renderer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_needs(r: *mut Renderer) -> Ml2dBytes {
    let r = unsafe { &*r };
    bytes_result(|| Ok(r.needs().iter().map(|n| n.url.as_str()).collect::<Vec<_>>().join("\n").into_bytes()))
}

/// The bytes of a URL `needs` returned; `found == false` means it could not be fetched (a 404).
///
/// # Safety
/// `r` must be a live renderer; pointers must describe readable memory.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_provide(
    r: *mut Renderer,
    url: *const u8,
    url_len: usize,
    data: *const u8,
    data_len: usize,
    found: bool,
) {
    let r = unsafe { &mut *r };
    let url = String::from_utf8_lossy(unsafe { bytes(url, url_len) });
    let data = found.then(|| unsafe { bytes(data, data_len) });
    // A panic here surfaces again from `render`; nothing to report it to.
    let _ = catch_unwind(AssertUnwindSafe(|| r.provide(&url, data)));
}

/// RGBA8 (straight alpha) of the view, keeping the tiles of tickets `oldest` and later. Call
/// when `needs` is empty.
///
/// # Safety
/// `r` must be a live renderer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_renderer_render(r: *mut Renderer, oldest: u64) -> Ml2dBytes {
    let r = unsafe { &mut *r };
    bytes_result(|| r.render_retaining(oldest).map_err(|e| e.to_string()))
}

/// PNG of RGBA8 pixels.
///
/// # Safety
/// `rgba`/`len` must describe readable memory.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ml2d_encode_png(rgba: *const u8, len: usize, width: u32, height: u32) -> Ml2dBytes {
    let rgba = unsafe { bytes(rgba, len) };
    bytes_result(|| ml2drender::encode_png(rgba, width, height).map_err(|e| e.to_string()))
}
