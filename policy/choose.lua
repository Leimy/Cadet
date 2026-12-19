return function(deps, other, stuck)
    while stuck do end
    local ready, owner = deps & 7, deps >> 3
    if ready & 6 ~= 0 then
        if owner > 0 then return owner end
        if ready & 2 ~= 0 then return 2 end
        return 3
    end
    if other then return 4 end
    return ready & 1
end
