  // Homepage extension. The V3 dock, material and animation loop stay upstream.
  const byId = (id) => document.getElementById(id);
  const views = LAYOUTS.map(l => byId(l.viewEl));
  const layoutMenu = byId('layout-menu');
  const chooser = byId('layout-choices');
  const number = n => String(n).padStart(2, '0');
  const labels = ['在读', '追更', '新更', '已看完'];
  SOURCE_OPTIONS.unshift({id:'all', icon:'all', label:'全部来源'}, ...Object.entries(PROVIDERS).map(([id,p])=>({id:`provider:${id}`,icon:p.icon,label:p.name})));

  const memory = new Map(); // keyed by layout × independent filter combination
  const viewKey = () => [state.layoutIdx, state.typeFilter, state.sourceFilter].join(':');
  let local = {}, renderedKey = '', readerWork = null, readerOpener = null, pickerOpener = null;
  let suppressClick = false;
  let searchWindow = {key:'', limit:6};
  let paintedView = null, ringMotion = 0, ringVisual = null;
  const activeView = () => views[state.layoutIdx];
  const isExtraLayout = () => activeView().classList.contains('extra-view');
  const stripsIn = (view) => [...view.querySelectorAll('[data-scroll], .wf-scroll, .spines-scroll')];
  function captureScroll(view = activeView()) {
    return Object.fromEntries(stripsIn(view).map((el, i) => [el.dataset.scroll ?? i, [el.scrollLeft, el.scrollTop]]));
  }
  function placeScroll(view, saved) {
    stripsIn(view).forEach((el, i) => {
      const pos = saved?.[el.dataset.scroll ?? i];
      if (pos) el.scrollTo({left:pos[0], top:pos[1], behavior:'instant'});
    });
  }
  function rememberHome() {
    if (!paintedView) return;
    stopRing();
    local.scroll = captureScroll(paintedView);
    local.id = state.currentWorkId;
    memory.set(viewKey(), local);
  }
  function restoreHome() {
    local = memory.get(viewKey()) || {};
    state.currentWorkId = local.id ?? '';
  }
  const browseNames = LAYOUTS.map((layout, i) => `${number(i + 1)} ${layout.label}`);
  chooser.innerHTML = LAYOUTS.map((layout, i) => `<button type="button" data-layout="${i}" aria-current="false"><span>${number(i+1)}</span>${layout.label}</button>`).join('');
  function showLayouts(opener) {
    pickerOpener = opener;
    layoutMenu.showModal();
    layoutPicker.setAttribute('aria-expanded', 'true');
    chooser.children[state.layoutIdx].focus();
  }
  byId('layout-close').addEventListener('click', () => layoutMenu.close());
  layoutMenu.addEventListener('click', e => { if (e.target === layoutMenu) layoutMenu.close(); });
  layoutMenu.addEventListener('close', () => {
    layoutPicker.setAttribute('aria-expanded', 'false');
    (pickerOpener?.inert ? layoutPicker : pickerOpener)?.focus({preventScroll:true});
  });
  chooser.addEventListener('click', e => {
    const button = e.target.closest('[data-layout]');
    if (!button) return;
    setLayout(+button.dataset.layout);
    layoutMenu.close();
  });
  chooser.addEventListener('keydown', e => {
    const i = +e.target.dataset.layout;
    const d = {ArrowLeft:-1, ArrowRight:1, ArrowUp:-2, ArrowDown:2}[e.key];
    if (!Number.isFinite(i) || !d) return;
    e.preventDefault(); chooser.children[clamp(i+d, 0, 13)].focus();
  });

  const html = escapeHtml;
  const title = w => html(w.title);
  const meta = w => html(w.meta);
  const photo = (w, cls = '') => w.cover ? `<img class="${cls}" src="${w.cover}" alt="" draggable="false">` : `<span class="photo-empty ${cls}" aria-hidden="true">汐</span>`;
  const coords = w => `data-work="${w.id}"`;
  const arrow = (move, d, noun, disabled = false) => `<button class="view-arrow" type="button" data-move="${move}" data-dir="${d}" aria-label="${d < 0 ? '上一' : '下一'}${noun}" ${disabled ? 'disabled' : ''}><span aria-hidden="true">${d < 0 ? '‹' : '›'}</span></button>`;
  const counter = (i, n) => `<span class="view-count">${number(i+1)} / ${number(n)}</span>`;
  const clock = w => `<time datetime="${w.updatedAt}">${w.time}</time>`;
  const meter = w => `<span class="tiny-progress" role="progressbar" aria-label="${title(w)}进度" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${w.progress}"><i style="width:${w.progress}%"></i></span>`;
  const openButton = w => `<button type="button" class="continue-work" data-open="${w.id}" aria-label="继续：${title(w)}">${ICONS.play}继续</button>`;
  const caption = w => `<span class="tile-caption"><strong>${title(w)}</strong><small>${meta(w)}</small></span>`;
  const spot = (w, controls = '', showOpen = false) => `<div class="layout-focus" data-current="${w.id}"><h2>${title(w)}</h2><p>${meta(w)}</p>${meter(w)}${controls || showOpen ? `<div class="layout-controls">${controls}${showOpen ? openButton(w) : ''}</div>` : ''}</div>`;
  const currentOf = (list) => list.find(w => w.id === state.currentWorkId) ?? list[0];
  const feed = (body) => `<div class="extra-feed" data-scroll="feed" tabindex="0" aria-label="${LAYOUTS[state.layoutIdx].label}作品">${body}</div>`;
  const byRecent = compareDate;
  const dateGroups = (list) => [...new Set(list.map(w => w.day))].sort((a,b)=>b-a).map(day => [day, list.filter(w=>w.day===day).sort(byRecent)]);
  function boardLanes(w) {
    const lanes = [];
    if (w.boardState==='finished') lanes.push(3);
    else if (w.boardState==='reading') lanes.push(0);
    else if (w.follow) lanes.push(1);
    if (w.favorite && w.arrival===true) lanes.push(2);
    return lanes;
  }

  const templates = {
    comic(list, w) {
      return feed(`<div class="panels">${list.map((p, i) => `<button class="panel panel-${i%6}" ${coords(p)}><span class="panel-art">${photo(p)}</span><i aria-hidden="true">${number(i+1)}</i>${caption(p)}</button>`).join('')}</div>`) + spot(w);
    },
    timeline(list, w) {
      return feed(`<div class="time-axis">${[...list].sort(byRecent).map((p, i, ordered) => `<button class="time-entry" ${coords(p)}><span class="time-stamp"><span>${i===0 || p.day!==ordered[i-1].day ? `12 月 ${p.day} 日` : ''}</span>${clock(p)}</span>${photo(p)}${caption(p)}</button>`).join('')}</div>`) + spot(w);
    },
    magazine(list, w) {
      const article = (p, i) => `<button class="feature feature-${i}" ${coords(p)}>${photo(p)}<span class="feature-copy"><i aria-hidden="true">${number(i+1)}</i>${caption(p)}</span></button>`;
      return feed(`<div class="mag-cover">${article(list[0],0)}${list[1] ? article(list[1],1) : ''}<div class="mag-briefs">${list.slice(2,5).map((p,i)=>article(p,i+2)).join('')}</div><div class="mag-more">${list.slice(5).map((p,i)=>article(p,i+5)).join('')}</div></div>`) + spot(w);
    },
    film(list, w) {
      const reels = Array.from({length:Math.ceil(list.length/4)}, (_, i) => {
        const cards = list.slice(i*4,i*4+4).map(p=>`<button class="film-cell" ${coords(p)}>${photo(p)}${caption(p)}</button>`).join('');
        return `<section class="reel"><div class="reel-head"><h2>卷 ${number(i+1)}</h2><div>${arrow('reel',-1,'格')}${arrow('reel',1,'格')}</div></div><div class="reel-cells" tabindex="0" aria-label="卷 ${i+1}，横向浏览" data-scroll="reel${i}" data-drag="reel">${cards}</div></section>`;
      });
      return feed(reels.join('')) + spot(w);
    },
    calendar(list, w) {
      return feed(`<div class="date-calendar">${dateGroups(list).map(([day, items])=>`<section class="date-row"><h2><time datetime="2026-12-${day}"><b>${day}</b><span>12 月</span></time></h2><div class="date-cards">${items.map(p=>`<button ${coords(p)}>${clock(p)}${photo(p)}${caption(p)}</button>`).join('')}</div></section>`).join('')}</div>`) + spot(w);
    },
    ring(list, w) {
      const i = list.indexOf(w);
      return `<div class="orbit-stage" data-drag="ring" aria-label="环形封面，可横拖"><div class="orbit-rail" aria-hidden="true"></div>${list.map((p, j) => `<button class="orbit-card" data-ring="${j}" ${coords(p)} aria-label="${j===i?'打开':'选中'}${title(p)}" ${j===i?'aria-current="true"':''}>${photo(p)}</button>`).join('')}</div>` + spot(w, `${arrow('ring',-1,'部')}${counter(i,list.length)}${arrow('ring',1,'部')}`,true);
    },
    album(list, w) {
      const i = list.indexOf(w);
      return `<div class="album-space"><div class="album-book" data-current="${w.id}"><div class="album-plate">${photo(w)}<span aria-hidden="true">PLATE ${number(i+1)}</span></div><div class="album-page"><h2>${title(w)}</h2><p>${meta(w)}</p>${meter(w)}${openButton(w)}<button type="button" class="album-corner" data-drag="album" data-move="album" data-dir="1" aria-label="翻页，横拖页角或按下到下一册"><span aria-hidden="true">⌑</span></button><div class="album-leaf" aria-hidden="true"></div></div></div><div class="layout-controls">${arrow('album',-1,'册')}${counter(i,list.length)}${arrow('album',1,'册')}</div></div>`;
    },
    wall(list, w) {
      const count = Math.ceil(list.length/4);
      const g = clamp(local.group ?? Math.floor(list.indexOf(w)/4),0,count-1);
      local.group = g;
      const shown = list.slice(g*4,g*4+4);
      if (!shown.includes(w)) { w=shown[0]; state.currentWorkId=w.id; }
      const pages = Array.from({length:count}, (_, j) => `<div class="wall-group" ${j===g?'':'inert'}>${list.slice(j*4,j*4+4).map((p,i)=>`<button class="wall-shot shot-${i}" ${coords(p)} aria-pressed="${p===w}" aria-label="${p===w?'打开':'选中'}${title(p)}">${photo(p)}${caption(p)}</button>`).join('')}</div>`);
      return `<div class="wall-stage" data-drag="wall" aria-label="留影分组，可横拖"><div class="wall-track" style="--slide:${-g*100}%">${pages.join('')}</div></div>` + spot(w, `<div class="wall-pages" aria-label="留影分组">${Array.from({length:count},(_,j)=>`<button type="button" data-group="${j}" aria-label="第 ${j+1} 组" aria-current="${j===g}">${number(j+1)}</button>`).join('')}</div>`,true);
    },
    index(list, w) {
      const sorting = local.sort ?? 'recent';
      const ordered = [...list].sort(sorting === 'progress' ? (a,b)=>b.progress-a.progress || byRecent(a,b) : byRecent);
      const groups = [...new Set(ordered.map(p=>p.initial))];
      const toolbar = `<div class="index-toolbar"><div class="index-sort" aria-label="索引排序"><button data-sort="recent" aria-pressed="${sorting==='recent'}">按更新</button><button data-sort="progress" aria-pressed="${sorting==='progress'}">按进度</button></div><div class="index-rail" aria-label="字母快跳">${[...groups].sort().map(l=>`<button data-jump="${l}" aria-label="跳至 ${l}">${l}</button>`).join('')}</div></div>`;
      return toolbar + feed(groups.map(l=>`<section class="index-group" data-letter="${l}"><h2 tabindex="-1">${l}</h2>${ordered.filter(p=>p.initial===l).map(p=>`<button class="index-row" ${coords(p)}>${photo(p)}${caption(p)}<span class="index-values"><b>${p.progress}%</b>${clock(p)}</span></button>`).join('')}</section>`).join('')) + spot(w);
    },
    board(list, w) {
      const at = clamp(local.column ?? 0,0,3);
      const lanes=labels.map((_,i)=>list.filter(p=>boardLanes(p).includes(i)));
      const unknown=list.some(p=>p.favorite && p.arrival==null);
      const rows=lanes[at];
      local.boardPicks ??= {};
      w=rows.find(p=>p.id===local.boardPicks[at]) ?? (rows.includes(w) ? w : rows[0]);
      if(w) { local.boardPicks[at]=w.id; state.currentWorkId=w.id; }
      const header = `<div class="board-toolbar"><span>${labels[at]} <small>${at+1} / ${labels.length}</small></span><div>${arrow('board',-1,'栏',at===0)}${arrow('board',1,'栏',at===labels.length-1)}</div></div>`;
      const nextLabel=p=>p.nextUpdateAt ? `<time datetime="${p.nextUpdateAt}">下次更新 · 12 月 ${+p.nextUpdateAt.slice(8,10)} 日 ${p.nextUpdateAt.slice(11,16)}</time>` : '排期未知';
      const cards = (p, selected) => `<article class="board-card" ${selected?'data-open-card':''}><button ${coords(p)} aria-expanded="${selected}">${photo(p)}${caption(p)}<b>${p.progress}%</b></button>${meter(p)}${selected?`<div class="board-detail"><small>${nextLabel(p)}</small>${openButton(p)}</div>`:''}</article>`;
      const columns = labels.map((label,i)=>{
        const partial=i===2 && unknown;
        const total=lanes[i].length;
        const count=partial ? (total ? `已确认 ${total} · 部分未知` : '未知') : total;
        const empty=partial ? '新更状态暂不可用' : '暂无作品';
        return `<section class="board-column" data-scroll="col${i}" tabindex="0" aria-label="${label}，${count}" ${i===at?'':'inert'}><h2>${label} <small>${count}</small></h2>${lanes[i].map(p=>cards(p,i===at && w===p)).join('') || `<p class="board-empty">${empty}</p>`}</section>`;
      });
      return header + `<div class="board-stage" data-drag="board"><div class="board-track" style="--slide:calc(${at} * -1 * var(--column-step))">${columns.join('')}</div></div>` + (w ? spot(w) : '');
    },
  };

  function paintOrbit(view, pos) {
    ringVisual=pos;
    const cards = [...view.querySelectorAll('.orbit-card')];
    const n = cards.length;
    if (!n) return;
    for (const [i, card] of cards.entries()) {
      const d = ((i-pos+n*2+n/2)%n)-n/2;
      const a = d * .84;
      const depth = Math.abs(d);
      card.style.setProperty('--orbit-x', `${Math.sin(a)*96}%`);
      card.style.setProperty('--orbit-y', `${(1-Math.cos(a))*16}px`);
      card.style.setProperty('--orbit-angle', `${-Math.sin(a)*38}deg`);
      card.style.setProperty('--orbit-scale', `${1 - Math.min(depth,2.6)*.175}`);
      card.style.zIndex = String(12-Math.round(depth*3));
      card.style.opacity = String(depth >= 2.5 ? 0 : 1 - depth*.14);
      card.style.visibility = depth >= 2.5 ? 'hidden' : 'visible';
      card.tabIndex = depth >= 2.5 ? -1 : 0;
    }
  }

  function stopRing() {
    cancelAnimationFrame(ringMotion);
    ringMotion=0;
  }
  function moveRing(target, origin) {
    const view=activeView(), list=getFilteredWorks(), n=list.length;
    if (!n) return;
    const from=ringVisual ?? list.indexOf(currentOf(list));
    const distance=((target-from+n*3+n/2)%n)-n/2;
    stopRing();
    const finish=()=>{
      state.currentWorkId=list[((target%n)+n)%n].id;
      paintHome();
      if (origin?.matches('[data-ring]')) restoreControl(view,'.orbit-card[aria-current=true]');
      else if (origin?.matches('button')) restoreControl(view,`[data-move="ring"][data-dir="${origin.dataset.dir}"]`);
    };
    if (isReducedMotion || Math.abs(distance)<.02) { finish(); return; }
    const start=performance.now(), duration=Math.min(290,155+Math.abs(distance)*45);
    function frame(now) {
      const t=clamp((now-start)/duration,0,1);
      if (t===1) { ringMotion=0; finish(); return; }
      paintOrbit(view,from+distance*(1-(1-t)**3));
      ringMotion=requestAnimationFrame(frame);
    }
    ringMotion=requestAnimationFrame(frame);
  }

  function paintHome({resetScroll = false} = {}) {
    const spec = LAYOUTS[state.layoutIdx], view = activeView(), key = viewKey();
    const same = renderedKey === key;
    const saved = resetScroll ? null : same ? captureScroll(view) : local.scroll;
    renderedKey = key;
    paintedView = view;
    appEl.dataset.theme = spec.theme;
    appEl.dataset.layout = spec.id;
    views.forEach(el => { el.inert = el !== view; el.classList.toggle('active', el === view); });
    byId('layout-no').textContent = number(state.layoutIdx+1);
    [...chooser.children].forEach((button,i)=>button.setAttribute('aria-current', String(i===state.layoutIdx)));
    const list = getFilteredWorks();
    layoutPicker.setAttribute('aria-label', `首页版式：${browseNames[state.layoutIdx]}，${list.length} 部样例作品，切换版式`);
    byId('catalog-count').textContent=`离线样例 · ${list.length} 部`;
    view.classList.toggle('is-empty', !list.length);
    byId('layout-empty').hidden = !!list.length;
    if (!list.length) return;
    const w = currentOf(list);
    state.currentWorkId = w.id;
    if (templates[spec.id]) {
      view.innerHTML = templates[spec.id](list,w);
      if (spec.id==='ring') paintOrbit(view,list.indexOf(w));
    } else if (spec.id==='poster') renderPoster(false);
    else if (spec.id==='deck') renderDeck();
    else if (spec.id==='waterfall') renderWaterfall();
    else renderSpine(false);
    placeScroll(view,saved);
  }

  function restoreControl(view, selector) {
    const target = view.querySelector(selector);
    (target && !target.disabled ? target : layoutPicker).focus({preventScroll:true});
  }
  function stepLayout(mode,d,origin,dragOffset=0) {
    const list = getFilteredWorks(), view = activeView();
    if (!list.length) return;
    const i = list.indexOf(currentOf(list));
    if (mode==='reel') {
      const strip=origin.closest('.reel').querySelector('.reel-cells');
      strip.scrollBy({left:d*(strip.firstElementChild.offsetWidth+8), behavior:isReducedMotion?'instant':'smooth'});
      return;
    }
    if (mode==='ring') return moveRing(i+d,origin);
    const oldGroup=mode==='wall'?local.group:local.column??0;
    const stage=view.querySelector(`[data-drag="${mode}"]`);
    const stepSize=mode==='wall' ? stage?.clientWidth : mode==='board' ? (stage?.querySelector('.board-column').getBoundingClientRect().width || 0)+9 : 0;
    if (mode==='wall') {
      const g=clamp(local.group+d,0,Math.ceil(list.length/4)-1);
      if (g===local.group) return;
      local.group=g; state.currentWorkId=list[g*4].id;
    } else if (mode==='board') {
      local.column=clamp((local.column??0)+d,0,3);
    } else {
      state.currentWorkId=list[(i+d+list.length)%list.length].id;
    }
    paintHome();
    if (!isReducedMotion && (mode==='wall' || mode==='board')) {
      const distance=((mode==='wall'?local.group:local.column)-oldGroup)*stepSize + dragOffset;
      const track=view.querySelector(mode==='wall'?'.wall-track':'.board-track');
      if (Math.abs(distance)>1) track.animate([{translate:`${distance}px 0`},{translate:'0 0'}],{duration:180,easing:'cubic-bezier(.22,.75,.3,1)'});
    } else if (!isReducedMotion && mode==='album') {
      view.querySelector('.album-page').animate([{opacity:.55,transform:`rotateY(${d*-9}deg)`},{opacity:1,transform:'rotateY(0deg)'}],{duration:170,easing:'ease-out'});
    }
    if (origin?.matches('button')) {
      const selector = origin.classList.contains('album-corner') ? '.album-corner' : `[data-move="${mode}"][data-dir="${d}"]`;
      restoreControl(view,selector);
    }
  }
  function handleLayoutArrows(e) {
    const mode = LAYOUTS[state.layoutIdx].id;
    const d = e.key === 'ArrowLeft' ? -1 : e.key==='ArrowRight' ? 1 : 0;
    if (!d || !['ring','album','wall','board'].includes(mode)) return;
    e.preventDefault(); stepLayout(mode,d);
    activeView().querySelector('button:not([inert] button):not(:disabled)')?.focus({preventScroll:true});
  }
  stageEl.addEventListener('keydown', e => {
    if (['Enter',' '].includes(e.key) && e.target.matches('div[role="button"]')) {
      e.preventDefault(); e.target.click();
    }
  });
  stageEl.addEventListener('pointerdown', () => { suppressClick=false; }, true);
  stageEl.addEventListener('click', e => {
    const view=activeView();
    if (!isExtraLayout() || !view.contains(e.target)) return;
    if (suppressClick) { suppressClick=false; e.stopPropagation(); e.preventDefault(); return; }
    const button=e.target.closest('button');
    if (!button) return;
    const data=button.dataset, mode=LAYOUTS[state.layoutIdx].id;
    if (data.move) return stepLayout(data.move,+data.dir,button);
    if (data.open) return openReader(workByDemoId(data.open),button);
    if (data.group !== undefined) {
      stepLayout('wall', +data.group-local.group);
      return restoreControl(view,`[data-group="${data.group}"]`);
    }
    if (data.sort) {
      local.sort=data.sort;
      paintHome({resetScroll:true});
      return restoreControl(view,`[data-sort="${data.sort}"]`);
    }
    if (data.jump) {
      const h=view.querySelector(`[data-letter="${data.jump}"] h2`);
      h.scrollIntoView({block:'start', behavior:isReducedMotion?'instant':'smooth'});
      h.focus({preventScroll:true});
      return;
    }
    if (!data.work) return;
    const work=workByDemoId(data.work);
    if (mode==='ring' || mode==='wall' || mode==='board') {
      const chosen=mode==='board' ? button.getAttribute('aria-expanded')==='true' : state.currentWorkId===work.id;
      if (!chosen) {
        if (mode==='ring') return moveRing(+data.ring,button);
        if (mode==='board') local.boardPicks[local.column??0]=work.id;
        state.currentWorkId=work.id;
        paintHome(); restoreControl(view,`[data-work="${work.id}"]`); return;
      }
    }
    state.currentWorkId=work.id;
    openReader(work,button);
  });

  // Axis lock: browser owns vertical scroll. Only claimed horizontal drags capture the pointer.
  let drag = null;
  stageEl.addEventListener('pointerdown', e => {
    const surface=e.target.closest('[data-drag]');
    if (!surface || !isExtraLayout() || !e.isPrimary || e.button !== 0) return;
    const view=activeView();
    if (surface.dataset.drag==='ring') stopRing();
    drag={surface, view, id:e.pointerId, mode:surface.dataset.drag, x:e.clientX, y:e.clientY, ringStart:ringVisual,
      start:performance.now(), dx:0, left:surface.scrollLeft, axis:null};
  });
  stageEl.addEventListener('pointermove', e => {
    if (!drag || drag.id!==e.pointerId) return;
    const d=drag, dx=e.clientX-d.x, dy=e.clientY-d.y;
    if (!d.axis && Math.max(Math.abs(dx),Math.abs(dy))>9) {
      d.axis=Math.abs(dx)>Math.abs(dy)*1.2?'x':'y';
      if (d.axis==='x') { d.surface.setPointerCapture(e.pointerId); d.surface.classList.add('is-dragging'); }
    }
    if (d.axis!=='x') return;
    d.dx=dx;
    if (d.mode==='reel') { d.surface.scrollLeft=d.left-dx; return; }
    if (isReducedMotion) return;
    if (d.mode==='ring') {
      const list=getFilteredWorks();
      paintOrbit(d.view,(d.ringStart??list.indexOf(currentOf(list)))-clamp(dx/110,-1.45,1.45));
    } else if (d.mode==='album') {
      d.surface.closest('.album-book').style.setProperty('--turn',Math.min(1,Math.abs(dx)/100));
      d.surface.closest('.album-book').style.setProperty('--turn-dir',dx<0?-1:1);
    } else {
      const list=getFilteredWorks(), board=d.mode==='board';
      const n=board?4:Math.ceil(list.length/4), i=board?(local.column??0):local.group;
      const x=((i===0&&dx>0)||(i===n-1&&dx<0))?dx*.22:dx;
      d.preview=x;
      d.surface.firstElementChild.style.setProperty('--drag', `${x}px`);
    }
  });
  function endLayoutDrag(e) {
    if (!drag || drag.id!==e.pointerId) return;
    const d=drag; drag=null;
    if (d.axis!=='x') return;
    d.surface.classList.remove('is-dragging');
    suppressClick=true;
    if (d.mode==='reel') return;
    const threshold=d.mode==='album'?56:44;
    const quick=Math.abs(d.dx)>32 && performance.now()-d.start<145 && !isReducedMotion;
    const accept=e.type==='pointerup' && (Math.abs(d.dx)>=threshold || quick);
    if (d.mode==='ring' && !accept) {
      const list=getFilteredWorks(); moveRing(list.indexOf(currentOf(list))); return;
    }
    if (accept) stepLayout(d.mode,d.dx<0?1:-1,null,d.preview??0);
    if (d.mode==='album') d.surface.closest('.album-book').style.setProperty('--turn',0);
    else if (d.mode!=='ring') d.surface.firstElementChild.style.removeProperty('--drag');
  }
  window.addEventListener('pointerup',endLayoutDrag);
  window.addEventListener('pointercancel',endLayoutDrag);
  function selectSearchHit(w) {
    state.currentWorkId=w.id;
    const list=getFilteredWorks();
    local.group=Math.floor(list.indexOf(w)/4);
    local.column=boardLanes(w)[0] ?? 0;
    if (local.boardPicks) local.boardPicks[local.column]=w.id;
    paintHome();
    const hit=activeView().querySelector(`[data-work="${w.id}"], [data-wid="${w.id}"]`);
    if (hit && !hit.closest('[inert]')) hit.scrollIntoView({block:'nearest',inline:'nearest',behavior:'instant'});
  }

  const readerAdvance=byId('reader-advance'), readerFavorite=byId('reader-favorite'), readerFollow=byId('reader-follow');
  const readerSiblings=[stageEl, layoutPicker, dockLayer, btnTypeOrb, btnSourceOrb, popType, popSource, searchFilterBar, resultsSheet];
  function paintReader() {
    const w=readerWork;
    readerBg.src=w.poster; readerImg.src=w.poster; readerImg.alt='';
    readerTitle.textContent=w.title;
    readerMeta.textContent=`${w.meta} · ${w.provider}`;
    readerProgress.style.width=`${w.progress}%`;
    const finished=w.progressInfo.position===w.progressInfo.total;
    readerAdvance.textContent=finished?'本段结束':w.type==='film'?'快进一段':'下一页';
    readerAdvance.disabled=finished;
    readerFavorite.setAttribute('aria-pressed',w.favorite);
    readerFollow.textContent=w.follow?'已追更':'未追更';
    btnReaderPlay.innerHTML=ICONS[state.readerPlaying?'pause':'play'];
    btnReaderPlay.setAttribute('aria-label',state.readerPlaying?'暂停预览':'播放预览');
  }
  function openReader(w, opener = document.activeElement) {
    if (!w) return;
    readerOpener=opener;
    readerWork=w; state.currentWorkId=w.id; state.readerOpen=true; state.readerPlaying=false;
    readerSiblings.forEach(el=>{ el.inert=true; });
    readerModal.inert=false; readerModal.classList.add('open');
    paintReader(); btnReaderClose.focus({preventScroll:true});
  }
  function closeReader() {
    const work=readerWork;
    state.readerOpen=false; state.readerPlaying=false;
    readerModal.inert=true; readerModal.classList.remove('open');
    readerSiblings.forEach(el=>{ el.inert=false; });
    popType.inert=state.openCorner!=='type'; popSource.inert=state.openCorner!=='source';
    searchFilterBar.inert=true; resultsSheet.inert=true;
    paintHome();
    const candidate=readerOpener?.isConnected && readerOpener!==document.body ? readerOpener : activeView().querySelector(`[data-work="${work.id}"], [data-wid="${work.id}"]`);
    (candidate && !candidate.closest('[inert]') ? candidate : layoutPicker).focus({preventScroll:true});
  }
  btnReaderClose.addEventListener('click',closeReader);
  spineFeaturedCover.addEventListener('click',()=>openReader(getCurrentWork(),spineFeaturedCover));
  spineFeaturedCover.addEventListener('keydown', e=>{if(['Enter',' '].includes(e.key)){e.preventDefault();spineFeaturedCover.click();}});
  readerModal.addEventListener('keydown',e=>{
    if(e.key!=='Tab')return;
    const buttons=[...readerModal.querySelectorAll('button:not(:disabled)')];
    if(e.shiftKey&&e.target===buttons[0]){e.preventDefault();buttons.at(-1).focus();}
    else if(!e.shiftKey&&e.target===buttons.at(-1)){e.preventDefault();buttons[0].focus();}
  });
  function stepReader(d) {
    const list=getFilteredWorks();
    if(!list.length)return;
    const i=list.indexOf(readerWork);
    readerWork=list[(i+d+list.length)%list.length];
    state.currentWorkId=readerWork.id; state.readerPlaying=false; paintReader();
  }
  btnReaderPrev.addEventListener('click',()=>stepReader(-1));
  btnReaderNext.addEventListener('click',()=>stepReader(1));
  btnReaderPlay.addEventListener('click',()=>{state.readerPlaying=!state.readerPlaying;paintReader();});
  readerAdvance.addEventListener('click',()=>{advanceWork(readerWork);paintReader();});
  readerFavorite.addEventListener('click',()=>{readerWork.favorite=!readerWork.favorite;paintReader();});
  restoreHome();
