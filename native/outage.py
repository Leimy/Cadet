"""Make a standalone interactive report from native/outage.sh's SQLite ledger."""
import json
from pathlib import Path
import sqlite3
import sys

if len(sys.argv) != 2:
    raise SystemExit("Usage: python3 native/outage.py PATH/data/sponsors.sqlite > outage.html")
db = sqlite3.connect(Path(sys.argv[1]).resolve().as_uri() + "?mode=ro", uri=True)
db.row_factory = sqlite3.Row
cases = []
for name, title in [("case9", "CPU powered off"), ("case7", "Delayed read"),
                    ("case8", "Late reply"), ("case6", "Lost first turn"),
                    ("case10", "Budget exhausted")]:
    row = db.execute("""
        SELECT a.id, a.hz, a.total, a.grant_ns, a.charge_ns, r.asid, f.*
        FROM attempts a JOIN native_runs r ON r.attempt=a.id
        JOIN native_fences f ON f.attempt=a.id WHERE a.space=?
    """, ("@" + name,)).fetchone()
    if not row:
        raise SystemExit("Missing recovery receipt for " + name)
    turns = db.execute("""
        SELECT s.cpu, s.started, s.finished, c.generation
        FROM native_slices s JOIN native_claims c USING(attempt,seq)
        WHERE s.attempt=? ORDER BY s.seq
    """, (row["id"],)).fetchall()
    hz, seq = row["hz"], row["seq"]
    cap = left = row["grant_ns"] * hz // 10**9
    spans = []
    zero = min(row["started"], turns[0]["started"])
    for n, (cpu, start, end, gen) in enumerate(turns):
        if n == seq:
            if left != row["credit"] or start < row["fenced"] or gen != row["generation"]+1:
                raise SystemExit("Invalid handoff")
            spans.append(["lost", row["cpu"], row["started"]-zero, row["fenced"]-zero,
                          row["generation"], 0])
        cost = min(left, end-start)
        left -= cost
        spans.append(["before" if n < seq else "after", cpu, start-zero, end-zero, gen, cost])
    if ((cap-left)*10**9 + hz-1)//hz != row["charge_ns"]:
        raise SystemExit("Ledger disagrees with measured intervals")
    cases.append(dict(title=title, hz=hz, spans=spans, answer=row["total"], credit=row["credit"],
                      cap=row["grant_ns"], charge=row["charge_ns"], asid=row["asid"],
                      lost=row["cpu"], resumed=turns[seq]["cpu"], retired=bool(row["retired"])))
db.close()
print("""<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Cadet · Recovering a running clerk</title>
<style>
*{box-sizing:border-box}body{background:#f3f5f6;color:#162e41;font:16px/1.5 system-ui;margin:0}
main{max-width:1060px;margin:auto;padding:4vw}h1{font-size:clamp(2rem,4vw,3.2rem);line-height:1.1;letter-spacing:-.045em;margin:.35em 0}
small{color:#006151;font:bold 13px ui-monospace,monospace;letter-spacing:.09em}p{color:#486174}
section{padding:18px 22px;border:1px solid #d9e0e4;border-radius:12px;background:white;margin:14px 0}
header,footer{display:flex;gap:10px 22px;flex-wrap:wrap;align-items:baseline;justify-content:space-between}
h2{font-size:18px;margin:0}footer{font-size:14px;font-variant-numeric:tabular-nums;color:#3c586a}
.strip{position:relative;height:42px;background:repeating-linear-gradient(90deg,#edf2f5 0 calc(10% - 1px),#d5e2e9 calc(10% - 1px) 10%);margin:12px 0}
button{position:absolute;inset-block:0;min-width:2px;border:0;border-radius:3px;padding:0;box-shadow:inset 0 0 0 .6px white;cursor:pointer;color:white;font-weight:bold}
button:hover,button:focus-visible,button[aria-pressed=true]{outline:3px solid #142b3b;z-index:1}
.before{background:#26558b}.after{background:#057560}.lost{background:repeating-linear-gradient(135deg,#a3383a 0 5px,#822d3c 5px 10px)}
output{display:block;margin-top:14px;font-size:14px;font-variant-numeric:tabular-nums;min-height:1.5em}
</style><main><small>CADET / KEEL · FOUR VIRTUAL CPUS</small>
<h1>Recovering a running clerk</h1>
<p>Each row starts at the clerk’s first dispatch. Blue turns reached a checkpoint. Red stripes mark the abandoned interval. Green turns ran after recovery. Select a block to inspect its CPU and charge.</p>
<div id="cases"></div>
<p id="scale"></p><p>The unbilled interval runs from dispatch to revocation. Its duration includes waiting. The guest cannot measure how much work the missing CPU actually did. Each sponsor pays only for committed turns, capped at its grant.</p>
</main><script>""")
print("const cases =", json.dumps(cases), ";")
print("""
const max=Math.ceil(Math.max(...cases.map(c=>c.spans.at(-1)[3]*1000/c.hz))/20)*20;
document.querySelector('#scale').textContent='All rows share a scale of 0 to '+max+' ms. Numbers inside blocks identify CPUs.';
for(const c of cases){
 const ms=t=>(t*1000/c.hz).toFixed(3);
 const section=document.createElement('section');
 const header=document.createElement('header'),title=document.createElement('h2'),amount=document.createElement('strong');
 title.textContent=c.title+' · CPU '+c.lost+' → CPU '+c.resumed;
 amount.textContent=(c.charge/1e6).toFixed(3)+' of '+c.cap/1e6+' ms billed · '+(c.answer===null?'No result':'Total '+c.answer);
 header.append(title,amount);
 const strip=document.createElement('div'),footer=document.createElement('footer'),detail=document.createElement('output');
 strip.className='strip';
 footer.textContent=ms(c.credit)+' ms left at takeover · ASID '+c.asid+' · old memory '+(c.retired?'released':'quarantined')+' at settlement';
 section.append(header,strip,footer,detail);
 document.querySelector('#cases').append(section);
 let selected;
 for(const [kind,cpu,a,b,generation,ticks] of c.spans){
  const bar=document.createElement('button');
  bar.className=kind;
  const w=100000*(b-a)/c.hz/max;
  bar.style.width=w+'%';bar.style.left=100000*a/c.hz/max+'%';
  if(w>3)bar.textContent=cpu;
  bar.title='Generation '+generation+' · CPU '+cpu+' · '+ms(a)+'–'+ms(b)+' ms · '+ticks.toLocaleString()+' ticks billed';
  bar.setAttribute('aria-label',bar.title);
  bar.onclick=()=>{
   if(selected)selected.setAttribute('aria-pressed','false');
   selected=bar;bar.setAttribute('aria-pressed','true');detail.textContent=bar.title;
  };
  strip.append(bar);
  if(kind==='lost')bar.onclick();
 }
}
</script></html>""")
