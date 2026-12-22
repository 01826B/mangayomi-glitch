use super::*;

impl Vm<'_> {
    pub(super) fn common(&mut self, m: &Member, args: &[V], depth: usize) -> Result<V> {
        let class = &*m.class;
        match (class, &*m.name, args) {
            ("Lkotlin/Pair;" | "Ljava/lang/String;", "hashCode", [r]) => {
                return Ok(N(self.value_hash(r, depth)? as i64))
            }
            (
                "Lokhttp3/CacheControl$Builder;"
                | "Ljava/util/ArrayDeque;"
                | "Lkotlin/collections/ArrayDeque;",
                "<init>",
                [_] | [_, N(_)],
            ) => (),
            (
                "Ljava/lang/StringBuilder;" | "Ljava/lang/IllegalStateException;",
                "<init>",
                [r, S(s)],
            ) => {
                self.spend(s.len(), "text limit")?;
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
            (owner, "clone", [r]) if owner == "Ljava/lang/Object;" || owner.starts_with('[') => {
                let obj = self.get(r)?;
                ensure!(obj.class.starts_with('['), "only array cloning supported");
                let array = self.alloc(&obj.class.clone())?;
                self.edit(&array)?.items = self.copy_items(r)?;
                return Ok(array);
            }
            ("Ljava/lang/Object;", "getClass", [r]) => {
                ensure!(r != &N(0), GuestException::Null("null object"));
                let ty = if matches!(r, S(_)) {
                    "Ljava/lang/String;".into()
                } else {
                    self.get(r)?.class.clone()
                };
                return self.class_token(ty);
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
                // Host headers are unique and ordered by name; the pairs are made once so every iterator sees one snapshot.
                let obj = self.get(r)?;
                if &*obj.class == "Lokhttp3/Headers;" && obj.items.is_empty() {
                    let mut entries: Vec<_> = obj.fields.clone().into_iter().collect();
                    entries.sort_unstable_by(|a, b| a.0.cmp(&b.0));
                    for (key, value) in entries {
                        let pair = self.pair(S(key), value)?;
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
                HTTP | PARSED | PARSED_ANIME | ANIME | "Ljava/util/concurrent/ConcurrentHashMap;",
                "<init>",
                [_],
            ) => {}
            ("Ljava/lang/Object;", "equals", [a, b]) => {
                return Ok(N(self.same(a, b, depth)? as i64))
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
                self.spend(out.len(), "collection text budget")?;
                return Ok(S(out.into()));
            }
            ("Ljava/lang/Object;", "toString", [S(text)]) => return Ok(S(text.clone())),
            ("Ljava/lang/Object;" | "Ljava/lang/StringBuilder;", "<init>", [_]) => (),
            _ => bail!("unsupported host call {class}.{}", m.name),
        }
        Ok(N(0))
    }
}
