use crate::vm::{Vm, V, V::*};
use anyhow::{bail, ensure, Context, Result};
use serde_json::{json, Value};
use std::collections::BTreeMap;

pub(crate) type Store = BTreeMap<String, BTreeMap<String, (String, Value)>>;
pub const STORE_LIMIT: usize = 65536;
pub(crate) const PREF: &str = "Landroid/content/SharedPreferences;";
pub(crate) const EDIT: &str = "Landroid/content/SharedPreferences$Editor;";

impl Vm<'_> {
    pub(crate) fn preference_op(
        &mut self,
        class: &str,
        method: &str,
        args: &[V],
    ) -> Result<Option<V>> {
        let (r, params) = args.split_first().context("preferences receiver")?;
        let namespace = self
            .get(r)?
            .fields
            .get("namespace")
            .context("preferences name")?
            .clone();
        let name = namespace.text()?;
        if let (PREF, "getString" | "contains", [key, ..], Some(edit)) = (
            class,
            method,
            params,
            self.cache.get("androidx.preference.edited"),
        ) {
            let fields = &self.get(edit)?.fields;
            if fields.get("setKey") == Some(key) {
                return Ok(Some(if method == "contains" {
                    N(1)
                } else {
                    fields.get("setText").context("edited preference")?.clone()
                }));
            }
        }
        let out = match (class, method, params) {
            (PREF, "getAll", []) => {
                let result = self.alloc("Ljava/util/LinkedHashMap;")?;
                let entries = self.store.get(name).cloned().unwrap_or_default();
                for (key, (op, _)) in entries {
                    let (method, boxed) = match op.as_str() {
                        "putInt" => ("getInt", "Integer"),
                        "putBoolean" => ("getBoolean", "Boolean"),
                        "putFloat" => ("getFloat", "Float"),
                        "putLong" => ("getLong", "Long"),
                        "putString" => ("getString", "String"),
                        "putStringSet" => ("getStringSet", "StringSet"),
                        _ => bail!("invalid preference type"),
                    };
                    let k = S(key.into());
                    let mut v = self
                        .preference_op(PREF, method, &[r.clone(), k.clone(), N(0)])?
                        .context("preference value")?;
                    if let N(n) = v {
                        let object = self.alloc(&format!("Ljava/lang/{};", boxed))?;
                        self.set(&object, "value", N(n))?;
                        v = object;
                    }
                    self.edit(&result)?.items.extend([k, v]);
                }
                result
            }
            (PREF, "edit", []) => {
                let editor = self.alloc(EDIT)?;
                self.set(&editor, "namespace", namespace)?;
                editor
            }
            (EDIT, "clear", []) => {
                self.set(r, "clear", N(1))?;
                r.clone()
            }
            (EDIT, "remove", [S(key)])
            | (
                EDIT,
                "putString" | "putInt" | "putLong" | "putFloat" | "putStringSet" | "putBoolean",
                [S(key), _, ..],
            ) => {
                ensure!(
                    key.len() <= 256 && self.get(r)?.items.len() < 3 * 256,
                    "editor limit"
                );
                let val = params.get(1).cloned().unwrap_or(N(0));
                let op = if val == N(0) && matches!(method, "putString" | "putStringSet") {
                    "remove"
                } else {
                    method
                };
                let val = if op == "putStringSet" {
                    let copy = self.alloc("Ljava/util/Set;")?;
                    self.edit(&copy)?.items = self.copy_items(&val)?;
                    copy
                } else {
                    val
                };
                self.edit(r)?
                    .items
                    .extend([S(key.clone()), S(op.into()), val]);
                r.clone()
            }
            (EDIT, "commit" | "apply", []) => {
                let mut next = self.store.clone();
                let map = next.entry(name.to_owned()).or_default();
                let editor = self.get(r)?;
                if editor.fields.contains_key("clear") {
                    map.clear()
                }
                let mut budget = STORE_LIMIT;
                for triple in editor.items.as_chunks::<3>().0 {
                    let key = triple[0].text()?;
                    let op = triple[1].text()?;
                    let v = &triple[2];
                    let value = match op {
                        "remove" => {
                            map.remove(key);
                            continue;
                        }
                        "putString" => {
                            budget = budget
                                .checked_sub(v.text()?.len())
                                .context("preference size")?;
                            json!(v.text()?)
                        }
                        "putStringSet" => {
                            let mut values = vec![];
                            for item in &self.get(v)?.items {
                                let text = item.text()?;
                                budget = budget
                                    .checked_sub(text.len() + 1)
                                    .context("preference size")?;
                                ensure!(values.len() < 256, "preference set limit");
                                if !values.contains(&text) {
                                    values.push(text);
                                }
                            }
                            json!(values)
                        }
                        _ => json!(v.num()?),
                    };
                    map.insert(key.to_owned(), (op.to_owned(), value));
                }
                ensure!(map.len() <= 256 && next.len() <= 64, "preference count");
                let size = serde_json::to_vec(&next)?.len();
                ensure!(size <= STORE_LIMIT, "preference size");
                self.bytes = self.bytes.checked_sub(size).context("preference budget")?;
                self.store = next;
                self.edit(r)?.items.clear();
                self.edit(r)?.fields.remove("clear");
                N((method == "commit") as i64)
            }
            (PREF, "contains", [S(key)]) => N((self
                .store
                .get(name)
                .is_some_and(|map| map.contains_key(&**key))
                || self.prefs.iter().any(|v| v["key"] == **key))
                as i64),
            (
                PREF,
                "getString" | "getBoolean" | "getInt" | "getLong" | "getFloat" | "getStringSet",
                [S(key), default, ..],
            ) => {
                if self.prefs.iter().any(|v| v["key"] == **key)
                    && matches!(method, "getString" | "getBoolean" | "getStringSet")
                {
                    return Ok(None);
                }
                let Some((op, value)) = self.store.get(name).and_then(|m| m.get(&**key)) else {
                    return Ok(Some(default.clone()));
                };
                ensure!(
                    op.strip_prefix("put") == method.strip_prefix("get"),
                    "preference type mismatch"
                );
                match method {
                    "getString" => {
                        let text = value.as_str().context("string preference")?;
                        self.bytes = self
                            .bytes
                            .checked_sub(text.len())
                            .context("preference budget")?;
                        S(text.into())
                    }
                    "getStringSet" => {
                        let mut values = vec![];
                        for item in value.as_array().context("set preference")? {
                            let text = item.as_str().context("string preference")?;
                            self.bytes = self
                                .bytes
                                .checked_sub(text.len() + 1)
                                .context("preference budget")?;
                            values.push(S(text.into()));
                        }
                        let set = self.alloc("Ljava/util/Set;")?;
                        self.edit(&set)?.items = values;
                        set
                    }
                    _ => N(value.as_i64().context("numeric preference")?),
                }
            }
            _ => bail!("unsupported preferences method {method}"),
        };
        Ok(Some(out))
    }
}
