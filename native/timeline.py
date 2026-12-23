"""Render the native group examples or a rescued clerk. No live guest needed."""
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
    WHERE (a.space GLOB '@job[1-8]' OR a.space='@rescued') AND a.state='published'
    ORDER BY a.space
""").fetchall()
rescue = len(runs) == 1 and db.execute(
    "SELECT space FROM attempts WHERE id=?", (runs[0][0],)).fetchone()[0] == "@rescued"
if not rescue and (len(runs) != 8 or len({(r[1], r[2]) for r in runs}) != 1):
    raise SystemExit("Expected job1..job8 from one boot or the rescued clerk example")
# Older ledgers only supported the original four-CPU image.
cpus = 4
if db.execute("SELECT 1 FROM sqlite_master WHERE name='native_boots'").fetchone():
    topology = db.execute("SELECT cpus FROM native_boots WHERE boot=?", (runs[0][1],)).fetchone()
    if topology:
        cpus, = topology
title = "Stealing a queued turn" if rescue else f"Eight clerks on {cpus} CPUs"
intro = ("Select a turn to inspect its queue, running CPU and rejected claims. Gold edges mark steals."
         if rescue else "Each block is one measured turn. Pick a sponsor to follow its clerk across CPUs.")
has_claims = db.execute("SELECT 1 FROM sqlite_master WHERE name='native_claims'").fetchone()

# Pre-scheduler ledgers have no policy tables. Their traces are still valid.
policies = {}
if db.execute("SELECT 1 FROM sqlite_master WHERE name='slice_policies'").fetchone():
    for epoch, at, live, payer, calls, charge, source, scope in db.execute("""
        SELECT r.attempt,r.activated,r.live,a.sponsor,r.calls,a.charge_ns,p.source,p.rate/2
        FROM policy_runs r JOIN attempts a ON a.id=r.attempt JOIN programs p USING(space,revision)
        WHERE r.boot=? ORDER BY r.activated
    """, (runs[0][1],)):
        offset = 4 + int.from_bytes(source[:4], "little")
        name = source[offset:].decode().split()[0]
        policies[epoch] = dict(epoch=epoch, at=at, live=live, sponsor=payer, name=name,
                               calls=calls, charge=charge, cpu=scope-1 if scope else None)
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
samples = db.execute("SELECT 1 FROM sqlite_master WHERE name='policy_decisions'").fetchone()
if samples:
    for epoch, started in db.execute("""
        SELECT s.attempt,s.started FROM policy_stop_samples s
        JOIN policy_runs r USING(attempt) WHERE r.boot=?
    """, (runs[0][1],)):
        policies[epoch]["failedStart"] = started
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
    intervals = [None] * len(slices)
    if samples:
        for seq, a, b in db.execute("SELECT seq,started,finished FROM policy_decisions WHERE attempt=?", (attempt,)):
            intervals[seq] = [a, b]
    claims = {}
    if has_claims:
        for seq, src, gen, queued, mask in db.execute("""
            SELECT seq,source,generation,queued_at,miss_mask FROM native_claims WHERE attempt=?
        """, (attempt,)):
            claims[seq] = dict(src=src, gen=gen, queued=queued,
                               losers=[cpu for cpu in range(cpus) if mask & (1 << cpu)])
    jobs.append(dict(issued=issued, claims=claims, decisions=intervals, sponsor=sponsor, asid=asid, answer=total, slices=slices,
                     cap=cap / 10**6, bill=charge / 10**6, wait=wait))
db.close()
used = {p for job in jobs for p in job["issued"]}
# A first-call failure may have no successful slices of its own.
used.update(e for e, p in policies.items() if p.get("failedStart") and p["cpu"] is not None
            and p["failedStart"] <= max(j["slices"][-1][2] for j in jobs))
policies = sorted((p for epoch, p in policies.items() if epoch in used), key=lambda p: p["at"])
for p in policies:
    if p.get("promoted"):
        p["live"] = sum(j["slices"][0][1] <= p["at"] < j["slices"][-1][2] for j in jobs)
print("""<!DOCTYPE html>
<html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Cadet · """ + title + """</title>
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
.bar.stolen{border-bottom:5px solid #ffb53f}
.bar:focus-visible{outline:3px solid #193957;z-index:2}
#policies{display:flex;gap:16px;flex-wrap:wrap;align-items:center}
#policies span{padding-left:10px;border-left:5px solid}
#policies strong{display:block}
.decision{position:absolute;inset-block:0;background:repeating-linear-gradient(135deg,#bccfd5 0 3px,#e0eaee 3px 6px)}
.decision.miss{background:repeating-linear-gradient(135deg,#90243c 0 6px,#ab344c 6px 12px);
color:white;display:grid;place-items:center;font-weight:bold;border-radius:4px;white-space:nowrap;overflow:hidden}
#summary{font-weight:600;color:#17364a}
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
<h1>""" + title + """</h1>
<p>""" + intro + """</p>
<section><div id="summary"></div><div id="policies"></div><div id="chart"></div>
<p id="info" aria-live="polite"></p>
<table><thead><tr><th>Sponsor</th><th>ASID</th><th>Turns</th><th>Cap</th><th>Billed</th>
<th>Off CPU</th><th>Total</th></tr></thead><tbody></tbody></table></section>
<p>Times are in milliseconds from the first displayed interval. Off CPU counts gaps between turns.
The guest clock can keep ticking during host delays. Results come from private forks.</p>
</main><script>""")
print("const policies =", json.dumps(policies).replace("<", "\\u003c"), ";")
print("const cpus =", cpus, ";")
print("const hz =", hz, ", jobs =", json.dumps(jobs).replace("<", "\\u003c"), ";")
print("""
const colors=['#036980','#97411c','#6044a5','#086344','#a7326d','#2758b5','#825800','#475569'];
const rescue=jobs.length===1;
const local=policies.filter(p=>p.cpu!=null);
const misses=local.filter(p=>p.failedStart);
const start=Math.min(...jobs.map(j=>j.decisions[0]?.[0]??j.slices[0][1]),...misses.map(p=>p.failedStart));
const duration=Math.max(...jobs.map(j=>j.slices.at(-1)[2]))-start;
const ms=t=>((t-start)*1000/hz).toFixed(2);
const chart=document.querySelector('#chart'), info=document.querySelector('#info');
const rows=[],bars=[],buttons=[];
const lanes=Array.from({length:cpus},(_,cpu)=>{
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
function decision(cpu,a,b,label,miss=false){
 const block=document.createElement('div');
 block.className=miss?'decision miss':'decision';
 block.style.left=100*(a-start)/duration+'%';
 block.style.width=100*(b-a)/duration+'%';
 block.title=label+' · '+ms(a)+'–'+ms(b)+' ms';
 if(miss) block.textContent=label;
 lanes[cpu].append(block);
}
for(const p of misses){
 const a=p.failedStart,b=a+p.elapsed;
 decision(p.cpu,a,b,p.name+' · '+p.limit+' ms',true);
 const progress=Array(cpus).fill(0);
 for(const j of jobs) j.slices.forEach(([cpu,begin],i)=>{
  if(j.decisions[i]?.[0]>a&&begin<b) progress[cpu]++;
 });
 const summary=document.createElement('p');
 const counts=progress.map((n,cpu)=>'CPU '+cpu+' ('+n+')').filter((_,cpu)=>cpu!==p.cpu);
 if(rescue){
  const j=jobs[0],k=j.slices.findIndex(([cpu,x,y],n)=>
   j.claims[n]?.src===p.cpu&&cpu!==p.cpu&&x>=a&&y<=b);
  if(k>=0) summary.textContent='While CPU '+p.cpu+' was stuck, CPU '+j.slices[k][0]+
    ' took turn '+(k+1)+' at '+ms(j.slices[k][1])+' ms. The dashed line marks the backup taking over.';
 }else summary.textContent='While CPU '+p.cpu+' was stuck, these CPUs made new decisions and started clerk turns — '+
   counts.join(', ')+'. Stripes show scheduler time. The dashed line marks local takeover.';
 document.querySelector('#summary').append(summary);
}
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
  head.textContent=p.cpu==null?p.name+' · '+(during?action+ms(p.at)+' ms · '+p.live+' live':'at first dispatch'):
    'CPU '+p.cpu+' · '+p.name+(p.promoted?' took over at '+ms(p.at)+' ms':'');
  card.append(head,p.sponsor+' · '+(p.charge==null?'grant held':p.calls+' calls · '+p.charge.toLocaleString()+' ns'));
  if(p.stop==='deadline'){
   const detail=document.createElement('div');
   detail.textContent=p.limit+' ms deadline · last call '+(p.elapsed*1000/hz).toFixed(6)+' ms';
   card.append(detail);
  }
  panel.append(card);
  if(during) for(const lane of (p.cpu==null?lanes:[lanes[p.cpu]])){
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
  const bar=document.createElement(rescue?'button':'div');
  bar.className='bar';bar.textContent=rescue?k+1:i+1;
  if(rescue){bar.style.padding='0';bar.style.fontSize='13px'}
  Object.assign(bar.style,{left:100*(a-start)/duration+'%',width:100*(b-a)/duration+'%',background:colors[i]});
  const policy=byId.get(j.issued[k]);
  if(local.length&&j.decisions[k]) decision(cpu,...j.decisions[k],policy.name+' decision');
  bar.title=(policy?.name||'resident')+' · '+j.sponsor+' · turn '+(k+1)+' · CPU '+cpu+' · '+ms(a)+'–'+ms(b)+' ms';
  const claim=j.claims[k];
  if(claim){
   if(cpu!==claim.src) bar.className+=' stolen';
   bar.title+=' · generation '+claim.gen+' · queued on CPU '+claim.src+
     ' for '+((a-claim.queued)*1000/hz).toFixed(2)+' ms'+
     (claim.losers.length?' · CPU '+claim.losers.join(', ')+' rejected · 0 extra clerk ticks':'');
  }
  bar.onclick=rescue?()=>{info.textContent=bar.title}:()=>select(i);
  lanes[cpu].append(bar);bars.push([bar,i,policy]);
 });
 const row=document.querySelector('tbody').insertRow();rows.push(row);
 const btn=document.createElement('button'),chip=document.createElement('b');
 chip.textContent=i+1;chip.style.background=colors[i];btn.append(chip,j.sponsor);
 btn.onclick=()=>select(i);buttons.push(btn);row.insertCell().append(btn);
 for(const v of [j.asid,j.slices.length,j.cap,j.bill.toFixed(3),j.wait.toFixed(3),j.answer])
  row.insertCell().textContent=v;
});
select(-1);
if(rescue) bars.find(([bar])=>bar.className.includes('stolen'))?.[0].onclick();
</script></html>""")
