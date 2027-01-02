//! Two devices and a hub in one process, over real HTTP on localhost.

use std::collections::BTreeMap;
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::Ordering;
use std::sync::Arc;
use std::time::{Duration, Instant};

mod support;

use vault_core::*;
use vault_sync::{
    FetchOutcome, Hub, HubRequest, HubServer, SyncClient, SyncError, SyncOptions, DEVICE_HEADER,
};

struct TempDir(PathBuf);

impl TempDir {
    fn new(tag: &str) -> TempDir {
        let p = std::env::temp_dir().join(format!("vault_hub_{tag}_{}", new_id()));
        fs::create_dir_all(&p).unwrap();
        TempDir(p)
    }
    fn root(&self) -> String {
        self.0.to_string_lossy().into_owned()
    }
    fn open(&self) -> Arc<Vault> {
        Arc::new(Vault::open(self.root()).expect("open"))
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn nb(id: &str, text: &str) -> NewBlock {
    NewBlock {
        id: id.into(),
        kind: BlockKind::Paragraph,
        text: text.into(),
        marks: vec![],
        checked: false,
    }
}

fn ins(after: Option<&str>, block: NewBlock) -> BlockOp {
    BlockOp::Insert {
        parent: None,
        after: after.map(Into::into),
        block,
    }
}

fn set_text(id: &str, text: &str) -> BlockOp {
    BlockOp::SetText {
        id: id.into(),
        text: text.into(),
        marks: vec![],
    }
}

/// Every page (id -> page) of a vault.
fn snapshot(v: &Vault) -> BTreeMap<String, Page> {
    v.page_versions()
        .unwrap()
        .into_iter()
        .map(|p| (p.page.clone(), v.load_page(p.page).unwrap()))
        .collect()
}

fn texts(v: &Vault, p: &str) -> Vec<String> {
    v.load_page(p.to_string())
        .unwrap()
        .blocks
        .into_iter()
        .map(|b| b.text)
        .collect()
}

struct Setup {
    _dirs: Vec<TempDir>,
    hub_vault: Arc<Vault>,
    hub: Arc<Hub>,
    server: HubServer,
    a: Arc<SyncClient>,
    b: Arc<SyncClient>,
}

fn setup() -> Setup {
    let (th, ta, tb) = (TempDir::new("hub"), TempDir::new("a"), TempDir::new("b"));
    let hub_vault = th.open();
    let hub = Hub::new(hub_vault.clone()).unwrap();
    let server = hub.serve("127.0.0.1:0").unwrap();
    let url = format!("http://{}", server.addr());
    let a = Arc::new(SyncClient::new(
        ta.open(),
        &url,
        &hub.pair_legacy_token("phone").unwrap(),
    ));
    let b = Arc::new(SyncClient::new(
        tb.open(),
        &url,
        &hub.pair_legacy_token("laptop").unwrap(),
    ));
    Setup {
        _dirs: vec![th, ta, tb],
        hub_vault,
        hub,
        server,
        a,
        b,
    }
}

fn wait_for(what: &str, mut f: impl FnMut() -> bool, diagnose: impl Fn() -> String) {
    let start = Instant::now();
    while !f() {
        assert!(
            start.elapsed() < Duration::from_secs(20),
            "timed out: {what}; {}", diagnose()
        );
        std::thread::sleep(Duration::from_millis(50));
    }
}

#[test]
fn two_devices_sync_through_a_hub() {
    let s = setup();
    let (h, a, b) = (&s.hub_vault, s.a.vault(), s.b.vault());

    // Pages made on the hub reach both devices.
    let x = h.create_page(None, "X".into()).unwrap();
    h.apply(
        x.clone(),
        vec![ins(None, nb("1", "one")), ins(Some("1"), nb("2", "two"))],
    )
    .unwrap();
    let m = h.create_page(None, "M".into()).unwrap();
    let t = h.create_page(None, "T".into()).unwrap();
    let r = s.a.sync_once().unwrap();
    assert!(r.full);
    assert_eq!(r.created, 3);
    s.b.sync_once().unwrap();
    assert_eq!(snapshot(a), snapshot(h));
    assert_eq!(snapshot(b), snapshot(h));

    // Nothing to do: a delta sync of one round that moves no page.
    let r = s.a.sync_once().unwrap();
    assert!(!r.full);
    assert_eq!(r.rounds, 1);
    assert_eq!((r.created, r.changed, r.pushed), (0, 0, 0));

    // Offline edits on every side.
    a.apply(x.clone(), vec![set_text("1", "one (phone)")])
        .unwrap();
    let n = a
        .create_page(Some(x.clone()), "New on phone".into())
        .unwrap();
    b.apply(x.clone(), vec![set_text("2", "two (laptop)")])
        .unwrap();
    b.delete_page(t.clone()).unwrap();
    h.move_page(m.clone(), Some(x.clone()), None).unwrap();
    let r = s.a.sync_once().unwrap();
    assert!(!r.full);
    assert!(r.pushed >= 2, "{r:?}");
    s.b.sync_once().unwrap();
    s.a.sync_once().unwrap();
    for v in [a, b, h] {
        assert_eq!(texts(v, &x), vec!["one (phone)", "two (laptop)"]);
        assert_eq!(
            v.load_page(m.clone()).unwrap().parent.as_deref(),
            Some(x.as_str())
        );
        assert_eq!(
            v.load_page(n.clone()).unwrap().parent.as_deref(),
            Some(x.as_str())
        );
        assert!(v.load_page(t.clone()).unwrap().in_trash);
        assert!(v.list_conflicts(None).unwrap().is_empty());
    }
    assert_eq!(snapshot(a), snapshot(h));
    assert_eq!(snapshot(b), snapshot(h));

    // Attachments: uploaded with the page, fetched lazily elsewhere.
    let png = vec![0x89, b'P', b'N', b'G', 1, 2, 3];
    let img = a
        .add_attachment_bytes("Grüße.png".into(), png.clone())
        .unwrap();
    let p = a.create_page(None, "Photo".into()).unwrap();
    a.apply(
        p.clone(),
        vec![
            ins(
                None,
                NewBlock {
                    kind: BlockKind::Image,
                    ..nb("i", "")
                },
            ),
            BlockOp::SetTarget {
                id: "i".into(),
                target: Some(img.clone()),
            },
        ],
    )
    .unwrap();
    let r = s.a.sync_once().unwrap();
    assert_eq!(r.blobs_sent, 1);
    assert_eq!(h.attachment_info(img.clone()).unwrap().name, "Grüße.png");
    s.b.sync_once().unwrap();
    b.flush().unwrap();
    assert_eq!(b.missing_attachments().unwrap(), vec![img.clone()]);
    assert_eq!(s.b.fetch_missing_attachments().unwrap(), 1);
    assert_eq!(
        fs::read(b.attachment_path(img.clone()).unwrap()).unwrap(),
        png
    );
    assert_eq!(b.attachment_info(img.clone()).unwrap().mime, "image/png");
    // Known to the hub now: not offered again.
    assert_eq!(s.a.sync_once().unwrap().blobs_sent, 0);

    // A conflict: both devices change one block.
    a.apply(x.clone(), vec![set_text("1", "phone wins?")])
        .unwrap();
    b.apply(x.clone(), vec![set_text("1", "laptop wins?")])
        .unwrap();
    s.a.sync_once().unwrap();
    let r = s.b.sync_once().unwrap();
    assert_eq!(r.conflicts, 1);
    s.a.sync_once().unwrap();
    for v in [a, b, h] {
        let cs = v.list_conflicts(None).unwrap();
        assert_eq!(cs.len(), 1, "{cs:?}");
        assert_eq!(cs[0].block, "1");
        assert_eq!(cs[0].sides[0].device, b.device_id());
        assert_eq!(cs[0].sides[1].device, a.device_id());
    }
    let conflict_id = a.list_conflicts(Some(x.clone())).unwrap()[0].id.clone();
    a.resolve_conflict(x.clone(), conflict_id, ConflictResolution::UseSide(0))
        .unwrap();
    s.a.sync_once().unwrap();
    s.b.sync_once().unwrap();
    for v in [a, b, h] {
        assert!(v.list_conflicts(None).unwrap().is_empty());
        assert_eq!(texts(v, &x)[0], "laptop wins?");
    }

    // The laptop purges the page; the phone's offline rename, which the
    // laptop never saw, is not covered by the purge. The page comes back
    // whole and live on every device instead of being deleted.
    a.rename_page(t.clone(), "T (edited on phone)".into())
        .unwrap();
    b.purge_page(t.clone()).unwrap();
    s.b.sync_once().unwrap();
    let r = s.a.sync_once().unwrap();
    assert_eq!(r.purged, 0, "restored, not deleted: {r:?}");
    s.b.sync_once().unwrap();
    for v in [a, b, h] {
        let page = v.load_page(t.clone()).expect("the page is back");
        assert_eq!(page.title, "T (edited on phone)");
        assert!(!page.in_trash);
        assert!(v.purged_pages().is_empty());
    }
    assert_eq!(snapshot(a), snapshot(h));
    assert_eq!(snapshot(b), snapshot(h));
    drop(s.server);
}

#[test]
fn small_budgets_take_several_rounds() {
    let s = setup();
    let h = &s.hub_vault;
    for i in 0..20 {
        let p = h.create_page(None, format!("Page {i}")).unwrap();
        h.apply(p, vec![ins(None, nb("b", &"text ".repeat(50)))])
            .unwrap();
    }
    let mut small = SyncClient::new(
        s.a.vault().clone(),
        &format!("http://{}", s.server.addr()),
        &s.hub.pair_legacy_token("small").unwrap(),
    );
    small.set_budget(1000);
    let r = small.sync_once().unwrap();
    assert!(r.rounds > 3, "{r:?}");
    assert_eq!(r.created, 20);
    assert_eq!(snapshot(s.a.vault()), snapshot(h));
    // The phone pushes many pages in several requests.
    for i in 0..10 {
        s.a.vault().create_page(None, format!("Phone {i}")).unwrap();
    }
    small.sync_once().unwrap();
    assert_eq!(h.page_count().unwrap(), 30);
}

#[test]
fn tokens_bind_to_one_device() {
    let s = setup();
    let url = format!("http://{}", s.server.addr());
    let bad = SyncClient::new(s.a.vault().clone(), &url, "not-a-token");
    assert!(matches!(bad.sync_once(), Err(SyncError::Status(401, _))));
    // The phone's token, once used by the phone, fails for the laptop.
    let token = s.hub.pair_legacy_token("shared").unwrap();
    SyncClient::new(s.a.vault().clone(), &url, &token)
        .sync_once()
        .unwrap();
    let other = SyncClient::new(s.b.vault().clone(), &url, &token);
    assert!(matches!(other.sync_once(), Err(SyncError::Status(403, _))));
    // A copy of the hub's vault (same device id) is refused.
    let copy = TempDir::new("copy");
    fs::create_dir_all(copy.0.join(".vault")).unwrap();
    fs::write(copy.0.join(".vault/device"), s.hub_vault.device_id()).unwrap();
    let c = SyncClient::new(copy.open(), &url, &s.hub.pair_legacy_token("copy").unwrap());
    assert!(matches!(c.sync_once(), Err(SyncError::Status(409, _))));
    let devices = s.hub.devices();
    assert_eq!(devices.len(), 4);
    assert_eq!(s.hub.unpair("copy").unwrap(), 1);
}

#[test]
fn hub_restart_leads_to_a_full_sync() {
    let s = setup();
    let h = s.hub_vault.clone();
    let p = h.create_page(None, "Before".into()).unwrap();
    let r = s.a.sync_once().unwrap();
    assert!(r.full);
    let addr = s.server.addr();
    drop(s.server);
    // A new hub run on the same vault and address: a new epoch, so the
    // client's delta base is refused and it syncs in full.
    let hub2 = Hub::new(h.clone()).unwrap();
    // tiny_http closes the old listener on its own thread: retry briefly.
    let mut tries = 0;
    let _server = loop {
        match hub2.serve(&addr.to_string()) {
            Ok(s) => break s,
            Err(e) if tries < 40 => {
                tries += 1;
                let _ = e;
                std::thread::sleep(std::time::Duration::from_millis(50));
            }
            Err(e) => panic!("{e}"),
        }
    };
    h.rename_page(p.clone(), "After".into()).unwrap();
    let r = s.a.sync_once().unwrap();
    assert!(r.full, "{r:?}");
    assert_eq!(r.changed, 1);
    assert_eq!(s.a.vault().load_page(p.clone()).unwrap().title, "After");
    // Then deltas again.
    h.rename_page(p.clone(), "Again".into()).unwrap();
    let r = s.a.sync_once().unwrap();
    assert!(!r.full);
    assert_eq!(r.changed, 1);
}

#[test]
fn background_sync_follows_changes_on_both_sides() {
    let s = setup();
    let opts = SyncOptions {
        debounce_ms: 50,
        max_delay_ms: 200,
        interval_ms: 60_000,
        long_poll_ms: 2_000,
        prefetch_attachments: true,
    };
    let bg_a = s.a.start(opts.clone());
    let bg_b = s.b.start(opts);
    let (a, b) = (s.a.vault().clone(), s.b.vault().clone());
    let p = a.create_page(None, "Live".into()).unwrap();
    let diagnose = || {
        let blocks = |v: &Vault| v.load_page(p.clone()).map(|page| {
            page.blocks.into_iter().map(|block| (block.id, block.text)).collect::<Vec<_>>()
        });
        format!("a_status={:?}; b_status={:?}; a_blocks={:?}; hub_blocks={:?}; b_blocks={:?}",
            bg_a.status(), bg_b.status(), blocks(&a), blocks(&s.hub_vault), blocks(&b))
    };
    wait_for("page reaches b", || b.load_page(p.clone()).is_ok(), &diagnose);
    b.apply(p.clone(), vec![ins(None, nb("1", "from b"))])
        .unwrap();
    wait_for("edit reaches a", || {
        a.load_page(p.clone())
            .map(|pg| pg.blocks.len() == 1)
            .unwrap_or(false)
    }, &diagnose);
    let img = b
        .add_attachment_bytes("x.txt".into(), b"hello".to_vec())
        .unwrap();
    b.apply(
        p.clone(),
        vec![
            ins(
                Some("1"),
                NewBlock {
                    kind: BlockKind::File,
                    ..nb("f", "x.txt")
                },
            ),
            BlockOp::SetTarget {
                id: "f".into(),
                target: Some(img.clone()),
            },
        ],
    )
    .unwrap();
    wait_for("attachment prefetched on a", || {
        a.attachment_path(img.clone()).is_ok()
    }, &diagnose);
    let st = bg_a.status();
    assert!(st.last_error.is_none(), "{st:?}");
    assert!(st.syncs >= 2);
    bg_a.stop();
    bg_b.stop();
}

#[test]
fn index_only_churn_keeps_hub_change_cursor_and_transport_history_unchanged() {
    let s = setup();
    let token = s.hub.pair_legacy_token("index-observer").unwrap();
    let observer_device = new_id();
    let changes = |query: String| {
        let response = s.hub.handle(HubRequest {
            method: "GET".into(), path: "/changes".into(), query,
            headers: vec![("Authorization".into(), format!("Bearer {token}")),
                (DEVICE_HEADER.into(), observer_device.clone())],
            body: Box::new(std::io::Cursor::new(Vec::<u8>::new())),
            body_len: Some(0), cancel: None,
        });
        assert_eq!(response.status, 200);
        vault_sync::wire::ChangesResponse::decode(&response.body).unwrap()
    };
    let page = s.hub_vault.create_page(None, "Retained change".into()).unwrap();
    s.hub_vault.flush().unwrap();
    let before = changes("wait=0".into());
    let transport = s.hub_vault.poll_sync_changes(0);
    // The raw window holds 10k entries. Even enough index-only commits to
    // overflow it must not evict document transport history or signal sync.
    for _ in 0..10_005 {
        s.hub_vault.delete_search_row("test".into(), "already-absent".into()).unwrap();
    }
    assert!(s.hub_vault.poll_changes(0).reset);
    assert_eq!(s.hub_vault.poll_sync_changes(0), transport);
    let after = changes(format!("since={}:{}&wait=0", before.epoch, before.seq));
    assert_eq!((after.epoch, after.seq), (before.epoch, before.seq));
    let start = Instant::now();
    let waited = changes(format!("since={}:{}&wait=100", before.epoch, before.seq));
    assert!(start.elapsed() >= Duration::from_millis(90));
    assert_eq!((waited.epoch, waited.seq), (before.epoch, before.seq));
    let report = s.a.sync_once().unwrap();
    assert_eq!(report.created, 1);
    assert_eq!(s.a.vault().load_page(page).unwrap().title, "Retained change");
}

#[test]
fn background_sync_does_not_run_for_local_or_hub_index_only_commits() {
    let s = setup();
    let bg = s.a.start(SyncOptions { debounce_ms: 30, max_delay_ms: 100,
        interval_ms: 60_000, long_poll_ms: 250, prefetch_attachments: false });
    wait_for("startup sync and initial remote notification", || {
        let status = bg.status();
        status.syncs >= 2 && !status.syncing
    }, || format!("{:?}", bg.status()));
    let before = bg.status().syncs;
    for vault in [s.a.vault(), &s.hub_vault] {
        vault.upsert_search_row("test".into(), ExternalSearchRow {
            id: "index-only".into(), title: "External".into(), body: "preview".into(),
            page_type: "chat".into(), target: None, updated_ms: 1,
        }).unwrap();
    }
    // Several remote long-poll intervals and local debounce windows elapse.
    std::thread::sleep(Duration::from_millis(800));
    assert_eq!(bg.status().syncs, before, "{:?}", bg.status());
    assert!(!bg.status().syncing);
    bg.stop();
}

#[test]
fn fetch_pages_pulls_a_page_and_leaves_the_sync_base_alone() {
    let s = setup();
    let h = s.hub_vault.clone();
    h.create_page(None, "Old".into()).unwrap();
    s.a.sync_once().unwrap();
    // Two new hub pages; only one is fetched.
    let wanted = h.create_page(None, "Wanted".into()).unwrap();
    let other = h.create_page(None, "Other".into()).unwrap();
    let av = s.a.vault();
    assert!(av.load_page(wanted.clone()).is_err());
    assert_eq!(s.a.fetch_pages(&[wanted.clone()]), FetchOutcome::Fetched);
    assert_eq!(av.load_page(wanted.clone()).unwrap().title, "Wanted");
    assert!(av.load_page(other.clone()).is_err(), "only the asked page");
    // The regular sync still brings the rest, as a delta.
    let r = s.a.sync_once().unwrap();
    assert!(!r.full, "{r:?}");
    assert_eq!(av.load_page(other).unwrap().title, "Other");
    assert_eq!(av.load_page(wanted.clone()).unwrap().title, "Wanted");
    // Fetching a page already here is a no-op.
    assert_eq!(s.a.fetch_pages(&[wanted]), FetchOutcome::Fetched);
}

#[test]
fn fetch_pages_works_before_the_first_sync_and_brings_the_ancestors() {
    let s = setup();
    let h = s.hub_vault.clone();
    let root = h.create_page(None, "Root".into()).unwrap();
    let mid = h.create_page(Some(root.clone()), "Mid".into()).unwrap();
    let leaf = h.create_page(Some(mid.clone()), "Leaf".into()).unwrap();
    let child = h.create_page(Some(leaf.clone()), "Child".into()).unwrap();
    assert_eq!(s.a.fetch_pages(&[leaf.clone()]), FetchOutcome::Fetched);
    let av = s.a.vault();
    assert_eq!(av.load_page(leaf.clone()).unwrap().parent, Some(mid.clone()));
    assert_eq!(av.load_page(mid.clone()).unwrap().parent, Some(root.clone()));
    assert!(av.load_page(root).is_ok());
    assert!(av.load_page(child.clone()).is_err(), "sub-pages stay for the sync");
    // The first sync afterwards is still a full one and converges.
    let r = s.a.sync_once().unwrap();
    assert!(r.full);
    assert_eq!(snapshot(av).len(), snapshot(&h).len());
    assert!(av.load_page(child).is_ok());
}

#[test]
fn fetch_pages_reports_what_the_hub_lacks_or_refuses() {
    let s = setup();
    let h = s.hub_vault.clone();
    s.a.sync_once().unwrap();
    // Unknown id.
    let unknown = new_id();
    assert_eq!(s.a.fetch_pages(&[unknown.clone()]), FetchOutcome::NotOnHub);
    assert!(s.a.vault().load_page(unknown).is_err());
    // Trashed on the hub.
    let p = h.create_page(None, "Gone".into()).unwrap();
    h.delete_page(p.clone()).unwrap();
    assert_eq!(s.a.fetch_pages(&[p]), FetchOutcome::NotOnHub);
    // Wrong token.
    let td = TempDir::new("c");
    let url = format!("http://{}", s.server.addr());
    let c = SyncClient::new(td.open(), &url, "not-a-token");
    let q = h.create_page(None, "Q".into()).unwrap();
    assert_eq!(c.fetch_pages(&[q.clone()]), FetchOutcome::Unauthorized);
    // Hub down.
    let addr = s.server.addr();
    drop(s.server);
    let td = TempDir::new("d");
    let d = SyncClient::new(
        td.open(),
        &format!("http://{addr}"),
        &s.hub.pair_legacy_token("tablet").unwrap(),
    );
    assert_eq!(d.fetch_pages(&[q]), FetchOutcome::Offline);
}

type Saved = [(PathBuf, Option<Vec<u8>>); 2];

/// Makes one page of a closed vault unreadable; `repair` puts it back.
fn damage(dir: &TempDir, page: &str) -> Saved {
    let vault = dir.0.join(".vault");
    let doc = vault.join("docs").join(format!("{page}.loro"));
    let log = vault.join("logs").join(format!("{page}.log"));
    let saved = [&doc, &log].map(|p| (p.clone(), fs::read(p).ok()));
    fs::write(&doc, b"junk").unwrap();
    let _ = fs::remove_file(&log);
    saved
}

fn repair(saved: Saved) {
    for (path, bytes) in saved {
        match bytes {
            Some(bytes) => fs::write(path, bytes).unwrap(),
            None => fs::remove_file(path).unwrap(),
        }
    }
}

/// A page one side cannot read does not stop the sync: the others get
/// through, it is named in the report, and it syncs once it is readable.
#[test]
fn a_bad_page_is_skipped_and_retried() {
    let (th, ta) = (TempDir::new("badhub"), TempDir::new("bada"));
    let h = th.open();
    let (p, q) = (
        h.create_page(None, "P".into()).unwrap(),
        h.create_page(None, "Q".into()).unwrap(),
    );
    for page in [&p, &q] {
        h.apply(page.clone(), vec![ins(None, nb("1", "one"))]).unwrap();
    }
    let hub = Hub::new(h.clone()).unwrap();
    let server = hub.serve("127.0.0.1:0").unwrap();
    let token = hub.pair_legacy_token("phone").unwrap();
    let url = format!("http://{}", server.addr());
    let a = SyncClient::new(ta.open(), &url, &token);
    a.sync_once().unwrap();

    // Damaged here: both sides changed the page, and so did another one.
    a.vault()
        .apply(p.clone(), vec![ins(Some("1"), nb("a", "phone"))])
        .unwrap();
    a.vault().flush().unwrap();
    drop(a);
    for page in [&p, &q] {
        h.apply(page.clone(), vec![set_text("1", "two")]).unwrap();
    }
    let saved = damage(&ta, &p);
    let a = SyncClient::new(ta.open(), &url, &token);
    let r = a.sync_once().unwrap();
    assert_eq!(r.failed.len(), 1, "{r:?}");
    assert_eq!(r.failed[0].page, p);
    assert_eq!(texts(a.vault(), &q), ["two"]);
    // Waiting for its delay, and still named.
    assert_eq!(a.sync_once().unwrap().failed.len(), 1);
    repair(saved);
    a.retry_failed_now();
    let r = a.sync_once().unwrap();
    assert!(r.failed.is_empty(), "{r:?}");
    assert_eq!(texts(a.vault(), &p), ["two", "phone"]);
    assert_eq!(texts(&h, &p), ["two", "phone"]);

    // Damaged on the hub: it refuses the push of that page only, and sends
    // a new device everything else.
    h.flush().unwrap();
    drop(server);
    drop(hub);
    drop(h);
    let saved = damage(&th, &p);
    let h = th.open();
    let hub = Hub::new(h.clone()).unwrap();
    let server = hub.serve("127.0.0.1:0").unwrap();
    let url = format!("http://{}", server.addr());
    a.vault().flush().unwrap();
    drop(a);
    let a = SyncClient::new(ta.open(), &url, &token);
    for page in [&p, &q] {
        a.vault()
            .apply(page.clone(), vec![set_text("1", "three")])
            .unwrap();
    }
    let r = a.sync_once().unwrap();
    assert_eq!(r.failed.len(), 1, "{r:?}");
    assert_eq!(r.failed[0].page, p);
    assert_eq!(texts(&h, &q), ["three"]);
    let tc = TempDir::new("badc");
    let laptop = hub.pair_legacy_token("laptop").unwrap();
    let c = SyncClient::new(tc.open(), &url, &laptop);
    c.sync_once().unwrap();
    assert_eq!(texts(c.vault(), &q), ["three"]);
    assert!(c.vault().load_page(p.clone()).is_err());
    // Another full sync reads it again. Its delay never passed: one failure.
    let again = SyncClient::new(c.vault().clone(), &url, &laptop);
    again.sync_once().unwrap();
    assert_eq!(hub.skipped_attempts(&p), 1);

    repair(saved);
    hub.retry_skipped_now();
    a.retry_failed_now();
    assert!(a.sync_once().unwrap().failed.is_empty());
    c.sync_once().unwrap();
    assert_eq!(texts(c.vault(), &p), ["three", "phone"]);
    assert_eq!(texts(&h, &p), ["three", "phone"]);
}

/// A hub that fails as a whole ends the sync, and no page counts as bad.
#[test]
fn a_failing_hub_ends_the_sync_without_marking_pages() {
    let (th, ta) = (TempDir::new("failhub"), TempDir::new("faila"));
    let h = th.open();
    let hub = Hub::new(h.clone()).unwrap();
    let server = hub.serve("127.0.0.1:0").unwrap();
    let proxy = support::start_proxy(server.addr());
    let a = SyncClient::new(ta.open(), &proxy.url, &hub.pair_legacy_token("phone").unwrap());
    a.sync_once().unwrap();
    let pages: Vec<_> = (0..6)
        .map(|i| a.vault().create_page(None, format!("{i}")).unwrap())
        .collect();
    for status in [502, 507] {
        proxy.shim.fail_push.store(status, Ordering::SeqCst);
        let error = a.sync_once().unwrap_err();
        assert!(matches!(error, SyncError::Status(s, _) if s == status), "{error}");
    }
    proxy.shim.fail_push.store(0, Ordering::SeqCst);
    // Nothing waits for a delay: all go through at once.
    let r = a.sync_once().unwrap();
    assert!(r.failed.is_empty(), "{r:?}");
    assert!(pages.iter().all(|p| h.load_page(p.clone()).is_ok()));
}

/// Six pages the hub answers 500 for, ahead of a good one: the sync fails,
/// and the next one gets past them.
#[test]
fn pages_a_failing_hub_refused_wait_so_the_next_sync_gets_past_them() {
    let (th, ta) = (TempDir::new("pasthub"), TempDir::new("pasta"));
    let h = th.open();
    let hub = Hub::new(h.clone()).unwrap();
    let server = hub.serve("127.0.0.1:0").unwrap();
    let proxy = support::start_proxy(server.addr());
    let a = SyncClient::new(ta.open(), &proxy.url, &hub.pair_legacy_token("phone").unwrap());
    let mut bad: Vec<_> = (0..7)
        .map(|i| a.vault().create_page(None, format!("{i}")).unwrap())
        .collect();
    // Pages are pushed in id order, so this one comes last.
    bad.sort();
    let good = bad.pop().unwrap();
    refuse(&proxy, "/push", bad);

    let error = a.sync_once().unwrap_err();
    assert!(matches!(error, SyncError::Status(500, _)), "{error}");
    let r = a.sync_once().unwrap();
    assert_eq!(r.failed.len(), 6, "{r:?}");
    assert!(h.load_page(good).is_ok());
}

/// The same for attachments, up and down.
#[test]
fn attachments_a_failing_hub_refused_wait_too() {
    let (th, ta, tb) = (TempDir::new("pbhub"), TempDir::new("pba"), TempDir::new("pbb"));
    let h = th.open();
    let hub = Hub::new(h.clone()).unwrap();
    let server = hub.serve("127.0.0.1:0").unwrap();
    let (up, down) = (support::start_proxy(server.addr()), support::start_proxy(server.addr()));
    let token = hub.pair_legacy_token("phone").unwrap();
    let a = SyncClient::new(ta.open(), &up.url, &token);
    let page = a.vault().create_page(None, "Photos".into()).unwrap();
    let mut bad: Vec<_> = (0..7u8)
        .map(|i| {
            let (block, bytes) = (format!("{i}"), vec![0x89, b'P', b'N', b'G', i]);
            let id = a.vault().add_attachment_bytes(format!("{i}.png"), bytes).unwrap();
            let image = NewBlock {
                kind: BlockKind::Image,
                ..nb(&block, "")
            };
            let target = BlockOp::SetTarget {
                id: block.clone(),
                target: Some(id.clone()),
            };
            a.vault().apply(page.clone(), vec![ins(None, image), target]).unwrap();
            id
        })
        .collect();
    // Sent and fetched in id order, so this one comes last.
    bad.sort();
    let good = bad.pop().unwrap();
    refuse(&up, "/blobs/", bad.clone());
    refuse(&down, "/blobs/", bad.clone());

    let error = a.sync_once().unwrap_err();
    assert!(matches!(error, SyncError::Status(500, _)), "{error}");
    let r = a.sync_once().unwrap();
    assert_eq!((r.blobs_sent, r.failed_attachments.len()), (1, 6), "{r:?}");

    // The hub gets them all after all; the other device cannot fetch six.
    SyncClient::new(a.vault().clone(), &format!("http://{}", server.addr()), &token)
        .sync_once()
        .unwrap();
    let b = SyncClient::new(tb.open(), &down.url, &hub.pair_legacy_token("laptop").unwrap());
    b.sync_once().unwrap();
    let error = b.fetch_missing_attachments().unwrap_err();
    assert!(matches!(error, SyncError::Status(500, _)), "{error}");
    assert_eq!(b.fetch_missing_attachments().unwrap(), 1);
    assert!(b.vault().attachment_path(good).is_ok());
}

/// Makes the hub behind `proxy` answer 500 to requests under `path` that
/// name one of `ids`, in the path or the body.
fn refuse(proxy: &support::Proxy, path: &'static str, ids: Vec<String>) {
    let picks = move |at: &str, body: &[u8]| {
        at.starts_with(path)
            && ids.iter().any(|id| {
                at.ends_with(id.as_str()) || body.windows(id.len()).any(|w| w == id.as_bytes())
            })
    };
    assert!(proxy.shim.refuse.set(Box::new(picks)).is_ok());
}

/// An attachment that cannot be sent or fetched does not stop the sync: the
/// rest gets through, it is named in the report, and it follows later.
#[test]
fn a_bad_attachment_is_skipped_and_retried() {
    let (th, ta, tb) = (TempDir::new("blobhub"), TempDir::new("bloba"), TempDir::new("blobb"));
    let h = th.open();
    let hub = Hub::new(h.clone()).unwrap();
    let server = hub.serve("127.0.0.1:0").unwrap();
    let url = format!("http://{}", server.addr());
    let client = |dir: &TempDir, label| {
        SyncClient::new(dir.open(), &url, &hub.pair_legacy_token(label).unwrap())
    };
    let (a, b) = (client(&ta, "phone"), client(&tb, "laptop"));
    let page = a.vault().create_page(None, "Photos".into()).unwrap();
    let images = [("bad", 1u8), ("good", 2)].map(|(block, byte)| {
        let bytes = vec![0x89, b'P', b'N', b'G', byte];
        let id = a.vault().add_attachment_bytes(format!("{block}.png"), bytes).unwrap();
        let image = NewBlock {
            kind: BlockKind::Image,
            ..nb(block, "")
        };
        let target = BlockOp::SetTarget {
            id: block.into(),
            target: Some(id.clone()),
        };
        a.vault().apply(page.clone(), vec![ins(None, image), target]).unwrap();
        id
    });
    let [bad, good] = images;
    // The bytes no longer match the id, so the hub refuses them.
    let file = PathBuf::from(a.vault().attachment_path(bad.clone()).unwrap());
    let original = fs::read(&file).unwrap();
    fs::write(&file, b"junk").unwrap();

    let r = a.sync_once().unwrap();
    assert_eq!(r.blobs_sent, 1, "{r:?}");
    assert_eq!(r.failed_attachments.len(), 1, "{r:?}");
    assert_eq!(r.failed_attachments[0].attachment, bad);
    // The hub does not have it, so the other device cannot fetch it either.
    b.sync_once().unwrap();
    assert_eq!(b.fetch_missing_attachments().unwrap(), 1);
    assert!(b.vault().attachment_path(good).is_ok());
    assert_eq!(b.sync_once().unwrap().failed_attachments[0].attachment, bad);

    fs::write(&file, original).unwrap();
    // Waiting for its delay, and still named.
    let r = a.sync_once().unwrap();
    assert_eq!((r.blobs_sent, r.failed_attachments.len()), (0, 1), "{r:?}");
    a.retry_failed_now();
    let r = a.sync_once().unwrap();
    assert!(r.blobs_sent == 1 && r.failed_attachments.is_empty(), "{r:?}");
    b.retry_failed_now();
    assert_eq!(b.fetch_missing_attachments().unwrap(), 1);
    assert!(b.sync_once().unwrap().failed_attachments.is_empty());
}
