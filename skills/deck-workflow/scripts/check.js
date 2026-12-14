// Evaluated in a preview page by shoot.sh. Returns "fonts ok; fits" or the problems found.
// Margins are the Slides type's 128px (layout.md: flow stops at y 952, x 128..W-128).
(() => {
  const s = document.querySelector('body > section');
  const W = s.clientWidth, H = s.clientHeight, M = 128;
  const out = [];
  const pinned = e => { for (let k = e; k && k !== s; k = k.parentElement) if (getComputedStyle(k).position === 'absolute') return true; return false; };
  const label = e => (typeof e.className === 'string' && e.className ? e.className : e.tagName) + ':' + (e.textContent || '').trim().slice(0, 24);
  if (s.scrollHeight > H) out.push('SCROLL section ' + s.scrollHeight + 'px tall');
  for (const e of s.querySelectorAll('*')) {
    const b = e.getBoundingClientRect();
    if (!b.width || pinned(e)) continue; // ponytail: pinned boxes (footers, backdrops) are not margin-checked
    if (b.bottom > H - M + 1) out.push('BOTTOM ' + Math.round(b.bottom) + ' ' + label(e));
    if (b.left < M - 1 || b.right > W - M + 1) out.push('X ' + Math.round(b.left) + '-' + Math.round(b.right) + ' ' + label(e));
    if (/^(P|LI|TD|TH|H1|H2|H3)$/.test(e.tagName) && e.scrollWidth > e.clientWidth + 1) out.push('WIDE ' + label(e));
  }
  // A squeezed flex child lets text run out of its painted box without any scroll overflow.
  for (const box of s.querySelectorAll('div')) {
    const cs = getComputedStyle(box);
    const painted = !/rgba\(0, 0, 0, 0\)|transparent/.test(cs.backgroundColor) || parseFloat(cs.borderTopWidth) > 0 || parseFloat(cs.borderRightWidth) > 0 || cs.boxShadow !== 'none';
    if (!painted || pinned(box)) continue;
    const r = box.getBoundingClientRect();
    const k = [...box.querySelectorAll('*')].find(c => {
      const kb = c.getBoundingClientRect();
      // inline boxes are skipped: their rect is the font's full height, taller than a tight line-height
      return kb.width && !pinned(c) && getComputedStyle(c).display !== 'inline' && (kb.bottom > r.bottom + 1 || kb.right > r.right + 1 || kb.left < r.left - 1);
    });
    if (k) out.push('SPILL ' + label(k) + ' out of ' + label(box));
  }
  // A deck.css font-size that loses to a more specific rule ('.card p' beats '.big') shows text at the wrong size.
  const deckCss = document.getElementById('deck-css');
  for (const r of (deckCss && deckCss.sheet ? deckCss.sheet.cssRules : [])) {
    if (!r.style || !/px$/.test(r.style.fontSize)) continue;
    let hits = [];
    try { hits = s.querySelectorAll(r.selectorText); } catch (e) { continue; }
    for (const e of hits) {
      const got = getComputedStyle(e).fontSize;
      if (!e.style.fontSize && got !== r.style.fontSize) out.push('OVERRIDDEN ' + r.selectorText + ' ' + r.style.fontSize + ' -> ' + got + ' on ' + label(e));
    }
  }
  // Fonts load per face (weight, style, script subset) only when text uses them, so check the faces this slide's text uses.
  const fams = new Set((document.body.dataset.fams || '').split('|').filter(Boolean));
  const missing = new Set();
  for (const e of s.querySelectorAll('*')) {
    const txt = [...e.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent).join('').trim();
    if (!txt || !e.getClientRects().length) continue; // hidden text (the notes <aside>) never loads its face
    const cs = getComputedStyle(e);
    const f = cs.fontFamily.split(',')[0].trim().replace(/^["']|["']$/g, '');
    if (fams.size && !fams.has(f) && !/^(serif|sans-serif|monospace|system-ui|cursive)$/.test(f)) missing.add(f + ' (no face in deck.json)');
    else if (fams.has(f) && !document.fonts.check(cs.fontStyle + ' ' + cs.fontWeight + ' 30px "' + f + '"', txt)) missing.add(f + ' ' + cs.fontWeight);
  }
  return (missing.size ? 'FONTS MISSING ' + [...missing].join(',') + '; ' : 'fonts ok; ') + ([...new Set(out)].slice(0, 10).join(' | ') || 'fits');
})()
