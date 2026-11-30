// Şablon doldurma — web: webapp/src/dilekce.ts (collectTokens, applyTokens,
// findEkList, writeEkler) ile aynı kurallar. Uygulamanın kendi içerik
// dünyasında çalışır; sayfanın kendi betikleri kapalıdır.
(function () {
  var TOKEN_RE = /\[([^\][\n]{1,60})\]/g;
  var original = null;

  function trLower(t) { return t.toLocaleLowerCase("tr-TR"); }

  function textNodesOf(root) {
    var out = [], w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT), n;
    while ((n = w.nextNode())) out.push(n);
    return out;
  }

  function collectTokens(root) {
    var set = {};
    root.querySelectorAll("[data-token]").forEach(function (el) { if (el.dataset.token) set[el.dataset.token] = 1; });
    textNodesOf(root).forEach(function (node) {
      if (node.parentElement && node.parentElement.closest("[data-token]")) return;
      var text = node.nodeValue || "";
      if (text.indexOf("[") < 0) return;
      TOKEN_RE.lastIndex = 0;
      var m;
      while ((m = TOKEN_RE.exec(text))) set[m[1].trim()] = 1;
    });
    return Object.keys(set);
  }

  function applyTokens(root, tokens) {
    root.querySelectorAll("[data-token]").forEach(function (el) {
      var v = tokens[el.dataset.token];
      if (v && el.textContent !== v) el.textContent = v;
    });
    textNodesOf(root).forEach(function (node) {
      if (node.parentElement && node.parentElement.closest("[data-token]")) return;
      var text = node.nodeValue || "";
      if (text.indexOf("[") < 0) return;
      var frag = document.createDocumentFragment(), last = 0, replaced = false, m;
      TOKEN_RE.lastIndex = 0;
      while ((m = TOKEN_RE.exec(text))) {
        var key = m[1].trim(), value = tokens[key];
        if (!value) continue;
        if (m.index > last) frag.appendChild(document.createTextNode(text.slice(last, m.index)));
        var span = document.createElement("span");
        span.dataset.token = key;
        span.textContent = value;
        frag.appendChild(span);
        last = m.index + m[0].length;
        replaced = true;
      }
      if (!replaced) return;
      if (last < text.length) frag.appendChild(document.createTextNode(text.slice(last)));
      node.parentNode.replaceChild(frag, node);
    });
  }

  // Doldurulmamış [ALAN]'ları ekranda işaretle (çıktıda görünmez).
  function markMissing(root) {
    textNodesOf(root).forEach(function (node) {
      if (node.parentElement && node.parentElement.closest("[data-token],[data-missing]")) return;
      var text = node.nodeValue || "";
      if (text.indexOf("[") < 0) return;
      var frag = document.createDocumentFragment(), last = 0, any = false, m;
      TOKEN_RE.lastIndex = 0;
      while ((m = TOKEN_RE.exec(text))) {
        if (m.index > last) frag.appendChild(document.createTextNode(text.slice(last, m.index)));
        var span = document.createElement("span");
        span.setAttribute("data-missing", "");
        span.textContent = m[0];
        frag.appendChild(span);
        last = m.index + m[0].length;
        any = true;
      }
      if (!any) return;
      if (last < text.length) frag.appendChild(document.createTextNode(text.slice(last)));
      node.parentNode.replaceChild(frag, node);
    });
  }

  function findEkList(root) {
    var marked = root.querySelector("[data-ekler]");
    if (marked) return marked;
    var blocks = root.querySelectorAll("h1,h2,h3,h4,p,div,strong,b");
    for (var i = 0; i < blocks.length; i++) {
      var el = blocks[i], text = (el.textContent || "").trim();
      if (!/^(dilekçe\s*ek(i|leri)?|ek(ler|leri)?)\s*[:：]?$/.test(trLower(text))) continue;
      var sib = el.nextElementSibling;
      if (!sib && el.parentElement) sib = el.parentElement.nextElementSibling;
      while (sib && !(sib.textContent || "").trim()) sib = sib.nextElementSibling;
      if (sib && (sib.tagName === "UL" || sib.tagName === "OL")) { sib.setAttribute("data-ekler", ""); return sib; }
    }
    return null;
  }

  function readEkler(root) {
    var list = findEkList(root);
    if (!list) return [];
    return Array.prototype.map.call(list.querySelectorAll("li"), function (li) { return (li.textContent || "").trim(); });
  }

  function writeEkler(root, items) {
    var list = findEkList(root);
    if (!list) {
      if (!items.length) return;
      var heading = document.createElement("p");
      heading.innerHTML = "<strong>EKLER:</strong>";
      heading.style.textAlign = "left";
      list = document.createElement("ol");
      list.setAttribute("data-ekler", "");
      root.appendChild(heading);
      root.appendChild(list);
    }
    list.innerHTML = "";
    items.forEach(function (item) {
      var li = document.createElement("li");
      li.textContent = item;
      list.appendChild(li);
    });
  }

  window.R360 = {
    // Şablon gövdesini yükler; belgedeki alanları ve ekleri döndürür.
    load: function (html) {
      var sheet = document.getElementById("sheet");
      sheet.innerHTML = html;
      // Gövdede kalmış olabilecek etkin içerik temizlenir (sayfa betikleri zaten kapalı).
      sheet.querySelectorAll("script,iframe,object,embed,link,meta,form").forEach(function (el) { el.remove(); });
      sheet.querySelectorAll("*").forEach(function (el) {
        Array.prototype.slice.call(el.attributes).forEach(function (a) {
          if (/^on/i.test(a.name) || /^\s*javascript:/i.test(a.value)) el.removeAttribute(a.name);
        });
      });
      original = sheet.innerHTML;
      return { tokens: collectTokens(sheet), ekler: readEkler(sheet) };
    },
    // Her seçim değişikliğinde özgün gövdeden yeniden doldurur.
    apply: function (tokens, ekler) {
      var sheet = document.getElementById("sheet");
      if (original === null) return [];
      sheet.innerHTML = original;
      applyTokens(sheet, tokens || {});
      if (ekler) writeEkler(sheet, ekler);
      markMissing(sheet);
      return collectTokens(sheet).filter(function (k) { return !(tokens && tokens[k]); });
    },
    output: function (on) { document.body.classList.toggle("cikti", !!on); return true; }
  };
})();
