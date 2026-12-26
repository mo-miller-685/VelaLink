use reqwest::{blocking::Client, redirect::Policy, Url};
use serde::Serialize;
use std::{io::Read, net::ToSocketAddrs, time::Duration};

const MAX_BODY: u64 = 2_000_000;

#[derive(Serialize)]
pub(crate) struct Download {
    content: String,
    title: Option<String>,
    usage: Option<String>,
}

fn allowed_url(url: &Url) -> bool {
    matches!(url.scheme(), "http" | "https")
        && url.host_str().is_some()
        && url.username().is_empty()
        && url.password().is_none()
}

pub(crate) fn download(address: &str) -> Result<Download, String> {
    let mut url = Url::parse(address.trim()).map_err(|_| "订阅链接格式无效。")?;
    if address.len() > 8192 || !allowed_url(&url) {
        return Err("请填写不含用户名或密码字段的 HTTP 或 HTTPS 订阅链接。".into());
    }
    url.set_fragment(None);
    let client = Client::builder()
        .no_proxy()
        .connect_timeout(Duration::from_secs(5))
        .timeout(Duration::from_secs(18))
        .redirect(Policy::custom(|attempt| {
            let insecure = attempt.url().scheme() == "http"
                && attempt.previous().iter().any(|url| url.scheme() == "https");
            if attempt.previous().len() >= 5 || insecure || !allowed_url(attempt.url()) {
                attempt.error("unsupported subscription redirect")
            } else {
                attempt.follow()
            }
        }))
        .user_agent("mihomo/1.19.34")
        .build()
        .map_err(|_| "无法初始化订阅下载。")?;
    let response = client
        .get(url)
        .header(
            reqwest::header::ACCEPT,
            "text/yaml, application/yaml, application/json, text/plain, */*",
        )
        .send()
        .map_err(|error| {
            if error.is_timeout() {
                "下载订阅超时，请检查连接后重试。"
            } else {
                "无法连接订阅服务器，请检查网络和链接。"
            }
        })?;
    if !response.status().is_success() {
        return Err(format!(
            "订阅服务器返回 HTTP {}。",
            response.status().as_u16()
        ));
    }
    if response
        .content_length()
        .is_some_and(|length| length > MAX_BODY)
    {
        return Err("订阅内容超过 2 MB。".into());
    }
    let header = |name: &str| {
        let value = response.headers().get(name)?.to_str().ok()?.trim();
        (!value.is_empty() && value.len() <= 1024).then(|| value.to_string())
    };
    let title = header("profile-title");
    let usage = header("subscription-userinfo");
    let is_html = response
        .headers()
        .get(reqwest::header::CONTENT_TYPE)
        .and_then(|value| value.to_str().ok())
        .is_some_and(|mime| mime.to_ascii_lowercase().starts_with("text/html"));
    if is_html {
        return Err("链接返回的是网页。请使用订阅配置的下载链接。".into());
    }
    let mut bytes = Vec::new();
    response
        .take(MAX_BODY + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "订阅响应读取失败。")?;
    if bytes.len() as u64 > MAX_BODY {
        return Err("订阅内容超过 2 MB。".into());
    }
    let content = String::from_utf8(bytes).map_err(|_| "订阅格式无法读取，需要 UTF-8 配置。")?;
    if content.trim().is_empty() {
        return Err("订阅服务器返回了空内容。".into());
    }
    Ok(Download {
        content,
        title,
        usage,
    })
}

pub(crate) fn has_ipv6(host: String) -> Option<bool> {
    if host.is_empty() || host.len() > 253 {
        return None;
    }
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let available = (host.as_str(), 443)
            .to_socket_addrs()
            .ok()
            .and_then(|addresses| {
                let addresses: Vec<_> = addresses.collect();
                (!addresses.is_empty()).then(|| {
                    addresses.iter().any(|address| {
                matches!(address.ip(), std::net::IpAddr::V6(ip) if ip.to_ipv4_mapped().is_none())
            })
                })
            });
        let _ = tx.send(available);
    });
    rx.recv_timeout(Duration::from_secs(4)).ok().flatten()
}
