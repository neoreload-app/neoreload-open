#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { startConnector } from "./connector.js";
import { runConfigCheck, runInitWizard, validateSellerConfig } from "./init.js";

const VERSION = "0.2.0";

function printHelp() {
  console.log(`NeoReload Seller Connector v${VERSION} (MIT)
Outbound WSS tunnel — zero port-forward, zero ETH gas, API keys stay local.

Usage:
  neoreload-sell init [dir]            Interactive 1-minute setup wizard
  neoreload-sell check [config.json]   Validate config, env vars & gateway health
  neoreload-sell start [config.json]   Connect to NeoReload gateway (default: ./seller.config.json)
  neoreload-sell <config.json>         Shorthand for start (v0.1 compatible)
  neoreload-sell --version             Print version
  neoreload-sell --help                Show help

Environment:
  NEORELOAD_SELLER_TOKEN               Seller auth token (nr_sell_...)
  UPSTREAM_API_KEY (or upstreamKeyEnv) Local upstream API key (never sent over WSS)
`);
}

function startFromConfig(configPath) {
  const fullPath = path.resolve(configPath);
  if (!fs.existsSync(fullPath)) {
    console.error(`Config not found: ${fullPath}`);
    console.error("Run `neoreload-sell init` to create one in ~1 minute.");
    process.exit(1);
  }
  const cfg = JSON.parse(fs.readFileSync(fullPath, "utf8"));
  const errors = validateSellerConfig(cfg);
  const fatal = errors.filter((e) => !e.startsWith("Security warning:"));
  for (const w of errors.filter((e) => e.startsWith("Security warning:"))) {
    console.warn(`[connector] ${w}`);
  }
  if (fatal.length) {
    console.error("Invalid config:");
    for (const e of fatal) console.error(`  - ${e}`);
    process.exit(1);
  }

  const upstreamApiKey = process.env[cfg.upstreamKeyEnv || "UPSTREAM_API_KEY"] || "";
  const upstreamKeys = {};
  for (const m of cfg.models || []) {
    if (m.upstreamKeyEnv && process.env[m.upstreamKeyEnv]) {
      upstreamKeys[m.upstreamKeyEnv] = process.env[m.upstreamKeyEnv];
    }
  }

  const gatewayWsUrl = process.env.NEORELOAD_GATEWAY_WS || cfg.gatewayWsUrl;
  console.log(
    `NeoReload connector v${VERSION} starting: seller=${cfg.sellerId} label="${cfg.label || cfg.sellerId}" -> ${gatewayWsUrl} (${(cfg.models || []).length} models)`
  );
  startConnector({
    gatewayWsUrl,
    sellerId: cfg.sellerId,
    walletAddress: cfg.walletAddress,
    label: cfg.label || cfg.sellerId,
    isHouse: Boolean(cfg.isHouse),
    authToken: process.env.NEORELOAD_SELLER_TOKEN || cfg.authToken || null,
    upstreamBaseUrl: cfg.upstreamBaseUrl || "",
    upstreamApiKey,
    upstreamKeys,
    models: cfg.models || [],
  });
}

const args = process.argv.slice(2);
const cmd = args[0] || "";

if (!cmd || cmd === "-h" || cmd === "--help") {
  printHelp();
  process.exit(cmd ? 0 : 1);
}

if (cmd === "-v" || cmd === "--version") {
  console.log(VERSION);
  process.exit(0);
}

if (cmd === "init") {
  await runInitWizard({ outputDir: args[1] || "." });
  process.exit(0);
}

if (cmd === "check") {
  const res = await runConfigCheck(args[1] || "./seller.config.json");
  console.log(JSON.stringify(res, null, 2));
  process.exit(res.ok ? 0 : 1);
}

if (cmd === "start") {
  startFromConfig(args[1] || "./seller.config.json");
} else {
  startFromConfig(cmd);
}
