;;;; Explicit transactional SQLite ledger, snapshot, artifact, lease & outbox store (axiom.adapters.store).
;;;; Matches src/axiom/store.clj schema v1..v5, PRAGMAs, and BEGIN IMMEDIATE concurrency
;;;; so SQLite ledgers are 100% interchangeable between Clojure and Common Lisp.

(in-package #:axiom.adapters.store)

(defparameter +supported-schema-version+ 5)
(defparameter +default-media-type+ "application/octet-stream")
(defconstant +unrecorded-seq+ -1)
(defparameter +retention-statuses+ '("retained" "expired" "superseded"))

(defstruct store-handle
  (db nil)
  (path "" :type string)
  (schema-version 1 :type fixnum))

(defun media-type-p (s)
  (and (stringp s)
       (<= 1 (length s) 128)
       (let ((c0 (char-code (char s 0))))
         (and (or (<= 48 c0 57) (<= 65 c0 90) (<= 97 c0 122))
              (loop for ch across s
                    for c = (char-code ch)
                    always (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122)
                               (find ch "._/+-")))))))

(defun artifact-digest-p (v)
  (and (axv:ax-str-p v) (axv:digest-str-p (axv:ax-str-val v))))

(defun col (row name)
  (cdr (assoc name row :test #'string=)))

(defun run-v1-schema! (db)
  (axsql:db-exec db "CREATE TABLE IF NOT EXISTS schema_version (version INTEGER NOT NULL);")
  (axsql:db-exec db
                 "CREATE TABLE IF NOT EXISTS events (
                    seq INTEGER PRIMARY KEY,
                    event_id TEXT NOT NULL UNIQUE,
                    schema_version INTEGER NOT NULL,
                    stream_id TEXT NOT NULL,
                    dedup_key TEXT NOT NULL UNIQUE,
                    producer TEXT NOT NULL,
                    observed_time INTEGER NOT NULL,
                    ingested_time INTEGER NOT NULL,
                    candidate_id TEXT NOT NULL,
                    payload_digest TEXT NOT NULL,
                    prev_hash TEXT NOT NULL,
                    payload TEXT NOT NULL
                  );")
  (axsql:db-exec db
                 "CREATE TABLE IF NOT EXISTS snapshots (
                    seq INTEGER PRIMARY KEY,
                    reducer_version TEXT NOT NULL,
                    world_digest TEXT NOT NULL,
                    head_hash TEXT NOT NULL,
                    world TEXT NOT NULL
                  );")
  (axsql:db-exec db "DELETE FROM schema_version;")
  (axsql:db-exec db "INSERT INTO schema_version (version) VALUES (1);"))

(defun migrate-step! (db from-ver)
  (axsql:with-tx (db)
    (ecase from-ver
      (1
       (axsql:db-exec db "CREATE INDEX IF NOT EXISTS idx_events_stream_seq ON events(stream_id, seq);")
       (axsql:db-update db "UPDATE schema_version SET version = ?;" 2))
      (2
       (axsql:db-exec db
                      "CREATE TABLE artifacts (
                         digest TEXT PRIMARY KEY,
                         media_type TEXT NOT NULL,
                         size_bytes INTEGER NOT NULL,
                         retention TEXT NOT NULL,
                         location TEXT NOT NULL,
                         recorded_seq INTEGER NOT NULL
                       );")
       (axsql:db-update db "UPDATE schema_version SET version = ?;" 3))
      (3
       (axsql:db-exec db "CREATE INDEX IF NOT EXISTS idx_events_producer_seq ON events(producer, seq);")
       (axsql:db-update db "UPDATE schema_version SET version = ?;" 4))
      (4
       (axsql:db-exec db
                      "CREATE TABLE IF NOT EXISTS current_leases (
                         task_id TEXT PRIMARY KEY,
                         worker_id TEXT NOT NULL,
                         token TEXT NOT NULL,
                         expires_at INTEGER NOT NULL,
                         issued_by TEXT NOT NULL,
                         acquired_seq INTEGER NOT NULL
                       );")
       (axsql:db-update db "UPDATE schema_version SET version = ?;" 5)))))

(defun migrate! (handle)
  (let ((db (store-handle-db handle))
        (ver (store-handle-schema-version handle)))
    (loop while (< ver +supported-schema-version+)
          do (migrate-step! db ver)
             (incf ver))
    (setf (store-handle-schema-version handle) ver)
    handle))

(defun open! (path &key (create nil) (migrate t))
  (let* ((pstr (namestring path))
         (exists-p (axfs:regular-file-p pstr))
         (size (if exists-p (axfs:file-size pstr) 0))
         (fresh-p (or (not exists-p) (zerop (or size 0)))))
    (when (and (not exists-p) (not create))
      (axv:invalid! "Ledger file does not exist" (axv:ax-map-of "path" (axv:make-ax-str pstr))))
    (let ((db (axsql:db-open pstr :create create)))
      (handler-bind
          ((error (lambda (e)
                    (declare (ignore e))
                    (ignore-errors (axsql:db-close db)))))
        (axsql:db-busy-timeout db 5000)
        (axsql:db-exec db "PRAGMA journal_mode=WAL;")
        (axsql:db-busy-timeout db 5000)
        (let ((ver 1))
          (cond
            ((and fresh-p create)
             (axsql:with-tx (db) (run-v1-schema! db))
             (setf ver 1))
            (fresh-p
             (axv:invalid! "Not a ledger database" (axv:ax-map-of "path" (axv:make-ax-str pstr))))
            (t
             (let ((tbl (axsql:db-query-one
                         db "SELECT name FROM sqlite_master WHERE type='table' AND name=?;" "schema_version")))
               (unless tbl
                 (axv:operational! "Missing schema_version table in ledger"
                                   (axv:ax-map-of "reason" (axv:kw "missing-schema-version")))))
             (let ((row (axsql:db-query-one db "SELECT version FROM schema_version LIMIT 1;")))
               (unless (and row (integerp (col row "version")))
                 (axv:operational! "Missing schema version row" nil))
               (setf ver (col row "version"))
               (when (> ver +supported-schema-version+)
                 (axv:operational! "Unsupported future ledger schema version"
                                   (axv:ax-map-of "version" (axv:make-ax-int ver)))))))
          (let ((h (make-store-handle :db db :path pstr :schema-version ver)))
            (when (and migrate (< ver +supported-schema-version+))
              (migrate! h))
            h))))))

(defun close! (handle)
  (when handle
    (axsql:db-close (store-handle-db handle)))
  t)

(defun ledger-identity (handle)
  (let* ((row (axsql:db-query-one (store-handle-db handle)
                                  "SELECT COUNT(*) AS n, COALESCE(MAX(seq), -1) AS max_seq FROM events;"))
         (h (read-head-in-tx (store-handle-db handle))))
    (axv:ax-map-of
     "path" (axv:make-ax-str (store-handle-path handle))
     "schema/version" (axv:make-ax-int (store-handle-schema-version handle))
     "event/count" (axv:make-ax-int (or (col row "n") 0))
     "through/seq" (axv:make-ax-int (or (col row "max_seq") -1))
     "head/hash" (axv:make-ax-str (if h (axled:chain-digest h) "")))))

(defun row->envelope (row)
  (handler-case
      (let* ((payload-str (col row "payload"))
             (payload (axr:read-strict-data payload-str))
             (pdig (col row "payload_digest")))
        (unless (string= pdig (axc:digest payload))
          (axv:operational! "Stored payload digest mismatch" nil))
        (let ((env (axv:ax-map-of
                    "seq" (axv:make-ax-int (col row "seq"))
                    "event/id" (axv:make-ax-str (col row "event_id"))
                    "schema/version" (axv:make-ax-int (col row "schema_version"))
                    "stream/id" (axv:make-ax-str (col row "stream_id"))
                    "dedup/key" (axv:make-ax-str (col row "dedup_key"))
                    "producer" (axv:make-ax-str (col row "producer"))
                    "observed/time" (axv:make-ax-int (col row "observed_time"))
                    "ingested/time" (axv:make-ax-int (col row "ingested_time"))
                    "candidate/id" (axv:make-ax-str (col row "candidate_id"))
                    "payload/digest" (axv:make-ax-str pdig)
                    "prev/hash" (axv:make-ax-str (col row "prev_hash"))
                    "payload" payload)))
          (axled:stored-envelope! env)))
    (axv:axiom-error (e)
      (if (eq (axv:axiom-error-kind e) :invalid)
          (axv:operational! "Corrupt stored envelope in SQLite"
                            (axv:ax-map-of "cause" (axv:make-ax-str (axv:axiom-error-message e))))
          (error e)))))

(defparameter +select-events-cols+
  "SELECT seq, event_id, schema_version, stream_id, dedup_key, producer,
          observed_time, ingested_time, candidate_id, payload_digest, prev_hash, payload")

(defun read-head-in-tx (db)
  (let ((row (axsql:db-query-one db (concatenate 'string +select-events-cols+ " FROM events ORDER BY seq DESC LIMIT 1;"))))
    (when row (row->envelope row))))

(defun head (handle)
  (read-head-in-tx (store-handle-db handle)))

(defun read-range (handle start-seq end-seq)
  (unless (and (integerp start-seq) (integerp end-seq) (>= start-seq 0) (>= end-seq 0))
    (axv:invalid! "Invalid read range" nil))
  (when (< end-seq start-seq)
    (axv:invalid! "Invalid read range: through is before from" nil))
  (let ((rows (axsql:db-query-all (store-handle-db handle)
                                  (concatenate 'string +select-events-cols+
                                               " FROM events WHERE seq >= ? AND seq <= ? ORDER BY seq;")
                                  start-seq end-seq)))
    (mapcar #'row->envelope rows)))

(defun sqlite-detail-str (e)
  (let ((d (axv:axiom-error-details e)))
    (when (axv:ax-map-p d)
      (let ((det (axv:ax-map-get-kw d "detail")))
        (when (axv:ax-str-p det) (axv:ax-str-val det))))))

(defun append-in-tx! (db envelope)
  (let* ((head-env (read-head-in-tx db))
         (expected-prev (if head-env (axled:chain-digest head-env) ""))
         (actual-prev (axv:ax-str-val (axv:ax-map-get-kw envelope "prev/hash"))))
    (unless (string= expected-prev actual-prev)
      (axv:invalid! "Envelope prev-hash does not match ledger head"
                    (axv:ax-map-of "expected" (axv:make-ax-str expected-prev)
                                   "actual" (axv:make-ax-str actual-prev))))
    (let* ((seq-num (if head-env (1+ (axv:ax-int-val (axv:ax-map-get-kw head-env "seq"))) 0))
           (eid (axv:ax-str-val (axv:ax-map-get-kw envelope "event/id")))
           (sv (axv:ax-int-val (axv:ax-map-get-kw envelope "schema/version")))
           (sid (axv:ax-str-val (axv:ax-map-get-kw envelope "stream/id")))
           (dk (axv:ax-str-val (axv:ax-map-get-kw envelope "dedup/key")))
           (prod (axv:ax-str-val (axv:ax-map-get-kw envelope "producer")))
           (ot (axv:ax-int-val (axv:ax-map-get-kw envelope "observed/time")))
           (it (axv:ax-int-val (axv:ax-map-get-kw envelope "ingested/time")))
           (cid (axv:ax-str-val (axv:ax-map-get-kw envelope "candidate/id")))
           (pdig (axv:ax-str-val (axv:ax-map-get-kw envelope "payload/digest")))
           (phash actual-prev)
           (p-edn (axc:edn-str (axv:ax-map-get-kw envelope "payload"))))
      (handler-case
          (axsql:db-update db
                           "INSERT INTO events (seq, event_id, schema_version, stream_id, dedup_key,
                                                producer, observed_time, ingested_time, candidate_id,
                                                payload_digest, prev_hash, payload)
                            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);"
                           seq-num eid sv sid dk prod ot it cid pdig phash p-edn)
        (axv:axiom-error (e)
          (let ((det (or (sqlite-detail-str e) "")))
            (cond
              ((search "events.event_id" det :test #'char-equal)
               (axv:duplicate! "Duplicate event ID"
                               (axv:ax-map-of "reason" (axv:kw "duplicate-event-id")
                                              "event/id" (axv:make-ax-str eid))))
              ((search "events.dedup_key" det :test #'char-equal)
               (axv:duplicate! "Duplicate dedup key"
                               (axv:ax-map-of "reason" (axv:kw "duplicate-dedup-key")
                                              "dedup/key" (axv:make-ax-str dk))))
              (t (error e))))))
      (axv:ax-map-assoc-kw envelope "seq" (axv:make-ax-int seq-num)))))

(defun append! (handle envelope)
  (axled:validate-envelope! envelope)
  (let ((db (store-handle-db handle)))
    (axsql:with-tx (db)
      (append-in-tx! db envelope))))

;;; ------------------------------------------------------------------
;;; Snapshots

(defun store-snapshot! (handle snapshot)
  (axv:shape! snapshot '("snapshot/seq" "reducer/version" "world/digest" "head/hash" "world") "snapshot")
  (let ((db (store-handle-db handle)))
    (axsql:with-tx (db)
      (axsql:db-update db
                       "INSERT OR REPLACE INTO snapshots (seq, reducer_version, world_digest, head_hash, world)
                        VALUES (?, ?, ?, ?, ?);"
                       (axv:ax-int-val (axv:ax-map-get-kw snapshot "snapshot/seq"))
                       (axv:ax-str-val (axv:ax-map-get-kw snapshot "reducer/version"))
                       (axv:ax-str-val (axv:ax-map-get-kw snapshot "world/digest"))
                       (axv:ax-str-val (axv:ax-map-get-kw snapshot "head/hash"))
                       (axc:edn-str (axv:ax-map-get-kw snapshot "world")))))
  snapshot)

(defun latest-snapshot (handle)
  (let ((row (axsql:db-query-one
              (store-handle-db handle)
              "SELECT seq, reducer_version, world_digest, head_hash, world FROM snapshots ORDER BY seq DESC LIMIT 1;")))
    (when row
      (handler-case
          (axv:ax-map-of
           "snapshot/seq" (axv:make-ax-int (col row "seq"))
           "reducer/version" (axv:make-ax-str (col row "reducer_version"))
           "world/digest" (axv:make-ax-str (col row "world_digest"))
           "head/hash" (axv:make-ax-str (col row "head_hash"))
           "world" (axr:read-strict-data (col row "world")))
        (axv:axiom-error (e)
          (if (eq (axv:axiom-error-kind e) :invalid)
              (axv:operational! "Corrupt snapshot row" nil)
              (error e)))))))

(defun take-snapshot! (handle)
  (let* ((envs (read-range handle 0 axv:+int64-max+))
         (snap (axled:build-snapshot envs)))
    (unless (axv:ax-nil-p snap)
      (store-snapshot! handle snap))
    snap))

;;; ------------------------------------------------------------------
;;; Artifacts (Schema v3+)

(defun normalize-retention-status (v)
  (cond
    ((and (axv:ax-kw-p v) (null (axv:ax-kw-ns v))
          (member (axv:ax-kw-name v) +retention-statuses+ :test #'string=))
     (axv:ax-kw-name v))
    ((and (axv:ax-str-p v)
          (member (axv:ax-str-val v) +retention-statuses+ :test #'string=))
     (axv:ax-str-val v))
    ((and (stringp v)
          (member v +retention-statuses+ :test #'string=))
     v)
    ((and (keywordp v)
          (member (string-downcase (symbol-name v)) +retention-statuses+ :test #'string=))
     (string-downcase (symbol-name v)))
    (t nil)))

(defun row->artifact (row)
  (let* ((dig (col row "digest"))
         (mt (col row "media_type"))
         (sz (col row "size_bytes"))
         (ret (col row "retention"))
         (loc (col row "location"))
         (rseq (col row "recorded_seq")))
    (unless (and (stringp dig) (axv:digest-str-p dig))
      (axv:operational! "Stored artifact digest is malformed"
                        (axv:ax-map-of "reason" (axv:kw "malformed-artifact-row")
                                       "column" (axv:kw "digest"))))
    (unless (media-type-p mt)
      (axv:operational! "Stored artifact media type is malformed"
                        (axv:ax-map-of "reason" (axv:kw "malformed-artifact-row")
                                       "column" (axv:kw "media_type"))))
    (unless (and (integerp sz) (<= 0 sz axv:+int64-max+))
      (axv:operational! "Stored artifact size is malformed"
                        (axv:ax-map-of "reason" (axv:kw "malformed-artifact-row")
                                       "column" (axv:kw "size_bytes"))))
    (unless (and (stringp ret) (member ret +retention-statuses+ :test #'string=))
      (axv:operational! "Stored artifact retention status is malformed"
                        (axv:ax-map-of "reason" (axv:kw "malformed-artifact-row")
                                       "column" (axv:kw "retention"))))
    (unless (and (stringp loc) (axv:non-blank-str-p loc))
      (axv:operational! "Stored artifact location is malformed"
                        (axv:ax-map-of "reason" (axv:kw "malformed-artifact-row")
                                       "column" (axv:kw "location"))))
    (unless (and (integerp rseq) (<= +unrecorded-seq+ rseq axv:+int64-max+))
      (axv:operational! "Stored artifact recorded-seq is malformed"
                        (axv:ax-map-of "reason" (axv:kw "malformed-artifact-row")
                                       "column" (axv:kw "recorded_seq"))))
    (axv:ax-map-of
     "artifact/digest" (axv:make-ax-str dig)
     "artifact/media-type" (axv:make-ax-str mt)
     "artifact/size-bytes" (axv:make-ax-int sz)
     "artifact/retention" (axv:kw ret)
     "artifact/location" (axv:make-ax-str loc)
     "artifact/recorded-seq" (if (= rseq +unrecorded-seq+) axv:+nil+ (axv:make-ax-int rseq)))))

(defun record-artifact! (handle bounds artifact)
  (axv:ensure! (axv:ax-map-p bounds) "Retention bounds must be a map" nil)
  (dolist (bk '("max/artifact-bytes" "max/retained-artifacts"))
    (axv:ensure! (and (axv:ax-map-contains-kw? bounds bk)
                      (axv:non-neg-int-p (axv:ax-map-get-kw bounds bk)))
                 "Retention bound must be a non-negative integer"
                 (axv:ax-map-of "bound" (axv:kw bk))))
  (let ((max-bytes (axv:ax-map-get-kw bounds "max/artifact-bytes"))
        (max-ret (axv:ax-map-get-kw bounds "max/retained-artifacts")))
    (axv:ensure! (axv:ax-map-p artifact) "Expected artifact map" nil)
    (loop for (k . nil) across (axv:ax-map-entries artifact)
          do (unless (and (axv:ax-kw-p k)
                          (member (axv:kw-full-name k)
                                  '("artifact/digest" "artifact/media-type" "artifact/size-bytes"
                                    "artifact/retention" "artifact/location" "artifact/recorded-seq"
                                    "artifact/bytes")
                                  :test #'string=))
               (axv:invalid! "Unknown artifact field" nil)))
    (let* ((dig (axv:ax-map-get-kw artifact "artifact/digest"))
           (has-mt (axv:ax-map-contains-kw? artifact "artifact/media-type"))
           (mt (if has-mt
                   (axv:ax-map-get-kw artifact "artifact/media-type")
                   (axv:make-ax-str +default-media-type+)))
           (sz (axv:ax-map-get-kw artifact "artifact/size-bytes"))
           (has-ret (axv:ax-map-contains-kw? artifact "artifact/retention"))
           (ret-raw (if has-ret
                        (axv:ax-map-get-kw artifact "artifact/retention")
                        (axv:kw "retained")))
           (ret-s (normalize-retention-status ret-raw))
           (loc (axv:ax-map-get-kw artifact "artifact/location"))
           (has-rseq (axv:ax-map-contains-kw? artifact "artifact/recorded-seq"))
           (rseq (if has-rseq
                     (axv:ax-map-get-kw artifact "artifact/recorded-seq")
                     axv:+nil+))
           (raw-bytes (axv:ax-map-get-kw artifact "artifact/bytes")))
      (axv:ensure! (artifact-digest-p dig) "Invalid artifact digest" nil)
      (axv:ensure! (and (axv:ax-str-p mt) (media-type-p (axv:ax-str-val mt))) "Invalid artifact media type" nil)
      (axv:ensure! (axv:non-neg-int-p sz) "Invalid artifact size-bytes" nil)
      (axv:ensure! (not (null ret-s)) "Invalid artifact retention status" nil)
      (axv:ensure! (and (axv:ax-str-p loc) (axv:non-blank-str-p (axv:ax-str-val loc)))
                   "Invalid artifact location" nil)
      (axv:ensure! (or (axv:ax-nil-p rseq) (axv:non-neg-int-p rseq))
                   "Invalid artifact recorded-seq" nil)
      (when (and raw-bytes (not (axv:ax-nil-p raw-bytes)))
        (axv:ensure! (typep raw-bytes '(vector (unsigned-byte 8))) "Expected byte vector" nil)
        (unless (string= (axc:sha256-bytes raw-bytes) (axv:ax-str-val dig))
          (axv:invalid! "Artifact bytes digest mismatch"
                        (axv:ax-map-of "reason" (axv:kw "digest-mismatch")
                                       "digest" dig)))
        (unless (= (length raw-bytes) (axv:ax-int-val sz))
          (axv:invalid! "Artifact bytes size mismatch"
                        (axv:ax-map-of "reason" (axv:kw "size-mismatch")
                                       "size-bytes" sz
                                       "byte-count" (axv:make-ax-int (length raw-bytes))))))
      (when (> (axv:ax-int-val sz) (axv:ax-int-val max-bytes))
        (axv:operational! "Artifact exceeds max byte bound"
                          (axv:ax-map-of "reason" (axv:kw "max-artifact-bytes-exceeded")
                                         "bound" max-bytes
                                         "actual" sz
                                         "digest" dig)))
      (let ((db (store-handle-db handle))
            (dig-s (axv:ax-str-val dig))
            (rseq-n (if (axv:ax-nil-p rseq) +unrecorded-seq+ (axv:ax-int-val rseq))))
        (axsql:with-tx (db)
          (handler-case
              (axsql:db-update db
                               "INSERT INTO artifacts (digest, media_type, size_bytes, retention, location, recorded_seq)
                                VALUES (?, ?, ?, ?, ?, ?);"
                               dig-s (axv:ax-str-val mt) (axv:ax-int-val sz)
                               ret-s (axv:ax-str-val loc) rseq-n)
            (axv:axiom-error (e)
              (let ((det (or (sqlite-detail-str e) "")))
                (if (search "artifacts.digest" det :test #'char-equal)
                    (axv:duplicate! "Duplicate artifact digest"
                                    (axv:ax-map-of "reason" (axv:kw "duplicate-artifact-digest")
                                                   "digest" dig
                                                   "artifact/digest" dig))
                    (error e)))))
          (let ((cnt (col (axsql:db-query-one db "SELECT COUNT(*) AS n FROM artifacts WHERE retention='retained';") "n")))
            (when (> (or cnt 0) (axv:ax-int-val max-ret))
              (axv:operational! "Retained artifact count limit exceeded"
                                (axv:ax-map-of "reason" (axv:kw "max-retained-artifacts-exceeded")
                                               "bound" max-ret
                                               "actual" (axv:make-ax-int (or cnt 0))
                                               "digest" dig))))
          (row->artifact (axsql:db-query-one
                          db "SELECT digest, media_type, size_bytes, retention, location, recorded_seq FROM artifacts WHERE digest=?;"
                          dig-s)))))))

(defun mark-artifact! (handle digest retention)
  (let ((dig-s (if (axv:ax-str-p digest) (axv:ax-str-val digest) digest))
        (ret-s (normalize-retention-status retention)))
    (axv:ensure! (and (stringp dig-s) (axv:digest-str-p dig-s)) "Invalid artifact digest" nil)
    (axv:ensure! (not (null ret-s)) "Invalid retention status" nil)
    (let* ((db (store-handle-db handle))
           (changed (axsql:with-tx (db)
                      (axsql:db-update db "UPDATE artifacts SET retention = ? WHERE digest = ?;" ret-s dig-s))))
      (when (zerop changed)
        (axv:invalid! "Unknown artifact digest"
                      (axv:ax-map-of "reason" (axv:kw "unknown-artifact")
                                     "digest" (axv:make-ax-str dig-s))))
      (row->artifact (axsql:db-query-one
                      db "SELECT digest, media_type, size_bytes, retention, location, recorded_seq FROM artifacts WHERE digest=?;"
                      dig-s)))))

(defun read-artifact (handle digest)
  (let ((dig-s (if (axv:ax-str-p digest) (axv:ax-str-val digest) digest)))
    (axv:ensure! (and (stringp dig-s) (axv:digest-str-p dig-s)) "Invalid artifact digest" nil)
    (let ((row (axsql:db-query-one
                (store-handle-db handle)
                "SELECT digest, media_type, size_bytes, retention, location, recorded_seq FROM artifacts WHERE digest=?;"
                dig-s)))
      (when row (row->artifact row)))))

(defun list-artifacts (handle &optional opts-or-retention)
  (let* ((db (store-handle-db handle))
         (filter-status
           (cond
             ((or (null opts-or-retention) (axv:ax-nil-p opts-or-retention)) nil)
             ((axv:ax-map-p opts-or-retention)
              (when (axv:ax-map-contains-kw? opts-or-retention "retention")
                (let ((rs (normalize-retention-status (axv:ax-map-get-kw opts-or-retention "retention"))))
                  (axv:ensure! rs "Invalid artifact retention filter" nil)
                  rs)))
             (t
              (let ((rs (normalize-retention-status opts-or-retention)))
                (axv:ensure! rs "Invalid artifact retention filter" nil)
                rs)))))
    (axv:seq->ax-vec
     (mapcar #'row->artifact
             (if filter-status
                 (axsql:db-query-all
                  db
                  "SELECT digest, media_type, size_bytes, retention, location, recorded_seq FROM artifacts WHERE retention = ? ORDER BY digest;"
                  filter-status)
                 (axsql:db-query-all
                  db
                  "SELECT digest, media_type, size_bytes, retention, location, recorded_seq FROM artifacts ORDER BY digest;"))))))

;;; ------------------------------------------------------------------
;;; Durable Leases (Schema v5+)

(defun row->lease (row)
  (axv:ax-map-of
   "lease/task-id" (axv:make-ax-str (col row "task_id"))
   "lease/worker-id" (axv:make-ax-str (col row "worker_id"))
   "lease/token" (axv:make-ax-str (col row "token"))
   "lease/expires-at" (axv:make-ax-int (col row "expires_at"))
   "lease/issued-by" (axv:make-ax-str (col row "issued_by"))
   "lease/acquired-seq" (axv:make-ax-int (col row "acquired_seq"))))

(defun read-current-leases-in-tx (db now)
  (let ((rows (axsql:db-query-all
               db "SELECT task_id, worker_id, token, expires_at, issued_by, acquired_seq FROM current_leases;"))
        (pairs nil))
    (dolist (row rows)
      (when (< now (col row "expires_at"))
        (push (cons (axv:make-ax-str (col row "task_id")) (row->lease row)) pairs)))
    (axv:pairs->ax-map pairs)))

(defun current-leases (handle now)
  (let ((db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (read-current-leases-in-tx db now))))

(defun current-lease (handle task-id now)
  (let ((tid (if (axv:ax-str-p task-id) task-id (axv:make-ax-str task-id))))
    (axv:ax-map-get (current-leases handle now) tid)))

(defun lease-envelope-inputs (input event now)
  (let* ((tid (axv:ax-str-val (axv:ax-map-get-kw event "lease/task-id")))
         (kind (axv:ax-kw-name (axv:ax-map-get-kw event "event/kind")))
         (tok (or (let ((t1 (axv:ax-map-get-kw event "lease/token")))
                    (when (axv:ax-str-p t1) (axv:ax-str-val t1)))
                  (let ((t2 (axv:ax-map-get-kw event "lease/presented-token")))
                    (when (axv:ax-str-p t2) (axv:ax-str-val t2)))
                  "none"))
         (prod (or (axv:ax-map-get-kw input "record/producer")
                   (axv:ax-map-get-kw event "lease/issued-by")))
         (obs-t (or (axv:ax-map-get-kw input "record/observed-time") (axv:make-ax-int now)))
         (ing-t (or (axv:ax-map-get-kw input "record/ingested-time") (axv:make-ax-int now)))
         (eid (or (axv:ax-map-get-kw input "record/event-id")
                  (axv:ax-map-get-kw input "event/id")
                  (axv:make-ax-str (format nil "lease-event/~A/~A/~A" tid kind tok))))
         (sid (or (axv:ax-map-get-kw input "record/stream-id")
                  (axv:ax-map-get-kw input "stream/id")
                  (axv:make-ax-str (format nil "task-stream/~A" tid))))
         (dk (or (axv:ax-map-get-kw input "record/dedup-key")
                 (axv:ax-map-get-kw input "dedup/key")
                 (axv:make-ax-str (format nil "lease/~A/~A/~A" kind tid tok)))))
    (axv:ax-map-of
     "event/id" eid
     "stream/id" sid
     "dedup/key" dk
     "producer" prod
     "observed/time" obs-t
     "ingested/time" ing-t
     "lease-event" event)))

(defun acquire-lease! (handle input now)
  (let ((db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (let* ((live (read-current-leases-in-tx db now))
             (tid (axv:ax-map-get-kw input "lease/task-id"))
             (tok (axv:ax-map-get-kw input "lease/token"))
             (existing (when (axv:ax-str-p tid) (axv:ax-map-get live tid))))
        (when (and existing (axv:ax-equal tok (axv:ax-map-get-kw existing "lease/token")))
          (return-from acquire-lease!
            (axv:ax-map-of "lease/ok" axv:+true+
                           "lease/duplicate?" axv:+true+
                           "lease/lease" existing)))
        (let ((res (axexec:acquire-lease live input)))
          (unless (eq (axv:ax-map-get-kw res "lease/ok") axv:+true+)
            (return-from acquire-lease! res))
          (let* ((ev (axv:ax-map-get-kw res "lease/event"))
                 (env-in (lease-envelope-inputs input ev now))
                 (head-env (read-head-in-tx db))
                 (env (axled:record-lease head-env env-in))
                 (tid-s (axv:ax-str-val tid)))
            (axsql:db-update db "DELETE FROM current_leases WHERE task_id = ?;" tid-s)
            (handler-case
                (let* ((stored (append-in-tx! db env))
                       (seq-n (axv:ax-int-val (axv:ax-map-get-kw stored "seq"))))
                  (axsql:db-update db
                                   "INSERT INTO current_leases (task_id, worker_id, token, expires_at, issued_by, acquired_seq)
                                    VALUES (?, ?, ?, ?, ?, ?);"
                                   tid-s
                                   (axv:ax-str-val (axv:ax-map-get-kw ev "lease/worker-id"))
                                   (axv:ax-str-val (axv:ax-map-get-kw ev "lease/token"))
                                   (axv:ax-int-val (axv:ax-map-get-kw ev "lease/expires-at"))
                                   (axv:ax-str-val (axv:ax-map-get-kw ev "lease/issued-by"))
                                   seq-n)
                  (axv:ax-map-of
                   "lease/ok" axv:+true+
                   "lease/duplicate?" axv:+false+
                   "lease/seq" (axv:make-ax-int seq-n)
                   "lease/lease" (row->lease (axsql:db-query-one
                                              db "SELECT task_id, worker_id, token, expires_at, issued_by, acquired_seq
                                                  FROM current_leases WHERE task_id = ?;" tid-s))))
              (axv:axiom-error (e)
                (cond
                  ((eq (axv:axiom-error-kind e) :duplicate)
                   (axv:ax-map-of "lease/ok" axv:+true+
                                  "lease/duplicate?" axv:+true+
                                  "lease/lease" (or (axv:ax-map-get (read-current-leases-in-tx db now) tid)
                                                    axv:+nil+)))
                  ((search "current_leases.task_id" (or (sqlite-detail-str e) "") :test #'char-equal)
                   (axv:ax-map-of "lease/ok" axv:+false+
                                  "lease/reason" (axv:kw "task-already-leased")))
                  (t (error e)))))))))))

(defun renew-lease! (handle input now)
  (let ((db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (let* ((live (read-current-leases-in-tx db now))
             (res (axexec:renew-lease live input)))
        (unless (eq (axv:ax-map-get-kw res "lease/ok") axv:+true+)
          (return-from renew-lease! res))
        (let* ((ev (axv:ax-map-get-kw res "lease/event"))
               (env (axled:record-lease (read-head-in-tx db) (lease-envelope-inputs input ev now)))
               (stored (append-in-tx! db env))
               (tid-s (axv:ax-str-val (axv:ax-map-get-kw ev "lease/task-id"))))
          (axsql:db-update db
                           "UPDATE current_leases SET token = ?, expires_at = ?, issued_by = ? WHERE task_id = ?;"
                           (axv:ax-str-val (axv:ax-map-get-kw ev "lease/token"))
                           (axv:ax-int-val (axv:ax-map-get-kw ev "lease/expires-at"))
                           (axv:ax-str-val (axv:ax-map-get-kw ev "lease/issued-by"))
                           tid-s)
          (axv:ax-map-of
           "lease/ok" axv:+true+
           "lease/seq" (axv:ax-map-get-kw stored "seq")
           "lease/lease" (row->lease (axsql:db-query-one
                                      db "SELECT task_id, worker_id, token, expires_at, issued_by, acquired_seq
                                          FROM current_leases WHERE task_id = ?;" tid-s))))))))

(defun release-lease! (handle input now)
  (let* ((norm-input (if (axv:ax-map-contains-kw? input "lease/issued-by")
                         input
                         (axv:ax-map-assoc-kw input "lease/issued-by"
                                              (or (axv:ax-map-get-kw input "record/producer") axv:+nil+))))
         (db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (let* ((live (read-current-leases-in-tx db now))
             (res (axexec:release-lease live norm-input)))
        (unless (eq (axv:ax-map-get-kw res "lease/ok") axv:+true+)
          (return-from release-lease! res))
        (let* ((ev (axv:ax-map-get-kw res "lease/event"))
               (env (axled:record-lease (read-head-in-tx db) (lease-envelope-inputs norm-input ev now)))
               (stored (append-in-tx! db env)))
          (axsql:db-update db "DELETE FROM current_leases WHERE task_id = ?;"
                           (axv:ax-str-val (axv:ax-map-get-kw ev "lease/task-id")))
          (axv:ax-map-of "lease/ok" axv:+true+ "lease/seq" (axv:ax-map-get-kw stored "seq")))))))

(defun revoke-lease! (handle input now)
  (let ((db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (let* ((live (read-current-leases-in-tx db now))
             (res (axexec:revoke-lease live input)))
        (unless (eq (axv:ax-map-get-kw res "lease/ok") axv:+true+)
          (return-from revoke-lease! res))
        (let* ((ev (axv:ax-map-get-kw res "lease/event"))
               (env (axled:record-lease (read-head-in-tx db) (lease-envelope-inputs input ev now)))
               (stored (append-in-tx! db env)))
          (axsql:db-update db "DELETE FROM current_leases WHERE task_id = ?;"
                           (axv:ax-str-val (axv:ax-map-get-kw ev "lease/task-id")))
          (axv:ax-map-of "lease/ok" axv:+true+ "lease/seq" (axv:ax-map-get-kw stored "seq")))))))

(defun expire-leases! (handle arg2 &optional arg3)
  (multiple-value-bind (input now issued-by)
      (if (axv:ax-map-p arg2)
          (let* ((ib-ax (or (axv:ax-map-get-kw arg2 "lease/issued-by")
                            (axv:ax-map-get-kw arg2 "record/producer")))
                 (ib-s (if (axv:ax-str-p ib-ax) (axv:ax-str-val ib-ax) "axiom-supervisor"))
                 (now-n (if (axv:ax-int-p arg3) (axv:ax-int-val arg3) arg3)))
            (values arg2 now-n ib-s))
          (let ((now-n (if (axv:ax-int-p arg2) (axv:ax-int-val arg2) arg2))
                (ib-s (cond ((stringp arg3) arg3)
                            ((axv:ax-str-p arg3) (axv:ax-str-val arg3))
                            (t "axiom-supervisor"))))
            (values (axv:ax-map-of) now-n ib-s)))
    (let ((db (store-handle-db handle))
          (expired-ids nil))
      (axsql:with-immediate-tx (db)
        (let ((rows (axsql:db-query-all
                     db "SELECT task_id, worker_id, token, expires_at, issued_by, acquired_seq
                         FROM current_leases WHERE expires_at <= ?;" now)))
          (dolist (row rows)
            (let* ((tid-s (col row "task_id"))
                   (ev (axv:ax-map-of
                        "event/kind" (axv:kw "lease/expired")
                        "lease/task-id" (axv:make-ax-str tid-s)
                        "lease/token" (axv:make-ax-str (col row "token"))
                        "lease/issued-by" (axv:make-ax-str issued-by)))
                   (env (axled:record-lease (read-head-in-tx db)
                                            (lease-envelope-inputs input ev now))))
              (axsql:db-update db "DELETE FROM current_leases WHERE task_id = ?;" tid-s)
              (append-in-tx! db env)
              (push (axv:make-ax-str tid-s) expired-ids)))))
      (axv:seq->ax-vec (nreverse expired-ids)))))

(defun rebuild-leases! (handle now)
  (let* ((envs (read-range handle 0 axv:+int64-max+))
         (lease-evs (loop for env in envs
                          for pl = (axv:ax-map-get-kw env "payload")
                          when (axv:kw-is (axv:ax-map-get-kw pl "record/kind") nil "lease")
                            collect (let ((le (axv:ax-map-get-kw pl "lease/event")))
                                      (if (axv:kw-is (axv:ax-map-get-kw le "event/kind") "lease" "acquired")
                                          (axv:ax-map-assoc-kw le "lease/acquired-seq" (axv:ax-map-get-kw env "seq"))
                                          le))))
         (live (axexec:current-leases lease-evs now))
         (db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (axsql:db-update db "DELETE FROM current_leases;")
      (loop for (nil . l) across (axv:ax-map-entries live)
            do (axsql:db-update db
                                "INSERT INTO current_leases (task_id, worker_id, token, expires_at, issued_by, acquired_seq)
                                 VALUES (?, ?, ?, ?, ?, ?);"
                                (axv:ax-str-val (axv:ax-map-get-kw l "lease/task-id"))
                                (axv:ax-str-val (axv:ax-map-get-kw l "lease/worker-id"))
                                (axv:ax-str-val (axv:ax-map-get-kw l "lease/token"))
                                (axv:ax-int-val (axv:ax-map-get-kw l "lease/expires-at"))
                                (axv:ax-str-val (axv:ax-map-get-kw l "lease/issued-by"))
                                (axv:ax-int-val (or (axv:ax-map-get-kw l "lease/acquired-seq")
                                                    (axv:make-ax-int 0))))))
    live))

;;; ------------------------------------------------------------------
;;; Transactional Outbox Persistence

(defun read-outbox-events-in-db (db)
  (let ((rows (axsql:db-query-all db (concatenate 'string +select-events-cols+ " FROM events ORDER BY seq;"))))
    (loop for r in rows
          for env = (row->envelope r)
          for pl = (axv:ax-map-get-kw env "payload")
          when (axv:kw-is (axv:ax-map-get-kw pl "record/kind") nil "outbox")
            collect (axv:ax-map-get-kw pl "outbox/event"))))

(defun read-outbox-state-in-db (db)
  (axexec:outbox-intents (read-outbox-events-in-db db)))

(defun outbox-state (handle)
  (read-outbox-state-in-db (store-handle-db handle)))

(defun outbox-envelope-inputs (input ev key-str kind-name att &optional explicit-tid)
  (let* ((tid (or explicit-tid (axv:ax-str-val (axv:ax-map-get-kw ev "outbox/task-id"))))
         (eid-hash (axc:digest (axv:make-ax-str (format nil "~A/~A/attempt-~D" key-str kind-name att))))
         (dk-hash (axc:digest (axv:make-ax-str key-str)))
         (prod (or (axv:ax-map-get-kw input "record/producer")
                   (axv:ax-map-get-kw ev "outbox/issued-by")))
         (obs-t (or (axv:ax-map-get-kw input "record/observed-time") (axv:make-ax-int 0)))
         (ing-t (or (axv:ax-map-get-kw input "record/ingested-time") (axv:make-ax-int 0)))
         (eid (or (axv:ax-map-get-kw input "record/event-id")
                  (axv:ax-map-get-kw input "event/id")
                  (axv:make-ax-str (format nil "outbox-event/~A" (subseq eid-hash 7)))))
         (sid (or (axv:ax-map-get-kw input "record/stream-id")
                  (axv:ax-map-get-kw input "stream/id")
                  (axv:make-ax-str (format nil "task-stream/~A" tid))))
         (dk (or (axv:ax-map-get-kw input "record/dedup-key")
                 (axv:ax-map-get-kw input "dedup/key")
                 (axv:make-ax-str (format nil "outbox/~A/~A/attempt-~D" (subseq dk-hash 7) kind-name att)))))
    (axv:ax-map-of
     "event/id" eid
     "stream/id" sid
     "dedup/key" dk
     "producer" prod
     "observed/time" obs-t
     "ingested/time" ing-t
     "outbox-event" ev)))

(defun record-intent! (handle input now)
  (let ((db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (let* ((events (read-outbox-events-in-db db))
             (intents (axexec:outbox-intents events))
             (leases (read-current-leases-in-tx db now))
             (res (axexec:record-intent intents leases input)))
        (unless (eq (axv:ax-map-get-kw res "outbox/ok") axv:+true+)
          (return-from record-intent! res))
        (let* ((ev (axv:ax-map-get-kw res "outbox/event"))
               (key-ax (axv:ax-map-get-kw ev "outbox/idempotency-key"))
               (key-s (axv:ax-str-val key-ax))
               (env-in (outbox-envelope-inputs input ev key-s "intent-recorded" 0))
               (env (axled:record-outbox (read-head-in-tx db) env-in))
               (stored (append-in-tx! db env))
               (projected (axv:ax-map-get (axexec:outbox-intents (append events (list ev))) key-ax)))
          (axv:ax-map-of
           "outbox/ok" axv:+true+
           "outbox/idempotency-key" key-ax
           "outbox/intent" (or projected axv:+nil+)
           "outbox/seq" (axv:ax-map-get-kw stored "seq")
           "outbox/event" ev))))))

(defun transition-intent! (handle input now)
  (let ((db (store-handle-db handle)))
    (axsql:with-immediate-tx (db)
      (let* ((events (read-outbox-events-in-db db))
             (intents (axexec:outbox-intents events))
             (leases (read-current-leases-in-tx db now))
             (res (axexec:transition-intent intents leases input)))
        (unless (eq (axv:ax-map-get-kw res "outbox/ok") axv:+true+)
          (return-from transition-intent! res))
        (when (eq (axv:ax-map-get-kw res "outbox/transient") axv:+true+)
          (return-from transition-intent! res))
        (let* ((ev (axv:ax-map-get-kw res "outbox/event"))
               (key-ax (axv:ax-map-get-kw ev "outbox/idempotency-key"))
               (key-s (axv:ax-str-val key-ax))
               (intent (axv:ax-map-get intents key-ax))
               (tid-s (axv:ax-str-val (axv:ax-map-get-kw intent "outbox/task-id")))
               (kname (axv:ax-kw-name (axv:ax-map-get-kw ev "event/kind")))
               (att (axv:ax-int-val (axv:ax-map-get-kw ev "outbox/attempt")))
               (env-in (outbox-envelope-inputs input ev key-s kname att tid-s))
               (env (axled:record-outbox (read-head-in-tx db) env-in))
               (stored (append-in-tx! db env))
               (projected (axv:ax-map-get (axexec:outbox-intents (append events (list ev))) key-ax)))
          (axv:ax-map-of
           "outbox/ok" axv:+true+
           "outbox/idempotency-key" key-ax
           "outbox/intent" (or projected axv:+nil+)
           "outbox/seq" (axv:ax-map-get-kw stored "seq")
           "outbox/event" ev))))))
