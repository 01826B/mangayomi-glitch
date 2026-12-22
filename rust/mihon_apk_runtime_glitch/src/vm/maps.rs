use super::*;

impl Vm<'_> {
    pub(super) fn maps(&mut self, m: &Member, args: &[V], depth: usize) -> Result<V> {
        let class = &*m.class;
        match (class, &*m.name, args) {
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
                    let put = Member::host(m.class.clone(), "put");
                    for pair in entries.as_chunks::<2>().0 {
                        self.tick(self.get(map)?.items.len() / 2 + 1, "map budget")?;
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
                "Ljava/util/Map;"
                | "Ljava/util/AbstractMap;"
                | "Ljava/util/LinkedHashMap;"
                | "Ljava/util/HashMap;",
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
                    let block = self.field(r, "default", "missing map key").cloned()?;
                    let (unit, f) = self.method(&block, "invoke", "map default")?;
                    return self.execute(unit, f, &[block, k.clone()], depth + 1);
                }
                if let [_, _, value] = args {
                    ensure!(items.len() < 8192, "map limit");
                    items.extend_from_slice(&[k.clone(), value.clone()]);
                }
                return Ok(N(0));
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
            ("Lkotlinx/serialization/json/JsonObject;", "<init>", [r, map]) => {
                let mut fields = serde_json::Map::new();
                for [key, v] in self.copy_items(map)?.as_chunks::<2>().0 {
                    fields.insert(key.text()?.to_owned(), self.copy_json(v)?);
                }
                self.serial
                    .insert(r.index()?, serde_json::Value::Object(fields));
                self.set(r, "map", map.clone())?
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
            ("Ljava/util/concurrent/ConcurrentHashMap;", "newKeySet", []) => {
                return self.alloc("Ljava/util/concurrent/ConcurrentHashMap$KeySetView;")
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
                return self.collection("Ljava/util/LinkedHashMap;", pairs);
            }
            ("Lkotlin/collections/MapsKt;", "emptyMap", []) => {
                return self.alloc("Ljava/util/Map;")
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
            (
                "Ljava/util/Map;" | "Ljava/util/LinkedHashMap;" | "Ljava/util/HashMap;",
                "entrySet",
                [map],
            )
            | ("Lkotlinx/serialization/json/JsonObject;", "entrySet", [map]) => {
                let set = self.alloc("Ljava/util/Set;")?;
                let pairs = self.map_pairs(map)?;
                for pair in pairs.as_chunks::<2>().0.iter() {
                    let e = self.object("Ljava/util/Map$Entry;", "getKey", pair[0].clone())?;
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
            ("Lkotlin/collections/MapsKt;", "createMapBuilder", [] | [N(0..)]) => {
                return self.alloc("Ljava/util/LinkedHashMap;")
            }
            ("Lkotlin/collections/MapsKt;", "build", [map]) => {
                let out = self.alloc("Ljava/util/Map;")?;
                self.edit(&out)?.items = self.copy_items(map)?;
                return Ok(out);
            }
            ("Lkotlin/collections/MapsKt;", "toList", [r]) => {
                let actual = self.get(r)?.fields.get("map").unwrap_or(r).clone();
                let list = self.alloc("Ljava/util/ArrayList;")?;
                for kv in self.copy_items(&actual)?.as_chunks::<2>().0 {
                    let pair = self.pair(kv[0].clone(), kv[1].clone())?;
                    self.edit(&list)?.items.push(pair);
                }
                return Ok(list);
            }
            ("Lkotlin/collections/MapsKt;", "withDefault", [map, block]) => {
                let wrapped =
                    self.object("Lkotlin/collections/MapWithDefault;", "map", map.clone())?;
                self.set(&wrapped, "default", block.clone())?;
                return Ok(wrapped);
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
                ensure!(list.len() <= self.room(4096), "map limit");
                self.tick(list.len() * list.len() / 64, "map budget")?;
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
                let cap = self.field(r, "size", "cache size")?.num()? as usize;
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
                return self.collection("Ljava/util/LinkedHashMap;", pairs.concat());
            }
            _ => return self.common(m, args, depth),
        }
        Ok(N(0))
    }
}
