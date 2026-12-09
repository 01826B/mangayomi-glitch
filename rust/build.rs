// GLITCH
#[path = "native_glitch/build_glitch.rs"]
mod upscale_gpu;

fn main() {
    upscale_gpu::build();
}
