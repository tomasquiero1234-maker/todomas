// Equipo: lo que haces con cada persona (en conjunto) y su tablero (solo lo que te compartió)
import { html, useMemo } from '../deps.js';
import { useApp } from '../ctx.js';
import { cls, firstName, onBoard } from '../util.js';
import { Avatar, Empty, Icon } from './ui.js';
import { Kanban, Card, useMove, useQueueNums } from './board.js';

export function TeamPage() {
  const { t, me, profiles, tasks, route, navigate, openNew } = useApp();
  const others = profiles.filter((p) => p.active && p.id !== me.id);
  const handleMove = useMove();
  const mine = useMemo(() => tasks.filter((x) => onBoard(x, me.id)), [tasks, me.id]);
  const nums = useQueueNums(mine);

  // por persona: abiertos en conjunto conmigo + abiertos de su tablero que me compartió
  const counts = useMemo(() => {
    const c = {};
    const add = (id) => { c[id] = (c[id] || 0) + 1; };
    for (const x of tasks) {
      if (x.status === 'done') continue;
      if (onBoard(x, me.id)) {
        for (const p of others) if (onBoard(x, p.id)) add(p.id);
      } else if (x.created_by === x.assignee_id) add(x.assignee_id);
    }
    return c;
  }, [tasks, me.id, others.length]);

  const sel = route.params.u && others.some((p) => p.id === route.params.u)
    ? route.params.u
    : (others.find((p) => counts[p.id]) || others[0])?.id;
  const person = others.find((p) => p.id === sel);
  // lo que hacemos juntos va arriba; su tablero muestra el resto (lo que me compartió)
  const together = mine.filter((x) => onBoard(x, sel));
  const theirs = tasks.filter((x) => x.assignee_id === sel && x.created_by === sel && !onBoard(x, me.id));
  const asked = me.accepts_requests ? tasks.filter((x) => x.created_by === sel && x.assignee_id === me.id && x.status !== 'done') : [];

  if (!others.length) {
    return html`<div class="page"><${Empty} icon="users" title=${t('team.alone')} text=${t('team.aloneText')} /></div>`;
  }

  return html`<div class="page">
    <div class="page-head">
      <div>
        <h1>${t('team.title')}</h1>
        <p class="sub">${t('team.sub')}</p>
      </div>
    </div>
    <div class="person-tabs" role="tablist">
      ${others.map((p) => html`<button key=${p.id} role="tab" aria-selected=${p.id === sel}
        class=${cls('person-tab', p.id === sel && 'on')} onClick=${() => navigate(`#/team?u=${p.id}`)}>
        <${Avatar} person=${p} size=${26} /><span>${p.full_name}</span>
        ${counts[p.id] > 0 && html`<span class="count-badge">${counts[p.id]}</span>`}
      </button>`)}
    </div>

    ${person && html`<div>
      <div class="section-row">
        <h2 class="section-title"><${Icon} name="users" size=${16} />${t('team.together', { name: firstName(person.full_name) })}
          ${together.length > 0 && html`<span class="count-badge">${together.filter((x) => x.status !== 'done').length}</span>`}</h2>
        <button class="btn ghost sm" onClick=${() => openNew({ kind: 'mine', members: [person.id] })}>
          <${Icon} name="plus" size=${14} />${t('team.newTogether', { name: firstName(person.full_name) })}</button>
      </div>
      ${together.length
        ? html`<${Kanban} tasks=${together} nums=${nums} draggable onMove=${handleMove} />`
        : html`<p class="hint together-empty">${t('team.togetherEmpty', { name: firstName(person.full_name) })}</p>`}

      ${asked.length > 0 && html`<section class="strip compact">
        <div class="strip-head"><h2>${t('team.askedYou', { name: firstName(person.full_name), n: asked.length })}</h2></div>
        <div class="mini-cards">${asked.map((x) => html`<${Card} key=${x.id} task=${x} />`)}</div>
      </section>`}
      <h2 class="section-title">${t('team.boardOf', { name: firstName(person.full_name) })}
        <span class="muted small"><${Icon} name="lock" size=${12} /> ${t('team.onlyShared')}</span></h2>
      ${theirs.length
        ? html`<${Kanban} tasks=${theirs} />`
        : html`<${Empty} icon="eyeoff" title=${t('team.nothingShared', { name: firstName(person.full_name) })} text=${t('team.nothingSharedText')} />`}
    </div>`}
  </div>`;
}

