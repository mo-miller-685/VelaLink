import { useCallback, useEffect, useRef, useState } from 'react'
import * as desktop from './bridge'
import { canUseNode, mihomoOutbound } from './config'
import { Icon } from './Icon'
import { nodeProtocol } from './lines'
import type { RoutingMode, VelaProfile } from './types'

const BATCH_SIZE = 16
const AUTO_INTERVAL = 10 * 60 * 1000

interface LatencyState {
  delays: Record<string, number | null>
  pending: boolean
  checked: number
  total: number
  error: string
}

const empty: LatencyState = { delays: {}, pending: false, checked: 0, total: 0, error: '' }

export function useNodeLatency(nodes: VelaProfile[], mode: RoutingMode, auto: boolean) {
  const [state, setState] = useState(empty)
  const generation = useRef(0)
  const running = useRef(false)
  const pendingBatch = useRef<Promise<Array<number | null>> | null>(null)

  useEffect(() => {
    setState(empty)
    return () => { generation.current += 1; running.current = false }
  }, [nodes, mode])

  const run = useCallback(async () => {
    if (!desktop.isDesktop || running.current) return
    const eligible = nodes.filter((node) => canUseNode(node, mode))
    if (!eligible.length) return
    running.current = true
    const current = ++generation.current
    const total = eligible.length
    setState({ ...empty, pending: true, total })
    try {
      await pendingBatch.current?.catch(() => undefined)
      for (let offset = 0; offset < total && current === generation.current; offset += BATCH_SIZE) {
        const batch = eligible.slice(offset, offset + BATCH_SIZE)
        const request = desktop.testNodeDelays(batch.map((node) => mihomoOutbound(node, mode)), mode)
        pendingBatch.current = request
        const delays = await request.finally(() => { if (pendingBatch.current === request) pendingBatch.current = null })
        if (current !== generation.current) return
        if (delays.length !== batch.length) throw new Error('测速结果不完整，请重试。')
        const measured = Object.fromEntries(batch.map((node, i) => [node.id, delays[i]]))
        setState((before) => ({ ...before, checked: offset + batch.length, delays: { ...before.delays, ...measured } }))
      }
    } catch (error) {
      if (current === generation.current) setState((before) => ({
        ...before, error: typeof error === 'string' ? error : error instanceof Error ? error.message : '测速失败，请重试。',
      }))
    } finally {
      if (current === generation.current) {
        running.current = false
        setState((before) => ({ ...before, pending: false }))
      }
    }
  }, [nodes, mode])

  useEffect(() => {
    if (!auto || !desktop.isDesktop || !nodes.length) return
    const initial = window.setTimeout(() => void run(), 850)
    const interval = window.setInterval(() => void run(), AUTO_INTERVAL)
    return () => { window.clearTimeout(initial); window.clearInterval(interval) }
  }, [auto, nodes.length, run])

  return { ...state, run }
}

export type NodeLatency = ReturnType<typeof useNodeLatency>

export function NodeDelay({ delay }: { delay: number | null | undefined }) {
  if (delay === undefined) return null
  return <span className="node-delay" data-tested={delay !== null}>{delay === null ? '未响应' : delay + ' ms'}</span>
}

export function NodePicker({ nodes, selected, mode, tests, auto, disabled, error, toggleAuto, choose, importLine, close }: {
  nodes: VelaProfile[]; selected: string | null; mode: RoutingMode; tests: NodeLatency; auto: boolean; disabled: boolean; error: string;
  toggleAuto: (enabled: boolean) => void; choose: (id: string) => Promise<boolean>; importLine: () => void; close: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null)
  const [query, setQuery] = useState('')
  const visible = nodes.filter((node) => (node.name + ' ' + nodeProtocol(node)).toLowerCase().includes(query.trim().toLowerCase()))
  const ranked = visible.sort((a, b) => (tests.delays[a.id] ?? Infinity) - (tests.delays[b.id] ?? Infinity))
  const fastest = ranked.find((node) => canUseNode(node, mode) && typeof tests.delays[node.id] === 'number')
  const eligible = nodes.some((node) => canUseNode(node, mode))

  useEffect(() => {
    const element = dialog.current
    element?.showModal()
    return () => { element?.close() }
  }, [])

  const select = async (id: string) => { if (await choose(id)) close() }

  return <dialog ref={dialog} className="native-dialog import-modal node-picker" aria-labelledby="node-picker-title" onCancel={(event) => { event.preventDefault(); close() }}>
    <header className="modal-head"><h2 id="node-picker-title">选择节点</h2><button type="button" className="icon-button" aria-label="关闭" onClick={close}><Icon name="close" size={17} /></button></header>
    <div className="node-picker-tools">
      <div className="search-box"><Icon name="search" size={17} /><input aria-label="搜索节点" value={query} onChange={(event) => setQuery(event.target.value)} placeholder="搜索节点或协议" /></div>
      <button type="button" className="secondary-button" disabled={disabled || !desktop.isDesktop || tests.pending || !eligible} onClick={() => void tests.run()}>
        <Icon name="refresh" size={15} />{tests.pending ? tests.checked + ' / ' + tests.total : '立即测速'}</button>
    </div>
    <div className="node-picker-settings"><label><input type="checkbox" checked={auto} disabled={disabled} onChange={(event) => toggleAuto(event.target.checked)} />每 10 分钟自动测速</label>
      {fastest && <button type="button" className="text-button" disabled={disabled || tests.pending || fastest.id === selected} onClick={() => void select(fastest.id)}>选择延迟最低的节点</button>}
    </div>
    {(error || tests.error) && <p className="inline-error" role="alert">{error || tests.error}</p>}
    {ranked.length ? <div className="quick-node-list">{ranked.map((node) => <button type="button" className="quick-node" key={node.id}
      disabled={disabled || !canUseNode(node, mode)} aria-pressed={node.id === selected} onClick={() => void select(node.id)}>
      <span><strong>{node.name}</strong><small>{canUseNode(node, mode) ? nodeProtocol(node) : 'IPv4 入口 · 代理模式可用'}</small></span>
      <NodeDelay delay={tests.delays[node.id]} />{node.id === selected && <Icon name="check" size={16} />}
  </button>)}</div> : <p className="muted node-picker-empty">{nodes.length ? '没有匹配的节点。' : mode === 'ipv6-split' ? '导入自有 IPv6 节点后即可测速。' : '导入代理订阅或节点配置后即可测速。'}</p>}
    <div className="modal-actions"><button type="button" className="secondary-button" disabled={disabled} onClick={importLine}><Icon name="plus" size={15} />导入配置</button></div>
  </dialog>
}
