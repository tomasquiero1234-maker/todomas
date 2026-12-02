// TODOmás · arranque, sesión, navegación y estado global
import { html, render, useState, useEffect, useMemo, useCallback, useRef } from './deps.js';
import { AppCtx } from './ctx.js';
import { getApi } from './api/index.js';
import { makeT, detectLang, saveLang } from './i18n.js';
import { cls, debounce, firstName } from './util.js';
import { VERSION } from './version.js';
import { Icon, Avatar, Empty } from './components/ui.js';
import { LoginScreen, NewPasswordScreen, Brand } from './components/login.js';
import { BoardPage } from './components/board.js';
import { QueuePage } from './components/queue.js';
import { TeamPage } from './components/team.js';
import { MetricsPage } from './components/metrics.js';
import { SettingsPage } from './components/settings.js';
import { AdminPage } from './components/admin.js';
import { Bell } from './components/notifications.js';
import { TaskModal, DoneDialog } from './components/task-modal.js';
import { NewTaskModal } from './components/new-task.js';

function parseHash() {
  const h = location.hash || '#/board';
  if (/access_token=|error_description=|type=recovery/.test(h)) return { path: '/board', params: {} };
  const [p, q] = h.slice(1).split('?');
  return { path: p && p.startsWith('/') ? p : '/board', params: Object.fromEntries(new URLSearchParams(q || '')) };
}

const errorTextFor = (t) => (e) => {
  const code = e?.code || e?.message || '';
  const key = `error.${code}`;
  const txt = t(key);
  if (txt !== key) return txt;
  return e?.message && !/^TODOMAS_/.test(e.message) && e.message.length < 160 ? e.message : t('error.generic');
};

// Archivos de la app: al actualizar se vuelven a bajar para no quedar con una versión vieja en caché
const APP_FILES = [
  'index.html', 'config.js', 'css/app.css', 'js/main.js', 'js/version.js', 'js/deps.js', 'js/ctx.js', 'js/i18n.js', 'js/util.js',
  'js/export.js', 'js/api/index.js', 'js/api/demo.js', 'js/api/supabase.js',
  ...['ui', 'board', 'queue', 'team', 'metrics', 'settings', 'admin', 'notifications', 'login', 'task-modal', 'new-task']
    .map((c) => `js/components/${c}.js`),
];

// Al reordenar, la fila queda al tiro en su nuevo lugar (sin esperar a que se recargue la cola)
function reorderQueues(queues, id, position) {
  const out = {};
  for (const [k, items] of Object.entries(queues || {})) {
    if (!items.some((i) => i.task_id === id && i.position != null)) { out[k] = items; continue; }
    const sorted = items.map((i) => (i.task_id === id ? { ...i, position } : i))
      .sort((a, b) => (b.status === 'doing') - (a.status === 'doing') || a.position - b.position
        || String(a.created_at).localeCompare(String(b.created_at)));
    out[k] = sorted.map((i, n) => ({ ...i, queue_pos: n + 1 }));
  }
  return out;
}

// ¿Esta pestaña corre una versión vieja? Pasa si se publicó una nueva con la pestaña abierta, o si
// el navegador armó la app con archivos guardados en caché (GitHub Pages los guarda 10 minutos).
// Se compara la versión del código cargado (js/version.js) con la publicada (version.txt, sin caché).
// Si no hay nada a medio hacer, se actualiza sola; si no, muestra la barra para actualizar.
const UPDATED_KEY = 'todomas-updated-to';
function useNewVersion(isBusy) {
  const [available, setAvailable] = useState(false);
  const busy = useRef(isBusy);
  busy.current = isBusy;
  useEffect(() => {
    const check = async () => {
      try {
        const r = await fetch(`version.txt?t=${Date.now()}`, { cache: 'no-store' });
        if (!r.ok) return;
        const v = (await r.text()).trim();
        if (!v || v === VERSION) return;
        let tried = null;
        try { tried = sessionStorage.getItem(UPDATED_KEY); } catch { /* */ }
        // una sola vez por versión (si el navegador insiste con lo viejo, queda la barra)
        if (tried !== v && !busy.current()) return updateNow(v);
        setAvailable(true);
      } catch { /* sin conexión: se revisa después */ }
    };
    check();
    const iv = setInterval(check, 120000);
    const onVis = () => document.visibilityState === 'visible' && check();
    document.addEventListener('visibilitychange', onVis);
    return () => { clearInterval(iv); document.removeEventListener('visibilitychange', onVis); };
  }, []);
  return available;
}

async function updateNow(v) {
  try { if (v) sessionStorage.setItem(UPDATED_KEY, v); } catch { /* */ }
  try { await Promise.all(APP_FILES.map((f) => fetch(f, { cache: 'reload' }))); } catch { /* recarga igual */ }
  location.reload();
}

function Splash() {
  return html`<div class="splash"><span class="brand-mark lg"></span></div>`;
}

function UserMenu({ me, t, api, navigate, setLang, lang }) {
  const [open, setOpen] = useState(false);
  const ref = useRef();
  useEffect(() => {
    if (!open) return undefined;
    const close = (e) => { if (!ref.current?.contains(e.target)) setOpen(false); };
    document.addEventListener('mousedown', close);
    return () => document.removeEventListener('mousedown', close);
  }, [open]);
  const go = (h) => { setOpen(false); navigate(h); };
  return html`<div class="user-menu" ref=${ref}>
    <button class="avatar-btn" onClick=${() => setOpen(!open)} aria-label=${t('nav.account')} aria-expanded=${open}>
      <${Avatar} person=${me} size=${32} />
    </button>
    ${open && html`<div class="dropdown menu">
      <div class="menu-who"><b>${me.full_name}</b><small>${me.email}</small></div>
      <button onClick=${() => go('#/settings')}><${Icon} name="settings" />${t('nav.settings')}</button>
      ${me.role === 'admin' && html`<button onClick=${() => go('#/admin')}><${Icon} name="userplus" />${t('nav.admin')}</button>`}
      <button onClick=${() => { setLang(lang === 'es' ? 'en' : 'es'); setOpen(false); }}><${Icon} name="globe" />${lang === 'es' ? 'English' : 'Español'}</button>
      <hr />
      <button onClick=${() => api.signOut()}><${Icon} name="logout" />${api.mode === 'demo' ? t('demo.switch') : t('nav.signOut')}</button>
    </div>`}
  </div>`;
}

function App({ api, lang, setLang }) {
  const [data, setData] = useState({ me: null, profiles: [], tasks: [], notifications: [], queues: {}, settings: { emails_enabled: true }, loaded: false, error: null });
  const [route, setRoute] = useState(parseHash);
  const [modal, setModal] = useState(null);
  const [toasts, setToasts] = useState([]);
  // no se actualiza sola si hay una ficha abierta, algo escrito a medias o una tarjeta en el aire
  const newVersion = useNewVersion(() => !!modal || !!document.querySelector('.card-chosen, .card-ghost')
    || ['INPUT', 'TEXTAREA', 'SELECT'].includes(document.activeElement?.tagName));
  const t = useMemo(() => makeT(lang), [lang]);
  const errorText = useMemo(() => errorTextFor(t), [t]);

  const reload = useCallback(async () => {
    let me = null;
    try {
      me = await api.getMe();
      if (!me || !me.active) {
        setData((d) => ({ ...d, me, loaded: true }));
        return null;
      }
      const [profiles, tasks, notifications, settings] = await Promise.all([api.listProfiles(), api.listTasks(), api.listNotifications(), api.getAppSettings()]);
      const receivers = profiles.filter((p) => p.active && p.accepts_requests);
      const qs = await Promise.all(receivers.map((r) => api.getQueue(r.id)));
      const next = { me, profiles, tasks, notifications, settings, queues: Object.fromEntries(receivers.map((r, i) => [r.id, qs[i]])), loaded: true, error: null };
      setData(next);
      return next;
    } catch (e) {
      console.error(e);
      // si alcanzamos a saber quién es, lo guardamos (así funciona, por ejemplo, el cambio de contraseña obligatorio)
      setData((d) => ({ ...d, me: me || d.me, loaded: true, error: e }));
      return null;
    }
  }, [api]);

  useEffect(() => { reload(); }, []);
  useEffect(() => { if (data.me?.lang && data.me.lang !== lang) setLang(data.me.lang); }, [data.me?.lang]);

  // tiempo real + refresco al volver a la pestaña + cada minuto
  useEffect(() => {
    const soon = debounce(reload, 350);
    const off = api.subscribe(soon);
    const onVis = () => document.visibilityState === 'visible' && reload();
    document.addEventListener('visibilitychange', onVis);
    const iv = setInterval(() => document.visibilityState === 'visible' && reload(), 60000);
    return () => { off?.(); document.removeEventListener('visibilitychange', onVis); clearInterval(iv); };
  }, []);

  useEffect(() => {
    const onHash = () => setRoute(parseHash());
    window.addEventListener('hashchange', onHash);
    return () => window.removeEventListener('hashchange', onHash);
  }, []);
  // ?task=ID en el link (por ejemplo desde un email) abre la ficha
  useEffect(() => {
    if (data.loaded && route.params.task) setModal({ type: 'task', id: route.params.task });
  }, [data.loaded, route.params.task]);

  const toast = useCallback((msg, kind = 'ok') => {
    const id = Math.random();
    setToasts((ts) => [...ts, { id, msg, kind }]);
    setTimeout(() => setToasts((ts) => ts.filter((x) => x.id !== id)), kind === 'error' ? 6000 : 3800);
  }, []);

  const closeModal = () => {
    setModal(null);
    if (route.params.task) history.replaceState(null, '', `#${route.path}`);
    if (route.params.task) setRoute({ ...route, params: { ...route.params, task: undefined } });
  };

  const moveTask = useCallback(async (id, patch) => {
    setData((d) => ({
      ...d,
      tasks: d.tasks.map((x) => (x.id === id ? { ...x, ...patch, ...(patch.status === 'done' ? { completed_at: new Date().toISOString() } : {}) } : x)),
      queues: 'position' in patch && !patch.status ? reorderQueues(d.queues, id, patch.position) : d.queues,
    }));
    try {
      await api.updateTask(id, patch);
    } catch (e) {
      toast(errorText(e), 'error');
    }
    reload();
  }, [api, errorText]);

  const unread = data.notifications.filter((n) => !n.read_at).length;
  useEffect(() => { document.title = unread ? `(${unread}) TODOmás` : 'TODOmás'; }, [unread]);

  if (!data.loaded) return html`<${Splash} />`;
  const { me } = data;
  if (!me && data.error) {
    return html`<div class="auth"><div class="auth-card">
      <${Brand} big />
      <${Empty} icon="alert" title=${t('error.load')} text=${errorText(data.error)} />
      <button class="btn primary block" onClick=${reload}>${t('retry')}</button>
      <button class="btn ghost block" onClick=${() => api.signOut()}>${t('nav.signOut')}</button>
    </div></div>`;
  }
  if (!me || !me.active) {
    return html`<div class="auth"><div class="auth-card">
      <${Brand} big />
      <${Empty} icon="lock" title=${!me ? t('auth.noProfile') : t('auth.inactive')} text=${!me ? t('auth.noProfileText') : t('auth.inactiveText')} />
      <button class="btn ghost block" onClick=${() => api.signOut()}>${t('nav.signOut')}</button>
    </div></div>`;
  }
  // Entró con una contraseña temporal que le dio el admin: tiene que elegir una nueva
  if (me.must_change_password) {
    return html`<${NewPasswordScreen} api=${api} t=${t} errorText=${errorText}
      title=${t('login.tempPwTitle')} text=${t('login.tempPwText')}
      onDone=${async () => { await api.updateProfile(me.id, { must_change_password: false }); await reload(); toast(t('settings.pwChanged')); }} />`;
  }

  const byId = Object.fromEntries(data.profiles.map((p) => [p.id, p]));
  const receivers = data.profiles.filter((p) => p.active && p.accepts_requests);
  const navigate = (h) => { location.hash = h; };
  const ctx = {
    api, t, lang, me, ...data, byId, receivers, route, reload, toast, errorText, navigate, moveTask,
    openTask: (id) => setModal({ type: 'task', id }),
    openNew: (preset) => setModal({ type: 'new', preset }),
    openDone: (id) => setModal({ type: 'done', id }),
  };

  const receiverName = receivers[0] ? firstName(receivers[0].full_name) : '';
  const nav = [
    { path: '/board', icon: 'board', label: t('nav.board') },
    receivers.length > 0 && { path: '/queue', icon: 'queue', label: me.accepts_requests ? t('nav.myQueue') : t('nav.queue', { name: receiverName }) },
    { path: '/team', icon: 'users', label: t('nav.team') },
    me.accepts_requests && { path: '/metrics', icon: 'chart', label: t('nav.metrics') },
  ].filter(Boolean);

  let page;
  switch (route.path) {
    case '/queue': page = html`<${QueuePage} />`; break;
    case '/team': page = html`<${TeamPage} />`; break;
    case '/metrics': page = me.accepts_requests ? html`<${MetricsPage} />` : html`<${BoardPage} />`; break;
    case '/settings': page = html`<${SettingsPage} />`; break;
    case '/admin': page = html`<${AdminPage} />`; break;
    default: page = html`<${BoardPage} />`;
  }
  const newLabel = me.accepts_requests || !receivers.length ? t('new.task') : t('new.request', { name: receiverName });

  return html`<${AppCtx.Provider} value=${ctx}>
    ${newVersion && html`<div class="update-bar" role="status">
      <span>${t('update.text')}</span>
      <button class="btn sm" onClick=${() => updateNow()}>${t('update.reload')}</button>
    </div>`}
    ${api.mode === 'demo' && html`<div class="demo-bar">
      <span><b>${t('demo.badge')}</b> ${t('demo.viewingAs', { name: me.full_name })}</span>
      <button class="link-btn" onClick=${() => api.signOut()}>${t('demo.switch')}</button>
      <button class="link-btn" onClick=${() => { if (confirm(t('demo.resetConfirm'))) { api.resetDemo(); reload(); } }}>${t('demo.reset')}</button>
    </div>`}
    <header class="topbar">
      <a class="brand-link" href="#/board" aria-label="TODOmás"><${Brand} /></a>
      <nav class="nav">
        ${nav.map((n) => html`<a key=${n.path} href=${`#${n.path}`} class=${cls('nav-link', route.path === n.path && 'on')}>
          <${Icon} name=${n.icon} size=${16} />${n.label}</a>`)}
      </nav>
      <div class="top-actions">
        <button class="btn primary new-btn" onClick=${() => ctx.openNew(me.accepts_requests ? 'mine' : 'request')} title=${newLabel}>
          <${Icon} name="plus" /><span class="new-label">${newLabel}</span></button>
        <${Bell} />
        <${UserMenu} me=${me} t=${t} api=${api} navigate=${navigate} setLang=${(l) => api.updateProfile(me.id, { lang: l }).then(reload)} lang=${lang} />
      </div>
    </header>
    <main>${data.error && html`<div class="page"><div class="callout error">${t('error.load')} <button class="link-btn" onClick=${reload}>${t('retry')}</button></div></div>`}${page}</main>
    <nav class="bottom-nav">
      ${nav.map((n) => html`<a key=${n.path} href=${`#${n.path}`} class=${cls(route.path === n.path && 'on')}>
        <${Icon} name=${n.icon} size=${20} /><span>${n.label}</span></a>`)}
    </nav>
    ${modal?.type === 'task' && html`<${TaskModal} key=${modal.id} id=${modal.id} onClose=${closeModal} />`}
    ${modal?.type === 'new' && html`<${NewTaskModal} preset=${modal.preset} onClose=${closeModal} />`}
    ${modal?.type === 'done' && html`<${DoneDialog} id=${modal.id} onClose=${closeModal} />`}
    <div class="toasts" role="status" aria-live="polite">
      ${toasts.map((x) => html`<div key=${x.id} class=${cls('toast', x.kind)}><${Icon} name=${x.kind === 'error' ? 'alert' : 'check'} size=${16} />${x.msg}</div>`)}
    </div>
  </${AppCtx.Provider}>`;
}

function Root({ api }) {
  const [lang, setLangState] = useState(detectLang);
  const setLang = (l) => { setLangState(l); saveLang(l); };
  const t = useMemo(() => makeT(lang), [lang]);
  const errorText = useMemo(() => errorTextFor(t), [t]);
  const [auth, setAuth] = useState({ loading: true, session: null, recovery: false });

  useEffect(() => {
    let alive = true;
    api.getSession().then((s) => alive && setAuth((a) => ({ ...a, loading: false, session: s })));
    const off = api.onAuth((event, session) => setAuth((a) => ({
      loading: false,
      session,
      recovery: event === 'PASSWORD_RECOVERY' ? true : event === 'SIGNED_OUT' ? false : a.recovery,
    })));
    return () => { alive = false; off?.(); };
  }, []);
  useEffect(() => { document.documentElement.lang = lang; }, [lang]);

  if (auth.loading) return html`<${Splash} />`;
  if (auth.recovery && auth.session) {
    return html`<${NewPasswordScreen} api=${api} t=${t} errorText=${errorText} onDone=${() => setAuth((a) => ({ ...a, recovery: false }))} />`;
  }
  if (!auth.session) return html`<${LoginScreen} api=${api} t=${t} lang=${lang} setLang=${setLang} errorText=${errorText} />`;
  return html`<${App} key=${auth.session.user.id} api=${api} lang=${lang} setLang=${setLang} />`;
}

getApi()
  .then((api) => render(html`<${Root} api=${api} />`, document.getElementById('app')))
  .catch((e) => {
    console.error(e);
    document.getElementById('app').innerHTML = '<div class="auth"><div class="auth-card"><b>TODOmás no pudo arrancar.</b><p>Revisa tu conexión y recarga la página.</p></div></div>';
  });
