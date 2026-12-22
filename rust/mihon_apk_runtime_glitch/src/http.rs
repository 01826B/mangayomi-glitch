use crate::{
    dex::{Member, ANIME, HTTP, PARSED, PARSED_ANIME},
    vm::{Vm, V, V::*},
};
use anyhow::{bail, ensure, Context, Result};
use scraper::{Html, Selector};
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};
use url::Url;

pub type Headers = BTreeMap<String, String>;
/// Response entry a host sets to the address a followed redirect ended at.
pub const FINAL_URL: &str = ":url";
pub struct Response {
    pub status: u16,
    pub headers: Headers,
    pub body: String,
}

pub trait Host {
    /// Application identifier exposed to extensions, independent of the APK package.
    fn package_name(&self) -> Option<&str> {
        None
    }

    /// Receives the base address the source reports before each request.
    fn base_url(&self, _url: &str) {}

    /// The `Cookie` header the application holds for this URL.
    fn cookies(&self, _url: &Url) -> Option<String> {
        None
    }
    /// Stores one `name=value` pair that guest code set for this URL.
    fn save_cookie(&self, _url: &Url, _pair: &str) {}

    /// Whether the application lets this request leave without TLS.
    fn plain_http(&self, _url: &Url) -> bool {
        false
    }

    fn post_form(
        &self,
        _url: &Url,
        _headers: &Headers,
        _body: &str,
        _cancel: &AtomicBool,
    ) -> Result<Response> {
        bail!("form POST disabled")
    }
    fn post_json(
        &self,
        _url: &Url,
        _headers: &Headers,
        _body: &str,
        _cancel: &AtomicBool,
    ) -> Result<Response> {
        bail!("JSON POST disabled")
    }
    fn get_once(&self, _url: &Url, _headers: &Headers, _cancel: &AtomicBool) -> Result<Response> {
        bail!("redirect control unavailable")
    }
    fn get(&self, url: &Url, headers: &Headers, cancel: &AtomicBool) -> Result<Response>;
}

/// Tags jsoup lays out as blocks.
const BLOCK_TAGS: [&str; 64] = [
    "html",
    "head",
    "body",
    "frameset",
    "script",
    "noscript",
    "style",
    "meta",
    "link",
    "title",
    "frame",
    "noframes",
    "section",
    "nav",
    "aside",
    "hgroup",
    "header",
    "footer",
    "p",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "ul",
    "ol",
    "pre",
    "div",
    "blockquote",
    "hr",
    "address",
    "figure",
    "figcaption",
    "form",
    "fieldset",
    "ins",
    "del",
    "dl",
    "dt",
    "dd",
    "li",
    "table",
    "caption",
    "thead",
    "tfoot",
    "tbody",
    "colgroup",
    "col",
    "tr",
    "th",
    "td",
    "video",
    "audio",
    "canvas",
    "details",
    "menu",
    "plaintext",
    "template",
    "article",
    "main",
    "svg",
    "math",
    "center",
];
/// Nanoseconds in a `TimeUnit`, by its name.
pub(crate) fn time_unit(name: Option<&V>) -> Result<i64> {
    Ok(match name.context("time unit")?.text()? {
        "NANOSECONDS" => 1,
        "MICROSECONDS" => 1000,
        "MILLISECONDS" => 1_000_000,
        "SECONDS" => 1_000_000_000,
        "MINUTES" => 60_000_000_000,
        "HOURS" => 3_600_000_000_000,
        "DAYS" => 86_400_000_000_000,
        _ => bail!("invalid time unit"),
    })
}

impl Vm<'_> {
    fn jsoup_element(&mut self, element: scraper::ElementRef<'_>, base: Option<&Url>) -> Result<V> {
        let item = self.alloc("Lorg/jsoup/nodes/Element;")?;
        self.set(&item, "tagName", S(element.value().name().into()))?;
        let contents = element
            .text()
            .flat_map(str::split_whitespace)
            .collect::<Vec<_>>()
            .join(" ");
        self.bytes = self
            .bytes
            .checked_sub(contents.len())
            .context("text limit")?;
        self.set(&item, "text", S(contents.into()))?;
        if element.has_children() {
            let own = element
                .children()
                .filter_map(|c| c.value().as_text())
                .flat_map(|s| s.split_whitespace())
                .collect::<Vec<_>>()
                .join(" ");
            self.bytes = self.bytes.checked_sub(own.len()).context("text limit")?;
            self.set(&item, "ownText", S(own.into()))?;
        }
        if element.has_children() {
            let source = element.inner_html();
            self.bytes = self
                .bytes
                .checked_sub(source.len())
                .context("element budget")?;
            self.set(&item, "source", S(source.into()))?;
            if let Some(url) = &base {
                self.set(&item, "base", S(url.as_str().into()))?;
            }
        } else {
            self.set(&item, "source", S("".into()))?;
        }
        for (k, v) in element.value().attrs() {
            self.bytes = self.bytes.checked_sub(v.len()).context("attribute limit")?;
            self.set(&item, &format!("@{k}"), S(v.into()))?;
            if matches!(k, "src" | "srcset" | "href" | "data-src" | "data-original") {
                let absolute = base
                    .as_ref()
                    .and_then(|b| b.join(v).ok())
                    .or_else(|| Url::parse(v).ok());
                if let Some(url) = absolute {
                    self.bytes = self
                        .bytes
                        .checked_sub(url.as_str().len())
                        .context("attribute limit")?;
                    let abs = if k == "srcset" {
                        url.as_str().replace("%20", " ")
                    } else {
                        url.to_string()
                    };
                    self.set(&item, &format!("@abs:{k}"), S(abs.into()))?;
                }
            }
        }
        Ok(item)
    }

    pub fn exchange(&mut self, call: &V, success: bool) -> Result<V> {
        let request = self
            .get(call)?
            .fields
            .get("request")
            .context("missing request")?
            .clone();
        let start = std::time::Instant::now();
        let response = self.proceed(call, 0, &request, 0)?;
        if let Some(value) = self.get(call)?.fields.get("timeout") {
            let ns = value.num()?;
            ensure!(
                ns == 0 || start.elapsed().as_nanos() <= ns as u128,
                "call timeout"
            )
        }
        let code = self
            .get(&response)?
            .fields
            .get("code")
            .context("bad HTTP status")?
            .num()?;
        ensure!(!success || (200..300).contains(&code), "HTTP {code}");
        Ok(response)
    }

    fn cookie_url(&self, url: &V) -> Result<Url> {
        let text = match url {
            S(text) => text.clone(),
            _ => match self.get(url)?.fields.get("url").context("cookie URL")? {
                S(text) => text.clone(),
                _ => bail!("cookie URL"),
            },
        };
        Ok(Url::parse(&text)?)
    }
    fn cookie_pair(&self, cookie: &V) -> Result<String> {
        let fields = &self.get(cookie)?.fields;
        let name = fields.get("name").context("cookie name")?.text()?;
        let value = fields.get("value").context("cookie value")?.text()?;
        ensure!(
            !name.is_empty()
                && !name.contains([';', '=', '\r', '\n'])
                && !value.contains([';', '\r', '\n']),
            "invalid cookie"
        );
        Ok(format!("{name}={value}"))
    }

    fn proceed(&mut self, call: &V, index: usize, request: &V, depth: usize) -> Result<V> {
        ensure!(index < 24 && depth < 32, "interceptor depth");
        let fields = &self.get(call)?.fields;
        if fields.get("cacheAt") == Some(&N(index as i64)) {
            let limit = fields.get("cacheSize").context("cache size")?.num()?;
            return self.through_cache(limit, request, |vm| {
                vm.proceed_past_cache(call, index, request, depth)
            });
        }
        self.proceed_past_cache(call, index, request, depth)
    }
    fn proceed_past_cache(
        &mut self,
        call: &V,
        index: usize,
        request: &V,
        depth: usize,
    ) -> Result<V> {
        if let Some(interceptor) = self.get(call)?.items.get(index).cloned() {
            let chain = self.alloc("Lokhttp3/Interceptor$Chain;")?;
            self.set(&chain, "call", call.clone())?;
            self.set(&chain, "next", N(index as i64 + 1))?;
            self.set(&chain, "request", request.clone())?;
            let class = self.get(&interceptor)?.class.clone();
            let (unit, m) = self
                .dex
                .find(&class, "intercept")?
                .context("missing interceptor")?;
            return self.execute(unit, m, &[interceptor, chain], depth + 1);
        }
        if self.pace.is_some() {
            return Err(crate::pace::Paced.into());
        }
        self.calls += 1;
        let url = Url::parse(
            self.get(request)?
                .fields
                .get("url")
                .context("missing URL")?
                .text()?,
        )?;
        ensure!(
            (url.scheme() == "https"
                || (url.scheme() == "http" && self.host.is_some_and(|h| h.plain_http(&url))))
                && url.username().is_empty()
                && url.password().is_none(),
            "invalid HTTPS URL"
        );
        if self.graphics.is_some() {
            return self.drawing_input(request, &url);
        }
        if self.listing_origin.as_ref() != Some(&url.origin())
            || self.get(request)?.fields.contains_key("post")
        {
            self.listing_origin = None;
        }
        ensure!(
            self.calls <= 8 || (self.calls <= 12 && self.listing_origin.is_some()),
            "HTTP limit"
        );
        let host = self.host.context("HTTP host required")?;
        ensure!(!self.cancel.load(Ordering::Relaxed), "cancelled");
        let mut headers = Headers::new();
        if let Some(r) = self.get(request)?.fields.get("headers") {
            for (key, v) in &self.get(r)?.fields {
                headers.insert(key.to_string(), v.text()?.to_owned());
            }
        }
        // A jar the extension installed chooses the cookies; otherwise the host does.
        if let Some(jar) = self.get(call)?.fields.get("cookieJar").cloned() {
            let class = self.get(&jar)?.class.clone();
            let cookies = if &*class == "Lokhttp3/CookieJar;" {
                self.http_builtin(&class, "loadForRequest", &[jar, S(url.as_str().into())])?
            } else {
                let (unit, m) = self
                    .dex
                    .find(&class, "loadForRequest")?
                    .context("missing cookie jar")?;
                let target = self.alloc("Lokhttp3/HttpUrl;")?;
                self.set(&target, "url", S(url.as_str().into()))?;
                self.execute(unit, m, &[jar, target], depth + 1)?
            };
            let mut text = String::new();
            for cookie in self.copy_items(&cookies)? {
                if !text.is_empty() {
                    text.push_str("; ");
                }
                text.push_str(&self.cookie_pair(&cookie)?);
            }
            ensure!(text.len() <= 8192, "cookie size");
            headers.retain(|key, _| !key.eq_ignore_ascii_case("cookie"));
            headers.insert("Cookie".into(), text);
        }
        let mut response = if let Some(body) = self.get(request)?.fields.get("post") {
            let text = self
                .get(body)?
                .fields
                .get("text")
                .context("missing HTTP body")?
                .text()?;
            ensure!(text.len() <= 65536, "request size");
            if &*self.get(body)?.class == "Lokhttp3/FormBody;" {
                host.post_form(&url, &headers, text, self.cancel)?
            } else {
                serde_json::from_str::<serde_json::Value>(text)?;
                host.post_json(&url, &headers, text, self.cancel)?
            }
        } else {
            if self.get(call)?.fields.get("followRedirects") == Some(&N(0)) {
                host.get_once(&url, &headers, self.cancel)?
            } else {
                host.get(&url, &headers, self.cancel)?
            }
        };
        ensure!(response.body.len() <= crate::BODY_LIMIT, "HTTP body limit");
        self.status = response.status;
        if response.body.len() > 512 << 10 {
            self.listing_origin = None;
        }
        ensure!(
            self.calls <= 8 || response.body.len() <= 64 << 10,
            "listing response limit"
        );
        self.receive(response.body.len())?;
        ensure!(!self.cancel.load(Ordering::Relaxed), "cancelled");
        // OkHttp reports the request that produced the body, so a followed
        // redirect shows the address it ended at.
        let mut asked = request.clone();
        if let Some(end) = response.headers.remove(FINAL_URL) {
            let fields = self.get(request)?.fields.clone();
            asked = self.alloc("Lokhttp3/Request;")?;
            self.edit(&asked)?.fields = fields;
            self.set(&asked, "url", S(end.into()))?;
        }
        let h = self.alloc("Lokhttp3/Headers;")?;
        for (k, v) in response.headers {
            self.bytes = self
                .bytes
                .checked_sub(k.len() + v.len())
                .context("header limit")?;
            self.set(&h, &k.to_ascii_lowercase(), S(v.into()))?;
        }
        self.response(response.status.into(), asked, h, response.body)
    }
    pub fn http(&mut self, m: &Member, args: &[V], depth: usize) -> Result<Option<V>> {
        let out = match (&*m.class, &*m.name, args) {
            (
                "Leu/kanade/tachiyomi/network/OkHttpExtensionsKt;",
                "asObservable" | "asObservableSuccess",
                [call],
            ) => {
                let data = self.exchange(call, &*m.name == "asObservableSuccess")?;
                self.rx("just", &[data], depth)?
            }
            (
                "Lokhttp3/OkHttpClient$Builder;",
                "callTimeout" | "readTimeout" | "writeTimeout" | "connectTimeout",
                [r, N(time), _, unit],
            ) => {
                ensure!(*time >= 0, "negative timeout");
                let factor = time_unit(self.get(unit)?.fields.get("name"))?;
                let ns = time.checked_mul(factor).context("timeout overflow")?;
                ensure!(
                    ns == 0 || (1..=i32::MAX as i64).contains(&(ns / 1_000_000)),
                    "invalid timeout"
                );
                let key = if &*m.name == "callTimeout" {
                    "timeout"
                } else {
                    &m.name
                };
                self.set(r, key, N(ns))?;
                r.clone()
            }
            (
                "Lokhttp3/OkHttpClient$Builder;",
                "callTimeout-LRDsOJo"
                | "pingInterval-LRDsOJo"
                | "readTimeout-LRDsOJo"
                | "writeTimeout-LRDsOJo"
                | "connectTimeout-LRDsOJo",
                [r, N(t), _],
            ) => {
                ensure!(*t >= 0 && t % 2 == 0, "invalid call timeout");
                let key = if m.name.starts_with("callTimeout") {
                    "timeout"
                } else {
                    m.name.split('-').next().unwrap()
                };
                self.set(r, key, N(t / 2))?;
                r.clone()
            }
            ("Lokhttp3/Dispatcher;", "<init>", [r]) => {
                self.set(r, "maxRequests", N(64))?;
                self.set(r, "maxRequestsPerHost", N(5))?;
                N(0)
            }
            ("Lokhttp3/Cache;", "<init>", [r, directory, N(size), _]) => {
                ensure!(*size > 0, "invalid cache size");
                self.get(directory)?
                    .fields
                    .get("path")
                    .context("missing cache path")?;
                self.set(r, "directory", directory.clone())?;
                self.set(r, "maxSize", N(*size))?;
                N(0)
            }
            ("Lokhttp3/OkHttpClient$Builder;", "cache", [r, cache]) => {
                self.set(r, "cache", cache.clone())?;
                r.clone()
            }
            ("Lokhttp3/Dispatcher;", "setMaxRequests" | "setMaxRequestsPerHost", [r, N(value)]) => {
                ensure!(*value > 0, "invalid dispatcher request limit");
                let key = if &*m.name == "setMaxRequests" {
                    "maxRequests"
                } else {
                    "maxRequestsPerHost"
                };
                self.set(r, key, N(*value))?;
                N(0)
            }
            ("Lokhttp3/OkHttpClient$Builder;", "dns", [r, dns]) => {
                ensure!(
                    self.class_tokens.get("Lokhttp3/Dns;:SYSTEM") == Some(dns),
                    "custom DNS is unsupported"
                );
                r.clone()
            }
            ("Lokhttp3/OkHttpClient$Builder;", "dispatcher", [r, d]) => {
                self.set(r, "dispatcher", d.clone())?;
                r.clone()
            }
            ("Lokhttp3/Headers$Builder;" | "Lokhttp3/Headers;", "get", [r, S(key)]) => self
                .get(r)?
                .fields
                .get(key.to_ascii_lowercase().as_str())
                .cloned()
                .unwrap_or(N(0)),
            ("Lokhttp3/HttpUrl;", "fragment", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                if let Some(value) = url.fragment() {
                    S(percent_encoding::percent_decode_str(value)
                        .decode_utf8_lossy()
                        .into_owned()
                        .into())
                } else {
                    N(0)
                }
            }
            ("Lokhttp3/CacheControl;", "maxAgeSeconds", [r]) => self
                .get(r)?
                .fields
                .get("maxAgeSeconds")
                .cloned()
                .unwrap_or(N(-1)),
            (class, "getClient", [_])
                if [HTTP, PARSED, ANIME]
                    .iter()
                    .any(|k| self.dex.derives(class, k)) =>
            {
                self.alloc("Lokhttp3/OkHttpClient;")?
            }
            (HTTP | ANIME | PARSED | PARSED_ANIME, "getHeaders", [r]) => {
                let ty = self.get(r)?.class.clone();
                if let Some((owner, method)) = self.dex.find(&ty, "headersBuilder")? {
                    let builder =
                        self.execute(owner, method, std::slice::from_ref(r), depth + 1)?;
                    let headers = self.alloc("Lokhttp3/Headers;")?;
                    self.edit(&headers)?.fields = self.get(&builder)?.fields.clone();
                    headers
                } else {
                    self.alloc("Lokhttp3/Headers;")?
                }
            }
            (HTTP | PARSED, "imageRequest", [r, page]) => {
                let url = self
                    .get(page)?
                    .fields
                    .get("imageUrl")
                    .context("missing image")?
                    .clone();
                let headers = self.http_builtin(HTTP, "getHeaders", std::slice::from_ref(r))?;
                let request = self.alloc("Lokhttp3/Request;")?;
                self.set(&request, "url", url)?;
                self.set(&request, "headers", headers)?;
                request
            }
            ("Lokhttp3/Request$Builder;", "url", [r, url]) if matches!(url, R(_)) => {
                let value = self
                    .get(url)?
                    .fields
                    .get("url")
                    .cloned()
                    .context("bad URL")?;
                self.set(r, "url", value)?;
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "cacheControl" | "headers", [r, value]) => {
                self.set(r, &m.name, value.clone())?;
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "tag", [r, k, v]) => {
                let name = self
                    .get(k)?
                    .fields
                    .get("name")
                    .context("tag type")?
                    .text()?;
                self.set(r, &format!("tag:{name}"), v.clone())?;
                r.clone()
            }
            (
                "Leu/kanade/tachiyomi/util/JsoupExtensionsKt;",
                "asJsoup$default",
                [res, base, N(mask), _],
            ) => {
                let fields = &self.get(res)?.fields;
                let body = self
                    .get(fields.get("body").context("no body")?)?
                    .fields
                    .get("string")
                    .context("no source")?
                    .clone();
                let base = if mask & 1 != 0 || base == &N(0) {
                    self.get(fields.get("request").context("no request")?)?
                        .fields
                        .get("url")
                        .context("no URL")?
                        .clone()
                } else {
                    base.clone()
                };
                let doc = self.alloc("Lorg/jsoup/nodes/Document;")?;
                self.set(&doc, "source", body)?;
                self.set(&doc, "base", base)?;
                doc
            }
            ("Landroid/net/Uri;", "parse", [S(value)]) => {
                let uri = self.alloc("Landroid/net/Uri;")?;
                self.set(&uri, "url", S(value.clone()))?;
                uri
            }
            ("Landroid/net/Uri;", "buildUpon", [r]) => {
                let builder = self.alloc("Landroid/net/Uri$Builder;")?;
                self.set(
                    &builder,
                    "url",
                    self.get(r)?.fields.get("url").context("URI")?.clone(),
                )?;
                builder
            }
            ("Landroid/net/Uri$Builder;", "appendQueryParameter", [r, S(key), S(value)]) => {
                let raw = self.get(r)?.fields.get("url").context("URI")?.text()?;
                let (base, fragment) = raw.split_at(raw.find('#').unwrap_or(raw.len()));
                let sep = if base.ends_with('?') {
                    ""
                } else if base.contains('?') {
                    "&"
                } else {
                    "?"
                };
                use percent_encoding::{utf8_percent_encode, AsciiSet, NON_ALPHANUMERIC};
                const SET: &AsciiSet = &NON_ALPHANUMERIC
                    .remove(b'_')
                    .remove(b'-')
                    .remove(b'.')
                    .remove(b'!')
                    .remove(b'~')
                    .remove(b'*')
                    .remove(39)
                    .remove(b'(')
                    .remove(b')');
                let text = format!(
                    "{base}{sep}{}={}{fragment}",
                    utf8_percent_encode(key, SET),
                    utf8_percent_encode(value, SET)
                );
                self.bytes = self.bytes.checked_sub(text.len()).context("URL budget")?;
                self.set(r, "url", S(text.into()))?;
                r.clone()
            }
            ("Landroid/net/Uri;" | "Landroid/net/Uri$Builder;", "toString", [r]) => {
                self.get(r)?.fields.get("url").context("URI")?.clone()
            }
            ("Lokhttp3/HttpUrl$Builder;", "<init>", [_]) => N(0),
            ("Lokhttp3/HttpUrl$Builder;", "scheme" | "host" | "port", [r, value]) => {
                let mut url = self
                    .get(r)?
                    .fields
                    .get("url")
                    .map(|v| Url::parse(v.text()?).map_err(anyhow::Error::from))
                    .transpose()?;
                match &*m.name {
                    "scheme" => {
                        let scheme = value.text()?;
                        ensure!(matches!(scheme, "http" | "https"), "unsupported scheme");
                        if let Some(ref mut u) = url {
                            u.set_scheme(scheme)
                                .map_err(|_| anyhow::anyhow!("invalid scheme"))?;
                        }
                    }
                    "host" => {
                        let name = value.text()?;
                        let host = url::Host::parse(name)?;
                        if let Some(ref mut u) = url {
                            u.set_host(Some(name))?;
                        } else if let Some(scheme) = self.get(r)?.fields.get("scheme") {
                            url = Some(Url::parse(&format!("{}://{host}", scheme.text()?))?);
                        }
                    }
                    _ => {
                        let port = u16::try_from(value.num()?)?;
                        ensure!(port != 0, "invalid port");
                        if let Some(ref mut u) = url {
                            u.set_port(Some(port))
                                .map_err(|_| anyhow::anyhow!("invalid port"))?;
                        }
                    }
                }
                self.set(r, &m.name, value.clone())?;
                if let Some(url) = url {
                    self.set(r, "url", S(url.as_str().into()))?;
                }
                r.clone()
            }
            ("Lokhttp3/HttpUrl;", "newBuilder", [r])
            | ("Lokhttp3/HttpUrl$Builder;", "build", [r]) => {
                let url = self.get(r)?.fields.get("url").context("URL")?.clone();
                let result = self.alloc(if &*m.name == "build" {
                    "Lokhttp3/HttpUrl;"
                } else {
                    "Lokhttp3/HttpUrl$Builder;"
                })?;
                self.set(&result, "url", url)?;
                result
            }
            (
                "Lokhttp3/HttpUrl$Builder;",
                "addQueryParameter"
                | "username"
                | "password"
                | "setQueryParameter"
                | "setEncodedQueryParameter"
                | "addEncodedQueryParameter"
                | "addEncodedPathSegments"
                | "addPathSegments"
                | "addPathSegment"
                | "addEncodedPathSegment"
                | "encodedPath"
                | "encodedQuery"
                | "query"
                | "fragment"
                | "encodedFragment",
                [r, param, rest @ ..],
            ) => {
                let mut url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                match &*m.name {
                    "addQueryParameter"
                    | "setQueryParameter"
                    | "setEncodedQueryParameter"
                    | "addEncodedQueryParameter" => {
                        let val = rest.first().context("query value")?;
                        let mut pair = String::new();
                        if m.name.contains("EncodedQueryParameter") {
                            use percent_encoding::{utf8_percent_encode, AsciiSet, CONTROLS};
                            const COMPONENT: &AsciiSet = &CONTROLS
                                .add(b' ')
                                .add(b'"')
                                .add(39)
                                .add(b'<')
                                .add(b'>')
                                .add(b'#')
                                .add(b'&')
                                .add(b'=');
                            pair.extend(utf8_percent_encode(param.text()?, COMPONENT));
                            if *val != N(0) {
                                pair.push('=');
                                pair.extend(utf8_percent_encode(val.text()?, COMPONENT));
                            }
                        } else {
                            let mut pairs = url::form_urlencoded::Serializer::new(&mut pair);
                            if *val == N(0) {
                                pairs.append_key_only(param.text()?);
                            } else {
                                pairs.append_pair(param.text()?, val.text()?);
                            }
                            pairs.finish();
                        }
                        if let Some(q) = url.query().filter(|v| !v.is_empty()) {
                            let name = pair.split('=').next().unwrap_or_default();
                            let mut parts = q
                                .split('&')
                                .filter(|part| {
                                    !m.name.starts_with("set")
                                        || part.split('=').next() != Some(name)
                                })
                                .collect::<Vec<_>>();
                            parts.push(&pair);
                            pair = parts.join("&");
                        }
                        url.set_query(Some(&pair));
                    }
                    "username" | "password" => {
                        ensure!(param.text()?.is_empty(), "URL credentials disabled");
                        if m.name.as_ref() == "username" {
                            url.set_username("")
                        } else {
                            url.set_password(None)
                        }
                        .map_err(|_| anyhow::anyhow!("invalid URL authority"))?;
                    }
                    "addPathSegments" => {
                        let path = param.text()?;
                        ensure!(path.len() <= 16384, "path limit");
                        let mut segments = url
                            .path_segments_mut()
                            .map_err(|_| anyhow::anyhow!("invalid path"))?;
                        segments.pop_if_empty();
                        for part in path.split(['/', '\\']) {
                            match part {
                                "." => {}
                                ".." => {
                                    segments.pop();
                                }
                                _ => {
                                    segments.push(part);
                                }
                            }
                        }
                    }
                    "addPathSegment" => {
                        url.path_segments_mut()
                            .map_err(|_| anyhow::anyhow!("invalid path"))?
                            .pop_if_empty()
                            .push(param.text()?);
                    }
                    "addEncodedPathSegments" => {
                        ensure!(param.text()?.len() <= 16384, "path limit");
                        let path = url.path().strip_suffix('/').unwrap_or(url.path());
                        url.set_path(&format!("{path}/{}", param.text()?));
                    }
                    "addEncodedPathSegment" => {
                        url.set_path(&format!(
                            "{}/{}",
                            url.path().trim_end_matches('/'),
                            param.text()?
                        ));
                    }
                    "encodedPath" => url.set_path(param.text()?),
                    "encodedQuery" | "query" => url.set_query(param.text().ok()),
                    _ => url.set_fragment(param.text().ok()),
                }
                ensure!(url.as_str().len() <= 16384, "URL length");
                self.set(r, "url", S(url.as_str().into()))?;
                r.clone()
            }
            ("Lokhttp3/Request;", "url", [r]) => {
                let url = self.get(r)?.fields.get("url").cloned().context("URL")?;
                let out = self.alloc("Lokhttp3/HttpUrl;")?;
                self.set(&out, "url", url)?;
                out
            }
            ("Lokhttp3/HttpUrl;", "isHttps", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                N((url.scheme() == "https") as i64)
            }
            ("Lokhttp3/HttpUrl;", "resolve" | "newBuilder", [r, S(link)]) => {
                let base = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                ensure!(link.len() <= 16384, "URL length");
                let Ok(url) = base.join(link) else {
                    return Ok(Some(N(0)));
                };
                if !matches!(url.scheme(), "http" | "https") || url.host().is_none() {
                    return Ok(Some(N(0)));
                }
                ensure!(url.as_str().len() <= 16384, "URL length");
                self.bytes = self
                    .bytes
                    .checked_sub(url.as_str().len())
                    .context("URL budget")?;
                let out = self.alloc(if &*m.name == "newBuilder" {
                    "Lokhttp3/HttpUrl$Builder;"
                } else {
                    "Lokhttp3/HttpUrl;"
                })?;
                self.set(&out, "url", S(url.as_str().into()))?;
                out
            }
            ("Lokhttp3/HttpUrl;", "querySize", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                N(url.query().map_or(0, |q| q.split('&').count() as i64))
            }
            ("Lokhttp3/HttpUrl;", "queryParameterNames", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                let result = self.alloc("Ljava/util/LinkedHashSet;")?;
                for (key, _) in url.query_pairs() {
                    self.add_set(&result, &S(key.into_owned().into()))?;
                }
                result
            }
            ("Lokhttp3/HttpUrl;", "encodedQuery", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                url.query().map(|q| S(q.into())).unwrap_or(N(0))
            }
            ("Lokhttp3/HttpUrl;", "query", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                url.query()
                    .map(|q| {
                        let q = q.replace('+', " ");
                        S(percent_encoding::percent_decode_str(&q)
                            .decode_utf8_lossy()
                            .into())
                    })
                    .unwrap_or(N(0))
            }
            ("Lokhttp3/HttpUrl;", "topPrivateDomain", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                url.domain()
                    .and_then(psl::domain_str)
                    .map(|d| S(d.into()))
                    .unwrap_or(N(0))
            }
            ("Lokhttp3/HttpUrl;", "pathSegments" | "encodedPathSegments", [r]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                let segments = url.path_segments().context("URL path")?;
                let mut items = Vec::new();
                for part in segments {
                    let value = if &*m.name == "pathSegments" {
                        percent_encoding::percent_decode_str(part).decode_utf8_lossy()
                    } else {
                        part.into()
                    };
                    self.bytes = self
                        .bytes
                        .checked_sub(value.len() + std::mem::size_of::<V>())
                        .context("URL budget")?;
                    items.push(S(value.into()));
                }
                let list = self.alloc("Ljava/util/List;")?;
                self.edit(&list)?.items = items;
                list
            }
            ("Lokhttp3/HttpUrl;", "queryParameter", [r, S(key)]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                let found = url.query_pairs().find(|(k, _)| k == &**key);
                if let Some((_, v)) = found {
                    self.bytes = self.bytes.checked_sub(v.len()).context("query limit")?;
                    S(v.into_owned().into())
                } else {
                    N(0)
                }
            }
            ("Lokhttp3/HttpUrl;" | "Lokhttp3/HttpUrl$Builder;", "toString", [r]) => {
                self.get(r)?.fields.get("url").cloned().context("bad URL")?
            }
            ("Ljava/lang/Exception;", "<init>", [_]) => N(0),
            ("Ljava/lang/Throwable;", "getStackTrace", [_]) => {
                self.alloc("[Ljava/lang/StackTraceElement;")?
            }
            ("Lkotlin/coroutines/intrinsics/IntrinsicsKt;", "intercepted", [r]) => r.clone(),
            ("Lkotlinx/coroutines/CancellableContinuationImpl;", "<init>", [state, parent, _]) => {
                self.set(state, "parent", parent.clone())?;
                N(0)
            }
            ("Lkotlinx/coroutines/CancellableContinuationImpl;", "initCancellability", [_]) => N(0),
            (
                "Lkotlinx/coroutines/CancellableContinuationImpl;",
                "invokeOnCancellation",
                [state, handler],
            ) => {
                self.set(state, "handler", handler.clone())?;
                N(0)
            }
            (
                "Lkotlinx/coroutines/CancellableContinuationImpl;",
                "resume",
                [state, response, ..],
            ) => {
                ensure!(
                    !self.get(state)?.fields.contains_key("result"),
                    "already resumed"
                );
                self.set(state, "result", response.clone())?;
                N(0)
            }
            ("Lkotlinx/coroutines/CancellableContinuationImpl;", "getResult", [state]) => {
                let (call, frame, _) = self.pending.clone().context("no pending call")?;
                ensure!(frame == N(0), "request already waiting");
                self.set(&call, "state", state.clone())?;
                let parent = self
                    .get(state)?
                    .fields
                    .get("parent")
                    .cloned()
                    .context("continuation")?;
                self.pending = Some((call, parent, false));
                N(i64::MIN)
            }
            ("Lkotlin/coroutines/jvm/internal/DebugProbesKt;", "probeCoroutineSuspended", [_]) => {
                N(0)
            }
            ("Lokhttp3/Call;", "enqueue", [call, callback]) => {
                let awaited = self.get(callback)?.fields.values().any(|v| {
                    self.get(v).is_ok_and(|v| {
                        &*v.class == "Lkotlinx/coroutines/CancellableContinuationImpl;"
                    })
                });
                // shortcut: a request nobody waits for (a view counter) is not
                // sent; send it after the call when an extension relies on it.
                if !awaited {
                    return Ok(Some(N(0)));
                }
                ensure!(self.pending.is_none(), "already suspended");
                self.set(call, "callback", callback.clone())?;
                self.pending = Some((call.clone(), N(0), false));
                N(0)
            }
            ("Lokhttp3/Response;", "header$default", [r, S(key), fallback, N(mask), _]) => {
                let h = self
                    .get(r)?
                    .fields
                    .get("headers")
                    .context("response headers")?;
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
                let h = self
                    .get(r)?
                    .fields
                    .get("headers")
                    .cloned()
                    .context("response headers")?;
                self.http_builtin("Lokhttp3/Headers;", "values", &[h, S(key.clone())])?
            }
            ("Lokhttp3/Headers;", "values", [r, S(key)]) => {
                let list = self.alloc("Ljava/util/ArrayList;")?;
                if let Some(value) = self
                    .get(r)?
                    .fields
                    .get(key.to_ascii_lowercase().as_str())
                    .cloned()
                {
                    self.edit(&list)?.items.push(value)
                }
                list
            }
            ("Lokhttp3/Response;", "peekBody", [r, N(limit), _]) => {
                let body = self.get(r)?.fields.get("body").context("response body")?;
                let text = self
                    .get(body)?
                    .fields
                    .get("string")
                    .context("response bytes")?
                    .text()?;
                let length = usize::try_from(*limit)?.min(text.len());
                let peek = String::from_utf8_lossy(&text.as_bytes()[..length]).into_owned();
                self.bytes = self.bytes.checked_sub(peek.len()).context("body limit")?;
                let out = self.alloc("Lokhttp3/ResponseBody;")?;
                self.set(&out, "string", S(peek.into()))?;
                out
            }
            ("Lokhttp3/Response;", "isRedirect", [r]) => {
                let code = self.get(r)?.fields.get("code").context("status")?.num()?;
                N(matches!(code, 300..=303 | 307 | 308) as i64)
            }
            ("Lokhttp3/Response;", "isSuccessful", [r]) => {
                let code = self.get(r)?.fields.get("code").context("status")?.num()?;
                N((200..300).contains(&code) as i64)
            }
            ("Lokhttp3/Response;", "close", [_]) => N(0),
            ("Lokhttp3/ResponseBody;", "byteStream" | "source", [r]) => {
                self.get(r)?.fields.get("string").cloned().context("body")?
            }
            // Application interceptors run before the host opens a connection.
            ("Lokhttp3/Interceptor$Chain;", "connection", [_]) => N(0),
            ("Landroid/webkit/CookieManager;", "getInstance", []) => {
                self.alloc("Landroid/webkit/CookieManager;")?
            }
            // The host decides which cookies exist for a URL; none without one.
            ("Landroid/webkit/CookieManager;", "getCookie", [_, S(url)]) => {
                match self.host.and_then(|h| h.cookies(&Url::parse(url).ok()?)) {
                    Some(text) => S(text.into()),
                    None => N(0),
                }
            }
            ("Landroid/webkit/CookieManager;", "setCookie", [_, S(url), S(value), ..]) => {
                if let (Some(host), Ok(url)) = (self.host, Url::parse(url)) {
                    host.save_cookie(&url, value.split(';').next().unwrap_or_default().trim());
                }
                N(0)
            }
            ("Landroid/webkit/CookieManager;", "flush", [_]) => N(0),
            ("Lokhttp3/OkHttpClient;", "cookieJar", [r]) => {
                match self.get(r)?.fields.get("cookieJar") {
                    Some(jar) => jar.clone(),
                    None => self.alloc("Lokhttp3/CookieJar;")?,
                }
            }
            ("Lokhttp3/CookieJar;", "loadForRequest", [jar, url]) => {
                let list = self.alloc("Ljava/util/List;")?;
                let text = if self.get(jar)?.fields.get("name") == Some(&S("NO_COOKIES".into())) {
                    None
                } else {
                    let url = self.cookie_url(url)?;
                    self.host.and_then(|h| h.cookies(&url))
                };
                for pair in text.iter().flat_map(|t| t.split("; ")).take(64) {
                    let (name, value) = pair.split_once('=').unwrap_or((pair, ""));
                    let cookie = self.alloc("Lokhttp3/Cookie;")?;
                    self.set(&cookie, "name", S(name.into()))?;
                    self.set(&cookie, "value", S(value.into()))?;
                    self.edit(&list)?.items.push(cookie);
                }
                list
            }
            ("Lokhttp3/CookieJar;", "saveFromResponse", [_, url, cookies]) => {
                let url = self.cookie_url(url)?;
                for cookie in self.copy_items(cookies)? {
                    let pair = self.cookie_pair(&cookie)?;
                    if let Some(host) = self.host {
                        host.save_cookie(&url, &pair);
                    }
                }
                N(0)
            }
            ("Lokhttp3/Cookie;", "name" | "value", [r]) => self
                .get(r)?
                .fields
                .get(&m.name)
                .cloned()
                .context("cookie field")?,
            ("Lokhttp3/Interceptor$Chain;", "request", [r]) => self
                .get(r)?
                .fields
                .get("request")
                .cloned()
                .context("chain request")?,
            ("Lokhttp3/Interceptor$Chain;", "proceed", [r, req]) => {
                let chain = self.get(r)?;
                let call = chain.fields.get("call").cloned().context("chain")?;
                let next = chain.fields.get("next").context("chain index")?.num()?;
                self.proceed(&call, usize::try_from(next)?, req, depth + 1)?
            }
            ("Lokhttp3/Request;", "tag", [r, k]) => {
                let name = self
                    .get(k)?
                    .fields
                    .get("name")
                    .context("tag type")?
                    .text()?;
                self.get(r)?
                    .fields
                    .get(format!("tag:{name}").as_str())
                    .cloned()
                    .unwrap_or(N(0))
            }
            ("Lokhttp3/Request;", "body", [r]) => {
                self.get(r)?.fields.get("post").cloned().unwrap_or(N(0))
            }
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
                let prior = self
                    .get(r)?
                    .fields
                    .get("text")
                    .context("missing form")?
                    .text()?;
                ensure!(prior.len() + key.len() + val.len() <= 65536, "form limit");
                let text = url::form_urlencoded::Serializer::new(prior.to_owned())
                    .append_pair(key, val)
                    .finish();
                self.bytes = self.bytes.checked_sub(text.len()).context("form limit")?;
                self.set(r, "text", S(text.into()))?;
                r.clone()
            }
            ("Lokhttp3/FormBody$Builder;", "addEncoded", [r, S(key), S(val)]) => {
                let prior = self
                    .get(r)?
                    .fields
                    .get("text")
                    .context("missing form")?
                    .text()?;
                ensure!(prior.len() + key.len() + val.len() <= 65536, "form limit");
                let text = format!(
                    "{prior}{}{key}={val}",
                    if prior.is_empty() { "" } else { "&" }
                );
                self.bytes = self.bytes.checked_sub(text.len()).context("form limit")?;
                self.set(r, "text", S(text.into()))?;
                r.clone()
            }
            ("Lokhttp3/FormBody$Builder;", "build", [r]) => {
                let body = self.alloc("Lokhttp3/FormBody;")?;
                self.set(
                    &body,
                    "text",
                    self.get(r)?
                        .fields
                        .get("text")
                        .context("missing form")?
                        .clone(),
                )?;
                body
            }
            ("Lokio/Buffer;", "<init>", [r]) => {
                self.edit(r)?.items.clear();
                N(0)
            }
            ("Lokio/Buffer;", "writeUtf8", [r, S(s)]) => {
                self.bytes = self
                    .bytes
                    .checked_sub(s.len() * std::mem::size_of::<V>())
                    .context("buffer budget")?;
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
            ("Lokio/ByteString$Companion;", "decodeHex" | "encodeUtf8", [_, S(text)]) => {
                ensure!(text.len() <= 65536, "byte string limit");
                let bytes = if &*m.name == "decodeHex" {
                    ensure!(text.len() % 2 == 0 && text.is_ascii(), "invalid hex length");
                    text.as_bytes()
                        .as_chunks::<2>()
                        .0
                        .iter()
                        .map(|v| Ok(u8::from_str_radix(std::str::from_utf8(v)?, 16)?))
                        .collect::<Result<Vec<_>>>()?
                } else {
                    text.as_bytes().to_owned()
                };
                self.bytes = self
                    .bytes
                    .checked_sub(bytes.len() * std::mem::size_of::<V>())
                    .context("byte string budget")?;
                let out = self.alloc("Lokio/ByteString;")?;
                self.edit(&out)?.items = bytes.into_iter().map(|b| N(b as i64)).collect();
                out
            }
            ("Lokio/ByteString;", "utf8", [r]) => {
                let bytes = self.get(r)?.items.iter().map(|b| b.num().map(|n| n as u8));
                let text =
                    String::from_utf8_lossy(&bytes.collect::<Result<Vec<_>>>()?).into_owned();
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                S(text.into())
            }
            ("Lokio/ByteString;", "size", [r]) => N(self.get(r)?.items.len() as i64),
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
            ("Lokhttp3/RequestBody$Companion;", "create$default", [_, data, mime, N(mask), _])
                if &*self.get(data)?.class == "Lokio/ByteString;" =>
            {
                let bytes = self
                    .get(data)?
                    .items
                    .iter()
                    .map(|n| Ok(n.num()? as u8))
                    .collect::<Result<Vec<_>>>()?;
                let body = self.alloc("Lokhttp3/RequestBody;")?;
                self.set(&body, "text", S(String::from_utf8(bytes)?.into()))?;
                if mask & 1 == 0 && *mime != N(0) {
                    self.set(&body, "media", mime.clone())?;
                }
                body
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
                let body = self.alloc("Lokhttp3/RequestBody;")?;
                self.set(&body, "text", S(String::from_utf8(text)?.into()))?;
                if mask & 1 == 0 && *mime != N(0) {
                    self.set(&body, "media", mime.clone())?;
                }
                body
            }
            ("Lokhttp3/RequestBody$Companion;", "create", [_, S(text), media]) => {
                let mime = self
                    .get(media)?
                    .fields
                    .get("value")
                    .context("missing content type")?
                    .text()?;
                ensure!(
                    mime.split(';').next() == Some("application/json"),
                    "unsupported POST content type"
                );
                let body = self.alloc("Lokhttp3/RequestBody;")?;
                self.set(&body, "text", S(text.clone()))?;
                body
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
                    R(_) if &*self.get(target)?.class == "Lokhttp3/HttpUrl;" => self
                        .get(target)?
                        .fields
                        .get("url")
                        .context("missing URL")?
                        .clone(),
                    _ => bail!("bad request URL"),
                };
                let req = self.alloc("Lokhttp3/Request;")?;
                self.set(&req, "url", url)?;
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
                    self.get(headers)?
                        .fields
                        .get(key.to_ascii_lowercase().as_str())
                        .cloned()
                        .unwrap_or(N(0))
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
            ("Lokhttp3/Response$Builder;", "body" | "request", [r, value]) => {
                self.set(r, &m.name, value.clone())?;
                r.clone()
            }
            ("Lokhttp3/Request;", "newBuilder", [r]) => {
                let out = self.alloc("Lokhttp3/Request$Builder;")?;
                self.edit(&out)?.fields = self.get(r)?.fields.clone();
                out
            }
            ("Lokhttp3/Headers$Builder;", "removeAll", [r, S(key)]) => {
                self.edit(r)?
                    .fields
                    .remove(key.to_ascii_lowercase().as_str());
                r.clone()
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
            (
                "Lokhttp3/Request$Builder;" | "Lokhttp3/Response$Builder;",
                "header" | "addHeader",
                [r, S(key), S(val)],
            ) => {
                let h = self.alloc("Lokhttp3/Headers;")?;
                if let Some(previous) = self.get(r)?.fields.get("headers") {
                    self.edit(&h)?.fields = self.get(previous)?.fields.clone();
                }
                if &*m.name == "addHeader" {
                    ensure!(
                        !self
                            .get(&h)?
                            .fields
                            .contains_key(key.to_ascii_lowercase().as_str()),
                        "duplicate request header"
                    )
                }
                self.set_header(&h, key, val)?;
                self.set(r, "headers", h)?;
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "<init>", [_]) => N(0),
            ("Lokhttp3/Request$Builder;", "get", [r]) => r.clone(),
            ("Lokhttp3/Request$Builder;", "url", [r, S(url)]) => {
                self.set(r, "url", S(url.clone()))?;
                r.clone()
            }
            ("Lokhttp3/Request$Builder;", "build", [r]) => {
                let req = self.alloc("Lokhttp3/Request;")?;
                self.edit(&req)?.fields = self.get(r)?.fields.clone();
                req
            }
            ("Lokhttp3/OkHttpClient;", "newCall", [r, request]) => {
                let call = self.alloc("Lokhttp3/Call;")?;
                if let Some(timeout) = self.get(r)?.fields.get("timeout").cloned() {
                    self.set(&call, "timeout", timeout)?
                }
                for name in ["followRedirects", "cookieJar"] {
                    if let Some(value) = self.get(r)?.fields.get(name).cloned() {
                        self.set(&call, name, value)?;
                    }
                }
                for name in ["interceptors", "networkInterceptors"] {
                    let cache = self.get(r)?.fields.get("cache").cloned();
                    // A client with its own cookie jar is not cached: the jar
                    // decides per request what the answer depends on.
                    if let (Some(cache @ R(_)), "networkInterceptors", false) =
                        (cache, name, self.get(r)?.fields.contains_key("cookieJar"))
                    {
                        let size = self.get(&cache)?.fields.get("maxSize").cloned();
                        self.set(&call, "cacheSize", size.context("cache size")?)?;
                        let at = self.get(&call)?.items.len();
                        self.set(&call, "cacheAt", N(at as i64))?;
                    }
                    if let Some(list) = self.get(r)?.fields.get(name) {
                        for item in self.get(list)?.items.clone() {
                            let class = &self.get(&item)?.class;
                            if class.starts_with("Leu/kanade/tachiyomi/network/interceptor/")
                                || &**class == "Lokhttp3/CompressionInterceptor;"
                            {
                                continue;
                            }
                            self.edit(&call)?.items.push(item);
                        }
                    }
                }
                self.set(&call, "request", request.clone())?;
                call
            }
            (
                "Leu/kanade/tachiyomi/network/OkHttpExtensionsKt;",
                "await" | "awaitSuccess",
                [call, continuation],
            ) => {
                ensure!(self.pending.is_none(), "already suspended");
                self.pending = Some((
                    call.clone(),
                    continuation.clone(),
                    &*m.name == "awaitSuccess",
                ));
                N(i64::MIN)
            }
            ("Lokhttp3/Call;", "execute", [call]) => self.exchange(call, false)?,
            ("Lokhttp3/Response;", "request" | "body" | "code" | "headers", [r])
            | ("Lokhttp3/ResponseBody;", "string", [r]) => self
                .get(r)?
                .fields
                .get(&m.name)
                .cloned()
                .context("missing HTTP property")?,
            ("Lkotlin/io/CloseableKt;", "closeFinally", [_, N(0)]) => N(0),
            ("Lorg/jsoup/nodes/Document;", "location", [doc]) => self
                .get(doc)?
                .fields
                .get("base")
                .cloned()
                .unwrap_or(S("".into())),
            ("Lorg/jsoup/nodes/Document;", "text", [doc])
                if self.get(doc)?.fields.contains_key("xml") =>
            {
                self.get(doc)?.fields["text"].clone()
            }
            ("Lorg/jsoup/nodes/Document;", "text", [doc]) => {
                let source = self
                    .get(doc)?
                    .fields
                    .get("source")
                    .context("document")?
                    .text()?;
                let contents = Html::parse_fragment(source)
                    .root_element()
                    .text()
                    .flat_map(str::split_whitespace)
                    .collect::<Vec<_>>()
                    .join(" ");
                self.bytes = self
                    .bytes
                    .checked_sub(source.len() + contents.len())
                    .context("text limit")?;
                S(contents.into())
            }
            (
                "Lorg/jsoup/nodes/Document;"
                | "Lorg/jsoup/nodes/Element;"
                | "Lorg/jsoup/nodes/Node;",
                "baseUri",
                [node],
            ) => self
                .get(node)?
                .fields
                .get("base")
                .cloned()
                .unwrap_or(S("".into())),
            ("Lorg/jsoup/parser/Parser;", "unescapeEntities", [S(text), N(attribute)]) => {
                self.bytes = self
                    .bytes
                    .checked_sub(text.len() * 5)
                    .context("entity decode budget")?;
                let output = if *attribute != 0 {
                    let markup =
                        format!(r#"<span title="{}"></span>"#, text.replace('"', "&quot;"));
                    let html = Html::parse_fragment(&markup);
                    let decoded = html
                        .root_element()
                        .child_elements()
                        .next()
                        .and_then(|n| n.attr("title"))
                        .context("attribute")?
                        .to_owned();
                    decoded
                } else {
                    let html = Html::parse_fragment(&text.replace('<', "&lt;"));
                    html.root_element().text().collect::<String>()
                };
                S(output.into())
            }
            (
                "Lorg/jsoup/nodes/Element;" | "Lorg/jsoup/nodes/Document;",
                "html" | "tagName" | "normalName",
                [r],
            ) => {
                let key = if &*m.name == "html" {
                    "source"
                } else {
                    "tagName"
                };
                self.get(r)?
                    .fields
                    .get(key)
                    .cloned()
                    .context("element property")?
            }
            ("Lorg/jsoup/nodes/Element;", "hasClass", [node, S(name)]) => N(self
                .get(node)?
                .fields
                .get("@class")
                .and_then(|v| v.text().ok())
                .is_some_and(|s| {
                    s.split_whitespace()
                        .any(|part| part.eq_ignore_ascii_case(name))
                })
                as i64),
            ("Lorg/jsoup/select/Elements;", "eachText", [nodes]) => {
                let out = self.alloc("Ljava/util/ArrayList;")?;
                for node in self.copy_items(nodes)? {
                    if let Some(S(text)) = self.get(&node)?.fields.get("text").cloned() {
                        if !text.trim().is_empty() {
                            self.edit(&out)?.items.push(S(text));
                        }
                    }
                }
                out
            }
            ("Lorg/jsoup/select/Elements;", "html", [r]) => {
                let mut output = String::new();
                for item in self.copy_items(r)? {
                    let html = self
                        .get(&item)?
                        .fields
                        .get("source")
                        .context("element content")?
                        .text()?;
                    if !output.is_empty() {
                        output.push('\n')
                    }
                    ensure!(output.len() + html.len() <= self.bytes, "HTML limit");
                    output.push_str(html)
                }
                self.bytes -= output.len();
                S(output.into())
            }
            ("Lorg/jsoup/nodes/Element;", "child", [node, N(i)]) => {
                let children = self.http_builtin(
                    "Lorg/jsoup/nodes/Element;",
                    "select",
                    &[node.clone(), S("> *".into())],
                )?;
                let at = usize::try_from(*i).context("child index")?;
                self.get(&children)?
                    .items
                    .get(at)
                    .cloned()
                    .context("child index")?
            }
            ("Lorg/jsoup/nodes/Element;", "children", [node]) => self.http_builtin(
                "Lorg/jsoup/nodes/Element;",
                "select",
                &[node.clone(), S("> *".into())],
            )?,
            ("Lorg/jsoup/nodes/Document;", "body" | "head", [doc]) => self.http_builtin(
                "Lorg/jsoup/nodes/Document;",
                "selectFirst",
                &[doc.clone(), S(m.name.clone())],
            )?,
            ("Lorg/jsoup/nodes/Document;", "getElementById", [doc, S(id)]) => {
                ensure!(
                    id.chars()
                        .all(|c| c.is_alphanumeric() || c == '-' || c == '_'),
                    "unsupported element id"
                );
                self.http_builtin(
                    "Lorg/jsoup/nodes/Document;",
                    "selectFirst",
                    &[doc.clone(), S(format!("#{id}").into())],
                )?
            }
            ("Lorg/jsoup/nodes/Document;", "title", [doc]) => {
                let title = self.http_builtin(
                    "Lorg/jsoup/nodes/Document;",
                    "selectFirst",
                    &[doc.clone(), S("title".into())],
                )?;
                if title == N(0) {
                    S("".into())
                } else {
                    self.get(&title)?
                        .fields
                        .get("text")
                        .context("title")?
                        .clone()
                }
            }
            ("Lorg/jsoup/select/Elements;", "selectFirst", [items, query]) => {
                for node in self.copy_items(items)? {
                    let first = self.http_builtin(
                        "Lorg/jsoup/nodes/Element;",
                        "selectFirst",
                        &[node, query.clone()],
                    )?;
                    if first != N(0) {
                        return Ok(Some(first));
                    }
                }
                N(0)
            }
            ("Lorg/jsoup/select/Elements;", "select", [items, query]) => {
                let out = self.alloc("Lorg/jsoup/select/Elements;")?;
                for node in self.copy_items(items)? {
                    let sub = self.http_builtin(
                        "Lorg/jsoup/nodes/Element;",
                        "select",
                        &[node, query.clone()],
                    )?;
                    let results = self.copy_items(&sub)?;
                    ensure!(
                        results.len() + self.get(&out)?.items.len() <= self.room(4096),
                        "selection limit"
                    );
                    self.edit(&out)?.items.extend(results);
                }
                out
            }
            ("Lorg/jsoup/nodes/Element;", "isBlock", [r]) => {
                let tag = self.get(r)?.fields.get("tagName").context("tag")?;
                N(BLOCK_TAGS.contains(&tag.text()?) as i64)
            }
            ("Lorg/jsoup/parser/Parser;", "xmlParser", []) => {
                self.alloc("Lorg/jsoup/parser/Parser;")?
            }
            (
                "Lorg/jsoup/Jsoup;",
                "parse",
                [S(text), base @ S(_), parser @ R(_)] | [S(text), _, base @ S(_), parser @ R(_)],
            ) if &*self.get(parser)?.class == "Lorg/jsoup/parser/Parser;" => {
                self.xml_document(text, base)?
            }
            (
                "Lorg/jsoup/nodes/Document;" | "Lorg/jsoup/nodes/Element;",
                "select" | "selectFirst",
                [doc, S(query)],
            ) if self.get(doc)?.fields.contains_key("xml") => {
                self.xml_select(doc, query, &*m.name == "selectFirst")?
            }
            ("Lorg/jsoup/Jsoup;", "parse" | "parseBodyFragment", [S(text), ..]) => {
                let doc = self.alloc("Lorg/jsoup/nodes/Document;")?;
                self.set(&doc, "source", S(text.clone()))?;
                if let Some(S(base)) = args.last().filter(|_| args.len() > 1) {
                    self.set(&doc, "base", S(base.clone()))?;
                }
                doc
            }
            (
                "Lorg/jsoup/nodes/Document;" | "Lorg/jsoup/nodes/Element;",
                "select" | "selectFirst",
                [doc, S(query)],
            ) => {
                ensure!(query.len() <= 256, "selector limit");
                let text = self
                    .get(doc)?
                    .fields
                    .get("source")
                    .context("document")?
                    .text()?
                    .to_owned();
                self.bytes = self.bytes.checked_sub(text.len()).context("parse limit")?;
                let html = Html::parse_document(&text);
                let (query, contains_data) = if let Some((selector, data)) = query
                    .strip_suffix(')')
                    .and_then(|s| s.split_once(":containsData("))
                {
                    (selector, Some(data.to_lowercase()))
                } else {
                    (&**query, None)
                };
                let mut text_match = None;
                let match_own = query.contains(":matchesOwn(");
                let query = if let Some((prefix, pattern)) = query.strip_suffix(')').and_then(|s| {
                    s.rsplit_once(if match_own {
                        ":matchesOwn("
                    } else {
                        ":matches("
                    })
                }) {
                    text_match = Some(
                        regex::RegexBuilder::new(pattern)
                            .size_limit(65536)
                            .dfa_size_limit(262144)
                            .build()?,
                    );
                    prefix
                } else {
                    query
                };
                // Jsoup text predicates are evaluated on the subject, before a sibling
                // or descendant combinator. Other comma-separated branches stay independent.
                let mut contains = None;
                let mut child = None;
                let own = query.contains(":containsOwn(");
                let token = if own { ":containsOwn(" } else { ":contains(" };
                let query = if let Some((prefix, remaining)) = query.split_once(token) {
                    let (needle, tail) =
                        remaining.split_once(')').context("unterminated contains")?;
                    let (branches, left) = prefix
                        .rsplit_once(',')
                        .map_or(("", prefix), |(branches, left)| (branches, left.trim()));
                    // A nested :has(> child:contains(...)) tests the direct child and
                    // :has(child:contains(...)) any descendant, but sibling and
                    // descendant combinators still start at its parent.
                    let (left, tail) = if let Some((outer, inner)) = left.rsplit_once(":has(") {
                        let inner = inner.trim();
                        let (inner, direct) = inner
                            .strip_prefix('>')
                            .map_or((inner, false), |rest| (rest, true));
                        child = Some((
                            Selector::parse(inner.trim())
                                .map_err(|_| anyhow::anyhow!("invalid child selector"))?,
                            direct,
                        ));
                        (outer, tail.strip_prefix(')').context("unterminated has")?)
                    } else {
                        (left, tail)
                    };
                    let (tail, branches) = if let Some((rest, after)) = tail.split_once(',') {
                        (
                            rest,
                            if branches.is_empty() {
                                after.to_owned()
                            } else {
                                format!("{branches}, {after}")
                            },
                        )
                    } else {
                        (tail, branches.to_owned())
                    };
                    let mut negate = false;
                    let mut relation = "";
                    let mut predecessor = None;
                    let subject = if let Some((outer, inner)) = left.rsplit_once(":not(") {
                        ensure!(
                            inner == outer.split_whitespace().last().unwrap_or("")
                                || inner.is_empty(),
                            "unsupported negated predicate"
                        );
                        negate = true;
                        format!(
                            "{outer}{}",
                            tail.strip_prefix(')').context("unterminated not")?
                        )
                    } else if tail.trim().is_empty() {
                        if left.is_empty() {
                            "*".to_owned()
                        } else {
                            left.to_owned()
                        }
                    } else {
                        let right = tail.trim();
                        relation = if right.starts_with('+') {
                            "+"
                        } else if right.starts_with('>') {
                            ">"
                        } else {
                            " "
                        };
                        predecessor = Some(
                            Selector::parse(left)
                                .map_err(|_| anyhow::anyhow!("invalid text selector"))?,
                        );
                        right.trim_start_matches(relation).trim().to_owned()
                    };
                    let alternatives = if branches.is_empty() {
                        None
                    } else {
                        Some(
                            Selector::parse(&branches)
                                .map_err(|_| anyhow::anyhow!("invalid selector branch"))?,
                        )
                    };
                    contains = Some((
                        predecessor,
                        relation,
                        alternatives,
                        needle.to_lowercase(),
                        negate,
                    ));
                    if branches.is_empty() {
                        subject
                    } else {
                        format!("{branches}, {subject}")
                    }
                } else {
                    query.to_owned()
                };
                // Jsoup's :eq(n) counts siblings from zero.
                static EQ: std::sync::LazyLock<regex::Regex> =
                    std::sync::LazyLock::new(|| regex::Regex::new(r":eq\((\d{1,4})\)").unwrap());
                let query = EQ
                    .replace_all(&query, |c: &regex::Captures| {
                        format!(":nth-child({})", c[1].parse::<u32>().unwrap_or(0) + 1)
                    })
                    .into_owned();
                ensure!(query.matches('(').count() <= 6, "selector nesting limit");
                // Jsoup uses attribute ~= for a regular expression, while CSS uses
                // the same operator to test membership in a whitespace-separated list.
                static ATTR_PATTERN: std::sync::LazyLock<regex::Regex> =
                    std::sync::LazyLock::new(|| {
                        regex::Regex::new(r"\[([a-zA-Z0-9_-]+)~=([^\]]+)\]").unwrap()
                    });
                let mut attr_regex = None;
                let query = if let Some(caps) = ATTR_PATTERN.captures(&query) {
                    ensure!(
                        ATTR_PATTERN.find_iter(&query).count() == 1 && !query.contains(','),
                        "complex regex selector"
                    );
                    let part = caps.get(0).context("attribute regex")?;
                    let negate =
                        query[..part.start()].ends_with(":not(") && query[part.end()..] == *")";
                    ensure!(
                        negate
                            || query[part.end()..]
                                .trim_start_matches('[')
                                .split(']')
                                .next_back()
                                .unwrap_or("")
                                .is_empty(),
                        "regex selector subject"
                    );
                    let re = regex::RegexBuilder::new(&caps[2])
                        .size_limit(65536)
                        .dfa_size_limit(262144)
                        .build()?;
                    attr_regex = Some((caps[1].to_string(), re, negate));
                    if negate {
                        let subject = &query[..part.start() - 5];
                        if subject.is_empty()
                            || subject.ends_with(char::is_whitespace)
                            || subject.ends_with(['>', '+', '~'])
                        {
                            format!("{subject}*")
                        } else {
                            subject.to_owned()
                        }
                    } else {
                        ATTR_PATTERN.replace(&query, "[$1]").into_owned()
                    }
                } else {
                    query
                };
                static UNQUOTED: std::sync::LazyLock<regex::Regex> =
                    std::sync::LazyLock::new(|| {
                        regex::Regex::new(r"=([a-zA-Z0-9.+_/:?&=\p{L} -]+)\]").unwrap()
                    });
                static NS_ATTR: std::sync::LazyLock<regex::Regex> =
                    std::sync::LazyLock::new(|| {
                        regex::Regex::new(r"\[([a-zA-Z_-]+):([a-zA-Z_-]+)").unwrap()
                    });
                let query = NS_ATTR.replace_all(&query, r"[$1\:$2");
                let query = UNQUOTED.replace_all(&query, "='$1']");
                let query = if query.trim_start().starts_with('>') {
                    std::borrow::Cow::Owned(
                        query
                            .split(',')
                            .map(|q| {
                                if q.trim_start().starts_with('>') {
                                    format!("body {}", q.trim())
                                } else {
                                    q.to_owned()
                                }
                            })
                            .collect::<Vec<_>>()
                            .join(","),
                    )
                } else {
                    query
                };
                let selector = Selector::parse(&query)
                    .map_err(|_| anyhow::anyhow!("unsupported selector {query}"))?;
                let elements = self.alloc("Lorg/jsoup/select/Elements;")?;
                let base = self
                    .get(doc)?
                    .fields
                    .get("base")
                    .and_then(|b| Url::parse(b.text().ok()?).ok());
                let selector_text = S(query.into_owned().into());
                for (index, element) in html.select(&selector).enumerate() {
                    if let Some((key, re, negate)) = &attr_regex {
                        let attr = element.attr(key).unwrap_or_default();
                        self.bytes = self
                            .bytes
                            .checked_sub(attr.len())
                            .context("attribute limit")?;
                        if (element.attr(key).is_some() && re.is_match(attr)) == *negate {
                            continue;
                        }
                    }
                    if let Some(re) = &text_match {
                        let own = element
                            .children()
                            .filter_map(|n| n.value().as_text().map(|t| &**t));
                        let text = if match_own {
                            own.collect::<Vec<_>>()
                        } else {
                            element.text().collect()
                        };
                        let text = text
                            .into_iter()
                            .flat_map(str::split_whitespace)
                            .collect::<Vec<_>>()
                            .join(" ");
                        self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                        if !re.is_match(&text) {
                            continue;
                        }
                    }
                    if let Some((previous, relation, branches, needle, negate)) = &contains {
                        if !branches
                            .as_ref()
                            .is_some_and(|selector| selector.matches(&element))
                        {
                            let mut check_text = |node: scraper::ElementRef<'_>| -> Result<bool> {
                                let text = if own {
                                    node.children()
                                        .filter_map(|c| c.value().as_text())
                                        .flat_map(|s| s.split_whitespace())
                                        .collect::<Vec<_>>()
                                        .join(" ")
                                } else {
                                    node.text()
                                        .flat_map(str::split_whitespace)
                                        .collect::<Vec<_>>()
                                        .join(" ")
                                };
                                self.bytes =
                                    self.bytes.checked_sub(text.len()).context("text limit")?;
                                Ok(text.to_lowercase().contains(needle))
                            };
                            let mut matches_text = |node: scraper::ElementRef<'_>| -> Result<bool> {
                                let Some((child, direct)) = &child else {
                                    return check_text(node);
                                };
                                let inside: Box<dyn Iterator<Item = _>> = if *direct {
                                    Box::new(node.children())
                                } else {
                                    Box::new(node.descendants().skip(1))
                                };
                                for item in inside.filter_map(scraper::ElementRef::wrap) {
                                    self.steps =
                                        self.steps.checked_sub(1).context("selector limit")?;
                                    if child.matches(&item) && check_text(item)? {
                                        return Ok(true);
                                    }
                                }
                                Ok(false)
                            };
                            let mut hit = false;
                            if let Some(selector) = previous {
                                if *relation == "+" {
                                    if let Some(node) =
                                        element.prev_siblings().find_map(scraper::ElementRef::wrap)
                                    {
                                        hit = selector.matches(&node) && matches_text(node)?;
                                    }
                                } else {
                                    for node in
                                        element.ancestors().filter_map(scraper::ElementRef::wrap)
                                    {
                                        hit = selector.matches(&node) && matches_text(node)?;
                                        if hit || *relation == ">" {
                                            break;
                                        }
                                    }
                                }
                            } else {
                                hit = matches_text(element)?
                            }
                            if hit == *negate {
                                continue;
                            }
                        }
                    }
                    if let Some(ref needle) = contains_data {
                        let body = element.inner_html();
                        self.bytes = self.bytes.checked_sub(body.len()).context("data limit")?;
                        if !body.to_lowercase().contains(needle) {
                            continue;
                        }
                    }
                    ensure!(
                        self.get(&elements)?.items.len() < self.room(4096),
                        "selection limit"
                    );
                    let item = self.jsoup_element(element, base.as_ref())?;
                    self.set(&item, "document", doc.clone())?;
                    self.set(&item, "selector", selector_text.clone())?;
                    self.set(&item, "position", N(index as i64))?;
                    if &*m.name == "selectFirst" {
                        if let Some(next) =
                            element.next_siblings().find_map(scraper::ElementRef::wrap)
                        {
                            let sibling = self.alloc("Lorg/jsoup/nodes/Element;")?;
                            for (k, v) in next.value().attrs() {
                                self.bytes =
                                    self.bytes.checked_sub(v.len()).context("attribute limit")?;
                                self.set(&sibling, &format!("@{k}"), S(v.into()))?;
                            }
                            self.set(&item, "next", sibling)?;
                        }
                        return Ok(Some(item));
                    }
                    self.edit(&elements)?.items.push(item);
                }
                if &*m.name == "selectFirst" {
                    N(0)
                } else {
                    elements
                }
            }
            ("Lorg/jsoup/nodes/Element;" | "Lorg/jsoup/nodes/Node;", "absUrl", [r, S(k)]) => self
                .get(r)?
                .fields
                .get(format!("@abs:{k}").as_str())
                .cloned()
                .unwrap_or(S("".into())),
            ("Lorg/jsoup/nodes/TextNode;", "<init>", [r, S(text)]) => {
                self.set(r, "text", S(text.clone()))?;
                N(0)
            }
            ("Lorg/jsoup/nodes/TextNode;", "text", [r]) => {
                let whole = self.get(r)?.fields.get("text").context("missing text")?;
                let space = [' ', '\t', '\n', '\x0c', '\r', '\u{a0}'];
                let mut text = String::new();
                for ch in whole.text()?.chars() {
                    if !space.contains(&ch) {
                        if !['\u{200b}', '\u{ad}'].contains(&ch) {
                            text.push(ch)
                        }
                    } else if !text.ends_with(' ') {
                        text.push(' ')
                    }
                }
                self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                S(text.into())
            }
            ("Lorg/jsoup/nodes/TextNode;", "getWholeText", [r]) => self
                .get(r)?
                .fields
                .get("text")
                .cloned()
                .context("text node")?,
            ("Lorg/jsoup/nodes/Element;", "closest", [r, S(_)])
            | (
                "Lorg/jsoup/nodes/Element;" | "Lorg/jsoup/nodes/Node;",
                "parent" | "childNodes" | "wholeText" | "outerHtml" | "documentPosition",
                [r],
            ) => {
                let fields = &self.get(r)?.fields;
                if &*m.name == "parent" {
                    if let Some(p) = fields.get("parent") {
                        return Ok(Some(p.clone()));
                    }
                }
                let Some(doc) = fields.get("document") else {
                    return Ok(Some(N(0)));
                };
                let source = self
                    .get(doc)?
                    .fields
                    .get("source")
                    .context("document")?
                    .text()?;
                let previous = Selector::parse(fields.get("selector").context("selector")?.text()?)
                    .map_err(|_| anyhow::anyhow!("invalid selector"))?;
                let pos = fields.get("position").context("element index")?.num()? as usize;
                let base = self
                    .get(doc)?
                    .fields
                    .get("base")
                    .and_then(|b| Url::parse(b.text().ok()?).ok());
                let doc = doc.clone();
                let remaining = self
                    .bytes
                    .checked_sub(source.len())
                    .context("parse limit")?;
                let html = Html::parse_document(source);
                self.bytes = remaining;
                let origin = html.select(&previous).nth(pos).context("missing element")?;
                if &*m.name == "documentPosition" {
                    let all = Selector::parse("*").unwrap();
                    let at = html.select(&all).position(|e| e.id() == origin.id());
                    return Ok(Some(N(at.context("element index")? as i64)));
                }
                if &*m.name == "outerHtml" {
                    let html = origin.html();
                    self.bytes = self.bytes.checked_sub(html.len()).context("HTML size")?;
                    return Ok(Some(S(html.into())));
                }
                if &*m.name == "wholeText" {
                    let mut text = String::new();
                    for n in origin.descendants() {
                        if let Some(v) = n.value().as_text() {
                            text.push_str(v)
                        } else if n.value().as_element().is_some_and(|e| e.name() == "br") {
                            text.push('\n')
                        }
                    }
                    self.bytes = self.bytes.checked_sub(text.len()).context("text limit")?;
                    return Ok(Some(S(text.into())));
                }
                if &*m.name == "childNodes" {
                    let list = self.alloc("Ljava/util/ArrayList;")?;
                    let all = Selector::parse("*").unwrap();
                    let mut positions = html.select(&all).enumerate();
                    for node in origin.children() {
                        ensure!(
                            self.get(&list)?.items.len() < self.room(4096),
                            "child node limit"
                        );
                        let child = if let Some(element) = scraper::ElementRef::wrap(node) {
                            let (index, _) = positions
                                .find(|(_, e)| e.id() == element.id())
                                .context("child index")?;
                            let out = self.jsoup_element(element, base.as_ref())?;
                            self.set(&out, "document", doc.clone())?;
                            self.set(&out, "selector", S("*".into()))?;
                            self.set(&out, "position", N(index as i64))?;
                            out
                        } else {
                            let (kind, v): (&str, &str) = if let Some(text) = node.value().as_text()
                            {
                                ("Lorg/jsoup/nodes/TextNode;", text.as_ref())
                            } else if let Some(comment) = node.value().as_comment() {
                                ("Lorg/jsoup/nodes/Comment;", comment.as_ref())
                            } else {
                                bail!("unknown child node")
                            };
                            let item = self.alloc(kind)?;
                            self.bytes = self.bytes.checked_sub(v.len()).context("node limit")?;
                            self.set(&item, "text", S(v.into()))?;
                            item
                        };
                        self.set(&child, "parent", r.clone())?;
                        self.set(&child, "siblings", list.clone())?;
                        self.set(
                            &child,
                            "sibling",
                            N(self.get(&list)?.items.len() as i64 + 1),
                        )?;
                        self.edit(&list)?.items.push(child);
                    }
                    return Ok(Some(list));
                }
                let parent = if let [_, S(query)] = args {
                    ensure!(
                        query.len() <= 256 && !query.contains(['(', ')']),
                        "invalid ancestor selector"
                    );
                    let selector = Selector::parse(query)
                        .map_err(|_| anyhow::anyhow!("invalid ancestor selector"))?;
                    std::iter::once(origin)
                        .chain(origin.ancestors().filter_map(scraper::ElementRef::wrap))
                        .find(|e| selector.matches(e))
                } else {
                    origin.parent().and_then(scraper::ElementRef::wrap)
                };
                let Some(parent) = parent else {
                    return Ok(Some(N(0)));
                };
                let out = self.jsoup_element(parent, base.as_ref())?;
                let all = Selector::parse("*").unwrap();
                let index = html
                    .select(&all)
                    .position(|e| e.id() == parent.id())
                    .context("ancestor index")?;
                self.set(&out, "document", doc)?;
                self.set(&out, "selector", S("*".into()))?;
                self.set(&out, "position", N(index as i64))?;
                out
            }
            (
                "Lorg/jsoup/nodes/Element;"
                | "Lorg/jsoup/nodes/TextNode;"
                | "Lorg/jsoup/nodes/Node;",
                "nextSibling",
                [r],
            ) => {
                // Nodes listed by their parent know their place, a selected element is
                // found in its parent's list by its document position.
                let mut node = r.clone();
                if !self.get(r)?.fields.contains_key("siblings") {
                    const NODE: &str = "Lorg/jsoup/nodes/Element;";
                    let at = self.http_builtin(NODE, "documentPosition", args)?;
                    let parent = self.http_builtin(NODE, "parent", args)?;
                    if parent == N(0) {
                        return Ok(Some(N(0)));
                    }
                    let nodes = self.http_builtin(NODE, "childNodes", &[parent])?;
                    node = N(0);
                    for child in self.copy_items(&nodes)? {
                        if self.get(&child)?.fields.get("position") == Some(&at) {
                            node = child;
                        }
                    }
                    ensure!(node != N(0), "unsupported sibling lookup");
                }
                let fields = &self.get(&node)?.fields;
                let next = fields.get("sibling").context("sibling")?.num()? as usize;
                let nodes = fields.get("siblings").context("siblings")?;
                self.get(nodes)?.items.get(next).cloned().unwrap_or(N(0))
            }
            ("Lorg/jsoup/nodes/Element;", "className", [r]) => self
                .get(r)?
                .fields
                .get("@class")
                .cloned()
                .unwrap_or(S("".into())),
            ("Lorg/jsoup/nodes/Element;", "classNames", [_]) => {
                let names = self.http_builtin("Lorg/jsoup/nodes/Element;", "className", args)?;
                let set = self.alloc("Ljava/util/LinkedHashSet;")?;
                for name in names.text()?.split_whitespace() {
                    self.add_set(&set, &S(name.into()))?;
                }
                set
            }
            ("Lorg/jsoup/nodes/Element;", "firstElementChild", [node]) => {
                let children = self.http_builtin(
                    "Lorg/jsoup/nodes/Element;",
                    "select",
                    &[node.clone(), S("> *".into())],
                )?;
                self.get(&children)?.items.first().cloned().unwrap_or(N(0))
            }
            ("Lorg/jsoup/nodes/Element;", "parents", [node]) => {
                let out = self.alloc("Lorg/jsoup/select/Elements;")?;
                let mut at = node.clone();
                for _ in 0..64 {
                    at = self.http_builtin("Lorg/jsoup/nodes/Element;", "parent", &[at])?;
                    if at == N(0) {
                        break;
                    }
                    self.edit(&out)?.items.push(at.clone());
                }
                out
            }
            ("Lorg/jsoup/select/Elements;", "hasText", [nodes]) => {
                let mut any = false;
                for node in &self.get(nodes)?.items {
                    let text = self.get(node)?.fields.get("text");
                    any |= text.is_some_and(|t| t.text().is_ok_and(|t| !t.trim().is_empty()));
                }
                N(any as i64)
            }
            ("Lorg/jsoup/select/Elements;", "eachAttr", [nodes, S(key)]) => {
                let out = self.alloc("Ljava/util/ArrayList;")?;
                for node in self.copy_items(nodes)? {
                    if let Some(value) = self.get(&node)?.fields.get(format!("@{key}").as_str()) {
                        let value = value.clone();
                        self.edit(&out)?.items.push(value);
                    }
                }
                out
            }
            ("Landroid/net/Uri;", "getQueryParameter", [r, S(key)]) => {
                let url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                let found = url.query_pairs().find(|(k, _)| k == &**key);
                found.map_or(N(0), |(_, v)| S(v.into()))
            }
            ("Lokhttp3/HttpUrl$Builder;", "removeAllQueryParameters", [r, S(key)]) => {
                let mut url = Url::parse(self.get(r)?.fields.get("url").context("URL")?.text()?)?;
                let kept: Vec<(String, String)> = url
                    .query_pairs()
                    .filter(|(k, _)| k != &**key)
                    .map(|(k, v)| (k.into(), v.into()))
                    .collect();
                if kept.is_empty() {
                    url.set_query(None)
                } else {
                    url.query_pairs_mut().clear().extend_pairs(kept);
                }
                self.set(r, "url", S(String::from(url).into()))?;
                r.clone()
            }
            ("Lokio/ByteString$Companion;", "decodeBase64", [_, S(text)]) => {
                use base64::{engine::general_purpose::*, Engine};
                ensure!(text.len() <= 65536, "byte string limit");
                let Ok(bytes) = STANDARD_NO_PAD.decode(text.trim_end_matches('=')) else {
                    return Ok(Some(N(0)));
                };
                self.bytes = self
                    .bytes
                    .checked_sub(bytes.len() * std::mem::size_of::<V>())
                    .context("byte string budget")?;
                let out = self.alloc("Lokio/ByteString;")?;
                self.edit(&out)?.items = bytes.into_iter().map(|b| N(b as i64)).collect();
                out
            }
            ("Lorg/jsoup/nodes/Element;", "nextElementSibling", [r]) => {
                self.get(r)?.fields.get("next").cloned().unwrap_or(N(0))
            }
            ("Lorg/jsoup/select/Elements;", "last", [r]) => {
                self.get(r)?.items.last().cloned().unwrap_or(N(0))
            }
            ("Lorg/jsoup/select/Elements;", "first", [r]) => {
                self.get(r)?.items.first().cloned().unwrap_or(N(0))
            }
            ("Lorg/jsoup/nodes/Element;", "text" | "data" | "ownText", [r]) => {
                let fields = &self.get(r)?.fields;
                fields
                    .get(&m.name)
                    .or_else(|| fields.get("text"))
                    .context("no text")?
                    .clone()
            }
            ("Lorg/jsoup/nodes/Element;" | "Lorg/jsoup/nodes/Node;", "attr", [r, S(k)]) => self
                .get(r)?
                .fields
                .get(format!("@{k}").as_str())
                .cloned()
                .unwrap_or(S("".into())),
            ("Lorg/jsoup/select/Elements;", "text", [r]) => {
                let mut texts = vec![];
                for item in &self.get(r)?.items {
                    texts.push(self.get(item)?.fields.get("text").context("text")?.text()?)
                }
                let combined = texts.join(" ");
                self.bytes = self
                    .bytes
                    .checked_sub(combined.len())
                    .context("text limit")?;
                S(combined.into())
            }
            ("Lorg/jsoup/select/Elements;", "attr", [r, S(k)]) => {
                let key = format!("@{k}");
                let mut value = S("".into());
                for item in &self.get(r)?.items {
                    if let Some(v) = self.get(item)?.fields.get(key.as_str()) {
                        value = v.clone();
                        break;
                    }
                }
                value
            }
            ("Lokhttp3/Request$Builder;", "post" | "put" | "delete", _) => {
                bail!("HTTP method not enabled")
            }
            _ => return Ok(None),
        };
        Ok(Some(out))
    }
}

impl Vm<'_> {
    pub(crate) fn http_builtin(&mut self, class: &str, name: &str, args: &[V]) -> Result<V> {
        let member = Member {
            key: Default::default(),
            class: class.into(),
            name: name.into(),
            code: None,
            shorty: None,
        };
        self.http(&member, args, 0)?.context("missing HTTP API")
    }

    pub fn source_entry(&mut self, source: &V, name: &str, args: &[V]) -> Result<V> {
        let class = self.get(source)?.class.clone();
        if self.dex.find(&class, name)?.is_some() {
            return self.call(source, name, args);
        }
        let fetch = format!(
            "fetch{}",
            name.strip_prefix("get").context("bad source entry")?
        );
        if self.dex.find(&class, &fetch)?.is_some() {
            let (_, params) = args.split_last().context("missing continuation")?;
            let obs = self.call(source, &fetch, params)?;
            return self.rx_single(&obs);
        }
        let anime = self.dex.derives(&class, ANIME);
        let parsed = self.dex.derives(&class, PARSED) || self.dex.derives(&class, PARSED_ANIME);
        ensure!(
            anime || parsed || self.dex.derives(&class, HTTP),
            "missing {name}"
        );
        let stem = match name {
            "getPopularAnime" => "popularAnime",
            "getSearchAnime" => "searchAnime",
            "getAnimeDetails" => "animeDetails",
            "getEpisodeList" => "episodeList",
            "getVideoList" => "videoList",
            "getPopularManga" => "popularManga",
            "getSearchManga" => "searchManga",
            "getLatestUpdates" => "latestUpdates",
            "getMangaDetails" => "mangaDetails",
            "getChapterList" => "chapterList",
            "getImageUrl" => "imageUrl",
            "getPageList" => "pageList",
            _ => bail!("missing {name}"),
        };
        let document_parser = matches!(stem, "mangaDetails" | "animeDetails" | "pageList");
        let children = document_parser
            || matches!(
                stem,
                "imageUrl" | "chapterList" | "episodeList" | "videoList"
            );
        let builder = format!("{stem}Request");
        let request = if !children || self.dex.find(&class, &builder)?.is_some() {
            let (_, params) = args.split_last().context("missing continuation")?;
            self.call(source, &builder, params)?
        } else {
            let base = self.call(source, "getBaseUrl", &[])?;
            let path = self
                .get(args.first().context("missing model")?)?
                .fields
                .get("url")
                .context("missing path")?
                .text()?;
            let url = if stem == "imageUrl" {
                Url::parse(base.text()?)?.join(path)?.to_string()
            } else {
                format!("{}{path}", base.text()?)
            };
            let headers = self.http_builtin(HTTP, "getHeaders", std::slice::from_ref(source))?;
            let request = self.alloc("Lokhttp3/Request;")?;
            self.set(&request, "url", S(url.into()))?;
            self.set(&request, "headers", headers)?;
            request
        };
        let client = if self.dex.find(&class, "getClient")?.is_some() {
            self.call(source, "getClient", &[])?
        } else {
            self.alloc("Lokhttp3/OkHttpClient;")?
        };
        let call = self.http_builtin(
            "Lokhttp3/OkHttpClient;",
            "newCall",
            &[client, request.clone()],
        )?;
        let response = self.exchange(&call, true)?;
        let parser = format!("{stem}Parse");
        if !parsed || (!document_parser && self.dex.find(&class, &parser)?.is_some()) {
            return self.call(source, &parser, &[response]);
        }
        let data = self.http_builtin("Lokhttp3/Response;", "body", &[response])?;
        let text = self.http_builtin("Lokhttp3/ResponseBody;", "string", &[data])?;
        let url = self
            .get(&request)?
            .fields
            .get("url")
            .context("missing URL")?
            .clone();
        let document = self.http_builtin("Lorg/jsoup/Jsoup;", "parse", &[text, url])?;
        if document_parser {
            return self.call(source, &parser, &[document]);
        }
        let selector = self.call(source, &format!("{stem}Selector"), &[])?;
        let selected = self.http_builtin(
            "Lorg/jsoup/nodes/Document;",
            "select",
            &[document.clone(), selector],
        )?;
        let converter = format!("{}FromElement", stem.strip_suffix("List").unwrap_or(stem));
        let rows = self.alloc("Ljava/util/List;")?;
        for element in self.get(&selected)?.items.clone() {
            let row = self.call(source, &converter, &[element])?;
            self.edit(&rows)?.items.push(row);
        }
        if children {
            return Ok(rows);
        }
        let next = self.call(source, &format!("{stem}NextPageSelector"), &[])?;
        let more = next != N(0)
            && self.http_builtin(
                "Lorg/jsoup/nodes/Document;",
                "selectFirst",
                &[document, next],
            )? != N(0);
        let page = self.alloc(if anime {
            "Leu/kanade/tachiyomi/animesource/model/AnimesPage;"
        } else {
            "Leu/kanade/tachiyomi/source/model/MangasPage;"
        })?;
        self.set(&page, if anime { "animes" } else { "mangas" }, rows)?;
        self.set(&page, "hasNextPage", N(more as i64))?;
        Ok(page)
    }
}
