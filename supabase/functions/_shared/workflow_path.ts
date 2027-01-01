// Select one root before filtering. Permissions always use the full path.
export const workflowRoots = ["genuineci", "openci"] as const;

export function workflowRoot(path: string) {
  const root = workflowRoots.find((name) => path.startsWith(name + "/"));
  if (
    root &&
    /^(?!(?:generated|lib|test|tool)\/)(?:[A-Za-z0-9_-]+\/)*[A-Za-z0-9_.-]+\.dart$/
      .test(path.slice(root.length + 1))
  ) return root;
}
