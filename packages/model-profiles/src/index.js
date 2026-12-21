import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const profilesPath = path.join(__dirname, "../data/profiles.json");
const DATA = JSON.parse(fs.readFileSync(profilesPath, "utf8"));

export function getModelProfile(modelId) {
  if (!modelId) return null;
  const key = String(modelId).trim();
  if (DATA.models[key]) return DATA.models[key];
  const lower = key.toLowerCase();
  for (const [k, v] of Object.entries(DATA.models)) {
    if (k.toLowerCase() === lower) return v;
  }
  return null;
}

export function listModelProfiles() {
  return DATA.models;
}

export function pickAspectBucket(width, height) {
  const ar = width / Math.max(height, 1);
  if (ar > 1.6) return "wide";
  if (ar > 1.25) return "landscape";
  if (ar >= 0.8) return "square";
  if (ar >= 0.62) return "portrait";
  return "tall";
}

export function snapImageSize(modelId, rawSize = "1024x1024") {
  const profile = getModelProfile(modelId);
  const str = String(rawSize || "1024x1024").trim().toLowerCase();
  const match = str.match(/^(\d+)[x:](\d+)$/);
  const width = match ? Number(match[1]) : 1024;
  const height = match ? Number(match[2]) : 1024;
  const maxdim = Math.max(width, height);
  const bucket = pickAspectBucket(width, height);

  if (!profile || profile.type !== "image" || !profile.tiers) {
    return { size: `${width}x${height}`, ratio: `${width}:${height}`, snapped: false, bucket };
  }

  const tiers = profile.tiers;
  let chosenTier;
  if (maxdim >= 4096 && tiers["4k"]) chosenTier = tiers["4k"];
  else if (maxdim >= 2048 && tiers["2k"]) chosenTier = tiers["2k"];
  else chosenTier = tiers["1k"] || tiers["2k"] || tiers["4k"];

  const ratio = chosenTier[bucket] || chosenTier.square;
  const size = ratio.replace(":", "x");
  const snapped = str !== size && str !== ratio;
  return { size, ratio, snapped, bucket, forceQuality: profile.forceQuality || null };
}
