// The teaching board is part of the HTML. With no script it remains a readable example.
function initBoard(root: HTMLElement) {
  const copy = JSON.parse(root.dataset.state!) as {
    actions: string[]; stages: string[]; back: string;
    initial: string; done: string; ready: string; over: string;
  };
  const lanes = Array.from(root.querySelectorAll<HTMLElement>('[data-lane]'));
  const cards = Array.from(root.querySelectorAll<HTMLElement>('[data-card-id]'));
  const undo = root.querySelector<HTMLButtonElement>('[data-undo]')!;
  const reset = root.querySelector<HTMLButtonElement>('[data-reset]')!;
  const feedback = root.querySelector<HTMLElement>('.lab-feedback')!;
  const stage = (card: HTMLElement) => lanes.indexOf(card.parentElement!);
  const title = (card: HTMLElement) => card.querySelector('strong')!.textContent!;
  const action = (card: HTMLElement) => card.querySelector<HTMLButtonElement>('[data-advance]')!;
  const original = cards.map(stage);
  const history: number[][] = [];
  let dragging: HTMLElement | null = null;

  function render(state: number[], moved?: HTMLElement) {
    cards.forEach((card, i) => {
      const col = state[i];
      if (stage(card) !== col) lanes[col].appendChild(card);
      const next = action(card);
      next.textContent = copy.actions[col];
      next.setAttribute('aria-label', next.textContent + ' · ' + title(card));
      const back = card.querySelector<HTMLButtonElement>('[data-back]')!;
      back.hidden = col !== 1;
      back.setAttribute('aria-label', copy.back + ' · ' + title(card));
    });
    lanes.forEach((lane, i) => {
      lane.querySelector('[data-count]')!.textContent = String(state.filter(s => s === i).length);
    });
    const wip = state.filter(s => s === 1).length;
    root.classList.toggle('over', wip > 1);
    const message = wip > 1 ? copy.over : wip ? copy.initial : state.includes(0) ? copy.ready : copy.done;
    feedback.textContent = moved ? title(moved) + ' → ' + copy.stages[stage(moved)] + '. ' + message : message;
    undo.disabled = !history.length;
    reset.disabled = state.every((s, i) => s === original[i]);
  }

  function move(card: HTMLElement, target: number) {
    if (!lanes[target] || stage(card) === target) return;
    history.push(cards.map(stage));
    const state = cards.map(stage);
    state[cards.indexOf(card)] = target;
    render(state, card);
    focusCard(card);
  }

  function focusCard(card: HTMLElement) {
    action(card).focus({ preventScroll: true });
    const rect = card.getBoundingClientRect();
    if (rect.top < 70 || rect.bottom > innerHeight) card.scrollIntoView({ block: 'center' });
  }

  function restore() {
    const state = history.pop();
    if (!state) return;
    const card = cards.find((c, i) => stage(c) !== state[i]);
    const selected = cards.find(c => c.contains(document.activeElement));
    render(state, card);
    // Reparenting a focused card drops focus to the document. Keep repeated Ctrl+Z local.
    if (!root.contains(document.activeElement) && card) focusCard(selected ?? card);
  }
  undo.addEventListener('click', restore);
  reset.addEventListener('click', () => {
    history.push(cards.map(stage));
    render(original);
    undo.focus({ preventScroll: true });
  });
  root.addEventListener('keydown', (event) => {
    if (event.isComposing || event.altKey || event.shiftKey) return;
    if (event.ctrlKey || event.metaKey) {
      if (event.key.toLowerCase() === 'z' && history.length) {
        event.preventDefault();
        restore();
      }
      return;
    }
    const card = (event.target as Element).closest<HTMLElement>('[data-card-id]');
    if (!card || !['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
    event.preventDefault();
    move(card, stage(card) + (event.key === 'ArrowLeft' ? -1 : 1));
  });

  function clearDrag() {
    dragging = null;
    lanes.forEach(lane => lane.classList.remove('target'));
  }
  for (const card of cards) {
    action(card).addEventListener('click', () => move(card, stage(card) === 2 ? 1 : stage(card) + 1));
    card.querySelector('[data-back]')!.addEventListener('click', () => move(card, 0));
    card.draggable = true;
    card.addEventListener('dragstart', event => {
      if (!event.dataTransfer) return;
      dragging = card;
      event.dataTransfer.effectAllowed = 'move';
      event.dataTransfer.setData('text/plain', title(card));
    });
    card.addEventListener('dragend', clearDrag);
  }
  lanes.forEach((lane, col) => {
    lane.addEventListener('dragover', event => {
      if (!dragging) return;
      event.preventDefault();
      lanes.forEach(l => l.classList.toggle('target', l === lane && stage(dragging!) !== col));
    });
    lane.addEventListener('dragleave', event => {
      if (!(event.relatedTarget instanceof Node && lane.contains(event.relatedTarget))) lane.classList.remove('target');
    });
    lane.addEventListener('drop', event => {
      if (!dragging) return;
      event.preventDefault();
      move(dragging, col);
      clearDrag();
    });
  });
  render(original);
  root.querySelectorAll<HTMLElement>('[data-actions]').forEach(el => { el.hidden = false; });
}

document.querySelectorAll<HTMLElement>('[data-lab]').forEach(initBoard);
