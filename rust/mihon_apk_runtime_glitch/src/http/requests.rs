use super::*;

const FORM: &str = "application/x-www-form-urlencoded";

impl Vm<'_> {
    fn request_body(&mut self, text: std::sync::Arc<str>, media: Option<&V>) -> Result<V> {
        let kind = media.and_then(|media| self.get(media).ok()?.fields.get("value")?.text().ok());
        // Text that says it is a form is sent as one.
        let form = kind.and_then(|kind| kind.split(';').next()) == Some(FORM);
        let body = self.object(
            if form {
                "Lokhttp3/FormBody;"
            } else {
                "Lokhttp3/RequestBody;"
            },
            "text",
            S(text),
        )?;
        if let Some(media) = media {
            self.set(&body, "media", media.clone())?;
        }
        Ok(body)
    }
    pub(super) fn requests(&mut self, m: &Member, args: &[V], depth: usize) -> Result<Option<V>> {
        let out = match (&*m.class, &*m.name, args) {
            ("Lokhttp3/CacheControl;", "maxAgeSeconds", [r]) => self
                .get(r)?
                .fields
                .get("maxAgeSeconds")
                .cloned()
                .unwrap_or(N(-1)),
            ("Lokhttp3/Request$Builder;", "url", [_, N(0)]) => {
                return Err(crate::vm::GuestException::Null("null URL").into())
            }
            ("Lokhttp3/Request$Builder;", "url", [r, url]) if matches!(url, R(_)) => {
                let value = self.field(url, "url", "bad URL").cloned()?;
                self.set(r, "url", value)?;
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "cacheControl" | "headers", [r, value]) => {
                self.set(r, &m.name, value.clone())?;
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "tag", [r, k, v]) => {
                let name = self.field(k, "name", "tag type")?.text()?;
                self.set(r, &format!("tag:{name}"), v.clone())?;
                r.clone()
            }
            ("Lokhttp3/Request;", "url", [r]) => {
                let url = self.field(r, "url", "URL").cloned()?;
                self.object("Lokhttp3/HttpUrl;", "url", url)?
            }
            ("Lokhttp3/Request;", "tag", [r, k]) => {
                let name = self.field(k, "name", "tag type")?.text()?;
                self.nullable(r, format!("tag:{name}").as_str())?
            }
            ("Lokhttp3/Request;", "body", [r]) => self.nullable(r, "post")?,
            ("Lokhttp3/Request;", "method", [r]) => {
                S(if self.get(r)?.fields.contains_key("post") {
                    "POST"
                } else {
                    "GET"
                }
                .into())
            }
            ("Lokhttp3/FormBody$Builder;", "<init>", [r] | [r, N(0), N(1), N(0)]) => {
                self.set(r, "text", S("".into()))?;
                N(0)
            }
            ("Lokhttp3/FormBody$Builder;", "add", [r, S(key), S(val)]) => {
                let prior = self.field(r, "text", "missing form")?.text()?;
                ensure!(prior.len() + key.len() + val.len() <= 65536, "form limit");
                let text = url::form_urlencoded::Serializer::new(prior.to_owned())
                    .append_pair(key, val)
                    .finish();
                self.spend(text.len(), "form limit")?;
                self.set(r, "text", S(text.into()))?;
                r.clone()
            }
            ("Lokhttp3/FormBody$Builder;", "addEncoded", [r, S(key), S(val)]) => {
                let prior = self.field(r, "text", "missing form")?.text()?;
                ensure!(prior.len() + key.len() + val.len() <= 65536, "form limit");
                let text = format!(
                    "{prior}{}{key}={val}",
                    if prior.is_empty() { "" } else { "&" }
                );
                self.spend(text.len(), "form limit")?;
                self.set(r, "text", S(text.into()))?;
                r.clone()
            }
            ("Lokhttp3/FormBody$Builder;", "build", [r]) => {
                let body = self.alloc("Lokhttp3/FormBody;")?;
                self.set(
                    &body,
                    "text",
                    self.field(r, "text", "missing form")?.clone(),
                )?;
                body
            }
            ("Lokhttp3/RequestBody$Companion;", "create$default", [_, data, mime, N(mask), _])
                if &*self.get(data)?.class == "Lokio/ByteString;" =>
            {
                let bytes = self
                    .get(data)?
                    .items
                    .iter()
                    .map(|n| Ok(n.num()? as u8))
                    .collect::<Result<Vec<_>>>()?;
                let given = mask & 1 == 0 && *mime != N(0);
                self.request_body(String::from_utf8(bytes)?.into(), given.then_some(mime))?
            }
            (
                "Lokhttp3/RequestBody$Companion;",
                "create$default",
                [_, data, mime, N(start), N(count), N(mask), _],
            ) if &*self.get(data)?.class == "[B" => {
                let bytes = &self.get(data)?.items;
                let offset = if mask & 2 != 0 {
                    0
                } else {
                    usize::try_from(*start)?
                };
                let length = if mask & 4 != 0 {
                    bytes.len()
                } else {
                    usize::try_from(*count)?
                };
                ensure!(length <= 65536, "request size");
                let text = bytes
                    .get(offset..)
                    .and_then(|s| s.get(..length))
                    .context("request range")?
                    .iter()
                    .map(|b| b.num().map(|n| n as u8))
                    .collect::<Result<Vec<_>>>()?;
                let given = mask & 1 == 0 && *mime != N(0);
                self.request_body(String::from_utf8(text)?.into(), given.then_some(mime))?
            }
            ("Lokhttp3/RequestBody$Companion;", "create", [_, S(text), media]) => {
                let mime = self.field(media, "value", "missing content type")?.text()?;
                ensure!(
                    matches!(mime.split(';').next(), Some(FORM | "application/json")),
                    "unsupported POST content type"
                );
                self.request_body(text.clone(), Some(media))?
            }
            (
                "Leu/kanade/tachiyomi/network/RequestsKt;",
                "get$default" | "get",
                [client, url, headers, cache, cont, ..],
            ) => {
                let req = self.http_builtin(
                    &m.class,
                    "GET",
                    &[url.clone(), headers.clone(), cache.clone()],
                )?;
                let call =
                    self.http_builtin("Lokhttp3/OkHttpClient;", "newCall", &[client.clone(), req])?;
                self.http_builtin(
                    "Leu/kanade/tachiyomi/network/OkHttpExtensionsKt;",
                    "awaitSuccess",
                    &[call, cont.clone()],
                )?
            }
            (
                "Leu/kanade/tachiyomi/network/RequestsKt;",
                "GET" | "GET$default" | "POST" | "POST$default",
                [target, headers, rest @ ..],
            ) => {
                let url = match target {
                    S(_) => target.clone(),
                    R(_) if &*self.get(target)?.class == "Lokhttp3/HttpUrl;" => {
                        self.field(target, "url", "missing URL")?.clone()
                    }
                    _ => bail!("bad request URL"),
                };
                let req = self.object("Lokhttp3/Request;", "url", url)?;
                if headers != &N(0) {
                    self.set(&req, "headers", headers.clone())?;
                }
                let post = m.name.starts_with("POST");
                if post {
                    self.set(
                        &req,
                        "post",
                        rest.first().context("missing post body")?.clone(),
                    )?;
                }
                if let Some(cache) = rest.get(post as usize) {
                    self.set(&req, "cacheControl", cache.clone())?;
                }
                req
            }
            ("Lokhttp3/Request$Builder;", "post", [r, body]) => {
                self.set(r, "post", body.clone())?;
                r.clone()
            }
            ("Lokhttp3/Request;", "header", [r, S(key)]) => {
                if let Some(headers) = self.get(r)?.fields.get("headers") {
                    self.nullable(headers, key.to_ascii_lowercase().as_str())?
                } else {
                    N(0)
                }
            }
            ("Lokhttp3/Request;", "headers" | "cacheControl", [r]) => {
                if let Some(value @ R(_)) = self.get(r)?.fields.get(&m.name) {
                    value.clone()
                } else {
                    let property = self.alloc(if &*m.name == "headers" {
                        "Lokhttp3/Headers;"
                    } else {
                        "Lokhttp3/CacheControl;"
                    })?;
                    self.set(r, &m.name, property.clone())?;
                    property
                }
            }
            ("Lokhttp3/Request;", "newBuilder", [r]) => {
                self.with_fields("Lokhttp3/Request$Builder;", r)?
            }
            ("Lokhttp3/Request$Builder;", "removeHeader", [r, S(key)]) => {
                if let Some(old) = self.get(r)?.fields.get("headers").cloned() {
                    let out = self.alloc("Lokhttp3/Headers;")?;
                    self.edit(&out)?.fields = self.get(&old)?.fields.clone();
                    self.edit(&out)?
                        .fields
                        .remove(key.to_ascii_lowercase().as_str());
                    self.set(r, "headers", out)?;
                }
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "<init>", [_]) => N(0),
            // The host has no HEAD: the same answer comes with a body nobody reads.
            ("Lokhttp3/Request$Builder;", "get" | "head", [r]) => {
                self.edit(r)?.fields.remove("post");
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "method", [r, S(name), body]) => {
                match &**name {
                    "GET" | "HEAD" => self.edit(r)?.fields.remove("post"),
                    "POST" => self.edit(r)?.fields.insert("post".into(), body.clone()),
                    _ => bail!("HTTP method not enabled"),
                };
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "url", [r, S(url)]) => {
                self.set(r, "url", S(url.clone()))?;
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "build", [r]) => {
                self.with_fields("Lokhttp3/Request;", r)?
            }
            ("Lokhttp3/Request$Builder;", "post" | "put" | "delete", _) => {
                bail!("HTTP method not enabled")
            }
            _ => return self.client(m, args, depth),
        };
        Ok(Some(out))
    }
}
