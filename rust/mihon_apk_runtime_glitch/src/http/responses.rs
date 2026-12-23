use super::*;

impl Vm<'_> {
    pub(super) fn responses(&mut self, m: &Member, args: &[V], depth: usize) -> Result<Option<V>> {
        if &*m.class == "Lokhttp3/Response;" && !matches!(&*m.name, "request" | "close") {
            if let Some(response @ R(_)) = args.first() {
                self.settle(response)?;
            }
        }
        let out = match (&*m.class, &*m.name, args) {
            ("Lokhttp3/Response;", "header$default", [r, S(key), fallback, N(mask), _]) => {
                let h = self.field(r, "headers", "response headers")?;
                self.get(h)?
                    .fields
                    .get(key.to_ascii_lowercase().as_str())
                    .cloned()
                    .unwrap_or(if mask & 2 != 0 {
                        N(0)
                    } else {
                        fallback.clone()
                    })
            }
            ("Lokhttp3/Response;", "headers", [r, S(key)]) => {
                let h = self.field(r, "headers", "response headers").cloned()?;
                self.http_builtin("Lokhttp3/Headers;", "values", &[h, S(key.clone())])?
            }
            ("Lokhttp3/Response;", "peekBody", [r, N(limit), _]) => {
                let body = self.field(r, "body", "response body")?;
                let text = self.field(body, "string", "response bytes")?.text()?;
                let length = usize::try_from(*limit)?.min(text.len());
                let peek = String::from_utf8_lossy(&text.as_bytes()[..length]).into_owned();
                self.spend(peek.len(), "body limit")?;
                self.object("Lokhttp3/ResponseBody;", "string", S(peek.into()))?
            }
            ("Lokhttp3/Response;", "isRedirect", [r]) => {
                let code = self.field(r, "code", "status")?.num()?;
                N(matches!(code, 300..=303 | 307 | 308) as i64)
            }
            ("Lokhttp3/Response;", "isSuccessful", [r]) => {
                let code = self.field(r, "code", "status")?.num()?;
                N((200..300).contains(&code) as i64)
            }
            ("Lokhttp3/Response;", "close", [_]) => N(0),
            ("Lokhttp3/Response;", "networkResponse", [r]) => r.clone(),
            (
                "Lokhttp3/ResponseBody$Companion;",
                "create" | "create$default",
                [_, data, media, ..],
            ) => {
                let text = match data {
                    S(_) => data.clone(),
                    bytes => {
                        let bytes = self.get(bytes)?.items.iter();
                        let bytes = bytes.map(|b| b.num().map(|n| n as u8));
                        let text = String::from_utf8(bytes.collect::<Result<_>>()?);
                        self.string(text.ok().context("binary response body")?)?
                    }
                };
                let body = self.object("Lokhttp3/ResponseBody;", "string", text)?;
                self.set(&body, "contentType", media.clone())?;
                body
            }
            ("Lokhttp3/ResponseBody;", "contentType", [r]) => self.nullable(r, "contentType")?,
            ("Lokhttp3/ResponseBody;", "byteStream" | "source", [r]) => {
                self.field(r, "string", "body").cloned()?
            }
            ("Lokio/Buffer;", "<init>", [r]) => {
                self.edit(r)?.items.clear();
                N(0)
            }
            ("Lokio/Buffer;", "writeUtf8", [r, S(s)]) => {
                self.spend(s.len() * std::mem::size_of::<V>(), "buffer budget")?;
                self.edit(r)?.items.extend(s.bytes().map(|b| N(b.into())));
                r.clone()
            }
            ("Lokio/Buffer;", "write", [r, bytes])
                if &*self.get(bytes)?.class == "Lokio/ByteString;" =>
            {
                let data = self.copy_items(bytes)?;
                self.edit(r)?.items.extend(data);
                r.clone()
            }
            ("Lokio/Buffer;", "getByte", [r, N(pos), _]) => {
                let byte = self
                    .get(r)?
                    .items
                    .get(usize::try_from(*pos)?)
                    .context("buffer offset")?
                    .num()?;
                N(byte as i8 as i64)
            }
            ("Lokio/Buffer;", "readUtf8", [r]) => {
                let data = std::mem::take(&mut self.edit(r)?.items);
                let bytes = data
                    .into_iter()
                    .map(|v| Ok(v.num()? as u8))
                    .collect::<Result<Vec<_>>>()?;
                S(String::from_utf8_lossy(&bytes).into_owned().into())
            }
            (
                "Lokio/ByteString$Companion;",
                "decodeHex" | "encodeUtf8" | "decodeBase64",
                [_, S(text)],
            ) => {
                use base64::{engine::general_purpose::*, Engine};
                ensure!(text.len() <= 65536, "byte string limit");
                let bytes = match &*m.name {
                    "decodeHex" => {
                        ensure!(text.len() % 2 == 0 && text.is_ascii(), "invalid hex length");
                        text.as_bytes()
                            .as_chunks::<2>()
                            .0
                            .iter()
                            .map(|v| Ok(u8::from_str_radix(std::str::from_utf8(v)?, 16)?))
                            .collect::<Result<Vec<_>>>()?
                    }
                    "encodeUtf8" => text.as_bytes().to_owned(),
                    _ => match STANDARD_NO_PAD.decode(text.trim_end_matches('=')) {
                        Ok(bytes) => bytes,
                        Err(_) => return Ok(Some(N(0))),
                    },
                };
                self.spend(bytes.len() * std::mem::size_of::<V>(), "byte string budget")?;
                self.collection(
                    "Lokio/ByteString;",
                    bytes.into_iter().map(|b| N(b as i64)).collect(),
                )?
            }
            ("Lokio/ByteString$Companion;", "of$default", [_, bytes, N(_), N(_), N(mask), _])
                if mask & 3 == 3 =>
            {
                let bytes = self.copy_items(bytes)?;
                let bytes = bytes.iter().map(|b| Ok(N(b.num()? as u8 as i64)));
                let bytes = bytes.collect::<Result<_>>()?;
                self.collection("Lokio/ByteString;", bytes)?
            }
            ("Lokio/ByteString;", "base64" | "base64Url", [r]) => {
                use base64::{engine::general_purpose::*, Engine};
                let bytes = self.get(r)?.items.iter().map(|b| b.num().map(|n| n as u8));
                let bytes = bytes.collect::<Result<Vec<_>>>()?;
                let text = if &*m.name == "base64" {
                    STANDARD.encode(bytes)
                } else {
                    URL_SAFE.encode(bytes)
                };
                self.string(text)?
            }
            ("Lokio/ByteString;", "utf8", [r]) => {
                let bytes = self.get(r)?.items.iter().map(|b| b.num().map(|n| n as u8));
                let text =
                    String::from_utf8_lossy(&bytes.collect::<Result<Vec<_>>>()?).into_owned();
                self.spend(text.len(), "text limit")?;
                S(text.into())
            }
            ("Lokio/ByteString;", "size", [r]) => N(self.get(r)?.items.len() as i64),
            ("Lokio/ByteString;", "toByteArray", [r]) => {
                let bytes = self.copy_items(r)?;
                self.collection("[B", bytes)?
            }
            ("Lokio/BufferedSource;", "rangeEquals", [S(s), N(offset), _, bytes]) => {
                let expected = &self.get(bytes)?.items;
                N(usize::try_from(*offset)
                    .ok()
                    .and_then(|n| s.as_bytes().get(n..))
                    .and_then(|rest| rest.get(..expected.len()))
                    .is_some_and(|slice| {
                        slice.iter().zip(expected).all(|(&b, v)| *v == N(b as i64))
                    }) as i64)
            }
            ("Lokhttp3/Response;", "newBuilder", [r])
            | ("Lokhttp3/Response$Builder;", "build", [r]) => {
                let out = self.alloc(if &*m.name == "build" {
                    "Lokhttp3/Response;"
                } else {
                    "Lokhttp3/Response$Builder;"
                })?;
                self.edit(&out)?.fields = self.get(r)?.fields.clone();
                out
            }
            ("Lokhttp3/Response$Builder;", "<init>", [r]) => {
                let headers = self.alloc("Lokhttp3/Headers;")?;
                self.set(r, "headers", headers)?;
                N(0)
            }
            ("Lokhttp3/Response$Builder;", "protocol" | "message", [r, _]) => r.clone(),
            ("Lokhttp3/Response$Builder;", "removeHeader", [r, S(key)]) => {
                let out = self.alloc("Lokhttp3/Headers;")?;
                if let Some(old) = self.get(r)?.fields.get("headers").cloned() {
                    self.edit(&out)?.fields = self.get(&old)?.fields.clone();
                }
                self.edit(&out)?
                    .fields
                    .remove(key.to_ascii_lowercase().as_str());
                self.set(r, "headers", out)?;
                r.clone()
            }
            // HTTP/2 answers carry no reason phrase, and OkHttp gives the empty text for them.
            ("Lokhttp3/Response;", "message", [_]) => S("".into()),
            // The body arrives decoded, so its length on the wire is unknown, as it is to OkHttp.
            ("Lokhttp3/ResponseBody;", "contentLength", [_]) => N(-1),
            ("Lokhttp3/Response$Builder;", "body" | "request" | "code", [r, value]) => {
                self.set(r, &m.name, value.clone())?;
                r.clone()
            }
            ("Lokhttp3/Response;", "request" | "body" | "code" | "headers", [r])
            | ("Lokhttp3/ResponseBody;", "string", [r]) => self
                .get(r)?
                .fields
                .get(&m.name)
                .cloned()
                .context("missing HTTP property")?,
            _ => return self.client(m, args, depth),
        };
        Ok(Some(out))
    }
}
