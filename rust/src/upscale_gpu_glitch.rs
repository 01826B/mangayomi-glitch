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
    } else if matches!(mode, 9 | 10 | 11) {
        32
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
            9 => "opencomic-fast-v3-x2",
            10 => "artcnn-c4f32-x2",
            11 => "fallin-soft-x2",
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
    if mode == 10 {
        return upscale_artcnn(image, model, cancelled);
    }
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

fn upscale_artcnn(
    image: &RgbImage,
    model: &Model,
    cancelled: impl Fn() -> bool,
) -> Option<RgbImage> {
    let (w, h) = (image.width() as usize, image.height() as usize);
    let mut output = RgbImage::new(w as u32 * 2, h as u32 * 2);
    let mut chroma_b = vec![0f32; w * h];
    let mut chroma_r = vec![0f32; w * h];
    for (index, pixel) in image.pixels().enumerate() {
        let (r, g, b) = (pixel[0] as f32, pixel[1] as f32, pixel[2] as f32);
        chroma_b[index] = -0.168736 * r - 0.331264 * g + 0.5 * b;
        chroma_r[index] = 0.5 * r - 0.418688 * g - 0.081312 * b;
    }
    let mut tile_input = vec![0f32; (TILE + 64) * (TILE + 64)];
    let mut tile_output = vec![0f32; OUT * OUT];
    let clamp = |index: isize, length: usize| index.clamp(0, length as isize - 1) as usize;
    for y in (0..h).step_by(TILE) {
        for x in (0..w).step_by(TILE) {
            if cancelled() {
                return None;
            }
            for iy in 0..TILE + 64 {
                let sy = clamp(y as isize + iy as isize - 32, h);
                for ix in 0..TILE + 64 {
                    let sx = clamp(x as isize + ix as isize - 32, w);
                    let pixel = image.get_pixel(sx as u32, sy as u32);
                    tile_input[iy * (TILE + 64) + ix] = (0.299 * pixel[0] as f32
                        + 0.587 * pixel[1] as f32
                        + 0.114 * pixel[2] as f32)
                        / 255.;
                }
            }
            if unsafe {
                glitch_gpu_tile(
                    model.0.as_ptr(),
                    tile_input.as_ptr(),
                    (TILE + 64) as i32,
                    tile_output.as_mut_ptr(),
                    OUT as i32,
                    10,
                )
            } != 1
            {
                eprintln!("[GlitchUpscale] GPU inference failed; using CPU");
                return None;
            }
            let cols = TILE.min(w - x) * 2;
            let rows = TILE.min(h - y) * 2;
            let raw = output.as_mut();
            for oy in 0..rows {
                for ox in 0..cols {
                    let dx = x * 2 + ox;
                    let dy = y * 2 + oy;
                    let luminance = tile_output[oy * OUT + ox].clamp(0., 1.) * 255.;
                    let (cb, cr) = sample_chroma(&chroma_b, &chroma_r, w, h, dx, dy);
                    let r = luminance + 1.402 * cr;
                    let g = luminance - 0.344136 * cb - 0.714136 * cr;
                    let b = luminance + 1.772 * cb;
                    let index = (dy * w * 2 + dx) * 3;
                    raw[index] = r.clamp(0., 255.).round() as u8;
                    raw[index + 1] = g.clamp(0., 255.).round() as u8;
                    raw[index + 2] = b.clamp(0., 255.).round() as u8;
                }
            }
        }
    }
    if cancelled() {
        None
    } else {
        Some(output)
    }
}

fn sample_chroma(
    cb: &[f32],
    cr: &[f32],
    width: usize,
    height: usize,
    output_x: usize,
    output_y: usize,
) -> (f32, f32) {
    let source_x = ((output_x as f32 + 0.5) * 0.5 - 0.5).clamp(0., (width - 1) as f32);
    let source_y = ((output_y as f32 + 0.5) * 0.5 - 0.5).clamp(0., (height - 1) as f32);
    let x0 = source_x.floor() as usize;
    let y0 = source_y.floor() as usize;
    let x1 = (x0 + 1).min(width - 1);
    let y1 = (y0 + 1).min(height - 1);
    let fx = source_x - x0 as f32;
    let fy = source_y - y0 as f32;
    let sample = |plane: &[f32]| {
        let top = plane[y0 * width + x0] * (1. - fx) + plane[y0 * width + x1] * fx;
        let bottom = plane[y1 * width + x0] * (1. - fx) + plane[y1 * width + x1] * fx;
        top * (1. - fy) + bottom * fy
    };
    (sample(cb), sample(cr))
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
