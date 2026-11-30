"""Fit the experimental classifier on the chapter 9 training and validation dates."""
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

import numpy as np

root=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/"bridge"))
from dense_market import WINDOW, THRESHOLD, features, MODEL

def stamp(text):
    return int(datetime.fromisoformat(text).replace(tzinfo=timezone.utc).timestamp()*1000)

def train():
    rows=json.loads((root/"practica/velas_btcusdt_originales.json").read_text())
    x,y,dates=[],[],[]
    for i in range(WINDOW-1,len(rows)-1):
        date=rows[i+1][0]
        if date>stamp("2025-08-13"):
            break
        ret=float(rows[i+1][4])/float(rows[i][4])-1
        x.append(features(rows[i-WINDOW+1:i+1]))
        y.append(0 if ret>THRESHOLD else 2 if ret < -THRESHOLD else 1)
        dates.append(date)
    tr=np.array(dates)<=stamp("2024-08-20")
    x=np.array(x)
    y=np.array(y)
    mean=x[tr].mean(axis=0)
    scale=x[tr].std(axis=0)
    x=(x-mean)/scale
    rng=np.random.default_rng(42)
    weights=[rng.normal(0,(2/a)**.5,size=(a,b)) for a,b in ((6,16),(16,8),(8,3))]
    biases=[np.zeros(w.shape[1]) for w in weights]
    params=[*weights,*biases]
    m=[np.zeros_like(p) for p in params]
    v=[np.zeros_like(p) for p in params]
    train_idx=np.flatnonzero(tr)
    def forward(batch):
        states=[batch]
        for w,b in zip(weights[:2],biases[:2]):
            states.append(np.maximum(states[-1]@w+b,0))
        logits=states[-1]@weights[-1]+biases[-1]
        exp=np.exp(logits-logits.max(axis=1,keepdims=True))
        return states, exp/exp.sum(axis=1,keepdims=True)
    step=0
    epochs=1000
    for _ in range(epochs):
        shuffled=rng.permutation(train_idx)
        for start in range(0,len(shuffled),64):
            batch=shuffled[start:start+64]
            states,p=forward(x[batch])
            p[np.arange(len(batch)),y[batch]]-=1
            delta=p/len(batch)
            dw,db=[None]*3,[None]*3
            for layer in (2,1,0):
                dw[layer]=states[layer].T@delta+0.001*weights[layer]
                db[layer]=delta.sum(axis=0)
                if layer:
                    delta=(delta@weights[layer].T)*(states[layer]>0)
            step+=1
            for i,(param,g) in enumerate(zip(params,dw+db)):
                m[i]=.9*m[i]+.1*g
                v[i]=.999*v[i]+.001*g*g
                param-=.001*(m[i]/(1-.9**step))/(np.sqrt(v[i]/(1-.999**step))+1e-8)
    pred=forward(x[~tr])[1].argmax(axis=1)
    actual=y[~tr]
    majority=np.bincount(y[tr],minlength=3).argmax()
    validation=dict(samples=len(actual),accuracy=float(np.mean(pred==actual)),
                    baseline=float(np.mean(actual==majority)),training_samples=int(tr.sum()),
                    until="2025-08-14 UTC (cierre del objetivo)")
    MODEL.write_text(json.dumps(dict(mean=mean.tolist(),scale=scale.tolist(),
        weights=[w.T.tolist() for w in weights],biases=[b.tolist() for b in biases],
        epochs=epochs,validation=validation),indent=2)+"\n")
    print(validation)

if __name__=="__main__":
    train()
