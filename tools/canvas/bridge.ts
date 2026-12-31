// The comment bridge for static canvas exports shown in the Claude app.
// There is no Atelier daemon there, so what a button asks for (a Needs-you
// answer, an approval, "start a session", "tell a session") is sent to the
// session that keeps the board as a comment on this artifact ("Send to Claude"),
// which wakes that session. Lines from one gesture are batched into one comment.

type Message = { type: string; [key: string]: any };
type Receive = (message: Message) => void;

// Form drafts and sent answers are kept in this browser, so a reload or a new version of the page doesn't lose them.
const storeKey = (title: string) => `atelier:${title}`;
export function savedForms(title: string): Record<string, unknown> {
  try { return JSON.parse(localStorage.getItem(storeKey(title)) ?? '{}') ?? {}; } catch { return {}; }
}
function saveForm(title: string, key: string, value: unknown) {
  try { localStorage.setItem(storeKey(title), JSON.stringify({ ...savedForms(title), [key]: value })); } catch { /* kept on the page only */ }
}

export function makePost(title: string, repo: string, receive: Receive, getState: () => Record<string, unknown> = () => ({}), keepsTicks = false) {
  let thread: string | null = null;
  let queue: string[] = [];
  let sending: string[] = []; // forms in the queue, marked unsent again if the comment fails
  let timer: ReturnType<typeof setTimeout> | undefined;
  let lastEl: Element | null = null;
  let pendingAnchor: Promise<unknown> | null = null;
  const seen = new Set<string>();
  // Resolve the namespace early (allowed at load); verbs are only called from gestures.
  const commentsP: Promise<any> = Promise.resolve((window as any).claude?.use?.('comments')).catch(() => null);
  let comments: any = null;
  commentsP.then((c) => (comments = c));

  // Take the anchor at the gesture itself: the button may re-render away before the comment is sent.
  addEventListener('pointerdown', (e) => {
    const t = e.target as Element | null;
    lastEl = t?.closest?.('.at-ask, button, a') ?? t;
    if (comments && lastEl?.isConnected) pendingAnchor = comments.anchorFor(lastEl).catch(() => null);
  }, true);

  const anchorNow = async (c: any) => {
    const early = pendingAnchor ? await pendingAnchor : null;
    pendingAnchor = null;
    if (early) return early;
    const el = lastEl?.isConnected ? lastEl : document.querySelector('.at-ask') ?? document.getElementById('root') ?? document.body;
    return c.anchorFor(el);
  };

  const box = document.createElement('div');
  box.setAttribute('role', 'status');
  box.style.cssText = 'position:fixed;left:50%;bottom:16px;transform:translateX(-50%);max-width:min(92vw,560px);padding:10px 14px;border-radius:8px;background:var(--surface);color:var(--text);border:1px solid var(--border);font:13px/1.45 var(--font);z-index:9;display:none;box-shadow:0 6px 24px rgba(0,0,0,.35)';
  const attach = () => document.body && !box.isConnected && document.body.append(box);
  attach();
  addEventListener('DOMContentLoaded', attach);
  let hide: ReturnType<typeof setTimeout> | undefined;
  const toast = (msg: string) => {
    attach();
    box.textContent = msg;
    box.style.display = 'block';
    clearTimeout(hide);
    hide = setTimeout(() => (box.style.display = 'none'), 7000);
  };

  // A checklist's ticks live in the artifact's database (`checks/<item id>`), so they last and follow the viewer between devices.
  let ticks: any = null;
  let known: Record<string, boolean> = {};
  const ticksP: Promise<any> = keepsTicks ? Promise.resolve((window as any).claude?.use?.('db')).catch(() => null) : Promise.resolve(null);
  if (keepsTicks) ticksP.then((db) => {
    if (!db) return;
    ticks = db.collection('checks');
    const slow = setTimeout(() => toast('Your saved ticks are slow to arrive. They will appear by themselves.'), 10_000);
    ticks.onSnapshot((snap: any) => {
      if (!snap.metadata.fromCache) clearTimeout(slow);
      known = Object.fromEntries(snap.docs.map((d: any) => [d.id, d.data()?.done === true]));
      receive({ type: 'state', state: { ...getState(), checks: { ...known } } });
    }, () => { clearTimeout(slow); toast('Saved ticks are not available right now. Reload the page to try again.'); });
  });
  const saving = new Map<string, Promise<unknown>>();
  function saveTicks(now: Record<string, boolean | null>) {
    for (const id of new Set([...Object.keys(now), ...Object.keys(known)])) {
      const done = now[id] === true;
      if (done === (known[id] === true)) continue;
      known[id] = done;
      const write = (saving.get(id) ?? Promise.resolve()).then(async () => {
        if (!(await ticksP)) throw new Error('no store');
        await ticks.doc(id).set({ done, at: new Date().toISOString() });
      }).catch(() => toast('That tick was not saved. Check your connection, then tick it again.'));
      saving.set(id, write);
    }
  }

  async function flush() {
    const lines = queue;
    const forms = sending;
    queue = [];
    sending = [];
    if (!lines.length) return;
    const unsent = () => {
      if (!forms.length) return;
      for (const key of forms) saveForm(title, key, null);
      receive({ type: 'state', state: { ...getState(), ...Object.fromEntries(forms.map((key) => [key, null])) } });
    };
    const text = [`[board] ${title}`, ...lines].join('\n');
    const c: any = await commentsP;
    if (!c) { unsent(); return toast('Comments are not available in this view, so nothing was sent.'); }
    try {
      const can = await c.canSendToClaude();
      if (can === 'available') {
        if (thread) await c.sendToClaude({ threadId: thread, text });
        else thread = (await c.sendToClaude({ anchor: await anchorNow(c), text })).threadId;
        toast('Sent. The board will be updated.');
      } else {
        if (thread) await c.reply(thread, text);
        else thread = (await c.create({ anchor: await anchorNow(c), text })).threadId;
        toast(`Saved as a comment; Claude could not be reached right now (${can}). It will be picked up when the comments are next read.`);
      }
    } catch (e: any) {
      unsent();
      const code = e?.code ?? 'error';
      if (code === 'reply_limit') thread = null;
      toast(code === 'consent_required' ? 'Not sent: allow this page to comment as you, then press the button again.'
        : code === 'reply_limit' ? 'That thread is full: press the button again to start a new one.'
        : `Not sent (${code}). ${e?.message ?? ''}`);
    }
  }
  const enqueue = (line: string) => { queue.push(line); clearTimeout(timer); timer = setTimeout(flush, 250); };
  const open = (url: string) => { const a = document.createElement('a'); a.href = url; a.target = '_blank'; a.rel = 'noopener'; a.click(); };
  const reply = (id: string, ok: boolean, message: string) => queueMicrotask(() => receive({ type: 'reply', id, ok, message }));

  return function post(m: Message) {
    switch (m.type) {
      case 'set-state': {
        if (keepsTicks && m.key === 'checks') return saveTicks((m.value ?? {}) as Record<string, boolean | null>);
        if (m.key === 'needsYou' && m.value && typeof m.value === 'object') {
          for (const [id, mark] of Object.entries(m.value as Record<string, any>)) {
            const key = `${id}|${mark?.state}|${mark?.at}`;
            if (mark && mark.state !== 'asked' && !seen.has(key)) { seen.add(key); enqueue(`needs-you ${id} -> ${mark.state}`); }
          }
        } else if (/^(draft|form):/.test(m.key)) {
          saveForm(title, m.key, m.value);
          if (m.key.startsWith('form:') && m.value) { sending.push(m.key); enqueue(`${m.key} -> ${JSON.stringify(m.value.values)}`); }
        } else if (String(m.key).startsWith('approval:') && m.value) {
          enqueue(`${m.key} -> ${m.value.state}${m.value.note ? `: ${m.value.note}` : ''}`);
        }
        return; // other keys (tabs, folded sections) stay in this page only
      }
      case 'action': {
        const a = m.action ?? {};
        if (a.type === 'startSession') { enqueue(`start ${a.mode ?? 'background'}: ${a.prompt}`); return reply(m.id, true, 'Sent as a comment.'); }
        if (a.type === 'tell') { enqueue(`tell ${a.session}: ${a.text}`); return reply(m.id, true, 'Sent as a comment.'); }
        if (a.type === 'openSession') { enqueue(`open-session ${a.id}`); return reply(m.id, true, 'Sent as a comment.'); }
        if (a.type === 'openUrl' && /^https:\/\//.test(a.url)) { open(a.url); return reply(m.id, true, 'Opened.'); }
        if (a.type === 'openFile' && repo) {
          open(`${repo}/blob/main/${String(a.path).replace(/^\.\//, '')}${a.line ? `#L${a.line}` : ''}`);
          return reply(m.id, true, 'Opened on GitHub.');
        }
        return reply(m.id, false, 'Not available in this copy.');
      }
      case 'file':
        return reply(m.id, false, 'Files are not available in this copy.');
      case 'error':
        console.error(m.message);
    }
  };
}
