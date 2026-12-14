--!strict
local glob = require("../init")
local checks = 0

local function check(ok: boolean, label: string)
    checks += 1
    if not ok then error(label, 0) end
end

local function cases(source: string, yes: {string}, no: {string}, options: glob.Options?)
    local valid, reason = glob.validate(source, options)
    check(valid and reason == nil, source .. ": " .. tostring(reason))
    local compiled = glob.compile(source, options)
    local function verify(path: string, expected: boolean)
        local label = string.format("%q against %q expected %s", path, source, tostring(expected))
        check(compiled:match(path) == expected, "compiled " .. label)
        check(glob.match(path, source, options) == expected, "one-shot " .. label)
    end
    for _, path in ipairs(yes) do verify(path, true) end
    for _, path in ipairs(no) do verify(path, false) end
    for _, path in ipairs(yes) do verify(path, true) end
end

-- Anchoring, file filters, literal Lua pattern characters and separators.
cases("", {""}, {"a", "/", " "})
cases("a.+($)^%b", {"a.+($)^%b"}, {"ab", "a.+($)^%b/"})
cases("*", {"", "a.txt", ".hidden", " "}, {"/", "a/b", "a\\b"})
cases("**", {"", "a", "/a/b/", "C:\\dir\\file", "../x"}, {"a\0b"})
cases("*.luau", {".luau", "main.luau"}, {"a/main.luau", "main.LUAU", "a.luau.bak"})
cases("**/*.luau", {"main.luau", "src/main.luau", "src\\cli\\init.luau", "/.luau"},
    {"src/main.txt", "main.luau/", "a.luaub"})
cases("**/main", {"main", "src/main", "/main"}, {"notmain", "dir/mains"})
cases("**/a/b", {"a/b", "x/a/b"}, {"za/b", "x/a/b/c"})
cases("**/", {"", "dir/", "a\\b\\"}, {"dir", "dir/file"})
cases("docs/", {"docs/", "docs\\"}, {"docs", "docs/index", "docs//"})
cases("a/*/b", {"a/x/b", "a//b"}, {"a/b", "a/x/y/b"})
cases("a/**/b", {"a/b", "a/x/b", "a\\x/y\\b"}, {"a/xb", "ab", "a/b/c"})
cases("a/**/**/b", {"a/b", "a/1/2/3/b"}, {"a/ab"})
cases("a**/b", {"a/b", "ab/c/b"}, {"ab", "x/b"})
cases("x,**/b", {"x,/b", "x,dir/b"}, {"x,b"})
cases("pré*猫", {"pré猫", "pré東京猫"}, {"pré/猫", "pré猫!"})
cases("a{foo,fo}o", {"afooo", "afoo"}, {"afo", "afoooo"})
cases("ab*ab", {"abab", "abx ab"}, {"ab", "aba"})
cases("a**b", {"ab", "a/b", "a/deep/x/b"}, {"a", "b"})
cases("a/**", {"a/", "a/b/c"}, {"a", "ab/"})
cases("a*b*c", {"abc", "axbbyc"}, {"ab/dc", "abbc."})
cases("???", {"abc", "éñ猫", "😀ab"}, {"ab", "abcd", "a/b"})
cases("?", {"a", "🌳"}, {"", "/", "\\", "\255", "a\0"})
cases("../**/x", {"../x", "../../x"}, {"x"})
cases("/home/*", {"/home/me"}, {"home/me", "/home/me/file"})
cases("a/./b", {"a/./b"}, {"a/b"})
cases(".*,txt", {".x,txt"}, {".txt"})

-- Classes are single code points. Even a negated class cannot consume '/'.
cases("[abc]", {"a", "c"}, {"d", "/", "aa"})
cases("[a-z0-9_-]", {"a", "z", "0", "9", "-", "_"}, {"A", "/", "?"})
cases("[!a-cx]", {"d", "z"}, {"x", "b", "/", "\\"})
cases("[-a]", {"-", "a"}, {"b"})
cases("[*?{}]", {"*", "?", "{"}, {"a"})
cases("[\\]\\-]", {"]", "-"}, {"["})
cases("[α-ω]?", {"β猫", "ω🙂"}, {"A猫", "α/"})
cases("[a-z]*.txt", {"a.txt", "sun.txt"}, {"A.txt", "a/b.txt"})
cases("[!A-Z]", {"0", "ä"}, {"a", "Z"}, {caseSensitive = false})

-- Escapes and alternative branches, including nested pattern fragments.
cases("file\\*.txt", {"file*.txt"}, {"file.txt", "fileA.txt"})
cases("\\?\\[a\\]\\{b\\}\\,\\!", {"?[a]{b},!"}, {"aa"})
cases("a\\\\b", {"a/b", "a\\b"}, {"ab"})
cases("a\\/b", {"a/b"}, {"a//b"})
cases("{src,lib}/**/*.{lua,luau}", {"src/main.lua", "lib\\a\\b.luau"},
    {"src.txt", "src/main.luaux", "src/x.txt", "libx/a.lua"})
cases("pre{fix,{a,b}x,?z}!", {"prefix!", "preax!", "prebx!", "preaz!"}, {"pre!", "prex!"})
cases("{a\\,b,c}", {"a,b", "c"}, {"b", "a"})
cases("{a/**/b,**/c,foo[0-9]}", {"a/b", "a/s/b", "c", "z/c", "foo2"}, {"ac", "foo"})
cases("{a,aa}{a,aa}b", {"aab", "aaab", "aaaab"}, {"ab", "aaaaab"})
cases("{*,x}/?", {"/a", "z/1"}, {"z/a/b"})

-- Path separators are independent of case sensitivity.
cases("src/*.luau", {"src\\x.luau", "src/x.luau"}, {"SRC\\x.luau", "src/X.LUAU"})
cases("C:\\src\\**\\*.luau", {"C:/src/main.luau", "C:\\src\\lib\\x.luau"}, {"c:/src/x.luau"})
cases("\\\\host\\share\\*", {"//host/share/a", "\\\\host\\share\\file"}, {"/host/share/a"})
cases("src\\**\\*.luau", {"src/main.luau", "src\\a\\b.luau"}, {"x.luau"}, {windows = true})
cases("src\\", {"src/", "src\\"}, {"src"}, {windows = true})
cases("src\\*.TXT", {"SRC/file.txt", "src\\file.Txt"}, {"file.txt"}, {windows = true, caseSensitive = false})
cases("**/*.LuAu", {"src/Main.LUAU", "main.luau"}, {"x.lua"}, {caseSensitive = false})
cases("AbC", {"AbC"}, {"abc"}, {caseSensitive = true})
cases("{SRC,LIB}/[A-Z]?.LuAu", {"src/aB.luau", "LIB/Z9.LUAU"}, {"Lib/01.luau"}, {caseSensitive = false})
cases("É", {"É"}, {"é"}, {caseSensitive = false})

local malformed = {
    {"[abc", "unclosed"}, {"[]", "empty"}, {"[!]", "empty"}, {"[z-a]", "descending"},
    {"[a-0]", "descending"}, {"[a-","unclosed"}, {"x]", "unexpected"},
    {"{x,y", "unclosed"}, {"{a,{b,c}", "unclosed"}, {"{a}", "comma"},
    {"{a,}", "empty"}, {"{,b}", "empty"}, {"{a,,c}", "empty"}, {"a}", "unexpected"},
    {"\\", "unfinished"}, {"\\q", "invalid escape"}, {"a\\z", "invalid escape"},
    {"[\\q]", "invalid escape"}, {"a\0b", "null"}, {"\255", "UTF-8"},
}
for _, pair in ipairs(malformed) do
    local valid, message = glob.validate(pair[1])
    check(not valid and message ~= nil and string.find(message, pair[2], 1, true) ~= nil,
        string.format("validate(%q): %s", pair[1], tostring(message)))
    check(not pcall(glob.compile, pair[1], nil), "compile accepted invalid input")
    check(not pcall(glob.match, "file", pair[1], nil), "match accepted invalid input")
end

-- Force general matching on the same input as the optimized forms.
for _, source in ipairs({"*", "**", "*.txt", "**/*.txt", "**/foo", "**/a/b", "**/"}) do
    local fast = glob.compile(source)
    local general = glob.compile("{" .. source .. "," .. source .. "}")
    for _, path in ipairs({"", "/", "a.txt", "x/", "foo", "root/foo", "xfoo", "a/b", "dir/a/b", "src/a.txt", "a.txT"}) do
        check(fast:match(path) == general:match(path), "fast path disagreement " .. source .. " on " .. path)
    end
end

-- Cross-check short patterns against a deliberately simple exhaustive
-- matcher, bounded here to five tokens and three input characters.
local function reference(pattern: string, path: string, i: number, j: number): boolean
    if i > #pattern then return j > #path end
    local token = pattern:sub(i, i)
    if token == "*" then
        local nextIndex = i + 1
        while pattern:sub(nextIndex, nextIndex) == "*" do nextIndex += 1 end
        local deep = nextIndex > i + 1
        if deep and (i == 1 or pattern:sub(i - 1, i - 1) == "/")
            and pattern:sub(nextIndex, nextIndex) == "/"
            and reference(pattern, path, nextIndex + 1, j) then
            return true
        end
        for k = j, #path + 1 do
            if reference(pattern, path, nextIndex, k) then return true end
            if not deep and path:sub(k, k) == "/" then break end
        end
        return false
    end
    local c = path:sub(j, j)
    return j <= #path and (token == c or (token == "?" and c ~= "/"))
        and reference(pattern, path, i + 1, j + 1)
end

local function strings(alphabet: {string}, depth: number): {string}
    local values = { "" }
    local start = 1
    for _ = 1, depth do
        local stop = #values
        for i = start, stop do
            for _, c in ipairs(alphabet) do table.insert(values, values[i] .. c) end
        end
        start = stop + 1
    end
    return values
end

local shortPaths = strings({"a", "b", "/"}, 3)
for _, source in ipairs(strings({"a", "?", "*", "/"}, 5)) do
    local p = glob.compile(source)
    for _, path in ipairs(shortPaths) do
        check(p:match(path) == reference(source, path, 1, 1), "reference mismatch: " .. source .. " on " .. path)
    end
end

-- Reuse across successes, failures, early exits and matching modes.
local options: glob.Options = { caseSensitive = false }
local cached = glob.compile("**/{src,lib}/[a-z]*.luau", options)
options.caseSensitive = true
for i = 1, 2000 do
    check(cached:match("ROOT/src/A" .. i .. ".LUAU"), "reuse failed")
    check(not cached:match("src/1.luau"), "stale matching state")
end

-- No recursive parsing, Cartesian expansion or recursive wildcard retries.
local function stress(source: string, yes: string, no: string)
    local p = glob.compile(source)
    check(p:match(yes) and not p:match(no), "stress failed for length " .. #source)
end
stress(string.rep("a", 100000), string.rep("a", 100000), "a")
stress(string.rep("?", 30000), string.rep("x", 30000), "x")
stress(string.rep("*", 50000) .. "z", string.rep("x/", 10000) .. "z", "x")
stress("**/end.???", string.rep("a/", 20000) .. "end.txt", "xend.txt")
stress(string.rep("**/", 20000) .. "?", string.rep("a/", 10000) .. "z", "abc")
stress(string.rep("{a,b}", 3000), string.rep("a", 3000), string.rep("b", 2999) .. "c")
stress(string.rep("{x,", 4000) .. "y" .. string.rep("}", 4000), "y", "z")
stress(string.rep("*a", 120) .. "[b]", string.rep("a", 200) .. "b", string.rep("a", 200) .. "c")
stress(string.rep("{a,aa}", 100) .. "[b]", string.rep("a", 150) .. "b", string.rep("a", 150) .. "c")
check(not glob.validate(string.rep("{a,", 10000)), "deep incomplete pattern")
print(string.format("xtglob: %d checks passed", checks))
