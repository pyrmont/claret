# Importing the Claret package installs `.claret` module support in the active
# Janet process. The operation is idempotent and is also exposed for custom
# dynamic module tables.
(import ./lib/loader :as loader)

(def install loader/install)

(install)
