import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.57.0";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const allowedOrigins = new Set([
  "https://kul1965.github.io",
  "http://localhost:7700",
  "http://127.0.0.1:7700",
]);
const headersFor = (origin: string) => ({
  "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "null",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
  "Cache-Control": "no-store",
});
Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") ?? "";
  const headers = headersFor(origin);
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  if (!allowedOrigins.has(origin)) return new Response(JSON.stringify({ error: "Origin not allowed" }), { status: 403, headers: { ...headers, "Content-Type": "application/json" } });
  if (req.method !== "POST") return new Response(JSON.stringify({ error: "Method not allowed" }), { status: 405, headers: { ...headers, "Content-Type": "application/json" } });
  try {
    const body = await req.json();
    const username = String(body?.username ?? "").trim().toLowerCase();
    const password = String(body?.password ?? "");
    if (!/^[a-z0-9][a-z0-9._-]{2,29}$/.test(username)) {
      return new Response(JSON.stringify({ error: "Invalid username or password" }), { status: 400, headers: { ...headers, "Content-Type": "application/json" } });
    }
    if (body?.action !== "resend_confirmation" && (password.length < 1 || password.length > 256)) {
      return new Response(JSON.stringify({ error: "Invalid username or password" }), { status: 400, headers: { ...headers, "Content-Type": "application/json" } });
    }
    const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data: profile } = await admin.from("platform_profiles").select("auth_email").eq("username", username).maybeSingle();
    const authClient = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false } });
    if (body?.action === "resend_confirmation") {
      if (profile?.auth_email) {
        const { error: resendError } = await authClient.auth.resend({
          type: "signup",
          email: profile.auth_email,
          options: { emailRedirectTo: "https://kul1965.github.io/All-in-One-app/" },
        });
        if (resendError) throw resendError;
      }
      return new Response(JSON.stringify({ message: "Confirmation email request processed. Check your inbox and use the newest message." }), {
        status: 200, headers: { ...headers, "Content-Type": "application/json" },
      });
    }
    const { data, error } = await authClient.auth.signInWithPassword({
      email: profile?.auth_email ?? "unknown-account@invalid.allinone-app",
      password,
    });
    if (error || !profile || !data.session) {
      return new Response(JSON.stringify({ error: "Invalid username or password" }), { status: 401, headers: { ...headers, "Content-Type": "application/json" } });
    }
    return new Response(JSON.stringify({ session: data.session, user: { id: data.user.id, username, email: data.user.email } }), {
      status: 200, headers: { ...headers, "Content-Type": "application/json" },
    });
  } catch {
    return new Response(JSON.stringify({ error: "Unable to sign in right now" }), { status: 400, headers: { ...headers, "Content-Type": "application/json" } });
  }
});