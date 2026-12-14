"""Evaluate synthetic phrases only. See Tests/Scoring.md before running."""
import json, math, re, statistics, sys
from pathlib import Path

def words(text):
    return re.findall(r"[^\W_]+",text.casefold())

def normalized(text):
    expanded = re.sub(r'\$(\d+)\b',r'\1 dollars',text)
    numbers = dict(zip('three five six seven nine ten twelve fifteen twenty thirty forty'.split(),
                       '3 5 6 7 9 10 12 15 20 30 40'.split()))
    return [numbers.get(w,w) for w in words(expanded)]

def distance(a,b):
    row=list(range(len(b)+1))
    for i,x in enumerate(a,1):
        last,row=row,[i]
        for j,y in enumerate(b,1):
            row.append(min(last[j]+1,row[-1]+1,last[j-1]+int(x!=y)))
    return row[-1]

def summarize(a):
    return dict(p50=round(statistics.median(a),2),p95=round(sorted(a)[math.ceil(.95*len(a))-1],2),max=round(max(a),2))

def score(log):
    corpus=[line.split('\t') for line in Path("Tests/Phrases.tsv").read_text().splitlines()]
    trials=[json.loads(line[6:]) for line in Path(log).read_text().splitlines() if line.startswith('TRIAL ')]
    if len(corpus)!=50 or [r['n'] for r in trials]!=list(range(51)):
        raise ValueError('Expected a cold trial followed by 50 ordered warm results')
    errors=length=usable=exact=punct=0
    entities={'numbers':[0,0],'names_acronyms':[0,0]}
    for i,((ref,tags),r) in enumerate(zip(corpus,trials[1:]),1):
        text=r['raw']
        a,b=words(ref),words(text)
        errors+=distance(a,b)
        length+=len(a)
        exact+=a==b
        punct+=re.findall(r'[.,!?]',ref)==re.findall(r'[.,!?]',text)
        if normalized(ref)==normalized(text):
            usable+=1
        else:
            print('REVIEW',i,ref,'->',text)
        if tags!='-':
            pair=entities['numbers' if 21<=i<=30 else 'names_acronyms']
            remaining=iter(b)
            pair[0]+=all(word in remaining for word in words(tags))
            pair[1]+=1
    out=dict(cold=trials[0],warm_ms={key:summarize([r[key] for r in trials[1:]]) for key in ('total','recognize','insert')},
             usable=usable,exact=exact,errors=errors,words=length,wer=errors/length,entities=entities,punctuation=punct)
    print(json.dumps(out,indent=2))
    if usable<45 or out['warm_ms']['total']['p95']>2000:
        sys.exit(1)

if __name__=='__main__': score(sys.argv[1])
