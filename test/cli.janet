(import ../deps/testament :prefix "")

(def executable (os/realpath "_build/claret"))

(defn- run-claret
  [args &opt input]
  (def proc
    (os/spawn [executable ;args]
              :e
              @{:in :pipe :out :pipe :err :pipe}))
  (when input
    (:write (in proc :in) input))
  (:close (in proc :in))
  (def code (os/proc-wait proc))
  (def out (string (or (:read (in proc :out) :all) "")))
  (def err (string (or (:read (in proc :err) :all) "")))
  [code out err])

(deftest version-identifies-claret-and-target-janet
  (def [code out err] (run-claret ["--version"]))
  (is (= 0 code))
  (is (string/has-prefix? "Claret 1.41.2-" out))
  (is (empty? err)))

(deftest eval-uses-the-claret-reader-and-compiler
  (def [code out err]
    (run-claret
      ["-e"
       "(def xs [1, 2, 3]) (print (type (map inc xs)) \" \" (length [0, |xs, 4]))"]))
  (is (= 0 code))
  (is (= "claret/vector 5\n" out))
  (is (empty? err)))

(deftest script-uses-claret-and-can-import-janet
  (def [code out err]
    (run-claret ["res/fixtures/cli.claret" "one" "two"]))
  (is (= 0 code))
  (is (= "claret/vector janet/tuple res/fixtures/cli.claret,one,two\n" out))
  (is (empty? err)))

(deftest documented-example-runs-through-claret
  (def [code out err]
    (run-claret ["examples/frequencies.claret" "apple" "pear" "apple"]))
  (is (= 0 code))
  (is (string/has-prefix? "words      [\"apple\" \"pear\" \"apple\"]\n" out))
  (is (string/find "types      claret/vector claret/map claret/vector\n" out))
  (is (empty? err)))

(deftest repl-uses-the-claret-reader-and-printer
  (def [code out err]
    (run-claret ["--quiet"] "[1, ![2, 3]]\n"))
  (is (= 0 code))
  (is (string/find "[1 ![2 3]]" out))
  (is (empty? err)))

(run-tests!)
