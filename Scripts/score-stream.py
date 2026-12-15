"""Score only synthetic long takes using the same fixed words as qualification."""
from pathlib import Path
from score import words,normalized,distance
# Use true edit distance. Repeated calibration phrases defeat greedy anchors.
def align(a,b):
    old=list(range(len(b)+1))
    path=[bytearray([2])*(len(b)+1)]
    for i,u in enumerate(a,1):
        row=[i]
        choices=bytearray([1])
        for j,v in enumerate(b,1):
            diagonal,drop,add=old[j-1]+(u!=v),old[j]+1,row[-1]+1
            best=min(diagonal,drop,add)
            choices.append(0 if diagonal==best else 1 if drop==best else 2)
            row.append(best)
        path.append(choices)
        old=row
    i,j=len(a),len(b)
    edits=[]
    while i or j:
        op=path[i][j]
        if op==0 and a[i-1]==b[j-1]: i-=1;j-=1;continue
        if not edits or edits[-1][0:2]!=[i,j]: edits.append([i,j,[],[]])
        if op in (0,1): i-=1;edits[-1][2].insert(0,a[i])
        if op in (0,2): j-=1;edits[-1][3].insert(0,b[j])
        edits[-1][0:2]=[i,j]
    print("Normalized word distance",old[-1])
    return [(x,y) for _,_,x,y in edits[::-1]]
import sys
lines=[x.split('\t')[0] for x in Path('Tests/Phrases.tsv').read_text().splitlines()]
failed = []
for log in sys.argv[1:]:
    text=Path(log).read_text().splitlines()
    length=600 if any('3600.0 seconds' in x for x in text) else 35
    reference=' '.join((lines*12)[:length])
    for tag in ['BASELINE ','STREAM ']:
        output=next((x[len(tag):] for x in text if x.startswith(tag)),None)
        if output is None:
            if tag == "STREAM ": failed.append((log,"missing stream"))
            continue
        a,b=normalized(reference),normalized(output)
        # Aggregate WER can hide a reversal such as can vs can't.
        if tag == "STREAM ":
            for phrase in ("do not delete the original document", "do not send the message",
                           "our team can work offline all afternoon"):
                def occurrences(values):
                    return (" "+" ".join(values)+" ").count(" "+phrase+" ")
                if occurrences(a)!=occurrences(b):
                    failed.append((log,phrase,occurrences(a),occurrences(b)))
        diffs=align(a,b)
        print(Path(log).name,tag,'normalized reference',len(a),'output',len(b),'diff spans',len(diffs),'largest missing span',max([0]+[len(x) for x,y in diffs]))
        if length<600:
            print('Raw word distance',distance(words(reference),words(output)),'/',len(words(reference)))
        for x,y in diffs[:8]: print(' '.join(x[:18]),'->',' '.join(y[:18]))
if failed:
    raise SystemExit("Check critical speech before delivery " + str(failed))
print("PASS · critical positive and negative statements preserved in streamed fixtures")
