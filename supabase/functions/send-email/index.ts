// @ts-ignore: Deno URL import — resolved at runtime by Supabase Edge Functions
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
// @ts-ignore: Deno URL import — resolved at runtime by Supabase Edge Functions
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY");

interface EmailRequest {
  subject: string;
  html: string;
}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status: number) =>
  new Response(JSON.stringify(body), {
    headers: { ...corsHeaders, "Content-Type": "application/json" },
    status,
  });

serve(async (req: Request) => {
  // Handle CORS preflight requests
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  // Require a valid user JWT. The anon key alone is public and is NOT auth.
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) {
    return json({ error: "Missing authorization" }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const userClient = createClient(supabaseUrl, supabaseAnonKey, {
    global: { headers: { Authorization: authHeader } },
  });

  const {
    data: { user },
    error: authError,
  } = await userClient.auth.getUser();

  if (authError || !user || !user.email) {
    return json({ error: "Unauthorized" }, 401);
  }

  try {
    const { subject, html } = (await req.json()) as EmailRequest;

    // Only ever send to the authenticated caller's own registered email.
    const to = user.email;

    if (!RESEND_API_KEY) {
      console.log("Mock Email Sent:", { to, subject });
      return json({ message: "Email logged (No API Key)" }, 200);
    }

    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${RESEND_API_KEY}`,
      },
      body: JSON.stringify({
        from: "Hushkey Vault <security@hushkey.app>",
        to: [to],
        subject: subject,
        html: html,
      }),
    });

    const data = await res.json();
    return json(data, res.ok ? 200 : res.status);
  } catch (error) {
    return json({ error: (error as Error).message }, 400);
  }
});
