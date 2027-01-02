//! The page program: `note_page` in a configured folder, with its fonts in
//! `fonts/` beside it. One process per page: the request on stdin, the whole
//! HTML document on stdout. Written pages are kept by a hash of the request,
//! so a reload is not drawn again. Whoever asks for a page has passed its
//! access check before.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use axum::extract::{Path as Name, State};
use axum::http::{header, StatusCode};
use axum::response::{IntoResponse, Response};
use tokio::io::AsyncWriteExt;
use tokio::process::Command;
use tokio::sync::Semaphore;
use vault_core::sha256_hex;

use crate::AppState;

const TIMEOUT: Duration = Duration::from_secs(10);
/// Programs running at once; other pages wait their turn.
const AT_ONCE: usize = 2;
/// Bytes of written pages kept in memory.
const KEPT_BYTES: usize = 32 << 20;

pub(crate) struct PageProgram {
    dir: PathBuf,
    running: Semaphore,
    kept: Mutex<Kept>,
}

#[derive(Default)]
struct Kept {
    /// Request hash → the page and when it was last asked for.
    pages: HashMap<String, (Arc<str>, u64)>,
    bytes: usize,
    clock: u64,
}

impl Kept {
    fn get(&mut self, key: &str) -> Option<Arc<str>> {
        self.clock += 1;
        let (page, used) = self.pages.get_mut(key)?;
        *used = self.clock;
        Some(page.clone())
    }

    fn put(&mut self, key: String, page: Arc<str>) {
        if page.len() > KEPT_BYTES || self.pages.contains_key(&key) {
            return;
        }
        while self.bytes + page.len() > KEPT_BYTES {
            let Some(oldest) = self
                .pages
                .iter()
                .min_by_key(|(_, (_, used))| *used)
                .map(|(k, _)| k.clone())
            else {
                break;
            };
            if let Some((old, _)) = self.pages.remove(&oldest) {
                self.bytes -= old.len();
            }
        }
        self.clock += 1;
        self.bytes += page.len();
        self.pages.insert(key, (page, self.clock));
    }
}

impl PageProgram {
    pub fn new(dir: &Path) -> PageProgram {
        // The program starts in its folder, so its own path must not be
        // relative to ours.
        let dir = std::path::absolute(dir).unwrap_or_else(|_| dir.to_path_buf());
        PageProgram {
            dir,
            running: Semaphore::new(AT_ONCE),
            kept: Mutex::default(),
        }
    }

    fn kept(&self) -> MutexGuard<'_, Kept> {
        self.kept.lock().unwrap_or_else(|p| p.into_inner())
    }

    /// The page for `request`, or `None` (logged) when the program gives
    /// none. Dropping the future kills the program.
    pub async fn draw(&self, request: Vec<u8>) -> Option<Arc<str>> {
        let key = sha256_hex(&request);
        if let Some(page) = self.kept().get(&key) {
            return Some(page);
        }
        let _turn = self.running.acquire().await.ok()?;
        if let Some(page) = self.kept().get(&key) {
            return Some(page);
        }
        let drawn = tokio::time::timeout(TIMEOUT, self.run(request))
            .await
            .unwrap_or_else(|_| Err("timed out".into()));
        match drawn {
            Ok(page) => {
                let page: Arc<str> = page.into();
                self.kept().put(key, page.clone());
                Some(page)
            }
            Err(why) => {
                tracing::warn!("page program: {why}; serving the built-in page");
                None
            }
        }
    }

    /// One run. The reason of a failure never holds anything of the request.
    async fn run(&self, request: Vec<u8>) -> Result<String, String> {
        let name = format!("note_page{}", std::env::consts::EXE_SUFFIX);
        let mut child = Command::new(self.dir.join(name))
            .current_dir(&self.dir)
            .env_clear()
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| format!("could not start: {}", e.kind()))?;
        let stdin = child.stdin.take();
        // Written while the output is read: either can be larger than a pipe.
        let feed = async move {
            if let Some(mut stdin) = stdin {
                // A program that stops reading is judged by how it ends.
                let _ = stdin.write_all(&request).await;
            }
        };
        let (_, output) = tokio::join!(feed, child.wait_with_output());
        let output = output.map_err(|e| e.kind().to_string())?;
        if !output.status.success() {
            return Err(output.status.to_string());
        }
        if output.stdout.is_empty() {
            return Err("no output".into());
        }
        String::from_utf8(output.stdout).map_err(|_| "output is not UTF-8".into())
    }
}

/// `GET /fonts/<name>`: a file of the program's font folder.
pub(crate) async fn font(State(state): State<Arc<AppState>>, Name(name): Name<String>) -> Response {
    let Some(program) = &state.web.program else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let dir = program.dir.join("fonts");
    let wanted = name.clone();
    let found = tokio::task::spawn_blocking(move || {
        // Only a name the folder lists: nothing outside it can be named.
        let file = std::fs::read_dir(dir)
            .ok()?
            .flatten()
            .find(|e| e.file_name() == wanted.as_str())?;
        std::fs::read(file.path()).ok()
    })
    .await;
    let Ok(Some(bytes)) = found else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let mime = match name.rsplit_once('.').map(|(_, e)| e) {
        Some("woff2") => "font/woff2",
        Some("woff") => "font/woff",
        Some("ttf") => "font/ttf",
        Some("otf") => "font/otf",
        _ => "application/octet-stream",
    };
    (
        [
            (header::CONTENT_TYPE, mime),
            (header::CACHE_CONTROL, "public, max-age=31536000"),
            (header::X_CONTENT_TYPE_OPTIONS, "nosniff"),
        ],
        bytes,
    )
        .into_response()
}
