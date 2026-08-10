### Shared timing support for the paired Janet and Claret benchmarks.

(var- sink nil)

(defn- env-number
  [name default]
  (def value (os/getenv name))
  (or (and value (scan-number value)) default))

(def scale (env-number "CLARET_BENCH_SCALE" 1))
(def samples
  (max 1 (math/floor (env-number "CLARET_BENCH_SAMPLES" 3))))

(defn benchmark
  ``Run thunk repeatedly and print a tab-separated result. digest is evaluated
  outside the timed region so collection construction is measured on its own.``
  [name base-iterations thunk digest]
  (def iterations (max 1 (math/floor (* base-iterations scale))))
  # Warm caches and force any lazy one-time setup before timing.
  (thunk 0)
  (def elapsed @[])
  (loop [sample :range [0 samples]]
    (def start (os/clock :monotonic))
    (loop [i :range [0 iterations]]
      (set sink (thunk i)))
    (array/push elapsed (- (os/clock :monotonic) start)))
  (sort elapsed)
  (def median (in elapsed (math/floor (/ (length elapsed) 2))))
  (print name "\t" iterations "\t" median "\t" (digest sink)))
