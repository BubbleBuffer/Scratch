//! Damaged or failing storage: cut-off log records, a damaged index, pages
//! that cannot be flushed, and ids that are not hashes.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use vault_core::*;

struct TempDir(PathBuf);

impl TempDir {
    fn new() -> TempDir {
        let p = std::env::temp_dir().join(format!("vault_core_recovery_{}", new_id()));
        fs::create_dir_all(&p).unwrap();
        TempDir(p)
    }
    fn open(&self) -> Vault {
        Vault::open(self.0.to_string_lossy().into_owned()).expect("open")
    }
    fn file(&self, path: String) -> PathBuf {
        self.0.join(path)
    }
    /// The names in `.vault` or below it that contain `part`.
    fn names(&self, dir: &str, part: &str) -> Vec<PathBuf> {
        fs::read_dir(self.0.join(dir))
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.file_name().unwrap().to_string_lossy().contains(part))
            .collect()
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn add(v: &Vault, page: &str, text: &str) {
    let block = NewBlock {
        id: new_id(),
        kind: BlockKind::Paragraph,
        text: text.into(),
        marks: vec![],
        checked: false,
    };
    v.apply(
        page.into(),
        vec![BlockOp::Insert {
            parent: None,
            after: None,
            block,
        }],
    )
    .unwrap();
}

fn texts(v: &Vault, page: &str) -> String {
    let page = v.load_page(page.into()).unwrap();
    page.blocks
        .iter()
        .map(|b| b.text.as_str())
        .collect::<Vec<_>>()
        .join(" ")
}

/// A record that says it has 100 bytes and has three.
const CUT_OFF: [u8; 7] = [100, 0, 0, 0, 1, 2, 3];

/// What another device would read if this one lost power now: the snapshot and
/// the log, copied before the writer's next flush.
fn crash_copy(from: &TempDir, page: &str) -> TempDir {
    let to = TempDir::new();
    for path in [
        format!(".vault/docs/{page}.loro"),
        format!(".vault/logs/{page}.log"),
    ] {
        fs::create_dir_all(to.file(path.clone()).parent().unwrap()).unwrap();
        fs::copy(from.file(path.clone()), to.file(path)).unwrap();
    }
    to
}

#[test]
fn a_cut_off_log_record_is_set_aside_and_the_page_opens() {
    let t = TempDir::new();
    let v = t.open();
    let page = v.create_page(None, "Log".into()).unwrap();
    add(&v, &page, "first");
    v.flush().unwrap();
    let snapshot = t.file(format!(".vault/docs/{page}.loro"));
    let older = fs::read(&snapshot).unwrap();
    add(&v, &page, "second");
    let all = v.export_updates(page.clone(), Vec::new()).unwrap();
    drop(v);
    // As after a crash: the older snapshot, one whole record, one cut off.
    fs::write(&snapshot, older).unwrap();
    let log = t.file(format!(".vault/logs/{page}.log"));
    let mut bytes = (all.len() as u32).to_le_bytes().to_vec();
    bytes.extend(all);
    bytes.extend(CUT_OFF);
    fs::write(&log, bytes).unwrap();

    let v = t.open();
    v.flush().unwrap();
    let found = texts(&v, &page);
    assert!(
        found.contains("first") && found.contains("second"),
        "{found}"
    );
    let kept = t.names(".vault/logs", ".torn");
    assert_eq!(kept.len(), 1);
    assert_eq!(fs::read(&kept[0]).unwrap(), CUT_OFF);

    // Found by an append instead: the new record must not follow the cut one.
    fs::OpenOptions::new()
        .append(true)
        .open(&log)
        .unwrap()
        .write_all(&CUT_OFF)
        .unwrap();
    add(&v, &page, "third");
    let copy = crash_copy(&t, &page);
    let found = texts(&copy.open(), &page);
    assert!(found.contains("third"), "{found}");
    assert_eq!(t.names(".vault/logs", ".torn").len(), 2);
}

#[test]
fn a_damaged_index_is_moved_aside_and_rebuilt() {
    let t = TempDir::new();
    let v = t.open();
    let page = v.create_page(None, "Kept".into()).unwrap();
    add(&v, &page, "marmalade");
    drop(v);
    let index = t.file(".vault/index.sqlite".into());
    let damaged = b"not a database ".repeat(1000);
    fs::write(&index, &damaged).unwrap();
    for suffix in ["-wal", "-shm"] {
        let _ = fs::remove_file(t.file(format!(".vault/index.sqlite{suffix}")));
    }

    let v = t.open();
    assert!(v
        .search("marmalade".into(), 10)
        .unwrap()
        .iter()
        .any(|h| h.id == page));
    let aside = t.names(".vault", ".damaged");
    assert!(
        aside.iter().any(|p| fs::read(p).unwrap() == damaged),
        "{aside:?}"
    );
}

#[test]
fn an_index_that_fails_for_another_reason_stays() {
    let t = TempDir::new();
    fs::create_dir_all(t.0.join(".vault")).unwrap();
    let index = t.file(".vault/index.sqlite".into());
    // A sound database that the schema cannot be built in.
    rusqlite::Connection::open(&index)
        .unwrap()
        .execute_batch("CREATE VIEW meta AS SELECT 'k' AS key, 'v' AS value;")
        .unwrap();
    assert!(Vault::open(t.0.to_string_lossy().into_owned()).is_err());
    assert!(t.names(".vault", ".damaged").is_empty());
    assert!(Path::new(&index).is_file());
}

#[test]
fn a_page_that_fails_to_flush_stays_unindexed_until_it_succeeds() {
    let t = TempDir::new();
    let v = t.open();
    let page = v.create_page(None, "Stuck".into()).unwrap();
    v.flush().unwrap();
    let markdown = t.names("pages", &page).pop().expect("markdown file");
    // A folder in the file's place makes every flush of the page fail.
    fs::remove_file(&markdown).unwrap();
    fs::create_dir_all(markdown.join("in the way")).unwrap();
    let since = v.poll_changes(0).seq;
    add(&v, &page, "zeppelin");
    assert!(v.flush().is_err());
    let published = v
        .poll_changes(since)
        .changes
        .into_iter()
        .any(|c| matches!(c, Change::IndexCommitted { pages, .. } if pages.contains(&page)));
    assert!(!published, "a failed page is not reported as indexed");
    drop(v);
    fs::remove_dir_all(&markdown).unwrap();

    // The log is empty by now; only the mark says the page is behind.
    let v = t.open();
    v.flush().unwrap();
    assert!(v
        .search("zeppelin".into(), 10)
        .unwrap()
        .iter()
        .any(|h| h.id == page));
    assert!(fs::read_to_string(&markdown).unwrap().contains("zeppelin"));
}

#[test]
fn a_block_target_that_is_not_a_hash_does_not_panic() {
    let t = TempDir::new();
    let v = t.open();
    let page = v.create_page(None, "Picture".into()).unwrap();
    let block = NewBlock {
        id: new_id(),
        kind: BlockKind::Image,
        text: String::new(),
        marks: vec![],
        checked: false,
    };
    let id = block.id.clone();
    v.apply(
        page.clone(),
        vec![
            BlockOp::Insert {
                parent: None,
                after: None,
                block,
            },
            // Byte 2 is inside the umlaut.
            BlockOp::SetTarget {
                id,
                target: Some("aä-not-a-hash".into()),
            },
        ],
    )
    .unwrap();
    assert!(v.export_markdown(page).unwrap().contains("not-a-hash"));
    v.flush().unwrap();
}
