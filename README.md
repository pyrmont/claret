# Claret

Claret is a dialect of the [Janet][] programming language. It keeps Janet's
runtime and module system, supplies its own reader and patches collection
construction, splice operands and pretty-print notation.

[Janet]: https://janet-lang.org

> [!WARNING]
> Claret is an experimental prototype. There are likely to be bugs and gaps in
> its implementation, and its language and APIs may change without notice. It
> is not ready for production use.

Collection literals build **persistent immutable** data structures rather than
Janet's tuples and structs, and the surface syntax is rearranged — `;`
comments, `#` dispatches, `,` is whitespace, `!` marks the mutable types.

```
; a comment

(def config {:host "localhost", :port 8080})   ; a persistent map
(def ports [8080, 8081, 8082])                 ; a persistent vector
(def cache !{})                                ; a Janet table

(print """
       Raw strings are delimited by three or more quotes.
       """)
```

## Status

The reader, compiler patch, patched Janet 1.41.2 build, module loader, embedded
command-line entry point, Bestline-powered Claret REPL, pretty printer and
compatibility prelude are written and tested.

`lib/reader.janet` is a parser object that `run-context`, `dofile` and `repl`
accept as `:parser`. It emits faithful Janet AST, checked against Janet's own
parser for source valid in both languages. The compiler adds one explicit
indexed-representation conversion when it compiles a splice operand. Driven
against a patched Janet it runs Claret end to end — all five collection types,
binding forms, destructuring, tags, short functions and macros that generate
binding forms.

## Usage

`jeep build` produces `_build/claret`, a self-contained patched Janet binary
with Persimmon compiled into its core and the Claret reader, loader, and
prelude embedded. Running it with no script starts the Claret REPL. It can also
evaluate source or execute either Claret or Janet files:

```sh
_build/claret
_build/claret -e '(print (type [1, 2, 3]))'
_build/claret path/to/program.claret arg
```

For a complete example using persistent literals and transformations:

```sh
_build/claret examples/frequencies.claret
_build/claret examples/frequencies.claret apple pear apple
```

See [examples/frequencies.claret](examples/frequencies.claret) for the source.

The interactive REPL uses [Bestline][] for UTF-8 editing, command history,
history search, and Janet-environment tab completion. History defaults to
`~/.claret_history`; set `CLARET_HISTORY` to use a different file.

[Bestline]: https://github.com/jart/bestline

## Development

Build the patched runtime, then run the suites through it:

```sh
jeep build
jeep test --janet _build/janet/build/janet
```

The build step is intentionally explicit. The host Janet cannot run most of the
suites because it does not contain Persimmon's core bindings or Claret's
compiler and printer patches. The tests use the patched Janet executable rather
than `_build/claret` because Jeep passes Janet-specific command-line options to
its test interpreter; the CLI suite exercises `_build/claret` directly.

The build also produces an unmodified Janet executable for performance
comparisons. Run the paired benchmarks with:

```sh
_build/janet-stock/build/janet res/bench/run.janet
```

See [res/bench/README.md](res/bench/README.md) for the workloads and controls.

## Implementation

Claret is a **small fork of Janet**: three collection-construction sites in
`compile.c`, one splice boundary in `specials.c`, and collection notation in
`pp.c`. It is delivered as six pieces:

1. a parser object implementing Janet's parser protocol,
2. those compiler changes, which construct Persimmon collections in value
   position and adapt persistent splice operands,
3. a prelude, for namespaced Claret and Janet variants of the core functions
   whose collection behaviour differs,
4. a module loader registered for `.claret` files, and
5. a dialect-aware pretty printer used by `pp` and the REPL, and
6. a binary — a patched Janet with Persimmon compiled in and the Claret entry
   point embedded.

The reader emits ordinary Janet AST for collection and binding forms, so every
Janet macro and binding form works untouched. The compiler is what assigns
meaning to a bracket tuple, which is why the conversion belongs there — by the
time one reaches `janetc_tuple`, a parameter list or destructuring pattern has
already been consumed by its own special form, so what is left is definitionally
a value. The splice special is the other boundary: the compiler calls the
prelude's indexed conversion because Janet's splice opcode requires contiguous
storage.

Pretty printing follows the same surface syntax recursively: persistent
vectors and maps use `[]` and `{}`, lists and sets use `#list []` and `#{}`,
and Janet arrays, tables, tuples, structs, and buffers use Claret's explicit
`!` or `#tuple`/`#struct` forms. Janet modules retain Janet notation.

The bytecode, the VM and the module system are stock, and the conversion is
per-compilation-unit, so a Claret module and a Janet module remain
indistinguishable once loaded and can import each other freely.

The persistent collections come from [Persimmon][], a C library providing a
vector, list, map and set, with a Janet binding that registers them as abstract
types.

[Persimmon]: https://github.com/pyrmont/persimmon

## Interoperability

Importing the package installs `.claret` support in the current process:

```janet
(import ./init :as claret) # from this checkout
(import ./path/to/module)  # resolves module.claret
```

Installed copies use `(import claret)` for the first line. Claret modules get
the Claret reader, compiler mode, and prelude; `.janet` modules remain stock,
including when imported by Claret.

The prelude provides Claret- and Janet-specific behaviour that is exposed in
three ways. The unqualified name and `claret/` name select Claret semantics,
while `janet/` selects the original core function. For example, `map` and
`claret/map` produce a persistent vector from a persistent collection, whereas
`janet/map` has Janet's original array result. The same split covers `match`,
`slice`, `apply`, the take and drop families, `reverse`, `filter`, `partition`,
and the dictionary projections.

Persistent collection operations also belong to Claret's public API. Use
`assoc`, `conj`, `into`, `transient`, and their `claret/`-prefixed versions in
Claret code. Dynamic constructors are `vector`, `list`, `hash-map`, and
`hash-set`, with explicit forms `claret/vector`, `claret/list`,
`claret/hash-map`, and `claret/set`. For example:

```clojure
(into [] (range 5))
(claret/assoc {:name "Janet"} :name "Claret")
```

`type` also makes the ownership boundary explicit in Claret code:

```clojure
(type [1, 2, 3])        ;; => :claret/vector
(type ![1, 2, 3])       ;; => :janet/array
(janet/type [1, 2, 3])  ;; => :persimmon/vector — the underlying runtime name
```

Persimmon-backed language types are reported under `:claret/`, Janet's native
runtime types under `:janet/`, and abstracts owned by other libraries retain
their registered type keyword. `claret/type` is the explicit spelling of the
unqualified default. This policy is confined to Claret environments;
unqualified `type` in a `.janet` module remains Janet's function.

## Further Reading

- [notes/design.md](notes/design.md) — the record of Claret's design process.
- [notes/superseded.md](notes/superseded.md) — rejected designs whose constraints
  still explain the current architecture.
- [res/patches/janet-1.41.2.patch](res/patches/janet-1.41.2.patch) — the maintained
  compiler and core-registration patch.

## License

Claret is licensed under the MIT License. See [LICENSE](LICENSE) for more
details.
