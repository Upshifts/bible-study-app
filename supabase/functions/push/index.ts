// Upshifts Bible instant notifications. A signed-in member who just did something in a circle (a chat message, joining,
// a prayer request, an answered prayer, a group fast) asks this function to wake the other members' phones. The
// database decides who (push_targets: members only, their notification choices, a limit per minute). The push says
// only "something is new"; each phone then fetches the news itself with its private notification key.
// Games with friends (8.3): after a move, join, resignation or win, the player asks this function to tell their friend.
// The database decides who and writes the words (og_push_targets), and the phone shows it as a normal notification.
// Reading plans together (8.5): "your turn", reminders to finish the day, and joins, worded by together_push_targets.
// Evening reminders (8.6): the cron job posts {cron:"plan-reminders"}; plan_reminders_due (service role only) picks who.
// Fast days (8.9): the same call also sends fast_reminders_due: the morning of each group fast day.
// Needs the secret FCM_SERVICE_ACCOUNT: the Firebase service account JSON.
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const KINDS = new Set(["msg", "join", "prayer", "answered", "fast"]);

let cached: { token: string; until: number } | null = null;
const b64url = (b: ArrayBuffer | Uint8Array | string) => {
  const bytes = typeof b === "string" ? new TextEncoder().encode(b) : new Uint8Array(b);
  let s = ""; for (const x of bytes) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};
// a Google access token for sending, from the service account (signed with its private key)
async function googleToken(sa: { client_email: string; private_key: string }) {
  if (cached && cached.until > Date.now() + 60e3) return cached.token;
  const now = Math.floor(Date.now() / 1000);
  const head = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = b64url(JSON.stringify({ iss: sa.client_email, scope: "https://www.googleapis.com/auth/firebase.messaging", aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600 }));
  const pem = sa.private_key.replace(/-----[A-Z ]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(head + "." + claim));
  const r = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" + head + "." + claim + "." + b64url(sig) });
  const j = await r.json();
  if (!r.ok || !j.access_token) throw new Error("Google refused the service account: " + (j.error_description || j.error || r.status));
  cached = { token: j.access_token, until: Date.now() + (j.expires_in || 3600) * 1000 };
  return cached.token;
}

async function sendAll(sa: any, list: string[], build: (t: string) => unknown) {
  const gt = await googleToken(sa);
  const gone: string[] = []; let sent = 0;
  await Promise.all(list.map(async (t) => {
    const r = await fetch("https://fcm.googleapis.com/v1/projects/" + sa.project_id + "/messages:send", {
      method: "POST", headers: { Authorization: "Bearer " + gt, "Content-Type": "application/json" }, body: JSON.stringify(build(t)),
    }).catch(() => null);
    if (r && r.ok) { sent++; return; }
    const e = r ? await r.json().catch(() => ({})) : {};
    const code = JSON.stringify(e);
    if (r && (r.status === 404 || /UNREGISTERED|INVALID_ARGUMENT.*registration/i.test(code))) gone.push(t);
  }));
  return { sent, gone };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json(405, { error: "POST only" });
  const raw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  if (!raw) return json(200, { ok: false, reason: "not set up" });
  let sa: any; try { sa = JSON.parse(raw); } catch { return json(500, { error: "FCM_SERVICE_ACCOUNT is not valid JSON" }); }
  let body: any; try { body = await req.json(); } catch { return json(400, { error: "bad body" }); }
  // set-up check: can this server sign in to Google with the saved key? (sends nothing)
  if (body.check === true) { try { await googleToken(sa); return json(200, { ok: true, project: sa.project_id }); } catch (e) { return json(200, { ok: false, error: String((e as Error).message).slice(0, 200) }); } }
  // ---- the scheduled evening reminders (called every 30 minutes by the database's cron job). The database decides who is
  // due (evening where they are, not finished, once a day), so calling this early or often sends nothing extra.
  if (body.cron === "plan-reminders") {
    const svc = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
    // fast days (8.9): on the morning of each fast day, everyone who joined hears it; tapping opens the circle
    let fastSent = 0;
    try {
      const fr = await svc.rpc("fast_reminders_due");
      const fdue: any[] = (fr.data || []).slice(0, 1000);
      if (fdue.length) {
        const byTok: Record<string, any> = {}; fdue.forEach((x) => { byTok[x.token] = x; });
        const r = await sendAll(sa, Object.keys(byTok), (tk) => { const x = byTok[tk]; return { message: { token: tk,
          notification: { title: String(x.title).slice(0, 60), body: String(x.body).slice(0, 180) },
          data: { circle: String(x.group) },
          android: { priority: "high", ttl: "10800s", collapse_key: "fast-" + x.fast,
            notification: { tag: "fast-" + x.fast, icon: "ic_stat_verse", color: "#5b21b6", sound: "default" } } } }; });
        fastSent = r.sent; if (r.gone.length) await svc.rpc("push_gone", { p_tokens: r.gone });
      }
    } catch (_e) { /* the reading reminders still go out */ }
    const { data, error } = await svc.rpc("plan_reminders_due");
    if (error) return json(500, { error: error.message });
    const due: any[] = (data || []).slice(0, 1000);
    if (!due.length) return json(200, { ok: true, sent: 0, fasts: fastSent });
    const byToken: Record<string, any> = {}; due.forEach((x) => { byToken[x.token] = x; });
    try {
      const { sent, gone } = await sendAll(sa, Object.keys(byToken), (tk) => { const x = byToken[tk]; return { message: { token: tk,
        notification: { title: String(x.title).slice(0, 60), body: String(x.body).slice(0, 180) },
        data: { t: "plan", g: String(x.group), k: "auto" },
        android: { priority: "high", ttl: "10800s", collapse_key: "plan-" + x.group,
          notification: { tag: "plan-" + x.group, icon: "ic_stat_verse", color: "#5b21b6", sound: "default" } } } }; });
      if (gone.length) await svc.rpc("push_gone", { p_tokens: gone });
      return json(200, { ok: true, sent, gone: gone.length, fasts: fastSent });
    } catch (e) { return json(500, { error: String((e as Error).message) }); }
  }
  const auth = req.headers.get("Authorization") || "";
  if (!/^Bearer [A-Za-z0-9._-]+\.[A-Za-z0-9._-]+\.[A-Za-z0-9._-]+$/.test(auth)) return json(401, { error: "Sign in first." });
  // the member's own sign-in decides what they may do: the database checks it
  const db = createClient(Deno.env.get("SUPABASE_URL")!, req.headers.get("apikey") || Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });

  // ---- games with friends: a real notification with the words the database wrote
  if (body.game !== undefined) {
    const game = String(body.game || "");
    if (!/^[0-9a-f-]{36}$/i.test(game)) return json(400, { error: "bad request" });
    const { data, error } = await db.rpc("og_push_targets", { p_id: game });
    if (error) return json(403, { error: error.message });
    const list: string[] = ((data && data.tokens) || []).slice(0, 20);
    if (!list.length) return json(200, { ok: true, sent: 0 });
    const title = String(data.title || "Upshifts Bible").slice(0, 60), text = String(data.body || "").slice(0, 160);
    try {
      const { sent, gone } = await sendAll(sa, list, (t) => ({ message: { token: t,
        notification: { title, body: text },
        data: { t: "game", id: game },
        android: { priority: "high", ttl: "86400s", collapse_key: "game-" + game,
          notification: { tag: "game-" + game, icon: "ic_stat_verse", color: "#5b21b6", sound: "default" } } } }));
      if (gone.length) await db.rpc("push_gone", { p_tokens: gone });
      return json(200, { ok: true, sent, gone: gone.length });
    } catch (e) { return json(500, { error: String((e as Error).message) }); }
  }

  // ---- reading plans together: "your turn", a reminder to finish, or someone joined (the database writes the words)
  if (body.together !== undefined) {
    const t = body.together || {}, group = String(t.group || ""), kind = String(t.kind || ""), day = Number(t.day);
    if (!/^[0-9a-f-]{36}$/i.test(group) || !["done", "nudge", "joined"].includes(kind) || !Number.isInteger(day) || day < 0) return json(400, { error: "bad request" });
    const { data, error } = await db.rpc("together_push_targets", { p_group: group, p_kind: kind, p_day: day });
    if (error) return json(403, { error: error.message });
    const list: string[] = ((data && data.tokens) || []).slice(0, 200);
    if (!list.length) return json(200, { ok: true, sent: 0, limited: !!(data && data.limited) });
    const title = String(data.title || "Upshifts Bible").slice(0, 60), text = String(data.body || "").slice(0, 180);
    try {
      const { sent, gone } = await sendAll(sa, list, (tk) => ({ message: { token: tk,
        notification: { title, body: text },
        data: { t: "plan", g: group, k: kind },
        android: { priority: "high", ttl: "86400s", collapse_key: "plan-" + group,
          notification: { tag: "plan-" + group, icon: "ic_stat_verse", color: "#5b21b6", sound: "default" } } } }));
      if (gone.length) await db.rpc("push_gone", { p_tokens: gone });
      return json(200, { ok: true, sent, gone: gone.length });
    } catch (e) { return json(500, { error: String((e as Error).message) }); }
  }

  // ---- prayer circles: wake the phones; each fetches the news itself
  const group = String(body.group || ""), kind = String(body.kind || "");
  if (!/^[0-9a-f-]{36}$/i.test(group) || !KINDS.has(kind)) return json(400, { error: "bad request" });
  const { data: tokens, error } = await db.rpc("push_targets", { p_group: group, p_kind: kind });
  if (error) return json(403, { error: error.message });
  const list: string[] = (tokens || []).slice(0, 500);
  if (!list.length) return json(200, { ok: true, sent: 0 });
  try {
    const { sent, gone } = await sendAll(sa, list, (t) => ({ message: { token: t, data: { t: "news", g: group, k: kind }, android: { priority: "high", ttl: "3600s", collapse_key: "news-" + group } } }));
    if (gone.length) await db.rpc("push_gone", { p_tokens: gone });
    return json(200, { ok: true, sent, gone: gone.length });
  } catch (e) { return json(500, { error: String((e as Error).message) }); }
});
