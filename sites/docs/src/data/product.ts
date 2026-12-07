const channel = import.meta.env.PUBLIC_DOCS_CHANNEL;
const sourceBranch = import.meta.env.PUBLIC_SOURCE_BRANCH ?? "dev";

export const product = {
  name: "OutBuild",
  description: "Better software. Built together. The open-source, local-first agentic engineering workspace.",
  repository: "https://github.com/DhanushSantosh/AgentComms",
  editBase: `https://github.com/DhanushSantosh/AgentComms/edit/${sourceBranch}/docs/site`,
  issueBase: "https://github.com/DhanushSantosh/AgentComms/issues/new",
  marketingSite: import.meta.env.PUBLIC_MARKETING_SITE_URL,
  version: import.meta.env.PUBLIC_PRODUCT_VERSION,
  channel
} as const;
