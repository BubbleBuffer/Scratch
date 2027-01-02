//! When a page that could not be synced is tried again: after one minute,
//! then twice as long each time, up to about an hour.

use std::time::{Duration, Instant};

const FIRST: Duration = Duration::from_secs(60);

#[derive(Default)]
pub(crate) struct Retry {
    attempts: u32,
    at: Option<Instant>,
}

impl Retry {
    /// Another attempt failed.
    pub fn failed(&mut self) {
        self.attempts = self.attempts.saturating_add(1);
        self.at = Some(Instant::now() + FIRST * (1 << (self.attempts - 1).min(6)));
    }

    pub fn attempts(&self) -> u32 {
        self.attempts
    }

    pub fn due(&self) -> bool {
        self.at.is_none_or(|at| Instant::now() >= at)
    }

    /// Due at once (test hooks).
    pub fn now(&mut self) {
        self.at = None;
    }
}
