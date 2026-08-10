(import ../deps/testament :prefix "")
(import ../init :as claret)

(claret/install)

(import ../res/fixtures/modules/values :as imported :fresh true)

(deftest install-is-idempotent
  (def before (length (filter |(= :claret (in $ 1)) module/paths)))
  (claret/install)
  (def after (length (filter |(= :claret (in $ 1)) module/paths)))
  (is (= before after))
  (is (= :function (type (get module/loaders :claret)))))

(deftest janet-can-import-claret-bindings
  (is (= :persimmon/vector (type imported/vector)))
  (is (= 42 (imported/double 21))))

(deftest extensionless-import-finds-claret
  (def values (require "../res/fixtures/modules/values" :fresh true))
  (is (= :persimmon/vector (type (module/value values 'vector))))
  (is (= :persimmon/map (type (module/value values 'map))))
  (is (= :persimmon/set (type (module/value values 'set))))
  (is (= :persimmon/list (type (module/value values 'list))))
  (is (= :array (type (module/value values 'array))))
  (is (= :table (type (module/value values 'table))))
  (is (= :tuple (type (module/value values 'tuple))))
  (is (= :struct (type (module/value values 'struct))))
  (is (= 42 ((module/value values 'double) 21))))

(deftest claret-modules-receive-the-prelude
  (def values (require "../res/fixtures/modules/values" :fresh true))
  (def dropped (module/value values 'dropped))
  (is (= :persimmon/vector (type dropped)))
  (is (= 2 (length dropped)))
  (is (= 2 (in dropped 0)))
  (is (= 6 (module/value values 'matched)))
  (def spliced (module/value values 'spliced))
  (is (= :persimmon/vector (type spliced)))
  (is (deep= '(0 1 2 3 4) (tuple ;(persimmon/to-array spliced))))
  (is (deep= '(splice vector) (module/value values 'quoted-splice))))

(deftest explicit-claret-path-loads
  (def values
    (require "./res/fixtures/modules/values.claret" :fresh true))
  (is (= :persimmon/vector (type (module/value values 'vector)))))

(deftest claret-importing-janet-preserves-both-sides
  (def consumer (require "../res/fixtures/modules/consumer" :fresh true))
  (is (= :tuple (type (module/value consumer 'stock-tuple))))
  (is (= :struct (type (module/value consumer 'stock-struct))))
  (is (= :persimmon/vector (type (module/value consumer 'generated))))
  (def macro-spliced (module/value consumer 'macro-spliced))
  (is (= :persimmon/vector (type macro-spliced)))
  (is (deep= '(0 7 8 9 4)
             (tuple ;(persimmon/to-array macro-spliced))))
  (is (= 60 (module/value consumer 'summed))))

(deftest loader-does-not-change-the-calling-unit
  # This test file is Janet and was compiled by the ordinary source loader.
  (is (= :tuple (type [1 2 3])))
  (is (= :struct (type {:a 1}))))

(run-tests!)
