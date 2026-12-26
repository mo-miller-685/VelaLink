import { useCallback, useEffect, useRef, useState } from 'react'
import type { FormEvent, ReactNode } from 'react'
import * as desktop from './bridge'
import { buildMihomoConfig, canUseNode, isIpv4Endpoint, MIXED_PORT, RELAY } from './config'
import { FluidConnection } from './FluidConnection'
import { Icon, type IconName } from './Icon'
import { LineImportDialog, LinePage } from './LinePage'
import { NodePicker, useNodeLatency } from './NodeLatency'
import { dropLine, mergeLine, prepareLine } from './lines'
import { defaultPreferences, readPreferences, withMode } from './preferences'
import { appPolicy, appRulesKey, captureLabel, captureScope, otherRoutingMode, routing, TRAFFIC_MODES, trafficLabels, trafficScope } from './routing'
import { formatBytes as bytes, TrafficStatistics } from './Traffic'
import type { AppRoute, ClientPreferences, ConnectionSnapshot, CoreConnection, CoreStatus, InstalledApp, LineDraft, LineGroup, Page, RoutePolicy, RoutingMode, TrafficHistory, TrafficMode } from './types'

const navItems: Array<{ id: Page; label: string; icon: IconName }> = [
  { id: 'overview', label: '首页', icon: 'home' },
  { id: 'profiles', label: '线路', icon: 'layers' },
  { id: 'apps', label: '应用分流', icon: 'apps' },
  { id: 'connections', label: '活动连接', icon: 'activity' },
  { id: 'settings', label: '设置', icon: 'settings' },
]

function message(error: unknown) {
  return error instanceof Error ? error.message : typeof error === 'string' ? error : '操作失败，请重试。'
}

async function coreRequest(prefs: ClientPreferences) {
  const profile = prefs.trafficMode === 'direct' ? undefined : prefs.profiles.find((node) => node.id === prefs.activeId)
  const config = buildMihomoConfig(profile, prefs)
  if (profile && prefs.routingMode === 'ipv6-split' && !profile.host.includes(':') && await desktop.checkLineIpv6(profile.host) === false) {
    throw new Error('当前节点的域名仅解析到 IPv4。IPv6 分流需要具有 IPv6 入口的节点。')
  }
  return {
    config, mode: prefs.mode, routingMode: prefs.routingMode,
    appRulesKey: prefs.trafficMode === 'rule' ? appRulesKey(prefs.apps, prefs.routingMode, prefs.appDefault) : undefined,
  }
}

function App() {
  const [page, setPage] = useState<Page>('overview')
  const [stored, setStored] = useState(defaultPreferences)
  const prefs = stored.modes[stored.activeMode]
  const [loaded, setLoaded] = useState(false)
  const [status, setStatus] = useState<CoreStatus>({ running: false, version: 'mihomo', elevated: false })
  const [busy, setBusy] = useState('')
  const [saving, setSaving] = useState(false)
  const saveLock = useRef(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [importOpen, setImportOpen] = useState(false)
  const [picker, setPicker] = useState<TrafficMode | null>(null)
  const [snapshot, setSnapshot] = useState<ConnectionSnapshot | null>(null)
  const [history, setHistory] = useState<TrafficHistory | null>(desktop.isDesktop ? null : { buckets: [], warning: null })
  const [historyError, setHistoryError] = useState('')
  const [apiError, setApiError] = useState('')
  const [latency, setLatency] = useState<number | null>(null)
  const [latency6, setLatency6] = useState<number | null>(null)
  const [probeErrors, setProbeErrors] = useState<string[]>([])
  const [probing, setProbing] = useState(false)
  const [checked, setChecked] = useState(false)
  const probeGeneration = useRef(0)
  const profile = prefs.profiles.find((node) => node.id === prefs.activeId)
  const disabled = Boolean(busy || saving || !loaded)
  const routingMode = prefs.routingMode
  const trafficMode = prefs.trafficMode
  const usingRelay = status.running && trafficMode !== 'direct'
  const nodeTests = useNodeLatency(prefs.profiles, routingMode, loaded && prefs.autoLatency)
  const route = routing[routingMode]
  const nextMode = otherRoutingMode(routingMode)
  const defaultRoute = prefs.appDefault
  const ruleKey = appRulesKey(prefs.apps, routingMode, defaultRoute)
  const rulesPending = trafficMode === 'rule' && status.running && Boolean(status.appRulesKey) && status.appRulesKey !== ruleKey
  const incompatible = Boolean(profile && !canUseNode(profile, routingMode))
  const canConnect = trafficMode === 'direct' || Boolean(profile && !incompatible)
  const capture = status.mode ?? prefs.mode
  const needsElevation = desktop.isDesktop && !status.running && prefs.mode === 'tun' && !status.elevated

  useEffect(() => {
    let live = true
    if (!desktop.isDesktop) {
      setLoaded(true)
    } else {
      void desktop.loadPreferences().then((saved) => {
        if (!live) return
        if (saved) setStored(readPreferences(saved))
        setLoaded(true)
      }).catch((e: unknown) => { if (live) setError(message(e)) })
    }
    return () => { live = false }
  }, [])

  useEffect(() => {
    if (!desktop.isDesktop || busy) return
    let live = true
    let timer: number | undefined
    let polls = 0
    const poll = async () => {
      try {
        const next = await desktop.coreStatus()
        if (!live) return
        setStatus(next)
        if (next.running) {
          const data = await desktop.connections()
          if (!live) return
          setSnapshot(data)
          setApiError('')
        } else {
          setSnapshot(null)
          setApiError('')
        }
      } catch (e) {
        if (live) {
          setSnapshot(null)
          setApiError(message(e))
        }
      }
      if (live && polls++ % 3 === 0) {
        try {
          const next = await desktop.trafficHistory()
          if (live) { setHistory(next); setHistoryError('') }
        } catch (e) { if (live) setHistoryError(message(e)) }
      }
      if (live) timer = window.setTimeout(poll, 1250)
    }
    void poll()
    return () => {
      live = false
      window.clearTimeout(timer)
    }
  }, [busy])

  const checkRelay = useCallback(async (connected = true) => {
    const generation = ++probeGeneration.current
    setProbeErrors([])
    setLatency(null)
    setLatency6(null)
    setProbing(true)
    const [ipv4, ipv6] = await Promise.allSettled([
      connected ? desktop.probeRelay() : Promise.resolve(null),
      routingMode === 'ipv6-split' ? desktop.probeNativeIpv6() : desktop.probeRelay(true),
    ])
    if (generation !== probeGeneration.current) return
    setLatency(ipv4.status === 'fulfilled' ? ipv4.value : null)
    setLatency6(ipv6.status === 'fulfilled' ? ipv6.value : null)
    setProbeErrors([ipv4, ipv6].flatMap((result) => result.status === 'rejected' ? [message(result.reason)] : []))
    setChecked(true)
    setProbing(false)
  }, [routingMode])

  useEffect(() => {
    if (status.running && trafficMode !== 'direct') void checkRelay()
    else {
      setProbeErrors([])
      setLatency(null)
      setLatency6(null)
      setProbing(false)
      setChecked(false)
    }
    return () => { probeGeneration.current += 1 }
  }, [status.running, trafficMode, checkRelay])

  useEffect(() => {
    if (!notice) return
    const timer = window.setTimeout(() => setNotice(''), 3800)
    return () => window.clearTimeout(timer)
  }, [notice])

  const save = async (next: ClientPreferences) => {
    if (saveLock.current || !loaded) throw new Error('本机配置尚在处理，请稍后再试。')
    saveLock.current = true
    setSaving(true)
    try {
      const settings = withMode(stored, next)
      if (desktop.isDesktop) await desktop.savePreferences(settings)
      setStored(settings)
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  const change = (next: ClientPreferences, confirmation?: string) => {
    setError('')
    return save(next).then(() => { if (confirmation) setNotice(confirmation); return true })
      .catch((e: unknown) => { setError(message(e)); return false })
  }

  const reconnect = async (next: ClientPreferences, activity: string, confirmation: string) => {
    setError('')
    setBusy(activity)
    try {
      const request = await coreRequest(next)
      const settings = withMode(stored, next)
      const current = await desktop.switchCore(request, settings)
      setStatus(current)
      setStored(settings)
      setSnapshot(null)
      setNotice(confirmation)
      if (next.routingMode === routingMode && next.trafficMode === trafficMode && trafficMode !== 'direct') void checkRelay()
      return true
    } catch (e) {
      setError(message(e))
      try { setStatus(await desktop.coreStatus()) } catch { /* The next poll refreshes status. */ }
      return false
    } finally {
      setBusy('')
    }
  }

  const openNodes = (nextTraffic = trafficMode) => {
    setError('')
    setPicker(nextTraffic)
  }

  const chooseNode = (id: string, nextTraffic = trafficMode) => {
    const node = prefs.profiles.find((entry) => entry.id === id)
    if (disabled || !node || !canUseNode(node, routingMode)) return Promise.resolve(false)
    if (id === prefs.activeId && nextTraffic === trafficMode) return Promise.resolve(true)
    const next = { ...prefs, activeId: id, trafficMode: nextTraffic }
    if (!status.running || (trafficMode === 'direct' && nextTraffic === 'direct')) return change(next, '已选择 ' + node.name)
    return reconnect(next, '正在切换节点…', '已切换到 ' + node.name)
  }

  const selectTraffic = (nextMode: TrafficMode) => {
    if (disabled || routingMode !== 'proxy' || trafficMode === nextMode) return
    const next = { ...prefs, trafficMode: nextMode }
    if (!status.running) { void change(next); return }
    if (nextMode !== 'direct' && (!profile || incompatible)) { openNodes(nextMode); return }
    void reconnect(next, '正在切换模式…', '已切换到' + trafficLabels[nextMode])
  }

  const selectRouting = async (nextMode: RoutingMode) => {
    if (disabled || nextMode === routingMode) return
    setError('')
    const wasRunning = status.running
    if (wasRunning) setBusy('正在切换模式…')
    try {
      if (wasRunning) {
        setStatus(await desktop.stopCore())
        setSnapshot(null)
      }
      await save(stored.modes[nextMode])
      if (wasRunning) setNotice('已断开原连接，切换到' + routing[nextMode].title)
    } catch (e) { setError(message(e)) }
    finally {
      if (wasRunning) setBusy('')
    }
  }

  const toggle = async () => {
    if (!status.running && !canConnect) {
      if (!prefs.profiles.length) setImportOpen(true)
      else openNodes()
      return
    }
    if (!desktop.isDesktop) { setError('请在 Windows 客户端中连接。'); return }
    if (needsElevation) { await elevate(); return }
    setError('')
    setStatus((current) => ({ ...current, error: undefined }))
    setBusy(status.running ? '正在断开…' : '正在连接…')
    try {
      if (status.running) {
        setStatus(await desktop.stopCore())
        setSnapshot(null)
      } else {
        setStatus(await desktop.startCore(await coreRequest(prefs)))
      }
    } catch (e) {
      setError(message(e))
    } finally {
      setBusy('')
    }
  }

  const scan = async () => {
    setBusy('正在扫描…')
    setError('')
    try {
      const detected = await desktop.detectApps()
      const known = new Map(prefs.apps.map((app) => [app.id, app]))
      for (const app of detected) if (!known.has(app.id)) known.set(app.id, app)
      await save({ ...prefs, apps: [...known.values()] })
      setNotice('已找到 ' + detected.length + ' 个运行中的程序')
    } catch (e) { setError(message(e)) }
    finally { setBusy('') }
  }

  const addLine = async (draft: LineDraft) => {
    const existing = draft.url ? prefs.groups.find((group) => group.url === draft.url) : undefined
    if (existing && usingRelay && prefs.activeId && existing.nodeIds.includes(prefs.activeId)) {
      throw new Error('该订阅正在使用。断开连接后可更新。')
    }
    const next = mergeLine(prefs, draft, existing)
    await save(next.preferences)
    setImportOpen(false)
    setPage('profiles')
    setNotice((existing ? '已更新 ' : '已导入 ') + draft.nodes.length + ' 个节点' + (draft.skipped ? '，跳过 ' + draft.skipped + ' 个不兼容节点' : ''))
  }

  const refreshLine = async (group: LineGroup) => {
    if (!group.url || (usingRelay && prefs.activeId && group.nodeIds.includes(prefs.activeId))) return
    setBusy('正在更新订阅…')
    setError('')
    try {
      const draft = await prepareLine(group.url, routingMode)
      const next = mergeLine(prefs, { ...draft, name: group.name }, group)
      await save(next.preferences)
      setNotice('订阅已更新，共 ' + draft.nodes.length + ' 个节点')
    } catch (error) { setError(message(error)) }
    finally { setBusy('') }
  }

  const elevate = async () => {
    setError('')
    setBusy('正在请求管理员权限…')
    try { await desktop.relaunchElevated() }
    catch (e) { setError(message(e)); setBusy('') }
  }

  const changingConnection = ['正在连接…', '正在切换模式…', '正在切换节点…', '正在断开…', '正在应用规则…'].includes(busy)
  const fluidState = changingConnection ? 'connecting' : status.running ? 'connected' : 'disconnected'
  const connectionLabel = changingConnection ? busy : status.running ? trafficMode === 'direct' ? '直连中' : '已接入' : '未连接'
  const overrideCount = prefs.apps.filter((app) => appPolicy(app) !== 'default').length
  const appSummary = '默认' + route[defaultRoute] + (overrideCount ? ' · ' + overrideCount + ' 条应用规则' : '')
  const nodeLabel = profile?.name ?? '选择节点'
  const probeStatus = (delay: number | null, available: boolean) => !available ? '连接后检测' : probing ? '检测中' : delay !== null ? '可用 · ' + delay + ' ms' : checked ? '未通过' : '待检测'
  const navLabel = (item: (typeof navItems)[number]) => item.id === 'apps' && routingMode === 'proxy' ? '应用规则' : item.label
  const toggleButton = <button className="primary-button" disabled={disabled} onClick={() => void toggle()}>
    <Icon name={status.running ? 'stop' : canConnect ? needsElevation ? 'shield' : 'play' : prefs.profiles.length ? 'layers' : 'plus'} size={17} />
    {busy === '正在请求管理员权限…' ? '正在请求权限…' : changingConnection ? '请稍候' : status.running ? '断开连接' : canConnect ? needsElevation ? '以管理员身份打开' : '连接' : prefs.profiles.length ? '选择节点' : '导入节点'}
  </button>
  const visibleError = error || status.error || apiError

  return <div className="app-shell">
    <aside className="sidebar">
      <div className="brand-lockup"><div className="brand-mark">V</div><div><strong>VelaLink</strong></div></div>
      <nav className="primary-nav" aria-label="主导航">{navItems.map((item) =>
        <button key={item.id} className={'nav-item' + (page === item.id ? ' active' : '')} aria-label={navLabel(item)} aria-current={page === item.id ? 'page' : undefined} onClick={() => setPage(item.id)}>
          <Icon name={item.icon} size={20} selected={page === item.id} /><span>{navLabel(item)}</span>
        </button>
      )}</nav>
    </aside>
    <main className="main-area">
      <header className="topbar">
        <div className="breadcrumb"><strong>{navLabel(navItems.find((item) => item.id === page) ?? navItems[0])}</strong></div>
        <div className="topbar-actions">
          <button className="topbar-mode" type="button" disabled={disabled} onClick={() => void selectRouting(nextMode)}
            aria-label={'当前模式：' + route.title + '。切换到' + routing[nextMode].title}
            title={'切换到' + routing[nextMode].title + ' · ' + (status.running ? '当前连接将断开' : routing[nextMode].summary)}>
            <span>{route.title}</span><Icon name="refresh" size={15} />
          </button>
          {routingMode === 'proxy' && <select className="traffic-mode" aria-label="流量策略" value={trafficMode} disabled={disabled} title={trafficScope(trafficMode)} onChange={(event) => selectTraffic(event.target.value as TrafficMode)}>
            {TRAFFIC_MODES.map((mode) => <option key={mode} value={mode}>{trafficLabels[mode]}</option>)}
          </select>}
        </div>
      </header>
      <div className="page-content">
        {visibleError && <div className="error-banner" role="alert"><Icon name="warning" />{visibleError}</div>}
        {page === 'overview' && <section className="overview-layout" aria-label="网络概览">
          <section className="panel fluid-hero" data-state={fluidState}>
            <FluidConnection state={fluidState} />
            <div className="fluid-center">
              <h1 aria-live="polite">{connectionLabel}</h1>
              <p className="connection-scope">{routingMode === 'ipv6-split' ? 'IPv6 直连 · IPv4 按应用分流' : trafficScope(trafficMode)}</p>
              {trafficMode !== 'direct' && profile && <button type="button" className="text-button hero-node" disabled={disabled} onClick={() => openNodes()} title="选择节点"><Icon name="layers" size={17} /><span>{nodeLabel}</span><Icon name="chevron" size={14} /></button>}
              {incompatible && trafficMode !== 'direct' && <p className="inline-error">当前节点是 IPv4 入口。请选择具有 IPv6 入口的节点。</p>}
              {toggleButton}
              {needsElevation && canConnect && <p className="muted connection-permission">Windows TUN 需要管理员权限。</p>}
            </div>
            <div className="home-routes">
              <RouteRow icon="route" title="接入方式" description={routingMode === 'ipv6-split' ? 'IPv4 TUN' : captureLabel(capture)} action={() => setPage('settings')} />
              {trafficMode === 'rule' && <RouteRow icon="apps" title="应用规则" description={rulesPending ? '有规则等待生效' : appSummary} action={() => setPage('apps')} />}
            </div>
          </section>
          <div className="overview-side">
            <TrafficStatistics history={history} error={historyError} speed={snapshot?.speed ?? null} active={status.running} />
            {trafficMode !== 'direct' && <section className="panel diagnostics-panel"><div className="panel-heading"><h3>连通性</h3>
              {(status.running || routingMode === 'ipv6-split') && <button className="text-button diagnostic-action" disabled={!desktop.isDesktop || probing || disabled} onClick={() => void checkRelay(status.running)}><Icon name="refresh" size={15} />{probing ? '检测中…' : status.running ? '重新检测' : '检测本机 IPv6'}</button>}
            </div>
              {routingMode === 'ipv6-split' ? <>
                <Detail name="本机 IPv6 直连" value={probeStatus(latency6, true)} />
                <Detail name="经节点访问 IPv4" value={probeStatus(latency, status.running)} />
              </> : status.running ? <>
                <Detail name="经节点访问 IPv4" value={probeStatus(latency, true)} />
                <Detail name="经节点访问 IPv6" value={probeStatus(latency6, true)} />
              </> : <p className="muted">连接后检测节点的 IPv4 和 IPv6 出口。</p>}
              {probeErrors.length > 0 && <details className="probe-details"><summary>查看检测失败原因</summary>{probeErrors.map((error, index) => <p key={index} className="inline-error">{error}</p>)}</details>}
            </section>}
          </div>
        </section>}
        {page === 'profiles' && <LinePage key={routingMode} groups={prefs.groups} nodes={prefs.profiles} activeId={prefs.activeId}
          running={usingRelay} disabled={disabled} routingMode={routingMode} latency={latency} tests={nodeTests} importLine={() => setImportOpen(true)}
          selectNode={(id) => void chooseNode(id)}
          updateLine={(group) => void refreshLine(group)}
          removeLine={(group) => {
            if (!usingRelay || !prefs.activeId || !group.nodeIds.includes(prefs.activeId)) void change(dropLine(prefs, group), '已移除配置')
          }} />}
        {page === 'apps' && <Apps apps={prefs.apps} disabled={disabled} rulesPending={rulesPending} routingMode={routingMode} trafficMode={trafficMode}
          defaultRoute={defaultRoute} scope={captureScope(capture, routingMode)} scan={() => void scan()}
          applyRules={() => void reconnect(prefs, '正在应用规则…', '应用规则已生效')}
          update={(apps) => change({ ...prefs, apps }, '已保存应用规则')}
          updateDefault={(policy) => change({ ...prefs, appDefault: policy }, '已保存默认处理方式')} />}
        {page === 'connections' && <Connections snapshot={snapshot} running={status.running} routingMode={routingMode} />}
        {page === 'settings' && <section className="page-stack"><Heading title="设置" />
          <div className="settings-grid">
            <section className="panel settings-panel">
              <h3>接入范围</h3>
              <p className="muted">{routingMode === 'ipv6-split' ? 'IPv4 接入使用 TUN，需要管理员权限。原生 IPv6 沿系统路由直连。' : '接入范围决定哪些应用流量交给代理处理。'}</p>
              {routingMode === 'proxy' && <fieldset className="mode-options" disabled={disabled || status.running} aria-label="接入范围">
                {(['system-proxy', 'tun'] as const).map((mode) => <label key={mode} className={prefs.mode === mode ? 'selected' : ''}>
                  <input type="radio" name="connection-mode" checked={prefs.mode === mode} onChange={() => change({ ...prefs, mode })} />
                  <span><strong>{captureLabel(mode)}</strong><small>{captureScope(mode, routingMode)}{mode === 'tun' ? '需要管理员权限。' : ''}</small></span>
                </label>)}
              </fieldset>}
              {status.running && routingMode === 'proxy' && <p className="muted">断开连接后可修改接入范围。</p>}
              {needsElevation && <div className="tun-settings"><button className="secondary-button" disabled={disabled} onClick={() => void elevate()}><Icon name="shield" size={15} />以管理员身份打开</button></div>}
            </section>
            <details className="panel detail-panel advanced-settings"><summary>高级设置</summary>
              <Detail name="核心版本" value={status.version} /><Detail name="本地 HTTP / SOCKS5" value={'127.0.0.1:' + MIXED_PORT} /><Detail name="管理员权限" value={status.elevated ? '已获得' : '未获得'} />
              {prefs.mode === 'tun' && <div className="tun-settings"><label>网卡 MTU <select value={prefs.mtu} disabled={disabled || status.running} onChange={(event) => change({ ...prefs, mtu: Number(event.target.value) })}>{[1280, 1400, 1500, 9000].map((mtu) => <option key={mtu}>{mtu}</option>)}</select></label></div>}
            </details>
          </div>
        </section>}
      </div>
    </main>
    {notice && <div className="toast" role="status"><Icon name="check" size={16} />{notice}</div>}
    {picker && <NodePicker nodes={prefs.profiles} selected={prefs.activeId}
      mode={routingMode} tests={nodeTests} auto={prefs.autoLatency} disabled={disabled} error={error}
      toggleAuto={(autoLatency) => void change({ ...prefs, autoLatency })}
      choose={(id) => chooseNode(id, picker)} close={() => setPicker(null)}
      importLine={() => { setPicker(null); setImportOpen(true) }} />}
    {importOpen && <LineImportDialog mode={routingMode} save={addLine} close={() => setImportOpen(false)} />}
  </div>
}

function StatusDot({ online }: { online: boolean }) {
  return <span className={'status-dot' + (online ? ' online' : '')} aria-hidden="true" />
}

function Heading({ title, action }: { title: string; action?: ReactNode }) {
  return <div className="page-heading"><h1>{title}</h1>{action}</div>
}

function Empty({ title, detail }: { title: string; detail: string }) {
  return <div className="empty-state"><strong>{title}</strong><span>{detail}</span></div>
}

function Detail({ name, value }: { name: string; value: string }) {
  return <div className="detail-row"><span>{name}</span><strong title={value}>{value}</strong></div>
}

function RouteRow({ icon, title, description, action }: { icon: IconName; title: string; description: string; action?: () => void }) {
  const Tag = action ? 'button' : 'div'
  return <Tag className="route-row" onClick={action}><span className="route-icon blue"><Icon name={icon} size={17} /></span>
    <span className="route-text"><strong>{title}</strong><small>{description}</small></span>
    {action && <Icon name="chevron" size={15} />}
  </Tag>
}

function Apps({ apps, disabled, rulesPending, routingMode, trafficMode, defaultRoute, scope, scan, applyRules, update, updateDefault }: {
  apps: InstalledApp[]; disabled: boolean; rulesPending: boolean; routingMode: RoutingMode; trafficMode: TrafficMode; defaultRoute: AppRoute;
  scope: string; scan: () => void; applyRules: () => void; update: (apps: InstalledApp[]) => void; updateDefault: (policy: AppRoute) => void;
}) {
  const [query, setQuery] = useState('')
  const [manual, setManual] = useState('')
  const [error, setError] = useState('')
  const route = routing[routingMode]
  const rows = apps.filter((app) => (app.name + ' ' + app.path).toLowerCase().includes(query.trim().toLowerCase()))
  const add = (event: FormEvent) => {
    event.preventDefault()
    const path = manual.trim().replace(/^"(.*)"$/, '$1')
    if (!/^[a-z]:\\[^,\r\n]+\.exe$/i.test(path)) { setError('请输入完整的 Windows .exe 路径，路径中不能有逗号。'); return }
    const id = path.toLowerCase()
    if (apps.some((app) => app.id === id)) { setError('这个程序已在列表中。'); return }
    const name = path.split('\\').at(-1) ?? path
    update([...apps, { id, path, name, processName: name }])
    setManual('')
    setError('')
  }
  return <section className="page-stack">
    <section className="panel app-policy-panel" aria-labelledby="app-mode-title">
      <div>
        <h1 id="app-mode-title">{route.title}应用规则</h1>
        <p className="muted">{route.appHelp} {scope}</p>
        {trafficMode !== 'rule' && <p className="rules-pending">应用规则会在切回「规则」后生效。</p>}
        {rulesPending && <div className="rules-pending"><span role="status">规则已保存</span><button className="secondary-button" type="button" disabled={disabled} onClick={applyRules}>重新连接并应用</button></div>}
      </div>
      <label className="app-default"><span>未单独设置的应用</span>
        <select value={defaultRoute} disabled={disabled} onChange={(event) => updateDefault(event.target.value as AppRoute)}>
          <option value="relay">{route.relay}</option><option value="direct">{route.direct}</option>
        </select>
      </label>
    </section>
    <section className="panel apps-panel">
      <div className="apps-toolbar"><div className="search-box"><Icon name="search" size={17} /><input aria-label="搜索应用" value={query} onChange={(event) => setQuery(event.target.value)} placeholder="搜索应用或进程路径" /></div>
        <button className="secondary-button" disabled={disabled || !desktop.isDesktop} onClick={scan}><Icon name="refresh" size={16} />扫描运行中的程序</button>
      </div>
      {rows.length ? <div className="apps-table">
        <div className="table-head"><span>应用</span><span>{routingMode === 'ipv6-split' ? 'IPv4 路径' : 'IPv4 / IPv6 路径'}</span><span /></div>
        {rows.map((app) => {
          const policy = appPolicy(app)
          const setPolicy = (policy: RoutePolicy) => update(apps.map((item) => item.id === app.id ? { ...item, policy } : item))
          return <div className="app-row" key={app.id}>
            <div className="app-name"><span className="app-avatar"><Icon name="apps" size={17} /></span><span><strong>{app.name}</strong><small className="mono" title={app.path}>{app.path}</small></span></div>
            <select disabled={disabled} aria-label={app.name + ' 路径'} value={policy} onChange={(event) => setPolicy(event.target.value as RoutePolicy)}>
              <option value="default">跟随默认</option><option value="relay">{route.relay}</option><option value="direct">{route.direct}</option>
            </select>
            <button className="icon-button" disabled={disabled} aria-label={'移除 ' + app.name}
              onClick={() => update(apps.filter((item) => item.id !== app.id))}><Icon name="close" size={16} /></button>
          </div>
        })}
      </div> : <Empty title={query ? '没有匹配的应用' : '还没有应用规则'} detail="扫描运行中的程序，或手动填写程序路径。" />}
      <div className="apps-footer"><form className="manual-app" onSubmit={add}><input aria-label="程序路径" placeholder="C:\Program Files\应用\app.exe" value={manual} onChange={(event) => setManual(event.target.value)} />
          <button className="secondary-button" disabled={disabled || !manual.trim()}><Icon name="plus" size={15} />添加路径</button>
        </form>
        {error && <p role="alert" className="inline-error">{error}</p>}
      </div>
    </section>
  </section>
}

function destination(row: CoreConnection) {
  const host = row.metadata.host || row.metadata.destinationIP
  return (host.includes(':') ? '[' + host + ']' : host) + ':' + row.metadata.destinationPort
}

function destinationFamily(row: CoreConnection) {
  const address = row.metadata.destinationIP || row.metadata.host
  return address.includes(':') ? 'IPv6' : isIpv4Endpoint(address) ? 'IPv4' : '未确认'
}

function ConnectionDetail({ row, live, close }: { row: CoreConnection; live: boolean; close: () => void }) {
  const dialog = useRef<HTMLDialogElement>(null)
  const [working, setWorking] = useState(false)
  const [error, setError] = useState('')
  useEffect(() => {
    const element = dialog.current
    element?.showModal()
    return () => { element?.close() }
  }, [])

  const disconnect = async () => {
    setWorking(true)
    setError('')
    try { await desktop.closeConnection(row.id); close() }
    catch (e) { setError(message(e)); setWorking(false) }
  }

  return <dialog ref={dialog} className="native-dialog import-modal connection-detail" aria-labelledby="connection-detail-title"
    onCancel={(event) => { event.preventDefault(); close() }}>
    <header className="modal-head"><h2 id="connection-detail-title">连接详情</h2><button type="button" className="icon-button" aria-label="关闭" onClick={close}><Icon name="close" size={17} /></button></header>
    <Detail name="目标" value={destination(row)} />
    <Detail name="进程" value={row.metadata.processPath || row.metadata.process || '未知'} />
    <Detail name="协议" value={row.metadata.network.toUpperCase()} />
    <Detail name="目标地址族" value={destinationFamily(row)} />
    <Detail name="命中规则" value={[row.rule, row.rulePayload].filter(Boolean).join(' · ') || '未知'} />
    <Detail name="出站" value={row.chains.includes(RELAY) ? '走节点' : row.chains.join(' → ') || '直连'} />
    <Detail name="下载 / 上传" value={bytes(row.download) + ' / ' + bytes(row.upload)} />
    {error && <p className="inline-error" role="alert">{error}</p>}
    <div className="modal-actions"><button type="button" className="secondary-button disconnect-flow" disabled={!live || working || !desktop.isDesktop} onClick={() => void disconnect()}>
      {working ? '正在断开…' : live ? '断开此连接' : '连接已结束'}
    </button></div>
  </dialog>
}

function Connections({ snapshot, running, routingMode }: { snapshot: ConnectionSnapshot | null; running: boolean; routingMode: RoutingMode }) {
  const [query, setQuery] = useState('')
  const [filter, setFilter] = useState('all')
  const [selected, setSelected] = useState<CoreConnection | null>(null)
  const relayLabel = routingMode === 'proxy' ? '走节点' : '走 IPv6 中转'
  const rows = snapshot?.connections ?? []
  const active = selected && rows.find((row) => row.id === selected.id)
  const visible = rows.filter((row) => {
    const proxy = row.chains.includes(RELAY)
    return (filter === 'all' || (filter === 'proxy') === proxy) &&
      (row.metadata.process + ' ' + destination(row)).toLowerCase().includes(query.trim().toLowerCase())
  })
  return <section className="page-stack"><Heading title="活动连接" />
    {routingMode === 'ipv6-split' && <p className="muted">此页显示经 TUN 接入的 IPv4 连接。原生 IPv6 由 Windows 直连。</p>}
    <section className="panel connections-panel"><div className="apps-toolbar"><div className="search-box"><Icon name="search" size={17} /><input aria-label="搜索连接" value={query} onChange={(event) => setQuery(event.target.value)} placeholder="搜索目标或进程" /></div>
      <select aria-label="连接路径" value={filter} onChange={(event) => setFilter(event.target.value)}><option value="all">全部路径</option><option value="proxy">{relayLabel}</option><option value="direct">直连</option></select>
    </div>
    <div className="panel-heading"><h3>{rows.length} 个活动连接</h3><span className="live-label"><StatusDot online={Boolean(snapshot)} />{snapshot ? '实时' : '未采集'}</span></div>
    {visible.length ? <div className="connections-table"><div className="table-head"><span>应用 / 目标</span><span>协议</span><span>路径 / 规则</span><span>流量</span></div>
      {visible.map((row) => {
        const proxy = row.chains.includes(RELAY)
        const target = destination(row)
        return <div className="connection-row" key={row.id}>
          <button type="button" className="connection-destination" onClick={() => setSelected(row)} aria-label={'查看连接 ' + target}><span className="app-avatar small"><Icon name="activity" size={15} /></span><span><strong>{row.metadata.process || '未知进程'}</strong><small title={target}>{target}</small></span></button>
          <span className="network-cell"><b>{row.metadata.network.toUpperCase()}</b><small>{destinationFamily(row)}</small></span>
          <span className="network-cell"><span className={'route-tag ' + (proxy ? 'blue' : 'green')}>{proxy ? relayLabel : row.chains.join(' → ') || '直连'}</span><small title={row.rulePayload}>{row.rule}</small></span>
          <span className="traffic-cell"><strong aria-label={'下载 ' + bytes(row.download)}><Icon name="arrowDown" size={12} /> {bytes(row.download)}</strong><small aria-label={'上传 ' + bytes(row.upload)}><Icon name="upload" size={12} /> {bytes(row.upload)}</small></span>
        </div>
      })}
    </div> : <Empty title={running ? '没有匹配的活动连接' : '未连接'} detail={running ? '这里显示正在经过 VelaLink 的连接。' : '建立连接后可查看实时流量和命中的路径。'} />}
    </section>
    {selected && <ConnectionDetail row={active ?? selected} live={Boolean(active)} close={() => setSelected(null)} />}
  </section>
}

export default App

