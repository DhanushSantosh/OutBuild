import { get } from "node:https";

const releasesApiUrl = "https://api.github.com/repos/DhanushSantosh/OutBuild/releases";
const releaseTag = /^v?\d+\.\d+\.\d+(?:-(?:preview|rc)\.\d+)?$/;
let latestReleaseRequest: Promise<GithubRelease | null> | undefined;

type GithubRelease = { tag_name: string; assets?: { name: string }[]; draft?: boolean; prerelease?: boolean };

// Next exports static HTML, so share the build-time lookup without caching it across builds.
export function getLatestRelease(): Promise<GithubRelease | null> {
  return latestReleaseRequest ??= loadLatestRelease();
}

export async function getLatestVersion(): Promise<string | null> {
  return (await getLatestRelease())?.tag_name.replace(/^v/, "") ?? null;
}

function isRelease(value: unknown): value is GithubRelease {
  return typeof value === "object" && value !== null && "tag_name" in value
    && typeof value.tag_name === "string" && releaseTag.test(value.tag_name);
}

async function loadLatestRelease(): Promise<GithubRelease | null> {
  const latest = await requestReleaseJSON(releasesApiUrl + "/latest", true);
  if (latest !== undefined) {
    if (!isRelease(latest)) throw new Error("GitHub releases API returned an invalid release tag");
    return latest;
  }

  // GitHub can return 404 for /latest while historical releases remain listed.
  const history = await requestReleaseJSON(releasesApiUrl + "?per_page=100");
  if (!Array.isArray(history)) throw new Error("GitHub releases API returned an invalid release list");
  return history.find((release) => isRelease(release) && !release.draft && !release.prerelease) ?? null;
}

function requestReleaseJSON(url: string, allowNotFound = false): Promise<unknown> {
  const token = process.env.OUTBUILD_RELEASE_API_TOKEN;
  return new Promise((resolve, reject) => {
    const request = get(url, {
      headers: {
        Accept: "application/vnd.github+json", "User-Agent": "OutBuild-site-build",
        ...(token ? { Authorization: "Bearer " + token } : {})
      }
    }, (response) => {
      if (response.statusCode !== 200) {
        response.resume();
        if (allowNotFound && response.statusCode === 404) resolve(undefined);
        else reject(new Error("GitHub releases API returned " + response.statusCode + " for " + url));
        return;
      }
      let body = "";
      response.setEncoding("utf8");
      response.on("data", (chunk: string) => { body += chunk; });
      response.on("error", reject);
      response.on("end", () => {
        try { resolve(JSON.parse(body)); } catch (error) { reject(error); }
      });
    });
    request.setTimeout(15_000, () => request.destroy(new Error("GitHub release lookup timed out")));
    request.on("error", reject);
  });
}
