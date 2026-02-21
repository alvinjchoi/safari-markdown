(() => {
  const ext = globalThis.browser ?? globalThis.chrome;
  const MARKDOWN_RE = /\.(md|markdown|mdown|mkd|mkdn)(?:[?#].*)?$/i;

  function isMarkdownUrl(rawUrl) {
    if (!rawUrl) return false;
    try {
      const parsed = new URL(rawUrl);
      return MARKDOWN_RE.test(parsed.pathname);
    } catch (_err) {
      return false;
    }
  }

  async function renderActiveMarkdownTab(tab) {
    if (!ext || !ext.scripting) return;
    if (!tab || typeof tab.id !== "number") return;

    if (!isMarkdownUrl(tab.url)) return;

    const target = { tabId: tab.id };

    await ext.scripting.insertCSS({
      target,
      files: ["src/markdown.css"]
    });

    await ext.scripting.executeScript({
      target,
      files: ["vendor/marked.umd.js", "src/injected-render.js"]
    });
  }

  if (!ext || !ext.action) return;

  ext.action.onClicked.addListener((tab) => {
    renderActiveMarkdownTab(tab).catch((err) => {
      console.error("[Safari Markdown] On-click render failed:", err);
    });
  });
})();
