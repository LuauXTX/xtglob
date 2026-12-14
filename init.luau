--!strict
--!native
-- Nonnegative instructions are literal Unicode code points. Negative ones
-- consume a wildcard, branch to another instruction, or finish the match.
local ANY, STAR, DEEP, CLASS, FORK, JUMP, ACCEPT = -1, -2, -3, -4, -5, -6, -7
local SLASH, ESC, DASH, EOF = 47, 92, 45, -8
local OPEN, CLOSE, COMMA, LEFT, RIGHT = 123, 125, 44, 91, 93
local byte, find, lower = string.byte, string.find, string.lower
local codepoint = utf8.codepoint

export type Options = {
    caseSensitive: boolean?,
    windows: boolean?,
}
export type Pattern = { read match: (self: Pattern, path: string) -> boolean }
type Set = { ranges: {number}, inverted: boolean }
type Frame = { start: number, branch: number, exits: number }
type Program = { ops: {number}, targets: {number}, sets: {Set} }
type Matcher = (string) -> boolean

local function invalid(position: number, reason: string): never
    error("Invalid glob at character " .. position .. ": " .. reason, 0)
end

local function fold(c: number): number
    return if c >= 65 and c <= 90 then c + 32 else c
end

local function literal(chars: {number}, i: number): (number, number)
    local c = chars[i]
    if c ~= ESC then return c, i + 1 end
    local nextChar = chars[i + 1]
    if not nextChar then invalid(i, "unfinished escape") end
    if not find("*?[]{}!,^-/\\", utf8.char(nextChar), 1, true) then
        invalid(i, "invalid escape sequence")
    end
    return if nextChar == ESC then SLASH else nextChar, i + 2
end

local function parseSet(chars: {number}, start: number): (Set, number)
    local i = start + 1
    local inverted = chars[i] == 33 -- !
    if inverted then i += 1 end
    local ranges: {number} = {}
    while i <= #chars and chars[i] ~= RIGHT do
        local first, nextIndex = literal(chars, i)
        i = nextIndex
        local last = first
        if chars[i] == DASH and chars[i + 1] and chars[i + 1] ~= RIGHT then
            local dash = i
            last, i = literal(chars, i + 1)
            if last < first then invalid(dash, "descending character range") end
        end
        table.insert(ranges, first)
        table.insert(ranges, last)
    end
    if i > #chars then invalid(start, "unclosed character set") end
    if #ranges == 0 then invalid(start, "empty character set") end
    return { ranges = ranges, inverted = inverted }, i + 1
end

-- Compile braces directly into fork/jump chains. Each frame links its
-- unfinished jumps through targets, so no alternatives are ever expanded.
local function parse(source: string, insensitive: boolean): Program
    local chars = table.create(#source) :: {number}
    for _, c in utf8.codes(source) do table.insert(chars, c) end
    local ops: {number} = {}
    local targets: {number} = {}
    local sets: {Set} = {}
    local stack: {Frame} = {}
    local i = 1
    while i <= #chars do
        local c = chars[i]
        local pc = #ops + 1
        if c == 42 then -- *
            local start = i
            repeat i += 1 until chars[i] ~= 42
            if i == start + 1 then
                ops[pc] = STAR
            elseif chars[i] == SLASH and (pc == 1 or ops[pc - 1] == SLASH or ops[pc - 1] == FORK) then
                -- A whole **/ may be skipped, or consume through a slash.
                ops[pc] = FORK
                targets[pc] = pc + 3
                ops[pc + 1] = DEEP
                ops[pc + 2] = SLASH
                i += 1
                -- Successive complete globstar components are equivalent to one.
                while chars[i] == 42 and chars[i + 1] == 42 and chars[i + 2] == SLASH do
                    i += 3
                end
            else
                ops[pc] = DEEP
            end
        elseif c == 63 then -- ?
            ops[pc] = ANY
            i += 1
        elseif c == LEFT then
            ops[pc] = CLASS
            sets[pc], i = parseSet(chars, i)
        elseif c == OPEN then
            table.insert(stack, { start = i, branch = pc, exits = 0 })
            ops[pc] = FORK
            i += 1
        elseif c == CLOSE or (c == COMMA and #stack > 0) then
            local frame = stack[#stack]
            if not frame then invalid(i, "unexpected '}'") end
            if pc == frame.branch + 1 then invalid(i, "empty alternative") end
            if c == COMMA then
                ops[pc] = JUMP
                targets[pc] = frame.exits
                frame.exits = pc
                targets[frame.branch] = pc + 1
                frame.branch = pc + 1
                ops[pc + 1] = FORK
            else
                if frame.exits == 0 then invalid(frame.start, "alternatives need a comma") end
                -- The final arm has no further branch.
                ops[frame.branch] = JUMP
                targets[frame.branch] = frame.branch + 1
                local exit = frame.exits
                while exit ~= 0 do
                    local previous = targets[exit]
                    targets[exit] = pc
                    exit = previous
                end
                table.remove(stack)
            end
            i += 1
        elseif c == RIGHT then
            invalid(i, "unexpected ']'")
        else
            local value, nextIndex = literal(chars, i)
            ops[pc] = if insensitive then fold(value) else value
            i = nextIndex
        end
    end
    if #stack > 0 then invalid(stack[#stack].start, "unclosed alternatives") end
    table.insert(ops, ACCEPT)
    return { ops = ops, targets = targets, sets = sets }
end

local function inSet(set: Set, c: number, insensitive: boolean): boolean
    local other = if insensitive and c >= 97 and c <= 122 then c - 32 else c
    local ranges = set.ranges
    for i = 1, #ranges, 2 do
        local lo, hi = ranges[i], ranges[i + 1]
        if (c >= lo and c <= hi) or (other >= lo and other <= hi) then
            return not set.inverted
        end
    end
    return set.inverted
end

-- Strip fixed edges from the machine. Only literals at or beyond the
-- furthest jump destination are guaranteed to be part of every suffix.
local function edges(ops: {number}, targets: {number}): (string, string, number)
    local first = 1
    local prefix: {string} = {}
    while ops[first] >= 0 do
        table.insert(prefix, utf8.char(ops[first]))
        first += 1
    end
    local limit = first
    for _, target in pairs(targets) do limit = math.max(limit, target) end
    local last = #ops
    while last > limit and ops[last - 1] >= 0 do last -= 1 end
    local suffix: {string} = {}
    for i = last, #ops - 1 do table.insert(suffix, utf8.char(ops[i])) end
    ops[last] = ACCEPT
    return table.concat(prefix), table.concat(suffix), first
end

-- This closure owns its scratch arrays. A match cannot yield or invoke
-- external code. Each instruction is visited at most once per input offset.
local function machine(program: Program, insensitive: boolean): Matcher
    local ops, targets, sets = program.ops, program.targets, program.sets
    local prefix, suffix, entry = edges(ops, targets)
    local current: {number} = {}
    local upcoming: {number} = {}
    local seen: {number} = {}
    local generation = 0
    return function(path: string): boolean
        local stop = #path - #suffix
        if stop < #prefix then return false end
        if #suffix > 0 and not find(path, suffix, stop + 1, true) then return false end
        if #prefix > 0 and find(path, prefix, 1, true) ~= 1 then return false end
        if generation > 2 ^ 52 then
            table.clear(seen)
            generation = 0
        end
        local active, nextList = current, upcoming
        local count = 1
        active[1] = entry
        local pos = #prefix + 1
        local base = generation
        generation += stop + 1
        while count > 0 do
            local mark = base + pos
            local c = if pos <= stop then byte(path, pos) else EOF
            if c >= 128 then
                c = codepoint(path, pos, pos)
                pos += if c < 2048 then 2 elseif c < 65536 then 3 else 4
            else
                pos += 1
            end
            local cursor, nextCount = 1, 0
            while cursor <= count do
                local pc = active[cursor]
                cursor += 1
                if seen[pc] == mark then continue end
                seen[pc] = mark
                local op = ops[pc]
                if op == FORK or op == JUMP then
                    count += 1
                    active[count] = targets[pc]
                    if op == FORK then
                        count += 1
                        active[count] = pc + 1
                    end
                elseif op == STAR or op == DEEP then
                    count += 1
                    active[count] = pc + 1
                    if c >= 0 and (op == DEEP or c ~= SLASH) then
                        nextCount += 1
                        nextList[nextCount] = pc
                    end
                elseif op == ACCEPT then
                    if c < 0 then return true end
                elseif c >= 0 and (op == c or (c ~= SLASH and
                    (op == ANY or (op == CLASS and inSet(sets[pc], c, insensitive))))) then
                    nextCount += 1
                    nextList[nextCount] = pc + 1
                end
            end
            active, nextList = nextList, active
            count = nextCount
        end
        return false
    end
end

local function plain(text: string): boolean
    return not find(text, "[*?%[%]{}\\]")
end

-- Specialize frequent file filters. Plain string searches use literal mode
-- and compare at a known offset without allocating a substring per path.
local function specialize(source: string): Matcher?
    if plain(source) then
        return function(path) return path == source end
    end
    if source == "**" then return function() return true end end
    local recursive = source:sub(1, 3) == "**/"
    local tail = if recursive then source:sub(4) else source
    if tail:sub(1, 1) == "*" then
        local suffix = tail:sub(2)
        if plain(suffix) and not find(suffix, "/", 1, true) then
            return function(path)
                local start = #path - #suffix + 1
                return start > 0 and (recursive or not find(path, "/", 1, true))
                    and (#suffix == 0 or find(path, suffix, start, true) ~= nil)
            end
        end
    elseif recursive and plain(tail) then
        return function(path)
            local start = #path - #tail + 1
            return start > 0 and (start == 1 or byte(path, start - 1) == SLASH)
                and (#tail == 0 or find(path, tail, start, true) ~= nil)
        end
    end
    return nil
end

local function compile(source: string, options: Options?): Pattern
    if type(source) ~= "string" then error("Expected a glob string", 2) end
    if find(source, "\0", 1, true) then error("Invalid glob: null character", 0) end
    if not utf8.len(source) then error("Invalid glob: malformed UTF-8", 0) end
    local insensitive = options ~= nil and options.caseSensitive == false
    local windows = if options then options.windows else nil
    -- Drive and UNC roots are unambiguous. For relative Windows patterns
    -- use windows=true to distinguish a separator from a literal escape.
    if windows == true or (windows == nil and
        (source:match("^%a:\\") or source:sub(1, 2) == "\\\\")) then
        source = source:gsub("\\", "/")
    end
    local run = specialize(if insensitive then lower(source) else source)
        or machine(parse(source, insensitive), insensitive)
    local function match(_: Pattern, path: string): boolean
        if find(path, "\0", 1, true) or not utf8.len(path) then return false end
        if find(path, "\\", 1, true) then path = path:gsub("\\", "/") end
        return run(if insensitive then lower(path) else path)
    end
    return table.freeze({ match = match })
end

local function validate(source: string, options: Options?): (boolean, string?)
    local ok, reason = pcall(compile, source, options)
    if not ok then return false, tostring(reason) end
    return true, nil
end

local function match(path: string, source: string, options: Options?): boolean
    return compile(source, options):match(path)
end

return table.freeze({ validate = validate, match = match, compile = compile })
