### Compare the Claret executable with an unmodified Janet 1.41.2 executable.

(def root (os/cwd))
(def janet-exe (string root "/_build/janet-stock/build/janet"))
(def claret-exe (string root "/_build/claret"))

(defn- require-executable
  [path]
  (unless (= :file (os/stat path :mode))
    (errorf "missing %s; run `jeep build` first" path)))

(defn- capture
  [command]
  (def proc (os/spawn command :p @{:in :pipe :out :pipe :err :pipe}))
  (:close (in proc :in))
  (def status (os/proc-wait proc))
  (def out (string (or (:read (in proc :out) :all) "")))
  (def err (string (or (:read (in proc :err) :all) "")))
  (unless (zero? status)
    (errorf "benchmark failed (%d):\n%s" status err))
  out)

(defn- parse-results
  [output]
  (def results @{})
  (each line (string/split "\n" (string/trim output))
    (def fields (string/split "\t" line))
    (unless (= 4 (length fields))
      (errorf "invalid benchmark result: %q" line))
    (put results (in fields 0)
         {:iterations (scan-number (in fields 1))
          :seconds (scan-number (in fields 2))
          :checksum (scan-number (in fields 3))}))
  results)

(require-executable janet-exe)
(require-executable claret-exe)

(def janet-results
  (parse-results
    (capture [janet-exe "res/bench/janet.janet"])))
(def claret-results
  (parse-results
    (capture [claret-exe "res/bench/claret.claret"])))

(print "benchmark                     Janet (s)  Claret (s)  Claret/Janet")
(print "----------------------------  ---------  ----------  ------------")
(each name ["construct-16"
            "indexed-read-128"
            "sum-128"
            "map-128"
            "filter-128"
            "map-filter-reduce-128"]
  (def janet-result (in janet-results name))
  (def claret-result (in claret-results name))
  (unless (= (in janet-result :checksum) (in claret-result :checksum))
    (errorf "checksum mismatch for %s: Janet %v, Claret %v"
            name
            (in janet-result :checksum)
            (in claret-result :checksum)))
  (printf "%-28s  %9.6f  %10.6f  %12.2fx"
          name
          (in janet-result :seconds)
          (in claret-result :seconds)
          (/ (in claret-result :seconds) (in janet-result :seconds))))
