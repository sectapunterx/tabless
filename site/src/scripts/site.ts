// Runs on every page: smooth scroll, the nav, the download buttons, copy buttons and the site
// search. Ctrl+K and / search this page and the guides.
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import Lenis from 'lenis';
import { detectCurrentOS, OS_LABEL, type DesktopOS } from '../lib/os';

gsap.registerPlugin(ScrollTrigger);

export const $ = <T extends Element = HTMLElement>(s: string, r: ParentNode = document) => r.querySelector(s) as T;
export const $$ = <T extends Element = HTMLElement>(s: string, r: ParentNode = document) => [...r.querySelectorAll(s)] as T[];
export const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
export const typing = (e: Event) => !!(e.target as HTMLElement)?.closest?.('input, textarea, select, [contenteditable]');
export const EN = document.documentElement.lang === 'en';
export const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!);

/* ---------- smooth scroll ---------- */
export const lenis = reduce ? null : new Lenis({ lerp: 0.085 });
if (lenis) {
  lenis.on('scroll', ScrollTrigger.update);
  gsap.ticker.add((t) => lenis.raf(t * 1000));
  gsap.ticker.lagSmoothing(0);
}
export const scrollToEl = (target: HTMLElement | number, offset = -80) => {
  const top = typeof target === 'number' ? target : target.getBoundingClientRect().top + scrollY + offset;
  if (lenis) lenis.scrollTo(top, { duration: 0.65 });
  else scrollTo(0, top);
};
const reveal = (el: HTMLElement) => {
  if (!el.matches('summary, a[href], button, input, select, [tabindex]')) el.tabIndex = -1;
  el.focus({ preventScroll: true });
  const handled = !el.dispatchEvent(new Event('site-reveal', { bubbles: true, cancelable: true }));
  if (!handled) scrollToEl(el);
};
$$<HTMLAnchorElement>('[data-scroll]').forEach((a) =>
  a.addEventListener('click', (e) => {
    if (e.button !== 0 || e.altKey || e.ctrlKey || e.shiftKey || e.metaKey) return;
    const hash = a.dataset.scroll!;
    const element = document.getElementById(hash.slice(1));
    if (!element) return;
    e.preventDefault();
    if (location.hash !== hash) history.pushState(null, '', hash);
    reveal(element);
  }),
);

/* ---------- nav ---------- */
const nav = $('.nav');
ScrollTrigger.create({ start: 24, end: 'max', onToggle: (s) => nav.classList.toggle('scrolled', s.isActive) });

/* ---------- download buttons: name this platform; they lead to the download page ---------- */
const downloadFor = EN ? 'Download for' : 'Скачать для';
const detected = detectCurrentOS();
const desktop: DesktopOS | null = detected && detected !== 'mobile' ? detected : null;
if (desktop) {
  $$<HTMLAnchorElement>('a[data-os-cta]').forEach((a) => {
    const label = $('[data-app]', a);
    if (label) label.textContent = `${downloadFor} ${OS_LABEL[desktop]}`;
  });
  $$(`[data-os="${desktop}"]`).forEach((el) => el.classList.add('mine'));
}
if (detected === 'mobile') $$('[data-mobile-note]').forEach((n) => (n.hidden = false));

/* ---------- copy buttons ---------- */
$$<HTMLButtonElement>('[data-copy]').forEach((b) => {
  b.hidden = false;
  b.addEventListener('click', async () => {
    if (b.disabled) return;
    b.disabled = true;
    const label = b.textContent;
    try {
      await navigator.clipboard.writeText(b.dataset.copy!);
      b.textContent = b.dataset.done!;
    } catch {
      const pre = b.closest('.scoop, figure')?.querySelector('pre');
      if (pre) {
        const range = document.createRange();
        range.selectNodeContents(pre);
        const selection = window.getSelection();
        selection?.removeAllRanges();
        selection?.addRange(range);
      }
      b.textContent = EN ? 'Copy manually' : 'Скопируйте вручную';
    }
    setTimeout(() => { b.textContent = label; b.disabled = false; }, 1800);
  });
});

/* ---------- site search: headings, cards, questions ---------- */
const pal = $<HTMLDialogElement>('.palette');
const palIn = $<HTMLInputElement>('.pal-in', pal);
const palList = $('.pal-list', pal);
const norm = (v: string) => v.toLowerCase().replace(/ё/g, 'е').replace(/оффлайн/g, 'офлайн').replace(/[-‑–]/g, ' ').replace(/\s+/g, ' ').trim();
type Hit = { text: string; detail: string; where: string; el: HTMLElement };
let index: Hit[] = [];
const buildIndex = () => {
  index = $$('main h1, main h2, main h3, main summary, .keycard .kt')
    .map((el) => {
      const sec = el.closest<HTMLElement>('section');
      const detail = el.closest('details, .keycard, .tcard, .os-col')?.textContent ??
        el.parentElement?.querySelector(':scope > p:not(.kicker)')?.textContent ?? '';
      return { detail, text: (el.textContent ?? '').replace(/\s+/g, ' ').trim(), where: sec?.dataset.name ?? '', el };
    })
    .filter((h) => h.text && h.el.getClientRects().length > 0);
  for (const el of $$<HTMLAnchorElement>('a[data-guide]:not([aria-current])')) {
    index.push({ text: el.dataset.guide!, detail: el.textContent ?? '', where: EN ? 'Guide' : 'Руководство', el });
  }
};
let hits: Hit[] = [];
let sel = 0;
const renderPal = () => {
  const words = norm(palIn.value).split(' ').filter(Boolean);
  const match = (text: string) => words.every((word) => norm(text).includes(word));
  // Match a question before answers which merely mention it.
  hits = words.length
    ? index.filter((h) => match(h.text + ' ' + h.where + ' ' + h.detail))
      .sort((a, b) => Number(match(b.text)) - Number(match(a.text)))
    : index.filter((h) => h.el.tagName === 'H2');
  sel = Math.min(sel, Math.max(0, hits.length - 1));
  palList.innerHTML = hits.length
    ? hits.map((h, i) => `<li id="result-${i}" role="option" aria-selected="${i === sel}" data-i="${i}">${esc(h.text)}<small>${esc(h.where)}</small></li>`).join('')
    : `<li class="pal-empty" role="status">${esc(pal.dataset.empty!)}</li>`;
  if (!hits.length) palIn.removeAttribute('aria-activedescendant');
  else {
    palIn.setAttribute('aria-activedescendant', 'result-' + sel);
    if (pal.open) palList.children[sel].scrollIntoView({ block: 'nearest' });
  }
};
const go = (h?: Hit) => {
  if (!h) return;
  pal.close();
  if (h.el instanceof HTMLAnchorElement) {
    h.el.click();
    return;
  }
  const d = h.el.closest('details');
  if (d) d.open = true;
  lenis?.start();
  ScrollTrigger.refresh();
  reveal(h.el);
};
export function openPalette() {
  if (pal.open) return pal.close();
  buildIndex();
  palIn.value = '';
  sel = 0;
  renderPal();
  lenis?.stop();
  pal.showModal();
  palList.scrollTop = 0;
  palIn.focus();
}
pal.addEventListener('close', () => { if (!pal.open && lenis?.isStopped) lenis.start(); });
$('.pal-close', pal).addEventListener('click', () => pal.close());
palIn.addEventListener('input', () => {
  sel = 0;
  renderPal();
});
palIn.addEventListener('keydown', (e) => {
  if (e.isComposing || !hits.length) return;
  if (e.key === 'ArrowDown') {
    sel = Math.min(hits.length - 1, sel + 1);
    renderPal();
    e.preventDefault();
  } else if (e.key === 'ArrowUp') {
    sel = Math.max(0, sel - 1);
    renderPal();
    e.preventDefault();
  } else if (e.key === 'Enter') {
    e.preventDefault();
    go(hits[sel]);
  }
});
palList.addEventListener('click', (e) => {
  const li = (e.target as HTMLElement).closest<HTMLElement>('[data-i]');
  if (li) go(hits[Number(li.dataset.i)]);
});
pal.addEventListener('click', (e) => {
  if (e.target === pal) pal.close();
});
$('.search-btn').addEventListener('click', openPalette);

/* ---------- keys ---------- */
addEventListener('keydown', (e) => {
  if (e.defaultPrevented || e.isComposing || e.repeat) return;
  if ((e.ctrlKey || e.metaKey) && !e.shiftKey && !e.altKey && e.code === 'KeyK') {
    e.preventDefault();
    openPalette();
    return;
  }
  if (typing(e) || e.ctrlKey || e.metaKey || e.altKey || pal.open) return;
  if (e.code === 'Slash' && !e.shiftKey) {
    e.preventDefault();
    openPalette();
  }
});

addEventListener('load', () => ScrollTrigger.refresh());
