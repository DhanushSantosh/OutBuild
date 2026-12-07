import { getLatestVersion } from "@/lib/latestRelease";

const repositoryUrl = "https://github.com/DhanushSantosh/AgentComms";

type InstallerMethod = {
  id: "unix" | "windows";
  name: string;
  environment: string;
  requirements: string;
  command: string;
};

type DownloadRelease = {
  version: string;
  tag: string;
  channel: "Beta" | "Stable";
  releaseUrl: string;
  allReleasesUrl: string;
  checksumsUrl: string;
  sourceUrl: string;
  installerStatus: string;
  installerDetail: string;
};

export async function getDownloadData(): Promise<{
  installerMethods: readonly InstallerMethod[];
  downloadRelease: DownloadRelease;
}> {
  const version = await getLatestVersion();
  const releaseTag = `v${version}`;
  const repositoryRawUrl = `https://raw.githubusercontent.com/DhanushSantosh/AgentComms/main`;
  const releaseBaseUrl = `${repositoryUrl}/releases/download/${releaseTag}`;

  // The maintained installer accepts a fixed artifact tag, including the
  // original signed assets for historical releases.
  const installerMethods: readonly InstallerMethod[] = [
    {
      id: "unix",
      name: "Linux + macOS",
      environment: "Terminal",
      requirements: "curl · Python 3",
      command: `curl -fsSL ${repositoryRawUrl}/install.sh | OUTBUILD_VERSION=${releaseTag} sh`
    },
    {
      id: "windows",
      name: "Windows",
      environment: "PowerShell",
      requirements: "PowerShell 7",
      command: `Invoke-WebRequest ${repositoryRawUrl}/install.ps1 -OutFile install.ps1\n.\\install.ps1 -Version ${releaseTag}`
    }
  ];

  // Before v1, every release is beta-maturity, not "Stable" -- SemVer's own
  // 0.x.y convention means anything may still change without notice.
  const channel: DownloadRelease["channel"] = version.split(".")[0] === "0" ? "Beta" : "Stable";

  const downloadRelease: DownloadRelease = {
    version,
    tag: releaseTag,
    channel,
    releaseUrl: `${repositoryUrl}/releases/tag/${releaseTag}`,
    allReleasesUrl: `${repositoryUrl}/releases`,
    checksumsUrl: `${releaseBaseUrl}/checksums.txt`,
    sourceUrl: `${repositoryUrl}/tree/${releaseTag}`,
    installerStatus: "Verified release",
    installerDetail: `Both installers authenticate the verifier pinned to ${releaseTag} before it checks the signed CLI bundle.`
  };

  return { installerMethods, downloadRelease };
}

// Not a fourth installer -- a distinct path for contributors who want dev's
// current tip rather than a signed release, shown alongside the installers
// with its own commands inline rather than only a link out to CONTRIBUTING.md.
export const buildFromSourceMethod = {
  id: "source" as const,
  name: "Build from source",
  environment: "Terminal · dev's tip",
  requirements: "git · Go (see go.mod)",
  command: `git clone ${repositoryUrl}.git OutBuild\ncd OutBuild\ngo build -o ./bin/outbuild ./cmd/outbuild\n./bin/outbuild version`,
  detailUrl: `${repositoryUrl}/blob/main/CONTRIBUTING.md#build-from-source`
} as const;
