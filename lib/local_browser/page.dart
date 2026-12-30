const localBrowserHtml = '''
<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>AutoShut · Local configuration</title><link rel="stylesheet" href="/style.css">
<script src="/app.js" defer></script></head><body><main>
<header><p class="eyebrow">AUTOSHUT / LOCAL ONLY</p><h1>Configure this computer.</h1>
<p>This page runs on this computer, not on the internet. It cannot arm monitoring or shut down the computer.</p></header>
<section id="pair-panel"><h2>Pair this browser</h2>
<label for="code">One-time code from the desktop app</label>
<input id="code" type="password" maxlength="32" autocomplete="off" spellcheck="false">
<button id="pair">Pair browser</button><p>Codes expire in two minutes. Refreshing this page requires a new desktop code.</p></section>
<section id="controls" hidden><h2>Desktop status</h2><p id="status">Loading status…</p>
<div class="actions"><button id="refresh">Refresh</button><button id="stop" class="quiet">Stop monitoring</button></div>
<h2>Idle shutdown configuration</h2><label for="idle">Idle limit (seconds, 1–3599)</label>
<input type="number" id="idle" min="1" max="3599" step="1"><button id="save-idle">Save idle limit</button>
<h2>Scheduled shutdown configuration</h2><label for="kind">Repeat</label>
<select id="kind"><option value="once">One time</option><option value="daily">Daily</option></select>
<label id="date-label" for="date">Date</label><input id="date" type="date">
<label for="time">Local time</label><input id="time" type="time">
<div class="actions"><button id="save-schedule">Save schedule</button><button id="clear" class="quiet">Clear schedule</button></div>
<p class="notice">Saved settings are not armed. Open AutoShut on your desktop and explicitly start monitoring or arm a schedule. Nothing happens automatically after restarting.</p>
</section><p role="status" id="message" aria-live="polite"></p>
<footer>Local configuration session · Revocable from AutoShut desktop</footer></main></body></html>
''';

const localBrowserCss = '''
:root{color-scheme:light dark;font-family:system-ui,sans-serif;background:#f5f4ef;color:#242527;--surface:#fffdf8;--accent:#365a4a;--line:#d2d3ca;--muted:#60645e}
*{box-sizing:border-box}body{margin:0}main{max-width:700px;margin:0 auto;padding:clamp(20px,4vw,48px)}
h1{font-size:clamp(28px,6vw,43px);letter-spacing:-.04em;margin:8px 0}h2{font-size:17px;margin:20px 0 10px}
p{line-height:1.6;color:var(--muted)}.eyebrow{font-size:12px;font-weight:700;letter-spacing:.15em;color:var(--accent)}
section{background:var(--surface);border:1px solid var(--line);padding:24px;margin-top:20px;border-radius:14px}
section[hidden]{display:none}label{display:block;font-size:14px;font-weight:600;margin:12px 0 6px}
input,select,button{font:inherit;padding:12px;border-radius:8px;border:1px solid var(--line);max-width:100%}
input,select{width:100%;background:var(--surface);color:inherit}
button{background:var(--accent);color:white;cursor:pointer;font-weight:600;margin-top:12px;border-color:var(--accent)}
button:disabled{opacity:.45;cursor:not-allowed}.quiet{background:transparent;color:var(--accent)}
.actions{display:flex;gap:12px;flex-wrap:wrap}button:focus-visible,input:focus-visible,select:focus-visible{outline:3px solid #a45b32;outline-offset:3px}
.notice{padding:12px;border-left:3px solid var(--accent);background:rgba(64,120,90,.08)}
footer{font-size:12px;color:var(--muted);padding-top:24px}#message{font-weight:600;min-height:28px}
@media(prefers-color-scheme:dark){:root{background:#202421;color:#f3f4ef;--surface:#292e2a;--accent:#a2d0b3;--line:#505a52;--muted:#c0c8c1}button{color:#182b20}.quiet{color:var(--accent)}}
@media(prefers-reduced-motion:reduce){*{scroll-behavior:auto!important}}
''';

const localBrowserJs = r'''
'use strict';
const $ = id => document.getElementById(id);
let token = null, working = false;
function message(text){$('message').textContent=String(text||'')}
function locked(){document.querySelectorAll('button').forEach(b=>b.disabled=working);if(!working&&!$('controls').hidden){$('stop').disabled=!state.armed||state.busy;for(const id of ['save-idle','save-schedule','clear'])$(id).disabled=state.armed||state.busy}}
let state={armed:false,busy:false};
async function request(path,body,authenticated=false){
 const headers={'Content-Type':'application/json'};
 if(authenticated)headers.Authorization='Bearer '+token;
 const response=await fetch(path,{method:'POST',headers,body:JSON.stringify(body),cache:'no-store',credentials:'omit',redirect:'error'});
 const data=await response.json();
 if(!response.ok){if(authenticated&&response.status===401){token=null;$('controls').hidden=true;$('pair-panel').hidden=false;}throw Error(data.error||'Local request failed.')}
 if(data.error)throw Error(data.error);return data;
}
function paint(data){
 state=data;
 $('status').textContent=data.armed?(data.remaining!=null?'Warning active · '+data.remaining+' seconds':data.scheduled?'Schedule armed locally':'Idle monitoring active'):'Monitoring is off';
 $('idle').value=data.idleLimit;
 if(data.schedule){const part=data.schedule.split(':');$('kind').value=part[0]==='daily'?'daily':'once';if(part[0]!=='daily'){const d=part[0].split('-');$('date').value=d[0]+'-'+d[1].padStart(2,'0')+'-'+d[2].padStart(2,'0');}$('time').value=part[1].padStart(2,'0')+':'+part[2].padStart(2,'0');}
 else{$('kind').value='once';$('date').value='';$('time').value='';}
 kindChanged();locked();
}
function kindChanged(){const hide=$('kind').value==='daily';$('date').hidden=hide;$('date-label').hidden=hide;}
$('kind').addEventListener('change',kindChanged);
async function action(command,value){
 if(working||!token)return;
 working=true;locked();
 try{const body={command};if(value!==undefined)body.value=value;paint(await request('/command',body,true));message(command==='status'?'Status updated.':command==='stop'?'Monitoring stopped.':'Configuration saved. Arm only from the desktop.');}
 catch(e){message(e.message)}finally{working=false;locked()}
}
$('pair').addEventListener('click',async()=>{
 if(working)return;working=true;locked();
 try{const code=$('code').value.trim();$('code').value='';const data=await request('/pair',{code}); token=data.token;
 paint(await request('/command',{command:'status'},true));$('pair-panel').hidden=true;$('controls').hidden=false;message('Paired with this computer.');}
 catch(e){token=null;message(e.message)}finally{working=false;locked()}
});
$('refresh').addEventListener('click',()=>action('status'));
$('stop').addEventListener('click',()=>action('stop'));
$('save-idle').addEventListener('click',()=>{const value=Number($('idle').value);if(!Number.isInteger(value)||value<1||value>3599)return message('Enter 1–3599 seconds.');action('setIdle',value)});
$('save-schedule').addEventListener('click',()=>{const t=$('time').value,d=$('date').value,k=$('kind').value;if(!t||(k==='once'&&!d))return message('Choose a valid local date and time.');const bits=t.split(':');const day=k==='daily'?'daily':d;action('setSchedule',day+':'+Number(bits[0])+':'+Number(bits[1]))});
$('clear').addEventListener('click',()=>action('clearSchedule'));
kindChanged();
''';
