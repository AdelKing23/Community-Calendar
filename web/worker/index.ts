/** Cloudflare Worker entry point for Community Calendar web. */
import { handleImageOptimization, DEFAULT_DEVICE_SIZES, DEFAULT_IMAGE_SIZES } from "vinext/server/image-optimization";
import handler from "vinext/server/app-router-entry";

interface Env {
  // Minimal structural types (no @cloudflare/workers-types dependency). DB binding is declared but unused here.
  ASSETS: { fetch(request: Request): Promise<Response> };
  DB: unknown;
  IMAGES: {
    input(stream: ReadableStream): {
      transform(options: Record<string, unknown>): {
        output(options: { format: string; quality: number }): Promise<{ response(): Response }>;
      };
    };
  };
}

interface ExecutionContext {
  waitUntil(promise: Promise<unknown>): void;
  passThroughOnException(): void;
}

// Image security config. SVG sources with .svg extension auto-skip the
// optimization endpoint on the client side (served directly, no proxy).
// To route SVGs through the optimizer (with security headers), set
// dangerouslyAllowSVG: true in next.config.js and uncomment below:
// const imageConfig: ImageConfig = { dangerouslyAllowSVG: true };

const worker = {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === "/_vinext/image") {
      const allowedWidths = [...DEFAULT_DEVICE_SIZES, ...DEFAULT_IMAGE_SIZES];
      return handleImageOptimization(request, {
        fetchAsset: (path) => env.ASSETS.fetch(new Request(new URL(path, request.url))),
        transformImage: async (body, { width, format, quality }) => {
          const result = await env.IMAGES.input(body).transform(width > 0 ? { width } : {}).output({ format, quality });
          return result.response();
        },
      }, allowedWidths);
    }

    const response = await handler.fetch(request, env, ctx);
    if (response.status === 404 && wantsHtmlPage(request, url)) return withSecurityHeaders(friendlyNotFound());
    return withSecurityHeaders(response);
  },
};

// t316 (audit N7): a lost visitor gets a branded page with a way home instead of a bare "Not Found".
// Only page-style GET requests (browser asking for HTML, no file extension); assets and API calls keep plain 404s.
function wantsHtmlPage(request: Request, url: URL): boolean {
  if (request.method !== "GET" && request.method !== "HEAD") return false;
  if (/\.[a-z0-9]{1,8}$/i.test(url.pathname) || url.pathname.startsWith("/_")) return false;
  return (request.headers.get("Accept") ?? "").includes("text/html");
}

function friendlyNotFound(): Response {
  const html = `<!doctype html><html lang="en-NZ"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex"><title>Page not found | Coast Calendar</title><style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#f6f1e7;color:#1a211f;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}main{max-width:420px;margin:24px;padding:32px 28px;background:#fff;border-radius:22px;box-shadow:0 18px 40px rgba(18,28,25,.12);text-align:center}h1{font-family:Georgia,"Times New Roman",serif;font-size:30px;margin:0 0 10px}p{line-height:1.5;margin:0 0 22px;color:#45504c}a{display:inline-block;padding:12px 22px;border-radius:14px;background:#2f6b3f;color:#fff;text-decoration:none;font-weight:700}a:focus-visible{outline:3px solid rgba(31,95,139,.55);outline-offset:2px}</style></head><body><main><h1>Page not found</h1><p>This page has moved or doesn’t exist. Head back to Coast Calendar to see what’s on along the Pōhutukawa Coast.</p><a href="/">Go to Coast Calendar</a></main></body></html>`;
  return new Response(html, { status: 404, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } });
}

// t247: baseline security headers. The web app keeps the Supabase session in localStorage,
// so clickjacking/sniffing protections matter. A full script CSP is a follow-up (needs a nonce
// audit of inline scripts); frame-ancestors is safe to ship now.
function withSecurityHeaders(response: Response): Response {
  const headers = new Headers(response.headers);
  headers.set("Strict-Transport-Security", "max-age=31536000; includeSubDomains");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
  headers.set("Permissions-Policy", "camera=(), microphone=(), geolocation=(self)");
  headers.set("Content-Security-Policy", "frame-ancestors 'none'; base-uri 'self'; object-src 'none'");
  headers.set("X-Frame-Options", "DENY");
  return new Response(response.body, { status: response.status, statusText: response.statusText, headers });
}

export default worker;
