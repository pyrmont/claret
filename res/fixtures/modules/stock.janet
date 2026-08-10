# A Janet module imported from Claret. Its literals must remain Janet values.

(def tuple [4 5 6])
(def struct {:answer 42})

(defmacro emit-vector
  []
  ~[7 8 9])

(defmacro emit-splice
  [x]
  ~(splice ,x))

(defn sum
  [[a b c]]
  (+ a b c))
