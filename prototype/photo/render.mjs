// node render.mjs STAGE_DIR SCENE OUT.mp4 [t,t,...]  (times = stills instead of video)
import {spawn} from 'node:child_process';import http from 'node:http';import fs from 'node:fs';import path from 'node:path';
const [,,dir,scene,out,stills]=process.argv,FPS=30;
const srv=http.createServer((q,r)=>{const f=path.join(dir,path.basename(q.url));fs.readFile(f,(e,d)=>{if(e){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':f.endsWith('html')?'text/html':f.endsWith('json')?'application/json':'application/octet-stream'});r.end(d)})}).listen(0,'127.0.0.1');
await new Promise(r=>srv.on('listening',r));const prof=fs.mkdtempSync(path.join(dir,'../chrome-'));
const ch=spawn('chromium',['--headless=new','--remote-debugging-port=0','--user-data-dir='+prof,'--hide-scrollbars','--force-color-profile=srgb','about:blank'],{stdio:['ignore','ignore','pipe']});
const ws=await new Promise(r=>{let b='';ch.stderr.on('data',d=>{b+=d;const m=b.match(/ws:\/\/\S+/);if(m)r(m[0])})});
const port=new URL(ws).port,tab=(await(await fetch(`http://127.0.0.1:${port}/json`)).json()).find(t=>t.type=='page'),s=new WebSocket(tab.webSocketDebuggerUrl);await new Promise(r=>s.onopen=r);
let id=0;const wait=new Map;s.onmessage=m=>{const d=JSON.parse(m.data);if(wait.has(d.id)){wait.get(d.id)(d);wait.delete(d.id)}};
const send=(method,params={})=>new Promise(r=>{wait.set(++id,r);s.send(JSON.stringify({id,method,params}))});
const ev=async e=>{const r=await send('Runtime.evaluate',{expression:e,awaitPromise:true,returnByValue:true});if(r.result.exceptionDetails)throw Error(JSON.stringify(r.result.exceptionDetails).slice(0,900));return r.result.result.value};
await send('Emulation.setDeviceMetricsOverride',{width:1080,height:1920,deviceScaleFactor:1,mobile:false});await send('Page.enable');await send('Page.navigate',{url:`http://127.0.0.1:${srv.address().port}/stage.html`});await new Promise(r=>setTimeout(r,900));
const dur=await ev(`load('${scene}')`);const shot=async t=>{await ev(`render(${t})`);return Buffer.from((await send('Page.captureScreenshot',{format:'jpeg',quality:94})).result.data,'base64')};
console.log(scene,'seconds',dur.toFixed(2),await ev('JSON.stringify({marks:S.marks,fin:S.fin,rev:S.rev,fu0:S.fu0,rev2:S.rev2,add:S.add})'));
if(stills){for(const t of stills.split(','))fs.writeFileSync(`${out}-${t}.jpg`,await shot(+t))}
else{const ff=spawn('ffmpeg',['-v','error','-y','-f','image2pipe','-framerate',FPS,'-c:v','mjpeg','-i','-','-c:v','libx264','-crf','17','-preset','medium','-pix_fmt','yuv420p',out],{stdio:['pipe','inherit','inherit']});for(let i=0;i<dur*FPS;i++)if(!ff.stdin.write(await shot(i/FPS)))await new Promise(r=>ff.stdin.once('drain',r));ff.stdin.end();await new Promise(r=>ff.on('close',r))}
s.close();ch.kill();srv.close();process.exit(0);
