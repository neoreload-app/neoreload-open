#!/usr/bin/env node
import fs from "node:fs";
import { startConnector } from "./connector.js";

/**
 * Usage:
 *   node apps/connector/src/cli.js ./seller.config.json
 */

const configPath = process.argv[2];
if (!configPath) {
  console.error("Usage: neoreload-sell <config.json>");
  process.exit(1);
}

const cfg = JSON.parse(fs.readFileSync(configPath, "utf8"));
const upstreamApiKey = process.env[cfg.upstreamKeyEnv || "UPSTREAM_API_KEY"] || "";
const upstreamKeys = {};
for (const m of cfg.models || []) {
  if (m.upstreamKeyEnv && process.env[m.upstreamKeyEnv]) {
    upstreamKeys[m.upstreamKeyEnv] = process.env[m.upstreamKeyEnv];
  }
}

if (!cfg.gatewayWsUrl || !cfg.sellerId || !cfg.walletAddress) {
  console.error("Config requires gatewayWsUrl, sellerId, walletAddress, models[]");
  process.exit(1);
}

console.log(`NeoReload connector starting: seller=${cfg.sellerId} label="${cfg.label || cfg.sellerId}" -> ${cfg.gatewayWsUrl} (${(cfg.models || []).length} models)`);
startConnector({
  gatewayWsUrl: cfg.gatewayWsUrl,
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
