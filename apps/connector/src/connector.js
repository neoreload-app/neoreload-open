import WebSocket from "ws";
import { MsgType, decodeMsg, encodeMsg } from "../../../packages/protocol/src/index.js";

/**
 * NeoReload Seller Connector (Mode A — Outbound WSS, Multi-Upstream)
 *
 * Security guarantee (MIT, auditable):
 * - Opens ONLY an outbound WebSocket connection to the NeoReload gateway.
 * - Zero port-forwarding, zero inbound open ports, zero ETH gas required.
 * - Upstream API keys stay in local memory ONLY and are NEVER transmitted over WSS.
 */

export function startConnector({
  gatewayWsUrl,
  sellerId,
  walletAddress,
  label,
  isHouse = false,
  authToken = null,
  upstreamBaseUrl = "",
  upstreamApiKey = "",
  upstreamKeys = {},
  models = [],
  reconnect = true,
}) {
  let closedByUser = false;
  let ws = null;
  let heartbeat = null;

  const modelMeta = new Map();
  for (const m of models) {
    modelMeta.set(m.id, {
      upstreamModel: m.upstreamModel || m.id,
      upstreamBaseUrl: m.upstreamBaseUrl || upstreamBaseUrl,
      upstreamKeyEnv: m.upstreamKeyEnv || null,
      stripV1: Boolean(m.stripV1),
    });
  }

  function connect() {
    ws = new WebSocket(gatewayWsUrl);

    ws.on("open", () => {
      ws.send(encodeMsg({
        type: MsgType.REGISTER,
        sellerId,
        walletAddress,
        label,
        isHouse,
        authToken,
        models: models.map((m) => ({
          id: m.id,
          type: m.type || "text",
          inputMicroPerM: String(m.inputMicroPerM ?? 0),
          outputMicroPerM: String(m.outputMicroPerM ?? 0),
          imageMicro: String(m.imageMicro ?? 0),
          videoMicroPerSec480: String(m.videoMicroPerSec480 ?? 0),
          videoMicroPerSec720: String(m.videoMicroPerSec720 ?? 0),
          ttsMicroPerChar: String(m.ttsMicroPerChar ?? 0),
        })),
      }));

      heartbeat = setInterval(() => {
        if (ws.readyState === 1) {
          ws.send(encodeMsg({ type: MsgType.HEARTBEAT, sellerId, ts: Date.now() }));
        }
      }, 25_000);
      heartbeat.unref();
    });

    ws.on("message", async (raw) => {
      let msg;
      try {
        msg = decodeMsg(raw);
      } catch {
        return;
      }
      if (msg.type === MsgType.REGISTERED) {
        console.log(`[connector] REGISTERED OK: seller=${msg.sellerId}`);
        return;
      }
      if (msg.type === MsgType.RESPONSE_ERROR && !msg.requestId) {
        console.error(`[connector] server error: ${msg.error}`);
        return;
      }
      if (msg.type !== MsgType.REQUEST) return;
      await handleRequest(msg);
    });

    ws.on("close", (code) => {
      if (heartbeat) clearInterval(heartbeat);
      if (!closedByUser && reconnect) {
        console.log(`[connector] disconnected (code=${code}), reconnecting in 3s...`);
        setTimeout(connect, 3000).unref();
      }
    });

    ws.on("error", (err) => {
      console.error(`[connector] ws error: ${err?.message || err}`);
    });
  }

  async function handleRequest(msg) {
    const { requestId, path, stream, body, modelId } = msg;
    const reqBody = { ...(body || {}) };
    const lookupId = modelId || reqBody.model;
    const meta = modelMeta.get(lookupId);
    if (meta?.upstreamModel && reqBody.model !== undefined) {
      reqBody.model = meta.upstreamModel;
    }
    delete reqBody._neoreload_ratio;

    const base = meta?.upstreamBaseUrl || upstreamBaseUrl;
    const apiKey = (meta?.upstreamKeyEnv && upstreamKeys[meta.upstreamKeyEnv])
      ? upstreamKeys[meta.upstreamKeyEnv]
      : upstreamApiKey;

    const effectivePath = meta?.stripV1 ? path.replace(/^\/v1\//, "/") : path;
    const url = `${base.replace(/\/$/, "")}${effectivePath}`;
    const headers = { "content-type": "application/json" };
    if (apiKey) headers.authorization = `Bearer ${apiKey}`;

    try {
      const resp = await fetch(url, {
        method: "POST",
        headers,
        body: JSON.stringify(reqBody),
      });

      if (!resp.ok) {
        const errText = await resp.text().catch(() => "");
        ws.send(encodeMsg({
          type: MsgType.RESPONSE_ERROR,
          requestId,
          status: resp.status,
          error: `upstream HTTP ${resp.status}: ${errText.slice(0, 200)}`,
        }));
        return;
      }

      const ct = (resp.headers.get("content-type") || "").toLowerCase();

      if (stream && resp.body) {
        ws.send(encodeMsg({ type: MsgType.RESPONSE_START, requestId, status: resp.status }));
        const decoder = new TextDecoder();
        for await (const chunk of resp.body) {
          const text = decoder.decode(chunk, { stream: true });
          if (text) {
            ws.send(encodeMsg({ type: MsgType.RESPONSE_CHUNK, requestId, data: text }));
          }
        }
        ws.send(encodeMsg({ type: MsgType.RESPONSE_END, requestId }));
        return;
      }

      if (ct.startsWith("audio/") || ct.startsWith("video/") || ct.startsWith("application/octet-stream")) {
        const buf = Buffer.from(await resp.arrayBuffer());
        const chunkBytes = 192 * 1024; // 192 KiB raw -> ~256 KiB base64 (well under CF DO 1 MiB WS frame limit)
        ws.send(encodeMsg({
          type: MsgType.RESPONSE_START,
          requestId,
          status: resp.status,
          isBinary: true,
          contentType: ct.split(";")[0],
          byteLength: buf.length,
        }));
        for (let off = 0; off < buf.length; off += chunkBytes) {
          ws.send(encodeMsg({
            type: MsgType.RESPONSE_CHUNK,
            requestId,
            data: buf.subarray(off, off + chunkBytes).toString("base64"),
            encoding: "base64",
          }));
        }
        ws.send(encodeMsg({ type: MsgType.RESPONSE_END, requestId, isBinary: true, contentType: ct.split(";")[0], byteLength: buf.length }));
        return;
      }

      const json = await resp.json();
      ws.send(encodeMsg({
        type: MsgType.RESPONSE_END,
        requestId,
        body: json,
        usage: json?.usage || null,
      }));
    } catch (err) {
      ws.send(encodeMsg({
        type: MsgType.RESPONSE_ERROR,
        requestId,
        status: 502,
        error: err.message || "Upstream fetch error",
      }));
    }
  }

  connect();

  return {
    close() {
      closedByUser = true;
      if (heartbeat) clearInterval(heartbeat);
      if (ws) ws.close();
    },
  };
}
