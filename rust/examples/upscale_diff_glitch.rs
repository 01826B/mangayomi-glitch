fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 && args.len() != 4 {
        eprintln!("usage: upscale_diff_glitch <actual.png> <expected.png> [diff-map.png]");
        std::process::exit(2);
    }
    let actual = image::open(&args[1]).expect("actual").to_rgb8();
    let expected = image::open(&args[2]).expect("expected").to_rgb8();
    if actual.dimensions() != expected.dimensions() {
        println!(
            "dimensions differ: {:?} vs {:?}",
            actual.dimensions(),
            expected.dimensions()
        );
        std::process::exit(1);
    }
    let mut histogram = [0usize; 256];
    for (a, b) in actual.as_raw().iter().zip(expected.as_raw()) {
        histogram[a.abs_diff(*b) as usize] += 1;
    }
    if let Some(path) = args.get(3) {
        let map = image::GrayImage::from_fn(actual.width(), actual.height(), |x, y| {
            let (a, b) = (actual.get_pixel(x, y), expected.get_pixel(x, y));
            let d = (0..3).map(|c| a[c].abs_diff(b[c])).max().unwrap();
            image::Luma([d.saturating_mul(8)])
        });
        map.save(path).expect("diff map");
    }
    let total = actual.as_raw().len();
    let max = histogram.iter().rposition(|&n| n > 0).unwrap_or(0);
    println!(
        "max diff {max}/255, identical {} of {total} channel values ({:.4}%)",
        histogram[0],
        histogram[0] as f64 * 100. / total as f64
    );
    for (d, n) in histogram.iter().enumerate().skip(1).filter(|(_, &n)| n > 0) {
        println!("  diff {d}: {n}");
    }
    std::process::exit(if max == 0 { 0 } else { 1 });
}
