###
### reader.janet
###
### Claret's reader: a parser object implementing Janet's parser protocol.
###
### The object returned by `new` is an ordinary table whose keys are the
### protocol's method names, so `run-context` can drive it exactly as it drives
### the built-in parser — it pulls the methods out with `(p :consume)` and calls
### them as `(p-consume p buf index)`.
###
### The implementation mirrors Janet's `src/core/parse.c`: a stack of states,
### each with a consumer function that is handed one byte at a time. A consumer
### returns true if it consumed the byte and false to have the byte re-dispatched
### to whatever state is now on top. See notes/design.md for the specification.
###
### The reader is *faithful*: it emits ordinary Janet AST and decides nothing
### about collections. `[1 2]` reads as a bracket tuple and `{:a 1}` as a
### struct, exactly as Janet's own parser would produce them, and the compiler
### is what turns those into Persimmon collections. That is what lets every
### Janet macro and binding form work untouched.
###

# Sets and lists are the exception, and have to be constructor calls: Janet's
# AST has nothing that denotes them, so unlike vectors and maps there is no
# faithful representation for the compiler to reinterpret. These names must
# therefore resolve in every Claret module environment. The patched core
# guarantees that by registering Persimmon under the `persimmon/` prefix.
(def- ctors
  {:list 'persimmon/list
   :set 'persimmon/set})

# Prefix characters and the forms they expand to, all of them Janet's own. An
# earlier design needed Claret versions of quote and quasiquote, to rebuild a
# quoted literal into a value; nothing needs that now, because quoted data is
# deliberately left as Janet AST and becomes a collection only when the code it
# belongs to is compiled.
(def- prefixes
  {:quote 'quote
   :quasiquote 'quasiquote
   :unquote 'unquote
   :splice 'splice})

# Word tags, and the delimiter each one requires. Anything else after `#` is an
# error; whether user-defined tags are ever allowed is still open.
(def- tags
  {"tuple" {:build :tuple :open :bracket :delim "[]"}
   "list" {:build :list :open :bracket :delim "[]"}
   "struct" {:build :struct :open :curly :delim "{}"}})

### Character classes

(defn- whitespace?
  [c]
  (or (= c 32) (= c 10) (= c 9) (= c 13) (= c 0) (= c 11) (= c 12)
      # Claret adds the comma.
      (= c 44)))

(defn- newline?
  [c]
  (or (= c 10) (= c 13)))

# A-Z a-z 0-9 and !$%&*+-./:<=>?@^_ , plus everything above ASCII. Janet's set,
# unchanged — but taken from the table at src/core/parse.c:48 rather than the
# comment above it, which is stale: it lists `\` and `|`, which are not symbol
# characters, and omits `%` and `?`, which are.
(def- symchars
  (let [t (table/new 128)]
    (each c "!$%&*+-./:<=>?@^_" (put t c true))
    (for c (chr "0") (inc (chr "9")) (put t c true))
    (for c (chr "A") (inc (chr "Z")) (put t c true))
    (for c (chr "a") (inc (chr "z")) (put t c true))
    (table/to-struct t)))

(defn- symchar?
  [c]
  (or (truthy? (in symchars c)) (> c 127)))

(defn- alpha?
  [c]
  (or (and (>= c (chr "a")) (<= c (chr "z")))
      (and (>= c (chr "A")) (<= c (chr "Z")))))

### Errors

(defn- set-error
  [self msg]
  (put self :err msg)
  true)

# The message Janet produces for an unclosed container, naming where it opened.
(defn- delim-error
  [self index c msg]
  (def s (in (self :states) index))
  (def b (buffer msg))
  (when c (buffer/push-byte b c))
  (when (pos? index)
    (buffer/push b ", ")
    (case (s :kind)
      :string (buffer/push b `"`)
      :long-string (buffer/push b (string/repeat `"` (s :argn)))
      (case (s :open)
        :paren (buffer/push b "(")
        :bracket (buffer/push b "[")
        :curly (buffer/push b "{")))
    (buffer/format b " opened at line %d, column %d" (s :line) (s :column)))
  (set-error self (string b)))

### The state stack

(defn- top
  [self]
  (last (self :states)))

(defn- push-state
  [self consumer props]
  (array/push (self :states)
              (merge @{:consumer consumer
                       :argn 0
                       :counter 0
                       :line (self :line)
                       :column (self :column)}
                     props)))

# Attach a finished value to whatever is underneath it. A container takes it as
# an argument; a prefix wraps it and is itself finished, so the loop continues; a
# tag frame has already done its work by choosing the container's build kind, so
# it just falls away. Values finished at the root are wrapped in a one-element
# tuple carrying their source map, which is what `:produce` hands back.
(defn- pop-state
  [self value]
  (var val value)
  (forever
    (def frame (array/pop (self :states)))
    (def under (top self))
    (when (tuple? val)
      (tuple/setmap val (frame :line) (frame :column)))
    (cond
      (under :container)
      (do
        (update under :argn inc)
        (when (one? (length (self :states)))
          (update self :pending inc)
          (set val (tuple/setmap (tuple val) (frame :line) (frame :column))))
        (array/push (self :args) val)
        (break))

      (under :prefix)
      (set val (tuple/setmap (tuple (in prefixes (under :prefix)) val)
                             (under :line) (under :column)))

      (under :tag)
      nil

      (break))))

### Closing containers

# Where a Janet aggregate says what Claret means, the reader builds it directly:
# `[` becomes a bracket tuple and `{` a struct, which is what the compiler reads
# as a vector and a map. Where Janet has nothing to say — sets, lists, and the
# `#tuple` and `#struct` tags, whose meaning is the *opposite* of the bare
# delimiter's — the form becomes a call instead, which also lets a runtime value
# appear inside one.
#
# The source map is applied by `pop-state`, so a fabricated tuple reports the
# position of the delimiter that opened it rather than line zero.
(defn- close-container
  [self frame]
  (def n (frame :argn))
  (def args (array/slice (self :args) (- (length (self :args)) n)))
  (array/remove (self :args) (- (length (self :args)) n) n)
  (def build (frame :build))
  (when (and (index-of build [:map :table :struct]) (odd? n))
    (break (set-error self "map, table and struct literals expect an even number of arguments")))
  (case build
    :call (tuple ;args)
    :short-fn (tuple 'short-fn (tuple/setmap (tuple ;args) (frame :line) (frame :column)))
    :vec (tuple/brackets ;args)
    :map (struct ;args)
    :array (array ;args)
    :table (table ;args)
    # `#tuple` and `#struct` are calls to Janet's own constructors. They cannot
    # be the aggregates themselves, since those are spoken for.
    :tuple (tuple 'tuple ;args)
    :struct (tuple 'struct ;args)
    (tuple (in ctors build) ;args)))

### Strings

# Janet strips a leading and trailing end-of-line from a long string and undoes
# the indentation of the opening delimiter, so a string can be written inline
# with the code around it. Claret's `"""` keeps that behaviour.
(defn- reindent
  [s indent-col]
  (def end (length s))
  (var reindent true)
  (var r 0)
  (while (and reindent (< r end))
    (def c (in s r))
    (++ r)
    (when (= c 10)
      (var j 0)
      (while (and (< r end) (not= (in s r) 10) (< j indent-col))
        (if (not= (in s r) 32)
          (do (set reindent false) (break))
          (do (++ j) (++ r))))
      (when (and (< (+ r 1) end) (= (in s r) 13) (= (in s (+ r 1)) 10))
        (set reindent true))))
  (if (not reindent)
    s
    (do
      (def w (buffer/new end))
      (set r 0)
      (while (< r end)
        (def c (in s r))
        (cond
          (= c 10)
          (do
            (buffer/push-byte w 10)
            (++ r)
            (var j 0)
            (while (and (< r end) (not= (in s r) 10) (< j indent-col))
              (++ j)
              (++ r))
            (when (and (< (+ r 1) end) (= (in s r) 13) (= (in s (+ r 1)) 10))
              (buffer/push-byte w 13)
              (++ r)))
          (do
            (buffer/push-byte w c)
            (++ r))))
      (string w))))

(defn- strip-eols
  [s]
  (var start 0)
  (var end (length s))
  (cond
    (and (> (- end start) 1) (= 13 (in s start)) (= 10 (in s (+ start 1))))
    (+= start 2)
    (and (> (- end start) 0) (= 10 (in s start)))
    (++ start))
  (cond
    (and (> (- end start) 1) (= 13 (in s (- end 2))) (= 10 (in s (- end 1))))
    (-= end 2)
    (and (> (- end start) 0) (= 10 (in s (- end 1))))
    (-- end))
  (string/slice s start end))

(defn- string-end
  [self frame]
  (var s (string (self :buf)))
  (when (= :long-string (frame :kind))
    (set s (strip-eols (reindent s (dec (frame :column))))))
  (buffer/clear (self :buf))
  (pop-state self (if (frame :mutable) (buffer s) s))
  true)

### Consumers
###
### Each takes the parser, the state it belongs to and one byte, and returns
### true if the byte was consumed.

(var- root nil)

(def- escapes
  {(chr "n") 10 (chr "t") 9 (chr "r") 13 (chr "0") 0 (chr "z") 0
   (chr "f") 12 (chr "v") 11 (chr "a") 7 (chr "b") 8 (chr "e") 27
   (chr `'`) (chr `'`) (chr "?") (chr "?") (chr `"`) (chr `"`)
   (chr "\\") (chr "\\")})

(defn- to-hex
  [c]
  (cond
    (and (>= c (chr "0")) (<= c (chr "9"))) (- c (chr "0"))
    (and (>= c (chr "A")) (<= c (chr "F"))) (+ 10 (- c (chr "A")))
    (and (>= c (chr "a")) (<= c (chr "f"))) (+ 10 (- c (chr "a")))))

(defn- write-codepoint
  [self codepoint]
  (def b (self :buf))
  (cond
    (<= codepoint 0x7F)
    (buffer/push-byte b codepoint)
    (<= codepoint 0x7FF)
    (buffer/push-byte b (bor 0xC0 (band (brshift codepoint 6) 0x1F))
                      (bor 0x80 (band codepoint 0x3F)))
    (<= codepoint 0xFFFF)
    (buffer/push-byte b (bor 0xE0 (band (brshift codepoint 12) 0x0F))
                      (bor 0x80 (band (brshift codepoint 6) 0x3F))
                      (bor 0x80 (band codepoint 0x3F)))
    (buffer/push-byte b (bor 0xF0 (band (brshift codepoint 18) 0x07))
                      (bor 0x80 (band (brshift codepoint 12) 0x3F))
                      (bor 0x80 (band (brshift codepoint 6) 0x3F))
                      (bor 0x80 (band codepoint 0x3F)))))

(var- string-char nil)

(defn- escape-hex
  [self frame c]
  (def digit (to-hex c))
  (cond
    (nil? digit)
    (set-error self "invalid hex digit in hex escape")
    (do
      (put frame :argn (+ (blshift (frame :argn) 4) digit))
      (update frame :counter dec)
      (when (zero? (frame :counter))
        (buffer/push-byte (self :buf) (band (frame :argn) 0xFF))
        (put frame :argn 0)
        (put frame :consumer string-char))
      true)))

(defn- escape-unicode
  [self frame c]
  (def digit (to-hex c))
  (cond
    (nil? digit)
    (set-error self "invalid hex digit in unicode escape")
    (do
      (put frame :argn (+ (blshift (frame :argn) 4) digit))
      (update frame :counter dec)
      (if (and (zero? (frame :counter)) (> (frame :argn) 0x10FFFF))
        (set-error self "invalid unicode codepoint")
        (do
          (when (zero? (frame :counter))
            (write-codepoint self (frame :argn))
            (put frame :argn 0)
            (put frame :consumer string-char))
          true)))))

(defn- escape-one
  [self frame c]
  (cond
    (= c (chr "x"))
    (do (put frame :counter 2) (put frame :argn 0)
        (put frame :consumer escape-hex) true)

    (or (= c (chr "u")) (= c (chr "U")))
    (do (put frame :counter (if (= c (chr "u")) 4 6)) (put frame :argn 0)
        (put frame :consumer escape-unicode) true)

    (if-let [e (in escapes c)]
      (do (buffer/push-byte (self :buf) e)
          (put frame :consumer string-char)
          true)
      (set-error self "invalid string escape sequence"))))

# An ordinary string. Unlike Janet, which quietly drops them, a newline inside
# one is an error: `"""` is how a string spans lines in Claret.
(set string-char
     (fn string-char [self frame c]
       (cond
         (= c (chr "\\"))
         (do (put frame :consumer escape-one) true)

         (= c (chr `"`))
         (string-end self frame)

         # At end of source the synthetic newline is not the real complaint;
         # let `eof` report the unclosed string instead.
         (and (newline? c) (not (self :at-eof)))
         (delim-error self (dec (length (self :states))) nil
                      "unexpected newline in string")

         (do (buffer/push-byte (self :buf) c) true))))

(defn- long-string
  [self frame c]
  (cond
    # Inside the string, a quote may be the start of the closing run.
    (not (frame :ending))
    (if (= c (chr `"`))
      (do (put frame :ending true) (put frame :counter 1) true)
      (do (buffer/push-byte (self :buf) c) true))

    # A run as long as the opening one closes the string. The byte that proved
    # it is re-dispatched, since it belongs to whatever comes next.
    (= (frame :counter) (frame :argn))
    (do (string-end self frame) false)

    (= c (chr `"`))
    (do (update frame :counter inc) true)

    # Too short a run: it was part of the string after all.
    (do
      (repeat (frame :counter) (buffer/push-byte (self :buf) (chr `"`)))
      (buffer/push-byte (self :buf) c)
      (put frame :counter 0)
      (put frame :ending false)
      true)))

# A run of quotes is scanned whole before it is classified, which is what makes
# one, two and three-or-more unambiguous.
(defn- quote-run
  [self frame c]
  (if (= c (chr `"`))
    (do (update frame :counter inc) true)
    (case (frame :counter)
      1 (do (put frame :consumer string-char) (put frame :kind :string) false)
      2 (do (string-end self frame) false)
      (do (put frame :consumer long-string)
          (put frame :kind :long-string)
          (put frame :argn (frame :counter))
          (put frame :counter 0)
          (put frame :ending false)
          false))))

# The result is boxed in a one-element tuple so that a token reading as nil or
# false is still distinguishable from the failure case.
(defn- token-value
  [self]
  (def tok (string (self :buf)))
  (def first-byte (in tok 0))
  (def digit? (and (>= first-byte (chr "0")) (<= first-byte (chr "9"))))
  (def numeric? (or digit? (truthy? (index-of first-byte [(chr "-") (chr "+") (chr ".")]))))
  (def num (and numeric? (scan-number tok)))
  (cond
    (= first-byte (chr ":")) [(keyword (string/slice tok 1))]
    num [num]
    (= tok "nil") [nil]
    (= tok "false") [false]
    (= tok "true") [true]

    digit?
    (do (set-error self "symbol literal cannot start with a digit") nil)

    [(symbol tok)]))

(defn- token-char
  [self frame c]
  (if (symchar? c)
    (do (buffer/push-byte (self :buf) c) true)
    (if-let [box (token-value self)]
      (do
        (buffer/clear (self :buf))
        (pop-state self (in box 0))
        false)
      true)))

(defn- comment-char
  [self frame c]
  (if (newline? c)
    (do
      (array/pop (self :states))
      # The newline is re-dispatched rather than swallowed, so that a prefix
      # left pending on the line beneath a comment still sees it.
      false)
    true))

# `!` is both a prefix and an ordinary symbol character, so one byte of
# lookahead decides which. `#` is the same, with a different set of followers.
(defn- bang
  [self frame c]
  (array/pop (self :states))
  (def opener
    (case c
      (chr "[") {:container true :open :bracket :build :array}
      (chr "(") {:container true :open :paren :build :array}
      (chr "{") {:container true :open :curly :build :table}))
  # The form starts at the `!`, not at the delimiter after it, so the frame
  # keeps the position the lookahead began from.
  (def at {:line (frame :line) :column (frame :column)})
  (cond
    opener
    (do (push-state self root (merge opener at)) true)

    (= c (chr `"`))
    (do (push-state self quote-run (merge {:kind :string :counter 1 :mutable true} at)) true)

    (do
      (push-state self token-char {:kind :token})
      (buffer/push-byte (self :buf) (chr "!"))
      false)))

(defn- tag-token
  [self frame c]
  (if (symchar? c)
    (do (buffer/push-byte (self :buf) c) true)
    (do
      (def name (string (self :buf)))
      (buffer/clear (self :buf))
      (array/pop (self :states))
      (if-let [tag (in tags name)]
        (do (push-state self root {:tag tag :line (frame :line) :column (frame :column)})
            false)
        (set-error self (string "unknown dispatch tag #" name))))))

(defn- dispatch
  [self frame c]
  (array/pop (self :states))
  # As with `!`, the form starts at the `#`.
  (def at {:line (frame :line) :column (frame :column)})
  (cond
    (and (frame :shebang) (= c (chr "!")))
    (do (push-state self comment-char {:kind :comment}) true)

    (= c (chr "{"))
    (do (push-state self root (merge {:container true :open :curly :build :set} at)) true)

    (= c (chr "("))
    (do (push-state self root (merge {:container true :open :paren :build :short-fn} at)) true)

    (alpha? c)
    (do (push-state self tag-token (merge {:kind :tag-token} at)) false)

    (set-error self "unknown dispatch")))

# The root state, and the state a prefix or a tag leaves behind while it waits
# for the form it applies to.
(set root
     (fn root [self frame c]
       # A prefix and its argument are one unit: a newline arriving while one is
       # pending is an error, reported here rather than left silently pending.
       (when (and (newline? c) (or (frame :prefix) (frame :tag)))
         (break (set-error self "expected a form on the same line as its prefix")))

       # A tag accepts only its own delimiter, and nothing else.
       (when (and (frame :tag) (not (whitespace? c)))
         (def tag (frame :tag))
         (def wanted (case (tag :open) :bracket (chr "[") :curly (chr "{")))
         (when (not= c wanted)
           (break (set-error self (string "dispatch tag expects " (tag :delim))))))

       (defn open [props]
         (def tag (frame :tag))
         (push-state self root (if tag (merge props {:build (tag :build)}) props))
         true)

       (cond
         (whitespace? c) true

         (= c (chr ";"))
         (do (push-state self comment-char {:kind :comment}) true)

         (= c (chr `"`))
         (do (push-state self quote-run {:kind :string :counter 1}) true)

         (= c (chr `'`))
         (do (push-state self root {:prefix :quote}) true)

         (= c (chr "`"))
         (do (push-state self root {:prefix :quasiquote}) true)

         (= c (chr "~"))
         (do (push-state self root {:prefix :unquote}) true)

         (= c (chr "|"))
         (do (push-state self root {:prefix :splice}) true)

         (= c (chr "!"))
         (do (push-state self bang {:kind :bang}) true)

         (= c (chr "#"))
         (do (push-state self dispatch {:kind :dispatch
                                        :shebang (zero? (self :offset))})
             true)

         (= c (chr "^"))
         (set-error self "the character ^ is reserved")

         (= c (chr "(")) (open {:container true :open :paren :build :call})
         (= c (chr "[")) (open {:container true :open :bracket :build :vec})
         (= c (chr "{")) (open {:container true :open :curly :build :map})

         (or (= c (chr ")")) (= c (chr "]")) (= c (chr "}")))
         (let [wanted (case (frame :open) :paren (chr ")") :bracket (chr "]") :curly (chr "}"))]
           (cond
             (one? (length (self :states)))
             (delim-error self 0 c "unexpected closing delimiter ")

             (not= c wanted)
             (delim-error self (dec (length (self :states))) c "mismatched delimiter ")

             (let [val (close-container self frame)]
               (unless (self :err)
                 (pop-state self val))
               true)))

         (symchar? c)
         (do (push-state self token-char {:kind :token}) false)

         (set-error self "unexpected character"))))

### The protocol

(defn- consume-byte
  [self c]
  (cond
    (= c 13) (do (update self :line inc) (put self :column 0))
    (= c 10) (do (put self :column 0)
                 (unless (= (self :lookback) 13) (update self :line inc)))
    (update self :column inc))
  (var consumed false)
  (while (and (not consumed) (not (self :err)))
    (def frame (top self))
    (set consumed ((frame :consumer) self frame c)))
  (put self :lookback c)
  (update self :offset inc))

(defn- flush
  [self]
  (array/clear (self :args))
  (array/remove (self :states) 1 (length (self :states)))
  (buffer/clear (self :buf))
  (put self :pending 0)
  self)

(defn- status
  [self]
  (cond
    (self :err) :error
    (self :dead) :dead
    (> (length (self :states)) 1) :pending
    :root))

(defn- check-alive
  [self]
  (when (self :dead) (error "parser is dead, cannot consume"))
  (when (self :err) (error "parser has unchecked error, cannot consume")))

(defn- consume
  [self bytes &opt index]
  (default index 0)
  (check-alive self)
  (def len (length bytes))
  (var i index)
  (var read 0)
  (while (< i len)
    (consume-byte self (in bytes i))
    (++ i)
    (++ read)
    (unless (index-of (status self) [:root :pending]) (break)))
  read)

(defn- produce
  [self &opt wrapped]
  (when (pos? (self :pending))
    (def val (in (self :args) 0))
    (array/remove (self :args) 0 1)
    (update self :pending dec)
    (update (in (self :states) 0) :argn dec)
    (if wrapped val (in val 0))))

(defn- parser-error
  [self]
  (when (= :error (status self))
    (def e (self :err))
    (put self :err nil)
    (flush self)
    e))

(defn- eof
  [self]
  (check-alive self)
  (def line (self :line))
  (def column (self :column))
  (put self :at-eof true)
  (consume-byte self 10)
  # Janet reports the unclosed container even when the final byte produced an
  # error of its own, which buries the real message. Keep the first one.
  (when (and (> (length (self :states)) 1) (not (self :err)))
    (delim-error self (dec (length (self :states))) nil "unexpected end of source"))
  (put self :line line)
  (put self :column column)
  (put self :dead true)
  self)

(defn- where
  [self]
  [(self :line) (self :column)])

(defn- delimiters
  [self]
  (def b @"")
  (each frame (self :states)
    (case (frame :kind)
      :string (buffer/push b `"`)
      :long-string (buffer/push b (string/repeat `"` (frame :argn)))
      (case (frame :open)
        :paren (buffer/push b "(")
        :bracket (buffer/push b "[")
        :curly (buffer/push b "{"))))
  (string b))

(defn- parser-state
  [self &opt key]
  (case key
    :delimiters (delimiters self)
    :frames (tuple ;(self :states))
    {:delimiters (delimiters self)
     :frames (tuple ;(self :states))}))

(defn new
  "Create a Claret reader. The result is a parser object that can be passed to
  `run-context`, `dofile` or `repl` as `:parser`."
  []
  (def self
    @{:states @[]
      :args @[]
      :buf @""
      :line 1
      :column 0
      :offset 0
      :pending 0
      :lookback nil
      # The pending error message. It cannot live under `:error`, because that
      # key is the protocol method that reports and clears it: `bad-parse`
      # prints `(:error p)`, which is a method call, not a lookup.
      :err nil
      :dead false
      :at-eof false

      :consume consume
      :produce produce
      :status status
      :has-more (fn has-more [self] (pos? (self :pending)))
      :error parser-error
      :flush flush
      :eof eof
      :where where
      :state parser-state})
  (push-state self root {:container true})
  self)
