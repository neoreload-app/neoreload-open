/**
 * NeoReload Gateway <-> Seller Connector WebSocket Protocol (v1)
 *
 * Security invariant: Seller upstream API keys NEVER leave the seller host.
 * Only normalized request payloads, responses, streaming chunks, and usage
 * metadata cross the WSS tunnel.
 */

export const PROTOCOL_VERSION = 1;

export const MsgType = Object.freeze({
  // Seller -> Gateway
  REGISTER: "register",
  HEARTBEAT: "heartbeat",
  PROBE_RESULT: "probe_result",
  RESPONSE_START: "response_start",
  RESPONSE_CHUNK: "response_chunk",
  RESPONSE_END: "response_end",
  RESPONSE_ERROR: "response_error",

  // Gateway -> Seller
  REGISTERED: "registered",
  PROBE: "probe",
  REQUEST: "request",
  REQUEST_ABORT: "request_abort",
});

export function encodeMsg(msg) {
  return JSON.stringify({ v: PROTOCOL_VERSION, ...msg });
}

export function decodeMsg(raw) {
  const str = typeof raw === "string" ? raw : Buffer.from(raw).toString("utf8");
  const parsed = JSON.parse(str);
  if (!parsed || typeof parsed !== "object" || typeof parsed.type !== "string") {
    throw new Error("Invalid protocol frame");
  }
  return parsed;
}
