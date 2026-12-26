import { useEffect, useRef, useState } from 'react'
import type { FormEvent } from 'react'
import * as desktop from './bridge'
import { canUseNode, isIpv4Endpoint } from './config'
import { Icon } from './Icon'
import { LineArtwork } from './LineArtwork'
import { NodeDelay, type NodeLatency } from './NodeLatency'
import { routing } from './routing'
import { endpointAddress, nodeProtocol, prepareLine } from './lines'
import { formatBytes } from './Traffic'
import type { LineDraft, LineGroup, RoutingMode, SubscriptionUsage, VelaProfile } from './types'
import './lines.css'

function problem(error: unknown) {
  return error instanceof Error ? error.message : typeof error === 'string' ? error : '操作失败，请重试。'
}

function LineCard({ id, name, nodes, label, latency, open }: { id: string; name: string; nodes: VelaProfile[]; label: string; latency?: number; open?: () => void }) {
  const artwork = <><LineArtwork id={id} />
    <span className="line-card-title"><strong>{name}</strong><small>{label}</small></span>
    <span className="line-card-foot">
      <span className="line-card-symbols" aria-hidden="true">
        {nodes.slice(0, 3).map((node) => <span key={node.id}><Icon name="layers" size={16} /></span>)}
        {nodes.length > 3 && <span>+{nodes.length - 3}</span>}
      </span>
      <span className="line-card-stat"><strong>{nodes.length}</strong><small>节点</small></span>
      {latency !== undefined && <span className="line-card-stat"><strong>{latency}<small> ms</small></strong><small>当前节点检测</small></span>}
    </span>
  </>
  return open ? <button className="line-card" type="button" onClick={open} aria-label={'查看配置 ' + name}>{artwork}</button>
    : <div className="line-card">{artwork}</div>
}

function LineUsage({ usage }: { usage: SubscriptionUsage }) {
  const expiry = usage.expiresAt ? new Date(usage.expiresAt).toLocaleDateString() : undefined
  return <div className="line-usage">
    <div><strong>订阅流量</strong><span>已用 {formatBytes(usage.used)}{usage.total ? ' / ' + formatBytes(usage.total) : ''}</span></div>
    {usage.total > 0 && <progress value={Math.min(usage.used, usage.total)} max={usage.total} aria-label="订阅流量用量" />}
    {expiry && <p className="muted">到期日期 {expiry}</p>}
  </div>
}

function EndpointCheck({ node, routingMode }: { node: VelaProfile; routingMode: RoutingMode }) {
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState('')
  const check = async () => {
    setBusy(true)
    setResult('')
    try {
      const result = await desktop.checkLineIpv6(node.host)
      setResult(result === true ? '当前 DNS 返回 IPv6 地址。' : result === false
        ? '当前 DNS 只返回 IPv4，这个节点暂不能用于 IPv6 分流。'
        : '当前 DNS 未能确认入口地址，请稍后重试。')
    } catch (error) { setResult(problem(error)) }
    finally { setBusy(false) }
  }
  if (node.host.includes(':')) return <p className="muted">此节点使用 IPv6 入口。</p>
  if (isIpv4Endpoint(node.host)) return <p className="muted">{routingMode === 'proxy' ? '此节点使用 IPv4 入口。' : 'IPv4 入口可在代理模式使用。'}</p>
  return <div className="line-check">
    <button className="text-button" type="button" disabled={busy || !desktop.isDesktop} onClick={() => void check()}>{busy ? '正在检查…' : '检查 IPv6 入口'}</button>
    {result && <p className="muted" role="status">{result}</p>}
  </div>
}

interface LinePageProps {
  groups: LineGroup[]
  nodes: VelaProfile[]
  activeId: string | null
  running: boolean
  disabled: boolean
  routingMode: RoutingMode
  latency: number | null
  tests: NodeLatency
  importLine: () => void
  selectNode: (id: string) => void
  updateLine: (group: LineGroup) => void
  removeLine: (group: LineGroup) => void
}

export function LinePage({ groups, nodes, activeId, running, disabled, routingMode, latency, tests, importLine, selectNode, updateLine, removeLine }: LinePageProps) {
  const [detailId, setDetailId] = useState<string | null>(null)
  const [pickedId, setPickedId] = useState<string | null>(null)
  const [query, setQuery] = useState('')
  const selectedGroup = groups.find((group) => activeId && group.nodeIds.includes(activeId))
  const group = groups.find((item) => item.id === detailId)
  const byId = new Map(nodes.map((node) => [node.id, node]))
  const lineNodes = (line: LineGroup) => line.nodeIds.flatMap((id) => {
    const node = byId.get(id)
    return node ? [node] : []
  })

  if (group) {
    const current = group.id === selectedGroup?.id
    const locked = disabled || (running && current)
    const all = lineNodes(group)
    const picked = all.find((node) => node.id === pickedId) ?? all.find((node) => node.id === activeId) ?? all[0]
    const search = query.trim().toLowerCase()
    const visible = all.filter((node) => (node.name + ' ' + nodeProtocol(node)).toLowerCase().includes(search))
    return <section className="line-page page-stack" aria-label="配置详情">
      <div className="line-detail-heading">
        <button type="button" className="secondary-button line-back" onClick={() => { setDetailId(null); setQuery('') }}><Icon name="chevron" size={15} />{routing[routingMode].lines}</button>
        <h1>{group.name}</h1>
        {group.url && <button type="button" className="secondary-button" disabled={locked} onClick={() => updateLine(group)}><Icon name="refresh" size={16} />更新订阅</button>}
      </div>
      <div className="line-detail-grid">
        <aside className="line-summary">
          <LineCard id={group.id} name={group.name} nodes={all} label={current ? '当前配置' : group.url ? '订阅配置' : '本地配置'} latency={current ? latency ?? undefined : undefined} />
          <div className="panel line-details">
            {group.usage && <LineUsage usage={group.usage} />}
            {group.url && !group.usage && <p className="muted">订阅方未提供流量额度。</p>}
            {group.updatedAt && <p className="muted">{group.url ? '最近更新' : '添加时间'} {new Date(group.updatedAt).toLocaleString()}</p>}
            {!!group.skipped && <p className="muted">已跳过 {group.skipped} 个不兼容节点。</p>}
            {current && running && group.url && <p className="muted">断开连接后可更新当前订阅。</p>}
            <button type="button" className="text-button line-remove" disabled={locked} onClick={() => removeLine(group)}>移除配置</button>
          </div>
        </aside>
        <section className="panel line-nodes" aria-labelledby="line-nodes-title">
          <div className="line-list-heading"><h2 id="line-nodes-title">节点</h2><small>{all.length} 个</small></div>
          <div className="node-picker-tools"><div className="search-box"><Icon name="search" size={16} /><input value={query} onChange={(event) => setQuery(event.target.value)} aria-label="搜索节点" placeholder="搜索节点或协议" /></div>
            <button type="button" className="secondary-button" disabled={disabled || tests.pending || !desktop.isDesktop || !all.some((node) => canUseNode(node, routingMode))}
              onClick={() => void tests.run()}><Icon name="refresh" size={15} />{tests.pending ? '正在测速' : '立即测速'}</button>
          </div>
          {tests.error && <p className="inline-error" role="alert">{tests.error}</p>}
          <div className="line-node-list">
            {visible.map((node) => <button type="button" className="line-node" aria-pressed={node.id === picked?.id} key={node.id} onClick={() => setPickedId(node.id)}>
              <span className="line-node-mark"><Icon name="layers" size={19} /></span>
              <span><strong>{node.name}</strong><small>{nodeProtocol(node)}</small></span>
              <small className="line-node-status"><NodeDelay delay={tests.delays[node.id]} />{node.id === activeId && <Icon name="check" size={15} />}
                {!canUseNode(node, routingMode) && 'IPv4 入口'}</small>
            </button>)}
            {!visible.length && <p className="muted line-no-nodes">没有符合搜索条件的节点。</p>}
          </div>
          {picked && <section className="line-node-detail" aria-label="所选节点">
            <div><strong>{picked.name}</strong><p className="muted">{endpointAddress(picked)}</p></div>
            <button className="primary-button" type="button" disabled={disabled || picked.id === activeId || !canUseNode(picked, routingMode)} onClick={() => selectNode(picked.id)}>
              {picked.id === activeId ? '当前节点' : running ? '切换到此节点' : '使用此节点'}
            </button>
            <EndpointCheck key={picked.id} node={picked} routingMode={routingMode} />
          </section>}
        </section>
      </div>
    </section>
  }

  const backup = groups.filter((item) => item.id !== selectedGroup?.id)
  const open = (item: LineGroup) => { setDetailId(item.id); setPickedId(null); setQuery('') }
  return <section className="line-page page-stack">
    <div className="page-heading"><h1>{routing[routingMode].lines}</h1><button type="button" className="primary-button" disabled={disabled} onClick={importLine}><Icon name="plus" size={17} />导入配置</button></div>
    <div className="line-library">
      <section aria-labelledby="current-line-title">
        <div className="line-list-heading"><h2 id="current-line-title">当前配置</h2><small>{groups.length} 组配置</small></div>
        {selectedGroup ? <LineCard id={selectedGroup.id} name={selectedGroup.name} nodes={lineNodes(selectedGroup)} label={running ? '使用中' : '已选中'}
          latency={latency ?? undefined} open={() => open(selectedGroup)} />
          : <div className="panel line-empty"><Icon name="layers" size={28} /><strong>{groups.length ? '尚未选择节点' : '尚未添加线路'}</strong><p className="muted">{groups.length ? '打开下方配置，选择此模式使用的节点。' : routingMode === 'ipv6-split' ? '导入自有 VPS 的 IPv6 节点配置。' : '导入 Clash 订阅链接或本地代理配置。'}</p></div>}
      </section>
      <section aria-labelledby="reserve-line-title">
        <div className="line-list-heading"><h2 id="reserve-line-title">备用配置</h2><small>{backup.length} 组</small></div>
        {backup.length ? <div className="line-reserve">{backup.map((item) => <LineCard id={item.id} key={item.id} name={item.name}
          nodes={lineNodes(item)} label={item.url ? '订阅配置' : '本地配置'} open={() => open(item)} />)}</div>
          : <div className="panel line-empty"><strong>暂无备用配置</strong><p className="muted">后续导入的配置会显示在这里。</p></div>}
      </section>
    </div>
  </section>
}

export function LineImportDialog({ mode, save, close }: { mode: RoutingMode; save: (draft: LineDraft) => Promise<void>; close: () => void }) {
  const [value, setValue] = useState('')
  const [preview, setPreview] = useState<LineDraft | null>(null)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const dialog = useRef<HTMLDialogElement>(null)

  useEffect(() => {
    const element = dialog.current
    element?.showModal()
    return () => { element?.close() }
  }, [])

  const submit = async (event: FormEvent) => {
    event.preventDefault()
    if (busy) return
    setBusy(true)
    setError('')
    try {
      if (preview) await save(preview)
      else setPreview(await prepareLine(value, mode))
    } catch (error) { setError(problem(error)) }
    finally { setBusy(false) }
  }

  const selectFile = async (file?: File) => {
    if (!file) return
    try {
      if (file.size > 2_000_000) throw new Error('配置文件大小超过 2 MB。')
      setValue(await file.text())
      setError('')
    } catch (error) { setError(problem(error)) }
  }

  return <dialog ref={dialog} className="import-modal native-dialog line-import-dialog" aria-labelledby="line-import-title"
    onCancel={(event) => { event.preventDefault(); if (!busy) close() }}>
    <form onSubmit={(event) => void submit(event)}>
      <div className="modal-head"><div><h2 id="line-import-title">{preview ? '配置预览' : '导入' + routing[mode].lines}</h2>
        <p className="muted">{preview ? '保存到' + routing[mode].lines + '。' : mode === 'ipv6-split' ? '选择自有 IPv6 节点的 JSON、YAML 文件，或粘贴 vela:// 链接。' : '粘贴 Clash 订阅链接，或选择本地代理配置。'}</p></div>
        <button type="button" className="icon-button" disabled={busy} onClick={close} aria-label="关闭"><Icon name="close" size={19} /></button>
      </div>
      {preview ? <>
        <LineCard id={preview.url ? new URL(preview.url).hostname : 'local-preview'} name={preview.name} nodes={preview.nodes}
          label={preview.url ? '订阅配置' : '本地配置'} />
        <label className="line-name-field">配置名称<input aria-label="配置名称" maxLength={80} disabled={busy} value={preview.name}
          onChange={(event) => setPreview({ ...preview, name: event.target.value })} /></label>
        <details className="line-preview-sources"><summary>预览节点（{preview.nodes.length}）</summary>
          <ul>{preview.nodes.map((node) => <li key={node.id}><span>{node.name}</span><small>{nodeProtocol(node)}</small></li>)}</ul>
        </details>
        {preview.skipped > 0 && <p className="muted">已跳过 {preview.skipped} 个不兼容的节点。</p>}
      </> : <textarea aria-label="订阅链接或节点配置" value={value} disabled={busy} onChange={(event) => { setValue(event.target.value); setError('') }}
        placeholder="粘贴 https:// 订阅链接或节点配置" rows={6} autoFocus spellCheck={false} />}
      <div className="modal-foot">
        {preview ? <button type="button" disabled={busy} className="secondary-button" onClick={() => { setPreview(null); setError('') }}>上一步</button>
          : <label className="secondary-button file-picker"><Icon name="download" size={16} />选择文件<input type="file" accept=".yaml,.yml,.json,.txt"
            disabled={busy} onChange={(event) => void selectFile(event.target.files?.[0])} /></label>}
        <div><button type="button" className="secondary-button" disabled={busy} onClick={close}>取消</button>
          <button className="primary-button" disabled={busy}>{busy ? preview ? '正在保存…' : '正在读取…' : preview ? '添加配置' : '预览配置'}</button></div>
      </div>
      {error && <p role="alert" className="inline-error">{error}</p>}
    </form>
  </dialog>
}

