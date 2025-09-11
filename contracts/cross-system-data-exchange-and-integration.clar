;; Cross-System Data Exchange and Integration Smart Contract
;; Manages secure data exchange protocols between healthcare systems
;; Handles data format standardization, validation, and audit trails

;; ===========================================
;; CONSTANTS
;; ===========================================
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-INVALID-DATA (err u400))
(define-constant ERR-SYSTEM-NOT-REGISTERED (err u403))
(define-constant ERR-EXCHANGE-FAILED (err u500))
(define-constant ERR-INVALID-FORMAT (err u422))
(define-constant ERR-EXPIRED (err u410))
(define-constant ERR-DUPLICATE (err u409))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-DATA-SIZE u10000)
(define-constant MAX-SYSTEMS u100)
(define-constant EXCHANGE-VALIDITY-PERIOD u525600) ;; blocks (~1 year)

;; ===========================================
;; DATA VARIABLES
;; ===========================================
(define-data-var total-systems uint u0)
(define-data-var total-exchanges uint u0)
(define-data-var contract-paused bool false)

;; ===========================================
;; DATA MAPS
;; ===========================================

;; Healthcare systems registry
(define-map healthcare-systems
    { system-id: (string-ascii 64) }
    {
        name: (string-utf8 256),
        owner: principal,
        system-type: (string-ascii 32),
        certification: (string-ascii 64),
        registration-block: uint,
        status: (string-ascii 16),
        data-formats: (list 10 (string-ascii 32)),
        endpoints: (string-utf8 512)
    }
)

;; Data exchange records
(define-map data-exchanges
    { exchange-id: uint }
    {
        source-system: (string-ascii 64),
        target-system: (string-ascii 64),
        data-type: (string-ascii 32),
        data-hash: (string-ascii 64),
        format: (string-ascii 32),
        timestamp: uint,
        status: (string-ascii 16),
        metadata: (string-utf8 1024),
        requester: principal,
        validator: (optional principal)
    }
)

;; Data format standards
(define-map data-formats
    { format-id: (string-ascii 32) }
    {
        name: (string-utf8 128),
        version: (string-ascii 16),
        schema: (string-utf8 2048),
        validation-rules: (string-utf8 1024),
        supported-types: (list 20 (string-ascii 32)),
        created-block: uint
    }
)

;; Exchange permissions
(define-map exchange-permissions
    { source-system: (string-ascii 64), target-system: (string-ascii 64) }
    {
        permitted: bool,
        permission-level: (string-ascii 16),
        granted-by: principal,
        granted-at: uint,
        expires-at: uint,
        conditions: (string-utf8 512)
    }
)

;; System administrators
(define-map system-admins
    { system-id: (string-ascii 64), admin: principal }
    { role: (string-ascii 32), granted-at: uint }
)

;; Exchange audit trail
(define-map exchange-audit
    { exchange-id: uint, sequence: uint }
    {
        action: (string-ascii 32),
        actor: principal,
        timestamp: uint,
        details: (string-utf8 512)
    }
)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-system-admin (system-id (string-ascii 64)))
    (is-some (map-get? system-admins { system-id: system-id, admin: tx-sender }))
)

(define-private (is-system-registered (system-id (string-ascii 64)))
    (is-some (map-get? healthcare-systems { system-id: system-id }))
)

(define-private (is-format-valid (format-id (string-ascii 32)))
    (is-some (map-get? data-formats { format-id: format-id }))
)

(define-private (get-next-exchange-id)
    (let ((current-id (var-get total-exchanges)))
        (var-set total-exchanges (+ current-id u1))
        (+ current-id u1)
    )
)

(define-private (validate-data-size (data-size uint))
    (<= data-size MAX-DATA-SIZE)
)

(define-private (check-exchange-permission (source (string-ascii 64)) (target (string-ascii 64)))
    (match (map-get? exchange-permissions { source-system: source, target-system: target })
        permission 
        (and 
            (get permitted permission)
            (> (get expires-at permission) block-height)
        )
        false
    )
)

(define-private (add-audit-entry (exchange-id uint) (action (string-ascii 32)) (details (string-utf8 512)))
    (let ((audit-count u0))
        (map-insert exchange-audit
            { exchange-id: exchange-id, sequence: audit-count }
            {
                action: action,
                actor: tx-sender,
                timestamp: block-height,
                details: details
            }
        )
    )
)

;; ===========================================
;; PUBLIC FUNCTIONS
;; ===========================================

;; Register a new healthcare system
(define-public (register-healthcare-system 
    (system-id (string-ascii 64))
    (name (string-utf8 256))
    (system-type (string-ascii 32))
    (certification (string-ascii 64))
    (format-list (list 10 (string-ascii 32)))
    (endpoints (string-utf8 512))
)
    (begin
        (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
        (asserts! (< (var-get total-systems) MAX-SYSTEMS) ERR-INVALID-DATA)
        (asserts! (not (is-system-registered system-id)) ERR-DUPLICATE)
        
        (map-set healthcare-systems
            { system-id: system-id }
            {
                name: name,
                owner: tx-sender,
                system-type: system-type,
                certification: certification,
                registration-block: block-height,
                status: "active",
        data-formats: format-list,
                endpoints: endpoints
            }
        )
        
        ;; Grant admin role to system owner
        (map-set system-admins
            { system-id: system-id, admin: tx-sender }
            { role: "owner", granted-at: block-height }
        )
        
        (var-set total-systems (+ (var-get total-systems) u1))
        (ok system-id)
    )
)

;; Register a data format standard
(define-public (register-data-format
    (format-id (string-ascii 32))
    (name (string-utf8 128))
    (version (string-ascii 16))
    (schema (string-utf8 2048))
    (validation-rules (string-utf8 1024))
    (supported-types (list 20 (string-ascii 32)))
)
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (asserts! (is-none (map-get? data-formats { format-id: format-id })) ERR-DUPLICATE)
        
        (map-set data-formats
            { format-id: format-id }
            {
                name: name,
                version: version,
                schema: schema,
                validation-rules: validation-rules,
                supported-types: supported-types,
                created-block: block-height
            }
        )
        
        (ok format-id)
    )
)

;; Grant exchange permission between systems
(define-public (grant-exchange-permission
    (source-system (string-ascii 64))
    (target-system (string-ascii 64))
    (permission-level (string-ascii 16))
    (expires-at uint)
    (conditions (string-utf8 512))
)
    (begin
        (asserts! (or (is-contract-owner) (is-system-admin source-system)) ERR-UNAUTHORIZED)
        (asserts! (is-system-registered source-system) ERR-SYSTEM-NOT-REGISTERED)
        (asserts! (is-system-registered target-system) ERR-SYSTEM-NOT-REGISTERED)
        (asserts! (> expires-at block-height) ERR-INVALID-DATA)
        
        (map-set exchange-permissions
            { source-system: source-system, target-system: target-system }
            {
                permitted: true,
                permission-level: permission-level,
                granted-by: tx-sender,
                granted-at: block-height,
                expires-at: expires-at,
                conditions: conditions
            }
        )
        
        (ok true)
    )
)

;; Initiate data exchange between systems
(define-public (initiate-data-exchange
    (source-system (string-ascii 64))
    (target-system (string-ascii 64))
    (data-type (string-ascii 32))
    (data-hash (string-ascii 64))
    (format (string-ascii 32))
    (metadata (string-utf8 512))
)
    (let (
        (exchange-id (get-next-exchange-id))
    )
        (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
        (asserts! (is-system-registered source-system) ERR-SYSTEM-NOT-REGISTERED)
        (asserts! (is-system-registered target-system) ERR-SYSTEM-NOT-REGISTERED)
        (asserts! (is-format-valid format) ERR-INVALID-FORMAT)
        (asserts! (check-exchange-permission source-system target-system) ERR-UNAUTHORIZED)
        
        (map-set data-exchanges
            { exchange-id: exchange-id }
            {
                source-system: source-system,
                target-system: target-system,
                data-type: data-type,
                data-hash: data-hash,
                format: format,
                timestamp: block-height,
                status: "initiated",
                metadata: metadata,
                requester: tx-sender,
                validator: none
            }
        )
        
        (add-audit-entry exchange-id "initiated" metadata)
        (ok exchange-id)
    )
)

;; Validate data format compliance
(define-public (validate-data-format
    (exchange-id uint)
    (validation-result bool)
    (validation-notes (string-utf8 512))
)
    (let (
        (exchange (unwrap! (map-get? data-exchanges { exchange-id: exchange-id }) ERR-NOT-FOUND))
    )
        (asserts! (or (is-contract-owner) (is-system-admin (get target-system exchange))) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status exchange) "initiated") ERR-INVALID-DATA)
        
        (map-set data-exchanges
            { exchange-id: exchange-id }
            (merge exchange {
                status: (if validation-result "validated" "rejected"),
                validator: (some tx-sender)
            })
        )
        
        (add-audit-entry exchange-id 
            (if validation-result "validated" "rejected") 
            validation-notes
        )
        
        (ok validation-result)
    )
)

;; Complete data exchange
(define-public (complete-data-exchange
    (exchange-id uint)
    (completion-notes (string-utf8 512))
)
    (let (
        (exchange (unwrap! (map-get? data-exchanges { exchange-id: exchange-id }) ERR-NOT-FOUND))
    )
        (asserts! (is-system-admin (get target-system exchange)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status exchange) "validated") ERR-INVALID-DATA)
        
        (map-set data-exchanges
            { exchange-id: exchange-id }
            (merge exchange { status: "completed" })
        )
        
        (add-audit-entry exchange-id "completed" completion-notes)
        (ok true)
    )
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

;; Get healthcare system information
(define-read-only (get-healthcare-system (system-id (string-ascii 64)))
    (map-get? healthcare-systems { system-id: system-id })
)

;; Get data exchange information
(define-read-only (get-data-exchange (exchange-id uint))
    (map-get? data-exchanges { exchange-id: exchange-id })
)

;; Get data format information
(define-read-only (get-data-format (format-id (string-ascii 32)))
    (map-get? data-formats { format-id: format-id })
)

;; Get exchange permission
(define-read-only (get-exchange-permission (source-system (string-ascii 64)) (target-system (string-ascii 64)))
    (map-get? exchange-permissions { source-system: source-system, target-system: target-system })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-systems: (var-get total-systems),
        total-exchanges: (var-get total-exchanges),
        contract-paused: (var-get contract-paused)
    }
)
