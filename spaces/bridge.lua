-- One source and boot prefix per VM. Keep the generation and event ID
-- unchanged on retry, even if the server asks us to resynchronize.
local verify=dofile("relief/report.lua")
return function(trial,prefix,generation,send,on_commit)
    local function publish(seq,data)
        local id=prefix.."-"..seq
        local body="v1 "..id.." "..data
        local request="publish "..generation.." "..body
        local result=send(request) or send(request)
        assert(result,"no publication acknowledgement after retry")
        local status,cursor=result:match("^(%a+) (%d+)$")
        assert(status=="stored" or status=="seen","publication failed: "..result)
        if on_commit then on_commit(tonumber(cursor),status,id,body,data) end
    end
    local tags={"H","F","I","R"}
    local values,report={},{}
    local step,count=1,0
    guest(accel,trial,function(line)
        if step<=#tags then
            local tag,hex=line:match("^([HFIR])(%x+)$")
            assert(tag==tags[step] and #hex==16,"unexpected UART event: "..line)
            local value=assert(tonumber(hex,16))
            values[tag]=value
            step=step+1
            if tag=="H" then assert(value>0)
            elseif tag=="F" then publish(1,"Stopped "..value)
            elseif tag=="I" then publish(2,"Installed "..value)
            elseif tag=="R" then
                publish(3,("Recovered %d %d %d"):format(values.I,value,values.H))
                return true  -- release the guest's final diagnostic report
            end
        else
            assert(count<184 and #line==16 and line:match("^%x+$"),line)
            report[count]=assert(tonumber(line,16))
            count=count+1
        end
    end)
    assert(count==184 and verify(report,trial)==values.I)
    assert(report[0]==values.H and report[158]>>32==values.F and report[161]==values.R)
end
