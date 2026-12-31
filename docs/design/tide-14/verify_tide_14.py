"""Isolated file:// Playwright Chromium runs, screenshots, and machine-readable evidence."""
from pathlib import Path
from tempfile import TemporaryDirectory
import ast
import json
import shutil
import statistics

from playwright.sync_api import sync_playwright, expect
from PIL import Image
from build_tide_14 import BASE, HERE, LAYOUTS, OUT

REPORT = HERE.parents[2] / 'build' / 'design' / 'tide-14'
SHOTS = REPORT / 'screenshots'
V3_TEST = HERE.parent / 'v3-demo' / 'verify_demo_v3.py'
SETUP = next(ast.literal_eval(n.value) for n in ast.parse(V3_TEST.read_text(encoding='utf-8')).body
             if isinstance(n, ast.Assign) and any(getattr(t, 'id', '') == 'RAF_AND_LAYOUT_HARNESS' for t in n.targets))
HOME = '#dock-left [data-tab="home"]'


def goto_layout(page, i, keyboard=False):
    if page.locator('#layout-menu').evaluate('(d)=>!d.open'):
        if keyboard:
            page.locator('#layout-picker').focus()
            page.keyboard.press('Enter')
        else:
            page.locator('#layout-picker').click()
    choice = page.locator(f'#layout-choices [data-layout="{i}"]')
    if keyboard:
        choice.focus()
        page.keyboard.press('Enter')
    else:
        choice.click()
    expect(page.locator('#app')).to_have_attribute('data-layout', LAYOUTS[i][0])
    assert page.locator('.view.active').count() == 1
    assert page.locator('.view:not(.active):not([inert])').count() == 0


def mouse_drag(page, selector, dx, dy=0, f=.5):
    r = page.locator(selector).bounding_box()
    x, y = r['x'] + r['width'] * f, r['y'] + r['height']/2
    page.mouse.move(x, y)
    page.mouse.down()
    page.mouse.move(x+dx, y+dy, steps=7)
    page.mouse.up()


def touch_drag(page, cdp, selector, dx, dy=0):
    r = page.locator(selector).bounding_box()
    x = r['x'] + r['width'] * (.74 if dx<0 else .25)
    y = r['y'] + r['height']*.48
    for index in range(13):
        cdp.send('Input.dispatchTouchEvent', {'type':'touchStart' if index==0 else 'touchMove',
            'touchPoints':[{'x':x+dx*index/12, 'y':y+dy*index/12}]})
    cdp.send('Input.dispatchTouchEvent', {'type':'touchEnd', 'touchPoints':[]})


def wait_dock(page):
    page.wait_for_function('()=>window.__TIDE_SPRING__.resting')


def click_back(page):
    page.locator('#btn-reader-close').click()
    expect(page.locator('#reader-modal')).not_to_have_class('reader-modal open')


def open_card(page, locator):
    locator.click()
    expect(page.locator('#reader-modal')).to_have_class('reader-modal open')
    name = page.locator('#reader-title').inner_text()
    click_back(page)
    return name


def activate_first(scope, selector, i=0):
    return scope.locator(selector).nth(i)


def extra_interactions(page, cdp):
    done = []
    # All scenarios are driven by visible controls / real pointer events. Reads are only assertions.
    for i, selector in [(3,'.panel'), (4,'.time-entry'), (5,'.feature-0'), (7,'.date-cards button')]:
        goto_layout(page,i)
        view=page.locator('.view.active')
        card=activate_first(view,selector,int(i!=5))
        target=card.get_attribute('data-work')
        title=open_card(page,card)
        before=view.locator('.extra-feed').evaluate('(e)=>e.scrollTop')
        goto_layout(page,0); goto_layout(page,i)
        expect(view.locator('.layout-focus')).to_have_attribute('data-current',target)
        assert abs(view.locator('.extra-feed').evaluate('(e)=>e.scrollTop')-before) <= 2
        done.append((LAYOUTS[i][0],title,before))
    goto_layout(page,6)
    reel=page.locator('.reel-cells').first
    touch_drag(page, cdp, '.reel:first-child .reel-cells', -118)
    page.wait_for_function('()=>document.querySelector(".reel-cells").scrollLeft>50')
    pos=reel.evaluate('(e)=>e.scrollLeft')
    goto_layout(page,13); goto_layout(page,6)
    assert abs(reel.evaluate('(e)=>e.scrollLeft')-pos)<=2
    done.append(('film','touch drag',pos))

    for i, selector, key in [(9,'.orbit-stage','ring'),(10,'.album-corner','album'),(11,'.wall-stage','wall'),(13,'.board-stage','board')]:
        goto_layout(page,i)
        view=page.locator('.view.active')
        focus=view.locator('[data-current]').first
        first=focus.get_attribute('data-current')
        if key=='album':
            mouse_drag(page,selector,-20)
            expect(focus).to_have_attribute('data-current',first)
            mouse_drag(page,selector,-79)
        elif key=='board':
            touch_drag(page,cdp,selector,-106)
        else:
            touch_drag(page,cdp,selector,-103)
        expect(focus).not_to_have_attribute('data-current',first)
        selected=focus.get_attribute('data-current')
        if key=='wall':
            other=view.locator('.wall-group:not([inert]) .wall-shot').nth(1)
            other.click()
            expect(page.locator('#reader-modal')).not_to_have_class('reader-modal open')
            selected=focus.get_attribute('data-current')
            title=open_card(page,view.locator('.wall-shot[aria-pressed="true"]'))
            expect(focus).to_have_attribute('data-current',selected)
        else:
            title=open_card(page,view.locator('.continue-work').first)
        goto_layout(page,0); goto_layout(page,i)
        expect(focus).to_have_attribute('data-current',selected)
        done.append((key,title,selected))

    goto_layout(page,12)
    page.locator('[data-sort="progress"]').click()
    assert page.locator('.index-row').first.get_attribute('data-work')=='island-library:midnight-cinema'
    page.locator('[data-jump="Y"]').click()
    page.wait_for_function('()=>document.querySelector("#view-index .extra-feed").scrollTop>8')
    pos=page.locator('#view-index .extra-feed').evaluate('''e=>new Promise(resolve=>{
      let prev=-1,same=0; const frame=()=>{same=e.scrollTop===prev?same+1:0;prev=e.scrollTop;
      if(same===4) resolve(prev);else requestAnimationFrame(frame);}; requestAnimationFrame(frame);
    })''')
    goto_layout(page,0); goto_layout(page,12)
    expect(page.locator('[data-sort="progress"]')).to_have_attribute('aria-pressed','true')
    restored=page.locator('#view-index .extra-feed').evaluate('(e)=>e.scrollTop')
    assert abs(restored-pos)<=2,(pos,restored)
    done.append(('index','progress sort + alphabet jump',pos))
    assert len(done)==10
    return done


def search_and_state(page):
    goto_layout(page,0)
    page.locator('#btn-search-orb').click()
    expect(page.locator('#search-input')).to_be_focused()
    page.locator('#search-input').press_sequentially('云海', delay=45)
    expect(page.locator('.result-row')).to_have_count(3)
    expect(page.locator('#results-sheet')).to_have_attribute('data-total','3')
    expect(page.locator('.result-title mark')).to_have_count(3)
    page.locator('#btn-search-action').click()
    page.locator('[data-stype="comic"]').click()
    expect(page.locator('.result-row')).to_have_count(2)
    page.locator('[data-stype="all"]').click()
    page.locator('#search-input').fill('零点放映')
    expect(page.locator('.result-row')).to_have_count(2)
    isolation=[page.locator('.result-row').nth(i).inner_text() for i in range(2)]
    assert '夜航影视' in isolation[0] and '岛上图书' in isolation[1]
    page.locator('#search-input').fill('确无此作品')
    expect(page.locator('#results-sheet')).to_have_attribute('data-total','0')
    expect(page.locator('.result-empty')).to_have_text('没有匹配的作品')
    page.locator('#search-input').fill('')
    expect(page.locator('#results-sheet')).to_have_attribute('data-total','10')
    expect(page.locator('#results-sheet')).to_have_attribute('data-shown','6')
    page.locator('.search-more').click()
    expect(page.locator('.result-row')).to_have_count(10)
    expect(page.locator('#results-sheet')).to_have_attribute('data-total','10')
    page.keyboard.press('Escape'); wait_dock(page)
    # Mutate one source record through reader, then check another layout and the other same-name record.
    goto_layout(page,12)
    film=page.locator('#view-index [data-work="midnight-cinema"]')
    book=page.locator('#view-index [data-work="island-library:midnight-cinema"]')
    film.click()
    old=page.locator('#reader-meta').inner_text(); assert '19:45' in old
    page.locator('#reader-advance').click()
    page.locator('#reader-favorite').click()
    expect(page.locator('#reader-favorite')).to_have_attribute('aria-pressed','true')
    expect(page.locator('#reader-follow')).to_be_disabled()
    expect(page.locator('#reader-follow')).to_have_text('已追更')
    expect(page.locator('#reader-meta')).to_contain_text('20:30')
    click_back(page)
    expect(film).to_contain_text('20:30')
    book.click()
    expect(page.locator('#reader-meta')).to_contain_text('已看完')
    expect(page.locator('#reader-favorite')).to_have_attribute('aria-pressed','false')
    expect(page.locator('#reader-follow')).to_be_disabled()
    expect(page.locator('#reader-follow')).to_have_text('未追更')
    click_back(page)
    goto_layout(page,3)
    expect(page.locator('#view-comic [data-work="midnight-cinema"]')).to_contain_text('20:30')
    page.locator('#btn-source-orb').click(); page.locator('#pop-source [data-source="favorite"]').click()
    assert page.locator('#view-comic [data-work="midnight-cinema"]').count()==1
    assert page.locator('#view-comic [data-work="island-library:midnight-cinema"]').count()==0
    page.locator('#btn-type-orb').click(); page.locator('#pop-type [data-type="novel"]').click()
    assert page.locator('#view-comic [data-work="midnight-cinema"]').count()==0
    assert page.locator('#view-comic .panel').count()>0
    page.locator('#btn-source-orb').click(); page.locator('#pop-source [data-source="provider:night"]').click()
    expect(page.locator('#layout-empty')).to_be_visible()
    assert '0 部样例作品' in page.locator('#layout-picker').get_attribute('aria-label')
    page.locator('#btn-type-orb').click(); page.locator('#pop-type [data-type="all"]').click()
    expect(page.locator('#view-comic .panel')).to_have_count(3)
    assert page.locator('#view-comic [data-work="island-library:midnight-cinema"]').count()==0
    page.locator('#btn-source-orb').click(); page.locator('#pop-source [data-source="recommend"]').click()
    goto_layout(page,0)
    return {'hits':'云海 3；漫画过滤 2；无匹配 0；全样例 10，首窗 6，显示更多后 10', 'sameTitle':isolation, 'progress':'19:45 → 20:30, other source unchanged', 'sourceFilter':'夜航影视 3；夜航影视×小说 0'}


DOCK_FRAMES = '''([from,to])=>{
  const H=window.__TEST_HARNESS__;
  const $=(s)=>document.querySelector(s);
  const home=$('#dock-left [data-tab=home]');
  const search=$('#btn-search-orb');
  const nodes=[...document.querySelectorAll('#dock-left .nav-slot'),$('#nav-lens'),$('#search-main-icon'),$('#search-field-wrap'),$('#btn-search-action')];
  const icons=[home.querySelector('svg'),nodes[5].querySelector('svg')];
  function sample() {
    const b=el=>el.getBoundingClientRect(), l=b($('#dock-left')), r=b($('#dock-right'));
    const boxes=nodes.map((e)=>{const t=b(e);return [t.x+t.width/2,t.y+t.height/2,t.width,t.height,+getComputedStyle(e).opacity];});
    const actual=[...nodes.slice(0,4).map(e=>e.querySelector('svg')), nodes[5].querySelector('svg'),nodes[6],nodes[7]];
    const clipped=actual.flatMap((e,i)=>{
      const c=b(e), p=i<4?l:r, opacity=boxes[i<4?i:i+1][4];
      return opacity>.08 && (c.left<p.left-1 || c.right>p.right+1 || c.top<p.top-1 || c.bottom>p.bottom+1) ? [i] : [];
    });
    return {l:l.width,r:r.width,gap:r.left-l.right,boxes,clipped,sim:{...window.__TIDE_SPRING__}};
  }
  const action=(path)=>({nav:home,search,closeSearch:$('#search-veil'),closeNav:home}[path]).click();
  H.enableManual(); H.resetLayoutReadCounter();
  action(from); H.settle();
  const samples=[sample()]; action(to); samples.push(sample());
  for(let i=0;i<75;i++){H.stepMs(1000/60); samples.push(sample()); if(samples.at(-1).sim.resting)break;}
  for(let i=0;i<2;i++){H.stepMs(1000/60);samples.push(sample());}
  H.disableManual();
  return {samples,reads:H.getRafLayoutReads(),sameIcons:icons[0]===home.querySelector('svg')&&icons[1]===nodes[5].querySelector('svg')};
}'''


def verify_dock(page, report):
    for start, end, expand, fading in [('nav','search','r',[1,2,3,4]),('search','nav','l',[6,7]),
            ('search','closeSearch',None,[6,7]),('nav','closeNav',None,[1,2,3,4])]:
        page.keyboard.press('Escape'); wait_dock(page)
        run=page.evaluate(DOCK_FRAMES,[start,end]); samples=run['samples']
        assert run['reads']==0 and run['sameIcons']
        assert min(f['gap'] for f in samples)>=12
        assert all(not f['clipped'] for f in samples),[(i,f['clipped']) for i,f in enumerate(samples) if f['clipped']]
        assert samples[-1]['sim']['resting']
        assert samples[-1]['sim']['wallClampCount']==samples[0]['sim']['wallClampCount']
        assert samples[-1]['boxes']==samples[-2]['boxes']==samples[-3]['boxes']
        if expand:
            prev=samples[1][expand]; stalls=0
            for frame in samples[2:]:
                value=frame[expand]
                if prev>=samples[-1][expand]-1.5: break
                assert value>=prev-.02, (start,end,value,prev)
                stalls=stalls+1 if value-prev<.15 else 0
                assert stalls<2
                prev=value
        for index in fading:
            fade=[x['boxes'][index][4] for x in samples]
            assert all(b<=a+.001 for a,b in zip(fade,fade[1:])), (start,end,fade)
        for icon,speed in [(0,5),(5,42)]:
            boxes=[x['boxes'][icon] for x in samples]
            assert all(abs(b[0]-a[0])<speed and abs(b[1]-a[1])<1.1 and abs(b[4]-a[4])<.08 for a,b in zip(boxes,boxes[1:]))
        report[f'{start}->{end}']=run
    # Check that releasing a three-frame press into close never swaps the scale
    # formula at the click, as in the original v3 regression.
    hold=page.evaluate('''()=>{
      const h=window.__TEST_HARNESS__, b=document.querySelector('#dock-left [data-tab=home]');
      const scale=()=>+document.querySelector('#dock-left').style.transform.match(/scale\\(([\\d.]+)/)[1];
      h.enableManual();b.click();h.settle();
      b.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true}));
      for(let i=0;i<3;i++)h.stepMs(1000/60);
      const held=scale();b.dispatchEvent(new PointerEvent('pointerup',{bubbles:true}));b.click();
      const released=scale();h.stepMs(1000/60);const f1=scale();h.settle();h.disableManual();
      return [held,released,f1];
    }''')
    assert abs(hold[1]-hold[0])<.002 and abs(hold[2]-hold[1])<.02,hold
    report['pressScale']=hold
    # Separate live-RAF pass: no geometry-reading sampler on animation frames.
    page.locator(HOME).click(); wait_dock(page)
    real = page.evaluate('''()=>new Promise(resolve=>{
      const action=(sel)=>document.querySelector(sel).click();
      const home='#dock-left [data-tab=home]', search='#btn-search-orb';
      const samples=[]; let prev=performance.now(), i=0;
      action(search);
      const tick=()=>{
        const now=performance.now(); samples.push({dt:now-prev,...window.__TIDE_SPRING__});prev=now;
        if(++i===3)action(home);if(i===6)action(search);if(i===9)action('#search-veil');
        if(i<60 && (i<12 || !window.__TIDE_SPRING__.resting))requestAnimationFrame(tick);else resolve(samples);
      };requestAnimationFrame(tick);
    })''')
    assert min(f['gap'] for f in real)>=12
    assert real[-1]['wL']==real[-1]['wR']==54 and real[-1]['resting']
    for start,end,key in [(0,3,'wR'),(3,6,'wL'),(6,9,'wR')]:
        values=[f[key] for f in real[start:end]]
        assert values[-1]>values[0] and all(b>=a-.02 for a,b in zip(values,values[1:])), values
    report['rapidLive']=real


def run():
    SHOTS.mkdir(parents=True,exist_ok=True)
    errors=[]; external=[]; report={}
    assert OUT.stat().st_size<=500_000
    baseline=BASE.read_text(encoding='utf-8'); built=OUT.read_text(encoding='utf-8')
    for first,last in [('.lg-surface {','/* When search mode is open'),
                       ('/* Tactile optical press glow boost */','/* =========================================================\n   STAGE'),
                       ('.dock-layer {','/* =========================================================\n   SEARCH VEIL'),
                       ('  function applyDockFrame()','     CORE DATA & VIEW RENDERING')]:
        assert baseline[baseline.index(first):baseline.index(last,baseline.index(first))] == built[built.index(first):built.index(last,built.index(first))],first
    report['unchangedV3Blocks']=['glass tokens','press rim','dock CSS','dock frame renderer and spring tick']
    with TemporaryDirectory() as directory, sync_playwright() as p:
        isolated=Path(directory)/'copy.html'
        shutil.copyfile(OUT,isolated)
        assert len(list(isolated.parent.iterdir()))==1
        browser=p.chromium.launch()
        for width,height in [(393,852),(320,480),(820,1180)]:
            context=browser.new_context(viewport={'width':width,'height':height}, device_scale_factor=2,
                                        is_mobile=True, has_touch=True, offline=True)
            page=context.new_page(); page.add_init_script(SETUP); page.set_default_timeout(4500)
            page.on('pageerror',lambda exc:errors.append(str(exc)))
            page.on('console',lambda msg:errors.append(msg.text) if msg.type=='error' else None)
            page.on('request',lambda req:external.append(req.url) if not req.url.startswith(('file:','data:')) else None)
            page.goto(isolated.as_uri()); wait_dock(page)
            cdp=context.new_cdp_session(page)
            data=[]
            goto_layout(page,13)
            board=page.locator('#view-board .board-column')
            snapshot=board.all_text_contents()
            for i,(key,label) in enumerate(LAYOUTS):
                goto_layout(page,i,keyboard=i%3==1)
                view=page.locator('.view.active')
                expect(view).to_have_attribute('aria-label',label if i not in (0,1,2,8) else page.locator(f'#view-{key}').get_attribute('aria-label'))
                page.wait_for_function('()=>getComputedStyle(document.querySelector(".view.active")).opacity==="1"')
                assert board.all_text_contents()==snapshot, key
                page.evaluate('Promise.all([...document.querySelectorAll(".view.active img[src]")].map(img=>img.decode()))')
                facts=page.evaluate('''()=>{
                  const v=document.querySelector('.view.active'), btn=document.querySelector('#layout-picker'), a=document.querySelector('.device-frame');
                  const r=btn.getBoundingClientRect(), l=document.querySelector('#dock-left').getBoundingClientRect();
                  return {vw:innerWidth, sw:document.documentElement.scrollWidth, frame:a.clientWidth,
                    visible:[...v.querySelectorAll('button,img,[role=button]')].filter(e=>!e.closest('[inert]')).length,
                    broken:[...v.querySelectorAll('img[src]')].filter(e=>e.complete&&!e.naturalWidth).length,
                    picker:[r.width,r.height], dockY:l.bottom, frameBottom:a.getBoundingClientRect().bottom};
                }''')
                assert facts['sw']==width and facts['visible']>0 and facts['broken']==0, facts
                assert min(facts['picker'])>=44 and facts['dockY']<facts['frameBottom'], facts
                data.append({'layout':key,**facts})
                if width==393:
                    page.screenshot(path=str(SHOTS/f'{i+1:02d}-{key}.png'))
            cdp.send('Emulation.setSafeAreaInsetsOverride',{'insets':{'top':47,'bottom':34}})
            dock_gap=page.evaluate('''()=>{const b=e=>document.querySelector(e).getBoundingClientRect();return b('.device-frame').bottom-b('#dock-left').bottom}''')
            assert dock_gap>=44,(width,dock_gap)
            cdp.send('Emulation.setSafeAreaInsetsOverride',{'insets':{'top':0,'bottom':0}})
            report[f'{width}×{height}']={'layouts':data,'safeBottomGap':dock_gap}
            print(f'{width}×{height}: 14 layouts, safe area ({dock_gap:.0f}px)',flush=True)
            if width==320:
                col=page.locator('#view-board .board-column:not([inert])')
                assert col.evaluate('(e)=>e.scrollHeight>e.clientHeight')
                touch_drag(page,cdp,'#view-board .board-column:not([inert])',0,-85)
                page.wait_for_function('()=>document.querySelector("#view-board .board-column:not([inert])").scrollTop>5')
                assert '在读' in page.locator('.board-toolbar').inner_text()
                report[f'{width}×{height}']['boardVerticalScroll']=col.evaluate('(e)=>e.scrollTop')
            if width==393:
                lane_counts=page.locator('#view-board .board-column h2 small').all_text_contents()
                # The initial recommendation filter excludes one reading record.
                assert lane_counts==['6','1','已确认 2 · 部分未知','1'], lane_counts
                fresh=page.locator('#view-board [data-scroll="col2"]')
                assert fresh.locator('[data-work="spring-koi"]').count()==1
                assert fresh.locator('[data-work="cloud-flight"]').count()==1
                assert board.nth(0).locator('[data-work="cloud-flight"]').count()==1
                report['boardCatalogueCounts']=lane_counts
                report['newInteractions']=extra_interactions(page,cdp)
                report['state']=search_and_state(page)
                report['dock']={}; verify_dock(page,report['dock'])
                page.locator('#layout-picker').click()
                ax=cdp.send('Accessibility.getFullAXTree')['nodes']
                visible=[node.get('name',{}).get('value','') for node in ax if not node.get('ignored')]
                assert '首页版式' in visible and all(any(label in name for name in visible) for _,label in LAYOUTS)
                page.keyboard.press('Escape')
                page.emulate_media(reduced_motion='reduce')
                goto_layout(page,9); center_before=page.locator('#view-ring [data-current]').get_attribute('data-current')
                page.locator('[data-move="ring"][data-dir="1"]').click()
                expect(page.locator('#view-ring [data-current]')).not_to_have_attribute('data-current',center_before)
                page.locator('#layout-picker').focus(); page.keyboard.press('PageDown')
                expect(page.locator('#app')).to_have_attribute('data-layout','album')
                page.locator('#view-album .album-corner').click()
                assert page.locator('#view-album .album-book').evaluate('(e)=>+getComputedStyle(e).getPropertyValue("--turn")')==0
                goto_layout(page,11); page.locator('[data-group="2"]').click()
                expect(page.locator('[data-group="2"]')).to_have_attribute('aria-current','true')
                assert page.locator('#view-wall').evaluate('(e)=>e.getAnimations({subtree:true}).every(a=>a.effect.target===e&&a.transitionProperty==="opacity")')
                page.locator('#btn-search-orb').click(); wait_dock(page)
                assert page.evaluate('window.__TIDE_SPRING__.pR')==1
                page.keyboard.press('Escape'); wait_dock(page)
                assert page.evaluate('window.__TIDE_SPRING__.pR')==0
                report['accessibility']={'pickerAXNames': [n for n in visible if n], 'reducedMotion': True}
                page.reload(); wait_dock(page)
                goto_layout(page,13)
                page.locator('#btn-source-orb').click()
                page.locator('#pop-source [data-source="all"]').click()
                expect(board.nth(0).locator('.board-card')).to_have_count(7)
                for source,count in [('night','未知'),('island','0'),('sky','2')]:
                    page.locator('#btn-source-orb').click()
                    page.locator(f'#pop-source [data-source="provider:{source}"]').click()
                    expect(fresh.locator('h2 small')).to_have_text(count)
                board.nth(0).locator('.continue-work').click()
                for _ in range(14):
                    page.locator('#reader-advance').click()
                expect(page.locator('#reader-advance')).to_be_disabled()
                click_back(page)
                expect(board.nth(3).locator('.board-card')).to_have_count(0)
                for _ in range(2):
                    page.locator('[data-move="board"][data-dir="1"]').click()
                koi=fresh.locator('[data-work="spring-koi"]')
                koi.click(); fresh.locator('.continue-work').click()
                expect(page.locator('#reader-follow')).to_have_text('未追更')
                page.locator('#reader-favorite').click(); click_back(page)
                expect(koi).to_have_count(0)
                expect(fresh.locator('h2 small')).to_have_text('1')
                print('Core touch actions, state sharing/isolation, search, dock and AX verified',flush=True)
            context.close()
        browser.close()
    assert not errors and not external,(errors,external)
    report['health']={'bytes':OUT.stat().st_size,'consoleOrPageErrors':errors,'externalRequests':external,'browser':'Playwright bundled Chromium, isolated offline file://'}
    timings=[f['dt'] for f in report['dock']['rapidLive'][1:]]
    report['timingObserved']={'medianMs':statistics.median(timings),'maxMs':max(timings)}
    (REPORT/'evidence.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    atlas=Image.new('RGB',(7*196,2*426),'#101b2b')
    for i,(key,_) in enumerate(LAYOUTS):
        with Image.open(SHOTS/f'{i+1:02d}-{key}.png') as im:
            assert im.size==(786,1704)
            atlas.paste(im.resize((196,426),Image.Resampling.LANCZOS),((i%7)*196,(i//7)*426))
    atlas.save(REPORT/'contact-sheet.jpg',quality=94)
    print(f'PASS. Evidence and 14 screenshots: {REPORT}')


if __name__=='__main__':
    run()
