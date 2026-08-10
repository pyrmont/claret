(import ./common :as bench)

(def source (tuple ;(range 128)))

(defn construct
  [i]
  [i (+ i 1) (+ i 2) (+ i 3)
   (+ i 4) (+ i 5) (+ i 6) (+ i 7)
   (+ i 8) (+ i 9) (+ i 10) (+ i 11)
   (+ i 12) (+ i 13) (+ i 14) (+ i 15)])

(defn indexed-read
  [offset]
  (var total 0)
  (loop [i :range [0 128]]
    (+= total (in source (band (+ i offset) 127))))
  total)

(defn main
  [&]
  (bench/benchmark "construct-16" 200000 construct sum)
  (bench/benchmark "indexed-read-128" 20000 indexed-read identity)
  (bench/benchmark "sum-128" 50000 (fn [i] (sum source)) identity)
  (bench/benchmark "map-128" 10000 (fn [i] (map |(+ $ i) source)) sum)
  (bench/benchmark "filter-128" 10000
                   (fn [i] (filter |(= 0 (band (+ $ i) 1)) source)) sum)
  (bench/benchmark "map-filter-reduce-128" 5000
                   (fn [i]
                     (reduce + 0
                             (filter even?
                                     (map |(+ $ i) source))))
                   identity))

