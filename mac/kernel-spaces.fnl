;; Run under cadet-repl in the dedicated hosted kernel collection.
(local c cadet)
(local names [:keel :next :stuck :fault])
(fn bytes [path]
  (with-open [f (assert (io.open path :rb))] (f:read :a)))
(fn object [name]
  (assert (= :aarch64 (c.get name :arch)))
  (assert (= :keel-warm-1 (c.get name :board)))
  (local id (c.get name :elf-aarch64))
  (assert (and id (id:match "^elf%-%w%w%w%w%w%w$")))
  id)
(local selected (os.getenv :KEEL_SELECT))
(local parent (os.getenv :KEEL_PARENT))
(local image (os.getenv :KEEL_IMAGE))
(if selected
    (do
      (when parent
        (object parent)
        (c.fork parent selected))
      (when image
        (assert (. (c.info selected) :parent) "fork a kernel before changing its image")
        (each [_ reserved (ipairs names)]
          (assert (not= reserved selected) "fork the built-in kernel Space first"))
        (object selected)
        (assert (image:match "^elf%-%w%w%w%w%w%w$"))
        (c.put selected :elf-aarch64 image))
      (print (object selected) (or (. (c.info selected) :parent) "-")))
    (let [existing {}]
      (each [_ name (ipairs (c.spaces))] (tset existing name true))
      (each [slot name (ipairs names)]
        (local path (.. "build/vz/warm/" slot "/boot.elf"))
        (when (not (. existing name))
          (assert (= :yes (os.getenv :KEEL_BUILD)) "run ./mac/warm-build.sh first")
          (if (= slot 1)
              (do (c.new name)
                  (c.put name :arch :aarch64)
                  (c.put name :board :keel-warm-1))
              (c.fork :keel name)))
        (when (> slot 1) (assert (= :keel (. (c.info name) :parent))))
        (when (and (= :yes (os.getenv :KEEL_BUILD))
                   (or (not (c.get name :elf-aarch64))
                       (not= (bytes (.. (c.where) "/." (object name))) (bytes path))))
          (when (c.get name :elf-aarch64) (c.compact name))
          (c.executable name :aarch64 path))
        (print (object name)))))
