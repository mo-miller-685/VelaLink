const $ = (id) => document.getElementById(id);
const main = document.querySelector("main");
const routeActions = document.querySelector(".route-actions");
const policies = ["规则", "全局", "直连"];
const policyDetails = [
  "按应用规则决定流量走向",
  "IPv4 和 IPv6 流量均使用所选节点",
  "接管流量后从本机网络直接连接",
];
let page = 0;
let subTitle = "";
let returnScroll = 0;
let sheetReturn = null;
let hostState = "";
let profile;
let profiles = [];
let family = 0;
let settings = { mtu: 1400, appDefault: "relay", apps: [], autoProbe: false };
let delays = {};
let routeCheck = "";
let verification = "";
let historyBuckets = [];
let candidate;
let busyAction = "";
let detailId = "";
let detailFlow = "";
let lastAutoProbe = 0;
let libraryKey = "";
let refreshIndex = -1;
const artCache = new Map();
let status = {
  id: "",
  phase: "idle",
  message: "",
  node: "",
  up: 0,
  down: 0,
  total: 0,
};
let policy = 0;
let importing = false;
let pendingToggle = false;
let samples = [];
let sampledAt = 0;
const tabScroll = [0, 0, 0, 0];

function esc(value) {
  return String(value ?? "").replace(
    /[&<>"']/g,
    (c) =>
      ({
        "&": "&amp;",
        "<": "&lt;",
        ">": "&gt;",
        '"': "&quot;",
        "'": "&#39;",
      })[c],
  );
}

function active() {
  return ["starting", "connected", "stopping"].includes(status.phase);
}

function displayPhase() {
  if (status.phase === "connected") return verification || "verifying";
  if (status.phase === "failed" && status.stopFailed) return "stopFailed";
  return status.phase;
}

function phaseLabel() {
  const labels = {
    idle: "未连接",
    starting: "正在连接",
    verifying: "正在验证连接",
    verified: "已连接",
    unverified: "连接未验证",
    stopping: "正在断开",
    stopFailed: "VPN 未能停止",
    failed: "连接失败",
  };
  return labels[displayPhase()] || "未连接";
}

function selectedNode() {
  return profile?.nodes[profile.selected] || "";
}

function native(action, value = "") {
  if (!window.VelaNative) {
    vpnResult(action, "请在鸿蒙应用内操作");
    return;
  }
  if (busyAction && action !== "discard") return;
  if (action === "refresh") refreshIndex = profiles.findIndex((item) => item.id === value);
  if (action !== "discard" && action !== "routeCheck") busyAction = action;
  if (action === "probe" || action === "routeCheck") {
    const label = $("probeFeedback");
    if (label) label.textContent = "正在检测…";
  }
  if (action === "refresh") {
    const button = $("refreshProfile");
    if (button) {
      button.disabled = true;
      button.textContent = "刷新中…";
    }
  }
  window.VelaNative.vpn(action, typeof value === "string" ? value : JSON.stringify(value));
}

function applyVpnView(view) {
  const previous = status;
  const oldVerification = verification;
  const oldCheck = routeCheck;
  const nextKey = JSON.stringify([view.profiles, view.family, view.policy, view.settings?.apps, view.delays]);
  const profileChanged = libraryKey !== nextKey ||
    profile?.id !== view.profile?.id ||
    profile?.selected !== view.profile?.selected;
  profile = view.profile;
  profiles = view.profiles ?? (profile ? [profile] : []);
  family = view.family ?? 0;
  policy = view.policy ?? 0;
  settings = view.settings ?? settings;
  candidate = view.candidate;
  delays = view.delays ?? {};
  routeCheck = view.routeCheck ?? "";
  verification = view.verification ?? "verifying";
  historyBuckets = view.history ?? [];
  libraryKey = nextKey;
  status = view.status;
  if (previous.id !== status.id) {
    samples = [];
    sampledAt = 0;
  }
  if (status.phase === "connected" && status.at !== sampledAt) {
    sampledAt = status.at;
    samples.push({ up: status.up, down: status.down });
    if (samples.length > 24) samples.shift();
  }
  state = displayPhase();
  if (
    profileChanged ||
    previous.phase !== status.phase ||
    previous.message !== status.message ||
    previous.needsStop !== status.needsStop ||
    previous.stopFailed !== status.stopFailed ||
    oldVerification !== verification
  )
    render();
  else renderTraffic();
  if (subTitle === "活动连接" || subTitle === "连接详情") drawSecondary(true);
  if (subTitle === "网络诊断" && (oldCheck !== routeCheck || oldVerification !== verification)) drawSecondary();
  if (settings.autoProbe && profile && !busyAction && !subTitle && !$("sheet").open &&
    ["idle", "connected"].includes(status.phase) && Date.now() - lastAutoProbe >= 600000) {
    lastAutoProbe = Date.now();
    native("probe", { id: profile.id, index: profile.selected });
  }
}

function vpnResult(action, error) {
  if (busyAction === action) busyAction = "";
  if (action === "toggle") pendingToggle = false;
  if (action === "import") {
    importing = false;
    if (subTitle === "导入配置") {
      if (error) {
        $("importError").textContent = error;
        sizeImport();
      } else {
        showSecondary("配置预览", false);
      }
    }
  }
  if (!error) {
    if (action === "select" || action === "family" || action === "policy") $("sheet").close();
    if (action === "confirm") backPage();
    if (action === "refresh" || action === "rename" || action === "move" || action === "remove" ||
      action === "apps" || action === "probe" || action === "close" || action === "routeCheck") {
      if ($("sheet").open && action === "probe") {
        if (subTitle !== "节点搜索") openNodes();
      } else if (subTitle) {
        if ((action === "refresh" || action === "remove") && subTitle === "配置详情" && !profiles.some((item) => item.id === detailId)) {
          if (action === "refresh" && profiles[refreshIndex]) {
            detailId = profiles[refreshIndex].id;
            history.replaceState({ vela: subTitle, detail: detailId }, "");
          }
          else backPage();
        }
        drawSecondary();
      }
    }
  }
  if (error && (action !== "import" || subTitle !== "导入配置")) {
    showSheet(
      "操作提示",
      '<p class="profile-note">' + esc(error) + "</p>",
      "完成",
    );
  }
  if (action === "refresh") refreshIndex = -1;
  if (error && (action === "probe" || action === "refresh") && subTitle) drawSecondary();
  renderHome();
}

function renderHome() {
  $("status").textContent = phaseLabel();
  const phase = displayPhase();
  const description = {
    starting: "正在建立系统隧道",
    verifying: "隧道已启动，正在检查当前线路",
    unverified: "当前线路未取得 HTTPS 响应，可以重新验证",
    stopping: "正在关闭系统 VPN",
  }[phase];
  $("loc").textContent =
    status.message || description ||
    (status.phase === "connected"
      ? status.node
      : active()
        ? "系统 VPN"
        : profile
          ? selectedNode()
          : policy === 2 && family === 0 ? "系统 VPN · 直接连接" : "请先导入配置");
  const stale = status.phase === "failed" && status.needsStop;
  $("connect").textContent = stale
    ? (phase === "stopFailed" ? "重试停止" : "停止 VPN")
    : {
        starting: "取消连接",
        connected: phase === "verified" ? "断开连接" : "停止 VPN",
        stopping: "正在断开",
        failed: "重试连接",
      }[status.phase] || "建立连接";
  $("connect").disabled = pendingToggle || status.phase === "stopping";
  $("p0").dataset.phase = phase;
  $("checkConnection").hidden = phase !== "unverified";
  $("checkConnection").disabled = !!busyAction;
  $("mode").innerHTML = '<small>' + (family ? "IPv6 分流" : "代理") + ' ⌄</small>';
  $("pol").textContent = family ? "应用分流" : policies[policy];
  $("policy").onclick = family ? () => showSecondary("应用分流") : openPolicy;
  $("quickName").textContent = selectedNode() || "未选择";
  $("quickProfile").textContent = profile?.title || "导入配置";
  $("quickLatency").textContent = latency(profile, selectedNode());
  if (selectedNode()) {
    const icon = $("quickNode").querySelector(".node-icon");
    if (icon.dataset.node !== selectedNode()) {
      icon.dataset.node = selectedNode();
      icon.innerHTML = city(selectedNode());
    }
  } else {
    const icon = $("quickNode").querySelector(".node-icon");
    icon.dataset.node = "";
    icon.innerHTML = "—";
  }
}

function latency(item, node, kind = "") {
  const value = delays[(kind ? kind + ":" : "") + item?.id + ":" + node];
  return value === undefined ? "—" : value > 0 ? (kind === "entry" ? "可解析" : value + " ms") : "未通过";
}

function traffic() {
  const max = Math.max(1, ...samples.map((x) => x.up + x.down));
  const bars = samples
    .map(
      (x) =>
        `<span class="bar"><i class="up" style="height:${(x.up / max) * 95}%"></i><i style="height:${(x.down / max) * 95}%"></i></span>`,
    )
    .join("");
  return `<div class="traffic"><div class="traffic-head"><h3>流量统计</h3><small>本次连接</small></div>
    <div class="total">${(status.total / 1e6).toFixed(2)} <small>MB</small></div>
    <small>${samples.length ? "最近 24 秒" : "连接后显示实时流量"}</small>
    ${samples.length ? `<div class="plot" aria-label="实时流量">${bars}</div><div class="legend"><span><i style="background:#3459df"></i>下载</span><span><i style="background:#b9c9f5"></i>上传</span></div>` : ""}
  </div>`;
}

function renderTraffic() {
  $("down").textContent = (status.down / 1e6).toFixed(2);
  $("up").textContent = (status.up / 1e6).toFixed(2);
  if (page === 0 && !subTitle) $("homeTraffic").innerHTML = traffic();
  if (page === 2 && !subTitle) {
    $("scenes").innerHTML =
      traffic() +
      '<h3 class="draft-heading">连接与用量</h3>' +
      link("活动连接", String(status.count ?? 0)) + link("用量统计", "最近 7 天") +
      '<h3 class="draft-heading">网络与应用</h3>' +
      link("应用分流", "") + link("网络诊断", "");
  }
}

function renderRoutes() {
  if (!profile) {
    $("profilesInline").innerHTML =
      '<div class="profile-heading"><small>当前配置</small></div>' +
      '<p class="profile-note">导入订阅、配置文件或 vela:// 链接以添加线路。</p>' +
      '<button class="detail-action" onclick="openImport()">导入配置</button>';
    return;
  }
  $("profilesInline").innerHTML =
    '<div class="profile-heading"><small>当前配置</small><small>' + profiles.length + ' 组配置</small></div>' +
    card(profile, true) + '<div class="backup-label">备用配置 <span>' + (profiles.length - 1) + ' 组</span></div>' +
    '<div class="reserve-stack">' + profiles.filter((item) => item.id !== profile.id).map((item) => card(item, false)).join("") + '</div>' +
    (profiles.length === 1 ? '<button class="line" onclick="openImport()">添加备用配置<span>›</span></button>' : "");
}

function card(item, front, preview = false) {
  const seed = (item.style ?? Math.max(0, profiles.indexOf(item))) % 40;
  if (!artCache.has(seed)) artCache.set(seed, generateArt(seed));
  const action = preview ? "" : `onclick="openDetail('${esc(item.id)}')"`;
  const tag = preview ? "div" : "button";
  const measured = delays[item.id + ":" + item.nodes[item.selected]];
  const count = item.nodes.length + (item.skipped ?? 0);
  return `<${tag} class="profile-card ${front ? "current-card" : "reserve-card"} ${preview ? "preview-card" : ""}" style="--tone:${palette(seed)[0]}" ${action}>
    <img class="card-art" alt="" src="${artCache.get(seed)}"><div class="wallet-title"><strong>${esc(item.title)}</strong><span>${preview ? esc(item.source) : front ? "使用中" : item.nodes.length + "/" + count + " 可用"}</span></div>
    <div class="card-body"><div class="node-stack">${item.nodes.slice(0, 4).map((name) => "<span>" + city(name) + "</span>").join("")}${item.nodes.length > 4 ? "<span>+" + (item.nodes.length - 4) + "</span>" : ""}</div>
    <div class="card-numbers"><div><strong>${item.nodes.length}<small> / ${count}</small></strong><small>可用节点</small></div><div><strong>${measured ? measured + "<small> ms</small>" : measured === 0 ? "超时" : "—"}</strong><small>参考延迟</small></div></div></div>
  </${tag}>`;
}

function link(name, detail = "") {
  return `<button class="line draft-row" onclick="showSecondary('${name}')"><span>${name}</span><span>${esc(detail)} ›</span></button>`;
}

function render() {
  renderHome();
  renderTraffic();
  if (page === 1 && !subTitle) renderRoutes();
  $("settings").innerHTML = '<h3 class="draft-heading">线路</h3>' + link("管理配置") + link("节点测速") +
    '<h3 class="draft-heading">网络</h3>' + link("应用分流") + link("TUN", "系统 VPN") + link("网络诊断") +
    '<h3 class="draft-heading">关于</h3>' + link("关于 VelaLink");
  for (let i = 0; i < 4; i++) $("p" + i).hidden = page !== i || !!subTitle;
  $("brandHeader").hidden = page !== 0 || !!subTitle;
  $("subPage").hidden = !subTitle;
  main.classList.toggle("secondary", !!subTitle);
  syncHost();
}

function selectTab(index) {
  if (
    !Number.isInteger(index) ||
    index < 0 ||
    index > 3 ||
    index === page ||
    subTitle ||
    $("sheet").open
  )
    return;
  tabScroll[page] = main.scrollTop;
  hideMenu();
  page = index;
  render();
  main.scrollTop = tabScroll[index];
  syncHost();
}

function syncHost() {
  const bridge = window.VelaNative;
  document.documentElement.classList.toggle("native-tabs", !!bridge);
  const primary = !$("sheet").open && !subTitle;
  const top =
    page === 1 && primary
      ? Math.round(routeActions.getBoundingClientRect().top)
      : -1;
  const detailTop = subTitle && !$("sheet").open
    ? Math.round(document.querySelector(".detail-top").getBoundingClientRect().top)
    : -1;
  const update = [
    page,
    primary,
    !primary || !$("profileMenu").hidden,
    Math.max(-1, top),
    Math.max(-1, detailTop),
    subTitle === "导入配置",
  ];
  if (bridge && update.join(",") !== hostState) {
    hostState = update.join(",");
    bridge.syncNavigation(...update);
  }
}

function showSheet(title, content, close = "取消") {
  sheetReturn = document.activeElement;
  $("sheetTitle").textContent = title;
  $("choices").innerHTML = content;
  $("closeSheet").textContent = close;
  if (!$("sheet").open) $("sheet").show();
  $("sheet").style.zIndex = 5;
  main.inert = true;
  $("closeSheet").focus();
  syncHost();
}

function openNodes() {
  if (!profile) {
    openImport();
    return;
  }
  showSheet(
    "切换节点",
    '<div class="profile-note">' + esc(profile.title) + '</div>' +
    profile.nodes.slice(0, 8)
      .map(
        (node, index) =>
          `<button class="mode-choice" onclick="pickNode('${profile.id}',${index})"><span class="node-inline">${city(node)}<span>${esc(node)}<small>${latency(profile, node)}</small></span></span><span class="check">${profile.selected === index ? "✓" : ""}</span></button>`,
      )
      .join("") + '<button class="sheet-close" onclick="openNodeSearch()">搜索与测速</button>',
  );
}

function pickNode(id, index) {
  native("select", { id, index });
}

function openPolicy() {
  showSheet(
    "代理模式",
    policies
      .map(
        (item, i) =>
        `<button class="mode-choice" onclick="native('policy',${i})"><span>${item}<small>${policyDetails[i]}</small></span><span class="check">${policy === i ? "✓" : ""}</span></button>`,
      )
      .join(""),
  );
}

function openMode() {
  showSheet("网络模式", ["代理", "IPv6 分流"].map((name, index) => {
    const description = index ? "原生 IPv6 直连，IPv4 经 IPv6 节点中转" : "接管 IPv4 和 IPv6，支持规则、全局和直连";
    return `<button class="mode-choice" onclick="native('family',${index})"><span>${name}<small>${description}</small></span><span class="check">${index === family ? "✓" : ""}</span></button>`;
  }).join(""));
}

function openImport(value = "") {
  hideMenu();
  showSecondary("导入配置");
  $("importUrl").value = value;
  sizeImport();
}

function importMarkup() {
  return `<div class="import-work"><h3>订阅链接</h3>
    <p class="profile-note">输入订阅地址，或粘贴 vela://、JSON、Clash YAML。</p>
    <div id="urlFlow" class="url-flow"><textarea id="importUrl" rows="1" placeholder="https://" aria-label="订阅链接或配置" oninput="sizeImport()"></textarea>
      <button id="urlSubmit" onclick="submitUrl()">读取配置</button></div>
    <p id="importError" role="status" class="profile-note"></p>
    <button class="file-entry" onclick="window.VelaNative?.chooseYaml()"><span><strong>本地配置文件</strong><small>选择 YAML、JSON 或 TXT</small></span><span>›</span></button></div>`;
}

function sizeImport() {
  const input = $("importUrl");
  if (!input) return;
  input.style.height = "44px";
  $("urlFlow").classList.toggle("expanded", input.scrollHeight > 46);
  input.style.height = Math.max(44, Math.min(input.scrollHeight, 260, window.innerHeight * 0.42)) + "px";
  $("urlSubmit").disabled = importing || !input.value.trim();
}

function submitUrl() {
  const value = $("importUrl").value.trim();
  if (!value || busyAction) return;
  importing = true;
  $("importError").textContent = "正在读取配置…";
  sizeImport();
  native("import", value);
}

function openScan() {
  hideMenu();
  window.VelaNative?.scan();
}

function onScanned(value) {
  if (
    typeof value === "string" &&
    value.length <= 8192 &&
    /^(https?:|vela:)\/\//i.test(value.trim())
  ) {
    openImport(value.trim());
  } else {
    openImport();
    $("importError").textContent = "二维码未包含订阅链接或 vela:// 配置";
  }
}

function hideMenu() {
  $("profileMenu").hidden = true;
  $("menuButton").setAttribute("aria-expanded", "false");
}

function toggleMenu() {
  const menu = $("profileMenu");
  menu.hidden = !menu.hidden;
  $("menuButton").setAttribute("aria-expanded", String(!menu.hidden));
  menu.innerHTML =
    '<button onclick="showSecondary(\'管理配置\')">管理配置</button><button onclick="showSecondary(\'配置顺序\')">配置顺序</button><button onclick="openImport()">导入配置</button>';
  syncHost();
}

function backPage() {
  if (subTitle && history.state?.vela) history.back();
}

function navigateBack() {
  if ($("sheet").open) $("sheet").close();
  else if (!$("profileMenu").hidden) hideMenu();
  else backPage();
  syncHost();
}

function shareDiagnostics() {
  window.VelaNative?.share(
    "diagnostics",
    `VelaLink · 诊断摘要\n${phaseLabel()}\n本次流量 ${(status.total / 1e6).toFixed(2)} MB`,
  );
}

function showSecondary(title, push = true) {
  hideMenu();
  if ($("sheet").open) $("sheet").close();
  if (title === subTitle && push) return;
  if (!subTitle) returnScroll = main.scrollTop;
  const entry = { vela: title, detail: detailId, flow: detailFlow };
  if (push) history.pushState(entry, "");
  else history.replaceState(entry, "");
  subTitle = title;
  drawSecondary();
  render();
  main.scrollTop = 0;
}

function openDetail(id) {
  detailId = id;
  showSecondary("配置详情");
}

function openNodeSearch() {
  if (!subTitle) detailId = profile?.id ?? "";
  showSecondary("节点搜索");
}

function row(label, value) {
  return `<div class="line draft-row"><span>${esc(label)}</span><span>${esc(value)}</span></div>`;
}

function nodeRows(item) {
  return item.nodes.map((name, index) => `<div class="node-row searchable" data-name="${esc(name.toLowerCase())}">
    <button class="node-inline node-select" onclick="pickNode('${item.id}',${index})">${city(name)}<span><strong>${esc(name)}</strong>
    <small>${item.id === profile?.id && item.selected === index ? "当前节点" : "选择节点"}</small></span></button>
    <button class="delay" aria-label="测试 ${esc(name)} 的延迟" onclick="native('probe',{id:'${item.id}',index:${index}})">${latency(item, name)}</button></div>`).join("");
}

function filterRows(value) {
  const search = value.trim().toLowerCase();
  const route = $("flowRoute")?.value ?? "";
  for (const item of $("subContent").querySelectorAll(".searchable")) {
    item.hidden = !item.dataset.name.includes(search) || (!!route && item.dataset.route !== route);
  }
}

function drawSecondary(live = false) {
  if (!subTitle) return;
  const root = $("subContent");
  if (live && !["活动连接", "连接详情"].includes(subTitle)) return;
  $("subTitle").textContent = subTitle;
  $("importScan").hidden = subTitle !== "导入配置";
  const item = profiles.find((entry) => entry.id === detailId);
  switch (subTitle) {
    case "导入配置":
      root.innerHTML = importMarkup();
      sizeImport();
      break;
    case "配置预览":
      if (!candidate) break;
      root.innerHTML = card(candidate, true, true) +
        `<label class="preview-row">配置名称<input id="draftName" maxlength="100" value="${esc(candidate.title)}"></label>` +
        row("配置来源", candidate.source) + row("节点", candidate.nodes.length + " 个") +
        (candidate.skipped ? row("已跳过", candidate.skipped + " 个") : "") +
        '<button class="line" onclick="showSheet(\'节点预览\',candidate.nodes.slice(0,100).map(n=>\'<p>\'+esc(n)+\'</p>\').join(\'\'),\'完成\')">节点预览<span>›</span></button>' +
        '<button class="detail-action" onclick="native(\'confirm\',$(\'draftName\').value)">添加配置</button>';
      break;
    case "管理配置":
    case "配置顺序":
      root.innerHTML = profiles.map((entry, index) => `<div class="mode-choice manage-row">
        <button onclick="openDetail('${entry.id}')"><span>${esc(entry.title)}<small>${entry.id === profile?.id ? "使用中" : "备用配置"}</small></span></button>
        ${subTitle === "配置顺序" ? `<div class="order-controls">
          <button ${index === 0 ? "disabled" : ""} onclick="native('move',{id:'${entry.id}',index:-1})">上移</button>
          <button ${index === profiles.length - 1 ? "disabled" : ""} onclick="native('move',{id:'${entry.id}',index:1})">下移</button></div>` :
          `<button onclick="confirmRemove('${entry.id}')">移除</button>`}</div>`).join("") +
        '<button class="detail-action" onclick="openImport()">导入配置</button>';
      break;
    case "配置详情":
      if (!item) break;
      root.innerHTML = card(item, true, true) +
        `<div class="profile-tools"><button onclick="pickNode('${item.id}',${item.selected})">使用配置</button>
        <button onclick="renameProfile('${item.id}')">重命名</button>
        ${item.source === "订阅" ? `<button id="refreshProfile" onclick="native('refresh','${item.id}')">刷新订阅</button>` : ""}</div>` +
        (item.quota ? row("订阅用量", bytes(item.used) + " / " + bytes(item.quota)) : "") +
        (item.expires ? row("到期时间", new Date(item.expires).toLocaleDateString()) : "") +
        (item.updatedAt ? row("更新时间", new Date(item.updatedAt).toLocaleString()) : "") +
        '<div class="node-group-title"><strong>节点</strong><button onclick="openNodeSearch()">搜索与测速 ›</button></div>' +
        nodeRows({ ...item, nodes: item.nodes.slice(0, 8) });
      break;
    case "节点搜索":
    case "节点测速": {
      const current = item ?? profile;
      const query = $("nodeQuery")?.value ?? "";
      root.innerHTML = (subTitle === "节点测速" ? `<label class="line draft-row"><span>自动测速</span>
        <input class="draft-switch" type="checkbox" ${settings.autoProbe ? "checked" : ""}
        onchange="native('autoProbe',String(this.checked))"></label><p class="profile-note">应用在前台时，每 10 分钟检测当前节点。</p>` : "") +
        (current ? `<div class="p0-tools"><input id="nodeQuery" class="p0-search" placeholder="搜索节点" oninput="filterRows(this.value)">
         <button onclick="native('probe',{id:'${current.id}'})">全部测速</button></div>
         <p id="probeFeedback" class="profile-note" role="status"></p><div class="detail-nodes">${nodeRows(current)}</div>` :
         '<p class="profile-note">导入配置后即可测速。</p>');
      if ($("nodeQuery")) {
        $("nodeQuery").value = query;
        filterRows(query);
      }
      break;
    }
    case "TUN":
      root.innerHTML = row("接入方式", "系统 VPN") + row("接管范围", family ? "IPv4 TCP / UDP" : "IPv4 和 IPv6 TCP / UDP") +
        row("协议栈", "gVisor") + `<label class="draft-field"><small>MTU</small><input id="mtu" type="number" min="1280" max="1500" value="${settings.mtu}"></label>` +
        '<button class="detail-action" onclick="native(\'mtu\',$(\'mtu\').value)">保存 MTU</button>' +
        '<p class="profile-note">下次连接时生效。</p>';
      break;
    case "应用分流":
      drawAppRules();
      break;
    case "网络诊断":
      root.innerHTML = row("VPN 状态", phaseLabel()) + row("当前节点", latency(profile, selectedNode())) +
        row("原生 IPv6", delays[":ipv6"] ? delays[":ipv6"] + " ms" : "待检测") +
        (status.verificationMessage ? row("出站验证", status.verificationMessage) : "") +
        '<p id="probeFeedback" class="profile-note" role="status">' + esc(routeCheck) + '</p>' +
        (status.phase === "connected" ? '<button class="line" onclick="native(\'routeCheck\')">检测 VPN 转发<span>›</span></button>' : "") +
        '<button class="detail-action" onclick="native(\'probe\',{id:\'\'})">检测原生 IPv6</button>' +
        (profile ? diagnosticProbe("ipv4", "节点 IPv4 出口") + (family ?
          diagnosticProbe("entry", "节点 IPv6 入口") : diagnosticProbe("ipv6", "节点 IPv6 出口")) : "") +
        '<button class="line" onclick="shareDiagnostics()">分享诊断摘要<span>›</span></button>';
      break;
    case "用量统计": {
      const total = historyBuckets.reduce((sum, bucket) => sum + bucket.up + bucket.down, 0);
      const days = new Map();
      for (const bucket of historyBuckets) {
        const day = new Date(bucket.at).toLocaleDateString();
        days.set(day, (days.get(day) || 0) + bucket.up + bucket.down);
      }
      root.innerHTML = traffic() + row("最近 7 天", bytes(total)) +
        Array.from(days.entries()).reverse().map(([day, value]) => row(day, bytes(value))).join("");
      break;
    }
    case "活动连接": {
      if (!live) root.innerHTML = '<input id="flowQuery" class="p0-search" placeholder="搜索域名或地址" oninput="filterRows(this.value)">' +
        '<label class="line draft-row"><span>连接路径</span><select id="flowRoute" onchange="filterRows($(\'flowQuery\').value)"><option value="">全部路径</option><option value="relay">走节点</option><option value="direct">直连</option></select></label>' +
        '<div id="flowList"></div><button class="line" onclick="confirmClose(\'*\')">终止全部连接<span>›</span></button>';
      const list = $("flowList");
      if (!list) break;
      const flows = status.flows ?? [];
      const key = flows.map((flow) => flow.id).join(",");
      if (list.dataset.key === key) break;
      list.dataset.key = key;
      list.innerHTML = '<h3 class="draft-heading">' + (status.count ?? 0) + ' 个活动连接</h3>' +
        flows.map((flow) => `<button class="line draft-row searchable" data-route="${flow.chains?.includes("DIRECT") ? "direct" : "relay"}" data-name="${esc((flow.host + " " + flow.address).toLowerCase())}"
          onclick="openFlow('${esc(flow.id)}')"><span>${esc(flow.host || flow.address)}</span><span>${esc(flow.network.toUpperCase())} ›</span></button>`).join("") +
        ((status.count ?? 0) > flows.length ? '<p class="profile-note">当前列表最多显示 80 条连接。</p>' : "");
      filterRows($("flowQuery").value);
      break;
    }
    case "连接详情": {
      const flow = status.flows?.find((connection) => connection.id === detailFlow);
      root.innerHTML = flow ? row("目标域名", flow.host || "—") + row("目标地址", flow.address) + row("协议", flow.network.toUpperCase()) +
        row("处理方式", (flow.chains ?? []).join(" → ").replace("VELALINK-SELECTED", status.node)) +
        row("规则", flow.rule) + row("开始时间", new Date(flow.start).toLocaleTimeString()) +
        row("下载 / 上传", bytes(flow.down) + " / " + bytes(flow.up)) +
        '<button class="detail-action" onclick="confirmClose(detailFlow)">终止连接</button>' :
        '<p class="profile-note">这条连接已结束或已离开活动列表。</p>';
      break;
    }
    case "关于 VelaLink":
      root.innerHTML = row("VelaLink", "HarmonyOS") + row("网络内核", "mihomo 1.19.34") +
        '<button class="line" onclick="shareDiagnostics()">分享诊断摘要<span>›</span></button>';
      break;
  }
}

function diagnosticProbe(kind, label) {
  return `<button class="line" onclick="native('probe',{id:profile.id,index:profile.selected,text:'${kind}'})">
    ${label}<span>${latency(profile, selectedNode(), kind)} ›</span></button>`;
}

function bytes(value) {
  return value >= 1e9 ? (value / 1e9).toFixed(2) + " GB" : ((value || 0) / 1e6).toFixed(2) + " MB";
}

function renameProfile(id) {
  const item = profiles.find((entry) => entry.id === id);
  if (!item) return;
  showSheet("重命名", `<label class="draft-field"><small>配置名称</small><input id="renameInput" maxlength="100" value="${esc(item.title)}"></label>
    <button class="detail-action" onclick="$('sheet').close();native('rename',{id:'${id}',text:$('renameInput').value})">保存</button>`);
}

function confirmRemove(id) {
  showSheet("移除配置", `<p class="profile-note">此配置将从本机线路库移除。</p>
    <button class="detail-action" onclick="$('sheet').close();native('remove',{id:'${id}'})">移除配置</button>`);
}

function openFlow(id) {
  detailFlow = id;
  showSecondary("连接详情");
}

function confirmClose(id) {
  showSheet(id === "*" ? "终止全部连接" : "终止连接",
    `<button class="detail-action" onclick="$('sheet').close();native('close','${id}')">确认终止</button>`);
}

function drawAppRules() {
  $("subContent").innerHTML =
    `<label class="line draft-row"><span>默认策略</span><select id="appFallback" onchange="saveAppRules()">
       <option value="relay" ${settings.appDefault === "relay" ? "selected" : ""}>使用节点</option>
       <option value="direct" ${settings.appDefault === "direct" ? "selected" : ""}>直连</option>
     </select></label><p class="profile-note">${family ? "分流应用的 IPv4 流量走节点，原生 IPv6 直连。" : "应用规则在代理的规则模式下生效。"}配置在下次连接时应用。</p>` +
    settings.apps.map((app, index) => `<div class="line app-rule"><span>${esc(app.bundle)}<small>${app.route === "relay" ? "使用节点" : "直连"}</small></span>
      <button onclick="saveAppRules(${index})" aria-label="移除应用规则">移除</button></div>`).join("") +
    '<label class="draft-field"><small>应用包名</small><input id="appBundle" autocomplete="off" placeholder="com.example.app"></label>' +
    '<label class="line draft-row"><span>应用策略</span><select id="appRoute"><option value="direct">直连</option><option value="relay">使用节点</option></select></label>' +
    '<button class="detail-action" onclick="saveAppRules(-1)">保存应用规则</button>';
}

function saveAppRules(index) {
  const apps = [...settings.apps];
  if (index >= 0) apps.splice(index, 1);
  if (index === -1) {
    const bundle = $("appBundle").value.trim();
    if (!bundle) {
      showSheet("应用分流", '<p class="profile-note">请输入应用包名。</p>', "完成");
      return;
    }
    const rule = { bundle, route: $("appRoute").value };
    const existing = apps.findIndex((app) => app.bundle === bundle);
    if (existing >= 0) apps[existing] = rule;
    else apps.push(rule);
  }
  native("apps", { fallback: $("appFallback").value, apps });
}

$("connect").onclick = () => {
  if (busyAction) return;
  if (!profile && !(family === 0 && policy === 2)) {
    openImport();
    return;
  }
  pendingToggle = true;
  renderHome();
  native("toggle");
};
$("mode").innerHTML = "<small>代理模式 ⌄</small>";
$("mode").onclick = openMode;
$("policy").onclick = openMode;
$("closeSheet").onclick = () => $("sheet").close();
$("sheet").addEventListener("close", () => {
  main.inert = false;
  if (sheetReturn?.isConnected) sheetReturn.focus({ preventScroll: true });
  syncHost();
});
document.addEventListener("click", (event) => {
  if (!$("profileMenu").hidden && !event.target.closest(".route-actions")) {
    hideMenu();
    syncHost();
  }
});
main.addEventListener(
  "scroll",
  () => {
    if (page === 1 || subTitle) syncHost();
  },
  { passive: true },
);
window.addEventListener("popstate", (event) => {
  if (subTitle === "配置预览" && candidate) native("discard");
  subTitle = event.state?.vela ?? "";
  detailId = event.state?.detail ?? "";
  detailFlow = event.state?.flow ?? "";
  drawSecondary();
  render();
  main.scrollTop = subTitle ? 0 : returnScroll;
});
$("nav").innerHTML = ["首页", "线路", "连接", "设置"]
  .map(
    (label, index) => `<button onclick="selectTab(${index})">${label}</button>`,
  )
  .join("");
render();
