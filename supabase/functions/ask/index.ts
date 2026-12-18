// Supabase Edge Function: "ask"
// Holds your Anthropic API key so it never reaches the browser.
// Only signed-in, approved users can call it, with a daily cap per person.
//
// Secrets to set in Supabase > Edge Functions > Secrets:
//   ANTHROPIC_API_KEY   (required)
//   ANTHROPIC_MODEL     (optional, default claude-sonnet-5-5)
//   DAILY_LIMIT         (optional, default 150 calls per person per day)
//   ALLOWED_ORIGIN      (optional, e.g. https://yourname.github.io ; default allows any origin)

import { createClient } from "npm:@supabase/supabase-js@2.120.0";

const ORIGIN = Deno.env.get("ALLOWED_ORIGIN") || "*";
const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const KEY = Deno.env.get("ANTHROPIC_API_KEY");
  if (!KEY) return json({ error: "not_configured", message: "The ANTHROPIC_API_KEY secret isn't set yet." }, 500);

  const url = Deno.env.get("SUPABASE_URL")!;
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const admin = createClient(url, service, { auth: { persistSession: false } });

  // Who is calling?
  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: { user } } = token ? await admin.auth.getUser(token) : { data: { user: null } };
  if (!user) return json({ error: "not_signed_in" }, 401);

  // Are they approved?
  const { data: prof } = await admin.from("profiles").select("approved").eq("id", user.id).maybeSingle();
  if (!prof?.approved) return json({ error: "not_approved" }, 403);

  let body: { prompt?: unknown; mode?: unknown };
  try { body = await req.json(); } catch { return json({ error: "bad_request" }, 400); }
  const mode = body.mode === "extract" ? "extract" : "answer";
  const prompt = String(body.prompt ?? "").slice(0, 120_000);
  if (!prompt.trim()) return json({ error: "bad_request" }, 400);

  // Daily cap
  const limit = Number(Deno.env.get("DAILY_LIMIT") || "150");
  const { data: ok, error: capErr } = await admin.rpc("bump_usage", { p_user: user.id, p_limit: limit });
  if (capErr) return json({ error: "usage_check_failed" }, 500);
  if (!ok) return json({ error: "daily_limit", message: `Daily limit of ${limit} questions reached. It resets at midnight UTC.` }, 429);

  const model = Deno.env.get("ANTHROPIC_MODEL") || "claude-sonnet-5-5";
  const upstream = await fetch("https://api.anthropic.com/v1/messages", {
    method: "POST",
    headers: { "x-api-key": KEY, "anthropic-version": "2023-06-01", "content-type": "application/json" },
    body: JSON.stringify({
      model,
      max_tokens: mode === "extract" ? 8000 : 1200,
      stream: mode === "answer",
      messages: [{ role: "user", content: prompt }],
    }),
  });

  if (!upstream.ok) {
    const detail = (await upstream.text()).slice(0, 400);
    console.error("anthropic error", upstream.status, detail);
    return json({ error: "upstream", status: upstream.status, message: "Claude couldn't answer just now. Try again in a moment." }, 502);
  }

  if (mode === "answer") {
    // Pass Anthropic's event stream straight through so answers appear word by word.
    return new Response(upstream.body, { headers: { ...cors, "Content-Type": "text/event-stream", "Cache-Control": "no-cache" } });
  }
  const data = await upstream.json();
  const text = (data.content || []).map((c: { text?: string }) => c.text || "").join("");
  return json({ text });
});
