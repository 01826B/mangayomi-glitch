use super::*;

impl Vm<'_> {
    pub(super) fn collections(&mut self, m: &Member, args: &[V], depth: usize) -> Result<V> {
        let class = &*m.class;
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
            ("Ljava/util/List;" | "Ljava/util/ArrayList;", "set", [r, N(index), item]) => {
                let slot = self
                    .edit(r)?
                    .items
                    .get_mut(usize::try_from(*index)?)
                    .context("bad list index")?;
                return Ok(std::mem::replace(slot, item.clone()));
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
            ("Ljava/util/Objects;", "requireNonNull", [value, ..]) => {
                ensure!(*value != N(0), "NullPointerException");
                return Ok(value.clone());
            }

            ("Lkotlin/TuplesKt;", "to", [a, b]) => {
                return self.pair(a.clone(), b.clone());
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
                self.spend(std::mem::size_of::<V>() * values.len(), "list budget")?;
                self.edit(r)?.items.extend(values);
                return Ok(N(1));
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
            ("Ljava/util/ArrayList;" | "Ljava/util/Collection;", "toArray", [r, array]) => {
                let out = self.alloc(&self.get(array)?.class.clone())?;
                self.edit(&out)?.items = self.copy_items(r)?;
                return Ok(out);
            }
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
                | "Ljava/util/AbstractList;"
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
            ("Lkotlin/ranges/RangesKt;", "coerceAtLeast", [N(n), N(limit)]) => {
                return Ok(N(*n.max(limit)))
            }
            (
                "Lkotlin/ranges/RangesKt;",
                "coerceAtMost",
                [N(n), N(limit)] | [N(n), _, N(limit), _],
            ) => return Ok(N(*n.min(limit))),
            ("Lkotlin/ranges/RangesKt;", "step", [range, N(stride)]) => {
                ensure!(*stride > 0, "step must be positive");
                let values = self.copy_items(range)?;
                return self.collection(
                    "Lkotlin/ranges/IntProgression;",
                    values.into_iter().step_by(*stride as usize).collect(),
                );
            }
            ("Lkotlin/ranges/RangesKt;", "downTo", [N(from), N(to)]) => {
                ensure!(
                    from.saturating_sub(*to) < self.room(4096) as i64,
                    "range limit"
                );
                self.tick(
                    from.saturating_sub(*to).max(0) as usize / 64,
                    "range budget",
                )?;
                let range = self.alloc("Lkotlin/ranges/IntProgression;")?;
                for n in (*to..=*from).rev() {
                    let num = self.object("Ljava/lang/Integer;", "value", N(n))?;
                    self.edit(&range)?.items.push(num)
                }
                return Ok(range);
            }
            ("Lkotlin/ranges/RangesKt;", "coerceIn", [N(v), N(lo), N(hi)]) => {
                ensure!(lo <= hi, "empty range");
                return Ok(N((*v).clamp(*lo, *hi)));
            }
            ("Lkotlin/ranges/RangesKt;", "until", [N(from), N(to)]) => {
                ensure!(
                    to.saturating_sub(*from) <= self.room(4096) as i64,
                    "range limit"
                );
                self.tick(
                    to.saturating_sub(*from).max(0) as usize / 64,
                    "range budget",
                )?;
                let range = self.alloc("Lkotlin/ranges/IntRange;")?;
                for n in *from..*to {
                    let obj = self.object("Ljava/lang/Integer;", "value", N(n))?;
                    self.edit(&range)?.items.push(obj)
                }
                return Ok(range);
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
                "Ljava/util/Collection;" | "Ljava/util/List;" | "Ljava/util/ArrayList;",
                "add",
                [r, item],
            ) => {
                ensure!(self.get(r)?.items.len() < self.room(4096), "list limit");
                self.spend(std::mem::size_of::<V>(), "list limit")?;
                self.edit(r)?.items.push(item.clone());
                return Ok(N(1));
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
                            return self.field(item, "value", "integer range").cloned();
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
                self.spend(
                    (hi - lo + 1).max(0) as usize * std::mem::size_of::<V>(),
                    "range limit",
                )?;
                self.edit(r)?.items = (*lo..=*hi).map(N).collect();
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
                    return self.field(&item, "value", "bad integer").cloned();
                }
                return Ok(item);
            }
            ("Ljava/util/List;", "replaceAll", [list, block]) => {
                let (unit, f) = self.method(block, "apply", "missing unary operator")?;
                for (i, item) in self.copy_items(list)?.into_iter().enumerate() {
                    let next = self.execute(unit, f, &[block.clone(), item], depth + 1)?;
                    *self.edit(list)?.items.get_mut(i).context("list modified")? = next;
                }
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
            (
                "Ljava/util/ArrayList;" | "Ljava/util/List;" | "Ljava/util/Collection;",
                "clear",
                [r],
            ) => self.edit(r)?.items.clear(),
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
                return self.collection("Ljava/util/List;", values);
            }
            ("Lkotlin/ranges/IntRange;", "<init>", [r, N(from), N(to)]) => {
                ensure!(
                    to.saturating_sub(*from) < self.room(4096) as i64,
                    "range limit"
                );
                self.tick(
                    to.saturating_sub(*from).max(0) as usize / 64,
                    "range budget",
                )?;
                for n in *from..=*to {
                    let obj = self.object("Ljava/lang/Integer;", "value", N(n))?;
                    self.edit(r)?.items.push(obj);
                }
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
            ("Lkotlin/comparisons/ComparisonsKt;", "maxOf", [_, _, _]) => {
                let mut best = (i64::MIN, N(0));
                for item in args {
                    let n = self.field(item, "value", "comparable")?.num()?;
                    if n >= best.0 {
                        best = (n, item.clone())
                    }
                }
                return Ok(best.1);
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
            (
                "Lkotlin/collections/CollectionsKt;"
                | "Lkotlin/collections/ArraysKt;"
                | "Ljava/util/List;"
                | "Ljava/util/ArrayList;",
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
            ("Lkotlin/collections/CollectionsKt;", "asSequence", [r])
            | ("Ljava/util/Collections;", "synchronizedSet" | "synchronizedList", [r]) => {
                return Ok(r.clone())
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
                return self.field(r, key, "triple field").cloned();
            }
            (
                "Ljava/util/Set;" | "Ljava/util/List;" | "Ljava/util/Collection;",
                "retainAll",
                [r, other],
            ) => {
                let keep = self.copy_items(other)?;
                let mut items = self.copy_items(r)?;
                self.tick(items.len() * keep.len(), "set budget")?;
                let before = items.len();
                items.retain(|x| keep.contains(x));
                let changed = items.len() != before;
                self.edit(r)?.items = items;
                return Ok(N(changed as i64));
            }
            ("Ljava/lang/Comparable;", "compareTo", [a, b]) => {
                return Ok(N(self.compare_values(a, b)?))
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
                    .field(edge.context("empty range")?, "value", "integer range")
                    .cloned();
            }
            ("Ljava/util/List;" | "Ljava/util/ArrayList;", "listIterator", [r] | [r, N(_)]) => {
                let start = args.get(1).map_or(Ok(0), V::num)?;
                ensure!(
                    (0..=self.get(r)?.items.len() as i64).contains(&start),
                    "list index"
                );
                let iter = self.object("Ljava/util/ListIterator;", "source", r.clone())?;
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
            _ => return self.common(m, args, depth),
        }
        Ok(N(0))
    }
}
