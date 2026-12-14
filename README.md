# xtglob

A dependency-free path matcher for LuauXTX. Compile a filter once and reuse
it across a backup set, build inputs or package entries. The library lives
in [init.luau](init.luau) and performs no filesystem access.

## Install

Once 0.1.0 is in the XTPKG registry, run this in a project with an
`xtpkg.toml` manifest.

```sh
xtpkg add xtglob@0.1.0
```

To try a local checkout before registry approval, clone it alongside the
project and install it by path.

```sh
git clone https://github.com/LuauXTX/xtglob ../xtglob
xtpkg add path:../xtglob
```

## Quick start

```luau
--!strict
local glob = require("xtglob")

assert(glob.validate("**/*.luau"))
assert(glob.match("src/main.luau", "**/*.luau"))
assert(not glob.match("src/main.txt", "**/*.luau"))

local pattern = glob.compile("**/*.luau")
assert(pattern:match("main.luau"))
assert(pattern:match("src/main.luau"))
assert(pattern:match([[src\tools\scan.luau]]))
```

## API

| Call | Result |
| --- | --- |
| `glob.validate(pattern, options?)` | Returns `true, nil` or `false, message` for a malformed pattern. |
| `glob.match(path, pattern, options?)` | Compiles the pattern and returns a boolean for one path. |
| `glob.compile(pattern, options?)` | Returns a reusable, frozen `glob.Pattern`. |
| `pattern:match(path)` | Returns a boolean without reparsing the pattern. |

Both `compile` and `match` raise an error for invalid syntax. Use `validate`
for feedback on user input, or `pcall(glob.compile, input, nil)` to validate
and obtain the compiled matcher in one pass. A path containing NUL or
invalid UTF-8 returns false.

### Options

The optional `glob.Options` table is read at compile time.

| Field | Behavior |
| --- | --- |
| `caseSensitive` | Defaults to `true`. Set to `false` to ignore ASCII letter case in literals and classes. |
| `windows` | Use `true` for backslash-separated patterns, `false` for escape syntax. Omit for automatic drive and UNC root detection. |

Input paths always accept both slash styles, even in a single path. Use
forward slashes in portable patterns. A relative pattern like
`src\*.txt` is ambiguous. By default the backslash escapes the star.
Choose `windows = true` to treat it as a separator. In that mode use
`[*]` or `[?]` for literal wildcard characters. Drive-rooted patterns like
`C:\src\*.txt` and UNC patterns starting with two backslashes automatically
use Windows syntax unless explicitly overridden. Luau long strings keep
backslashes intact.

```luau
local glob = require("xtglob")
local filter = glob.compile([[src\**\*.LUAU]], {
    windows = true,
    caseSensitive = false,
})
assert(filter:match("src/main.luau"))
assert(filter:match([[SRC\lib\init.luau]]))
assert(glob.match("draft*.txt", [[draft\*.txt]]))
```

## Pattern rules

Matching covers the entire path. Leading dots are ordinary characters.
Characters are UTF-8 code points. There is no Unicode normalization or
locale-specific case folding.

| Pattern | Matches |
| --- | --- |
| `*.lua` | Zero or more non-separator characters followed by `.lua` in one component. |
| `**` | Any sequence, including separators and the empty string. Runs of two or more stars have this meaning. |
| `src/**/init.luau` | Both `src/init.luau` and `src/a/b/init.luau`. A complete `**/` component can skip zero or more directories. |
| `file?.txt` | One non-separator character between `file` and `.txt`. |
| `[abc]`, `[a-z0-9]` | One member of a set or inclusive range. |
| `[!a-z]` | One non-separator character outside the range. Classes never consume separators. |
| `{src,lib}/**/*.{lua,luau}` | Any combination of the listed branches. Alternatives can contain wildcards, separators and nested braces. |
| `file\?.txt` | The literal name `file?.txt` in escape mode. |
| `cache/` | A path with a trailing separator, including `cache\`. It does not match `cache` or `cache/file`. |

An empty pattern matches only an empty path. Within a class, put a literal
hyphen first or last, or escape it. Escape mode accepts a backslash before
`*`, `?`, `[`, `]`, `{`, `}`, `,`, `!`, `^`, `-`, `/` or another backslash.
An escaped backslash represents a path separator. A comma outside braces
is literal. Empty or unclosed sets, descending ranges, unmatched brackets,
braces with fewer than two nonempty alternatives, invalid escapes, NUL
and malformed UTF-8 are rejected.

Separators keep their positions. The matcher preserves repeated separators,
absolute roots, `.` and `..` components. It cannot tell whether a path is a
directory. Callers that need path containment or traversal checks should
enforce those separately.

## Filtering a backup list

```luau
local glob = require("xtglob")
local keep = glob.compile("{docs,photos}/**/*.{pdf,jpg}", {caseSensitive = false})
local skip = glob.compile("**/{tmp,cache}/**")

for _, path in ipairs({"docs/spec.pdf", "photos/2026/a.JPG", "photos/tmp/a.jpg"}) do
    if keep:match(path) and not skip:match(path) then
        print(path)
    end
end
```

## Implementation and performance

Literal paths and common suffix filters use direct string comparisons.
Other patterns compile into a small instruction array. Branches share their
continuation, so nested alternatives do not create a Cartesian product.
The iterative matcher visits an instruction at most once per input position.
It reuses scratch arrays and skips fixed prefixes and suffixes. Neither
parsing nor execution recurses. With pattern length *m* and path length *n*,
the general matcher takes at most O(m × n + m + n) time and O(m) machine
storage. Separator conversion and case folding can require O(n) extra space.

The module uses `--!strict` and `--!native`. It also runs under the interpreter.
For repeated matching, retain a compiled pattern. There is no global cache.

### Tests and benchmarks

From a checkout with LuauXTX and XTPKG installed, run the scripts below.
The tests and benchmark have no package dependencies.

```sh
xtpkg run test
xtpkg run bench-native
xtpkg run bench-interpreted
```

For a direct comparison with an explicit operation count, use the same
LuauXTX build and machine for both commands.

```sh
luauxtx run benchmarks/run.luau --native -- 120000
luauxtx run benchmarks/run.luau --no-native -- 120000
```

The [benchmark](benchmarks/run.luau) reports the median of seven timed
runs after warm-up. It cycles through twelve paths and checks that each
round produces the same checksum. One-shot and compile-only rows use
one tenth of the requested operation count. Compare checksums between
modes before comparing timings.

The [test suite](tests/run.luau) includes a small independent matcher for
exhaustive short-input comparisons, repeated matcher reuse, Unicode,
invalid input, and long or deeply nested patterns.

## License

[MIT](LICENSE)
