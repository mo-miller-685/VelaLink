use serde::{Deserialize, Serialize};
use std::{
    fs::{self, File},
    io,
    os::windows::{
        ffi::OsStrExt,
        io::{AsRawHandle, FromRawHandle, OwnedHandle},
        process::CommandExt,
    },
    path::Path,
    process::{Child, Command, Stdio},
    ptr::{null, null_mut},
};
use windows_sys::Win32::{
    Foundation::LocalFree,
    Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    },
    System::{
        JobObjects::{
            AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation,
            SetInformationJobObject, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
            JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
        },
        Threading::CREATE_NO_WINDOW,
    },
    UI::{
        Shell::{IsUserAnAdmin, ShellExecuteW},
        WindowsAndMessaging::SW_SHOWNORMAL,
    },
};
use winreg::{
    enums::{HKEY_CURRENT_USER, KEY_QUERY_VALUE, KEY_SET_VALUE},
    RegKey,
};

const INTERNET_SETTINGS: &str = r"Software\Microsoft\Windows\CurrentVersion\Internet Settings";
const PROXY_BACKUP: &str = "system-proxy-backup.json";

pub fn hidden(command: &mut Command) -> &mut Command {
    command.creation_flags(CREATE_NO_WINDOW)
}

pub fn guard_child(child: &Child) -> io::Result<OwnedHandle> {
    let job = unsafe { CreateJobObjectW(null(), null()) };
    if job.is_null() {
        return Err(io::Error::last_os_error());
    }
    let owned = unsafe { OwnedHandle::from_raw_handle(job) };
    let mut limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if unsafe {
        SetInformationJobObject(
            job,
            JobObjectExtendedLimitInformation,
            (&limits as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(),
            size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
        )
    } == 0
        || unsafe { AssignProcessToJobObject(job, child.as_raw_handle()) } == 0
    {
        return Err(io::Error::last_os_error());
    }
    Ok(owned)
}

pub fn is_elevated() -> bool {
    unsafe { IsUserAnAdmin() != 0 }
}

pub fn request_elevation() -> Result<(), String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let wide: Vec<u16> = exe.as_os_str().encode_wide().chain(Some(0)).collect();
    let verb: Vec<u16> = "runas".encode_utf16().chain(Some(0)).collect();
    let result = unsafe {
        ShellExecuteW(
            null_mut(),
            verb.as_ptr(),
            wide.as_ptr(),
            null(),
            null(),
            SW_SHOWNORMAL,
        )
    };
    if result as isize <= 32 {
        return Err("未能以管理员身份重新打开 VelaLink，请检查 Windows 权限提示。".into());
    }
    Ok(())
}

fn protect_bytes(input: &[u8], encrypt: bool) -> io::Result<Vec<u8>> {
    let input = CRYPT_INTEGER_BLOB {
        cbData: u32::try_from(input.len()).map_err(io::Error::other)?,
        pbData: input.as_ptr().cast_mut(),
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: null_mut(),
    };
    let ok = unsafe {
        if encrypt {
            CryptProtectData(
                &input,
                null(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        } else {
            CryptUnprotectData(
                &input,
                null_mut(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        }
    };
    if ok == 0 {
        return Err(io::Error::last_os_error());
    }
    let bytes = unsafe {
        let data = std::slice::from_raw_parts(output.pbData, output.cbData as usize).to_vec();
        LocalFree(output.pbData.cast());
        data
    };
    Ok(bytes)
}

pub fn load_preferences(dir: &Path) -> Result<Option<serde_json::Value>, String> {
    let bytes = match fs::read(dir.join("preferences.dpapi")) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(format!("无法读取本机配置：{error}")),
    };
    let plain = protect_bytes(&bytes, false).map_err(|e| format!("无法解密本机配置：{e}"))?;
    serde_json::from_slice(&plain)
        .map(Some)
        .map_err(|_| "本机配置已损坏。".into())
}

pub fn save_preferences(dir: &Path, prefs: &serde_json::Value) -> Result<(), String> {
    let plain = serde_json::to_vec(prefs).map_err(|_| "无法保存本机配置。".to_string())?;
    if plain.len() > 4_000_000 {
        return Err("配置超过本机保管上限。".into());
    }
    let encrypted = protect_bytes(&plain, true).map_err(|e| format!("无法加密本机配置：{e}"))?;
    write_atomic(&dir.join("preferences.dpapi"), &encrypted)
        .map_err(|e| format!("无法保存本机配置：{e}"))
}

pub(crate) fn write_atomic(path: &Path, bytes: &[u8]) -> io::Result<()> {
    use std::io::Write;
    let temp = path.with_extension(uuid::Uuid::new_v4().to_string());
    let result = (|| {
        let mut file = File::create_new(&temp)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&temp, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

pub fn instance_lock(dir: &Path) -> io::Result<File> {
    File::options()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(dir.join("instance.lock"))
}

pub fn start_proxy_watchdog(dir: &Path) -> io::Result<Child> {
    hidden(&mut Command::new(std::env::current_exe()?))
        .arg("--restore-proxy-after-exit")
        .arg(dir)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
}

pub fn run_proxy_watchdog(dir: &Path) {
    if let Ok(lock) = instance_lock(dir) {
        if lock.lock().is_ok() {
            let _ = restore_system_proxy(dir);
        }
    }
}

#[derive(Serialize, Deserialize)]
struct ProxySnapshot {
    proxy_enable: Option<u32>,
    proxy_server: Option<String>,
    proxy_override: Option<String>,
}

fn registry_settings() -> io::Result<RegKey> {
    RegKey::predef(HKEY_CURRENT_USER)
        .open_subkey_with_flags(INTERNET_SETTINGS, KEY_QUERY_VALUE | KEY_SET_VALUE)
}

fn optional_setting<T: winreg::types::FromRegValue>(
    key: &RegKey,
    name: &str,
) -> io::Result<Option<T>> {
    match key.get_value(name) {
        Ok(value) => Ok(Some(value)),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e),
    }
}

fn restore_setting<T: winreg::types::ToRegValue>(
    key: &RegKey,
    name: &str,
    value: Option<T>,
) -> io::Result<()> {
    match value {
        Some(value) => key.set_value(name, &value),
        None => match key.delete_value(name) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
            other => other,
        },
    }
}

pub fn set_system_proxy(dir: &Path, port: u16) -> io::Result<()> {
    restore_system_proxy(dir)?;
    let key = registry_settings()?;
    let snapshot = ProxySnapshot {
        proxy_enable: optional_setting(&key, "ProxyEnable")?,
        proxy_server: optional_setting(&key, "ProxyServer")?,
        proxy_override: optional_setting(&key, "ProxyOverride")?,
    };
    write_atomic(&dir.join(PROXY_BACKUP), &serde_json::to_vec(&snapshot)?)?;
    key.set_value(
        "ProxyServer",
        &format!("http=127.0.0.1:{port};https=127.0.0.1:{port}"),
    )?;
    key.set_value("ProxyOverride", &"<local>;localhost;127.*;[::1]")?;
    key.set_value("ProxyEnable", &1u32)?;
    refresh_system_proxy();
    Ok(())
}

pub fn restore_system_proxy(dir: &Path) -> io::Result<()> {
    let path = dir.join(PROXY_BACKUP);
    let content = match fs::read(&path) {
        Ok(bytes) => bytes,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(e),
    };
    let snapshot: ProxySnapshot = serde_json::from_slice(&content)?;
    let key = registry_settings()?;
    restore_setting(&key, "ProxyServer", snapshot.proxy_server)?;
    restore_setting(&key, "ProxyOverride", snapshot.proxy_override)?;
    restore_setting(&key, "ProxyEnable", snapshot.proxy_enable)?;
    refresh_system_proxy();
    fs::remove_file(path)
}

fn refresh_system_proxy() {
    #[link(name = "wininet")]
    unsafe extern "system" {
        fn InternetSetOptionW(
            internet: isize,
            option: u32,
            buffer: *mut std::ffi::c_void,
            length: u32,
        ) -> i32;
    }
    unsafe {
        InternetSetOptionW(0, 39, null_mut(), 0);
        InternetSetOptionW(0, 37, null_mut(), 0);
    }
}
