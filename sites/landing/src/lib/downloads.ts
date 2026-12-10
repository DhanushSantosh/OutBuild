import { getLatestRelease } from "@/lib/latestRelease";

const repositoryUrl = "https://github.com/DhanushSantosh/OutBuild";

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
  channel: "Preview" | "Stable" | "Archive" | "Unreleased";
  installable: boolean;
  releaseUrl: string;
  allReleasesUrl: string;
  installerStatus: string;
  installerDetail: string;
};

export async function getDownloadData(): Promise<{
  installerMethods: readonly InstallerMethod[];
  downloadRelease: DownloadRelease;
}> {
  const release = await getLatestRelease();
  const version = release?.tag_name.replace(/^v/, "") ?? "";
  const releaseTag = release?.tag_name ?? "Unreleased";
  const repositoryRawUrl = "https://raw.githubusercontent.com/DhanushSantosh/OutBuild/" + releaseTag;
  const assets = new Set(release?.assets?.map(({ name }) => name));
  const targets = ["linux-amd64", "linux-arm64", "darwin-amd64", "darwin-arm64", "windows-amd64.exe", "windows-arm64.exe"];
  const installable = releaseTag.startsWith("v") && assets.has("checksums.txt") && targets.every((target) =>
    ["outbuild-" + target, "outbuild-" + target + ".bundle", "outbuild-verify-" + target].every((asset) => assets.has(asset))
  );

  const installerMethods: readonly InstallerMethod[] = installable ? [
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
  ] : [];

  const channel: DownloadRelease["channel"] = !release ? "Unreleased" : !installable ? "Archive" : version.includes("-") ? "Preview" : "Stable";

  const downloadRelease: DownloadRelease = {
    version,
    tag: releaseTag,
    channel,
    installable,
    releaseUrl: release ? `${repositoryUrl}/releases/tag/${releaseTag}` : repositoryUrl + "/releases",
    allReleasesUrl: `${repositoryUrl}/releases`,
    installerStatus: installable ? "Verified release" : "No binary downloads",
    installerDetail: installable ? `Both installers authenticate the verifier pinned to ${releaseTag} before verifying the signed bundle. Installs outbuild and ob to your user PATH.` : "Build OutBuild from source to try the current candidate."
  };

  return { installerMethods, downloadRelease };
}

export const buildFromSourceMethod = {
  id: "source" as const,
  name: "Build from source",
  environment: "Terminal · dev's tip",
  requirements: "git · Go (see go.mod)",
  command: `git clone --branch dev ${repositoryUrl}.git OutBuild\ncd OutBuild\ngo build -o ./bin/outbuild ./cmd/outbuild\n./bin/outbuild version`,
  detailUrl: `${repositoryUrl}/blob/dev/CONTRIBUTING.md#build-from-source`
} as const;
