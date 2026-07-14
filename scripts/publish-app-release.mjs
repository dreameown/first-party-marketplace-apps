#!/usr/bin/env node
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const scriptDir = path.dirname(fileURLToPath(import.meta.url));
const projectRoot = path.resolve(scriptDir, "..");

function usage() {
  console.log(`usage: publish-app-release.mjs --app <app-dir> [options]

Options:
  --profile <name>              Profile from publish.config.json.
  --config <path>               Publish config path. Defaults to publish.config.json.
  --build                       Run the app build script before publishing.
  --include-image-archives      Pass through to build-package.sh.
  --package <path>              Installer package tar.gz to publish.
  --manifest <path>             App Store manifest to publish. Defaults to dist/app-store.packaged.json.
  --public-url <url>            Public installer package URL. Overrides profile URL calculation.
  --upload                      Upload package and .sha256 sidecar.
  --skip-upload                 Do not upload package.
  --publish                     Upsert App Store data.
  --skip-publish                Do not upsert App Store data.
  --verify                      Verify public App Store API after publish.
  --skip-verify                 Do not verify public API.
  --dry-run                     Print planned actions without changing remote systems.
  --admin-password <value>      App Store admin password. Prefer passwordFile in local config.
  -h, --help                    Show this help.

Examples:
  ./scripts/publish-app-release.mjs --profile shan-cloud --app jackett-runtime --build
  ./scripts/publish-app-release.mjs --profile shan-cloud --app sensenova-u1-runtime --build --include-image-archives
`);
}

function fail(message) {
  console.error(`[publish-app-release][error] ${message}`);
  process.exit(1);
}

function parseArgs(argv) {
  const out = {
    config: path.join(projectRoot, "publish.config.json"),
    profile: "",
    app: "",
    build: false,
    includeImageArchives: false,
    packagePath: "",
    manifestPath: "",
    publicUrl: "",
    upload: undefined,
    publish: undefined,
    verify: undefined,
    dryRun: false,
    adminPassword: "",
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    switch (arg) {
      case "--profile":
        out.profile = String(argv[++i] || "").trim();
        break;
      case "--config":
        out.config = path.resolve(String(argv[++i] || ""));
        break;
      case "--app":
        out.app = String(argv[++i] || "").trim();
        break;
      case "--build":
        out.build = true;
        break;
      case "--include-image-archives":
        out.includeImageArchives = true;
        break;
      case "--package":
        out.packagePath = path.resolve(String(argv[++i] || ""));
        break;
      case "--manifest":
        out.manifestPath = path.resolve(String(argv[++i] || ""));
        break;
      case "--public-url":
        out.publicUrl = String(argv[++i] || "").trim();
        break;
      case "--upload":
        out.upload = true;
        break;
      case "--skip-upload":
        out.upload = false;
        break;
      case "--publish":
        out.publish = true;
        break;
      case "--skip-publish":
        out.publish = false;
        break;
      case "--verify":
        out.verify = true;
        break;
      case "--skip-verify":
        out.verify = false;
        break;
      case "--dry-run":
        out.dryRun = true;
        break;
      case "--admin-password":
        out.adminPassword = String(argv[++i] || "");
        break;
      case "-h":
      case "--help":
        usage();
        process.exit(0);
        break;
      default:
        fail(`unknown argument: ${arg}`);
    }
  }
  return out;
}

function readJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, "utf8"));
}

function writeJson(filePath, value) {
  fs.writeFileSync(filePath, `${JSON.stringify(value, null, 2)}\n`);
}

function fileSha256(filePath) {
  const hash = crypto.createHash("sha256");
  const input = fs.readFileSync(filePath);
  hash.update(input);
  return hash.digest("hex");
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: options.cwd || projectRoot,
    stdio: options.capture ? ["ignore", "pipe", "pipe"] : "inherit",
    encoding: "utf8",
  });
  if (result.status !== 0) {
    const stderr = result.stderr ? `\n${result.stderr}` : "";
    fail(`${command} ${args.join(" ")} failed with exit ${result.status}${stderr}`);
  }
  return result.stdout || "";
}

function loadConfig(configPath) {
  if (!fs.existsSync(configPath)) return {};
  return readJson(configPath);
}

function profileFromConfig(config, profileName) {
  if (!profileName) return {};
  const profile = config?.profiles?.[profileName];
  if (!profile) fail(`profile not found in config: ${profileName}`);
  return profile;
}

function validateUrl(value, label) {
  try {
    const parsed = new URL(value);
    if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
      fail(`${label} must be http or https: ${value}`);
    }
  } catch {
    fail(`${label} is not a valid URL: ${value}`);
  }
}

function packageNameFor(appName, version) {
  return `${appName}_${version}.tar.gz`;
}

function renderPathTemplate(template, values) {
  return template
    .replaceAll("{app}", values.app)
    .replaceAll("{file}", values.file)
    .replaceAll("{version}", values.version)
    .replaceAll("{versionMajor}", values.versionMajor);
}

function publicUrlFromProfile(profile, appName, version, packageName) {
  const baseUrl = String(profile.publicBaseUrl || "").replace(/\/+$/, "");
  if (!baseUrl) return "";
  const templates = profile.appPathTemplates || {};
  const template = String(templates[appName] || templates.default || "{app}/{file}");
  const versionMajor = version.includes(".") ? version.slice(0, version.indexOf(".")) : version;
  const relativePath = renderPathTemplate(template, {
    app: appName,
    file: packageName,
    version,
    versionMajor,
  }).replace(/^\/+/, "");
  return `${baseUrl}/${relativePath}`;
}

function relativePathFromPublicUrl(profile, publicUrl) {
  const baseUrl = String(profile.publicBaseUrl || "").replace(/\/+$/, "");
  if (!baseUrl) fail("profile.publicBaseUrl is required for upload path calculation");
  const base = new URL(`${baseUrl}/`);
  const target = new URL(publicUrl);
  if (base.origin !== target.origin) {
    fail(`public URL origin does not match profile.publicBaseUrl: ${publicUrl}`);
  }
  const basePath = base.pathname.replace(/\/+$/, "");
  if (!target.pathname.startsWith(`${basePath}/`)) {
    fail(`public URL path is outside profile.publicBaseUrl: ${publicUrl}`);
  }
  return decodeURIComponent(target.pathname.slice(basePath.length + 1));
}

function updateInstallerFields(manifest, publicUrl, sha256) {
  if (!manifest.component || typeof manifest.component !== "object") {
    manifest.component = {};
  }
  manifest.component.installerPackageUrl = publicUrl;
  manifest.component.installerPackageSha256 = sha256;
  manifest.component.installerPackageVersion = manifest.component.installerPackageVersion || manifest.version;
  manifest.component.installerPackageArchiveType = Number(manifest.component.installerPackageArchiveType || 1);

  if (Array.isArray(manifest.artifacts)) {
    manifest.artifacts = manifest.artifacts.map((artifact) => {
      if (artifact?.type !== "installer_package") return artifact;
      return {
        ...artifact,
        url: publicUrl,
        sha256,
        metadata: {
          ...(artifact.metadata || {}),
          version: artifact.metadata?.version || manifest.version,
          archiveType: artifact.metadata?.archiveType || manifest.component.installerPackageArchiveType,
        },
      };
    });
  }
}

function isSubpath(parentPath, childPath) {
  const relative = path.relative(parentPath, childPath);
  return relative === "" || Boolean(relative && !relative.startsWith("..") && !path.isAbsolute(relative));
}

function isSha256(value) {
  const checksum = String(value || "").trim();
  return checksum.length === 64 && [...checksum].every((character) =>
    (character >= "0" && character <= "9") || (character >= "a" && character <= "f"));
}

function validateSealedInstallerManifest(manifestPath, appRoot, manifest) {
  const distRoot = path.join(appRoot, "dist");
  if (!isSubpath(distRoot, manifestPath)) {
    fail(`publish manifest must be a sealed dist manifest, got: ${manifestPath}`);
  }
  const component = manifest.component || {};
  const packageSha = String(component.installerPackageSha256 || "").trim();
  if (!isSha256(packageSha)) {
    fail("sealed manifest component.installerPackageSha256 must be a 64-character lowercase sha256");
  }
  for (const field of ["installScript", "continueScript", "startScript", "updateScript", "stopScript", "uninstallScript"]) {
    const script = String(component[field] || "").trim();
    if (!script || path.isAbsolute(script) || script.split(path.sep).includes("..")) {
      fail(`sealed manifest component.${field} must be a package-relative script`);
    }
  }
  const installerArtifact = Array.isArray(manifest.artifacts)
    ? manifest.artifacts.find((artifact) => artifact?.type === "installer_package")
    : undefined;
  if (!installerArtifact) fail("sealed manifest must include an installer_package artifact");
  if (installerArtifact.sha256 !== packageSha) {
    fail("installer_package artifact sha256 must match component.installerPackageSha256");
  }
  if (installerArtifact.url !== component.installerPackageUrl) {
    fail("installer_package artifact url must match component.installerPackageUrl");
  }
}

function componentFromManifest(appManifest) {
  const component = { ...(appManifest.component || {}) };
  for (const key of [
    "runtimeImagesManifest",
    "modelRequirementsManifest",
    "agentCapabilityExtensions",
    "agentRuntime",
    "runtimeToolAccess",
  ]) {
    if (appManifest[key] !== undefined) component[key] = appManifest[key];
  }
  if (Array.isArray(appManifest.skills)) component.skills = appManifest.skills;
  if (Array.isArray(appManifest.skillSources)) component.skillSources = appManifest.skillSources;
  return component;
}

function runtimeImageFromManifest(appManifest, runtimeRoot) {
  const rel = String(appManifest.runtimeImagesManifest || "").trim();
  if (!rel) return "";
  const imageManifestPath = path.join(runtimeRoot, rel);
  if (!fs.existsSync(imageManifestPath)) return "";
  const data = readJson(imageManifestPath);
  const images = Array.isArray(data.images) ? data.images : [];
  const preferredId = String(appManifest.component?.runtimeImageId || "").trim();
  const image =
    (preferredId ? images.find((item) => item.id === preferredId) : undefined) ||
    images.find((item) => String(item.id || "").includes("runtime")) ||
    images[0];
  return String(image?.image || "").trim();
}

function bubbleTemplatesFromManifest(appManifest, runtimeRoot) {
  const entries = Array.isArray(appManifest.bubbleTemplates) ? appManifest.bubbleTemplates : [];
  return entries.map((entry) => {
    const rel = String(entry.manifestPath || "").trim();
    if (!rel) return entry;
    const templatePath = path.join(runtimeRoot, rel);
    if (!fs.existsSync(templatePath)) fail(`bubble template file missing: ${templatePath}`);
    return { ...entry, template: readJson(templatePath) };
  });
}

function storeBodyFromManifest(manifestPath, appManifest) {
  const runtimeRoot = path.resolve(path.dirname(manifestPath), "..");
  const component = componentFromManifest(appManifest);
  const bubbleTemplates = bubbleTemplatesFromManifest(appManifest, runtimeRoot);
  if (bubbleTemplates.length > 0) component.bubbleTemplates = bubbleTemplates;
  const dockerImage = String(appManifest.dockerImage || "").trim() || runtimeImageFromManifest(appManifest, runtimeRoot);
  return {
    id: appManifest.id,
    name: appManifest.name,
    displayName: appManifest.displayName,
    desktopName: appManifest.desktopName,
    subtitle: appManifest.subtitle,
    shortDescription: appManifest.shortDescription,
    banner: appManifest.banner,
    screenshots: Array.isArray(appManifest.screenshots) ? appManifest.screenshots : undefined,
    tags: Array.isArray(appManifest.tags) ? appManifest.tags : undefined,
    sortOrder: Number(appManifest.sortOrder || 0),
    featured: appManifest.featured === true,
    publisher: appManifest.publisher,
    homepageUrl: appManifest.homepageUrl,
    supportUrl: appManifest.supportUrl,
    description: appManifest.description,
    type: appManifest.type,
    category: appManifest.category,
    icon: appManifest.icon,
    version: appManifest.version,
    size: appManifest.size,
    isOfficial: appManifest.isOfficial === true,
    dockerImage,
    ports: appManifest.ports,
    volumes: appManifest.volumes,
    envVars: appManifest.envVars,
    webPort: appManifest.webPort ? Number(appManifest.webPort) : undefined,
    installMode: Number(appManifest.installMode || 2),
    lifecyclePolicy: appManifest.lifecyclePolicy === undefined ? undefined : Number(appManifest.lifecyclePolicy),
    appSurfaceMode: appManifest.appSurfaceMode === undefined ? undefined : Number(appManifest.appSurfaceMode),
    component,
    agentCapabilityExtensions: appManifest.agentCapabilityExtensions,
    agentCapabilities: Array.isArray(appManifest.agentCapabilities) ? appManifest.agentCapabilities : [],
    bundleComponents: Array.isArray(appManifest.bundleComponents) ? appManifest.bundleComponents : undefined,
    artifacts: Array.isArray(appManifest.artifacts) ? appManifest.artifacts.map((item) => ({ ...item, required: item.required !== false })) : [],
    enabled: appManifest.enabled !== false,
    channel: appManifest.channel || "stable",
    supportedPlatforms: Array.isArray(appManifest.supportedPlatforms) ? appManifest.supportedPlatforms : ["linux"],
    minClientVersion: appManifest.minClientVersion,
    maxClientVersion: appManifest.maxClientVersion,
  };
}

function formFromStoreBody(body) {
  const form = new URLSearchParams();
  const put = (key, value) => {
    if (value === undefined || value === null) return;
    if (Array.isArray(value)) {
      form.append(key, key === "screenshots" || key === "tags" || key === "volumes" || key === "supportedPlatforms"
        ? value.join("\n")
        : JSON.stringify(value));
    } else if (typeof value === "object") {
      form.append(key, JSON.stringify(value));
    } else if (typeof value === "boolean") {
      form.append(key, value ? "on" : "off");
    } else {
      form.append(key, String(value));
    }
  };
  for (const key of [
    "id", "name", "displayName", "desktopName", "subtitle", "shortDescription", "banner",
    "screenshots", "tags", "sortOrder", "featured", "publisher", "homepageUrl", "supportUrl",
    "description", "type", "category", "icon", "version", "size", "isOfficial", "dockerImage",
    "ports", "volumes", "envVars", "webPort", "installMode", "lifecyclePolicy", "appSurfaceMode",
    "component", "artifacts", "agentCapabilityExtensions",
    "agentCapabilities", "bundleComponents", "modelProvider", "modelId", "apiEndpoint",
    "parameterSize", "enabled", "channel", "supportedPlatforms", "minClientVersion", "maxClientVersion",
  ]) {
    put(key, body[key]);
  }
  return form;
}

function readPassword(appStore, args) {
  if (args.adminPassword) return args.adminPassword;
  const passwordFile = String(appStore?.passwordFile || "").trim();
  if (!passwordFile) return "";
  const resolved = path.resolve(projectRoot, passwordFile);
  if (!fs.existsSync(resolved)) fail(`admin password file does not exist: ${resolved}`);
  return fs.readFileSync(resolved, "utf8").trim();
}

async function publishToAdmin(appStore, body, args) {
  const adminBaseUrl = String(appStore?.adminBaseUrl || "").replace(/\/+$/, "");
  const username = String(appStore?.username || "").trim();
  const password = readPassword(appStore, args);
  if (!adminBaseUrl || !username || !password) {
    fail("appStore.adminBaseUrl, username, and password/passwordFile are required for publishing");
  }

  const loginForm = new URLSearchParams({ username, password });
  const loginRes = await fetch(`${adminBaseUrl}/login`, {
    method: "POST",
    redirect: "manual",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: loginForm,
  });
  const cookie = loginRes.headers.get("set-cookie")?.split(";")[0];
  if (!cookie) fail(`admin login did not return cookie, status=${loginRes.status}`);

  const res = await fetch(`${adminBaseUrl}/app-store/apps/upsert`, {
    method: "POST",
    redirect: "manual",
    headers: {
      "content-type": "application/x-www-form-urlencoded",
      cookie,
    },
    body: formFromStoreBody(body),
  });
  const text = await res.text();
  if (![200, 302, 303].includes(res.status)) {
    fail(`App Store upsert failed: status=${res.status} body=${text.slice(0, 500)}`);
  }
  return { status: res.status, location: res.headers.get("location") };
}

async function verifyPublicApi(appStore, body) {
  const publicBaseUrl = String(appStore?.publicApiBaseUrl || "https://mixer.nexusgen.net/app-store").replace(/\/+$/, "");
  const query = encodeURIComponent(body.displayName || body.name || body.id);
  const res = await fetch(`${publicBaseUrl}/api/apps?search=${query}`);
  const json = await res.json();
  const list = Array.isArray(json) ? json : (json.apps || json.data || []);
  const app = list.find((item) => item.id === body.id);
  if (!app) fail(`public API did not return app: ${body.id}`);
  const mismatches = [];
  if (app.version !== body.version) mismatches.push(`version ${app.version} != ${body.version}`);
  if (app.component?.installerPackageUrl !== body.component?.installerPackageUrl) mismatches.push("installerPackageUrl mismatch");
  if (app.component?.installerPackageSha256 !== body.component?.installerPackageSha256) mismatches.push("installerPackageSha256 mismatch");
  for (const field of ["installScript", "continueScript", "startScript", "updateScript", "stopScript", "uninstallScript"]) {
    if (app.component?.[field] !== body.component?.[field]) mismatches.push(`${field} mismatch`);
  }
  const artifactCount = Array.isArray(app.artifacts) ? app.artifacts.length : 0;
  if (Array.isArray(body.artifacts) && artifactCount !== body.artifacts.length) {
    mismatches.push(`artifact count ${artifactCount} != ${body.artifacts.length}`);
  }
  if (mismatches.length > 0) fail(`public API verification failed: ${mismatches.join("; ")}`);
  return {
    version: app.version,
    packageVersion: app.component?.installerPackageVersion,
    packageUrl: app.component?.installerPackageUrl,
    packageSha256: app.component?.installerPackageSha256,
    artifactCount,
  };
}

function uploadPackage(profile, packagePath, publicUrl, dryRun) {
  const upload = profile.upload || {};
  if (upload.mode !== "scp") fail(`unsupported upload.mode: ${upload.mode || ""}`);
  const sshHost = String(upload.sshHost || "").trim();
  const remoteRoot = String(upload.remoteRoot || "").replace(/\/+$/, "");
  if (!sshHost || !remoteRoot) fail("upload.sshHost and upload.remoteRoot are required");
  const relativePath = relativePathFromPublicUrl(profile, publicUrl);
  const remoteFile = `${remoteRoot}/${relativePath}`;
  const remoteDir = path.posix.dirname(remoteFile);
  const sidecar = `${packagePath}.sha256`;
  const files = fs.existsSync(sidecar) ? [packagePath, sidecar] : [packagePath];
  if (dryRun) {
    console.log(JSON.stringify({ action: "upload", sshHost, remoteDir, files }, null, 2));
    return;
  }
  run("ssh", [sshHost, "mkdir", "-p", remoteDir]);
  run("scp", [...files, `${sshHost}:${remoteDir}/`]);
}

function sidecarSha(packagePath, sha256) {
  fs.writeFileSync(`${packagePath}.sha256`, `${sha256}  ${packagePath}\n`);
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.app) fail("--app is required");
  const config = loadConfig(args.config);
  const profile = profileFromConfig(config, args.profile);
  const appRoot = path.join(projectRoot, "apps", args.app);
  const sourceManifestPath = path.join(appRoot, "manifests", "app-store.json");
  if (!fs.existsSync(sourceManifestPath)) fail(`missing app manifest: ${sourceManifestPath}`);
  const sourceManifest = readJson(sourceManifestPath);
  const version = String(sourceManifest.version || "").trim();
  if (!version) fail("manifest.version is required");
  const isBuiltinCapability = String(sourceManifest.type || "").trim() === "builtin_capability";

  const packageName = packageNameFor(args.app, version);
  const computedPublicUrl = args.publicUrl || publicUrlFromProfile(profile, args.app, version, packageName);
  if (!isBuiltinCapability) {
    if (!computedPublicUrl) fail("--public-url or profile.publicBaseUrl is required");
    validateUrl(computedPublicUrl, "public URL");
  }

  if (args.build && !isBuiltinCapability) {
    const buildArgs = [args.app, "--installer-package-url", computedPublicUrl];
    if (args.includeImageArchives) buildArgs.push("--include-image-archives");
    if (args.dryRun) {
      console.log(JSON.stringify({ action: "build", command: "build-app.sh", args: buildArgs }, null, 2));
    } else {
      run(path.join(projectRoot, "scripts", "build-app.sh"), buildArgs, { cwd: projectRoot });
    }
  }

  const packagePath = args.packagePath || path.join(appRoot, "dist", packageName);
  const manifestPath = args.manifestPath || (
    isBuiltinCapability
      ? sourceManifestPath
      : path.join(appRoot, "dist", "app-store.packaged.json")
  );
  if (!isBuiltinCapability && !fs.existsSync(packagePath)) fail(`missing package: ${packagePath}`);
  if (!fs.existsSync(manifestPath)) fail(`missing packaged manifest: ${manifestPath}`);

  const sha256 = isBuiltinCapability ? "" : fileSha256(packagePath);
  const packagedManifest = readJson(manifestPath);
  if (!isBuiltinCapability) updateInstallerFields(packagedManifest, computedPublicUrl, sha256);
  if (!isBuiltinCapability) validateSealedInstallerManifest(manifestPath, appRoot, packagedManifest);
  if (!args.dryRun && !isBuiltinCapability) {
    sidecarSha(packagePath, sha256);
    writeJson(manifestPath, packagedManifest);
  }
  const storeBody = storeBodyFromManifest(manifestPath, packagedManifest);

  const shouldUpload = args.upload ?? true;
  const shouldPublish = args.publish ?? true;
  const shouldVerify = args.verify ?? true;

  console.log(JSON.stringify({
    app: args.app,
    appId: storeBody.id,
    version: storeBody.version,
    packagePath: isBuiltinCapability ? null : packagePath,
    publicUrl: isBuiltinCapability ? null : computedPublicUrl,
    sha256,
    artifacts: storeBody.artifacts.map((artifact) => artifact.id),
    dryRun: args.dryRun,
  }, null, 2));

  if (shouldUpload && !isBuiltinCapability) uploadPackage(profile, packagePath, computedPublicUrl, args.dryRun);
  if (shouldPublish) {
    if (args.dryRun) {
      console.log(JSON.stringify({ action: "publish", appId: storeBody.id, version: storeBody.version }, null, 2));
    } else {
      const result = await publishToAdmin(profile.appStore, storeBody, args);
      console.log(JSON.stringify({ action: "publish", ...result }, null, 2));
    }
  }
  if (shouldVerify) {
    if (args.dryRun) {
      console.log(JSON.stringify({ action: "verify", appId: storeBody.id }, null, 2));
    } else {
      const verified = await verifyPublicApi(profile.appStore, storeBody);
      console.log(JSON.stringify({ action: "verify", ...verified }, null, 2));
    }
  }
}

main().catch((error) => fail(error?.message || String(error)));
