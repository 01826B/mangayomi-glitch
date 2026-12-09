use super::{extract_tile, store_tile};
use image::RgbImage;
use std::{
    ffi::{c_char, c_void},
    ptr::NonNull,
    sync::{Mutex, OnceLock},
};

unsafe extern "C" {
    fn glitch_gpu_create(
        param: *const c_char,
        weights: *const u8,
        size: usize,
        mode: i32,
    ) -> *mut c_void;
    fn glitch_gpu_tile(
        model: *mut c_void,
        input: *const f32,
        side: i32,
        output: *mut f32,
        output_side: i32,
        mode: i32,
    ) -> i32;
    fn glitch_gpu_cugan_tile(
        model: *mut c_void,
        input: *const f32,
        width: i32,
        height: i32,
        stage: i32,
        gaps: *const f32,
        result: *mut f32,
    ) -> i32;
    fn glitch_gpu_destroy(model: *mut c_void);
    fn glitch_gpu_shutdown();
}

struct Model(NonNull<c_void>);
unsafe impl Send for Model {}
impl Drop for Model {
    fn drop(&mut self) {
        unsafe { glitch_gpu_destroy(self.0.as_ptr()) };
    }
}
static MODEL: OnceLock<Mutex<Option<(i32, String, Option<Model>)>>> = OnceLock::new();

pub fn shutdown() {
    if let Ok(mut model) = MODEL.get_or_init(|| Mutex::new(None)).lock() {
        *model = None;
        unsafe { glitch_gpu_shutdown() };
    }
}
const TILE: usize = 128;
const OUT: usize = TILE * 2;

fn border(mode: i32) -> usize {
    if mode == 8 {
        21
    } else if mode == 4 {
        20
    } else {
        7
    }
}

pub fn upscale(
    image: &RgbImage,
    mode: i32,
    models: &std::path::Path,
    cancelled: impl Fn() -> bool,
) -> Option<RgbImage> {
    let mut guard = MODEL.get_or_init(|| Mutex::new(None)).lock().ok()?;
    if !models.is_dir() {
        return None;
    }
    let key = models.to_string_lossy().into_owned();
    if guard
        .as_ref()
        .map(|(loaded, path, _)| (*loaded, path.as_str()))
        != Some((mode, key.as_str()))
    {
        *guard = None;
        let stem = match mode {
            1 => "waifu2x-upconv7-art",
            3 => "realcugan-x2-conservative",
            4 => "realesr-animevideov3-x2",
            8 => "janai-span-x2",
            _ => return None,
        };
        let weights = std::fs::read(models.join(format!("{stem}.bin"))).ok()?;
        let param =
            std::ffi::CString::new(std::fs::read(models.join(format!("{stem}.param"))).ok()?)
                .ok()?;
        let model = NonNull::new(unsafe {
            glitch_gpu_create(param.as_ptr().cast(), weights.as_ptr(), weights.len(), mode)
        });
        *guard = Some((mode, key.clone(), model.map(Model)));
    }
    let model = guard.as_ref()?.2.as_ref()?;
    if mode == 3 {
        return cugan(image, model, cancelled);
    }
    let (w, h) = (image.width() as usize, image.height() as usize);
    let mut output = RgbImage::new(w as u32 * 2, h as u32 * 2);
    let (border, side) = (border(mode) as isize, TILE + border(mode) * 2);
    let mut input = vec![0f32; 3 * side * side];
    let mut tile = vec![0f32; 3 * OUT * OUT];
    let clamp = |index: isize, length: usize| index.clamp(0, length as isize - 1) as usize;
    for y in (0..h).step_by(TILE) {
        for x in (0..w).step_by(TILE) {
            if cancelled() {
                return None;
            }
            extract_tile(
                image,
                x as isize - border,
                y as isize - border,
                side,
                side,
                &mut input,
                clamp,
            );
            let status = unsafe {
                glitch_gpu_tile(
                    model.0.as_ptr(),
                    input.as_ptr(),
                    side as i32,
                    tile.as_mut_ptr(),
                    OUT as i32,
                    mode,
                )
            };
            if status != 1 {
                eprintln!("[GlitchUpscale] GPU inference failed; using CPU");
                *guard = Some((mode, key, None));
                return None;
            }
            store_tile(
                &mut output,
                x * 2,
                y * 2,
                TILE.min(w - x) * 2,
                TILE.min(h - y) * 2,
                &tile,
                OUT,
                OUT * OUT,
            );
        }
    }
    Some(output)
}

fn reflect(index: isize, length: usize) -> u32 {
    if length == 1 {
        return 0;
    }
    let period = (length as isize - 1) * 2;
    let index = index.rem_euclid(period);
    index.min(period - index) as u32
}

fn cugan(image: &RgbImage, model: &Model, cancelled: impl Fn() -> bool) -> Option<RgbImage> {
    let (w, h) = (image.width() as usize, image.height() as usize);
    let mut output = RgbImage::new(w as u32 * 2, h as u32 * 2);
    let mut gaps = [0f32; 384];
    let mut input = Vec::new();
    let mut tile = Vec::new();
    for stage in [0, 4] {
        let mut sum = [0f64; 384];
        let mut count = 0;
        for y in (0..h).step_by(TILE) {
            for x in (0..w).step_by(TILE) {
                if cancelled() {
                    return None;
                }
                let tw = TILE.min(w - x).div_ceil(2) * 2;
                let th = TILE.min(h - y).div_ceil(2) * 2;
                let (iw, ih) = (tw + 36, th + 36);
                input.resize(3 * iw * ih, 0.);
                extract_tile(
                    image,
                    x as isize - 18,
                    y as isize - 18,
                    iw,
                    ih,
                    &mut input,
                    |index, length| reflect(index, length) as usize,
                );
                tile.resize(if stage < 4 { 384 } else { 12 * tw * th }, 0.);
                if unsafe {
                    glitch_gpu_cugan_tile(
                        model.0.as_ptr(),
                        input.as_ptr(),
                        iw as i32,
                        ih as i32,
                        stage as i32,
                        gaps.as_ptr(),
                        tile.as_mut_ptr(),
                    )
                } != 1
                {
                    return None;
                }
                if stage < 4 {
                    for i in 0..384 {
                        sum[i] += tile[i] as f64;
                    }
                    count += 1;
                } else {
                    store_tile(
                        &mut output,
                        x * 2,
                        y * 2,
                        TILE.min(w - x) * 2,
                        TILE.min(h - y) * 2,
                        &tile,
                        tw * 2,
                        tw * th * 4,
                    );
                }
            }
        }
        if stage < 4 {
            for i in 0..384 {
                gaps[i] = (sum[i] / count as f64) as f32;
            }
        }
    }
    if cancelled() {
        None
    } else {
        Some(output)
    }
}
