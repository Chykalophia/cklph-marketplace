// The `scope` argument that tools/scope.mjs would print for a repo whose config leaves nothing out.
export function fullScope(config = {}, over = {}) {
  const list = config.units?.list ?? [];
  const none = { count: 0, sample: [] };
  return {
    read: { globs: list.flatMap(u => u.globs ?? []).length, excludes: list.flatMap(u => u.exclude ?? []).length, ignore: [].concat(config.ignore ?? []).length },
    outsideUnits: none, excluded: none, ignored: none, ignoredByTemplate: none, unclear: [], shipped: [], firstAudit: false,
    ...(list.length ? {} : { fileCount: 0, files: {} }), ...over,
  };
}
