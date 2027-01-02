-- Included in the guest's bootstrap. A definition is source, not a heap
-- snapshot. Never replay a transcript or inherit another revision's locals.
local root, branch, active = "repl"
local base, installed, options = {}, {}
for k,v in pairs(env) do base[k] = v end

local function function_name(form)
    if fennel["list?"](form) and fennel["sym?"](form[1], "fn") and fennel["sym?"](form[2]) then
        return tostring(form[2])
    end
end

local function encode(defs)
    local names, chunks = {}, {}
    for k in pairs(defs) do
        assert(k:match("^[%a][%w_-]*$") and #k <= 32 and not base[k], "invalid or reserved function name")
        names[#names+1] = k
    end
    table.sort(names)
    for i,k in ipairs(names) do chunks[i] = string.pack("<s1s2", k, defs[k]) end
    local bytes = table.concat(chunks)
    assert(#bytes <= 1024, "REPL Space exceeds 1024 bytes")
    return bytes, names
end

-- Compile against only the builtins and this complete set of definitions.
-- Every edit relinks all functions against the resulting snapshot.
local function prepare(defs)
    local bytes, names = encode(defs)
    local scope, functions = {}, {}
    for k,v in pairs(base) do scope[k] = v end
    for _,k in ipairs(names) do scope[k] = false end
    for _,k in ipairs(names) do
        local src = defs[k]
        local read = fennel.parser(fennel.stringStream(src))
        local ok, form = read()
        assert(ok and function_name(form) == k and not read(), "expected one (fn " .. k .. " [...] ...) form")
        local f = fennel.eval(src, {env=scope, ["error-pinpoint"]=false})
        assert(type(f) == "function", "invalid definition")
        scope[k], functions[k] = f, f
    end
    return bytes, functions
end

local function install(space, functions)
    for k in pairs(installed) do env[k] = nil end
    for k,f in pairs(functions) do env[k] = f end
    active, installed = space, functions
    options.allowedGlobals = {}
    for k in pairs(env) do table.insert(options.allowedGlobals, k) end
end

local function belongs(space)
    return space == root or (branch ~= nil and space == branch)
end

local function fetch(space)
    local row = send(3, space, nil, nil, nil, true)
    assert(row.status == "ok", space .. " is " .. row.status)
    local defs, i = {}, 1
    while i <= #row.payload do
        local key, src, nextpos = string.unpack("<s1s2", row.payload, i)
        assert(not defs[key], "duplicate definition")
        defs[key], i = src, nextpos
    end
    return {status=row.status, name=space, revision=row.revision, base=row.base,
            definitions=defs, fork=row.branch ~= "" and row.branch or nil,
            active=(row.selected == (space ~= root))}
end

local function receipt(row)
    return {status=row.status, name=row.name, revision=row.revision, base=row.base}
end

function api.show(space)
    if belongs(space) then return fetch(space) end
    return site.show(space)
end

function api.fork(parent, child)
    if parent ~= root then return site.fork(parent, child) end
    local row = send(2, root, fetch(root).revision, nil, child, true)
    if row.status == "ok" then branch = child end
    return receipt(row)
end

function api.use(space)
    if not space then return active end
    assert(belongs(space), "expected :repl or its fork")
    local snapshot = fetch(space)
    local _, functions = prepare(snapshot.definitions)
    local row = send(9, space, snapshot.revision, nil, nil, true)
    if row.status == "ok" then install(space, functions) end
    return receipt(row)
end

function api.text(space, key, source, expected)
    if not belongs(space) then return site.text(space, key, source, expected) end
    local snapshot = fetch(space)
    if source == nil then return snapshot.definitions[key] end
    assert(type(source) == "string" and type(key) == "string", "expected a function name and source")
    snapshot.definitions[key] = source
    local bytes, functions = prepare(snapshot.definitions)
    local row = send(4, space, expected or snapshot.revision, bytes, nil, true)
    if row.status == "ok" and active == space then install(space, functions) end
    return receipt(row)
end

-- Follow references in the fork, even through unchanged helpers. The
-- compiler resolves lexical bindings, including shadowed names and macros.
-- No calls to the saved functions, no dependency on which branch ran last.
-- Use exact source as a per-key version. Rebuild from the immutable input
-- snapshot so a reboot, edit or failed merge cannot leave stale metadata.
local function dependencies(snapshot, keys, candidate)
    local defs, allowed = snapshot.definitions, {}
    for k in pairs(base) do allowed[#allowed+1] = k end
    for k in pairs(defs) do allowed[#allowed+1] = k end

    local queue, paths, reads = {}, {}, {}
    local function enqueue(k, path)
        if not paths[k] then
            paths[k] = path
            queue[#queue+1] = k
        end
    end
    for _,key in ipairs(keys) do
        assert(defs[key], "missing definition " .. key)
        enqueue(key, key)
    end
    local current, opaque
    local plugin = {name="cadet-reads", versions={fennel.version}}
    plugin["symbol-to-expression"] = function(symbol, scope, reference)
        if not reference then return end
        local parts = fennel["multi-sym?"](symbol)
        local k = parts and parts[1] or tostring(symbol)
        if scope.manglings[k] then return end
        if k == "_ENV" then opaque = k end
        if defs[k] then
            reads[k] = defs[k]
            enqueue(k, paths[current] .. " -> " .. k)
        end
    end
    function plugin.call(form)
        if not fennel["sym?"](form[1]) then return end
        local op = tostring(form[1])
        if op == "lua" or op == "global" or op == "set-forcibly!" or op == "include"
            or op == "eval-compiler" or op == "macros" or op == "require-macros" then
            opaque = op
        end
    end
    -- Appending while walking the queue visits each reachable name once,
    -- including in cycles. Check the complete candidate, independent of key order.
    for _,key in ipairs(queue) do
        current = key
        if candidate and candidate[key] ~= defs[key] then
            return nil, {status="stale-dependency", dependency=key, path=paths[key],
                         reason=candidate[key] and "changed" or "missing"}
        end
        fennel.compileString(defs[key], {allowedGlobals=allowed, plugins={plugin},
                                         ["error-pinpoint"]=false})
        if opaque then
            return nil, {status="untracked", path=paths[key], reason=opaque}
        end
    end
    return reads
end

function api.reads(space, key)
    assert(belongs(space), "expected :repl or its fork")
    local snapshot = fetch(space)
    if not snapshot.definitions[key] then return nil end
    local reads, problem = dependencies(snapshot, {key})
    if problem then error("untracked " .. problem.reason .. " in " .. problem.path) end
    return reads
end

function api.merge(child, keys, expected)
    if not belongs(child) then return site.merge(child, keys, expected) end
    assert(child == branch and #keys > 0, "select keys from the REPL fork")
    local parent, draft = fetch(root), fetch(child)
    if expected and expected ~= draft.revision then return {status="stale"} end
    for _,key in ipairs(keys) do
        parent.definitions[key] = assert(draft.definitions[key], "missing definition " .. key)
    end
    local _, problem = dependencies(draft, keys, parent.definitions)
    if problem then return problem end
    -- Storage checks both revision numbers and the fork base at commit.
    local bytes, functions = prepare(parent.definitions)
    local row = send(5, child, draft.revision, bytes, nil, true, parent.revision)
    if row.status == "ok" and active == root then install(root, functions) end
    return receipt(row)
end

local function initialize(opts)
    options = opts
    local ok, err = pcall(function()
        local parent = fetch(root)
        branch = parent.fork
        local snapshot = parent.active and parent or fetch(branch)
        local _, functions = prepare(snapshot.definitions)
        install(snapshot.name, functions)
        print("Using :" .. active .. " at revision " .. snapshot.revision)
    end)
    if not ok then failure("Restore", err) end
end

local function definition(form, source)
    local key = function_name(form)
    if not key then return false end
    if not active then
        failure("Definition", "restore an environment with c.use first")
        return true
    end
    if options.scope.manglings[key] then
        failure("Definition", key .. " is already a prompt local")
        return true
    end
    local ok, result = pcall(api.text, active, key, source:match("^%s*(.-)%s*$"))
    if not ok then failure("Definition", result)
    elseif result.status ~= "ok" then failure("Definition", result.status)
    else print("Saved function :" .. key .. " in :" .. active .. " at revision " .. result.revision) end
    return true
end
