// The home page: desktop captures, scroll scenes, the capture demo, the git scene, the key cards,
// the style divider and the dock. Shared behaviour (smooth scroll, search, downloads) is in site.ts.
import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import { $, $$, EN, esc, reduce, scrollToEl } from './site';

// [one, few, many] in Russian; English only uses one / many
const plural = (n: number, f: [string, string, string]) =>
  EN
    ? f[n === 1 ? 0 : 2]
    : f[n % 10 === 1 && n % 100 !== 11 ? 0 : n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 10 || n % 100 >= 20) ? 1 : 2];

/* runtime strings of the demo; page copy lives in src/data/i18n.ts */
const T = EN
  ? {
      seed: [['Reply to review #482', 'GitHub', 'today'], ['Login rate limit', 'Jira', 'P1'], ['Update dependencies', '#infra', 'Fri']],
      chip: { date: 'date', time: 'time', tag: 'label', pri: 'priority' },
      task: ['task', 'tasks', 'tasks'] as [string, string, string],
      done: 'done',
      allDone: 'all done',
      tick: ['Done', 'Undo'],
    }
  : {
      seed: [['Ответить на ревью #482', 'GitHub', 'сегодня'], ['Rate limit для логина', 'Jira', 'P1'], ['Обновить зависимости', '#infra', 'пт']],
      chip: { date: 'дата', time: 'время', tag: 'тег', pri: 'приоритет' },
      task: ['задача', 'задачи', 'задач'] as [string, string, string],
      done: 'готово',
      allDone: 'всё сделано',
      tick: ['Готово', 'Вернуть'],
    };

/* ---------- hero ---------- */
if (!reduce) {
  gsap
    .timeline({ defaults: { ease: 'expo.out' } })
    .from('.hero .lines > span > span', { yPercent: 105, duration: 1.4, stagger: 0.12 }, 0.1)
    .from('.hero .fade', { y: 18, opacity: 0, duration: 1.2, stagger: 0.1 }, 0.5)
    .from('.hero-shot', { y: 80, opacity: 0, duration: 1.6 }, 0.7);
  gsap.fromTo(
    '.hero-shot .screen',
    { rotateX: 20, scale: 0.9 },
    { rotateX: 0, scale: 1, ease: 'none', scrollTrigger: { trigger: '.hero-shot', start: 'top 92%', end: 'top 20%', scrub: true } },
  );
}

/* ---------- reveals ---------- */
if (!reduce) {
  $$('.reveal').forEach((el) => gsap.from(el, { y: 32, opacity: 0, duration: 1.1, ease: 'expo.out', scrollTrigger: { trigger: el, start: 'top 88%' } }));
}

/* ---------- noise turns into one calm list ---------- */
const field = $('.noise-field');
const pings = $$('.ping', field);
if (reduce) {
  gsap.set(pings, { opacity: 0 });
  gsap.set(['.n-a'], { opacity: 0 });
  gsap.set(['.n-b', '.calm'], { opacity: 1 });
} else {
  const toCentre = (axis: 'x' | 'y') => (_: number, el: HTMLElement) => {
    const f = field.getBoundingClientRect(),
      r = el.getBoundingClientRect();
    return axis === 'x' ? f.left + f.width / 2 - (r.left + r.width / 2) : f.top + f.height / 2 - (r.top + r.height / 2);
  };
  gsap
    .timeline({ scrollTrigger: { trigger: '.noise-stage', start: 'top top', end: '+=170%', pin: true, scrub: 0.8, invalidateOnRefresh: true } })
    .from(pings, { opacity: 0, y: 40, scale: 0.92, stagger: 0.04, duration: 0.25, ease: 'power2.out' }, 0)
    .to(pings, { rotate: (i) => (i % 2 ? 2.5 : -2.5), duration: 0.2, ease: 'sine.inOut' }, 0.3)
    .to(pings, { x: toCentre('x'), y: toCentre('y'), scale: 0.35, opacity: 0, rotate: 0, stagger: 0.015, duration: 0.3, ease: 'power3.in' }, 0.55)
    .to('.n-a', { opacity: 0, y: -16, duration: 0.15 }, 0.58)
    .fromTo('.n-b', { opacity: 0, y: 16 }, { opacity: 1, y: 0, duration: 0.2 }, 0.72)
    .fromTo('.calm', { opacity: 0, scale: 0.94 }, { opacity: 1, scale: 1, duration: 0.25, ease: 'expo.out' }, 0.78)
    .from('.calm .row', { opacity: 0, x: -12, stagger: 0.04, duration: 0.15 }, 0.86)
    .to({}, { duration: 0.15 });
}

/* ---------- live demo: quick capture with the words parsed into chips ---------- */
type Task = { title: string; meta: string[]; done: boolean };
const demo = $('.demo');
const input = $<HTMLInputElement>('.cap-in', demo);
const chipsEl = $('.chips', demo);
const listEl = $('.list', demo);
const emptyEl = $('.empty', demo);
const factsEl = $('.demo-facts', demo);
const tasks: Task[] = T.seed.map(([title, ...meta]) => ({ title, meta, done: false }));
let cursor = 0;

const DAYS: Record<string, string> = {
  пн: 'пн', понедельник: 'пн', вт: 'вт', вторник: 'вт', ср: 'ср', среда: 'ср', среду: 'ср', чт: 'чт', четверг: 'чт',
  пт: 'пт', пятница: 'пт', пятницу: 'пт', сб: 'сб', суббота: 'сб', субботу: 'сб', вс: 'вс', воскресенье: 'вс',
  mon: 'Mon', monday: 'Mon', tue: 'Tue', tuesday: 'Tue', wed: 'Wed', wednesday: 'Wed', thu: 'Thu', thursday: 'Thu',
  fri: 'Fri', friday: 'Fri', sat: 'Sat', saturday: 'Sat', sun: 'Sun', sunday: 'Sun',
};
function parse(raw: string) {
  const words = raw.trim().split(/\s+/).filter(Boolean);
  const r = { title: [] as string[], date: '', time: '', tags: [] as string[], pri: '' };
  for (let i = 0; i < words.length; i++) {
    const w = words[i],
      lw = w.toLowerCase().replace(/[.,]$/, ''),
      next = (words[i + 1] ?? '').toLowerCase();
    if (['сегодня', 'завтра', 'послезавтра', 'today', 'tomorrow'].includes(lw)) r.date = lw;
    else if (Object.hasOwn(DAYS, lw)) r.date = DAYS[lw];
    else if ((lw === 'в' || lw === 'at') && /^(?:([01]?\d|2[0-3])([:.][0-5]\d)?|(0?[1-9]|1[0-2])(am|pm))$/.test(next)) continue;
    else if (/^(0?[1-9]|1[0-2])(am|pm)$/.test(lw)) {
      const h = (Number(lw.slice(0, -2)) % 12) + (lw.endsWith('pm') ? 12 : 0);
      r.time = String(h).padStart(2, '0') + ':00';
    } else if (/^([01]?\d|2[0-3])[:.][0-5]\d$/.test(lw)) r.time = lw.replace('.', ':').padStart(5, '0');
    else if (/^\d{1,2}$/.test(lw) && ['в', 'at'].includes(words[i - 1]?.toLowerCase()) && Number(lw) < 24) r.time = lw.padStart(2, '0') + ':00';
    else if (lw === 'in' && /^\d+$/.test(next) && /^days?$/.test((words[i + 2] ?? '').toLowerCase())) {
      r.date = `in ${next} d`;
      i += 2;
    } else if (lw === 'next' && next === 'week') {
      r.date = 'next week';
      i++;
    } else if (lw === 'через' && /^\d+$/.test(next) && /^д(н|ен|ня)/.test((words[i + 2] ?? '').toLowerCase())) {
      r.date = `через ${next} дн.`;
      i += 2;
    } else if (lw === 'через' && next === 'неделю') {
      r.date = 'через неделю';
      i++;
    } else if (/^#[\p{L}\d_-]+$/u.test(w)) r.tags.push(w);
    else if (/^p[0-3]$/i.test(lw)) r.pri = 'P' + lw[1];
    else r.title.push(w);
  }
  return { ...r, title: r.title.join(' ') };
}
const metaOf = (p: ReturnType<typeof parse>) => [p.date, p.time, ...p.tags, p.pri].filter(Boolean);

function renderChips() {
  const p = parse(input.value);
  const parts: [string, string][] = [];
  if (p.date) parts.push([T.chip.date, p.date]);
  if (p.time) parts.push([T.chip.time, p.time]);
  p.tags.forEach((t) => parts.push([T.chip.tag, t]));
  if (p.pri) parts.push([T.chip.pri, p.pri]);
  const before = chipsEl.children.length;
  chipsEl.innerHTML = parts.map(([k, v]) => `<span class="chip"><i>${k}</i>${esc(v)}</span>`).join('');
  if (!reduce && parts.length > before) gsap.from(chipsEl.lastElementChild, { y: 6, opacity: 0, duration: 0.4, ease: 'expo.out' });
}
function renderFacts() {
  const open = tasks.filter((t) => !t.done).length;
  factsEl.textContent = open ? `${open} ${plural(open, T.task)} · ${tasks.length - open} ${T.done}` : T.allDone;
}
function render() {
  listEl.innerHTML = tasks
    .map(
      (t, i) => `
    <li class="task${t.done ? ' done' : ''}${i === cursor ? ' cur' : ''}" data-i="${i}">
      <button class="tick" aria-label="${t.done ? T.tick[1] : T.tick[0]}: ${esc(t.title)}"></button>
      <span class="tt">${esc(t.title)}</span>
      <span class="tm">${t.meta.map((m) => `<span class="chip">${esc(m)}</span>`).join('')}</span>
    </li>`,
    )
    .join('');
  renderFacts();
  const allDone = tasks.length > 0 && tasks.every((t) => t.done);
  // Keep the finished rows accessible: each can be reopened directly.
  emptyEl.hidden = !allDone;
  undo.disabled = !historyStack.length;
}

const undo = $<HTMLButtonElement>('.demo-undo', demo);
const historyStack: Array<{ task: Task; added: boolean }> = [];
const focusRow = (i: number) => {
  cursor = Math.max(0, Math.min(i, tasks.length - 1));
  $<HTMLButtonElement>('.tick', listEl.children[cursor]).focus();
};
const toggle = (i: number) => {
  const task = tasks[i];
  historyStack.push({ task, added: false });
  task.done = !task.done;
  render();
  focusRow(i);
};
function revert() {
  const change = historyStack.pop();
  if (!change) return;
  const i = tasks.indexOf(change.task);
  if (change.added) {
    tasks.splice(i, 1);
    cursor = 0;
  } else change.task.done = !change.task.done;
  render();
  focusRow(i);
}
undo.addEventListener('click', revert);
$('.cap', demo).addEventListener('submit', (e) => {
  e.preventDefault();
  const p = parse(input.value);
  if (!p.title) {
    input.setCustomValidity(input.dataset.required!);
    input.reportValidity();
    return;
  }
  const task = { title: p.title, meta: metaOf(p), done: false };
  tasks.unshift(task);
  historyStack.push({ task, added: true });
  cursor = 0;
  input.value = '';
  renderChips();
  render();
  focusRow(0);
});
input.addEventListener('input', () => {
  input.setCustomValidity('');
  renderChips();
});
input.addEventListener('keydown', (e) => {
  if (!e.isComposing && (e.key === 'ArrowDown' || e.key === 'Escape')) {
    e.preventDefault();
    focusRow(cursor);
  }
});
listEl.addEventListener('focusin', (e) => {
  const li = (e.target as HTMLElement).closest<HTMLElement>('.task');
  if (!li) return;
  cursor = Number(li.dataset.i);
  $$('.task', listEl).forEach((item) => item.classList.toggle('cur', item === li));
});
listEl.addEventListener('click', (e) => {
  const li = (e.target as HTMLElement).closest<HTMLElement>('.task');
  if (!li) return;
  const i = Number(li.dataset.i);
  if ((e.target as HTMLElement).closest('.tick')) toggle(i);
  else focusRow(i);
});
let vim = false;
function setPreset(mode: string) {
  vim = mode === 'Vim';
  $$<HTMLSelectElement>('[data-preset]').forEach((select) => { select.value = mode; });
  $$('[data-caps]').forEach((caps) => { caps.hidden = caps.dataset.caps !== mode; });
  const hint = $('.demo-hint');
  hint.textContent = hint.dataset.hint!.replace('{move}', vim ? 'J K' : '↓ ↑').replace('{done}', vim ? 'D' : 'Ctrl+D');
}
$$<HTMLSelectElement>('[data-preset]').forEach((select) => select.addEventListener('change', () => setPreset(select.value)));
setPreset('Classic');

// This is a list preview. Leave text editing, browser shortcuts and the rest
// of the page alone until a task itself has keyboard focus.
listEl.addEventListener('keydown', (e) => {
  if (e.isComposing || e.altKey || e.shiftKey) return;
  const ctrl = e.ctrlKey || e.metaKey;
  if (ctrl && e.code === 'KeyZ') {
    e.preventDefault();
    if (!e.repeat) revert();
  } else if (e.code === 'KeyD' && ctrl === !vim) {
    e.preventDefault();
    if (!e.repeat) toggle(cursor);
  } else if (!ctrl && (e.key === 'ArrowDown' || (vim && e.code === 'KeyJ'))) {
    e.preventDefault();
    focusRow(cursor + 1);
  } else if (!ctrl && (e.key === 'ArrowUp' || (vim && e.code === 'KeyK'))) {
    e.preventDefault();
    focusRow(cursor - 1);
  } else if (!ctrl && e.key === 'Escape') {
    e.preventDefault();
    input.focus();
  }
});
render();

/* ---------- a day with Tabless ---------- */
const moments = $$('.moments li');
const dayImgs = $$('.day-right .screen');
const clock = $('.clock');
let dayIdx = 0;
const setMoment = (i: number) => {
  if (i === dayIdx) return;
  dayIdx = i;
  moments.forEach((m, j) => m.classList.toggle('on', j === i));
  dayImgs.forEach((m, j) => m.classList.toggle('on', j === i));
  const t = $('.t', moments[i]).textContent!;
  if (reduce) {
    clock.textContent = t;
    return;
  }
  gsap
    .timeline()
    .to(clock, { y: -12, opacity: 0, duration: 0.18, ease: 'power2.in' })
    .add(() => {
      clock.textContent = t;
    })
    .fromTo(clock, { y: 12 }, { y: 0, opacity: 1, duration: 0.5, ease: 'expo.out' });
};
gsap.matchMedia().add('(min-width: 901px) and (min-height: 740px) and (prefers-reduced-motion: no-preference)', () => {
  const trigger = ScrollTrigger.create({
    trigger: '.day-pin',
    start: 'top top',
    end: () => '+=' + innerHeight * moments.length * 0.7,
    pin: true,
    onUpdate: (s) => setMoment(Math.min(moments.length - 1, Math.floor(s.progress * moments.length))),
  });
  const reveal = (e: Event) => {
    const target = e.target as HTMLElement;
    const i = moments.findIndex((entry) => entry.contains(target));
    if (i < 0) return;
    e.preventDefault();
    scrollToEl(trigger.start + (trigger.end - trigger.start) * (i + 0.5) / moments.length);
  };
  document.addEventListener('site-reveal', reveal);
  return () => document.removeEventListener('site-reveal', reveal);
});

/* ---------- git: switch a branch, the matching card is marked ---------- */
// The scene plays once when it scrolls into view; the button plays it again from the start.
const gitStage = $('[data-git]');
const gitCmd = $('[data-git-cmd]', gitStage);
const gitMeta = $('[data-git-meta]', gitStage);
const gitMetaBefore = gitMeta.textContent ?? '';
const accept = $<HTMLButtonElement>('[data-git-accept]', gitStage);
const replay = $<HTMLButtonElement>('[data-git-run]');
accept.addEventListener('click', () => {
  gitMeta.textContent = gitMeta.dataset.after!;
  accept.hidden = true;
  replay.focus({ preventScroll: true });
});
let gitPlayed = false;
const resetGit = () => {
  gitCmd.textContent = '';
  $('[data-git-out]', gitStage).hidden = true;
  const head = $('[data-git-head]', gitStage);
  head.textContent = 'main';
  head.classList.remove('on');
  $$('[data-git-on]', gitStage).forEach((el) => (el.hidden = true));
  $$('[data-git-off]', gitStage).forEach((el) => (el.hidden = false));
  gitMeta.textContent = gitMetaBefore;
  $('[data-git-card]', gitStage).classList.remove('on');
  const caret = $('.term-caret', gitStage);
  if (caret) caret.hidden = false;
};
const runGit = () => {
  if (replay.disabled) return;
  if (gitPlayed) resetGit();
  replay.disabled = true;
  accept.hidden = true;
  gitPlayed = true;
  const text = gitCmd.dataset.text!;
  const finish = () => {
    gitCmd.textContent = text;
    $('[data-git-out]', gitStage).hidden = false;
    const head = $('[data-git-head]', gitStage);
    head.textContent = head.dataset.branch!;
    head.classList.add('on');
    $$('[data-git-on]', gitStage).forEach((el) => (el.hidden = false));
    $$('[data-git-off]', gitStage).forEach((el) => (el.hidden = true));
    accept.hidden = false;
    $('[data-git-card]', gitStage).classList.add('on');
    const caret = $('.term-caret', gitStage);
    if (caret) caret.hidden = true;
    replay.disabled = false;
  };
  if (reduce) return finish();
  let i = 0;
  const step = () => {
    gitCmd.textContent = text.slice(0, ++i);
    if (i < text.length) setTimeout(step, 28 + Math.random() * 40);
    else setTimeout(finish, 350);
  };
  step();
};
replay.addEventListener('click', runGit);
ScrollTrigger.create({ trigger: gitStage, start: 'top 70%', once: true, onEnter: () => setTimeout(() => gitPlayed || runGit(), 400) });

/* ---------- compare two themes on the same personal board ---------- */
const cmp = $('.compare');
const handle = $('.handle', cmp);
const themeFields = $$<HTMLSelectElement>('[data-theme-side]');
const boards = [$<HTMLImageElement>('.compare-top', cmp), $<HTMLImageElement>('.compare-right', cmp)];
const pos = { v: 50 };
const setPos = (v: number) => {
  pos.v = Math.max(0, Math.min(100, v));
  const pct = Math.round(pos.v);
  cmp.style.setProperty('--pos', pos.v + '%');
  handle.setAttribute('aria-valuenow', String(pct));
  const [a, b] = themeFields.map((el) => el.selectedOptions[0].text);
  handle.setAttribute('aria-valuetext', `${a} ${pct}%, ${b} ${100 - pct}%`);
};
const showThemes = () => {
  themeFields.forEach((field, i) => {
    const option = field.selectedOptions[0];
    const src = option.dataset.src!;
    if (boards[i].getAttribute('src') !== src) boards[i].src = src;
    boards[i].alt = (handle.dataset.alt ?? '') + option.text;
    field.dataset.previous = option.value;
  });
  setPos(pos.v);
};
themeFields.forEach((field, i) => {
  field.addEventListener('change', () => {
    const other = themeFields[1 - i];
    // Choosing the opposite theme swaps the two, keeping both choices available.
    if (field.value === other.value) other.value = field.dataset.previous!;
    if ((i === 0 && pos.v === 0) || (i === 1 && pos.v === 100)) pos.v = 50;
    showThemes();
  });
});
showThemes();
$('.theme-picks').hidden = false;
const changes = $<HTMLDetailsElement>('#changes');
changes.addEventListener('toggle', () => ScrollTrigger.refresh());
const showChanges = () => {
  if (location.hash !== '#changes') return;
  changes.open = true;
  changes.scrollIntoView({ block: 'start' });
};
window.addEventListener('hashchange', showChanges);
showChanges();
const xOf = (e: PointerEvent) => {
  const r = cmp.getBoundingClientRect();
  return ((e.clientX - r.left) / r.width) * 100;
};
let pointer: number | null = null;
cmp.addEventListener('pointerdown', (e) => {
  if (!e.isPrimary || e.button !== 0) return;
  pointer = e.pointerId;
  cmp.setPointerCapture(pointer);
  setPos(xOf(e));
});
cmp.addEventListener('pointermove', (e) => {
  if (pointer === e.pointerId) setPos(xOf(e));
});
cmp.addEventListener('lostpointercapture', () => { pointer = null; });
handle.addEventListener('keydown', (e) => {
  const step = e.shiftKey ? 10 : 2;
  const values: Record<string, number> = {
    ArrowLeft: pos.v - step, ArrowDown: pos.v - step,
    ArrowRight: pos.v + step, ArrowUp: pos.v + step, Home: 0, End: 100,
  };
  if (!Object.hasOwn(values, e.key)) return;
  e.preventDefault();
  setPos(values[e.key]);
});

/* ---------- dock: which section you are in, and the way out ---------- */
const sections = $$<HTMLElement>('main section[data-name]');
const dock = $('.dock');
const dockN = $('.dock-n', dock);
const dockName = $('.dock-name', dock);
let secIdx = 0;
const setSection = (i: number) => {
  if (i === secIdx) return;
  secIdx = i;
  const apply = () => {
    dockN.textContent = String(i + 1).padStart(2, '0');
    dockName.textContent = sections[i].dataset.name!;
  };
  if (reduce) return apply();
  gsap
    .timeline()
    .to([dockN, dockName], { y: -8, opacity: 0, duration: 0.15 })
    .add(apply)
    .fromTo([dockN, dockName], { y: 8 }, { y: 0, opacity: 1, duration: 0.4, ease: 'expo.out' });
};
sections.forEach((s, i) => {
  ScrollTrigger.create({ trigger: s, start: 'top 50%', end: 'bottom 50%', onToggle: (st) => st.isActive && setSection(i) });
});
$('.dock-where', dock).addEventListener('click', () => scrollToEl(sections[Math.min(sections.length - 1, secIdx + 1)]));
gsap.to('.dock-progress i', { scaleX: 1, ease: 'none', scrollTrigger: { start: 0, end: 'max', scrub: 0.3 } });
let pastHero = false,
  atEnd = false;
const syncDock = () => {
  dock.inert = !pastHero || atEnd;
  dock.classList.toggle('show', !dock.inert);
};
ScrollTrigger.create({ trigger: '.hero .cta', start: 'bottom top', end: 'max', onToggle: (s) => { pastHero = s.isActive; syncDock(); } });
ScrollTrigger.create({ trigger: '#get .cta', start: 'top bottom', end: 'max', onToggle: (s) => { atEnd = s.isActive; syncDock(); } });
