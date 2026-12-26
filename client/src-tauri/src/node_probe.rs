use super::{locate_core, spawn_core, stop_child, windows, CoreApi, RoutingMode, IPV4_PROBE};
use serde_json::{json, Value};
use std::{
    fs,
    path::Path,
    process::Command,
    sync::Mutex,
    thread,
    time::{Duration, Instant},
};
use tauri::AppHandle;

static PROBE_LOCK: Mutex<()> = Mutex::new(());
const MAX_BATCH: usize = 16;
const CONCURRENCY: usize = 4;
const PROXY_DELAY_TARGET: &str = "https://www.gstatic.com/generate_204";

pub(super) fn delays(
    app: &AppHandle,
    dir: &Path,
    mut outbounds: Vec<Value>,
    bind_physical: bool,
    mode: RoutingMode,
) -> Result<Vec<Option<u64>>, String> {
    if outbounds.is_empty() || outbounds.len() > MAX_BATCH {
        return Err("测速批次的节点数量无效。".into());
    }
    let _lock = PROBE_LOCK.try_lock().map_err(|_| "已有测速正在运行。")?;
    let mut names = Vec::with_capacity(outbounds.len());
    for (index, outbound) in outbounds.iter_mut().enumerate() {
        if !matches!(
            outbound.get("type").and_then(Value::as_str),
            Some("vless" | "vmess")
        ) {
            return Err("测速节点的协议无效。".into());
        }
        let name = format!("probe-{index}");
        outbound["name"] = json!(name);
        names.push(name);
    }
    let api = CoreApi::new()?;
    let path = locate_core(app)?;
    let home = dir.join("node-probe").join(mode.directory());
    fs::create_dir_all(&home).map_err(|_| "无法准备测速核心目录。")?;
    let dns = json!([
        "https://223.5.5.5/dns-query#DIRECT",
        "https://[2606:4700:4700::1111]/dns-query#DIRECT"
    ]);
    let mut config = json!({
        "allow-lan": false,
        "mode": "rule",
        "log-level": "silent",
        "ipv6": true,
        "external-controller": format!("127.0.0.1:{}", api.port),
        "secret": api.secret,
        "dns": {
            "enable": true,
            "ipv6": true,
            "default-nameserver": ["223.5.5.5", "2606:4700:4700::1111"],
            "nameserver": dns,
            "proxy-server-nameserver": dns,
        },
        "proxies": outbounds,
        "rules": ["MATCH,REJECT"],
    });
    let ipv6_only = mode == RoutingMode::Ipv6Split;
    if bind_physical {
        config["interface-name"] = json!(physical_interface(ipv6_only)?);
    }
    let (target, status) = if ipv6_only {
        (IPV4_PROBE, "200")
    } else {
        (PROXY_DELAY_TARGET, "204")
    };
    let bytes = serde_json::to_vec(&config).map_err(|_| "无法生成测速配置。")?;
    let (mut child, job) = spawn_core(&path, &home, &bytes, false)?;
    let result = (|| {
        let deadline = Instant::now() + Duration::from_secs(6);
        while api.get("/version").is_err() {
            if Instant::now() >= deadline || !matches!(child.try_wait(), Ok(None)) {
                return Err("测速核心未能启动。".into());
            }
            thread::sleep(Duration::from_millis(90));
        }
        let mut results = Vec::with_capacity(names.len());
        for batch in names.chunks(CONCURRENCY) {
            thread::scope(|scope| {
                let workers: Vec<_> = batch
                    .iter()
                    .map(|name| {
                        let api = &api;
                        scope.spawn(move || {
                            let delay = api.measure_delay(name, target, status, 6500);
                            if delay.is_err() && !ipv6_only {
                                return api.measure_delay(name, IPV4_PROBE, "200", 4500).ok();
                            }
                            delay.ok()
                        })
                    })
                    .collect();
                results.extend(
                    workers
                        .into_iter()
                        .map(|worker| worker.join().ok().flatten()),
                );
            });
        }
        Ok(results)
    })();
    drop(job);
    let _ = stop_child(&mut child);
    result
}

fn physical_interface(ipv6_only: bool) -> Result<String, String> {
    let prefix = if ipv6_only {
        "::/0"
    } else {
        "0.0.0.0/0','::/0"
    };
    let command = format!("[Console]::OutputEncoding = [Text.Encoding]::UTF8; Get-NetRoute -DestinationPrefix '{prefix}' -ErrorAction SilentlyContinue | Where-Object {{ $_.InterfaceAlias -notlike 'VelaLink*' }} | Sort-Object RouteMetric | Select-Object -First 1 -ExpandProperty InterfaceAlias");
    let output = windows::hidden(&mut Command::new("powershell.exe"))
        .args([
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-Command",
            &command,
        ])
        .output()
        .map_err(|_| "无法读取 Windows 默认网络接口。")?;
    let name = String::from_utf8_lossy(&output.stdout).trim().to_owned();
    if !output.status.success() || name.is_empty() || name.contains(['\r', '\n']) {
        return Err("未找到 TUN 之外的默认网络接口。".into());
    }
    Ok(name)
}
