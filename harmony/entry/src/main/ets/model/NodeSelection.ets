export const NODE_MANUAL = 0;
export const NODE_AUTO = 1;
export const NODE_FALLBACK = 2;

export function rankedNodes(nodes: string[], primary: string): string[] {
  return nodes.includes(primary) ? [primary].concat(nodes.filter((node: string) => node !== primary)) : nodes;
}

export function chooseNode(nodes: string[], strategy: number, delays: Record<string, number>): string {
  let best = '';
  let latency = Number.POSITIVE_INFINITY;
  for (const node of nodes) {
    const delay = delays[node];
    if (delay > 0 && delay < latency) {
      if (strategy === NODE_FALLBACK) {
        return node;
      }
      best = node;
      latency = delay;
    }
  }
  return best;
}

export function allNodesUnavailable(nodes: string[], delays: Record<string, number>): boolean {
  return nodes.length > 0 && nodes.every((name: string) => delays[name] <= 0);
}
