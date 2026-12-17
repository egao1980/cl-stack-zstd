(in-package #:cl-stack-zstd/tests)

(deftest protocol-zstd-roundtrip
  (let* ((raw (%bytes "hello compression-protocol zstd"))
         (enc (compression-protocol:compress raw :algorithm :zstd :level 3))
         (dec (compression-protocol:decompress enc :algorithm :zstd)))
    (ok (plusp (length enc)))
    (ok (equalp raw dec))))

(deftest protocol-zstd-string-input
  ;; #21: non-octet input goes through compression-protocol:ensure-octets.
  (let* ((text "héllo compression-protocol zstd")
         (enc (compression-protocol:compress text :algorithm :zstd))
         (dec (compression-protocol:decompress enc :algorithm :zstd)))
    (ok (equalp (compression-protocol:ensure-octets text) dec))))
