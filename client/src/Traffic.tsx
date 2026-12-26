import { useMemo, useState } from 'react'
import type { TrafficHistory, Transfer } from './types'

export function splitBytes(count: number) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let unit = 0
  while (count >= 1024 && unit < units.length - 1) {
    count /= 1024
    unit += 1
  }
  return [count.toFixed(unit === 0 ? 0 : unit < 3 ? 1 : 2), units[unit]] as const
}

export function formatBytes(count: number) {
  return splitBytes(count).join(' ')
}

const shortDate = new Intl.DateTimeFormat('zh-CN', { month: 'numeric', day: 'numeric' })
const calendarKey = (date: Date) => [date.getFullYear(), date.getMonth() + 1, date.getDate()].join('-')
const clock = (hour: number) => String(hour).padStart(2, '0') + ':00'

type Period = 'day' | 'week'

interface Bucket extends Transfer {
  key: string
  label: string
}

function groupHistory(history: TrafficHistory | null, anchor: string, period: Period): Bucket[] {
  const [year, month, day] = anchor.split('-').map(Number)
  const today = period === 'day'
  const days = new Map<string, number>()
  const buckets = Array.from({ length: today ? 24 : 7 }, (_, index) => {
    if (today) return { key: anchor + ':' + index, label: clock(index) + '–' + clock(index + 1), down: 0, up: 0 }
    const date = new Date(year, month - 1, day - (6 - index), 12)
    const key = calendarKey(date)
    days.set(key, index)
    return { key, label: shortDate.format(date) + (index === 6 ? '（今天）' : ''), down: 0, up: 0 }
  })

  for (const [minute, bytes] of history?.buckets ?? []) {
    const date = new Date(minute * 60000)
    const key = calendarKey(date)
    const index = today ? (key === anchor ? date.getHours() : undefined) : days.get(key)
    if (index === undefined) continue
    buckets[index].down += bytes.down
    buckets[index].up += bytes.up
  }
  return buckets
}

function TransferSpeed({ speed, active }: { speed: Transfer | null; active: boolean }) {
  return <div className="transfer-speed" aria-label="即时上下行速度">
    {(['down', 'up'] as const).map((direction) => {
      const [value, unit] = splitBytes(speed?.[direction] ?? 0)
      return <div key={direction}><span>{direction === 'down' ? '下载速度' : '上传速度'}</span>
        <strong>{active && !speed ? '—' : <>{value} <small>{unit}/s</small></>}</strong>
      </div>
    })}
  </div>
}

export function TrafficStatistics({ history, error, speed, active }: { history: TrafficHistory | null; error: string; speed: Transfer | null; active: boolean }) {
  const [period, setPeriod] = useState<Period>('day')
  const [picked, setPicked] = useState<string | null>(null)
  const today = calendarKey(new Date())
  const buckets = useMemo(() => groupHistory(history, today, period), [history, today, period])
  const total = buckets.reduce((sum, row) => ({ down: sum.down + row.down, up: sum.up + row.up }), { down: 0, up: 0 })
  const max = Math.max(1, ...buckets.map((row) => row.down + row.up))
  const selected = buckets.find((row) => row.key === picked)
  const [count, unit] = splitBytes(total.down + total.up)
  const labels = period === 'day' ? ['00:00', '06:00', '12:00', '18:00', '24:00'] : ['6 天前', '3 天前', '今天']
  const periodText = period === 'day' ? '今日' : '近 7 天'

  return <section className="panel traffic-statistics" aria-labelledby="traffic-heading">
    <header className="traffic-heading">
      <h2 id="traffic-heading">流量统计</h2>
      <select aria-label="流量统计时间范围" value={period} onChange={(event) => {
        setPeriod(event.target.value === 'week' ? 'week' : 'day')
        setPicked(null)
      }}>
        <option value="day">今日</option><option value="week">近 7 天</option>
      </select>
    </header>
    <TransferSpeed speed={speed} active={active} />
    <div className="usage-total"><strong>{history ? count : '—'}</strong>{history && <span>{unit}</span>}</div>
    <p className="muted">{periodText}累计 · 两种模式合计</p>
    <div className="usage-plot" data-period={period} role="group" aria-label={periodText + '上传与下载柱状图'}>
      {buckets.map((row) => <button type="button" key={row.key} className="usage-bar"
        title={row.label + ' · ' + formatBytes(row.down + row.up)}
        aria-label={row.label + '，下载 ' + formatBytes(row.down) + '，上传 ' + formatBytes(row.up)}
        aria-pressed={row.key === picked} disabled={!history}
        onClick={() => setPicked(row.key === picked ? null : row.key)}>
        <i className="usage-up" style={{ height: row.up / max * 100 + '%' }} />
        <i className="usage-down" style={{ height: row.down / max * 100 + '%' }} />
      </button>)}
    </div>
    <div className="usage-axis" aria-hidden="true">{labels.map((label) => <span key={label}>{label}</span>)}</div>
    <div className="usage-legend">
      <span><i className="usage-down" />下载 {history ? formatBytes(total.down) : '—'}</span>
      <span><i className="usage-up" />上传 {history ? formatBytes(total.up) : '—'}</span>
    </div>
    <p className="usage-detail" aria-live="polite">{selected
      ? selected.label + ' · 下载 ' + formatBytes(selected.down) + ' · 上传 ' + formatBytes(selected.up)
      : !history ? '正在读取本机记录' : total.down + total.up > 0 ? '' : '该时段暂无流量记录'}</p>
    <p className="muted">记录经过 VelaLink 的流量。</p>
    {(error || history?.warning) && <p className="inline-error">{error || history?.warning}</p>}
  </section>
}

