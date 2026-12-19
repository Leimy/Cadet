-- Verify each UART report against its image and the expected event order.
local boot=dofile("policy/boot.lua")
local dir="build/formula/"
local accel,runs=arg[1] or "tcg",tonumber(arg[2] or "3")
assert((accel=="tcg" or accel=="hvf") and math.type(runs)=="integer" and runs>0)
local function lookup(name)
    local dis=assert(io.open(dir..name..".dis"))
    local code=dis:read("a")
    dis:close()
    local start,stop=code:match("\n(%x+) <get>:.-\n(%x+) <")
    return tonumber(start,16),tonumber(stop,16)
end
local function verify(name)
    local w,n=boot(dir,accel,name)
    assert(n==24)
    assert(w[0]~=0, name.." guest check failed at dispatch.c line "..w[1])
    local hz,initial,post,start,first,raw,irq,park,pc,ack,progress,pending,
          refill,second,resume,spent,returned,discarded,version,total,calls,
          observed,seen,finish=table.unpack(w,0,n-1)
    assert(hz>0 and initial==42 and post>0 and start>=post)
    assert(first==hz//500 and raw>=first and irq==27 and park>=start+raw)
    local lo,hi=lookup(name)
    assert(pc>=lo and pc<hi and pc==resume,"timer must park and resume inside s.get")
    assert(progress>0 and ack>=park and ack<=refill)
    assert(pending>=park and pending<=refill and finish>refill)
    assert(second==hz//10 and spent>0 and returned>0 and spent+returned==second)
    assert(observed==total and seen==version)
    if name=="stale" then
        assert(discarded==56 and version==3 and total==63 and calls==3)
    else
        assert(discarded==0 and version==2 and total==56 and calls==2)
    end
    print(("%s %s %d Hz: IRQ %d PC %x grant %d late %d writer %d pending, refuel %d = %d spent + %d returned, discarded %d, observed %d v%d")
          :format(accel,name,hz,irq,pc,first,raw-first,progress,second,spent,returned,discarded,total,version))
end
for i=1,runs do verify("resume"); verify("stale") end
print("PASS",2*runs,"four-CPU boots, writer progress, timer exhaustion, refuel and version checks")
