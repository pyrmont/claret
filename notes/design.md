# Claret design notes

Claret is a dialect of [Janet][janet] with persistent immutable data
structures. It is delivered as a **small fork**: three collection sites and one
splice boundary in Janet's compiler, a reader, a module loader, a prelude, a
dialect-aware printer, and a standalone binary with a Bestline REPL.

Claret is an experimental prototype. The implementation is usable end to end,
but neither the language nor its public API is stable, and compatibility is not
yet promised between revisions.

Designs that were tried and rejected are kept in
[superseded.md](superseded.md), because the reasons still constrain what can be
changed.

Line references are to the vendored Janet 1.41.2 source at `0fea20c` and to
[pyrmont/persimmon][persimmon] at `c8c3482`.

[janet]: https://github.com/janet-lang/janet
[persimmon]: https://github.com/pyrmont/persimmon

## Status

| Piece                 | State                                                                                                      |
| --------------------- | ---------------------------------------------------------------------------------------------------------- |
| Reader surface syntax | Specified and implemented (`lib/reader.janet`, 32 tests)                                                   |
| What the reader emits | Faithful Janet AST, tested against Janet's own parser                                                      |
| Compiler patch        | Maintained against Janet 1.41.2; three construction sites and one splice boundary                          |
| Prelude and core API  | Persistent-aware operations with unqualified, `claret/`, and `janet/` ownership (`test/prelude.janet`)     |
| Pretty printer        | Recursive, deterministic Claret notation selected per compilation environment (`test/pretty.janet`)        |
| Module loader         | Bidirectional `.claret`/`.janet` imports with compilation-unit isolation (`test/loader.janet`)             |
| Binary and REPL       | Self-contained CLI with embedded reader, loader, prelude, and Bestline editing/history/completion          |
| Example               | Executable word-frequency program in `examples/frequencies.claret`                                         |
| Benchmarks            | Paired executable harness comparing `_build/claret` with an unmodified Janet 1.41.2 binary in `res/bench`  |
| Tests                 | 75 tests containing 316 assertions across six independently executable suites                              |

The initial prototype runs end to end against the built binary: persistent and
explicit Janet collection types, binding forms, destructuring, tags, short
functions, macros that generate binding forms, constant folding, image
marshalling, mixed-language modules, scripts, and the interactive REPL. The
remaining work is API and language design plus the collection gaps recorded
under [still open](#still-open), rather than missing execution infrastructure.

Testing is deliberately a two-step operation: `jeep build` creates the patched
runtime, then `jeep test --janet _build/janet/build/janet` runs the independently
executable suites with its Janet-compatible test interface. The host Janet
cannot compile the suites that refer to Persimmon's core bindings; the CLI
suite launches `_build/claret` itself.

The build also keeps an unmodified executable at
`_build/janet-stock/build/janet`. Benchmarks under `res/bench` launch that
binary and `_build/claret` as separate processes, giving Claret a clean Janet
1.41.2 baseline rather than comparing it with the patched build tool. The
current workloads cover collection construction, indexed access, traversal,
`map`, `filter`, and a composed transformation pipeline; process startup and
source compilation are deliberately outside the timed regions.

## What this is

Claret changes two stages of the pipeline, and neither is a new one.

```
bytes → reader → Janet AST → compiler → bytecode → VM
         ↑                    ↑
         surface syntax       bracket tuples and structs in
                              value position build Claret's
                              Persimmon-backed collections
```

The reader is a parser object implementing Janet's parser protocol. It emits
**faithful Janet AST** — a bracket tuple stays a bracket tuple — so every macro
and binding form in Janet works untouched. The compiler is what assigns meaning
to a bracket tuple, and that is where the collection is built. It also inserts
the representation conversion when compiling an active splice operand, after
quotes and macro expansion have been handled.

Everything else is stock Janet: the bytecode, the VM, the module system, the
module cache. A Claret module and a Janet module are indistinguishable once
loaded, which is what makes imports work in both directions.

The central commitment is that bare `[]` and `{}` build Claret's persistent
collections, currently implemented by Persimmon. Janet's mutable types are
reached through `!` and its flat immutable ones through `#tuple` and `#struct`.

### Why a fork

The alternative was a lowering pass that worked via the `:expander` to
`run-context`. This had the advantage of not being a fork but it didn't work
properly because Janet needs `[]` to be tuples in certain positions (e.g.
following `fn`).

`janetc_value` (`compile.c:847`) dispatches on type only *after* special forms
have been handled, so a `fn` parameter list or a `def` destructuring pattern is
consumed by its own special-form compiler and never arrives there. A bracket
tuple reaching `janetc_tuple` is therefore *definitionally* a value. The
distinction a lowering pass has to reconstruct — and the reader cannot know at
all — is free at this stage, because the compiler is what assigns meaning to
positions in the first place.

Every binding form works under the patch with no special handling whatsoever,
including nested destructuring, which the pass needs explicit code for.
Constant folding falls out for free. Runtime `eval` is covered without being
thought about, because conversion happens in the compiler and `eval` compiles.

The fork is not the drastic one considered and rejected earlier; see
[not a fork at all](superseded.md#not-a-fork-at-all). What is being changed is
three sites in `compile.c` and one in `specials.c`, and nothing about Janet's
type system, bytecode format or VM.

### What the fork does not buy

Forking does **not** move the type boundary. `indexed?` is not a protocol.
`JANET_TFLAG_INDEXED` is `(JANET_TFLAG_ARRAY | JANET_TFLAG_TUPLE)`, a type-flag
bitmask (`janet.h:588`), and an abstract type cannot join it. The reason it is
that narrow is `janet_indexed_view`, which hands out a direct pointer into
contiguous memory; 34 call sites in the core depend on that contract, including
the VM's splice opcode (`vm.c:1021`). A Persimmon vector is a trie — `root`,
`tail`, `shift` — deliberately not contiguous so as to allow for structural
sharing. It can never satisfy "here is a pointer and a length".

Widening only the Janet-level `indexed?` would make the predicate lie: `match`
would start working and `slice`, `apply` and the rest would panic instead. Doing
it honestly means replacing the view contract across those 34 sites, which is a
core redesign, close to what upstream declined in janet-lang/janet#495.

So the consequences catalogued under [the type boundary](#the-type-boundary) are
not a cost of any particular architecture. They are caused by putting
non-contiguous persistent collections into a runtime whose sequence abstraction
is pointer-plus-length.

The one thing that may be worth considering is upstreaming a general sequence
protocol letting abstract types participate in `indexed?` and splice through
`get`/`length`/`next`. That would help every Janet library with a custom
collection.

## Character map

Claret against Janet, by role.

| Role        | Janet        | Claret  | Notes                                  |
| ----------- | ------------ | ------- | -------------------------------------- |
| Call form   | `( )`        | `( )`   | Unchanged. Produces a tuple.           |
| Keyword     | `:`          | `:`     | Unchanged.                             |
| String      | `"`          | `"`     | Escapes processed.                     |
| Long string | `` ` ``      | `"""`   | Raw, delimiter-counted, three or more. |
| Comment     | `#`          | `;`     | To end of line.                        |
| Dispatch    | *none*       | `#`     | Tagged literals, sets, short fn.       |
| Quote       | `'`          | `'`     | Unchanged.                             |
| Quasiquote  | `~`          | `` ` `` | Backtick freed by `"""`.               |
| Unquote     | `,`          | `~`     | Comma freed for whitespace.            |
| Splice      | `;`          | `\|`    | Displaces Janet's short fn.            |
| Mutable     | `@`          | `!`     | Array, table, buffer.                  |
| Metadata    | *none*       | `^`     | Reserved; exempt from adjacency.       |
| Short fn    | `\|`         | `#( )`  | Moves under dispatch.                  |
| Whitespace  | *none extra* | `,`     | In addition to the usual set.          |

Janet's `@` is left with no reader meaning in Claret. It remains a legal symbol
character, and is the obvious place to put anything added later.

## Lexical rules

### Whitespace

Janet treats space, tab, newline, carriage return, vertical tab, form feed and
NUL as whitespace (`parse.c:34`). Claret adds the comma, which is therefore not
available inside symbols.

### Symbol characters

Janet's symbol set is `A-Z a-z 0-9` plus `!$%&*+-./:<=>?@^_` (the table at
`parse.c:48`). Claret inherits it unchanged.

> **The comment above that table is wrong**, and this specification believed it
> until the reader was written against both. `parse.c:54` lists `\` and `|`,
> which are *not* symbol characters, and omits `%` and `?`, which are. Confirm
> against the bitmask, not the prose: in stock Janet `a|b` reads as `a` followed
> by `(short-fn b)`, and `a\b` is a parse error.

Two of those characters — `!` and `^` — also open reader forms, so their meaning
depends on position:

- **Inside a symbol**, both are ordinary characters. `assoc!` and `a^b` read as
  symbols. This matters immediately: Claret's transient API includes `assoc!`,
  `conj!`, `persistent!`, `disj!`, and `dissoc!`.
- **At the head of a form**, each is a reader character, subject to the
  lookahead rule below.

`|` is not a symbol character, so splice needs no lookahead and carries no
ambiguity: `a|b` reads as `a` followed by `(splice b)`. Claret gains nothing
here that Janet does not already have, which is the point — the character was
free.

### Comments and the shebang

A `;` outside a string runs to end of line. Because `#` is dispatch rather than
a comment, a shebang line — `#!/usr/bin/env claret` — would otherwise read as
dispatch on the tag `!/usr/bin/env`. The reader special-cases a `#!` appearing
at byte offset zero of a source, and treats that line as a comment. Nowhere
else.

## The lookahead rule

Janet already resolves exactly this ambiguity for `@`, and Claret copies the
mechanism. The `atsign` state (`parse.c:588`) consumes the character, examines
one more, dispatches to a container state on a delimiter, and otherwise falls
through to a token — pushing the consumed character back into the buffer so the
symbol reads whole.

| Character | Followed by     | Reads as                      |
| --------- | --------------- | ----------------------------- |
| `!`       | `[` `{` `"` `(` | Mutable container or buffer   |
| `!`       | anything else   | First character of a symbol   |
| `^`       | any             | Parse error: reserved         |
| `#`       | `{` `(` letter  | Set, short fn, tagged literal |
| `#`       | anything else   | Parse error: unknown dispatch |

`|` needs no row: it is not a symbol character, so it is always a prefix.

Reserving `^` costs one thing worth naming: a Janet binding whose name begins
with `^` becomes unreachable from Claret. Those are rare enough to accept, and
the restriction disappears if `^` is later dropped rather than defined.

### Prefix adjacency

A prefix and the form it applies to are one unit. `'`, `` ` ``, `~`, `|` and
`#tag` must all be followed by the start of their argument **on the same line**;
a newline arriving while a prefix is pending is a parse error. A comment does
not excuse the newline that ends it.

`!` is not on that list. It resolves by lookahead rather than by waiting, so a
`!` at the end of a line is simply the symbol `!` and nothing is left pending.

Whitespace within the line is fine — `#list [1 2]` and `' foo` both read. The
newline byte alone terminates. Whether a word tag *requires* that space is left
unspecified; see [still open](#still-open).

This is a rule about newlines rather than about buffering, so it sits
comfortably with the incremental protocol: a chunk boundary may still fall
between `#list` and `[`, and the parser resumes across it unchanged. Janet
imposes no such rule, and what Claret buys by adding it is set out under
[incremental behaviour](#incremental-behaviour).

`^` is the exception, and is exempt. If it ever comes off the reserved list as
metadata, the idiom it would exist to serve puts a metadata map on its own line
above the form it annotates — precisely what adjacency forbids. Exempting it now
costs nothing and keeps that decision available later.

## Strings and buffers

A run of `"` is scanned whole before it is classified, which makes the form
unambiguous:

- **One** quote opens an ordinary string. Escapes are processed; it may not span
  lines. A newline before the closing quote is a parse error, where Janet
  silently drops it (`parse.c:423`) — `"""` is how a string spans lines in
  Claret, so there is nothing left for the quiet behaviour to serve.
- **Two** quotes are the empty string.
- **Three or more** open a raw long string, closed only by a run of the same
  length — the same delimiter-counting Janet applies to backticks
  (`parse.c:545`). No escape processing, newlines permitted.

A long string keeps Janet's post-processing: a leading and trailing end-of-line
are stripped, and the indentation of the opening delimiter is removed from every
line that carries it (`parse.c:352`). That is what lets a long string sit inside
indented code without dragging the indentation into its value.

One consequence has no equivalent in Janet, where backticks serve nothing else:
an empty string cannot be juxtaposed with another string. `["" "a"]` is fine;
`[""" a"]` reads as a long-string opener. In practice the comma being whitespace
makes this easy to avoid, but it is a real rule rather than an accident.

Prefixing either form with `!` yields a buffer. Janet's `atsign` state already
pushes `PFLAG_BUFFER | PFLAG_LONGSTRING` for the long case (`parse.c:600`), so
both are the existing code path under a different character.

## What the reader emits

The reader produces ordinary Janet AST. The right-hand column is what
compilation then does with each form.

| Claret           | Janet AST               | Resulting value                      |
| ---------------- | ----------------------- | ------------------------------------ |
| `(f x)`          | `(f x)`                 | Tuple, compiled as a call            |
| `[1 2 3]`        | `[1 2 3]` bracket tuple | Persistent vector                    |
| `{:a 1}`         | `{:a 1}` struct         | Persistent map                       |
| `#{1 2}`         | `(persimmon/set 1 2)`   | Persistent set                       |
| `#list [1 2]`    | `(persimmon/list 1 2)`  | Persistent list                      |
| `![1 2 3]`       | `@[1 2 3]`              | Array                                |
| `!{:a 1}`        | `@{:a 1}`               | Table                                |
| `!"ab"`          | `@"ab"`                 | Buffer                               |
| `#tuple [1 2]`   | `(tuple 1 2)`           | Tuple                                |
| `#struct {:a 1}` | `(struct :a 1)`         | Struct                               |
| `#(+ $ 1)`       | `(short-fn (+ $ 1))`    | Function                             |
| `'x`             | `(quote x)`             | Unchanged                            |
| `` `x ``         | `(quasiquote x)`        | Unchanged                            |
| `~x`             | `(unquote x)`           | Unchanged                            |
| `|x`             | `(splice x)`            | Compiler adapts persistent sequences |

Three rows carry consequences.

**Sets and lists have no Janet AST**, so unlike vectors and maps they cannot be
left to the compiler — the reader must emit a constructor call, and that name
has to resolve. The patch binds Persimmon's whole API into the core environment
under a `persimmon/` prefix, so it resolves everywhere without the loader doing
anything; see [building and linking](#building-and-linking). These emitted names
are an internal representation. Claret source normally reaches the same
operations through literals or the unqualified and `claret/` APIs.

**`#tuple` and `#struct` emit calls**, which means they are ordinary code:
inside a quasiquote they are data like any other call, so `` `(f ~#tuple [x]) ``
needs the unquote. That is the same rule Janet already has for `,(tuple 'x)`,
and nothing depends on it being smoother; see
[the conversion policy](#the-conversion-policy) for why this stopped being
pressing.

**Splice crosses a representation boundary.** `JOP_PUSH_ARRAY` consumes a
Janet indexed view, which Persimmon vectors and lists cannot provide. In Claret
mode, `janetc_splice` compiles its operand through `claret/to-indexed` before
marking the result as spliced. The prelude helper copies only persistent
sequences to a temporary array and leaves every other value to Janet's ordinary
validation. Placing this after macro expansion preserves quoted AST and covers
macro-generated splice forms. It keeps `indexed?` truthful and requires no VM
change.

## The compiler patch

### The four sites

Three collection sites are in `compile.c`, all in value position. The fourth is
the splice operand boundary in `specials.c`.

| Site                                             | Change                   |
| ------------------------------------------------ | ------------------------ |
| `janetc_tuple` — bracket tuple in value position | build a vector           |
| `janetc_value` — `JANET_STRUCT`                  | build a map              |
| `janetc_value` — empty bracket tuple             | build an empty vector    |
| `janetc_splice` — active splice operand          | call `claret/to-indexed` |

The third exists because the empty-tuple test precedes the bracket-flag test
(`compile.c:879`), so `[]` never reaches `janetc_tuple` and would otherwise
compile to `()`.

Behaviour is conditional per compilation unit, since Janet's own core uses
bracket tuples as tuples. The patch keys off a `:claret` dyn; the loader drives
it from the file extension, which draws a cleaner interop boundary than a
whole-process switch.

### How a collection is built

**There is no opcode for a persistent vector, and none is needed.** Rather than
`janetc_maker` and a `JOP_MAKE_*`, the patch emits an ordinary call to the
constructor sitting in a constant slot. Adding an opcode would have meant
touching the enum, the dispatch table, the `VM_OP` body and the assembler's
tables — the bytecode format, in other words. The call costs none of that, and
`janetc_call` contributes splices, arity checking and tail calls for free.

**Constant literals fold, and the folded value marshals.** When every argument
is constant the constructor runs at compile time and the collection is embedded
as a constant, exactly as `janetc_maker` folds tuples and structs
(`compile.c:698`). `(defn f [] [1 2 3])` compiles to `ldc ret`, so a literal
does not allocate on each evaluation. Folding is safe despite the collector not
tracing compiler slots, because `janet_collect` runs only from a VM safepoint
(`vm.c:94`) and no bytecode executes while the compiler has control. The result
survives `make-image` / `load-image`, because Persimmon's abstract types define
`marshal` and `unmarshal` and register themselves
(`persimmon/src/bind/janet/wrapper.c:457` and `:1959`). Had they not, folding
would be off the table and `jeep build` would break on the first literal in
`main`.

**Persimmon does not need to be in scope.** The constructors are reached as C
symbols, so nothing resolves by name for `[]` or `{}`, and the registry entries
exist only so the cfunction constants marshal.

### The conversion policy

**Only evaluated positions build Persimmon collections; quoted data is Janet
AST.**

This is the rule the patch turns on, and the obvious alternative — also convert
inside `quote` and `quasiquote`, so that a quoted literal is a literal — is
wrong. The reason is worth stating carefully, because it is not obvious.

**A macro body is compiled when its `defmacro` is compiled**, and a quasiquote
in it compiles into instructions that *construct* a structure when the macro
later runs. So `` ~(fn [x] ,body) `` is not a template stamped out at expansion
time; compiling it is what decides what `[x]` will build. With quasiquote
converted, `[x]` builds a vector, and because it is wholly constant it is even
folded — the vector ends up in the macro's own constants table:

```
janet-side constants:  @[x fn]
claret-side constants: @[fn <persimmon/vector [x]>]
```

The macro then returns `(fn <persimmon/vector [x]> …)` and the generated `fn`
cannot compile. `'(fn [x] …)` fails the same way, for the same reason.

So the distinction that matters is **evaluated versus quoted**, not
value-versus-binding position. A bracket tuple inside `quote` or `quasiquote` is
Janet AST being constructed; it becomes a vector *later*, when the code it
belongs to is compiled, which is exactly when it should. Measured:

| Convert in                 | Claret macro emits `fn` | Claret macro emits a vector | `(eval '(fn [x] …))` | `'[a b]` |
| -------------------------- | ----------------------- | --------------------------- | -------------------- | -------- |
| value + quote + quasiquote | **fails**               | —                           | **fails**            | vector   |
| value + quote              | works                   | vector                      | **fails**            | vector   |
| **value only**             | works                   | vector                      | works                | tuple    |

The second column is what makes this a free win rather than a compromise: a
Claret macro writing `` `[1 2 3] `` *still* yields a vector, because the bracket
tuple it builds is emitted into the generated code and that code is compiled
under Claret rules at the call site. Nothing is lost by leaving quasiquote
alone.

The whole cost is the last column: `'[a b]` is a bracket tuple, so a vector of
symbols is written `['a 'b]`. Quoting is otherwise unaffected, and the round
trip stays coherent because `(eval '[1 2])` still yields a vector — the AST is
quoted, and evaluating that AST builds the collection.

### Macros across the boundary

A macro works whichever side of the boundary it was compiled on, by two
different routes:

- **Janet macros** were compiled without the flag, so they hand back real
  bracket tuples, and a bracket tuple arriving in a binding position is consumed
  by its special form before `janetc_value` ever dispatches on type.
- **Claret macros** are safe because quasiquote leaves their bracket tuples
  alone, per the policy above.

Worth knowing for the prelude: a Janet `let` would survive a vector in its
bindings even without any of this, because `let` is a macro that reads them with
`length` and `in`, which a persistent vector answers through the
`get`/`next`/`length` protocol. `fn` is a compiler special with a hard
requirement — and it cannot be shadowed, since it has no environment binding.
That asymmetry is why the conversion has to happen in the compiler rather than
being papered over in a prelude.

### The cost to interop

A Janet macro that emits a bracket tuple **as a value** has that tuple become a
vector in Claret code, because at that point it is indistinguishable from one
written in Claret source.

The blast radius is small — the surviving bracket tuples are values, `def`/`var`
patterns, or `fn` params, and the last two are consumed by their special forms.
Vectors index and count like tuples, so most such macros keep working; one
calling `tuple?` on its own output would not. It should be a deliberate decision
rather than a discovery, which is why it is written down here.

### Building and linking

Persimmon must be compiled **into the core**, not loaded as a native, because
the compiler needs its constructors at compile time and `import` is far too
late. The build copies it into its disposable Janet tree at `src/persimmon/`,
mirroring the layout in the Persimmon repo so that `wrapper.c`'s relative
include still resolves, and adds it to `JANET_CORE_SOURCES`.

**Registration has to be prefixed.** `[]` and `{}` need no binding at all, since
the compiler reaches those constructors as C symbols, but `#{}` and `#list`
are constructor calls the reader emits. The prelude also needs a stable way to
capture the underlying functions, and Janet modules need an interoperability
API for manipulating Claret values without adopting Claret's environment.
Persimmon cannot simply be defined into the core environment, because
`janet_cfuns_ext` defines the *unprefixed* name — of its exports, `map` and
`has-key?` would land on top of Janet's own, and `set`, `list` and `vec` would
claim names Janet leaves free. So the bindings are made once into a scratch
table and copied across under `persimmon/`.

That namespace is deliberately the low-level escape hatch, not Claret's public
surface. `lib/prelude.janet` publishes the supported operations under
unqualified and `claret/` names, with constructor names chosen to avoid
collisions. A function added to Persimmon appears automatically in the raw
namespace, but becomes Claret API only when the prelude adopts it explicitly.

Two traps in doing that, both worth knowing before touching this code:

- **`janet_load_libs` serves two different jobs**, which is why
  `janet_core_cfuns_ext` has two variants selected by `JANET_BOOTSTRAP`. At
  bootstrap it fills the core environment, where a binding is an entry table
  `{:value … :doc … :source-map …}`. At runtime it fills the dictionary that
  resolves symbols while the core image is unmarshalled, which wants the bare
  value. Storing an entry in the second yields a binding whose value is a
  binding — visible only as `(type persimmon/set)` returning `:table`, long
  after the mistake.
- **Registration must happen once**, because `janet_registry_put` appends
  without checking for an existing entry. The copy, by contrast, has to run for
  every environment `janet_load_libs` is handed.

The abstract types must also be registered, so that folded constants can be
unmarshalled.

Janet 1.41.2 is vendored cleanly under `deps/janet`. `jeep build` first copies
that tree to `_build/janet-stock` and builds the unmodified benchmark baseline.
It separately copies Janet to `_build/janet`, copies Persimmon alongside the
core sources, applies `res/patches/janet-1.41.2.patch`, and builds the patched
runtime and `_build/claret`. Bestline is vendored under `deps/bestline` and
linked only into the Claret launcher. No vendored tree is modified by a build.

### Module loading

Importing `init.janet` installs `lib/loader.janet` into the active
`module/loaders` and `module/paths` tables. The registration is idempotent and
supports both extensionless imports and explicit `.claret` paths.

The loader compiles `lib/prelude.janet` once under Janet rules, then creates a
fresh environment for each Claret module, merges the prelude without a prefix,
sets that environment's `:claret` dynamic, and calls `dofile` with a fresh
Claret reader. `compile.c` therefore sees the flag only in that compilation
unit. Janet's source loader creates its own root-based environment, so a Janet
module imported from Claret remains Janet; a Janet macro used at a Claret call
site still emits AST that the Claret compiler interprets normally.

### Command-line entry point

`bin/claret.janet` installs the loader and owns script dispatch, `-e` evaluation,
argument forwarding, and the REPL. Every interactive and evaluated form uses a
fresh Claret environment and reader; `.claret` scripts use the Claret loader,
while explicitly executed or imported `.janet` files retain Janet semantics.

The build evaluates that entry module with the patched bootstrap interpreter.
`res/tools/embed.janet` marshals its exported `main` function into a generated C
byte array, and `src/main.c` initialises the Janet runtime, unmarshals the
function, supplies the native argument vector and runs it in a fiber. The
resulting `_build/claret` therefore does not need the checkout's Janet source
files to start, evaluate Claret code, or provide its REPL.

The launcher also replaces Janet's bootstrap `getline` binding before it calls
`janet_core_env`, using the same replacement hook as Janet's own shell. Its
replacement is backed by vendored Bestline and therefore reaches the existing
Janet `repl` function without maintaining a second REPL loop. The adapter adds
the newline expected by Janet's parser, falls back cleanly for pipes and dynamic
input/output files, completes symbols from the active environment, and turns
Bestline's SIGINT/SIGQUIT handoff back into Janet's `:cancel` result. Interactive
history is stored in `~/.claret_history`, or the path named by
`CLARET_HISTORY`.

### Pretty printing

Janet's REPL formats results directly through `janet_pretty_one`, rather than
calling the environment's `pp` binding, so a prelude-only printer would leave
interactive output unchanged. The maintained patch makes that printer consult
the same per-environment `:claret` flag as the compiler.

Persistent vectors, maps, sets and lists print as `[]`, `{}`, `#{}` and
`#list []`. Janet's explicitly requested types print as `![]`, `!{}`,
`#tuple []`, `#struct {}` and `!""`. Formatting remains recursive and retains
Janet's depth limits, multiline layout, truncation, colour and cycle markers.
Map keys and set elements are sorted for deterministic output. With no Claret
flag, every path remains Janet's original printer.

## The type boundary

Persimmon collections travel through Janet's core on the `get`/`next`/`length`
protocol, which carries more of it than expected. What follows is measured, not
inferred, against a persistent vector and map. None of it is changed by the
fork; see [what the fork does not buy](#what-the-fork-does-not-buy).

**Works through the core protocols.** `length`, `first`, `last`, `each`/`seq`,
`reduce`, `sum`, and `find` operate directly. Janet's `map`, `filter`, `take`,
`take-until`, `reverse`, `partition`, `keys`, `pairs`, and `values` also accept
the values but originally returned Janet arrays; the Claret prelude now wraps
that divergent surface so persistent inputs produce the policy described
below. Dictionary operations such as `merge` accept persistent maps, but
`merge` still produces a Janet table and remains an open API decision.

**Silently wrong without the prelude — the dangerous category.**

- `drop` and `drop-until` return the input unchanged. `(drop 1 v)` gives back
  the whole vector, with no error.
- `match` never matches. Its generated code gates on `indexed?`, so a vector
  falls through to nil. The gate is built at `boot.janet:1994` as
  `['if [indexed? parent-sym] [length parent-sym]]`, splicing the *function
  values* rather than symbols — which is why rebinding `indexed?` in the prelude
  cannot fix it, and why `match` itself must be shadowed. Two scans of
  boot.janet plus direct reading found no other macro of this kind.

**Fails loudly without a boundary shim.** `slice` and `apply` want a contiguous
view, and `splice` is a VM opcode with the same requirement; all three now have
Claret boundaries. `sort` wants a mutable setter and still fails on persistent
collections. Whether Claret should provide an immutable sorting operation, and
under what name, remains open.

The prelude shadows `match`, `slice`, `apply`, the `take` and `drop` families,
`reverse`, `map`, `filter`, `partition`, `keys`, `pairs` and `values`.
Operations that select or reorder a persistent vector or list preserve its
type. General transformations and projections from any Persimmon collection
produce Claret's default sequence, a persistent vector; `partition` also uses
persistent vectors for its groups. Explicit Janet inputs retain Janet's array
results. The compiler calls `claret/to-indexed` at active splice operands. `indexed?`
remains unchanged and therefore continues to state its real contiguous-memory
contract.

Only this divergent surface is split into explicit core namespaces. Its
unqualified names and `claret/` names select the Claret implementations;
`janet/` names retain the captured upstream functions. `match` uses macro
wrappers in both namespaces so the choice is preserved during expansion. Core
operations with identical semantics keep their ordinary Janet name rather than
being mechanically duplicated.

Persimmon is Claret's collection implementation, not its source-level owner.
The prelude therefore exports its persistent operations under unqualified and
`claret/` names: `assoc`, `dissoc`, `conj`, `disj`, `into`, the transient
operations, `rest`, `has-key?`, `to-array`, and `to-table`. The dynamic
constructors are `vector`, `list`, `hash-map`, and `hash-set`; their explicit
spellings are `claret/vector`, `claret/list`, `claret/hash-map`, and
`claret/set`. These names avoid colliding with the `map` transformation and
Janet's `set` special form. The underlying `persimmon/` bindings remain
available as an implementation and interoperability API. The reader's list and
set forms and the prelude implementation continue to target those raw bindings
internally.

Claret also shadows `type` to state which language owns a value's public type.
Persimmon's persistent collections and transients become `:claret/vector`,
`:claret/list`, `:claret/map`, `:claret/set` and their transient counterparts.
Janet's native runtime types become `:janet/number`, `:janet/array`,
`:janet/tuple`, and so on. Other abstract types retain the qualified keyword
registered by their defining library; calling every abstract a Janet type would
erase precisely the ownership distinction this function exists to expose.
`claret/type` is the explicit form, while `janet/type` returns Janet's exact
upstream result (including Persimmon's underlying `:persimmon/...` names). As
with every prelude binding, this affects Claret compilation environments only;
an imported `.janet` module continues to see Janet's unqualified `type`.

## Parser protocol

The reader object is consumed by `run-context` through six methods: `:consume`,
`:produce`, `:status`, `:has-more`, `:eof` and `:flush`. Error reporting adds
`:error` and `:where`, and chunk callbacks use `:where` and `:state` to build
REPL prompts. The full method table Janet's own parser exposes is at
`parse.c:1281`.

An ordinary table serves, because every call the protocol makes is either
`(p :method)` — which a table answers by indexing itself — or Janet's
method-call syntax. Three details are load-bearing:

- **`:error` is a method, not a field.** `bad-parse` prints `(:error p)`
  (`boot.janet:2554`), and a keyword at the head of a form is always a method
  call: it invokes the value with `p` as its first argument, and yields nil for
  a value that is not callable. A parser that stores its message under `:error`
  reports every parse error as nil. Claret's keeps it under `:err`.
- **`:error` must also clear and flush**, as `janet_parser_error` does
  (`parse.c:744`). `run-context` calls `:consume` again immediately afterwards,
  and a parser still holding the message has no way to say so.
- **`:consume` returns the number of bytes it read**, and must stop at the byte
  that caused an error rather than running to the end of the buffer
  (`parse.c:911`). `run-context` advances its own index by that return value, so
  reading resumes at the byte after the offending one — which is why a parse
  error costs one byte of source and not the rest of the line.

### Source maps

Called with a truthy second argument, `:produce` must return a **one-element
tuple whose source map is set** — `run-context` destructures it as
`[(in tup 0) ;(tuple/sourcemap tup)]` (`boot.janet:2731`). Use `tuple/setmap`.

Every tuple the reader synthesises needs a source map, not just the outermost
one, or errors inside a collection literal report line zero.

### Incremental behaviour

Chunk boundaries are arbitrary: `dofile` reads 4096 bytes at a time, so one can
land between `#` and `l`, or between `#list` and `[`, with no newline anywhere
near. A pending prefix therefore has to survive across `:consume` calls whatever
the language permits. Janet's `atsign` state is the same shape — consuming a
lone `@` leaves the parser `:pending`, waiting for bytes that may arrive in the
next chunk or ten seconds later at a prompt.

What prefix adjacency changes is what happens when the next byte is a newline.
Without the rule, a line ending in `#list` leaves the parser pending and
silent — and the default REPL prompt will not show it, because
`parser_state_delimiters` (`parse.c:1179`) reports only parens, brackets, braces
and strings:

```
after @      delimiters=""   has-more=false  status=:pending
after '      delimiters=""   has-more=false  status=:pending
after [1 2   delimiters="["  has-more=false  status=:pending
```

The prompt looks fresh, the parser is waiting, and the next form typed is
swallowed as the prefix's argument. Janet has this today with a trailing `@` or
`'`; Claret has more prefix characters, so it would meet it more often. Making
newlines significant reports the error where it happened instead.

## Prototype milestone

The first runnable prototype is complete. The reader emits faithful collection
and binding AST and is checked against Janet's parser where the languages
overlap. The patch constructs and prints persistent values without changing the
VM or bytecode format. The loader keeps Claret and Janet compilation units
separate. The embedded executable runs scripts and `-e` forms, supplies a
Bestline-backed REPL, and contains everything needed at runtime. An executable
example exercises the public collection API, and the paired benchmark harness
measures that executable against stock Janet 1.41.2.

“Complete” here means that the architecture is proven and the language can be
used end to end. It does not mean stable or production-ready: the choices below
remain open, known collection API gaps remain, and release/distribution policy
has not been settled.

## Still open

- **Whitespace after a word tag.** `#list[1 2]` reads today, because `[` is not
  a symbol character and terminates the tag token on its own. Requiring the
  space — leaving `#{` and `#(` as the only adjacent dispatch forms — is the
  likely rule, and nothing in the grammar forces the question either way, so it
  stays unspecified until it matters.
- **Whether `^` survives.** Reserved for now, and already exempt from prefix
  adjacency so the decision stays open. If it becomes metadata, the only
  mechanism available is positional sugar over `def`'s attribute table
  (`specials.c:308`), because Janet values have no metadata slot — tuples carry
  a source map and flags, nothing else does.
- **User-defined tags.** Whether `#` accepts anything beyond the built-in set,
  and if so whether tags are namespaced as in edn.
- **Argument shapes.** Whether `#tuple` and `#list` also accept `( )`, or only
  `[ ]`.
- **Immutable sorting.** Janet's `sort` mutates through an indexed setter and
  therefore rejects persistent vectors and lists. Claret needs to decide
  whether `sort` should instead return a persistent vector, whether lists
  preserve their type, or whether the immutable operation should have a
  distinct name.
- **Persistent dictionary producers.** Janet's `merge` accepts a persistent map
  but returns a mutable Janet table. The same audit that established the
  sequence prelude needs to define which dictionary-producing operations belong
  in Claret and what persistent result type each should return.

## Settled

**General sequence results are vectors.** Type-preserving operations keep a
vector a vector and a list a list. General transformations and dictionary
projections return a persistent vector when their primary input is a Persimmon
collection; explicit Janet inputs retain Janet's ordinary result types.

**Divergent core operations have explicit owners.** Unqualified and `claret/`
bindings select Claret semantics, and `janet/` bindings select the captured
upstream implementation. Claret's `type` follows the same rule and reports
language-owned values under `:claret/` or `:janet/`; `janet/type` remains the
raw runtime query.

**Persimmon is an implementation namespace.** Normal Claret source uses
unqualified or `claret/` collection operations. `persimmon/` remains available
as a low-level escape hatch and as an interoperability API for Janet modules;
the reader also uses it internally for list and set constructor calls. It is
not the documented owner of Claret's source-level collection API.

**Sets and lists resolve through the core.** The reader emits calls to
`persimmon/set` and `persimmon/list`; the patched core registers those names in
every environment, independently of the module loader.

**A small fork, not a lowering pass.** The compiler is where a bracket tuple's
position is already known, so collection construction costs three sites and no
special handling for binding forms. The fourth site adapts splice operands
without changing the VM. See [why a fork](#why-a-fork) and
[the lowering pass](superseded.md#the-lowering-pass).

**The conversion policy is value positions only.** Quote and quasiquote build
Janet AST and are left alone. Converting inside them breaks macro-generated
binding forms and quoted code alike; see
[the conversion policy](#the-conversion-policy).

**No *drastic* fork.** Widening `indexed?` means replacing a contiguous-memory
contract across 34 call sites. The reasons are technical rather than about
maintenance capacity, and they are unaffected by the small fork; see
[what the fork does not buy](#what-the-fork-does-not-buy).

**Out-of-range calls are a loud error.** This was open while Persimmon was
lenient where Janet is strict — `(v 9)` returned nil where `([:a :b :c] 9)`
panicked. Persimmon `bda9ffe` aligned the collections with Janet's, so as of
`c8c3482` an out-of-range call panics with the same shape of message Janet
gives, `get` still returns nil, and `in` still panics. Persimmon's indexing is
the more permissive of the two by one detail: it accepts negative indices, so
the range in the message reads `[-3, 3)` rather than `[0, 3)`.

**`persimmon/first` is gone** (`43f28c9`). It was list-only, which put it in
conflict with Janet's core `first` — `(in xs 0)` — on exactly the types where
both worked. Core `first` handles vectors and lists, and `rest` remains
list-only because it is the cons operation: O(1) on a list, and on a vector
either an O(n) copy or a seq abstraction Persimmon does not have.
