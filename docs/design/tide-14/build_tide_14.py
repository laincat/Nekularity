"""Build the offline 14-layout demo from the frozen v3 artifact (no V3 writes)."""
from pathlib import Path
import base64
import hashlib
import json
import re

HERE = Path(__file__).resolve().parent
BASE = HERE.parent / 'v3-demo' / 'tide-v3-minimal-demo-v3.html'
OUT = HERE / 'tide-14-offline.html'
LAYOUTS = [
    ('poster','电影海报'), ('deck','立体叠片'), ('waterfall','瀑布流'),
    ('comic','漫画分镜'), ('timeline','更新时刻'), ('magazine','杂志特刊'),
    ('film','横向胶片'), ('calendar','更新日历'), ('spine','书脊长廊'),
    ('ring','环形封面廊'), ('album','精装画册'), ('wall','悬浮留影墙'),
    ('index','极简索引'), ('board','连载看板'),
]


def swap(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f'V3 anchor not unique: {old[:100]!r}')
    return text.replace(old, new, 1)


def replace_function(text, start, next_anchor, new):
    first = text.index(start)
    last = text.index(next_anchor, first + len(start))
    return text[:first] + new.rstrip() + '\n\n' + text[last:]


def build():
    text = BASE.read_text(encoding='utf-8')
    text = swap(text, '<title>Tide · v3.3 丝滑液态玻璃</title>', '<title>汐页 · 14 种首页版式</title>')
    text = swap(text, 'maximum-scale=1.0, user-scalable=no, ', '')
    text = swap(text, '</style>', (HERE / 'layouts.css').read_text(encoding='utf-8') + '\n</style>')
    text = replace_function(text, '    <!-- Top-Center Minimal', '    <!-- Top-Right', '''    <button class="layout-picker lg-surface lg-orb-clear" id="layout-picker" type="button" aria-haspopup="dialog" aria-controls="layout-menu" aria-expanded="false">
      <svg width="16" height="16" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.45" aria-hidden="true"><rect x="2.5" y="3" width="15" height="14" rx="3"/><path d="M8 3v14m0-8h9"/></svg>
      <span id="layout-no" aria-hidden="true">01</span><svg width="10" height="10" viewBox="0 0 12 12" fill="none" stroke="currentColor" stroke-width="1.4" aria-hidden="true"><path d="m2 4 4 4 4-4"/></svg>
    </button>
    <dialog id="layout-menu" aria-labelledby="layout-menu-title">
      <div class="picker-head"><div><h2 id="layout-menu-title">首页版式</h2><p id="catalog-count"></p></div><button id="layout-close" type="button" aria-label="关闭版式选择">×</button></div>
      <div id="layout-choices"></div>
    </dialog>''')
    sections = '\n'.join(f'      <section class="view extra-view" id="view-{key}" aria-label="{name}" inert></section>'
                         for key, name in LAYOUTS if key not in {'poster','deck','waterfall','spine'})
    text = swap(text, '    </main>', sections + '\n      <div class="layout-empty" id="layout-empty" role="status" hidden>没有匹配的作品</div>\n    </main>')
    text = swap(text, 'id="reader-modal" role="dialog"', 'id="reader-modal" inert role="dialog"')
    text = swap(text, '          <button class="reader-ctrl-btn" id="btn-reader-next" aria-label="下一项"></button>', '''          <button class="reader-ctrl-btn" id="btn-reader-next" aria-label="下一项"></button>
        </div>
        <div class="reader-state">
          <button id="reader-advance" type="button"></button>
          <button id="reader-favorite" type="button" aria-pressed="false">收藏</button>
          <button id="reader-follow" type="button" disabled>追更</button>''')
    text = swap(text, '  const layoutDots = document.getElementById("layout-dots");', '  const layoutPicker = document.getElementById("layout-picker");')
    specs = [{'id': key, 'viewEl': 'view-' + key, 'label': label, 'theme': 'dark' if key == 'poster' else 'light'} for key,label in LAYOUTS]
    text = replace_function(text, '  const LAYOUTS = [', '  const state =', '  const LAYOUTS = ' + json.dumps(specs, ensure_ascii=False) + ';')
    text = replace_function(text, '  function getFilteredWorks()', '  function getCurrentIndex', '''  function getFilteredWorks() {
    return queryWorks({type:state.typeFilter, collection:state.sourceFilter});
  }''')
    text = swap(text, '    state.currentWorkId = list[idx].id;\n    return list[idx];', '    if (!list.length) return null;\n    state.currentWorkId = list[idx].id;\n    return list[idx];')
    text = swap(text, '    if (animate && spineCoverImg', '    if (!curWork) return;\n    if (animate && spineCoverImg')
    text = swap(text, '      if (Math.abs(diff) <= 2) {', '      card.inert = Math.abs(diff) > 2;\n      if (Math.abs(diff) <= 2) {')
    text = swap(text, '      if (lifted) {\n        el.scrollIntoView({ behavior: isReducedMotion ? "auto" : "smooth", inline: "center", block: "nearest" });\n      }', '''      if (lifted && state.layoutIdx === 8 && animate) {
        spinesScroll.scrollTo({left: el.offsetLeft - (spinesScroll.clientWidth - el.offsetWidth) / 2,
          behavior: isReducedMotion ? "instant" : "smooth"});
      }''')
    text = swap(text, 'card.setAttribute("role", "button");\n        card.setAttribute', 'card.setAttribute("role", "button");\n        card.tabIndex = 0;\n        card.setAttribute')
    text = swap(text, '      card.setAttribute("role", "button");\n      card.setAttribute', '      card.setAttribute("role", "button");\n      card.tabIndex = 0;\n      card.setAttribute')
    text = swap(text, '      const h = Math.round(170 * w.wfRatio);', '      const h = w.wfRatio;')
    text = swap(text, 'style="height:${h}px;"', 'style="aspect-ratio:${1/h};"')
    text = swap(text, 'leftH += h + 58;', 'leftH += h + 0.34;')
    text = swap(text, 'rightH += h + 58;', 'rightH += h + 0.34;')
    text = replace_function(text, '  function renderLayout()', '  function selectWork(', '  function renderLayout() { paintHome(); }')
    text = replace_function(text, '  function selectWork(', '  function setLayout(', '''  function selectWork(workId, animate = true) {
    state.currentWorkId = workId;
    if (state.layoutIdx === 8 && animate) {
      renderSpine(true);
      return;
    }
    if (state.layoutIdx === 0 && animate) renderPoster(true);
    else paintHome();
  }
  function stepWork(delta) {
    const list = getFilteredWorks();
    if (!list.length) return;
    selectWork(list[(getCurrentIndex(list) + delta + list.length) % list.length].id);
  }''')
    text = swap(text, '    state.layoutIdx = ((idx % LAYOUTS.length) + LAYOUTS.length) % LAYOUTS.length;\n    renderLayout();', '''    rememberHome();
    state.layoutIdx = ((idx % LAYOUTS.length) + LAYOUTS.length) % LAYOUTS.length;
    restoreHome();
    renderLayout();''')
    text = swap(text, '    btnSearchOrb.setAttribute("aria-expanded", String(state.searchExpanded));', '''    btnSearchOrb.setAttribute("aria-expanded", String(state.searchExpanded));
    layoutPicker.inert = state.searchExpanded;
    stageEl.inert = state.searchExpanded || state.readerOpen;
    navSlots.slice(1).forEach(slot => { slot.inert = !state.navExpanded; });
    btnSearchOrb.tabIndex = state.searchExpanded ? -1 : 0;
    searchInput.tabIndex = btnSearchAction.tabIndex = state.searchExpanded ? 0 : -1;''')
    text = swap(text, '    popSource.classList.toggle("open", state.openCorner === "source");', '''    popSource.classList.toggle("open", state.openCorner === "source");
    popType.inert = state.openCorner !== "type";
    popSource.inert = state.openCorner !== "source";''')
    text = swap(text, 'data-source="${o.id}" role="menuitem" aria-label="${o.label}">${ICONS[o.icon]}</button>',
        'data-source="${o.id}" role="menuitemradio" aria-checked="${o.id===state.sourceFilter}" aria-label="${o.label}">${ICONS[o.icon]}<span>${o.label}</span></button>')
    text = swap(text, '      else if (state.searchExpanded) setSearchExpanded(false);', '''      else if (state.searchExpanded) {
        setSearchExpanded(false);
        requestAnimationFrame(() => setTimeout(() => {
          if (!state.searchExpanded && !state.navExpanded && document.activeElement === document.body) {
            btnSearchOrb.focus({preventScroll:true});
          }
        }, 0));
      }''')
    text = swap(text, '    searchFilterBar.classList.toggle("open", state.searchExpanded && state.searchFilterOpen);', '''    searchFilterBar.classList.toggle("open", state.searchExpanded && state.searchFilterOpen);
    searchFilterBar.inert = !(state.searchExpanded && state.searchFilterOpen);''')
    text = swap(text, 'role="listbox" aria-label="搜索结果"></div>', 'role="region" aria-label="搜索结果" inert></div>\n      <div id="search-live" class="sr-only" aria-live="polite" aria-atomic="true"></div>')
    text = replace_function(text, '  function renderSearchResults()', '  /* --- Reader', '''  function renderSearchResults() {
    const q=state.searchQuery.trim(), type=state.searchType;
    const key=JSON.stringify([q,type]);
    if (searchWindow.key!==key) searchWindow={key,limit:6};
    if (!state.searchExpanded || (!q && type==='all' && !state.searchFilterOpen)) {
      resultsSheet.classList.remove("visible");
      resultsSheet.inert=true;
      byId('search-live').textContent='';
      return;
    }
    const matches=queryWorks({type,query:q});
    const visible=matches.slice(0,searchWindow.limit);
    const summary=`${matches.length} 项样例结果${visible.length<matches.length?` · 显示 ${visible.length} 项`:''}`;
    resultsSheet.dataset.total=String(matches.length);
    resultsSheet.dataset.shown=String(visible.length);
    const rows=visible.map((w,i)=>`${i?'<div class="result-divider" aria-hidden="true"></div>':''}<button class="result-row ${i===0?'top-hit':''}" data-wid="${w.id}">
      <img class="result-thumb" src="${w.cover}" alt="" />
      <span class="result-text"><span class="result-title">${highlightMatch(w.title,q)}</span>
      <span class="result-meta">${escapeHtml(w.meta)} · ${escapeHtml(w.provider)}</span></span>
      </button>`).join('');
    resultsSheet.innerHTML=`<div class="result-count">${summary}</div>${rows || '<p class="result-empty">没有匹配的作品</p>'}${visible.length<matches.length?'<button class="search-more" data-more type="button">显示更多</button>':''}`;
    resultsSheet.inert=false;
    resultsSheet.classList.add("visible");
    if (byId('search-live').textContent!==summary) byId('search-live').textContent=summary;
  }''')
    text = swap(text, '''  resultsSheet.addEventListener("click", (e) => {
    const row''', '''  resultsSheet.addEventListener("click", (e) => {
    if (e.target.closest('[data-more]')) {
      const firstNew=searchWindow.limit;
      searchWindow.limit+=6;
      renderSearchResults();
      resultsSheet.querySelectorAll('[data-wid]')[firstNew]?.focus();
      return;
    }
    const row''')
    text = replace_function(text, '  function openReader(work)', '  /* --- Tactile', '  // Reader state and focus are wired by layouts.js.')
    text = replace_function(text, '  layoutDots.addEventListener', '  // Left dock nav', '''  layoutPicker.addEventListener("click", () => showLayouts(layoutPicker));''')
    text = swap(text, '    state.typeFilter = btn.dataset.type;', '    rememberHome();\n    state.typeFilter = btn.dataset.type;\n    restoreHome();')
    text = swap(text, '    state.sourceFilter = btn.dataset.source;', '    rememberHome();\n    state.sourceFilter = btn.dataset.source;\n    restoreHome();')
    text = swap(text, '      const tab = slot.dataset.tab;', '''      const tab = slot.dataset.tab;
      if (tab === "settings") { showLayouts(slot); return; }
      rememberHome();''')
    text = swap(text, '''      } else if (tab === "settings") {
        setLayout(state.layoutIdx + 1);
      }
      renderCornerOrbs();''', '''      }
      restoreHome();
      renderCornerOrbs();''')
    text = swap(text, '      state.typeFilter = "all";\n      state.sourceFilter = "recommend";', '      rememberHome();\n      state.typeFilter = "all";\n      state.sourceFilter = "recommend";\n      restoreHome();')
    text = swap(text, '    const work = WORKS.find((w) => w.id === wid);', '    const work = workByDemoId(wid);')
    text = replace_function(text, '    if (state.typeFilter !== "all" && work.type', '  searchVeil.addEventListener', '''    setSearchExpanded(false);
    if (!getFilteredWorks().includes(work)) {
      rememberHome();
      state.typeFilter = "all";
      state.sourceFilter = "all";
      restoreHome();
      renderCornerOrbs();
    }
    selectSearchHit(work);
  });''')
    text = swap(text, '!e.target.closest("#layout-dots")', '!e.target.closest("#layout-picker, #layout-menu")')
    text = replace_function(text, '  // Reader modal events', '  /* --- Gesture', '  // Reader controls are wired by layouts.js.')
    text = swap(text, '    if (e.target.closest(".spines-scroll")) return;', '    if (isExtraLayout() || e.target.closest(".spines-scroll")) return;')
    text = swap(text, '    if (state.openCorner || state.navExpanded) return;', '    if (state.openCorner || state.navExpanded || !getFilteredWorks().length) return;')
    text = swap(text, '      if (state.readerOpen) closeReader();', '      if (layoutMenu.open) return;\n      if (state.readerOpen) closeReader();')
    text = swap(text, '    if (document.activeElement === searchInput) return;', '''    if (layoutMenu.open || state.readerOpen || state.searchExpanded) return;
    if (e.key === "PageDown" || e.key === "PageUp") {
      e.preventDefault(); setLayout(state.layoutIdx + (e.key === "PageDown" ? 1 : -1)); return;
    }
    if (isExtraLayout() && e.key.startsWith("Arrow")) { handleLayoutArrows(e); return; }
    if ((state.layoutIdx === 2 || state.layoutIdx === 8) && e.target.closest(".wf-scroll,.spines-scroll")) return;''')
    sources = '\n\n'.join((HERE / name).read_text(encoding='utf-8') for name in ('sample_data.js','layouts.js'))
    text = swap(text, '  // Initialize', sources + '\n\n  // Initialize')
    script = re.search(r'<script>(.*?)</script>', text, re.S)[1]
    digest = base64.b64encode(hashlib.sha256(script.encode()).digest()).decode()
    csp = ("default-src 'none'; img-src data:; style-src 'unsafe-inline'; "
           f"script-src 'sha256-{digest}'; connect-src 'none'; base-uri 'none'; form-action 'none'")
    text = swap(text, '<head>', '<head>\n<meta http-equiv="Content-Security-Policy" content="' + csp + '">')
    with OUT.open('w', encoding='utf-8', newline='\n') as output:
        output.write(text)
    print(f'{OUT} ({OUT.stat().st_size:,} bytes)')


if __name__ == '__main__':
    build()
