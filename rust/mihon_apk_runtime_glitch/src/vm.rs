use crate::{
    apk::{u16at, u32at},
    dex::*,
    heap::{sorted, Fields, Reclaim, Serial, Text},
};
use anyhow::{bail, ensure, Context, Result};
use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
};

fn float_cmp(x: i64, y: i64) -> std::cmp::Ordering {
    let canonical = |n: i64| {
        let f = f32::from_bits(n as u32);
        if f.is_nan() {
            f32::NAN
        } else {
            f
        }
    };
    canonical(x).total_cmp(&canonical(y))
}

#[derive(Clone, PartialEq)]
pub enum V {
    N(i64),
    R(usize),
    S(Arc<str>),
}
use V::*;
impl V {
    pub fn num(&self) -> Result<i64> {
        match self {
            N(n) => Ok(*n),
            _ => bail!("expected number"),
        }
    }
    pub fn text(&self) -> Result<&str> {
        match self {
            S(s) => Ok(s),
            _ => bail!("expected string"),
        }
    }
    pub(crate) fn index(&self) -> Result<usize> {
        match self {
            R(i) => Ok(*i),
            _ => bail!("expected object"),
        }
    }
}

#[derive(Clone, Default)]
pub struct Object {
    pub class: Arc<str>,
    pub fields: Fields,
    pub items: Vec<V>,
    buffer: Text,
}
pub struct Vm<'a> {
    pub utf16: Option<(Arc<str>, Vec<u16>)>,
    pub(crate) graphics: Option<crate::graphics::Drawing>,
    pub(crate) pace: Option<i64>,
    pub store: crate::store::Store,
    pub cache: HashMap<String, V>,
    pub class_tokens: HashMap<Arc<str>, V>,
    pub serial: Serial,
    pub(crate) gc: Reclaim,
    pub prefs: &'a [serde_json::Value],
    pub host: Option<&'a dyn crate::Host>,
    pub(crate) responses: Option<&'a std::cell::RefCell<crate::cache::Cache>>,
    pub resumes: usize,
    pub pending: Option<(V, V, bool)>,
    pub calls: usize,
    pub status: u16,
    pub listing_origin: Option<url::Origin>,
    pub dex: &'a Program,
    pub statics: HashMap<Arc<str>, V>,
    pub heap: Vec<Object>,
    pub cancel: &'a AtomicBool,
    pub steps: usize,
    pub bytes: usize,
}
#[derive(Debug)]
pub(crate) enum GuestException {
    MissingMethod,
    MissingField,
    BadDate,
}
impl GuestException {
    fn class(&self) -> &'static str {
        match self {
            Self::MissingMethod => "Ljava/lang/NoSuchMethodException;",
            Self::MissingField => "Lkotlinx/serialization/MissingFieldException;",
            Self::BadDate => "Ljava/time/format/DateTimeParseException;",
        }
    }
}
impl std::fmt::Display for GuestException {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str(match self {
            Self::MissingMethod => "NoSuchMethodException",
            Self::MissingField => "missing required serialized field",
            Self::BadDate => "DateTimeParseException",
        })
    }
}
impl std::error::Error for GuestException {}
pub const SANIME: &str = "Leu/kanade/tachiyomi/animesource/model/SAnime;";
pub const EPISODE: &str = "Leu/kanade/tachiyomi/animesource/model/SEpisode;";
pub const TRACK: &str = "Leu/kanade/tachiyomi/animesource/model/Track;";
pub const VIDEO: &str = "Leu/kanade/tachiyomi/animesource/model/Video;";
pub const MANGA: &str = "Leu/kanade/tachiyomi/source/model/SManga;";
pub const CHAPTER: &str = "Leu/kanade/tachiyomi/source/model/SChapter;";
/// What `compareBy` returns: the selectors to compare by, in order.
const IGNORE_CASE: &str = "Ljava/lang/String$CaseInsensitiveComparator;";
const COMPARE_BY: &str = "Lkotlin/comparisons/ComparisonsKt$compareBy;";

/// Dictionary order the way a default Collator gives it: letters first
/// without their case, then lowercase before uppercase.
// shortcut: accents and locale rules are not weighed; use ICU collation
// if an extension's result depends on them.
fn collate(a: &str, b: &str) -> i64 {
    a.to_lowercase().cmp(&b.to_lowercase()).then(b.cmp(a)) as i64
}

/// A TimeZone ID: a region, or GMT with an offset. Anything else is GMT, as in Java.
fn time_zone(id: &str) -> std::result::Result<chrono_tz::Tz, chrono::FixedOffset> {
    if let Ok(region) = id.parse() {
        return Ok(region);
    }
    let offset = id.strip_prefix("GMT").and_then(|text| {
        let sign = match text.as_bytes().first()? {
            b'+' => 1,
            b'-' => -1,
            _ => return None,
        };
        let (hours, minutes) = match &text[1..] {
            digits if digits.contains(':') => digits.split_once(':')?,
            digits if digits.len() > 2 => digits.split_at(digits.len() - 2),
            digits => (digits, "0"),
        };
        let (hours, minutes) = (hours.parse::<i32>().ok()?, minutes.parse::<i32>().ok()?);
        (hours < 24 && minutes < 60)
            .then(|| chrono::FixedOffset::east_opt(sign * (hours * 3600 + minutes * 60)))?
    });
    Err(offset.unwrap_or(chrono::FixedOffset::east_opt(0).unwrap()))
}
/// Milliseconds to add to UTC for the wall clock of a zone. `wall` says which of the two `ms` is.
fn zone_shift(id: &str, ms: i64, wall: bool) -> i64 {
    use chrono::{Offset, TimeZone};
    let Some(at) = chrono::DateTime::from_timestamp_millis(ms).map(|v| v.naive_utc()) else {
        return 0;
    };
    let seconds = match time_zone(id) {
        Err(fixed) => fixed.local_minus_utc(),
        Ok(zone) if wall => zone
            .offset_from_local_datetime(&at)
            .earliest()
            .map_or(0, |v| v.fix().local_minus_utc()),
        Ok(zone) => zone.offset_from_utc_datetime(&at).fix().local_minus_utc(),
    };
    i64::from(seconds) * 1000
}
/// Whether a date pattern reads an offset out of the text itself.
fn has_offset(pattern: &str) -> bool {
    pattern
        .split('\'')
        .step_by(2)
        .any(|part| part.contains(['Z', 'X', 'z']))
}
/// A java.util.Calendar field of a UTC time.
fn calendar_get(ms: i64, field: i64) -> Result<i64> {
    use chrono::{Datelike, Timelike};
    let at = chrono::DateTime::from_timestamp_millis(ms).context("calendar range")?;
    Ok(match field {
        1 => at.year().into(),
        2 => at.month0().into(),
        5 => at.day().into(),
        6 => at.ordinal().into(),
        7 => i64::from(at.weekday().num_days_from_sunday()) + 1,
        10 => i64::from(at.hour() % 12),
        11 => at.hour().into(),
        12 => at.minute().into(),
        13 => at.second().into(),
        14 => at.timestamp_subsec_millis().into(),
        _ => bail!("unsupported calendar field"),
    })
}
fn calendar_add(ms: i64, field: i64, n: i64) -> Result<i64> {
    let unit = match field {
        1 | 2 => {
            let at = chrono::DateTime::from_timestamp_millis(ms).context("calendar range")?;
            let months = n.checked_mul(if field == 1 { 12 } else { 1 });
            let count = chrono::Months::new(u32::try_from(
                months.context("calendar range")?.unsigned_abs(),
            )?);
            let moved = if n < 0 {
                at.checked_sub_months(count)
            } else {
                at.checked_add_months(count)
            };
            return Ok(moved.context("calendar range")?.timestamp_millis());
        }
        3 | 4 => 604_800_000,
        5..=7 => 86_400_000,
        10 | 11 => 3_600_000,
        12 => 60_000,
        13 => 1000,
        14 => 1,
        _ => bail!("unsupported calendar field"),
    };
    n.checked_mul(unit)
        .and_then(|n| ms.checked_add(n))
        .context("calendar range")
}
/// A SimpleDateFormat pattern as a chrono one.
// shortcut: month and day names are English whatever the Locale; a date in
// another language does not parse and reads as missing.
fn date_pattern(pattern: &str) -> Result<String> {
    ensure!(pattern.len() <= 128, "date pattern length");
    let mut out = String::new();
    let mut chars = pattern.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '\'' {
            if chars.next_if_eq(&'\'').is_some() {
                out.push('\'');
                continue;
            }
            for quoted in chars.by_ref().take_while(|quoted| *quoted != '\'') {
                out.push_str(if quoted == '%' { "%" } else { "" });
                out.push(quoted);
            }
            continue;
        }
        if !c.is_ascii_alphabetic() {
            out.push_str(if c == '%' { "%" } else { "" });
            out.push(c);
            continue;
        }
        let mut run = 1;
        while chars.next_if_eq(&c).is_some() {
            run += 1;
        }
        out.push_str(match (c, run) {
            ('y', 2) => "%y",
            ('y', _) => "%Y",
            ('M', 1) => "%-m",
            ('M', 2) => "%m",
            ('M', 3) => "%b",
            ('M', _) => "%B",
            ('d', 1) => "%-d",
            ('d', _) => "%d",
            ('H', 1) => "%-H",
            ('H', _) => "%H",
            ('h', 1) => "%-I",
            ('h', _) => "%I",
            ('m', 1) => "%-M",
            ('m', _) => "%M",
            ('s', 1) => "%-S",
            ('s', _) => "%S",
            ('S', _) => "%3f",
            ('a', _) => "%p",
            ('E', 1..=3) => "%a",
            ('E', _) => "%A",
            ('Z', _) => "%z",
            ('X', _) => "%#z",
            ('z', _) => "%Z",
            _ => bail!("unsupported date format"),
        });
    }
    Ok(out)
}

/// Milliseconds of a date read the way SimpleDateFormat reads it: text after
/// the pattern is ignored, and fields the pattern lacks start at 1970-01-01
/// 00:00 UTC.
fn parse_date(text: &str, pattern: &str) -> Option<i64> {
    let mut parsed = chrono::format::Parsed::new();
    let items = chrono::format::StrftimeItems::new(pattern);
    chrono::format::parse_and_remainder(&mut parsed, text.trim_start(), items).ok()?;
    if parsed.year().is_none() && parsed.year_mod_100().is_none() {
        parsed.set_year(1970).ok()?;
    }
    if parsed.month().is_none() {
        parsed.set_month(1).ok()?;
    }
    if parsed.day().is_none() {
        parsed.set_day(1).ok()?;
    }
    if parsed.hour_div_12().is_none() && parsed.hour_mod_12().is_some() {
        parsed.set_ampm(false).ok()?;
    }
    if parsed.hour_mod_12().is_some() && parsed.minute().is_none() {
        parsed.set_minute(0).ok()?;
    }
    let time = match parsed.hour_mod_12() {
        Some(_) => parsed.to_naive_time().ok()?,
        None => chrono::NaiveTime::MIN,
    };
    let local = parsed.to_naive_date().ok()?.and_time(time).and_utc();
    Some(local.timestamp_millis() - i64::from(parsed.offset().unwrap_or(0)) * 1000)
}

fn charset_name(name: &str) -> Result<&'static str> {
    ensure!(
        name.starts_with(|ch: char| ch.is_ascii_alphanumeric())
            && name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"-+._:".contains(&b)),
        "IllegalCharsetNameException"
    );
    Ok(match name.to_ascii_lowercase().as_str() {
        "utf-8" | "utf8" | "unicode-1-1-utf-8" => "UTF-8",
        "windows-31j" | "cswindows31j" | "ms932" | "windows-932" => "windows-31j",
        "shift_jis" | "shift-jis" | "sjis" | "ms_kanji" | "x-sjis" | "csshiftjis" => "Shift_JIS",
        "euc-kr" | "cseuckr" | "ks_c_5601-1987" | "euc_kr" | "euckr" | "5601" | "ksc5601_1987"
        | "ksc5601" | "ksc_5601" | "ksc5601-1987" => "EUC-KR",
        "x-windows-949" | "ms949" | "ms_949" | "windows-949" | "windows949" => "x-windows-949",
        _ => bail!("UnsupportedCharsetException"),
    })
}
fn property_type(class: &str) -> Option<(i64, bool)> {
    let kind = class.strip_prefix("Lkotlin/jvm/internal/")?;
    let ty = kind.strip_prefix("Mutable").unwrap_or(kind);
    let arity = match ty
        .strip_prefix("PropertyReference")?
        .strip_suffix("Impl;")?
    {
        "0" => 0,
        "1" => 1,
        "2" => 2,
        _ => return None,
    };
    Some((arity, ty != kind))
}
impl Vm<'_> {
    fn class_token(&mut self, class: Arc<str>) -> Result<V> {
        if let Some(token) = self.class_tokens.get(&class) {
            return Ok(token.clone());
        }
        let token = self.alloc("Ljava/lang/Class;")?;
        self.set(&token, "name", S(class.clone()))?;
        self.pin();
        self.class_tokens.insert(class, token.clone());
        Ok(token)
    }
    /// The one boxed object the JVM keeps for each truth value.
    fn boolean(&mut self, value: bool) -> Result<V> {
        let name = if value { "TRUE" } else { "FALSE" };
        let key = format!("Ljava/lang/Boolean;:{name}");
        if let Some(existing) = self.class_tokens.get(key.as_str()) {
            return Ok(existing.clone());
        }
        let boxed = self.alloc("Ljava/lang/Boolean;")?;
        self.set(&boxed, "name", S(name.into()))?;
        self.set(&boxed, "value", N(value as i64))?;
        self.pin();
        self.class_tokens.insert(key.into(), boxed.clone());
        Ok(boxed)
    }
    pub fn alloc(&mut self, class: &str) -> Result<V> {
        ensure!(
            self.heap.len() < self.object_room() && class.len() <= 512,
            "object limit"
        );
        let class = self.name(class);
        if self.heap.len() == self.heap.capacity() {
            // Doubling a heap of a hundred thousand objects is what a phone notices.
            self.heap.reserve_exact(self.heap.len() / 4 + 64);
        }
        self.heap.push(Object {
            class,
            ..Default::default()
        });
        Ok(R(self.heap.len() - 1))
    }
    pub fn get(&self, r: &V) -> Result<&Object> {
        self.heap.get(r.index()?).context("bad reference")
    }
    pub(crate) fn edit(&mut self, r: &V) -> Result<&mut Object> {
        let i = r.index()?;
        self.wrote(i);
        self.heap.get_mut(i).context("bad reference")
    }
    pub(crate) fn copy_items(&mut self, r: &V) -> Result<Vec<V>> {
        let size = self.get(r)?.items.len() * std::mem::size_of::<V>();
        self.bytes = self.bytes.checked_sub(size).context("collection budget")?;
        Ok(self.get(r)?.items.clone())
    }
    pub fn set(&mut self, r: &V, key: &str, v: V) -> Result<()> {
        ensure!(key.len() <= 128, "field limit");
        let key = self.name(key);
        self.set_named(r, key, v)
    }
    fn set_named(&mut self, r: &V, key: Arc<str>, v: V) -> Result<()> {
        let fields = &mut self.edit(r)?.fields;
        ensure!(
            fields.len() < 128 || fields.contains_key(&key),
            "field limit"
        );
        fields.insert(key, v);
        Ok(())
    }
    pub(crate) fn run_job(&mut self, job: &V, scope: &V, block: &V, depth: usize) -> Result<()> {
        let (unit, method) = self
            .dex
            .find(&self.get(block)?.class, "invoke")?
            .context("missing launch body")?;

        let outcome = self
            .execute(
                unit,
                method,
                &[block.clone(), scope.clone(), N(0)],
                depth + 1,
            )
            .and_then(|value| self.complete(value));
        if let Err(error) = outcome {
            ensure!(!self.cancel.load(Ordering::Relaxed), "cancelled");
            self.pending = None;
            if self.cache.contains_key("androidx.preference.edited") {
                // A failed child job is distinct from the listener's
                // Boolean acceptance of the local preference.
                self.cache
                    .insert("androidx.preference.jobFailed".into(), N(1));
            }
            self.set(job, "failure", S(error.to_string().into()))?;
        }
        Ok(())
    }
    pub fn dispatch_messages(&mut self) -> Result<()> {
        if let Some(queue) = self.cache.get("android.os.Looper").cloned() {
            ensure!(
                self.cache
                    .insert("android.os.dispatching".into(), N(1))
                    .is_none(),
                "reentrant handler dispatch"
            );
            let mut i = 0;
            while let Some(action) = self.get(&queue)?.items.get(i).cloned() {
                self.call(&action, "run", &[])?;
                i += 1;
            }
            self.edit(&queue)?.items.clear();
            self.cache.remove("android.os.dispatching");
        }
        Ok(())
    }
    /// The groups as text, with the match's position in the source.
    fn match_result(&mut self, text: &Arc<str>, found: &fancy_regex::Captures<str>) -> Result<V> {
        let whole = found.get(0).context("missing match")?;
        let out = self.alloc("Lkotlin/text/MatchResult;")?;
        let mut absent = 0;
        for (i, group) in found.iter().take(64).enumerate() {
            absent |= (group.is_none() as i64) << i;
            let part = group.map_or("", |g| g.as_str());
            self.bytes = self.bytes.checked_sub(part.len()).context("text limit")?;
            self.edit(&out)?.items.push(S(part.into()));
        }
        self.set(&out, "absent", N(absent))?;
        self.set(&out, "input", S(text.clone()))?;
        self.set(&out, "from", N(whole.start() as i64))?;
        self.set(&out, "to", N(whole.end() as i64))?;
        Ok(out)
    }
    /// Natural order, as Kotlin's sorted() gives it.
    fn sort_values<T>(&self, items: &mut [T], key: impl Fn(&T) -> &V) -> Result<()> {
        let mut failure = None;
        items.sort_by(|a, b| match self.natural(key(a), key(b)) {
            Ok(order) => order,
            Err(e) => {
                failure.get_or_insert(e);
                std::cmp::Ordering::Equal
            }
        });
        failure.map_or(Ok(()), Err)
    }
    /// Compares with a comparator the platform supplies, which has no code
    /// in the package.
    fn host_compare(&mut self, comparator: &V, a: &V, b: &V) -> Result<i64> {
        match &*self.get(comparator)?.class.clone() {
            "Ljava/text/Collator;" => Ok(collate(a.text()?, b.text()?)),
            COMPARE_BY => {
                for selector in self.copy_items(comparator)? {
                    let x = self.call(&selector, "invoke", std::slice::from_ref(a))?;
                    let y = self.call(&selector, "invoke", std::slice::from_ref(b))?;
                    let order = self.compare_values(&x, &y)?;
                    if order != 0 {
                        return Ok(order);
                    }
                }
                Ok(0)
            }
            IGNORE_CASE => {
                let fold = |v: &V| Ok::<_, anyhow::Error>(v.text()?.to_uppercase().to_lowercase());
                Ok(fold(a)?.encode_utf16().cmp(fold(b)?.encode_utf16()) as i64)
            }
            _ => bail!("missing comparator"),
        }
    }
    pub fn call(&mut self, this: &V, name: &str, args: &[V]) -> Result<V> {
        let class = self.get(this)?.class.clone();
        let (unit, m) = self
            .dex
            .find(&class, name)?
            .with_context(|| format!("missing {name}"))?;
        let mut input = vec![this.clone()];
        input.extend_from_slice(args);
        let result = self
            .execute(unit, m, &input, 0)
            .with_context(|| name.to_owned())?;
        self.complete(result)
    }
    fn format_zone(&self, format: &V) -> Result<Arc<str>> {
        let zone = self.get(format)?.fields.get("zone").filter(|z| **z != N(0));
        let id = zone.map(|z| self.get(z)).transpose()?;
        Ok(match id.and_then(|z| z.fields.get("id")) {
            Some(S(id)) => id.clone(),
            _ => "GMT".into(),
        })
    }
    fn await_deferred(&mut self, d: &V, depth: usize) -> Result<V> {
        let obj = self.get(d)?;
        if let Some(result) = obj.fields.get("result") {
            return Ok(result.clone());
        }
        let lambda = obj
            .fields
            .get("lambda")
            .context("missing deferred body")?
            .clone();
        let scope = obj
            .fields
            .get("scope")
            .context("missing deferred scope")?
            .clone();
        let (unit, method) = self
            .dex
            .find(&self.get(&lambda)?.class, "invoke")?
            .context("missing deferred method")?;
        ensure!(self.pending.is_none(), "cannot await while suspended");
        let out = self.execute(unit, method, &[lambda, scope, N(0)], depth + 1)?;
        let value = self.complete(out)?;
        self.set(d, "result", value.clone())?;
        Ok(value)
    }
    fn complete(&mut self, result: V) -> Result<V> {
        ensure!(self.resumes < 8, "nested continuation limit");
        self.resumes += 1;
        let outcome = self.resume(result);
        self.resumes -= 1;
        outcome
    }
    fn resume(&mut self, mut result: V) -> Result<V> {
        while let Some((call, continuation, success)) = self.pending.take() {
            ensure!(result == N(i64::MIN), "lost suspended continuation");
            result = self.exchange(&call, success)?;
            if let Some(callback) = self.get(&call)?.fields.get("callback").cloned() {
                let class = self.get(&callback)?.class.clone();
                let (unit, method) = self
                    .dex
                    .find(&class, "onResponse")?
                    .context("missing callback")?;
                self.execute(unit, method, &[callback, call.clone(), result], 0)?;
                let state = self
                    .get(&call)?
                    .fields
                    .get("state")
                    .context("missing continuation state")?;
                result = self
                    .get(state)?
                    .fields
                    .get("result")
                    .cloned()
                    .context("callback did not resume")?;
            }
            let mut frame = continuation;
            while frame != N(0) {
                let obj = self.get(&frame)?;
                let parent = obj
                    .fields
                    .get("completion")
                    .cloned()
                    .context("missing parent continuation")?;
                let class = obj.class.clone();
                let (unit, m) = self
                    .dex
                    .find(&class, "invokeSuspend")?
                    .context("missing resume method")?;
                result = self.execute(unit, m, &[frame, result], 0)?;
                if self.pending.is_some() {
                    break;
                }
                frame = parent
            }
        }
        Ok(result)
    }
    pub fn initialize(&mut self, class: &str, depth: usize) -> Result<()> {
        if self.statics.contains_key(class) {
            return Ok(());
        }
        if let Some((unit, m)) = self.dex.find(class, "<clinit>")? {
            let fields = self.alloc(class)?;
            self.pin();
            self.statics.insert(class.into(), fields);
            self.execute(unit, m, &[], depth + 1)?;
        } else if self.dex.has_default_statics(class) {
            let fields = self.alloc(class)?;
            self.pin();
            self.statics.insert(class.into(), fields);
        }
        Ok(())
    }
    fn charset_label(&self, value: &V) -> Result<&'static str> {
        let name = if let S(s) = value {
            s.as_ref()
        } else {
            self.get(value)?
                .fields
                .get("name")
                .context("missing charset")?
                .text()?
        };
        if name == "UTF_8" {
            Ok("UTF-8")
        } else {
            charset_name(name)
        }
    }
    fn charset(&self, value: &V) -> Result<&'static encoding_rs::Encoding> {
        match self.charset_label(value)? {
            "UTF-8" => Ok(encoding_rs::UTF_8),
            "windows-31j" | "Shift_JIS" => Ok(encoding_rs::SHIFT_JIS),
            "EUC-KR" | "x-windows-949" => Ok(encoding_rs::EUC_KR),
            _ => bail!("UnsupportedCharsetException"),
        }
    }
    fn encode_text<'t>(&self, text: &'t str, charset: &V) -> Result<std::borrow::Cow<'t, [u8]>> {
        let codec = self.charset(charset)?;
        if codec == encoding_rs::EUC_KR {
            // encoding_rs includes UHC extensions. Java EUC-KR only accepts KS X 1001.
            let strict = self.charset_label(charset)? == "EUC-KR";
            let mut out = Vec::with_capacity(text.len());
            for ch in text.chars() {
                if ch.is_ascii() {
                    out.push(ch as u8);
                    continue;
                }
                let mut buf = [0; 4];
                let (bytes, _, errors) = codec.encode(ch.encode_utf8(&mut buf));
                if errors || (strict && !bytes.iter().all(|b| (0xa1..=0xfe).contains(b))) {
                    out.push(b'?')
                } else {
                    out.extend_from_slice(&bytes)
                }
            }
            return Ok(out.into());
        }
        let (data, _, errors) = codec.encode(text);
        ensure!(!errors, "unmappable character");
        Ok(data)
    }
    fn fill_array(&mut self, target: &V, payload: &[u8]) -> Result<()> {
        let array = self.get(target)?;
        let width = match &*array.class {
            "[B" | "[Z" => 1,
            "[S" | "[C" => 2,
            "[I" | "[F" => 4,
            "[J" | "[D" => 8,
            _ => bail!("expected primitive array"),
        };
        ensure!(
            u16at(payload, 0)? == 0x0300 && u16at(payload, 2)? == width,
            "bad array payload"
        );
        let count = u32at(payload, 4)?;
        ensure!(count <= array.items.len(), "array payload too long");
        let size = count.checked_mul(width).context("array size")?;
        let data = payload
            .get(8..)
            .and_then(|p| p.get(..size.next_multiple_of(2)))
            .context("short array payload")?;
        let data = &data[..size];
        ensure!(
            &*array.class != "[Z" || data.iter().all(|v| *v <= 1),
            "invalid boolean"
        );
        self.steps = self.steps.checked_sub(count).context("array budget")?;
        let array = self.edit(target)?;
        for (slot, bytes) in array.items.iter_mut().zip(data.chunks_exact(width)) {
            *slot = N(match width {
                1 => bytes[0] as i8 as i64,
                2 if &*array.class == "[C" => u16::from_le_bytes(bytes.try_into()?) as i64,
                2 => i16::from_le_bytes(bytes.try_into()?) as i64,
                4 => i32::from_le_bytes(bytes.try_into()?) as i64,
                _ => i64::from_le_bytes(bytes.try_into()?),
            });
        }
        Ok(())
    }
    pub(crate) fn execute(
        &mut self,
        unit: &Dex,
        m: &Member,
        args: &[V],
        depth: usize,
    ) -> Result<V> {
        if m.code.is_none() {
            return self.interpret(unit, m, args, depth);
        }
        self.scoped(|vm| vm.interpret(unit, m, args, depth))
    }
    fn interpret(&mut self, unit: &Dex, m: &Member, args: &[V], depth: usize) -> Result<V> {
        ensure!(depth < 32, "call depth exceeded {}.{}", m.class, m.name);
        let Some(code) = m.code else {
            if let Some((unit, callee)) = self.dex.find(&m.class, &m.name)? {
                return self.execute(unit, callee, args, depth + 1);
            }
            self.charge_walk(&m.name, args)?;
            return self.host(m, args, depth);
        };
        let b = &unit.data;
        let count = u16at(b, code)?;
        ensure!(
            count <= 1024 && args.len() <= count && u16at(b, code + 2)? == args.len(),
            "unsupported frame {}.{} registers {count}, arguments {} of {}",
            m.class,
            m.name,
            args.len(),
            u16at(b, code + 2)?
        );
        let size = u32at(b, code + 12)?;
        ensure!(size <= 65536, "method size limit");
        let words = b
            .get(code + 16..code + 16 + size * 2)
            .context("short method")?;
        let mut regs = vec![N(0); count];
        regs[count - args.len()..].clone_from_slice(args);
        let mut pc = 0usize;
        let mut result = None;
        let mut exception = None;
        macro_rules! get {
            ($i:expr) => {
                regs.get($i).context("bad register")?.clone()
            };
        }
        macro_rules! put {
            ($i:expr,$v:expr) => {{
                let value = $v;
                *regs.get_mut($i).context("bad register")? = value;
            }};
        }
        macro_rules! next {
            () => {{
                let word = u16at(words, pc * 2)?;
                pc += 1;
                word
            }};
        }
        loop {
            ensure!(!self.cancel.load(Ordering::Relaxed), "cancelled");
            self.steps = self.steps.checked_sub(1).context("instruction limit")?;
            self.audit()?;
            ensure!(pc < size, "bad jump");
            let start = pc;
            let first = next!();
            let op = first & 255;
            let hi = first >> 8;
            let (a, b) = (hi & 15, hi >> 4);
            match op {
                0 if hi == 0 => (),
                0x03 | 0x06 | 0x09 => {
                    let dest = next!();
                    let src = next!();
                    put!(dest, get!(src))
                }
                0x01 | 0x04 | 0x07 => put!(a, get!(b)),
                0x02 | 0x05 | 0x08 => put!(hi, get!(next!())),
                0x0d => put!(hi, exception.take().context("no exception")?),
                0x15 => put!(hi, N((next!() as i16 as i64) << 16)),
                0x20 => {
                    let ty = unit.types.get(next!()).context("bad instanceof")?;
                    let is_type = match get!(b) {
                        N(_) => false,
                        S(_) => self.dex.derives("Ljava/lang/String;", ty),
                        v => self.dex.derives(&self.get(&v)?.class, ty),
                    };
                    put!(a, N(is_type as i64))
                }
                0x21 => put!(a, N(self.get(&get!(b))?.items.len() as i64)),
                0x25 => {
                    let ty = unit.types.get(next!()).context("bad array type")?;
                    let first = next!();
                    let array = self.alloc(ty)?;
                    for i in first..first + hi {
                        self.edit(&array)?.items.push(get!(i))
                    }
                    result = Some(array)
                }
                0x0a..=0x0c => put!(hi, result.take().context("no result")?),
                0x0e => return Ok(N(0)),
                0x0f..=0x11 => return Ok(get!(hi)),
                0x12 => put!(a, N(((b as i64) << 60) >> 60)),
                0x13 | 0x16 => put!(hi, N(next!() as i16 as i64)),
                0x14 | 0x17 => {
                    let lo = next!();
                    put!(hi, N((lo | (next!() << 16)) as i32 as i64))
                }
                0x18 => {
                    let mut n = 0i64;
                    for i in 0..4 {
                        n |= (next!() as i64) << (16 * i)
                    }
                    put!(hi, N(n))
                }
                0x19 => put!(hi, N((next!() as i64) << 48)),
                0x1a => put!(
                    hi,
                    S(unit.strings.get(next!()).context("bad string")?.clone())
                ),
                0x1f => {
                    let ty = unit.types.get(next!()).context("bad cast")?;
                    let v = get!(hi);
                    if matches!(v, R(_))
                        && &*self.get(&v)?.class == "Luy/kohesive/injekt/api/InjektScope;"
                        && matches!(
                            &**ty,
                            "Landroid/app/Application;" | "Lkotlinx/serialization/json/Json;"
                        )
                    {
                        self.edit(&v)?.class = ty.clone();
                        if ty.ends_with("/Json;") {
                            // The app hands out Json { explicitNulls = false }.
                            self.set(&v, "setExplicitNulls", N(0))?;
                        }
                    }
                    ensure!(
                        v == N(0)
                            || matches!(v, R(_))
                                && (self.dex.derives(&self.get(&v)?.class, ty)
                                    || &**ty == "Ljava/lang/Object;"
                                    || (&**ty == "[Ljava/lang/Comparable;"
                                        && &*self.get(&v)?.class == "[Ljava/lang/String;"))
                            || matches!(v, S(_)) && self.dex.derives("Ljava/lang/String;", ty),
                        "unsupported cast to {ty}"
                    );
                }
                0x1c => {
                    let class = unit.types.get(next!()).context("bad type")?;
                    put!(hi, self.class_token(class.clone())?)
                }
                0x22 => {
                    let class = unit.types.get(next!()).context("bad class")?;
                    self.initialize(class, depth)?;
                    put!(hi, self.alloc(class)?)
                }
                0x24 => {
                    let ty = unit.types.get(next!()).context("bad array type")?;
                    let list = next!();
                    ensure!(b <= 5, "bad array size");
                    let array = self.alloc(ty)?;
                    for i in 0..b {
                        self.edit(&array)?.items.push(get!(if i == 4 {
                            a
                        } else {
                            (list >> (4 * i)) & 15
                        }))
                    }
                    result = Some(array)
                }
                0x1d | 0x1e => {
                    let r = get!(hi);
                    let count = self.get(&r)?.fields.get("monitor").map_or(Ok(0), V::num)?;
                    if op == 0x1d {
                        self.set(&r, "monitor", N(count + 1))?;
                    } else {
                        ensure!(count > 0, "unmatched monitor exit");
                        self.set(&r, "monitor", N(count - 1))?;
                    }
                }
                0x2f | 0x30 => {
                    let pair = next!();
                    let x = f64::from_bits(get!(pair & 255).num()? as u64);
                    let y = f64::from_bits(get!(pair >> 8).num()? as u64);
                    let order = x
                        .partial_cmp(&y)
                        .map_or(if op == 0x2f { -1 } else { 1 }, |v| v as i64);
                    put!(hi, N(order))
                }
                0x2d | 0x2e => {
                    let pair = next!();
                    let x = f32::from_bits(get!(pair & 255).num()? as u32);
                    let y = f32::from_bits(get!(pair >> 8).num()? as u32);
                    let order = x
                        .partial_cmp(&y)
                        .map_or(if op == 0x2d { -1 } else { 1 }, |o| o as i64);
                    put!(hi, N(order))
                }
                0x2b | 0x2c => {
                    let key = get!(hi).num()? as i32;
                    let offset = u32at(words, (start + 1) * 2)? as i32;
                    pc += 2;
                    let addr = start
                        .checked_add_signed(offset as isize)
                        .context("bad switch")?;
                    ensure!(
                        addr < size
                            && u16at(words, addr * 2)? == if op == 0x2b { 0x100 } else { 0x200 },
                        "bad switch table"
                    );
                    let len = u16at(words, addr * 2 + 2)?;
                    if op == 0x2c {
                        self.steps = self.steps.checked_sub(len).context("switch budget")?;
                        for i in 0..len {
                            if u32at(words, addr * 2 + 4 + i * 4)? as i32 == key {
                                let off = u32at(words, addr * 2 + 4 + (len + i) * 4)? as i32;
                                pc = start.wrapping_add_signed(off as isize);
                                break;
                            }
                        }
                        continue;
                    }
                    let first = u32at(words, addr * 2 + 4)? as i32;
                    let i = key.wrapping_sub(first) as u32 as usize;
                    if i < len {
                        let jump = u32at(words, addr * 2 + 8 + i * 4)? as i32;
                        pc = start.wrapping_add_signed(jump as isize)
                    }
                }
                0x23 => {
                    let len = get!(b).num()?;
                    ensure!(
                        (0..=self.room(1024) as i64).contains(&len),
                        "array limit {len} in {}.{}",
                        m.class,
                        m.name
                    );
                    let array = self.alloc(unit.types.get(next!()).context("bad array type")?)?;
                    self.bytes = self
                        .bytes
                        .checked_sub(len as usize * std::mem::size_of::<V>())
                        .context("array budget")?;
                    self.edit(&array)?.items = vec![N(0); len as usize];
                    put!(a, array)
                }
                0x26 => {
                    let offset = u32at(words, pc * 2)? as i32;
                    pc += 2;
                    let at = start
                        .checked_add_signed(offset as isize)
                        .context("bad array offset")?;
                    ensure!(at < size && at % 2 == 0, "bad array alignment");
                    self.fill_array(&get!(hi), &words[at * 2..])?;
                }
                0x27 => {
                    let thrown = get!(hi);
                    let exception = self.get(&thrown)?;
                    if &*exception.class == "Leu/kanade/tachiyomi/network/HttpException;" {
                        let code = exception
                            .fields
                            .get("code")
                            .context("missing HTTP code")?
                            .num()?;
                        bail!("HTTP {code}")
                    }
                    let msg = &*exception.buffer;
                    bail!("exception: {msg}")
                }
                0x28 => pc = start.wrapping_add_signed(hi as i8 as isize),
                0x29 => pc = start.wrapping_add_signed(u16at(words, pc * 2)? as i16 as isize),
                0x31 => {
                    let pair = next!();
                    put!(
                        hi,
                        N(get!(pair & 255).num()?.cmp(&get!(pair >> 8).num()?) as i64)
                    )
                }
                0x32..=0x3d => {
                    let offset = next!() as i16;
                    let (x, y) = if op < 0x38 {
                        (get!(a), get!(b))
                    } else {
                        (get!(hi), N(0))
                    };
                    let take = match (op - 0x32) % 6 {
                        0 => x == y,
                        1 => x != y,
                        2 => x.num()? < y.num()?,
                        3 => x.num()? >= y.num()?,
                        4 => x.num()? > y.num()?,
                        _ => x.num()? <= y.num()?,
                    };
                    if take {
                        pc = start.wrapping_add_signed(offset as isize)
                    }
                }
                0x44..=0x4a => {
                    let pair = next!();
                    let i = usize::try_from(get!(pair >> 8).num()?)?;
                    put!(
                        hi,
                        self.get(&get!(pair & 255))?
                            .items
                            .get(i)
                            .context("bad array index")?
                            .clone()
                    )
                }
                0x4b..=0x51 => {
                    let pair = next!();
                    let i = usize::try_from(get!(pair >> 8).num()?)?;
                    *self
                        .edit(&get!(pair & 255))?
                        .items
                        .get_mut(i)
                        .context("bad array index")? = get!(hi);
                }
                0x52..=0x5f => {
                    let f = unit.fields.get(next!()).context("bad field")?;
                    let object = get!(b);
                    ensure!(
                        self.dex.derives(&self.get(&object)?.class, &f.class),
                        "wrong field owner"
                    );
                    if op < 0x59 {
                        put!(
                            a,
                            self.get(&object)?
                                .fields
                                .get(&f.key)
                                .cloned()
                                .unwrap_or(N(0))
                        )
                    } else {
                        self.set_named(&object, f.key.clone(), get!(a))?
                    }
                }
                0x60..=0x6d => {
                    let f = unit.fields.get(next!()).context("bad static")?;
                    if op == 0x62
                        && &*f.class == "Landroid/os/Build;"
                        && matches!(&*f.name, "MANUFACTURER" | "MODEL")
                    {
                        // A guest sees neither the host model nor its user-supplied device name.
                        put!(hi, S("unknown".into()));
                        continue;
                    }
                    if (op == 0x62 && &*f.name == "RELEASE" || op == 0x60 && &*f.name == "SDK_INT")
                        && &*f.class == "Landroid/os/Build$VERSION;"
                    {
                        // AndroidCompat uses zero and null on non-Android hosts.
                        put!(hi, N(0));
                        continue;
                    }
                    if op == 0x62
                        && &*f.class == "Lkotlinx/serialization/json/JsonNull;"
                        && &*f.name == "INSTANCE"
                    {
                        let value = self.json_element(serde_json::Value::Null)?;
                        put!(hi, value);
                        continue;
                    }
                    if op == 0x62 && &*f.class == "Lokhttp3/Headers;" && &*f.name == "EMPTY" {
                        let value = self.alloc("Lokhttp3/Headers;")?;
                        put!(hi, value);
                        continue;
                    }
                    if op == 0x62
                        && ((&*f.name == "Companion"
                            && matches!(
                                &*f.class,
                                MANGA
                                    | SANIME
                                    | EPISODE
                                    | CHAPTER
                                    | "Lkotlinx/serialization/json/JsonElement;"
                                    | "Lkotlinx/serialization/json/JsonObject;"
                                    | "Lkotlinx/serialization/json/JsonArray;"
                                    | "Lokio/ByteString;"
                                    | "Lkotlin/Result;"
                                    | "Leu/kanade/tachiyomi/animesource/model/Hoster;"
                                    | "Lokhttp3/RequestBody;"
                                    | "Lokhttp3/MediaType;"
                                    | "Lokhttp3/HttpUrl;"
                                    | "Lokhttp3/Headers;"
                                    | "Lkotlin/time/Instant;"
                                    | "Lkotlin/time/Duration;"
                                    | "Lkotlin/text/Regex;"
                            ))
                            || (&*f.class == "Leu/kanade/tachiyomi/AppInfo;"
                                && &*f.name == "INSTANCE")
                            || (&*f.class == "Ljava/math/RoundingMode;" && &*f.name == "HALF_UP")
                            || (&*f.class == "Ljava/math/BigInteger;" && &*f.name == "ZERO")
                            || (&*f.class == "Lokio/ByteString;" && &*f.name == "EMPTY")
                            || (&*f.class
                                == "Lkotlinx/serialization/descriptors/PrimitiveKind$STRING;"
                                && &*f.name == "INSTANCE")
                            || matches!(
                                (&*f.class, &*f.name),
                                (
                                    "Landroid/graphics/Typeface;",
                                    "SANS_SERIF"
                                        | "DEFAULT"
                                        | "SERIF"
                                        | "MONOSPACE"
                                        | "DEFAULT_BOLD"
                                ) | ("Landroid/graphics/Bitmap$Config;", "ARGB_8888")
                                    | ("Landroid/graphics/Bitmap$CompressFormat;", "JPEG" | "PNG")
                                    | (
                                        "Landroid/text/Layout$Alignment;",
                                        "ALIGN_CENTER" | "ALIGN_NORMAL" | "ALIGN_OPPOSITE"
                                    )
                            )
                            || (&*f.class == "Ljava/time/format/DateTimeFormatter;"
                                && &*f.name == "ISO_LOCAL_DATE_TIME")
                            || (&*f.class == "Lokhttp3/Dns;" && &*f.name == "SYSTEM")
                            || (&*f.class == "Ljava/nio/charset/StandardCharsets;"
                                && &*f.name == "UTF_8")
                            || (&*f.class == "Lkotlinx/serialization/json/Json;"
                                && &*f.name == "Default")
                            || (&*f.class == "Lkotlin/random/Random;" && &*f.name == "Default")
                            || matches!(
                                &*f.class,
                                "Ljava/util/Locale;"
                                    | "Lokhttp3/CacheControl;"
                                    | "Lokhttp3/Protocol;"
                                    | "Lokhttp3/CookieJar;"
                                    | "Lokhttp3/Gzip;"
                                    | "Lokhttp3/brotli/Brotli;"
                                    | "Lokhttp3/zstd/Zstd;"
                                    | "Leu/kanade/tachiyomi/animesource/model/FetchType;"
                                    | "Ljava/util/concurrent/TimeUnit;"
                                    | "Ljava/text/Normalizer$Form;"
                                    | "Leu/kanade/tachiyomi/animesource/model/AnimeUpdateStrategy;"
                                    | "Lkotlinx/serialization/internal/DoubleSerializer;"
                                    | "Lkotlinx/serialization/internal/FloatSerializer;"
                                    | "Ljava/time/ZoneOffset;"
                                    | "Lkotlinx/serialization/internal/StringSerializer;"
                                    | "Lkotlinx/serialization/internal/BooleanSerializer;"
                                    | "Lkotlinx/serialization/internal/LongSerializer;"
                                    | "Lkotlinx/serialization/internal/IntSerializer;"
                                    | "Lkotlinx/serialization/json/JsonElementSerializer;"
                                    | "Lkotlinx/serialization/json/JsonPrimitiveSerializer;"
                                    | "Lkotlin/Unit;"
                                    | "Lkotlinx/coroutines/GlobalScope;"
                                    | "Lkotlin/LazyThreadSafetyMode;"
                                    | "Lkotlin/jvm/internal/StringCompanionObject;"
                                    | "Lkotlin/time/Clock$System;"
                                    | "Lkotlin/time/DurationUnit;"
                                    | "Ljava/time/temporal/ChronoUnit;"
                                    | "Lkotlin/text/RegexOption;"
                                    | "Lkotlin/text/Charsets;"
                                    | "Ljava/lang/Boolean;"
                                    | "Leu/kanade/tachiyomi/source/model/UpdateStrategy;"
                            ))
                    {
                        let key = f.key.clone();
                        if let Some(existing) = self.class_tokens.get(&key) {
                            put!(hi, existing.clone());
                            continue;
                        }
                        let value = if &*f.class == "Leu/kanade/tachiyomi/animesource/model/Hoster;"
                            && &*f.name == "Companion"
                        {
                            self.alloc("Leu/kanade/tachiyomi/animesource/model/Hoster$Companion;")?
                        } else {
                            self.alloc(&f.class)?
                        };
                        self.pin();
                        self.class_tokens.insert(key, value.clone());
                        self.set(&value, "name", S(f.name.clone()))?;
                        if &*f.class == "Ljava/time/format/DateTimeFormatter;" {
                            let pattern = S("%Y-%m-%dT%H:%M[:%S%.f]".into());
                            self.set(&value, "pattern", pattern)?;
                        }
                        if &*f.class == "Ljava/lang/Boolean;" {
                            self.set(&value, "value", N((&*f.name == "TRUE") as i64))?;
                        }
                        if matches!(
                            &*f.class,
                            "Leu/kanade/tachiyomi/source/model/UpdateStrategy;"
                                | "Leu/kanade/tachiyomi/animesource/model/AnimeUpdateStrategy;"
                        ) {
                            self.set(&value, "ordinal", N((&*f.name == "ONLY_FETCH_ONCE") as i64))?
                        }
                        put!(hi, value)
                    } else {
                        self.initialize(&f.class, depth)?;
                        let slot = self
                            .statics
                            .get(&f.class)
                            .with_context(|| {
                                format!("unsupported static field {}.{}", f.class, f.name)
                            })?
                            .clone();
                        if op >= 0x67 {
                            self.set(&slot, &f.name, get!(hi))?
                        } else {
                            put!(
                                hi,
                                self.get(&slot)?
                                    .fields
                                    .get(&f.name)
                                    .cloned()
                                    .unwrap_or(N(0))
                            )
                        }
                    }
                }
                0x6e..=0x72 | 0x74..=0x78 => {
                    let index = next!();
                    let target = unit.methods.get(index).context("bad method index")?;
                    let list = next!();
                    let mut input = vec![];
                    if op < 0x74 {
                        ensure!(b <= 5, "invoke arity");
                        for i in 0..b {
                            input.push(get!(if i == 4 { a } else { (list >> (4 * i)) & 15 }))
                        }
                    } else {
                        for i in list..list + hi {
                            input.push(get!(i))
                        }
                    }
                    if op == 0x71 || op == 0x77 {
                        self.initialize(&target.class, depth)?
                    }
                    let resolved = if matches!(op, 0x6e | 0x72 | 0x74 | 0x78)
                        && matches!(input.first(), Some(R(_)))
                    {
                        let receiver = self.get(&input[0])?.class.clone();
                        if receiver != target.class {
                            self.dex
                                .lookup(&receiver, &target.name, Some((unit, index)))?
                        } else {
                            None
                        }
                    } else {
                        None
                    };
                    let (callee, target) = resolved.unwrap_or((unit, target));
                    if &*target.class == "Ljava/lang/String;"
                        && &*target.name == "<init>"
                        && input
                            .get(1)
                            .and_then(|v| self.get(v).ok())
                            .is_some_and(|v| matches!(&*v.class, "[B" | "[C"))
                    {
                        let array = self.get(&input[1])?;
                        let items = &array.items;
                        let (slice, rest) = match &input[2..] {
                            [N(start), N(len), rest @ ..] => {
                                let range = items
                                    .get(usize::try_from(*start)?..)
                                    .and_then(|s| s.get(..usize::try_from(*len).ok()?))
                                    .context("string range")?;
                                (range, rest)
                            }
                            rest => (items.as_slice(), rest),
                        };
                        let text = match (&*array.class, rest) {
                            ("[B", [charset]) => {
                                let bytes = slice
                                    .iter()
                                    .map(|v| v.num().map(|n| n as u8))
                                    .collect::<Result<Vec<_>>>()?;
                                self.charset(charset)?
                                    .decode_without_bom_handling(&bytes)
                                    .0
                                    .into_owned()
                            }
                            ("[C", []) => {
                                let units = slice
                                    .iter()
                                    .map(|v| v.num().map(|n| n as u16))
                                    .collect::<Result<Vec<_>>>()?;
                                String::from_utf16_lossy(&units)
                            }
                            _ => bail!("invalid string constructor"),
                        };
                        self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                        let value = S(text.into());
                        for reg in &mut regs {
                            if *reg == input[0] {
                                *reg = value.clone()
                            }
                        }
                        continue;
                    }
                    match self.execute(callee, target, &input, depth + 1) {
                        Ok(v) => result = Some(v),
                        Err(e) => {
                            // Only guest exceptions may enter a DEX handler. Host policy,
                            // cancellation and resource limits always escape.
                            let Some(guest) = e.downcast_ref::<GuestException>() else {
                                return Err(e);
                            };
                            let kind = guest.class();
                            let Some(to) = unit.handler(code, size, start, kind)? else {
                                return Err(e);
                            };
                            pc = to;
                            exception = Some(self.alloc(kind)?)
                        }
                    }
                }
                0x8d..=0x8f => {
                    let n = get!(b).num()?;
                    put!(
                        a,
                        N(match op {
                            0x8d => n as i8 as i64,
                            0x8e => n as u16 as i64,
                            _ => n as i16 as i64,
                        })
                    )
                }
                0xa6..=0xaa | 0xc6..=0xca => {
                    let (dest, left, right) = if op < 0xc6 {
                        let pair = next!();
                        (hi, pair & 255, pair >> 8)
                    } else {
                        (a, a, b)
                    };
                    let x = f32::from_bits(get!(left).num()? as u32);
                    let y = f32::from_bits(get!(right).num()? as u32);
                    let z = match op & 15 {
                        6 => x + y,
                        7 => x - y,
                        8 => x * y,
                        9 => x / y,
                        _ => x % y,
                    };
                    put!(dest, N(z.to_bits() as i64))
                }
                0xab..=0xaf | 0xcb..=0xcf => {
                    let (dest, left, right) = if op < 0xcb {
                        let pair = next!();
                        (hi, pair & 255, pair >> 8)
                    } else {
                        (a, a, b)
                    };
                    let x = f64::from_bits(get!(left).num()? as u64);
                    let y = f64::from_bits(get!(right).num()? as u64);
                    let z = match op & 15 {
                        11 => x + y,
                        12 => x - y,
                        13 => x * y,
                        14 => x / y,
                        _ => x % y,
                    };
                    put!(dest, N(z.to_bits() as i64))
                }
                0x7b => put!(a, N((get!(b).num()? as i32).wrapping_neg() as i64)),
                0x7c => put!(a, N(!(get!(b).num()? as i32) as i64)),
                0x7d => put!(a, N(get!(b).num()?.wrapping_neg())),
                0x7e => put!(a, N(!get!(b).num()?)),
                0x7f => put!(a, N((get!(b).num()? as u32 ^ (1 << 31)) as i64)),
                0x80 => put!(a, N(get!(b).num()? ^ i64::MIN)),
                0x83 => put!(a, N((get!(b).num()? as i32 as f64).to_bits() as i64)),
                0x84 => put!(a, N(get!(b).num()? as i32 as i64)),
                0x85 => put!(a, N((get!(b).num()? as f32).to_bits() as i64)),
                0x86 => put!(a, N((get!(b).num()? as f64).to_bits() as i64)),
                0x88 => put!(a, N(f32::from_bits(get!(b).num()? as u32) as i64)),
                0x89 => put!(
                    a,
                    N((f32::from_bits(get!(b).num()? as u32) as f64).to_bits() as i64)
                ),
                0x8a => put!(a, N(f64::from_bits(get!(b).num()? as u64) as i32 as i64)),
                0x8b => put!(a, N(f64::from_bits(get!(b).num()? as u64) as i64)),
                0x8c => put!(
                    a,
                    N((f64::from_bits(get!(b).num()? as u64) as f32).to_bits() as i64)
                ),
                0x81 => put!(a, N(get!(b).num()? as i32 as i64)),
                0x9b..=0xa5 | 0xbb..=0xc5 => {
                    let (dest, x, y) = if op < 0xbb {
                        let pair = next!();
                        (hi, get!(pair & 255).num()?, get!(pair >> 8).num()?)
                    } else {
                        (a, get!(a).num()?, get!(b).num()?)
                    };
                    let value = match op & 0x1f {
                        27 => x.wrapping_add(y),
                        28 => x.wrapping_sub(y),
                        29 => x.wrapping_mul(y),
                        30 if y != 0 => x.wrapping_div(y),
                        31 if y != 0 => x.wrapping_rem(y),
                        0 => x & y,
                        1 => x | y,
                        2 => x ^ y,
                        3 => x.wrapping_shl(y as u32),
                        4 => x.wrapping_shr(y as u32),
                        5 => (x as u64).wrapping_shr(y as u32) as i64,
                        _ => bail!("division by zero"),
                    };
                    put!(dest, N(value))
                }
                0x82 => put!(a, N((get!(b).num()? as i32 as f32).to_bits() as i64)),
                0x87 => put!(a, N(f32::from_bits(get!(b).num()? as u32) as i32 as i64)),
                0x90..=0x9a | 0xb0..=0xba => {
                    let (dest, x, y) = if op < 0xb0 {
                        let pair = next!();
                        (
                            hi,
                            get!(pair & 255).num()? as i32,
                            get!(pair >> 8).num()? as i32,
                        )
                    } else {
                        (a, get!(a).num()? as i32, get!(b).num()? as i32)
                    };
                    let value = match op & 15 {
                        0 => x.wrapping_add(y),
                        1 => x.wrapping_sub(y),
                        2 => x.wrapping_mul(y),
                        3 if y != 0 => x.wrapping_div(y),
                        4 if y != 0 => x.wrapping_rem(y),
                        5 => x & y,
                        6 => x | y,
                        7 => x ^ y,
                        8 => x.wrapping_shl(y as u32),
                        9 => x.wrapping_shr(y as u32),
                        10 => (x as u32).wrapping_shr(y as u32) as i32,
                        _ => bail!("division by zero"),
                    };
                    put!(dest, N(value.into()))
                }
                0xd0..=0xd7 => {
                    let x = get!(b).num()? as i32;
                    let n = next!() as i16 as i32;
                    let val = match op {
                        0xd0 => x.wrapping_add(n),
                        0xd1 => n.wrapping_sub(x),
                        0xd2 => x.wrapping_mul(n),
                        0xd3 if n != 0 => x.wrapping_div(n),
                        0xd4 if n != 0 => x.wrapping_rem(n),
                        0xd5 => x & n,
                        0xd6 => x | n,
                        0xd7 => x ^ n,
                        _ => bail!("division by zero"),
                    };
                    put!(a, N(val.into()))
                }
                0xd8..=0xe2 => {
                    let pair = next!();
                    let n = get!(pair & 255).num()? as i32;
                    let value = (pair >> 8) as i8 as i32;
                    let out = match op {
                        0xd8 => n.wrapping_add(value),
                        0xd9 => value.wrapping_sub(n),
                        0xda => n.wrapping_mul(value),
                        0xdb if value != 0 => n.wrapping_div(value),
                        0xdc if value != 0 => n.wrapping_rem(value),
                        0xdb | 0xdc => bail!("division by zero"),
                        0xdd => n & value,
                        0xde => n | value,
                        0xdf => n ^ value,
                        0xe0 => n.wrapping_shl(value as u32),
                        0xe1 => n.wrapping_shr(value as u32),
                        _ => (n as u32).wrapping_shr(value as u32) as i32,
                    };
                    put!(hi, N(out.into()))
                }

                _ => bail!("unsupported instruction {op:#x}"),
            }
        }
    }
}
impl Vm<'_> {
    pub(crate) fn set_header(&mut self, r: &V, key: &str, val: &str) -> Result<()> {
        ensure!(
            !key.is_empty()
                && key.len() <= 128
                && val.len() <= 8192
                && key.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-')
                && val.bytes().all(|c| c == b'\t' || (32..=126).contains(&c)),
            "bad header"
        );
        self.set(r, &key.to_ascii_lowercase(), S(val.into()))
    }

    fn collection_operand(&self, v: &V) -> bool {
        self.get(v).is_ok_and(|o| {
            o.class.starts_with('[') || self.dex.derives(&o.class, "Ljava/util/Collection;")
        })
    }

    fn value_hash(&mut self, v: &V, depth: usize) -> Result<i32> {
        ensure!(depth < 32, "hash depth");
        self.steps = self.steps.checked_sub(1).context("hash budget")?;
        Ok(match v {
            N(n) => *n as i32,
            S(s) => s
                .encode_utf16()
                .fold(0i32, |acc, n| acc.wrapping_mul(31).wrapping_add(n as i32)),
            R(i) => {
                let o = self.get(v)?;
                match &*o.class {
                    "Lkotlin/Pair;" => {
                        let a = o.fields.get("getFirst").context("first")?.clone();
                        let b = o.fields.get("getSecond").context("second")?.clone();
                        self.value_hash(&a, depth + 1)?
                            .wrapping_mul(31)
                            .wrapping_add(self.value_hash(&b, depth + 1)?)
                    }
                    "Ljava/lang/Integer;" => {
                        o.fields.get("value").context("boxed int")?.num()? as i32
                    }
                    _ => {
                        let i = *i;
                        // The address of an object is its hash, so it has to stay.
                        self.pin();
                        i as i32
                    }
                }
            }
        })
    }
    pub(crate) fn add_set(&mut self, set: &V, value: &V) -> Result<bool> {
        self.steps = self
            .steps
            .checked_sub(self.get(set)?.items.len().div_ceil(32))
            .context("set budget")?;
        let items = &self.get(set)?.items;
        if items.contains(value) {
            return Ok(false);
        }
        ensure!(items.len() < self.room(4096), "set limit");
        self.bytes = self
            .bytes
            .checked_sub(std::mem::size_of::<V>())
            .context("set budget")?;
        self.edit(set)?.items.push(value.clone());
        Ok(true)
    }

    fn host(&mut self, m: &Member, args: &[V], depth: usize) -> Result<V> {
        let class = &*m.class;
        if matches!(class, crate::store::PREF | crate::store::EDIT) {
            if let Some(v) = self.preference_op(class, &m.name, args)? {
                return Ok(v);
            }
        }
        if class == "Lrx/Observable;" || class == "Lrx/observables/BlockingObservable;" {
            return self.rx(&m.name, args, depth);
        }
        if class.starts_with("Ljava/time/")
            || matches!(
                class,
                "Lkotlin/time/Instant;"
                    | "Lkotlin/time/Instant$Companion;"
                    | "Lkotlin/time/Clock$System;"
            )
        {
            return self.java_time(class, &m.name, args);
        }
        if class.starts_with("Lkotlinx/serialization/") {
            if let Some(v) = self.serialization(m, args, depth)? {
                return Ok(v);
            }
        }
        if self.graphics.is_some()
            && (class == "Lokio/Buffer;"
                || class.starts_with("Landroid/graphics/")
                || class.starts_with("Landroid/text/"))
        {
            if let Some(v) = self.draw(class, &m.name, args)? {
                return Ok(v);
            }
        }
        if let Some(v) = self.http(m, args, depth)? {
            return Ok(v);
        }
        self.builtin(m, args, depth)
    }

    /// Keys and values of a map in turn, including those of a JSON object.
    fn map_pairs(&mut self, map: &V) -> Result<Vec<V>> {
        let Some(serde_json::Value::Object(fields)) = self.serial.get(&map.index()?) else {
            return self.copy_items(map);
        };
        ensure!(fields.len() <= self.room(4096), "JSON map limit");
        let mut items = vec![];
        for (key, value) in fields.clone() {
            items.push(S(key.into()));
            items.push(self.json_element(value)?);
        }
        Ok(items)
    }
    fn builtin(&mut self, m: &Member, args: &[V], depth: usize) -> Result<V> {
        let class = &*m.class;
        let format_scalar = |v: i64| -> Result<String> {
            let kind = m.shorty.as_deref().and_then(|s| s.as_bytes().get(1));
            Ok(match kind {
                Some(b'F') => format!("{:?}", f32::from_bits(v as u32)),
                Some(b'D') => format!("{:?}", f64::from_bits(v as u64)),
                Some(b'Z') => (v != 0).to_string(),
                Some(b'C') => char::from_u32(v as u32)
                    .context("invalid character")?
                    .to_string(),
                Some(b'L') if v == 0 => "null".into(),
                _ => v.to_string(),
            })
        };
        if let [set, rest @ ..] = args {
            if matches!(
                class,
                "Ljava/util/Set;"
                    | "Ljava/util/HashSet;"
                    | "Ljava/util/LinkedHashSet;"
                    | "Ljava/util/concurrent/ConcurrentHashMap$KeySetView;"
            ) || class == "Ljava/util/Collection;"
                && self.dex.derives(&self.get(set)?.class, "Ljava/util/Set;")
            {
                match (&*m.name, rest) {
                    ("<init>", []) => return Ok(N(0)),
                    ("<init>", [N(n)]) if *n >= 0 => return Ok(N(0)),
                    ("<init>", [N(n), N(f)]) if *n >= 0 && f32::from_bits(*f as u32) > 0.0 => {
                        return Ok(N(0))
                    }
                    ("<init>" | "addAll", [other @ R(_)]) => {
                        let mut changed = false;
                        for item in self.copy_items(other)? {
                            changed |= self.add_set(set, &item)?;
                        }
                        return Ok(N(changed as i64));
                    }
                    ("add", [v]) => return Ok(N(self.add_set(set, v)? as i64)),
                    ("contains", [v]) => return Ok(N(self.get(set)?.items.contains(v) as i64)),
                    ("remove", [v]) => {
                        let items = &mut self.edit(set)?.items;
                        let found = items.iter().position(|x| x == v);
                        if let Some(i) = found {
                            items.remove(i);
                        }
                        return Ok(N(found.is_some() as i64));
                    }
                    ("size", []) => return Ok(N(self.get(set)?.items.len() as i64)),
                    ("isEmpty", []) => return Ok(N(self.get(set)?.items.is_empty() as i64)),
                    ("clear", []) => {
                        self.edit(set)?.items.clear();
                        return Ok(N(0));
                    }
                    _ => {}
                }
            }
        }
        match (class, &*m.name, args) {
            (
                "Leu/kanade/tachiyomi/source/model/FilterList;"
                | "Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;",
                "getList",
                [r],
            ) => return Ok(self.get(r)?.fields.get("list").unwrap_or(r).clone()),
            (ty, "<init>", [r, bound @ .., owner, S(name), S(signature), N(flags)])
                if property_type(ty).is_some() && bound.len() <= 1 =>
            {
                let (arity, mutable) = property_type(ty).context("property type")?;
                ensure!(
                    name.len() <= 256 && signature.len() <= 1024,
                    "property name limit"
                );
                self.set(r, "owner", owner.clone())?;
                self.set(r, "name", S(name.clone()))?;
                self.set(r, "signature", S(signature.clone()))?;
                self.set(r, "static", N(flags & 1))?;
                self.set(r, "arity", N(arity))?;
                self.set(r, "mutable", N(mutable as i64))?;
                if let [receiver] = bound {
                    self.set(r, "bound", receiver.clone())?;
                }
            }
            (
                "Lkotlin/jvm/internal/Reflection;",
                "mutableProperty0" | "mutableProperty1" | "mutableProperty2" | "property0"
                | "property1" | "property2",
                [r],
            ) if self.get(r)?.fields.contains_key("arity") => return Ok(r.clone()),
            (ty, method, [r, rest @ ..])
                if (property_type(ty).is_some()
                    || ty.starts_with("Lkotlin/reflect/K")
                    || ty == "Lkotlin/jvm/internal/CallableReference;")
                    && matches!(
                        method,
                        "getName" | "getSignature" | "get" | "set" | "call" | "invoke"
                    )
                    && self.get(r)?.fields.contains_key("arity") =>
            {
                let fields = &self.get(r)?.fields;
                let field = |key: &str| fields.get(key).context("incomplete property");
                if method == "getName" {
                    return Ok(field("name")?.clone());
                }
                if method == "getSignature" {
                    return Ok(field("signature")?.clone());
                }
                let setter = method == "set";
                ensure!(!setter || field("mutable")? == &N(1), "read-only property");
                let mut args = fields.get("bound").cloned().into_iter().collect::<Vec<_>>();
                let inputs = if let ("call", [array]) = (method, rest) {
                    self.get(array)?.items.as_slice()
                } else {
                    rest
                };
                ensure!(
                    inputs.len() == field("arity")?.num()? as usize + setter as usize,
                    "property arity"
                );
                args.extend_from_slice(inputs);
                let owner = self
                    .get(field("owner")?)?
                    .fields
                    .get("name")
                    .context("property owner")?
                    .text()?;
                if field("static")? == &N(0) {
                    let receiver = args.first().context("missing property receiver")?;
                    ensure!(
                        self.dex.derives(&self.get(receiver)?.class, owner),
                        "property receiver mismatch"
                    );
                }
                let (getter, _) = field("signature")?
                    .text()?
                    .split_once('(')
                    .context("property signature")?;
                let suffix = getter
                    .strip_prefix("get")
                    .or_else(|| getter.strip_prefix("is"))
                    .context("property getter")?;
                ensure!(!suffix.is_empty(), "empty property");
                let name = if setter {
                    format!("set{suffix}")
                } else {
                    getter.to_owned()
                };
                let (unit, method) = self
                    .dex
                    .find(owner, &name)?
                    .context("missing APK property accessor")?;
                return self.execute(unit, method, &args, depth + 1);
            }
            ("Lkotlin/collections/SetsKt;", "emptySet", []) => {
                return self.alloc("Ljava/util/Set;")
            }
            (
                "Lkotlin/collections/ArraysKt;" | "Lkotlin/collections/CollectionsKt;",
                "toList" | "toMutableList",
                [r],
            ) => {
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = self.copy_items(r)?;
                return Ok(list);
            }
            (
                "Lkotlin/text/StringsKt;",
                "replace$default",
                [S(text), N(old), N(new), N(ignore), N(mask), _],
            ) if *ignore == 0 || mask & 4 != 0 => {
                let old = char::from_u32(*old as u32).context("invalid character")?;
                let new = char::from_u32(*new as u32)
                    .context("invalid character")?
                    .to_string();
                let count = text.matches(old).count();
                let size = text.len() - old.len_utf8() * count + new.len() * count;
                self.bytes = self.bytes.checked_sub(size).context("text limit")?;
                return Ok(S(text.replace(old, &new).into()));
            }
            ("Lkotlin/text/StringsKt;", "getLastIndex", [r]) => {
                let text = match r {
                    S(text) => text,
                    _ => self.get(r)?.buffer.as_str(),
                };
                return Ok(N(text.encode_utf16().count() as i64 - 1));
            }
            ("Lkotlin/collections/CollectionsKt;", "getLastIndex", [r]) => {
                return Ok(N(self.get(r)?.items.len() as i64 - 1))
            }
            ("Ljava/security/MessageDigest;", "getInstance", [S(name)])
                if ["MD5", "SHA-256", "SHA256"]
                    .iter()
                    .any(|a| name.eq_ignore_ascii_case(a)) =>
            {
                let digest = self.alloc(class)?;
                self.set(&digest, "algorithm", S(name.clone()))?;
                return Ok(digest);
            }
            ("Ljava/nio/charset/Charset;", "forName", [S(name)]) => {
                let charset = self.alloc(class)?;
                self.set(&charset, "name", S(charset_name(name)?.into()))?;
                return Ok(charset);
            }
            ("Ljava/nio/charset/Charset;", "name", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("name")
                    .cloned()
                    .context("charset name")
            }
            ("Lkotlin/text/StringsKt;", "encodeToByteArray", [S(text)]) => {
                self.bytes = self
                    .bytes
                    .checked_sub(text.len() * std::mem::size_of::<V>())
                    .context("byte array budget")?;
                let out = self.alloc("[B")?;
                self.edit(&out)?.items = text.bytes().map(|v| N(v as i8 as i64)).collect();
                return Ok(out);
            }
            ("Ljava/lang/String;", "getBytes", [S(text), charset]) => {
                let data = self.encode_text(text, charset)?;
                self.bytes = self
                    .bytes
                    .checked_sub(data.len() * std::mem::size_of::<V>())
                    .context("byte array budget")?;
                let bytes = self.alloc("[B")?;
                self.edit(&bytes)?.items = data.iter().map(|n| N(*n as i8 as i64)).collect();
                return Ok(bytes);
            }
            ("Ljava/security/MessageDigest;", "digest", [r, bytes])
                if self.get(r)?.fields.contains_key("algorithm") =>
            {
                use md5::{Digest, Md5};
                let data = self
                    .get(bytes)?
                    .items
                    .iter()
                    .map(|v| Ok(v.num()? as u8))
                    .collect::<Result<Vec<_>>>()?;
                let result = self.alloc("[B")?;
                self.bytes = self
                    .bytes
                    .checked_sub(data.len())
                    .context("digest budget")?;
                let name = self.get(r)?.fields["algorithm"].text()?;
                let digest = if name.eq_ignore_ascii_case("MD5") {
                    Md5::digest(&data).to_vec()
                } else {
                    sha2::Sha256::digest(&data).to_vec()
                };
                self.edit(&result)?.items = digest.iter().map(|v| N(*v as i8 as i64)).collect();
                return Ok(result);
            }
            ("Ljava/util/List;" | "Ljava/util/ArrayList;", "set", [r, N(index), item]) => {
                let slot = self
                    .edit(r)?
                    .items
                    .get_mut(usize::try_from(*index)?)
                    .context("bad list index")?;
                return Ok(std::mem::replace(slot, item.clone()));
            }
            (
                "Lkotlinx/coroutines/SupervisorKt;",
                "SupervisorJob$default",
                [parent, N(mask), _],
            ) => {
                let job = self.alloc("Lkotlinx/coroutines/Job;")?;
                self.set(&job, "supervisor", N(1))?;
                if mask & 1 == 0 {
                    self.set(&job, "parent", parent.clone())?;
                }
                return Ok(job);
            }
            (
                "Lkotlinx/coroutines/CompletableJob;" | "Lkotlinx/coroutines/Job;",
                "plus",
                [job, ctx],
            ) => {
                let combined = self.alloc("Lkotlin/coroutines/CoroutineContext;")?;
                self.set(&combined, "job", job.clone())?;
                self.set(&combined, "context", ctx.clone())?;
                return Ok(combined);
            }
            ("Lkotlinx/coroutines/CoroutineScopeKt;", "CoroutineScope", [ctx]) => {
                let scope = self.alloc("Lkotlinx/coroutines/CoroutineScope;")?;
                self.set(&scope, "context", ctx.clone())?;
                return Ok(scope);
            }
            ("Lkotlinx/coroutines/CoroutineScope;", "getCoroutineContext", [scope]) => {
                return self
                    .get(scope)?
                    .fields
                    .get("context")
                    .cloned()
                    .context("scope context")
            }
            ("Ljava/util/concurrent/locks/ReentrantLock;", "newCondition", [r]) => {
                let condition = self.alloc("Ljava/util/concurrent/locks/Condition;")?;
                self.set(&condition, "lock", r.clone())?;
                return Ok(condition);
            }
            ("Ljava/util/concurrent/locks/Condition;", "awaitNanos", [_, N(nanos), _]) => {
                self.pause((*nanos).max(0))?;
                return Ok(N(0));
            }
            ("Ljava/lang/Thread;", "sleep", [N(millis), _]) => {
                self.pause(millis.checked_mul(1_000_000).context("wait limit")?)?;
                return Ok(N(0));
            }
            ("Lkotlin/text/StringsKt;", "first", [S(s)]) => {
                return Ok(N(s.encode_utf16().next().context("empty string")? as i64))
            }
            ("Lkotlin/text/StringsKt;", "firstOrNull" | "lastOrNull", [S(s)]) => {
                let mut units = s.encode_utf16();
                let unit = if &*m.name == "lastOrNull" {
                    units.last()
                } else {
                    units.next()
                };
                let Some(c) = unit else {
                    return Ok(N(0));
                };
                let result = self.alloc("Ljava/lang/Character;")?;
                self.set(&result, "value", N(c.into()))?;
                return Ok(result);
            }
            ("Ljava/lang/reflect/Array;", "getLength", [array])
                if self.get(array)?.class.starts_with('[') =>
            {
                return Ok(N(self.get(array)?.items.len() as i64))
            }
            ("Ljava/util/Arrays;", "binarySearch", [array, N(ch)])
                if &*self.get(array)?.class == "[C" =>
            {
                let result = self
                    .get(array)?
                    .items
                    .binary_search_by_key(ch, |v| v.num().unwrap_or_default());
                return Ok(N(match result {
                    Ok(i) => i as i64,
                    Err(i) => -1 - i as i64,
                }));
            }
            ("Ljava/lang/Character;", "isValidCodePoint", [N(cp)]) => {
                return Ok(N((0..=0x10ffff).contains(cp) as i64))
            }
            ("Ljava/lang/String;", "toCharArray", [S(text)]) => {
                let n = text.encode_utf16().count();
                self.bytes = self
                    .bytes
                    .checked_sub(n * std::mem::size_of::<V>())
                    .context("array budget")?;
                let chars = self.alloc("[C")?;
                self.edit(&chars)?.items = text.encode_utf16().map(|c| N(c.into())).collect();
                return Ok(chars);
            }
            ("Ljava/lang/Character;", "isLowerCase" | "toLowerCase", [N(c)]) => {
                let Some(ch) = char::from_u32(*c as u32) else {
                    return Ok(N(if &*m.name == "isLowerCase" { 0 } else { *c }));
                };
                return Ok(N(if &*m.name == "isLowerCase" {
                    ch.is_lowercase() as i64
                } else {
                    ch.to_lowercase().next().unwrap_or(ch) as i64
                }));
            }
            ("Lkotlin/text/CharsKt;", "uppercase", [N(c), locale]) => {
                let ch = char::from_u32(*c as u32).context("invalid character")?;
                let lang = self
                    .get(locale)?
                    .fields
                    .get("name")
                    .and_then(|v| v.text().ok())
                    .unwrap_or("");
                if ch == 'i' && matches!(lang, "tr" | "az") {
                    return Ok(S("İ".into()));
                }
                return Ok(S(ch.to_uppercase().to_string().into()));
            }
            ("Lkotlin/text/CharsKt;", "isWhitespace", [N(c)]) => {
                // Half of a surrogate pair is no character of its own.
                return Ok(N(
                    char::from_u32(*c as u32).is_some_and(char::is_whitespace) as i64,
                ));
            }
            ("Lkotlin/text/CharsKt;", "titlecase", [N(c), _]) => {
                let ch = char::from_u32(*c as u32).context("invalid char")?;
                return Ok(S(ch.to_uppercase().to_string().into()));
            }
            ("Ljava/lang/System;", "getProperty", [S(k)]) if &**k == "http.agent" => {
                return Ok(S(
                    concat!("Mihon-APK-Runtime/", env!("CARGO_PKG_VERSION")).into()
                ))
            }
            ("Ljava/lang/Character;", "charValue", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("value")
                    .cloned()
                    .context("missing character")
            }
            ("Ljava/lang/Character;", "isDigit", [N(c)]) => {
                static DECIMAL: std::sync::LazyLock<regex::Regex> =
                    std::sync::LazyLock::new(|| regex::Regex::new(r"^\p{Nd}$").unwrap());
                return Ok(N(char::from_u32(*c as u32)
                    .is_some_and(|c| DECIMAL.is_match(c.encode_utf8(&mut [0; 4])))
                    as i64));
            }
            ("Ljava/lang/Character;", "isLetter" | "isLetterOrDigit", [N(c)]) => {
                static LETTER: std::sync::LazyLock<regex::Regex> =
                    std::sync::LazyLock::new(|| regex::Regex::new(r"^\p{L}$").unwrap());
                let digit = &*m.name == "isLetterOrDigit"
                    && self.host(
                        &Member {
                            key: Default::default(),
                            class: m.class.clone(),
                            name: "isDigit".into(),
                            code: None,
                            shorty: None,
                        },
                        args,
                        depth,
                    )? == N(1);
                let letter = char::from_u32(*c as u32)
                    .is_some_and(|c| LETTER.is_match(c.encode_utf8(&mut [0; 4])));
                return Ok(N((digit || letter) as i64));
            }
            ("Lkotlin/text/MatchResult;", "getGroupValues" | "getGroups", [r]) => {
                return Ok(r.clone())
            }
            ("Lkotlin/text/MatchGroupCollection;", "get", [r, N(i)]) => {
                let result = self.get(r)?;
                let i = usize::try_from(*i)?;
                let text = result.items.get(i).context("group index")?.clone();
                let absent = result.fields.get("absent").map_or(Ok(0), V::num)?;
                if absent >> i & 1 == 1 {
                    return Ok(N(0));
                }
                let group = self.alloc("Lkotlin/text/MatchGroup;")?;
                self.set(&group, "value", text)?;
                return Ok(group);
            }
            ("Lkotlin/text/MatchGroup;", "getValue", [r]) => {
                return self.get(r)?.fields.get("value").cloned().context("group")
            }
            (
                "Lkotlin/text/StringsKt;",
                "replace$default",
                [S(text), S(old), S(new), N(0), _, _],
            ) => {
                let count = text.matches(&**old).count();
                let len = text.len() - old.len() * count
                    + new.len().checked_mul(count).context("text limit")?;
                self.bytes = self.bytes.checked_sub(len).context("text limit")?;
                return Ok(S(text.replace(&**old, new).into()));
            }
            ("Ljava/util/Objects;", "requireNonNull", [value, ..]) => {
                ensure!(*value != N(0), "NullPointerException");
                return Ok(value.clone());
            }
            ("Lkotlin/text/StringsKt;", "toLongOrNull", [S(s)]) => {
                let Ok(n) = s.parse::<i64>() else {
                    return Ok(N(0));
                };
                let value = self.alloc("Ljava/lang/Long;")?;
                self.set(&value, "value", N(n))?;
                return Ok(value);
            }
            ("Lkotlin/text/StringsKt;", "toIntOrNull", [S(s)]) => {
                let Ok(value) = s.parse::<i32>() else {
                    return Ok(N(0));
                };
                let n = self.alloc("Ljava/lang/Integer;")?;
                self.set(&n, "value", N(value.into()))?;
                return Ok(n);
            }
            ("Lkotlin/coroutines/jvm/internal/Boxing;", "boxChar", [N(ch)]) => {
                let boxed = self.alloc("Ljava/lang/Character;")?;
                self.set(&boxed, "value", N(*ch as u16 as i64))?;
                return Ok(boxed);
            }
            (
                "Lkotlin/text/StringsKt;",
                "indexOf$default" | "lastIndexOf$default",
                [S(text), needle, N(start), N(ignore), N(mask), _],
            ) => {
                let hay = text.encode_utf16().collect::<Vec<_>>();
                let query = match needle {
                    S(s) => s.encode_utf16().collect::<Vec<_>>(),
                    N(c) => vec![*c as u16],
                    _ => bail!("bad indexOf needle"),
                };
                let back = m.name.starts_with("last");
                let start = if mask & 2 != 0 {
                    if back {
                        hay.len() as i64 - 1
                    } else {
                        0
                    }
                } else {
                    *start
                };
                if back && start < 0 {
                    return Ok(N(-1));
                }
                let at = (start.max(0) as usize).min(hay.len());
                if query.is_empty() {
                    return Ok(N(at as i64));
                }
                let fold = *ignore != 0 && mask & 4 == 0;
                let equal = |a: u16, b: u16| -> bool {
                    a == b
                        || fold
                            && char::from_u32(a as u32)
                                .zip(char::from_u32(b as u32))
                                .is_some_and(|(a, b)| {
                                    a.to_uppercase().eq(b.to_uppercase())
                                        || a.to_lowercase().eq(b.to_lowercase())
                                })
                };
                for step in 0..=hay.len() {
                    let i = if back {
                        let Some(i) = at.checked_sub(step) else { break };
                        i
                    } else {
                        at + step
                    };
                    let Some(part) = hay.get(i..i + query.len()) else {
                        if back {
                            continue;
                        } else {
                            break;
                        }
                    };
                    self.steps = self
                        .steps
                        .checked_sub(query.len())
                        .context("indexOf budget")?;
                    if part.iter().zip(query.iter()).all(|(a, b)| equal(*a, *b)) {
                        return Ok(N(i as i64));
                    }
                }
                return Ok(N(-1));
            }
            ("Lkotlin/text/StringsKt;", "lines" | "lineSequence", [S(text)]) => {
                self.bytes = self.bytes.checked_sub(text.len()).context("lines budget")?;
                let list = self.alloc("Ljava/util/ArrayList;")?;
                let text = text.replace("\r\n", "\n");
                let mut lines = vec![];
                for v in text.split(['\n', '\r']) {
                    ensure!(lines.len() < self.room(4096), "line limit");
                    lines.push(S(v.into()));
                }
                self.edit(&list)?.items = lines;
                return Ok(list);
            }
            ("Lkotlin/text/StringsKt;", "contains$default", [S(text), N(ch), N(ignore), _, _]) => {
                let c = *ch as u16;
                if *ignore == 0 {
                    return Ok(N(text.encode_utf16().any(|n| n == c) as i64));
                }
                let needle = char::from_u32(c.into()).context("invalid character")?;
                return Ok(N(text
                    .chars()
                    .any(|item| item.to_lowercase().eq(needle.to_lowercase()))
                    as i64));
            }
            ("Ljava/util/UUID;", "randomUUID", []) => {
                let mut bytes = [0u8; 16];
                getrandom::fill(&mut bytes).map_err(|_| anyhow::anyhow!("random unavailable"))?;
                bytes[6] = (bytes[6] & 15) | 64;
                bytes[8] = (bytes[8] & 63) | 128;
                let hex = format!("{:032x}", u128::from_be_bytes(bytes));
                let out = self.alloc(class)?;
                self.set(
                    &out,
                    "value",
                    S(format!(
                        "{}-{}-{}-{}-{}",
                        &hex[..8],
                        &hex[8..12],
                        &hex[12..16],
                        &hex[16..20],
                        &hex[20..]
                    )
                    .into()),
                )?;
                return Ok(out);
            }
            ("Ljava/util/UUID;", "toString", [r]) => {
                return self.get(r)?.fields.get("value").cloned().context("UUID")
            }
            ("Lkotlin/text/StringsKt;", "contains$default", [S(text), S(sub), N(ignore), _, _]) => {
                return Ok(N(if *ignore == 0 {
                    text.contains(&**sub)
                } else {
                    text.to_lowercase().contains(&sub.to_lowercase())
                } as i64))
            }
            ("Lokhttp3/HttpUrl;", "port", [r]) => {
                let url = url::Url::parse(self.get(r)?.fields.get("url").context("url")?.text()?)?;
                return Ok(N(url.port_or_known_default().context("port")?.into()));
            }
            ("Lokhttp3/HttpUrl$Companion;", "defaultPort", [_, S(s)]) => {
                return Ok(N(match &**s {
                    "https" => 443,
                    "http" => 80,
                    _ => -1,
                }))
            }
            (class, "setState", [r, value])
                if class.starts_with("Leu/kanade/tachiyomi/animesource/model/AnimeFilter")
                    || class.starts_with("Leu/kanade/tachiyomi/source/model/Filter") =>
            {
                let state = self
                    .get(value)
                    .ok()
                    .and_then(|v| v.fields.get("value"))
                    .unwrap_or(value)
                    .clone();
                self.set(r, "state", state)?;
            }
            (class, name @ ("getName" | "getState"), [r])
                if class.starts_with("Leu/kanade/tachiyomi/animesource/model/AnimeFilter")
                    || class.starts_with("Leu/kanade/tachiyomi/source/model/Filter") =>
            {
                let props = self.get(r)?.fields.clone();
                if name == "getName" {
                    return props.get("name").cloned().context("missing filter name");
                }
                let state = props
                    .get("state")
                    .or_else(|| props.get("value"))
                    .context("filter state")?;
                if *state == N(0) && class.ends_with("Filter$Sort;") {
                    return Ok(N(0));
                }
                if let N(n) = state {
                    let obj = self.alloc(
                        if matches!(props.get("kind"),Some(S(k))if &**k=="CheckBox;") {
                            "Ljava/lang/Boolean;"
                        } else {
                            "Ljava/lang/Integer;"
                        },
                    )?;
                    self.set(&obj, "value", N(*n))?;
                    return Ok(obj);
                }
                return Ok(state.clone());
            }

            (class, key @ ("isIncluded" | "isExcluded" | "isIgnored"), [r])
                if class.ends_with("Filter$TriState;") =>
            {
                let n = self
                    .get(r)?
                    .fields
                    .get("value")
                    .context("tri-state")?
                    .num()?;
                return Ok(N((n
                    == match key {
                        "isIncluded" => 1,
                        "isExcluded" => 2,
                        _ => 0,
                    }) as i64));
            }
            (class, "getValues", [r])
                if class.ends_with("Filter$Select;") || class.ends_with("Filter$Sort;") =>
            {
                return self
                    .get(r)?
                    .fields
                    .get("value")
                    .cloned()
                    .context("filter options");
            }
            ("Lkotlin/collections/CollectionsKt;", op @ ("removeAll" | "retainAll"), [r, pred]) => {
                let items = self.copy_items(r)?;
                let n = items.len();
                let mut keep = vec![];
                for v in items {
                    let (unit, cb) = self
                        .dex
                        .find(&self.get(pred)?.class, "invoke")?
                        .context("missing predicate")?;
                    let matched = self.execute(unit, cb, &[pred.clone(), v.clone()], depth + 1)?;
                    let flag = self
                        .get(&matched)?
                        .fields
                        .get("value")
                        .context("predicate boolean")?
                        .num()?;
                    if (flag != 0) == (op == "retainAll") {
                        keep.push(v);
                    }
                }
                let changed = keep.len() != n;
                self.edit(r)?.items = keep;
                return Ok(N(changed as i64));
            }
            ("Lkotlin/collections/SetsKt;", "setOf", [array]) => {
                let out = self.alloc("Ljava/util/Set;")?;
                for v in if matches!(array, R(_)) && self.get(array)?.class.starts_with('[') {
                    self.copy_items(array)?
                } else {
                    vec![array.clone()]
                } {
                    if !self.get(&out)?.items.contains(&v) {
                        self.edit(&out)?.items.push(v)
                    }
                }
                return Ok(out);
            }
            ("Lokhttp3/HttpUrl;", "host" | "scheme" | "encodedPath", [r]) => {
                let url = url::Url::parse(self.get(r)?.fields.get("url").context("url")?.text()?)?;
                let value = match &*m.name {
                    "host" => url.host_str().context("host")?,
                    "scheme" => url.scheme(),
                    _ => url.path(),
                };
                return Ok(S(value.into()));
            }
            ("Ljava/util/concurrent/locks/ReentrantLock;", "<init>", [r] | [r, N(_)]) => {
                self.set(r, "count", N(0))?
            }
            (
                "Ljava/util/concurrent/locks/ReentrantLock;" | "Ljava/util/concurrent/locks/Lock;",
                "lock" | "unlock",
                [r],
            ) => {
                let count = self.get(r)?.fields.get("count").context("lock")?.num()?;
                let count = if &*m.name == "lock" {
                    count + 1
                } else {
                    count - 1
                };
                ensure!(count >= 0, "unbalanced unlock");
                self.set(r, "count", N(count))?
            }

            ("Lkotlin/TuplesKt;", "to", [a, b]) => {
                let r = self.alloc("Lkotlin/Pair;")?;
                self.set(&r, "getFirst", a.clone())?;
                self.set(&r, "getSecond", b.clone())?;
                return Ok(r);
            }
            ("Lkotlin/Pair;", "<init>", [r, a, b]) => {
                self.set(r, "getFirst", a.clone())?;
                self.set(r, "getSecond", b.clone())?
            }
            ("Lkotlin/Pair;", "getFirst" | "getSecond" | "component1" | "component2", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get(if matches!(&*m.name, "component1" | "getFirst") {
                        "getFirst"
                    } else {
                        "getSecond"
                    })
                    .cloned()
                    .context("uninitialized pair")
            }
            ("Ljava/lang/String;", "valueOf", [array])
                if self.get(array).is_ok_and(|a| &*a.class == "[C") =>
            {
                let units = self
                    .get(array)?
                    .items
                    .iter()
                    .map(|n| n.num().map(|x| x as u16))
                    .collect::<Result<Vec<_>>>()?;
                let text = String::from_utf16_lossy(&units);
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                return Ok(S(text.into()));
            }
            ("Ljava/lang/String;", "valueOf", [N(n)] | [N(n), _]) => {
                return Ok(S(format_scalar(*n)?.into()))
            }
            ("Leu/kanade/tachiyomi/AppInfo;", "getVersionName", [_]) => {
                return Ok(S(env!("CARGO_PKG_VERSION").into()))
            }
            ("Ljava/lang/String;", "format", [_, S(fmt), values] | [S(fmt), values])
                if !fmt.starts_with("%.") =>
            {
                let args = &self.get(values)?.items;
                let mut output = String::new();
                let mut parts = fmt.split('%');
                output.push_str(parts.next().unwrap_or_default());
                for (i, part) in parts.enumerate() {
                    let (i, part) = if let Some((k, p)) = part.split_once('$') {
                        (
                            k.parse::<usize>()?.checked_sub(1).context("format index")?,
                            p,
                        )
                    } else {
                        (i, part)
                    };
                    let arg = args.get(i).context("missing argument")?;
                    if let Some(suffix) = part.strip_prefix('s') {
                        output.push_str(arg.text()?);
                        output.push_str(suffix)
                    } else {
                        let at = part
                            .find(['d', 'x', 'X'])
                            .context("unsupported string format")?;
                        let (width, kind, suffix) = (&part[..at], &part[at..=at], &part[at + 1..]);
                        let padding = width.starts_with('0');
                        let width: usize = if width.is_empty() { 0 } else { width.parse()? };
                        ensure!(width <= 128, "format width");
                        let boxed = self.get(arg)?;
                        let n = boxed.fields.get("value").context("format integer")?.num()?;
                        output.push_str(&if kind != "d" {
                            let bits = match &*boxed.class {
                                "Ljava/lang/Byte;" => n as u8 as u64,
                                "Ljava/lang/Long;" => n as u64,
                                _ => n as u32 as u64,
                            };
                            let hex = match (kind, padding) {
                                ("x", true) => format!("{bits:0width$x}"),
                                ("x", false) => format!("{bits:width$x}"),
                                (_, true) => format!("{bits:0width$X}"),
                                (_, false) => format!("{bits:width$X}"),
                            };
                            hex
                        } else if padding {
                            format!("{n:0width$}")
                        } else {
                            format!("{n:width$}")
                        });
                        output.push_str(suffix)
                    }
                    ensure!(output.len() <= 16384, "formatted text limit");
                }
                self.bytes = self.bytes.checked_sub(output.len()).context("text limit")?;
                return Ok(S(output.into()));
            }
            ("Ljava/lang/String;", "format", [_, S(fmt), values] | [S(fmt), values])
                if args.len() == 2
                    || matches!(self.get(&args[0])?.fields.get("name"),Some(S(name)) if matches!(&**name,"US"|"ROOT"|"en"|"ENGLISH")) =>
            {
                let [arg] = self.get(values)?.items.as_slice() else {
                    bail!("expected one formatted number")
                };
                let (precision, suffix) = fmt
                    .strip_prefix("%.")
                    .and_then(|f| f.split_once('f'))
                    .context("number format")?;
                ensure!(!suffix.contains('%'), "extra conversion");
                let precision = precision
                    .parse::<usize>()
                    .ok()
                    .filter(|&n| n <= 9)
                    .context("unsupported number format")?;
                let number = self.get(arg)?;
                let bits = number
                    .fields
                    .get("value")
                    .context("missing number")?
                    .num()?;
                let x = match &*number.class {
                    "Ljava/lang/Float;" => f64::from(f32::from_bits(bits as u32)),
                    "Ljava/lang/Double;" => f64::from_bits(bits as u64),
                    _ => bail!("expected floating point"),
                };
                let mut value =
                    crate::decimal::plain(&x.to_string(), Some(precision as i64), false)?;
                value.push_str(suffix);
                self.bytes = self.bytes.checked_sub(value.len()).context("text limit")?;
                return Ok(S(value.into()));
            }
            ("Lkotlin/Pair;" | "Ljava/lang/String;", "hashCode", [r]) => {
                return Ok(N(self.value_hash(r, depth)? as i64))
            }
            ("Lkotlin/text/StringsKt;", "equals", [a, b, N(ignore)]) => {
                let same = if *a == N(0) || *b == N(0) || *ignore == 0 {
                    a == b
                } else {
                    let (a, b) = (a.text()?, b.text()?);
                    self.steps = self
                        .steps
                        .checked_sub(1 + a.len().min(b.len()) / 32)
                        .context("comparison limit")?;
                    // JVM equalsIgnoreCase applies single-character mappings, not full case folding.
                    let fold = |c: char| {
                        let mut upper = c.to_uppercase();
                        let first = upper.next().unwrap_or(c);
                        let upper = if upper.next().is_none() { first } else { c };
                        upper.to_lowercase().next().unwrap_or(upper)
                    };
                    a.chars().map(fold).eq(b.chars().map(fold))
                };
                return Ok(N(same as i64));
            }
            ("Ljava/lang/String;", "equals", [s, other]) => return Ok(N((s == other) as i64)),
            ("Lkotlin/collections/CollectionsKt;", "createListBuilder", [] | [N(0..)]) => {
                return self.alloc("Ljava/util/ArrayList;")
            }
            ("Lkotlin/collections/CollectionsKt;", "build", [r]) => return Ok(r.clone()),
            (
                "Ljava/util/List;"
                | "Ljava/util/ArrayList;"
                | "Lkotlin/collections/ArrayDeque;"
                | "Ljava/util/Collection;"
                | "Lkotlin/collections/CollectionsKt;",
                "addAll",
                [r, other],
            ) => {
                let values = self.copy_items(other)?;
                if values.is_empty() {
                    return Ok(N(0));
                }
                ensure!(
                    self.get(r)?.items.len() + values.len() <= self.room(4096),
                    "list limit"
                );
                self.bytes = self
                    .bytes
                    .checked_sub(std::mem::size_of::<V>() * values.len())
                    .context("list budget")?;
                self.edit(r)?.items.extend(values);
                return Ok(N(1));
            }
            (
                "Lokhttp3/CacheControl$Builder;"
                | "Ljava/util/ArrayDeque;"
                | "Lkotlin/collections/ArrayDeque;",
                "<init>",
                [_] | [_, N(_)],
            ) => (),
            ("Lokhttp3/CacheControl$Builder;", name, [r, value, unit])
                if matches!(name.split('-').next(), Some("maxAge" | "maxStale")) =>
            {
                let field = name.split("-").next().unwrap();
                let seconds = self.cache_seconds(name, value.num()?, unit)?;
                self.set(r, field, value.clone())?;
                self.set(r, &format!("{field}Seconds"), N(seconds))?;
                return Ok(r.clone());
            }
            ("Lokhttp3/CacheControl$Builder;", "noStore" | "noCache", [r]) => {
                self.set(r, &m.name, N(1))?;
                return Ok(r.clone());
            }
            ("Lokhttp3/CacheControl;", "noStore" | "noCache", [r]) => {
                return Ok(N(self.get(r)?.fields.contains_key(&m.name) as i64))
            }
            ("Lokhttp3/CacheControl$Builder;", "build", [r]) => {
                let out = self.alloc("Lokhttp3/CacheControl;")?;
                self.edit(&out)?.fields = self.get(r)?.fields.clone();
                return Ok(out);
            }

            (
                "Ljava/util/List;"
                | "Ljava/util/ArrayList;"
                | "Ljava/util/Collection;"
                | "Ljava/util/Set;"
                | "Lkotlin/collections/CollectionsKt;",
                "contains",
                [list, v],
            ) => return Ok(N(self.get(list)?.items.contains(v) as i64)),
            ("Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;", "<init>", [r, array]) => {
                self.edit(r)?.items = self.copy_items(array)?
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/AnimeFilter$Sort$Selection;"
                | "Leu/kanade/tachiyomi/source/model/Filter$Sort$Selection;",
                "<init>",
                [r, index, ascending],
            ) => {
                self.set(r, "index", index.clone())?;
                self.set(r, "ascending", ascending.clone())?
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/AnimeFilter$Text;"
                | "Leu/kanade/tachiyomi/source/model/Filter$Text;",
                "<init>",
                [r, name, N(0), N(mask), N(0)],
            ) if mask & 2 != 0 => {
                self.set(r, "name", name.clone())?;
                self.set(r, "value", S("".into()))?;
                self.set(r, "kind", S("Text;".into()))?;
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/AnimeFilter$Separator;"
                | "Leu/kanade/tachiyomi/source/model/Filter$Separator;",
                "<init>",
                [r, N(0), N(1), N(0)],
            ) => {
                self.set(r, "kind", S("Separator;".into()))?;
                self.set(r, "name", S("".into()))?;
                self.set(r, "value", N(0))?;
            }
            (class, "<init>", [r, name, value, tail @ ..])
                if class.starts_with("Leu/kanade/tachiyomi/animesource/model/AnimeFilter$")
                    || class.starts_with("Leu/kanade/tachiyomi/source/model/Filter$") =>
            {
                let kind = class.rsplit('$').next().context("bad filter")?;
                self.set(r, "kind", S(kind.into()))?;
                self.set(r, "name", name.clone())?;
                self.set(r, "value", value.clone())?;
                if matches!(kind, "Sort;" | "Select;") {
                    let state = tail.first().context("missing filter selection")?;
                    self.set(r, "state", state.clone())?
                }
            }

            (
                "Landroidx/preference/ListPreference;"
                | "Landroidx/preference/MultiSelectListPreference;",
                "getEntryValues",
                [r],
            ) => {
                return Ok(self
                    .get(r)?
                    .fields
                    .get("setEntryValues")
                    .cloned()
                    .unwrap_or(N(0)))
            }
            ("Landroid/os/Looper;", "getMainLooper", []) => {
                if let Some(queue) = self.cache.get("android.os.Looper") {
                    return Ok(queue.clone());
                }
                let queue = self.alloc(class)?;
                self.pin();
                self.cache.insert("android.os.Looper".into(), queue.clone());
                return Ok(queue);
            }
            ("Landroid/os/Handler;", "<init>", [r, queue]) => {
                ensure!(
                    self.cache.get("android.os.Looper") == Some(queue),
                    "unknown message loop"
                );
                self.set(r, "queue", queue.clone())?;
            }
            ("Landroid/os/Handler;", "post", [r, action]) => {
                let queue = self
                    .get(r)?
                    .fields
                    .get("queue")
                    .context("missing message loop")?
                    .clone();
                ensure!(self.get(&queue)?.items.len() < 64, "message limit");
                self.edit(&queue)?.items.push(action.clone());
                return Ok(N(1));
            }
            ("Ljava/lang/String;", "getChars", [S(text), N(start), N(end), array, N(offset)]) => {
                let (start, end, offset) = (
                    usize::try_from(*start)?,
                    usize::try_from(*end)?,
                    usize::try_from(*offset)?,
                );
                let count = end.checked_sub(start).context("source range")?;
                ensure!(
                    &*self.get(array)?.class == "[C" && end <= text.len(),
                    "character range"
                );
                self.steps = self
                    .steps
                    .checked_sub(1 + text.len() / 32)
                    .context("character budget")?;
                ensure!(end <= text.encode_utf16().count(), "source range");
                let dest = self
                    .edit(array)?
                    .items
                    .get_mut(offset..offset.checked_add(count).context("destination range")?)
                    .context("destination range")?;
                for (slot, unit) in dest.iter_mut().zip(text.encode_utf16().skip(start)) {
                    *slot = N(unit.into());
                }
            }
            ("Ljava/lang/System;", "arraycopy", [from, N(start), to, N(offset), N(count)]) => {
                let (start, offset, count) = (
                    usize::try_from(*start)?,
                    usize::try_from(*offset)?,
                    usize::try_from(*count)?,
                );
                let src = self.get(from)?;
                ensure!(
                    src.class.starts_with('[') && src.class == self.get(to)?.class,
                    "array type mismatch"
                );
                let range = src
                    .items
                    .get(start..)
                    .and_then(|s| s.get(..count))
                    .context("source range")?;
                ensure!(
                    range.len() <= self.bytes / std::mem::size_of::<V>(),
                    "array budget"
                );
                let data = range.to_vec();
                self.bytes -= data.len() * std::mem::size_of::<V>();
                self.edit(to)?
                    .items
                    .get_mut(offset..)
                    .and_then(|s| s.get_mut(..count))
                    .context("destination range")?
                    .clone_from_slice(&data);
            }
            ("Lkotlin/text/MatchResult;", "getDestructured", [r]) => {
                let value = self.alloc("Lkotlin/text/MatchResult$Destructured;")?;
                self.set(&value, "match", r.clone())?;
                return Ok(value);
            }
            ("Lkotlin/text/MatchResult$Destructured;", "getMatch", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("match")
                    .cloned()
                    .context("missing match");
            }
            ("Landroid/widget/Toast;", "makeText", [_, S(text), N(_)]) => {
                ensure!(text.len() <= 4096, "message limit");
                let message = self.alloc(class)?;
                self.set(&message, "text", S(text.clone()))?;
                return Ok(message);
            }
            ("Landroid/widget/Toast;", "show", [message]) => {
                let text = self
                    .get(message)?
                    .fields
                    .get("text")
                    .context("message")?
                    .clone();
                self.pin();
                self.cache.insert("android.widget.Toast".to_string(), text);
            }
            (ty, "getContext", [_]) if self.dex.derives(ty, "Landroidx/preference/Preference;") => {
                return self.alloc("Landroid/content/Context;")
            }
            ("Landroidx/preference/PreferenceScreen;", "addPreference", [screen, setting]) => {
                ensure!(self.get(screen)?.items.len() < 64, "preference limit");
                self.edit(screen)?.items.push(setting.clone());
                return Ok(N(1));
            }
            (
                "Landroidx/preference/ListPreference;"
                | "Landroidx/preference/CheckBoxPreference;"
                | "Landroidx/preference/MultiSelectListPreference;"
                | "Landroidx/preference/EditTextPreference;"
                | "Landroidx/preference/SwitchPreferenceCompat;",
                key,
                [r, v],
            ) => {
                ensure!(
                    matches!(
                        key,
                        "<init>"
                            | "setEnabled"
                            | "setTitle"
                            | "setKey"
                            | "setSummary"
                            | "setVisible"
                            | "setValue"
                            | "setSummaryOn"
                            | "setSummaryOff"
                            | "setDefaultValue"
                            | "setEntries"
                            | "setEntryValues"
                            | "setDialogMessage"
                            | "setDialogTitle"
                            | "setOnPreferenceChangeListener"
                            | "setOnBindEditTextListener"
                    ),
                    "unsupported preference property {key}"
                );
                self.set(r, key, v.clone())?
            }
            ("Ljava/util/ArrayList;" | "Ljava/util/Collection;", "toArray", [r, array]) => {
                let out = self.alloc(&self.get(array)?.class.clone())?;
                self.edit(&out)?.items = self.copy_items(r)?;
                return Ok(out);
            }
            ("Lokhttp3/CompressionInterceptor;", "<init>", [r, kinds]) => {
                self.set(r, "algorithms", kinds.clone())?
            }
            ("Lkotlin/time/DurationKt;", "toDuration", [N(t), _, unit] | [N(t), unit]) => {
                let scale = match self
                    .get(unit)?
                    .fields
                    .get("name")
                    .context("duration unit")?
                    .text()?
                {
                    "MILLISECONDS" => 1_000_000,
                    "SECONDS" => 1_000_000_000,
                    "MINUTES" => 60_000_000_000,
                    "HOURS" => 3_600_000_000_000,
                    "DAYS" => 86_400_000_000_000,
                    _ => bail!("unsupported duration unit"),
                };
                return Ok(N(t.checked_mul(2 * scale).context("duration overflow")?));
            }

            ("Lkotlin/text/StringsKt;", "contains", [S(s), S(part), N(ignore)]) => {
                let yes = if *ignore != 0 {
                    s.to_lowercase().contains(&part.to_lowercase())
                } else {
                    s.contains(&**part)
                };
                return Ok(N(yes as i64));
            }
            (
                MANGA | SANIME,
                "getThumbnail_url" | "getBanner" | "getArtist" | "getAuthor" | "getStatus"
                | "getContentRating" | "getDescription" | "getGenre" | "getGenres"
                | "getReadingMode" | "getInitialized" | "getFetch_type" | "getSeason_number"
                | "getBackground_url",
                [r],
            ) => {
                let key = m.name[3..4].to_lowercase() + &m.name[4..];
                return Ok(self
                    .get(r)?
                    .fields
                    .get(key.as_str())
                    .cloned()
                    .unwrap_or(N(0)));
            }
            (MANGA, "getTrackers", [_]) => return self.alloc("Ljava/util/Map;"),
            (MANGA, "getUpdate_strategy", [r]) => {
                if let Some(v) = self.get(r)?.fields.get("setUpdate_strategy") {
                    return Ok(v.clone());
                }
                let value = self.alloc("Leu/kanade/tachiyomi/source/model/UpdateStrategy;")?;
                self.set(&value, "name", S("ALWAYS_UPDATE".into()))?;
                self.set(&value, "ordinal", N(0))?;
                return Ok(value);
            }
            ("Ljava/lang/Boolean;", "booleanValue", [r]) => {
                let fields = &self.get(r)?.fields;
                return Ok(fields
                    .get("value")
                    .cloned()
                    .unwrap_or(N((fields.get("name") == Some(&S("TRUE".into()))) as i64)));
            }
            ("Lkotlin/collections/MapsKt;", "mapCapacity", [N(n)]) => {
                return Ok(N(if *n < 3 {
                    *n + 1
                } else {
                    (*n * 4 / 3 + 1).min(i32::MAX.into())
                }))
            }
            ("Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;", "<init>", [_] | [_, N(0..)]) => {}
            ("Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;", "<init>", [r, map @ R(_)]) => {
                self.edit(r)?.items = self.copy_items(map)?;
            }
            ("Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;", "<init>", [_, N(0..), N(f)])
                if f32::from_bits(*f as u32) > 0.0 => {}
            ("Ljava/util/LinkedHashMap;", "<init>", [r, N(0..), N(f), order @ N(_)])
                if f32::from_bits(*f as u32) > 0.0 =>
            {
                self.set(r, "accessOrder", order.clone())?
            }
            (
                "Ljava/util/Map;" | "Ljava/util/HashMap;" | "Ljava/util/LinkedHashMap;",
                "putAll",
                [map, other],
            ) => {
                if map != other {
                    let entries = self.copy_items(other)?;
                    ensure!(
                        entries.len() % 2 == 0 && entries.len() <= 8192,
                        "invalid map entries"
                    );
                    let put = Member {
                        key: Default::default(),
                        class: m.class.clone(),
                        name: "put".into(),
                        code: None,
                        shorty: None,
                    };
                    for pair in entries.as_chunks::<2>().0 {
                        self.steps = self
                            .steps
                            .checked_sub(self.get(map)?.items.len() / 2 + 1)
                            .context("map budget")?;
                        self.builtin(
                            &put,
                            &[map.clone(), pair[0].clone(), pair[1].clone()],
                            depth,
                        )?;
                    }
                }
            }
            (
                "Lkotlinx/serialization/json/JsonObject;" | "Ljava/util/Map;",
                "get" | "containsKey",
                [r, S(key)],
            )
            | ("Lkotlin/collections/MapsKt;", "getValue", [r, S(key)])
                if &*self.get(r)?.class == "Lkotlinx/serialization/json/JsonObject;" =>
            {
                let item = self.serial.get(&r.index()?).and_then(|v| v.get(&**key));
                if &*m.name == "containsKey" {
                    return Ok(N(item.is_some() as i64));
                }
                return match item {
                    Some(value) => self.json_element(value.clone()),
                    None if &*m.name == "getValue" => bail!("missing map key"),
                    None => Ok(N(0)),
                };
            }
            (
                "Ljava/util/Map;"
                | "Ljava/util/AbstractMap;"
                | "Ljava/util/LinkedHashMap;"
                | "Ljava/util/HashMap;",
                "containsKey",
                [map, key],
            ) => {
                return Ok(N(self
                    .get(map)?
                    .items
                    .as_chunks::<2>()
                    .0
                    .iter()
                    .any(|pair| pair[0] == *key) as i64));
            }
            (
                "Ljava/util/Map;" | "Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;",
                "get",
                [r, k],
            )
            | ("Lkotlin/collections/MapsKt;", "getValue", [r, k])
            | (
                "Ljava/util/Map;" | "Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;",
                "put",
                [r, k, _],
            ) => {
                let wrapper = self.get(r)?.fields.get("map").cloned();
                let obj = self.edit(wrapper.as_ref().unwrap_or(r))?;
                let items = &mut obj.items;
                if let Some(index) = items
                    .as_chunks::<2>()
                    .0
                    .iter()
                    .position(|pair| pair[0] == *k)
                {
                    let old = items[2 * index + 1].clone();
                    if let [_, _, value] = args {
                        items[2 * index + 1] = value.clone();
                    }
                    if obj.fields.get("accessOrder") == Some(&N(1)) {
                        items[index * 2..].rotate_left(2);
                    }
                    return Ok(old);
                }
                if &*m.name == "getValue" {
                    let block = self
                        .get(r)?
                        .fields
                        .get("default")
                        .cloned()
                        .context("missing map key")?;
                    let (unit, f) = self
                        .dex
                        .find(&self.get(&block)?.class, "invoke")?
                        .context("map default")?;
                    return self.execute(unit, f, &[block, k.clone()], depth + 1);
                }
                if let [_, _, value] = args {
                    ensure!(items.len() < 8192, "map limit");
                    items.extend_from_slice(&[k.clone(), value.clone()]);
                }
                return Ok(N(0));
            }
            (
                "Lkotlin/collections/ArraysKt;"
                | "Lkotlin/collections/CollectionsKt;"
                | "Lkotlin/collections/SetsKt;"
                | "Lkotlin/sequences/SequencesKt;",
                "toSet" | "mutableSetOf",
                [r],
            ) => {
                let set = self.alloc("Ljava/util/LinkedHashSet;")?;
                for v in self.copy_items(r)? {
                    self.add_set(&set, &v)?;
                }
                return Ok(set);
            }
            ("Lkotlin/collections/ArraysKt;", "zip", [a, b]) => {
                let list = self.alloc("Ljava/util/List;")?;
                for (x, y) in self.copy_items(a)?.into_iter().zip(self.copy_items(b)?) {
                    let pair = self.alloc("Lkotlin/Pair;")?;
                    self.set(&pair, "getFirst", x)?;
                    self.set(&pair, "getSecond", y)?;
                    self.edit(&list)?.items.push(pair);
                }
                return Ok(list);
            }
            (
                "Ljava/util/Map;"
                | "Ljava/util/LinkedHashMap;"
                | "Ljava/util/HashMap;"
                | "Ljava/util/concurrent/ConcurrentHashMap;",
                "keySet",
                [r],
            ) => {
                let list = self.alloc("Ljava/util/Set;")?;
                self.edit(&list)?.items = self.get(r)?.items.iter().step_by(2).cloned().collect();
                return Ok(list);
            }
            (
                "Ljava/util/Map;" | "Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;",
                "values",
                [r],
            ) => {
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = self
                    .get(r)?
                    .items
                    .iter()
                    .skip(1)
                    .step_by(2)
                    .cloned()
                    .collect();
                return Ok(list);
            }
            (
                "Lkotlin/text/StringsKt;",
                "replaceAfterLast$default",
                [S(text), S(delim), S(new), fallback, N(mask), _],
            ) => {
                if let Some((head, _)) = text.rsplit_once(&**delim) {
                    self.bytes = self
                        .bytes
                        .checked_sub(head.len() + delim.len() + new.len())
                        .context("text limit")?;
                    return Ok(S(format!("{head}{delim}{new}").into()));
                }
                return Ok(if mask & 4 != 0 {
                    S(text.clone())
                } else {
                    fallback.clone()
                });
            }
            (
                CHAPTER,
                "getChapter_number" | "getDate_upload" | "getScanlator" | "getThumbnail",
                [r],
            ) => {
                let key = &m.name[3..];
                let key = key[..1].to_lowercase() + &key[1..];
                return Ok(self.get(r)?.fields.get(key.as_str()).cloned().unwrap_or(N(
                    if &*m.name == "getChapter_number" {
                        (-1f32).to_bits() as i64
                    } else {
                        0
                    },
                )));
            }
            (CHAPTER | MANGA | SANIME | EPISODE, "getMemo", [r]) => {
                if let Some(value) = self.get(r)?.fields.get("setMemo") {
                    return Ok(value.clone());
                }
                return self.json_element(serde_json::json!({}));
            }
            (
                "Ljava/lang/Boolean;" | "Lkotlin/coroutines/jvm/internal/Boxing;",
                "valueOf" | "boxBoolean",
                [N(n)],
            ) => return self.boolean(*n != 0),

            ("Leu/kanade/tachiyomi/network/HttpException;", "<init>", [r, N(code)]) => {
                ensure!((100..=599).contains(code), "invalid HTTP status");
                self.set(r, "code", N(*code))?;
                *self.edit(r)?.buffer = format!("HTTP {code}");
            }
            ("Leu/kanade/tachiyomi/network/HttpException;", "getCode", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("code")
                    .cloned()
                    .context("missing HTTP code");
            }
            ("Ljava/lang/Throwable;", "setStackTrace", [r, trace]) => {
                ensure!(
                    self.get(trace)?.class.starts_with('['),
                    "stack trace array required"
                );
                self.set(r, "stackTrace", trace.clone())?;
            }
            ("Ljava/lang/Throwable;", "getStackTrace", [r]) => {
                if let Some(trace) = self.get(r)?.fields.get("stackTrace") {
                    return Ok(trace.clone());
                }
                return self.alloc("[Ljava/lang/StackTraceElement;");
            }
            ("Ljava/lang/UnsupportedOperationException;", "<init>", [r]) => {
                *self.edit(r)?.buffer = "unsupported operation".into()
            }
            (
                "Ljava/lang/StringBuilder;" | "Ljava/lang/IllegalStateException;",
                "<init>",
                [r, S(s)],
            ) => {
                self.bytes = self.bytes.checked_sub(s.len()).context("text limit")?;
                *self.edit(r)?.buffer = s.to_string();
            }
            (
                "Ljava/util/Collection;"
                | "Ljava/util/List;"
                | "Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;"
                | "Leu/kanade/tachiyomi/source/model/FilterList;"
                | "Ljava/util/ArrayDeque;"
                | "Lkotlin/collections/ArrayDeque;"
                | "Ljava/util/ArrayList;"
                | "Ljava/util/AbstractCollection;"
                | "Ljava/util/Set;",
                "isEmpty",
                [r],
            ) => return Ok(N(self.get(r)?.items.is_empty() as i64)),
            (
                "Ljava/util/AbstractCollection;"
                | "Ljava/util/Collection;"
                | "Ljava/util/List;"
                | "Lkotlinx/serialization/json/JsonArray;"
                | "Ljava/util/ArrayList;",
                "size",
                [r],
            ) => return Ok(N(self.get(r)?.items.len() as i64)),
            (
                "Ljava/util/List;"
                | "Ljava/util/ArrayList;"
                | "Lkotlinx/serialization/json/JsonArray;",
                "get",
                [r, N(n)],
            ) => {
                return self
                    .get(r)?
                    .items
                    .get(usize::try_from(*n)?)
                    .cloned()
                    .context("bad list index")
            }
            ("Ljava/util/List;" | "Ljava/util/ArrayList;", "remove", [r, v])
                if !matches!(v, N(_)) =>
            {
                let items = &mut self.edit(r)?.items;
                if let Some(i) = items.iter().position(|x| x == v) {
                    items.remove(i);
                    return Ok(N(1));
                }
                return Ok(N(0));
            }
            ("Ljava/util/List;" | "Ljava/util/ArrayList;", "remove", [r, N(n)]) => {
                let n = usize::try_from(*n)?;
                ensure!(n < self.get(r)?.items.len(), "bad list index");
                return Ok(self.edit(r)?.items.remove(n));
            }
            ("Ljava/lang/Class;", "getSimpleName", [r]) => {
                let name = self
                    .get(r)?
                    .fields
                    .get("name")
                    .context("bad class")?
                    .text()?;
                return Ok(S(name
                    .trim_end_matches(';')
                    .rsplit(['/', '$'])
                    .next()
                    .context("class name")?
                    .into()));
            }
            (CHAPTER, "getName", [r]) => {
                return Ok(self
                    .get(r)?
                    .fields
                    .get("name")
                    .cloned()
                    .unwrap_or_else(|| S("".into())))
            }
            (HTTP | ANIME | PARSED | PARSED_ANIME, "getNetwork", [_]) => {
                return self.alloc("Leu/kanade/tachiyomi/network/NetworkHelper;")
            }
            (
                "Leu/kanade/tachiyomi/network/NetworkHelper;",
                "getClient" | "getCloudflareClient",
                [_],
            ) => return self.alloc("Lokhttp3/OkHttpClient;"),
            ("Lokhttp3/OkHttpClient;", "newBuilder", [_]) => {
                let b = self.alloc("Lokhttp3/OkHttpClient$Builder;")?;
                for (k, names) in [
                    (
                        "interceptors",
                        &[
                            "UncaughtExceptionInterceptor",
                            "UserAgentInterceptor",
                            "CloudflareInterceptor",
                        ][..],
                    ),
                    ("networkInterceptors", &["CloudflareInterceptor"][..]),
                ] {
                    let list = self.alloc("Ljava/util/ArrayList;")?;
                    for name in names {
                        let i = self
                            .alloc(&format!("Leu/kanade/tachiyomi/network/interceptor/{name};"))?;
                        self.edit(&list)?.items.push(i)
                    }
                    self.set(&b, k, list)?
                }
                return Ok(b);
            }
            ("Lokhttp3/OkHttpClient$Builder;", "interceptors" | "networkInterceptors", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get(&m.name)
                    .cloned()
                    .context("missing client settings")
            }
            (
                "Lokhttp3/OkHttpClient$Builder;",
                "addInterceptor" | "addNetworkInterceptor",
                [r, value],
            ) => {
                let key = if &*m.name == "addInterceptor" {
                    "interceptors"
                } else {
                    "networkInterceptors"
                };
                let list = self
                    .get(r)?
                    .fields
                    .get(key)
                    .cloned()
                    .context("missing client settings")?;
                ensure!(self.get(&list)?.items.len() < 32, "interceptor limit");
                self.edit(&list)?.items.push(value.clone());
                return Ok(r.clone());
            }
            ("Lokhttp3/OkHttpClient$Builder;", "build", [r]) => {
                let client = self.alloc("Lokhttp3/OkHttpClient;")?;
                self.edit(&client)?.fields = self.get(r)?.fields.clone();
                return Ok(client);
            }

            ("Lkotlin/coroutines/jvm/internal/SpillingKt;", "nullOutSpilledVariable", [_]) => {
                return Ok(N(0))
            }
            ("Ljava/lang/System;", "currentTimeMillis", []) => {
                if self.pace.is_some() {
                    return Ok(N(self.clock() / 1_000_000));
                }
                return Ok(N(std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)?
                    .as_millis() as i64));
            }
            ("Ljava/util/Calendar;", "getInstance", []) => {
                let now = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)?
                    .as_millis() as i64;
                let calendar = self.alloc(class)?;
                self.set(&calendar, "ms", N(now))?;
                return Ok(calendar);
            }
            (
                "Ljava/util/Calendar;",
                "get" | "getTimeInMillis" | "getTime" | "add" | "set",
                [r, rest @ ..],
            ) => {
                let ms = self.get(r)?.fields.get("ms").context("calendar")?.num()?;
                match (&*m.name, rest) {
                    ("get", [N(field)]) => return Ok(N(calendar_get(ms, *field)?)),
                    ("getTimeInMillis", []) => return Ok(N(ms)),
                    ("getTime", []) => {
                        let date = self.alloc("Ljava/util/Date;")?;
                        self.set(&date, "ms", N(ms))?;
                        return Ok(date);
                    }
                    ("add", [N(field), N(n)]) => {
                        self.set(r, "ms", N(calendar_add(ms, *field, *n)?))?
                    }
                    ("set", [N(field), N(n)]) => {
                        let by = n - calendar_get(ms, *field)?;
                        self.set(r, "ms", N(calendar_add(ms, *field, by)?))?
                    }
                    _ => bail!("unsupported host call {class}.{}", m.name),
                }
            }
            ("Ljava/lang/Integer;", "valueOf", [n])
            | ("Lkotlin/coroutines/jvm/internal/Boxing;", "boxInt", [n]) => {
                let num = self.alloc("Ljava/lang/Integer;")?;
                self.set(&num, "value", n.clone())?;
                return Ok(num);
            }
            ("Ljava/lang/Number;" | "Ljava/lang/Integer;", "intValue", [r]) => {
                return self.get(r)?.fields.get("value").cloned().context("unbox")
            }
            ("Lkotlin/ranges/RangesKt;", "coerceAtLeast", [N(n), N(limit)]) => {
                return Ok(N(*n.max(limit)))
            }
            (
                "Lkotlin/ranges/RangesKt;",
                "coerceAtMost",
                [N(n), N(limit)] | [N(n), _, N(limit), _],
            ) => return Ok(N(*n.min(limit))),
            ("Luy/kohesive/injekt/InjektKt;", "getInjekt", []) => {
                return self.alloc("Luy/kohesive/injekt/api/InjektScope;")
            }
            ("Luy/kohesive/injekt/api/FullTypeReference;", "<init>", [_]) => (),
            (
                "Luy/kohesive/injekt/api/FullTypeReference;"
                | "Luy/kohesive/injekt/api/TypeReference;",
                "getType",
                [r],
            ) => return Ok(r.clone()),
            ("Luy/kohesive/injekt/api/InjektFactory;", "getInstance", [_, _]) => {
                return self.alloc("Luy/kohesive/injekt/api/InjektScope;")
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/AnimeFilter$Sort$Selection;"
                | "Leu/kanade/tachiyomi/source/model/Filter$Sort$Selection;",
                "getIndex" | "getAscending",
                [r],
            ) => {
                return self
                    .get(r)?
                    .fields
                    .get(if &*m.name == "getIndex" {
                        "index"
                    } else {
                        "ascending"
                    })
                    .cloned()
                    .context("sort selection")
            }
            (owner, "clone", [r]) if owner == "Ljava/lang/Object;" || owner.starts_with('[') => {
                let obj = self.get(r)?;
                ensure!(obj.class.starts_with('['), "only array cloning supported");
                let array = self.alloc(&obj.class.clone())?;
                self.edit(&array)?.items = self.copy_items(r)?;
                return Ok(array);
            }
            ("Ljava/lang/String;", "concat", [S(prefix), S(suffix)]) => {
                self.bytes = self
                    .bytes
                    .checked_sub(prefix.len() + suffix.len())
                    .context("text limit")?;
                return Ok(S(format!("{prefix}{suffix}").into()));
            }
            ("Ljava/lang/Integer;", "toString", [N(n), N(radix)]) => {
                ensure!((2..=36).contains(radix), "radix range");
                let (mut left, mut digits) = (n.unsigned_abs(), Vec::new());
                loop {
                    digits.push(char::from_digit(
                        (left % *radix as u64) as u32,
                        *radix as u32,
                    ));
                    left /= *radix as u64;
                    if left == 0 {
                        break;
                    }
                }
                let sign = if *n < 0 { "-" } else { "" };
                let digits: Option<String> = digits.into_iter().rev().collect();
                return Ok(S(format!("{sign}{}", digits.context("digit")?).into()));
            }
            ("Lkotlin/text/CharsKt;", "checkRadix", [N(radix)]) => {
                ensure!((2..=36).contains(radix), "radix range");
                return Ok(N(*radix));
            }
            ("Lkotlin/text/StringsKt;", "padStart", [S(text), N(width), N(fill)]) => {
                let missing = usize::try_from(*width)?.saturating_sub(text.encode_utf16().count());
                self.bytes = self
                    .bytes
                    .checked_sub(missing.checked_mul(4).context("pad size")?)
                    .context("text limit")?;
                let fill = char::from_u32(*fill as u32).context("pad character")?;
                return Ok(S(
                    format!("{}{text}", String::from(fill).repeat(missing)).into()
                ));
            }
            ("Lkotlin/text/StringsKt;", "repeat", [S(text), N(count)]) => {
                let n = usize::try_from(*count)?;
                let size = text.len().checked_mul(n).context("repeat size")?;
                self.bytes = self.bytes.checked_sub(size).context("text limit")?;
                return Ok(S(if text.is_empty() {
                    "".into()
                } else {
                    text.repeat(n).into()
                }));
            }
            ("Lkotlin/ranges/RangesKt;", "step", [range, N(stride)]) => {
                ensure!(*stride > 0, "step must be positive");
                let values = self.copy_items(range)?;
                let out = self.alloc("Lkotlin/ranges/IntProgression;")?;
                self.edit(&out)?.items = values.into_iter().step_by(*stride as usize).collect();
                return Ok(out);
            }
            ("Lkotlin/ranges/RangesKt;", "downTo", [N(from), N(to)]) => {
                ensure!(from.saturating_sub(*to) < 256, "range limit");
                let range = self.alloc("Lkotlin/ranges/IntProgression;")?;
                for n in (*to..=*from).rev() {
                    let num = self.alloc("Ljava/lang/Integer;")?;
                    self.set(&num, "value", N(n))?;
                    self.edit(&range)?.items.push(num)
                }
                return Ok(range);
            }
            ("Lkotlin/Lazy;", "isInitialized", [r]) => {
                return Ok(N(self.get(r)?.fields.contains_key("value") as i64))
            }
            ("Lkotlin/Lazy;", "getValue", [r]) => {
                if let Some(v) = self.get(r)?.fields.get("value") {
                    return Ok(v.clone());
                }
                let init = self
                    .get(r)?
                    .fields
                    .get("init")
                    .cloned()
                    .context("unbound lazy")?;
                let ty = self.get(&init)?.class.clone();
                let (unit, callee) = self
                    .dex
                    .find(&ty, "invoke")?
                    .context("missing initializer")?;
                let value = self.execute(unit, callee, &[init], depth + 1)?;
                self.set(r, "value", value.clone())?;
                return Ok(value);
            }
            ("Lokhttp3/HttpUrl$Companion;", "parse" | "get", [_, S(s)]) => {
                let Ok(url) = url::Url::parse(s) else {
                    return Ok(N(0));
                };
                if !matches!(url.scheme(), "http" | "https") {
                    return Ok(N(0));
                }
                let r = self.alloc("Lokhttp3/HttpUrl;")?;
                self.set(&r, "url", S(url.as_str().into()))?;
                return Ok(r);
            }
            (HTTP | ANIME | PARSED | PARSED_ANIME, "headersBuilder", [_]) => {
                return self.alloc("Lokhttp3/Headers$Builder;")
            }
            ("Lokhttp3/Headers$Builder;", "<init>", [_]) => {}
            ("Ljava/net/URLEncoder;", "encode", [S(input), encoding]) => {
                let data = self.encode_text(input, encoding)?;
                let encoded = url::form_urlencoded::byte_serialize(&data).collect::<String>();
                self.bytes = self
                    .bytes
                    .checked_sub(encoded.len())
                    .context("text limit")?;
                return Ok(S(encoded.into()));
            }
            ("Lokhttp3/Headers$Companion;", "of", [_, values]) => {
                ensure!(
                    &*self.get(values)?.class == "[Ljava/lang/String;",
                    "expected header array"
                );
                let pairs = self.copy_items(values)?;
                ensure!(
                    pairs.len() % 2 == 0 && pairs.len() <= 128,
                    "bad header count"
                );
                let headers = self.alloc("Lokhttp3/Headers;")?;
                for pair in pairs.as_chunks::<2>().0 {
                    self.set_header(&headers, pair[0].text()?.trim(), pair[1].text()?.trim())?;
                }
                return Ok(headers);
            }
            ("Lokhttp3/Headers$Builder;", "set" | "add", [r, S(key), S(val)]) => {
                self.set_header(r, key, val)?;
                return Ok(r.clone());
            }
            ("Lokhttp3/Headers$Builder;", "build", [r]) => {
                let out = self.alloc("Lokhttp3/Headers;")?;
                self.edit(&out)?.fields = self.get(r)?.fields.clone();
                return Ok(out);
            }

            ("Lkotlin/jvm/internal/Reflection;", "typeOf", [token])
                if &*self.get(token)?.class == "Ljava/lang/Class;" =>
            {
                let ty = self.alloc("Lkotlin/reflect/KType;")?;
                self.set(&ty, "classifier", token.clone())?;
                return Ok(ty);
            }
            ("Lkotlin/reflect/KType;", "getClassifier", [ty]) => {
                return self
                    .get(ty)?
                    .fields
                    .get("classifier")
                    .cloned()
                    .context("type classifier")
            }
            ("Lkotlin/jvm/internal/Reflection;", "getOrCreateKotlinClass", [r])
                if &*self.get(r)?.class == "Ljava/lang/Class;" =>
            {
                return Ok(r.clone())
            }
            ("Ljava/lang/Class;", "getMethod" | "getConstructor", _) => {
                return Err(GuestException::MissingMethod.into())
            }
            ("Ljava/lang/Object;", "getClass", [r]) => {
                ensure!(r != &N(0), "null object");
                let ty = if matches!(r, S(_)) {
                    "Ljava/lang/String;".into()
                } else {
                    self.get(r)?.class.clone()
                };
                return self.class_token(ty);
            }
            ("Lkotlin/coroutines/jvm/internal/ContinuationImpl;", "<init>", [r, c]) => {
                self.set(r, "completion", c.clone())?
            }
            ("Lkotlin/coroutines/intrinsics/IntrinsicsKt;", "getCOROUTINE_SUSPENDED", []) => {
                return Ok(N(i64::MIN))
            }
            ("Lkotlin/ResultKt;", "throwOnFailure", [v]) => {
                ensure!(
                    !matches!(v, R(_)) || &*self.get(v)?.class != "Lkotlin/Result$Failure;",
                    "failed result"
                )
            }
            ("Lkotlin/ResultKt;", "createFailure", [r]) => {
                let failed = self.alloc("Lkotlin/Result$Failure;")?;
                self.set(&failed, "exception", r.clone())?;
                return Ok(failed);
            }
            ("Ljava/lang/Character;" | "Ljava/lang/Byte;", "valueOf", [N(n)])
            | ("Lkotlin/coroutines/jvm/internal/Boxing;", "boxByte", [N(n)]) => {
                let boxed = self.alloc(if &*m.name == "boxByte" {
                    "Ljava/lang/Byte;"
                } else {
                    class
                })?;
                self.set(&boxed, "value", N(*n))?;
                return Ok(boxed);
            }
            ("Ljava/lang/Byte;", "byteValue", [r]) => {
                return self.get(r)?.fields.get("value").cloned().context("unbox")
            }
            ("Landroid/util/Base64;", "encodeToString" | "encode", [array, N(flags)])
                if flags & !11 == 0 && &*self.get(array)?.class == "[B" =>
            {
                use base64::{engine::general_purpose::*, Engine};
                let bytes = self
                    .get(array)?
                    .items
                    .iter()
                    .map(|v| v.num().map(|n| n as u8))
                    .collect::<Result<Vec<_>>>()?;
                ensure!(bytes.len() <= 49152, "base64 limit");
                let mut text = match (flags & 8 != 0, flags & 1 != 0) {
                    (false, false) => STANDARD.encode(bytes),
                    (false, true) => STANDARD_NO_PAD.encode(bytes),
                    (true, false) => URL_SAFE.encode(bytes),
                    (true, true) => URL_SAFE_NO_PAD.encode(bytes),
                };
                if flags & 2 == 0 && !text.is_empty() {
                    // Android wraps at 76 characters and ends every line unless NO_WRAP is set.
                    text = text
                        .as_bytes()
                        .chunks(76)
                        .flat_map(|line| line.iter().copied().chain([b'\n']))
                        .map(char::from)
                        .collect();
                }
                self.bytes = self
                    .bytes
                    .checked_sub(text.len() * std::mem::size_of::<V>())
                    .context("text limit")?;
                if &*m.name == "encode" {
                    let out = self.alloc("[B")?;
                    self.edit(&out)?.items = text.bytes().map(|b| N(b.into())).collect();
                    return Ok(out);
                }
                return Ok(S(text.into()));
            }
            ("Lkotlin/text/StringsKt;", "reversed", [S(text)]) => {
                let mut units = text.encode_utf16().collect::<Vec<_>>();
                units.reverse();
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                return Ok(S(String::from_utf16_lossy(&units).into()));
            }
            ("Lkotlin/collections/CollectionsKt;", "toByteArray" | "toIntArray", [r]) => {
                let mut items = self.copy_items(r)?;
                for item in &mut items {
                    if matches!(item, R(_)) {
                        *item = self
                            .get(item)?
                            .fields
                            .get("value")
                            .cloned()
                            .context("unbox")?;
                    }
                }
                let out = self.alloc(if &*m.name == "toByteArray" {
                    "[B"
                } else {
                    "[I"
                })?;
                self.edit(&out)?.items = items;
                return Ok(out);
            }
            ("Landroid/util/Base64;", "decode", [S(text), N(flags)]) if flags & !15 == 0 => {
                use base64::{engine::general_purpose::*, Engine};
                ensure!(text.len() <= 65536, "base64 limit");
                let encoded = text
                    .bytes()
                    .filter(|b| !b.is_ascii_whitespace())
                    .collect::<Vec<_>>();
                let engine = match (flags & 8 != 0, encoded.ends_with(b"=")) {
                    (false, true) => STANDARD,
                    (false, false) => STANDARD_NO_PAD,
                    (true, true) => URL_SAFE,
                    (true, false) => URL_SAFE_NO_PAD,
                };
                let bytes = engine.decode(encoded)?;
                self.bytes = self
                    .bytes
                    .checked_sub(bytes.len() * std::mem::size_of::<V>())
                    .context("byte array budget")?;
                let out = self.alloc("[B")?;
                self.edit(&out)?.items = bytes.into_iter().map(|b| N(b as i8 as i64)).collect();
                return Ok(out);
            }
            ("Lkotlin/Result;", "exceptionOrNull-impl", [v]) => {
                if matches!(v, R(_)) && &*self.get(v)?.class == "Lkotlin/Result$Failure;" {
                    return self
                        .get(v)?
                        .fields
                        .get("exception")
                        .cloned()
                        .context("failure exception");
                }
                return Ok(N(0));
            }
            ("Ljava/lang/Long;", "parseLong", [S(s)]) => {
                return Ok(N(s.parse::<i64>().context("invalid long")?))
            }
            ("Lkotlin/ranges/RangesKt;", "coerceIn", [N(v), N(lo), N(hi)]) => {
                ensure!(lo <= hi, "empty range");
                return Ok(N((*v).clamp(*lo, *hi)));
            }
            ("Lkotlin/ranges/RangesKt;", "until", [N(from), N(to)]) => {
                ensure!(to.saturating_sub(*from) <= 256, "range limit");
                let range = self.alloc("Lkotlin/ranges/IntRange;")?;
                for n in *from..*to {
                    let obj = self.alloc("Ljava/lang/Integer;")?;
                    self.set(&obj, "value", N(n))?;
                    self.edit(&range)?.items.push(obj)
                }
                return Ok(range);
            }
            ("Lkotlin/Result;", "constructor-impl", [v]) => return Ok(v.clone()),
            ("Lkotlin/Result;", "isSuccess-impl", [v]) => {
                return Ok(N((!matches!(v, R(_))
                    || &*self.get(v)?.class != "Lkotlin/Result$Failure;")
                    as i64))
            }
            ("Ljava/lang/Enum;", "<init>", [r, name, n]) => {
                self.set(r, "name", name.clone())?;
                self.set(r, "ordinal", n.clone())?
            }
            ("Ljava/lang/Enum;", "name" | "ordinal", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get(&m.name)
                    .cloned()
                    .context("bad enum")
            }
            ("Lkotlin/enums/EnumEntriesKt;", "enumEntries", [r]) => return Ok(r.clone()),
            ("Lkotlinx/serialization/json/JsonElementKt;", "JsonPrimitive", [S(text)]) => {
                return self.json_element(serde_json::Value::String(text.to_string()))
            }
            ("Lkotlinx/serialization/json/JsonElementKt;", "JsonPrimitive", [N(0)]) => {
                return self.json_element(serde_json::Value::Null)
            }
            ("Lkotlinx/serialization/json/JsonObject;", "<init>", [r, map]) => {
                let mut fields = serde_json::Map::new();
                for [key, v] in self.copy_items(map)?.as_chunks::<2>().0 {
                    fields.insert(key.text()?.to_owned(), self.copy_json(v)?);
                }
                self.serial
                    .insert(r.index()?, serde_json::Value::Object(fields));
                self.set(r, "map", map.clone())?
            }
            ("Ljava/util/Arrays;", "copyOf", [r, N(n)]) => {
                ensure!((0..=256).contains(n), "array limit {n}");
                let array = self.alloc(&self.get(r)?.class.clone())?;
                let mut items = self.copy_items(r)?;
                items.resize(*n as usize, N(0));
                self.edit(&array)?.items = items;
                return Ok(array);
            }
            ("Ljava/util/ArrayList;", "<init>", [_] | [_, N(_)]) => (),
            ("Ljava/util/List;" | "Ljava/util/ArrayList;", "add", [r, N(index), entry]) => {
                let i = usize::try_from(*index)?;
                ensure!(
                    i <= self.get(r)?.items.len() && self.get(r)?.items.len() < 256,
                    "bad insertion index"
                );
                self.edit(r)?.items.insert(i, entry.clone());
            }
            (
                "Ljava/util/concurrent/ConcurrentHashMap;" | "Ljava/util/concurrent/ConcurrentMap;",
                "putIfAbsent",
                [r, S(key), v],
            ) => {
                if let Some(prev) = self.get(r)?.fields.get(key) {
                    return Ok(prev.clone());
                }
                self.set(r, key, v.clone())?;
            }
            (
                "Ljava/util/concurrent/ConcurrentHashMap;",
                "computeIfAbsent",
                [r, S(key), function],
            ) => {
                if let Some(value) = self.get(r)?.fields.get(key).filter(|value| **value != N(0)) {
                    return Ok(value.clone());
                }
                let value = self.call(function, "apply", &[S(key.clone())])?;
                if value != N(0) {
                    self.set(r, key, value.clone())?;
                }
                return Ok(value);
            }
            (
                "Ljava/util/concurrent/ConcurrentHashMap;" | "Ljava/util/concurrent/ConcurrentMap;",
                "put",
                [r, S(key), v],
            ) => {
                ensure!(self.get(r)?.fields.len() < 4096, "map limit");
                let prior = self.get(r)?.fields.get(key).cloned();
                self.set(r, key, v.clone())?;
                return Ok(prior.unwrap_or(N(0)));
            }
            ("Ljava/util/concurrent/ConcurrentHashMap;", "remove", [r, S(key)]) => {
                return Ok(self.edit(r)?.fields.remove(key).unwrap_or(N(0)))
            }
            (
                "Ljava/util/Collection;" | "Ljava/util/List;" | "Ljava/util/ArrayList;",
                "add",
                [r, item],
            ) => {
                ensure!(self.get(r)?.items.len() < self.room(4096), "list limit");
                self.bytes = self
                    .bytes
                    .checked_sub(std::mem::size_of::<V>())
                    .context("list limit")?;
                self.edit(r)?.items.push(item.clone());
                return Ok(N(1));
            }
            ("Ljava/util/concurrent/ConcurrentHashMap;", "newKeySet", []) => {
                return self.alloc("Ljava/util/concurrent/ConcurrentHashMap$KeySetView;")
            }
            (
                "Lkotlin/ranges/RangesKt;" | "Lkotlin/collections/CollectionsKt;",
                "random",
                [range, rng],
            ) => {
                ensure!(
                    (class == "Lkotlin/collections/CollectionsKt;"
                        || matches!(
                            &*self.get(range)?.class,
                            "Lkotlin/ranges/CharRange;" | "Lkotlin/ranges/IntRange;"
                        ))
                        && &*self.get(rng)?.class == "Lkotlin/random/Random;",
                    "unsupported random range"
                );
                let items = &self.get(range)?.items;
                let count = items.len() as u32;
                ensure!(count > 0, "empty range");
                let limit = u32::MAX - u32::MAX % count;
                for _ in 0..8 {
                    let n = getrandom::u32().map_err(|_| anyhow::anyhow!("random unavailable"))?;
                    if n < limit {
                        let item = &items[(n % count) as usize];
                        if class == "Lkotlin/ranges/RangesKt;"
                            && &*self.get(range)?.class == "Lkotlin/ranges/IntRange;"
                        {
                            return self
                                .get(item)?
                                .fields
                                .get("value")
                                .cloned()
                                .context("integer range");
                        }
                        return Ok(item.clone());
                    }
                }
                bail!("random limit")
            }
            ("Lkotlin/ranges/CharRange;", "<init>", [r, N(lo), N(hi)]) => {
                ensure!(
                    (0..=65535).contains(lo) && (0..=65535).contains(hi) && hi - lo < 256,
                    "character range limit"
                );
                self.bytes = self
                    .bytes
                    .checked_sub((hi - lo + 1).max(0) as usize * std::mem::size_of::<V>())
                    .context("range limit")?;
                self.edit(r)?.items = (*lo..=*hi).map(N).collect();
            }
            ("Lkotlin/collections/CollectionsKt;", "collectionSizeOrDefault", [r, _]) => {
                return Ok(N(self.get(r)?.items.len() as i64))
            }
            (
                "Ljava/lang/Iterable;"
                | "Lkotlin/sequences/Sequence;"
                | "Ljava/util/HashSet;"
                | "Ljava/util/LinkedHashSet;"
                | "Ljava/util/Set;"
                | "Ljava/util/List;"
                | "Ljava/util/ArrayList;"
                | "Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;"
                | "Leu/kanade/tachiyomi/source/model/FilterList;"
                | "Ljava/util/AbstractCollection;"
                | "Ljava/util/Collection;"
                | "Lkotlinx/serialization/json/JsonArray;"
                | "Lokhttp3/Headers;",
                "iterator",
                [r],
            ) => {
                ensure!(
                    !self.get(r)?.fields.contains_key("first"),
                    "unsupported match range iteration"
                );
                // Host headers are normalized, unique and ordered by name. Materialize
                // the immutable pairs once so all iterators see the same snapshot.
                let obj = self.get(r)?;
                if &*obj.class == "Lokhttp3/Headers;" && obj.items.is_empty() {
                    let mut entries: Vec<_> = obj.fields.clone().into_iter().collect();
                    entries.sort_unstable_by(|a, b| a.0.cmp(&b.0));
                    for (key, value) in entries {
                        let pair = self.alloc("Lkotlin/Pair;")?;
                        self.set(&pair, "getFirst", S(key))?;
                        self.set(&pair, "getSecond", value)?;
                        self.edit(r)?.items.push(pair);
                    }
                }
                let iter = self.alloc(match &*self.get(r)?.class {
                    "Lkotlin/ranges/IntProgression;" | "Lkotlin/ranges/IntRange;" => {
                        "Lkotlin/collections/IntIterator;"
                    }
                    "Lkotlin/ranges/CharRange;" => "Lkotlin/collections/CharIterator;",
                    _ => "Ljava/util/Iterator;",
                })?;
                self.set(&iter, "source", r.clone())?;
                self.set(&iter, "position", N(0))?;
                return Ok(iter);
            }
            (
                "Ljava/util/Iterator;"
                | "Lkotlin/collections/IntIterator;"
                | "Lkotlin/collections/CharIterator;",
                "hasNext" | "next" | "nextInt" | "nextChar",
                [r],
            ) => {
                let it = self.get(r)?;
                let index = it.fields.get("position").context("bad iterator")?.num()? as usize;
                let list = self.get(it.fields.get("source").context("bad list")?)?;
                if &*m.name == "hasNext" {
                    return Ok(N((index < list.items.len()) as i64));
                }
                let item = list.items.get(index).context("end of iterator")?.clone();
                self.set(r, "position", N(index as i64 + 1))?;
                if &*m.name == "nextInt" {
                    return self
                        .get(&item)?
                        .fields
                        .get("value")
                        .cloned()
                        .context("bad integer");
                }
                return Ok(item);
            }
            (
                "Lkotlin/collections/CollectionsKt;"
                | "Lkotlin/collections/ArraysKt;"
                | "Lkotlin/sequences/SequencesKt;",
                operation @ ("joinToString$default" | "joinTo$default"),
                [r, params @ ..],
            ) => {
                let (buffer, params) = if operation == "joinTo$default" {
                    let (buf, remaining) = params.split_first().context("missing append target")?;
                    ensure!(
                        &*self.get(buf)?.class == "Ljava/lang/StringBuilder;",
                        "invalid append target"
                    );
                    (Some(buf), remaining)
                } else {
                    (None, params)
                };
                let [sep, prefix, postfix, N(limit), truncated, transform, N(mask), _] = params
                else {
                    bail!("invalid join")
                };
                let mask = if buffer.is_some() { mask >> 1 } else { *mask };
                let text = |arg: &V, flag: i64, fallback: &str| -> Result<String> {
                    Ok(if mask & flag != 0 {
                        fallback
                    } else {
                        arg.text()?
                    }
                    .to_owned())
                };
                let sep = text(sep, 1, ", ")?;
                let mut out = text(prefix, 2, "")?;
                let postfix = text(postfix, 4, "")?;
                let truncated = text(truncated, 16, "...")?;
                let limit = if mask & 8 != 0 { -1 } else { *limit };
                ensure!(
                    out.len() + postfix.len() + sep.len() + truncated.len() <= 16384,
                    "join limit"
                );
                let items = self.copy_items(r)?;
                let bytes = &*self.get(r)?.class == "[B";
                let block = if mask & 32 != 0 || *transform == N(0) {
                    None
                } else {
                    Some(
                        self.dex
                            .find(&self.get(transform)?.class, "invoke")?
                            .context("missing transform")?,
                    )
                };
                for (i, item) in items.iter().enumerate() {
                    if i > 0 {
                        out.push_str(&sep)
                    }
                    if limit >= 0 && i as i64 >= limit {
                        out.push_str(&truncated);
                        break;
                    }
                    let transformed;
                    if let Some((unit, method)) = block {
                        let item = if bytes {
                            let boxed = self.alloc("Ljava/lang/Byte;")?;
                            self.set(&boxed, "value", item.clone())?;
                            boxed
                        } else {
                            item.clone()
                        };
                        transformed =
                            self.execute(unit, method, &[transform.clone(), item], depth + 1)?;
                        out.push_str(transformed.text()?);
                    } else {
                        match item {
                            R(_) if &*self.get(item)?.class == "Ljava/lang/Character;" => {
                                let n = self
                                    .get(item)?
                                    .fields
                                    .get("value")
                                    .context("character")?
                                    .num()?;
                                out.push(char::from_u32(n as u32).context("invalid character")?);
                            }
                            N(0) => out.push_str("null"),
                            _ => out.push_str(item.text()?),
                        }
                    }
                    ensure!(out.len() <= 16384, "text limit")
                }
                out.push_str(&postfix);
                ensure!(out.len() <= 16384, "join limit");
                self.bytes = self.bytes.checked_sub(out.len()).context("text limit")?;
                if let Some(target) = buffer {
                    let buf = &mut self.edit(target)?.buffer;
                    ensure!(buf.len() + out.len() <= 16384, "string limit");
                    buf.push_str(&out);
                    return Ok(target.clone());
                }
                return Ok(S(out.into()));
            }
            ("Ljava/lang/CharSequence;", "length", [r @ R(_)])
                if &*self.get(r)?.class == "Ljava/lang/StringBuilder;" =>
            {
                return Ok(N(self.get(r)?.buffer.encode_utf16().count() as i64));
            }
            ("Ljava/lang/CharSequence;" | "Ljava/lang/String;", "length", [S(s)]) => {
                if let Some((prior, units)) = &self.utf16 {
                    if Arc::ptr_eq(prior, s) {
                        return Ok(N(units.len() as i64));
                    }
                }
                return Ok(N(s.encode_utf16().count() as i64));
            }
            ("Leu/kanade/tachiyomi/source/model/FilterList;", "<init>", [r, array]) => {
                self.set(r, "list", array.clone())?;
                let class = self.get(array)?.class.clone();
                if let (Some((u, size)), Some((v, get))) = (
                    self.dex.find(&class, "size")?,
                    self.dex.find(&class, "get")?,
                ) {
                    let len = self
                        .execute(u, size, std::slice::from_ref(array), depth + 1)?
                        .num()?;
                    ensure!((0..=256).contains(&len), "filter limit");
                    for i in 0..len {
                        let item = self.execute(v, get, &[array.clone(), N(i)], depth + 1)?;
                        self.edit(r)?.items.push(item);
                    }
                } else {
                    self.edit(r)?.items = self.copy_items(array)?
                }
            }
            (MANGA | SANIME, "setInitialized", [r, v]) => self.set(r, "initialized", v.clone())?,
            (MANGA | SANIME, "setMemo" | "setUpdate_strategy", [r, v]) => {
                self.set(r, &m.name, v.clone())?
            }

            (
                HTTP | PARSED | PARSED_ANIME | ANIME | "Ljava/util/concurrent/ConcurrentHashMap;",
                "<init>",
                [_],
            ) => {}
            (
                "Ljava/util/concurrent/atomic/AtomicBoolean;"
                | "Ljava/util/concurrent/atomic/AtomicInteger;",
                "<init>",
                [r, val],
            ) => self.set(r, "value", val.clone())?,
            (
                "Ljava/util/concurrent/atomic/AtomicInteger;"
                | "Ljava/util/concurrent/atomic/AtomicBoolean;",
                "compareAndSet",
                [r, N(expected), N(next)],
            ) => {
                if self.get(r)?.fields.get("value") != Some(&N(*expected)) {
                    return Ok(N(0));
                }
                self.set(r, "value", N(*next))?;
                return Ok(N(1));
            }
            ("Lkotlinx/serialization/json/JsonPrimitive;", "isString", [r]) => {
                return Ok(N(self
                    .serial
                    .get(&r.index()?)
                    .context("missing JSON primitive")?
                    .is_string() as i64))
            }
            ("Lkotlinx/serialization/json/JsonObject;", "values", [r]) => {
                let values = self.alloc("Ljava/util/List;")?;
                if let Some(map) = self.get(r)?.fields.get("map") {
                    let items = self
                        .get(map)?
                        .items
                        .iter()
                        .skip(1)
                        .step_by(2)
                        .cloned()
                        .collect();
                    self.edit(&values)?.items = items;
                } else {
                    let data = self
                        .serial
                        .get(&r.index()?)
                        .and_then(|v| v.as_object())
                        .context("JSON object")?;
                    ensure!(data.len() <= self.room(4096), "JSON object limit");
                    for v in data.values().cloned().collect::<Vec<_>>() {
                        let item = self.json_element(v)?;
                        self.edit(&values)?.items.push(item);
                    }
                }
                return Ok(values);
            }
            (
                "Lkotlinx/serialization/json/JsonElementKt;",
                "getJsonPrimitive" | "getJsonObject" | "getJsonArray",
                [r],
            ) => {
                let kind = m.name.strip_prefix("get").context("JSON type")?;
                ensure!(
                    self.dex.derives(
                        &self.get(r)?.class,
                        &format!("Lkotlinx/serialization/json/{kind};")
                    ),
                    "JSON type mismatch"
                );
                return Ok(r.clone());
            }
            (
                "Lkotlinx/serialization/json/JsonElementKt;",
                numeric @ ("getInt" | "getLong"),
                [r],
            ) => {
                let item = self
                    .serial
                    .get(&r.index()?)
                    .context("missing JSON number")?;
                let n = item
                    .as_i64()
                    .or_else(|| item.as_str()?.parse().ok())
                    .context("invalid JSON integer")?;
                if numeric == "getInt" {
                    i32::try_from(n).context("JSON integer out of range")?;
                }
                return Ok(N(n));
            }
            ("Lkotlinx/serialization/json/JsonElementKt;", "getLongOrNull", [r]) => {
                let item = self
                    .serial
                    .get(&r.index()?)
                    .context("missing JSON number")?;
                let number = item.as_i64().or_else(|| item.as_str()?.parse().ok());
                let Some(number) = number else {
                    return Ok(N(0));
                };
                let boxed = self.alloc("Ljava/lang/Long;")?;
                self.set(&boxed, "value", N(number))?;
                return Ok(boxed);
            }
            ("Lkotlinx/serialization/json/JsonElementKt;", "getDoubleOrNull", [r]) => {
                let item = self
                    .serial
                    .get(&r.index()?)
                    .context("missing JSON number")?;
                let number = item.as_f64().or_else(|| item.as_str()?.trim().parse().ok());
                let Some(number) = number else {
                    return Ok(N(0));
                };
                let boxed = self.alloc("Ljava/lang/Double;")?;
                self.set(&boxed, "value", N(number.to_bits() as i64))?;
                return Ok(boxed);
            }
            ("Lkotlinx/serialization/json/JsonElementKt;", "getContentOrNull", [r])
            | ("Lkotlinx/serialization/json/JsonPrimitive;", "getContent", [r]) => {
                let item = self
                    .serial
                    .get(&r.index()?)
                    .context("missing JSON primitive")?;
                if item.is_null() && &*m.name == "getContentOrNull" {
                    return Ok(N(0));
                }
                let text = item
                    .as_str()
                    .map(str::to_string)
                    .unwrap_or_else(|| item.to_string());
                self.bytes = self.bytes.checked_sub(text.len()).context("JSON budget")?;
                return Ok(S(text.into()));
            }
            (
                "Ljava/util/concurrent/atomic/AtomicInteger;"
                | "Ljava/util/concurrent/atomic/AtomicBoolean;",
                "get",
                [r],
            ) => {
                return self
                    .get(r)?
                    .fields
                    .get("value")
                    .cloned()
                    .context("atomic value")
            }
            (
                "Ljava/util/concurrent/atomic/AtomicInteger;"
                | "Ljava/util/concurrent/atomic/AtomicBoolean;",
                "set",
                [r, N(v)],
            ) => self.set(r, "value", N(*v))?,
            ("Ljava/util/concurrent/atomic/AtomicInteger;", "incrementAndGet", [r]) => {
                let n = (self
                    .get(r)?
                    .fields
                    .get("value")
                    .context("atomic value")?
                    .num()? as i32)
                    .wrapping_add(1);
                self.set(r, "value", N(n.into()))?;
                return Ok(N(n.into()));
            }
            ("Ljava/lang/String;" | "Ljava/lang/CharSequence;", "charAt", [S(text), N(i)]) => {
                let i = usize::try_from(*i)?;
                if text.len() < 256 {
                    self.steps = self
                        .steps
                        .checked_sub(i.min(text.len()) / 8)
                        .context("text limit")?;
                    return Ok(N(text
                        .encode_utf16()
                        .nth(i)
                        .context("character index")?
                        .into()));
                }
                if !self
                    .utf16
                    .as_ref()
                    .is_some_and(|(prior, _)| Arc::ptr_eq(prior, text))
                {
                    // Consecutive Java charAt calls index UTF-16 units, not Unicode scalars.
                    // Bill one conversion per buffer and retain at most one index per VM.
                    self.steps = self
                        .steps
                        .checked_sub(text.len() / 8)
                        .context("text limit")?;
                    self.bytes = self
                        .bytes
                        .checked_sub(text.len() * 2)
                        .context("UTF-16 limit")?;
                    self.utf16 = Some((text.clone(), text.encode_utf16().collect()));
                }
                let (_, units) = self.utf16.as_ref().context("UTF-16 cache")?;
                return Ok(N((*units.get(i).context("character index")?).into()));
            }
            (
                "Lkotlinx/coroutines/TimeoutKt;",
                "withTimeout-KLykuaI" | "withTimeoutOrNull-KLykuaI" | "withTimeoutOrNull",
                [N(t), _, lambda, _],
            ) => {
                // The plain form counts milliseconds, the Duration form doubled nanoseconds.
                let t = &if m.name.contains('-') {
                    *t
                } else {
                    t.saturating_mul(2_000_000)
                };
                ensure!(
                    *t > 0 && t % 2 == 0 && self.pending.is_none() && depth < 16,
                    "timeout range"
                );
                let start = std::time::Instant::now();
                let scope = self.alloc("Lkotlinx/coroutines/CoroutineScope;")?;
                let (unit, method) = self
                    .dex
                    .find(&self.get(lambda)?.class, "invoke")?
                    .context("missing coroutine body")?;
                let result =
                    self.execute(unit, method, &[lambda.clone(), scope, N(0)], depth + 1)?;
                let result = self.complete(result)?;
                if start.elapsed().as_nanos() > (*t / 2) as u128 {
                    ensure!(m.name.contains("OrNull"), "coroutine timeout");
                    return Ok(N(0));
                }
                return Ok(result);
            }
            ("Lkotlin/text/Regex;", "<init>", [r, S(pattern), opt]) => {
                // One option, or a set of them.
                let options = if self.get(opt)?.fields.contains_key("name") {
                    vec![opt.clone()]
                } else {
                    self.copy_items(opt)?
                };
                for option in options {
                    let flag = match self
                        .get(&option)?
                        .fields
                        .get("name")
                        .context("regex flag")?
                        .text()?
                    {
                        "IGNORE_CASE" => "ignore",
                        "MULTILINE" => "multi",
                        "DOT_MATCHES_ALL" => "dot",
                        _ => bail!("unsupported pattern flag"),
                    };
                    self.set(r, flag, N(1))?;
                }
                self.set(r, "pattern", S(pattern.clone()))?
            }
            ("Lkotlin/text/Regex;", "replace" | "replaceFirst" | "split", [r, S(text), _])
            | (
                "Lkotlin/text/Regex;",
                "containsMatchIn" | "matches" | "matchEntire",
                [r, S(text)],
            )
            | (
                "Lkotlin/text/Regex;",
                "find$default" | "findAll$default",
                [r, S(text), N(0), _, _],
            ) => {
                let fields = self.get(r)?.fields.clone();
                let expr = fields.get("pattern").context("missing pattern")?.text()?;
                ensure!(expr.len() < 4096, "pattern length");
                self.steps = self
                    .steps
                    .checked_sub(128 + text.len() / 8)
                    .context("regex budget")?;
                let expr = if matches!(&*m.name, "matches" | "matchEntire") {
                    format!(r"\A(?:{expr})\z")
                } else {
                    expr.to_owned()
                };
                let re = fancy_regex::RegexBuilder::new(&expr)
                    .case_insensitive(fields.contains_key("ignore"))
                    .multi_line(fields.contains_key("multi"))
                    .dot_matches_new_line(fields.contains_key("dot"))
                    .delegate_size_limit(65536)
                    .delegate_dfa_size_limit(262144)
                    .backtrack_limit(100000)
                    .max_prog_size(65536)
                    .build()?;
                if &*m.name == "split" {
                    let limit = usize::try_from(args[2].num()?).context("negative split limit")?;
                    let list = self.alloc("Ljava/util/ArrayList;")?;
                    self.bytes = self.bytes.checked_sub(text.len()).context("split budget")?;
                    let mut start = 0;
                    for found in re.find_iter(text.as_ref()).take(limit.wrapping_sub(1)) {
                        let found = found?;
                        self.steps = self.steps.checked_sub(1).context("regex budget")?;
                        ensure!(self.get(&list)?.items.len() < 4095, "split limit");
                        self.edit(&list)?
                            .items
                            .push(S(text[start..found.start()].into()));
                        start = found.end();
                    }
                    self.edit(&list)?.items.push(S(text[start..].into()));
                    return Ok(list);
                }
                if matches!(&*m.name, "replace" | "replaceFirst") {
                    let mut out = String::new();
                    let mut previous = 0;
                    for capture in re.captures_iter(text.as_ref()) {
                        let capture = capture?;
                        self.steps = self.steps.checked_sub(1).context("regex budget")?;
                        let hit = capture.get(0).context("missing match")?;
                        out.push_str(&text[previous..hit.start()]);
                        match &args[2] {
                            S(replacement) => {
                                ensure!(
                                    replacement.len() <= 1024
                                        && replacement.matches('$').count() <= 4,
                                    "replacement limit"
                                );
                                capture.expand(replacement, &mut out)
                            }
                            lambda => {
                                let arg = self.match_result(text, &capture)?;
                                let (unit, method) = self
                                    .dex
                                    .find(&self.get(lambda)?.class, "invoke")?
                                    .context("regex lambda")?;
                                let value =
                                    self.execute(unit, method, &[lambda.clone(), arg], depth + 1)?;
                                out.push_str(value.text()?);
                            }
                        }
                        ensure!(out.len() <= self.bytes, "replacement size");
                        previous = hit.end();
                        if &*m.name == "replaceFirst" {
                            break;
                        }
                    }
                    out.push_str(&text[previous..]);
                    self.bytes = self.bytes.checked_sub(out.len()).context("text limit")?;
                    return Ok(S(out.into()));
                }
                if &*m.name == "findAll$default" {
                    let seq = self.alloc("Lkotlin/sequences/Sequence;")?;
                    for captures in re.captures_iter(text.as_ref()) {
                        let captures = captures?;
                        ensure!(self.get(&seq)?.items.len() < 256, "match count");
                        let found = self.match_result(text, &captures)?;
                        self.edit(&seq)?.items.push(found)
                    }
                    return Ok(seq);
                }
                if matches!(&*m.name, "find$default" | "matchEntire") {
                    let Some(captures) = re.captures(text.as_ref())? else {
                        return Ok(N(0));
                    };
                    return self.match_result(text, &captures);
                }
                return Ok(N(re.is_match(text.as_ref())? as i64));
            }
            ("Lkotlin/text/Regex;", "<init>", [r, S(pattern)]) => {
                self.set(r, "pattern", S(pattern.clone()))?
            }
            ("Lkotlin/LazyKt;", "lazy", [init] | [_, init]) => {
                let cell = self.alloc("Lkotlin/Lazy;")?;
                self.set(&cell, "init", init.clone())?;
                return Ok(cell);
            }
            ("Lkotlin/collections/CollectionsKt;", "emptyList" | "mutableListOf", []) => {
                return self.alloc("Ljava/util/List;")
            }
            ("Lkotlin/collections/MapsKt;", "plus", [left, right])
                if &*self.get(right)?.class != "Lkotlin/Pair;" =>
            {
                let mut pairs = self.map_pairs(left)?;
                for new in self.map_pairs(right)?.as_chunks::<2>().0 {
                    let mut old = pairs.as_chunks_mut::<2>().0.iter_mut();
                    match old.find(|pair| pair[0] == new[0]) {
                        Some(pair) => pair[1] = new[1].clone(),
                        None => pairs.extend_from_slice(new),
                    }
                }
                let out = self.alloc("Ljava/util/LinkedHashMap;")?;
                self.edit(&out)?.items = pairs;
                return Ok(out);
            }
            ("Lkotlin/collections/MapsKt;", "emptyMap", []) => {
                return self.alloc("Ljava/util/Map;")
            }
            ("Lkotlinx/coroutines/sync/MutexKt;", "Mutex$default", [N(0), _, _]) => {
                return self.alloc("Lkotlinx/coroutines/sync/Mutex;")
            }
            ("Ljava/text/Collator;", "compare", [_, S(a), S(b)]) => return Ok(N(collate(a, b))),
            ("Ljava/text/Collator;", "getInstance", [locale]) => {
                let c = self.alloc(class)?;
                self.set(&c, "locale", locale.clone())?;
                return Ok(c);
            }
            (
                "Ljava/util/Map;"
                | "Ljava/util/LinkedHashMap;"
                | "Ljava/util/HashMap;"
                | "Lkotlinx/serialization/json/JsonObject;",
                "size" | "isEmpty",
                [r],
            ) => {
                let len = if let Some(serde_json::Value::Object(map)) = self.serial.get(&r.index()?)
                {
                    map.len()
                } else {
                    self.get(r)?.items.len() / 2
                };
                return Ok(N(if &*m.name == "isEmpty" {
                    (len == 0) as i64
                } else {
                    len as i64
                }));
            }
            ("Lkotlin/text/Regex$Companion;", "escape", [_, S(text)]) => {
                let escaped = regex::escape(text);
                self.bytes = self
                    .bytes
                    .checked_sub(escaped.len())
                    .context("escaped regex limit")?;
                return Ok(S(escaped.into()));
            }
            (
                "Lkotlinx/coroutines/BuildersKt;",
                "runBlockingK$default" | "runBlocking$default",
                [N(0), lambda, _, _],
            ) => {
                let scope = self.alloc("Lkotlinx/coroutines/CoroutineScope;")?;
                let (unit, method) = self
                    .dex
                    .find(&self.get(lambda)?.class, "invoke")?
                    .context("missing coroutine body")?;
                ensure!(self.pending.is_none() && depth < 16, "nested runBlocking");
                let result =
                    self.execute(unit, method, &[lambda.clone(), scope, N(0)], depth + 1)?;
                return self.complete(result);
            }
            ("Landroid/content/Context;" | "Landroid/app/Application;", "getPackageName", [_]) => {
                return Ok(S(self
                    .host
                    .and_then(|h| h.package_name())
                    .context("host package unavailable")?
                    .into()))
            }
            (
                "Landroid/content/Context;" | "Landroid/app/Application;",
                "getCacheDir" | "getExternalCacheDir",
                [_],
            ) => {
                let dir = self.alloc("Ljava/io/File;")?;
                self.set(&dir, "path", S("cache".into()))?;
                self.set(&dir, "directory", N(1))?;
                return Ok(dir);
            }
            ("Ljava/io/File;", "<init>", [file, dir, part @ S(_)]) => {
                let resolved = self.host(
                    &Member {
                        key: Default::default(),
                        class: "Lkotlin/io/FilesKt;".into(),
                        name: "resolve".into(),
                        code: None,
                        shorty: None,
                    },
                    &[dir.clone(), part.clone()],
                    depth,
                )?;
                self.edit(file)?.fields = self.get(&resolved)?.fields.clone();
                return Ok(N(0));
            }
            ("Lkotlin/io/FilesKt;", "resolve", [dir, S(part)]) => {
                ensure!(
                    !part.is_empty()
                        && part.len() <= 256
                        && !part.contains(['/', '\\', ':', '\0'])
                        && part.as_ref() != ".."
                        && part.as_ref() != ".",
                    "invalid cache path"
                );
                let root = self
                    .get(dir)?
                    .fields
                    .get("path")
                    .context("missing cache path")?
                    .text()?;
                ensure!(root.len() < 512, "cache depth");
                let key = format!("{root}/{part}");
                if let Some(file) = self.cache.get(&key) {
                    return Ok(file.clone());
                }
                ensure!(self.cache.len() < 128, "cache entries");
                let file = self.alloc("Ljava/io/File;")?;
                self.set(&file, "path", S(key.clone().into()))?;
                self.pin();
                self.cache.insert(key, file.clone());
                return Ok(file);
            }
            ("Ljava/io/File;", "exists" | "isDirectory", [file]) => {
                return Ok(N(self.get(file)?.fields.contains_key("directory") as i64))
            }
            ("Ljava/io/File;", "mkdirs", [file]) => {
                let created = self
                    .edit(file)?
                    .fields
                    .insert("directory".into(), N(1))
                    .is_none();
                return Ok(N(created as i64));
            }
            ("Lkotlin/collections/ArraysKt;", "plus", [left, right]) => {
                let t = self.get(left)?.class.clone();
                ensure!(t.starts_with('['), "array operands");
                let mut values = self.copy_items(left)?;
                if self.collection_operand(right) {
                    values.extend(self.copy_items(right)?);
                } else {
                    values.push(right.clone())
                }
                ensure!(values.len() <= self.room(4096), "array length");
                let out = self.alloc(&t)?;
                self.edit(&out)?.items = values;
                return Ok(out);
            }
            (
                "Ljava/util/Map;" | "Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;",
                "entrySet",
                [map],
            )
            | ("Lkotlinx/serialization/json/JsonObject;", "entrySet", [map]) => {
                let set = self.alloc("Ljava/util/Set;")?;
                let pairs = self.map_pairs(map)?;
                for pair in pairs.as_chunks::<2>().0.iter() {
                    let e = self.alloc("Ljava/util/Map$Entry;")?;
                    self.set(&e, "getKey", pair[0].clone())?;
                    self.set(&e, "getValue", pair[1].clone())?;
                    self.edit(&set)?.items.push(e);
                }
                return Ok(set);
            }
            ("Ljava/util/Map$Entry;", "getKey" | "getValue", [e]) => {
                return self
                    .get(e)?
                    .fields
                    .get(&m.name)
                    .cloned()
                    .context("map entry")
            }
            ("Ljava/lang/Class;", "getClassLoader", [token]) => {
                let name = self
                    .get(token)?
                    .fields
                    .get("name")
                    .context("class token")?
                    .text()?;
                self.dex.fields(name)?;
                return self.alloc("Ljava/lang/ClassLoader;");
            }
            ("Ljava/lang/ClassLoader;", "getResourceAsStream", [_, S(path)]) => {
                let Some(text) = self.dex.resources.get(&**path) else {
                    return Ok(N(0));
                };
                let stream = self.alloc("Ljava/io/InputStream;")?;
                self.set(&stream, "text", S(text.clone()))?;
                return Ok(stream);
            }
            ("Ljava/io/InputStreamReader;", "<init>", [r, stream, S(encoding)])
                if encoding.eq_ignore_ascii_case("UTF-8") =>
            {
                self.set(
                    r,
                    "text",
                    self.get(stream)?
                        .fields
                        .get("text")
                        .context("bundle text")?
                        .clone(),
                )?
            }
            ("Ljava/util/PropertyResourceBundle;", "<init>", [r, reader]) => {
                let text = self
                    .get(reader)?
                    .fields
                    .get("text")
                    .context("bundle text")?
                    .text()?
                    .to_string();
                self.bytes = self
                    .bytes
                    .checked_sub(text.len())
                    .context("resource limit")?;
                for line in text
                    .lines()
                    .map(str::trim_start)
                    .filter(|s| !s.starts_with(['#', '!']))
                {
                    if let Some((k, v)) = line.split_once(['=', ':']) {
                        ensure!(self.get(r)?.items.len() < 2048, "bundle key limit");
                        self.edit(r)?.items.extend([
                            S(k.trim_end().into()),
                            S(v.trim_start().replace("\\n", "\n").into()),
                        ]);
                    }
                }
            }
            ("Ljava/util/ResourceBundle;", "getString" | "containsKey", [r, key]) => {
                let entry = self
                    .get(r)?
                    .items
                    .as_chunks::<2>()
                    .0
                    .iter()
                    .rev()
                    .find(|p| p[0] == *key);
                if &*m.name == "containsKey" {
                    return Ok(N(entry.is_some() as i64));
                }
                return Ok(entry.context("missing bundle key")?[1].clone());
            }
            (HTTP | ANIME | PARSED | PARSED_ANIME, "getId", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("inheritedSourceId")
                    .cloned()
                    .context("source ID unavailable")
            }
            (
                "Lkotlin/collections/CollectionsKt;" | "Lkotlin/collections/ArraysKt;",
                "getOrNull",
                [r, N(i)],
            ) => return Ok(self.get(r)?.items.get(*i as usize).cloned().unwrap_or(N(0))),
            ("Ljava/security/SecureRandom;", "<init>", [_]) => (),
            ("Ljava/security/SecureRandom;", "nextBytes", [_, array])
                if &*self.get(array)?.class == "[B" =>
            {
                let items = &mut self.edit(array)?.items;
                let mut bytes = vec![0; items.len()];
                getrandom::fill(&mut bytes).map_err(|_| anyhow::anyhow!("random unavailable"))?;
                for (slot, b) in items.iter_mut().zip(bytes) {
                    *slot = N(b as i8 as i64);
                }
            }
            ("Lkotlin/collections/CollectionsKt;", "last", [r]) => {
                return self.get(r)?.items.last().cloned().context("empty list")
            }
            ("Lkotlin/collections/ArraysKt;", "sortedArray", [r]) => {
                let mut items = self.copy_items(r)?;
                ensure!(
                    items.iter().all(|item| matches!(item, S(_))),
                    "unsupported sort type"
                );
                items.sort_by(|a, b| {
                    a.text()
                        .unwrap()
                        .encode_utf16()
                        .cmp(b.text().unwrap().encode_utf16())
                });
                let array = self.alloc(&self.get(r)?.class.clone())?;
                self.edit(&array)?.items = items;
                return Ok(array);
            }
            ("Lkotlin/collections/MapsKt;", "createMapBuilder", [] | [N(0..)]) => {
                return self.alloc("Ljava/util/LinkedHashMap;")
            }
            ("Lkotlin/collections/MapsKt;", "build", [map]) => {
                let out = self.alloc("Ljava/util/Map;")?;
                self.edit(&out)?.items = self.copy_items(map)?;
                return Ok(out);
            }
            ("Ljava/text/Normalizer;", "normalize", [S(text), form]) => {
                use unicode_normalization::UnicodeNormalization;
                self.steps = self
                    .steps
                    .checked_sub(text.len())
                    .context("normalization limit")?;
                let result: String = match self
                    .get(form)?
                    .fields
                    .get("name")
                    .context("normalizer form")?
                    .text()?
                {
                    "NFC" => text.nfc().collect(),
                    "NFD" => text.nfd().collect(),
                    "NFKC" => text.nfkc().collect(),
                    "NFKD" => text.nfkd().collect(),
                    _ => bail!("unsupported normalizer form"),
                };
                self.bytes = self
                    .bytes
                    .checked_sub(result.len())
                    .context("normalization limit")?;
                return Ok(S(result.into()));
            }
            ("Lkotlin/collections/CollectionsKt;", "elementAt", [list, N(i)]) => {
                return self
                    .get(list)?
                    .items
                    .get(*i as usize)
                    .cloned()
                    .context("element index")
            }
            ("Lkotlin/collections/CollectionsKt;", "filterNotNull", [list]) => {
                let mut items = self.copy_items(list)?;
                items.retain(|item| *item != N(0));
                let out = self.alloc("Ljava/util/ArrayList;")?;
                self.edit(&out)?.items = items;
                return Ok(out);
            }
            ("Ljava/util/List;", "replaceAll", [list, block]) => {
                let (unit, f) = self
                    .dex
                    .find(&self.get(block)?.class, "apply")?
                    .context("missing unary operator")?;
                for (i, item) in self.copy_items(list)?.into_iter().enumerate() {
                    let next = self.execute(unit, f, &[block.clone(), item], depth + 1)?;
                    *self.edit(list)?.items.get_mut(i).context("list modified")? = next;
                }
            }
            ("Lkotlin/collections/CollectionsKt;", "sumOfInt", [list]) => {
                let mut sum = 0i32;
                for v in &self.get(list)?.items {
                    sum = sum.wrapping_add(
                        self.get(v)?
                            .fields
                            .get("value")
                            .context("expected integer")?
                            .num()? as i32,
                    );
                }
                return Ok(N(sum as i64));
            }
            ("Lkotlin/collections/CollectionsKt;", "any", [r]) => {
                return Ok(N(!self.get(r)?.items.is_empty() as i64))
            }
            ("Ljava/lang/Object;", "equals", [a, b]) => return Ok(N((a == b) as i64)),
            ("Lkotlin/collections/MapsKt;", "toList", [r]) => {
                let actual = self.get(r)?.fields.get("map").unwrap_or(r).clone();
                let list = self.alloc("Ljava/util/ArrayList;")?;
                for kv in self.copy_items(&actual)?.as_chunks::<2>().0 {
                    let pair = self.alloc("Lkotlin/Pair;")?;
                    self.set(&pair, "getFirst", kv[0].clone())?;
                    self.set(&pair, "getSecond", kv[1].clone())?;
                    self.edit(&list)?.items.push(pair);
                }
                return Ok(list);
            }
            ("Lkotlin/collections/CollectionsKt;", "intersect", [r, other]) => {
                let result = self.alloc("Ljava/util/LinkedHashSet;")?;
                for item in self.copy_items(r)? {
                    self.steps = self
                        .steps
                        .checked_sub(1 + self.get(other)?.items.len() / 32)
                        .context("set budget")?;
                    if self.get(other)?.items.contains(&item) {
                        self.add_set(&result, &item)?;
                    }
                }
                return Ok(result);
            }
            (
                "Lkotlin/collections/SetsKt;" | "Lkotlin/collections/CollectionsKt;",
                "minus",
                [r, other],
            ) => {
                let result = self.alloc(if class == "Lkotlin/collections/SetsKt;" {
                    "Ljava/util/LinkedHashSet;"
                } else {
                    "Ljava/util/List;"
                })?;
                let mut items = self.copy_items(r)?;
                if self.collection_operand(other) {
                    let set = self.copy_items(other)?;
                    self.steps = self
                        .steps
                        .checked_sub(items.len() * set.len())
                        .context("set budget")?;
                    items.retain(|x| !set.contains(x));
                } else {
                    items.retain(|x| x != other);
                }
                self.edit(&result)?.items = items;
                return Ok(result);
            }
            ("Lkotlin/collections/SetsKt;", "plus", [r, next]) => {
                let result = self.alloc("Ljava/util/LinkedHashSet;")?;
                self.edit(&result)?.items = self.copy_items(r)?;
                if self.collection_operand(next) {
                    for x in self.copy_items(next)? {
                        self.add_set(&result, &x)?;
                    }
                } else {
                    self.add_set(&result, next)?;
                }
                return Ok(result);
            }
            ("Lkotlin/collections/MapsKt;", "withDefault", [map, block]) => {
                let wrapped = self.alloc("Lkotlin/collections/MapWithDefault;")?;
                self.set(&wrapped, "map", map.clone())?;
                self.set(&wrapped, "default", block.clone())?;
                return Ok(wrapped);
            }
            ("Ljava/util/regex/Pattern;", "compile", [S(pattern), flags @ ..]) => {
                let flags = flags.first().map(V::num).transpose()?.unwrap_or(0);
                ensure!(
                    pattern.len() < 4096 && flags & !42 == 0,
                    "unsupported pattern"
                );
                let pattern =
                    pattern.replace(r"\p{InCombiningDiacriticalMarks}", r"[\u0300-\u036f]");
                regex::RegexBuilder::new(&pattern)
                    .size_limit(524288)
                    .dfa_size_limit(262144)
                    .build()?;
                let r = self.alloc(class)?;
                self.set(&r, "pattern", S(pattern.into()))?;
                for (bit, key) in [(2, "ignore"), (8, "multi"), (32, "dot")] {
                    if flags & bit != 0 {
                        self.set(&r, key, N(1))?;
                    }
                }
                return Ok(r);
            }
            ("Ljava/util/Arrays;", "sort", [r]) if &*self.get(r)?.class == "[C" => {
                self.edit(r)?
                    .items
                    .sort_unstable_by_key(|v| v.num().unwrap_or_default() as u16);
            }
            ("Ljava/util/Collections;", "synchronizedMap", [r]) => {
                // The owning session already serializes every access to the VM.
                self.get(r)?;
                return Ok(r.clone());
            }
            ("Landroid/os/LocaleList;", "getDefault", []) => {
                let list = self.alloc(class)?;
                let locale = self.alloc("Ljava/util/Locale;")?;
                self.set(&locale, "name", S("en".into()))?;
                self.edit(&list)?.items.push(locale);
                return Ok(list);
            }
            ("Landroid/os/LocaleList;", "size", [r]) => {
                return Ok(N(self.get(r)?.items.len() as i64))
            }
            ("Landroid/os/LocaleList;", "get", [r, N(i)]) => {
                return Ok(self.get(r)?.items.get(*i as usize).cloned().unwrap_or(N(0)))
            }
            ("Ljava/util/Locale$Builder;", "<init>", [r]) => self.set(r, "name", S("".into()))?,
            ("Ljava/util/Locale$Builder;", "setLanguage", [r, lang]) => {
                let code = if *lang == N(0) { "" } else { lang.text()? };
                ensure!(
                    code.is_empty()
                        || ((2..=8).contains(&code.len())
                            && code.bytes().all(|b| b.is_ascii_alphabetic())),
                    "ill-formed language"
                );
                self.set(r, "name", S(code.to_ascii_lowercase().into()))?;
                return Ok(r.clone());
            }
            ("Ljava/util/Locale$Builder;", "build", [r]) => {
                let lang = self.get(r)?.fields.get("name").context("language")?.clone();
                let out = self.alloc("Ljava/util/Locale;")?;
                self.set(&out, "name", lang)?;
                return Ok(out);
            }
            ("Ljava/util/Locale;", "<init>", [r, S(lang)] | [r, S(lang), _]) => {
                self.set(r, "name", S(lang.to_lowercase().into()))?
            }
            ("Ljava/util/Locale;", "forLanguageTag", [S(_)])
            | ("Ljava/util/Locale;", "getDefault", []) => {
                let locale = self.alloc("Ljava/util/Locale;")?;
                self.set(
                    &locale,
                    "name",
                    args.first().cloned().unwrap_or(S("en".into())),
                )?;
                return Ok(locale);
            }
            ("Ljava/util/Locale;", "getDisplayLanguage" | "getDisplayName", [r, locale]) => {
                let tag = self.get(r)?.fields.get("name").context("locale")?.text()?;
                let display = self
                    .get(locale)?
                    .fields
                    .get("name")
                    .context("display locale")?
                    .text()?;
                let mut parts = tag.split(['-', '_']);
                let code = parts.next().unwrap_or_default();
                let name = match (display, code) {
                    ("ko" | "KOREAN", "en") => "영어",
                    ("ko" | "KOREAN", "ko") => "한국어",
                    ("ko" | "KOREAN", "ja") => "일본어",
                    ("ko" | "KOREAN", "zh") => "중국어",
                    (_, "en" | "ENGLISH") => "English",
                    (_, "ko" | "KOREAN") => "Korean",
                    (_, "ja") => "Japanese",
                    (_, "zh") => "Chinese",
                    (_, "es") => "Spanish",
                    (_, "fr") => "French",
                    (_, "de") => "German",
                    (_, "hi") => "Hindi",
                    (_, "ru") => "Russian",
                    (_, "it") => "Italian",
                    (_, "vi") => "Vietnamese",
                    (_, "id") => "Indonesian",
                    (_, "pt") => "Portuguese",
                    (_, "ar") => "Arabic",
                    (_, "th") => "Thai",
                    (_, "tr") => "Turkish",
                    (_, "ms") => "Malay",
                    (_, "tl") => "Tagalog",
                    _ => code,
                };
                let region = parts.next().filter(|_| &*m.name == "getDisplayName");
                return Ok(S(if let Some(region) = region {
                    format!("{name} ({region})").into()
                } else {
                    name.into()
                }));
            }
            ("Ljava/util/Locale;", "getLanguage" | "toLanguageTag" | "getCountry", [r]) => {
                let tag = self.get(r)?.fields.get("name").context("locale")?.text()?;
                let tag = match tag {
                    "ROOT" => "",
                    "ENGLISH" => "en",
                    "US" => "en-US",
                    "KOREA" => "ko-KR",
                    "KOREAN" => "ko",
                    t => t,
                };
                let mut parts = tag.split(['-', '_']);
                return Ok(S(match &*m.name {
                    "getLanguage" => parts.next().unwrap_or_default().to_lowercase(),
                    "getCountry" => parts.nth(1).unwrap_or_default().to_uppercase(),
                    _ => tag.replace('_', "-"),
                }
                .into()));
            }
            (
                "Lkotlin/collections/MapsKt;",
                "mapOf" | "hashMapOf" | "mutableMapOf" | "linkedMapOf" | "toMap",
                [values],
            ) => {
                let list = if &*self.get(values)?.class == "Lkotlin/Pair;" {
                    vec![values.clone()]
                } else {
                    self.copy_items(values)?
                };
                ensure!(list.len() <= 256, "map limit");
                let map = self.alloc("Ljava/util/LinkedHashMap;")?;
                for item in list {
                    let fields = &self.get(&item)?.fields;
                    let key = fields.get("getFirst").context("pair key")?.clone();
                    let val = fields.get("getSecond").context("pair value")?.clone();
                    let pairs = &mut self.edit(&map)?.items;
                    if let Some(existing) = pairs
                        .as_chunks_mut::<2>()
                        .0
                        .iter_mut()
                        .find(|p| p[0] == key)
                    {
                        existing[1] = val;
                    } else {
                        pairs.extend([key, val])
                    }
                }
                return Ok(map);
            }
            ("Ljava/lang/Class;", "getFields", [token]) => {
                let class = self
                    .get(token)?
                    .fields
                    .get("name")
                    .context("class token")?
                    .text()?;
                let names = self.dex.fields(class)?;
                let out = self.alloc("[Ljava/lang/reflect/Field;")?;
                for name in names {
                    let r = self.alloc("Ljava/lang/reflect/Field;")?;
                    self.set(&r, "publicName", S(name))?;
                    self.edit(&out)?.items.push(r);
                }
                return Ok(out);
            }
            ("Ljava/lang/reflect/Field;", "getName", [r]) => {
                let fields = &self.get(r)?.fields;
                return fields
                    .get("publicName")
                    .or_else(|| fields.get("name"))
                    .cloned()
                    .context("field name");
            }
            ("Ljava/lang/Class;", "getDeclaredField", [ty, S(field)]) => {
                ensure!(
                    self.get(ty)?.fields.get("name") == Some(&S(HTTP.into()))
                        && &**field == "headers$delegate",
                    "forbidden guest field"
                );
                let out = self.alloc("Ljava/lang/reflect/Field;")?;
                self.set(&out, "name", S(field.clone()))?;
                return Ok(out);
            }
            ("Ljava/lang/reflect/AccessibleObject;", "setAccessible", [field, N(1)]) => ensure!(
                self.get(field)?.fields.contains_key("name"),
                "bad guest field"
            ),
            ("Ljava/lang/reflect/Field;", "set", [field, r, value]) => {
                ensure!(
                    self.get(field)?.fields.get("name") == Some(&S("headers$delegate".into()))
                        && self.dex.derives(&self.get(r)?.class, HTTP),
                    "forbidden guest field"
                );
                self.set(r, "headers$delegate", value.clone())?
            }

            ("Lkotlin/text/StringsKt;", "removeSurrounding", [S(text), S(before), S(after)]) => {
                return Ok(match text.strip_prefix(&**before) {
                    Some(rest) if rest.ends_with(&**after) => {
                        self.bytes = self.bytes.checked_sub(rest.len()).context("text limit")?;
                        S(rest[..rest.len() - after.len()].into())
                    }
                    _ => args[0].clone(),
                });
            }
            ("Lkotlin/text/StringsKt;", "removeSurrounding", [S(text), S(delim)]) => {
                if let Some(inner) = text
                    .strip_prefix(&**delim)
                    .and_then(|s| s.strip_suffix(&**delim))
                {
                    self.bytes = self.bytes.checked_sub(inner.len()).context("text limit")?;
                    return Ok(S(inner.into()));
                }
                return Ok(S(text.clone()));
            }
            ("Lkotlin/math/MathKt;", "roundToInt", [N(bits)] | [N(bits), _]) => {
                let x = if args.len() == 1 {
                    f32::from_bits(*bits as u32) as f64
                } else {
                    f64::from_bits(*bits as u64)
                };
                ensure!(!x.is_nan(), "cannot round NaN");
                let lower = x.floor();
                return Ok(N(
                    (if x - lower >= 0.5 { lower + 1.0 } else { lower }) as i32 as i64,
                ));
            }
            ("Lkotlin/text/StringsKt;", "isBlank", [r @ R(_)])
                if &*self.get(r)?.class == "Ljava/lang/StringBuilder;" =>
            {
                return Ok(N(self.get(r)?.buffer.trim().is_empty() as i64));
            }
            ("Ljava/lang/StringBuilder;", "length", [r]) => {
                return Ok(N(self.get(r)?.buffer.encode_utf16().count() as i64));
            }
            ("Lkotlin/text/StringsKt;", "append", [r, items]) => {
                let parts = self.copy_items(items)?;
                for v in parts {
                    let text = match &v {
                        N(0) => "null".into(),
                        R(_) if &*self.get(&v)?.class == "Ljava/lang/Character;" => {
                            let unit = self.get(&v)?.fields.get("value").context("character")?;
                            char::from_u32(unit.num()? as u32)
                                .context("invalid character")?
                                .to_string()
                        }
                        _ => v.text()?.to_owned(),
                    };
                    self.bytes = self.bytes.checked_sub(text.len()).context("text budget")?;
                    let limit = self.room(16384);
                    let buf = &mut self.edit(r)?.buffer;
                    ensure!(buf.len() + text.len() <= limit, "string limit");
                    buf.push_str(&text);
                }
                return Ok(r.clone());
            }
            ("Lkotlin/text/StringsKt;", "isBlank", [S(text)]) => {
                return Ok(N(text.trim().is_empty() as i64))
            }
            ("Lkotlinx/coroutines/sync/Mutex;", "lock", [r, owner, _]) => {
                ensure!(
                    !self.get(r)?.fields.contains_key("lock"),
                    "contended guest mutex"
                );
                self.set(r, "lock", owner.clone())?;
                return self.alloc("Lkotlin/Unit;");
            }
            ("Lkotlinx/coroutines/sync/Mutex;", "unlock", [r, owner]) => {
                ensure!(
                    self.edit(r)?.fields.remove("lock").as_ref() == Some(owner),
                    "invalid unlock"
                );
            }
            ("Leu/kanade/tachiyomi/source/model/UpdateStrategy;", "values", []) => {
                let arr = self.alloc("[Leu/kanade/tachiyomi/source/model/UpdateStrategy;")?;
                for (i, key) in ["ALWAYS_UPDATE", "ONLY_FETCH_ONCE"].iter().enumerate() {
                    let obj = self.alloc(class)?;
                    self.set(&obj, "name", S((*key).into()))?;
                    self.set(&obj, "ordinal", N(i as i64))?;
                    self.edit(&arr)?.items.push(obj)
                }
                return Ok(arr);
            }
            ("Leu/kanade/tachiyomi/source/model/UpdateStrategy;", "ordinal", [r]) => {
                let v = self
                    .get(r)?
                    .fields
                    .get("name")
                    .context("missing strategy")?
                    .text()?;
                return Ok(N((v == "ONLY_FETCH_ONCE") as i64));
            }
            ("Ljava/lang/Integer;", "parseInt", [S(text)]) => {
                return Ok(N(text.parse::<i32>()?.into()))
            }
            ("Lkotlin/text/StringsKt;", "trimStart" | "trimEnd" | "trim", [S(text), chars]) => {
                let set = self
                    .get(chars)?
                    .items
                    .iter()
                    .map(|v| char::from_u32(v.num()? as u32).context("invalid character"))
                    .collect::<Result<Vec<_>>>()?;
                ensure!(set.len() <= 64, "character set limit");
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                let trimmed = match &*m.name {
                    "trim" => text.trim_matches(set.as_slice()),
                    "trimEnd" => text.trim_end_matches(set.as_slice()),
                    _ => text.trim_start_matches(set.as_slice()),
                };
                return Ok(S(trimmed.into()));
            }
            ("Lkotlin/text/StringsKt;", "trimEnd", [S(text)]) => {
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                return Ok(S(text.trim_end().into()));
            }
            ("Lkotlin/text/StringsKt;", "trimStart", [S(text)]) => {
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                return Ok(S(text.trim_start().into()));
            }
            ("Lkotlin/text/StringsKt;", "trim", [S(text)]) => {
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                return Ok(S(text.trim().into()));
            }
            (
                "Landroid/preference/PreferenceManager;"
                | "Landroidx/preference/PreferenceManager;",
                "getDefaultSharedPreferences",
                [_],
            ) => {
                let package = self
                    .host
                    .and_then(|h| h.package_name())
                    .context("host package unavailable")?;
                ensure!(package.len() <= 240, "preference namespace");
                let prefs = self.alloc(crate::store::PREF)?;
                self.set(
                    &prefs,
                    "namespace",
                    S(format!("{package}_preferences").into()),
                )?;
                return Ok(prefs);
            }
            (
                "Landroid/content/Context;"
                | "Landroid/content/ContextWrapper;"
                | "Landroid/app/Application;",
                "getContentResolver",
                [_],
            ) => {
                return self.alloc("Landroid/content/ContentResolver;");
            }
            // There is no user-assigned device name in the guest. Let the APK
            // use its own fallback without exposing host settings or identity.
            ("Landroid/provider/Settings$Global;", "getString", [r, S(key)])
                if &**key == "device_name"
                    && &*self.get(r)?.class == "Landroid/content/ContentResolver;" =>
            {
                return Ok(N(0))
            }
            (
                "Landroid/content/Context;"
                | "Landroid/content/ContextWrapper;"
                | "Landroid/app/Application;",
                "getSharedPreferences",
                [_, S(name), N(0)],
            ) => {
                ensure!(name.len() <= 256, "preference namespace");
                let r = self.alloc(crate::store::PREF)?;
                self.set(&r, "namespace", S(name.clone()))?;
                return Ok(r);
            }
            (
                "Landroid/content/SharedPreferences;",
                "getString" | "getBoolean" | "getStringSet",
                [_, S(key), default],
            ) => {
                let Some(pref) = self.prefs.iter().find(|v| v["key"] == **key) else {
                    return Ok(default.clone());
                };
                if &*m.name == "getStringSet" {
                    let Some(values) = pref["multiSelectListPreference"]["values"].as_array()
                    else {
                        return Ok(default.clone());
                    };
                    ensure!(values.len() <= 256, "preference set limit");
                    let mut items = Vec::new();
                    for value in values {
                        let v = value.as_str().context("string preference")?;
                        self.bytes = self
                            .bytes
                            .checked_sub(v.len())
                            .context("preference limit")?;
                        let item = S(v.into());
                        if !items.contains(&item) {
                            items.push(item);
                        }
                    }
                    let result = self.alloc("Ljava/util/Set;")?;
                    self.edit(&result)?.items = items;
                    return Ok(result);
                }
                if &*m.name == "getBoolean" {
                    return Ok(pref["switchPreferenceCompat"]["value"]
                        .as_bool()
                        .or_else(|| pref["checkBoxPreference"]["value"].as_bool())
                        .map(|v| N(v as i64))
                        .unwrap_or_else(|| default.clone()));
                }
                if let Some(value) = ["editTextPreference", "listPreference"]
                    .iter()
                    .find_map(|&k| pref[k]["value"].as_str())
                    .or_else(|| {
                        let list = &pref["listPreference"];
                        let index = usize::try_from(list["valueIndex"].as_u64()?).ok()?;
                        list["entryValues"].get(index)?.as_str()
                    })
                {
                    self.bytes = self
                        .bytes
                        .checked_sub(value.len())
                        .context("preference limit")?;
                    return Ok(S(value.into()));
                }
                return Ok(default.clone());
            }
            ("Landroid/util/LruCache;", "<init>", [r, N(size)]) => {
                ensure!(*size > 0, "invalid cache size");
                self.set(r, "size", N((*size).min(64)))?
            }
            ("Landroid/util/LruCache;", "get", [r, k]) => {
                let items = &mut self.edit(r)?.items;
                if let Some(i) = items.as_chunks::<2>().0.iter().position(|p| p[0] == *k) {
                    let key = items.remove(2 * i);
                    let value = items.remove(2 * i);
                    items.push(key);
                    items.push(value.clone());
                    return Ok(value);
                }
                return Ok(N(0));
            }
            ("Landroid/util/LruCache;", "put", [r, k, v]) => {
                let cap = self
                    .get(r)?
                    .fields
                    .get("size")
                    .context("cache size")?
                    .num()? as usize;
                let items = &mut self.edit(r)?.items;
                let mut old = N(0);
                if let Some(i) = items.as_chunks::<2>().0.iter().position(|p| p[0] == *k) {
                    items.remove(2 * i);
                    old = items.remove(2 * i)
                }
                if items.len() == cap * 2 {
                    items.drain(..2);
                }
                items.extend_from_slice(&[k.clone(), v.clone()]);
                return Ok(old);
            }
            ("Lkotlin/text/StringsKt;", "trimIndent", [S(text)]) => {
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                let lines = text.lines().collect::<Vec<_>>();
                let margin = lines
                    .iter()
                    .filter(|s| !s.trim().is_empty())
                    .map(|s| s.chars().take_while(|c| c.is_whitespace()).count())
                    .min()
                    .unwrap_or_default();
                let value = lines
                    .iter()
                    .enumerate()
                    .filter(|(i, line)| {
                        !line.trim().is_empty() || (*i != 0 && i + 1 != lines.len())
                    })
                    .map(|(_, line)| line.chars().skip(margin).collect::<String>())
                    .collect::<Vec<_>>()
                    .join("\n");
                return Ok(S(value.into()));
            }
            ("Ljava/lang/Object;" | "Ljava/lang/Boolean;", "toString", [v])
                if matches!(v, R(_))
                    && matches!(
                        &*self.get(v)?.class,
                        "Ljava/lang/Integer;" | "Ljava/lang/Long;" | "Ljava/lang/Boolean;"
                    ) =>
            {
                let obj = self.get(v)?;
                let n = obj.fields.get("value").context("boxed number")?.num()?;
                return Ok(S(if &*obj.class == "Ljava/lang/Boolean;" {
                    (n != 0).to_string()
                } else {
                    n.to_string()
                }
                .into()));
            }
            ("Lkotlin/collections/ArraysKt;", "asList", [array]) => {
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = self.copy_items(array)?;
                return Ok(list);
            }
            (
                "Ljava/lang/Object;"
                | "Ljava/util/AbstractCollection;"
                | "Lorg/jsoup/select/Elements;",
                "toString",
                [r @ R(_)],
            ) if matches!(
                &*self.get(r)?.class,
                "Ljava/util/List;" | "Ljava/util/ArrayList;" | "Lorg/jsoup/select/Elements;"
            ) =>
            {
                let elements = &*self.get(r)?.class == "Lorg/jsoup/select/Elements;";
                let mut out = String::from(if elements { "" } else { "[" });
                for (index, v) in self.copy_items(r)?.into_iter().enumerate() {
                    if index > 0 {
                        out.push_str(if elements { "\n" } else { ", " });
                    }
                    if elements {
                        let value =
                            self.http_builtin("Lorg/jsoup/nodes/Element;", "outerHtml", &[v])?;
                        out.push_str(value.text()?);
                    } else if v == *r {
                        out.push_str("(this Collection)")
                    } else if v == N(0) {
                        out.push_str("null")
                    } else if let S(text) = v {
                        out.push_str(&text)
                    } else {
                        ensure!(
                            matches!(
                                &*self.get(&v)?.class,
                                "Ljava/lang/Integer;" | "Ljava/lang/Long;" | "Ljava/lang/Boolean;"
                            ),
                            "unsupported collection string item"
                        );
                        out.push_str(self.builtin(m, &[v], depth + 1)?.text()?);
                    }
                    ensure!(out.len() <= 262144, "collection text limit");
                }
                if !elements {
                    out.push(']')
                }
                self.bytes = self
                    .bytes
                    .checked_sub(out.len())
                    .context("collection text budget")?;
                return Ok(S(out.into()));
            }
            ("Ljava/lang/Object;", "toString", [S(text)]) => return Ok(S(text.clone())),
            (
                "Lkotlin/jvm/internal/Ref$BooleanRef;"
                | "Lkotlin/jvm/internal/Ref$ObjectRef;"
                | "Lkotlin/jvm/internal/Ref$FloatRef;"
                | "Lkotlin/jvm/internal/Ref$IntRef;",
                "<init>",
                [_],
            ) => (),
            ("Lkotlin/coroutines/jvm/internal/SuspendLambda;", "<init>", [r, _, c]) => {
                self.set(r, "completion", c.clone())?
            }
            ("Lkotlinx/coroutines/Dispatchers;", "getIO" | "getDefault" | "getMain", []) => {
                let d = self.alloc("Lkotlinx/coroutines/CoroutineDispatcher;")?;
                self.set(&d, "name", S(m.name.clone()))?;
                return Ok(d);
            }
            (
                "Lkotlinx/coroutines/BuildersKt;",
                "launch$default",
                [scope, _, N(0), block, _, _],
            ) => {
                ensure!(self.pending.is_none() && depth < 16, "nested launch");
                let job = self.alloc("Lkotlinx/coroutines/Job;")?;
                if let Some(queue) = self.cache.get("androidx.preference.changing").cloned() {
                    let jobs = &mut self.edit(&queue)?.items;
                    ensure!(jobs.len() < 96, "preference job limit");
                    jobs.extend([job.clone(), scope.clone(), block.clone()]);
                } else {
                    self.run_job(&job, scope, block, depth)?;
                }
                return Ok(job);
            }
            ("Lkotlinx/coroutines/Job;", "isCompleted" | "isCancelled" | "isActive", [job]) => {
                if self.get(job)?.fields.contains_key("supervisor") {
                    let cancelled = self.cancel.load(Ordering::Relaxed);
                    return Ok(N(((&*m.name == "isActive") != cancelled) as i64));
                }
                return Ok(N((&*m.name == "isCompleted"
                    || &*m.name == "isCancelled" && self.get(job)?.fields.contains_key("failure"))
                    as i64));
            }
            ("Lkotlinx/coroutines/CoroutineScopeKt;", "coroutineScope", [lambda, c])
            | ("Lkotlinx/coroutines/BuildersKt;", "withContext", [_, lambda, c]) => {
                let scope = self.alloc("Lkotlinx/coroutines/CoroutineScope;")?;
                if let [context, _, _] = args {
                    self.set(&scope, "context", context.clone())?;
                }
                let (unit, method) = self
                    .dex
                    .find(&self.get(lambda)?.class, "invoke")?
                    .context("missing coroutine body")?;
                return self.execute(unit, method, &[lambda.clone(), scope, c.clone()], depth + 1);
            }
            (
                "Lkotlinx/coroutines/BuildersKt;",
                "async$default",
                [scope, ctx, N(0), lambda, _, _],
            ) => {
                let scope = if ctx == &N(0) {
                    scope.clone()
                } else {
                    let s = self.alloc("Lkotlinx/coroutines/CoroutineScope;")?;
                    self.set(&s, "context", ctx.clone())?;
                    s
                };
                let d = self.alloc("Lkotlinx/coroutines/Deferred;")?;
                self.set(&d, "scope", scope.clone())?;
                self.set(&d, "lambda", lambda.clone())?;
                return Ok(d);
            }
            (
                "Lkotlinx/coroutines/CompletableDeferredKt;",
                "CompletableDeferred$default",
                [parent, N(mask), _],
            ) if *parent == N(0) || mask & 1 != 0 => {
                return self.alloc("Lkotlinx/coroutines/CompletableDeferred;")
            }
            (
                "Lkotlinx/coroutines/CompletableDeferred;",
                name @ ("complete" | "completeExceptionally"),
                [d, value],
            ) => {
                let fields = &self.get(d)?.fields;
                if fields.contains_key("result") || fields.contains_key("failure") {
                    return Ok(N(0));
                }
                self.set(
                    d,
                    if name == "complete" {
                        "result"
                    } else {
                        "failure"
                    },
                    value.clone(),
                )?;
                return Ok(N(1));
            }
            ("Lkotlinx/coroutines/CompletableDeferred;", "isCompleted", [d]) => {
                let fields = &self.get(d)?.fields;
                return Ok(N(
                    (fields.contains_key("result") || fields.contains_key("failure")) as i64,
                ));
            }
            ("Lkotlinx/coroutines/CompletableDeferred;", name @ ("await" | "join"), [d, _]) => {
                if self.get(d)?.fields.is_empty() {
                    self.dispatch_messages()?;
                }
                let fields = &self.get(d)?.fields;
                ensure!(
                    fields.contains_key("result") || fields.contains_key("failure"),
                    "deferred needs an external event"
                );
                if name == "join" {
                    return self.alloc("Lkotlin/Unit;");
                }
                return fields
                    .get("result")
                    .cloned()
                    .context("deferred completed exceptionally");
            }
            ("Lkotlin/collections/GroupingKt;", "eachCount", [group]) => {
                let class = self.get(group)?.class.clone();
                let (unit, method) = self
                    .dex
                    .find(&class, "sourceIterator")?
                    .context("missing sourceIterator")?;
                let it = self.execute(unit, method, std::slice::from_ref(group), depth + 1)?;
                let (unit, method) = self.dex.find(&class, "keyOf")?.context("missing keyOf")?;
                let source = self
                    .get(&it)?
                    .fields
                    .get("source")
                    .cloned()
                    .context("grouping iterator")?;
                let items = self.copy_items(&source)?;
                ensure!(items.len() <= self.room(4096), "grouping limit");
                let map = self.alloc("Ljava/util/LinkedHashMap;")?;
                for item in items {
                    self.steps = self.steps.checked_sub(1).context("grouping budget")?;
                    let key = self.execute(unit, method, &[group.clone(), item], depth + 1)?;
                    let pairs = &self.get(&map)?.items;
                    if let Some(pair) = pairs.as_chunks::<2>().0.iter().find(|pair| pair[0] == key)
                    {
                        let count = pair[1].clone();
                        let n = self.get(&count)?.fields["value"].num()?;
                        self.set(&count, "value", N(n + 1))?;
                    } else {
                        let count = self.alloc("Ljava/lang/Integer;")?;
                        self.set(&count, "value", N(1))?;
                        self.edit(&map)?.items.extend([key, count]);
                    }
                }
                return Ok(map);
            }
            ("Lkotlinx/coroutines/Deferred;", "await", [d, _]) => {
                return self.await_deferred(d, depth)
            }
            ("Lkotlinx/coroutines/AwaitKt;", "awaitAll", [tasks, _]) => {
                let out = self.alloc("Ljava/util/List;")?;
                ensure!(self.get(tasks)?.items.len() <= 128, "deferred limit");
                for d in self.copy_items(tasks)? {
                    let value = self.await_deferred(&d, depth)?;
                    self.edit(&out)?.items.push(value);
                }
                return Ok(out);
            }
            (
                "Leu/kanade/tachiyomi/source/model/SMangaUpdate;"
                | "Leu/kanade/tachiyomi/animesource/model/SAnimeEpisodeUpdate;"
                | "Leu/kanade/tachiyomi/animesource/model/SAnimeSeasonUpdate;",
                "<init>",
                [r, manga, chapters],
            ) => {
                self.set(r, "manga", manga.clone())?;
                self.set(r, "chapters", chapters.clone())?;
            }
            ("Lokhttp3/MediaType$Companion;", "get" | "toMediaTypeOrNull", [_, S(text)]) => {
                let ty = self.alloc("Lokhttp3/MediaType;")?;
                self.set(&ty, "value", S(text.clone()))?;
                return Ok(ty);
            }
            ("Ljava/net/URI;", "<init>", [r, S(uri)]) => {
                self.set(r, "uri", S(uri.clone()))?;
            }
            ("Ljava/net/URI;", "getHost" | "getPath" | "getQuery" | "getFragment", [r]) => {
                let raw = self.get(r)?.fields.get("uri").context("URI")?.text()?;
                let url = url::Url::parse("https://invalid.invalid/")?.join(raw)?;
                let part = match &*m.name {
                    "getHost" if raw.starts_with("//") || url::Url::parse(raw).is_ok() => {
                        url.host_str()
                    }
                    "getHost" => None,
                    "getPath" => Some(url.path()),
                    "getQuery" => url.query(),
                    _ => url.fragment(),
                };
                if let Some(text) = part {
                    self.bytes = self.bytes.checked_sub(text.len()).context("URI limit")?;
                    return Ok(S(text.into()));
                }
                return Ok(N(0));
            }
            ("Lorg/jsoup/nodes/Element;" | "Lorg/jsoup/nodes/Node;", "hasAttr", [r, S(key)]) => {
                return Ok(N(
                    self.get(r)?.fields.contains_key(format!("@{key}").as_str()) as i64,
                ))
            }
            (
                "Lkotlin/text/StringsKt;",
                "substringAfter$default"
                | "substringBefore$default"
                | "substringAfterLast$default"
                | "substringBeforeLast$default",
                [S(text), delim, fallback, N(_), _],
            )
            | (
                "Lkotlin/text/StringsKt;",
                "substringAfter" | "substringBefore" | "substringBeforeLast" | "substringAfterLast",
                [S(text), delim, fallback],
            ) => {
                let mask = if args.len() == 5 { args[3].num()? } else { 0 };
                let needle = match delim {
                    S(s) => s.to_string(),
                    N(n) => char::from_u32(*n as u32)
                        .context("bad delimiter")?
                        .to_string(),
                    _ => bail!("invalid delimiter"),
                };
                let part = match m.name.trim_end_matches("$default") {
                    "substringAfter" => text.split_once(&needle).map(|s| s.1),
                    "substringBefore" => text.split_once(&needle).map(|s| s.0),
                    "substringBeforeLast" => text.rsplit_once(&needle).map(|s| s.0),
                    _ => text.rsplit_once(&needle).map(|s| s.1),
                };
                if let Some(value) = part {
                    self.bytes = self.bytes.checked_sub(value.len()).context("text limit")?;
                    return Ok(S(value.into()));
                }
                return Ok(if mask & 2 != 0 {
                    S(text.clone())
                } else {
                    fallback.clone()
                });
            }
            ("Ljava/lang/Float;", "parseFloat", [S(text)]) => {
                let f = text.trim().parse::<f32>().context("invalid float")?;
                return Ok(N(f.to_bits() as i64));
            }
            ("Lkotlin/text/StringsKt;", "toDoubleOrNull", [S(text)]) => {
                let Ok(f) = text.trim().parse::<f64>() else {
                    return Ok(N(0));
                };
                let obj = self.alloc("Ljava/lang/Double;")?;
                self.set(&obj, "value", N(f.to_bits() as i64))?;
                return Ok(obj);
            }
            ("Lkotlin/text/StringsKt;", "toFloatOrNull", [S(text)]) => {
                let Ok(f) = text.trim().parse::<f32>() else {
                    return Ok(N(0));
                };
                let obj = self.alloc("Ljava/lang/Float;")?;
                self.set(&obj, "value", N(f.to_bits() as i64))?;
                return Ok(obj);
            }
            ("Ljava/lang/Double;", "valueOf", [value @ N(_), _]) => {
                let out = self.alloc("Ljava/lang/Double;")?;
                self.set(&out, "value", value.clone())?;
                return Ok(out);
            }
            ("Ljava/lang/Number;" | "Ljava/lang/Double;", "doubleValue", [r]) => {
                let boxed = self.get(r)?;
                let n = boxed.fields.get("value").context("number")?.num()?;
                return Ok(N(match &*boxed.class {
                    "Ljava/lang/Double;" => n,
                    "Ljava/lang/Float;" => (f32::from_bits(n as u32) as f64).to_bits() as i64,
                    _ => (n as f64).to_bits() as i64,
                }));
            }
            ("Ljava/lang/Number;" | "Ljava/lang/Float;", "floatValue", [r]) => {
                return self.get(r)?.fields.get("value").cloned().context("float")
            }
            ("Landroid/net/Uri;", "encode", [S(text)]) => {
                use std::fmt::Write;
                let mut encoded = String::new();
                for b in text.bytes() {
                    if b.is_ascii_alphanumeric() || b"_-!.~'()*".contains(&b) {
                        encoded.push(b as char)
                    } else {
                        write!(&mut encoded, "%{b:02X}")?
                    }
                }
                self.bytes = self
                    .bytes
                    .checked_sub(encoded.len())
                    .context("text limit")?;
                return Ok(S(encoded.into()));
            }
            (
                "Ljava/util/ArrayList;" | "Ljava/util/List;" | "Ljava/util/Collection;",
                "clear",
                [r],
            ) => self.edit(r)?.items.clear(),
            (
                "Lkotlinx/serialization/internal/PluginGeneratedSerialDescriptor;",
                "<init>",
                [r, S(name), serializer, N(size)],
            ) => {
                ensure!((0..=128).contains(size), "descriptor size");
                self.set(r, "serialName", S(name.clone()))?;
                self.set(r, "serializer", serializer.clone())?;
            }
            (
                "Lkotlinx/serialization/internal/PluginGeneratedSerialDescriptor;",
                "addElement",
                [r, S(key), N(optional)],
            ) => {
                let index = self.get(r)?.items.len();
                ensure!(index < 128, "descriptor size");
                if *optional != 0 {
                    let group = if index < 64 { "optional0" } else { "optional1" };
                    let mask = self.get(r)?.fields.get(group).unwrap_or(&N(0)).num()?;
                    self.set(r, group, N(mask | (1i64 << (index % 64))))?;
                }
                self.edit(r)?.items.push(S(key.clone()));
            }
            ("Lkotlin/collections/CollectionsKt;", "sorted" | "sortedDescending", [r]) => {
                let descending = &*m.name == "sortedDescending";
                let mut items = self.copy_items(r)?;
                let list = self.alloc("Ljava/util/List;")?;
                if items.iter().all(|v| matches!(v, S(_))) {
                    items.sort_by(|a, b| {
                        let order = a
                            .text()
                            .unwrap()
                            .encode_utf16()
                            .cmp(b.text().unwrap().encode_utf16());
                        if descending {
                            order.reverse()
                        } else {
                            order
                        }
                    })
                } else {
                    let mut keyed = items
                        .into_iter()
                        .map(|v| {
                            let n = self
                                .get(&v)?
                                .fields
                                .get("value")
                                .context("non-numeric sort")?
                                .num()?;
                            Ok((n, v))
                        })
                        .collect::<Result<Vec<_>>>()?;
                    if descending {
                        keyed.sort_by_key(|(k, _)| std::cmp::Reverse(*k))
                    } else {
                        keyed.sort_by_key(|(k, _)| *k)
                    };
                    items = keyed.into_iter().map(|(_, v)| v).collect();
                }
                self.edit(&list)?.items = items;
                return Ok(list);
            }
            ("Lkotlin/collections/CollectionsKt;", "chunked", [list, N(width)]) => {
                ensure!(*width > 0, "invalid chunk size");
                let out = self.alloc("Ljava/util/ArrayList;")?;
                for chunk in self.copy_items(list)?.chunks(*width as usize) {
                    let sub = self.alloc("Ljava/util/ArrayList;")?;
                    self.edit(&sub)?.items = chunk.to_vec();
                    self.edit(&out)?.items.push(sub);
                }
                return Ok(out);
            }
            ("Lkotlin/collections/CollectionsKt;", "flatten", [r]) => {
                let list = self.alloc("Ljava/util/ArrayList;")?;
                for item in self.copy_items(r)? {
                    let items = self.copy_items(&item)?;
                    ensure!(
                        self.get(&list)?.items.len() + items.len() <= self.room(4096),
                        "list size"
                    );
                    self.edit(&list)?.items.extend(items);
                }
                return Ok(list);
            }
            ("Lkotlin/collections/CollectionsKt;", "drop" | "take", [r, N(n)]) => {
                let offset = usize::try_from(*n)?;
                let list = self.alloc("Ljava/util/List;")?;
                let mut items = self.copy_items(r)?;
                if &*m.name == "take" {
                    items.truncate(offset)
                } else {
                    items.drain(..offset.min(items.len()));
                }
                self.edit(&list)?.items = items;
                return Ok(list);
            }
            ("Lkotlin/collections/CollectionsKt;", "takeLast", [r, N(n)]) => {
                let mut items = self.copy_items(r)?;
                items.drain(..items.len().saturating_sub(usize::try_from(*n)?));
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = items;
                return Ok(list);
            }
            (
                "Lkotlin/collections/CollectionsKt;" | "Lkotlin/ranges/RangesKt;",
                "reversed" | "asReversed",
                [r],
            ) => {
                let list = self.alloc(if class == "Lkotlin/ranges/RangesKt;" {
                    "Lkotlin/ranges/IntProgression;"
                } else {
                    "Ljava/util/List;"
                })?;
                self.edit(&list)?.items = self.get(r)?.items.iter().rev().cloned().collect();
                return Ok(list);
            }
            ("Ljava/lang/Long;", "valueOf", [N(n), _])
            | ("Lkotlin/coroutines/jvm/internal/Boxing;", "boxLong", [N(n), _]) => {
                let boxed = self.alloc("Ljava/lang/Long;")?;
                self.set(&boxed, "value", N(*n))?;
                return Ok(boxed);
            }
            ("Ljava/lang/Long;" | "Ljava/lang/Number;", "longValue", [r]) => {
                return self.get(r)?.fields.get("value").cloned().context("long")
            }
            ("Lkotlin/Result;", "isFailure-impl", [v]) => {
                return Ok(N(
                    (matches!(v, R(_)) && &*self.get(v)?.class == "Lkotlin/Result$Failure;") as i64,
                ))
            }
            (CHAPTER | EPISODE, "setMemo", [r, value]) => self.set(r, "setMemo", value.clone())?,
            ("Lkotlinx/serialization/json/JsonObject$Companion;", "serializer", [_]) => {
                return self.alloc("Lkotlinx/serialization/json/JsonObjectSerializer;")
            }
            ("Lkotlinx/serialization/json/JsonArray$Companion;", "serializer", [_]) => {
                return self.alloc("Lkotlinx/serialization/json/JsonArraySerializer;")
            }
            ("Lkotlinx/serialization/json/JsonArray;", "<init>", [r, values]) => {
                let items = self.copy_items(values)?;
                let data = items
                    .iter()
                    .map(|v| self.copy_json(v))
                    .collect::<Result<Vec<_>>>()?;
                self.serial
                    .insert(r.index()?, serde_json::Value::Array(data));
                self.edit(r)?.items = items;
            }
            ("Lkotlinx/serialization/json/JsonElement$Companion;", "serializer", [_]) => {
                return self.alloc("Lkotlinx/serialization/json/JsonElementSerializer;")
            }
            ("Ljava/math/BigDecimal;", "<init>", [r, S(text)]) => self.set(
                r,
                "decimal",
                S(crate::decimal::plain(text, None, false)?.into()),
            )?,
            ("Ljava/math/BigDecimal;", "<init>", [r, N(n)] | [r, N(n), _])
                if matches!(m.shorty.as_deref(), Some("VD" | "VI" | "VJ")) =>
            {
                let text = if m.shorty.as_deref() == Some("VD") {
                    f64::from_bits(*n as u64).to_string()
                } else {
                    n.to_string()
                };
                self.set(
                    r,
                    "decimal",
                    S(crate::decimal::plain(&text, None, false)?.into()),
                )?
            }
            ("Ljava/math/BigDecimal;", "<init>", [r, num, N(scale)])
                if self.class_tokens.get("Ljava/math/BigInteger;:ZERO") == Some(num) =>
            {
                self.set(
                    r,
                    "decimal",
                    S(crate::decimal::plain("0", Some(*scale), false)?.into()),
                )?
            }
            ("Ljava/math/BigDecimal;", "divide", [r, by, N(scale), mode])
                if self.class_tokens.get("Ljava/math/RoundingMode;:HALF_UP") == Some(mode) =>
            {
                let decimal = |v: &V| -> Result<&str> {
                    self.get(v)?
                        .fields
                        .get("decimal")
                        .context("missing decimal")?
                        .text()
                };
                let value = crate::decimal::divide(decimal(r)?, decimal(by)?, *scale)?;
                let result = self.alloc(class)?;
                self.set(&result, "decimal", S(value.into()))?;
                return Ok(result);
            }
            ("Ljava/math/BigDecimal;", "intValue", [r]) => {
                let text = self
                    .get(r)?
                    .fields
                    .get("decimal")
                    .context("missing decimal")?
                    .text()?;
                let whole = text.split('.').next().unwrap_or_default();
                return Ok(N(whole.parse::<i128>().context("decimal")? as i32 as i64));
            }
            (
                "Ljava/math/BigDecimal;",
                name @ ("setScale" | "toPlainString" | "stripTrailingZeros" | "signum"),
                [r, rest @ ..],
            ) => {
                let text = self
                    .get(r)?
                    .fields
                    .get("decimal")
                    .context("missing decimal")?
                    .text()?;
                let value = match (name, rest) {
                    ("toPlainString", []) => return Ok(S(text.into())),
                    ("signum", []) => {
                        return Ok(N(if text.starts_with('-') {
                            -1
                        } else {
                            i64::from(text.contains(['1', '2', '3', '4', '5', '6', '7', '8', '9']))
                        }))
                    }
                    ("stripTrailingZeros", []) => crate::decimal::plain(text, None, true)?,
                    ("setScale", [N(scale), mode])
                        if self.class_tokens.get("Ljava/math/RoundingMode;:HALF_UP")
                            == Some(mode) =>
                    {
                        crate::decimal::plain(text, Some(*scale), false)?
                    }
                    _ => bail!("unsupported decimal operation"),
                };
                let result = self.alloc(class)?;
                self.set(&result, "decimal", S(value.into()))?;
                return Ok(result);
            }
            ("Ljava/lang/Math;", "abs" | "ceil" | "floor", [N(n), _])
                if m.shorty.as_deref() == Some("DD") =>
            {
                let v = f64::from_bits(*n as u64);
                return Ok(N(match &*m.name {
                    "abs" => v.abs(),
                    "ceil" => v.ceil(),
                    _ => v.floor(),
                }
                .to_bits() as i64));
            }
            ("Ljava/lang/Math;", "min", [N(a), _, N(b), _])
                if m.shorty.as_deref() == Some("JJJ") =>
            {
                return Ok(N(*a.min(b)))
            }
            ("Ljava/lang/Math;", "min", [N(a), N(b)]) => return Ok(N(*a.min(b))),
            ("Ljava/lang/Math;", "max", [N(a), N(b)])
                if m.shorty.as_deref().is_none_or(|s| s == "III") =>
            {
                return Ok(N(*a.max(b)))
            }
            ("Ljava/lang/Math;", "max", [N(a), _, N(b), _])
                if m.shorty.as_deref() == Some("JJJ") =>
            {
                return Ok(N(*a.max(b)))
            }
            ("Lkotlin/sequences/SequencesKt;", "lastOrNull", [r]) => {
                return Ok(self.get(r)?.items.last().cloned().unwrap_or(N(0)))
            }
            ("Lkotlin/text/MatchResult;", "getValue", [r]) => {
                return self.get(r)?.items.first().cloned().context("empty match")
            }
            ("Lokhttp3/Interceptor$Chain;", "call", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("call")
                    .cloned()
                    .context("missing chain call")
            }
            ("Lokhttp3/Call;", "isCanceled", [_]) => {
                return Ok(N(self.cancel.load(Ordering::Relaxed) as i64))
            }
            (
                "Ljava/util/List;" | "Ljava/util/ArrayList;" | "Ljava/util/AbstractList;",
                "subList",
                [r, N(from), N(to)],
            ) => {
                let values = self
                    .get(r)?
                    .items
                    .get(*from as usize..*to as usize)
                    .context("invalid sublist")?
                    .to_vec();
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = values;
                return Ok(list);
            }
            ("Lkotlin/collections/CollectionsKt;", "listOfNotNull", [r]) => {
                let list = self.alloc("Ljava/util/List;")?;
                if matches!(r, R(_)) && self.get(r)?.class.starts_with('[') {
                    self.edit(&list)?.items = self
                        .get(r)?
                        .items
                        .iter()
                        .filter(|v| **v != N(0))
                        .cloned()
                        .collect();
                } else if r != &N(0) {
                    self.edit(&list)?.items.push(r.clone());
                }
                return Ok(list);
            }
            ("Lkotlin/ranges/IntRange;", "<init>", [r, N(from), N(to)]) => {
                ensure!(to.saturating_sub(*from) < 256, "range limit");
                for n in *from..=*to {
                    let obj = self.alloc("Ljava/lang/Integer;")?;
                    self.set(&obj, "value", N(n))?;
                    self.edit(r)?.items.push(obj);
                }
            }
            ("Lkotlin/collections/CollectionsKt;", "lastOrNull", [r]) => {
                return Ok(self.get(r)?.items.last().cloned().unwrap_or(N(0)))
            }
            ("Lkotlin/collections/CollectionsKt;", "firstOrNull", [r]) => {
                return Ok(self.get(r)?.items.first().cloned().unwrap_or(N(0)))
            }
            ("Landroid/os/SystemClock;", "elapsedRealtime", []) => {
                return Ok(N(self.clock() / 1_000_000));
            }
            ("Ljava/util/ArrayDeque;" | "Lkotlin/collections/ArrayDeque;", "size", [r]) => {
                return Ok(N(self.get(r)?.items.len() as i64))
            }
            ("Ljava/util/ArrayDeque;" | "Lkotlin/collections/ArrayDeque;", "addLast", [r, v]) => {
                ensure!(self.get(r)?.items.len() < 256, "queue limit");
                self.edit(r)?.items.push(v.clone());
            }
            ("Ljava/util/ArrayDeque;" | "Lkotlin/collections/ArrayDeque;", "removeFirst", [r]) => {
                ensure!(!self.get(r)?.items.is_empty(), "empty queue");
                return Ok(self.edit(r)?.items.remove(0));
            }
            ("Lkotlin/time/Duration;", "box-impl", [N(n), _]) => {
                let r = self.alloc(class)?;
                self.set(&r, "value", N(*n))?;
                return Ok(r);
            }
            ("Lkotlin/time/Duration;", "unbox-impl", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("value")
                    .cloned()
                    .context("duration")
            }
            ("Lkotlin/time/Duration;", "minus-LRDsOJo", [N(a), _, N(b), _]) => {
                return Ok(N(a.checked_sub(*b).context("duration overflow")?))
            }
            ("Lkotlin/time/Duration;", "compareTo-LRDsOJo", [N(a), _, N(b), _]) => {
                return Ok(N(a.cmp(b) as i64))
            }
            ("Lkotlin/time/Duration;", "equals-impl0", [N(a), _, N(b), _]) => {
                return Ok(N((a == b) as i64))
            }
            ("Lkotlin/time/Duration;", "getInWholeMilliseconds-impl", [N(n), _]) => {
                return Ok(N(if n & 1 == 0 { n / 2_000_000 } else { n >> 1 }))
            }
            ("Lkotlin/time/Duration;", "getInWholeNanoseconds-impl", [N(n), _]) => {
                return Ok(N(n / 2))
            }
            ("Lkotlin/comparisons/ComparisonsKt;", "maxOf", [_, _, _]) => {
                let mut best = (i64::MIN, N(0));
                for item in args {
                    let n = self
                        .get(item)?
                        .fields
                        .get("value")
                        .context("comparable")?
                        .num()?;
                    if n >= best.0 {
                        best = (n, item.clone())
                    }
                }
                return Ok(best.1);
            }
            ("Ljava/text/SimpleDateFormat;", "<init>", [r, S(pattern)] | [r, S(pattern), _]) => {
                self.set(r, "pattern", S(pattern.clone()))?
            }
            ("Ljava/text/ParsePosition;", "<init>", [_, N(0)]) => (),
            ("Ljava/util/TimeZone;", "getTimeZone", [S(name)]) => {
                let zone = self.alloc(class)?;
                self.set(&zone, "id", S(name.clone()))?;
                return Ok(zone);
            }
            ("Ljava/text/DateFormat;", "setTimeZone", [r, zone]) => {
                self.set(r, "zone", zone.clone())?
            }
            ("Ljava/text/DateFormat;" | "Ljava/text/SimpleDateFormat;", "format", [r, date]) => {
                let pattern = self
                    .get(r)?
                    .fields
                    .get("pattern")
                    .context("date pattern")?
                    .text()?;
                let fmt = match pattern {
                    "yyyy-MM" => "%Y-%m",
                    "yyyy-MM-dd" => "%Y-%m-%d",
                    "yyyy-MM-dd'T'HH:mm:ss" => "%Y-%m-%dT%H:%M:%S",
                    "MMMM d, yyyy" => "%B %-d, %Y",
                    "E, d MMM yyyy HH:mm:ss 'GMT'" => "%a, %-d %b %Y %H:%M:%S GMT",
                    _ => &date_pattern(pattern)?,
                };
                let ms = self
                    .get(date)?
                    .fields
                    .get("ms")
                    .context("timestamp")?
                    .num()?;
                let ms = ms + zone_shift(&self.format_zone(r)?, ms, false);
                let out = chrono::DateTime::from_timestamp_millis(ms)
                    .context("date range")?
                    .format(fmt)
                    .to_string();
                self.bytes = self.bytes.checked_sub(out.len()).context("date limit")?;
                return Ok(S(out.into()));
            }
            (
                "Ljava/text/DateFormat;" | "Ljava/text/SimpleDateFormat;",
                "parse",
                [r, S(text), ..],
            ) => {
                let pattern = self
                    .get(r)?
                    .fields
                    .get("pattern")
                    .context("date pattern")?
                    .text()?;
                let date = match pattern {
                    "yyyy-MM-dd'T'HH:mm:ssZ" => {
                        chrono::DateTime::parse_from_rfc3339(text).map(|v| v.timestamp_millis())
                    }
                    "yyyy-MM-dd'T'HH:mm:ss" => {
                        chrono::NaiveDateTime::parse_from_str(text, "%Y-%m-%dT%H:%M:%S")
                            .map(|v| v.and_utc().timestamp_millis())
                    }
                    "yyyy-MM-dd'T'HH:mm:ss.SSSSSSS" => {
                        // Java reads the whole fraction as a millisecond count.
                        let (base, fraction) = text.split_once('.').unwrap_or((text, ""));
                        let digits = fraction
                            .bytes()
                            .take_while(u8::is_ascii_digit)
                            .take(9)
                            .fold(0i64, |n, b| n * 10 + i64::from(b - b'0'));
                        chrono::NaiveDateTime::parse_from_str(base, "%Y-%m-%dT%H:%M:%S")
                            .map(|v| v.and_utc().timestamp_millis() + digits)
                    }
                    "MMMM d, yyyy" | "yyyy-MM-dd" => {
                        let fmt = if pattern == "yyyy-MM-dd" {
                            "%Y-%m-%d"
                        } else {
                            "%B %e, %Y"
                        };
                        chrono::NaiveDate::parse_from_str(text, fmt).map(|v| {
                            v.and_time(chrono::NaiveTime::MIN)
                                .and_utc()
                                .timestamp_millis()
                        })
                    }
                    "E, dd MMM yyyy HH:mm:ss Z" | "E, d MMM yyyy HH:mm:ss 'GMT'" => {
                        chrono::DateTime::parse_from_rfc2822(text).map(|v| v.timestamp_millis())
                    }
                    _ => {
                        let Some(ms) = parse_date(text, &date_pattern(pattern)?) else {
                            return Ok(N(0));
                        };
                        Ok(ms)
                    }
                };
                let Ok(mut ms) = date else { return Ok(N(0)) };
                if !has_offset(pattern) {
                    ms -= zone_shift(&self.format_zone(r)?, ms, true);
                }
                let d = self.alloc("Ljava/util/Date;")?;
                self.set(&d, "ms", N(ms))?;
                return Ok(d);
            }
            ("Lkotlin/sequences/SequencesKt;", "sequenceOf" | "toList", [r]) => {
                return Ok(r.clone())
            }
            ("Lkotlin/sequences/SequencesKt;", "map", [r, block]) => {
                let (unit, method) = self
                    .dex
                    .find(&self.get(block)?.class, "invoke")?
                    .context("missing transform")?;
                let out = self.alloc("Lkotlin/sequences/Sequence;")?;
                for value in self.copy_items(r)? {
                    let item = self.execute(unit, method, &[block.clone(), value], depth + 1)?;
                    self.edit(&out)?.items.push(item);
                }
                return Ok(out);
            }
            ("Lkotlin/sequences/SequencesKt;", "filter" | "filterNot", [r, block]) => {
                let (unit, method) = self
                    .dex
                    .find(&self.get(block)?.class, "invoke")?
                    .context("missing predicate")?;
                let keep = &*m.name == "filter";
                let out = self.alloc("Lkotlin/sequences/Sequence;")?;
                for value in self.copy_items(r)? {
                    let verdict =
                        self.execute(unit, method, &[block.clone(), value.clone()], depth + 1)?;
                    let fields = &self.get(&verdict)?.fields;
                    let yes = fields
                        .get("value")
                        .cloned()
                        .unwrap_or(N((fields.get("name") == Some(&S("TRUE".into()))) as i64))
                        .num()?
                        != 0;
                    if yes == keep {
                        self.edit(&out)?.items.push(value);
                    }
                }
                return Ok(out);
            }
            ("Lkotlin/jvm/internal/SpreadBuilder;", "<init>", [_, N(_)]) => (),
            ("Lkotlin/jvm/internal/SpreadBuilder;", "add", [r, v]) => {
                ensure!(self.get(r)?.items.len() < 256, "spread limit");
                self.edit(r)?.items.push(v.clone())
            }
            ("Lkotlin/jvm/internal/SpreadBuilder;", "addSpread", [r, array]) => {
                let more = self.copy_items(array)?;
                ensure!(self.get(r)?.items.len() + more.len() <= 256, "spread limit");
                self.edit(r)?.items.extend(more)
            }
            ("Lkotlin/jvm/internal/SpreadBuilder;", "size", [r]) => {
                return Ok(N(self.get(r)?.items.len() as i64))
            }
            ("Lkotlin/jvm/internal/SpreadBuilder;", "toArray", [r, array]) => {
                let out = self.alloc(&self.get(array)?.class.clone())?;
                self.edit(&out)?.items = self.copy_items(r)?;
                return Ok(out);
            }
            ("Ljava/util/Date;", "<init>", [r] | [r, N(_), _]) => {
                let ms = match args {
                    [_, N(ms), _] => *ms,
                    _ => std::time::SystemTime::now()
                        .duration_since(std::time::UNIX_EPOCH)?
                        .as_millis() as i64,
                };
                self.set(r, "ms", N(ms))?;
            }
            ("Ljava/util/Date;", "getTime", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("ms")
                    .cloned()
                    .context("invalid date")
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/AnimeFilter$Header;"
                | "Leu/kanade/tachiyomi/source/model/Filter$Header;",
                "<init>",
                [r, S(name)],
            ) => {
                self.set(r, "name", S(name.clone()))?;
                self.set(r, "kind", S("Header;".into()))?;
                self.set(r, "value", N(0))?
            }
            ("Lkotlin/text/StringsKt;", "removePrefix", [S(text), S(prefix)]) => {
                let out = text.strip_prefix(&**prefix).unwrap_or(text);
                self.bytes = self.bytes.checked_sub(out.len()).context("text limit")?;
                return Ok(S(out.into()));
            }
            ("Ljava/lang/System;", "nanoTime", []) => {
                return Ok(N(self.clock()));
            }
            ("Lkotlin/text/StringsKt;", "take" | "drop", [S(text), N(count)]) => {
                let n = usize::try_from(*count).context("negative character count")?;
                self.bytes = self
                    .bytes
                    .checked_sub(text.len() * 3)
                    .context("text limit")?;
                let units = text.encode_utf16();
                let part: Vec<_> = if &*m.name == "take" {
                    units.take(n).collect()
                } else {
                    units.skip(n).collect()
                };
                return Ok(S(String::from_utf16_lossy(&part).into()));
            }
            ("Ljava/lang/String;", "substring", [S(text), N(start), end @ ..]) => {
                let units: Vec<_> = text.encode_utf16().collect();
                let stop = if let Some(last) = end.first() {
                    last.num()? as usize
                } else {
                    units.len()
                };
                let out = String::from_utf16(
                    units
                        .get(*start as usize..stop)
                        .context("substring bounds")?,
                )?;
                self.bytes = self.bytes.checked_sub(out.len()).context("text limit")?;
                return Ok(S(out.into()));
            }
            ("Lkotlin/text/StringsKt;", "startsWith" | "endsWith", [S(text), N(ch), N(ignore)])
            | (
                "Lkotlin/text/StringsKt;",
                "startsWith$default" | "endsWith$default",
                [S(text), N(ch), N(ignore), _, _],
            ) if matches!(m.shorty.as_deref(), Some("ZLCZ" | "ZLCZIL")) => {
                let ignore = *ignore != 0 && !matches!(args.get(3), Some(N(mask)) if mask & 2 != 0);
                let edge = if m.name.starts_with("starts") {
                    text.encode_utf16().next()
                } else {
                    text.chars()
                        .next_back()
                        .map(|c| *c.encode_utf16(&mut [0; 2]).last().unwrap())
                };
                let matches = edge.is_some_and(|unit| {
                    unit == *ch as u16 || ignore && matches!(
                        (char::from_u32(unit.into()), char::from_u32(*ch as u16 as u32)),
                        (Some(a), Some(b)) if a.to_uppercase().eq(b.to_uppercase()) || a.to_lowercase().eq(b.to_lowercase())
                    )
                });
                return Ok(N(matches as i64));
            }
            (
                "Lkotlin/text/StringsKt;",
                "startsWith" | "endsWith",
                [S(text), S(lit), N(ignore)],
            )
            | (
                "Lkotlin/text/StringsKt;",
                "startsWith$default" | "endsWith$default",
                [S(text), S(lit), N(ignore), _, _],
            ) => {
                let cmp = |s: &str, v: &str| {
                    if m.name.starts_with("starts") {
                        s.starts_with(v)
                    } else {
                        s.ends_with(v)
                    }
                };
                return Ok(N(
                    if *ignore == 0 || matches!(args.get(3), Some(N(mask)) if mask & 2 != 0) {
                        cmp(text, lit)
                    } else {
                        cmp(&text.to_lowercase(), &lit.to_lowercase())
                    } as i64,
                ));
            }
            (EPISODE, "getEpisode_number", [r]) => {
                return Ok(self
                    .get(r)?
                    .fields
                    .get("episode_number")
                    .cloned()
                    .unwrap_or(N((-1f32).to_bits() as i64)))
            }
            (ANIME | HTTP | PARSED | PARSED_ANIME, "setUrlWithoutDomain", [_, model, S(link)]) => {
                let url = if let Ok(parsed) = url::Url::parse(link) {
                    let path =
                        percent_encoding::percent_decode_str(&parsed[url::Position::BeforePath..])
                            .decode_utf8_lossy();
                    ensure!(!path.chars().any(char::is_control), "invalid URL");
                    self.bytes = self.bytes.checked_sub(path.len()).context("URL limit")?;
                    S(path.into_owned().into())
                } else {
                    S(link.clone())
                };
                self.set(model, "url", url)?;
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/Hoster;",
                "<init>",
                [r, url, name, list, data, lazy, tail @ ..],
            ) => {
                let memo = match tail {
                    [] | [N(_), N(0)] => &N(0),
                    [v] | [v, N(_), N(0)] => v,
                    _ => bail!("unsupported hoster arguments"),
                };
                for (k, v) in [
                    ("getMemo", memo),
                    ("getHosterUrl", url),
                    ("getHosterName", name),
                    ("getVideoList", list),
                    ("getInternalData", data),
                    ("getLazy", lazy),
                ] {
                    self.set(r, k, v.clone())?;
                }
            }
            ("Leu/kanade/tachiyomi/animesource/model/Hoster;", name, [r])
                if name.starts_with("get") =>
            {
                return self
                    .get(r)?
                    .fields
                    .get(name)
                    .cloned()
                    .context("hoster property")
            }
            (
                "Lkotlin/collections/CollectionsKt;" | "Lkotlin/sequences/SequencesKt;",
                "distinct",
                [r],
            ) => {
                let list = self.alloc("Ljava/util/List;")?;
                for v in self.copy_items(r)? {
                    if !self.get(&list)?.items.contains(&v) {
                        self.edit(&list)?.items.push(v)
                    }
                }
                return Ok(list);
            }

            ("Lkotlin/collections/CollectionsKt;", "sortedWith", [r, comparator]) => {
                // A comparator the platform supplies has no code in the package.
                let guest = self.dex.find(&self.get(comparator)?.class, "compare")?;
                let mut items = self.copy_items(r)?;
                ensure!(items.len() <= self.room(4096), "sort limit");
                items = match guest {
                    Some((unit, method)) => {
                        self.sort_guest(unit, method, comparator, &items, depth)?
                    }
                    None => sorted(&items, |a, b| {
                        Ok(self.host_compare(comparator, a, b)?.cmp(&0))
                    })?,
                };
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = items;
                return Ok(list);
            }
            ("Ljava/lang/Float;", "compare", [N(a), N(b)]) => {
                return Ok(N(float_cmp(*a, *b) as i64))
            }
            ("Ljava/lang/Float;", "valueOf", [v]) => {
                let r = self.alloc(class)?;
                self.set(&r, "value", v.clone())?;
                return Ok(r);
            }
            ("Lkotlin/comparisons/ComparisonsKt;", "compareValues", [a, b]) => {
                return Ok(N(self.compare_values(a, b)?))
            }
            ("Lkotlin/comparisons/ComparisonsKt;", "compareBy", [selectors]) => {
                let by = self.alloc(COMPARE_BY)?;
                self.edit(&by)?.items = if self.get(selectors)?.class.starts_with('[') {
                    self.copy_items(selectors)?
                } else {
                    vec![selectors.clone()]
                };
                return Ok(by);
            }
            ("Ljava/util/Comparator;", "compare", [comparator, a, b]) => {
                return Ok(N(self.host_compare(comparator, a, b)?))
            }
            ("Ljava/lang/UnsupportedOperationException;", "<init>", [r, S(msg)]) => {
                *self.edit(r)?.buffer = msg.to_string()
            }
            ("Lokhttp3/Headers;", "newBuilder", [r]) => {
                let b = self.alloc("Lokhttp3/Headers$Builder;")?;
                self.edit(&b)?.fields = self.get(r)?.fields.clone();
                return Ok(b);
            }
            ("Lorg/jsoup/nodes/Element;", "id", [r]) => {
                return Ok(self
                    .get(r)?
                    .fields
                    .get("@id")
                    .cloned()
                    .unwrap_or(S("".into())))
            }
            ("Lokhttp3/OkHttpClient$Builder;", "cookieJar", [r, jar]) => {
                self.set(r, "cookieJar", jar.clone())?;
                return Ok(r.clone());
            }
            ("Ljava/lang/String;", "toLowerCase" | "toUpperCase", [S(text), ..]) => {
                let result = if &*m.name == "toLowerCase" {
                    text.to_lowercase()
                } else {
                    text.to_uppercase()
                };
                self.bytes = self.bytes.checked_sub(result.len()).context("text limit")?;
                return Ok(S(result.into()));
            }
            ("Lokhttp3/OkHttpClient$Builder;", "retryOnConnectionFailure", [r, _]) => {
                return Ok(r.clone())
            }
            ("Lokhttp3/OkHttpClient$Builder;", "followRedirects", [r, v]) => {
                self.set(r, "followRedirects", v.clone())?;
                return Ok(r.clone());
            }
            ("Lkotlin/text/StringsKt;", "removeSuffix", [S(text), S(suffix)]) => {
                let out = text.strip_suffix(&**suffix).unwrap_or(text);
                self.bytes = self.bytes.checked_sub(out.len()).context("text limit")?;
                return Ok(S(out.into()));
            }
            (EPISODE, "getScanlator" | "getName" | "getPreview_url" | "getSummary", [r]) => {
                let key = m.name[3..4].to_lowercase() + &m.name[4..];
                return Ok(self
                    .get(r)?
                    .fields
                    .get(key.as_str())
                    .cloned()
                    .unwrap_or(N(0)));
            }
            (
                "Lkotlin/collections/CollectionsKt;" | "Ljava/util/List;" | "Ljava/util/ArrayList;",
                "indexOf",
                [r, value],
            ) => {
                return Ok(N(self
                    .get(r)?
                    .items
                    .iter()
                    .position(|v| v == value)
                    .map_or(-1, |i| i as i64)))
            }
            (
                "Lkotlin/jvm/internal/FunctionReferenceImpl;",
                "<init>",
                [r, N(arity), receiver, owner, S(name), S(signature), N(flags)],
            ) => {
                self.set(r, "arity", N(*arity))?;
                self.set(
                    r,
                    "Lkotlin/jvm/internal/FunctionReferenceImpl;:receiver",
                    receiver.clone(),
                )?;
                self.set(r, "owner", owner.clone())?;
                self.set(r, "name", S(name.clone()))?;
                self.set(r, "signature", S(signature.clone()))?;
                self.set(r, "flags", N(*flags))?;
            }
            ("Lkotlin/jvm/internal/Lambda;", "<init>", [r, N(arity)]) => {
                self.set(r, "arity", N(*arity))?
            }
            (
                "Lkotlin/text/StringsKt;",
                "split$default",
                [S(text), delims, N(0), N(limit), _, _],
            ) => {
                let ds = self
                    .get(delims)?
                    .items
                    .iter()
                    .map(|v| match v {
                        S(d) => Ok(d.clone()),
                        N(c) => Ok(char::from_u32(*c as u32)
                            .context("bad delimiter")?
                            .to_string()
                            .into()),
                        _ => bail!("bad delimiter"),
                    })
                    .collect::<Result<Vec<Arc<str>>>>()?;
                ensure!(
                    ds.len() <= 64 && *limit >= 0 && ds.iter().all(|s| !s.is_empty()),
                    "invalid split"
                );
                let mut parts = vec![];
                let mut start = 0;
                let mut total = 0;
                for (pos, _) in text.char_indices() {
                    if pos < start {
                        continue;
                    }
                    if *limit != 0 && parts.len() + 1 >= *limit as usize {
                        break;
                    }
                    let Some(d) = ds.iter().find(|d| {
                        total += d.len();
                        text[pos..].starts_with(&***d)
                    }) else {
                        ensure!(total <= 8 << 20, "split budget");
                        continue;
                    };
                    ensure!(
                        parts.len() < self.room(4096) && total <= 8 << 20,
                        "split budget"
                    );
                    parts.push(S(text[start..pos].into()));
                    start = pos + d.len();
                }
                parts.push(S(text[start..].into()));
                ensure!(parts.len() <= self.room(4096), "split size");
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = parts;
                return Ok(list);
            }
            (
                "Lkotlin/collections/CollectionsKt;" | "Lkotlin/collections/ArraysKt;",
                "first",
                [r],
            ) => return self.get(r)?.items.first().cloned().context("empty list"),
            ("Landroid/util/Log;", "v" | "d" | "i" | "w" | "e", _) => return Ok(N(0)),
            ("Lkotlin/collections/CollectionsKt;", "asSequence", [r])
            | ("Ljava/util/Collections;", "synchronizedSet" | "synchronizedList", [r]) => {
                return Ok(r.clone())
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/AnimesPage;",
                "getAnimes" | "getHasNextPage",
                [r],
            ) => {
                let key = if &*m.name == "getAnimes" {
                    "animes"
                } else {
                    "hasNextPage"
                };
                return self.get(r)?.fields.get(key).cloned().context("page field");
            }
            ("Lkotlin/Triple;", "<init>", [r, a, b, c]) => {
                self.set(r, "getFirst", a.clone())?;
                self.set(r, "getSecond", b.clone())?;
                self.set(r, "getThird", c.clone())?
            }
            (
                "Lkotlin/Triple;",
                "getFirst" | "getSecond" | "getThird" | "component1" | "component2" | "component3",
                [r],
            ) => {
                let key = match &*m.name {
                    "component1" => "getFirst",
                    "component2" => "getSecond",
                    "component3" => "getThird",
                    name => name,
                };
                return self
                    .get(r)?
                    .fields
                    .get(key)
                    .cloned()
                    .context("triple field");
            }
            (
                "Leu/kanade/tachiyomi/animesource/model/Hoster$Companion;",
                "toHosterList",
                [_, videos],
            ) => {
                let hoster = self.alloc("Leu/kanade/tachiyomi/animesource/model/Hoster;")?;
                self.set(&hoster, "getVideoList", videos.clone())?;
                self.set(&hoster, "getHosterName", S("".into()))?;
                self.set(&hoster, "getHosterUrl", S("".into()))?;
                self.set(&hoster, "getLazy", N(0))?;
                self.set(&hoster, "getInternalData", N(0))?;
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items.push(hoster);
                return Ok(list);
            }
            ("Lokhttp3/HttpUrl;", "username" | "password", [r]) => {
                let u = url::Url::parse(self.get(r)?.fields.get("url").context("url")?.text()?)?;
                ensure!(
                    u.username().is_empty() && u.password().is_none(),
                    "URL credentials unsupported"
                );
                return Ok(S("".into()));
            }
            ("Lkotlin/collections/CollectionsKt;", "getIndices", [list]) => {
                let range = self.alloc("Lkotlin/ranges/IntRange;")?;
                for i in 0..self.get(list)?.items.len() {
                    let boxed = self.alloc("Ljava/lang/Integer;")?;
                    self.set(&boxed, "value", N(i as i64))?;
                    self.edit(&range)?.items.push(boxed);
                }
                return Ok(range);
            }
            ("Ljava/lang/Object;" | "Ljava/lang/StringBuilder;", "<init>", [_]) => (),
            ("Ljava/lang/StringBuilder;", "<init>", [r, N(capacity)])
                if m.shorty.as_deref() == Some("VI") =>
            {
                // Capacity is a hint. Charge individual appends as they grow the buffer.
                ensure!(*capacity >= 0, "negative capacity");
                self.edit(r)?.buffer.clear();
            }
            ("Ljava/lang/StringBuilder;", "insert", [r, N(at), N(c)])
                if m.shorty.as_deref() == Some("LIC") =>
            {
                let ch = char::from_u32(*c as u32).context("invalid character")?;
                let text = &mut self.edit(r)?.buffer;
                let mut left = usize::try_from(*at)?;
                let mut place = 0;
                for c in text.chars() {
                    if left == 0 {
                        break;
                    }
                    left = left.checked_sub(c.len_utf16()).context("text index")?;
                    place += c.len_utf8();
                }
                ensure!(left == 0, "text index");
                text.insert(place, ch);
                return Ok(r.clone());
            }
            (
                "Ljava/lang/StringBuilder;" | "Ljava/lang/Appendable;",
                "append",
                [r, v] | [r, v, _],
            ) => {
                let value = match v {
                    S(s) => s.to_string(),
                    N(n) => format_scalar(*n)?,
                    R(_) if matches!(
                        &*self.get(v)?.class,
                        "Ljava/lang/Integer;" | "Ljava/lang/Long;"
                    ) =>
                    {
                        self.get(v)?
                            .fields
                            .get("value")
                            .context("number")?
                            .num()?
                            .to_string()
                    }
                    R(_) if self.dex.derives(&self.get(v)?.class, "Ljava/lang/Enum;") => {
                        if let Some((unit, f)) = self.dex.find(&self.get(v)?.class, "toString")? {
                            self.execute(unit, f, std::slice::from_ref(v), depth + 1)?
                                .text()?
                                .to_owned()
                        } else {
                            self.get(v)?
                                .fields
                                .get("name")
                                .context("enum name")?
                                .text()?
                                .to_owned()
                        }
                    }
                    R(_) if &*self.get(v)?.class == "Lokhttp3/HttpUrl;" => self
                        .get(v)?
                        .fields
                        .get("url")
                        .context("URL")?
                        .text()?
                        .to_owned(),
                    R(_) if &*self.get(v)?.class == "Ljava/lang/Float;" => {
                        let bits = self.get(v)?.fields.get("value").context("number")?.num()?;
                        format!("{:?}", f32::from_bits(bits as u32))
                    }
                    R(_) => bail!("unsupported append {}", self.get(v)?.class),
                };
                self.bytes = self.bytes.checked_sub(value.len()).context("text limit")?;
                let limit = self.room(16384);
                let buf = &mut self.edit(r)?.buffer;
                ensure!(buf.len() + value.len() <= limit, "string limit");
                buf.push_str(&value);
                return Ok(r.clone());
            }
            ("Ljava/lang/StringBuilder;", "toString", [r]) => {
                self.bytes = self
                    .bytes
                    .checked_sub(self.get(r)?.buffer.len())
                    .context("text limit")?;
                return Ok(S(self.get(r)?.buffer.as_str().into()));
            }
            ("Ljava/util/NoSuchElementException;", "<init>", [r]) => self.edit(r)?.buffer.clear(),
            (
                "Ljava/lang/IllegalArgumentException;"
                | "Ljava/util/NoSuchElementException;"
                | "Ljava/lang/Exception;"
                | "Ljava/io/IOException;",
                "<init>",
                [r, S(msg)],
            ) => {
                self.bytes = self.bytes.checked_sub(msg.len()).context("text limit")?;
                *self.edit(r)?.buffer = msg.to_string()
            }
            (
                "Lkotlin/jvm/internal/Intrinsics;",
                "checkNotNullParameter" | "checkNotNullExpressionValue" | "checkNotNull",
                [v, _] | [v],
            ) => {
                ensure!(*v != N(0), "null parameter")
            }
            ("Lkotlin/jvm/internal/Intrinsics;", "areEqual", [a, b]) => {
                return Ok(N((a == b) as i64))
            }
            ("Landroid/graphics/Typeface;", "create", [family, N(style)]) => {
                ensure!((0..=3).contains(style), "invalid typeface style");
                let name = match family {
                    N(0) => S("DEFAULT".into()),
                    S(_) => family.clone(),
                    _ => self
                        .get(family)?
                        .fields
                        .get("name")
                        .cloned()
                        .context("typeface family")?,
                };
                let face = self.alloc("Landroid/graphics/Typeface;")?;
                self.set(&face, "name", name)?;
                self.set(&face, "style", N(*style))?;
                return Ok(face);
            }
            ("Landroid/graphics/Typeface;", "getStyle", [face]) => {
                return Ok(self.get(face)?.fields.get("style").cloned().unwrap_or(N(0)))
            }
            ("Leu/kanade/tachiyomi/source/model/Page;", "setMusicKey", [page, v]) => {
                self.set(page, "musicKey", v.clone())?
            }
            // URLUtil classifies prefixes. Network and file access remain host decisions.
            ("Landroid/webkit/URLUtil;", "isValidUrl", [N(0)]) => return Ok(N(0)),
            ("Landroid/webkit/URLUtil;", "isValidUrl", [S(url)]) => {
                let http = ["http://", "https://"].iter().any(|p| {
                    url.get(..p.len())
                        .is_some_and(|s| s.eq_ignore_ascii_case(p))
                });
                let local = (url.starts_with("file://")
                    && !url.starts_with("file:///cookieless_proxy/"))
                    || ["about:", "javascript:", "content:"]
                        .iter()
                        .any(|p| url.starts_with(p));
                return Ok(N((http || local) as i64));
            }
            ("Landroid/text/TextUtils;", "isEmpty", [v]) => {
                return Ok(N((*v == N(0) || v.text()?.is_empty()) as i64))
            }
            ("Lkotlin/time/Duration$Companion;", "getZERO-UwyO8pc", [_]) => return Ok(N(0)),
            ("Lkotlin/collections/CollectionsKt;", "plus", [a, b]) => {
                let mut values = vec![];
                for iterable in [a, b] {
                    if self
                        .get(iterable)
                        .is_ok_and(|o| &*o.class == "Lkotlin/ranges/CharRange;")
                    {
                        for ch in self.copy_items(iterable)? {
                            let boxed = self.alloc("Ljava/lang/Character;")?;
                            self.set(&boxed, "value", ch)?;
                            values.push(boxed);
                        }
                    } else if iterable == a
                        || self.collection_operand(b)
                        || self.get(b).is_ok_and(|o| o.class.ends_with("Range;"))
                    {
                        values.extend(self.copy_items(iterable)?);
                    } else {
                        values.push(b.clone());
                    }
                }
                ensure!(values.len() <= self.room(4096), "list size");
                let out = self.alloc("Ljava/util/ArrayList;")?;
                self.edit(&out)?.items = values;
                return Ok(out);
            }
            ("Lkotlin/collections/CollectionsKt;", "listOf" | "mutableListOf", [v]) => {
                let items = if let R(_) = v {
                    let obj = self.get(v)?;
                    if obj.class.starts_with('[') {
                        obj.items.clone()
                    } else {
                        vec![v.clone()]
                    }
                } else {
                    vec![v.clone()]
                };
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = items;
                return Ok(list);
            }
            ("Leu/kanade/tachiyomi/source/Source;", "getFilterList", [_]) => {
                return self.alloc("Leu/kanade/tachiyomi/source/model/FilterList;")
            }
            ("Leu/kanade/tachiyomi/source/model/SManga$Companion;", "create", [_]) => {
                return self.alloc(MANGA)
            }
            ("Leu/kanade/tachiyomi/source/model/SChapter$Companion;", "create", [_]) => {
                return self.alloc(CHAPTER)
            }
            ("Leu/kanade/tachiyomi/animesource/model/SAnime$Companion;", "create", [_]) => {
                return self.alloc(SANIME)
            }
            ("Leu/kanade/tachiyomi/animesource/model/SEpisode$Companion;", "create", [_]) => {
                return self.alloc(EPISODE)
            }
            (MANGA | SANIME, "getTitle", [r]) => {
                return Ok(self
                    .get(r)?
                    .fields
                    .get("title")
                    .cloned()
                    .unwrap_or(S("".into())))
            }
            (MANGA | CHAPTER | SANIME | EPISODE, "getUrl", [r]) => {
                return self
                    .get(r)?
                    .fields
                    .get("url")
                    .cloned()
                    .context("missing URL")
            }
            (MANGA | CHAPTER | SANIME | EPISODE, name, [r, v, ..])
                if matches!(
                    name,
                    "setTitle"
                        | "setDescription"
                        | "setUrl"
                        | "setName"
                        | "setThumbnail_url"
                        | "setDate_upload"
                        | "setStatus"
                        | "setArtist"
                        | "setAuthor"
                        | "setGenre"
                        | "setFetch_type"
                        | "setBackground_url"
                        | "setSeason_number"
                        | "setEpisode_number"
                        | "setChapter_number"
                        | "setSummary"
                        | "setVisible"
                        | "setSummaryOn"
                        | "setSummaryOff"
                        | "setFillermark"
                        | "setPreview_url"
                        | "setScanlator"
                ) =>
            {
                let key = name[3..4].to_lowercase() + &name[4..];
                self.set(r, &key, v.clone())?;
            }
            ("Leu/kanade/tachiyomi/animesource/model/AnimesPage;", "<init>", [r, list, next]) => {
                self.set(r, "animes", list.clone())?;
                self.set(r, "hasNextPage", next.clone())?;
            }
            (TRACK, "<init>", [r, S(url), S(lang)]) => {
                ensure!(url.len() <= 16384 && lang.len() <= 256, "track length");
                self.set(r, "url", S(url.clone()))?;
                self.set(r, "lang", S(lang.clone()))?;
            }
            (TRACK, name @ ("getUrl" | "component1" | "getLang" | "component2"), [r]) => {
                let key = if matches!(name, "getUrl" | "component1") {
                    "url"
                } else {
                    "lang"
                };
                return self
                    .get(r)?
                    .fields
                    .get(key)
                    .cloned()
                    .context("missing track property");
            }
            (VIDEO, "<init>", [r, S(url), S(title), link, tail @ ..]) if tail.len() <= 6 => {
                let masked = m.shorty.as_ref().is_some_and(|s| s.ends_with("IL"));
                let rest = if masked {
                    tail.get(..tail.len().checked_sub(2).context("video mask")?)
                        .context("video mask")?
                } else {
                    tail
                };
                let target = if *link == N(0) {
                    url.clone()
                } else {
                    link.text()?.into()
                };
                self.set(r, "videoUrl", S(target))?;
                self.set(r, "videoTitle", S(title.clone()))?;
                self.set(r, "url", S(url.clone()))?;
                self.set(r, "quality", S(title.clone()))?;
                if let Some(h) = rest.get(usize::from(rest.len() == 2)) {
                    self.set(r, "headers", h.clone())?
                }
                for (i, key) in ["subtitleTracks", "audioTracks"].iter().enumerate() {
                    let list = if rest.len() >= 3 && rest[i + 1] != N(0) {
                        rest[i + 1].clone()
                    } else {
                        self.alloc("Ljava/util/List;")?
                    };
                    self.set(r, key, list)?;
                }
            }
            (VIDEO, "<init>", [r, S(url), S(title), extra @ ..])
                if (12..=15).contains(&extra.len()) =>
            {
                self.set(r, "videoUrl", S(url.clone()))?;
                self.set(r, "videoTitle", S(title.clone()))?;
                let fields = 12 + extra.len() % 2;
                let mask = extra.get(fields).map_or(Ok(0), V::num)?;
                self.set(r, "url", S(url.clone()))?;
                self.set(r, "quality", S(title.clone()))?;
                for (i, name) in [
                    "resolution",
                    "bitrate",
                    "headers",
                    "preferred",
                    "subtitleTracks",
                    "audioTracks",
                    "timestamps",
                    "mpvArgs",
                    "ffmpegVideoArgs",
                    "ffmpegStreamArgs",
                    "internalData",
                    "initialized",
                    "memo",
                ]
                .iter()
                .take(fields)
                .enumerate()
                {
                    let v = if mask & (1 << (i + 2)) == 0 {
                        extra[i].clone()
                    } else if (4..=9).contains(&i) {
                        self.alloc("Ljava/util/List;")?
                    } else {
                        N(0)
                    };
                    self.set(r, name, v)?;
                }
            }
            (VIDEO, "setVideoUrl", [r, v]) => self.set(r, "videoUrl", v.clone())?,
            (VIDEO, name, [r]) if name.starts_with("get") && name.len() > 3 && name.is_ascii() => {
                let key = name[3..4].to_lowercase() + &name[4..];
                return self
                    .get(r)?
                    .fields
                    .get(key.as_str())
                    .cloned()
                    .context("unknown video property");
            }
            (
                "Leu/kanade/tachiyomi/source/model/Page;",
                name @ ("getIndex" | "getUrl" | "getImageUrl" | "getMusicKey"),
                [r],
            ) => {
                let field = match name {
                    "getIndex" => "index",
                    "getUrl" => "url",
                    "getImageUrl" => "imageUrl",
                    _ => "musicKey",
                };
                return Ok(self.get(r)?.fields.get(field).cloned().unwrap_or(N(0)));
            }
            ("Leu/kanade/tachiyomi/source/model/MangasPage;", "<init>", [r, list, next]) => {
                self.set(r, "mangas", list.clone())?;
                self.set(r, "hasNextPage", next.clone())?;
            }
            (
                "Leu/kanade/tachiyomi/source/model/Page;",
                "<init>",
                [r, index, url, image, N(0)] | [r, index, url, image, N(0), N(8), N(0)],
            ) => {
                self.set(r, "index", index.clone())?;
                self.set(r, "url", url.clone())?;
                self.set(r, "imageUrl", image.clone())?;
            }
            ("Lkotlin/text/StringsKt;", "replace", [S(text), S(old), S(new), N(ignore)]) => {
                let out = if *ignore == 0 {
                    text.replace(&**old, new)
                } else {
                    regex::RegexBuilder::new(&regex::escape(old))
                        .case_insensitive(true)
                        .build()?
                        .replace_all(text, regex::NoExpand(new))
                        .into_owned()
                };
                self.bytes = self.bytes.checked_sub(out.len()).context("text limit")?;
                return Ok(S(out.into()));
            }
            ("Lkotlin/text/CharsKt;", "titlecase", [N(c)]) => {
                let c = char::from_u32(*c as u32).context("invalid character")?;
                return Ok(S(c.to_uppercase().to_string().into()));
            }
            ("Lkotlin/sequences/SequencesKt;", "mapNotNull" | "flatMap", [r, block]) => {
                let (unit, method) = self
                    .dex
                    .find(&self.get(block)?.class, "invoke")?
                    .context("missing transform")?;
                let out = self.alloc("Lkotlin/sequences/Sequence;")?;
                for value in self.copy_items(r)? {
                    let item = self.execute(unit, method, &[block.clone(), value], depth + 1)?;
                    if &*m.name == "flatMap" {
                        let items = self.copy_items(&item)?;
                        ensure!(
                            self.get(&out)?.items.len() + items.len() <= self.room(4096),
                            "list size"
                        );
                        self.edit(&out)?.items.extend(items);
                    } else if item != N(0) {
                        self.edit(&out)?.items.push(item);
                    }
                }
                return Ok(out);
            }
            ("Lkotlin/collections/MapsKt;", "toMutableMap" | "toSortedMap", [map]) => {
                ensure!(
                    self.serial.get(&map.index()?).is_none(),
                    "unsupported map copy"
                );
                let mut pairs: Vec<Vec<V>> =
                    self.copy_items(map)?.chunks(2).map(<[V]>::to_vec).collect();
                if &*m.name == "toSortedMap" {
                    self.sort_values(&mut pairs, |pair| &pair[0])?;
                }
                let out = self.alloc("Ljava/util/LinkedHashMap;")?;
                self.edit(&out)?.items = pairs.concat();
                return Ok(out);
            }
            ("Lkotlin/collections/CollectionsKt;", "sort" | "maxOrNull" | "minOrNull", [r]) => {
                let mut items = self.copy_items(r)?;
                self.sort_values(&mut items, |v| v)?;
                match &*m.name {
                    "sort" => self.edit(r)?.items = items,
                    "maxOrNull" => return Ok(items.last().cloned().unwrap_or(N(0))),
                    _ => return Ok(items.first().cloned().unwrap_or(N(0))),
                }
            }
            ("Lkotlin/collections/ArraysKt;", "contains", [array, v]) => {
                return Ok(N(self.get(array)?.items.contains(v) as i64))
            }
            ("Lkotlin/NoWhenBranchMatchedException;", "<init>", [r]) => {
                *self.edit(r)?.buffer = "no matching when branch".into()
            }
            ("Ljava/util/concurrent/atomic/AtomicReference;", "<init>", [r]) => {
                self.set(r, "value", N(0))?
            }
            ("Ljava/util/concurrent/atomic/AtomicReference;", "<init>" | "set", [r, v]) => {
                self.set(r, "value", v.clone())?
            }
            ("Ljava/util/concurrent/atomic/AtomicReference;", "get", [r]) => {
                return Ok(self.get(r)?.fields.get("value").cloned().unwrap_or(N(0)))
            }
            ("Ljava/util/concurrent/TimeUnit;", "toMillis", [unit, N(n), _]) => {
                let scale = match self.get(unit)?.fields.get("name").context("unit")?.text()? {
                    "MILLISECONDS" => 1,
                    "SECONDS" => 1000,
                    "MINUTES" => 60_000,
                    "HOURS" => 3_600_000,
                    "DAYS" => 86_400_000,
                    _ => bail!("unsupported time unit"),
                };
                return Ok(N(n.checked_mul(scale).context("duration range")?));
            }
            ("Ljava/lang/String;", "valueOf", [v @ R(_)])
                if &*self.get(v)?.class == "Lokhttp3/HttpUrl;" =>
            {
                return self.get(v)?.fields.get("url").cloned().context("URL")
            }
            (EPISODE, "getDate_upload", [r]) => {
                return Ok(self
                    .get(r)?
                    .fields
                    .get("date_upload")
                    .cloned()
                    .unwrap_or(N(0)))
            }
            (
                "Lkotlinx/serialization/json/JsonElementKt;",
                "getIntOrNull" | "getBooleanOrNull",
                [r],
            ) => {
                let item = self.serial.get(&r.index()?).context("missing JSON value")?;
                let text = item.as_str().map(str::to_owned).unwrap_or(item.to_string());
                let (class, n) = if &*m.name == "getIntOrNull" {
                    (
                        "Ljava/lang/Integer;",
                        text.parse::<i32>().ok().map(i64::from),
                    )
                } else {
                    (
                        "Ljava/lang/Boolean;",
                        text.parse::<bool>().ok().map(i64::from),
                    )
                };
                let Some(n) = n else { return Ok(N(0)) };
                let boxed = self.alloc(class)?;
                self.set(&boxed, "value", N(n))?;
                return Ok(boxed);
            }
            (
                "Ljava/util/Set;" | "Ljava/util/List;" | "Ljava/util/Collection;",
                "retainAll",
                [r, other],
            ) => {
                let keep = self.copy_items(other)?;
                let mut items = self.copy_items(r)?;
                self.steps = self
                    .steps
                    .checked_sub(items.len() * keep.len())
                    .context("set budget")?;
                let before = items.len();
                items.retain(|x| keep.contains(x));
                let changed = items.len() != before;
                self.edit(r)?.items = items;
                return Ok(N(changed as i64));
            }
            (
                "Lkotlin/sequences/SequencesKt;" | "Lkotlin/collections/CollectionsKt;",
                "distinctBy",
                [r, block],
            ) => {
                let (unit, method) = self
                    .dex
                    .find(&self.get(block)?.class, "invoke")?
                    .context("missing selector")?;
                let out = self.alloc("Ljava/util/List;")?;
                let mut seen = vec![];
                for value in self.copy_items(r)? {
                    let key =
                        self.execute(unit, method, &[block.clone(), value.clone()], depth + 1)?;
                    if !seen.contains(&key) {
                        seen.push(key);
                        self.edit(&out)?.items.push(value);
                    }
                }
                return Ok(out);
            }
            ("Lkotlin/collections/CollectionsKt;", "dropLast", [r, N(n)]) => {
                let mut items = self.copy_items(r)?;
                items.truncate(items.len().saturating_sub(usize::try_from(*n)?));
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = items;
                return Ok(list);
            }
            ("Ljava/lang/Comparable;", "compareTo", [a, b]) => {
                return Ok(N(self.compare_values(a, b)?))
            }
            ("Ljava/net/URLDecoder;", "decode", [S(text), _]) => {
                let plain = text.replace('+', " ");
                let out = percent_encoding::percent_decode_str(&plain).decode_utf8_lossy();
                self.bytes = self.bytes.checked_sub(out.len()).context("text limit")?;
                return Ok(S(out.into()));
            }
            ("Lkotlin/text/MatchResult;", "getRange", [r]) => {
                let fields = &self.get(r)?.fields;
                let input = fields.get("input").context("match input")?.text()?;
                let from = fields.get("from").context("match start")?.num()? as usize;
                let to = fields.get("to").context("match end")?.num()? as usize;
                let first = input[..from].encode_utf16().count() as i64;
                let last = first + input[from..to].encode_utf16().count() as i64 - 1;
                self.steps = self
                    .steps
                    .checked_sub(to / 8)
                    .context("match range budget")?;
                let range = self.alloc("Lkotlin/ranges/IntRange;")?;
                self.set(&range, "first", N(first))?;
                self.set(&range, "last", N(last))?;
                return Ok(range);
            }
            (
                "Lkotlin/ranges/IntRange;" | "Lkotlin/ranges/IntProgression;",
                "getFirst" | "getLast",
                [r],
            ) => {
                let range = self.get(r)?;
                let first = &*m.name == "getFirst";
                if let Some(n) = range.fields.get(if first { "first" } else { "last" }) {
                    return Ok(n.clone());
                }
                let edge = if first {
                    range.items.first()
                } else {
                    range.items.last()
                };
                return self
                    .get(edge.context("empty range")?)?
                    .fields
                    .get("value")
                    .cloned()
                    .context("integer range");
            }
            ("Ljava/util/List;" | "Ljava/util/ArrayList;", "listIterator", [r] | [r, N(_)]) => {
                let start = args.get(1).map_or(Ok(0), V::num)?;
                ensure!(
                    (0..=self.get(r)?.items.len() as i64).contains(&start),
                    "list index"
                );
                let iter = self.alloc("Ljava/util/ListIterator;")?;
                self.set(&iter, "source", r.clone())?;
                self.set(&iter, "position", N(start))?;
                return Ok(iter);
            }
            (
                "Ljava/util/ListIterator;",
                "hasNext" | "next" | "hasPrevious" | "previous" | "nextIndex" | "previousIndex",
                [r],
            ) => {
                let it = self.get(r)?;
                let at = it.fields.get("position").context("bad iterator")?.num()?;
                let items = &self
                    .get(it.fields.get("source").context("bad list")?)?
                    .items;
                let (index, after) = match &*m.name {
                    "hasNext" => return Ok(N(((at as usize) < items.len()) as i64)),
                    "hasPrevious" => return Ok(N((at > 0) as i64)),
                    "nextIndex" => return Ok(N(at)),
                    "previousIndex" => return Ok(N(at - 1)),
                    "next" => (at, at + 1),
                    _ => (at - 1, at - 1),
                };
                let item = usize::try_from(index).ok().and_then(|i| items.get(i));
                let item = item.cloned().context("end of iterator")?;
                self.set(r, "position", N(after))?;
                return Ok(item);
            }
            (
                "Lkotlin/text/StringsKt;",
                "windowed$default",
                [S(text), N(size), N(step), N(partial), N(mask), _],
            ) => {
                let size = usize::try_from(*size)?;
                let step = if mask & 2 != 0 {
                    1
                } else {
                    usize::try_from(*step)?
                };
                ensure!(size > 0 && step > 0, "invalid window size");
                let partial = mask & 4 == 0 && *partial != 0;
                let units: Vec<u16> = text.encode_utf16().collect();
                let list = self.alloc("Ljava/util/ArrayList;")?;
                for start in (0..units.len()).step_by(step) {
                    let end = start.saturating_add(size).min(units.len());
                    if end - start < size && !partial {
                        break;
                    }
                    ensure!(self.get(&list)?.items.len() < 4096, "window limit");
                    let part = String::from_utf16_lossy(&units[start..end]);
                    self.bytes = self.bytes.checked_sub(part.len()).context("text limit")?;
                    self.edit(&list)?.items.push(S(part.into()));
                }
                return Ok(list);
            }
            ("Lkotlin/text/StringsKt;", "getCASE_INSENSITIVE_ORDER", [_]) => {
                return self.alloc(IGNORE_CASE)
            }
            ("Lokhttp3/OkHttpClient$Builder;", "followSslRedirects", [r, _]) => {
                return Ok(r.clone())
            }
            ("Lkotlin/text/StringsKt;", _, [r @ R(_), rest @ ..])
                if &*self.get(r)?.class == "Ljava/lang/StringBuilder;" =>
            {
                let text = &self.get(r)?.buffer;
                let copied = S(text.as_str().into());
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                return self.builtin(m, &[&[copied], rest].concat(), depth);
            }
            _ => bail!("unsupported host call {class}.{}", m.name),
        }
        Ok(N(0))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture<'a>(dex: &'a Program, cancel: &'a AtomicBool) -> Vm<'a> {
        Vm {
            utf16: None,
            graphics: None,
            pace: None,
            cache: Default::default(),
            store: Default::default(),
            dex,
            serial: Default::default(),
            class_tokens: Default::default(),
            prefs: &[],
            host: None,
            responses: None,
            gc: Default::default(),
            resumes: 0,
            pending: None,
            calls: 0,
            status: 0,
            listing_origin: None,
            statics: HashMap::new(),
            heap: vec![],
            steps: 20,
            bytes: 1024,
            cancel,
        }
    }
    fn invoke(vm: &mut Vm<'_>, class: &str, method: &str, args: &[V]) -> Result<V> {
        vm.host(
            &Member {
                key: Default::default(),
                class: class.into(),
                name: method.into(),
                code: None,
                shorty: None,
            },
            args,
            0,
        )
    }

    #[test]
    fn kotlin_helpers_used_by_catalogue_extensions() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let bytes = vm.alloc("[B")?;
        vm.edit(&bytes)?.items = b"hi?>".iter().map(|b| N((*b).into())).collect();
        for (flags, expected) in [(2, "aGk/Pg=="), (11, "aGk_Pg"), (0, "aGk/Pg==\n")] {
            let text = invoke(
                &mut vm,
                "Landroid/util/Base64;",
                "encodeToString",
                &[bytes.clone(), N(flags)],
            )?;
            assert_eq!(text.text()?, expected);
        }
        let reversed = invoke(
            &mut vm,
            "Lkotlin/text/StringsKt;",
            "reversed",
            &[S("abc".into())],
        )?;
        assert_eq!(reversed.text()?, "cba");
        let spread = vm.alloc("Lkotlin/jvm/internal/SpreadBuilder;")?;
        let class = "Lkotlin/jvm/internal/SpreadBuilder;";
        invoke(&mut vm, class, "add", &[spread.clone(), S("a".into())])?;
        invoke(
            &mut vm,
            class,
            "addSpread",
            &[spread.clone(), bytes.clone()],
        )?;
        assert_eq!(invoke(&mut vm, class, "size", &[spread.clone()])?.num()?, 5);
        let array = invoke(&mut vm, class, "toArray", &[spread, bytes.clone()])?;
        assert_eq!(vm.get(&array)?.items.len(), 5);
        let boxed = invoke(&mut vm, "Ljava/lang/Byte;", "valueOf", &[N(-3)])?;
        let list = vm.alloc("Ljava/util/List;")?;
        vm.edit(&list)?.items = vec![boxed];
        let raw = invoke(
            &mut vm,
            "Lkotlin/collections/CollectionsKt;",
            "toByteArray",
            &[list],
        )?;
        assert!(vm.get(&raw)?.items == vec![N(-3)]);
        Ok(())
    }

    #[test]
    fn cache_control_duration_builders_keep_distinct_values() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let class = "Lokhttp3/CacheControl$Builder;";
        let builder = vm.alloc(class)?;
        for (method, field, value) in [
            ("maxAge-LRDsOJo", "maxAge", 2000),
            ("maxStale-LRDsOJo", "maxStale", 4000),
        ] {
            assert!(invoke(&mut vm, class, method, &[builder.clone(), N(value), N(0)])? == builder);
            assert_eq!(vm.get(&builder)?.fields[field].num()?, value);
        }
        let cache = invoke(&mut vm, class, "build", &[builder])?;
        assert_eq!(vm.get(&cache)?.fields["maxAge"].num()?, 2000);
        assert_eq!(vm.get(&cache)?.fields["maxStale"].num()?, 4000);
        Ok(())
    }

    #[test]
    fn negated_attribute_regex_and_dispatcher_limits() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        vm.steps = 1000;
        let doc = invoke(&mut vm, "Lorg/jsoup/Jsoup;", "parse", &[S(
            "<div class='gallery'><a>A</a><a rel='sponsored'>B</a><a rel='sponsored-extra'>C</a><a rel='other'>D</a></div>".into()
        )])?;
        for (query, count) in [
            (".gallery a:not([rel~=sponsored])", 2),
            (".gallery :not([rel~=sponsored])", 2),
            (".gallery a[rel~=sponsored]", 2),
        ] {
            let selected = invoke(
                &mut vm,
                "Lorg/jsoup/nodes/Document;",
                "select",
                &[doc.clone(), S(query.into())],
            )?;
            assert_eq!(vm.get(&selected)?.items.len(), count);
        }
        let class = "Lokhttp3/Dispatcher;";
        let dispatcher = vm.alloc(class)?;
        for (method, field) in [
            ("setMaxRequests", "maxRequests"),
            ("setMaxRequestsPerHost", "maxRequestsPerHost"),
        ] {
            for value in [-1, 0] {
                assert!(invoke(&mut vm, class, method, &[dispatcher.clone(), N(value)]).is_err());
            }
            invoke(&mut vm, class, method, &[dispatcher.clone(), N(1)])?;
            assert_eq!(vm.get(&dispatcher)?.fields[field].num()?, 1);
        }
        Ok(())
    }

    #[test]
    fn client_initialization_stays_virtual_and_bounded() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        let context = vm.alloc("Landroid/content/Context;")?;
        let dir = invoke(
            &mut vm,
            "Landroid/content/Context;",
            "getExternalCacheDir",
            &[context],
        )?;
        let file = vm.alloc("Ljava/io/File;")?;
        for path in ["../private", "/private", ".."] {
            assert!(invoke(
                &mut vm,
                "Ljava/io/File;",
                "<init>",
                &[file.clone(), dir.clone(), S(path.into())]
            )
            .is_err());
        }
        invoke(
            &mut vm,
            "Ljava/io/File;",
            "<init>",
            &[file.clone(), dir, S("http".into())],
        )?;
        assert_eq!(vm.get(&file)?.fields["path"].text()?, "cache/http");
        let cache = vm.alloc("Lokhttp3/Cache;")?;
        assert!(invoke(
            &mut vm,
            "Lokhttp3/Cache;",
            "<init>",
            &[cache.clone(), file.clone(), N(0), N(0)]
        )
        .is_err());
        invoke(
            &mut vm,
            "Lokhttp3/Cache;",
            "<init>",
            &[cache.clone(), file, N(1024), N(0)],
        )?;
        let builder = vm.alloc("Lokhttp3/OkHttpClient$Builder;")?;
        invoke(
            &mut vm,
            "Lokhttp3/OkHttpClient$Builder;",
            "cache",
            &[builder.clone(), cache],
        )?;
        for (method, key) in [
            ("pingInterval-LRDsOJo", "pingInterval"),
            ("readTimeout-LRDsOJo", "readTimeout"),
            ("writeTimeout-LRDsOJo", "writeTimeout"),
            ("connectTimeout-LRDsOJo", "connectTimeout"),
        ] {
            invoke(
                &mut vm,
                "Lokhttp3/OkHttpClient$Builder;",
                method,
                &[builder.clone(), N(2_000_000), N(0)],
            )?;
            assert_eq!(vm.get(&builder)?.fields[key].num()?, 1_000_000);
            assert!(invoke(
                &mut vm,
                "Lokhttp3/OkHttpClient$Builder;",
                method,
                &[builder.clone(), N(-2), N(0)]
            )
            .is_err());
        }
        let map = vm.alloc("Ljava/util/concurrent/ConcurrentHashMap;")?;
        vm.set(&map, "known", N(7))?;
        assert_eq!(
            invoke(
                &mut vm,
                "Ljava/util/concurrent/ConcurrentHashMap;",
                "computeIfAbsent",
                &[map, S("known".into()), N(0)]
            )?
            .num()?,
            7
        );
        assert_eq!(
            invoke(&mut vm, "Ljava/lang/Math;", "max", &[N(-2), N(3)])?.num()?,
            3
        );
        Ok(())
    }

    #[test]
    fn builtin_map_and_identity_transform_deserialize() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        vm.steps = 1000;
        let companion = vm.alloc("Lkotlin/jvm/internal/StringCompanionObject;")?;
        let builtins = "Lkotlinx/serialization/builtins/BuiltinSerializersKt;";
        let string = invoke(&mut vm, builtins, "serializer", &[companion])?;
        let map = invoke(
            &mut vm,
            builtins,
            "MapSerializer",
            &[string.clone(), string.clone()],
        )?;
        let transform = vm.alloc("Lkotlinx/serialization/json/JsonTransformingSerializer;")?;
        invoke(
            &mut vm,
            "Lkotlinx/serialization/json/JsonTransformingSerializer;",
            "<init>",
            &[transform.clone(), string],
        )?;
        let json = vm.alloc("Lkotlinx/serialization/json/Json;")?;
        let value = invoke(
            &mut vm,
            "Lkotlinx/serialization/json/Json;",
            "decodeFromString",
            &[json.clone(), transform.clone(), S("\"synthetic\"".into())],
        )?;
        assert_eq!(value.text()?, "synthetic");
        let encoded = invoke(
            &mut vm,
            "Lkotlinx/serialization/json/Json;",
            "encodeToString",
            &[json.clone(), transform, value],
        )?;
        assert_eq!(encoded.text()?, "\"synthetic\"");
        let value = invoke(
            &mut vm,
            "Lkotlinx/serialization/json/Json;",
            "decodeFromString",
            &[
                json.clone(),
                map.clone(),
                S("{\"ko\":\"synthetic\"}".into()),
            ],
        )?;
        assert_eq!(vm.get(&value)?.items.len(), 2);
        assert!(invoke(
            &mut vm,
            "Lkotlinx/serialization/json/Json;",
            "decodeFromString",
            &[json, map, S("{\"ko\":1}".into())]
        )
        .is_err());
        Ok(())
    }

    #[test]
    fn utf16_index_preserves_surrogates_and_budgets() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let text = "한".repeat(90) + "🚀";
        let value = S(text.clone().into());
        let class = "Ljava/lang/String;";
        vm.steps = text.len() / 8;
        for (i, unit) in text.encode_utf16().enumerate() {
            assert_eq!(
                invoke(&mut vm, class, "charAt", &[value.clone(), N(i as i64)])?.num()?,
                i64::from(unit)
            );
        }
        assert_eq!(
            invoke(&mut vm, class, "length", std::slice::from_ref(&value))?.num()?,
            92
        );
        assert!(invoke(&mut vm, class, "charAt", &[value.clone(), N(92)]).is_err());
        assert!(invoke(&mut vm, class, "charAt", &[value, N(-1)]).is_err());
        assert_eq!(vm.steps, 0);
        assert_eq!(vm.bytes, 1024 - text.len() * 2);
        assert!(invoke(&mut vm, class, "charAt", &[S("a".repeat(256).into()), N(1)]).is_err());
        vm.steps = 64;
        vm.bytes = 4;
        assert!(invoke(&mut vm, class, "charAt", &[S("b".repeat(256).into()), N(2)]).is_err());
        Ok(())
    }

    #[test]
    fn class_descriptor_and_json_decoder_preserve_object_fields() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 16384;
        let parameters = vm.alloc("[Lkotlinx/serialization/descriptors/SerialDescriptor;")?;
        let descriptor = invoke(
            &mut vm,
            "Lkotlinx/serialization/descriptors/SerialDescriptorsKt;",
            "buildClassSerialDescriptor$default",
            &[S("Record".into()), parameters, N(0), N(4), N(0)],
        )?;
        assert_eq!(vm.get(&descriptor)?.fields["serialName"].text()?, "Record");
        let class = "Lkotlinx/serialization/json/JsonDecoder;";
        let decoder = vm.alloc(class)?;
        vm.serial.insert(
            decoder.index()?,
            serde_json::json!({"items":[1,2],"empty":null}),
        );
        let object = invoke(&mut vm, class, "decodeJsonElement", &[decoder])?;
        let map = "Ljava/util/Map;";
        assert!(dex.derives(&vm.get(&object)?.class, map));
        assert_eq!(
            invoke(&mut vm, map, "size", std::slice::from_ref(&object))?.num()?,
            2
        );
        assert_eq!(
            invoke(&mut vm, map, "isEmpty", std::slice::from_ref(&object))?.num()?,
            0
        );
        let items = invoke(&mut vm, map, "get", &[object, S("items".into())])?;
        assert_eq!(vm.copy_json(&items)?, serde_json::json!([1, 2]));
        Ok(())
    }

    #[test]
    fn android_url_prefixes_match_urlutil() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        assert_eq!(
            invoke(&mut vm, "Landroid/webkit/URLUtil;", "isValidUrl", &[N(0)])?.num()?,
            0
        );
        for (url, valid) in [
            ("HTTPS://example.org/image.png", true),
            ("http://", true),
            ("file:///android_asset/cover", true),
            ("file:///cookieless_proxy/test", false),
            ("about:blank", true),
            ("content:item", true),
            ("data:,abc", false),
            ("//example.org", false),
            ("한국어", false),
            ("", false),
        ] {
            assert_eq!(
                invoke(
                    &mut vm,
                    "Landroid/webkit/URLUtil;",
                    "isValidUrl",
                    &[S(url.into())]
                )?
                .num()?,
                valid as i64,
                "{url}"
            );
        }
        Ok(())
    }

    #[test]
    #[ignore = "requires the verified Jellyfin release in MIHON_COMPAT_DIR"]
    fn signed_jellyfin_uses_system_dns_without_network() -> Result<()> {
        use sha2::{Digest, Sha256};
        let path = std::path::PathBuf::from(std::env::var("MIHON_COMPAT_DIR")?)
            .join("aniyomi-all.jellyfin-v16.34.apk");
        let apk = std::fs::read(path)?;
        assert_eq!(
            format!("{:x}", Sha256::digest(&apk)),
            "6e72dfd9643f51a1ec56b26dbde1fca320186a5993c156b49b5af1dfc96d4f1b"
        );
        let cancel = AtomicBool::new(false);
        let session = crate::Session::open(&apk, &cancel)?;
        let mut vm = fixture(&session.dex, &cancel);
        vm.heap = session.heap;
        vm.statics = session.statics;
        vm.steps = 50000;
        vm.bytes = 8 << 20;
        let client = vm.alloc("Lokhttp3/OkHttpClient;")?;
        let builder = invoke(&mut vm, "Lokhttp3/OkHttpClient;", "newBuilder", &[client])?;
        let source = &session.sources[0].1;
        let configured = vm.call(source, "d", std::slice::from_ref(&builder))?;
        assert!(configured == builder);
        let custom = vm.alloc("Lokhttp3/Dns;")?;
        assert!(invoke(
            &mut vm,
            "Lokhttp3/OkHttpClient$Builder;",
            "dns",
            &[builder, custom]
        )
        .is_err());
        assert_eq!(vm.calls, 0);
        Ok(())
    }
    #[test]
    fn array_payload_checks_type_width_and_bounds_before_writing() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        for (ty, width, n) in [
            ("[B", 1, -1),
            ("[S", 2, -1),
            ("[C", 2, 65535),
            ("[I", 4, -1),
            ("[F", 4, -1),
            ("[J", 8, -1),
            ("[D", 8, -1),
            ("[Z", 1, 1),
        ] {
            let a = vm.alloc(ty)?;
            vm.edit(&a)?.items = vec![N(0), N(42)];
            let mut p = vec![0, 3, width, 0, 1, 0, 0, 0];
            p.extend([if ty == "[Z" { 1 } else { 255 }; 8]);
            vm.fill_array(&a, &p)?;
            assert!(vm.get(&a)?.items == [N(n), N(42)]);
            assert!(vm.fill_array(&a, &p[..9]).is_err());
            p[4] = 3;
            assert!(vm.fill_array(&a, &p).is_err());
            p[4] = 1;
            p[2] = 3;
            assert!(vm.fill_array(&a, &p).is_err());
            p[2] = width;
            p[1] = 1;
            assert!(vm.fill_array(&a, &p).is_err());
            assert!(vm.get(&a)?.items == [N(n), N(42)]);
        }
        assert!(run(&[0x26, 0xffff, 0xffff], false).is_err());
        assert!(run(&[0x26, 3, 0, 0x300], false).is_err());
        Ok(())
    }
    #[test]
    fn charset_aliases_match_jvm() -> Result<()> {
        for name in [
            "MS932",
            "windows-31J",
            "ms932",
            "csWindows31J",
            "Windows-932",
        ] {
            assert_eq!(charset_name(name)?, "windows-31j");
        }
        assert_eq!(charset_name("sJis")?, "Shift_JIS");
        assert_eq!(charset_name("UTF8")?, "UTF-8");
        for name in ["", "bad name", "-ms932"] {
            assert_eq!(
                charset_name(name).unwrap_err().to_string(),
                "IllegalCharsetNameException"
            );
        }
        assert_eq!(
            charset_name("x-unknown").unwrap_err().to_string(),
            "UnsupportedCharsetException"
        );
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        for (name, expected) in [("euc_kr", "%3F"), ("MS949", "%94%EE")] {
            let value = invoke(
                &mut vm,
                "Ljava/net/URLEncoder;",
                "encode",
                &[S("한글 가나다 뷁".into()), S(name.into())],
            )?;
            assert_eq!(
                value.text()?,
                format!("%C7%D1%B1%DB+%B0%A1%B3%AA%B4%D9+{expected}")
            );
        }
        let enc = invoke(
            &mut vm,
            "Ljava/nio/charset/Charset;",
            "forName",
            &[S("Ms932".into())],
        )?;
        let data = invoke(
            &mut vm,
            "Ljava/lang/String;",
            "getBytes",
            &[S("花と星".into()), enc.clone()],
        )?;
        let bytes = vm
            .get(&data)?
            .items
            .iter()
            .map(|n| n.num().map(|x| x as u8))
            .collect::<Result<Vec<_>>>()?;
        assert_eq!(bytes, [0x89, 0xd4, 0x82, 0xc6, 0x90, 0xaf]);
        assert_eq!(
            vm.charset(&enc)?.decode_without_bom_handling(&bytes).0,
            "花と星"
        );
        Ok(())
    }
    #[test]
    fn mixed_nodes_and_ancestor_selection() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        let elem = "Lorg/jsoup/nodes/Element;";
        let doc = invoke(
            &mut vm,
            "Lorg/jsoup/Jsoup;",
            "parse",
            &[S("<div><p> a  <i>나</i><br> b </p></div>".into())],
        )?;
        let p = invoke(
            &mut vm,
            "Lorg/jsoup/nodes/Document;",
            "selectFirst",
            &[doc, S("p".into())],
        )?;
        let whole = invoke(&mut vm, elem, "wholeText", std::slice::from_ref(&p))?;
        assert_eq!(whole.text()?, " a  나\n b ");
        let list = invoke(&mut vm, elem, "childNodes", std::slice::from_ref(&p))?;
        let children = vm.get(&list)?.items.clone();
        assert_eq!(children.len(), 4);
        let text = invoke(
            &mut vm,
            "Lorg/jsoup/nodes/TextNode;",
            "getWholeText",
            &children[..1],
        )?;
        assert_eq!(text.text()?, " a  ");
        let parent = invoke(&mut vm, elem, "parent", &children[1..2])?;
        assert!(parent == p);
        const NODE: &str = "Lorg/jsoup/nodes/Node;";
        let next = invoke(&mut vm, elem, "nextSibling", &children[1..2])?;
        assert!(next == children[2]);
        let picked = invoke(&mut vm, elem, "selectFirst", &[p.clone(), S("i".into())])?;
        let next = invoke(&mut vm, elem, "nextSibling", &[picked])?;
        assert_eq!(vm.get(&next)?.fields["tagName"].text()?, "br");
        let next = invoke(&mut vm, NODE, "nextSibling", &[next])?;
        assert_eq!(vm.get(&next)?.fields["text"].text()?, " b ");
        assert!(invoke(&mut vm, NODE, "nextSibling", &[next])? == N(0));
        let outer = invoke(&mut vm, elem, "parent", &[p])?;
        let matches = invoke(&mut vm, elem, "select", &[outer, S("> p > i".into())])?;
        assert_eq!(vm.get(&matches)?.items.len(), 1);
        Ok(())
    }
    #[test]
    fn java_maps_lists_numbers_and_kotlin_text() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        let class = "Ljava/util/HashMap;";
        let map = vm.alloc(class)?;
        invoke(&mut vm, class, "<init>", &[map.clone(), N(8)])?;
        let k = S("ko".into());
        for (v, old) in [(2, 0), (3, 2)] {
            assert_eq!(
                invoke(&mut vm, class, "put", &[map.clone(), k.clone(), N(v)])?.num()?,
                old
            );
        }
        let copy = vm.alloc(class)?;
        invoke(&mut vm, class, "putAll", &[copy.clone(), map])?;
        assert_eq!(invoke(&mut vm, class, "get", &[copy, k])?.num()?, 3);
        let kt = "Lkotlin/text/StringsKt;";
        let lines = invoke(&mut vm, kt, "lines", &[S("가\r\nb\rc\n".into())])?;
        assert_eq!(
            vm.get(&lines)?
                .items
                .iter()
                .map(V::text)
                .collect::<Result<Vec<_>>>()?,
            ["가", "b", "c", ""]
        );
        let cl = "Ljava/util/ArrayList;";
        let items = vm.alloc(cl)?;
        assert_eq!(
            invoke(&mut vm, cl, "addAll", &[items.clone(), lines])?.num()?,
            1
        );
        assert_eq!(vm.get(&items)?.items.len(), 4);
        assert_eq!(
            invoke(
                &mut vm,
                kt,
                "endsWith",
                &[S("xBC".into()), S("bc".into()), N(1)]
            )?
            .num()?,
            1
        );
        for (a, b, c) in [
            (-0., 0., -1),
            (-f32::NAN, f32::NAN, 0),
            (f32::NAN, f32::INFINITY, 1),
        ] {
            assert_eq!(
                invoke(
                    &mut vm,
                    "Ljava/lang/Float;",
                    "compare",
                    &[N(a.to_bits().into()), N(b.to_bits().into())]
                )?
                .num()?,
                c
            );
        }
        Ok(())
    }
    #[test]
    fn json_entries_null_and_indexed_values() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        let a = vm.json_element(serde_json::Value::Null)?;
        assert!(a == vm.json_element(serde_json::Value::Null)?);
        assert!(vm.dex.derives(
            &vm.get(&a)?.class,
            "Lkotlinx/serialization/json/JsonPrimitive;"
        ));
        let obj = vm.json_element(serde_json::json!({"id":"23"}))?;
        let entries = invoke(
            &mut vm,
            "Lkotlinx/serialization/json/JsonObject;",
            "entrySet",
            &[obj],
        )?;
        let entry = vm.get(&entries)?.items[0].clone();
        let value = invoke(&mut vm, "Ljava/util/Map$Entry;", "getValue", &[entry])?;
        assert_eq!(
            invoke(
                &mut vm,
                "Lkotlinx/serialization/json/JsonElementKt;",
                "getInt",
                &[value]
            )?
            .num()?,
            23
        );
        let invalid = vm.json_element(serde_json::json!(2147483648_i64))?;
        assert!(invoke(
            &mut vm,
            "Lkotlinx/serialization/json/JsonElementKt;",
            "getInt",
            &[invalid]
        )
        .is_err());
        let f = vm.alloc("Ljava/text/SimpleDateFormat;")?;
        vm.set(&f, "pattern", S("yyyy-MM-dd".into()))?;
        let parsed = invoke(
            &mut vm,
            "Ljava/text/SimpleDateFormat;",
            "parse",
            &[f, S("1970-01-02".into()), N(0)],
        )?;
        assert_eq!(
            invoke(&mut vm, "Ljava/util/Date;", "getTime", &[parsed])?.num()?,
            86400000
        );
        Ok(())
    }

    #[test]
    fn json_text_and_peek_are_bounded_and_non_consuming() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        let json = "Lkotlinx/serialization/json/Json$Default;";
        let text = S(r#"[null,{"id":42}]"#.into());
        let arr = invoke(&mut vm, json, "parseToJsonElement", &[N(0), text.clone()])?;
        assert!(
            invoke(
                &mut vm,
                "Lkotlinx/serialization/json/JsonArray;",
                "toString",
                &[arr]
            )? == text
        );
        let r = vm.alloc("Lokhttp3/Response;")?;
        let b = vm.alloc("Lokhttp3/ResponseBody;")?;
        vm.set(&b, "string", S("abcd".into()))?;
        vm.set(&r, "body", b.clone())?;
        let peek = invoke(&mut vm, "Lokhttp3/Response;", "peekBody", &[r, N(2), N(0)])?;
        assert_eq!(
            invoke(&mut vm, "Lokhttp3/ResponseBody;", "string", &[peek])?.text()?,
            "ab"
        );
        assert_eq!(
            invoke(&mut vm, "Lokhttp3/ResponseBody;", "string", &[b])?.text()?,
            "abcd"
        );
        Ok(())
    }
    #[test]
    fn kotlin_rounding_and_mutable_text() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        for (x, expected) in [(-1.5f32, -1), (1.5, 2), (f32::INFINITY, i32::MAX as i64)] {
            assert_eq!(
                invoke(
                    &mut vm,
                    "Lkotlin/math/MathKt;",
                    "roundToInt",
                    &[N(x.to_bits().into())]
                )?
                .num()?,
                expected
            );
        }
        let sb = "Ljava/lang/StringBuilder;";
        let kt = "Lkotlin/text/StringsKt;";
        let b = vm.alloc(sb)?;
        let data = vm.alloc("[Ljava/lang/String;")?;
        vm.edit(&data)?.items = vec![S("한".into()), S("🌊".into())];
        assert_eq!(
            invoke(&mut vm, kt, "isBlank", std::slice::from_ref(&b))?.num()?,
            1
        );
        invoke(&mut vm, kt, "append", &[b.clone(), data])?;
        assert_eq!(
            invoke(&mut vm, kt, "isBlank", std::slice::from_ref(&b))?.num()?,
            0
        );
        assert_eq!(invoke(&mut vm, sb, "length", &[b])?.num()?, 3);
        let buffer = vm.alloc(sb)?;
        let set = vm.alloc("Ljava/util/ArrayList;")?;
        vm.edit(&set)?.items = vec![S("A".into()), S("B".into())];
        let out = invoke(
            &mut vm,
            "Lkotlin/collections/CollectionsKt;",
            "joinTo$default",
            &[
                set,
                buffer.clone(),
                S("/".into()),
                S("[".into()),
                S("]".into()),
                N(1),
                N(0),
                N(0),
                N(96),
                N(0),
            ],
        )?;
        assert!(out == buffer);
        assert_eq!(&*vm.get(&out)?.buffer, "[A/...]");
        Ok(())
    }
    #[test]
    fn query_counts_redirects_and_byte_ranges() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        for (query, n) in [("", 0), ("?", 1), ("?a&b=2&a=%26&", 4)] {
            let r = vm.alloc("Lokhttp3/HttpUrl;")?;
            vm.set(&r, "url", S(format!("https://example.org/{query}").into()))?;
            assert_eq!(
                invoke(&mut vm, "Lokhttp3/HttpUrl;", "querySize", &[r])?.num()?,
                n
            );
        }
        for (code, n) in [
            (200, 0),
            (300, 1),
            (302, 1),
            (304, 0),
            (307, 1),
            (308, 1),
            (403, 0),
        ] {
            let r = vm.alloc("Lokhttp3/Response;")?;
            vm.set(&r, "code", N(code))?;
            assert_eq!(
                invoke(&mut vm, "Lokhttp3/Response;", "isRedirect", &[r])?.num()?,
                n
            );
        }
        let bytes = invoke(
            &mut vm,
            "Lokio/ByteString$Companion;",
            "decodeHex",
            &[N(0), S("eab080".into())],
        )?;
        for (off, n) in [(-1, 0), (0, 0), (1, 1), (2, 0)] {
            assert_eq!(
                invoke(
                    &mut vm,
                    "Lokio/BufferedSource;",
                    "rangeEquals",
                    &[S("a가".into()), N(off), N(0), bytes.clone()]
                )?
                .num()?,
                n
            );
        }
        let array = vm.json_element(serde_json::json!([1, 2]))?;
        let value = invoke(
            &mut vm,
            "Lkotlinx/serialization/json/JsonArray;",
            "get",
            &[array, N(1)],
        )?;
        assert_eq!(vm.serial.get(&value.index()?), Some(&2.into()));
        let d = vm.alloc("[C")?;
        vm.edit(&d)?.items = vec![N(44), N(58)];
        let result = invoke(
            &mut vm,
            "Lkotlin/text/StringsKt;",
            "split$default",
            &[S("한:둘,셋,".into()), d, N(0), N(0), N(6), N(0)],
        )?;
        assert_eq!(
            vm.get(&result)?
                .items
                .iter()
                .map(V::text)
                .collect::<Result<Vec<_>>>()?,
            ["한", "둘", "셋", ""]
        );
        Ok(())
    }
    #[test]
    fn private_suffix_is_not_a_host_permission() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let class = "Lokhttp3/HttpUrl;";
        for (domain, expected) in [
            ("a.b.example.co.uk", Some("example.co.uk")),
            ("a.b.github.io", Some("b.github.io")),
            ("127.0.0.1", None),
            ("co.uk", None),
        ] {
            let r = vm.alloc(class)?;
            vm.set(&r, "url", S(format!("https://{domain}/").into()))?;
            let result = invoke(&mut vm, class, "topPrivateDomain", &[r])?;
            assert_eq!(result.text().ok(), expected);
        }
        Ok(())
    }
    #[test]
    fn segments_split_before_percent_decoding() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 8192;
        let class = "Lokhttp3/HttpUrl;";
        for (input, expected) in [
            ("", vec![""]),
            ("/", vec![""]),
            ("/a//b/", vec!["a", "", "b", ""]),
            ("/%2F/%3f/%23/%252F", vec!["/", "?", "#", "%2F"]),
            ("/a+b/%2B/%20/%ED%95%9C?x=y", vec!["a+b", "+", " ", "한"]),
            ("/%C3%28", vec!["�("]),
        ] {
            let url = vm.alloc(class)?;
            vm.set(&url, "url", S(format!("https://example.org{input}").into()))?;
            let list = invoke(&mut vm, class, "pathSegments", std::slice::from_ref(&url))?;
            assert_eq!(
                vm.get(&list)?
                    .items
                    .iter()
                    .map(V::text)
                    .collect::<Result<Vec<_>>>()?,
                expected
            );
            let encoded = invoke(&mut vm, class, "encodedPathSegments", &[url])?;
            assert_eq!(vm.get(&encoded)?.items.len(), expected.len());
        }
        Ok(())
    }
    #[test]
    fn kotlin_char_edges_use_utf16_and_default_case_mask() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        for (name, text, ch, mask, expected) in [
            ("startsWith$default", "ABC", 97, 0, 1),
            ("startsWith$default", "ABC", 97, 2, 0),
            ("endsWith$default", "테스트", 0xd2b8, 2, 1),
            ("endsWith$default", "a😀", 0xde00, 2, 1),
            ("startsWith$default", "", 0, 0, 0),
        ] {
            let m = Member {
                key: Default::default(),
                class: "Lkotlin/text/StringsKt;".into(),
                name: name.into(),
                shorty: Some("ZLCZIL".into()),
                code: None,
            };
            assert_eq!(
                vm.host(&m, &[S(text.into()), N(ch), N(1), N(mask), N(0)], 0)?
                    .num()?,
                expected
            );
        }
        Ok(())
    }

    #[test]
    fn kotlin_delimiters_match_jvm() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        for (input, expected) in [
            ("", "||대체|대체|"),
            ("없음", "없음|없음|대체|대체|없음"),
            ("한:둘:셋", "둘:셋|둘:셋|둘:셋|대체|한:둘:셋"),
            ("ab::c", ":c|:c|:c|c|ab::c"),
            (":", "|||대체|:"),
        ] {
            let mut actual = vec![];
            for (delimiter, default) in [
                (N(58), true),
                (S(":".into()), true),
                (N(58), false),
                (S("::".into()), false),
                (S("".into()), true),
            ] {
                let mut args = vec![S(input.into()), delimiter, S("대체".into())];
                let direct = invoke(&mut vm, "Lkotlin/text/StringsKt;", "substringAfter", &args)?;
                args.extend([N(if default { 2 } else { 0 }), N(0)]);
                let value = invoke(
                    &mut vm,
                    "Lkotlin/text/StringsKt;",
                    "substringAfter$default",
                    &args,
                )?;
                if !default {
                    assert!(direct == value);
                }
                actual.push(value.text()?.to_owned());
            }
            assert_eq!(actual.join("|"), expected);
        }
        Ok(())
    }
    #[test]
    fn linked_set_deduplicates_across_collection_views() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let class = "Ljava/util/LinkedHashSet;";
        let set = vm.alloc(class)?;
        invoke(&mut vm, class, "<init>", &[set.clone(), N(16)])?;
        for (view, key, added) in [
            (class, "B", 1),
            ("Ljava/util/Collection;", "A", 1),
            ("Ljava/util/Set;", "B", 0),
        ] {
            assert_eq!(
                invoke(&mut vm, view, "add", &[set.clone(), S(key.into())])?.num()?,
                added
            );
        }
        let copy = vm.alloc(class)?;
        invoke(&mut vm, class, "<init>", &[copy.clone(), set.clone()])?;
        assert_eq!(
            invoke(&mut vm, class, "addAll", &[copy.clone(), set])?.num()?,
            0
        );
        invoke(&mut vm, class, "remove", &[copy.clone(), S("B".into())])?;
        invoke(&mut vm, class, "add", &[copy.clone(), S("B".into())])?;
        let iter = invoke(&mut vm, class, "iterator", &[copy])?;
        for key in ["A", "B"] {
            assert_eq!(
                invoke(
                    &mut vm,
                    "Ljava/util/Iterator;",
                    "next",
                    std::slice::from_ref(&iter)
                )?
                .text()?,
                key
            );
        }
        Ok(())
    }
    #[test]
    fn resolved_urls_preserve_query_and_escapes_without_granting_network() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let class = "Lokhttp3/HttpUrl;";
        let base = vm.alloc(class)?;
        vm.set(&base, "url", S("https://example.org/dir/list?p=1".into()))?;
        assert!(invoke(&mut vm, class, "isHttps", std::slice::from_ref(&base))? == N(1));
        let builder = invoke(&mut vm, class, "newBuilder", std::slice::from_ref(&base))?;
        for field in ["username", "password"] {
            invoke(
                &mut vm,
                "Lokhttp3/HttpUrl$Builder;",
                field,
                &[builder.clone(), S("".into())],
            )?;
            assert!(invoke(
                &mut vm,
                "Lokhttp3/HttpUrl$Builder;",
                field,
                &[builder.clone(), S("blocked".into())]
            )
            .is_err());
        }
        let client = vm.alloc("Lokhttp3/OkHttpClient;")?;
        let jar = invoke(&mut vm, "Lokhttp3/OkHttpClient;", "cookieJar", &[client])?;
        let cookies = invoke(
            &mut vm,
            "Lokhttp3/CookieJar;",
            "loadForRequest",
            &[jar, base.clone()],
        )?;
        assert!(vm.get(&cookies)?.items.is_empty());
        for (link, expected) in [
            (
                "../title%2Fone?q=a%20b",
                "https://example.org/title%2Fone?q=a%20b",
            ),
            ("?titleId=123", "https://example.org/dir/list?titleId=123"),
            ("a b", "https://example.org/dir/a%20b"),
            ("https://other.invalid/", "https://other.invalid/"),
            ("#a", "https://example.org/dir/list?p=1#a"),
        ] {
            let url = invoke(&mut vm, class, "resolve", &[base.clone(), S(link.into())])?;
            assert_eq!(
                invoke(&mut vm, class, "toString", &[url])?.text()?,
                expected
            );
        }
        for link in [
            "https://[",
            "https://bad host/",
            "file:///a",
            "ftp://example.org",
            "https://host:bad",
        ] {
            assert!(invoke(&mut vm, class, "resolve", &[base.clone(), S(link.into())])? == N(0));
        }
        assert_eq!(vm.calls, 0);
        Ok(())
    }

    #[test]
    fn edits_are_staged_typed_and_isolated_by_file() -> Result<()> {
        use crate::store::{EDIT, PREF};
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 1 << 20;
        let context = "Landroid/content/Context;";
        let a = invoke(
            &mut vm,
            context,
            "getSharedPreferences",
            &[N(0), S("one".into()), N(0)],
        )?;
        let b = invoke(
            &mut vm,
            context,
            "getSharedPreferences",
            &[N(0), S("two".into()), N(0)],
        )?;
        let e = invoke(&mut vm, PREF, "edit", std::slice::from_ref(&a))?;
        let key = S("demo".into());
        let has =
            |vm: &mut Vm<'_>, r: &V| invoke(vm, PREF, "contains", &[r.clone(), key.clone()])?.num();
        invoke(
            &mut vm,
            EDIT,
            "putString",
            &[e.clone(), key.clone(), S("alpha".into())],
        )?;
        assert_eq!(has(&mut vm, &a)?, 0);
        assert_eq!(
            invoke(&mut vm, EDIT, "commit", std::slice::from_ref(&e))?.num()?,
            1
        );
        assert_eq!(has(&mut vm, &b)?, 0);
        let wrapper = "Landroid/content/ContextWrapper;";
        let args = [N(0), S("one".into()), N(0)];
        let same = invoke(&mut vm, wrapper, "getSharedPreferences", &args)?;
        assert_eq!(has(&mut vm, &same)?, 1);
        assert!(invoke(
            &mut vm,
            wrapper,
            "getSharedPreferences",
            &[N(0), S("one".into()), N(1)]
        )
        .is_err());
        assert_eq!(
            invoke(&mut vm, PREF, "getString", &[a.clone(), key.clone(), N(0)])?.text()?,
            "alpha"
        );
        assert!(invoke(&mut vm, PREF, "getInt", &[a.clone(), key.clone(), N(0)]).is_err());
        invoke(&mut vm, EDIT, "remove", &[e.clone(), key.clone()])?;
        invoke(&mut vm, EDIT, "apply", std::slice::from_ref(&e))?;
        assert_eq!(has(&mut vm, &a)?, 0);
        for (suffix, v) in [
            ("Int", 3),
            ("Boolean", 1),
            ("Long", i64::MAX),
            ("Float", 42),
        ] {
            invoke(
                &mut vm,
                EDIT,
                &format!("put{suffix}"),
                &[e.clone(), key.clone(), N(v)],
            )?;
            invoke(&mut vm, EDIT, "clear", std::slice::from_ref(&e))?;
            invoke(&mut vm, EDIT, "apply", std::slice::from_ref(&e))?;
            assert_eq!(
                invoke(
                    &mut vm,
                    PREF,
                    &format!("get{suffix}"),
                    &[a.clone(), key.clone(), N(0)]
                )?
                .num()?,
                v
            );
        }
        invoke(&mut vm, EDIT, "clear", std::slice::from_ref(&e))?;
        invoke(&mut vm, EDIT, "commit", &[e])?;
        assert_eq!(has(&mut vm, &a)?, 0);
        assert_eq!(has(&mut vm, &b)?, 0);
        Ok(())
    }

    #[test]
    fn headers_and_random_reject_invalid_inputs() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let of = Member {
            key: Default::default(),
            class: "Lokhttp3/Headers$Companion;".into(),
            name: "of".into(),
            code: None,
            shorty: None,
        };
        let values = vm.alloc("[Ljava/lang/String;")?;
        for items in [
            vec![S("key".into())],
            vec![S("".into()), S("ok".into())],
            vec![S("accept".into()), S("bad\r\nheader".into())],
        ] {
            vm.edit(&values)?.items = items;
            assert!(vm.host(&of, &[N(0), values.clone()], 0).is_err());
        }
        let random = Member {
            key: Default::default(),
            class: "Lkotlin/ranges/RangesKt;".into(),
            name: "random".into(),
            code: None,
            shorty: None,
        };
        let range = vm.alloc("Lkotlin/ranges/CharRange;")?;
        let rng = vm.alloc("Lkotlin/random/Random;")?;
        assert!(vm.host(&random, &[range, rng], 0).is_err());
        Ok(())
    }

    #[test]
    fn listing_budget_stops_after_twelve_and_rejects_origin_changes() -> Result<()> {
        struct Web;
        impl crate::Host for Web {
            fn get(
                &self,
                _: &url::Url,
                _: &crate::Headers,
                _: &AtomicBool,
            ) -> Result<crate::Response> {
                Ok(crate::Response {
                    status: 200,
                    headers: Default::default(),
                    body: String::new(),
                })
            }
        }
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.host = Some(&Web);
        let call = vm.alloc("Lokhttp3/Call;")?;
        let request = vm.alloc("Lokhttp3/Request;")?;
        vm.set(&call, "request", request.clone())?;
        let link = "https://example.org/item";
        vm.set(&request, "url", S(link.into()))?;
        vm.calls = 8;
        assert!(vm.exchange(&call, true).is_err());
        vm.calls = 8;
        vm.listing_origin = Some(url::Url::parse(link)?.origin());
        for _ in 0..4 {
            vm.exchange(&call, true)?;
        }
        assert!(vm.exchange(&call, true).is_err());
        vm.calls = 8;
        vm.set(&request, "url", S("https://another.example.org/".into()))?;
        assert!(vm.exchange(&call, true).is_err());
        assert!(vm.listing_origin.is_none());
        Ok(())
    }
    #[test]
    fn waits_take_time_except_while_probing() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 1 << 10;
        const THREAD: &str = "Ljava/lang/Thread;";
        const CONDITION: &str = "Ljava/util/concurrent/locks/Condition;";
        let start = std::time::Instant::now();
        vm.pace = Some(0);
        invoke(&mut vm, THREAD, "sleep", &[N(60_000), N(0)])?;
        let condition = vm.alloc(CONDITION)?;
        let nanos = [condition, N(5_000_000), N(0)];
        invoke(&mut vm, CONDITION, "awaitNanos", &nanos)?;
        let now = invoke(&mut vm, "Landroid/os/SystemClock;", "elapsedRealtime", &[])?;
        assert_eq!(now.num()?, 60_005);
        assert!(start.elapsed().as_secs() < 5);
        vm.pace = None;
        invoke(&mut vm, THREAD, "sleep", &[N(30), N(0)])?;
        assert!(start.elapsed().as_millis() >= 30);
        assert!(invoke(&mut vm, THREAD, "sleep", &[N(60_000), N(0)]).is_err());
        cancel.store(true, Ordering::Relaxed);
        assert!(invoke(&mut vm, THREAD, "sleep", &[N(1000), N(0)]).is_err());
        Ok(())
    }
    #[test]
    fn image_request_asks_for_the_page_image() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let source = vm.alloc(HTTP)?;
        let page = vm.alloc("Leu/kanade/tachiyomi/source/model/Page;")?;
        vm.set(&page, "imageUrl", S("https://example.org/1.png".into()))?;
        let asked = vm.http_builtin(HTTP, "imageRequest", &[source, page])?;
        let fields = &vm.get(&asked)?.fields;
        assert_eq!(fields["url"].text()?, "https://example.org/1.png");
        assert!(matches!(fields["headers"], R(_)));
        Ok(())
    }
    #[test]
    fn video_preserves_bounded_track_lists() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let video = vm.alloc(VIDEO)?;
        let track = vm.alloc(TRACK)?;
        let init = Member {
            key: Default::default(),
            class: TRACK.into(),
            name: "<init>".into(),
            code: None,
            shorty: None,
        };
        vm.host(
            &init,
            &[
                track.clone(),
                S("https://example.org/sub.vtt".into()),
                S("en".into()),
            ],
            0,
        )?;
        let tracks = vm.alloc("Ljava/util/List;")?;
        vm.edit(&tracks)?.items.push(track.clone());
        for k in ["subtitleTracks", "audioTracks"] {
            vm.set(&video, k, tracks.clone())?;
        }
        let item = vm.model(&video, &mut 1024)?;
        assert_eq!(
            item["subtitleTracks"][0],
            serde_json::json!({"url":"https://example.org/sub.vtt","lang":"en"})
        );
        assert_eq!(item["audioTracks"], item["subtitleTracks"]);
        assert!(vm.model(&video, &mut 1).is_err());
        vm.edit(&tracks)?.items.resize(65, track);
        assert!(vm.model(&video, &mut 100000).is_err());
        Ok(())
    }
    #[test]
    fn matches_calendars_and_zones_follow_the_platform() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 1 << 16;
        vm.steps = 5000;
        let s = |x: &str| S(x.into());
        const RE: &str = "Lkotlin/text/Regex;";
        const MATCH: &str = "Lkotlin/text/MatchResult;";
        let re = vm.alloc(RE)?;
        invoke(&mut vm, RE, "<init>", &[re.clone(), s("([0-9]+)(x)?")])?;
        let found = invoke(
            &mut vm,
            RE,
            "find$default",
            &[re, s("😀가 12"), N(0), N(2), N(0)],
        )?;
        let range = invoke(&mut vm, MATCH, "getRange", &[found.clone()])?;
        const RANGE: &str = "Lkotlin/ranges/IntRange;";
        assert_eq!(
            invoke(&mut vm, RANGE, "getFirst", &[range.clone()])?.num()?,
            4
        );
        assert_eq!(invoke(&mut vm, RANGE, "getLast", &[range])?.num()?, 5);
        let groups = invoke(&mut vm, MATCH, "getGroups", &[found])?;
        const GROUPS: &str = "Lkotlin/text/MatchGroupCollection;";
        let first = invoke(&mut vm, GROUPS, "get", &[groups.clone(), N(1)])?;
        assert_eq!(
            invoke(&mut vm, "Lkotlin/text/MatchGroup;", "getValue", &[first])?.text()?,
            "12"
        );
        assert!(invoke(&mut vm, GROUPS, "get", &[groups, N(2)])? == N(0));

        let list = vm.alloc("Ljava/util/ArrayList;")?;
        vm.edit(&list)?.items = vec![s("a"), s("b")];
        const LIST: &str = "Ljava/util/List;";
        const ITER: &str = "Ljava/util/ListIterator;";
        let it = invoke(&mut vm, LIST, "listIterator", &[list, N(2)])?;
        for want in ["b", "a"] {
            assert_eq!(
                invoke(&mut vm, ITER, "hasPrevious", &[it.clone()])?.num()?,
                1
            );
            assert_eq!(
                invoke(&mut vm, ITER, "previous", &[it.clone()])?.text()?,
                want
            );
        }
        assert_eq!(invoke(&mut vm, ITER, "hasPrevious", &[it])?.num()?, 0);

        // 2024-03-31T10:00:00Z, one month back stays inside February.
        let march = 1_711_879_200_000;
        let february = calendar_add(march, 2, -1)?;
        assert_eq!(
            (calendar_get(february, 2)?, calendar_get(february, 5)?),
            (1, 29)
        );
        assert_eq!(calendar_add(march, 5, -1)?, march - 86_400_000);

        let hour = 3_600_000;
        assert_eq!(zone_shift("Asia/Seoul", march, true), 9 * hour);
        assert_eq!(zone_shift("GMT+05:30", march, true), 5 * hour + hour / 2);
        assert_eq!(zone_shift("GMT-0800", march, false), -8 * hour);
        assert_eq!(zone_shift("nowhere", march, true), 0);
        assert_eq!(zone_shift("America/New_York", march, false), -4 * hour);
        assert_eq!(
            zone_shift("America/New_York", 1_704_153_600_000, false),
            -5 * hour
        );
        assert!(has_offset("yyyy-MM-dd'T'HH:mm:ssZ") && !has_offset("HH:mm:ss 'GMTZ'"));
        const FORMAT: &str = "Ljava/text/SimpleDateFormat;";
        let format = vm.alloc(FORMAT)?;
        invoke(
            &mut vm,
            FORMAT,
            "<init>",
            &[format.clone(), s("yyyy-MM-dd HH:mm")],
        )?;
        let zone = invoke(
            &mut vm,
            "Ljava/util/TimeZone;",
            "getTimeZone",
            &[s("Asia/Seoul")],
        )?;
        invoke(
            &mut vm,
            "Ljava/text/DateFormat;",
            "setTimeZone",
            &[format.clone(), zone],
        )?;
        let date = invoke(
            &mut vm,
            FORMAT,
            "parse",
            &[format.clone(), s("1970-01-01 09:00")],
        )?;
        assert_eq!(vm.get(&date)?.fields["ms"].num()?, 0);
        assert_eq!(
            invoke(&mut vm, FORMAT, "format", &[format, date])?.text()?,
            "1970-01-01 09:00"
        );

        const TEXT: &str = "Lkotlin/text/StringsKt;";
        let windows = invoke(
            &mut vm,
            TEXT,
            "windowed$default",
            &[s("abcde"), N(2), N(2), N(0), N(4), N(0)],
        )?;
        assert!(vm.get(&windows)?.items == [s("ab"), s("cd")]);
        let order = invoke(&mut vm, TEXT, "getCASE_INSENSITIVE_ORDER", &[N(0)])?;
        assert_eq!(vm.host_compare(&order, &s("abc"), &s("ABC"))?, 0);
        assert_eq!(vm.host_compare(&order, &s("a"), &s("B"))?, -1);
        Ok(())
    }
    #[test]
    fn small_text_and_collection_calls_follow_kotlin() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 1 << 16;
        vm.steps = 5000;
        let text = |v: V| v.text().map(str::to_owned);
        let s = |x: &str| S(x.into());
        assert_eq!(
            text(invoke(
                &mut vm,
                "Lkotlin/text/StringsKt;",
                "replace",
                &[s("aXbx"), s("x"), s("$1"), N(1)]
            )?)?,
            "a$1b$1"
        );
        assert_eq!(
            text(invoke(
                &mut vm,
                "Lkotlin/text/CharsKt;",
                "titlecase",
                &[N('m' as i64)]
            )?)?,
            "M"
        );
        let re = vm.alloc("Lkotlin/text/Regex;")?;
        invoke(
            &mut vm,
            "Lkotlin/text/Regex;",
            "<init>",
            &[re.clone(), s("[0-9]+")],
        )?;
        assert_eq!(
            text(invoke(
                &mut vm,
                "Lkotlin/text/Regex;",
                "replaceFirst",
                &[re, s("a1b22"), s("-")]
            )?)?,
            "a-b22"
        );
        let list = vm.alloc("Ljava/util/ArrayList;")?;
        vm.edit(&list)?.items = vec![s("b"), s("c"), s("a")];
        const KT: &str = "Lkotlin/collections/CollectionsKt;";
        assert_eq!(
            text(invoke(&mut vm, KT, "maxOrNull", &[list.clone()])?)?,
            "c"
        );
        invoke(&mut vm, KT, "sort", &[list.clone()])?;
        assert!(vm.get(&list)?.items == [s("a"), s("b"), s("c")]);
        let rest = invoke(&mut vm, KT, "minus", &[list.clone(), s("b")])?;
        assert!(vm.get(&rest)?.items == [s("a"), s("c")]);
        let map = vm.alloc("Ljava/util/LinkedHashMap;")?;
        vm.edit(&map)?.items = vec![s("k2"), N(2), s("k1"), N(1)];
        let sorted = invoke(
            &mut vm,
            "Lkotlin/collections/MapsKt;",
            "toSortedMap",
            &[map],
        )?;
        assert!(vm.get(&sorted)?.items == [s("k1"), N(1), s("k2"), N(2)]);
        Ok(())
    }
    #[test]
    fn html_predicates_and_own_text_match_their_subject() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 1 << 18;
        vm.steps = 5000;
        let doc=invoke(&mut vm,"Lorg/jsoup/Jsoup;","parse",&[S(r#"<div class="genxed"><a>A</a></div><li>Genre: <a>B</a></li><li>Other <a>C</a></li><iframe src=""></iframe><iframe src="/movie"></iframe><p>가</p><p><i>가</i></p><div><h3>Synopsis</h3><div>Story</div></div><div><h3>Title</h3><div>Other</div></div><ul><li class="key">Author</li><li><a>Writer</a></li></ul><a class="pagination-item">Next</a><a class="pagination-item">Back</a><a class="next">End</a>"#.into())])?;
        let nodes = invoke(
            &mut vm,
            "Lorg/jsoup/nodes/Document;",
            "select",
            &[doc.clone(), S("li".into())],
        )?;
        let first = invoke(
            &mut vm,
            "Lorg/jsoup/select/Elements;",
            "selectFirst",
            &[nodes.clone(), S("a".into())],
        )?;
        assert_eq!(vm.get(&first)?.fields["text"].text()?, "B");
        assert_eq!(
            invoke(
                &mut vm,
                "Lorg/jsoup/select/Elements;",
                "selectFirst",
                &[nodes, S("img".into())]
            )?
            .num()?,
            0
        );
        for (selector, expected) in [
            ("div.genxed > a, li:contains(Genre:) a", 2),
            ("iframe[src~=.]", 1),
            ("p:containsOwn(가)", 1),
            ("div:has(> h3:contains(Synopsis)) > div", 1),
            ("ul:has(> .key:contains(Author)) a", 1),
            ("ul:has(> a:contains(Writer)) a", 0),
            ("ul:has(a:contains(Writer)) a", 1),
            ("ul li:eq(1)", 1),
            ("ul li:eq(0)", 1),
            ("a:matchesOwn(^Next$)", 1),
            ("li:matchesOwn(^Genre)", 1),
            ("li:matchesOwn(B)", 0),
            (
                "link[rel=next], a.pagination-item:contains(Next), a.next",
                2,
            ),
            ("p:contains(가)", 2),
            ("p:not(p:containsOwn(가))", 1),
        ] {
            let nodes = invoke(
                &mut vm,
                "Lorg/jsoup/nodes/Document;",
                "select",
                &[doc.clone(), S(selector.into())],
            )?;
            assert_eq!(vm.get(&nodes)?.items.len(), expected, "{selector}");
        }
        Ok(())
    }

    #[test]
    fn buffer_consumption_headers_locales_and_nullable_text() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 4096;
        vm.steps = 500;
        let buffer = "Lokio/Buffer;";
        let b = vm.alloc(buffer)?;
        invoke(&mut vm, buffer, "<init>", std::slice::from_ref(&b))?;
        invoke(&mut vm, buffer, "writeUtf8", &[b.clone(), S("가".into())])?;
        let bytes = invoke(
            &mut vm,
            "Lokio/ByteString$Companion;",
            "decodeHex",
            &[N(0), S("21".into())],
        )?;
        invoke(&mut vm, buffer, "write", &[b.clone(), bytes])?;
        assert_eq!(
            invoke(&mut vm, buffer, "getByte", &[b.clone(), N(0), N(0)])?.num()?,
            -22
        );
        assert!(invoke(&mut vm, buffer, "getByte", &[b.clone(), N(4), N(0)]).is_err());
        for expected in ["가!", ""] {
            assert_eq!(
                invoke(&mut vm, buffer, "readUtf8", std::slice::from_ref(&b))?.text()?,
                expected
            );
        }
        let request = "Lokhttp3/Request;";
        let req = vm.alloc(request)?;
        assert_eq!(
            invoke(&mut vm, request, "body", std::slice::from_ref(&req))?.num()?,
            0
        );
        let body = vm.alloc("Lokhttp3/RequestBody;")?;
        vm.set(&req, "post", body.clone())?;
        assert!(invoke(&mut vm, request, "body", &[req])? == body);
        let response = "Lokhttp3/Response;";
        let rb = "Lokhttp3/Response$Builder;";
        let r = vm.alloc(response)?;
        let h = vm.alloc("Lokhttp3/Headers;")?;
        vm.set(&h, "test", S("old".into()))?;
        vm.set(&r, "headers", h.clone())?;
        let builder = invoke(&mut vm, response, "newBuilder", &[r])?;
        invoke(
            &mut vm,
            rb,
            "header",
            &[builder.clone(), S("Test".into()), S("new".into())],
        )?;
        let new = invoke(&mut vm, rb, "build", &[builder])?;
        let updated = invoke(&mut vm, response, "headers", &[new])?;
        assert_eq!(vm.get(&h)?.fields["test"].text()?, "old");
        assert_eq!(vm.get(&updated)?.fields["test"].text()?, "new");
        let it = invoke(&mut vm, "Lokhttp3/Headers;", "iterator", &[updated])?;
        let pair = invoke(
            &mut vm,
            "Ljava/util/Iterator;",
            "next",
            std::slice::from_ref(&it),
        )?;
        assert_eq!(vm.get(&pair)?.fields["getFirst"].text()?, "test");
        assert_eq!(vm.get(&pair)?.fields["getSecond"].text()?, "new");
        assert_eq!(
            invoke(&mut vm, "Ljava/util/Iterator;", "hasNext", &[it])?.num()?,
            0
        );
        let locale = "Ljava/util/Locale$Builder;";
        let l = vm.alloc(locale)?;
        invoke(&mut vm, locale, "<init>", std::slice::from_ref(&l))?;
        invoke(&mut vm, locale, "setLanguage", &[l.clone(), S("KO".into())])?;
        let ko = invoke(&mut vm, locale, "build", std::slice::from_ref(&l))?;
        assert!(invoke(&mut vm, locale, "setLanguage", &[l, S("ko-KR".into())]).is_err());
        assert_eq!(
            invoke(&mut vm, "Ljava/util/Locale;", "getLanguage", &[ko])?.text()?,
            "ko"
        );
        for (a, b, ignore, expected) in [
            (N(0), N(0), 0, 1),
            (N(0), S("".into()), 1, 0),
            (S("Σ".into()), S("ς".into()), 1, 1),
            (S("a".into()), S("A".into()), 0, 0),
            (S("ß".into()), S("SS".into()), 1, 0),
        ] {
            assert_eq!(
                invoke(
                    &mut vm,
                    "Lkotlin/text/StringsKt;",
                    "equals",
                    &[a, b, N(ignore)]
                )?
                .num()?,
                expected
            );
        }
        Ok(())
    }

    #[test]
    fn index_and_repeat_use_utf16_and_bound_allocations() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let ty = "Lkotlin/text/StringsKt;";
        let args = [S("🎨가가".into()), S("가".into()), N(0), N(0), N(6), N(0)];
        assert_eq!(invoke(&mut vm, ty, "indexOf$default", &args)?.num()?, 2);
        assert_eq!(invoke(&mut vm, ty, "lastIndexOf$default", &args)?.num()?, 3);
        assert_eq!(
            invoke(&mut vm, ty, "repeat", &[S("꽃".into()), N(2)])?.text()?,
            "꽃꽃"
        );
        assert!(invoke(&mut vm, ty, "repeat", &[S("a".into()), N(i64::MAX)]).is_err());
        assert!(invoke(&mut vm, ty, "repeat", &[S("a".into()), N(-1)]).is_err());
        let pad =
            |vm: &mut Vm, width| invoke(vm, ty, "padStart", &[S("7".into()), N(width), N(48)]);
        assert_eq!(pad(&mut vm, 3)?.text()?, "007");
        assert_eq!(pad(&mut vm, 0)?.text()?, "7");
        assert!(pad(&mut vm, i64::MAX).is_err());
        Ok(())
    }

    #[test]
    fn a_platform_collator_sorts_without_code_in_the_package() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let collator = invoke(&mut vm, "Ljava/text/Collator;", "getInstance", &[N(0)])?;
        let list = vm.alloc("Ljava/util/ArrayList;")?;
        for word in ["banana", "Apple", "apple", "가", "cherry"] {
            vm.edit(&list)?.items.push(S(word.into()));
        }
        let ty = "Lkotlin/collections/CollectionsKt;";
        let sorted = invoke(&mut vm, ty, "sortedWith", &[list.clone(), collator])?;
        let words = vm.get(&sorted)?.items.iter().map(V::text);
        assert_eq!(
            words.collect::<Result<Vec<_>>>()?,
            ["apple", "Apple", "banana", "cherry", "가"]
        );
        assert!(invoke(&mut vm, ty, "sortedWith", &[list.clone(), list]).is_err());
        Ok(())
    }

    #[test]
    fn date_patterns_read_like_simple_date_format() -> Result<()> {
        let read = |text: &str, pattern: &str| -> Result<Option<i64>> {
            Ok(parse_date(text, &date_pattern(pattern)?))
        };
        let day = 86_400_000;
        assert_eq!(read("Jan 2, 1970", "MMM d, yyyy")?, Some(day));
        assert_eq!(read("02/01/1970", "dd/MM/yyyy")?, Some(day));
        assert_eq!(
            read("January 02, 1970 trailing", "MMMM dd, yyyy")?,
            Some(day)
        );
        assert_eq!(
            read("1970-01-02 01:30", "yyyy-MM-dd HH:mm")?,
            Some(day + 5_400_000)
        );
        assert_eq!(
            read("1970-01-02T09:00:00+0900", "yyyy-MM-dd'T'HH:mm:ssZ")?,
            Some(day)
        );
        assert_eq!(
            read("1970-01-02T00:00:00.250Z", "yyyy-MM-dd'T'HH:mm:ss.SSSX")?,
            Some(day + 250)
        );
        assert_eq!(read("2 PM", "h a")?, Some(50_400_000));
        assert_eq!(read("Jan 2", "MMM d")?, Some(day));
        assert_eq!(read("2 enero 1970", "d MMMM yyyy")?, None);
        assert_eq!(read("", "yyyy")?, None);
        assert!(date_pattern("yyyy-ww").is_err());
        assert_eq!(
            date_pattern("d 'de' MMMM''yy, 100%")?,
            "%-d de %B'%y, 100%%"
        );
        Ok(())
    }

    #[test]
    fn bytes_print_as_hex_and_integers_in_a_radix() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let text = |vm: &mut Vm, n| invoke(vm, "Ljava/lang/Integer;", "toString", &[N(n), N(16)]);
        assert_eq!(text(&mut vm, 255)?.text()?, "ff");
        assert_eq!(text(&mut vm, -26)?.text()?, "-1a");
        assert_eq!(text(&mut vm, 0)?.text()?, "0");
        let boxed = invoke(&mut vm, "Ljava/lang/Byte;", "valueOf", &[N(-3)])?;
        let values = vm.alloc("[Ljava/lang/Object;")?;
        vm.edit(&values)?.items.push(boxed);
        let hex = invoke(
            &mut vm,
            "Ljava/lang/String;",
            "format",
            &[S("%02x".into()), values],
        )?;
        assert_eq!(hex.text()?, "fd");
        Ok(())
    }

    #[test]
    fn numeric_conversions_and_double_arithmetic() -> Result<()> {
        // 7 / 2, truncated toward zero after DEX double division.
        assert_eq!(
            run_registers(
                4,
                &[0x7012, 0x0083, 0x2212, 0x2283, 0x20ce, 0x008a, 0x000f],
                false
            )?,
            3
        );
        assert_eq!(
            run_registers(
                4,
                &[0x9012, 0x0083, 0x2212, 0x2283, 0x00ae, 0x0200, 0x008a, 0x000f],
                false
            )?,
            -3
        );
        Ok(())
    }

    fn run(words: &[u16], cancel: bool) -> Result<i64> {
        run_registers(1, words, cancel)
    }
    fn run_registers(registers: u8, words: &[u16], cancel: bool) -> Result<i64> {
        let (dex, m) = guest(registers, words);
        let dexes = Program::default();
        let cancelled = AtomicBool::new(cancel);
        let mut vm = fixture(&dexes, &cancelled);
        vm.execute(&dex, &m, &[], 0)?.num()
    }
    fn guest(registers: u8, words: &[u16]) -> (Dex, Member) {
        let mut data = vec![0; 16];
        data[0] = registers;
        data[12] = words.len() as u8;
        for word in words {
            data.extend(word.to_le_bytes())
        }
        let dex = Dex {
            data,
            strings: vec![],
            types: vec![],
            fields: vec![],
            public_fields: Default::default(),
            default_statics: Default::default(),
            bridges: Default::default(),
            bodies: Default::default(),
            methods: vec![],
        };
        let m = Member {
            key: Default::default(),
            class: "LTest;".into(),
            name: "count".into(),
            code: Some(0),
            shorty: None,
        };
        (dex, m)
    }
    #[test]
    fn literal_and_branch() {
        assert_eq!(run(&[0xe012, 0x00da, 0xfb00, 0x000f], false).unwrap(), 10);
        assert!(run(&[0x1012, 0x00db, 0, 0x000f], false).is_err());
        assert_eq!(
            run(&[0xe012, 0x00d8, 0x0100, 0x0039, 0xfffe, 0x000f], false).unwrap(),
            0
        );
        assert_eq!(
            run(&[0x0018, 0xffff, 0xffff, 0xffff, 0x7fff, 0x0010], false).unwrap(),
            i64::MAX
        );
    }
    #[test]
    fn bad_indices_truncation_unsupported_op_and_cancel() {
        for words in [
            &[0x010f][..],
            &[0x0018],
            &[0x001a, 0x0001],
            &[0xff28],
            &[0xfe],
            &[0x0028],
        ] {
            assert!(run(words, false).is_err())
        }
        assert!(run(&[0x000f], true).is_err())
    }

    #[test]
    fn xml_tags_and_parser_limits() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        vm.steps = 1024;
        let parser = invoke(&mut vm, "Lorg/jsoup/parser/Parser;", "xmlParser", &[])?;
        let xml = r#"<rss xmlns:media="https://example.org/"><item><link>https://example.org/</link><title><![CDATA[테스트 & A]]></title><media:content url="cover.png"/></item></rss>"#;
        let doc = invoke(
            &mut vm,
            "Lorg/jsoup/Jsoup;",
            "parse",
            &[
                S(xml.into()),
                N(0),
                S("https://example.org/".into()),
                parser,
            ],
        )?;
        let item = vm.xml_select(&doc, "item", true)?;
        for (key, prop, expected) in [
            ("link", "text", "https://example.org/"),
            ("title", "text", "테스트 & A"),
            ("media|content", "@url", "cover.png"),
        ] {
            let child = vm.xml_select(&item, key, true)?;
            assert_eq!(vm.get(&child)?.fields[prop].text()?, expected);
        }
        for bad in ["<!DOCTYPE a><a/>", "<item><link></item>", &"<a>".repeat(66)] {
            assert!(vm.xml_document(bad, &N(0)).is_err());
        }
        Ok(())
    }
    #[test]
    fn utf16_and_overlapping_array_writes() -> Result<()> {
        let dex = Program::default();
        let stop = AtomicBool::new(false);
        let mut vm = fixture(&dex, &stop);
        let a = vm.alloc("[C")?;
        vm.edit(&a)?.items = vec![N(0); 4];
        invoke(
            &mut vm,
            "Ljava/lang/String;",
            "getChars",
            &[S("a🌏나".into()), N(1), N(4), a.clone(), N(0)],
        )?;
        invoke(
            &mut vm,
            "Ljava/lang/System;",
            "arraycopy",
            &[a.clone(), N(0), a.clone(), N(1), N(3)],
        )?;
        let units: Vec<_> = vm
            .get(&a)?
            .items
            .iter()
            .skip(1)
            .map(|x| x.num().unwrap() as u16)
            .collect();
        assert_eq!(String::from_utf16(&units)?, "🌏나");
        assert!(invoke(
            &mut vm,
            "Ljava/lang/System;",
            "arraycopy",
            &[a.clone(), N(0), a.clone(), N(2), N(3)]
        )
        .is_err());
        let incompatible = vm.alloc("[B")?;
        assert!(invoke(
            &mut vm,
            "Ljava/lang/System;",
            "arraycopy",
            &[a, N(0), incompatible, N(0), N(0)]
        )
        .is_err());
        Ok(())
    }
    #[test]
    fn deferred_completes_once_and_never_invents_a_result() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let class = "Lkotlinx/coroutines/CompletableDeferred;";
        let d = invoke(
            &mut vm,
            "Lkotlinx/coroutines/CompletableDeferredKt;",
            "CompletableDeferred$default",
            &[N(0), N(1), N(0)],
        )?;
        assert!(invoke(&mut vm, class, "await", &[d.clone(), N(0)]).is_err());
        assert_eq!(
            invoke(&mut vm, class, "isCompleted", std::slice::from_ref(&d))?.num()?,
            0
        );
        assert_eq!(
            invoke(&mut vm, class, "complete", &[d.clone(), S("ready".into())])?.num()?,
            1
        );
        assert_eq!(
            invoke(&mut vm, class, "complete", &[d.clone(), S("late".into())])?.num()?,
            0
        );
        assert_eq!(
            invoke(&mut vm, class, "await", &[d, N(0)])?.text()?,
            "ready"
        );
        Ok(())
    }

    #[test]
    fn format_collections_and_html_elements_in_order() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 65536;
        vm.steps = 1024;
        let list = vm.alloc("Ljava/util/ArrayList;")?;
        vm.edit(&list)?.items = vec![S("한".into()), N(0), list.clone()];
        assert_eq!(
            invoke(&mut vm, "Ljava/lang/Object;", "toString", &[list])?.text()?,
            "[한, null, (this Collection)]"
        );
        let doc = invoke(
            &mut vm,
            "Lorg/jsoup/Jsoup;",
            "parse",
            &[S("<b>a</b><b>b</b>".into())],
        )?;
        let items = invoke(
            &mut vm,
            "Lorg/jsoup/nodes/Document;",
            "select",
            &[doc, S("b".into())],
        )?;
        assert_eq!(
            invoke(&mut vm, "Ljava/lang/Object;", "toString", &[items])?.text()?,
            "<b>a</b>\n<b>b</b>"
        );
        Ok(())
    }

    #[test]
    fn java_digest_aliases_match_reference_bytes() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let class = "Ljava/security/MessageDigest;";
        let bytes = vm.alloc("[B")?;
        vm.edit(&bytes)?.items = vec![N(97), N(98), N(99)];
        for (alg, expected) in [
            (
                "SHA-256",
                "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            ),
            ("MD5", "900150983cd24fb0d6963f7d28e17f72"),
        ] {
            let h = invoke(&mut vm, class, "getInstance", &[S(alg.into())])?;
            let digest = invoke(&mut vm, class, "digest", &[h, bytes.clone()])?;
            let got: String = vm
                .get(&digest)?
                .items
                .iter()
                .map(|b| format!("{:02x}", b.num().unwrap() as u8))
                .collect();
            assert_eq!(got, expected);
        }
        Ok(())
    }

    #[test]
    fn limits_grow_only_with_what_was_received() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 40 << 20;
        assert_eq!((vm.room(4096), vm.object_room()), (4096, 16384));
        vm.receive(200 << 10)?;
        assert_eq!((vm.room(4096), vm.object_room()), (4096, 81920));
        assert!(vm.steps <= 1_500_000 && vm.bytes < 40 << 20);
        vm.receive(16 << 20)?;
        assert!(vm.room(4096) > 200_000 && vm.object_room() > 500_000);
        vm.receive(16 << 20)?;
        assert!(vm.receive(16 << 20).is_err());
        Ok(())
    }
    #[test]
    fn large_lists_decode_and_bombs_stop() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 40 << 20;
        vm.steps = 1_000_000;
        let config = vm.alloc("Lkotlinx/serialization/json/Json;")?;
        let text = vm.alloc("Lkotlinx/serialization/internal/StringSerializer;")?;
        let list = vm.alloc("Lkotlinx/serialization/internal/ArrayListSerializer;")?;
        vm.edit(&list)?.items = vec![text];
        let rows = format!("[{}\"end\"] ", "\"a\", ".repeat(100_000));
        let decode = |vm: &mut Vm, rows: &str| {
            let json = "Lkotlinx/serialization/json/Json;";
            let args = [config.clone(), list.clone(), S(rows.into())];
            invoke(vm, json, "decodeFromString", &args)
        };
        let fails = |result: Result<V>, why: &str| {
            let error = result.err().expect("accepted").to_string();
            assert!(error.contains(why), "{error}");
        };
        fails(decode(&mut vm, &rows), "array size");
        vm.receive(16 << 20)?;
        let out = decode(&mut vm, &rows)?;
        assert_eq!(vm.get(&out)?.items.len(), 100_001);
        assert!(vm.get(&out)?.items.last() == Some(&S("end".into())));
        for bad in ["[\"a\"", "[\"a\",]", "[\"a\"] x", "[\"a\" \"b\"]", "["] {
            assert!(decode(&mut vm, bad).is_err(), "{bad}");
        }
        fails(decode(&mut vm, &"[".repeat(1 << 20)), "EOF");
        let deep = format!("{}{}", "[".repeat(5000), "]".repeat(5000));
        fails(decode(&mut vm, &deep), "recursion");
        let bomb = format!("[[{}{{}}]]", "{},".repeat(300_000));
        fails(decode(&mut vm, &bomb), "memory limit");
        Ok(())
    }
    #[test]
    fn endless_guests_stop_after_a_large_answer() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        vm.bytes = 40 << 20;
        vm.receive(300 << 10)?;
        assert_eq!(vm.steps, 1_500_000);
        let (unit, method) = guest(1, &[0x0000, 0xff28]);
        let error = vm.execute(&unit, &method, &[], 0).err().context("ran on")?;
        assert!(error.to_string().contains("instruction limit"), "{error}");
        Ok(())
    }
    #[test]
    fn finished_calls_leave_only_what_is_reachable() -> Result<()> {
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let mut vm = fixture(&dex, &cancel);
        let old = vm.alloc("LOld;")?;
        let make = |vm: &mut Vm| {
            vm.alloc("LGarbage;")?;
            let (inner, outer) = (vm.alloc("LInner;")?, vm.alloc("LOuter;")?);
            vm.serial.insert(inner.index()?, serde_json::json!("가"));
            vm.set(&inner, "back", outer.clone())?;
            vm.edit(&outer)?.items.push(inner);
            Ok(outer)
        };
        let outer = vm.scoped(make)?;
        assert_eq!(vm.heap.len(), 3);
        let inner = vm.get(&outer)?.items[0].clone();
        assert_eq!(&*vm.get(&inner)?.class, "LInner;");
        assert!(vm.get(&inner)?.fields["back"] == outer);
        assert_eq!(vm.serial.get(&inner.index()?), Some(&"가".into()));
        // Something older, or a map outside the heap, may refer to any of it.
        vm.scoped(|vm| {
            let made = make(vm)?;
            vm.set(&old, "kept", made)?;
            Ok(N(0))
        })?;
        assert_eq!(vm.heap.len(), 6);
        vm.scoped(|vm| {
            vm.scoped(|vm| {
                vm.pin();
                make(vm)
            })?;
            Ok(N(0))
        })?;
        assert_eq!(vm.heap.len(), 9);
        vm.scoped(|vm| make(vm).map(|_| N(0)))?;
        assert_eq!(vm.heap.len(), 9);
        Ok(())
    }
    #[test]
    fn answers_are_reused_as_long_as_both_sides_allow() -> Result<()> {
        struct NoHost;
        impl crate::Host for NoHost {
            fn get(
                &self,
                _: &url::Url,
                _: &crate::Headers,
                _: &AtomicBool,
            ) -> Result<crate::Response> {
                bail!("offline")
            }
        }
        let dex = Program::default();
        let cancel = AtomicBool::new(false);
        let store = Default::default();
        let mut vm = fixture(&dex, &cancel);
        vm.host = Some(&NoHost);
        vm.responses = Some(&store);
        vm.bytes = 1 << 20;
        let mut asks = |path: &str, asked: (&str, i64), headers: &[(&str, &str)]| {
            let request = vm.alloc("Lokhttp3/Request;")?;
            vm.set(&request, "url", S(format!("https://a.test/{path}").into()))?;
            let control = vm.alloc("Lokhttp3/CacheControl;")?;
            vm.set(&control, asked.0, N(asked.1))?;
            vm.set(&request, "cacheControl", control)?;
            let mut asks = 0;
            for _ in 0..2 {
                let response = vm.through_cache(1 << 20, &request, |vm| {
                    asks += 1;
                    let kept = vm.alloc("Lokhttp3/Headers;")?;
                    for (name, value) in headers {
                        vm.set(&kept, name, S((*value).into()))?;
                    }
                    vm.response(200, request.clone(), kept, "본문".into())
                })?;
                let body = &vm.get(&response)?.fields["body"];
                assert_eq!(vm.get(body)?.fields["string"].text()?, "본문");
            }
            Ok::<_, anyhow::Error>(asks)
        };
        let fresh = ("cache-control", "public, max-age=300");
        assert_eq!(asks("fresh", ("maxAgeSeconds", 600), &[fresh])?, 1);
        assert_eq!(
            asks("aged", ("maxAgeSeconds", 600), &[fresh, ("age", "300")])?,
            2
        );
        assert_eq!(asks("strict", ("maxAgeSeconds", 0), &[fresh])?, 2);
        assert_eq!(asks("private", ("noStore", 1), &[fresh])?, 2);
        assert_eq!(asks("network", ("noCache", 1), &[fresh])?, 2);
        assert_eq!(asks("silent", ("maxAgeSeconds", 600), &[])?, 2);
        assert_eq!(
            asks("varies", ("maxAgeSeconds", 600), &[fresh, ("vary", "*")])?,
            2
        );
        let aged = [fresh, ("age", "400")];
        assert_eq!(asks("stale", ("maxStaleSeconds", 3600), &aged)?, 1);
        Ok(())
    }
}
