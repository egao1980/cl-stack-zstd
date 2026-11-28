(in-package #:cl-stack-zstd/tests)

(deftest decompressing-stream-round-trip
  (let* ((raw (%bytes "stream decompress via gray"))
         (enc (compress raw :level 3)))
    (with-open-stream (src (make-octet-input-stream enc))
      (with-open-stream (in (make-decompressing-stream src))
        (ok (typep in 'zstd-decompressing-stream))
        (ok (equalp raw (%read-all in)))))))

(deftest compressing-stream-then-buffer-decode
  (let ((raw (%bytes "compressing stream output")))
    (with-open-stream (src (make-octet-input-stream raw))
      (with-open-stream (cin (make-compressing-stream src :level 3))
        (ok (typep cin 'zstd-compressing-stream))
        (let ((enc (%read-all cin)))
          (ok (plusp (length enc)))
          (ok (equalp raw (decompress enc))))))))

(deftest stream-to-stream-round-trip
  (let ((raw (%bytes "pull compress then pull decompress")))
    (with-open-stream (plain (make-octet-input-stream raw))
      (with-open-stream (cin (make-compressing-stream plain :level 1))
        (with-open-stream (din (make-decompressing-stream cin))
          (ok (equalp raw (%read-all din))))))))

(deftest decompressing-stream-large
  (let* ((raw (make-array 20000 :element-type '(unsigned-byte 8)
                          :initial-element 42))
         (enc (compress raw :level 1)))
    (with-open-stream (src (make-octet-input-stream enc))
      (with-open-stream (in (make-decompressing-stream src))
        (ok (equalp raw (%read-all in 1024)))))))

(deftest stream-read-sequence-odd-chunks
  "Bulk REPLACE from FOUT: chunk sizes that straddle zstd block boundaries,
   READ-BYTE mixed with READ-SEQUENCE, and START/END offsets."
  (let* ((n 300007)
         (raw (let ((v (make-array n :element-type '(unsigned-byte 8))))
                (dotimes (i n v) (setf (aref v i) (mod (* i 31) 256)))))
         (enc (compress raw)))
    (dolist (chunk '(1 7 4096 131073))
      (with-open-stream (in (make-decompressing-stream (make-octet-input-stream enc)))
        (ok (equalp raw (%read-all in chunk)) (format nil "chunk ~D" chunk))))
    (with-open-stream (in (make-decompressing-stream (make-octet-input-stream enc)))
      (let ((buf (make-array 20 :element-type '(unsigned-byte 8) :initial-element 0)))
        (ok (= (aref raw 0) (read-byte in)))
        (ok (= 15 (read-sequence buf in :start 5 :end 15)))
        (ok (equalp (subseq raw 1 11) (subseq buf 5 15)))
        (ok (every #'zerop (subseq buf 0 5)) "START respected")))))
