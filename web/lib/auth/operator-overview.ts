import { cookies, headers } from "next/headers";
import { get as getHTTP } from "node:http";
import { get as getHTTPS } from "node:https";
import { operatorWebOrigin } from "@/lib/operator-host";
import { getDictionary } from "@/lib/i18n";
import type { OperatorMe } from "@/lib/api/operator";

// Only the overview is needed before hydration. Keep action grants, role targets,
// CSRF and the authenticated mutations on the existing operator channel.
type Overview = OperatorMe["account"];
export async function operatorOverview(locale: string): Promise<Overview | null> {
  // Layout and page can run concurrently. Recheck the realm before reading any cookie.
  const request = await headers();
  const origin = operatorWebOrigin(request.get("host"));
  if (!origin || (request.has("origin") && request.get("origin") !== origin.origin)) return null;
  const name = process.env.NODE_ENV === "production" ? "__Host-swr_operator_session" : "swr_operator_session";
  const values = (await cookies()).getAll(name);
  if (values.length !== 1 || !/^[A-Za-z0-9._~-]{1,512}$/.test(values[0].value)) return null;
  const raw = process.env.API_INTERNAL_URL;
  if (!raw || !/^https?:\/\/[^\s\\/?#@]+\/?$/.test(raw)) return null;
  try {
    const url = new URL("/api/operator/auth/me", raw);
    if (url.port === "0") return null;
    // Native GET preserves the validated Host and never follows a redirect.
    const get = url.protocol === "https:" ? getHTTPS : getHTTP;
    const result = await new Promise<Overview | null>((resolve, reject) => {
      const req = get(url, {
        signal: AbortSignal.timeout(10_000),
        headers: { Host: origin.host, Cookie: name + "=" + values[0].value, Accept: "application/json" },
      }, response => {
        response.once("error", reject);
        if (response.statusCode !== 200 || response.headers["content-type"]?.split(";")[0] !== "application/json") {
          response.resume(); resolve(null); return;
        }
        let length = 0;
        const chunks: Buffer[] = [];
        response.on("data", (chunk: Buffer) => {
          length += chunk.length;
          if (length > 128 * 1024) { response.destroy(); resolve(null); return; }
          chunks.push(chunk);
        });
        response.once("end", () => {
          try {
            const { id, name, email, roles } = (JSON.parse(Buffer.concat(chunks).toString()) as OperatorMe).account;
            const known = getDictionary(locale).operatorAuth.roles;
            if (typeof id !== "string" || !id || typeof name !== "string" || typeof email !== "string" ||
                !Array.isArray(roles) || !roles.length || !roles.every(role => typeof role === "string" && Object.hasOwn(known, role))) {
              resolve(null); return;
            }
            resolve({ id, name, email, roles });
          } catch { resolve(null); }
        });
      });
      req.once("error", reject);
    });
    return result;
  } catch { return null; }
}
