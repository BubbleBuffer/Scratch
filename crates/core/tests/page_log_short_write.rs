//! A log append that the disk cuts short. Alone in its test binary: the file
//! size limit that stands in for a full disk holds for the whole process.
#![cfg(target_os = "linux")]

use std::fs;
use std::path::{Path, PathBuf};

use vault_core::*;

#[repr(C)]
struct Limit {
    current: u64,
    max: u64,
}

extern "C" {
    fn getrlimit(resource: i32, limit: *mut Limit) -> i32;
    fn setrlimit(resource: i32, limit: *const Limit) -> i32;
    fn signal(signal: i32, handler: usize) -> usize;
}

const RLIMIT_FSIZE: i32 = 1;
const SIGXFSZ: i32 = 25;
const SIG_IGN: usize = 1;

struct TempDir(PathBuf);

impl TempDir {
    fn new() -> TempDir {
        let p = std::env::temp_dir().join(format!("vault_core_short_{}", new_id()));
        fs::create_dir_all(&p).unwrap();
        TempDir(p)
    }
    fn open(&self) -> Vault {
        Vault::open(self.0.to_string_lossy().into_owned()).expect("open")
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn insert(v: &Vault, page: &str, text: &str) -> vault_core::Result<()> {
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
}

fn len(path: &Path) -> u64 {
    fs::metadata(path).unwrap().len()
}

#[test]
fn a_failed_append_leaves_the_log_as_it_was() {
    let t = TempDir::new();
    let v = t.open();
    let page = v.create_page(None, "Full".into()).unwrap();
    v.flush().unwrap();
    insert(&v, &page, "before").unwrap();
    let log = t.0.join(format!(".vault/logs/{page}.log"));
    v.flush().unwrap();
    let whole = len(&log);

    let mut limit = Limit { current: 0, max: 0 };
    // SAFETY: plain libc calls on a local struct; ignoring SIGXFSZ makes a
    // write past the limit fail with an error instead of ending the process.
    unsafe {
        assert_eq!(getrlimit(RLIMIT_FSIZE, &mut limit), 0);
        signal(SIGXFSZ, SIG_IGN);
        let short = Limit {
            current: whole + 6,
            max: limit.max,
        };
        assert_eq!(setrlimit(RLIMIT_FSIZE, &short), 0);
    }
    let failed = insert(&v, &page, "during");
    // SAFETY: restores the limit read above.
    unsafe { assert_eq!(setrlimit(RLIMIT_FSIZE, &limit), 0) };
    assert!(failed.is_err());
    assert_eq!(len(&log), whole, "the partial record is cut off again");

    // The next record must carry what the failed one did not write, or a
    // crash before the flush would lose both.
    insert(&v, &page, "after").unwrap();
    let copy = TempDir::new();
    for path in [
        format!(".vault/docs/{page}.loro"),
        format!(".vault/logs/{page}.log"),
    ] {
        fs::create_dir_all(copy.0.join(&path).parent().unwrap()).unwrap();
        fs::copy(t.0.join(&path), copy.0.join(&path)).unwrap();
    }
    let blocks = copy.open().load_page(page).unwrap().blocks;
    let texts: Vec<_> = blocks.iter().map(|b| b.text.as_str()).collect();
    for text in ["before", "during", "after"] {
        assert!(texts.contains(&text), "{texts:?}");
    }
}
