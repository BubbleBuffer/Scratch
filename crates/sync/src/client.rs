//! The sync client: `sync_once` runs the protocol against a hub; `start`
//! runs it in the background after local changes (debounced), on hub
//! notifications (long-poll) and periodically.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use vault_core::{version_includes, PageId, PageUpdate, Vault, VaultError};

use crate::encoding;
use crate::retry::Retry;
use crate::session::DeviceSession;
use crate::tls::{self, Trust};
use crate::wire::{
    ChangesResponse, PageBytes, PushRequest, PushRequestV2, PushResponse, SyncRequest,
    SyncRequestV2, SyncResponse, SyncResponseV2,
};
use crate::{
    now_ms, pct_decode, pct_encode, Result, SyncError, CAPABILITY_HEADER, DEVICE_HEADER,
    NAME_HEADER, PURGE_CAPABILITY, PURGE_CAPABILITY_HEADER, PURGE_DEVICE_CAPABILITY,
    PURGE_DEVICE_CAPABILITY_HEADER, ZSTD_CAPABILITY,
};

/// Bytes of updates per response and per push.
const BUDGET: u64 = 8 << 20;
/// Largest response body read (attachments come whole).
const MAX_BODY: u64 = 512 << 20;
/// Request rounds of one `sync_once` before giving up.
const MAX_ROUNDS: u32 = 10_000;

/// What one `sync_once` did.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncReport {
    /// Every page's version was compared (first sync, or the hub restarted).
    pub full: bool,
    /// `POST /sync` requests made.
    pub rounds: u32,
    /// Pages new here, from the hub.
    pub created: u32,
    /// Pages here that received changes from the hub.
    pub changed: u32,
    /// Conflicts recorded here.
    pub conflicts: u32,
    /// Pages whose changes were sent to the hub.
    pub pushed: u32,
    /// Pages deleted here because they were purged elsewhere.
    pub purged: u32,
    /// Attachments uploaded to the hub.
    pub blobs_sent: u32,
    /// Bytes of response bodies received, as sent on the wire (compressed
    /// when the hub compressed them).
    pub bytes_down: u64,
    /// Bytes of request bodies sent, as on the wire (compressed when
    /// compressed).
    pub bytes_up: u64,
    /// Pages that could not be synced and are still pending. The others
    /// were synced; these are tried again later.
    #[serde(default)]
    pub failed: Vec<PageFailure>,
    /// Attachments that could not be sent or fetched and are still pending;
    /// tried again later, as pages are.
    #[serde(default)]
    pub failed_attachments: Vec<AttachmentFailure>,
}

/// A page a sync went on without, and why.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PageFailure {
    pub page: PageId,
    pub error: String,
}

/// An attachment a sync went on without, and why.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AttachmentFailure {
    pub attachment: String,
    pub error: String,
}

/// Timings of the background loop.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncOptions {
    /// Quiet time after a local change before syncing.
    pub debounce_ms: u64,
    /// Longest wait during continuous local changes.
    pub max_delay_ms: u64,
    /// Sync this often even without notifications.
    pub interval_ms: u64,
    /// How long each hub long-poll waits.
    pub long_poll_ms: u64,
    /// Download attachments missing here after each sync (else only on
    /// `fetch_attachment`).
    pub prefetch_attachments: bool,
}

impl Default for SyncOptions {
    fn default() -> Self {
        SyncOptions {
            debounce_ms: 500,
            max_delay_ms: 3000,
            interval_ms: 60_000,
            long_poll_ms: 25_000,
            prefetch_attachments: false,
        }
    }
}

/// The state of a background sync.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncStatus {
    pub syncing: bool,
    /// When the last sync succeeded (ms since the epoch).
    pub last_ok_ms: Option<i64>,
    /// The last sync's error, cleared by the next success.
    pub last_error: Option<String>,
    pub last_report: Option<SyncReport>,
    pub syncs: u64,
}

/// Where the last complete sync left off.
#[derive(Clone, Copy)]
struct Base {
    hub_epoch: u64,
    hub_seq: u32,
    hub_purged: u32,
    local_purged: usize,
}

#[derive(Default)]
struct State {
    purge_v2: bool,
    /// The hub advertised the purge device capability on this sync's health
    /// check. Only meaningful with `purge_v2`: purge records then carry
    /// their device ids on `/sync`.
    purge_device: bool,
    /// One warning for this client's fixed hub connection, including retries
    /// and full-sync resets. A new client connection warns again.
    warned_legacy_hub: bool,
    /// The hub confirmed the zstd capability in this `sync_once`. Reset at
    /// each `sync_once`, so an old hub is not remembered as one that lacks it.
    zstd: bool,
    base: Option<Base>,
    /// Attachments the hub is known to have.
    hub_blobs: HashSet<String>,
    /// Per page, a version the hub is known to include. A delta sync sends
    /// the pages whose local version this does not cover.
    known: HashMap<PageId, Vec<u8>>,
    /// Pages that did not sync and are tried again.
    pending: HashMap<PageId, Pending>,
}

#[derive(Default)]
struct Pending {
    retry: Retry,
    /// The local version after the failure: a change here retries at once.
    local: Vec<u8>,
    error: String,
    /// A sync ended on a failing hub: the delay holds in a full sync too,
    /// until a sync completes.
    held: bool,
}

/// Attachments that did not get through, by direction.
#[derive(Default)]
struct Blobs {
    unsent: HashMap<String, Pending>,
    unfetched: HashMap<String, Pending>,
}

fn blob_failed(pending: &mut HashMap<String, Pending>, id: String, error: &SyncError) {
    tracing::warn!("attachment {id} could not be synced: {error}");
    let entry = pending.entry(id).or_default();
    entry.retry.failed();
    entry.error = error.to_string();
}

/// Server errors in a row, without a success in between, after which it is
/// the hub that is failing, not what is sent to it.
const HUB_FAILING: u32 = 5;

/// Tells a hub that refuses single pages or attachments from one that fails.
#[derive(Default)]
struct Streak(u32);

impl Streak {
    /// The hub's answer about one page or attachment. The inner error: the
    /// hub refused this one, and the sync goes on without it. The outer
    /// one (no connection, 401, 403, 507, ...): the sync fails.
    fn judge<T>(&mut self, answer: Result<T>) -> Result<Result<T>> {
        match answer {
            Ok(v) => {
                self.0 = 0;
                Ok(Ok(v))
            }
            Err(e @ SyncError::Status(400 | 404 | 413, _)) => Ok(Err(e)),
            Err(e) if server_error(&e) => {
                self.0 += 1;
                if self.tripped() {
                    Err(e)
                } else {
                    Ok(Err(e))
                }
            }
            Err(e) => Err(e),
        }
    }

    /// The sync ends because the hub keeps failing.
    fn tripped(&self) -> bool {
        self.0 >= HUB_FAILING
    }
}

/// The hub's own failure on one page or attachment.
fn server_error(e: &SyncError) -> bool {
    matches!(e, SyncError::Status(500, _))
}

/// What one `run` goes on without.
#[derive(Default)]
struct Skip {
    /// Per page, the hub version a full sync claims to have, so that the
    /// hub does not send it again (empty: the page is left out).
    claim: HashMap<PageId, Vec<u8>>,
    /// The pages that failed in this run, not those only waiting.
    failed: HashSet<PageId>,
}

impl Skip {
    fn fail(
        &mut self,
        pending: &mut HashMap<PageId, Pending>,
        page: &str,
        hub: Vec<u8>,
        error: &dyn std::fmt::Display,
    ) {
        let entry = pending.entry(page.to_string()).or_default();
        if self.failed.insert(page.to_string()) {
            tracing::warn!("page {page} could not be synced: {error}");
            entry.retry.failed();
        }
        entry.error = error.to_string();
        let claim = self.claim.entry(page.to_string()).or_default();
        if !hub.is_empty() {
            *claim = hub;
        }
    }
}

/// Syncs one vault with a hub. `Send + Sync`; share it behind an `Arc`.
pub struct SyncClient {
    vault: Arc<Vault>,
    http: Http,
    budget: u64,
    state: Mutex<State>,
    /// Apart from `state`: fetching attachments does not wait for a sync.
    blobs: Mutex<Blobs>,
}

/// The HTTP side, cloneable for the long-poll thread.
#[derive(Clone)]
struct Http {
    url: String,
    token: String,
    /// Session bearers for this vault and hub (device keys); None for a
    /// URL that is not http(s), which then sends the bare token.
    session: Option<Arc<DeviceSession>>,
    device: String,
    agent: ureq::Agent,
    /// Pinned hub certificates and the last untrusted chain, shared with
    /// the long-poll agent.
    trust: Arc<Trust>,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|p| p.into_inner())
}

/// No pooled connections: a request never lands on a connection left
/// over from a hub that has stopped (its server threads would hold it
/// without answering), and a sync makes only a few requests.
/// TLS verifies with `trust`'s pins (see `tls`).
pub(crate) fn agent(timeout: Duration, trust: &Arc<Trust>) -> ureq::Agent {
    let config = ureq::config::Config::builder()
        .http_status_as_error(false)
        .max_idle_connections(0)
        .max_idle_connections_per_host(0)
        .timeout_connect(Some(Duration::from_secs(10)))
        .timeout_global(Some(timeout))
        .build();
    tls::agent(config, trust)
}

/// The zstd capability for one request: whether it advertises it, and
/// whether its body is compressed (only after the hub confirmed it).
#[derive(Clone, Copy, Default)]
struct Zstd {
    advertise: bool,
    compress: bool,
}

/// One exchange: the answer's body (decoded), its name header, and the
/// bytes on the wire each way.
struct Reply {
    purge_v2: bool,
    purge_device: bool,
    body: Vec<u8>,
    name: Option<String>,
    /// The request body as sent (compressed or not).
    up: u64,
    /// The answer body as received (compressed or not).
    down: u64,
    /// The hub confirmed the zstd capability.
    confirmed: bool,
    /// The hub advertised device keys (`X-Device-Keys: 1`, on `/health`).
    device_keys: bool,
}

impl Http {
    /// `purge_device`: send `X-Purge-Device: 1`, for a protocol v2 `/sync`
    /// whose hub confirmed the capability on `/health`.
    fn call(
        &self,
        method: &str,
        path: &str,
        body: Option<&[u8]>,
        name: Option<&str>,
        zstd: Zstd,
        purge_device: bool,
    ) -> Result<Reply> {
        let url = format!("{}{}", self.url, path);
        // `/health` is public; everything else carries a session bearer
        // (or the bare token for a hub without device keys), and a 401 on
        // a session renews it once (a hub restart drops sessions).
        let public = path == "/health";
        let mut bearer = match (&self.session, public) {
            (_, true) => None,
            (Some(s), false) => Some(s.bearer()?),
            (None, false) => Some(self.token.clone()),
        };
        let compressed = match body {
            Some(b) if zstd.compress => measure!("client.request.zstd_compress", encoding::compress(b)?),
            _ => None,
        };
        let wire: &[u8] = compressed.as_deref().or(body).unwrap_or(&[]);
        let up = wire.len() as u64;
        count_bytes!("client.request.raw_bytes", body.map_or(0, |b| b.len()));
        count_bytes!("client.request.wire_bytes", up);
        let mut retried = false;
        let mut resp = loop {
        let generation = self.trust.generation();
        let auth = bearer.as_ref().map(|b| format!("Bearer {b}"));
        let resp = measure!("client.http.send", match method {
            "GET" => {
                let mut rb = self.agent.get(&url).header(DEVICE_HEADER, &self.device);
                if let Some(a) = &auth {
                    rb = rb.header("Authorization", a);
                }
                rb.call()
            }
            m => {
                let mut rb = if m == "PUT" {
                    self.agent.put(&url)
                } else {
                    self.agent.post(&url)
                };
                if let Some(a) = &auth {
                    rb = rb.header("Authorization", a);
                }
                rb = rb
                    .header(DEVICE_HEADER, &self.device)
                    .header("Content-Type", "application/octet-stream");
                if zstd.advertise {
                    rb = rb.header(CAPABILITY_HEADER, ZSTD_CAPABILITY);
                }
                if purge_device {
                    rb = rb.header(PURGE_DEVICE_CAPABILITY_HEADER, PURGE_DEVICE_CAPABILITY);
                }
                if compressed.is_some() {
                    rb = rb.header("Content-Encoding", "zstd");
                }
                if let Some(n) = name {
                    rb = rb.header(NAME_HEADER, pct_encode(n));
                }
                rb.send(wire)
            }
        });
        let resp = match resp {
            Ok(r) => r,
            // The handshake met an unpinned certificate with an unknown issuer.
            Err(e) => {
                return Err(match self.trust.untrusted_since(generation) {
                    Some(sha256) => SyncError::UntrustedCertificate { sha256 },
                    None => SyncError::Http(e.to_string()),
                })
            }
        };
        match (&self.session, &bearer) {
            (Some(s), Some(b)) if resp.status().as_u16() == 401 && !retried && *b != self.token => {
                s.invalidate(b);
                bearer = Some(s.bearer()?);
                retried = true;
            }
            _ => break resp,
        }
        };
        self.trust.clear();
        let status = resp.status().as_u16();
        let headers: Vec<(String, String)> = resp
            .headers()
            .iter()
            .filter_map(|(k, v)| Some((k.as_str().to_string(), v.to_str().ok()?.to_string())))
            .collect();
        let name = resp
            .headers()
            .get(NAME_HEADER)
            .and_then(|v| v.to_str().ok())
            .map(pct_decode);
        let raw = measure!(
            "client.http.body_read",
            resp.body_mut()
                .with_config()
                .limit(MAX_BODY)
                .read_to_vec()
                .map_err(|e| SyncError::Http(e.to_string()))?
        );
        if status != 200 {
            return Err(SyncError::Status(
                status,
                String::from_utf8_lossy(&raw).into_owned(),
            ));
        }
        // The answer's encoding is checked before any decoding.
        let answer = encoding::answer_negotiation(&headers, zstd.advertise)?;
        let down = raw.len() as u64;
        count_bytes!("client.response.wire_bytes", down);
        let body = if answer.zstd {
            measure!("client.response.zstd_decompress", encoding::decompress(&raw, MAX_BODY)?)
        } else {
            raw
        };
        Ok(Reply {
            purge_v2: headers.iter().any(|(k, v)| {
                k.eq_ignore_ascii_case(PURGE_CAPABILITY_HEADER) && v == PURGE_CAPABILITY
            }),
            purge_device: headers.iter().any(|(k, v)| {
                k.eq_ignore_ascii_case(PURGE_DEVICE_CAPABILITY_HEADER)
                    && v == PURGE_DEVICE_CAPABILITY
            }),
            device_keys: headers.iter().any(|(k, v)| {
                k.eq_ignore_ascii_case(crate::DEVICE_KEYS_CAPABILITY_HEADER)
                    && v.trim() == crate::DEVICE_KEYS_CAPABILITY
            }),
            body,
            name,
            up,
            down,
            confirmed: answer.confirmed,
        })
    }

    fn changes(&self, since: Option<(u64, u32)>, wait_ms: u64) -> Result<ChangesResponse> {
        let q = match since {
            Some((e, s)) => format!("/changes?since={e}:{s}&wait={wait_ms}"),
            None => "/changes".to_string(),
        };
        let r = self.call("GET", &q, None, None, Zstd::default(), false)?;
        ChangesResponse::decode(&r.body)
    }
}

/// Local page versions as a map, without the pages that cannot be read
/// (`run` records those).
fn local_versions(v: &Vault) -> Result<HashMap<PageId, Vec<u8>>> {
    Ok(v.sync_page_versions_each()?
        .0
        .into_iter()
        .map(|p| (p.page, p.version))
        .collect())
}

impl SyncClient {
    /// A client syncing `vault` with the hub at `url` (for example
    /// `http://100.101.102.103:8787`), using the token from pairing.
    pub fn new(vault: Arc<Vault>, url: &str, token: &str) -> SyncClient {
        SyncClient::with_trusted(vault, url, token, Vec::new())
    }

    /// Like [`SyncClient::new`], also accepting a hub whose certificate has
    /// an unknown issuer (self-signed or a private CA) when its end-entity
    /// SHA-256 is in `trusted` (hex in any case, with or without `:`).
    /// Publicly trusted certificates are accepted as with `new`.
    pub fn with_trusted(
        vault: Arc<Vault>,
        url: &str,
        token: &str,
        trusted: Vec<String>,
    ) -> SyncClient {
        SyncClient::with_trust(vault, url, token, Trust::new(&trusted))
    }

    /// Like [`SyncClient::new`], also accepting a hub whose certificate has
    /// an unknown issuer when one of `trusted` vouches for it: the issuer
    /// stored for the hub's origin (a re-minted leaf from the same CA is
    /// accepted too), or the end entity's SHA-256 (see `tls`).
    pub fn with_trusted_certificates(
        vault: Arc<Vault>,
        url: &str,
        token: &str,
        trusted: Vec<tls::TrustedCertificate>,
    ) -> SyncClient {
        let trust = Trust::for_hub(url, &trusted);
        SyncClient::with_trust(vault, url, token, trust)
    }

    fn with_trust(vault: Arc<Vault>, url: &str, token: &str, trust: Arc<Trust>) -> SyncClient {
        SyncClient {
            http: Http {
                url: url.trim_end_matches('/').to_string(),
                token: token.to_string(),
                session: DeviceSession::shared(
                    &vault.root(),
                    &vault.device_id(),
                    url,
                    token,
                    Some(trust.clone()),
                )
                .ok(),
                device: vault.device_id(),
                agent: agent(Duration::from_secs(120), &trust),
                trust,
            },
            vault,
            budget: BUDGET,
            state: Mutex::new(State::default()),
            blobs: Mutex::default(),
        }
    }

    /// Bytes of updates per response and per push (default 8 MB).
    pub fn set_budget(&mut self, bytes: u64) {
        self.budget = bytes.max(1);
    }

    pub fn vault(&self) -> &Arc<Vault> {
        &self.vault
    }

    /// The chain (leaf first) the hub presented in the last handshake that
    /// failed with [`SyncError::UntrustedCertificate`]; cleared by the next
    /// successful request.
    pub fn untrusted_certificate(&self) -> Option<Vec<tls::CertificateInfo>> {
        self.http
            .trust
            .chain()
            .map(|c| tls::CertificateInfo::chain(&c))
    }

    /// The same chain as DER (leaf first), for keeping its issuer when the
    /// user trusts it.
    pub fn untrusted_certificate_der(&self) -> Option<Vec<Vec<u8>>> {
        self.http.trust.chain()
    }

    /// Syncs with the hub until both have every change: sends local
    /// changes and purges, imports the hub's, and uploads attachments the
    /// hub lacks. The first sync compares every page; later ones only the
    /// pages changed on either side since. One sync runs at a time.
    pub fn sync_once(&self) -> Result<SyncReport> {
        span_guard!("client.sync_once");
        let mut st = lock(&self.state);
        // Renegotiated every sync: the first request is plain.
        st.zstd = false;
        let mut report = SyncReport::default();
        // Harmless discovery first: a v1 exchange could delete the offline
        // editor's copy before a capability advertised in its reply is read.
        let health = self
            .http
            .call("GET", "/health", None, None, Zstd::default(), false)?;
        report.bytes_up += health.up;
        report.bytes_down += health.down;
        // The session provider learns the hub's device keys from this probe.
        if let Some(s) = &self.http.session {
            s.note_health(health.device_keys);
        }
        if !health.purge_v2 && !st.warned_legacy_hub {
            tracing::warn!(
                "Purge recovery is off against this hub (protocol v1); edits to permanently deleted pages may be dropped"
            );
            st.warned_legacy_hub = true;
        }
        if st.purge_v2 != health.purge_v2 {
            st.base = None;
        }
        st.purge_v2 = health.purge_v2;
        // Device ids ride only on protocol v2, so the flag needs both.
        st.purge_device = health.purge_v2 && health.purge_device;
        let mut restarted = false;
        let mut activity_checked = false;
        loop {
            match self.run(&mut st, &mut report)? {
                true => {
                    // Desktop app open registers the device. Storage-only
                    // callers and phones do not become PC runners by syncing.
                    // Stamp activity only after a successful exchange, then
                    // send that ordinary page change in this same sync call.
                    if !activity_checked {
                        activity_checked = true;
                        let id = vault_core::node_record_id(&self.vault.device_id());
                        match self.vault.load_page(id) {
                            Ok(_) if self.vault.publish_device_activity()? => continue,
                            Ok(_) | Err(vault_core::VaultError::NotFound(_)) => {}
                            Err(e) => return Err(e.into()),
                        }
                    }
                    report.failed = st
                        .pending
                        .iter()
                        .map(|(page, p)| PageFailure {
                            page: page.clone(),
                            error: p.error.clone(),
                        })
                        .collect();
                    report.failed.sort_by(|a, b| a.page.cmp(&b.page));
                    report.failed_attachments = self.failed_attachments();
                    return Ok(report);
                }
                false if !restarted => {
                    // The hub restarted or our base is too old.
                    st.base = None;
                    restarted = true;
                }
                false => {
                    return Err(SyncError::Protocol(
                        "the hub asked for a full sync twice".into(),
                    ))
                }
            }
        }
    }

    /// Test hook: pending pages are tried again in the next sync.
    #[doc(hidden)]
    pub fn retry_failed_now(&self) {
        for pending in lock(&self.state).pending.values_mut() {
            pending.retry.now();
        }
        let mut blobs = lock(&self.blobs);
        let Blobs { unsent, unfetched } = &mut *blobs;
        for pending in unsent.values_mut().chain(unfetched.values_mut()) {
            pending.retry.now();
        }
    }

    fn failed_attachments(&self) -> Vec<AttachmentFailure> {
        let blobs = lock(&self.blobs);
        let mut failed: Vec<AttachmentFailure> = blobs
            .unsent
            .iter()
            .chain(&blobs.unfetched)
            .map(|(id, p)| AttachmentFailure {
                attachment: id.clone(),
                error: p.error.clone(),
            })
            .collect();
        failed.sort_by(|a, b| a.attachment.cmp(&b.attachment));
        failed
    }

    /// One sync from `st.base`; false if the hub answered `reset`.
    fn run(&self, st: &mut State, report: &mut SyncReport) -> Result<bool> {
        let v = &self.vault;
        let local_purged = v.purged_pages();
        let base = st.base;
        let (readable, damaged) = v.sync_page_versions_each()?;
        let readable: HashMap<_, _> = readable.into_iter().map(|p| (p.page, p.version)).collect();
        // Pages to compare in the first round (None: all): those with
        // local changes the hub is not known to have.
        let mut pages: Option<HashSet<PageId>> = None;
        if base.is_some() {
            let mut ids = HashSet::new();
            for (id, lv) in &readable {
                let covered = match st.known.get(id) {
                    Some(k) => k == lv || version_includes(k, lv)?,
                    None => false,
                };
                if !covered {
                    ids.insert(id.clone());
                }
            }
            pages = Some(ids);
        }
        let full = pages.is_none();
        if full {
            st.hub_blobs.clear();
            st.known.clear();
        }
        // Pending pages wait for their delay, unless this compares every
        // page or the page changed here.
        let mut skip = Skip::default();
        for (id, pending) in &st.pending {
            let local = readable.get(id).map(Vec::as_slice).unwrap_or(&[]);
            if (!full || pending.held) && !pending.retry.due() && local == pending.local {
                skip.claim.insert(id.clone(), Vec::new());
            } else if let Some(ids) = &mut pages {
                ids.insert(id.clone());
            }
        }
        for (page, error) in damaged {
            if !skip.claim.contains_key(&page) {
                skip.fail(&mut st.pending, &page, Vec::new(), &error);
            }
        }
        report.full |= full;
        let mut purged = match (&base, full) {
            (Some(b), false) => local_purged[b.local_purged.min(local_purged.len())..].to_vec(),
            _ => local_purged.clone(),
        };
        let mut blobs: Vec<String> = v
            .attachment_ids()?
            .into_iter()
            .filter(|b| !st.hub_blobs.contains(b))
            .collect();
        // In id order, as pages are pushed: a sync a failing hub ends has
        // then tried the same ones whatever the file system lists first.
        blobs.sort();
        {
            // Failed uploads wait for their delay, as pending pages do; one
            // whose file is gone is forgotten.
            let unsent = &mut lock(&self.blobs).unsent;
            unsent.retain(|id, _| blobs.contains(id));
            blobs.retain(|id| {
                unsent
                    .get(id)
                    .is_none_or(|p| p.retry.due() || (full && !p.held))
            });
        }
        let mut streak = Streak::default();
        let mut hub_purged = match (&base, full) {
            (Some(b), false) => b.hub_purged,
            _ => 0,
        };
        let mut first: Option<(u64, u32)> = None;
        loop {
            report.rounds += 1;
            if report.rounds > MAX_ROUNDS {
                return Err(SyncError::Protocol("sync does not converge".into()));
            }
            let local = measure!("client.local_versions", local_versions(v)?);
            let mut versions: PageBytes = match &pages {
                None => local.iter().map(|(k, x)| (k.clone(), x.clone())).collect(),
                Some(ids) => {
                    let gone: HashSet<String> = v.purged_pages().into_iter().collect();
                    ids.iter()
                        // V2 can advertise a purged page's conflict archive
                        // after its tombstone deleted our old active baseline.
                        // Keep that explicit comparison even with no local
                        // history: an empty version requests the full archive.
                        .filter(|id| st.purge_v2 || local.contains_key(*id) || !gone.contains(*id))
                        .map(|id| (id.clone(), local.get(id).cloned().unwrap_or_default()))
                        .collect()
                }
            };
            versions.retain(|(id, _)| !skip.claim.contains_key(id));
            if full {
                let claimed = skip.claim.iter().filter(|(_, hub)| !hub.is_empty());
                versions.extend(claimed.map(|(id, hub)| (id.clone(), hub.clone())));
            }
            let sent: Vec<PageId> = versions.iter().map(|(k, _)| k.clone()).collect();
            let req = SyncRequest {
                full,
                base: base.map(|b| (b.hub_epoch, b.hub_seq)),
                versions,
                purged: std::mem::take(&mut purged),
                hub_purged_known: hub_purged,
                blobs: std::mem::take(&mut blobs),
                budget: self.budget,
            };
            let before_restores = v.restore_records();
            let body = measure!("client.request.encode", if st.purge_v2 {
                let mut request = req.clone();
                request.purged.clear();
                let purged_now: HashSet<_> = v.purged_pages().into_iter().collect();
                SyncRequestV2 {
                    request,
                    purges: v.purge_records(),
                    restores: before_restores.iter()
                        .filter(|record| !purged_now.contains(&record.page))
                        .cloned().collect(),
                }
                .encode_with_device(st.purge_device)
            } else {
                req.encode()
            });
            let zstd = Zstd {
                advertise: true,
                compress: st.zstd,
            };
            let reply = self.http.call(
                "POST",
                "/sync",
                Some(&body),
                None,
                zstd,
                st.purge_v2 && st.purge_device,
            )?;
            report.bytes_up += reply.up;
            report.bytes_down += reply.down;
            st.zstd = reply.confirmed;
            let (mut resp, purge_records, restore_records) = measure!("client.response.decode", if st.purge_v2 {
                let reply = SyncResponseV2::decode_with_device(&reply.body, st.purge_device)?;
                (reply.response, reply.purges, reply.restores)
            } else {
                (SyncResponse::decode(&reply.body)?, Vec::new(), Vec::new())
            });
            if resp.reset {
                return Ok(false);
            }
            first.get_or_insert((resp.epoch, resp.seq));
            hub_purged = resp.purged_total;
            // The hub's version of each page it sent.
            let offered: HashMap<PageId, Vec<u8>> = resp.versions.iter().cloned().collect();
            let offered = |id: &str| offered.get(id).cloned().unwrap_or_default();
            let mut retained = HashSet::new();
            if st.purge_v2 {
                report.purged += v.import_purge_records(purge_records)?;
                retained.extend(
                    v.restore_records()
                        .into_iter()
                        .filter(|record| !before_restores.contains(record))
                        .map(|record| record.page),
                );
                let mut proofs: HashMap<_, _> = restore_records
                    .into_iter()
                    .map(|record| (record.page.clone(), record))
                    .collect();
                let mut ordinary = Vec::new();
                for (page, bytes) in std::mem::take(&mut resp.updates) {
                    if let Some(record) = proofs.remove(&page) {
                        match v.import_restored_updates(record, bytes) {
                            Ok(r) => {
                                report.created += r.created;
                                report.changed += r.changed;
                                report.conflicts += r.conflicts;
                            }
                            Err(e) => skip.fail(&mut st.pending, &page, offered(&page), &e),
                        }
                    } else if !retained.contains(&page) {
                        ordinary.push((page, bytes));
                    }
                }
                if !proofs.is_empty() {
                    return Err(SyncError::Protocol(
                        "restore proof has no full snapshot".into(),
                    ));
                }
                resp.updates = ordinary;
            } else {
                report.purged += v.import_purged(resp.purged)?;
            }
            if !resp.updates.is_empty() {
                let updates = resp
                    .updates
                    .into_iter()
                    .map(|(page, bytes)| PageUpdate { page, bytes })
                    .collect();
                let (r, failed) = measure!(
                    "client.import_batch",
                    v.import_updates_batch_each(updates, !st.purge_v2)?
                );
                for (page, e) in failed {
                    skip.fail(&mut st.pending, &page, offered(&page), &e);
                }
                report.created += r.created;
                report.changed += r.changed;
                report.conflicts += r.conflicts;
            }
            let mut failed = Vec::new();
            let mut sent_all = self.push(
                &resp.need,
                &mut streak,
                &mut failed,
                report,
                st.zstd,
                st.purge_v2,
            );
            // A push that ends the sync marks nothing, unless the hub is
            // failing: then what it answered 500 for is marked.
            if sent_all.is_err() {
                failed.retain(|(_, _, e)| streak.tripped() && server_error(e));
            }
            for (page, hub, e) in failed {
                skip.fail(&mut st.pending, &page, hub, &e);
            }
            let mut refused = HashMap::new();
            for id in &resp.need_blobs {
                if sent_all.is_err() {
                    break;
                }
                // Unreadable here, or refused by the hub.
                let sent = match self.read_blob(id) {
                    Ok((name, bytes)) => streak.judge(self.put_blob(id, &name, &bytes, report)),
                    Err(e) => Ok(Err(e)),
                };
                match sent {
                    Ok(Ok(())) => {}
                    Ok(Err(e)) => {
                        refused.insert(id.clone(), e);
                    }
                    Err(e) => {
                        refused.insert(id.clone(), e.clone());
                        sent_all = Err(e);
                    }
                }
            }
            if let Err(e) = sent_all {
                if streak.tripped() {
                    refused.retain(|_, e| server_error(e));
                    self.hold(st, &skip.failed, refused);
                }
                return Err(e);
            }
            let mut blob_state = lock(&self.blobs);
            for id in req.blobs {
                if !refused.contains_key(&id) {
                    blob_state.unsent.remove(&id);
                    st.hub_blobs.insert(id);
                }
            }
            for (id, e) in refused {
                blob_failed(&mut blob_state.unsent, id, &e);
            }
            drop(blob_state);
            // The hub now has at least what was sent (it either had it or
            // got it from the push) and what it sent.
            for (id, lv) in req.versions {
                if !lv.is_empty() {
                    st.known.insert(id, lv);
                }
            }
            for (id, hv) in resp.versions {
                st.known.insert(id, hv);
            }
            for id in skip.claim.keys() {
                st.known.remove(id);
            }
            // Next round: pages changed on the hub that this lacks, and,
            // if the budget cut the updates short, this round's pages.
            let mut next: HashSet<PageId> = HashSet::new();
            next.extend(retained);
            if st.purge_v2 {
                // Imports can create a recovery operation locally. Compare
                // it again rather than claiming the hub already has it.
                let local = local_versions(v)?;
                for record in v.restore_records() {
                    let covered = match (local.get(&record.page), st.known.get(&record.page)) {
                        (Some(lv), Some(hv)) => version_includes(hv, lv)?,
                        (Some(_), None) => false,
                        _ => true,
                    };
                    if !covered {
                        next.insert(record.page);
                    }
                }
            }
            if !resp.changed.is_empty() {
                let local = local_versions(v)?;
                for (id, hv) in &resp.changed {
                    let lv = local.get(id).map(Vec::as_slice).unwrap_or(&[]);
                    if !version_includes(lv, hv)? {
                        next.insert(id.clone());
                    }
                }
            }
            if resp.more {
                if full {
                    continue;
                }
                next.extend(sent);
            }
            next.retain(|id| !skip.claim.contains_key(id));
            if next.is_empty() {
                break;
            }
            pages = Some(next);
        }
        // What was tried and did not fail again is done.
        st.pending.retain(|id, _| skip.claim.contains_key(id));
        for pending in st.pending.values_mut() {
            pending.held = false;
        }
        for pending in lock(&self.blobs).unsent.values_mut() {
            pending.held = false;
        }
        let local = local_versions(v)?;
        for id in &skip.failed {
            if let Some(pending) = st.pending.get_mut(id) {
                pending.local = local.get(id).cloned().unwrap_or_default();
            }
        }
        let (hub_epoch, hub_seq) = first.expect("one round");
        st.base = Some(Base {
            hub_epoch,
            hub_seq,
            hub_purged,
            local_purged: local_purged.len(),
        });
        Ok(true)
    }

    /// A sync ends on a failing hub: what it refused waits for its delay,
    /// so that the next one gets past it.
    fn hold(&self, st: &mut State, failed: &HashSet<PageId>, refused: HashMap<String, SyncError>) {
        let local = local_versions(&self.vault).unwrap_or_default();
        for id in failed {
            if let Some(pending) = st.pending.get_mut(id) {
                pending.local = local.get(id).cloned().unwrap_or_default();
                pending.held = true;
            }
        }
        let unsent = &mut lock(&self.blobs).unsent;
        for (id, e) in refused {
            blob_failed(unsent, id, &e);
        }
        for pending in unsent.values_mut() {
            pending.held = true;
        }
    }

    /// Sends the changes the hub asked for, in budget-sized requests, in
    /// page id order. `compress`: the hub confirmed the zstd capability in
    /// this sync. The pages that did not get there go into `failed`, each
    /// with the hub's version, also when the push ends in an error.
    fn push(
        &self,
        need: &PageBytes,
        streak: &mut Streak,
        failed: &mut Vec<(PageId, Vec<u8>, SyncError)>,
        report: &mut SyncReport,
        compress: bool,
        purge_v2: bool,
    ) -> Result<()> {
        let mut batch: PageBytes = Vec::new();
        let mut size = 0u64;
        let purged: HashSet<_> = self.vault.purged_pages().into_iter().collect();
        let restored: HashSet<_> = if purge_v2 {
            self.vault
                .restore_records()
                .into_iter()
                .filter(|r| !purged.contains(&r.page))
                .map(|r| r.page)
                .collect()
        } else {
            HashSet::new()
        };
        let hub: HashMap<&str, &Vec<u8>> = need.iter().map(|(id, hv)| (id.as_str(), hv)).collect();
        // A batch the hub rejects is sent again page by page, to find the
        // pages it rejects. A hub that is away, refuses the sign-in or keeps
        // failing is the sync's error ([`Streak`]).
        let mut send = |batch: PageBytes, report: &mut SyncReport| -> Result<()> {
            let mut refuse = |id: PageId, e: SyncError| {
                let version = hub.get(id.as_str()).map(|v| (*v).clone()).unwrap_or_default();
                failed.push((id, version, e));
            };
            if batch.len() > 1 {
                match self.send_push(batch.clone(), report, compress, purge_v2) {
                    Ok(()) => {
                        streak.0 = 0;
                        return Ok(());
                    }
                    Err(SyncError::Status(400 | 404 | 413 | 500, _)) => {}
                    Err(e) => return Err(e),
                }
            }
            for page in batch {
                let id = page.0.clone();
                match streak.judge(self.send_push(vec![page], report, compress, purge_v2)) {
                    Ok(Ok(())) => {}
                    Ok(Err(e)) => refuse(id, e),
                    Err(e) => {
                        refuse(id, e.clone());
                        return Err(e);
                    }
                }
            }
            Ok(())
        };
        let mut unreadable = Vec::new();
        let mut need: Vec<_> = need.iter().collect();
        need.sort_by(|a, b| a.0.cmp(&b.0));
        for (id, hv) in need {
            let since = if restored.contains(id) {
                Vec::new()
            } else {
                hv.clone()
            };
            let bytes = match self.vault.export_updates(id.clone(), since) {
                Ok(b) => b,
                Err(VaultError::NotFound(_)) => continue,
                Err(e) => {
                    unreadable.push((id.clone(), hv.clone(), e.into()));
                    continue;
                }
            };
            size += bytes.len() as u64;
            batch.push((id.clone(), bytes));
            if size >= self.budget {
                send(std::mem::take(&mut batch), report)?;
                size = 0;
            }
        }
        if !batch.is_empty() {
            send(batch, report)?;
        }
        failed.extend(unreadable);
        Ok(())
    }

    fn send_push(
        &self,
        updates: PageBytes,
        report: &mut SyncReport,
        compress: bool,
        purge_v2: bool,
    ) -> Result<()> {
        let n = updates.len() as u32;
        let body = if purge_v2 {
            let purged: HashSet<_> = self.vault.purged_pages().into_iter().collect();
            let restores = self
                .vault
                .restore_records()
                .into_iter()
                .filter(|record| !purged.contains(&record.page)
                    && updates.iter().any(|(page, _)| page == &record.page))
                .collect();
            PushRequestV2 {
                request: PushRequest { updates },
                restores,
            }
            .encode()
        } else {
            PushRequest { updates }.encode()
        };
        let zstd = Zstd {
            advertise: true,
            compress,
        };
        // `/push` carries no purge records, so it has no device layout.
        let r = self.http.call("POST", "/push", Some(&body), None, zstd, false)?;
        report.bytes_up += r.up;
        report.bytes_down += r.down;
        PushResponse::decode(&r.body)?;
        report.pushed += n;
        Ok(())
    }

    /// An attachment's name and bytes, as `put_blob` sends them.
    fn read_blob(&self, id: &str) -> Result<(String, Vec<u8>)> {
        let path = self.vault.attachment_path(id.to_string())?;
        let name = self.vault.attachment_info(id.to_string())?.name;
        Ok((name, std::fs::read(path)?))
    }

    fn put_blob(&self, id: &str, name: &str, bytes: &[u8], report: &mut SyncReport) -> Result<()> {
        let r = self.http.call(
            "PUT",
            &format!("/blobs/{id}"),
            Some(bytes),
            Some(name),
            Zstd::default(),
            false,
        )?;
        report.bytes_up += r.up;
        report.blobs_sent += 1;
        Ok(())
    }

    /// Downloads an attachment from the hub (attachments are fetched
    /// lazily: a page can reference one that is not here yet).
    pub fn fetch_attachment(&self, id: &str) -> Result<()> {
        if self.vault.attachment_path(id.to_string()).is_ok() {
            return Ok(());
        }
        let reply = self.get_blob(id)?;
        self.store_blob(id, reply)
    }

    fn get_blob(&self, id: &str) -> Result<Reply> {
        self.http
            .call("GET", &format!("/blobs/{id}"), None, None, Zstd::default(), false)
    }

    fn store_blob(&self, id: &str, reply: Reply) -> Result<()> {
        self.vault
            .store_attachment(id.to_string(), reply.name.unwrap_or_default(), reply.body)?;
        Ok(())
    }

    /// Downloads every attachment that pages here use but that is missing.
    /// Returns how many were fetched. One that fails does not stop the
    /// others: it is named in the next report and tried again after a delay.
    pub fn fetch_missing_attachments(&self) -> Result<u32> {
        let missing = self.vault.missing_attachments()?;
        lock(&self.blobs).unfetched.retain(|id, _| missing.contains(id));
        let mut n = 0;
        let mut streak = Streak::default();
        let mut refused = Vec::new();
        for id in missing {
            if lock(&self.blobs).unfetched.get(&id).is_some_and(|p| !p.retry.due()) {
                continue;
            }
            let reply = match streak.judge(self.get_blob(&id)) {
                Ok(reply) => reply,
                Err(e) => {
                    // The hub is failing: what it answered 500 for waits,
                    // so the next fetch gets past it.
                    if streak.tripped() {
                        refused.push((id, e.clone()));
                        let unfetched = &mut lock(&self.blobs).unfetched;
                        for (id, e) in refused.into_iter().filter(|(_, e)| server_error(e)) {
                            blob_failed(unfetched, id, &e);
                        }
                    }
                    return Err(e);
                }
            };
            match reply.and_then(|r| self.store_blob(&id, r)) {
                Ok(()) => {
                    lock(&self.blobs).unfetched.remove(&id);
                    n += 1;
                }
                Err(e) => refused.push((id, e)),
            }
        }
        let mut blobs = lock(&self.blobs);
        for (id, e) in refused {
            blob_failed(&mut blobs.unfetched, id, &e);
        }
        Ok(n)
    }

    /// Syncs in the background until the returned handle is stopped or
    /// dropped: once at start, after local changes (debounced), when the
    /// hub reports changes, every `interval_ms`, and after failures with
    /// backoff.
    pub fn start(self: &Arc<Self>, opts: SyncOptions) -> BackgroundSync {
        let stop = Arc::new(AtomicBool::new(false));
        let status = Arc::new(Mutex::new(SyncStatus::default()));
        let (tx, rx) = mpsc::channel::<Trigger>();
        let mut threads = Vec::new();

        // Local changes.
        {
            let (vault, stop, tx) = (self.vault.clone(), stop.clone(), tx.clone());
            // Subscribe before either thread can sync or start() can return.
            // A delayed watcher must still observe edits after that sync.
            let mut seq = vault.poll_sync_changes(u32::MAX).seq;
            threads.push(
                std::thread::Builder::new()
                    .name("sync-local".into())
                    .spawn(move || {
                        while !stop.load(Ordering::SeqCst) {
                            let b = vault.wait_sync_changes(seq, 250);
                            if b.seq != seq {
                                seq = b.seq;
                                if tx.send(Trigger::Local(seq)).is_err() {
                                    break;
                                }
                            }
                        }
                    })
                    .expect("spawn"),
            );
        }
        // Hub notifications. Not joined on stop: it ends after its current
        // long-poll and holds no vault.
        {
            let (mut http, stop, tx) = (self.http.clone(), stop.clone(), tx.clone());
            let wait = opts.long_poll_ms;
            http.agent = agent(Duration::from_millis(wait + 15_000), &http.trust);
            let _ = std::thread::Builder::new()
                .name("sync-remote".into())
                .spawn(move || {
                    let mut known: Option<(u64, u32)> = None;
                    let mut backoff = Duration::from_secs(1);
                    while !stop.load(Ordering::SeqCst) {
                        match http.changes(known, wait) {
                            Ok(c) => {
                                backoff = Duration::from_secs(1);
                                let now = (c.epoch, c.seq);
                                // The first answer triggers too: the hub may
                                // have changed after the loop's first sync.
                                if known != Some(now) && tx.send(Trigger::Remote).is_err() {
                                    break;
                                }
                                known = Some(now);
                            }
                            Err(_) => {
                                let until = Instant::now() + backoff;
                                while Instant::now() < until && !stop.load(Ordering::SeqCst) {
                                    std::thread::sleep(Duration::from_millis(100));
                                }
                                backoff = (backoff * 2).min(Duration::from_secs(60));
                            }
                        }
                    }
                });
        }
        // The sync loop.
        {
            let (client, stop, status) = (self.clone(), stop.clone(), status.clone());
            threads.push(
                std::thread::Builder::new()
                    .name("sync-loop".into())
                    .spawn(move || client.run_loop(rx, &stop, &status, &opts))
                    .expect("spawn"),
            );
        }
        BackgroundSync {
            stop,
            tx,
            status,
            threads,
        }
    }

    fn run_loop(
        &self,
        rx: mpsc::Receiver<Trigger>,
        stop: &AtomicBool,
        status: &Mutex<SyncStatus>,
        opts: &SyncOptions,
    ) {
        let interval = Duration::from_millis(opts.interval_ms.max(1));
        let debounce = Duration::from_millis(opts.debounce_ms);
        let max_delay = Duration::from_millis(opts.max_delay_ms);
        let mut backoff = Duration::from_secs(1);
        // Local changes up to this seq are covered by the last sync.
        let mut covered: u32 = 0;
        // First and latest local change not synced yet.
        let mut pending: Option<(Instant, Instant)> = None;
        let mut force = true;
        let mut retry_at: Option<Instant> = None;
        let mut last_sync = Instant::now();
        loop {
            let now = Instant::now();
            let mut deadline = last_sync + interval;
            if let Some((first, latest)) = pending {
                deadline = deadline.min((latest + debounce).min(first + max_delay));
            }
            if let Some(r) = retry_at {
                deadline = deadline.min(r);
            }
            if force {
                deadline = now;
            }
            if deadline > now {
                match rx.recv_timeout(deadline - now) {
                    Ok(Trigger::Stop) | Err(RecvTimeoutError::Disconnected) => return,
                    Ok(Trigger::Local(seq)) => {
                        if seq > covered {
                            let t = Instant::now();
                            pending = Some(pending.map_or((t, t), |(f, _)| (f, t)));
                        }
                        continue;
                    }
                    // A hub change or a request: sync now.
                    Ok(Trigger::Remote) | Ok(Trigger::Now) => {}
                    Err(RecvTimeoutError::Timeout) => {}
                }
            }
            if stop.load(Ordering::SeqCst) {
                return;
            }
            let seq = self.vault.poll_sync_changes(u32::MAX).seq;
            lock(status).syncing = true;
            let result = self.sync_once().and_then(|mut r| {
                if opts.prefetch_attachments {
                    self.fetch_missing_attachments()?;
                    r.failed_attachments = self.failed_attachments();
                }
                Ok(r)
            });
            force = false;
            pending = None;
            last_sync = Instant::now();
            let mut s = lock(status);
            s.syncing = false;
            s.syncs += 1;
            match result {
                Ok(r) => {
                    covered = seq;
                    s.last_ok_ms = Some(now_ms());
                    // The sync succeeded, but not for everything.
                    let pages = r
                        .failed
                        .iter()
                        .map(|f| format!("page {} could not be synced: {}", f.page, f.error));
                    let attachments = r.failed_attachments.iter().map(|f| {
                        format!("attachment {} could not be synced: {}", f.attachment, f.error)
                    });
                    let failed: Vec<String> = pages.chain(attachments).collect();
                    s.last_error = (!failed.is_empty()).then(|| failed.join("; "));
                    s.last_report = Some(r);
                    backoff = Duration::from_secs(1);
                    retry_at = None;
                }
                Err(e) => {
                    s.last_error = Some(e.to_string());
                    retry_at = Some(Instant::now() + backoff);
                    backoff = (backoff * 2).min(Duration::from_secs(60));
                }
            }
        }
    }
}

enum Trigger {
    /// A local change (the vault's feed seq after it).
    Local(u32),
    Remote,
    Now,
    Stop,
}

/// A running background sync; stops when dropped.
pub struct BackgroundSync {
    stop: Arc<AtomicBool>,
    tx: Sender<Trigger>,
    status: Arc<Mutex<SyncStatus>>,
    threads: Vec<JoinHandle<()>>,
}

impl BackgroundSync {
    pub fn status(&self) -> SyncStatus {
        lock(&self.status).clone()
    }

    /// Syncs as soon as possible (for example when the app comes to the
    /// foreground).
    pub fn sync_now(&self) {
        let _ = self.tx.send(Trigger::Now);
    }

    /// Stops after the sync in progress, if any.
    pub fn stop(mut self) {
        self.shutdown();
    }

    fn shutdown(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        let _ = self.tx.send(Trigger::Stop);
        for t in self.threads.drain(..) {
            let _ = t.join();
        }
    }
}

impl Drop for BackgroundSync {
    fn drop(&mut self) {
        self.shutdown();
    }
}

/// How far up the parent chain [`SyncClient::fetch_pages`] follows missing
/// ancestors.
const FETCH_ANCESTOR_DEPTH: usize = 16;

/// The result of [`SyncClient::fetch_pages`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FetchOutcome {
    /// Every requested page is now in this vault and not in the trash.
    Fetched,
    /// The hub has no such page (never existed, purged), or it is in the
    /// trash there. Pages already purged here count as well.
    NotOnHub,
    /// The hub could not be reached.
    Offline,
    /// The hub refused the device token.
    Unauthorized,
    /// Anything else (including `untrusted certificate: ...`), as a message.
    Error(String),
}

impl FetchOutcome {
    fn of_error(e: SyncError) -> FetchOutcome {
        match e {
            SyncError::Http(_) => FetchOutcome::Offline,
            SyncError::Status(401 | 403, _) => FetchOutcome::Unauthorized,
            e => FetchOutcome::Error(e.to_string()),
        }
    }
}

impl SyncClient {
    /// Pulls the given pages from the hub right away, plus any of their
    /// ancestors this vault lacks (up to 16 levels, so breadcrumbs work).
    /// Sub-pages and attachments are left to the regular sync and to
    /// [`SyncClient::fetch_attachment`].
    ///
    /// This is one targeted `/sync` round against the hub's current feed
    /// position. It never reads or writes the client's sync state (delta
    /// base, known versions), so it does not wait for a running sync, and
    /// the next regular sync still brings in every other hub change. If a
    /// regular sync imports the same page in between, the second import
    /// merges into the first (a CRDT update applies at most once), so
    /// both orders give the same page.
    pub fn fetch_pages(&self, ids: &[PageId]) -> FetchOutcome {
        match self.fetch_pages_inner(ids) {
            Ok(o) => o,
            Err(e) => FetchOutcome::of_error(e),
        }
    }

    fn fetch_pages_inner(&self, ids: &[PageId]) -> Result<FetchOutcome> {
        let v = &self.vault;
        let local = |id: &str| v.load_page(id.to_string()).is_ok();
        let gone: HashSet<PageId> = v.purged_pages().into_iter().collect();
        if ids.iter().any(|id| gone.contains(id)) {
            return Ok(FetchOutcome::NotOnHub);
        }
        let mut pending: Vec<PageId> = ids.iter().filter(|id| !local(id)).cloned().collect();
        let mut seen: HashSet<PageId> = pending.iter().cloned().collect();
        if !pending.is_empty() {
            let health = self
                .http
                .call("GET", "/health", None, None, Zstd::default(), false)?;
            if let Some(s) = &self.http.session {
                s.note_health(health.device_keys);
            }
            let purge_device = health.purge_v2 && health.purge_device;
            let head = self.http.changes(None, 0)?;
            for _ in 0..FETCH_ANCESTOR_DEPTH {
                if pending.is_empty() {
                    break;
                }
                self.fetch_round(&pending, (head.epoch, head.seq), health.purge_v2, purge_device)?;
                let mut next = Vec::new();
                for id in &pending {
                    let Ok(page) = v.load_page(id.clone()) else {
                        continue;
                    };
                    if let Some(parent) = page.parent {
                        if !gone.contains(&parent) && !local(&parent) && seen.insert(parent.clone())
                        {
                            next.push(parent);
                        }
                    }
                }
                pending = next;
            }
        }
        for id in ids {
            match v.load_page(id.clone()) {
                Ok(p) if !p.in_trash => {}
                Ok(_) | Err(VaultError::NotFound(_)) => return Ok(FetchOutcome::NotOnHub),
                Err(e) => return Err(e.into()),
            }
        }
        Ok(FetchOutcome::Fetched)
    }

    /// One `/sync` asking for snapshots of `ids`, importing what comes back.
    fn fetch_round(
        &self,
        ids: &[PageId],
        base: (u64, u32),
        purge_v2: bool,
        purge_device: bool,
    ) -> Result<()> {
        let request = SyncRequest {
            full: false,
            base: Some(base),
            // An empty version asks for the whole page.
            versions: ids.iter().map(|id| (id.clone(), Vec::new())).collect(),
            purged: Vec::new(),
            // As if every hub purge were already applied: nothing to send.
            hub_purged_known: u32::MAX,
            blobs: Vec::new(),
            budget: self.budget,
        };
        let body = if purge_v2 {
            SyncRequestV2 {
                request,
                purges: Vec::new(),
                restores: Vec::new(),
            }
            .encode_with_device(purge_device)
        } else {
            request.encode()
        };
        let reply = self.http.call(
            "POST",
            "/sync",
            Some(&body),
            None,
            Zstd::default(),
            purge_v2 && purge_device,
        )?;
        let resp = if purge_v2 {
            SyncResponseV2::decode_with_device(&reply.body, purge_device)?.response
        } else {
            SyncResponse::decode(&reply.body)?
        };
        if resp.reset {
            return Err(SyncError::Protocol(
                "the hub restarted during the fetch".into(),
            ));
        }
        let updates: Vec<PageUpdate> = resp
            .updates
            .into_iter()
            .filter(|(page, _)| ids.contains(page))
            .map(|(page, bytes)| PageUpdate { page, bytes })
            .collect();
        if !updates.is_empty() {
            if purge_v2 {
                self.vault.import_updates_batch(updates)?;
            } else {
                self.vault.import_updates_batch_legacy(updates)?;
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod fetch_tests {
    use super::*;
    use crate::Hub;
    use vault_core::new_id;

    fn open(tag: &str) -> (std::path::PathBuf, Arc<Vault>) {
        let p = std::env::temp_dir().join(format!("vault_fetch_{tag}_{}", new_id()));
        std::fs::create_dir_all(&p).unwrap();
        let v = Arc::new(Vault::open(p.to_string_lossy().into_owned()).unwrap());
        (p, v)
    }

    /// A fetch never takes the sync state lock, so it finishes while a
    /// regular sync holds it, and a sync that imports the same page first
    /// leaves the page as one copy.
    #[test]
    fn fetch_does_not_wait_for_a_running_sync() {
        let (hp, hub_vault) = open("hub");
        let (ap, a_vault) = open("a");
        let hub = Hub::new(hub_vault.clone()).unwrap();
        let server = hub.serve("127.0.0.1:0").unwrap();
        let client = Arc::new(SyncClient::new(
            a_vault.clone(),
            &format!("http://{}", server.addr()),
            &hub.pair_legacy_token("phone").unwrap(),
        ));
        let page = hub_vault.create_page(None, "Wanted".into()).unwrap();
        let held = lock(&client.state);
        let (tx, rx) = mpsc::channel();
        let c = client.clone();
        let id = page.clone();
        std::thread::spawn(move || tx.send(c.fetch_pages(&[id])).unwrap());
        let out = rx
            .recv_timeout(Duration::from_secs(20))
            .expect("fetch waited for the sync state lock");
        assert_eq!(out, FetchOutcome::Fetched);
        drop(held);
        // The sync that was "running" now imports the same page again.
        client.sync_once().unwrap();
        let loaded = a_vault.load_page(page.clone()).unwrap();
        assert_eq!(loaded.title, "Wanted");
        assert_eq!(a_vault.page_versions().unwrap().len(), hub_vault.page_versions().unwrap().len());
        drop(server);
        let _ = std::fs::remove_dir_all(hp);
        let _ = std::fs::remove_dir_all(ap);
    }
}
