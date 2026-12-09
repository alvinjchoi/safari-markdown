(() => {
  const ext = globalThis.browser ?? globalThis.chrome;
  const MARKDOWN_RE = /\.(md|markdown|mdown|mkd|mkdn)(?:[?#].*)?$/i;
  // Safari ignores this string and delivers the message to SafariWebExtensionHandler.
  const NATIVE_APP = "com.example.safarimarkdown";

  function isMarkdownUrl(rawUrl) {
    if (!rawUrl) return false;
    try {
      const parsed = new URL(rawUrl);
      return MARKDOWN_RE.test(parsed.pathname);
    } catch (_err) {
      return false;
    }
  }

  function filePathFromFileUrl(rawUrl) {
    if (!rawUrl) return null;
    let parsed;
    try {
      parsed = new URL(rawUrl);
    } catch (_err) {
      return null;
    }
    if (parsed.protocol !== "file:") return null;
    if (!MARKDOWN_RE.test(parsed.pathname)) return null;
    try {
      return decodeURIComponent(parsed.pathname);
    } catch (_err) {
      return parsed.pathname;
    }
  }

  function delay(ms) {
    return new Promise((resolve) => {
      setTimeout(resolve, ms);
    });
  }

  function sendNative(payload) {
    return new Promise((resolve, reject) => {
      if (!ext.runtime || typeof ext.runtime.sendNativeMessage !== "function") {
        reject(new Error("sendNativeMessage is unavailable"));
        return;
      }

      let settled = false;
      const finish = (err, response) => {
        if (settled) return;
        settled = true;
        if (err) reject(err);
        else resolve(response);
      };

      const callback = (response) => {
        const lastError = ext.runtime.lastError;
        if (lastError) finish(new Error(lastError.message || "Native message failed"));
        else finish(null, response);
      };

      try {
        const maybe = ext.runtime.sendNativeMessage(NATIVE_APP, payload, callback);
        if (maybe && typeof maybe.then === "function") {
          maybe.then((response) => finish(null, response), (err) => finish(err));
        }
      } catch (err) {
        finish(err);
      }
    });
  }

  async function injectRenderer(tabId) {
    const target = { tabId };
    await ext.scripting.insertCSS({
      target,
      files: ["src/markdown.css"]
    });
    await ext.scripting.executeScript({
      target,
      files: ["vendor/marked.umd.js", "src/injected-render.js"]
    });
  }

  async function waitForLoopback(tabId) {
    const deadline = Date.now() + 8000;
    while (Date.now() < deadline) {
      const fresh = await ext.tabs.get(tabId);
      if (
        fresh &&
        fresh.status === "complete" &&
        typeof fresh.url === "string" &&
        fresh.url.startsWith("http://127.0.0.1:")
      ) {
        return fresh.url;
      }
      await delay(100);
    }
    throw new Error("Timed out waiting for the local preview to load");
  }

  async function renderFileInLoopback(tab) {
    const path = filePathFromFileUrl(tab.url);
    if (!path) {
      throw new Error("This file URL is not a Markdown path");
    }

    const response = await sendNative({ type: "serveLocalMarkdown", path });
    const ok = response && (response.ok === true || response.ok === 1);
    if (!ok || typeof response.url !== "string") {
      const detail = response && response.error ? response.error : "Native host did not return a preview URL";
      throw new Error(detail);
    }

    const filename = path.split("/").pop() || "Markdown";
    if (typeof response.text === "string" && ext.storage && ext.storage.session) {
      await ext.storage.session.set({
        safariMarkdownPreview: { text: response.text, title: response.filename || filename }
      });
    }

    await ext.tabs.update(tab.id, { url: response.url });
    const fresh = await ext.tabs.get(tab.id);
    if (!(fresh && fresh.status === "complete" && typeof fresh.url === "string" && fresh.url.startsWith("http://127.0.0.1:"))) {
      await waitForLoopback(tab.id);
    }
    // Inject only after the tab is http://127.0.0.1. Safari will not run this on file://.
    await injectRenderer(tab.id);
    const rendered = await waitForRenderedMarker(tab.id);
    if (rendered === true) {
      if (ext.storage && ext.storage.session) {
        ext.storage.session.remove("safariMarkdownPreview");
      }
      return;
    }
    if (rendered === false) {
      await openStashedPreview(tab.id);
    }
  }

  async function pageHasMarker(tabId) {
    const results = await ext.scripting.executeScript({
      target: { tabId },
      func: () => document.documentElement.hasAttribute("data-safari-markdown-rendered")
    });
    return Array.isArray(results) && results.some((item) => item && item.result === true);
  }

  // true: rendered, false: not rendered, null: this Safari build could not answer.
  async function waitForRenderedMarker(tabId) {
    const deadline = Date.now() + 1000;
    while (Date.now() < deadline) {
      try {
        if (await pageHasMarker(tabId)) return true;
      } catch (_err) {
        return null;
      }
      await delay(100);
    }
    return false;
  }

  async function openStashedPreview(tabId) {
    if (!ext.runtime || typeof ext.runtime.getURL !== "function") {
      throw new Error("Loopback preview did not render");
    }
    const page = ext.runtime.getURL("src/preview.html");
    await ext.tabs.update(tabId, { url: page });
    const deadline = Date.now() + 8000;
    while (Date.now() < deadline) {
      const fresh = await ext.tabs.get(tabId);
      if (
        fresh &&
        fresh.status === "complete" &&
        typeof fresh.url === "string" &&
        fresh.url.indexOf("preview.html") !== -1
      ) {
        try {
          await injectRenderer(tabId);
        } catch (_err) {
          // preview.html loads marked and injected-render.js on its own.
        }
        return;
      }
      await delay(100);
    }
    throw new Error("Timed out opening the Markdown preview");
  }

  async function resolveTab(tab) {
    if (!tab || typeof tab.id !== "number") return tab;
    if (typeof tab.url === "string" && tab.url) return tab;
    if (!ext.tabs || typeof ext.tabs.get !== "function") return tab;
    try {
      const fresh = await ext.tabs.get(tab.id);
      return fresh || tab;
    } catch (_err) {
      return tab;
    }
  }

  async function renderActiveMarkdownTab(tab) {
    if (!ext || !ext.scripting) return;
    if (!tab || typeof tab.id !== "number") return;

    const current = await resolveTab(tab);
    if (!current || typeof current.id !== "number") return;

    if (!current.url) {
      throw new Error("Safari did not share this tab's URL, so the local file path is unknown");
    }

    if (filePathFromFileUrl(current.url)) {
      await renderFileInLoopback(current);
      return;
    }

    if (!isMarkdownUrl(current.url)) return;
    await injectRenderer(current.id);
  }

  if (!ext || !ext.action) return;

  ext.action.onClicked.addListener((tab) => {
    renderActiveMarkdownTab(tab).catch((err) => {
      console.error("[Safari Markdown] On-click render failed:", err);
    });
  });
})();
