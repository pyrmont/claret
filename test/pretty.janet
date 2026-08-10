(import ../deps/testament :prefix "")

# Exercise the C pretty printer in Claret mode without changing how this Janet
# test file itself is parsed.
(setdyn :claret true)

(defn- pretty [x] (string/format "%q" x))

(deftest persistent-collections-use-claret-syntax
  (is (= "[1 2 3]" (pretty (persimmon/vec 1 2 3))))
  (is (= "#list [1 2 3]" (pretty (persimmon/list 1 2 3))))
  (is (= "{:a 1 :b 2}" (pretty (persimmon/map :b 2 :a 1))))
  (is (= "#{1 2 3}" (pretty (persimmon/set 3 1 2)))))

(deftest janet-collections-use-explicit-claret-tags
  (is (= "![1 2]" (pretty @[1 2])))
  (is (= "#tuple [1 2]" (pretty (tuple 1 2))))
  (is (= "!{:a 1}" (pretty @{:a 1})))
  (is (= "!{:a 1}"
         (pretty (table/setproto @{:a 1} @{:_name "Object"}))))
  (is (= "#struct {:a 1}" (pretty (struct :a 1))))
  (is (= "!\"bytes\"" (pretty @"bytes"))))

(deftest formatting-is-recursive
  (def value
    (persimmon/vec
      (persimmon/list @[1 2])
      (persimmon/map :tuple (tuple 3 4)
                     :mutable @{:buffer @"x"})))
  (is (= "[#list [![1 2]] {:mutable !{:buffer !\"x\"} :tuple #tuple [3 4]}]"
         (pretty value))))

(deftest cycles-still-use-janets-cycle-marker
  (def xs @[])
  (array/push xs xs)
  (is (= "![<cycle 0>]" (pretty xs))))

(deftest janet-mode-is-unchanged
  (with-dyns [:claret false]
    (is (= "@[1 2]" (pretty @[1 2])))
    (is (= "(1 2)" (pretty (tuple 1 2))))
    (is (= "@{:a 1}" (pretty @{:a 1})))
    (is (= "{:a 1}" (pretty (struct :a 1))))
    (is (= "@\"bytes\"" (pretty @"bytes")))))

(run-tests!)
