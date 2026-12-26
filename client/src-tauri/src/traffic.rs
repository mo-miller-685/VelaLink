use crate::windows::write_atomic;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs, io,
    path::Path,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

const RETAIN_MINUTES: u64 = 8 * 24 * 60;
const SAVE_INTERVAL: Duration = Duration::from_secs(5);
const FILE: &str = "traffic-history.json";

#[derive(Clone, Copy, Default, Deserialize, Serialize)]
pub(crate) struct Transfer {
    pub down: u64,
    pub up: u64,
}

impl Transfer {
    pub fn since(self, previous: Self) -> Self {
        Self {
            down: self.down.checked_sub(previous.down).unwrap_or(self.down),
            up: self.up.checked_sub(previous.up).unwrap_or(self.up),
        }
    }
}

#[derive(Serialize)]
pub(crate) struct HistoryView {
    buckets: Vec<(u64, Transfer)>,
    warning: Option<String>,
}

pub(crate) struct History {
    buckets: BTreeMap<u64, Transfer>,
    last_attempt: Instant,
    dirty: bool,
    warning: Option<String>,
}

fn minute() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
        / 60
}

impl History {
    pub fn load(dir: &Path) -> Self {
        let loaded = fs::read(dir.join(FILE)).and_then(|data| {
            serde_json::from_slice::<BTreeMap<u64, Transfer>>(&data).map_err(io::Error::other)
        });
        let (buckets, warning) = match loaded {
            Ok(buckets) => (buckets, None),
            Err(error) if error.kind() == io::ErrorKind::NotFound => (BTreeMap::new(), None),
            Err(_) => (BTreeMap::new(), Some("既有流量记录无法读取。".into())),
        };
        Self {
            buckets,
            last_attempt: Instant::now(),
            dirty: false,
            warning,
        }
    }

    pub fn add(&mut self, delta: Transfer, dir: &Path) {
        if delta.down != 0 || delta.up != 0 {
            let now = minute();
            let current = self.buckets.entry(now).or_default();
            current.down = current.down.saturating_add(delta.down);
            current.up = current.up.saturating_add(delta.up);
            self.buckets
                .retain(|at, _| *at >= now.saturating_sub(RETAIN_MINUTES));
            self.dirty = true;
        }
        if self.last_attempt.elapsed() >= SAVE_INTERVAL {
            self.flush(dir);
        }
    }

    pub fn flush(&mut self, dir: &Path) {
        if !self.dirty {
            return;
        }
        self.last_attempt = Instant::now();
        let result = serde_json::to_vec(&self.buckets)
            .map_err(io::Error::other)
            .and_then(|bytes| write_atomic(&dir.join(FILE), &bytes));
        if result.is_ok() {
            self.dirty = false;
            self.warning = None;
        } else {
            self.warning = Some("本机流量记录暂时无法保存。".into());
        }
    }

    pub fn view(&self) -> HistoryView {
        let start = minute().saturating_sub(RETAIN_MINUTES);
        HistoryView {
            buckets: self
                .buckets
                .range(start..)
                .map(|(&at, &bytes)| (at, bytes))
                .collect(),
            warning: self.warning.clone(),
        }
    }
}
