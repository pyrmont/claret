###
### prelude.janet
###
### Compatibility shims for Janet operations whose implementation assumes that
### every sequence has Janet's contiguous `indexed?` representation.
###
### Persimmon vectors and lists instead participate through `get`, `next`, and
### `length`. Keep that distinction local: broadening Janet's `indexed?` would
### also send them through `slice`, `apply`, and VM splice paths that require a
### direct contiguous-memory view.
###

# Capture and export the Janet implementations before this module installs
# Claret's unqualified defaults. The original match expander is wrapped as a
# macro near the end, because macro status belongs to binding metadata.
(def janet/apply apply)
(def janet/drop drop)
(def janet/drop-until drop-until)
(def janet/drop-while drop-while)
(def janet/filter filter)
(def janet/has-key? has-key?)
(def janet/keys keys)
(def janet/map map)
(def janet/pairs pairs)
(def janet/partition partition)
(def janet/reverse reverse)
(def janet/slice slice)
(def janet/take take)
(def janet/take-until take-until)
(def janet/take-while take-while)
(def janet/type type)
(def janet/values values)
(def- janet/match-expander match)

(defn- persistent-collection?
  [x]
  (case (type x)
    :persimmon/vector true
    :persimmon/list true
    :persimmon/map true
    :persimmon/set true
    false))

(defn- persistent-sequence?
  [x]
  (case (type x)
    :persimmon/vector true
    :persimmon/list true
    false))

# Persistent collections are part of Claret's language surface. Persimmon
# remains available as the implementation API, but ordinary Claret code should
# not need to name it. Constructor names avoid colliding with the collection
# transformation `map` and Janet's `set` special form.
(def vector persimmon/vec)
(def list persimmon/list)
(def hash-map persimmon/map)
(def hash-set persimmon/set)
(def assoc persimmon/assoc)
(def dissoc persimmon/dissoc)
(def conj persimmon/conj)
(def disj persimmon/disj)
(def transient persimmon/transient)
(def persistent! persimmon/persistent!)
(def conj! persimmon/conj!)
(def assoc! persimmon/assoc!)
(def dissoc! persimmon/dissoc!)
(def disj! persimmon/disj!)
(def rest persimmon/rest)
(def into persimmon/into)
(def to-array persimmon/to-array)
(def to-table persimmon/to-table)

(defn has-key?
  ``Return whether `key` is present in a Claret persistent collection or a
  Janet associative value.``
  [collection key]
  (if (persistent-collection? collection)
    (persimmon/has-key? collection key)
    (janet/has-key? collection key)))

(def claret/vector vector)
(def claret/list list)
(def claret/hash-map hash-map)
(def claret/hash-set hash-set)
(def claret/set hash-set)
(def claret/assoc assoc)
(def claret/dissoc dissoc)
(def claret/conj conj)
(def claret/disj disj)
(def claret/transient transient)
(def claret/persistent! persistent!)
(def claret/conj! conj!)
(def claret/assoc! assoc!)
(def claret/dissoc! dissoc!)
(def claret/disj! disj!)
(def claret/has-key? has-key?)
(def claret/rest rest)
(def claret/into into)
(def claret/to-array to-array)
(def claret/to-table to-table)

(defn- match-sequence?
  [x]
  (or (indexed? x) (persistent-sequence? x)))

(defn- rebuild-sequence
  [prototype values]
  (case (type prototype)
    :persimmon/vector (persimmon/into (persimmon/vec) values)
    :persimmon/list (persimmon/into (persimmon/list) values)
    (errorf "expected a persistent sequence, got %v" prototype)))

(defn- general-sequence
  [prototype values]
  (if (persistent-collection? prototype)
    (persimmon/into (persimmon/vec) values)
    values))

(defn claret/to-indexed
  ``Convert a persistent vector or list to the Janet indexed representation
  required by VM splice. Other values are returned unchanged so Janet retains
  its normal validation and errors at the splice site.``
  [x]
  (if (persistent-sequence? x) (persimmon/to-array x) x))

(defn slice
  ``Extract a sub-range of an indexed data structure, byte sequence, or
  persistent sequence. A persistent vector or list produces a new collection
  of the same type.``
  [x &opt start end]
  (if (persistent-sequence? x)
    (rebuild-sequence x (janet/slice (persimmon/to-array x) start end))
    (janet/slice x start end)))

(defn apply
  ``Apply `f` to explicit arguments followed by the elements of the last
  argument. The final argument may be a Janet indexed value or a Persimmon
  vector or list.``
  [f & args]
  (if (and (next args) (persistent-sequence? (last args)))
    (let [argv (array/slice args)
          i (dec (length argv))]
      (put argv i (persimmon/to-array (in argv i)))
      (janet/apply f ;argv))
    (janet/apply f ;args)))

(defn take
  ``Take the first `n` elements of a collection. Persimmon vectors and lists
  produce a collection of the same type.``
  [n ind]
  (if (persistent-sequence? ind)
    (rebuild-sequence ind (janet/take n (persimmon/to-array ind)))
    (janet/take n ind)))

(defn take-until
  ``Take elements up to the first for which `pred` is truthy. Persimmon
  vectors and lists produce a collection of the same type.``
  [pred ind]
  (if (persistent-sequence? ind)
    (rebuild-sequence ind (janet/take-until pred (persimmon/to-array ind)))
    (janet/take-until pred ind)))

(defn take-while
  ``Take elements while `pred` is truthy. Persimmon vectors and lists produce
  a collection of the same type.``
  [pred ind]
  (if (persistent-sequence? ind)
    (take-until (complement pred) ind)
    (janet/take-while pred ind)))

(defn drop
  ``Drop the first `n` elements, or the last `n` when `n` is negative.
  Persimmon vectors and lists produce a collection of the same type.``
  [n ind]
  (if (persistent-sequence? ind)
    (rebuild-sequence ind (janet/drop n (persimmon/to-array ind)))
    (janet/drop n ind)))

(defn drop-until
  ``Drop elements up to the first for which `pred` is truthy. Persimmon
  vectors and lists produce a collection of the same type.``
  [pred ind]
  (if (persistent-sequence? ind)
    (rebuild-sequence ind (janet/drop-until pred (persimmon/to-array ind)))
    (janet/drop-until pred ind)))

(defn drop-while
  ``Drop elements while `pred` is truthy. Persimmon vectors and lists produce
  a collection of the same type.``
  [pred ind]
  (if (persistent-sequence? ind)
    (drop-until (complement pred) ind)
    (janet/drop-while pred ind)))

(defn reverse
  ``Reverse a collection. A Persimmon vector or list produces a new collection
  of the same type.``
  [ind]
  (if (persistent-sequence? ind)
    (rebuild-sequence ind (janet/reverse (persimmon/to-array ind)))
    (janet/reverse ind)))

(defn map
  ``Map `f` over one or more collections. When the primary collection is a
  Persimmon collection, return a persistent vector; otherwise retain Janet's
  array result.``
  [f ind & inds]
  (general-sequence ind (janet/map f ind ;inds)))

(defn filter
  ``Return the values of `ind` accepted by `pred`. A Persimmon input produces
  a persistent vector; other inputs retain Janet's array result.``
  [pred ind]
  (general-sequence ind (janet/filter pred ind)))

(defn partition
  ``Partition `ind` into groups of `n`. A Persimmon input produces a
  persistent vector of persistent vectors; other inputs retain Janet's result.``
  [n ind]
  (def parts (janet/partition n ind))
  (if (persistent-collection? ind)
    (persimmon/into
      (persimmon/vec)
      (janet/map |(persimmon/into (persimmon/vec) $) parts))
    parts))

(defn keys
  ``Return the keys of an associative value. A Persimmon input produces a
  persistent vector; other inputs retain Janet's array or sequence result.``
  [x]
  (general-sequence x (janet/keys x)))

(defn values
  ``Return the values of an associative value. A Persimmon input produces a
  persistent vector; other inputs retain Janet's array or sequence result.``
  [x]
  (general-sequence x (janet/values x)))

(defn pairs
  ``Return the key-value pairs of an associative value. A Persimmon input
  produces a persistent vector; other inputs retain Janet's array or sequence
  result.``
  [x]
  (general-sequence x (janet/pairs x)))

# This is Janet's match macro from src/boot/boot.janet at v1.41.2. The only
# semantic change is in get-length-sym: `match-sequence?` admits Persimmon
# vectors and lists without changing Janet's stronger `indexed?` contract.
(defmacro match
  ``Pattern matching compatible with Janet's `match`, extended so array and
  bracket-tuple patterns match Persimmon vectors and lists.``
  [x & cases]

  (def oddlen (odd? (length cases)))
  (def else (if oddlen (last cases)))
  (def patterns (partition 2 (if oddlen (slice cases 0 -2) cases)))

  (def x-sym (if (idempotent? x) x (gensym)))
  (def accum @[])
  (if (not= x x-sym) (array/push accum ['def x-sym x]))

  (def symbols @{[nil nil] x-sym})
  (def length-symbols @{})

  (defn emit [form] (array/push accum form))
  (defn emit-branch [condition result]
    (array/push accum :branch condition result))

  (defn get-sym
    [parent-sym key]
    (def symbol-key [parent-sym key])
    (or (get symbols symbol-key)
        (let [s (gensym)]
          (put symbols symbol-key s)
          (emit ['def s [get parent-sym key]])
          s)))

  (defn get-length-sym
    [parent-sym]
    (or (get length-symbols parent-sym)
        (let [s (gensym)]
          (put length-symbols parent-sym s)
          (emit ['def s ['if [match-sequence? parent-sym]
                              [length parent-sym]]])
          s)))

  (defn visit-pattern-1
    [b2g parent-sym key pattern]
    (if (= pattern '_) (break))
    (def s (get-sym parent-sym key))
    (def t (type pattern))
    (def isarr
      (or (= t :array)
          (and (= t :tuple) (= (tuple/type pattern) :brackets))))
    (cond
      (= t :symbol)
      (if-let [bound (in b2g pattern)]
        (array/push bound s)
        (put b2g pattern @[s]))

      (and (= t :tuple) (= 2 (length pattern)) (= 'quote (pattern 0)))
      (break)

      (or (= t :struct) (= t :table))
      (eachp [i sub-pattern] pattern
        (visit-pattern-1 b2g s i sub-pattern))

      isarr
      (do
        (get-length-sym s)
        (eachp [i sub-pattern] pattern
          (when (= sub-pattern '&)
            (when (<= (length pattern) (inc i))
              (errorf "expected symbol following & in pattern"))
            (when (< (+ i 2) (length pattern))
              (errorf "expected a single symbol follow '& in pattern, found %q"
                      (slice pattern (inc i))))
            (when (not= (type (pattern (inc i))) :symbol)
              (errorf "expected symbol following & in pattern, found %q"
                      (pattern (inc i))))
            (put b2g (pattern (inc i)) @[[slice s i]])
            (break))
          (when (= sub-pattern '$)
            (when (not= (length pattern) (inc i))
              (error "expected $ to be last symbol in pattern"))
            (break))
          (visit-pattern-1 b2g s i sub-pattern)))

      (and (= t :tuple) (= 2 (length pattern)) (= '@ (pattern 0)))
      (break)

      (and (= t :tuple) (>= (length pattern) 2))
      (visit-pattern-1 b2g parent-sym key (pattern 0))))

  (defn visit-pattern-2
    [anda gun preds parent-sym key pattern]
    (if (= pattern '_) (break))
    (def s (get-sym parent-sym key))
    (def t (type pattern))
    (def isarr
      (or (= t :array)
          (and (= t :tuple) (= (tuple/type pattern) :brackets))))
    (when isarr
      (array/push anda (get-length-sym s))
      (def amp-index (find-index |(= $ '&) pattern))
      (def dollar-index (find-index |(= $ '$) pattern))
      (def pattern-len (or dollar-index amp-index (length pattern)))
      (array/push anda [(if dollar-index = <=)
                        pattern-len
                        (get-length-sym s)]))
    (cond
      (or (= t :struct) (= t :table))
      (eachp [i sub-pattern] pattern
        (array/push anda [not= nil (get-sym s i)])
        (visit-pattern-2 anda gun preds s i sub-pattern))

      isarr
      (eachp [i sub-pattern] pattern
        (when (or (= sub-pattern '$) (= sub-pattern '&)) (break))
        (visit-pattern-2 anda gun preds s i sub-pattern))

      (= t :symbol) (break)

      (and (= t :tuple) (= 2 (length pattern)) (= 'quote (pattern 0)))
      (array/push anda ['= s pattern])

      (and (= t :tuple) (= 2 (length pattern)) (= '@ (pattern 0)))
      (if-let [bound (in gun (pattern 1))]
        (array/push bound s)
        (put gun (pattern 1) @[s]))

      (and (= t :tuple) (>= (length pattern) 2))
      (do
        (array/push preds ;(slice pattern 1))
        (visit-pattern-2 anda gun preds parent-sym key (pattern 0)))

      (array/push anda ['= s pattern])))

  (each [pattern expression] patterns
    (def b2g @{})
    (def gun @{})
    (def preds @[])
    (visit-pattern-1 b2g nil nil pattern)
    (def anda @['and])
    (visit-pattern-2 anda gun preds nil nil pattern)
    (def unify @[])
    (each syms b2g
      (when (< 1 (length syms))
        (array/push unify [= ;syms])))
    (eachp [binding syms] gun
      (array/push unify [= binding ;syms]))
    (sort unify)
    (array/concat anda unify)
    (def defs
      (seq [[k v] :in (sort (pairs b2g))] ['def k (first v)]))
    (def unused-defs
      (seq [[k v] :in (sort (pairs b2g))] ['def k :unused (first v)]))
    (unless (empty? preds)
      (def pred-join ~(do ,;unused-defs (and ,;preds)))
      (array/push anda pred-join))
    (emit-branch (tuple/slice anda)
                 ['do ;(if (next preds) unused-defs defs) expression]))

  (def stack @[else])
  (each el (janet/reverse accum)
    (if (= :branch el)
      (let [condition (array/pop stack)
            truthy (array/pop stack)
            if-form ~(if ,condition ,truthy
                       ,(case (length stack)
                          0 nil
                          1 (stack 0)
                          ~(do ,;(janet/reverse stack))))]
        (array/remove stack 0 (length stack))
        (array/push stack if-form))
      (array/push stack el)))

  ~(do ,;(janet/reverse stack)))

# Explicit Claret names mirror the unqualified defaults. Function aliases keep
# identity and arity intact; macros need wrappers so their exported bindings
# retain Janet's macro metadata.
(def claret/apply apply)
(def claret/drop drop)
(def claret/drop-until drop-until)
(def claret/drop-while drop-while)
(def claret/filter filter)
(def claret/keys keys)
(def claret/map map)
(def claret/pairs pairs)
(def claret/partition partition)
(def claret/reverse reverse)
(def claret/slice slice)
(def claret/take take)
(def claret/take-until take-until)
(def claret/take-while take-while)
(def claret/values values)

(def- claret/match-expander match)

(defmacro janet/match
  "Invoke Janet's original match macro."
  [& args]
  (janet/match-expander ;args))

(defmacro claret/match
  "Invoke Claret's persistent-sequence-aware match macro."
  [& args]
  (claret/match-expander ;args))

(def- janet-types
  {:number :janet/number
   :nil :janet/nil
   :boolean :janet/boolean
   :fiber :janet/fiber
   :string :janet/string
   :symbol :janet/symbol
   :keyword :janet/keyword
   :array :janet/array
   :tuple :janet/tuple
   :table :janet/table
   :struct :janet/struct
   :buffer :janet/buffer
   :function :janet/function
   :cfunction :janet/cfunction
   :abstract :janet/abstract
   :pointer :janet/pointer})

(def- claret-types
  {:persimmon/vector :claret/vector
   :persimmon/list :claret/list
   :persimmon/map :claret/map
   :persimmon/set :claret/set
   :persimmon/vector-transient :claret/vector-transient
   :persimmon/map-transient :claret/map-transient
   :persimmon/set-transient :claret/set-transient})

(defn claret/type
  ``Return a type keyword with explicit ownership. Persimmon-backed Claret
  types use `:claret/`, Janet runtime types use `:janet/`, and other abstract
  types retain the keyword supplied by their defining library.``
  [x]
  (def t (janet/type x))
  (or (in claret-types t) (in janet-types t) t))

# The unqualified name is the idiomatic Claret default.
(def type claret/type)
