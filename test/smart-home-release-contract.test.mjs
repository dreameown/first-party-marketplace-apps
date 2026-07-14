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

test("smart home release archive is reproducible", () => {
  const buildScript = path.join(appRoot, "scripts/build-package.sh");
  const packageUrl = "https://installer.nexusgen.net/smart-home-runtime/smart-home-runtime_202607.19.tar.gz";
  const archive = path.join(appRoot, "dist/smart-home-runtime_202607.19.tar.gz");
  const checksum = () => crypto.createHash("sha256").update(fs.readFileSync(archive)).digest("hex");

  execFileSync("bash", [buildScript, "--installer-package-url", packageUrl], { stdio: "inherit" });
  const first = checksum();
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1100);
  execFileSync("bash", [buildScript, "--installer-package-url", packageUrl], { stdio: "inherit" });
  assert.equal(checksum(), first);
});
