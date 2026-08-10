(import ../deps/testament :prefix "")
(import ../lib/reader)

# Drive the reader the way `run-context` does, and return the forms it produced
# together with the first error, if any. `chunk-size` splits the source so that
# a chunk boundary can be placed anywhere.
(defn- read-all
  [src &opt chunk-size]
  (default chunk-size (max 1 (length src)))
  (def p (reader/new))
  (def forms @[])
  (var err nil)
  (def len (length src))
  (var pos 0)
  (while (and (< pos len) (not err))
    (def stop (min len (+ pos chunk-size)))
    (def chunk (string/slice src pos stop))
    (var i 0)
    (while (< i (length chunk))
      (+= i (:consume p chunk i))
      (while (:has-more p) (array/push forms (:produce p)))
      (when (= :error (:status p))
        (set err (:error p))
        (break)))
    (set pos stop))
  (unless err
    (:eof p)
    (while (:has-more p) (array/push forms (:produce p)))
    (when (= :error (:status p)) (set err (:error p))))
  [forms err])

# A tuple, so that `deep=` against a literal in this file compares equal.
(defn- forms [src] (tuple ;(first (read-all src))))
(defn- form [src] (first (forms src)))
(defn- err [src] (last (read-all src)))

# `deep=` compares tuples by content and ignores whether they are bracketed, so
# it cannot tell `[1 2]` from `(1 2)` — exactly the distinction the reader now
# exists to preserve. Printing shows it.
(defn- shape [x] (string/format "%p" x))

### Faithfulness
###
### The reader emits ordinary Janet AST. For source that is valid in both
### languages, that means it must agree with Janet's own parser, bracket-ness
### and all.

(deftest the-reader-agrees-with-janets-parser
  (each src ["(defn double [x] (* x 2))"
             "(let [a 1 b 2] (+ a b))"
             "(loop [i :range [0 3]] i)"
             "(def [p q] [10 20])"
             "{:a [1 2] :b {:c 3}}"
             "[1 [2 [3]]]"
             "(fn [& args] args)"
             "[]"
             "{}"]
    (is (= (shape (parse src)) (shape (form src))) src)))

### Collection literals

(deftest bare-delimiters-emit-janets-own-aggregates
  # A bracket tuple and a struct, which the compiler reads as a vector and a
  # map. Nothing here is a call.
  (is (= "[1 2 3]" (shape (form "[1 2 3]"))))
  (is (= :brackets (tuple/type (form "[1 2 3]"))))
  (is (= "{:a 1 :b 2}" (shape (form "{:a 1 :b 2}"))))
  (is (struct? (form "{:a 1 :b 2}")))
  (is (= "[]" (shape (form "[]"))))
  (is (= "{}" (shape (form "{}")))))

(deftest sets-and-lists-have-no-janet-aggregate-so-they-are-calls
  (is (deep= '(persimmon/set 1 2) (form "#{1 2}")))
  (is (deep= '(persimmon/list 1 2) (form "#list [1 2]")))
  (is (deep= '(persimmon/set) (form "#{}")))
  (is (= :parens (tuple/type (form "#{1 2}")))))

(deftest parens-are-unchanged
  (is (deep= '(+ 1 2) (form "(+ 1 2)")))
  (is (= :parens (tuple/type (form "(+ 1 2)")))))

(deftest bang-reaches-janets-mutable-types
  (is (deep= @[1 2] (form "![1 2]")))
  (is (deep= @{:a 1} (form "!{:a 1}")))
  (is (deep= @"ab" (form `!"ab"`)))
  (is (deep= @[1 2] (form "!(1 2)")))
  (is (deep= @"ab" (form `!"""ab"""`))))

(deftest tags-reach-janets-flat-immutable-types
  # These have to be calls: the aggregates they name are spoken for by the bare
  # delimiters, so there is nothing left to emit that means "a real tuple".
  (is (deep= '(tuple 1 2) (form "#tuple [1 2]")))
  (is (deep= '(struct :a 1) (form "#struct {:a 1}"))))

(deftest tags-do-not-require-a-space
  (is (deep= '(persimmon/list 1 2) (form "#list[1 2]"))))

(deftest tags-accept-only-their-own-delimiter
  (is (= "dispatch tag expects []" (err "#tuple (1 2)")))
  (is (= "dispatch tag expects {}" (err "#struct [1 2]")))
  (is (= "dispatch tag expects []" (err "#list :a"))))

(deftest unknown-tags-are-an-error
  (is (= "unknown dispatch tag #nope" (err "#nope [1]")))
  (is (= "unknown dispatch" (err "#, 1"))))

(deftest short-fn-moves-under-dispatch
  (is (deep= '(short-fn (+ $ 1)) (form "#(+ $ 1)"))))

(deftest odd-numbered-key-value-literals-are-an-error
  (def msg "map, table and struct literals expect an even number of arguments")
  (is (= msg (err "{:a}")))
  (is (= msg (err "!{:a}")))
  (is (= msg (err "#struct {:a}"))))

### Prefixes

(deftest prefixes-expand-to-their-forms
  (is (deep= '(quote x) (form "'x")))
  (is (deep= '(quasiquote x) (form "`x")))
  (is (deep= '(unquote x) (form "~x")))
  (is (deep= '(splice x) (form "|x")))
  (is (deep= '(quote (quote x)) (form "''x")))
  (is (deep= '(quasiquote (a (unquote b) (splice c))) (form "`(a ~b |c)"))))

(deftest quoting-a-literal-leaves-it-as-ast
  # Under the conversion policy a quoted literal stays a bracket tuple, and
  # becomes a vector only if that AST is later compiled.
  (is (= "(quote [1 2])" (shape (form "'[1 2]"))))
  (is (= "(quasiquote [1 (unquote x)])" (shape (form "`[1 ~x]")))))

(deftest a-prefix-and-its-form-must-share-a-line
  (def msg "expected a form on the same line as its prefix")
  (is (= msg (err "'\nfoo")))
  (is (= msg (err "#list\n[1]")))
  (is (= msg (err "~\nfoo")))
  # Whitespace within the line is fine.
  (is (deep= '(quote foo) (form "'   foo")))
  # A comment does not excuse the newline.
  (is (= msg (err "' ; note\nfoo"))))

(deftest caret-is-reserved
  (is (= "the character ^ is reserved" (err "^meta")))
  # But it remains an ordinary symbol character.
  (is (= 'a^b (form "a^b"))))

### Lexical rules

(deftest comma-is-whitespace
  (is (= "[1 2 3]" (shape (form "[1,2,,3]"))))
  (is (= "{:a 1 :b 2}" (shape (form "{:a 1, :b 2}")))))

(deftest semicolon-comments-run-to-end-of-line
  (is (deep= '(foo) (form "; a comment\n(foo)")))
  (is (deep= '(a b) (form "(a ; note\n b)"))))

(deftest bang-and-caret-are-symbol-characters
  (is (= 'assoc! (form "assoc!")))
  (is (= '! (form "!")))
  (is (deep= '[persistent! conj! disj!] (forms "persistent! conj! disj!")))
  # `%` and `?` are symbol characters too, though parse.c's comment omits them.
  (is (= 'empty? (form "empty?")))
  (is (= '% (form "%")))
  # `|` is not one, in Janet or in Claret, so a splice needs no lookahead.
  (is (deep= '[a (splice b)] (forms "a|b")))
  # `\` is not one either.
  (is (= "unexpected character" (err "a\\b"))))

(deftest atsign-has-no-reader-meaning
  (is (= '@sym (form "@sym"))))

(deftest tokens-read-as-janet-does
  (is (deep= [1 -2 16 1000 true false nil :kw 'sym]
             (forms "1 -2 0x10 1e3 true false nil :kw sym")))
  (is (= "symbol literal cannot start with a digit" (err "1abc\n"))))

(deftest a-shebang-is-only-a-comment-at-the-start-of-a-source
  (is (deep= '[(ok)] (forms "#!/usr/bin/env claret\n(ok)")))
  (is (= "unknown dispatch" (err "(a)\n#!/usr/bin/env claret\n"))))

### Strings

(deftest quote-runs-are-classified-by-length
  (is (= "hi" (form `"hi"`)))
  (is (= "" (form `""`)))
  (is (= `raw " string` (form `"""raw " string"""`)))
  (is (deep= ["" "a"] (form `["" "a"]`)))
  # An empty string cannot be juxtaposed with another: the run opens a long one.
  (is (deep= [" a"] (form `[""" a"""]`))))

(deftest ordinary-strings-process-escapes
  (is (= "AB\n" (form `"\x41B\n"`)))
  (is (= "invalid string escape sequence" (err `"\q"`))))

(deftest ordinary-strings-may-not-span-lines
  (is (string/has-prefix? "unexpected newline in string" (err "\"one\ntwo\""))))

(deftest long-strings-are-raw-and-reindented
  (is (= "one\n  two" (form "  \"\"\"\n  one\n    two\n  \"\"\"")))
  (is (= "a\\nb" (form "\"\"\"a\\nb\"\"\""))))

### Errors

(deftest delimiter-errors-name-where-the-container-opened
  (is (= "unexpected end of source, [ opened at line 1, column 1" (err "[1 2")))
  (is (= "mismatched delimiter ], ( opened at line 1, column 1" (err "(]")))
  (is (= "unexpected closing delimiter )" (err ")")))
  (is (= "unexpected end of source, \" opened at line 1, column 1" (err `"oops`))))

(deftest parsing-continues-after-an-error-is-collected
  (def p (reader/new))
  (def src "(a) ^x (b)")
  (var i 0)
  (def out @[])
  (while (< i (length src))
    (+= i (:consume p src i))
    (while (:has-more p) (array/push out (:produce p)))
    (when (= :error (:status p)) (array/push out (:error p))))
  (:eof p)
  (while (:has-more p) (array/push out (:produce p)))
  # Reading resumes at the byte after the offending one, as Janet's does, so
  # the `x` that followed the `^` is read as an ordinary symbol.
  (is (deep= ['(a) "the character ^ is reserved" 'x '(b)] (tuple ;out))))

### The protocol

(deftest source-maps-are-set-on-every-synthesised-tuple
  (def p (reader/new))
  (:consume p "(a\n  [1 2]\n  #{3})")
  (:eof p)
  (def outer (:produce p))
  (is (deep= [1 1] (tuple/sourcemap outer)))
  (is (deep= [2 3] (tuple/sourcemap (outer 1))))
  (is (deep= [3 3] (tuple/sourcemap (outer 2)))))

(deftest setting-a-source-map-does-not-cost-bracket-ness
  # `pop-state` calls `tuple/setmap` on every tuple it finishes, including the
  # bracket tuples the compiler depends on recognising.
  (is (= :brackets (tuple/type (form "[1 2]"))))
  (is (= :brackets (tuple/type ((form "(f [1 2])") 1)))))

(deftest produce-wraps-root-values-for-run-context
  (def p (reader/new))
  (:consume p "\n\n  [1]")
  (:eof p)
  (def wrapped (:produce p true))
  (is (= 1 (length wrapped)))
  (is (= "[1]" (shape (wrapped 0))))
  (is (deep= [3 3] (tuple/sourcemap wrapped))))

(deftest status-and-delimiters-track-the-stack
  (def p (reader/new))
  (is (= :root (:status p)))
  (:consume p "(def x [1 {:a \"")
  (is (= :pending (:status p)))
  (is (= `([{"` (:state p :delimiters)))
  (is (deep= [1 15] (:where p))))

(deftest a-chunk-boundary-may-fall-anywhere
  (def src "#list [1 2] '(a b) \"\"\"long\nstring\"\"\" #{1} !{:a 1} ; note\n(f x)")
  (def reference (forms src))
  (is (= 6 (length reference)))
  (loop [n :range [1 (inc (length src))]]
    (def got (tuple ;(first (read-all src n))))
    (unless (deep= reference got)
      (errorf "chunk size %d read %p, expected %p" n got reference)))
  (is true "every chunk size agrees"))

(run-tests!)
