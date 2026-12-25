// Reads a receipt with Gemini for a signed-in user of the app.
//
// The Gemini key stays here, as the GEMINI_API_KEY secret; the app only
// sends the photos. Only users signed in to our project (anonymous ones
// included) can call this: JWT verification is on (the default), and
// isSignedIn() rejects the bare public key, which the gateway lets through.
//
// Request:  { "model": "lite" | "fallback", "images": [base64 jpeg, ...] }
// Response: Gemini's status code and body, unchanged, so the app's retry
//           logic (429 quota, 503 overloaded) keeps working. 504 when Gemini
//           takes longer than 55 s.

import { RECEIPT_PROMPT } from "./prompt.ts";

const MAX_IMAGES = 6;
const MAX_BODY_BYTES = 12 * 1024 * 1024;
const TIMEOUT_MS = 55_000;
// Scans one user may start per day (UTC). Every request counts, a retry
// included, so this is roughly 25 receipts. Anonymous accounts are users too,
// and the Gemini quota is shared by everybody.
const DAILY_SCAN_LIMIT = 100;

function json(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function modelFor(name: unknown): string | null {
  switch (name) {
    case "lite":
      return Deno.env.get("GEMINI_MODEL") ?? "gemini-flash-lite-latest";
    case "fallback":
      return Deno.env.get("GEMINI_FALLBACK_MODEL") ?? "gemini-flash-latest";
    default:
      return null;
  }
}

function bearerToken(req: Request): string {
  const auth = req.headers.get("authorization") ?? "";
  return auth.startsWith("Bearer ") ? auth.slice(7) : "";
}

/// The gateway lets the public (publishable) key through as the anon role,
/// so check here that the token belongs to a real signed-in user.
async function isSignedIn(token: string): Promise<boolean> {
  if (!token) return false;
  const res = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/user`, {
    headers: {
      Authorization: `Bearer ${token}`,
      apikey: Deno.env.get("SUPABASE_ANON_KEY") ?? "",
    },
  });
  if (!res.ok) return false;
  const user = await res.json().catch(() => null);
  return typeof user?.id === "string";
}

/// Counts one scan against the user's daily limit (take_scan_quota, called
/// with the user's own token). "error" when the database can't say: the
/// scan is refused rather than left unlimited.
async function takeQuota(token: string): Promise<"ok" | "limit" | "error"> {
  const res = await fetch(
    `${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/take_scan_quota`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        apikey: Deno.env.get("SUPABASE_ANON_KEY") ?? "",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ p_daily_limit: DAILY_SCAN_LIMIT }),
    },
  ).catch(() => null);
  if (res === null || !res.ok) return "error";
  const allowed = await res.json().catch(() => null);
  if (allowed === true) return "ok";
  return allowed === false ? "limit" : "error";
}

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return json({ error: "method not allowed" }, 405);
  }
  const token = bearerToken(req);
  if (!(await isSignedIn(token))) {
    return json({ error: "sign in first" }, 401);
  }

  const apiKey = Deno.env.get("GEMINI_API_KEY");
  if (!apiKey) {
    console.error("scan-receipt: the GEMINI_API_KEY secret is not set");
    return json({ error: "receipt reading is not configured" }, 500);
  }

  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > MAX_BODY_BYTES) {
    return json({ error: "request too large" }, 400);
  }
  const raw = await req.text();
  if (raw.length > MAX_BODY_BYTES) {
    return json({ error: "request too large" }, 400);
  }

  let body: { model?: unknown; images?: unknown };
  try {
    body = JSON.parse(raw);
  } catch {
    return json({ error: "invalid JSON" }, 400);
  }

  const model = modelFor(body.model);
  if (model === null) {
    return json({ error: 'model must be "lite" or "fallback"' }, 400);
  }
  const images = body.images;
  if (
    !Array.isArray(images) ||
    images.length === 0 ||
    images.length > MAX_IMAGES ||
    !images.every((i) => typeof i === "string" && i.length > 0)
  ) {
    return json({ error: `send 1 to ${MAX_IMAGES} images` }, 400);
  }

  // Last check before Gemini is paid for: bad requests above cost nothing.
  const quota = await takeQuota(token);
  if (quota === "limit") {
    return json({ error: "daily_limit" }, 429);
  }
  if (quota === "error") {
    return json({ error: "could not check the scan limit" }, 503);
  }

  const payload = {
    contents: [
      {
        parts: [
          { text: RECEIPT_PROMPT },
          ...images.map((data) => ({
            inline_data: { mime_type: "image/jpeg", data },
          })),
        ],
      },
    ],
    generationConfig: {
      response_mime_type: "application/json",
      temperature: 0.1,
    },
  };

  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    const res = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`,
      {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "x-goog-api-key": apiKey,
        },
        body: JSON.stringify(payload),
        signal: controller.signal,
      },
    );
    const text = await res.text();
    if (res.status !== 200) {
      console.warn(`scan-receipt: Gemini (${model}) returned ${res.status}`);
    }
    return new Response(text, {
      status: res.status,
      headers: {
        "Content-Type": res.headers.get("content-type") ?? "application/json",
      },
    });
  } catch (error) {
    if (controller.signal.aborted) {
      return json({ error: "Gemini timed out" }, 504);
    }
    console.error("scan-receipt: request to Gemini failed", error);
    return json({ error: "could not reach Gemini" }, 502);
  } finally {
    clearTimeout(timer);
  }
});
