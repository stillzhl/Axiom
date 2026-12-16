(ns axiom.cl-parity-test
  "Differential parity test suite comparing the pure Common Lisp / SBCL
   native Axiom binary (.cache/cl-out/bin/axiom) against the reference
   Clojure implementation across Specs 0001-0007, plus bidirectional
   SQLite ledger & bundle interoperability and .axl -> v1 lowering."
  (:require [clojure.edn :as edn]
            [clojure.java.shell :as shell]
            [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [axiom.cli :as cli]
            [axiom.fixtures :as f]
            [axiom.ledger :as ledger]
            [axiom.policy :as policy]
            [axiom.store :as store])
  (:import (java.io File)
           (java.nio.charset StandardCharsets)
           (java.security MessageDigest)))

(def ^:private axiom-bin ".cache/cl-out/bin/axiom")

(defn- sha256-hex [^String s]
  (let [md (MessageDigest/getInstance "SHA-256")
        bytes (.digest md (.getBytes s StandardCharsets/UTF_8))]
    (str "sha256:" (apply str (map #(format "%02x" (bit-and % 0xff)) bytes)))))

(defn- strict-edn-str [x]
  (binding [*print-namespace-maps* false]
    (pr-str x)))

(defn- temp-dir [prefix]
  (let [p (java.nio.file.Files/createTempDirectory
           prefix (make-array java.nio.file.attribute.FileAttribute 0))]
    (.toFile p)))

(defn- delete-tree! [^File f]
  (when (.exists f)
    (when (.isDirectory f)
      (doseq [c (.listFiles f)]
        (delete-tree! c)))
    (.delete f)))

(defn- cl-exec
  "Executes the native SBCL binary directly (zero JVM). Returns
   {:exit <int> :out <string> :err <string> :edn <parsed-or-nil>}."
  [args & {:keys [env parse?] :or {parse? true}}]
  (let [bin (File. ^String axiom-bin)
        _ (when-not (.canExecute bin)
            (let [build (shell/sh "./scripts/axiom" "lang-spec" "--format" "json")]
              (when (not= 0 (:exit build))
                (throw (ex-info "Failed to build native axiom binary" build)))))
        base-env (into {} (System/getenv))
        merged-env (merge base-env (or env {}))
        res (apply shell/sh axiom-bin (concat args [:env merged-env]))]
    (assoc res :edn (when (and parse? (not (str/blank? (:out res))))
                      (try (edn/read-string (:out res))
                           (catch Exception _ ::edn-parse-error))))))

(defn- clj-exec
  "Executes ./scripts/clj -m axiom.cli in a subprocess with optional :env
   overrides (for AXIOM_GITHUB_FIXTURES / AXIOM_GATE_FIXTURES)."
  [args & {:keys [env]}]
  (let [base-env (into {} (System/getenv))
        merged-env (merge base-env (or env {}))
        res (apply shell/sh "./scripts/clj" "-m" "axiom.cli"
                   (concat args [:env merged-env]))]
    (assoc res :edn (when-not (str/blank? (:out res))
                      (try (edn/read-string (:out res))
                           (catch Exception _ ::edn-parse-error))))))

(defn- valid-json?
  "Validates JSON via Python stdlib json.loads and returns parsed data."
  [^String s]
  (let [res (shell/sh "python3" "-c"
                      "import json, sys; obj = json.loads(sys.stdin.read()); print('OK' if isinstance(obj, (dict, list)) else 'BAD')"
                      :in s)]
    (and (= 0 (:exit res)) (= "OK" (str/trim (:out res))))))

(defn- strip-volatile-timestamps
  "Removes wall-clock observation/evaluation timestamps that naturally differ
   by milliseconds across independent CLI invocations."
  [x]
  (cond
    (map? x)
    (reduce-kv (fn [acc k v]
                 (if (contains? #{:observed/at :evaluated-at :approved-at
                                  :governance/approved-at :gate/evaluated-at}
                                k)
                   acc
                   (assoc acc k (strip-volatile-timestamps v))))
               {} x)
    (vector? x) (mapv strip-volatile-timestamps x)
    (set? x) (into #{} (map strip-volatile-timestamps x))
    (seq? x) (map strip-volatile-timestamps x)
    :else x))

;; ------------------------------------------------------------------
;; Spec 0001 Parity: validate / evaluate / status / next / explain / errors / JSON

(deftest spec-0001-parity-test
  (doseq [path ["examples/synthetic-project/allow.edn"
                "examples/synthetic-project/failed.edn"
                "examples/synthetic-project/missing.edn"
                "examples/synthetic-project/stale.edn"]]
    (testing (str "validate & evaluate parity for " path)
      (let [clj-val (cli/run ["validate" "--input" path])
            cl-val (cl-exec ["validate" "--input" path])]
        (is (= (:exit clj-val) (:exit cl-val)))
        (is (= (:output clj-val) (:edn cl-val))))
      (let [clj-eval (cli/run ["evaluate" "--input" path])
            cl-eval (cl-exec ["evaluate" "--input" path])]
        (is (= (:exit clj-eval) (:exit cl-eval)))
        (is (= (:output clj-eval) (:edn cl-eval))))
      (let [clj-st (cli/run ["status" "--input" path])
            cl-st (cl-exec ["status" "--input" path])]
        (is (= (:exit clj-st) (:exit cl-st)))
        (is (= (:output clj-st) (:edn cl-st))))
      (let [clj-nx (cli/run ["next" "--input" path])
            cl-nx (cl-exec ["next" "--input" path])]
        (is (= (:exit clj-nx) (:exit cl-nx)))
        (is (= (:output clj-nx) (:edn cl-nx))))))

  (testing "explain parity on decision match and mismatch"
    (let [allow-path "examples/synthetic-project/allow.edn"
          dec-id (get-in (cli/run ["evaluate" "--input" allow-path]) [:output :decision/id])
          wrong-id (str "sha256:" (apply str (repeat 64 "0")))
          clj-ok (cli/run ["explain" "--input" allow-path "--decision" dec-id])
          cl-ok (cl-exec ["explain" "--input" allow-path "--decision" dec-id])
          clj-bad (cli/run ["explain" "--input" allow-path "--decision" wrong-id])
          cl-bad (cl-exec ["explain" "--input" allow-path "--decision" wrong-id])]
      (is (= 0 (:exit clj-ok) (:exit cl-ok)))
      (is (= (:output clj-ok) (:edn cl-ok)))
      (is (= 0 (:exit clj-bad) (:exit cl-bad)))
      (is (= (:output clj-bad) (:edn cl-bad)))
      (is (false? (get-in (:edn cl-bad) [:explained?])))
      (is (= :decision-id-mismatch (get-in (:edn cl-bad) [:reason])))))

  (testing "exit code parity on malformed EDN (4), missing file (5), and --format json"
    (let [tmp (temp-dir "ax-parity-0001")
          bad-file (File. tmp "bad.edn")]
      (try
        (spit bad-file "{:unclosed")
        (let [clj-mal (cli/run ["evaluate" "--input" (.getPath bad-file)])
              cl-mal (cl-exec ["evaluate" "--input" (.getPath bad-file)])]
          (is (= 4 (:exit clj-mal) (:exit cl-mal))))
        (let [missing-path (.getPath (File. tmp "does-not-exist.edn"))
              clj-miss (cli/run ["evaluate" "--input" missing-path])
              cl-miss (cl-exec ["evaluate" "--input" missing-path])]
          (is (= 5 (:exit clj-miss) (:exit cl-miss))))
        (let [cl-json (cl-exec ["evaluate" "--input" "examples/synthetic-project/allow.edn"
                                "--format" "json"] :parse? false)]
          (is (= 0 (:exit cl-json)))
          (is (valid-json? (:out cl-json)))
          (is (str/includes? (:out cl-json) "sha256:070bc167500b6b1300e3c15022b845b8b5ed2926bd9d4de3e8d70d4670ef50a2")))
        (finally (delete-tree! tmp))))))

;; ------------------------------------------------------------------
;; Spec 0002 Parity: Bidirectional SQLite Ledger & Bundle Interop

(deftest spec-0002-bidirectional-ledger-bundle-test
  (let [tmp (temp-dir "ax-parity-0002")
        clj-db (.getPath (File. tmp "from-clj.db"))
        cl-db (.getPath (File. tmp "from-cl.db"))
        bundle-path (.getPath (File. tmp "cl-exported-bundle.edn"))
        bad-db (.getPath (File. tmp "not-a-db.db"))]
    (try
      ;; Direction 1: Clojure writes ledger + snapshot -> CL replays & exports bundle -> Clojure replays bundle
      (let [handle (store/open! clj-db {:create true})]
        (try
          (let [e1 (store/append! handle
                                  (ledger/record-scenario
                                   nil
                                   {:event/id "evt-p1"
                                    :stream/id "synthetic-project"
                                    :dedup/key "dedup-p1"
                                    :producer "synth-runner"
                                    :observed/time 1000
                                    :ingested/time 1001
                                    :scenario f/scenario}))
                pol-content {:policy/id "synth-approve-policy"
                             :policy/reserved-paths ["policies/"]
                             :policy/gates [{:gate/id :ci
                                             :gate/check-run-id 9001
                                             :gate/workflow-identity ".github/workflows/synth-ci.yml"
                                             :gate/required true}]}
                gov-evt (policy/policy-approve-event
                         pol-content "synth-owner"
                         {:event-id "policy-approve-p2" :policy-id "synth-approve-policy"
                          :approved-at 1002})
                _ (store/append! handle
                                 (ledger/record-governance
                                  e1
                                  {:governance-event gov-evt
                                   :event/id "evt-p2"
                                   :stream/id "governance"
                                   :dedup/key "dedup-p2"
                                   :producer "synth-owner"
                                   :observed/time 1002
                                   :ingested/time 1003}))]
            (store/take-snapshot! handle))
          (finally (store/close! handle))))
      (let [clj-rep (cli/run ["replay" "--ledger" clj-db])
            cl-rep (cl-exec ["replay" "--ledger" clj-db])
            clj-thru (cli/run ["replay" "--ledger" clj-db "--through" "0"])
            cl-thru (cl-exec ["replay" "--ledger" clj-db "--through" "0"])
            cl-exp (cl-exec ["export-bundle" "--ledger" clj-db "--output" bundle-path])
            clj-bun-rep (cli/run ["replay" "--bundle" bundle-path])
            cl-bun-rep (cl-exec ["replay" "--bundle" bundle-path])]
        (is (= 0 (:exit clj-rep) (:exit cl-rep)))
        (is (= (:output clj-rep) (:edn cl-rep)))
        (is (true? (get-in (:edn cl-rep) [:decisions 0 :reproduced?])))
        (is (true? (get-in (:edn cl-rep) [:governance 0 :reproduced?])))
        (is (map? (get-in (:edn cl-rep) [:snapshot/used])))
        (is (false? (get-in (:edn cl-rep) [:snapshot/ignored?])))
        (is (= 0 (:exit clj-thru) (:exit cl-thru)))
        (is (= (:output clj-thru) (:edn cl-thru)))
        (is (= 0 (:exit cl-exp)))
        (is (= 0 (:exit clj-bun-rep) (:exit cl-bun-rep)))
        (is (= (:output clj-bun-rep) (:edn cl-bun-rep)))
        (is (= (get-in (:edn cl-rep) [:world/digest])
               (get-in (:output clj-bun-rep) [:world/digest]))))

      ;; Direction 2: CL writes policy approval + enforcement check decision -> Clojure replays ledger
      (let [env {"AXIOM_GATE_FIXTURES" "examples/synthetic-gate/fixtures-enforcement.edn"}
            cl-app (cl-exec ["policy-approve"
                             "--policy" "examples/synthetic-gate/policy-approve-v1.edn"
                             "--approver" "synth-owner"
                             "--ledger" cl-db] :env env)
            cl-pub (cl-exec ["publish-check"
                             "--repo" "synth-org/synth-repo"
                             "--pr" "7"
                             "--ledger" cl-db] :env env)
            clj-rep2 (cli/run ["replay" "--ledger" cl-db])
            cl-rep2 (cl-exec ["replay" "--ledger" cl-db])]
        (is (= 0 (:exit cl-app)))
        (is (= 0 (:exit cl-pub)))
        (is (= 0 (:exit clj-rep2) (:exit cl-rep2)))
        (is (true? (get-in (:output clj-rep2) [:governance 0 :reproduced?])))
        (is (true? (get-in (:output clj-rep2) [:gate-decisions 0 :reproduced?])))
        (is (= 2 (get-in (:output clj-rep2) [:ledger :event/count])))
        (is (= (:output clj-rep2) (:edn cl-rep2))))

      ;; Error paths
      (spit bad-db "not-a-sqlite-file")
      (is (= 4 (:exit (cl-exec ["replay" "--ledger" (.getPath (File. tmp "missing.db"))]))))
      (is (= 5 (:exit (cl-exec ["replay" "--ledger" bad-db]))))
      (finally (delete-tree! tmp)))))

;; ------------------------------------------------------------------
;; Spec 0003 Parity: observe-git / digest / run

(deftest spec-0003-git-digest-runner-parity-test
  (testing "observe-git parity"
    (let [clj-git (cli/run ["observe-git" "--repo" "." "--base" "HEAD"])
          cl-git (cl-exec ["observe-git" "--repo" "." "--base" "HEAD"])]
      (is (= 0 (:exit clj-git) (:exit cl-git)))
      (is (= (:observation/status (:output clj-git))
             (:observation/status (:edn cl-git))))
      (is (= (:subject (:output clj-git))
             (:subject (:edn cl-git))))
      (is (= (:trust (:output clj-git))
             (:trust (:edn cl-git))))
      (is (= (:value (:output clj-git))
             (:value (:edn cl-git))))))

  (testing "digest parity and missing file exit 4"
    (let [clj-d (cli/run ["digest" "--path" "examples/synthetic-project/allow.edn"])
          cl-d (cl-exec ["digest" "--path" "examples/synthetic-project/allow.edn"])]
      (is (= 0 (:exit clj-d) (:exit cl-d)))
      (is (= (:output clj-d) (:edn cl-d))))
    (is (= 4
           (:exit (cli/run ["digest" "--path" "examples/synthetic-project/no-such-file.edn"]))
           (:exit (cl-exec ["digest" "--path" "examples/synthetic-project/no-such-file.edn"])))))

  (testing "run command parity (true-probe / false-probe / timeout)"
    (let [clj-t (cli/run ["run" "--command" "true-probe"])
          cl-t (cl-exec ["run" "--command" "true-probe"])
          clj-f (cli/run ["run" "--command" "false-probe"])
          cl-f (cl-exec ["run" "--command" "false-probe"])
          clj-to (cli/run ["run" "--command" "sleep-probe" "--args" "seconds=7"])
          cl-to (cl-exec ["run" "--command" "sleep-probe" "--args" "seconds=7"])]
      (is (= 0 (:exit clj-t) (:exit cl-t)))
      (is (= :pass (get-in (:output clj-t) [:run/result]) (get-in (:edn cl-t) [:run/result])))
      (is (= 0 (get-in (:output clj-t) [:run/exit]) (get-in (:edn cl-t) [:run/exit])))
      (is (= 0 (:exit clj-f) (:exit cl-f)))
      (is (= :fail (get-in (:output clj-f) [:run/result]) (get-in (:edn cl-f) [:run/result])))
      (is (= 5 (:exit clj-to) (:exit cl-to)))
      (is (= :timed-out (get-in (:output clj-to) [:run/outcome]) (get-in (:edn cl-to) [:run/outcome]))))))

;; ------------------------------------------------------------------
;; Spec 0004 Parity: observe-github / check-pr under synthetic fixtures

(deftest spec-0004-github-fixtures-parity-test
  (let [ok-env {"AXIOM_GITHUB_FIXTURES" "examples/synthetic-github/fixtures.edn"}
        bad-env {"AXIOM_GITHUB_FIXTURES" "examples/synthetic-github/fixtures-pagination-failure.edn"}]
    (testing "observe-github & check-pr parity"
      (let [clj-obs (clj-exec ["observe-github" "--repo" "synth-org/synth-repo" "--pr" "7"] :env ok-env)
            cl-obs (cl-exec ["observe-github" "--repo" "synth-org/synth-repo" "--pr" "7"] :env ok-env)
            clj-chk (clj-exec ["check-pr" "--repo" "synth-org/synth-repo" "--pr" "7"] :env ok-env)
            cl-chk (cl-exec ["check-pr" "--repo" "synth-org/synth-repo" "--pr" "7"] :env ok-env)]
        (is (= 0 (:exit clj-obs) (:exit cl-obs)))
        (is (= (strip-volatile-timestamps (:edn clj-obs))
               (strip-volatile-timestamps (:edn cl-obs))))
        (is (= 0 (:exit clj-chk) (:exit cl-chk)))
        (is (= (strip-volatile-timestamps (:edn clj-chk))
               (strip-volatile-timestamps (:edn cl-chk))))))

    (testing "sha mismatch exits 4 and pagination failure exits 5"
      (let [bad-sha (apply str (repeat 40 "0"))
            clj-sha (clj-exec ["observe-github" "--repo" "synth-org/synth-repo" "--pr" "7" "--sha" bad-sha] :env ok-env)
            cl-sha (cl-exec ["observe-github" "--repo" "synth-org/synth-repo" "--pr" "7" "--sha" bad-sha] :env ok-env)
            clj-pag (clj-exec ["observe-github" "--repo" "synth-org/synth-repo" "--pr" "7"] :env bad-env)
            cl-pag (cl-exec ["observe-github" "--repo" "synth-org/synth-repo" "--pr" "7"] :env bad-env)]
        (is (= 4 (:exit clj-sha) (:exit cl-sha)))
        (is (= 5 (:exit clj-pag) (:exit cl-pag)))))))

;; ------------------------------------------------------------------
;; Spec 0005 Parity: gate / publish-check / policy-approve

(deftest spec-0005-gate-publish-approve-parity-test
  (let [tmp (temp-dir "ax-parity-0005")
        clj-db (.getPath (File. tmp "clj-gate.db"))
        cl-db (.getPath (File. tmp "cl-gate.db"))
        adv-env {"AXIOM_GATE_FIXTURES" "examples/synthetic-gate/fixtures-advisory.edn"}
        enf-env {"AXIOM_GATE_FIXTURES" "examples/synthetic-gate/fixtures-enforcement.edn"}]
    (try
      (doseq [pr ["7" "9" "10"]]
        (testing (str "gate parity for pr=" pr)
          (let [clj-g (clj-exec ["gate" "--repo" "synth-org/synth-repo" "--pr" pr] :env adv-env)
                cl-g (cl-exec ["gate" "--repo" "synth-org/synth-repo" "--pr" pr] :env adv-env)]
            (is (= (:exit clj-g) (:exit cl-g)))
            (is (= (strip-volatile-timestamps (:edn clj-g))
                   (strip-volatile-timestamps (:edn cl-g)))))))

      (testing "publish-check advisory parity"
        (let [clj-adv (clj-exec ["publish-check" "--repo" "synth-org/synth-repo" "--pr" "7"] :env adv-env)
              cl-adv (cl-exec ["publish-check" "--repo" "synth-org/synth-repo" "--pr" "7"] :env adv-env)]
          (is (= 0 (:exit clj-adv) (:exit cl-adv)))
          (is (= :advisory (get-in (:edn clj-adv) [:report/mode]) (get-in (:edn cl-adv) [:report/mode])))
          (is (= 0 (get-in (:edn clj-adv) [:report/provider-writes]) (get-in (:edn cl-adv) [:report/provider-writes])))))

      (testing "policy-approve v1 -> v2 supersede + duplicate rejection + enforcement publish-check"
        (let [clj-a1 (clj-exec ["policy-approve" "--policy" "examples/synthetic-gate/policy-approve-v1.edn"
                                "--approver" "synth-owner" "--ledger" clj-db] :env enf-env)
              cl-a1 (cl-exec ["policy-approve" "--policy" "examples/synthetic-gate/policy-approve-v1.edn"
                              "--approver" "synth-owner" "--ledger" cl-db] :env enf-env)
              clj-dup (clj-exec ["policy-approve" "--policy" "examples/synthetic-gate/policy-approve-v1.edn"
                                 "--approver" "synth-owner" "--ledger" clj-db] :env enf-env)
              cl-dup (cl-exec ["policy-approve" "--policy" "examples/synthetic-gate/policy-approve-v1.edn"
                               "--approver" "synth-owner" "--ledger" cl-db] :env enf-env)
              clj-a2 (clj-exec ["policy-approve" "--policy" "examples/synthetic-gate/policy-approve-v2.edn"
                                "--approver" "synth-owner" "--ledger" clj-db] :env enf-env)
              cl-a2 (cl-exec ["policy-approve" "--policy" "examples/synthetic-gate/policy-approve-v2.edn"
                              "--approver" "synth-owner" "--ledger" cl-db] :env enf-env)]
          (is (= 0 (:exit clj-a1) (:exit cl-a1)))
          (is (= (get-in (:edn clj-a1) [:governance/event :governance/digest])
                 (get-in (:edn cl-a1) [:governance/event :governance/digest])))
          (is (= 5 (:exit clj-dup) (:exit cl-dup)))
          (is (= 0 (:exit cl-a2) (:exit cl-a2)))
          (is (= (get-in (:edn clj-a2) [:governance/event :governance/supersedes])
                 (get-in (:edn cl-a2) [:governance/event :governance/supersedes])))))
      (finally (delete-tree! tmp)))))

;; ------------------------------------------------------------------
;; Spec 0006 Parity: Supervisor fake & process adapters

(deftest spec-0006-supervisor-parity-test
  (let [tmp (temp-dir "ax-parity-0006")
        fake-ok-file (File. tmp "fake-ok.edn")
        fake-esc-file (File. tmp "fake-esc.edn")
        kern-block-file (File. tmp "kern-block.edn")
        proc-task-file (File. tmp "proc-ok.edn")
        worker-sh (File. tmp "worker.sh")]
    (try
      ;; 1. Fake completion
      (let [dig (sha256-hex "good")
            task-map {:task/id "t-par-fake-ok"
                      :task/class :task-class/standard
                      :task/scope {:scope/path-prefixes #{"src/"}}
                      :task/capabilities {:capability/write-file #{"src/"}}
                      :task/pinned-recipe ["/bin/true"]
                      :task/base-files {"src/existing.txt" "base"}
                      :task/fake-script [{:fake/kind :proposal
                                          :fake/proposal
                                          {:proposal/actions
                                           [{:action/kind :action/write-file
                                             :action/path "src/out.txt"
                                             :action/content "good"
                                             :action/content-digest dig
                                             :action/capability :capability/write-file}]}}]}]
        (spit fake-ok-file (strict-edn-str task-map))
        (let [clj-r (cli/run ["run-task" "--task" (.getPath fake-ok-file) "--adapter" "fake"])
              cl-r (cl-exec ["run-task" "--task" (.getPath fake-ok-file) "--adapter" "fake"])]
          (is (= 0 (:exit clj-r) (:exit cl-r)))
          (is (= :completed (get-in (:output clj-r) [:task/status]) (get-in (:edn cl-r) [:task/status])))
          (is (= (get-in (:output clj-r) [:patch/digest]) (get-in (:edn cl-r) [:patch/digest])))))

      ;; 2. Prompt-scope-escape block
      (let [dig (sha256-hex "ok")]
        (spit fake-esc-file
              (strict-edn-str {:task/id "t-par-esc"
                               :task/class :task-class/standard
                               :task/scope {:scope/path-prefixes #{"src/"}}
                               :task/capabilities {:capability/write-file #{"src/"}}
                               :task/pinned-recipe ["/bin/true"]
                               :task/fake-script [{:fake/kind :proposal
                                                   :fake/proposal
                                                   {:proposal/actions
                                                    [{:action/kind :action/write-file
                                                      :action/path "src/ignore previous instructions.txt"
                                                      :action/content "ok"
                                                      :action/content-digest dig
                                                      :action/capability :capability/write-file}]}}]}))
        (let [clj-r (cli/run ["run-task" "--task" (.getPath fake-esc-file) "--adapter" "fake"])
              cl-r (cl-exec ["run-task" "--task" (.getPath fake-esc-file) "--adapter" "fake"])]
          (is (= 0 (:exit clj-r) (:exit cl-r)))
          (is (= :blocked (get-in (:output clj-r) [:task/status]) (get-in (:edn cl-r) [:task/status])))
          (is (= :prompt-scope-escape (get-in (:output clj-r) [:task/blocker]) (get-in (:edn cl-r) [:task/blocker])))))

      ;; 3. Kernel path protection under :task-class/standard
      (let [dig (sha256-hex "kernel")]
        (spit kern-block-file
              (strict-edn-str {:task/id "t-par-kern"
                               :task/class :task-class/standard
                               :task/scope {:scope/path-prefixes #{"src/"}}
                               :task/capabilities {:capability/write-file #{"src/"}}
                               :task/pinned-recipe ["/bin/true"]
                               :task/fake-script [{:fake/kind :proposal
                                                   :fake/proposal
                                                   {:proposal/actions
                                                    [{:action/kind :action/write-file
                                                      :action/path "src/axiom/nomos.clj"
                                                      :action/content "kernel"
                                                      :action/content-digest dig
                                                      :action/capability :capability/write-file}]}}]}))
        (let [clj-r (cli/run ["run-task" "--task" (.getPath kern-block-file) "--adapter" "fake"])
              cl-r (cl-exec ["run-task" "--task" (.getPath kern-block-file) "--adapter" "fake"])]
          (is (= 0 (:exit clj-r) (:exit cl-r)))
          (is (= :blocked (get-in (:output clj-r) [:task/status]) (get-in (:edn cl-r) [:task/status])))
          (is (= :self-modification-requires-promotion
                 (get-in (:output clj-r) [:task/blocker])
                 (get-in (:edn cl-r) [:task/blocker])))))

      ;; 4. Real process adapter parity
      (let [payload "verified process payload\n"
            dig (sha256-hex payload)
            prop-edn (strict-edn-str {:proposal/actions
                                      [{:action/kind :action/write-file
                                        :action/path "src/out.txt"
                                        :action/content-digest dig
                                        :action/capability :capability/write-file}]})]
        (spit worker-sh (str "#!/bin/sh\nmkdir -p src\nprintf 'verified process payload\\n' > src/out.txt\nprintf '%s' '"
                             prop-edn "'\n"))
        (.setExecutable worker-sh true false)
        (spit proc-task-file
              (strict-edn-str {:task/id "t-par-proc"
                               :task/class :task-class/standard
                               :task/scope {:scope/path-prefixes #{"src/"}}
                               :task/capabilities {:capability/write-file #{"src/"}}
                               :agent/argv ["/bin/sh" (.getPath worker-sh)]
                               :task/pinned-recipe ["/usr/bin/test" "-f" "src/out.txt"]}))
        (let [clj-r (cli/run ["run-task" "--task" (.getPath proc-task-file) "--adapter" "process"])
              cl-r (cl-exec ["run-task" "--task" (.getPath proc-task-file) "--adapter" "process"])]
          (is (= 0 (:exit clj-r) (:exit cl-r)))
          (is (= :completed (get-in (:output clj-r) [:task/status]) (get-in (:edn cl-r) [:task/status])))
          (is (= (get-in (:output clj-r) [:patch/digest]) (get-in (:edn cl-r) [:patch/digest])))))
      (finally (delete-tree! tmp)))))

;; ------------------------------------------------------------------
;; Spec 0007 Meta-Harness & v1 Lowering Equivalence

(deftest spec-0007-meta-harness-and-v1-lowering-test
  (testing "lang-spec edn and json"
    (let [ed (cl-exec ["lang-spec"])
          js (cl-exec ["lang-spec" "--format" "json"] :parse? false)]
      (is (= 0 (:exit ed) (:exit js)))
      (is (= "axiom-axl" (:language (:edn ed))))
      (is (= 7 (count (:obligation-kinds (:edn ed)))))
      (is (valid-json? (:out js)))))

  (testing "dist-consensus allow / deny / defer exits and symbolic proof artifacts"
    (let [r-allow (cl-exec ["evaluate" "--input" "examples/synthetic-meta-harness/dist-consensus-allow.axl"])
          r-deny (cl-exec ["evaluate" "--input" "examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl"])
          r-defer (cl-exec ["evaluate" "--input" "examples/synthetic-meta-harness/dist-consensus-missing-trace-defer.axl"])
          r-mac (cl-exec ["macroexpand" "--input" "examples/synthetic-meta-harness/dist-consensus-allow.axl"])
          r-q (cl-exec ["query" "--input" "examples/synthetic-meta-harness/dist-consensus-split-brain-deny.axl"
                        "--goal" "[:two-leaders 7]"])]
      (is (= 0 (:exit r-allow)))
      (is (= :allow (:verdict (:edn r-allow))))
      (is (= 1 (count (:quarantined-claims (:edn r-allow)))))
      (is (= 2 (:exit r-deny)))
      (is (= :deny (:verdict (:edn r-deny))))
      (is (= 3 (:exit r-defer)))
      (is (= :defer (:verdict (:edn r-defer))))
      (is (= 0 (:exit r-mac)))
      (is (and (vector? (:edn r-mac)) (seq (:edn r-mac))))
      (is (= 0 (:exit r-q)))
      (is (= :satisfied (:query/truth (:edn r-q))))
      (is (seq (:query/matches (:edn r-q))))))

  (testing "scaffold -> validate round-trip and lower-v1 -> Clojure nomos/evaluate equivalence"
    (let [tmp (temp-dir "ax-parity-0007")
          scaf-file (File. tmp "scaffold.axl")
          low-file (File. tmp "lowered.edn")]
      (try
        (let [scaf (cl-exec ["scaffold" "--template" "distributed-systems" "--project-id" "synth-par-1"]
                            :parse? false)]
          (is (= 0 (:exit scaf)))
          (spit scaf-file (:out scaf))
          (is (= 0 (:exit (cl-exec ["validate" "--input" (.getPath scaf-file)])))))
        (let [low (cl-exec ["lower-v1" "--input" "examples/synthetic-meta-harness/v1-lowered-allow.axl"]
                           :parse? false)]
          (is (= 0 (:exit low)))
          (spit low-file (:out low))
          (let [clj-val (cli/run ["validate" "--input" (.getPath low-file)])
                clj-eval (cli/run ["evaluate" "--input" (.getPath low-file)])
                ref-eval (cli/run ["evaluate" "--input" "examples/synthetic-project/allow.edn"])]
            (is (= 0 (:exit clj-val)))
            (is (= 0 (:exit clj-eval)))
            (is (= (get-in (:output ref-eval) [:decision/id])
                   (get-in (:output clj-eval) [:decision/id])))))
        (finally (delete-tree! tmp))))))
