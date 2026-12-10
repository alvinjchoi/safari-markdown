(() => {
  const MARKER_ATTR = "data-safari-markdown-rendered";
  const MARKDOWN_PATH_RE = /\.(md|markdown|mdown|mkd|mkdn)(?:[?#].*)?$/i;
  const BLOCKED_TAGS = new Set([
    "script", "iframe", "object", "embed", "link", "meta", "base",
    "form", "button", "input", "textarea", "select", "option",
    "svg", "math", "video", "audio", "source", "track"
  ]);
  const URL_ATTRS = new Set(["href", "src", "srcset", "action", "formaction", "poster", "xlink:href"]);
  const MARKDOWN_CONTENT_TYPE_RE = /(?:text\/(?:x-)?markdown|text\/plain|application\/octet-stream)/i;

  function extractCharset(contentType) {
    if (!contentType) return null;
    const match = /charset\s*=\s*([^;]+)/i.exec(contentType);
    return match ? match[1].trim().toLowerCase() : null;
  }

  function isMarkdownUrl(url) {
    return MARKDOWN_PATH_RE.test(url.pathname);
  }

  function looksLikePlainPreDocument() {
    const body = document.body;
    if (!body) return false;
    if (body.children.length !== 1) return false;
    const onlyChild = body.firstElementChild;
    return onlyChild ? onlyChild.tagName.toLowerCase() === "pre" : false;
  }

  function isLikelyMarkdownView(url) {
    if (url.protocol === "file:") return isMarkdownUrl(url) || looksLikePlainPreDocument();
    if (!isMarkdownUrl(url)) return false;
    if (MARKDOWN_CONTENT_TYPE_RE.test(document.contentType || "")) return true;
    return looksLikePlainPreDocument();
  }

  function mojibakeScore(text) {
    let score = 0;
    const patterns = text.match(/(?:Ã.|Â.|â.|ð.|�)/g);
    if (patterns) score += patterns.length;

    for (let i = 0; i < text.length; i += 1) {
      const code = text.charCodeAt(i);
      if (code >= 0x80 && code <= 0x9F) score += 1;
    }

    return score;
  }

  const CP1252_CODEPOINT_TO_BYTE = new Map([
    [0x20AC, 0x80], [0x201A, 0x82], [0x0192, 0x83], [0x201E, 0x84], [0x2026, 0x85],
    [0x2020, 0x86], [0x2021, 0x87], [0x02C6, 0x88], [0x2030, 0x89], [0x0160, 0x8A],
    [0x2039, 0x8B], [0x0152, 0x8C], [0x017D, 0x8E], [0x2018, 0x91], [0x2019, 0x92],
    [0x201C, 0x93], [0x201D, 0x94], [0x2022, 0x95], [0x2013, 0x96], [0x2014, 0x97],
    [0x02DC, 0x98], [0x2122, 0x99], [0x0161, 0x9A], [0x203A, 0x9B], [0x0153, 0x9C],
    [0x017E, 0x9E], [0x0178, 0x9F]
  ]);

  function encodeAsWindows1252Bytes(text) {
    const bytes = [];

    for (const ch of text) {
      const codePoint = ch.codePointAt(0);
      if (codePoint <= 0xFF) {
        bytes.push(codePoint);
        continue;
      }
      if (CP1252_CODEPOINT_TO_BYTE.has(codePoint)) {
        bytes.push(CP1252_CODEPOINT_TO_BYTE.get(codePoint));
        continue;
      }
      return null;
    }

    return new Uint8Array(bytes);
  }

  function repairMojibake(text) {
    if (!text) return text;

    const before = mojibakeScore(text);
    if (before === 0) return text;

    const bytes = encodeAsWindows1252Bytes(text);
    if (!bytes) return text;

    const repaired = new TextDecoder("utf-8", { fatal: false }).decode(bytes);
    if (!repaired) return text;

    const after = mojibakeScore(repaired);
    return after < before ? repaired : text;
  }

  function decodeMarkdown(bytes, contentType) {
    const charset = extractCharset(contentType);
    const candidates = [];

    if (charset) candidates.push({ name: charset, fatal: false });
    candidates.push(
      { name: "utf-8", fatal: true },
      { name: "utf-8", fatal: false },
      { name: "utf-16le", fatal: false },
      { name: "windows-1252", fatal: false }
    );

    for (const candidate of candidates) {
      try {
        const decoded = new TextDecoder(candidate.name, { fatal: candidate.fatal }).decode(bytes);
        return repairMojibake(decoded);
      } catch (_err) {
        // Try the next decoder.
      }
    }

    return repairMojibake(new TextDecoder().decode(bytes));
  }

  async function fetchRawMarkdown() {
    const response = await fetch(window.location.href, { cache: "no-store" });
    const bytes = await response.arrayBuffer();
    return {
      text: decodeMarkdown(bytes, response.headers.get("content-type")),
      contentType: response.headers.get("content-type") || ""
    };
  }

  function readFromDocument() {
    if (!document.body) return "";
    const pre = document.querySelector("pre");
    if (pre && pre.textContent) return repairMojibake(pre.textContent);
    return repairMojibake(document.body.innerText || "");
  }

  function escapeHtml(text) {
    return String(text)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function decodeUrlForCheck(value) {
    let current = String(value);
    for (let pass = 0; pass < 3; pass += 1) {
      const next = current
        .replace(/&#x([0-9a-f]+);?/gi, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
        .replace(/&#(\d+);?/g, (_, dec) => String.fromCodePoint(parseInt(dec, 10)))
        .replace(/&colon;/gi, ":");
      if (next === current) break;
      current = next;
    }
    return current.replace(/[\u0000-\u0020]+/g, "").toLowerCase();
  }

  function isUnsafeUrl(value) {
    const normalized = decodeUrlForCheck(value);
    return normalized.startsWith("javascript:")
      || normalized.startsWith("data:")
      || normalized.startsWith("vbscript:");
  }

  function markdownParseOptions() {
    const options = { gfm: true, breaks: false };
    if (window.marked && typeof window.marked.Renderer === "function") {
      const renderer = new window.marked.Renderer();
      renderer.html = (token) => {
        const text = typeof token === "string" ? token : (token && token.text) || "";
        return escapeHtml(text);
      };
      options.renderer = renderer;
    }
    return options;
  }

  function sanitizeRenderedHtml(html) {
    const template = document.createElement("template");
    template.innerHTML = html;

    const nodes = template.content.querySelectorAll("*");
    for (const node of nodes) {
      if (BLOCKED_TAGS.has(node.tagName.toLowerCase())) {
        node.remove();
        continue;
      }

      for (const attr of [...node.attributes]) {
        const name = attr.name.toLowerCase();
        if (name.startsWith("on") || (URL_ATTRS.has(name) && isUnsafeUrl(attr.value))) {
          node.removeAttribute(attr.name);
        }
      }
    }

    return template.innerHTML;
  }

  function render(markdown) {
    if (!markdown || !markdown.trim()) return;
    if (document.documentElement.hasAttribute(MARKER_ATTR)) return;

    const rendered = window.marked.parse(markdown, markdownParseOptions());

    const safeRendered = sanitizeRenderedHtml(rendered);

    if (!document.body) return;

    document.documentElement.setAttribute(MARKER_ATTR, "true");
    document.body.innerHTML = `
      <main class="smd-root">
        <article class="markdown-body">${safeRendered}</article>
      </main>
    `;
  }

  function extensionApi() {
    return globalThis.browser ?? globalThis.chrome;
  }

  function isPreviewPage() {
    return /\/preview\.html$/i.test(window.location.pathname);
  }

  async function readStashedMarkdown() {
    const api = extensionApi();
    if (!api || !api.storage || !api.storage.session) return null;
    const stored = await api.storage.session.get("safariMarkdownPreview");
    const payload = stored && stored.safariMarkdownPreview;
    if (!payload || typeof payload.text !== "string" || !payload.text.trim()) return null;
    return payload;
  }

  async function renderStashedPreview() {
    if (document.documentElement.hasAttribute(MARKER_ATTR)) return;
    const stashed = await readStashedMarkdown();
    if (!stashed) return;
    if (stashed.title) document.title = stashed.title;
    render(stashed.text);
    const api = extensionApi();
    if (api && api.storage && api.storage.session) {
      api.storage.session.remove("safariMarkdownPreview");
    }
  }

  (async () => {
    if (isPreviewPage()) {
      await renderStashedPreview();
      return;
    }

    const url = new URL(window.location.href);
    if (!isLikelyMarkdownView(url)) return;

    let markdown = "";
    let contentType = "";

    try {
      const result = await fetchRawMarkdown();
      markdown = repairMojibake(result.text);
      contentType = result.contentType;
      if (contentType && /text\/html/i.test(contentType)) return;
    } catch (_err) {
      markdown = readFromDocument();
    }

    if (!markdown || !markdown.trim()) {
      markdown = readFromDocument();
    }

    render(markdown);
  })().catch((err) => {
    console.error("[Safari Markdown] injected renderer failed:", err);
  });
})();
