import test from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { createRequire } from "node:module";
import { build } from "esbuild";

const require = createRequire(import.meta.url);
const bundle = await build({
  entryPoints: [new URL("../src/lib/latestRelease.ts", import.meta.url).pathname],
  bundle: true, platform: "node", format: "cjs", write: false
});
const source = bundle.outputFiles[0].text;

function fixture(...responses) {
  let options;
  const urls = [];
  const fakeHttps = { get(url, config, callback) {
    options = config;
    const [status, body] = responses[urls.length];
    urls.push(url);
    const request = new EventEmitter();
    request.setTimeout = () => request;
    queueMicrotask(() => {
      const response = new EventEmitter();
      response.statusCode = status;
      response.resume = () => {};
      response.setEncoding = () => {};
      callback(response);
      response.emit("data", body);
      response.emit("end");
    });
    return request;
  } };
  const module = { exports: {} };
  new Function("require", "module", "exports", source)(
    (name) => name === "node:https" ? fakeHttps : require(name), module, module.exports
  );
  return { getLatestVersion: module.exports.getLatestVersion, headers: () => options.headers, calls: () => urls.length, urls: () => urls };
}

test("release lookup uses a server-only token and shares one request", async () => {
  const previous = process.env.OUTBUILD_RELEASE_API_TOKEN;
  process.env.OUTBUILD_RELEASE_API_TOKEN = "synthetic-build-token";
  try {
    const lookup = fixture([200, '{"tag_name":"v0.8.2"}']);
    assert.deepEqual(await Promise.all([lookup.getLatestVersion(), lookup.getLatestVersion()]), ["0.8.2", "0.8.2"]);
    assert.equal(lookup.headers().Authorization, "Bearer synthetic-build-token");
    assert.equal(lookup.calls(), 1);
  } finally {
    if (previous === undefined) delete process.env.OUTBUILD_RELEASE_API_TOKEN;
    else process.env.OUTBUILD_RELEASE_API_TOKEN = previous;
  }
});

test("anonymous builds omit authorization; bad responses fail closed", async () => {
  const previous = process.env.OUTBUILD_RELEASE_API_TOKEN;
  delete process.env.OUTBUILD_RELEASE_API_TOKEN;
  try {
    const lookup = fixture([200, '{"tag_name":"v0.8.2"}']);
    assert.equal(await lookup.getLatestVersion(), "0.8.2");
    assert.equal(lookup.headers().Authorization, undefined);
    await assert.rejects(fixture([403, "denied"]).getLatestVersion(), /returned 403/);
    await assert.rejects(fixture([200, "not-json"]).getLatestVersion(), SyntaxError);
    await assert.rejects(fixture([200, '{"tag_name":"not-a-version"}']).getLatestVersion(), /invalid release tag/);
  } finally {
    if (previous !== undefined) process.env.OUTBUILD_RELEASE_API_TOKEN = previous;
  }
});


test("falls back to published stable history when GitHub has no latest release", async () => {
  const lookup = fixture([404, "{}"], [200, JSON.stringify([
    { tag_name: "v9.0.0", draft: true },
    { tag_name: "v2.0.0-rc.1", prerelease: true },
    { tag_name: "v1.1.0", assets: [] },
    { tag_name: "v1.0.0", assets: [] }
  ])]);
  assert.deepEqual(await Promise.all([lookup.getLatestVersion(), lookup.getLatestVersion()]), ["1.1.0", "1.1.0"]);
  assert.deepEqual(lookup.urls().map((url) => new URL(url).pathname), [
    "/repos/DhanushSantosh/OutBuild/releases/latest", "/repos/DhanushSantosh/OutBuild/releases"
  ]);
  assert.equal(await fixture([404, "{}"], [200, "[]"]).getLatestVersion(), null);
  await assert.rejects(fixture([404, "{}"], [403, "{}"]).getLatestVersion(), /returned 403/);
});
