use std::{
    fs::{self, File, TryLockError},
    io::Write,
    net::{Ipv4Addr, Ipv6Addr, TcpListener, TcpStream},
    os::windows::io::OwnedHandle,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::Mutex,
    thread,
    time::{Duration, Instant},
};

use reqwest::{blocking::Client, Method};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tauri::{AppHandle, Manager, RunEvent};

mod node_probe;
mod subscription;
mod traffic;
mod windows;
use traffic::{History, HistoryView, Transfer};

const MIXED_PORT: u16 = 17890;
const IPV4_PROBE: &str = "https://ipv4.icanhazip.com/";
const IPV6_PROBE: &str = "https://ipv6.icanhazip.com/";
const RELAY: &str = "VelaLink Relay";

#[derive(Clone, Copy, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "kebab-case")]
enum Mode {
    Tun,
    SystemProxy,
}

#[derive(Clone, Copy, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "kebab-case")]
enum RoutingMode {
    #[default]
    Ipv6Split,
    Proxy,
}

impl RoutingMode {
    fn directory(self) -> &'static str {
        match self {
            Self::Ipv6Split => "ipv6-split",
            Self::Proxy => "proxy",
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct CoreStatus {
    running: bool,
    version: String,
    elevated: bool,
    mode: Option<Mode>,
    routing_mode: Option<RoutingMode>,
    app_rules_key: Option<String>,
    error: Option<String>,
}

#[derive(Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct StartRequest {
    config: Value,
    mode: Mode,
    #[serde(default)]
    routing_mode: RoutingMode,
    app_rules_key: Option<String>,
}

#[derive(Clone)]
struct CoreApi {
    client: Client,
    port: u16,
    secret: String,
}

impl CoreApi {
    fn new() -> Result<Self, String> {
        let port = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))
            .and_then(|listener| listener.local_addr())
            .map_err(|e| format!("无法分配核心控制端口：{e}"))?
            .port();
        let client = Client::builder()
            .no_proxy()
            .connect_timeout(Duration::from_millis(500))
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .map_err(|_| "无法初始化核心 API。")?;
        Ok(Self {
            client,
            port,
            secret: uuid::Uuid::new_v4().to_string(),
        })
    }

    fn request(
        &self,
        method: Method,
        path: &str,
        payload: Option<Value>,
        timeout: Duration,
    ) -> Result<Value, String> {
        let mut request = self
            .client
            .request(method, format!("http://127.0.0.1:{}{path}", self.port))
            .bearer_auth(&self.secret)
            .timeout(timeout);
        if let Some(payload) = payload {
            request = request.json(&payload);
        }
        let response = request
            .send()
            .map_err(|_| "核心 API 未响应。".to_string())?;
        if response.status() == reqwest::StatusCode::NO_CONTENT {
            return Ok(Value::Null);
        }
        if !response.status().is_success() {
            return Err(format!(
                "核心 API 返回 HTTP {}。",
                response.status().as_u16()
            ));
        }
        response
            .json()
            .map_err(|_| "核心 API 返回了无效的数据。".into())
    }

    fn get(&self, path: &str) -> Result<Value, String> {
        self.request(Method::GET, path, None, Duration::from_secs(2))
    }

    fn measure_delay(
        &self,
        name: &str,
        target: &str,
        expected: &str,
        timeout_ms: u64,
    ) -> Result<u64, String> {
        let mut url = reqwest::Url::parse(&format!("http://127.0.0.1:{}", self.port))
            .map_err(|_| "无法定位 mihomo API。")?;
        url.path_segments_mut()
            .map_err(|_| "无法定位 mihomo API。")?
            .extend(["proxies", name, "delay"]);
        url.query_pairs_mut().extend_pairs([
            ("url", target),
            ("timeout", &timeout_ms.to_string()),
            ("expected", expected),
        ]);
        let response = self
            .client
            .get(url)
            .bearer_auth(&self.secret)
            .timeout(Duration::from_millis(timeout_ms + 1500))
            .send()
            .map_err(|_| "无法联系本机 mihomo API。")?;
        if !response.status().is_success() {
            return Err("节点检测目标未响应。".into());
        }
        response
            .json::<Value>()
            .ok()
            .and_then(|value| value["delay"].as_u64())
            .ok_or("未收到节点延迟结果。".into())
    }
}

struct Core {
    child: Child,
    _job: OwnedHandle,
    api: CoreApi,
    request: StartRequest,
    snapshot: Result<Option<Value>, String>,
    last_sample: Option<(Instant, Transfer)>,
}

struct PreparedCore {
    path: PathBuf,
    home: PathBuf,
    api: CoreApi,
    config: Vec<u8>,
}

impl Core {
    fn sample(&mut self, timeout: Duration) -> Transfer {
        let result = self.api.request(Method::GET, "/connections", None, timeout)
            .and_then(|mut data| {
                let down = data["downloadTotal"].as_u64().ok_or("未收到下载计数。")?;
                let up = data["uploadTotal"].as_u64().ok_or("未收到上传计数。")?;
                let now = Instant::now();
                let total = Transfer { down, up };
                let delta = total.since(self.last_sample.map(|(_, bytes)| bytes).unwrap_or_default());
                let speed = self.last_sample.map(|(previous, _)| {
                    let duration = now.duration_since(previous).as_secs_f64().max(0.001);
                    json!({ "down": delta.down as f64 / duration, "up": delta.up as f64 / duration })
                });
                self.last_sample = Some((now, total));
                data["speed"] = json!(speed);
                Ok((data, delta))
            });
        match result {
            Ok((data, delta)) => {
                self.snapshot = Ok(Some(data));
                delta
            }
            Err(error) => {
                self.snapshot = Err(error);
                Transfer::default()
            }
        }
    }
}

struct Engine {
    core: Option<Core>,
    watchdog: Option<Child>,
    version: String,
    error: Option<String>,
    history: History,
}

struct Desktop {
    engine: Mutex<Engine>,
    dir: PathBuf,
    _instance: File,
}

impl Desktop {
    fn status(&self) -> Result<CoreStatus, String> {
        let mut engine = self.engine.lock().map_err(|_| "核心状态不可用。")?;
        engine.reap(&self.dir);
        Ok(engine.status())
    }
}

impl Engine {
    fn status(&self) -> CoreStatus {
        CoreStatus {
            running: self.core.is_some(),
            version: self.version.clone(),
            elevated: windows::is_elevated(),
            mode: self.core.as_ref().map(|core| core.request.mode),
            routing_mode: self.core.as_ref().map(|core| core.request.routing_mode),
            app_rules_key: self
                .core
                .as_ref()
                .and_then(|core| core.request.app_rules_key.clone()),
            error: self.error.clone(),
        }
    }

    fn reap(&mut self, dir: &Path) {
        if self
            .core
            .as_mut()
            .is_some_and(|core| matches!(core.child.try_wait(), Ok(Some(_)) | Err(_)))
        {
            let reason = "mihomo 意外退出。";
            self.error = Some(match self.stop(dir) {
                Ok(()) => reason.into(),
                Err(error) => format!("{reason} {error}"),
            });
        }
    }

    fn stop(&mut self, dir: &Path) -> Result<(), String> {
        let mut errors = Vec::new();
        if let Some(mut core) = self.core.take() {
            if matches!(core.child.try_wait(), Ok(None)) {
                self.history
                    .add(core.sample(Duration::from_millis(500)), dir);
            }
            if core.request.mode == Mode::Tun && matches!(core.child.try_wait(), Ok(None)) {
                if core
                    .api
                    .request(
                        Method::PATCH,
                        "/configs",
                        Some(json!({"tun":{"enable":false}})),
                        Duration::from_secs(3),
                    )
                    .is_err()
                {
                    errors.push("核心未确认 TUN 关闭，请检查 Windows 网络接口。".to_string());
                }
            }
            drop(core._job);
            if let Err(e) = stop_child(&mut core.child) {
                errors.push(format!("无法确认核心已停止：{e}"));
            }
        }
        if let Err(e) = windows::restore_system_proxy(dir) {
            errors.push(format!("无法恢复 Windows 系统代理：{e}"));
        }
        self.history.flush(dir);
        if errors.is_empty() {
            Ok(())
        } else {
            Err(errors.join(" "))
        }
    }

    fn apply(
        &mut self,
        app: &AppHandle,
        dir: &Path,
        request: StartRequest,
    ) -> Result<CoreStatus, String> {
        self.reap(dir);
        if self.core.is_some() {
            return Err("请先停止连接，再应用新的节点或规则。".into());
        }
        let prepared = Self::prepare(app, dir, &request)?;
        self.launch(dir, request, prepared)
    }

    fn switch(
        &mut self,
        app: &AppHandle,
        dir: &Path,
        request: StartRequest,
        preferences: Value,
    ) -> Result<CoreStatus, String> {
        self.reap(dir);
        let previous = self
            .core
            .as_ref()
            .ok_or("当前连接已停止，请重试。")
            .map(|core| core.request.clone())?;
        let prepared = Self::prepare(app, dir, &request)?;
        let result = self
            .stop(dir)
            .and_then(|()| self.launch(dir, request, prepared))
            .and_then(|status| windows::save_preferences(dir, &preferences).map(|()| status));
        let error = match result {
            Ok(status) => return Ok(status),
            Err(error) => error,
        };
        let restored = self.stop(dir).and_then(|()| self.apply(app, dir, previous));
        Err(match restored {
            Ok(_) => format!("切换失败，已恢复原连接。{error}"),
            Err(rollback) => format!("切换失败，无法恢复原连接。{error} {rollback}"),
        })
    }

    fn prepare(
        app: &AppHandle,
        dir: &Path,
        request: &StartRequest,
    ) -> Result<PreparedCore, String> {
        if request.routing_mode == RoutingMode::Ipv6Split && request.mode != Mode::Tun {
            return Err("IPv6 分流必须使用 IPv4 TUN 接入。".into());
        }
        if request.mode == Mode::Tun && !windows::is_elevated() {
            return Err("TUN 需要管理员权限。可在设置中以管理员身份重新打开。".into());
        }
        let api = CoreApi::new()?;
        let path = locate_core(app)?;
        let home = dir.join("mihomo").join(request.routing_mode.directory());
        fs::create_dir_all(&home).map_err(|e| format!("无法准备核心目录：{e}"))?;
        let mut config = request.config.clone();
        let object = config.as_object_mut().ok_or("核心配置必须是一个对象。")?;
        object.insert(
            "external-controller".into(),
            json!(format!("127.0.0.1:{}", api.port)),
        );
        object.insert("secret".into(), json!(api.secret));
        object.insert("mixed-port".into(), json!(MIXED_PORT));
        let bytes = serde_json::to_vec(&config).map_err(|_| "无法序列化核心配置。")?;

        let (mut checker, _job) = spawn_core(&path, &home, &bytes, true)?;
        let deadline = Instant::now() + Duration::from_secs(8);
        loop {
            match checker.try_wait() {
                Ok(Some(status)) if status.success() => break,
                Ok(Some(_)) | Err(_) => {
                    return Err("mihomo 配置校验失败，请检查节点字段和应用路径。".into())
                }
                Ok(None) if Instant::now() >= deadline => {
                    return Err("mihomo 配置校验超时。".into())
                }
                Ok(None) => thread::sleep(Duration::from_millis(60)),
            }
        }

        Ok(PreparedCore {
            path,
            home,
            api,
            config: bytes,
        })
    }

    fn launch(
        &mut self,
        dir: &Path,
        request: StartRequest,
        prepared: PreparedCore,
    ) -> Result<CoreStatus, String> {
        self.error = None;
        let port_check = TcpListener::bind((Ipv4Addr::LOCALHOST, MIXED_PORT))
            .map_err(|_| format!("本地代理端口 {MIXED_PORT} 已被占用。"))?;
        drop(port_check);
        let mode = request.mode;
        let (child, job) = spawn_core(&prepared.path, &prepared.home, &prepared.config, false)?;
        self.core = Some(Core {
            child,
            _job: job,
            api: prepared.api,
            request,
            snapshot: Ok(None),
            last_sample: None,
        });
        let result = self.await_ready().and_then(|version| {
            if mode == Mode::SystemProxy {
                if !self
                    .watchdog
                    .as_mut()
                    .is_some_and(|child| matches!(child.try_wait(), Ok(None)))
                {
                    self.watchdog = Some(
                        windows::start_proxy_watchdog(dir)
                            .map_err(|e| format!("无法启动代理恢复程序：{e}"))?,
                    );
                }
                windows::set_system_proxy(dir, MIXED_PORT)
                    .map_err(|e| format!("无法启用 Windows 系统代理：{e}"))?;
            }
            Ok(version)
        });
        match result {
            Ok(version) => {
                self.version = version;
                Ok(self.status())
            }
            Err(error) => {
                let message = match self.stop(dir) {
                    Ok(()) => error,
                    Err(rollback) => format!("{error} {rollback}"),
                };
                self.error = Some(message.clone());
                Err(message)
            }
        }
    }

    fn await_ready(&mut self) -> Result<String, String> {
        let core = self.core.as_mut().ok_or("核心未启动。")?;
        let deadline = Instant::now() + Duration::from_secs(10);
        let mut api_ready = false;
        while Instant::now() < deadline {
            if !matches!(core.child.try_wait(), Ok(None)) {
                return Err("核心在启动期间退出。".into());
            }
            if let Ok(version) = core.api.get("/version") {
                api_ready = true;
                let config = core.api.get("/configs")?;
                let tun_active =
                    config.pointer("/tun/enable").and_then(Value::as_bool) == Some(true);
                let mixed_ready = TcpStream::connect_timeout(
                    &(Ipv4Addr::LOCALHOST, MIXED_PORT).into(),
                    Duration::from_millis(250),
                )
                .is_ok();
                if mixed_ready && (core.request.mode != Mode::Tun || tun_active) {
                    return Ok(version["version"].as_str().unwrap_or("mihomo").to_string());
                }
            }
            thread::sleep(Duration::from_millis(120));
        }
        if api_ready && core.request.mode == Mode::Tun {
            Err("mihomo API 已启动，但 TUN 未就绪，请检查 Windows 虚拟网卡。".into())
        } else {
            Err("mihomo 未能在超时前打开本地 API 和代理端口。".into())
        }
    }
}

fn stop_child(child: &mut Child) -> std::io::Result<()> {
    if child.try_wait()?.is_none() {
        let kill = child.kill();
        if let Err(error) = kill {
            if child.try_wait()?.is_none() {
                return Err(error);
            }
        }
        child.wait()?;
    }
    Ok(())
}

fn spawn_core(
    path: &Path,
    home: &Path,
    bytes: &[u8],
    check: bool,
) -> Result<(Child, OwnedHandle), String> {
    let mut command = Command::new(path);
    windows::hidden(&mut command)
        .args(["-f", "-", "-d"])
        .arg(home)
        .current_dir(path.parent().unwrap_or(home))
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    if check {
        command.arg("-t");
    }
    let mut child = command
        .spawn()
        .map_err(|e| format!("无法启动 mihomo：{e}"))?;
    let job = windows::guard_child(&child).map_err(|e| {
        let _ = stop_child(&mut child);
        format!("无法托管 mihomo 进程：{e}")
    })?;
    let result = child
        .stdin
        .take()
        .ok_or("无法传入核心配置。")?
        .write_all(bytes);
    if let Err(error) = result {
        drop(job);
        let _ = stop_child(&mut child);
        return Err(format!("无法传入核心配置：{error}"));
    }
    Ok((child, job))
}

fn locate_core(app: &AppHandle) -> Result<PathBuf, String> {
    let name = "mihomo-windows-amd64.exe";
    let mut candidates = Vec::new();
    if let Ok(dir) = app.path().resource_dir() {
        candidates.push(dir.join("core").join(name));
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("core").join(name));
        }
    }
    #[cfg(debug_assertions)]
    candidates.push(
        Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../third_party/mihomo/v1.19.34")
            .join(name),
    );
    candidates
        .into_iter()
        .find(|path| path.is_file())
        .ok_or("找不到随 VelaLink 提供的 mihomo。".into())
}

async fn background<T: Send + 'static>(
    work: impl FnOnce() -> Result<T, String> + Send + 'static,
) -> Result<T, String> {
    tauri::async_runtime::spawn_blocking(work)
        .await
        .map_err(|_| "客户端后台任务未完成。")?
}

#[tauri::command]
async fn core_status(app: AppHandle) -> Result<CoreStatus, String> {
    background(move || app.state::<Desktop>().status()).await
}

#[tauri::command]
async fn start_core(app: AppHandle, request: StartRequest) -> Result<CoreStatus, String> {
    background(move || {
        let desktop = app.state::<Desktop>();
        let mut engine = desktop.engine.lock().map_err(|_| "核心状态不可用。")?;
        engine.apply(&app, &desktop.dir, request)
    })
    .await
}

#[tauri::command]
async fn switch_core(
    app: AppHandle,
    request: StartRequest,
    preferences: Value,
) -> Result<CoreStatus, String> {
    background(move || {
        let desktop = app.state::<Desktop>();
        let mut engine = desktop.engine.lock().map_err(|_| "核心状态不可用。")?;
        engine.switch(&app, &desktop.dir, request, preferences)
    })
    .await
}

#[tauri::command]
async fn stop_core(app: AppHandle) -> Result<CoreStatus, String> {
    background(move || {
        let desktop = app.state::<Desktop>();
        let mut engine = desktop.engine.lock().map_err(|_| "核心状态不可用。")?;
        engine.stop(&desktop.dir)?;
        engine.error = None;
        Ok(engine.status())
    })
    .await
}

fn active_api(app: &AppHandle) -> Result<Option<CoreApi>, String> {
    let desktop = app.state::<Desktop>();
    let mut engine = desktop.engine.lock().map_err(|_| "核心状态不可用。")?;
    engine.reap(&desktop.dir);
    Ok(engine.core.as_ref().map(|core| core.api.clone()))
}

#[tauri::command]
async fn connections(app: AppHandle) -> Result<Option<Value>, String> {
    background(move || {
        let desktop = app.state::<Desktop>();
        let engine = desktop.engine.lock().map_err(|_| "核心状态不可用。")?;
        engine
            .core
            .as_ref()
            .map(|core| core.snapshot.clone())
            .unwrap_or(Ok(None))
    })
    .await
}

#[tauri::command]
async fn traffic_history(app: AppHandle) -> Result<HistoryView, String> {
    background(move || {
        let desktop = app.state::<Desktop>();
        let engine = desktop.engine.lock().map_err(|_| "流量统计暂时不可用。")?;
        Ok(engine.history.view())
    })
    .await
}

#[tauri::command]
async fn probe_relay(app: AppHandle, ipv6: Option<bool>) -> Result<u64, String> {
    background(move || {
        let api = active_api(&app)?.ok_or("请先建立连接。")?;
        let (target, family) = if ipv6 == Some(true) {
            (IPV6_PROBE, "IPv6")
        } else {
            (IPV4_PROBE, "IPv4")
        };
        api.measure_delay(RELAY, target, "200", 7000)
            .map_err(|error| format!("{family} 检测失败。{error}"))
    })
    .await
}

#[tauri::command]
async fn probe_native_ipv6() -> Result<u64, String> {
    background(|| {
        let client = Client::builder()
            .no_proxy()
            .timeout(Duration::from_secs(8))
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .map_err(|_| "无法初始化直连检测。")?;
        let start = Instant::now();
        let body = client
            .get(IPV6_PROBE)
            .send()
            .and_then(|r| r.error_for_status())
            .and_then(|r| r.text())
            .map_err(|_| "本机 IPv6 直连检测未通过。")?;
        body.trim()
            .parse::<Ipv6Addr>()
            .map_err(|_| "本机直连未返回公网 IPv6 地址。")?;
        Ok(start.elapsed().as_millis() as u64)
    })
    .await
}

#[tauri::command]
async fn test_node_delays(
    app: AppHandle,
    outbounds: Vec<Value>,
    routing_mode: RoutingMode,
) -> Result<Vec<Option<u64>>, String> {
    background(move || {
        let desktop = app.state::<Desktop>();
        let bound = desktop.status()?.mode == Some(Mode::Tun);
        node_probe::delays(&app, &desktop.dir, outbounds, bound, routing_mode)
    })
    .await
}

#[tauri::command]
async fn close_connection(app: AppHandle, id: String) -> Result<(), String> {
    background(move || {
        let id = uuid::Uuid::parse_str(&id).map_err(|_| "连接编号无效。")?;
        let api = active_api(&app)?.ok_or("当前连接已结束。")?;
        api.request(
            Method::DELETE,
            &format!("/connections/{id}"),
            None,
            Duration::from_secs(3),
        )
        .map(|_| ())
    })
    .await
}

#[tauri::command]
async fn load_preferences(app: AppHandle) -> Result<Option<Value>, String> {
    background(move || windows::load_preferences(&app.state::<Desktop>().dir)).await
}

#[tauri::command]
async fn fetch_subscription(url: String) -> Result<subscription::Download, String> {
    background(move || subscription::download(&url)).await
}

#[tauri::command]
async fn check_line_ipv6(host: String) -> Result<Option<bool>, String> {
    background(move || Ok(subscription::has_ipv6(host))).await
}

#[tauri::command]
async fn save_preferences(app: AppHandle, preferences: Value) -> Result<(), String> {
    background(move || windows::save_preferences(&app.state::<Desktop>().dir, &preferences)).await
}

#[tauri::command]
async fn relaunch_elevated(app: AppHandle) -> Result<(), String> {
    background(move || {
        let desktop = app.state::<Desktop>();
        let engine = desktop.engine.lock().map_err(|_| "核心状态不可用。")?;
        if engine.core.is_some() {
            return Err("请先断开连接。".into());
        }
        windows::request_elevation()?;
        drop(engine);
        app.exit(0);
        Ok(())
    })
    .await
}

#[tauri::command]
async fn detect_apps() -> Result<Vec<Value>, String> {
    background(|| {
        let script = r#"$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$apps = @(Get-Process | ForEach-Object {
    try { $path = $_.Path } catch { $path = $null }
    if ($path) {
        $name = [IO.Path]::GetFileName($path)
        [PSCustomObject]@{ id=$path.ToLowerInvariant(); name=$_.ProcessName; processName=$name; path=$path; policy='default' }
    }
} | Sort-Object path -Unique)
ConvertTo-Json -InputObject $apps -Compress"#;
        let output = windows::hidden(&mut Command::new("powershell.exe"))
            .args(["-NoProfile", "-NonInteractive", "-Command", script]).output()
            .map_err(|e| format!("无法扫描 Windows 进程：{e}"))?;
        if !output.status.success() {
            return Err("Windows 进程扫描失败。".into());
        }
        serde_json::from_slice(&output.stdout).map_err(|_| "无法读取 Windows 进程列表。".into())
    }).await
}

fn setup(app: &mut tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    let dir = app.path().app_data_dir()?;
    fs::create_dir_all(&dir)?;
    let instance = windows::instance_lock(&dir)?;
    let deadline = Instant::now() + Duration::from_secs(4);
    loop {
        match instance.try_lock() {
            Ok(()) => break,
            Err(TryLockError::WouldBlock) if Instant::now() < deadline => {
                thread::sleep(Duration::from_millis(100))
            }
            Err(error) => return Err(error.into()),
        }
    }
    let error = windows::restore_system_proxy(&dir)
        .err()
        .map(|e| format!("未能恢复上次的 Windows 代理设置：{e}"));
    let version = locate_core(app.handle())
        .ok()
        .and_then(|path| {
            let output = windows::hidden(&mut Command::new(path))
                .arg("-v")
                .output()
                .ok()?;
            output.status.success().then(|| {
                String::from_utf8_lossy(&output.stdout)
                    .lines()
                    .next()
                    .unwrap_or("mihomo")
                    .to_string()
            })
        })
        .unwrap_or_else(|| "未找到 mihomo".into());
    let history = History::load(&dir);
    app.manage(Desktop {
        engine: Mutex::new(Engine {
            core: None,
            watchdog: None,
            version,
            error,
            history,
        }),
        dir,
        _instance: instance,
    });
    let handle = app.handle().clone();
    thread::spawn(move || loop {
        thread::sleep(Duration::from_secs(1));
        let desktop = handle.state::<Desktop>();
        if let Ok(mut engine) = desktop.engine.try_lock() {
            engine.reap(&desktop.dir);
            if let Some(core) = engine.core.as_mut() {
                let delta = core.sample(Duration::from_millis(750));
                engine.history.add(delta, &desktop.dir);
            }
        };
    });
    Ok(())
}

pub fn run() {
    let mut args = std::env::args_os().skip(1);
    if args.next().as_deref() == Some(std::ffi::OsStr::new("--restore-proxy-after-exit")) {
        if let Some(dir) = args.next() {
            windows::run_proxy_watchdog(Path::new(&dir));
        }
        return;
    }
    let app = tauri::Builder::default()
        .setup(setup)
        .invoke_handler(tauri::generate_handler![
            core_status,
            start_core,
            switch_core,
            stop_core,
            connections,
            traffic_history,
            probe_relay,
            probe_native_ipv6,
            test_node_delays,
            close_connection,
            load_preferences,
            fetch_subscription,
            check_line_ipv6,
            save_preferences,
            relaunch_elevated,
            detect_apps
        ])
        .build(tauri::generate_context!());
    if let Ok(app) = app {
        app.run(|handle, event| {
            if matches!(event, RunEvent::ExitRequested { .. } | RunEvent::Exit) {
                if let Some(desktop) = handle.try_state::<Desktop>() {
                    if let Ok(mut engine) = desktop.engine.lock() {
                        let _ = engine.stop(&desktop.dir);
                    }
                }
            }
        });
    }
}
