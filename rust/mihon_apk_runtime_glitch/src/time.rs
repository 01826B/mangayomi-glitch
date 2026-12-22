use crate::vm::{GuestException, Vm, V, V::*};
use anyhow::{bail, ensure, Context, Result};
use chrono::{DateTime, NaiveDate, NaiveDateTime, TimeZone, Utc};
use chrono_tz::Tz;

pub(crate) fn chrono_pattern(
    src: &str,
    strict: bool,
    token: fn(char, usize) -> Result<&'static str>,
) -> Result<String> {
    ensure!(src.len() <= 128, "date pattern length");
    let mut chars = src.chars().peekable();
    let mut out = String::new();
    let mut quoted = false;
    while let Some(c) = chars.next() {
        if c == '\'' {
            if (strict || !quoted) && chars.next_if_eq(&c).is_some() {
                out.push(c)
            } else {
                quoted = !quoted
            }
        } else if quoted || !c.is_ascii_alphabetic() {
            if c == '%' {
                out.push('%')
            }
            out.push(c)
        } else {
            let mut width = 1;
            while chars.next_if_eq(&c).is_some() {
                width += 1
            }
            out.push_str(token(c, width)?)
        }
    }
    ensure!(!strict || !quoted, "invalid date pattern");
    Ok(out)
}

fn pattern(src: &str) -> Result<String> {
    chrono_pattern(src, true, |c, width| {
        Ok(match (c, width) {
            ('y' | 'u', 4) => "%Y",
            ('y', 2) => "%y",
            ('M', 1) => "%-m",
            ('M', 2) => "%m",
            ('M', 3) => "%b",
            ('M', 4) => "%B",
            ('d', 1) => "%-d",
            ('d', 2) => "%d",
            ('H', 1 | 2) => "%H",
            ('h', 1 | 2) => "%I",
            ('m', 2) => "%M",
            ('s', 2) => "%S",
            ('a', 1) => "%p",
            ('X', 1..=3) => "%#z",
            ('S', 3) => "%3f",
            ('E', 3) => "%a",
            ('E', 4) => "%A",
            _ => bail!("unsupported date token {c}"),
        })
    })
}

fn parse_local(text: &str, fmt: &str, date: bool) -> Result<i64> {
    let mut variants = vec![fmt.to_string()];
    while let Some(template) = variants.pop() {
        if let Some((prefix, tail)) = template.split_once('[') {
            let (opt, end) = tail
                .split_once(']')
                .context("unclosed optional date token")?;
            ensure!(
                fmt.matches('[').count() <= 4 && !opt.contains('['),
                "optional date patterns"
            );
            variants.push(format!("{prefix}{end}"));
            variants.push(format!("{prefix}{opt}{end}"));
            continue;
        }
        let dt = if date {
            NaiveDate::parse_from_str(text, &template)
                .ok()
                .and_then(|d| d.and_hms_opt(0, 0, 0))
        } else {
            NaiveDateTime::parse_from_str(text, &template).ok()
        };
        if let Some(v) = dt {
            return Ok(v.and_utc().timestamp_millis());
        }
    }
    bail!("invalid local date")
}

impl Vm<'_> {
    pub fn java_time(&mut self, class: &str, method: &str, args: &[V]) -> Result<V> {
        let field = |r: &V, key: &str| self.get(r)?.fields.get(key).context("missing time value");
        let millis = |r: &V| field(r, "ms")?.num();
        let local = |r: &V| {
            Ok::<_, anyhow::Error>(
                DateTime::from_timestamp_millis(millis(r)?)
                    .context("date outside range")?
                    .naive_utc(),
            )
        };
        let zone = |r: &V| {
            field(r, "name")?
                .text()?
                .parse::<Tz>()
                .context("unknown time zone")
        };
        let now_in = |z: Option<&V>| {
            let tz = z.map(zone).transpose()?.unwrap_or(chrono_tz::UTC);
            anyhow::Ok(DateTime::<Utc>::from(std::time::SystemTime::now()).with_timezone(&tz))
        };
        let (kind, ms) = match (class, method, args) {
            ("Ljava/time/format/DateTimeFormatterBuilder;", "<init>", [r]) => {
                self.set(r, "pattern", S("".into()))?;
                return Ok(N(0));
            }
            ("Ljava/time/format/DateTimeFormatterBuilder;", "parseCaseInsensitive", [r]) => {
                return Ok(r.clone())
            }
            ("Ljava/time/format/DateTimeFormatterBuilder;", "appendPattern", [r, S(p)]) => {
                let old = field(r, "pattern")?.text()?;
                ensure!(old.len() + p.len() <= 128, "date pattern length");
                self.set(r, "pattern", S(format!("{old}{p}").into()))?;
                return Ok(r.clone());
            }
            ("Ljava/time/format/DateTimeFormatterBuilder;", "toFormatter", [r, ..])
            | ("Ljava/time/format/DateTimeFormatter;", "ofPattern", [r, ..]) => {
                let p = if matches!(r, S(_)) {
                    r.text()?
                } else {
                    field(r, "pattern")?.text()?
                };
                let fmt = pattern(p)?;
                return self.object(
                    "Ljava/time/format/DateTimeFormatter;",
                    "pattern",
                    S(fmt.into()),
                );
            }
            ("Ljava/time/format/DateTimeFormatter;", "withZone", [r, z]) => {
                zone(z)?;
                let fmt = self.with_fields(class, r)?;
                self.set(&fmt, "zone", z.clone())?;
                return Ok(fmt);
            }
            ("Ljava/time/format/DateTimeFormatter;", "getZone", [r]) => {
                return self.nullable(r, "zone")
            }
            ("Ljava/time/ZoneId;", "of", [S(_)]) | ("Ljava/time/ZoneId;", "systemDefault", []) => {
                let name = args.first().map(V::text).transpose()?.unwrap_or("UTC");
                let tz = name.parse::<Tz>().context("unknown time zone")?;
                return self.object(class, "name", S(tz.name().into()));
            }
            ("Ljava/time/LocalDate;" | "Ljava/time/LocalDateTime;", "parse", [S(s), fmt]) => {
                ensure!(s.len() <= 256, "date text length");
                (
                    class,
                    parse_local(
                        s,
                        field(fmt, "pattern")?.text()?,
                        class.ends_with("/LocalDate;"),
                    )
                    .map_err(|_| GuestException::BadDate)?,
                )
            }
            ("Ljava/time/LocalDate;", "now", []) | ("Ljava/time/LocalDate;", "now", [_]) => {
                let now = now_in(args.first())?;
                (
                    class,
                    now.date_naive()
                        .and_hms_opt(0, 0, 0)
                        .context("date range")?
                        .and_utc()
                        .timestamp_millis(),
                )
            }
            ("Ljava/time/LocalDate;", "atStartOfDay", [r]) => {
                ("Ljava/time/LocalDateTime;", millis(r)?)
            }
            ("Ljava/time/LocalDate;", "getYear", [r]) => {
                return Ok(N(chrono::Datelike::year(&local(r)?.date()) as i64))
            }
            ("Ljava/time/LocalDate;", "toEpochDay", [r]) => {
                return Ok(N(millis(r)?.div_euclid(86400000)))
            }
            ("Ljava/time/LocalDate;", "minusDays" | "plusDays", [r, N(n), _]) => {
                let d = if method == "minusDays" {
                    n.checked_neg().context("day range")?
                } else {
                    *n
                };
                (
                    class,
                    millis(r)?
                        .checked_add(d.checked_mul(86400000).context("day range")?)
                        .context("date range")?,
                )
            }
            ("Ljava/time/LocalDateTime;", "toLocalDate", [r]) => (
                "Ljava/time/LocalDate;",
                local(r)?
                    .date()
                    .and_hms_opt(0, 0, 0)
                    .context("date range")?
                    .and_utc()
                    .timestamp_millis(),
            ),
            ("Ljava/time/LocalDate;", "toString", [r]) => {
                return Ok(S(local(r)?.date().to_string().into()))
            }
            (
                "Ljava/time/LocalDate;" | "Ljava/time/LocalDateTime;" | "Ljava/time/ZonedDateTime;",
                "format",
                [r, fmt],
            )
            | ("Ljava/time/format/DateTimeFormatter;", "format", [fmt, r]) => {
                let fmt = field(fmt, "pattern")?.text()?;
                let mut text = String::new();
                use std::fmt::Write;
                write!(
                    &mut text,
                    "{}",
                    local(r)?.format(&fmt.replace(['[', ']'], ""))
                )
                .context("invalid date output")?;
                self.spend(text.len(), "date output limit")?;
                return Ok(S(text.into()));
            }
            ("Ljava/time/LocalDate;", "atStartOfDay", [r, z])
            | ("Ljava/time/LocalDateTime;", "atZone", [r, z]) => {
                let dt = zone(z)?
                    .from_local_datetime(&local(r)?)
                    .earliest()
                    .context("time zone gap")?;
                let local_ms = millis(r)?;
                let out = self.object(
                    "Ljava/time/ZonedDateTime;",
                    "instant",
                    N(dt.timestamp_millis()),
                )?;
                self.set(&out, "ms", N(local_ms))?;
                return Ok(out);
            }
            ("Ljava/time/ZoneOffset;", "ofHours", [N(hours)]) => {
                ensure!((-12..=14).contains(hours), "zone offset range");
                let r = self.alloc(class)?;
                // The zone database names fixed offsets with the sign reversed.
                let name = match *hours {
                    0 => "UTC".to_owned(),
                    h => format!("Etc/GMT{:+}", -h),
                };
                self.set(&r, "name", S(name.into()))?;
                return Ok(r);
            }
            ("Ljava/time/ZonedDateTime;", "now", [])
            | ("Ljava/time/ZonedDateTime;", "now", [_]) => {
                let now = now_in(args.first())?;
                let out = self.object(class, "instant", N(now.timestamp_millis()))?;
                self.set(
                    &out,
                    "ms",
                    N(now.naive_local().and_utc().timestamp_millis()),
                )?;
                return Ok(out);
            }
            (
                "Ljava/time/ZonedDateTime;" | "Ljava/time/LocalDateTime;" | "Ljava/time/Instant;",
                "minus" | "plus",
                [r, N(n), _, unit],
            ) => {
                let n = if method == "minus" {
                    n.checked_neg().context("time range")?
                } else {
                    *n
                };
                let delta = match field(unit, "name")?.text()? {
                    // Calendar months and years as a wall clock sees them.
                    name @ ("MONTHS" | "YEARS") => {
                        let months = if name == "YEARS" { 12 } else { 1 };
                        let months = n.checked_mul(months).context("time range")?;
                        let size = chrono::Months::new(months.unsigned_abs() as u32);
                        let to = if months < 0 {
                            local(r)?.checked_sub_months(size)
                        } else {
                            local(r)?.checked_add_months(size)
                        };
                        let moved = to.context("date range")?.and_utc().timestamp_millis();
                        moved.checked_sub(millis(r)?).context("time range")?
                    }
                    name => {
                        let step = match name {
                            "MILLIS" => 1,
                            "SECONDS" => 1000,
                            "MINUTES" => 60_000,
                            "HOURS" => 3_600_000,
                            "DAYS" => 86_400_000,
                            "WEEKS" => 604_800_000,
                            _ => bail!("unsupported time unit"),
                        };
                        n.checked_mul(step).context("time range")?
                    }
                };
                let ms = millis(r)?.checked_add(delta).context("time range")?;
                let instant = match self.get(r)?.fields.get("instant") {
                    Some(at) => Some(at.num()?.checked_add(delta).context("time range")?),
                    None => None,
                };
                let out = self.object(class, "ms", N(ms))?;
                if let Some(at) = instant {
                    self.set(&out, "instant", N(at))?;
                }
                return Ok(out);
            }
            ("Ljava/time/Instant;", "atZone", [r, z]) => {
                let dt = local(r)?.and_utc().with_timezone(&zone(z)?);
                let out = self.object(
                    "Ljava/time/ZonedDateTime;",
                    "instant",
                    N(dt.timestamp_millis()),
                )?;
                self.set(
                    &out,
                    "ms",
                    N(dt.naive_utc()
                        .checked_add_offset(chrono::Offset::fix(dt.offset()))
                        .context("date range")?
                        .and_utc()
                        .timestamp_millis()),
                )?;
                return Ok(out);
            }
            (
                "Ljava/time/chrono/ChronoZonedDateTime;" | "Ljava/time/ZonedDateTime;",
                "toInstant",
                [r],
            ) => (
                "Ljava/time/Instant;",
                self.get(r)?
                    .fields
                    .get("instant")
                    .unwrap_or(field(r, "ms")?)
                    .num()?,
            ),
            ("Lkotlin/time/Clock$System;", "now", [_]) => (
                "Lkotlin/time/Instant;",
                DateTime::<Utc>::from(std::time::SystemTime::now()).timestamp_millis(),
            ),
            ("Lkotlin/time/Instant$Companion;", "parse", [_, S(text)]) => (
                "Lkotlin/time/Instant;",
                DateTime::parse_from_rfc3339(text)?.timestamp_millis(),
            ),
            ("Lkotlin/time/Instant$Companion;", "fromEpochMilliseconds", [_, N(ms), ..]) => {
                ("Lkotlin/time/Instant;", *ms)
            }
            ("Lkotlin/time/Instant;", "compareTo", [a, b]) => {
                return Ok(N(millis(a)?.cmp(&millis(b)?) as i64))
            }
            ("Lkotlin/time/Instant;", "minus-UwyO8pc", [a, b]) => {
                let delta = millis(a)?
                    .checked_sub(millis(b)?)
                    .context("instant range")?;
                return Ok(N(delta.checked_mul(2_000_000).unwrap_or((delta << 1) | 1)));
            }
            ("Lkotlin/time/Instant;", "plus-LRDsOJo", [r, N(duration), _]) => {
                let delta = if duration & 1 == 0 {
                    duration / 2_000_000
                } else {
                    duration >> 1
                };
                (
                    class,
                    millis(r)?.checked_add(delta).context("instant overflow")?,
                )
            }
            ("Lkotlin/time/Instant$Companion;", "parseOrNull", [_, S(text)]) => {
                let Ok(t) = DateTime::parse_from_rfc3339(text) else {
                    return Ok(N(0));
                };
                ("Lkotlin/time/Instant;", t.timestamp_millis())
            }
            ("Lkotlin/time/Instant;", "toEpochMilliseconds", [r])
            | ("Ljava/time/Instant;", "toEpochMilli", [r]) => return Ok(N(millis(r)?)),
            ("Ljava/time/Instant;", "ofEpochMilli", [N(ms), _]) => (class, *ms),
            _ => bail!("unsupported host call {class}.{method}"),
        };
        DateTime::from_timestamp_millis(ms).context("date range")?;
        self.object(kind, "ms", N(ms))
    }
}

#[test]
fn quotes_follow_each_formatter() -> Result<()> {
    assert_eq!(pattern("yyyy 'a''b' ''")?, "%Y a'b '");
    assert!(pattern("yyyy 'open").is_err() && pattern("yyy").is_err());
    let lenient = |src| chrono_pattern(src, false, |_, _| Ok("%Y"));
    assert_eq!(lenient("y 'a''b' '' 'open 5%")?, "%Y ab ' open 5%%");
    Ok(())
}
