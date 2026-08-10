(import ../deps/testament :prefix "")
(import ../lib/prelude :prefix "")

# The suite uses Janet literals and explicit Persimmon values to isolate the
# prelude from Claret's compiler changes. Persimmon is compiled into the
# patched Janet core, while the import above supplies the prelude bindings.

(defn- contents
  [xs]
  (tuple ;(persimmon/to-array xs)))

(defn- assert-sequence
  [expected-type expected-values actual]
  (is (= expected-type (type actual)))
  (is (deep= expected-values (contents actual))))

(deftest indexed-remains-an-honest-contiguous-view-predicate
  (is (not (indexed? (persimmon/vec 1 2 3))))
  (is (not (indexed? (persimmon/list 1 2 3))))
  (is (indexed? [1 2 3])))

(deftest type-reports-language-ownership
  (def vector (persimmon/vec 1 2 3))
  (def transient (persimmon/transient vector))
  (is (= :claret/vector (type vector)))
  (is (= :claret/vector (claret/type vector)))
  (is (= :persimmon/vector (janet/type vector)))
  (is (= :claret/vector-transient (type transient)))
  (is (= :janet/array (type @[1 2 3])))
  (is (= :array (janet/type @[1 2 3])))
  (is (= :janet/number (type 42))))

(deftest explicit-core-namespaces-select-the-dialect
  (def vector (persimmon/vec 1 2 3))
  (assert-sequence :claret/vector '(2 3 4) (map inc vector))
  (assert-sequence :claret/vector '(2 3 4) (claret/map inc vector))
  (def janet-result (janet/map inc vector))
  (is (= :array (janet/type janet-result)))
  (is (deep= '(2 3 4) (tuple ;janet-result))))

(deftest persistent-collection-api-belongs-to-claret
  (def v (vector 1 2))
  (def l (list 1 2))
  (def m (hash-map :a 1))
  (def s (hash-set :a :b))
  (is (= :claret/vector (type v)))
  (is (= :claret/list (type l)))
  (is (= :claret/map (type m)))
  (is (= :claret/set (type s)))
  (is (= v (claret/vector 1 2)))
  (is (= l (claret/list 1 2)))
  (is (= m (claret/hash-map :a 1)))
  (is (= s (claret/set :a :b)))
  (is (= s (claret/hash-set :a :b)))
  (each [unqualified explicit]
        [[assoc claret/assoc]
         [dissoc claret/dissoc]
         [conj claret/conj]
         [disj claret/disj]
         [transient claret/transient]
         [persistent! claret/persistent!]
         [conj! claret/conj!]
         [assoc! claret/assoc!]
         [dissoc! claret/dissoc!]
         [disj! claret/disj!]
         [has-key? claret/has-key?]
         [rest claret/rest]
         [into claret/into]
         [to-array claret/to-array]
         [to-table claret/to-table]]
    (is (= unqualified explicit)))
  (is (= 2 ((assoc m :b 2) :b)))
  (is (nil? ((dissoc m :a) :a)))
  (is (= (vector 1 2 3) (conj v 3)))
  (is (= (hash-set :a) (disj s :b)))
  (is (= (vector 1 2 3) (into (vector) (tuple 1 2 3))))
  (is (= (list 2) (rest l)))
  (is (has-key? m :a))
  (is (has-key? @{:a 1} :a))
  (is (= :janet/array (type (to-array v))))
  (is (= :janet/table (type (to-table m))))
  (def edit (transient (vector)))
  (conj! edit 1)
  (assoc! edit 0 2)
  (is (= (vector 2) (persistent! edit))))

(deftest slice-preserves-persistent-sequence-types
  (assert-sequence :claret/vector '(2 3)
                   (slice (persimmon/vec 1 2 3 4) 1 3))
  # Janet's omitted slice end is -1, so a start of -2 selects the final item.
  (assert-sequence :claret/list '(4)
                   (slice (persimmon/list 1 2 3 4) -2))
  (assert-sequence :claret/vector '()
                   (slice (persimmon/vec 1 2) 2 1)))

(deftest slice-still-delegates-janet-values
  (is (deep= '(2 3) (slice (tuple 1 2 3 4) 1 3)))
  (is (= "bc" (slice "abcd" 1 3))))

(deftest apply-accepts-a-persistent-final-argument
  (is (= 10 (apply + (persimmon/vec 1 2 3 4))))
  (is (deep= '(:head 1 2 3)
             (apply tuple :head (persimmon/list 1 2 3))))
  (is (= 10 (apply + @[1 2 3 4]))))

(deftest take-and-drop-preserve-persistent-sequence-types
  (def v (persimmon/vec 1 2 3 4))
  (def l (persimmon/list 1 2 3 4))
  (assert-sequence :claret/vector '(1 2) (take 2 v))
  (assert-sequence :claret/list '(3 4) (take -2 l))
  (assert-sequence :claret/vector '(3 4) (drop 2 v))
  (assert-sequence :claret/list '(1 2) (drop -2 l)))

(deftest predicate-take-and-drop-preserve-persistent-sequence-types
  (def v (persimmon/vec 1 2 3 4))
  (def l (persimmon/list 1 2 3 4))
  (assert-sequence :claret/vector '(1 2) (take-until |(> $ 2) v))
  (assert-sequence :claret/list '(1 2) (take-while |(< $ 3) l))
  (assert-sequence :claret/vector '(3 4) (drop-until |(> $ 2) v))
  (assert-sequence :claret/list '(3 4) (drop-while |(< $ 3) l)))

(deftest reverse-preserves-persistent-sequence-types
  (assert-sequence :claret/vector '(3 2 1)
                   (reverse (persimmon/vec 1 2 3)))
  (assert-sequence :claret/list '(3 2 1)
                   (reverse (persimmon/list 1 2 3))))

(deftest general-transformations-return-persistent-vectors
  (assert-sequence :claret/vector '(2 4 6)
                   (map |(* 2 $) (persimmon/vec 1 2 3)))
  (assert-sequence :claret/vector '(11 22 33)
                   (map +
                        (persimmon/list 1 2 3)
                        (persimmon/vec 10 20 30)))
  (assert-sequence :claret/vector '(2 4)
                   (filter even? (persimmon/list 1 2 3 4))))

(deftest partition-returns-persistent-vectors-at-both-levels
  (def parts (partition 2 (persimmon/list 1 2 3 4 5)))
  (is (= :claret/vector (type parts)))
  (is (= 3 (length parts)))
  (assert-sequence :claret/vector '(1 2) (in parts 0))
  (assert-sequence :claret/vector '(3 4) (in parts 1))
  (assert-sequence :claret/vector '(5) (in parts 2)))

(deftest dictionary-projections-return-persistent-vectors
  (def m (persimmon/map :a 1 :b 2))
  (def projected-keys (keys m))
  (def projected-values (values m))
  (def projected-pairs (pairs m))
  (is (= :claret/vector (type projected-keys)))
  (is (= :claret/vector (type projected-values)))
  (is (= :claret/vector (type projected-pairs)))
  (is (= 2 (length projected-keys)))
  (is (some |(= :a $) projected-keys))
  (is (some |(= :b $) projected-keys))
  (is (some |(= 1 $) projected-values))
  (is (some |(= 2 $) projected-values))
  (is (some |(deep= '(:a 1) $) projected-pairs))
  (is (some |(deep= '(:b 2) $) projected-pairs)))

(deftest general-transformations-retain-janet-results-for-janet-inputs
  (is (= :janet/array (type (map inc @[1 2 3]))))
  (is (= :janet/array (type (filter even? (tuple 1 2 3 4)))))
  (is (= :janet/array (type (partition 2 (tuple 1 2 3)))))
  (is (= :janet/array (type (keys @{:a 1}))))
  (is (= :janet/array (type (values @{:a 1}))))
  (is (= :janet/array (type (pairs @{:a 1})))))

(deftest splice-boundary-converts-only-persistent-sequences
  (def vector (persimmon/vec 1 2 3))
  (def list (persimmon/list 1 2 3))
  (is (= :janet/array (type (claret/to-indexed vector))))
  (is (= :janet/array (type (claret/to-indexed list))))
  (is (deep= '(1 2 3) (tuple ;(claret/to-indexed vector))))
  (def stock (tuple 1 2 3))
  (is (= stock (claret/to-indexed stock))))

(deftest match-accepts-persistent-vectors-and-lists
  (is (deep= '(1 2 3)
             (match (persimmon/vec 1 2 3)
               [a b c] (tuple a b c)
               _ :no)))
  (is (deep= '(1 2 3)
             (match (persimmon/list 1 2 3)
               [a b c] (tuple a b c)
               _ :no))))

(deftest explicit-match-namespaces-select-the-dialect
  (is (= :yes
         (claret/match (persimmon/vec 1 2)
           [1 2] :yes
           _ :no)))
  (is (= :yes
         (janet/match (tuple 1 2)
           [1 2] :yes
           _ :no)))
  (is (= :no
         (janet/match (persimmon/vec 1 2)
           [1 2] :yes
           _ :no))))

(deftest match-retains-nesting-predicates-and-unification
  (def expected 2)
  (is (= :yes
         (match (persimmon/vec 1 (persimmon/list 2 2))
           [1 [(x even?) (@ expected)]] :yes
           _ :no)))
  (is (= :no
         (match (persimmon/vec 1 (persimmon/list 2 3))
           [1 [x x]] :yes
           _ :no))))

(deftest match-rest-binding-keeps-the-input-sequence-type
  (def vector-rest
    (match (persimmon/vec 1 2 3 4)
      [head & tail] tail))
  (def list-rest
    (match (persimmon/list 1 2 3 4)
      [head & tail] tail))
  (assert-sequence :claret/vector '(2 3 4) vector-rest)
  (assert-sequence :claret/list '(2 3 4) list-rest))

(deftest match-does-not-treat-all-abstract-values-as-sequences
  (is (= :no
         (match (persimmon/set 1 2 3)
           [a b c] :yes
           _ :no))))

(run-tests!)
