(in-package #:cl-stack-zstd)

;; defparameter: SBCL DEFCONSTANT on strings trips DEFCONSTANT-UNEQL on reload.
(defparameter +zstd-version+
  (let ((parts (uiop:split-string (asdf:component-version (asdf:find-system "cl-stack-zstd"))
                                  :separator ".")))
    (format nil "~{~A~^.~}" (subseq parts 0 (min 3 (length parts)))))
  "Zstd release this package tracks: the first three parts of the ASDF :version and OCI tag (the fourth is the package revision).")

(define-condition zstd-error (error)
  ((message :initarg :message :reader zstd-error-message))
  (:report (lambda (c s)
             (format s "Zstd error: ~A" (zstd-error-message c)))))

(defun %check-zstd (code)
  (when (plusp (%zstd-is-error code))
    (error 'zstd-error :message (%zstd-get-error-name code)))
  code)

(defun %octet-vector (octets)
  (etypecase octets
    ((simple-array (unsigned-byte 8) (*)) octets)
    ((vector (unsigned-byte 8))
     (make-array (length octets) :element-type '(unsigned-byte 8) :initial-contents octets))))

(defun %shrink (octets n)
  "OCTETS when it holds exactly N octets, else its first N (one bulk copy)."
  (if (= n (length octets)) octets (subseq octets 0 n)))

(defun %foreign-octets (pointer n)
  "A fresh octet vector holding the N octets at POINTER: one memcpy into it."
  (let ((v (make-array n :element-type '(unsigned-byte 8))))
    (when (plusp n)
      (with-pointer-to-vector-data (dst v)
        (foreign-funcall "memcpy" :pointer dst :pointer pointer :size n :pointer)))
    v))

(defun compress (octets &key (level 3))
  "Compress OCTETS with Zstd. LEVEL typically 1..22 (default 3). Returns octet vector.
   Compresses into a foreign buffer of the compress bound, then copies only
   the output with one memcpy: a Lisp bound-sized buffer would cons the
   whole bound for a small result (#15)."
  (check-type level (integer -131072 22))
  (let* ((in (%octet-vector octets))
         (in-len (length in))
         (bound (%zstd-compress-bound in-len)))
    (with-foreign-object (out :uint8 (max bound 1))
      (with-pointer-to-vector-data (in-ptr in)
        (%foreign-octets out (%check-zstd (%zstd-compress out bound in-ptr in-len level)))))))

(defun decompress (octets &key max-decompressed-size)
  "Decompress Zstd OCTETS. When frame content size is unknown, grows up to
   MAX-DECOMPRESSED-SIZE (default 64 MiB)."
  (let* ((in (%octet-vector octets))
         (in-len (length in))
         (max-cap (or max-decompressed-size (* 64 1024 1024))))
    (with-pointer-to-vector-data (in-ptr in)
      (let ((frame-size (%zstd-get-frame-content-size in-ptr in-len)))
        (cond
          ((= frame-size +zstd-contentsize-error+)
           (error 'zstd-error :message "ZSTD_getFrameContentSize: not a valid frame"))
          ((and (/= frame-size +zstd-contentsize-unknown+)
                (<= frame-size max-cap))
           ;; Known size: decompress into the result itself (no copy at all).
           (let* ((cap (max frame-size 1))
                  (out (make-array cap :element-type '(unsigned-byte 8))))
             (with-pointer-to-vector-data (out-ptr out)
               (%shrink out (%check-zstd (%zstd-decompress out-ptr cap in-ptr in-len))))))
          (t
           (let ((cap (min max-cap (max 1024 (* 8 in-len)))))
             ;; Unknown size, or a known size above MAX-CAP: grow to MAX-CAP.
             (loop
               (let* ((out (make-array cap :element-type '(unsigned-byte 8)))
                      (code (with-pointer-to-vector-data (out-ptr out)
                              (%zstd-decompress out-ptr cap in-ptr in-len))))
                 (if (plusp (%zstd-is-error code))
                     (let ((name (%zstd-get-error-name code)))
                       ;; By code: the NAME is "Destination buffer is too small",
                       ;; so matching "dstSize_tooSmall" never grew the buffer.
                       (cond ((/= (%zstd-get-error-code code) +zstd-error-dst-size-too-small+)
                              (error 'zstd-error :message name))
                             ;; Already at the cap: it does not fit. (CAP never
                             ;; exceeds MAX-CAP, so the old (> cap max-cap) test
                             ;; never fired and this looped forever.)
                             ((>= cap max-cap)
                              (error 'zstd-error
                                     :message (format nil "decompressed size exceeds ~D bytes" max-cap)))
                             (t (setf cap (min max-cap (* 2 cap))))))
                     (return (%shrink out code))))))))))))
