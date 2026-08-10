# Embedded Claret command-line entry point.

(import ../lib/loader)
(import ../lib/reader)

(defn- usage
  []
  (print "usage: " (dyn *executable* "claret") " [options] [script.claret] [args...]")
  (print ``Options:
  -e, --eval SOURCE   Evaluate Claret source
  -r, --repl          Enter the REPL after other actions
  -q, --quiet         Do not print the REPL banner
  -d, --debug         Enable Janet's interactive debugger
  -v, --version       Print the Claret and Janet versions
  -h, --help          Show this help
  --                  Stop processing options``))

(defn- eval-source
  [source env where]
  (var pending source)
  (defn chunks [buf _]
    (when pending
      (buffer/push-string buf pending)
      (set pending nil))
    buf)
  (run-context {:env env
                :chunks chunks
                :parser (reader/new)
                :source where}))

(defn- invoke-main
  [env args]
  (when-let [entry (module/value env 'main)]
    (defn call-main [] (entry ;args))
    (def guard (if (get env :debug) :ydt :y))
    (def fiber (fiber/new call-main guard env))
    (var value nil)
    (while (fiber/can-resume? fiber)
      (set value (resume fiber value))
      (when (not= :dead (fiber/status fiber))
        ((debugger-on-status env) fiber value)))))

(defn- run-script
  [path args debug]
  (def [fullpath kind] (module/find path))
  (unless fullpath (error kind))
  (def env (if (= kind :claret) (loader/make-env) (make-env)))
  (when debug (put env :debug true))
  (put env *args* args)
  (def module (require fullpath :loader kind :env env :fresh true))
  (invoke-main module args))

(defn- run-repl
  [quiet env]
  (unless quiet
    (print "Claret " janet/version "-" janet/build
           " " (os/which) "/" (os/arch) "/" (os/compiler)
           " - '(doc)' for help")
    (flush))
  # `repl` formats completed values from this controlling fiber, not from the
  # evaluation fiber whose environment was passed above.
  (with-dyns [:claret true]
    (repl nil nil env (reader/new))))

(defn main
  [& args]
  (loader/install)
  # The embedding launcher passes argv[0], while Janet's cli-main receives only
  # the arguments after it.
  (def argv (array/slice args 1))
  (def env (loader/make-env))
  (var repl? false)
  (var quiet false)
  (var acted false)
  (var options true)
  (var i 0)
  (while (< i (length argv))
    (def arg (in argv i))
    (cond
      (and options (or (= arg "-h") (= arg "--help")))
      (do (usage) (set acted true) (set i (length argv)))

      (and options (or (= arg "-v") (= arg "--version")))
      (do (print "Claret " janet/version "-" janet/build)
          (set acted true)
          (set i (length argv)))

      (and options (or (= arg "-q") (= arg "--quiet")))
      (do (set quiet true) (++ i))

      (and options (or (= arg "-r") (= arg "--repl")))
      (do (set repl? true) (++ i))

      (and options (or (= arg "-d") (= arg "--debug")))
      (do (put env :debug true) (++ i))

      (and options (or (= arg "-e") (= arg "--eval")))
      (do
        (when (>= (inc i) (length argv))
          (error (string arg " expects a source argument")))
        (eval-source (in argv (inc i)) env :eval)
        (set acted true)
        (+= i 2))

      (and options (= arg "--"))
      (do (set options false) (++ i))

      (and options (string/has-prefix? "-" arg))
      (error (string "unknown option " arg))

      (do
        (def script-args (array/slice argv i))
        (run-script arg script-args (get env :debug))
        (set acted true)
        (set i (length argv)))))
  (when (or repl? (not acted))
    (run-repl quiet env)))
