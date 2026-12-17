;;;; Spec 0002 Durable Ledger, Hash Chain, Snapshots, Bundles & SQLite Store Tests
;;;; (ported from test/axiom/ledger_test.clj and test/axiom/store_test.clj).

(in-package #:axiom.test)

(defun make-ledger-scen-env (prev eid dk ot it scen)
  (axled:record-scenario
   prev
   (m "event/id" (s eid)
      "stream/id" (s "synthetic-stream")
      "dedup/key" (s dk)
      "producer" (s "synthetic-runner")
      "observed/time" (i ot)
      "ingested/time" (i it)
      "scenario" scen)))

(defun make-ledger-ev-env (prev eid dk ot it cid ev)
  (axled:record-event
   prev
   (m "event/id" (s eid)
      "stream/id" (s "synthetic-stream")
      "dedup/key" (s dk)
      "producer" (s "synthetic-runner")
      "observed/time" (i ot)
      "ingested/time" (i it)
      "candidate/id" (s cid)
      "event" ev)))

(deftest spec0002-pure-chain-verification-and-tamper
  (let* ((scen (make-v1-scenario))
         (ev0 (ax-get-in* scen '("events" 0)))
         (e0 (axv:ax-map-assoc-kw (make-ledger-scen-env nil "ev-s0" "dk-s0" 1000 1001 scen) "seq" (i 0)))
         (cid (axv:ax-str-val (axv:ax-map-get-kw e0 "candidate/id")))
         (ev2 (ax-assoc-in (axv:ax-map-assoc-kw ev0 "id" (s "ev-002")) '("payload" "attempt") (i 2)))
         (e1 (axv:ax-map-assoc-kw (make-ledger-ev-env e0 "ev-s1" "dk-s1" 1010 1011 cid ev2) "seq" (i 1)))
         (chain (list e0 e1)))
    ;; Valid chain
    (let ((vr (axled:verify-chain chain)))
      (assert-ax-equal axv:+true+ (axv:ax-map-get-kw vr "chain/valid?"))
      (assert-ax-equal (i 2) (axv:ax-map-get-kw vr "event/count")))
    ;; Empty chain valid
    (assert-ax-equal axv:+true+ (axv:ax-map-get-kw (axled:verify-chain nil) "chain/valid?"))
    ;; Non-empty genesis prev/hash fails
    (let ((bad0 (axv:ax-map-assoc-kw e0 "prev/hash" (s (digest-repeat #\1)))))
      (assert-axiom-error (:operational) (axled:verify-chain (list bad0 e1))))
    ;; Broken link at seq 1 fails
    (let ((bad1 (axv:ax-map-assoc-kw e1 "prev/hash" (s (digest-repeat #\2)))))
      (assert-axiom-error (:operational) (axled:verify-chain (list e0 bad1))))
    ;; Seq gap fails
    (let ((gap1 (axv:ax-map-assoc-kw e1 "seq" (i 2))))
      (assert-axiom-error (:operational) (axled:verify-chain (list e0 gap1))))
    ;; Payload digest tamper fails
    (let ((tamp (axv:ax-map-assoc-kw e1 "payload/digest" (s (digest-repeat #\3)))))
      (assert-axiom-error (:operational) (axled:verify-chain (list e0 tamp))))))

(deftest spec0002-snapshots-out-of-order-times-and-bundles
  (let* ((scen (make-v1-scenario))
         (ev0 (ax-get-in* scen '("events" 0)))
         (e0 (axv:ax-map-assoc-kw (make-ledger-scen-env nil "l-0" "dk-0" 1000 2000 scen) "seq" (i 0)))
         (cid (axv:ax-str-val (axv:ax-map-get-kw e0 "candidate/id")))
         ;; Out-of-order observed/time (900 < 1000) still replays cleanly in seq order
         (ev2 (ax-assoc-in (axv:ax-map-assoc-kw ev0 "id" (s "ev-002")) '("payload" "attempt") (i 2)))
         (e1 (axv:ax-map-assoc-kw (make-ledger-ev-env e0 "l-1" "dk-1" 900 2001 cid ev2) "seq" (i 1)))
         (ev3 (ax-assoc-in (axv:ax-map-assoc-kw ev0 "id" (s "ev-003")) '("payload" "attempt") (i 3)))
         (e2 (axv:ax-map-assoc-kw (make-ledger-ev-env e1 "l-2" "dk-2" 1050 2002 cid ev3) "seq" (i 2)))
         (full-world (axled:ledger-world (list e0 e1 e2)))
         (snap1 (axled:build-snapshot (list e0 e1)))
         (restored (axled:restore-world snap1 (list e2))))
    ;; Snapshot + tail matches full replay exactly
    (assert-ax-equal full-world restored)
    ;; Tampered snapshot world digest rejected
    (assert-axiom-error (:operational)
      (axled:verify-snapshot! (axv:ax-map-assoc-kw snap1 "world/digest" (s (digest-repeat #\9)))
                              (list e0 e1)))
    ;; Tampered snapshot head hash rejected
    (assert-axiom-error (:operational)
      (axled:verify-snapshot! (axv:ax-map-assoc-kw snap1 "head/hash" (s (digest-repeat #\8)))
                              (list e0 e1)))
    ;; Export & read bundle round-trip
    (let* ((bundle (axled:export-bundle-data
                    (m "envelopes" (v e0 e1 e2)
                       "snapshot" snap1
                       "engine" (m "name" (s "axiom") "version" (s "0.2")))))
           (roundtrip (axled:read-bundle-data bundle)))
      (assert-ax-equal (axv:ax-map-get-kw bundle "bundle/digest")
                       (axv:ax-map-get-kw roundtrip "bundle/digest"))
      ;; Tampered bundle rejected
      (assert-axiom-error (:operational)
        (axled:read-bundle-data (axv:ax-map-assoc-kw bundle "bundle/digest" (s (digest-repeat #\f)))))
      (assert-axiom-error (:operational)
        (axled:read-bundle-data (axv:ax-map-assoc-kw bundle "bundle/version" (i 99)))))))

(deftest spec0002-sqlite-open-migrate-and-schema-guards
  (with-temp-dir (td "axiom-s2-open-")
    ;; Non-existent with :create nil -> :invalid
    (let ((missing (concatenate 'string td "/nope.sqlite")))
      (assert-axiom-error (:invalid) (axstore:open! missing :create nil)))
    ;; Empty file with :create nil -> :invalid
    (let ((empty (concatenate 'string td "/empty.sqlite")))
      (axfs:write-file-octets empty (make-array 0 :element-type '(unsigned-byte 8)))
      (assert-axiom-error (:invalid) (axstore:open! empty :create nil)))
    ;; Create at v1 without auto-migrate, append event, then migrate v1 -> v5 preserving event
    (let* ((p (concatenate 'string td "/mig.sqlite"))
           (h1 (axstore:open! p :create t :migrate nil)))
      (unwind-protect
           (progn
             (assert-ax-equal (i 1) (axv:ax-map-get-kw (axstore:ledger-identity h1) "schema/version"))
             (let* ((e0 (make-ledger-scen-env nil "mig-0" "dk-mig-0" 100 101 (make-v1-scenario)))
                    (s0 (axstore:append! h1 e0)))
               (assert-ax-equal (i 0) (axv:ax-map-get-kw s0 "seq")))
             (axstore:migrate! h1)
             (let ((ident (axstore:ledger-identity h1)))
               (assert-ax-equal (i 5) (axv:ax-map-get-kw ident "schema/version"))
               (assert-ax-equal (i 1) (axv:ax-map-get-kw ident "event/count"))
               (assert-true (axv:digest-str-p (axv:ax-str-val (axv:ax-map-get-kw ident "head/hash"))))))
        (axstore:close! h1)))
    ;; Future schema version -> :operational
    (let* ((fp (concatenate 'string td "/future.sqlite"))
           (db (axsql:db-open fp :create t)))
      (axsql:db-exec db "CREATE TABLE schema_version (version INTEGER NOT NULL);")
      (axsql:db-exec db "INSERT INTO schema_version (version) VALUES (99);")
      (axsql:db-close db)
      (assert-axiom-error (:operational) (axstore:open! fp :create nil)))
    ;; Missing schema_version table -> :operational
    (let* ((np (concatenate 'string td "/noschema.sqlite"))
           (db (axsql:db-open np :create t)))
      (axsql:db-exec db "CREATE TABLE unrelated (x INTEGER);")
      (axsql:db-close db)
      (assert-axiom-error (:operational :reason "missing-schema-version")
        (axstore:open! np :create nil)))))

(deftest spec0002-sqlite-append-dedup-stale-range-and-tamper
  (with-temp-store (h)
    (let* ((scen (make-v1-scenario))
           (ev0 (ax-get-in* scen '("events" 0)))
           (e0 (make-ledger-scen-env nil "id-0" "dk-0" 100 101 scen))
           (s0 (axstore:append! h e0))
           (cid (axv:ax-str-val (axv:ax-map-get-kw s0 "candidate/id"))))
      (assert-ax-equal (i 0) (axv:ax-map-get-kw s0 "seq"))
      ;; Stale prev/hash rejected as :invalid
      (assert-axiom-error (:invalid)
        (axstore:append! h (make-ledger-ev-env nil "id-stale" "dk-stale" 102 103 cid ev0)))
      ;; Duplicate event/id rejected as :duplicate
      (assert-axiom-error (:duplicate :reason "duplicate-event-id")
        (axstore:append! h (make-ledger-ev-env s0 "id-0" "dk-unique" 102 103 cid ev0)))
      ;; Duplicate dedup/key rejected as :duplicate
      (assert-axiom-error (:duplicate :reason "duplicate-dedup-key")
        (axstore:append! h (make-ledger-ev-env s0 "id-unique" "dk-0" 102 103 cid ev0)))
      ;; Invalid read-range bounds rejected as :invalid
      (assert-axiom-error (:invalid) (axstore:read-range h -1 0))
      (assert-axiom-error (:invalid) (axstore:read-range h 5 2))
      ;; Valid range and snapshot
      (assert-equal 1 (length (axstore:read-range h 0 10)))
      (let ((snap (axstore:take-snapshot! h)))
        (assert-ax-equal (i 0) (axv:ax-map-get-kw snap "snapshot/seq"))
        (assert-ax-equal snap (axstore:latest-snapshot h)))
      ;; Direct SQLite tamper of payload detected on read as :operational
      (let ((db (axstore::store-handle-db h)))
        (axsql:db-update db "UPDATE events SET payload = ? WHERE seq = 0;" "{:tampered true}")
        (assert-axiom-error (:operational) (axstore:read-range h 0 0))
        ;; Direct SQLite tamper of snapshot detected on read as :operational
        (axsql:db-update db "UPDATE snapshots SET world = ? WHERE seq = 0;" "not valid edn [[[")
        (assert-axiom-error (:operational) (axstore:latest-snapshot h))))))

(deftest spec0002-lcg-generated-store-replay-equivalence
  (with-temp-store (h)
    (let* ((scen (make-v1-scenario))
           (ev0 (ax-get-in* scen '("events" 0)))
           (s0 (axstore:append! h (make-ledger-scen-env nil "gen-0" "gdk-0" 1000 1000 scen)))
           (cid (axv:ax-str-val (axv:ax-map-get-kw s0 "candidate/id")))
           (head s0)
           (seed 1234567))
      (dotimes (n 12)
        (setf seed (mod (+ (* 1103515245 seed) 12345) (ash 1 31)))
        (let* ((att (+ n 2))
               (res-kw (if (zerop (mod seed 3)) (k "fail") (k "pass")))
               (ev (ax-assoc-in (ax-assoc-in (axv:ax-map-assoc-kw ev0 "id" (s (format nil "gen-ev-~D" att)))
                                             '("payload" "attempt") (i att))
                                '("payload" "result") res-kw))
               (env (make-ledger-ev-env head
                                        (format nil "gen-~D" (1+ n))
                                        (format nil "gdk-~D" (1+ n))
                                        (+ 1000 (* n 5))
                                        (+ 2000 n)
                                        cid ev)))
          (setf head (axstore:append! h env))
          (when (= n 5) (axstore:take-snapshot! h))))
      (let* ((all-envs (axstore:read-range h 0 100))
             (snap (axstore:latest-snapshot h))
             (snap-seq (axv:ax-int-val (axv:ax-map-get-kw snap "snapshot/seq")))
             (tail (subseq all-envs (1+ snap-seq)))
             (full-w (axled:ledger-world all-envs))
             (snap-w (axled:restore-world snap tail)))
        (assert-equal 13 (length all-envs))
        (assert-ax-equal full-w snap-w)
        (assert-ax-equal axv:+true+ (axv:ax-map-get-kw (axled:verify-chain all-envs) "chain/valid?"))))))
