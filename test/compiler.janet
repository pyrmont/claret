(import ../deps/testament :prefix "")
(import ../lib/prelude :prefix "")

# Compiled before Claret mode is enabled, as an imported Janet macro would be.
(defmacro janet-fn
  [body]
  ~(fn [x] ,body))

# run-context compiles and evaluates top-level forms in order. Every form below
# this point is therefore compiled with Claret collection semantics.
(setdyn :claret true)

(defmacro claret-fn [body] ~(fn [x] ,body))
(defmacro claret-vector [n] ~[1 ,n 3])

(deftest value-position-literals-build-persimmon-collections
  (is (= :claret/vector (type [1 2 3])))
  (is (= :claret/vector (type [])))
  (is (= :claret/map (type {:a 1})))
  (is (= :claret/map (type {})))
  (is (= 2 (in [1 2 3] 1)))
  (is (= 1 (in {:a 1} :a))))

(deftest persimmon-is-registered-in-the-core
  (is (= :claret/set (type (persimmon/set 1 2))))
  (is (= :claret/list (type (persimmon/list 1 2))))
  (is (= :claret/vector (type (persimmon/vec 1 2))))
  (is (= :claret/map (type (persimmon/map :a 1)))))

(deftest binding-positions-remain-janet-ast
  (defn double [x] (* x 2))
  (is (= 42 (double 21)))
  (is (= 3 (let [a 1 b 2] (+ a b))))
  (def [a b] [10 20])
  (is (= 30 (+ a b)))
  (defn nested [[x y]] (+ x y))
  (is (= 7 (nested [3 4])))
  (def {:answer answer} {:answer 42})
  (is (= 42 answer)))

(deftest quote-and-quasiquote-remain-code
  (is (= :janet/tuple (type '[1 2])))
  (is (= :janet/struct (type '{:a 1})))
  (is (= :claret/vector (type (eval '[1 2]))))
  (is (= 42 ((eval '(fn [x] (* x 2))) 21))))

(deftest macros-cross-the-janet-claret-boundary
  (is (= 42 ((janet-fn (* x 2)) 21)))
  (is (= 42 ((claret-fn (* x 2)) 21)))
  (def v (claret-vector 99))
  (is (= :claret/vector (type v)))
  (is (= 99 (in v 1))))

(defn- constant-literal [] [1 2 3])
(defn- variable-literal [x] [1 x 3])

(deftest constant-literals-fold
  (def constant-ops
    (map |(first $) (get (disasm constant-literal) :bytecode)))
  (def variable-ops
    (map |(first $) (get (disasm variable-literal) :bytecode)))
  (is (deep= '(ldc ret) (tuple ;constant-ops)))
  (is (not (deep= constant-ops variable-ops))))

(deftest folded-constants-survive-images
  (def image (make-image {:f constant-literal}))
  (def loaded (load-image image))
  (def value ((get loaded :f)))
  (is (= :claret/vector (type value)))
  (is (= 3 (length value)))
  (is (= 2 (in value 1))))

(run-tests!)
