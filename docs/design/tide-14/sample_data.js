  // Local-only catalogue adapter. V3 supplies art and original work fixtures; this
  // layer supplies source identity, publishing dates and computable progress.
  const PROVIDERS = {
    sky:{name:'晴空漫画', icon:'comic'}, night:{name:'夜航影视', icon:'film'}, island:{name:'岛上图书', icon:'novel'},
  };
  const FIXTURE = {
    'cloud-flight':    {source:'sky', letter:'Y', date:'18T21:36', update:'19T21:36', board:'reading'},
    'summer-festival': {source:'night', letter:'X', date:'18T20:10', update:'20T20:10', board:'reading'},
    'snow-north':      {source:'sky', letter:'X', date:'18T18:45', update:'20T18:45', board:'queued', demo:[0,32]},
    'island-letters':  {source:'night', letter:'Y', date:'18T09:15', update:'23T09:15', board:'reading'},
    'spring-koi':      {source:'sky', letter:'Y', date:'18T15:30', update:'21T15:30', board:'fresh'},
    'midnight-cinema': {source:'night', letter:'L', date:'18T11:20', update:'19T11:20', board:'reading'},
    'star-orbit':      {source:'island', letter:'X', date:'17T22:46', update:null, board:'reading', demo:[16,25]},
    'tidal-lighthouse':{source:'island', letter:'C', date:'17T19:22', update:'22T19:22', board:'reading', demo:[21,50]},
    'gleaned-notes':   {source:'island', letter:'S', date:'17T16:05', update:null, board:'reading', demo:[39,50]},
  };
  // This fixture has one positive without a follow, one overlapping lane,
  // one confirmed negative and one shelf item with no reliable comparison.
  const arrivals = {'spring-koi':true, 'cloud-flight':true, 'summer-festival':false,
    'star-orbit':false, 'tidal-lighthouse':false, 'gleaned-notes':false};
  const timestamp = short => short ? `2026-12-${short}:00+08:00` : null;
  const toPct = ({position,total}) => Math.round(position*100/total);
  const sampleWork = (w, f, externalId=w.id) => {
    const page=w.meta.match(/(\d+)\s*\/\s*(\d+) 页$/);
    const media=w.meta.match(/(\d+):(\d+) \/ (\d+):(\d+)$/);
    const progressInfo = page ? {unit:'page', position:+page[1], total:+page[2], step:1} : media ?
      {unit:'second', position:+media[1]*60 + +media[2], total:+media[3]*60 + +media[4], step:45} :
      {unit:'demo-step', position:f.demo[0], total:f.demo[1], step:1};
    return {...w, key:`${f.source}:${externalId}`, sourceId:f.source, externalId,
      provider:PROVIDERS[f.source].name, initial:f.letter, updatedAt:timestamp(f.date), nextUpdateAt:timestamp(f.update),
      day:+f.date.slice(0,2), time:f.date.slice(3), boardState:f.board, arrival:arrivals[w.id], progressInfo,
      progress:toPct(progressInfo), favorite:w.sources.includes('favorite'), follow:w.sources.includes('airing')};
  };
  WORKS.splice(0,WORKS.length,...WORKS.map(w=>sampleWork(w,FIXTURE[w.id])));
  const midnight=WORKS.find(w=>w.id==='midnight-cinema');
  WORKS.push(sampleWork({...midnight, type:'novel',id:'island-library:midnight-cinema',meta:'第 22 节 · 已看完',
    sources:['recommend','recent']}, {source:'island',letter:'L',date:'17T10:08',update:null,board:'finished',demo:[25,25]}, 'midnight-cinema'));
  const catalogueByKey=new Map(WORKS.map(w=>[w.key,w]));
  const keyByDemoId=new Map(WORKS.map(w=>[w.id,w.key]));
  const workByDemoId=id=>catalogueByKey.get(keyByDemoId.get(id));
  const collectionMatches = (w, filter) => filter==='all' || (filter.startsWith('provider:') ?
    w.sourceId===filter.slice(9) : filter==='favorite' ? w.favorite : filter==='airing' ? w.follow : w.sources.includes(filter));
  function queryWorks({type='all', collection='all', query=''}={}) {
    const needle=query.trim().toLowerCase();
    return [...catalogueByKey.values()].filter(w=>(type==='all'||w.type===type) && collectionMatches(w,collection) &&
      (!needle||[w.title,w.author,w.keywords,w.meta,w.provider].some(v=>v.toLowerCase().includes(needle))));
  }
  const compareDate=(a,b)=>b.updatedAt.localeCompare(a.updatedAt);
  function advanceWork(work) {
    const data=work.progressInfo;
    data.position=Math.min(data.total,data.position+data.step);
    work.progress=toPct(data);
    const n=data.position;
    if(data.unit==='page') work.meta=work.meta.replace(/\d+\s*\/\s*\d+ 页$/,`${n} / ${data.total} 页`);
    else if(data.unit==='second') {
      const clock=s=>`${String(Math.floor(s/60)).padStart(2,'0')}:${String(s%60).padStart(2,'0')}`;
      work.meta=work.meta.replace(/\d+:\d+ \/ \d+:\d+$/,`${clock(n)} / ${clock(data.total)}`);
    } else work.meta=work.meta.replace(/ · .*$/, '')+` · ${work.progress}%`;
    // Reaching the end of a chapter never marks the whole work finished.
    if (work.boardState !== 'finished') work.boardState='reading';
    if(!work.sources.includes('recent')) work.sources=[...work.sources,'recent'];
  }
