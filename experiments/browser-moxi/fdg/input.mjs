export const Control = Object.freeze({pause: 10, restart: 11, fit: 12, labels: 13, neighbors: 14, export: 15, search: 20, find: 21, canvas: 100});
export const NodeField = Object.freeze({x: 0, y: 1, vx: 2, vy: 3, pinned: 4, screenX: 5, screenY: 6});
export const AppField = Object.freeze({selected: 0, zoom: 1, panX: 2, panY: 3, paused: 4, alpha: 5, nodes: 6, links: 7});
export const GraphLimits = Object.freeze({nodes: 256, links: 1024});

export function validateGraph(graph) {
  if (!graph || !Array.isArray(graph.groups) || !Array.isArray(graph.links) || graph.groups.length > GraphLimits.nodes || graph.links.length > GraphLimits.links) throw new RangeError('graph capacity: 256 nodes / 1024 links');
  const groups = Array.from(graph.groups, group => {
    if (!Number.isInteger(group) || group < 0 || group > 2147483647) throw new RangeError('invalid group');
    return group;
  });
  const links = Array.from(graph.links, edge => {
    if (!Array.isArray(edge) || edge.length !== 3) throw new TypeError('edge must be [source, target, weight]');
    const [a, b, weight] = edge;
    if (![a, b].every(i => Number.isInteger(i) && i >= 0 && i < groups.length) || !Number.isFinite(weight) || weight < 0 || weight > 1e6) throw new RangeError('invalid edge');
    return [a, b, weight];
  });
  return {groups, links};
}

// Only the synchronous create call may read this snapshot.
export function graphTransfer() {
  let input;
  return {
    imports: {
      moxi_graph_size: field => !input ? -1 : field === 0 ? input.groups.length : input.links.length,
      moxi_graph_group: i => input.groups[i],
      moxi_graph_edge: (i, field) => input.links[i][field],
    },
    create(invoke, width, height, graph) {
      input = graph;
      try { return invoke('moxi_create', width, height, graph === null ? 1 : 0); }
      finally { input = null; }
    },
  };
}
