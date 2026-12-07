import type { APIRoute } from "astro";
import { getCollection } from "astro:content";

export const GET: APIRoute = async ({ site }) => {
  const entries = await getCollection("docs");
  const ordered = entries.sort((left, right) => left.data.section.localeCompare(right.data.section) || left.data.order - right.data.order);
  const url = (path: string) => (site ? new URL(path, site).toString() : path);
  const lines = [
    "# OutBuild",
    "",
    "> Better software. Built together. The open-source, local-first agentic engineering workspace.",
    "",
    "The pages below document shipped product behavior. RFCs and backlog items are intentionally excluded.",
    ""
  ];
  for (const entry of ordered) {
    lines.push(`- [${entry.data.title}](${url(`/raw/${entry.id}.md`)}): ${entry.data.description}`);
  }
  lines.push("", "## Full corpus", "", `- [llms-full.txt](${url("/llms-full.txt")})`, "");
  return new Response(lines.join("\n"), { headers: { "Content-Type": "text/plain; charset=utf-8" } });
};
