"""Mux speech and a soft shutter tick. python mix.py WORK SCENE OUT"""
import json,subprocess,sys
from pathlib import Path
w,name,out=Path(sys.argv[1]),sys.argv[2],sys.argv[3]
s=json.loads((w/'scenes.json').read_text())[name]; T0=1.3
C={'plate':(1.1,3.6),'label':(1.9,4.4),'quiet':(1.6,3.2)}[name]
fu=s['end']+C[0]+s['final_s']+s['nutrition_s']+C[1]+.35
src=['-i',str(w/f'{name}-silent.mp4'),'-i',str(w/f'{name}.wav')]; f=[f"[1:a]aresample=48000,adelay={int(T0*1000)}[a0]"]; mixin='[a0]'; n=1
if 'follow' in s: src+=['-i',str(w/f'{name}2.wav')]; f.append(f"[2:a]aresample=48000,adelay={int((T0+fu)*1000)}[a1]"); mixin+='[a1]'; n=2
for i,t in enumerate(s['marks'].values()):
    f.append(f"anoisesrc=d=0.035:c=pink:a=0.35:r=48000,highpass=f=1800,afade=t=out:d=0.035,adelay={int((t+T0)*1000)}[t{i}]"); mixin+=f'[t{i}]'; n+=1
f.append(f"{mixin}amix=inputs={n}:normalize=0:duration=longest,apad,loudnorm=I=-17[a]")
subprocess.run(['ffmpeg','-v','error','-y',*src,'-filter_complex',';'.join(f),'-map','0:v','-map','[a]','-c:v','copy','-c:a','aac','-b:a','160k','-ar','48000','-shortest','-movflags','+faststart',out],check=True)
