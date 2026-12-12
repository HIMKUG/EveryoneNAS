'use strict';
const $ = id => document.getElementById(id);
const v=$('screen'), hud=$('hud'), theater=$('theater');
let items=[],filtered=[],selected=null,current=null,mode='all',verified=false,ack=0;
let timer=0,hideTimer=0,stream=null,epoch=0,info=null,quality='direct',track=0,playingPending=false;
const pending=new Map();
let launch=location.hash.slice(1);
if(launch)history.replaceState(null,'',location.pathname);
const clock=()=>{$('clock').textContent=new Date().toTimeString().slice(0,5)};
clock();setInterval(clock,15000);
const stamp=s=>Math.floor(s/60)+' 分 '+Math.floor(s%60)+' 秒';
const fmt=bytes=>bytes>=1073741824?(bytes/1073741824).toFixed(1)+' GB':(bytes/1048576).toFixed(1)+' MB';
const status=t=>{$('link').textContent=t};
function message(t){$('message').textContent=t;$('message').hidden=!t}
async function call(route,post=true){
 const controller=new AbortController(),timeout=setTimeout(()=>controller.abort(),7000);
 try{
  const headers=post?{'X-EveryoneNAS':'tv'}:{};
  if(route==='pair'&&launch)headers['X-Local-Launch']=launch;
  const r=await fetch('/'+route,{method:post?'POST':'GET',headers,signal:controller.signal,cache:'no-store'});
  if(!r.ok){const e=new Error(String(r.status));e.status=r.status;throw e}
  return r.status===204?null:await r.json();
 }finally{clearTimeout(timeout)}
}
function linkLost(text){
 clearTimeout(timer);verified=false;stop(false);$('home').hidden=true;$('join').hidden=false;
 $('retry').hidden=false;$('hint').textContent=text;$('code').textContent='··· ···';status('未连接');
 $('retry').focus();
}
async function pair(){
 $('retry').hidden=true;$('hint').textContent='无需输入密码，确认后自动打开。';
 try{
 const result=await call('pair');
 if(!result.ready){$('code').textContent=result.code.slice(0,3)+' '+result.code.slice(3);status('等待确认');timer=setTimeout(pair,1700);return}
 const data=await call('catalog',false);
 items=data.items;verified=true;ack=0;
 $('home').hidden=false;$('join').hidden=true;status('已连接');render('all');poll();
 if(launch&&items.length){launch='';play(items[0])}
 }catch(e){linkLost('暂时无法连接，请确认电视服务仍在运行。')}
}
$('retry').onclick=pair;
$('leave').onclick=async()=>{try{await call('logout')}finally{linkLost('已断开此屏幕。')}};
function select(item){
 selected=item;$('title').textContent=item.title.replace(/\.[^.]+$/,'');
 $('detail').textContent=[item.group,fmt(item.size),item.pos>0?'已播放 '+stamp(item.pos):''].filter(Boolean).join('　·　');
 $('context').textContent=item.audio?'音乐':'家庭影院';
 $('play').textContent=item.pos>0?'▶ 继续播放':'▶ 播放';
 const art=$('cover');art.hidden=true;art.onload=()=>art.hidden=false;art.src='/media/'+item.id+'/poster.jpg';
}
function render(filter){
 mode=filter;
 for(const b of document.querySelectorAll('[data-mode]'))b.classList.toggle('active',b.dataset.mode===mode);
 filtered=items.filter(i=>mode==='watch'?i.pos>0:mode==='video'?!i.audio:mode==='music'?i.audio:true);
 $('heading').textContent=mode==='all'?'全部媒体':document.querySelector('[data-mode="'+mode+'"]').textContent;
 $('count').textContent=filtered.length+' 项';$('grid').textContent='';$('hero').hidden=!filtered.length;
 if(!filtered.length){$('count').textContent='暂无符合条件的媒体';return}
 select(filtered.find(i=>i.pos>0)||filtered[0]);
 for(const item of filtered){
  const b=document.createElement('button');b.className='tile';b.id='card'+item.id;
  const box=document.createElement('span');box.className='still';box.textContent=item.audio?'♫':'▷';
  const img=new Image();img.loading='lazy';img.alt='';img.onerror=()=>img.remove();img.src='/media/'+item.id+'/poster.jpg';box.append(img);
  const title=document.createElement('strong');title.textContent=item.title;
  const desc=document.createElement('small');desc.textContent=item.pos>0?'继续 · '+stamp(item.pos):fmt(item.size);
  b.append(box,title,desc);b.onfocus=()=>select(item);b.onmouseenter=()=>select(item);b.onclick=()=>play(item);
  $('grid').append(b);
 }
 $('play').focus({preventScroll:true});
}
document.querySelectorAll('[data-mode]').forEach(b=>b.onclick=()=>render(b.dataset.mode));
$('play').onclick=()=>play(selected);
function controls(){
 hud.hidden=false;clearTimeout(hideTimer);
 hideTimer=setTimeout(()=>{if(!v.paused&&!hud.contains(document.activeElement))hud.hidden=true},4000);
}
function remember(finished=false){
 const item=current;if(!item||!verified||v.readyState<1)return;
 const time=finished?0:v.currentTime;if(!Number.isFinite(time)||item.stale)return;
 item.pos=time;
 const last=pending.get(item)||Promise.resolve();
 const task=last.then(async()=>{
 if(item.stale)return;
 try{const result=await call('resume?id='+item.id+'&pos='+time+'&v='+item.version);item.version=result.version;}
 catch(e){if(e.status===409){item.stale=true;message('其他设备已更新进度，请刷新后继续。')} }
 });
 pending.set(item,task);
}
function clear(){if(stream){stream.destroy();stream=null}v.pause();v.removeAttribute('src');v.textContent='';v.load()}
function stop(save=true){
 if(save)remember();epoch++;current=null;playingPending=false;clear();theater.hidden=true;
 if(document.fullscreenElement)document.exitFullscreen().catch(()=>{});
 if(verified){render(mode);const b=selected&&$('card'+selected.id);if(b)b.focus()}
}
function option(el,label,value){el.add(new Option(label,String(value)))}
async function play(item,requested='auto'){
 if(!item)return;
 if(current)remember();
 const ticket=++epoch;current=null;clear();current=selected=item;playingPending=true;info=null;track=0;
 theater.hidden=false;controls();message('正在读取媒体…');$('now').textContent=item.title;
 $('audio').textContent='';$('quality').textContent='';$('subs').textContent='';
 option($('quality'),'原片','direct');option($('subs'),'无字幕',-1);
 let nextInfo=null;
 try{nextInfo=await call('media/'+item.id+'/info',false)}catch(e){nextInfo=null}
 if(ticket!==epoch)return;
 info=nextInfo;
 if(info&&!item.audio&&info.sizes.length){
  option($('quality'),'自动转码','auto');
  for(const size of info.sizes)option($('quality'),size+'p',size);
  info.audio.forEach((a,i)=>option($('audio'),a,i));
 }
 $('audio').hidden=$('audio').length<2;
 const subs=item.tracks.concat((info?info.subtitles:[]).map(t=>({name:t.name,src:'/media/'+item.id+'/sub-'+t.index+'.vtt',lang:'und'})));
 for(const [i,t] of subs.entries()){
 const el=document.createElement('track');el.kind='subtitles';el.label=t.name;el.srclang=t.lang;el.src=t.src;v.append(el);option($('subs'),t.name,i)
 }
 $('subs').hidden=!subs.length;
 const needs=info&&info.sizes.length&&(!/\.(webm|mp4|m4v)$/i.test(item.title)||!['h264','vp8','vp9','av1'].includes(info.codec));
 const available=[...$('quality').options].some(o=>o.value===requested);
 source(requested!=='auto'&&available?requested:needs?'auto':'direct',item.pos||0);
}
let hlsLoader;
function loadHls(){
 if(!hlsLoader)hlsLoader=new Promise((ok,fail)=>{const script=document.createElement('script');script.src='/hls.min.js';script.onload=ok;script.onerror=fail;document.head.append(script)});
 return hlsLoader;
}
async function source(choice,offset=0){
 if(!current)return;
 const ticket=++epoch;quality=choice;
 $('quality').value=choice;
 if(stream){stream.destroy();stream=null}
 v.onerror=null;playingPending=true;message(choice==='direct'?'正在打开原片…':'正在准备转码分段…');
 const prefix='/media/'+current.id+'/';
 const start=()=>{
 if(ticket!==epoch)return;
 if(offset>0&&Number.isFinite(v.duration)&&offset<v.duration-1)v.currentTime=offset;
 v.playbackRate=Number($('speed').value);
 v.play().catch(()=>{if(ticket===epoch)message('按确定键开始播放')});
 };
 v.onloadedmetadata=start;
 const fallback=()=>{
 if(ticket!==epoch)return;
 if(choice==='direct'&&info&&info.sizes.length)source('auto',offset);
 else message('播放失败，请选择其他画质或检查主机的转码状态。');
 };
 v.onerror=fallback;
 if(choice==='direct'){v.src=prefix+'file';v.load();return}
 const url=prefix+choice+'-'+track+'.m3u8';
 if(v.canPlayType('application/vnd.apple.mpegurl')){v.src=url;v.load();return}
 try{
 await loadHls();if(ticket!==epoch)return;
 if(!window.Hls||!Hls.isSupported())throw Error('HLS');
 stream=new Hls({enableWorker:false,maxBufferLength:22,backBufferLength:30,startPosition:offset||0});
 stream.on(Hls.Events.ERROR,(_,data)=>{if(data.fatal)fallback()});
 stream.loadSource(url);stream.attachMedia(v);
 }catch(e){fallback()}
}
function skip(step){
 const list=filtered.includes(current)?filtered:items;
 const item=list[list.indexOf(current)+step];if(item)play(item);else stop();
}
$('quality').onchange=e=>source(e.target.value,v.currentTime);
$('audio').onchange=e=>{track=+e.target.value;source(quality==='direct'?'auto':quality,v.currentTime)};
$('speed').onchange=e=>v.playbackRate=+e.target.value;
$('subs').onchange=e=>{for(let i=0;i<v.textTracks.length;i++)v.textTracks[i].mode=i===+e.target.value?'showing':'disabled'};
$('next').onclick=()=>skip(1);$('back').onclick=()=>stop();
$('full').onclick=()=>{if(document.fullscreenElement)document.exitFullscreen();else if(theater.requestFullscreen)theater.requestFullscreen();else if(v.webkitEnterFullscreen)v.webkitEnterFullscreen()};
$('cast').onclick=async()=>{try{if(v.webkitShowPlaybackTargetPicker)v.webkitShowPlaybackTargetPicker();else if(v.remote)await v.remote.prompt();else throw Error()}catch{message('此浏览器没有可用的接收器，请在主机的「电视与投屏」里选择设备。')}};
theater.onmousemove=controls;theater.ontouchstart=controls;
v.onplaying=()=>{playingPending=false;message('');controls();v.focus({preventScroll:true})};
v.onpause=()=>{if(!playingPending&&current){remember();controls()}};
v.onended=()=>{remember(true);current=null;const list=filtered.includes(selected)?filtered:items;const next=list[list.indexOf(selected)+1];if(next)play(next);else stop(false)};
setInterval(()=>{if(current&&!v.paused&&!playingPending)remember()},12000);
window.addEventListener('pagehide',()=>remember());
function operate(op,value){
 if(op==='open'){const item=items.find(it=>it.id===(typeof value==='number'?value:value.index));if(item)play(item,value.quality);return}
 if(!current)return;
 switch(op){
 case 'play':v.play().catch(()=>message('请先在电视上按确定键允许播放'));break;
 case 'pause':v.pause();break;
 case 'stop':stop();break;
 case 'next':skip(1);break;
 case 'prev':skip(-1);break;
 case 'seek':if(Number.isFinite(v.duration))v.currentTime=Math.max(0,Math.min(value,v.duration));break;
 case 'volume':v.volume=Math.min(1,Math.max(0,value));break;
 case 'quality':if([...$('quality').options].some(x=>x.value===value))source(value,v.currentTime);break;
 }}
async function poll(){
 if(!verified)return;
 try{
 const q=new URLSearchParams({ack,id:current?current.id:-1,playing:v.paused?0:1,pos:v.currentTime||0,duration:v.duration||0,quality});
 const r=await call('status?'+q);if(!verified)return;
 for(const cmd of r.commands){if(cmd.seq<=ack)continue;ack=cmd.seq;operate(cmd.op,cmd.value)}
 status('已连接');
 }catch(e){if(e.status===401||e.status===403){linkLost('主机已断开，重新连接需再次授权。');return}status('正在重连')}
 if(verified)timer=setTimeout(poll,850);
}
document.addEventListener('keydown',e=>{
 const k=e.key,a=document.activeElement;
 if(!theater.hidden){
 controls();
 if(['Backspace','Escape','BrowserBack','GoBack'].includes(k)||[461,10009].includes(e.keyCode)){e.preventDefault();stop();return}
 if(a.tagName==='SELECT')return;
 if(a.tagName==='BUTTON'&&k==='Enter')return;
 if(['ArrowLeft','ArrowRight'].includes(k)&&!hud.contains(a)){e.preventDefault();operate('seek',v.currentTime+(k==='ArrowLeft'?-10:10));return}
 if(['Enter',' ','MediaPlayPause'].includes(k)){e.preventDefault();operate(v.paused?'play':'pause');return}
 if(k==='ArrowUp'&&!hud.contains(a)){e.preventDefault();$('back').focus();return}
 if(k==='ArrowDown'&&hud.contains(a)){e.preventDefault();v.focus();return}
 }
 if(!k.startsWith('Arrow')||a.tagName==='SELECT')return;
 const options=[...document.querySelectorAll(theater.hidden?'main:not([hidden]) button,nav button':'#hud button,#hud select')].filter(b=>b.offsetWidth>0&&b!==a);
 const center=o=>{const r=o.getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2]};
 const [x,y]=center(a),vert=['ArrowUp','ArrowDown'].includes(k);
 let best=Infinity,target;
 for(const b of options){const [u,w]=center(b),d=(vert?w-y:u-x)*(['ArrowLeft','ArrowUp'].includes(k)?-1:1),cross=Math.abs(vert?u-x:w-y);
 if(d>6&&d+cross*2.4<best){best=d+cross*2.4;target=b}}
 if(target){e.preventDefault();target.focus();target.scrollIntoView({block:'nearest'})}
});
pair();
