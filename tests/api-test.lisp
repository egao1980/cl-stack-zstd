(in-package #:cl-stack-zstd/tests)

(deftest version
  (ok (string= +zstd-version+ "1.5.7")))

(deftest buffer-round-trip
  (let* ((raw (%bytes "hello zstd content-encoding"))
         (enc (compress raw :level 3))
         (dec (decompress enc)))
    (ok (plusp (length enc)))
    (ok (not (equalp raw enc)))
    (ok (equalp raw dec))))

(deftest buffer-empty
  (let* ((raw (make-array 0 :element-type '(unsigned-byte 8)))
         (enc (compress raw :level 1))
         (dec (decompress enc)))
    (ok (equalp raw dec))))

(deftest buffer-binary
  (let* ((raw (make-array 4096 :element-type '(unsigned-byte 8)
                          :initial-contents (loop for i below 4096 collect (mod (* i 17) 256))))
         (enc (compress raw :level 5))
         (dec (decompress enc)))
    (ok (< (length enc) (length raw)))
    (ok (equalp raw dec))))

(deftest bad-input
  (ok (signals (decompress (%bytes "not-zstd!!!!")) 'zstd-error)))

(defun %patterned (n)
  (let ((v (make-array n :element-type '(unsigned-byte 8))))
    (dotimes (i n v) (setf (aref v i) (mod (+ (* (floor i 64) 7) (mod i 13)) 251)))))

(deftest large-round-trip-sizes
  "Exact-size results (no shrink) and shrunk ones, through the pinned paths (#15)."
  (dolist (n '(0 1 4095 4096 1000003))
    (let ((raw (%patterned n)))
      (ok (equalp raw (decompress (compress raw))) (format nil "~D bytes" n)))))

(deftest cap-exceeded-signals-instead-of-looping
  "#15: CAP was clamped to MAX-CAP, so (> cap max-cap) never held and a frame
   bigger than the cap looped forever."
  (let ((raw (%patterned 200000)))
    ;; Known content size above the cap.
    (ok (signals (decompress (compress raw) :max-decompressed-size 50000) 'zstd-error))
    ;; Unknown content size (a streamed frame) above the cap.
    (let ((streamed (with-open-stream (src (make-octet-input-stream raw))
                      (with-open-stream (cin (make-compressing-stream src))
                        (%read-all cin)))))
      (ok (signals (decompress streamed :max-decompressed-size 50000) 'zstd-error))
      (ok (equalp raw (decompress streamed :max-decompressed-size 400000))
          "fits after growing"))))

(deftest unknown-size-frame-grows-past-the-first-guess
  "#15: the growth path matched the error NAME \"dstSize_tooSmall\", but zstd
   names it \"Destination buffer is too small\": an unknown-size frame larger
   than the first guess (8 x input, at least 1 KiB) failed instead of growing."
  (let* ((raw (%patterned 500000))   ; compresses far below 1/8
         (streamed (with-open-stream (src (make-octet-input-stream raw))
                     (with-open-stream (cin (make-compressing-stream src))
                       (%read-all cin)))))
    (ok (< (* 8 (length streamed)) (length raw)) "first guess is too small")
    (ok (equalp raw (decompress streamed)))))
