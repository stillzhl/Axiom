;;;; Package definitions for Axiom Common Lisp core and explicit adapters.
;;;; Core packages (axiom.value .. axiom.execute) use only :cl and have zero
;;;; file/process/network/DB side effects. All I/O lives in axiom.adapters.*
;;;; and orchestration layers (axiom.supervisor, axiom.cli).

(defpackage #:axiom.value
  (:nicknames #:axv)
  (:use #:cl)
  (:export
   #:+nil+ #:+true+ #:+false+
   #:+max-bytes+ #:+max-depth+ #:+max-nodes+
   #:+int64-min+ #:+int64-max+
   #:axiom-error #:axiom-error-kind #:axiom-error-message #:axiom-error-details
   #:signal-axiom-error #:invalid! #:operational! #:duplicate! #:retry-exhausted! #:incomplete-obs!
   #:ensure! #:shape!
   #:ax-nil #:ax-nil-p
   #:ax-bool #:ax-bool-p #:ax-bool-val #:ax-bool-of
   #:ax-int #:ax-int-p #:ax-int-val #:make-ax-int
   #:ax-str #:ax-str-p #:ax-str-val #:make-ax-str
   #:ax-kw #:ax-kw-p #:ax-kw-ns #:ax-kw-name #:kw #:make-kw #:kw-full-name #:kw-is #:ax-kw-val
   #:ax-sym #:ax-sym-p #:ax-sym-ns #:ax-sym-name #:sym #:make-sym #:sym-full-name
   #:ax-vec #:ax-vec-p #:ax-vec-items #:ax-vec-of #:seq->ax-vec #:ax-vec-conj
   #:ax-list #:ax-list-p #:ax-list-items #:ax-list-of #:seq->ax-list
   #:ax-set #:ax-set-p #:ax-set-items #:ax-set-of #:seq->ax-set #:ax-set-contains? #:ax-set-conj #:ax-set-subset-p #:ax-set-diff
   #:ax-map #:ax-map-p #:ax-map-entries #:ax-map-of #:pairs->ax-map
   #:ax-coll-p #:ax-count #:ax-empty-p
   #:ax-map-get #:ax-map-get-kw #:ax-map-get-str #:ax-get-in
   #:ax-map-contains? #:ax-map-contains-kw? #:ax-map-assoc #:ax-map-assoc-kw #:ax-map-dissoc #:ax-map-dissoc-kw
   #:ax-map-merge #:ax-map-select-keys #:ax-map-keys #:ax-map-vals
   #:ax-equal #:ax-hash #:ax-truthy-p
   #:valid-text! #:valid-text-p #:check-strict-data!
   #:defschema #:*schema-catalog*
   #:non-blank-str-p #:str-blank-p #:id-str-p #:id-val-p #:id-set-p
   #:digest-str-p #:sha40-str-p #:sha-str-p #:non-neg-int-p #:pos-int-p #:int64-p
   #:path-p #:prefix-p #:file-mode-p #:repo-slug-p
   #:str-starts-with-p #:str-ends-with-p #:str-trim #:str-split #:str-join #:str-lower
   #:parse-strict-int64 #:hex-digit-value))

(defpackage #:axiom.canonical
  (:nicknames #:axc)
  (:use #:cl)
  (:export
   #:utf8-encode #:sha256-octets #:sha256-bytes
   #:utf16< #:escape-clj-str #:encode-v1 #:canonical-str #:digest #:candidate-id
   #:edn-str #:json-str #:json-parse))

(defpackage #:axiom.reader
  (:nicknames #:axr)
  (:use #:cl)
  (:export
   #:decode-strict-utf8! #:read-strict-data #:read-strict-data-bytes
   #:read-axl-module #:read-axl-form #:read-unsafe-edn-bytes))

(defpackage #:axiom.kernel-v1
  (:nicknames #:axk1)
  (:use #:cl)
  (:export
   #:+engine-version+ #:+report-limitations+
   #:validate-contract! #:validate-scenario!
   #:replay-world #:evaluate-obligation #:evaluate-all
   #:evaluate #:status-report #:next-report #:explain-decision))

(defpackage #:axiom.axl
  (:nicknames #:axl)
  (:use #:cl)
  (:export
   #:*embedded-prelude-axl*
   #:+max-steps+ #:*max-step-budget* #:+max-macro-depth+ #:+max-call-depth+ #:+max-eval-depth+
   #:special-forms-catalog #:builtins-catalog #:dsl-macros-catalog
   #:eval-module-to-data #:expand-module #:eval-goal-form))

(defpackage #:axiom.logic
  (:nicknames #:axlog)
  (:use #:cl)
  (:export
   #:k3-and #:k3-or #:k3-not #:k3-min #:k3-rank
   #:logic-var-p #:unify #:apply-subst #:ground-p
   #:validate-stratified! #:solve-rules #:evaluate-goal #:evaluate-invariant #:query-goal))

(defpackage #:axiom.relation
  (:nicknames #:axrel)
  (:use #:cl)
  (:export
   #:+max-cases+
   #:compile-model #:check-relation #:check))

(defpackage #:axiom.smt
  (:nicknames #:axsmt)
  (:use #:cl)
  (:export
   #:+max-ast-nodes+ #:+max-bigint-digits+ #:+max-pow2-exp+
   #:+max-script-bytes+ #:+max-bitvec-width+
   #:validate-declaration! #:validate-suite!
   #:emit-script #:emit-followup-script #:compile-declaration-queries
   #:declaration-digest #:suite-digest
   #:parse-solver-status #:parse-model #:parse-reason-unknown
   #:classify-query-outcome #:aggregate-verdicts #:evaluate-suite
   #:verify-proof-evidence))

(defpackage #:axiom.architecture
  (:nicknames #:axarch)
  (:use #:cl)
  (:export
   #:+max-components+ #:+max-arch-label-length+ #:+max-arch-text-length+
   #:+max-code-path-length+ #:+max-component-obligations+
   #:+max-component-dependencies+
   #:architecture-shape! #:arch-system-shape! #:arch-container-shape!
   #:arch-component-shape! #:arch-dep-shape! #:arch-code-shape!
   #:arch-index-p #:arch-index-by-id #:arch-index-by-name
   #:arch-index-owner-by-input #:arch-index-components-by-ob
   #:arch-index-components #:arch-index-component-ids #:arch-index-target-model
   #:arch-owner-id-for-input #:arch-component-exists-p
   #:validate-architecture! #:project-failure-review))

(defpackage #:axiom.faults
  (:nicknames #:axfault)
  (:use #:cl)
  (:export
   #:+max-fault-scenarios+ #:+max-fault-steps-per-scenario+ #:+max-fault-campaign-steps+
   #:+fault-kinds+ #:+fault-modes+
   #:fault-campaign-shape! #:fault-scenario-shape!
   #:validate-fault-campaign! #:check-fault-injection))

(defpackage #:axiom.harness
  (:nicknames #:axh)
  (:use #:cl)
  (:export
   #:+schema-version-2+
   #:obligation-kinds-catalog #:truth-values-catalog #:scaffold-templates-catalog
   #:is-v2-harness-p #:canonical-contract-basis #:bind-auto-digests #:validate-harness!
   #:validate-blob-bindings! #:resolve-blob-bindings!
   #:evaluate-harness #:status-harness #:next-harness #:explain-harness
   #:query-harness #:lower-harness-to-v1 #:scaffold-template #:lang-spec-value
   #:project-agent-gate))

(defpackage #:axiom.review
  (:nicknames #:axreview)
  (:use #:cl)
  (:export
   #:harness-markdown #:proof-markdown #:diagnostic-markdown
   #:review-markdown #:visual-review-html #:diagnostic-html))

(defpackage #:axiom.dsl
  (:nicknames #:axdsl)
  (:use #:cl)
  (:export
   #:*inputs* #:*blobs-supplied-p*
   #:+ax-nil+ #:+ax-true+ #:+ax-false+
   #:->ax #:bool #:kw #:sym #:vec #:lst #:set-of #:dict
   #:blob-get #:blob-text #:validate-blob-inputs #:json-parse #:dsl-error
   #:ax-get #:ax-keys #:ax-vals #:ax-contains? #:ax-items #:ax-count
   #:ax-truthy? #:ax-str #:ax-string-val #:ax-int-val
   #:ax-vec? #:ax-map? #:ax-set? #:ax-str? #:ax-int? #:ax-nil? #:ax-equal?
   #:ax-assoc #:ax-dissoc #:ax-merge #:ax-into #:ax-concat
   #:defspec #:deftask #:defobligation #:defgate #:defharness
   #:deffault-matrix #:lower-v1-scenario
   #:defrelation #:defproof #:defproof-law #:defwitness #:defmutant #:defformal-suite
   #:defrule #:definvariant
   #:responds #:rejects #:performs #:on-state #:must-run #:must-not-run
   #:defsystem #:defcompleteness #:defsystem-invariant
   #:rejections-preserve-state #:rejections-have-no-effects #:defexclusion
   #:c4-dep #:defcomponent #:defarchitecture #:deffault-scenario #:deffault-campaign
   #:system-gate #:bound-system-gate #:history-gate #:refinement-gate
   #:fault-injection-gate #:visual-fault-gate
   #:emit-edn #:emit-json #:contract-digest #:inspect-markdown))

(defpackage #:axiom.dsl.user
  (:use #:cl #:axiom.dsl))

(defpackage #:axiom.ingest
  (:nicknames #:axing)
  (:use #:cl)
  (:export
   #:+max-ingest-bytes+ #:+max-ingest-facts+ #:+local-trust+
   #:ingest-junit-xml #:ingest-go-test-json #:ingest-jsonl-facts
   #:validate-ingested-event!))

(defpackage #:axiom.git
  (:nicknames #:axgit)
  (:use #:cl)
  (:export
   #:+observation-schema-version+ #:+observation-kind+ #:+producer-id+ #:+local-trust+
   #:path-escapes-root-p #:classify-symlink-target #:path-kind-from-mode #:change-kind-from-status
   #:validate-observation! #:build-observation))

(defpackage #:axiom.runner
  (:nicknames #:axrun)
  (:use #:cl)
  (:export
   #:+registry-schema-version+ #:+run-record-schema-version+ #:+run-kind+
   #:+producer-id+ #:+local-trust+ #:+max-timeout-seconds+ #:+max-output-cap-bytes+
   #:+isolation-limitations+
   #:validate-registry! #:validate-run-request! #:validate-run-record! #:build-run-record))

(defpackage #:axiom.github
  (:nicknames #:axgh)
  (:use #:cl)
  (:export
   #:+observation-schema-version+ #:+observation-kind+ #:+producer-id+
   #:+anonymous-trust+ #:+authenticated-trust+ #:+trust-marks+
   #:+check-schema-version+ #:+check-kind+
   #:github-login-p #:github-repo-p
   #:conclusion-from-provider #:change-kind-from-provider-status
   #:pr-state-from-provider #:merge-state-from-provider #:review-state-from-provider
   #:validate-observation! #:build-observation #:job-outcome #:check-pr #:stale-p #:report-status))

(defpackage #:axiom.policy
  (:nicknames #:axpol)
  (:use #:cl)
  (:export
   #:+approval-event-kind+ #:+revocation-event-kind+
   #:content-digest #:structural-reject #:policy-approve-event
   #:approval-for #:revoked-p #:approval-chain #:resolve-policy))

(defpackage #:axiom.capability
  (:nicknames #:axcap)
  (:use #:cl)
  (:export
   #:+r8-answers+
   #:compute-capability #:enforcing-p #:advisory-p #:advisory-report
   #:protection-observation #:merge-group-candidate #:admin-bypass-event))

(defpackage #:axiom.gate
  (:nicknames #:axgate)
  (:use #:cl)
  (:export
   #:policy-path-touched-p #:match-check-run #:check-run-current-p
   #:forged-remote-ci-claim-p #:issuable-remote-ci-p #:evaluate-gate
   #:evaluate #:decision-for-unresolved #:report-bypassed))

(defpackage #:axiom.ledger
  (:nicknames #:axled)
  (:use #:cl)
  (:export
   #:+envelope-schema-version+ #:+reducer-version+ #:+bundle-version+
   #:+supported-schema-version+ #:+report-limitations+
   #:+capability-set+ #:+task-classes+ #:+governance-event-kinds+
   #:+task-event-kinds+ #:+lease-event-kinds+ #:+outbox-event-kinds+ #:+patch-event-kinds+
   #:valid-agent-argv-p #:valid-capability-grant-p
   #:validate-envelope! #:stored-envelope! #:chain-digest
   #:record-scenario #:record-event #:record-observation #:record-evidence
   #:record-ingested-event
   #:record-gate-decision #:record-governance #:record-task #:record-lease
   #:record-outbox #:record-patch
   #:extract-events #:ledger-world #:verify-chain #:build-snapshot
   #:verify-snapshot! #:restore-world #:replay-report
   #:export-bundle-data #:read-bundle-data))

(defpackage #:axiom.execute
  (:nicknames #:axexec)
  (:use #:cl)
  (:export
   #:+capability-set+ #:+task-classes+ #:+kernel-namespaces+ #:+kernel-paths+
   #:kernel-path-p #:directive-match-p #:prompt-escape-p #:check-capability
   #:evaluate-proposal #:transition-task #:project-context
   #:current-leases #:acquire-lease #:renew-lease #:release-lease #:revoke-lease #:check-fencing-token
   #:outbox-idempotency-key #:outbox-intents #:record-intent #:transition-intent #:reconcile-outbox
   #:patch-digest #:admit-patch #:verify-patch #:check-budgets))

(defpackage #:axiom.adapters.fs
  (:nicknames #:axfs)
  (:use #:cl)
  (:export
   #:lstat-info #:lstat-kind #:readlink-raw
   #:file-exists-nofollow-p #:regular-file-p #:directory-p #:symlink-p #:file-size
   #:read-file-octets #:write-file-octets #:write-file-utf8
   #:list-files-recursive #:copy-tree-preserving-attrs #:delete-tree-no-follow
   #:create-temp-dir #:create-temp-file-path))

(defpackage #:axiom.adapters.proc
  (:nicknames #:axproc)
  (:use #:cl)
  (:export
   #:now-epoch-ms #:monotonic-ms #:current-env-alist
   #:start-bounded-program #:cancel-bounded-program #:wait-bounded-program
   #:run-bounded-program #:run-outcome #:run-exit #:run-stdout #:run-stderr #:run-bound-exceeded))

(defpackage #:axiom.adapters.sqlite
  (:nicknames #:axsql)
  (:use #:cl)
  (:export
   #:ensure-sqlite!
   #:db-open #:db-close #:db-busy-timeout #:db-exec
   #:db-query-all #:db-query-one #:db-update
   #:with-tx #:with-immediate-tx))

(defpackage #:axiom.adapters.store
  (:nicknames #:axstore)
  (:use #:cl)
  (:export
   #:+supported-schema-version+ #:+default-media-type+
   #:media-type-p
   #:open! #:close! #:migrate! #:append! #:read-range #:head #:ledger-identity
   #:store-snapshot! #:latest-snapshot #:take-snapshot!
   #:record-artifact! #:mark-artifact! #:read-artifact #:list-artifacts
   #:current-leases #:current-lease #:acquire-lease! #:renew-lease!
   #:release-lease! #:revoke-lease! #:expire-leases! #:rebuild-leases!
   #:outbox-state #:record-intent! #:transition-intent!))

(defpackage #:axiom.adapters.git
  (:nicknames #:axadgit)
  (:use #:cl)
  (:export
   #:current-commit-sha #:observe!))

(defpackage #:axiom.adapters.runner
  (:nicknames #:axadrun)
  (:use #:cl)
  (:export
   #:*embedded-run-registry-edn*
   #:load-registry! #:start! #:cancel! #:run!))

(defpackage #:axiom.adapters.github
  (:nicknames #:axadgh)
  (:use #:cl)
  (:export
   #:+default-config+ #:fixture-fetch #:new-etag-cache #:observe!))

(defpackage #:axiom.adapters.checks
  (:nicknames #:axadchk)
  (:use #:cl)
  (:export
   #:constructable-p #:construct! #:external-id-for #:publish! #:fake-checks-api
   #:fake-checks-runs #:fake-checks-attempts #:fake-checks-api-ops
   #:checks-adapter-p #:checks-adapter-evaluator-id #:checks-adapter-owner #:checks-adapter-repo))

(defpackage #:axiom.adapters.pr
  (:nicknames #:axadpr)
  (:use #:cl)
  (:export
   #:create-pr #:publication-authorized-p))

(defpackage #:axiom.adapters.worktree
  (:nicknames #:axadwt)
  (:use #:cl)
  (:export
   #:worktree-id #:create-worktree #:resolve-path #:destroy-worktree #:diff-worktree))

(defpackage #:axiom.adapters.agent
  (:nicknames #:axag)
  (:use #:cl)
  (:export
   #:credential-env-name-p #:scrub-env #:make-agent #:start-agent #:run-agent))

(defpackage #:axiom.adapters.z3
  (:nicknames #:axadz3)
  (:use #:cl)
  (:export
   #:resolve-z3-binary #:probe-z3-version #:require-z3-version!
   #:make-z3-solve-fn #:run-smt-script))

(defpackage #:axiom.supervisor
  (:nicknames #:axsup)
  (:use #:cl)
  (:export
   #:run-task))

(defpackage #:axiom.cli
  (:nicknames #:axcli)
  (:use #:cl)
  (:export
   #:*gate-fixture-fn* #:*gate-ledger-env*
   #:run-args #:toplevel))
