-- The two adapters use the same Reconciliation.Result codes.
local names={[0]="ok","registered","receipt-full","stale","stale","acknowledged",
             "reclaimed","duplicate","missing","conflict","open","busy","ledger-error"}
local M={}
function M.decode(code,epoch,count,ms,ref)
    if code==13 or code==14 then
        return {status="ok",epoch=epoch,pending=count,depositors=ms,legacy=code==14}
    end
    local r={status=assert(names[code],"invalid receipt decision"),generation=epoch}
    if code==3 then r.outcome="future" end
    if code==0 then
        r.generation=nil
        r.count=count
        if count>0 then r.ref,r.ms,r.epoch=ref,ms,epoch end
    end
    return r
end
function M.host(line)
    -- The desktop control link trims the trailing space of an empty reference.
    if line:match('^%d+ %d+ %d+ %d+$') then line=line..' ' end
    local code,epoch,count,ms,ref=line:match("^(%d+) (%d+) (%d+) (%d+) ([a-z0-9-]*)%s*$")
    return M.decode(tonumber(code),tonumber(epoch),tonumber(count),tonumber(ms),ref)
end
return M
