use std::collections::HashMap;
use std::ffi::{c_char, CStr, CString};
use std::mem::ManuallyDrop;
use std::path::Path;
use std::ptr;
use std::slice;
use std::sync::{Arc, Mutex, OnceLock};

pub const STATUS_OK: i32 = 0;
pub const STATUS_INVALID_INPUT: i32 = 1;
pub const STATUS_INVALID_SVG: i32 = 2;
pub const STATUS_IMAGE_TOO_LARGE: i32 = 3;
pub const STATUS_RENDER_FAILED: i32 = 4;

#[repr(C)]
pub struct DianRenderResult {
    pub data: *mut u8,
    pub len: usize,
    pub capacity: usize,
    pub width: u32,
    pub height: u32,
    pub error: *mut c_char,
}

impl Default for DianRenderResult {
    fn default() -> Self {
        Self {
            data: ptr::null_mut(),
            len: 0,
            capacity: 0,
            width: 0,
            height: 0,
            error: ptr::null_mut(),
        }
    }
}

enum RenderError {
    InvalidInput(String),
    InvalidSvg(String),
    ImageTooLarge(String),
    RenderFailed(String),
}

impl RenderError {
    fn code(&self) -> i32 {
        match self {
            Self::InvalidInput(_) => STATUS_INVALID_INPUT,
            Self::InvalidSvg(_) => STATUS_INVALID_SVG,
            Self::ImageTooLarge(_) => STATUS_IMAGE_TOO_LARGE,
            Self::RenderFailed(_) => STATUS_RENDER_FAILED,
        }
    }

    fn message(&self) -> &str {
        match self {
            Self::InvalidInput(msg)
            | Self::InvalidSvg(msg)
            | Self::ImageTooLarge(msg)
            | Self::RenderFailed(msg) => msg,
        }
    }
}

type FontCacheKey = (bool, Vec<String>);

fn font_cache() -> &'static Mutex<HashMap<FontCacheKey, Arc<fontdb::Database>>> {
    static CACHE: OnceLock<Mutex<HashMap<FontCacheKey, Arc<fontdb::Database>>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn load_fontdb(load_system_fonts: bool, font_paths: Vec<String>) -> Result<Arc<fontdb::Database>, RenderError> {
    let key = (load_system_fonts, font_paths.clone());

    if let Ok(guard) = font_cache().lock() {
        if let Some(db) = guard.get(&key) {
            return Ok(Arc::clone(db));
        }
    }

    let mut db = fontdb::Database::new();
    if load_system_fonts {
        db.load_system_fonts();
    }

    for path_str in &font_paths {
        let path = Path::new(path_str);
        if path.is_file() {
            db.load_font_file(path).map_err(|err| {
                RenderError::RenderFailed(format!("failed to load font {}: {}", path.display(), err))
            })?;
        }
    }

    let db = Arc::new(db);
    if let Ok(mut guard) = font_cache().lock() {
        guard.insert(key, Arc::clone(&db));
    }

    Ok(db)
}

fn scaled_dimension(value: u32, scale: f64) -> Result<u32, RenderError> {
    let scaled = ((value as f64) * scale).round();
    if !scaled.is_finite() || scaled <= 0.0 || scaled > (u32::MAX as f64) {
        return Err(RenderError::ImageTooLarge("scaled image dimension out of bounds".into()));
    }
    Ok(scaled as u32)
}

fn render_impl(
    svg: &str,
    font_paths: Vec<String>,
    scale: f64,
    max_pixels: u32,
    load_system_fonts: bool,
) -> Result<(Vec<u8>, u32, u32), RenderError> {
    if !scale.is_finite() || scale <= 0.0 {
        return Err(RenderError::InvalidInput("scale must be a positive finite number".into()));
    }

    let fontdb = load_fontdb(load_system_fonts, font_paths)?;
    let options = usvg::Options {
        font_family: "sans-serif".into(),
        fontdb,
        ..Default::default()
    };

    let tree = usvg::Tree::from_str(svg, &options)
        .map_err(|err| RenderError::InvalidSvg(format!("invalid svg: {}", err)))?;

    let base_size = tree.size().to_int_size();
    let width = scaled_dimension(base_size.width(), scale)?;
    let height = scaled_dimension(base_size.height(), scale)?;

    if width.saturating_mul(height) > max_pixels {
        return Err(RenderError::ImageTooLarge(format!(
            "image dimensions {}x{} exceed max_pixels ({})",
            width, height, max_pixels
        )));
    }

    let mut pixmap = tiny_skia::Pixmap::new(width, height)
        .ok_or_else(|| RenderError::RenderFailed("failed to allocate pixmap".into()))?;

    let transform = tiny_skia::Transform::from_scale(scale as f32, scale as f32);
    resvg::render(&tree, transform, &mut pixmap.as_mut());

    let png = pixmap
        .encode_png()
        .map_err(|err| RenderError::RenderFailed(format!("failed to encode png: {}", err)))?;

    Ok((png, width, height))
}

fn write_error(out: &mut DianRenderResult, err: RenderError) -> i32 {
    let code = err.code();
    let c_msg = CString::new(err.message().replace('\0', " "))
        .unwrap_or_else(|_| CString::new("render error").unwrap());
    *out = DianRenderResult {
        error: c_msg.into_raw(),
        ..Default::default()
    };
    code
}

#[no_mangle]
pub unsafe extern "C" fn dian_render_svg_to_png(
    svg_ptr: *const u8,
    svg_len: usize,
    font_paths_ptr: *const *const c_char,
    font_paths_len: usize,
    scale: f64,
    max_pixels: u32,
    load_system_fonts: bool,
    out_result: *mut DianRenderResult,
) -> i32 {
    if out_result.is_null() {
        return STATUS_INVALID_INPUT;
    }

    let out = &mut *out_result;
    *out = DianRenderResult::default();

    let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        if svg_ptr.is_null() || svg_len == 0 {
            return Err(RenderError::InvalidSvg("svg input is empty".into()));
        }

        let svg_bytes = slice::from_raw_parts(svg_ptr, svg_len);
        let svg = std::str::from_utf8(svg_bytes)
            .map_err(|_| RenderError::InvalidSvg("svg input is not valid UTF-8".into()))?;

        let mut font_paths = Vec::with_capacity(font_paths_len);
        if font_paths_len > 0 {
            if font_paths_ptr.is_null() {
                return Err(RenderError::InvalidInput("font_paths_ptr is null".into()));
            }
            let ptrs = slice::from_raw_parts(font_paths_ptr, font_paths_len);
            for &p in ptrs {
                if !p.is_null() {
                    let s = CStr::from_ptr(p)
                        .to_str()
                        .map_err(|_| RenderError::InvalidInput("font path is not valid UTF-8".into()))?;
                    font_paths.push(s.to_owned());
                }
            }
        }

        render_impl(svg, font_paths, scale, max_pixels, load_system_fonts)
    }));

    match outcome {
        Ok(Ok((png, width, height))) => {
            let mut png = ManuallyDrop::new(png);
            *out = DianRenderResult {
                data: png.as_mut_ptr(),
                len: png.len(),
                capacity: png.capacity(),
                width,
                height,
                error: ptr::null_mut(),
            };
            STATUS_OK
        }
        Ok(Err(err)) => write_error(out, err),
        Err(_) => write_error(out, RenderError::RenderFailed("rust panic while rendering svg".into())),
    }
}

#[no_mangle]
pub unsafe extern "C" fn dian_free_render_result(result: *mut DianRenderResult) {
    if result.is_null() {
        return;
    }

    let res = &mut *result;
    if !res.data.is_null() {
        let _ = Vec::from_raw_parts(res.data, res.len, res.capacity);
        res.data = ptr::null_mut();
        res.len = 0;
        res.capacity = 0;
    }

    if !res.error.is_null() {
        let _ = CString::from_raw(res.error);
        res.error = ptr::null_mut();
    }
}
