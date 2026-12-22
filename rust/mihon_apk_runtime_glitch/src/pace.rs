//! Reads how far apart an extension's own interceptors keep its requests.
use crate::{
    dex::HTTP,
    vm::{Vm, V, V::*},
};
use anyhow::{ensure, Context, Result};
use serde_json::{json, Value};
use std::{sync::atomic::Ordering, time::Duration};

const MILLI: i64 = 1_000_000;
const PROBES: usize = 128;

/// The fewest limits that explain when each of a run of requests started.
fn limits(waits: &[i64]) -> Vec<(usize, i64)> {
    let mut rules: Vec<(usize, i64)> = vec![];
    for (sent, wait) in waits.iter().enumerate() {
        let known = rules.iter().map(|(n, ms)| waits[sent - n] + ms).max();
        if *wait > known.unwrap_or(0) {
            rules.push((sent, *wait));
        }
    }
    rules
}

impl Vm<'_> {
    /// Sends the same address again and again through the client's interceptors
    /// on a clock that only their waits move, and stops short of the network.
    /// Answers `[requests, milliseconds]` pairs: no more than that many
    /// requests may start within that long.
    pub(crate) fn request_pace(&mut self, source: &V, req: &Value) -> Result<Value> {
        let image = req["pageData"]["imageUrl"].as_str().context("image")?;
        ensure!(image.len() <= 65536, "image size");
        let class = &self.get(source)?.class;
        if self.dex.find(class, "getClient")?.is_none() {
            return Ok(json!([]));
        }
        self.host = None;
        let page = self.image_page(&req["pageData"], S(image.into()))?;
        let client = self.call(source, "getClient", &[])?;
        let start = 1_000_000 * MILLI;
        self.pace = Some(start);
        let mut waits = vec![];
        while waits.len() < PROBES {
            let before = self.steps;
            let request =
                self.http_builtin(HTTP, "imageRequest", &[source.clone(), page.clone()])?;
            let call = self.http_builtin(
                "Lokhttp3/OkHttpClient;",
                "newCall",
                &[client.clone(), request],
            )?;
            match self.exchange(&call, false) {
                Err(e) if e.is::<Paced>() => {}
                Err(e) => return Err(e),
                Ok(_) => break,
            }
            waits.push((self.pace.context("pace")? - start) / MILLI);
            if self.steps < (before - self.steps) * 2 {
                break;
            }
        }
        Ok(json!(limits(&waits)))
    }

    /// Nanoseconds that passed since the first question, or the probe's clock.
    pub(crate) fn clock(&self) -> i64 {
        static START: std::sync::LazyLock<std::time::Instant> =
            std::sync::LazyLock::new(std::time::Instant::now);
        self.pace
            .unwrap_or_else(|| START.elapsed().as_nanos() as i64)
    }

    pub(crate) fn pause(&mut self, nanos: i64) -> Result<()> {
        ensure!(nanos >= 0, "negative wait");
        if let Some(now) = &mut self.pace {
            *now = now.checked_add(nanos).context("wait limit")?;
            return Ok(());
        }
        ensure!(nanos <= 30_000 * MILLI, "wait limit");
        let until = std::time::Instant::now() + Duration::from_nanos(nanos as u64);
        loop {
            ensure!(!self.cancel.load(Ordering::Relaxed), "cancelled");
            let left = until.saturating_duration_since(std::time::Instant::now());
            if left.is_zero() {
                return Ok(());
            }
            std::thread::sleep(left.min(Duration::from_millis(20)));
        }
    }
}

#[derive(Debug)]
pub(crate) struct Paced;
impl std::fmt::Display for Paced {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str("paced")
    }
}
impl std::error::Error for Paced {}

#[test]
fn limits_follow_the_waits() {
    assert!(limits(&[0, 0, 0]).is_empty());
    assert_eq!(limits(&[0, 0, 1000, 1000, 2000]), [(2, 1000)]);
    // One each second, and three in ten.
    assert_eq!(
        limits(&[0, 1000, 2000, 10_000, 11_000]),
        [(1, 1000), (3, 10_000)]
    );
}
