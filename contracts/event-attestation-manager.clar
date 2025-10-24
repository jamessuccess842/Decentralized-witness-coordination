;; Event Attestation Manager Contract
;; Records witness attestations, manages evidence chain of custody, enables legal authority verification,
;; and prevents tampering through blockchain immutability

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-data (err u102))
(define-constant err-not-found (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-event-closed (err u105))
(define-constant err-not-witness (err u106))
(define-constant err-attestation-locked (err u107))

;; Event status
(define-constant STATUS-OPEN u1)
(define-constant STATUS-CLOSED u2)
(define-constant STATUS-VERIFIED u3)

;; Evidence custody status
(define-constant CUSTODY-COLLECTED u1)
(define-constant CUSTODY-TRANSFERRED u2)
(define-constant CUSTODY-VERIFIED u3)

;; Data Variables
(define-data-var next-witness-id uint u0)
(define-data-var next-event-id uint u0)
(define-data-var next-attestation-id uint u0)
(define-data-var next-authority-id uint u0)
(define-data-var next-evidence-id uint u0)
(define-data-var total-events uint u0)
(define-data-var total-attestations uint u0)

;; Maps
(define-map witnesses
  uint
  {
    address: principal,
    name: (string-ascii 100),
    verification-hash: (buff 32),
    registered-at: uint,
    attestation-count: uint,
    reputation-score: uint,
    is-verified: bool
  }
)

(define-map witness-addresses
  principal
  uint ;; witness-id
)

(define-map events
  uint
  {
    event-type: (string-ascii 50),
    location: (string-ascii 200),
    timestamp: uint,
    description: (string-ascii 500),
    created-by: principal,
    status: uint,
    witness-count: uint,
    attestation-count: uint,
    is-sealed: bool
  }
)

(define-map attestations
  uint
  {
    event-id: uint,
    witness-id: uint,
    statement: (string-ascii 1000),
    statement-hash: (buff 32),
    submitted-at: uint,
    last-modified: uint,
    is-locked: bool,
    modification-count: uint,
    confidence-level: uint ;; 1-10 scale
  }
)

(define-map event-witnesses
  { event-id: uint, witness-id: uint }
  bool
)

(define-map legal-authorities
  uint
  {
    address: principal,
    organization: (string-ascii 100),
    authority-type: (string-ascii 50), ;; "court", "law-firm", "insurance"
    jurisdiction: (string-ascii 100),
    registered-at: uint,
    is-active: bool
  }
)

(define-map authority-addresses
  principal
  uint ;; authority-id
)

(define-map evidence-chain
  uint
  {
    attestation-id: uint,
    evidence-type: (string-ascii 50),
    evidence-hash: (buff 32),
    custody-status: uint,
    collected-by: principal,
    collected-at: uint,
    transferred-to: (optional principal),
    transferred-at: (optional uint),
    verification-notes: (string-ascii 200)
  }
)

(define-map inconsistency-flags
  { event-id: uint, flagged-by: principal }
  {
    reason: (string-ascii 300),
    flagged-at: uint,
    resolved: bool
  }
)

;; Public Functions

;; Register as witness
(define-public (register-witness (name (string-ascii 100)) (verification-hash (buff 32)))
  (let
    (
      (witness-id (var-get next-witness-id))
      (existing (map-get? witness-addresses tx-sender))
    )
    (asserts! (is-none existing) err-already-exists)
    
    (map-set witnesses witness-id
      {
        address: tx-sender,
        name: name,
        verification-hash: verification-hash,
        registered-at: burn-block-height,
        attestation-count: u0,
        reputation-score: u50,
        is-verified: false
      }
    )
    
    (map-set witness-addresses tx-sender witness-id)
    (var-set next-witness-id (+ witness-id u1))
    (ok witness-id)
  )
)

;; Verify witness (owner only)
(define-public (verify-witness (witness-id uint))
  (let
    (
      (witness (unwrap! (map-get? witnesses witness-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (ok (map-set witnesses witness-id
      (merge witness { is-verified: true })
    ))
  )
)

;; Create event
(define-public (create-event
  (event-type (string-ascii 50))
  (location (string-ascii 200))
  (timestamp uint)
  (description (string-ascii 500)))
  (let
    (
      (event-id (var-get next-event-id))
    )
    (map-set events event-id
      {
        event-type: event-type,
        location: location,
        timestamp: timestamp,
        description: description,
        created-by: tx-sender,
        status: STATUS-OPEN,
        witness-count: u0,
        attestation-count: u0,
        is-sealed: false
      }
    )
    
    (var-set next-event-id (+ event-id u1))
    (var-set total-events (+ (var-get total-events) u1))
    (ok event-id)
  )
)

;; Add witness to event
(define-public (add-witness-to-event (event-id uint) (witness-id uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
      (witness (unwrap! (map-get? witnesses witness-id) err-not-found))
    )
    (asserts! (is-eq (get status event) STATUS-OPEN) err-event-closed)
    (asserts! (not (get is-sealed event)) err-event-closed)
    
    (map-set event-witnesses { event-id: event-id, witness-id: witness-id } true)
    
    (ok (map-set events event-id
      (merge event {
        witness-count: (+ (get witness-count event) u1)
      })
    ))
  )
)

;; Submit attestation
(define-public (submit-attestation
  (event-id uint)
  (statement (string-ascii 1000))
  (confidence-level uint))
  (let
    (
      (witness-id (unwrap! (map-get? witness-addresses tx-sender) err-not-witness))
      (event (unwrap! (map-get? events event-id) err-not-found))
      (witness (unwrap! (map-get? witnesses witness-id) err-not-found))
      (attestation-id (var-get next-attestation-id))
      (statement-hash (sha256 (unwrap-panic (to-consensus-buff? statement))))
      (is-linked (default-to false (map-get? event-witnesses { event-id: event-id, witness-id: witness-id })))
    )
    (asserts! is-linked err-not-authorized)
    (asserts! (is-eq (get status event) STATUS-OPEN) err-event-closed)
    (asserts! (and (>= confidence-level u1) (<= confidence-level u10)) err-invalid-data)
    
    (map-set attestations attestation-id
      {
        event-id: event-id,
        witness-id: witness-id,
        statement: statement,
        statement-hash: statement-hash,
        submitted-at: burn-block-height,
        last-modified: burn-block-height,
        is-locked: false,
        modification-count: u0,
        confidence-level: confidence-level
      }
    )
    
    ;; Update event
    (map-set events event-id
      (merge event {
        attestation-count: (+ (get attestation-count event) u1)
      })
    )
    
    ;; Update witness
    (map-set witnesses witness-id
      (merge witness {
        attestation-count: (+ (get attestation-count witness) u1)
      })
    )
    
    (var-set next-attestation-id (+ attestation-id u1))
    (var-set total-attestations (+ (var-get total-attestations) u1))
    (ok attestation-id)
  )
)

;; Update attestation
(define-public (update-attestation
  (attestation-id uint)
  (new-statement (string-ascii 1000)))
  (let
    (
      (attestation (unwrap! (map-get? attestations attestation-id) err-not-found))
      (witness-id (unwrap! (map-get? witness-addresses tx-sender) err-not-witness))
      (new-hash (sha256 (unwrap-panic (to-consensus-buff? new-statement))))
    )
    (asserts! (is-eq (get witness-id attestation) witness-id) err-not-authorized)
    (asserts! (not (get is-locked attestation)) err-attestation-locked)
    
    (ok (map-set attestations attestation-id
      (merge attestation {
        statement: new-statement,
        statement-hash: new-hash,
        last-modified: burn-block-height,
        modification-count: (+ (get modification-count attestation) u1)
      })
    ))
  )
)

;; Lock attestation
(define-public (lock-attestation (attestation-id uint))
  (let
    (
      (attestation (unwrap! (map-get? attestations attestation-id) err-not-found))
      (witness-id (unwrap! (map-get? witness-addresses tx-sender) err-not-witness))
    )
    (asserts! (is-eq (get witness-id attestation) witness-id) err-not-authorized)
    
    (ok (map-set attestations attestation-id
      (merge attestation { is-locked: true })
    ))
  )
)

;; Link evidence to attestation
(define-public (link-evidence
  (attestation-id uint)
  (evidence-type (string-ascii 50))
  (evidence-hash (buff 32))
  (notes (string-ascii 200)))
  (let
    (
      (attestation (unwrap! (map-get? attestations attestation-id) err-not-found))
      (witness-id (unwrap! (map-get? witness-addresses tx-sender) err-not-witness))
      (evidence-id (var-get next-evidence-id))
    )
    (asserts! (is-eq (get witness-id attestation) witness-id) err-not-authorized)
    
    (map-set evidence-chain evidence-id
      {
        attestation-id: attestation-id,
        evidence-type: evidence-type,
        evidence-hash: evidence-hash,
        custody-status: CUSTODY-COLLECTED,
        collected-by: tx-sender,
        collected-at: burn-block-height,
        transferred-to: none,
        transferred-at: none,
        verification-notes: notes
      }
    )
    
    (var-set next-evidence-id (+ evidence-id u1))
    (ok evidence-id)
  )
)

;; Close event
(define-public (close-event (event-id uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get created-by event))
                  (is-eq tx-sender contract-owner)) err-not-authorized)
    
    (ok (map-set events event-id
      (merge event {
        status: STATUS-CLOSED,
        is-sealed: true
      })
    ))
  )
)

;; Register legal authority
(define-public (register-authority
  (organization (string-ascii 100))
  (authority-type (string-ascii 50))
  (jurisdiction (string-ascii 100)))
  (let
    (
      (authority-id (var-get next-authority-id))
      (existing (map-get? authority-addresses tx-sender))
    )
    (asserts! (is-none existing) err-already-exists)
    
    (map-set legal-authorities authority-id
      {
        address: tx-sender,
        organization: organization,
        authority-type: authority-type,
        jurisdiction: jurisdiction,
        registered-at: burn-block-height,
        is-active: true
      }
    )
    
    (map-set authority-addresses tx-sender authority-id)
    (var-set next-authority-id (+ authority-id u1))
    (ok authority-id)
  )
)

;; Flag inconsistency
(define-public (flag-inconsistency
  (event-id uint)
  (reason (string-ascii 300)))
  (let
    (
      (authority-id (unwrap! (map-get? authority-addresses tx-sender) err-not-authorized))
      (event (unwrap! (map-get? events event-id) err-not-found))
    )
    (map-set inconsistency-flags { event-id: event-id, flagged-by: tx-sender }
      {
        reason: reason,
        flagged-at: burn-block-height,
        resolved: false
      }
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-witness (witness-id uint))
  (map-get? witnesses witness-id)
)

(define-read-only (get-witness-by-address (address principal))
  (match (map-get? witness-addresses address)
    w-id (map-get? witnesses w-id)
    none
  )
)

(define-read-only (get-event (event-id uint))
  (map-get? events event-id)
)

(define-read-only (get-attestation (attestation-id uint))
  (map-get? attestations attestation-id)
)

(define-read-only (get-authority (authority-id uint))
  (map-get? legal-authorities authority-id)
)

(define-read-only (check-authority-status (address principal))
  (match (map-get? authority-addresses address)
    auth-id (map-get? legal-authorities auth-id)
    none
  )
)

(define-read-only (get-evidence-chain (evidence-id uint))
  (map-get? evidence-chain evidence-id)
)

(define-read-only (is-witness-linked (event-id uint) (witness-id uint))
  (default-to false (map-get? event-witnesses { event-id: event-id, witness-id: witness-id }))
)

(define-read-only (get-platform-stats)
  (ok {
    total-events: (var-get total-events),
    total-attestations: (var-get total-attestations),
    total-witnesses: (var-get next-witness-id),
    total-authorities: (var-get next-authority-id)
  })
)

;; title: event-attestation-manager
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

