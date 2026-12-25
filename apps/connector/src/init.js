import fs from "node:fs";
import path from "node:path";
import readline from "node:readline/promises";

const UPSTREAM_PRESETS = {
  "1": {
    name: "OpenAI-compatible API (custom / local vLLM / LiteLLM)",
    baseUrl: "https://api.openai.com",
    keyEnv: "UPSTREAM_API_KEY",
    sampleModels: "gpt-4o-mini:0.15:0.60",
  },
  "2": {
    name: "OpenRouter",
    baseUrl: "https://openrouter.ai/api",
    keyEnv: "OPENROUTER_API_KEY",
    sampleModels: "deepseek/deepseek-chat:0.15:0.60,google/gemini-2.5-flash:0.15:0.60",
  },
  "3": {
    name: "Runware (OpenAI-compatible proxy)",
    baseUrl: "http://127.0.0.1:8383/runware",
    keyEnv: "RUNWARE_API_KEY",
    sampleModels: "deepseek-v4-flash:0.15:0.60",
  },
  "4": {
    name: "Local Ollama (no API key)",
    baseUrl: "http://127.0.0.1:11434",
    keyEnv: "OLLAMA_API_KEY",
    sampleModels: "llama3.1:0.05:0.10",
  },
};

export function parseModelSpecs(raw) {
  const items = String(raw || "")
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean);
  const models = [];
  for (const item of items) {
    const [idPart, inPart, outPart] = item.split(":").map((x) => x.trim());
    if (!idPart) continue;
    const inUsd = Number(inPart ?? 0.15);
    const outUsd = Number(outPart ?? 0.60);
    models.push({
      id: idPart,
      type: "text",
      upstreamModel: idPart,
      inputMicroPerM: Number.isFinite(inUsd) && inUsd >= 0 ? Math.round(inUsd * 1_000_000) : 150000,
      outputMicroPerM: Number.isFinite(outUsd) && outUsd >= 0 ? Math.round(outUsd * 1_000_000) : 600000,
    });
  }
  return models;
}

export function validateSellerConfig(cfg) {
  const errors = [];
  if (!cfg || typeof cfg !== "object") return ["Config must be a JSON object."];
  if (!cfg.gatewayWsUrl || !/^wss?:\/\//.test(String(cfg.gatewayWsUrl))) {
    errors.push("gatewayWsUrl must start with wss:// or ws://");
  }
  if (!/^[a-z0-9][a-z0-9-]{2,40}$/.test(String(cfg.sellerId || ""))) {
    errors.push("sellerId must be 3-41 lowercase alphanumeric/hyphen chars (e.g. my-gpu-node)");
  }
  if (!/^0x[a-fA-F0-9]{40}$/.test(String(cfg.walletAddress || ""))) {
    errors.push("walletAddress must be a valid Base 0x address (42 chars)");
  }
  if (cfg.authToken && /^nr_sell_/.test(String(cfg.authToken))) {
    errors.push("Security warning: remove raw authToken from JSON; use NEORELOAD_SELLER_TOKEN env var instead.");
  }
  if (!Array.isArray(cfg.models) || cfg.models.length === 0) {
    errors.push("models[] must contain at least one model entry");
  } else {
    for (const [i, m] of cfg.models.entries()) {
      if (!m?.id) errors.push(`models[${i}].id is required`);
      if (!m?.upstreamBaseUrl && !cfg.upstreamBaseUrl) {
        errors.push(`models[${i}] needs upstreamBaseUrl (or top-level upstreamBaseUrl)`);
      }
    }
  }
  return errors;
}

export async function runInitWizard({ outputDir = ".", input = process.stdin, output = process.stdout } = {}) {
  let rl = null;
  let pipedLines = null;
  if (input.isTTY) {
    rl = readline.createInterface({ input, output });
  } else {
    const chunks = [];
    for await (const c of input) chunks.push(c);
    pipedLines = Buffer.concat(chunks).toString("utf8").split(/\r?\n/);
  }
  const ask = async (prompt, fallback = "") => {
    const suffix = fallback ? ` [${fallback}]` : "";
    let ans;
    if (rl) {
      ans = (await rl.question(`${prompt}${suffix}: `)).trim();
    } else {
      output.write(`${prompt}${suffix}: `);
      ans = String(pipedLines.shift() ?? "").trim();
      output.write(`${ans || fallback}\n`);
    }
    return ans || fallback;
  };

  try {
    output.write("\nNeoReload Seller Connector — Setup Wizard (MIT)\n");
    output.write("Security: API keys stay in local env vars and are NEVER written into JSON.\n\n");

    let sellerId = "";
    while (!/^[a-z0-9][a-z0-9-]{2,40}$/.test(sellerId)) {
      sellerId = (await ask("1. Seller ID (3-41 lowercase, a-z/0-9/-)", "my-seller-node")).toLowerCase();
      if (!/^[a-z0-9][a-z0-9-]{2,40}$/.test(sellerId)) {
        output.write("   Invalid Seller ID. Example: acme-gpu-1\n");
      }
    }

    const label = await ask("2. Public display name", sellerId);

    let walletAddress = "";
    while (!/^0x[a-fA-F0-9]{40}$/.test(walletAddress)) {
      walletAddress = await ask("3. Base payout wallet (0x...)", "");
      if (!/^0x[a-fA-F0-9]{40}$/.test(walletAddress)) {
        output.write("   Invalid 0x address (must be 42 characters).\n");
      }
    }

    const gatewayWsUrl = await ask("4. Gateway WebSocket URL", "wss://api.neoreload.app/ws/seller");

    output.write("\n5. Upstream provider preset:\n");
    for (const [k, p] of Object.entries(UPSTREAM_PRESETS)) {
      output.write(`   ${k}) ${p.name} (${p.baseUrl})\n`);
    }
    const presetKey = await ask("   Choose 1-4", "1");
    const preset = UPSTREAM_PRESETS[presetKey] || UPSTREAM_PRESETS["1"];

    const upstreamBaseUrl = await ask("6. Upstream base URL", preset.baseUrl);
    const upstreamKeyEnv = await ask("7. Local env var name holding your upstream API key", preset.keyEnv);
    const modelsRaw = await ask(
      "8. Models (format id:inUsdPer1M:outUsdPer1M, comma-separated)",
      preset.sampleModels
    );

    const models = parseModelSpecs(modelsRaw);
    if (models.length === 0) {
      throw new Error("No valid models provided.");
    }

    const dir = path.resolve(outputDir);
    fs.mkdirSync(dir, { recursive: true });

    const configPath = path.join(dir, "seller.config.json");
    const envExamplePath = path.join(dir, ".env.example");

    const cfg = {
      gatewayWsUrl,
      sellerId,
      walletAddress: walletAddress.toLowerCase(),
      label,
      upstreamBaseUrl,
      upstreamKeyEnv,
      models,
    };

    const validationErrors = validateSellerConfig(cfg);
    if (validationErrors.length) {
      throw new Error(`Generated config failed validation: ${validationErrors.join("; ")}`);
    }

    fs.writeFileSync(configPath, `${JSON.stringify(cfg, null, 2)}\n`, { mode: 0o600 });
    fs.writeFileSync(
      envExamplePath,
      [
        "# Copy to .env (chmod 600 .env) and fill in real values. NEVER commit .env!",
        "NEORELOAD_SELLER_TOKEN=nr_sell_REPLACE_ME",
        `${upstreamKeyEnv}=REPLACE_ME`,
        "",
      ].join("\n"),
      { mode: 0o600 }
    );

    output.write(`\nCreated:\n  - ${configPath} (0600, zero secrets)\n  - ${envExamplePath} (0600)\n\n`);
    output.write("Next steps:\n");
    output.write(`  1) Copy ${envExamplePath} -> ${path.join(dir, ".env")} and add your nr_sell_... token + ${upstreamKeyEnv}.\n`);
    output.write(`  2) Verify config:  neoreload-sell check ${configPath}\n`);
    output.write(`  3) Run connector:  set -a && source .env && set +a && neoreload-sell start ${configPath}\n`);
    output.write(`  4) Live status:    https://neoreload.app/providers/${sellerId}\n\n`);

    return { configPath, envExamplePath, config: cfg };
  } finally {
    if (rl) rl.close();
  }
}

export async function runConfigCheck(configPath) {
  const fullPath = path.resolve(configPath);
  if (!fs.existsSync(fullPath)) {
    throw new Error(`Config file not found: ${fullPath}`);
  }
  const cfg = JSON.parse(fs.readFileSync(fullPath, "utf8"));
  const errors = validateSellerConfig(cfg);
  const warnings = [];

  if (!process.env.NEORELOAD_SELLER_TOKEN) {
    warnings.push("NEORELOAD_SELLER_TOKEN env var is not set (required for external sellers).");
  }

  const envVarsNeeded = new Set();
  if (cfg.upstreamKeyEnv) envVarsNeeded.add(cfg.upstreamKeyEnv);
  for (const m of cfg.models || []) {
    if (m.upstreamKeyEnv) envVarsNeeded.add(m.upstreamKeyEnv);
  }
  if (envVarsNeeded.size === 0) envVarsNeeded.add("UPSTREAM_API_KEY");

  for (const v of envVarsNeeded) {
    if (!process.env[v]) {
      warnings.push(`Env var ${v} is not set in current shell.`);
    }
  }

  // Probe gateway /healthz without leaking any secrets
  let gatewayOk = null;
  try {
    const httpUrl = String(cfg.gatewayWsUrl || "")
      .replace(/^wss:\/\//, "https://")
      .replace(/^ws:\/\//, "http://")
      .replace(/\/ws\/seller.*$/, "/healthz");
    if (/^https?:\/\//.test(httpUrl)) {
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), 5000);
      const res = await fetch(httpUrl, { signal: ctrl.signal });
      clearTimeout(timer);
      gatewayOk = res.ok;
      if (!res.ok) warnings.push(`Gateway ${httpUrl} returned HTTP ${res.status}.`);
    }
  } catch (err) {
    gatewayOk = false;
    warnings.push(`Gateway health check failed: ${err?.message || err}`);
  }

  return {
    ok: errors.length === 0,
    configPath: fullPath,
    sellerId: cfg.sellerId,
    modelCount: Array.isArray(cfg.models) ? cfg.models.length : 0,
    gatewayOk,
    errors,
    warnings,
  };
}
