//! Sharing and the web viewer end to end: the mock OIDC issuer of
//! `login.rs`, then the hub's `/open`, `/auth/web`, `/s` and `/shares`.
//!
//! notes-hub end to end in one process: a mock OIDC issuer (discovery,
//! JWKS, authorize, token; RS256 ID tokens signed with a test key), the
//! hub on axum, and `SyncClient`s using the tokens a login gives them.

#![allow(dead_code, unused_imports)]

use std::collections::HashMap;
use std::fs;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use axum::extract::{Form, Query, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use axum::{Json, Router};
use base64::Engine;
use notes_hub::{Config, OidcConfig, Server};
use openidconnect::core::{
    CoreGenderClaim, CoreJweContentEncryptionAlgorithm, CoreJwsSigningAlgorithm,
    CoreRsaPrivateSigningKey,
};
use openidconnect::{
    AdditionalClaims, Audience, EndUserEmail, IdToken, IdTokenClaims, IssuerUrl, JsonWebKeyId,
    Nonce, PrivateSigningKey, StandardClaims, SubjectIdentifier,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use url::Url;
use vault_core::{
    new_id, sha256_hex, BlockKind, BlockOp, Mark, MarkKind, NewBlock, PropDef, PropKind, PropValue,
    SelectOption, Vault,
};
use vault_sync::{SyncClient, SyncError};

const CLIENT_ID: &str = "notes";
const CLIENT_SECRET: &str = "test-secret";

// ---- temp dirs ----

struct TempDir(PathBuf);

impl TempDir {
    fn new(tag: &str) -> TempDir {
        let p = std::env::temp_dir().join(format!("notes_hub_{tag}_{}", new_id()));
        fs::create_dir_all(&p).unwrap();
        TempDir(p)
    }
    fn open(&self) -> Arc<Vault> {
        Arc::new(Vault::open(self.0.to_string_lossy().into_owned()).expect("open"))
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

// ---- the mock issuer ----

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct Groups {
    #[serde(skip_serializing_if = "Option::is_none")]
    groups: Option<Vec<String>>,
}
impl AdditionalClaims for Groups {}

/// Who signs in next, and how the next ID token is spoiled.
#[derive(Clone)]
struct Knobs {
    sub: String,
    email: String,
    groups: Vec<String>,
    wrong_nonce: bool,
    wrong_aud: bool,
    expired: bool,
}

impl Knobs {
    fn user(sub: &str, email: &str, groups: &[&str]) -> Knobs {
        Knobs {
            sub: sub.into(),
            email: email.into(),
            groups: groups.iter().map(|g| g.to_string()).collect(),
            wrong_nonce: false,
            wrong_aud: false,
            expired: false,
        }
    }
}

struct Grant {
    nonce: String,
    challenge: String,
    redirect_uri: String,
    knobs: Knobs,
}

struct Issuer {
    url: String,
    key: CoreRsaPrivateSigningKey,
    knobs: Mutex<Knobs>,
    grants: Mutex<HashMap<String, Grant>>,
    /// Public mode: the token endpoint takes no client secret, only
    /// `client_id` in the body, and refuses any Authorization header.
    public: bool,
    token_requests: Mutex<Vec<TokenRequest>>,
}

/// What the hub sent to the token endpoint.
#[derive(Clone)]
struct TokenRequest {
    authorization: Option<String>,
    form: HashMap<String, String>,
}

fn test_key_pem() -> &'static str {
    static PEM: OnceLock<String> = OnceLock::new();
    PEM.get_or_init(|| {
        use rsa::pkcs1::{EncodeRsaPrivateKey, LineEnding};
        let key = rsa::RsaPrivateKey::new(&mut rand::thread_rng(), 2048).unwrap();
        key.to_pkcs1_pem(LineEnding::LF).unwrap().to_string()
    })
}

async fn discovery(State(i): State<Arc<Issuer>>) -> Json<Value> {
    Json(json!({
        "issuer": i.url,
        "authorization_endpoint": format!("{}/authorize", i.url),
        "token_endpoint": format!("{}/token", i.url),
        "jwks_uri": format!("{}/jwks", i.url),
        "response_types_supported": ["code"],
        "subject_types_supported": ["public"],
        "id_token_signing_alg_values_supported": ["RS256"],
        "token_endpoint_auth_methods_supported": [if i.public { "none" } else { "client_secret_basic" }],
        "code_challenge_methods_supported": ["S256"],
    }))
}

async fn jwks(State(i): State<Arc<Issuer>>) -> Json<Value> {
    Json(json!({ "keys": [i.key.as_verification_key()] }))
}

async fn authorize(
    State(i): State<Arc<Issuer>>,
    Query(q): Query<HashMap<String, String>>,
) -> Response {
    assert_eq!(q["client_id"], CLIENT_ID);
    assert_eq!(q["response_type"], "code");
    assert_eq!(q["code_challenge_method"], "S256");
    assert!(q["scope"].split(' ').any(|s| s == "openid"));
    let code = new_id();
    i.grants.lock().unwrap().insert(
        code.clone(),
        Grant {
            nonce: q["nonce"].clone(),
            challenge: q["code_challenge"].clone(),
            redirect_uri: q["redirect_uri"].clone(),
            knobs: i.knobs.lock().unwrap().clone(),
        },
    );
    let mut to = Url::parse(&q["redirect_uri"]).unwrap();
    to.query_pairs_mut()
        .append_pair("code", &code)
        .append_pair("state", &q["state"]);
    (StatusCode::FOUND, [(header::LOCATION, to.to_string())]).into_response()
}

async fn token(
    State(i): State<Arc<Issuer>>,
    headers: HeaderMap,
    Form(f): Form<HashMap<String, String>>,
) -> Response {
    let authorization = headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .map(str::to_string);
    i.token_requests.lock().unwrap().push(TokenRequest {
        authorization: authorization.clone(),
        form: f.clone(),
    });
    let accepted = if i.public {
        authorization.is_none()
            && f.get("client_id").map(String::as_str) == Some(CLIENT_ID)
            && !f.contains_key("client_secret")
    } else {
        let basic = base64::engine::general_purpose::STANDARD
            .encode(format!("{CLIENT_ID}:{CLIENT_SECRET}"));
        let expected = format!("Basic {basic}");
        authorization.as_deref() == Some(expected.as_str())
    };
    if !accepted {
        return (
            StatusCode::UNAUTHORIZED,
            Json(json!({"error": "invalid_client"})),
        )
            .into_response();
    }
    let bad = || {
        (
            StatusCode::BAD_REQUEST,
            Json(json!({"error": "invalid_grant"})),
        )
            .into_response()
    };
    let Some(g) = i.grants.lock().unwrap().remove(&f["code"]) else {
        return bad();
    };
    let verifier_hash = base64::engine::general_purpose::URL_SAFE_NO_PAD
        .encode(Sha256::digest(f["code_verifier"].as_bytes()));
    if f["grant_type"] != "authorization_code"
        || verifier_hash != g.challenge
        || f["redirect_uri"] != g.redirect_uri
    {
        return bad();
    }
    let k = &g.knobs;
    let now = chrono::Utc::now();
    let exp = if k.expired {
        now - chrono::Duration::minutes(5)
    } else {
        now + chrono::Duration::minutes(5)
    };
    let aud = if k.wrong_aud {
        "someone-else"
    } else {
        CLIENT_ID
    };
    let nonce = if k.wrong_nonce {
        "not-the-nonce".to_string()
    } else {
        g.nonce.clone()
    };
    let claims = IdTokenClaims::new(
        IssuerUrl::new(i.url.clone()).unwrap(),
        vec![Audience::new(aud.into())],
        exp,
        now - chrono::Duration::minutes(10),
        StandardClaims::new(SubjectIdentifier::new(k.sub.clone()))
            .set_email(Some(EndUserEmail::new(k.email.clone()))),
        Groups {
            groups: Some(k.groups.clone()),
        },
    )
    .set_nonce(Some(Nonce::new(nonce)));
    let id_token = IdToken::<
        Groups,
        CoreGenderClaim,
        CoreJweContentEncryptionAlgorithm,
        CoreJwsSigningAlgorithm,
    >::new(
        claims,
        &i.key,
        CoreJwsSigningAlgorithm::RsaSsaPkcs1V15Sha256,
        None,
        None,
    )
    .unwrap();
    Json(json!({
        "access_token": "at",
        "token_type": "Bearer",
        "expires_in": 300,
        "id_token": id_token.to_string(),
    }))
    .into_response()
}

async fn start_issuer(public: bool) -> Arc<Issuer> {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let issuer = Arc::new(Issuer {
        url: format!("http://{addr}"),
        key: CoreRsaPrivateSigningKey::from_pem(
            test_key_pem(),
            Some(JsonWebKeyId::new("test".into())),
        )
        .unwrap(),
        knobs: Mutex::new(Knobs::user("ann-sub", "ann@example.com", &[])),
        grants: Mutex::new(HashMap::new()),
        public,
        token_requests: Mutex::new(Vec::new()),
    });
    let app = Router::new()
        .route("/.well-known/openid-configuration", get(discovery))
        .route("/jwks", get(jwks))
        .route("/authorize", get(authorize))
        .route("/token", post(token))
        .with_state(issuer.clone());
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    issuer
}

// ---- the hub ----

const APP_REDIRECT: &str = "http://127.0.0.1:53111/done";

struct Env {
    _dirs: Vec<TempDir>,
    issuer: Arc<Issuer>,
    server: notes_hub::Server,
    hub_url: String,
    http: reqwest::Client,
}

async fn env() -> Env {
    env_with(PathBuf::new()).await
}

/// [`env`] with the page program in `page_program_dir` (empty: none).
async fn env_with(page_program_dir: PathBuf) -> Env {
    let issuer = start_issuer(false).await;
    let dir = TempDir::new("share");
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr: SocketAddr = listener.local_addr().unwrap();
    let hub_url = format!("http://{addr}");
    let config = Config {
        mcp_agent_enabled: false,
        listen: addr.to_string(),
        data_dir: dir.0.clone(),
        public_url: hub_url.clone(),
        trust_proxy: false,
        page_program_dir,
        oidc: OidcConfig {
            issuer: issuer.url.clone(),
            client_id: CLIENT_ID.into(),
            client_secret: CLIENT_SECRET.into(),
            allowed_users: vec!["ann@example.com".into()],
            allowed_groups: vec!["notes-users".into()],
            scopes: None,
        },
        agent: notes_hub::AgentSection {
            enabled: false,
            ..notes_hub::AgentSection::default()
        },
        ..Config::default()
    };
    let server = notes_hub::start_on(listener, config).await.unwrap();
    let http = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .unwrap();
    Env {
        _dirs: vec![dir],
        issuer,
        server,
        hub_url,
        http,
    }
}

fn param(u: &Url, k: &str) -> Option<String> {
    u.query_pairs()
        .find(|(n, _)| n == k)
        .map(|(_, v)| v.into_owned())
}

/// The value of our session cookie in a `Set-Cookie` header, if any.
fn set_cookie(r: &reqwest::Response) -> Option<String> {
    r.headers()
        .get_all(header::SET_COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .find(|v| v.starts_with("scratch_session="))
        .map(str::to_string)
}

impl Env {
    fn sign_in_as(&self, k: Knobs) {
        *self.issuer.knobs.lock().unwrap() = k;
    }

    fn vault(&self) -> &Arc<Vault> {
        self.server.hub().vault()
    }

    async fn location(&self, url: &str) -> Url {
        let r = self.http.get(url).send().await.unwrap();
        assert_eq!(r.status(), StatusCode::FOUND, "GET {url}");
        let loc = r.headers()[header::LOCATION].to_str().unwrap();
        Url::parse(loc).unwrap()
    }

    /// A browser login of the web viewer: the callback's response.
    async fn web_callback(&self, return_to: &str) -> reqwest::Response {
        let mut start = Url::parse(&format!("{}/auth/web", self.hub_url)).unwrap();
        start.query_pairs_mut().append_pair("return", return_to);
        let authorize = self.location(start.as_str()).await;
        assert!(authorize.as_str().starts_with(&self.issuer.url));
        // The same redirect URI as the app's login: no provider change.
        assert_eq!(
            param(&authorize, "redirect_uri").as_deref(),
            Some(format!("{}/auth/callback", self.hub_url).as_str())
        );
        let callback = self.location(authorize.as_str()).await;
        self.http.get(callback.as_str()).send().await.unwrap()
    }

    /// A signed-in web session: the `Cookie` header value.
    async fn web_session(&self, return_to: &str) -> String {
        let r = self.web_callback(return_to).await;
        assert_eq!(r.status(), StatusCode::FOUND);
        assert_eq!(r.headers()[header::LOCATION].to_str().unwrap(), return_to);
        let c = set_cookie(&r).expect("a session cookie");
        c.split(';').next().unwrap().to_string()
    }

    /// An app login: a device token.
    async fn device_token(&self, device: &str) -> String {
        let mut start = Url::parse(&format!("{}/auth/start", self.hub_url)).unwrap();
        start
            .query_pairs_mut()
            .append_pair("device", device)
            .append_pair("name", "Laptop")
            .append_pair("redirect", APP_REDIRECT);
        let authorize = self.location(start.as_str()).await;
        let callback = self.location(authorize.as_str()).await;
        let back = self.location(callback.as_str()).await;
        let code = param(&back, "code").expect("a code");
        let r = self
            .http
            .post(format!("{}/auth/redeem", self.hub_url))
            .json(&json!({ "code": code, "device": device }))
            .send()
            .await
            .unwrap();
        let v: Value = r.json().await.unwrap();
        v["token"].as_str().unwrap().to_string()
    }

    async fn get(&self, path: &str, cookie: Option<&str>) -> (StatusCode, HeaderMap, String) {
        let mut req = self.http.get(format!("{}{path}", self.hub_url));
        if let Some(c) = cookie {
            req = req.header(header::COOKIE, c);
        }
        let r = req.send().await.unwrap();
        let (status, headers) = (r.status(), r.headers().clone());
        (status, headers, r.text().await.unwrap())
    }

    async fn get_bytes(
        &self,
        path: &str,
        cookie: Option<&str>,
    ) -> (StatusCode, HeaderMap, Vec<u8>) {
        let mut req = self.http.get(format!("{}{path}", self.hub_url));
        if let Some(c) = cookie {
            req = req.header(header::COOKIE, c);
        }
        let r = req.send().await.unwrap();
        let (status, headers) = (r.status(), r.headers().clone());
        (status, headers, r.bytes().await.unwrap().to_vec())
    }

    /// `POST /shares` as a device, expecting a new link.
    async fn share(&self, token: &str, page: &str, visibility: &str, kind: &str) -> Value {
        let (status, v) = self.share_as(token, DEVICE, page, visibility, kind).await;
        assert_eq!(status, StatusCode::CREATED, "{v}");
        v
    }

    /// `POST /shares` as `device`: the status and body.
    async fn share_as(
        &self,
        token: &str,
        device: &str,
        page: &str,
        visibility: &str,
        kind: &str,
    ) -> (StatusCode, Value) {
        let r = self
            .http
            .post(format!("{}/shares", self.hub_url))
            .bearer_auth(token)
            .header("X-Device", device)
            .json(&json!({ "page": page, "visibility": visibility, "kind": kind }))
            .send()
            .await
            .unwrap();
        (r.status(), r.json().await.unwrap())
    }

    /// `DELETE /shares/<id>` as a device.
    async fn revoke(&self, token: &str, id: &Value) -> StatusCode {
        self.http
            .delete(format!("{}/shares/{}", self.hub_url, id.as_str().unwrap()))
            .bearer_auth(token)
            .header("X-Device", DEVICE)
            .send()
            .await
            .unwrap()
            .status()
    }
}

const DEVICE: &str = "dev-laptop";

/// A 1×1 PNG.
const PNG: &[u8] = &[
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
    0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
    0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99, 0x3d, 0x1d, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
    0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

struct Fixture {
    trip: String,
    other: String,
    image: String,
    other_image: String,
}

fn nb(id: &str, kind: BlockKind, text: &str, checked: bool) -> NewBlock {
    NewBlock {
        id: id.into(),
        kind,
        text: text.into(),
        marks: vec![],
        checked,
    }
}

fn insert(after: Option<&str>, block: NewBlock) -> BlockOp {
    BlockOp::Insert {
        parent: None,
        after: after.map(str::to_string),
        block,
    }
}

/// "Trip": a heading, a list, two todos, a page link to "Other", an image,
/// a property and an inline database "Tasks" with two rows. "Other" has an
/// image of its own.
fn fixture(v: &Vault) -> Fixture {
    let other = v.create_page(None, "Other".into()).unwrap();
    let trip = v.create_page(None, "Trip".into()).unwrap();
    let image = v
        .add_attachment_bytes("dot.png".into(), PNG.to_vec())
        .unwrap();
    let mut png2 = PNG.to_vec();
    png2.extend_from_slice(b"other");
    let other_image = v.add_attachment_bytes("other.png".into(), png2).unwrap();
    v.apply(
        other.clone(),
        vec![
            insert(None, nb("oi", BlockKind::Image, "Other image", false)),
            BlockOp::SetTarget {
                id: "oi".into(),
                target: Some(other_image.clone()),
            },
        ],
    )
    .unwrap();
    let tasks = v.create_page(Some(trip.clone()), "Tasks".into()).unwrap();
    v.make_collection(tasks.clone()).unwrap();
    let schema = v
        .set_schema(
            tasks.clone(),
            vec![PropDef {
                key: String::new(),
                name: "Stage".into(),
                kind: PropKind::Select,
                options: vec![SelectOption {
                    id: String::new(),
                    name: "Booked".into(),
                    color: "green".into(),
                }],
                config: String::new(),
            }],
        )
        .unwrap();
    let stage = &schema[0];
    let row1 = v
        .create_page(Some(tasks.clone()), "Flights".into())
        .unwrap();
    v.create_page(Some(tasks.clone()), "Hotel".into()).unwrap();
    v.set_property(
        row1,
        stage.key.clone(),
        PropValue::Select(stage.options[0].id.clone()),
    )
    .unwrap();
    v.set_property(
        trip.clone(),
        "Where".into(),
        PropValue::Text("Lisbon".into()),
    )
    .unwrap();
    v.apply(
        trip.clone(),
        vec![
            insert(None, nb("h", BlockKind::Heading2, "Plan", false)),
            insert(Some("h"), nb("b1", BlockKind::Bulleted, "Pack bags", false)),
            insert(Some("b1"), nb("t1", BlockKind::Todo, "Book flights", true)),
            insert(Some("t1"), nb("t2", BlockKind::Todo, "Book hotel", false)),
            insert(
                Some("t2"),
                NewBlock {
                    id: "p".into(),
                    kind: BlockKind::Paragraph,
                    text: "Original text, see Other".into(),
                    marks: vec![Mark {
                        start: 19,
                        end: 24,
                        kind: MarkKind::PageLink(other.clone()),
                    }],
                    checked: false,
                },
            ),
            insert(Some("p"), nb("i", BlockKind::Image, "A dot", false)),
            BlockOp::SetTarget {
                id: "i".into(),
                target: Some(image.clone()),
            },
            insert(Some("i"), nb("d", BlockKind::Database, "", false)),
            BlockOp::SetTarget {
                id: "d".into(),
                target: Some(tasks.clone()),
            },
        ],
    )
    .unwrap();
    Fixture {
        trip,
        other,
        image,
        other_image,
    }
}

fn og(html: &str, property: &str) -> Option<String> {
    let key = format!("property=\"{property}\" content=\"");
    let i = html.find(&key)? + key.len();
    Some(html[i..].split('"').next()?.to_string())
}

// ---- tests ----

#[tokio::test]
async fn the_viewer_renders_a_page_for_a_web_session() {
    let e = env().await;
    let f = fixture(e.vault());
    let open = format!("/open/{}", f.trip);
    let cookie = e.web_session(&open).await;
    let (status, headers, html) = e.get(&open, Some(&cookie)).await;
    assert_eq!(status, StatusCode::OK, "{html}");
    for want in [
        "<h1 class=\"title\">Trip</h1>",
        "<h2>Plan</h2>",
        "<li>Pack bags</li>",
        "checked=\"\"",
        "Book hotel",
        "<th>Where</th><td>Lisbon</td>",
        "<th>Stage</th>",
        "Flights",
        "<td>Booked</td>",
        "Hotel",
        &format!("<img src=\"/open/{}/a/{}\" alt=\"A dot\">", f.trip, f.image),
        &format!("<a class=\"pagelink\" href=\"/open/{}\">Other</a>", f.other),
        "<meta name=\"robots\" content=\"noindex\">",
        "id=\"share-open\"",
        "Sign out",
    ] {
        assert!(html.contains(want), "missing {want}\n{html}");
    }
    assert_eq!(og(&html, "og:title").as_deref(), Some("Trip"));
    assert_eq!(og(&html, "og:site_name").as_deref(), Some("Scratch"));
    assert!(og(&html, "og:description")
        .unwrap()
        .starts_with("Plan Pack bags"));
    let csp = headers["content-security-policy"].to_str().unwrap();
    assert!(csp.contains("script-src 'nonce-"), "{csp}");
    assert_eq!(headers["cache-control"], "no-store");
    // Raw HTML in a note is text.
    e.vault()
        .apply(
            f.trip.clone(),
            vec![BlockOp::SetText {
                id: "b1".into(),
                text: "<script>alert(1)</script>".into(),
                marks: vec![],
            }],
        )
        .unwrap();
    let (_, _, html) = e.get(&open, Some(&cookie)).await;
    assert!(
        html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"),
        "{html}"
    );
    assert_eq!(
        html.matches("<script").count(),
        1,
        "only the share dialog's script"
    );

    // The page's image, only with the session.
    let asset = format!("/open/{}/a/{}", f.trip, f.image);
    let (status, headers, bytes) = e.get_bytes(&asset, Some(&cookie)).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(headers["content-type"], "image/png");
    assert_eq!(bytes, PNG);
    assert_eq!(e.get(&asset, None).await.0, StatusCode::UNAUTHORIZED);
    // Not another page's image through this page.
    let other = format!("/open/{}/a/{}", f.trip, f.other_image);
    assert_eq!(e.get(&other, Some(&cookie)).await.0, StatusCode::NOT_FOUND);

    // The app icon for cards.
    let (status, headers, bytes) = e.get_bytes("/icon.png", None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(headers["content-type"], "image/png");
    assert!(bytes.starts_with(b"\x89PNG"));
}

#[tokio::test]
async fn open_without_a_session_bounces_with_a_sign_in_button() {
    let e = env().await;
    let f = fixture(e.vault());
    let (status, _, html) = e.get(&format!("/open/{}", f.trip), None).await;
    assert_eq!(status, StatusCode::OK);
    assert!(
        html.contains("location.replace(") && html.contains(&format!("notes://page/{}", f.trip)),
        "{html}"
    );
    assert!(
        html.contains(&format!("href=\"/auth/web?return=/open/{}\"", f.trip)),
        "{html}"
    );
    assert!(html.contains("View in browser"));
    assert!(!html.contains("Lisbon") && !html.contains("Plan"));
    // A made-up cookie is no session.
    let (_, _, html) = e
        .get(&format!("/open/{}", f.trip), Some("scratch_session=00ff"))
        .await;
    assert!(html.contains("View in browser"));
}

#[tokio::test]
async fn web_login_sets_a_session_cookie_refuses_others_and_logs_out() {
    let e = env().await;
    let f = fixture(e.vault());
    let open = format!("/open/{}", f.trip);
    // Only viewer and share paths are return addresses.
    for bad in [
        "https://evil.example.com/",
        "//evil.example.com",
        "/auth/web",
    ] {
        let (status, _, _) = e
            .get(&format!("/auth/web?return={}", urlencode(bad)), None)
            .await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{bad}");
    }
    let r = e.web_callback(&open).await;
    assert_eq!(r.status(), StatusCode::FOUND);
    let c = set_cookie(&r).unwrap();
    for part in [
        "HttpOnly",
        "Secure",
        "SameSite=Lax",
        "Path=/",
        "Max-Age=2592000",
    ] {
        assert!(c.contains(part), "{c}");
    }
    let cookie = c.split(';').next().unwrap().to_string();
    // The store keeps only a hash of the cookie value.
    let secret = cookie.trim_start_matches("scratch_session=");
    let store =
        fs::read_to_string(PathBuf::from(e.vault().root()).join(".vault/hub/web-sessions.json"))
            .unwrap();
    assert!(!store.contains(secret));
    assert!(store.contains(&sha256_hex(secret.as_bytes())));
    assert!(e
        .get(&open, Some(&cookie))
        .await
        .2
        .contains("<h2>Plan</h2>"));

    // A group member may sign in too; someone else may not.
    e.sign_in_as(Knobs::user("gus-sub", "gus@example.com", &["notes-users"]));
    let r = e.web_callback(&open).await;
    assert_eq!(r.status(), StatusCode::FOUND);
    e.sign_in_as(Knobs::user("eve-sub", "eve@example.com", &["other"]));
    let r = e.web_callback(&open).await;
    assert_eq!(r.status(), StatusCode::FORBIDDEN);
    assert!(set_cookie(&r).is_none());

    // Logout ends the session and clears the cookie.
    let r = e
        .http
        .post(format!("{}/auth/web/logout", e.hub_url))
        .header(header::COOKIE, &cookie)
        .form(&[("return", open.as_str())])
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), StatusCode::SEE_OTHER);
    assert_eq!(r.headers()[header::LOCATION].to_str().unwrap(), open);
    assert!(set_cookie(&r).unwrap().contains("Max-Age=0"));
    let (_, _, html) = e.get(&open, Some(&cookie)).await;
    assert!(html.contains("View in browser"), "{html}");
}

fn urlencode(s: &str) -> String {
    url::form_urlencoded::byte_serialize(s.as_bytes()).collect()
}

#[tokio::test]
async fn shares_public_private_snapshot_live_and_revoke() {
    let e = env().await;
    let f = fixture(e.vault());
    let token = e.device_token(DEVICE).await;
    let pub_snap = e.share(&token, &f.trip, "public", "snapshot").await;
    let pub_live = e.share(&token, &f.trip, "public", "live").await;
    let priv_live = e.share(&token, &f.trip, "private", "live").await;
    let priv_snap = e.share(&token, &f.trip, "private", "snapshot").await;
    let path = |s: &Value| {
        let url = s["url"].as_str().unwrap();
        assert!(url.starts_with(&format!("{}/s/", e.hub_url)), "{url}");
        url.trim_start_matches(&e.hub_url).to_string()
    };
    // At least 128 random bits in the token.
    let tok = path(&pub_snap).trim_start_matches("/s/").to_string();
    assert!(
        tok.len() >= 32 && tok.bytes().all(|b| b.is_ascii_hexdigit()),
        "{tok}"
    );
    assert_eq!(pub_snap["created_by"], format!("device:{DEVICE}"));

    // Public: anyone, with the card and no script.
    for s in [&pub_snap, &pub_live] {
        let (status, headers, html) = e.get(&path(s), None).await;
        assert_eq!(status, StatusCode::OK, "{html}");
        assert!(html.contains("Original text"), "{html}");
        assert!(html.contains("<meta name=\"robots\" content=\"noindex\">"));
        assert_eq!(headers["x-robots-tag"], "noindex");
        assert!(!html.contains("<script"));
        assert_eq!(og(&html, "og:title").as_deref(), Some("Trip"));
        assert_eq!(og(&html, "og:site_name").as_deref(), Some("Scratch"));
        assert!(og(&html, "og:description").unwrap().contains("Pack bags"));
        assert_eq!(
            og(&html, "og:image").unwrap(),
            format!("{}{}/a/{}", e.hub_url, path(s), f.image)
        );
        // The note's own picture: the large card.
        assert!(html.contains("name=\"twitter:card\" content=\"summary_large_image\""));
        assert!(og(&html, "og:image:width").is_none());
        // Page links are text for a signed-out reader.
        assert!(!html.contains(&format!("/open/{}", f.other)), "{html}");
        assert!(
            html.contains("<span class=\"pagelink\">Other</span>"),
            "{html}"
        );
        let (status, _, bytes) = e
            .get_bytes(&format!("{}/a/{}", path(s), f.image), None)
            .await;
        assert_eq!(status, StatusCode::OK);
        assert_eq!(bytes, PNG);
        // The token reaches only this page's attachments.
        let (status, _, _) = e
            .get(&format!("{}/a/{}", path(s), f.other_image), None)
            .await;
        assert_eq!(status, StatusCode::NOT_FOUND);
    }

    // Private: only a title-less card when signed out; the page with a session.
    for s in [&priv_live, &priv_snap] {
        let (status, _, html) = e.get(&path(s), None).await;
        assert_eq!(status, StatusCode::OK);
        assert!(
            html.contains("<title>Private note · Scratch</title>"),
            "{html}"
        );
        assert_eq!(og(&html, "og:title").as_deref(), Some("Private note"));
        assert_eq!(og(&html, "og:site_name").as_deref(), Some("Scratch"));
        assert!(og(&html, "og:description").is_none(), "{html}");
        // No picture of its own: the small icon, with its size.
        assert_eq!(
            og(&html, "og:image").unwrap(),
            format!("{}/icon-192.png", e.hub_url)
        );
        assert_eq!(og(&html, "og:image:width").as_deref(), Some("192"));
        assert_eq!(og(&html, "og:image:height").as_deref(), Some("192"));
        assert_eq!(og(&html, "og:image:type").as_deref(), Some("image/png"));
        assert!(html.contains("name=\"twitter:card\" content=\"summary\""));
        assert!(!html.contains("Trip") && !html.contains("Original") && !html.contains("Lisbon"));
        let (status, _, _) = e.get(&format!("{}/a/{}", path(s), f.image), None).await;
        assert_eq!(status, StatusCode::UNAUTHORIZED);
    }
    let cookie = e.web_session(&path(&priv_live)).await;
    for s in [&priv_live, &priv_snap] {
        let (status, _, html) = e.get(&path(s), Some(&cookie)).await;
        assert_eq!(status, StatusCode::OK);
        assert!(html.contains("Original text"), "{html}");
        let (status, _, _) = e
            .get(&format!("{}/a/{}", path(s), f.image), Some(&cookie))
            .await;
        assert_eq!(status, StatusCode::OK);
    }

    // An edit: snapshots keep the old text, live links show the new.
    e.vault()
        .apply(
            f.trip.clone(),
            vec![BlockOp::SetText {
                id: "p".into(),
                text: "Edited text".into(),
                marks: vec![],
            }],
        )
        .unwrap();
    let (_, _, html) = e.get(&path(&pub_snap), None).await;
    assert!(html.contains("Original text") && !html.contains("Edited text"));
    let (_, _, html) = e.get(&path(&pub_live), None).await;
    assert!(html.contains("Edited text") && !html.contains("Original text"));
    let (_, _, html) = e.get(&path(&priv_snap), Some(&cookie)).await;
    assert!(html.contains("Original text"));

    // The page's links, newest first.
    let list = |e: &Env| {
        let req = e
            .http
            .get(format!("{}/shares?page={}", e.hub_url, f.trip))
            .bearer_auth(&token)
            .header("X-Device", DEVICE);
        async move {
            let v: Value = req.send().await.unwrap().json().await.unwrap();
            v["shares"].as_array().unwrap().clone()
        }
    };
    let shares = list(&e).await;
    assert_eq!(shares.len(), 4);
    assert!(shares
        .iter()
        .all(|s| s["url"].as_str().is_some() && s["kind"].as_str().is_some()));

    // Revoked: 410, page and attachments; gone from the list.
    let r = e
        .http
        .delete(format!(
            "{}/shares/{}",
            e.hub_url,
            pub_snap["id"].as_str().unwrap()
        ))
        .bearer_auth(&token)
        .header("X-Device", DEVICE)
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), StatusCode::NO_CONTENT);
    assert_eq!(e.get(&path(&pub_snap), None).await.0, StatusCode::GONE);
    assert_eq!(
        e.get(&format!("{}/a/{}", path(&pub_snap), f.image), None)
            .await
            .0,
        StatusCode::GONE
    );
    assert_eq!(list(&e).await.len(), 3);
    // Unknown tokens are 404.
    assert_eq!(
        e.get(&format!("/s/{}", "0".repeat(48)), None).await.0,
        StatusCode::NOT_FOUND
    );

    // A live link of a page in the trash shows nothing.
    e.vault().delete_page(f.trip.clone()).unwrap();
    let (status, _, html) = e.get(&path(&pub_live), None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert!(!html.contains("Edited"));
}

#[tokio::test]
async fn only_devices_and_web_sessions_create_shares() {
    let e = env().await;
    let f = fixture(e.vault());
    let token = e.device_token(DEVICE).await;
    let body = json!({ "page": f.trip, "visibility": "public", "kind": "live" });
    let post = |auth: Option<(&str, &str)>, cookie: Option<(&str, Option<&str>)>| {
        let mut req = e.http.post(format!("{}/shares", e.hub_url)).json(&body);
        if let Some((t, d)) = auth {
            req = req.bearer_auth(t).header("X-Device", d);
        }
        if let Some((c, origin)) = cookie {
            req = req.header(header::COOKIE, c);
            if let Some(o) = origin {
                req = req.header(header::ORIGIN, o);
            }
        }
        async move { req.send().await.unwrap().status() }
    };
    assert_eq!(post(None, None).await, StatusCode::UNAUTHORIZED);
    assert_eq!(
        post(Some(("not-a-token", DEVICE)), None).await,
        StatusCode::UNAUTHORIZED
    );
    // The device token from another device id is refused.
    assert_ne!(
        post(Some((&token, "someone-else")), None).await,
        StatusCode::CREATED
    );

    // An agent token, minted by the device, may not create shares.
    let r = e
        .http
        .post(format!("{}/agent-tokens", e.hub_url))
        .bearer_auth(&token)
        .header("X-Device", DEVICE)
        .json(&json!({ "name": "helper", "scope": "write" }))
        .send()
        .await
        .unwrap();
    assert!(r.status().is_success(), "{}", r.status());
    let agent: Value = r.json().await.unwrap();
    let agent = agent["token"].as_str().unwrap().to_string();
    let status = post(Some((&agent, DEVICE)), None).await;
    assert!(
        status == StatusCode::UNAUTHORIZED || status == StatusCode::FORBIDDEN,
        "{status}"
    );
    let r = e
        .http
        .get(format!("{}/shares?page={}", e.hub_url, f.trip))
        .bearer_auth(&agent)
        .send()
        .await
        .unwrap();
    assert!(!r.status().is_success());

    // A web session: only with this hub's Origin.
    let cookie = e.web_session(&format!("/open/{}", f.trip)).await;
    assert_eq!(
        post(None, Some((&cookie, None))).await,
        StatusCode::FORBIDDEN
    );
    assert_eq!(
        post(None, Some((&cookie, Some("https://evil.example.com")))).await,
        StatusCode::FORBIDDEN
    );
    assert_eq!(
        post(None, Some((&cookie, Some(&e.hub_url)))).await,
        StatusCode::CREATED
    );
    // The same choice again is the same link.
    assert_eq!(post(Some((&token, DEVICE)), None).await, StatusCode::OK);
    let r = e
        .http
        .get(format!("{}/shares?all=1", e.hub_url))
        .bearer_auth(&agent)
        .send()
        .await
        .unwrap();
    assert!(!r.status().is_success());

    // Databases are not shared.
    let db = e.vault().create_page(None, "Board".into()).unwrap();
    e.vault().make_collection(db.clone()).unwrap();
    let r = e
        .http
        .post(format!("{}/shares", e.hub_url))
        .bearer_auth(&token)
        .header("X-Device", DEVICE)
        .json(&json!({ "page": db, "visibility": "public", "kind": "live" }))
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn one_link_per_choice_from_anywhere_and_revocable_from_shares() {
    let e = env().await;
    let f = fixture(e.vault());
    let laptop = e.device_token(DEVICE).await;
    let phone = e.device_token("dev-phone").await;
    let cookie = e.web_session("/shares").await;
    let web_post = |body: Value| {
        let req = e
            .http
            .post(format!("{}/shares", e.hub_url))
            .header(header::COOKIE, &cookie)
            .header(header::ORIGIN, &e.hub_url)
            .json(&body);
        async move {
            let r = req.send().await.unwrap();
            (r.status(), r.json::<Value>().await.unwrap())
        }
    };
    let path = |s: &Value| {
        s["url"]
            .as_str()
            .unwrap()
            .trim_start_matches(&e.hub_url)
            .to_string()
    };

    // Live: one link per visibility, from any device or the web.
    let (status, live) = e.share_as(&laptop, DEVICE, &f.trip, "public", "live").await;
    assert_eq!(status, StatusCode::CREATED);
    assert_eq!(live["existing"], false);
    assert_eq!(live["title"], "Trip");
    let (status, again) = e
        .share_as(&phone, "dev-phone", &f.trip, "public", "live")
        .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(again["existing"], true);
    assert_eq!(again["url"], live["url"]);
    let (status, web) =
        web_post(json!({ "page": f.trip, "visibility": "public", "kind": "live" })).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(web["url"], live["url"]);
    let (status, private) = e
        .share_as(&laptop, DEVICE, &f.trip, "private", "live")
        .await;
    assert_eq!(status, StatusCode::CREATED);
    assert_ne!(private["url"], live["url"]);

    // This version: the same link while the page is unchanged, a new one
    // after an edit; the old one keeps working.
    let snap = e.share(&laptop, &f.trip, "public", "snapshot").await;
    let (status, same) = e
        .share_as(&phone, "dev-phone", &f.trip, "public", "snapshot")
        .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(same["url"], snap["url"]);
    e.vault()
        .apply(
            f.trip.clone(),
            vec![BlockOp::SetText {
                id: "p".into(),
                text: "Edited text".into(),
                marks: vec![],
            }],
        )
        .unwrap();
    let (status, edited) = e
        .share_as(&laptop, DEVICE, &f.trip, "public", "snapshot")
        .await;
    assert_eq!(status, StatusCode::CREATED);
    assert_ne!(edited["url"], snap["url"]);
    let (status, _, html) = e.get(&path(&snap), None).await;
    assert_eq!(status, StatusCode::OK);
    assert!(html.contains("Original text"));

    // After a revoke, a new token; the revoked one stays gone.
    assert_eq!(e.revoke(&laptop, &live["id"]).await, StatusCode::NO_CONTENT);
    let (status, fresh) = e
        .share_as(&phone, "dev-phone", &f.trip, "public", "live")
        .await;
    assert_eq!(status, StatusCode::CREATED);
    assert_ne!(fresh["url"], live["url"]);
    assert_eq!(e.get(&path(&live), None).await.0, StatusCode::GONE);

    // `/shares`: the page needs a session.
    let r = e
        .http
        .get(format!("{}/shares", e.hub_url))
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), StatusCode::SEE_OTHER);
    assert_eq!(r.headers()[header::LOCATION], "/auth/web?return=/shares");
    let (status, headers, html) = e.get("/shares", Some(&cookie)).await;
    assert_eq!(status, StatusCode::OK);
    assert!(
        html.contains("<h1 class=\"title\">Shared links</h1>"),
        "{html}"
    );
    assert!(html.contains("<meta name=\"robots\" content=\"noindex\">"));
    assert!(headers[header::CONTENT_SECURITY_POLICY]
        .to_str()
        .unwrap()
        .contains("script-src 'nonce-"));
    // The viewer links to it.
    let (_, _, viewer) = e.get(&format!("/open/{}", f.trip), Some(&cookie)).await;
    assert!(viewer.contains("href=\"/shares\">Shared links</a>"));

    // Every link across pages; a deleted page's links stay, untitled.
    let other = e.share(&laptop, &f.other, "private", "live").await;
    e.vault().delete_page(f.other.clone()).unwrap();
    let all = |c: Option<&str>| {
        let mut req = e.http.get(format!("{}/shares?all=1", e.hub_url));
        req = match c {
            Some(c) => req.header(header::COOKIE, c),
            None => req.bearer_auth(&phone).header("X-Device", "dev-phone"),
        };
        async move {
            let r = req.send().await.unwrap();
            assert_eq!(r.status(), StatusCode::OK);
            let v: Value = r.json().await.unwrap();
            v["shares"].as_array().unwrap().clone()
        }
    };
    let listed = all(Some(&cookie)).await;
    // Private live, the two snapshots, the fresh live and the other
    // page's; not the revoked one.
    assert_eq!(listed.len(), 5, "{listed:?}");
    assert!(listed.iter().all(|s| s["id"] != live["id"]));
    let o = listed.iter().find(|s| s["id"] == other["id"]).unwrap();
    assert!(o["title"].is_null(), "{o}");
    assert!(listed
        .iter()
        .filter(|s| s["page"] == f.trip.as_str())
        .all(|s| s["title"] == "Trip"));
    assert_eq!(all(None).await.len(), 5);
    let r = e
        .http
        .get(format!("{}/shares?all=1", e.hub_url))
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), StatusCode::UNAUTHORIZED);

    // The deleted page's link is revocable from the web.
    let r = e
        .http
        .delete(format!(
            "{}/shares/{}",
            e.hub_url,
            other["id"].as_str().unwrap()
        ))
        .header(header::COOKIE, &cookie)
        .header(header::ORIGIN, &e.hub_url)
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), StatusCode::NO_CONTENT);
    assert_eq!(all(Some(&cookie)).await.len(), 4);
}

/// Writes sample pages for the screenshots when `SHARE_SHOTS_DIR` is set:
/// a public share page, its attachment, and the signed-out bounce page.
#[tokio::test]
async fn write_screenshot_pages() {
    let Ok(dir) = std::env::var("SHARE_SHOTS_DIR") else {
        return;
    };
    let dir = PathBuf::from(dir);
    let e = env().await;
    let f = fixture(e.vault());
    let token = e.device_token(DEVICE).await;
    let s = e.share(&token, &f.trip, "public", "snapshot").await;
    let path = s["url"]
        .as_str()
        .unwrap()
        .trim_start_matches(&e.hub_url)
        .to_string();
    let (_, _, html) = e.get(&path, None).await;
    fs::create_dir_all(dir.join("a")).unwrap();
    fs::write(dir.join("share.html"), html).unwrap();
    fs::write(dir.join("a").join(&f.image), PNG).unwrap();
    fs::write(dir.join("share-path.txt"), &path).unwrap();
    let (_, _, html) = e.get(&format!("/open/{}", f.trip), None).await;
    fs::write(dir.join("bounce.html"), html).unwrap();
    let cookie = e.web_session(&format!("/open/{}", f.trip)).await;
    let (_, _, html) = e.get(&format!("/open/{}", f.trip), Some(&cookie)).await;
    fs::write(dir.join("viewer.html"), html).unwrap();
    let (_, _, html) = e.get(&format!("/s/{}", "0".repeat(48)), None).await;
    fs::write(dir.join("missing.html"), html).unwrap();
    // The Shared links page and what it fetches: links on two pages, one
    // of them deleted.
    e.share(&token, &f.trip, "private", "live").await;
    e.share(&token, &f.other, "public", "live").await;
    e.vault().delete_page(f.other.clone()).unwrap();
    let (_, _, html) = e.get("/shares", Some(&cookie)).await;
    fs::write(dir.join("shares.html"), html).unwrap();
    let (_, _, json) = e.get("/shares?all=1", Some(&cookie)).await;
    fs::write(dir.join("shares.json"), json).unwrap();
}

// ---- the page program ----

/// A program folder: the stand-in linked as `note_page`, and one font.
#[cfg(unix)]
struct Program(TempDir);

#[cfg(unix)]
impl Program {
    fn new() -> Program {
        let p = Program(TempDir::new("program"));
        p.link();
        fs::create_dir(p.0 .0.join("fonts")).unwrap();
        p.write("fonts/body.woff2", "a font");
        p.answer("ok", "<!doctype html><p>drawn</p>");
        p
    }

    /// Linked, not written: running a file just written can fail while
    /// another test starts a process.
    fn link(&self) {
        std::os::unix::fs::symlink(
            concat!(env!("CARGO_MANIFEST_DIR"), "/tests/data/note_page.sh"),
            self.0 .0.join("note_page"),
        )
        .unwrap();
    }

    fn write(&self, name: &str, text: &str) {
        fs::write(self.0 .0.join(name), text).unwrap();
    }

    fn read(&self, name: &str) -> String {
        fs::read_to_string(self.0 .0.join(name)).unwrap_or_default()
    }

    fn answer(&self, mode: &str, page: &str) {
        self.write("mode", mode);
        self.write("page.html", page);
    }

    fn runs(&self) -> usize {
        self.read("runs").lines().count()
    }

    fn running(pid: &str) -> bool {
        // Gone, or dead and waiting to be collected.
        fs::read_to_string(format!("/proc/{}/stat", pid.trim())).is_ok_and(|s| !s.contains(") Z "))
    }
}

/// The path of a share's URL.
fn share_path(e: &Env, share: &Value) -> String {
    share["url"]
        .as_str()
        .unwrap()
        .trim_start_matches(&e.hub_url)
        .to_string()
}

fn csp(headers: &HeaderMap) -> &str {
    headers["content-security-policy"].to_str().unwrap()
}

#[cfg(unix)]
#[tokio::test]
async fn shares_are_drawn_by_the_page_program_and_else_written_by_the_hub() {
    let program = Program::new();
    let e = env_with(program.0 .0.clone()).await;
    let f = fixture(e.vault());
    let token = e.device_token(DEVICE).await;
    let live = e.share(&token, &f.trip, "public", "live").await;
    let path = share_path(&e, &live);
    let own = "<h1 class=\"title\">Trip</h1>";

    // A program that fails, says nothing or is not there: the hub's page.
    for (mode, runs) in [("fail", 1), ("empty", 2), ("missing", 2)] {
        program.write("mode", mode);
        if mode == "missing" {
            fs::remove_file(program.0 .0.join("note_page")).unwrap();
        }
        let (status, headers, html) = e.get(&path, None).await;
        assert_eq!(status, StatusCode::OK, "{mode}");
        assert!(html.contains(own), "{mode}: {html}");
        assert!(!csp(&headers).contains("font-src"), "{mode}");
        assert_eq!(program.runs(), runs, "{mode}");
    }
    program.link();

    // Its page, once: a reload is not drawn again.
    program.answer("ok", "<!doctype html><p>drawn</p>");
    for _ in 0..2 {
        let (status, headers, html) = e.get(&path, None).await;
        assert_eq!(status, StatusCode::OK);
        assert_eq!(html, "<!doctype html><p>drawn</p>");
        assert!(csp(&headers).contains("font-src 'self'"));
        assert!(!csp(&headers).contains("script-src"));
        assert_eq!(headers["cache-control"], "no-cache");
        assert_eq!(headers["x-robots-tag"], "noindex");
        assert_eq!(headers["referrer-policy"], "no-referrer");
    }
    assert_eq!(program.runs(), 3);

    // The folder's fonts, and nothing beside them.
    let (status, headers, body) = e.get("/fonts/body.woff2", None).await;
    assert_eq!((status, body.as_str()), (StatusCode::OK, "a font"));
    assert_eq!(headers["content-type"], "font/woff2");
    assert!(headers["cache-control"]
        .to_str()
        .unwrap()
        .contains("max-age=31536000"));
    for bad in ["/fonts/..%2Fmode", "/fonts/none.woff2"] {
        assert_eq!(e.get(bad, None).await.0, StatusCode::NOT_FOUND, "{bad}");
    }

    // A note without a picture has only the icon in its preview.
    let plain = e.vault().create_page(None, "Plain".into()).unwrap();
    let share = e.share(&token, &plain, "public", "live").await;
    e.get(&share_path(&e, &share), None).await;
    let request: Value = serde_json::from_str(&program.read("request.json")).unwrap();
    let preview = &request["page"]["preview"];
    assert_eq!(
        preview["icon"]["url"],
        format!("{}/icon-192.png", e.hub_url)
    );
    assert_eq!(
        (&preview["icon"]["width"], &preview["icon"]["height"]),
        (&192.into(), &192.into())
    );
    assert!(preview.get("image").is_none(), "{preview}");
    let (status, headers, icon) = e.get_bytes("/icon-192.png", None).await;
    assert_eq!(
        (status, &headers["content-type"]),
        (StatusCode::OK, &"image/png".parse().unwrap())
    );
    assert_eq!(icon[16..24], [0, 0, 0, 192, 0, 0, 0, 192]);

    // A request and a page both far larger than a pipe.
    e.vault()
        .apply(
            f.trip.clone(),
            vec![BlockOp::SetText {
                id: "p".into(),
                text: "long ".repeat(60_000),
                marks: vec![],
            }],
        )
        .unwrap();
    let large = format!("<!doctype html>{}", "x".repeat(1_500_000));
    program.write("page.html", &large);
    let (status, _, html) = e.get(&path, None).await;
    assert_eq!((status, html.len()), (StatusCode::OK, large.len()));
    assert!(program.read("request.json").len() > 300_000);

    // A snapshot is drawn when it is made, and keeps that page.
    program.answer("ok", "<!doctype html><p>frozen</p>");
    let snap = e.share(&token, &f.trip, "public", "snapshot").await;
    let runs = program.runs();
    program.write("page.html", "<!doctype html><p>later</p>");
    let (_, headers, html) = e.get(&share_path(&e, &snap), None).await;
    assert_eq!(html, "<!doctype html><p>frozen</p>");
    assert!(csp(&headers).contains("font-src 'self'"));

    // A revoked link stays closed although its page is in memory.
    assert_eq!(e.revoke(&token, &live["id"]).await, StatusCode::NO_CONTENT);
    let (status, _, html) = e.get(&path, None).await;
    assert_eq!(status, StatusCode::GONE);
    assert!(!html.contains("xxxx"));
    assert_eq!(program.runs(), runs);
}

#[cfg(unix)]
#[tokio::test]
async fn a_hanging_page_program_is_killed() {
    let program = Program::new();
    let e = env_with(program.0 .0.clone()).await;
    let f = fixture(e.vault());
    let token = e.device_token(DEVICE).await;
    let live = e.share(&token, &f.trip, "public", "live").await;
    let path = share_path(&e, &live);
    program.write("mode", "hang");

    // When the visitor leaves.
    let gone = e
        .http
        .get(format!("{}{path}", e.hub_url))
        .timeout(Duration::from_secs(1))
        .send()
        .await;
    assert!(gone.is_err());
    let pid = program.read("pid");
    assert!(!pid.is_empty());
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(!Program::running(&pid), "the visitor left");

    // After ten seconds, and the visitor gets the hub's page.
    let (status, _, html) = e.get(&path, None).await;
    assert_eq!(status, StatusCode::OK);
    assert!(html.contains("<h1 class=\"title\">Trip</h1>"), "{html}");
    assert_ne!(program.read("pid"), pid);
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(!Program::running(&program.read("pid")), "too slow");
}

/// A note with every kind of block, overlapping marks, a mention of a page
/// whose title it does not name, and another page's attachment.
struct Everything {
    page: String,
    image: String,
    foreign: String,
}

fn everything(v: &Vault) -> Everything {
    let rome = v.create_page(None, "Rome".into()).unwrap();
    v.set_icon(rome.clone(), Some("🏛".into())).unwrap();
    let hidden = v.create_page(None, "Unshared budget".into()).unwrap();
    let page = v.create_page(None, "Trip".into()).unwrap();
    v.set_icon(page.clone(), Some("🐾".into())).unwrap();
    v.set_property(
        page.clone(),
        "Status".into(),
        PropValue::Text("Done".into()),
    )
    .unwrap();
    // A sub-page the note does not show.
    v.create_page(Some(page.clone()), "Unshown sub-page".into())
        .unwrap();
    let image = v
        .add_attachment_bytes("dot.png".into(), PNG.to_vec())
        .unwrap();
    let file = v
        .add_attachment_bytes("plan.pdf".into(), b"a plan".to_vec())
        .unwrap();
    let foreign = v
        .add_attachment_bytes("theirs.bin".into(), b"not this page's".to_vec())
        .unwrap();

    let tasks = v.create_page(Some(page.clone()), "Tasks".into()).unwrap();
    v.make_collection(tasks.clone()).unwrap();
    let schema = v
        .set_schema(
            tasks.clone(),
            vec![PropDef {
                key: String::new(),
                name: "Stage".into(),
                kind: PropKind::Text,
                options: vec![],
                config: String::new(),
            }],
        )
        .unwrap();
    let row = v
        .create_page(Some(tasks.clone()), "Flights".into())
        .unwrap();
    v.set_property(row, schema[0].key.clone(), PropValue::Text("Booked".into()))
        .unwrap();
    v.create_page(Some(tasks.clone()), "Hotel".into()).unwrap();

    let mut ops: Vec<BlockOp> = Vec::new();
    // The last block of each parent.
    let mut last: HashMap<Option<&str>, String> = HashMap::new();
    let mut add = |id: &'static str,
                   parent: Option<&'static str>,
                   kind: BlockKind,
                   text: &str,
                   marks: Vec<Mark>| {
        ops.push(BlockOp::Insert {
            parent: parent.map(str::to_string),
            after: last.insert(parent, id.into()),
            block: NewBlock {
                id: id.into(),
                kind,
                text: text.into(),
                marks,
                checked: id == "todo",
            },
        });
    };
    // A mark over the first `words` in `text`.
    let mark = |text: &str, words: &str, kind: MarkKind| {
        let start = text[..text.find(words).unwrap()].chars().count() as u32;
        Mark {
            start,
            end: start + words.chars().count() as u32,
            kind,
        }
    };
    add("h1", None, BlockKind::Heading1, "Plan", vec![]);
    add("toc", None, BlockKind::TableOfContents, "", vec![]);
    add("h2", None, BlockKind::Heading2, "Days", vec![]);
    add("h3", None, BlockKind::Heading3, "Notes", vec![]);
    let t = "Bold and italic, code, see Rome or the guide on Friday.";
    let marks = vec![
        mark(t, "Bold and italic", MarkKind::Bold),
        mark(t, "Bold", MarkKind::Color("green_background".into())),
        mark(t, "italic, code", MarkKind::Italic),
        mark(t, "code", MarkKind::Code),
        mark(t, "see", MarkKind::Strike),
        mark(t, "Rome", MarkKind::PageLink(rome.clone())),
        mark(
            t,
            "the guide",
            MarkKind::Link("https://example.com/guide".into()),
        ),
        mark(t, "Friday", MarkKind::Date("2027-03-05".into())),
        mark(t, "Friday.", MarkKind::Underline),
    ];
    add("p", None, BlockKind::Paragraph, t, marks);
    let t = "bad link, their file, the money and a search";
    let blob = format!("../.vault/blobs/{}/{foreign}", &foreign[..2]);
    let marks = vec![
        mark(t, "bad link", MarkKind::Link("javascript:alert(1)".into())),
        mark(t, "their file", MarkKind::Link(blob)),
        mark(t, "the money", MarkKind::PageLink(hidden.clone())),
        mark(t, "a search", MarkKind::Query("is:todo".into())),
    ];
    add("p2", None, BlockKind::Paragraph, t, marks);
    add("empty", None, BlockKind::Paragraph, "", vec![]);
    add("b1", None, BlockKind::Bulleted, "Pack", vec![]);
    add("b2", Some("b1"), BlockKind::Bulleted, "Socks", vec![]);
    add("n1", None, BlockKind::Numbered, "Third", vec![]);
    add("n2", None, BlockKind::Numbered, "Fourth", vec![]);
    add("todo", None, BlockKind::Todo, "Book flights", vec![]);
    add("quote", None, BlockKind::Quote, "Two\nlines", vec![]);
    add("hr", None, BlockKind::Divider, "", vec![]);
    add("callout", None, BlockKind::Callout, "Remember", vec![]);
    add(
        "in-callout",
        Some("callout"),
        BlockKind::Paragraph,
        "the passport",
        vec![],
    );
    add("toggle", None, BlockKind::Toggle, "More", vec![]);
    add(
        "in-toggle",
        Some("toggle"),
        BlockKind::Paragraph,
        "Inside",
        vec![],
    );
    add("t1", None, BlockKind::ToggleHeading1, "Large", vec![]);
    add("t2", None, BlockKind::ToggleHeading2, "Medium", vec![]);
    add("t3", None, BlockKind::ToggleHeading3, "Small", vec![]);
    add("code", None, BlockKind::Code, "let a = 1;\n<b>", vec![]);
    let t = "| City | Nights | Link |\n| :-- | --: | :-: |\n\
             | **Rome** `a\\|b` | ~~2~~ *3* | [site](https://example.com) |\n\
             | [[Rome]] | <u>4</u> | [theirs](javascript:alert(1)) |";
    let mut in_wikilink = mark(t, "[[Rome]]", MarkKind::PageLink(rome.clone()));
    in_wikilink.start += 2;
    in_wikilink.end -= 2;
    add("table", None, BlockKind::Table, t, vec![in_wikilink]);
    add("image", None, BlockKind::Image, "A dot", vec![]);
    add("file", None, BlockKind::File, "plan.pdf", vec![]);
    add("bookmark", None, BlockKind::Bookmark, "Booking", vec![]);
    add("sub", None, BlockKind::LinkToPage, "", vec![]);
    add("columns", None, BlockKind::ColumnList, "", vec![]);
    add("left", Some("columns"), BlockKind::Column, "", vec![]);
    add("right", Some("columns"), BlockKind::Column, "", vec![]);
    add(
        "in-left",
        Some("left"),
        BlockKind::Paragraph,
        "Left",
        vec![],
    );
    // Below the top level a database is only its name.
    add("inner-db", Some("right"), BlockKind::Database, "", vec![]);
    add("db", None, BlockKind::Database, "", vec![]);
    add("chat", None, BlockKind::ChatRef, "We chose trains.", vec![]);
    add("embed", None, BlockKind::Embed, "", vec![]);
    add("query", None, BlockKind::Query, "is:todo", vec![]);
    add(
        "view",
        None,
        BlockKind::View,
        "{\"kind\":\"Table\"}",
        vec![],
    );
    add(
        "poll",
        None,
        BlockKind::Unknown("poll".into()),
        "Vote",
        vec![],
    );

    for (id, target) in [
        ("callout", "💡"),
        ("code", "rust ignore"),
        ("image", image.as_str()),
        ("file", file.as_str()),
        ("bookmark", "https://example.com/trip"),
        ("sub", rome.as_str()),
        ("inner-db", tasks.as_str()),
        ("db", tasks.as_str()),
        ("embed", rome.as_str()),
        ("view", rome.as_str()),
    ] {
        ops.push(BlockOp::SetTarget {
            id: id.into(),
            target: Some(target.into()),
        });
    }
    for (id, color) in [("h2", "blue"), ("callout", "yellow_background")] {
        ops.push(BlockOp::SetColor {
            id: id.into(),
            color: Some(color.into()),
        });
    }
    ops.push(BlockOp::SetWidth {
        id: "image".into(),
        width: Some(50),
    });
    ops.push(BlockOp::SetNumberedStart {
        id: "n1".into(),
        numbered_start: Some(3),
    });
    v.apply(page.clone(), ops).unwrap();
    Everything {
        page,
        image,
        foreign,
    }
}

/// The golden file is also a sample request for the page program.
/// `UPDATE_GOLDEN=1` rewrites it.
#[cfg(unix)]
#[tokio::test]
async fn the_page_program_gets_the_note_as_data() {
    let program = Program::new();
    let e = env_with(program.0 .0.clone()).await;
    let n = everything(e.vault());
    let token = e.device_token(DEVICE).await;
    let live = e.share(&token, &n.page, "public", "live").await;
    let path = share_path(&e, &live);
    let (status, _, html) = e.get(&path, None).await;
    assert_eq!(status, StatusCode::OK, "{html}");

    let sent = program.read("request.json");
    assert!(sent.contains(&n.image));
    // Neither another page's attachment nor a title the note does not show.
    for secret in [
        n.foreign.as_str(),
        "Unshared budget",
        "Unshown sub-page",
        "/open/",
    ] {
        assert!(!sent.contains(secret), "{secret} in {sent}");
    }

    let sent = sent
        .replace(&e.hub_url, "https://notes.example.com")
        .replace(path.trim_start_matches("/s/"), "TOKEN");
    let sent: Value = serde_json::from_str(&sent).unwrap();
    let golden = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/tests/data/note-page-request.json"
    );
    let pretty = serde_json::to_string_pretty(&sent).unwrap();
    if std::env::var_os("UPDATE_GOLDEN").is_some() {
        fs::write(golden, format!("{pretty}\n")).unwrap();
    }
    let want = fs::read_to_string(golden).unwrap_or_else(|_| "null".into());
    let want: Value = serde_json::from_str(&want).unwrap();
    assert_eq!(sent, want, "got:\n{pretty}");
}
