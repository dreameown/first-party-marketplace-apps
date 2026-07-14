import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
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

test("smart home declares external presentation in its published component metadata", () => {
  assert.equal(manifest.appLaunchMode, undefined);
  assert.equal(manifest.component.appLaunchMode, 3);
});

test("smart home release archive is reproducible", () => {
  const buildScript = path.join(appRoot, "scripts/build-package.sh");
  const version = manifest.version;
  const packageUrl = manifest.component.installerPackageUrl;
  const archive = path.join(appRoot, `dist/smart-home-runtime_${version}.tar.gz`);
  const checksum = () => crypto.createHash("sha256").update(fs.readFileSync(archive)).digest("hex");

  execFileSync("bash", [buildScript, "--installer-package-url", packageUrl], { stdio: "inherit" });
  const first = checksum();
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1100);
  execFileSync("bash", [buildScript, "--installer-package-url", packageUrl], { stdio: "inherit" });
  assert.equal(checksum(), first);

  const packagedManifest = JSON.parse(
    fs.readFileSync(path.join(appRoot, "dist", "app-store.packaged.json"), "utf8"),
  );
  assert.equal(packagedManifest.component.installerPackageSha256, first);
  assert.equal(packagedManifest.component.appLaunchMode, 3);
  assert.equal(packagedManifest.artifacts[0].type, "installer_package");
  assert.equal(packagedManifest.artifacts[0].sha256, first);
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
