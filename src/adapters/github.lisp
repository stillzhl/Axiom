;;;; Explicit GET-only GitHub observer adapter (axiom.adapters.github).
;;;; Supports deterministic fixture replay (AXIOM_GITHUB_FIXTURES) and GET-only
;;;; live transport via /usr/bin/curl without redirect following, plus Link pagination,
;;;; bounded backoff retries, SHA-bound ETag caching, and ISO-8601 parsing.

(in-package #:axiom.adapters.github)

(defparameter +curl-exe+ "/usr/bin/curl")
(defparameter +etag-cache-max+ 128)

(defparameter +default-config+
  (axv:ax-map-of
   "api-base" (axv:make-ax-str "https://api.github.com")
   "max-attempts" (axv:make-ax-int 5)
   "base-backoff-ms" (axv:make-ax-int 1000)
   "max-wait-ms" (axv:make-ax-int 60000)
   "per-page" (axv:make-ax-int 100)
   "timeout-ms" (axv:make-ax-int 30000)
   "user-agent" (axv:make-ax-str "axiom-github-observer/0.1.0-offline")
   "api-version" (axv:make-ax-str "2022-11-28")))

;;; ------------------------------------------------------------------
;;; Civil-from-date / ISO-8601 UTC timestamp parsing ("2026-09-20T12:00:00Z")

(defun civil-days-since-epoch (y m d)
  ;; Howard Hinnant's Euclidean civil-from-days algorithm (returns days since 1970-01-01)
  (let* ((y0 (if (<= m 2) (1- y) y))
         (era (floor y0 400))
         (yoe (- y0 (* era 400)))
         (doy (+ (floor (+ (* 153 (+ m (if (> m 2) -3 9))) 2) 5) d -1))
         (doe (+ (* yoe 365) (floor yoe 4) (- (floor yoe 100)) doy)))
    (+ (* era 146097) doe -719468)))

(defun parse-iso8601-utc (s &optional resource field)
  (handler-case
      (progn
        (unless (stringp s) (error "not string"))
        (let* ((len (length s)))
          ;; Expect "YYYY-MM-DDTHH:MM:SSZ" (optionally fractional seconds before Z or +00:00)
          (unless (and (>= len 20)
                       (char= (char s 4) #\-) (char= (char s 7) #\-)
                       (char= (char s 10) #\T) (char= (char s 13) #\:) (char= (char s 16) #\:))
            (error "bad format"))
          (let* ((yr (parse-integer s :start 0 :end 4))
                 (mo (parse-integer s :start 5 :end 7))
                 (dy (parse-integer s :start 8 :end 10))
                 (hr (parse-integer s :start 11 :end 13))
                 (mn (parse-integer s :start 14 :end 16))
                 (sc (parse-integer s :start 17 :end 19))
                 (tail (subseq s 19))
                 (dot (position #\. tail)))
            (when dot
              (let ((end-frac (or (position-if (lambda (c) (not (digit-char-p c))) tail :start (1+ dot))
                                  (length tail))))
                (setf tail (subseq tail end-frac))))
            (unless (or (string= tail "Z") (string= tail "+00:00") (string= tail "-00:00"))
              (error "unsupported tz"))
            (unless (and (<= 1 mo 12) (<= 1 dy 31) (<= 0 hr 23) (<= 0 mn 59) (<= 0 sc 59))
              (error "out of range"))
            (+ (* (civil-days-since-epoch yr mo dy) 86400)
               (* hr 3600) (* mn 60) sc))))
    (error ()
      (axv:operational! (format nil "Invalid ISO-8601 timestamp for ~A ~A" (or resource "github") (or field ""))
                        (axv:ax-map-of "resource" (axv:make-ax-str (or resource "github"))
                                       "field" (axv:make-ax-str (or field "timestamp")))))))

;;; ------------------------------------------------------------------
;;; ETag Cache & Fixture Fetch

(defun new-etag-cache ()
  (list :entries (make-hash-table :test #'equal) :order nil))

(defun etag-cache-get (cache key)
  (when cache
    (gethash key (getf cache :entries))))

(defun etag-cache-put (cache key entry)
  (when cache
    (let ((ht (getf cache :entries))
          (ord (getf cache :order)))
      (setf (gethash key ht) entry)
      (setf ord (append (remove key ord :test #'equal) (list key)))
      (loop while (> (length ord) +etag-cache-max+)
            for evict = (pop ord)
            do (remhash evict ht))
      (setf (getf cache :order) ord)))
  cache)

(defun etag-cache-invalidate! (cache key)
  (when cache
    (remhash key (getf cache :entries))
    (setf (getf cache :order) (remove key (getf cache :order) :test #'equal)))
  nil)

(defun normalize-headers (hdr-val)
  (let ((pairs nil))
    (when (axv:ax-map-p hdr-val)
      (loop for (k . v) across (axv:ax-map-entries hdr-val)
            for ks = (axv:str-lower (cond ((axv:ax-str-p k) (axv:ax-str-val k))
                                          ((axv:ax-kw-p k) (axv:kw-full-name k))
                                          (t "")))
            for vs = (cond ((axv:ax-vec-p v) v)
                           ((axv:ax-str-p v) (axv:ax-vec-of v))
                           ((axv:ax-int-p v) (axv:ax-vec-of (axv:make-ax-str (format nil "~D" (axv:ax-int-val v)))))
                           (t (axv:ax-vec-of)))
            do (push (cons (axv:make-ax-str ks) vs) pairs)))
    (axv:pairs->ax-map pairs)))

(defun header-first (headers name)
  (let ((v (axv:ax-map-get-str headers (axv:str-lower name))))
    (when (and (axv:ax-vec-p v) (plusp (length (axv:ax-vec-items v))))
      (let ((el (svref (axv:ax-vec-items v) 0)))
        (when (axv:ax-str-p el) (axv:ax-str-val el))))))

(defun parse-next-link (headers)
  (let ((v (axv:ax-map-get-str headers "link")))
    (when (axv:ax-vec-p v)
      (let ((joined (axv:str-join ", "
                                  (loop for it across (axv:ax-vec-items v)
                                        when (axv:ax-str-p it) collect (axv:ax-str-val it)))))
        ;; Scan <url>; rel="next"
        (loop with i = 0
              with n = (length joined)
              while (< i n)
              for lt = (position #\< joined :start i)
              while lt
              for gt = (position #\> joined :start (1+ lt))
              while gt
              for url = (subseq joined (1+ lt) gt)
              for rest-end = (or (position #\, joined :start (1+ gt)) n)
              for params = (subseq joined (1+ gt) rest-end)
              do (when (search "rel=\"next\"" params :test #'char=)
                   (return-from parse-next-link url))
                 (setf i (1+ rest-end))))))
  nil)

(defun fixture-fetch (fixture-map)
  (axv:ensure! (axv:ax-map-p fixture-map) "Expected fixtures map" nil)
  (let ((remaining (make-hash-table :test #'equal))
        (requested (list nil)))
    (loop for (k . v) across (axv:ax-map-entries fixture-map)
          for url = (axv:ax-str-val k)
          do (setf (gethash url remaining)
                   (if (axv:ax-vec-p v)
                       (coerce (axv:ax-vec-items v) 'list)
                       (list v))))
    (axv:ax-map-of
     "fetch/fn"
     (lambda (req)
       (let* ((url-ax (or (axv:ax-map-get-kw req "fetch/url")
                          (axv:ax-map-get-kw req "url")))
              (url (axv:ax-str-val url-ax))
              (q (gethash url remaining)))
         (push req (car requested))
         (unless q
           (axv:operational! (format nil "Missing or exhausted fixture for URL ~A" url)
                             (axv:ax-map-of "url" (axv:make-ax-str url))))
         (let ((resp (pop q)))
           (setf (gethash url remaining) q)
           (axv:ax-map-of
            "fetch/status" (axv:ax-map-get-kw resp "fetch/status")
            "fetch/headers" (normalize-headers (axv:ax-map-get-kw resp "fetch/headers"))
            "fetch/body" (or (axv:ax-map-get-kw resp "fetch/body") axv:+nil+)))))
     "fetch/requested" requested)))

;;; ------------------------------------------------------------------
;;; Live GET-Only /usr/bin/curl HTTP Transport (no redirect following)

(defun parse-http-header-block (octets)
  (let* ((txt (axr:decode-strict-utf8! octets))
         (lines (axv:str-split txt #\Newline))
         (status 0)
         (hdr-ht (make-hash-table :test #'equal)))
    (dolist (raw lines)
      (let ((line (string-right-trim '(#\Return #\Space #\Tab) raw)))
        (cond
          ((axv:str-starts-with-p line "HTTP/")
           (let ((parts (axv:str-split line #\Space)))
             (when (>= (length parts) 2)
               (setf status (or (ignore-errors (parse-integer (second parts))) 0)))))
          ((position #\: line)
           (let* ((colon (position #\: line))
                  (name (axv:str-lower (axv:str-trim (subseq line 0 colon))))
                  (val (axv:str-trim (subseq line (1+ colon)))))
             (setf (gethash name hdr-ht) (append (gethash name hdr-ht) (list val))))))))
    (let ((pairs nil))
      (maphash (lambda (k vs)
                 (push (cons (axv:make-ax-str k)
                             (axv:seq->ax-vec (mapcar #'axv:make-ax-str vs)))
                       pairs))
               hdr-ht)
      (values status (axv:pairs->ax-map pairs)))))

(defun live-curl-get (req cfg)
  (let* ((url (axv:ax-str-val (or (axv:ax-map-get-kw req "fetch/url")
                                  (axv:ax-map-get-kw req "url"))))
         (token (axv:ax-map-get-kw req "token"))
         (etag (axv:ax-map-get-kw req "etag"))
         (timeout-ms (axv:ax-int-val (axv:ax-map-get-kw cfg "timeout-ms")))
         (max-time (max 1 (ceiling timeout-ms 1000)))
         (ua (axv:ax-str-val (axv:ax-map-get-kw cfg "user-agent")))
         (apiv (axv:ax-str-val (axv:ax-map-get-kw cfg "api-version")))
         (td (axfs:create-temp-dir "axiom-gh-"))
         (hdr-file (axfs:create-temp-file-path td "hdr-" ".txt")))
    (unwind-protect
         (let ((argv (append (list +curl-exe+
                                   "-sS"
                                   "-D" hdr-file
                                   "--connect-timeout" "5"
                                   "--max-time" (format nil "~D" max-time)
                                   "-H" (format nil "User-Agent: ~A" ua)
                                   "-H" "Accept: application/vnd.github+json"
                                   "-H" (format nil "X-GitHub-Api-Version: ~A" apiv))
                             (when (and token (not (axv:ax-nil-p token)))
                               (list "-H" (format nil "Authorization: Bearer ~A" (axv:ax-str-val token))))
                             (when (and etag (not (axv:ax-nil-p etag)))
                               (list "-H" (format nil "If-None-Match: ~A" (axv:ax-str-val etag))))
                             (list url))))
           (let ((out (axproc:run-bounded-program
                       argv :timeout-seconds (+ max-time 2) :output-cap-bytes 16777216)))
             (when (or (axproc:run-bound-exceeded out)
                       (not (eql 0 (axproc:run-exit out))))
               (axv:operational! "GitHub HTTP GET failed"
                                 (axv:ax-map-of "url" (axv:make-ax-str url)
                                                "exit" (if (axproc:run-exit out)
                                                           (axv:make-ax-int (axproc:run-exit out))
                                                           axv:+nil+))))
             (multiple-value-bind (status hdrs)
                 (parse-http-header-block (axfs:read-file-octets hdr-file))
               (let* ((body-bytes (axproc:run-stdout out))
                      (body (if (or (= status 304) (zerop (length body-bytes)))
                                axv:+nil+
                                (axc:json-parse (axr:decode-strict-utf8! body-bytes)))))
                 (axv:ax-map-of
                  "fetch/status" (axv:make-ax-int status)
                  "fetch/headers" hdrs
                  "fetch/body" body)))))
      (ignore-errors (axfs:delete-tree-no-follow td)))))

;;; ------------------------------------------------------------------
;;; Retry, Backoff & Pagination

(defun compute-backoff-ms (attempt headers cfg clock-fn)
  (let* ((clock-ms (funcall clock-fn))
         (base-ms (axv:ax-int-val (axv:ax-map-get-kw cfg "base-backoff-ms")))
         (max-ms (axv:ax-int-val (axv:ax-map-get-kw cfg "max-wait-ms")))
         (expo (min max-ms (* base-ms (ash 1 (1- attempt)))))
         (ra (header-first headers "retry-after"))
         (ra-ms (when ra
                  (let ((sec (ignore-errors (parse-integer (axv:str-trim ra)))))
                    (when (and sec (>= sec 0)) (* sec 1000)))))
         (rl (header-first headers "x-ratelimit-reset"))
         (rl-ms (when rl
                  (let ((ep (ignore-errors (parse-integer (axv:str-trim rl)))))
                    (when ep (max 0 (- (* ep 1000) clock-ms))))))
         (hdr-wait (max (or ra-ms 0) (or rl-ms 0))))
    (min max-ms (max hdr-wait expo))))

(defun fetch-with-retries (fetch-fn req cfg clock-fn sleep-fn resource)
  (let ((max-att (axv:ax-int-val (axv:ax-map-get-kw cfg "max-attempts")))
        (url (axv:ax-str-val (or (axv:ax-map-get-kw req "fetch/url")
                                 (axv:ax-map-get-kw req "url")))))
    (loop for att from 1 to max-att
          for resp = (funcall fetch-fn req)
          for status = (axv:ax-int-val (axv:ax-map-get-kw resp "fetch/status"))
          for hdrs = (axv:ax-map-get-kw resp "fetch/headers")
          do (cond
               ((= status 200) (return (values :ok resp)))
               ((= status 304) (return (values :not-modified resp)))
               ((or (= status 401) (= status 403) (= status 404))
                (axv:operational! (format nil "GitHub API terminal failure: HTTP ~D for ~A (~A)"
                                          status resource url)
                                  (axv:ax-map-of "url" (axv:make-ax-str url)
                                                 "resource" (axv:make-ax-str resource)
                                                 "status" (axv:make-ax-int status))))
               ((or (= status 429) (<= 500 status 599))
                (if (= att max-att)
                    (axv:retry-exhausted!
                     (format nil "retry budget exhausted after ~D attempts (last status ~D)"
                             max-att status)
                     (axv:ax-map-of "url" (axv:make-ax-str url)
                                    "resource" (axv:make-ax-str resource)
                                    "attempts" (axv:make-ax-int max-att)
                                    "status" (axv:make-ax-int status)))
                    (let ((ms (compute-backoff-ms att hdrs cfg clock-fn)))
                      (when sleep-fn (funcall sleep-fn ms)))))
               (t
                (axv:operational! (format nil "GitHub API unexpected status: HTTP ~D for ~A (~A)"
                                          status resource url)
                                  (axv:ax-map-of "url" (axv:make-ax-str url)
                                                 "resource" (axv:make-ax-str resource)
                                                 "status" (axv:make-ax-int status))))))))

(defun fetch-single-with-retries (fetch-fn req cfg clock-fn sleep-fn resource)
  (handler-case
      (fetch-with-retries fetch-fn req cfg clock-fn sleep-fn resource)
    (axv:axiom-error (e)
      (if (eq (axv:axiom-error-kind e) :retry-exhausted)
          (let* ((det (axv:axiom-error-details e))
                 (att (and (axv:ax-map-p det) (axv:ax-map-get-kw det "attempts")))
                 (st (and (axv:ax-map-p det) (axv:ax-map-get-kw det "status"))))
            (axv:operational!
             (format nil "Retry budget exhausted for ~A: ~D attempts (last status ~D)"
                     resource
                     (if (axv:ax-int-p att) (axv:ax-int-val att) 0)
                     (if (axv:ax-int-p st) (axv:ax-int-val st) 0))
             det))
          (error e)))))

(defun resolve-credential (opts)
  (when (axv:ax-map-contains-kw? opts "token")
    (axv:invalid! "Raw :token option is forbidden; pass :token-file or AXIOM_GITHUB_TOKEN" nil))
  (let ((tf (axv:ax-map-get-kw opts "token-file")))
    (cond
      ((and tf (not (axv:ax-nil-p tf)))
       (let ((p (and (axv:ax-str-p tf) (axv:ax-str-val tf))))
         (unless (and p (axfs:regular-file-p p))
           (axv:invalid! "Token file does not exist" (axv:ax-map-of "path" (or tf axv:+nil+))))
         (let ((tok (axv:str-trim (axr:decode-strict-utf8! (axfs:read-file-octets p)))))
           (unless (axv:non-blank-str-p tok)
             (axv:invalid! "Token file is blank" nil))
           tok)))
      (t
       (let* ((env-map (axv:ax-map-get-kw opts "env"))
              (env-tok (cond
                         ((axv:ax-map-p env-map)
                          (let ((v (axv:ax-map-get-str env-map "AXIOM_GITHUB_TOKEN")))
                            (when (axv:ax-str-p v) (axv:ax-str-val v))))
                         (t (uiop:getenv "AXIOM_GITHUB_TOKEN")))))
         (when (and env-tok (axv:non-blank-str-p env-tok))
           (axv:str-trim env-tok)))))))

;;; ------------------------------------------------------------------
;;; Provider Mapping Helpers & Strict Payload Validation

(defun map-get-str-key (m k)
  (when (axv:ax-map-p m)
    (axv:ax-map-get-str m k)))

(defun map-has-str-key-p (m k)
  (and (axv:ax-map-p m)
       (axv:ax-map-contains? m (axv:make-ax-str k))))

(defun ax-str-value (v &optional default)
  (if (axv:ax-str-p v) (axv:ax-str-val v) default))

(defun provider-field! (obj field pred resource)
  (unless (axv:ax-map-p obj)
    (axv:operational! (format nil "Malformed provider payload for ~A: expected an object" resource)
                      (axv:ax-map-of "resource" (axv:make-ax-str resource))))
  (unless (map-has-str-key-p obj field)
    (axv:operational! (format nil "Malformed provider payload for ~A: missing required field \"~A\"" resource field)
                      (axv:ax-map-of "resource" (axv:make-ax-str resource)
                                     "field" (axv:make-ax-str field))))
  (let ((v (map-get-str-key obj field)))
    (unless (funcall pred v)
      (axv:operational! (format nil "Malformed provider payload for ~A: invalid field \"~A\"" resource field)
                        (axv:ax-map-of "resource" (axv:make-ax-str resource)
                                       "field" (axv:make-ax-str field))))
    v))

(defun ax-non-blank-str-p (v)
  (and (axv:ax-str-p v) (axv:non-blank-str-p (axv:ax-str-val v))))

(defun ax-sha40-p (v)
  (and (axv:ax-str-p v) (axv:sha40-str-p (axv:ax-str-val v))))

(defun ax-login-p (v)
  (and (axv:ax-str-p v) (axgh:github-login-p (axv:ax-str-val v))))

(defun ax-repo-p (v)
  (and (axv:ax-str-p v) (axgh:github-repo-p (axv:ax-str-val v))))

(defun ax-digest-p (v)
  (and (axv:ax-str-p v) (axv:digest-str-p (axv:ax-str-val v))))

(defun extract-rate-limit (headers prev)
  (let ((lim (header-first headers "x-ratelimit-limit"))
        (rem (header-first headers "x-ratelimit-remaining"))
        (rst (header-first headers "x-ratelimit-reset")))
    (if (or lim rem rst)
        (axv:ax-map-of
         "rate-limit/limit" (if lim (axv:make-ax-int (parse-integer lim)) (axv:ax-map-get-kw prev "rate-limit/limit"))
         "rate-limit/remaining" (if rem (axv:make-ax-int (parse-integer rem)) (axv:ax-map-get-kw prev "rate-limit/remaining"))
         "rate-limit/reset" (if rst (axv:make-ax-int (parse-integer rst)) (axv:ax-map-get-kw prev "rate-limit/reset")))
        prev)))

(defun extract-collection-items (body items-key resource)
  (cond
    ((axv:ax-vec-p body) (coerce (axv:ax-vec-items body) 'list))
    ((and (axv:ax-map-p body) items-key (axv:ax-vec-p (map-get-str-key body items-key)))
     (coerce (axv:ax-vec-items (map-get-str-key body items-key)) 'list))
    (t
     (axv:operational! (format nil "Malformed provider payload for ~A: expected array or \"~A\""
                               resource (or items-key "body"))
                       (axv:ax-map-of "resource" (axv:make-ax-str resource)
                                      "field" (axv:make-ax-str (or items-key "body")))))))

(defun paginate-collection (url fetch-fn cfg cache cache-key-base base head token
                            coll-name items-key resource item-mapper urls-ref etags-ref rl-ref clock-fn sleep-fn
                            &optional run-id-for-fail)
  (let ((cur-url url)
        (pages 0)
        (items nil)
        (fail-step nil))
    (loop while cur-url
          do (incf pages)
             (let* ((ckey (append cache-key-base (list resource cur-url)))
                    (raw-cached (etag-cache-get cache ckey))
                    (cached (when (and raw-cached
                                       (equal (getf raw-cached :base) base)
                                       (equal (getf raw-cached :head) head))
                              raw-cached)))
               (when (and raw-cached (null cached))
                 (etag-cache-invalidate! cache ckey))
               (let ((etag (when cached (getf cached :etag))))
                 (handler-case
                     (multiple-value-bind (kind resp)
                         (fetch-with-retries
                          fetch-fn
                          (axv:ax-map-of "url" (axv:make-ax-str cur-url)
                                         "fetch/url" (axv:make-ax-str cur-url)
                                         "token" (if token (axv:make-ax-str token) axv:+nil+)
                                         "etag" (if etag (axv:make-ax-str etag) axv:+nil+))
                          cfg clock-fn sleep-fn resource)
                       (let* ((hdrs (axv:ax-map-get-kw resp "fetch/headers"))
                              (resp-etag (or (header-first hdrs "etag") etag)))
                         (push (cons cur-url resp-etag) (car etags-ref))
                         (push cur-url (car urls-ref))
                         (setf (car rl-ref) (extract-rate-limit hdrs (car rl-ref)))
                         (cond
                           ((eq kind :not-modified)
                            (let ((live (etag-cache-get cache ckey)))
                              (unless (and live
                                           (equal (getf live :base) base)
                                           (equal (getf live :head) head))
                                (axv:operational!
                                 (format nil "Stale ETag cache hit for ~A: 304 names entry under different base/head SHAs" resource)
                                 (axv:ax-map-of "resource" (axv:make-ax-str resource)
                                                "url" (axv:make-ax-str cur-url))))
                              (let* ((raw-items (extract-collection-items (getf live :body) items-key resource))
                                     (mapped (mapcar item-mapper raw-items))
                                     (nxt (or (parse-next-link hdrs) (getf live :next-url))))
                                (dolist (it mapped) (push it items))
                                (setf cur-url nxt))))
                           (t
                            (let* ((raw-body (axv:ax-map-get-kw resp "fetch/body"))
                                   (raw-items (extract-collection-items raw-body items-key resource))
                                   (mapped (mapcar item-mapper raw-items))
                                   (nxt (parse-next-link hdrs)))
                              (when resp-etag
                                (etag-cache-put cache ckey
                                                (list :etag resp-etag :base base :head head
                                                      :body raw-body :next-url nxt)))
                              (dolist (it mapped) (push it items))
                              (setf cur-url nxt))))))
                   (axv:axiom-error (e)
                     (if (eq (axv:axiom-error-kind e) :retry-exhausted)
                         (progn
                           (setf fail-step (axv:ax-map-of
                                            "collection" (axv:kw coll-name)
                                            "page" (axv:make-ax-int pages)
                                            "reason" (axv:make-ax-str (axv:axiom-error-message e))
                                            "github/run-id" (if run-id-for-fail
                                                                (axv:make-ax-int run-id-for-fail)
                                                                axv:+nil+)))
                           (return))
                         (error e)))))))
    (if fail-step
        (values nil pages fail-step)
        (values (nreverse items) pages nil))))

(defun map-github-file-entry (f)
  (let* ((res "changed files")
         (status-ax (provider-field! f "status" #'axv:ax-str-p res))
         (status-s (axv:ax-str-val status-ax))
         (ck (axgh:change-kind-from-provider-status status-s)))
    (unless (and ck (not (axv:ax-nil-p ck)))
      (axv:operational! "Malformed provider payload for changed files: invalid field \"status\""
                        (axv:ax-map-of "resource" (axv:make-ax-str res)
                                       "field" (axv:make-ax-str "status"))))
    (let* ((fname (provider-field! f "filename" #'ax-non-blank-str-p res))
           (prev (map-get-str-key f "previous_filename"))
           (cks (axv:ax-kw-name ck)))
      (when (and prev (not (axv:ax-nil-p prev)) (not (ax-non-blank-str-p prev)))
        (axv:operational! "Malformed provider payload for changed files: invalid field \"previous_filename\""
                          (axv:ax-map-of "resource" (axv:make-ax-str res)
                                         "field" (axv:make-ax-str "previous_filename"))))
      (when (and (string= cks "renamed") (or (null prev) (axv:ax-nil-p prev)))
        (axv:operational! "Malformed provider payload for changed files: renamed entry without \"previous_filename\""
                          (axv:ax-map-of "resource" (axv:make-ax-str res)
                                         "field" (axv:make-ax-str "previous_filename"))))
      (let ((op (cond
                  ((string= cks "added") axv:+nil+)
                  ((string= cks "renamed") prev)
                  (t fname)))
            (np (cond
                  ((string= cks "removed") axv:+nil+)
                  (t fname))))
        (axv:ax-map-of
         "change/kind" ck
         "path/kind" (axv:kw "file")
         "change/old-path" op
         "change/new-path" np
         "change/old-mode" axv:+nil+
         "change/new-mode" axv:+nil+
         "path/target" axv:+nil+
         "path/commit" axv:+nil+
         "path/unsafe-reason" axv:+nil+)))))

(defun parse-attempt-objects! (raw-attempts resource)
  (when (null raw-attempts)
    (axv:operational! (format nil "Malformed provider payload for ~A: no attempts enumerated" resource)
                      (axv:ax-map-of "resource" (axv:make-ax-str resource))))
  (let ((mapped nil)
        (nums nil))
    (dolist (a raw-attempts)
      (let* ((num-ax (provider-field! a "attempt_number" #'axv:pos-int-p resource))
             (conc-ax (provider-field! a "conclusion" #'axv:ax-str-p resource))
             (url-ax (provider-field! a "url" #'ax-non-blank-str-p resource)))
        (push (axv:ax-int-val num-ax) nums)
        (push (axv:ax-map-of
               "github/attempt" num-ax
               "github/conclusion" (axgh:conclusion-from-provider (axv:ax-str-val conc-ax))
               "evidence/url" url-ax)
              mapped)))
    (setf mapped (nreverse mapped)
          nums (nreverse nums))
    (when (/= (length nums) (length (remove-duplicates nums)))
      (axv:operational! (format nil "Inconsistent identity for ~A: duplicate attempt numbers" resource)
                        (axv:ax-map-of "resource" (axv:make-ax-str resource))))
    (unless (equal nums (sort (copy-list nums) #'<))
      (axv:operational! (format nil "Inconsistent identity for ~A: attempt numbers not in ascending order" resource)
                        (axv:ax-map-of "resource" (axv:make-ax-str resource))))
    mapped))

(defun actor-login! (obj resource)
  (let ((actor (provider-field! obj "actor" (lambda (v) (and v (not (axv:ax-nil-p v)))) resource)))
    (let ((lg (cond
                ((axv:ax-map-p actor) (map-get-str-key actor "login"))
                (t actor))))
      (unless (ax-non-blank-str-p lg)
        (axv:operational! (format nil "Malformed provider payload for ~A: invalid field \"actor\"" resource)
                          (axv:ax-map-of "resource" (axv:make-ax-str resource)
                                         "field" (axv:make-ax-str "actor"))))
      lg)))

(defun parse-pr-body! (pr-body pr-url expected-number)
  (let ((res "pull request"))
    (unless (axv:ax-map-p pr-body)
      (axv:operational! "Malformed provider payload for pull request: expected an object"
                        (axv:ax-map-of "resource" (axv:make-ax-str res))))
    (let* ((num-ax (provider-field! pr-body "number" #'axv:pos-int-p res))
           (num (axv:ax-int-val num-ax)))
      (when (/= num expected-number)
        (axv:operational! "PR identity mismatch: payload PR number differs from requested PR"
                          (axv:ax-map-of "resource" (axv:make-ax-str res)
                                         "requested" (axv:make-ax-int expected-number)
                                         "observed" num-ax)))
      (let* ((title (provider-field! pr-body "title" #'ax-non-blank-str-p res))
             (state-s (axv:ax-str-val (provider-field! pr-body "state" #'axv:ax-str-p res)))
             (merged-ax (provider-field! pr-body "merged" #'axv:ax-bool-p res))
             (pr-state (axgh:pr-state-from-provider state-s (eq merged-ax axv:+true+))))
        (unless (and pr-state (not (axv:ax-nil-p pr-state)))
          (axv:operational! "Malformed provider payload for pull request: invalid field \"state\""
                            (axv:ax-map-of "resource" (axv:make-ax-str res)
                                           "field" (axv:make-ax-str "state"))))
        (let* ((draft-ax (provider-field! pr-body "draft" #'axv:ax-bool-p res))
               (mergeable-ax (provider-field! pr-body "mergeable" #'axv:ax-bool-p res))
               (base-obj (provider-field! pr-body "base" #'axv:ax-map-p res))
               (base-sha-ax (provider-field! base-obj "sha" #'ax-sha40-p res))
               (head-obj (provider-field! pr-body "head" #'axv:ax-map-p res))
               (head-sha-ax (provider-field! head-obj "sha" #'ax-sha40-p res))
               (head-repo-obj (provider-field! head-obj "repo" #'axv:ax-map-p res))
               (head-owner-obj (provider-field! head-repo-obj "owner" #'axv:ax-map-p res))
               (head-owner-ax (provider-field! head-owner-obj "login" #'ax-login-p res))
               (head-repo-ax (provider-field! head-repo-obj "name" #'ax-repo-p res))
               (ms-ax (axgh:merge-state-from-provider (ax-str-value (map-get-str-key pr-body "merge_state_status"))))
               (pr-rec-url (or (let ((u (map-get-str-key pr-body "url")))
                                 (when (ax-non-blank-str-p u) u))
                               (axv:make-ax-str pr-url))))
          (values base-sha-ax head-sha-ax head-owner-ax head-repo-ax
                  (axv:ax-map-of
                   "github/pr-title" title
                   "github/pr-state" pr-state
                   "github/draft?" draft-ax
                   "github/merge-state" ms-ax
                   "github/mergeable?" mergeable-ax
                   "evidence/url" pr-rec-url)))))))

(defun observe! (opts)
  (axv:ensure! (axv:ax-map-p opts) "Expected GitHub observe options map" nil)
  (let* ((owner (ax-str-value (axv:ax-map-get-kw opts "owner")))
         (repo (ax-str-value (axv:ax-map-get-kw opts "repo")))
         (pr-v (axv:ax-map-get-kw opts "pr"))
         (cfg (let ((c (axv:ax-map-get-kw opts "config")))
                (if (axv:ax-map-p c) (axv:ax-map-merge +default-config+ c) +default-config+)))
         (api-base (string-right-trim "/" (ax-str-value (axv:ax-map-get-kw cfg "api-base"))))
         (per-page (axv:ax-int-val (axv:ax-map-get-kw cfg "per-page")))
         (fetch-fn (or (axv:ax-map-get-kw opts "fetch-fn")
                       (axv:ax-map-get-kw opts "fetch")
                       (lambda (r) (live-curl-get r cfg))))
         (cache (or (axv:ax-map-get-kw opts "etag-cache") (new-etag-cache)))
         (clock-fn (or (axv:ax-map-get-kw opts "clock-fn") #'axproc:now-epoch-ms))
         (sleep-fn (axv:ax-map-get-kw opts "sleep-fn"))
         (token (resolve-credential opts)))
    (axv:ensure! (axgh:github-login-p owner) "Invalid GitHub owner" nil)
    (axv:ensure! (axgh:github-repo-p repo) "Invalid GitHub repository" nil)
    (axv:ensure! (axv:pos-int-p pr-v) "Invalid PR number" nil)
    (let* ((pr-num (axv:ax-int-val pr-v))
           (repo-api (format nil "~A/repos/~A/~A" api-base owner repo))
           (pr-url (format nil "~A/pulls/~D" repo-api pr-num))
           (urls-ref (list nil))
           (etags-ref (list nil))
           (rl-ref (list (axv:ax-map-of "rate-limit/limit" axv:+nil+
                                        "rate-limit/remaining" axv:+nil+
                                        "rate-limit/reset" axv:+nil+)))
           (auth-p (not (null token)))
           (login axv:+nil+))
      ;; 1. Resolve token login if authenticated
      (when auth-p
        (let ((u-url (format nil "~A/user" api-base)))
          (multiple-value-bind (kind resp)
              (fetch-single-with-retries
               fetch-fn
               (axv:ax-map-of "url" (axv:make-ax-str u-url)
                              "fetch/url" (axv:make-ax-str u-url)
                              "token" (axv:make-ax-str token)
                              "etag" axv:+nil+)
               cfg clock-fn sleep-fn "token identity")
            (declare (ignore kind))
            (let* ((hdrs (axv:ax-map-get-kw resp "fetch/headers"))
                   (body (axv:ax-map-get-kw resp "fetch/body")))
              (push (cons u-url (header-first hdrs "etag")) (car etags-ref))
              (push u-url (car urls-ref))
              (setf (car rl-ref) (extract-rate-limit hdrs (car rl-ref)))
              (setf login (provider-field! body "login" #'ax-login-p "token identity"))))))
      ;; 2. Fetch PR object
      (multiple-value-bind (kind pr-resp)
          (fetch-single-with-retries
           fetch-fn
           (axv:ax-map-of "url" (axv:make-ax-str pr-url)
                          "fetch/url" (axv:make-ax-str pr-url)
                          "token" (if token (axv:make-ax-str token) axv:+nil+)
                          "etag" axv:+nil+)
           cfg clock-fn sleep-fn "pull request")
        (declare (ignore kind))
        (let* ((hdrs (axv:ax-map-get-kw pr-resp "fetch/headers"))
               (pr-body (axv:ax-map-get-kw pr-resp "fetch/body")))
          (push (cons pr-url (header-first hdrs "etag")) (car etags-ref))
          (push pr-url (car urls-ref))
          (setf (car rl-ref) (extract-rate-limit hdrs (car rl-ref)))
          (multiple-value-bind (base-ax head-ax head-owner-ax head-repo-ax pr-rec)
              (parse-pr-body! pr-body pr-url pr-num)
            (let* ((base-sha (axv:ax-str-val base-ax))
                   (head-sha (axv:ax-str-val head-ax))
                   (ckey-base (list owner repo "pr" pr-num))
                   (files-url (format nil "~A/files?per_page=~D" pr-url per-page))
                   (runs-url (format nil "~A/actions/runs?per_page=~D" repo-api per-page))
                   (reviews-url (format nil "~A/reviews?per_page=~D" pr-url per-page))
                   (artifacts-url (format nil "~A/actions/artifacts?per_page=~D" repo-api per-page))
                   (fail-step nil)
                   (chg-res (axv:ax-map-of "pagination/complete" axv:+true+ "pagination/pages" (axv:make-ax-int 1) "changes" (axv:ax-vec-of)))
                   (runs-res (axv:ax-map-of "pagination/complete" axv:+true+ "pagination/pages" (axv:make-ax-int 1) "runs" (axv:ax-vec-of)))
                   (revs-res (axv:ax-map-of "pagination/complete" axv:+true+ "pagination/pages" (axv:make-ax-int 1) "reviews" (axv:ax-vec-of)))
                   (arts-res (axv:ax-map-of "pagination/complete" axv:+true+ "pagination/pages" (axv:make-ax-int 1) "artifacts" (axv:ax-vec-of))))
              ;; 3. Paginate changes
              (multiple-value-bind (citems cpages cfs)
                  (paginate-collection
                   files-url fetch-fn cfg cache ckey-base base-sha head-sha token
                   "changes" nil "changed files" #'map-github-file-entry
                   urls-ref etags-ref rl-ref clock-fn sleep-fn)
                (if cfs
                    (setf fail-step cfs
                          chg-res (axv:ax-map-of "pagination/complete" axv:+false+
                                                 "pagination/pages" (axv:make-ax-int cpages)
                                                 "changes" (axv:ax-vec-of)))
                    (setf chg-res (axv:ax-map-of "pagination/complete" axv:+true+
                                                 "pagination/pages" (axv:make-ax-int (max 1 cpages))
                                                 "changes" (axv:seq->ax-vec citems)))))
              ;; 4. Paginate runs & jobs/attempts (unless earlier step failed)
              (unless fail-step
                (multiple-value-bind (ritems rpages rfs)
                    (paginate-collection
                     runs-url fetch-fn cfg cache ckey-base base-sha head-sha token
                     "runs" "workflow_runs" "workflow runs" #'identity
                     urls-ref etags-ref rl-ref clock-fn sleep-fn)
                  (if rfs
                      (setf fail-step rfs
                            runs-res (axv:ax-map-of "pagination/complete" axv:+false+
                                                    "pagination/pages" (axv:make-ax-int rpages)
                                                    "runs" (axv:ax-vec-of)))
                      (let ((mapped-runs nil)
                            (seen-run-ids (make-hash-table :test #'eql)))
                        (dolist (ro ritems)
                          (when fail-step (return))
                          (let* ((rres "workflow runs")
                                 (rid-ax (provider-field! ro "id" #'axv:pos-int-p rres))
                                 (rid-n (axv:ax-int-val rid-ax))
                                 (run-res (format nil "run ~D" rid-n)))
                            (when (gethash rid-n seen-run-ids)
                              (axv:operational! "Inconsistent identity for workflow runs: duplicate run ID"
                                                (axv:ax-map-of "resource" (axv:make-ax-str rres)
                                                               "run-id" rid-ax)))
                            (setf (gethash rid-n seen-run-ids) t)
                            (let* ((wf-name (provider-field! ro "name" #'ax-non-blank-str-p rres))
                                   (wf-path (provider-field! ro "path" #'ax-non-blank-str-p rres))
                                   (wf-event (provider-field! ro "event" #'ax-non-blank-str-p rres))
                                   (wf-actor (actor-login! ro rres))
                                   (wf-sha (provider-field! ro "head_sha" #'ax-sha40-p rres))
                                   (stated-conc (axgh:conclusion-from-provider
                                                 (axv:ax-str-val (provider-field! ro "conclusion" #'axv:ax-str-p rres))))
                                   (att-url (axv:ax-str-val (provider-field! ro "attempts_url" #'ax-non-blank-str-p rres)))
                                   (jobs-url (axv:ax-str-val (provider-field! ro "jobs_url" #'ax-non-blank-str-p rres)))
                                   (run-url (provider-field! ro "url" #'ax-non-blank-str-p rres)))
                              (multiple-value-bind (aitems-raw apgs afs)
                                  (paginate-collection
                                   att-url fetch-fn cfg cache ckey-base base-sha head-sha token
                                   "runs" "attempts" (format nil "run ~D attempts" rid-n) #'identity
                                   urls-ref etags-ref rl-ref clock-fn sleep-fn)
                                (declare (ignore apgs))
                                (if afs
                                    (setf fail-step (axv:ax-map-assoc-kw
                                                     afs "reason"
                                                     (axv:make-ax-str
                                                      (format nil "run ~D attempts page: ~A"
                                                              rid-n (axv:ax-str-val (axv:ax-map-get-kw afs "reason")))))
                                          runs-res (axv:ax-map-of "pagination/complete" axv:+false+
                                                                  "pagination/pages" (axv:make-ax-int (max 1 rpages))
                                                                  "runs" (axv:ax-vec-of)))
                                    (let* ((ratts (parse-attempt-objects! aitems-raw (format nil "run ~D attempts" rid-n)))
                                           (latest-att (car (last ratts)))
                                           (run-att-nums (mapcar (lambda (a) (axv:ax-int-val (axv:ax-map-get-kw a "github/attempt"))) ratts)))
                                      (unless (axv:ax-equal stated-conc (axv:ax-map-get-kw latest-att "github/conclusion"))
                                        (axv:operational!
                                         (format nil "Inconsistent identity for ~A: run conclusion differs from the latest attempt's conclusion" run-res)
                                         (axv:ax-map-of "resource" (axv:make-ax-str run-res))))
                                      (multiple-value-bind (jitems jpgs jfs)
                                          (paginate-collection
                                           jobs-url fetch-fn cfg cache ckey-base base-sha head-sha token
                                           "jobs" "jobs" (format nil "run ~D jobs" rid-n) #'identity
                                           urls-ref etags-ref rl-ref clock-fn sleep-fn rid-n)
                                        (let ((jcoll nil))
                                          (if jfs
                                              (setf fail-step jfs
                                                    jcoll (axv:ax-map-of "pagination/complete" axv:+false+
                                                                         "pagination/pages" (axv:make-ax-int jpgs)
                                                                         "jobs" (axv:ax-vec-of)))
                                              (let ((mapped-jobs nil))
                                                (dolist (jo jitems)
                                                  (when fail-step (return))
                                                  (let* ((jres (format nil "run ~D jobs" rid-n))
                                                         (jid-ax (provider-field! jo "id" #'axv:pos-int-p jres))
                                                         (jid-n (axv:ax-int-val jid-ax))
                                                         (job-res (format nil "job ~D" jid-n))
                                                         (jname (provider-field! jo "name" #'ax-non-blank-str-p jres))
                                                         (jrun-id (map-get-str-key jo "run_id")))
                                                    (when (and jrun-id (not (axv:ax-nil-p jrun-id))
                                                               (not (axv:ax-equal jrun-id rid-ax)))
                                                      (axv:operational!
                                                       (format nil "Inconsistent identity for ~A: job run association differs from parent run" job-res)
                                                       (axv:ax-map-of "resource" (axv:make-ax-str job-res)
                                                                      "job-run-id" jrun-id
                                                                      "run-id" rid-ax)))
                                                    (let* ((jconc (axgh:conclusion-from-provider
                                                                   (axv:ax-str-val (provider-field! jo "conclusion" #'axv:ax-str-p jres))))
                                                           (jatt-ax (provider-field! jo "run_attempt" #'axv:pos-int-p jres))
                                                           (jatt-n (axv:ax-int-val jatt-ax))
                                                           (ja-url (axv:ax-str-val (provider-field! jo "attempts_url" #'ax-non-blank-str-p jres)))
                                                           (jurl (provider-field! jo "url" #'ax-non-blank-str-p jres))
                                                           (raw-axes (or (map-get-str-key jo "matrix")
                                                                         (map-get-str-key jo "matrix_axes"))))
                                                      (when (and raw-axes (not (axv:ax-nil-p raw-axes)))
                                                        (unless (and (axv:ax-map-p raw-axes)
                                                                     (loop for (ak . av) across (axv:ax-map-entries raw-axes)
                                                                           always (and (or (ax-non-blank-str-p ak) (axv:ax-kw-p ak))
                                                                                       (ax-non-blank-str-p av))))
                                                          (axv:operational!
                                                           (format nil "Malformed provider payload for ~A: invalid field \"matrix\"" job-res)
                                                           (axv:ax-map-of "resource" (axv:make-ax-str job-res)
                                                                          "field" (axv:make-ax-str "matrix")))))
                                                      (multiple-value-bind (ja-raw japgs jafs)
                                                          (paginate-collection
                                                           ja-url fetch-fn cfg cache ckey-base base-sha head-sha token
                                                           "jobs" "attempts" (format nil "job ~D attempts" jid-n) #'identity
                                                           urls-ref etags-ref rl-ref clock-fn sleep-fn rid-n)
                                                        (declare (ignore japgs))
                                                        (if jafs
                                                            (setf fail-step (axv:ax-map-assoc-kw
                                                                             jafs "reason"
                                                                             (axv:make-ax-str
                                                                              (format nil "job ~D attempts page: ~A"
                                                                                      jid-n (axv:ax-str-val (axv:ax-map-get-kw jafs "reason")))))
                                                                  jcoll (axv:ax-map-of "pagination/complete" axv:+false+
                                                                                       "pagination/pages" (axv:make-ax-int (axv:ax-int-val (axv:ax-map-get-kw jafs "page")))
                                                                                       "jobs" (axv:ax-vec-of)))
                                                            (let* ((jatts (parse-attempt-objects! ja-raw (format nil "job ~D attempts" jid-n)))
                                                                   (sel-att (car (last jatts)))
                                                                   (sel-num (axv:ax-int-val (axv:ax-map-get-kw sel-att "github/attempt"))))
                                                              (when (/= jatt-n sel-num)
                                                                (axv:operational!
                                                                 (format nil "Inconsistent identity for ~A: provider's latest attempt number differs from enumerated attempts" job-res)
                                                                 (axv:ax-map-of "resource" (axv:make-ax-str job-res))))
                                                              (dolist (ja jatts)
                                                                (let ((n (axv:ax-int-val (axv:ax-map-get-kw ja "github/attempt"))))
                                                                  (unless (member n run-att-nums)
                                                                    (axv:operational!
                                                                     (format nil "Inconsistent identity for ~A: job attempt has no matching run attempt" job-res)
                                                                     (axv:ax-map-of "resource" (axv:make-ax-str job-res))))))
                                                              (unless (axv:ax-equal jconc (axv:ax-map-get-kw sel-att "github/conclusion"))
                                                                (axv:operational!
                                                                 (format nil "Inconsistent identity for ~A: job conclusion differs from the selected attempt's conclusion" job-res)
                                                                 (axv:ax-map-of "resource" (axv:make-ax-str job-res))))
                                                              (let ((axes (if (axv:ax-map-p raw-axes)
                                                                              (axv:pairs->ax-map
                                                                               (loop for (ak . av) across (axv:ax-map-entries raw-axes)
                                                                                     collect (cons (if (axv:ax-kw-p ak) ak (axv:kw (axv:ax-str-val ak))) av)))
                                                                              (axv:ax-map-of))))
                                                                (push (axv:ax-map-of
                                                                       "github/job-id" jid-ax
                                                                       "github/job-name" jname
                                                                       "github/conclusion" jconc
                                                                       "github/selected-attempt" (axv:make-ax-int sel-num)
                                                                       "github/attempts" (axv:seq->ax-vec jatts)
                                                                       "matrix/axes" axes
                                                                       "evidence/url" jurl)
                                                                      mapped-jobs))))))))
                                                (unless jcoll
                                                  (setf jcoll (axv:ax-map-of "pagination/complete" axv:+true+
                                                                             "pagination/pages" (axv:make-ax-int (max 1 jpgs))
                                                                             "jobs" (axv:seq->ax-vec (nreverse mapped-jobs)))))))
                                          (push (axv:ax-map-of
                                                 "github/run-id" rid-ax
                                                 "github/workflow-name" wf-name
                                                 "github/workflow-path" wf-path
                                                 "github/event" wf-event
                                                 "github/actor" wf-actor
                                                 "github/head-sha" wf-sha
                                                 "github/conclusion" stated-conc
                                                 "github/attempts" (axv:seq->ax-vec ratts)
                                                 "github/jobs" jcoll
                                                 "evidence/url" run-url)
                                                mapped-runs)))))))))
                        (unless (and fail-step (axv:kw-is (axv:ax-map-get-kw fail-step "collection") nil "runs"))
                          (setf runs-res (axv:ax-map-of "pagination/complete" axv:+true+
                                                        "pagination/pages" (axv:make-ax-int (max 1 rpages))
                                                        "runs" (axv:seq->ax-vec (nreverse mapped-runs)))))))))
              ;; 5. Paginate reviews (if still complete)
              (unless fail-step
                (multiple-value-bind (vitems vpages vfs)
                    (paginate-collection
                     reviews-url fetch-fn cfg cache ckey-base base-sha head-sha token
                     "reviews" nil "reviews"
                     (lambda (rv)
                       (let* ((rres "reviews")
                              (id-ax (provider-field! rv "id" #'axv:pos-int-p rres))
                              (user-obj (provider-field! rv "user" #'axv:ax-map-p rres))
                              (reviewer (provider-field! user-obj "login" #'ax-login-p rres))
                              (st-s (axv:ax-str-val (provider-field! rv "state" #'axv:ax-str-p rres)))
                              (st-kw (axgh:review-state-from-provider st-s)))
                         (unless (and st-kw (not (axv:ax-nil-p st-kw)))
                           (axv:operational! "Malformed provider payload for reviews: invalid field \"state\""
                                             (axv:ax-map-of "resource" (axv:make-ax-str rres)
                                                            "field" (axv:make-ax-str "state"))))
                         (let* ((csha (provider-field! rv "commit_id" #'ax-sha40-p rres))
                                (sub-ax (provider-field! rv "submitted_at" #'axv:ax-str-p rres))
                                (sub-ep (parse-iso8601-utc (axv:ax-str-val sub-ax) rres "submitted_at"))
                                (url-ax (provider-field! rv "url" #'ax-non-blank-str-p rres)))
                           (axv:ax-map-of
                            "github/review-id" id-ax
                            "github/reviewer" reviewer
                            "github/state" st-kw
                            "github/commit-sha" csha
                            "github/submitted-at" (axv:make-ax-int sub-ep)
                            "evidence/url" url-ax))))
                     urls-ref etags-ref rl-ref clock-fn sleep-fn)
                  (if vfs
                      (setf fail-step vfs
                            revs-res (axv:ax-map-of "pagination/complete" axv:+false+
                                                    "pagination/pages" (axv:make-ax-int vpages)
                                                    "reviews" (axv:ax-vec-of)))
                      (setf revs-res (axv:ax-map-of "pagination/complete" axv:+true+
                                                    "pagination/pages" (axv:make-ax-int (max 1 vpages))
                                                    "reviews" (axv:seq->ax-vec vitems))))))
              ;; 6. Paginate artifacts (if still complete)
              (unless fail-step
                (multiple-value-bind (aitems apages afs)
                    (paginate-collection
                     artifacts-url fetch-fn cfg cache ckey-base base-sha head-sha token
                     "artifacts" "artifacts" "artifacts"
                     (lambda (ar)
                       (let* ((ares "artifacts")
                              (nm (provider-field! ar "name" #'ax-non-blank-str-p ares))
                              (dig (map-get-str-key ar "digest"))
                              (exp-raw (map-get-str-key ar "expires_at"))
                              (url-ax (provider-field! ar "url" #'ax-non-blank-str-p ares)))
                         (when (and dig (not (axv:ax-nil-p dig)) (not (ax-digest-p dig)))
                           (axv:operational! "Malformed provider payload for artifacts: invalid field \"digest\""
                                             (axv:ax-map-of "resource" (axv:make-ax-str ares)
                                                            "field" (axv:make-ax-str "digest"))))
                         (let ((exp-ep
                                 (if (and exp-raw (not (axv:ax-nil-p exp-raw)))
                                     (progn
                                       (unless (axv:ax-str-p exp-raw)
                                         (axv:operational! "Malformed provider payload for artifacts: invalid field \"expires_at\""
                                                           (axv:ax-map-of "resource" (axv:make-ax-str ares)
                                                                          "field" (axv:make-ax-str "expires_at"))))
                                       (axv:make-ax-int (parse-iso8601-utc (axv:ax-str-val exp-raw) ares "expires_at")))
                                     axv:+nil+)))
                           (axv:ax-map-of
                            "github/artifact-name" nm
                            "github/digest" (or dig axv:+nil+)
                            "github/expires-at" exp-ep
                            "evidence/url" url-ax))))
                     urls-ref etags-ref rl-ref clock-fn sleep-fn)
                  (if afs
                      (setf fail-step afs
                            arts-res (axv:ax-map-of "pagination/complete" axv:+false+
                                                    "pagination/pages" (axv:make-ax-int apages)
                                                    "artifacts" (axv:ax-vec-of)))
                      (setf arts-res (axv:ax-map-of "pagination/complete" axv:+true+
                                                    "pagination/pages" (axv:make-ax-int (max 1 apages))
                                                    "artifacts" (axv:seq->ax-vec aitems))))))
              ;; Assemble provenance unique urls & latest etag per url
              (let ((uniq-urls nil)
                    (etag-tbl (make-hash-table :test #'equal)))
                (dolist (u (nreverse (car urls-ref)))
                  (unless (member u uniq-urls :test #'string=)
                    (push u uniq-urls)))
                (setf uniq-urls (nreverse uniq-urls))
                (dolist (pair (nreverse (car etags-ref)))
                  (setf (gethash (car pair) etag-tbl) (cdr pair)))
                (let* ((etags-map
                         (axv:pairs->ax-map
                          (mapcar (lambda (u)
                                    (let ((et (gethash u etag-tbl)))
                                      (cons (axv:make-ax-str u)
                                            (if et (axv:make-ax-str et) axv:+nil+))))
                                  uniq-urls)))
                       (obs-in (axv:ax-map-of
                                "observation/status" (if fail-step
                                                         (axv:make-kw "observation" "incomplete")
                                                         (axv:kw "complete"))
                                "producer" (axv:ax-map-of
                                            "producer/id" (axv:make-ax-str axgh:+producer-id+)
                                            "producer/authenticated?" (axv:ax-bool-of auth-p)
                                            "github/login" login)
                                "trust" (if auth-p axgh:+authenticated-trust+ axgh:+anonymous-trust+)
                                "subject" (axv:ax-map-of
                                           "github/owner" (axv:make-ax-str owner)
                                           "github/repo" (axv:make-ax-str repo)
                                           "github/pr" pr-v
                                           "git/base" base-ax
                                           "git/head" head-ax
                                           "github/head-repo" (axv:ax-map-of
                                                               "github/owner" head-owner-ax
                                                               "github/repo" head-repo-ax))
                                "value" (axv:ax-map-of
                                         "pr/record" pr-rec
                                         "changes" chg-res
                                         "runs" runs-res
                                         "reviews" revs-res
                                         "artifacts" arts-res)
                                "provenance" (axv:ax-map-of
                                              "api/urls" (axv:seq->ax-vec (mapcar #'axv:make-ax-str uniq-urls))
                                              "api/etags" etags-map
                                              "rate-limit" (car rl-ref)
                                              "http/client" (axv:ax-map-of
                                                             "http/timeout-ms" (axv:ax-map-get-kw cfg "timeout-ms")
                                                             "http/user-agent" (axv:ax-map-get-kw cfg "user-agent")
                                                             "http/api-version" (axv:ax-map-get-kw cfg "api-version")))
                                "scope" (axv:ax-map-of
                                         "github/owner" (axv:make-ax-str owner)
                                         "github/repo" (axv:make-ax-str repo)
                                         "github/pr" pr-v
                                         "revisions" (axv:ax-map-of "base" base-ax "head" head-ax)))))
                  (when fail-step
                    (setf obs-in (axv:ax-map-assoc-kw obs-in "observation/failing-step" fail-step)))
                  (axgh:build-observation obs-in))))))))))
