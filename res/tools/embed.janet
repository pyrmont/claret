# Marshal the Claret `main` function using the patched runtime and emit it as a
# C byte array. The matching native launcher unmarshals it against that same
# runtime's core lookup table.

(def args (dyn *args*))
(def entry (in args 1))
(def output (in args 2))
(unless (and entry output)
  (error "usage: claret res/tools/embed.janet ENTRY OUTPUT"))

(def env (make-env))
(dofile entry :env env)
(def- main-function (module/value env 'main))
(unless (function? main-function)
  (error "entry module does not export a main function"))

(def dictionary (invert (env-lookup root-env)))
(def image (marshal main-function dictionary))

(with [out (file/open output :w)]
  (file/write out
              "#include <stddef.h>\n\n"
              "const unsigned char claret_image[] = {")
  (eachp [i byte] image
    (when (pos? i) (file/write out ","))
    (when (zero? (% i 24)) (file/write out "\n  "))
    (file/write out (string byte)))
  (file/write out
              "\n};\n\n"
              "const size_t claret_image_size = sizeof(claret_image);\n"))
