use super::*;

impl Vm<'_> {
    pub(super) fn strings(&mut self, m: &Member, args: &[V], depth: usize) -> Result<V> {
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
        match (class, &*m.name, args) {
            ("Ljava/nio/charset/Charset;", "forName", [S(name)]) => {
                let charset = self.alloc(class)?;
                self.set(&charset, "name", S(charset_name(name)?.into()))?;
                return Ok(charset);
            }
            ("Ljava/nio/charset/Charset;", "name", [r]) => {
                return self.field(r, "name", "charset name").cloned()
            }
            ("Ljava/lang/String;", "getBytes", [S(text), charset]) => {
                let data = self.encode_text(text, charset)?;
                self.spend(data.len() * std::mem::size_of::<V>(), "byte array budget")?;
                return self.collection("[B", data.iter().map(|n| N(*n as i8 as i64)).collect());
            }
            ("Ljava/lang/String;", "toCharArray", [S(text)]) => {
                let n = text.encode_utf16().count();
                self.spend(n * std::mem::size_of::<V>(), "array budget")?;
                return self.collection("[C", text.encode_utf16().map(|c| N(c.into())).collect());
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
                return self.string(text);
            }
            ("Ljava/lang/String;", "valueOf", [N(n)] | [N(n), _]) => {
                return Ok(S(format_scalar(*n)?.into()))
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
                return self.string(output);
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
                return self.string(value);
            }
            ("Ljava/lang/String;", "equals", [s, other]) => return Ok(N((s == other) as i64)),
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
                self.tick(1 + text.len() / 32, "character budget")?;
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
            ("Ljava/lang/String;", "concat", [S(prefix), S(suffix)]) => {
                self.spend(prefix.len() + suffix.len(), "text limit")?;
                return Ok(S(format!("{prefix}{suffix}").into()));
            }
            ("Ljava/net/URLEncoder;", "encode", [S(input), encoding]) => {
                let data = self.encode_text(input, encoding)?;
                let encoded = url::form_urlencoded::byte_serialize(&data).collect::<String>();
                return self.string(encoded);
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
                self.spend(text.len() * std::mem::size_of::<V>(), "text limit")?;
                if &*m.name == "encode" {
                    return self.collection("[B", text.bytes().map(|b| N(b.into())).collect());
                }
                return Ok(S(text.into()));
            }
            (
                "Lkotlin/io/encoding/Base64;",
                "decode$default",
                [codec, S(text), N(0), _, N(mask), _],
            ) if mask & 6 == 6 => {
                let url = self.nullable(codec, "name")? == S("UrlSafe".into());
                let engine = &Member::host("Landroid/util/Base64;", "decode");
                return self.strings(engine, &[S(text.clone()), N(url as i64 * 8)], depth);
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
                self.spend(bytes.len() * std::mem::size_of::<V>(), "byte array budget")?;
                return self
                    .collection("[B", bytes.into_iter().map(|b| N(b as i8 as i64)).collect());
            }
            (
                "Ljava/lang/CharSequence;" | "Ljava/lang/String;",
                "subSequence",
                [S(text), N(from), N(to)],
            ) => {
                let units = text.encode_utf16().collect::<Vec<_>>();
                let part = usize::try_from(*from)
                    .ok()
                    .zip(usize::try_from(*to).ok())
                    .and_then(|(from, to)| units.get(from..to))
                    .context("text range")?;
                return self.string(String::from_utf16_lossy(part));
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
            ("Ljava/lang/String;" | "Ljava/lang/CharSequence;", "charAt", [S(text), N(i)]) => {
                let i = usize::try_from(*i)?;
                if text.len() < 256 {
                    self.tick(i.min(text.len()) / 8, "text limit")?;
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
                    // charAt indexes UTF-16 units: bill one conversion per buffer and keep at most one index per VM.
                    self.tick(text.len() / 8, "text limit")?;
                    self.spend(text.len() * 2, "UTF-16 limit")?;
                    self.utf16 = Some((text.clone(), text.encode_utf16().collect()));
                }
                let (_, units) = self.utf16.as_ref().context("UTF-16 cache")?;
                return Ok(N((*units.get(i).context("character index")?).into()));
            }
            ("Ljava/text/Collator;", "compare", [_, S(a), S(b)]) => return Ok(N(collate(a, b))),
            ("Ljava/text/Collator;", "getInstance", [locale]) => {
                return self.object(class, "locale", locale.clone());
            }
            ("Ljava/text/Normalizer;", "normalize", [S(text), form]) => {
                use unicode_normalization::UnicodeNormalization;
                self.tick(text.len(), "normalization limit")?;
                let result: String = match self.field(form, "name", "normalizer form")?.text()? {
                    "NFC" => text.nfc().collect(),
                    "NFD" => text.nfd().collect(),
                    "NFKC" => text.nfkc().collect(),
                    "NFKD" => text.nfkd().collect(),
                    _ => bail!("unsupported normalizer form"),
                };
                self.spend(result.len(), "normalization limit")?;
                return Ok(S(result.into()));
            }
            ("Ljava/lang/StringBuilder;", "length", [r]) => {
                return Ok(N(self.get(r)?.buffer.encode_utf16().count() as i64));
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
                return self.string(out);
            }
            ("Ljava/lang/String;", "toLowerCase" | "toUpperCase", [S(text), ..]) => {
                let result = if &*m.name == "toLowerCase" {
                    text.to_lowercase()
                } else {
                    text.to_uppercase()
                };
                return self.string(result);
            }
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
                        self.field(v, "value", "number")?.num()?.to_string()
                    }
                    R(_) if self.dex.find(&self.get(v)?.class, "toString")?.is_some() => {
                        let (unit, f) = self.method(v, "toString", "missing text")?;
                        self.execute(unit, f, std::slice::from_ref(v), depth + 1)?
                            .text()?
                            .to_owned()
                    }
                    R(_) if self.dex.derives(&self.get(v)?.class, "Ljava/lang/Enum;") => {
                        self.field(v, "name", "enum name")?.text()?.to_owned()
                    }
                    R(_) if &*self.get(v)?.class == "Lorg/jsoup/nodes/Element;" => self
                        .http_builtin("Lorg/jsoup/nodes/Element;", "outerHtml", &[v.clone()])?
                        .text()?
                        .to_owned(),
                    R(_) if &*self.get(v)?.class == "Lokhttp3/HttpUrl;" => {
                        self.field(v, "url", "URL")?.text()?.to_owned()
                    }
                    R(_) if &*self.get(v)?.class == "Ljava/lang/Float;" => {
                        let bits = self.field(v, "value", "number")?.num()?;
                        format!("{:?}", f32::from_bits(bits as u32))
                    }
                    R(_) => bail!("unsupported append {}", self.get(v)?.class),
                };
                self.spend(value.len(), "text limit")?;
                let limit = self.text_room();
                let buf = &mut self.edit(r)?.buffer;
                ensure!(buf.len() + value.len() <= limit, "string limit");
                buf.push_str(&value);
                return Ok(r.clone());
            }
            ("Ljava/lang/StringBuilder;", "toString", [r]) => {
                self.spend(self.get(r)?.buffer.len(), "text limit")?;
                return Ok(S(self.get(r)?.buffer.as_str().into()));
            }
            ("Landroid/text/TextUtils;", "isEmpty", [v]) => {
                return Ok(N((*v == N(0) || v.text()?.is_empty()) as i64))
            }
            ("Ljava/lang/String;", "valueOf", [v @ R(_)])
                if &*self.get(v)?.class == "Lokhttp3/HttpUrl;" =>
            {
                return self.field(v, "url", "URL").cloned()
            }
            ("Ljava/lang/String;", "valueOf", [v @ (S(_) | R(_))]) => {
                let class = "Ljava/lang/StringBuilder;";
                let buffer = self.alloc(class)?;
                self.strings(
                    &Member::host(class, "append"),
                    &[buffer.clone(), v.clone()],
                    depth,
                )?;
                return self.strings(&Member::host(class, "toString"), &[buffer], depth);
            }
            ("Ljava/net/URLDecoder;", "decode", [S(text), _]) => {
                let plain = text.replace('+', " ");
                let out = percent_encoding::percent_decode_str(&plain).decode_utf8_lossy();
                return self.string(out);
            }
            _ => return self.common(m, args, depth),
        }
        Ok(N(0))
    }
}
