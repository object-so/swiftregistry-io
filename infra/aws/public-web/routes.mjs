// One allowlist for packaging and for the CloudFront viewer-request function.
const paths = [
  "", "/contact-sales", "/deployment", "/enterprise", "/faq", "/jfrog", "/pricing",
  "/product", "/sponsor", "/trust", "/use-cases", "/docs/api", "/docs/basics",
  "/docs/ci", "/docs/migration", "/docs/quickstart", "/docs/setup",
  "/docs/troubleshooting", "/docs/xcode",
];
export const documents = ["ko", "en", "ja"].flatMap(locale => paths.map(path => "/" + locale + path));

// Serialized into the function. Keep all dependencies explicit.
export function publicDocument(request, allowed) {
  if (request.method !== "GET" && request.method !== "HEAD") return false;
  if (allowed.indexOf(request.uri) < 0 || Object.keys(request.querystring).length ||
      Object.keys(request.cookies).length) return false;
  // RSC, Server Actions, auth, preview and unknown headers always go to Next.
  const ordinary = /^(host|accept|accept-language|accept-encoding|user-agent|upgrade-insecure-requests|sec-fetch-(site|mode|dest|user)|sec-ch-ua(-mobile|-platform)?|priority)$/;
  return Object.keys(request.headers).every(key => ordinary.test(key)) &&
    (!request.headers.accept || request.headers.accept.value.indexOf("text/html") >= 0);
}
