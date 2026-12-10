// BetterCoding — pont injecté dans l'aperçu (avant tout script de la page).
// Console et erreurs JS → app ; lien aperçu → code (⌥-clic ou mode lien) ;
// surlignage code → aperçu ; mise à jour à chaud par DOM morphing.
(() => {
  if (window.__bc) return;
  const post = (message) => {
    try { window.webkit.messageHandlers.bc.postMessage(message); } catch (_) {}
  };

  // --- Console et erreurs -----------------------------------------------------
  const format = (args) => args.map((value) => {
    if (typeof value === "string") return value;
    if (value instanceof Error) return value.stack || String(value);
    try { return JSON.stringify(value); } catch (_) { return String(value); }
  }).join(" ");
  for (const level of ["log", "info", "warn", "error", "debug"]) {
    const original = console[level].bind(console);
    console[level] = (...args) => { post({ kind: "console", level, text: format(args) }); original(...args); };
  }
  addEventListener("error", (event) => {
    if (event.target && event.target !== window && event.target.tagName) {
      post({ kind: "error", message: "Ressource introuvable : " + (event.target.src || event.target.href || event.target.tagName), line: 0 });
      return;
    }
    post({ kind: "error", message: event.message || String(event.error), line: event.lineno || 0 });
  }, true);
  addEventListener("unhandledrejection", (event) => {
    const reason = event.reason;
    post({ kind: "error", message: "Promesse rejetée : " + ((reason && reason.message) || String(reason)), line: 0 });
  });

  // --- Surlignage --------------------------------------------------------------
  let overlay = null;
  let pinned = null;
  let linkMode = false;
  const ensureOverlay = () => {
    if (!overlay || !overlay.isConnected) {
      overlay = document.createElement("div");
      overlay.id = "__bc_overlay";
      Object.assign(overlay.style, {
        position: "fixed", pointerEvents: "none", zIndex: "2147483647", display: "none",
        border: "2px solid #0A84FF", background: "rgba(10,132,255,0.12)", borderRadius: "4px",
        transition: "left .12s ease, top .12s ease, width .12s ease, height .12s ease",
      });
      document.documentElement.appendChild(overlay);
    }
    return overlay;
  };
  const outline = (element) => {
    const box = ensureOverlay();
    if (!element) { box.style.display = "none"; return; }
    const r = element.getBoundingClientRect();
    Object.assign(box.style, { display: "block", left: r.left + "px", top: r.top + "px", width: r.width + "px", height: r.height + "px" });
  };
  const linkedElement = (event) => event.target && event.target.closest ? event.target.closest("[data-bc-line]") : null;

  document.addEventListener("mousemove", (event) => {
    if (linkMode || event.altKey) outline(linkedElement(event));
    else if (!pinned) outline(null);
  }, true);
  document.addEventListener("click", (event) => {
    if (!(linkMode || event.altKey)) return;
    const element = linkedElement(event);
    if (!element) return;
    event.preventDefault();
    event.stopPropagation();
    post({ kind: "select", line: parseInt(element.getAttribute("data-bc-line"), 10) });
  }, true);
  addEventListener("scroll", () => { if (pinned) outline(pinned); }, true);

  let unpinTimer = null;
  const highlightLine = (line) => {
    let best = null;
    let bestLine = -1;
    for (const element of document.querySelectorAll("[data-bc-line]")) {
      const value = parseInt(element.getAttribute("data-bc-line"), 10);
      if (value <= line && value >= bestLine) { best = element; bestLine = value; }
    }
    pinned = best;
    outline(best);
    if (best && best.scrollIntoView) best.scrollIntoView({ block: "nearest", inline: "nearest", behavior: "smooth" });
    clearTimeout(unpinTimer);
    unpinTimer = setTimeout(() => { pinned = null; if (!linkMode) outline(null); }, 1600);
  };

  // --- DOM morphing (hot reload qui garde l'état et le défilement) -------------
  const syncAttributes = (from, to) => {
    for (const attribute of Array.from(from.attributes)) {
      if (!to.hasAttribute(attribute.name)) from.removeAttribute(attribute.name);
    }
    for (const attribute of Array.from(to.attributes)) {
      if (from.getAttribute(attribute.name) !== attribute.value) from.setAttribute(attribute.name, attribute.value);
    }
  };
  const morphChildren = (from, to) => {
    const current = Array.from(from.childNodes).filter((node) => node.id !== "__bc_overlay");
    const next = Array.from(to.childNodes);
    next.forEach((node, index) => {
      if (index < current.length) morphNode(current[index], node);
      else from.appendChild(document.importNode(node, true));
    });
    for (let index = next.length; index < current.length; index++) current[index].remove();
  };
  const morphNode = (from, to) => {
    if (from.nodeType !== to.nodeType || from.nodeName !== to.nodeName) {
      from.replaceWith(document.importNode(to, true));
      return;
    }
    if (from.nodeType === Node.TEXT_NODE || from.nodeType === Node.COMMENT_NODE) {
      if (from.nodeValue !== to.nodeValue) from.nodeValue = to.nodeValue;
      return;
    }
    if (from.nodeType !== Node.ELEMENT_NODE) return;
    syncAttributes(from, to);
    if (from.nodeName === "SCRIPT") return;             // jamais rejoué
    if (from.nodeName === "STYLE") {
      if (from.textContent !== to.textContent) from.textContent = to.textContent;
      return;
    }
    morphChildren(from, to);
  };
  const update = (html) => {
    try {
      const next = new DOMParser().parseFromString(html, "text/html");
      syncAttributes(document.documentElement, next.documentElement);
      morphChildren(document.head, next.head);
      syncAttributes(document.body, next.body);
      morphChildren(document.body, next.body);
      if (document.title !== next.title) document.title = next.title;
      return "ok";
    } catch (error) {
      return "error: " + error.message;
    }
  };

  window.__bc = {
    update,
    highlightLine,
    setLinkMode: (on) => {
      linkMode = !!on;
      document.documentElement.style.cursor = linkMode ? "crosshair" : "";
      if (!linkMode && !pinned) outline(null);
    },
    scrollPosition: () => [window.scrollX, window.scrollY],
  };
})();
