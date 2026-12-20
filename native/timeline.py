"""Render the first eight requests from the native eight, policy or deadline examples. No live guest needed."""
import json
from pathlib import Path
import sqlite3
import sys

if len(sys.argv) != 2:
    raise SystemExit("Usage: python3 native/timeline.py PATH/sponsors.sqlite > eight.html")

db = sqlite3.connect(Path(sys.argv[1]).resolve().as_uri() + "?mode=ro", uri=True)
runs = db.execute("""
    SELECT a.id, r.boot, a.hz, a.grant_ns, a.charge_ns, a.total, r.asid, a.sponsor
    FROM attempts a JOIN native_runs r ON r.attempt=a.id
    WHERE a.space GLOB '@job[1-8]' AND a.state='published'
    ORDER BY a.space
""").fetchall()
if len(runs) != 8 or len({(r[1], r[2]) for r in runs}) != 1:
    raise SystemExit("Expected eight published job1..job8 receipts from the same boot")

# Pre-scheduler ledgers have no policy tables. Their traces are still valid.
policies = {}
if db.execute("SELECT 1 FROM sqlite_master WHERE name='slice_policies'").fetchone():
    for epoch, at, live, payer, calls, charge, source in db.execute("""
        SELECT r.attempt,r.activated,r.live,a.sponsor,r.calls,a.charge_ns,p.source
        FROM policy_runs r JOIN attempts a ON a.id=r.attempt JOIN programs p USING(space,revision)
        WHERE r.boot=? ORDER BY r.activated
    """, (runs[0][1],)):
        offset = 4 + int.from_bytes(source[:4], "little")
        name = source[offset:].decode().split()[0]
        policies[epoch] = dict(epoch=epoch, at=at, live=live, sponsor=payer, name=name,
                               calls=calls, charge=charge)
# Installation can precede activation by many turns. A promoted standby
# takes over at the failure observation, including after the REPL exits.
if db.execute("SELECT 1 FROM sqlite_master WHERE name='policy_stops'").fetchone():
    for epoch, successor, at, elapsed, limit, status in db.execute("""
        SELECT f.attempt,f.successor,f.failed_at,f.last_ticks,p.units,r.status
        FROM policy_stops f JOIN policy_runs r USING(attempt)
        JOIN attempts a ON a.id=f.attempt JOIN programs p USING(space,revision)
        WHERE r.boot=?
    """, (runs[0][1],)):
        policies[epoch].update(stop=status, elapsed=elapsed, limit=limit)
        if successor in policies:
            policies[successor].update(at=at, promoted=True)
jobs = []
for attempt, boot, hz, cap, charge, total, asid, sponsor in runs:
    slices = db.execute("""
        SELECT cpu,started,finished FROM native_slices WHERE attempt=? ORDER BY seq
    """, (attempt,)).fetchall()
    ticks = sum(b - a for _, a, b in slices)
    if not slices or (ticks * 10**9 + hz - 1) // hz != charge:
        raise SystemExit("Slice log and ledger disagree")
    wait = (slices[-1][2] - slices[0][1] - ticks) * 1000 / hz
    issued = [0] * len(slices)
    if policies:
        for seq, epoch in db.execute("SELECT seq,policy FROM slice_policies WHERE attempt=?", (attempt,)):
            issued[seq] = epoch
    jobs.append(dict(issued=issued, sponsor=sponsor, asid=asid, answer=total, slices=slices,
                     cap=cap / 10**6, bill=charge / 10**6, wait=wait))
db.close()
used = {p for job in jobs for p in job["issued"]}
policies = sorted((p for epoch, p in policies.items() if epoch in used), key=lambda p: p["at"])
for p in policies:
    if p.get("promoted"):
        p["live"] = sum(j["slices"][0][1] <= p["at"] < j["slices"][-1][2] for j in jobs)
print("""<!DOCTYPE html>
<html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Cadet · Eight clerks on four CPUs</title>
<style>
*{box-sizing:border-box}
body{font:16px/1.5 system-ui,sans-serif;background:#f3f5f6;color:#142635;margin:0}
main{margin:auto;max-width:1140px;padding:4vw 3vw}
h1{font-size:clamp(1.8rem,4vw,3rem);line-height:1.12;letter-spacing:-.04em;margin:10px 0}
p{margin:8px 0 16px;color:#466072}
small,th{font:600 12px ui-monospace,monospace;letter-spacing:.07em;text-transform:uppercase}
small{color:#007867}
section{background:white;padding:22px;border-radius:13px;border:1px solid #dae3e7;overflow:auto}
#chart{min-width:650px}
.lane,.axis{display:grid;grid-template-columns:64px 1fr;align-items:center;margin-bottom:6px}
.track{position:relative;height:44px;background:#eef3f5}
.axis .track{height:22px;background:transparent}
.axis span{position:absolute;font-size:12px;color:#466072}
.bar{position:absolute;inset-block:0;display:grid;place-items:center;box-shadow:inset 0 0 0 .6px white;
color:white;font-weight:650;overflow:hidden;cursor:pointer;border-radius:4px}
#policies{display:flex;gap:16px;flex-wrap:wrap;align-items:center}
#policies span{padding-left:10px;border-left:5px solid}
#policies strong{display:block}
.marker{pointer-events:none;position:absolute;inset-block:-3px;z-index:1;border-left:2px dashed #142635;
box-shadow:1px 0 white,-1px 0 white}
#info{min-height:3em;color:#294961}
table{border-collapse:collapse;text-align:right;font-variant-numeric:tabular-nums;width:100%;white-space:nowrap}
td,th{padding:8px 10px;border-bottom:1px solid #e0e6eb}
th{color:#5b6c7e}
td:first-child,th:first-child{text-align:left}
button{background:none;border:1px solid #c9d7de;border-radius:6px;padding:6px 10px;
font:inherit;font-weight:600;cursor:pointer;color:inherit}
button[aria-pressed=true]{background:#172f42;color:white}
td b{display:inline-block;padding:1px 7px;margin-right:9px;color:white;border-radius:4px}
tr.active{background:#eef5f7}
</style>
<main><small>Cadet &nbsp; / &nbsp; Keel &nbsp; / &nbsp; guest execution</small>
<h1>Eight clerks on four CPUs</h1>
<p>Each block is one measured turn. Pick a sponsor to follow its clerk across CPUs.</p>
<section><div id="policies"></div><div id="chart"></div>
<p id="info" aria-live="polite"></p>
<table><thead><tr><th>Sponsor</th><th>ASID</th><th>Turns</th><th>Cap</th><th>Billed</th>
<th>Off CPU</th><th>Total</th></tr></thead><tbody></tbody></table></section>
<p>Times are in milliseconds from the first dispatch. Off CPU counts gaps between turns.
The guest clock can keep ticking during host delays. Totals come from the eight private forks.</p>
</main><script>""")
print("const policies =", json.dumps(policies).replace("<", "\\u003c"), ";")
print("const hz =", hz, ", jobs =", json.dumps(jobs).replace("<", "\\u003c"), ";")
print("""
const colors=['#036980','#97411c','#6044a5','#086344','#a7326d','#2758b5','#825800','#475569'];
const start=Math.min(...jobs.map(j=>j.slices[0][1]));
const duration=Math.max(...jobs.map(j=>j.slices.at(-1)[2]))-start;
const ms=t=>((t-start)*1000/hz).toFixed(2);
const chart=document.querySelector('#chart'), info=document.querySelector('#info');
const rows=[],bars=[],buttons=[];
const lanes=Array.from({length:4},(_,cpu)=>{
  const lane=document.createElement('div');lane.className='lane';
  lane.innerHTML='<strong>CPU '+cpu+'</strong><div class="track"></div>';
  chart.append(lane);return lane.lastChild;
});
const axis=document.createElement('div');axis.className='axis';
axis.innerHTML='<small>ms</small><div class="track"></div>';chart.append(axis);
for(let t=0;t<duration*1000/hz-5;t+=20){
 const tick=document.createElement('span');tick.style.left=t*hz/10/duration+'%';
 tick.textContent=t;axis.lastChild.append(tick);
}
const byId=new Map(policies.map((p,i)=>[p.epoch,{...p,color:colors[(i*3+2)%8]}]));
const panel=document.querySelector('#policies');
if(byId.size){
 panel.style.marginBottom='22px';
 const toggle=document.createElement('button');
 toggle.textContent='Color by scheduler';
 toggle.setAttribute('aria-pressed','false');
 toggle.onclick=()=>{
  const on=toggle.getAttribute('aria-pressed')==='false';
  toggle.setAttribute('aria-pressed',on);
  for(const [bar,i,policy] of bars)
   bar.style.background=on?(policy?.color||'#646b75'):colors[i];
 };
 panel.append(toggle);
 for(const p of byId.values()){
  const card=document.createElement('span'),head=document.createElement('strong');
  card.style.borderColor=p.color;
  const during=p.at>start&&p.at<start+duration;
  const action=p.promoted?'backup took over at ':'';
  head.textContent=p.name+' · '+(during?action+ms(p.at)+' ms · '+p.live+' live':'at first dispatch');
  card.append(head,p.sponsor+' · '+(p.charge==null?'grant held':p.calls+' calls · '+p.charge.toLocaleString()+' ns'));
  if(p.stop==='deadline'){
   const detail=document.createElement('div');
   detail.textContent=p.limit+' ms deadline · last call '+(p.elapsed*1000/hz).toFixed(6)+' ms';
   card.append(detail);
  }
  panel.append(card);
  if(during) for(const lane of lanes){
   const marker=document.createElement('div');marker.className='marker';
   marker.style.left=100*(p.at-start)/duration+'%';lane.append(marker);
  }
 }
}
let selected=-1;
function select(i){
 selected=i===selected?-1:i;
 bars.forEach(([b,k])=>b.style.opacity=selected<0||k===selected?1:.12);
 rows.forEach((r,k)=>r.classList.toggle('active',k===selected));
 buttons.forEach((b,k)=>b.setAttribute('aria-pressed',k===selected));
 const j=jobs[selected];
 info.textContent=j?j.sponsor+' moved through CPUs '+j.slices.map(s=>s[0]).join(' → ')+
  '. Select again to see all clerks.':bars.length+' turns recorded at '+hz/1000000+' MHz. Hover over a block for its start and finish.';
}
jobs.forEach((j,i)=>{
 j.slices.forEach(([cpu,a,b],k)=>{
  const bar=document.createElement('div');bar.className='bar';bar.textContent=i+1;
  Object.assign(bar.style,{left:100*(a-start)/duration+'%',width:100*(b-a)/duration+'%',background:colors[i]});
  const policy=byId.get(j.issued[k]);
  bar.title=(policy?.name||'resident')+' · '+j.sponsor+' · turn '+(k+1)+' · CPU '+cpu+' · '+ms(a)+'–'+ms(b)+' ms';
  bar.onclick=()=>select(i);lanes[cpu].append(bar);bars.push([bar,i,policy]);
 });
 const row=document.querySelector('tbody').insertRow();rows.push(row);
 const btn=document.createElement('button'),chip=document.createElement('b');
 chip.textContent=i+1;chip.style.background=colors[i];btn.append(chip,j.sponsor);
 btn.onclick=()=>select(i);buttons.push(btn);row.insertCell().append(btn);
 for(const v of [j.asid,j.slices.length,j.cap,j.bill.toFixed(3),j.wait.toFixed(3),j.answer])
  row.insertCell().textContent=v;
});
select(-1);
</script></html>""")
