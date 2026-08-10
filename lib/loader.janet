###
### loader.janet
###
### Register `.claret` as a Janet module type. Each Claret compilation unit
### gets its own environment, reader, compiler flag, and prelude bindings.
### Janet's ordinary source loader continues to create environments rooted at
### the core, so imports in either direction do not leak the flag.
###

(import ./reader)

(def- janet/make-env make-env)

# Compile the prelude as Janet code once. In particular, its `match` macro must
# retain Janet bracket tuples as the AST it generates. Its exported bindings
# are copied into each Claret module environment below.
(def- prelude-env (require "./prelude"))

(defn make-env
  "Create a fresh environment configured for Claret compilation."
  []
  (def env ((dyn *module-make-env* janet/make-env)))
  (merge-module env prelude-env "" true)
  (put env :claret true)
  env)

(defn- claret-loader
  [path args]
  (def loading (dyn *module-loading* module/loading))
  (put loading path true)
  (defer (put loading path nil)
    (def options (struct ;args))
    (def env (or (get options :env) (make-env)))
    # A supplied environment still needs the language bindings. This is safe
    # when it already came from make-env: merge-module simply replaces the same
    # entries with the same values.
    (merge-module env prelude-env "" true)
    # `compile.c` reads this dynamic from the compilation fiber's environment.
    # It belongs to this module only; imported Janet modules get a fresh env.
    (put env :claret true)
    # Put the required options last so callers cannot replace Claret's parser
    # or arrange for compilation in a differently flagged environment.
    (dofile path ;args :env env :parser (reader/new))))

(defn install
  "Register the `.claret` module loader in the active module tables. Idempotent."
  []
  (def loaders (dyn *module-loaders* module/loaders))
  (def paths (dyn *module-paths* module/paths))
  (put loaders :claret claret-loader)
  (unless (find |(and (= :claret (in $ 1))
                      (string? (in $ 0))
                      (string/has-suffix? ".claret" (in $ 0)))
                paths)
    (module/add-paths ".claret" :claret)
    (module/add-file-extension ".claret" :claret))
  nil)
