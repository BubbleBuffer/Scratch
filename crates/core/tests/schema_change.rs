//! Retyping and deleting properties keeps what it can and can be undone.

use vault_core::*;

struct TempVault(std::path::PathBuf);

impl TempVault {
    fn open() -> (Self, Vault) {
        let dir = Self(std::env::temp_dir().join(format!("vault_schema_{}", new_id())));
        let vault = Vault::open(dir.0.to_string_lossy().into_owned()).unwrap();
        (dir, vault)
    }
}

impl Drop for TempVault {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn def(key: &str, kind: PropKind) -> PropDef {
    PropDef {
        key: key.into(),
        name: key.into(),
        kind,
        options: vec![],
        config: String::new(),
    }
}

fn collection(v: &Vault, schema: Vec<PropDef>) -> String {
    let c = v.create_page(None, "Things".into()).unwrap();
    v.set_schema(c.clone(), schema).unwrap();
    c
}

fn row(v: &Vault, c: &str, values: &[(&str, PropValue)]) -> String {
    let r = v.create_page(Some(c.into()), "Row".into()).unwrap();
    for (key, value) in values {
        v.set_property(r.clone(), (*key).into(), value.clone())
            .unwrap();
    }
    r
}

fn value(v: &Vault, page: &str, key: &str) -> PropValue {
    v.load_page(page.into())
        .unwrap()
        .properties
        .into_iter()
        .find(|p| p.key == key)
        .map_or(PropValue::Empty, |p| p.value)
}

fn text(s: &str) -> PropValue {
    PropValue::Text(s.into())
}

#[test]
fn a_change_to_options_keeps_every_value() {
    let (_dir, v) = TempVault::open();
    let c = collection(
        &v,
        vec![def("s", PropKind::Text), def("m", PropKind::Text)],
    );
    let a = row(&v, &c, &[("s", text("Red")), ("m", text("x, y"))]);
    let b = row(&v, &c, &[("s", text(" red ")), ("m", text("Y"))]);
    let n = row(&v, &c, &[("s", PropValue::Text("Blue".into()))]);
    let (schema, lost, _) = v
        .change_schema(
            c.clone(),
            vec![def("s", PropKind::Select), def("m", PropKind::MultiSelect)],
        )
        .unwrap();
    assert_eq!(lost, 0);
    let names = |i: usize| -> Vec<&str> {
        schema[i].options.iter().map(|o| o.name.as_str()).collect()
    };
    assert_eq!(names(0), ["Red", "Blue"]);
    assert_eq!(names(1), ["x", "y"]);
    let id = |i: usize, o: usize| schema[i].options[o].id.clone();
    assert_eq!(value(&v, &a, "s"), PropValue::Select(id(0, 0)));
    assert_eq!(value(&v, &b, "s"), PropValue::Select(id(0, 0)));
    assert_eq!(value(&v, &n, "s"), PropValue::Select(id(0, 1)));
    assert_eq!(
        value(&v, &a, "m"),
        PropValue::MultiSelect(vec![id(1, 0), id(1, 1)])
    );
}

#[test]
fn undo_restores_values_but_not_over_later_ones() {
    let (_dir, v) = TempVault::open();
    let c = collection(&v, vec![def("t", PropKind::Text)]);
    let a = row(&v, &c, &[("t", text("soon"))]);
    let b = row(&v, &c, &[("t", text("7"))]);
    let (_, lost, undo) = v
        .change_schema(c.clone(), vec![def("t", PropKind::Number)])
        .unwrap();
    assert_eq!(lost, 1);
    assert_eq!(value(&v, &a, "t"), PropValue::Empty);
    v.set_property(b.clone(), "t".into(), PropValue::Number(8.0))
        .unwrap();
    v.undo_schema(undo).unwrap();
    assert_eq!(v.get_schema(c).unwrap()[0].kind, PropKind::Text);
    assert_eq!(value(&v, &a, "t"), text("soon"));
    assert_eq!(value(&v, &b, "t"), text("8"));
}

#[test]
fn a_deleted_property_leaves_every_view_until_undone() {
    let (_dir, v) = TempVault::open();
    let c = collection(&v, vec![def("t", PropKind::Text), def("u", PropKind::Text)]);
    let a = row(&v, &c, &[("t", text("keep"))]);
    let cond = |prop: &str| {
        Filter::Cond(Condition {
            prop: prop.into(),
            op: FilterOp::IsNotEmpty,
            value: PropValue::Empty,
        })
    };
    let view = ViewDef {
        id: String::new(),
        name: "List".into(),
        kind: ViewKind::List,
        filter: Some(Filter::Or(vec![cond("u"), Filter::And(vec![cond("t")])])),
        sorts: vec![Sort {
            prop: "t".into(),
            descending: false,
        }],
        group_by: Some("t".into()),
        date_prop: None,
        visible_props: vec!["t".into(), "u".into()],
        card_cover: None,
        config: String::new(),
    };
    // One view block on the database itself, one on another page showing it.
    let host = v.create_page(None, "Host".into()).unwrap();
    for (page, target) in [(&c, None), (&host, Some(c.clone()))] {
        let id = new_id();
        let mut ops = vec![BlockOp::Insert {
            parent: None,
            after: None,
            block: NewBlock {
                id: id.clone(),
                kind: BlockKind::View,
                text: view_block_text(&view),
                checked: false,
                marks: vec![],
            },
        }];
        if target.is_some() {
            ops.push(BlockOp::SetTarget { id, target });
        }
        v.apply(page.clone(), ops).unwrap();
    }
    let views = |page: &str| -> Vec<ViewDef> {
        let blocks = v.load_page(page.into()).unwrap().blocks;
        blocks
            .iter()
            .filter(|b| b.kind == BlockKind::View)
            .map(ViewBlock::def)
            .collect()
    };
    let before = [views(&c), views(&host)];
    let (_, _, undo) = v
        .change_schema(c.clone(), vec![def("u", PropKind::Text)])
        .unwrap();
    for page in [&c, &host] {
        let now = views(page).remove(0);
        assert_eq!(now.filter, Some(Filter::Or(vec![cond("u")])));
        assert!(now.sorts.is_empty() && now.group_by.is_none());
        assert_eq!(now.visible_props, ["u"]);
    }
    v.undo_schema(undo).unwrap();
    assert_eq!([views(&c), views(&host)], before);
    assert_eq!(value(&v, &a, "t"), text("keep"));
}
