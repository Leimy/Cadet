"""Owner controls for the live Drawterm console. No guest or database handles."""
from live import CHANNELS

INK, MUTED, TEAL, GREEN = 0x163538, 0x486365, 0x104646, 0x08765E
PAPER, LINE, MINT, WHITE = 0xFDFCF4, 0xDCEBE4, 0xA6F1C7, 0xF8FFF5
AMBER, RUST = 0xFFD094, 0x853D20


def ms(ns):
    # Do not round a fractional balance up to a spendable millisecond.
    return f"{ns//1_000_000}.{ns//1000%1000:03d}".rstrip("0").rstrip(".")


class Funding:
    def __init__(self, terminal):
        self.t = terminal
        self.d = terminal.display
        self.open = False
        self.pending = self.offer = None
        self.buttons = {}
        self.actor = self.payer = self.message = ""
        self.count = self.available = self.held = self.spent = 0
        self.deposit = self.done = False
        self.amount = 50

    def send(self, op):
        if self.pending:
            return
        if op=="view":
            key, value = self.actor, self.generation
        else:
            key, value = self.offer, self.amount
            if not key:
                return
        self.pending = op
        self.offer = None
        self.message = "Checking credit…" if op not in ("deposit","grant") else "Waiting for receipt…"
        # ASCII record separator cannot be entered by the line editor.
        self.t.shell.stdin.write(f"\x1e{op} {key} {value}\n".encode("ascii"))
        self.t.shell.stdin.flush()

    def reply(self, line):
        if not self.pending:
            return
        op, self.pending = self.pending, None
        fields = line.split()
        result = fields[0]
        if len(fields)!=7:
            self.message = {"unbound":"Select the desktop's host ledger in the REPL.",
                            "stale":"Selection changed. Choose the actor again."}.get(
                                result, "Check the ledger in the REPL before retrying.")
            return
        _,self.offer,self.payer,count,available,held,spent = fields
        self.count,self.available,self.held,self.spent = map(int,(count,available,held,spent))
        self.done = result in ("ok","funded","duplicate")
        self.message = {"ready":"", "funded":f"Granted {self.amount} ms to :{self.actor}.",
                        "ok":f"Added {self.amount} ms to :{self.payer}.",
                        "stale":"Offer stale. Review the updated balance.",
                        "duplicate":"Already recorded. No extra charge."}.get(result, "Ledger returned "+result)
        if op in ("view","prev","next") and not self.deposit:
            self.amount = self.default_grant()

    def default_grant(self):
        preferred = 250 if self.actor=="display" else 50
        return min(preferred, self.available//1_000_000 or preferred)

    def select(self, slot):
        self.actor = self.d.actors[slot]
        self.generation = self.d.generation[slot]+1
        self.payer = ""
        self.deposit = self.done = False
        self.amount = 250 if slot==0 else 50
        self.send("view")

    def click(self, x, y):
        action = next((k for k,(a,b,w,h) in self.buttons.items() if a<=x<a+w and b<=y<b+h),None)
        if action=="close":
            self.open = False
        elif self.pending:
            return self.open
        elif action in ("open","open-banner"):
            self.open = True
            slot = next((i for i in (0,*CHANNELS) if self.d.state(i) in ("unfunded","exhausted")),0)
            self.select(slot)
        elif not self.open:
            return False
        elif action and action.startswith("row"):
            self.select(int(action[-1]))
        elif action in ("prev","next","refresh"):
            if self.offer:
                self.send(action)
            else:
                self.select(0)
        elif action in ("grant","deposit"):
            self.deposit = action=="deposit"
            self.amount = 500 if self.deposit else self.default_grant()
            self.done, self.message = False, ""
        elif action and action.isdigit():
            self.amount = int(action)
            self.done, self.message = False, ""
        elif action=="apply":
            self.send("deposit" if self.deposit else "grant")
        return True

    def layout(self, width, height):
        # One list of rectangles drives both Cocoa painting and hit testing.
        self.buttons = {}
        items = []
        def box(x,y,w,h,fill):
            items.append((x,y,w,h,fill,0,0,""))
        def text(x,y,title,fg=INK,pt=14,limit=None):
            if limit:
                pt = min(pt, max(10,int(limit/(max(len(title),1)*0.61))))
                size = int(limit/(pt*0.61))
                if len(title)>size:
                    title = title[:size-1]+"…"
            items.append((x,y,0,0,0,fg,pt,title))
        def button(key,x,y,w,h,title,fill=LINE,fg=INK,enabled=True):
            if enabled:
                self.buttons[key] = (x,y,w,h)
            items.append((x,y,w,h,fill if enabled else LINE,fg if enabled else MUTED,13,title))
        paused = self.d.state(0) in ("unfunded","exhausted")
        button("close" if self.open else "open",width-118,8,102,30,
               "Done" if self.open else "Funding",AMBER if paused else MINT,TEAL)
        if paused and width<self.t.desk.w:
            self.buttons["open-banner"] = (width,0,416,46)
        if not self.open:
            return items
        box(0,46,width,height-46,PAPER)
        if width<340 or height<552:
            text(15,65,"Enlarge the window for funding.",RUST)
            return items
        w = min(600,width-32)
        x = (width-w)//2
        right = x+w
        text(x,62,"CPU funding",TEAL,22)
        button("refresh",right-86,61,86,29,"Refresh",enabled=not self.pending)
        text(x+12,105,"ACTOR",MUTED,12)
        if w>=486:
            text(right-335,105,"SURFACE",MUTED,12)
        text(right-193,105,"STATE",MUTED,12)
        text(right-85,105,"CPU LEFT",MUTED,12)
        step = min(45,(height-432)//4)
        y = 127
        selected = None
        for i in (0,*CHANNELS):
            if i in self.d.retired:
                continue
            name, state = self.d.actors[i], self.d.state(i)
            active = name==self.actor and self.d.generation[i]+1==self.generation
            if active:
                selected = i
            box(x,y,w,step-3,0xD3F1DF if active else 0xEEF4EB)
            if active:
                box(x,y,4,step-3,GREEN)
            if not self.pending:
                self.buttons[f"row{i}"] = (x,y,w,step-3)
            top = y+(step-20)//2
            text(x+12,top,":"+name,limit=w-(358 if w>=486 else 218))
            if w>=486:
                surface = ":"+self.d.names[i] if self.d.names[i] else "hidden"
                text(right-335,top,surface if i else "all surfaces",MUTED,13,130)
            text(right-193,top,state,GREEN if state=="active" else RUST,13)
            amount = f"{self.d.remaining[i]*1000/self.d.hz:.2f} ms" if not self.d.blocked else "…"
            text(right-85,top,amount,INK,13)
            y += step
        y += 12
        ready = bool(self.offer and selected is not None)
        box(x,y,w,102,TEAL)
        button("prev",x+9,y+8,34,28,"‹",MINT,TEAL,ready and self.count>1)
        button("next",right-43,y+8,34,28,"›",MINT,TEAL,ready and self.count>1)
        title = "Payer   :"+self.payer if self.payer else "Payer"
        items.append((x+44,y+7,w-88,30,TEAL,WHITE,13,title))
        for j,(caption,ns) in enumerate((("AVAILABLE",self.available),("HELD",self.held),("SPENT",self.spent))):
            left = x+14+j*(w-12)//3
            text(left,y+50,caption,MINT,12)
            text(left,y+70,ms(ns)+" ms" if self.payer else "—",WHITE,14,(w-12)//3-10)
        y += 118
        for j,(key,title) in enumerate((("grant","Grant to actor"),("deposit","Deposit to payer"))):
            on = self.deposit==bool(j)
            button(key,x+j*(w//2+2),y,w//2-2,33,title,TEAL if on else LINE,WHITE if on else INK,ready)
        y += 43
        amounts = (50,100,250,500,1000) if self.deposit else (1,10,50,100,250)
        for j,n in enumerate(amounts):
            button(str(n),x+j*(w+5)//5,y,(w-20)//5,32,f"{n} ms",
                   MINT if n==self.amount else LINE,INK,ready)
        y += 45
        hint = ""
        if selected is None:
            hint = "Actor changed. Select a row again."
        elif self.deposit:
            hint = "Adds credit. Grant it separately."
        elif selected and paused:
            hint = "Fund :display to resume drawing."
        elif self.d.state(selected) not in ("unfunded","exhausted"):
            hint = "This actor still has a grant."
        elif self.available<self.amount*1_000_000:
            hint = "Choose less or deposit credit first."
        else:
            hint = "CPU time is charged while running."
        allowed = self.deposit or (selected is not None and (not selected or not paused)
                  and self.d.state(selected) in ("unfunded","exhausted") and self.available>=self.amount*1_000_000)
        caption = f"Deposit {self.amount} ms to :{self.payer}" if self.deposit else f"Grant {self.amount} ms to :{self.actor}"
        button("apply",x,y,w,40,caption,GREEN,WHITE,ready and allowed and not self.done)
        text(x,y+52,self.message or hint,GREEN if self.done else MUTED,13,w)
        return items
