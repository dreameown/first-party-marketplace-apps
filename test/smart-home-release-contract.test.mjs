import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";

const appRoot = path.resolve("apps/smart-home-runtime");
const manifest = JSON.parse(fs.readFileSync(path.join(appRoot, "manifests/app-store.json"), "utf8"));

test("smart home local installer declares every lifecycle script it ships", () => {
  const component = manifest.component;
  const lifecycleFields = [
    "installScript",
    "continueScript",
    "startScript",
    "updateScript",
    "stopScript",
    "uninstallScript",
  ];

  for (const field of lifecycleFields) {
    const relativePath = component[field];
    assert.equal(typeof relativePath, "string", `${field} must be declared`);
    assert.notEqual(relativePath.trim(), "", `${field} must not be empty`);
    assert.ok(fs.statSync(path.join(appRoot, relativePath)).isFile(), `${field} must be packaged`);
  }
});

test("smart home declares external page presentation in its published component metadata", () => {
  assert.equal(manifest.appLaunchMode, undefined);
  assert.equal(manifest.component.appLaunchMode, 3);
  assert.equal(manifest.component.edgeProxy, undefined);
  assert.deepEqual(
    manifest.component.entrypoints.map((entrypoint) => [entrypoint.id, entrypoint.port, entrypoint.launchMode, entrypoint.relaySupported]),
    [
      ["home-assistant", 8123, 3, false],
      ["node-red", 1880, 3, false],
    ],
  );
});

test("smart home release archive is reproducible", () => {
  const buildScript = path.join(appRoot, "scripts/build-package.sh");
  const version = manifest.version;
  const packageUrl = manifest.component.installerPackageUrl;
  const packagePath = new URL(packageUrl).pathname;
  const archive = path.join(appRoot, `dist/smart-home-runtime_${version}.tar.gz`);
  const checksum = () => crypto.createHash("sha256").update(fs.readFileSync(archive)).digest("hex");

  assert.ok(packagePath.startsWith("/smart-home-runtime/"));
  assert.equal(packagePath.includes("/home-assistant-runtime/"), false);

  execFileSync("bash", [buildScript, "--installer-package-url", packageUrl], { stdio: "inherit" });
  const first = checksum();
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1100);
  execFileSync("bash", [buildScript, "--installer-package-url", packageUrl], { stdio: "inherit" });
  assert.equal(checksum(), first);

  const packagedManifest = JSON.parse(
    fs.readFileSync(path.join(appRoot, "dist", "app-store.packaged.json"), "utf8"),
  );
  assert.equal(packagedManifest.component.installerPackageSha256, first);
  assert.equal(packagedManifest.component.installerPackageUrl, packageUrl);
  assert.equal(packagedManifest.component.appLaunchMode, 3);
  assert.equal(packagedManifest.component.edgeProxy, undefined);
  assert.equal(packagedManifest.component.entrypoints.length, 2);
  assert.equal(packagedManifest.artifacts[0].type, "installer_package");
  assert.equal(packagedManifest.artifacts[0].url, packageUrl);
  assert.equal(packagedManifest.artifacts[0].sha256, first);
});

test("smart home release archive excludes development test artifacts", () => {
  const version = manifest.version;
  const archive = path.join(appRoot, `dist/smart-home-runtime_${version}.tar.gz`);
  if (!fs.existsSync(archive)) {
    execFileSync("bash", [path.join(appRoot, "scripts/build-package.sh"), "--installer-package-url", manifest.component.installerPackageUrl], { stdio: "inherit" });
  }
  const list = execFileSync("tar", ["-tzf", archive], { encoding: "utf8" })
    .split("\n")
    .map((entry) => entry.replace(/^\.\//, ""))
    .filter(Boolean);
  const testArtifacts = list.filter((entry) => {
    const parts = entry.split("/");
    return entry.endsWith("_test.go") ||
      entry.endsWith(".test.js") ||
      entry.endsWith(".pyc") ||
      parts.includes("test") ||
      parts.includes("__pycache__");
  });
  assert.deepEqual(testArtifacts, []);
});

test("smart home release rejects installer package URLs outside its app namespace", () => {
  const buildScript = path.join(appRoot, "scripts/build-package.sh");
  const version = manifest.version;
  const invalidPackageUrl = `https://installer.nexusgen.net/home-assistant-runtime/smart-home-runtime_${version}.tar.gz`;
  const result = spawnSync("bash", [buildScript, "--installer-package-url", invalidPackageUrl], {
    encoding: "utf8",
  });

  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /installer package URL must be under \/smart-home-runtime\//);
});

test("smart home lifecycle serializes compose mutations with one shared runtime lock", () => {
  const startRuntime = fs.readFileSync(path.join(appRoot, "scripts/start-runtime.sh"), "utf8");
  const stopRuntime = fs.readFileSync(path.join(appRoot, "scripts/stop-runtime.sh"), "utf8");

  assert.ok(fs.statSync(path.join(appRoot, "scripts/runtime-lock.sh")).isFile());
  assert.ok(startRuntime.includes('source "$ROOT/scripts/runtime-lock.sh"'));
  assert.ok(stopRuntime.includes('source "$ROOT/scripts/runtime-lock.sh"'));
  assert.ok(startRuntime.includes('acquire_runtime_lock "$STATE"'));
  assert.ok(stopRuntime.includes('acquire_runtime_lock "$STATE"'));
});

test("smart home update uses staged replace with rollback instead of reinstalling", () => {
  const updateApp = fs.readFileSync(path.join(appRoot, "scripts/update-app.sh"), "utf8");

  assert.equal(updateApp.includes("install-app.sh"), false);
  assert.match(updateApp, /staging_root=/);
  assert.match(updateApp, /backup_root=/);
  assert.match(updateApp, /rollback_install_root/);
  assert.match(updateApp, /--source-root/);
  assert.match(updateApp, /--install-root/);
});

test("smart home compose publishes Home Assistant and Node-RED on the LAN interface", () => {
  const renderCompose = fs.readFileSync(path.join(appRoot, "scripts/render_compose.py"), "utf8");

  assert.ok(renderCompose.includes('"0.0.0.0:{layout["ha_port"]}:8123"'));
  assert.ok(renderCompose.includes('"0.0.0.0:{layout["node_red_port"]}:1880"'));
  assert.equal(renderCompose.includes('"127.0.0.1:{layout["ha_port"]}:8123"'), false);
  assert.equal(renderCompose.includes('"127.0.0.1:{layout["node_red_port"]}:1880"'), false);
});

test("smart home release script directory contains no test files", () => {
  const scriptsRoot = path.join(appRoot, "scripts");
  const testFiles = fs.readdirSync(scriptsRoot).filter((name) => name.startsWith("test_"));

  assert.deepEqual(testFiles, []);
});
