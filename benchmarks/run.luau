--!strict
--!native
local glob = require("../init")
local clock = os.clock
local iterations = tonumber((...)) or 100000
assert(iterations > 0 and iterations % 1 == 0, "Expected a positive iteration count")

local paths = {
    "src/main.luau", "src/cli/init.luau", "src/nested/abc123.lua",
    "lib/xml/parser.lua", "src\\commands\\build.luau", "src/file.md",
    "lib/README.md", "docs/guide.txt", "vendor/lib/init.luau",
    "tools/bench.lua", "main.luau", "lib/test1.lua",
}

local function measure(label: string, count: number, run: (number) -> number)
    run(math.min(count, 1000))
    local times: {number} = {}
    local checksum = -1
    for round = 1, 7 do
        local start = clock()
        local hits = run(count)
        times[round] = clock() - start
        assert(checksum == -1 or checksum == hits, "inconsistent benchmark results")
        checksum = hits
    end
    table.sort(times)
    local median = times[4]
    print(string.format("%-20s %8d ops %9.3f ms %10.0f ops/s  checksum %d",
        label, count, 1000 * median, count / math.max(median, 1e-9), checksum))
end

local function reuse(label: string, source: string)
    local compiled = glob.compile(source)
    measure(label, iterations, function(count)
        local hits = 0
        for i = 1, count do
            if compiled:match(paths[(i - 1) % #paths + 1]) then hits += 1 end
        end
        return hits
    end)
end

reuse("literal", "src/main.luau")
reuse("recursive suffix", "**/*.luau")
reuse("directories", "src/**/i?it.luau")
local complex = "{lib,src}/**/[a-z]*.{lua,luau}"
reuse("alternatives", complex)

local samples = math.max(1, math.floor(iterations / 10))
measure("one-shot", samples, function(count)
    local hits = 0
    for i = 1, count do
        if glob.match(paths[(i - 1) % #paths + 1], complex) then hits += 1 end
    end
    return hits
end)
measure("compile only", samples, function(count)
    local built = 0
    for _ = 1, count do
        if glob.compile(complex) then built += 1 end
    end
    return built
end)
