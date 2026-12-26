import sys,json,os,subprocess,time
from pathlib import Path
import numpy as np
X=Path('/home/zav/carry-the-calories/backend/experiments'); sys.path.insert(0,str(X)); W=Path(__file__).parent
import photo as P, soundfile as sf
from kokoro_onnx import Kokoro
os.environ["OPENROUTER_API_KEY"]=subprocess.check_output("secret-tool lookup service openrouter project carry-the-calories".split(),text=True)
k=Kokoro(str(W/'tts/kokoro-v1.0.onnx'),str(W/'tts/voices-v1.0.bin'))
# segments: (gap before, text) ; "shown|spoken" ; {N} = shutter after the previous word
S={
'plate':dict(photos=['c2'],segs=[(1.5,"Okay, so for dinner I had this plate {1}"),(.25,"it's 210|two-hundred-and-ten grams of chicken thigh, 140|a-hundred-and-forty grams of the lentil rice, and then the veggies."),(.35,"I only ate half of the potatoes though.")]),
'label':dict(photos=['3075541071595','c3'],segs=[(1.5,"So I had two of these tortillas {1}"),(.3,"with 120|a-hundred-and-twenty grams of chicken in them."),(.6,"And then everything on this plate {2}"),(.3,"except the drumstick, my dad ate that.")]),
'quiet':dict(photos=['c1'],segs=[(2.6,"{1}")],follow=[(.7,"The chicken was 160|a-hundred-and-sixty grams, and there's a tablespoon of butter on the rice.")]),
}
def speak(segs):
    wav=[];t=0;words=[];marks={}
    for gap,text in segs:
        wav.append(np.zeros(int(gap*24000)));t+=gap
        toks=text.split();say=' '.join(w.split('|')[-1].replace('-',' ') if '|' in w else w for w in toks if w[0]!='{')
        if say:
            a,sr=k.create(say,voice='am_michael',speed=1.06,lang='en-us')
            on=np.where(abs(a)>.01)[0];a=a[max(0,on[0]-600):on[-1]+1800];d=len(a)/sr
            w8=[len(w.split('|')[-1])+1.6+(3 if w[-1] in ',.' else 0) for w in toks if w[0]!='{'];tot=sum(w8)
        else: a=np.zeros(0);d=0;w8=[];tot=1
        c=0;i=0
        for w in toks:
            if w[0]=='{': marks[int(w[1])]=t+d*c/tot-.05 if say else t; words.append([round(marks[int(w[1])],3),f"[photo {w[1]}]"]);continue
            words.append([round(t+d*(c+w8[i]*.75)/tot,3),w.split('|')[0]]);c+=w8[i];i+=1
        wav.append(a);t+=d
    return np.concatenate(wav),words,marks,t
def pic(n):
    p=W/'stock'/f'{n}.jpg'
    if not p.exists(): p=W/'off'/f'{n}.jpg'
    import base64
    return "data:image/jpeg;base64,"+base64.b64encode(subprocess.check_output(["magick",p,"-auto-orient","-resize","1024x1024>","-quality","80","jpg:-"])).decode()
EX=P.PROMPT if hasattr(P,'PROMPT') else (P.SRC/'extract.txt').read_text()
LIVE=EX+(X.parent/'src/photo_live.txt').read_text(); LOOK=(X.parent/'src/look.txt').read_text()
def data(t,**kw): return json.dumps({"catalog":[],"recipe_mode":False,"transcript":t,"today":"2026-12-25","selected_day":"2026-12-25",**kw})
out={}
for name,s in S.items():
    wav,words,marks,end=speak(s['segs']);sf.write(W/f'{name}.wav',wav,24000)
    imgs=[pic(p) for p in s['photos']]; notes={};ev=[];cost=0
    for n,t in marks.items():
        r,sec,c=P.call(P.LUNA,"none",LOOK,"photo",[imgs[n-1]]);cost+=c;notes[n]=(t+sec,r);ev.append([round(t+sec,2),'look',n,r,round(sec,2)])
    t=words[0][0]+1.5;last=''
    while t<end+.3 and name!='quiet':
        txt=' '.join(w for a,w in words if a<=t)
        have=[notes[n][1] if notes[n][0]<=t else [] for n in sorted(marks) if marks[n]<=t]
        if txt!=last:
            last=txt
            try:
                r,sec,c=P.call(P.LUNA,"none",LIVE,json.dumps({"photos":have,"complete_new_transcript":txt}));cost+=c;ev.append([round(t+sec,2),'rows',round(t,2),r,round(sec,2)])
            except Exception as e: print(name,'live',e)
        t+=1.5
    full=' '.join(w for _,w in words)
    foods,a,c=P.call(P.TERRA,"low",P.RULES+P.PHOTO,data(full),imgs);cost+=c
    rows,b,c=P.nutrition(foods);cost+=c
    o=dict(photos=s['photos'],words=words,marks=marks,end=round(end,2),events=sorted(ev,key=lambda e:e[0]),final_s=round(a,2),nutrition_s=round(b,2),foods=foods,rows=rows,cost=cost)
    if 'follow' in s:
        w2,wo,_,e2=speak(s['follow']);sf.write(W/f'{name}2.wav',w2,24000)
        draft=[{"name":P_label,"calories":r[3],"protein":r[4],"grams":r[1] if r[2]=='g' else None} for r in rows for P_label in [f"{r[0]} · {r[1]} {r[2]}"]]
        r,sec,c=P.call(P.TERRA,"low",P.RULES.split('In this mode, BEFORE')[0]+(P.SRC/'correct.txt').read_text(),data(' '.join(w for _,w in wo),draft=draft))
        new=[f for f in r if f.get('kind')=='food'];nr,ns,c2=P.nutrition(new) if new else ([],0,0)
        o['follow']=dict(words=wo,end=round(e2,2),actions=r,rows=nr,seconds=round(sec+ns,2));o['cost']+=c+c2
    out[name]=o;print(json.dumps(o,indent=None),'\n')
(W/'scenes.json').write_text(json.dumps(out,indent=1))
