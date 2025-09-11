;; Patient Consent and Access Control Management Smart Contract
;; Manages patient consent for data access and sharing
;; Implements role-based access controls for healthcare providers
;; Handles consent revocation and access permission updates

;; ===========================================
;; CONSTANTS
;; ===========================================
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-INVALID-DATA (err u400))
(define-constant ERR-PATIENT-NOT-REGISTERED (err u403))
(define-constant ERR-PROVIDER-NOT-REGISTERED (err u405))
(define-constant ERR-CONSENT-REVOKED (err u406))
(define-constant ERR-ACCESS-DENIED (err u407))
(define-constant ERR-EXPIRED (err u410))
(define-constant ERR-DUPLICATE (err u409))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-PATIENTS u10000)
(define-constant MAX-PROVIDERS u1000)
(define-constant DEFAULT-CONSENT-VALIDITY u525600) ;; blocks (~1 year)

;; Access levels
(define-constant ACCESS-LEVEL-READ "read")
(define-constant ACCESS-LEVEL-WRITE "write")
(define-constant ACCESS-LEVEL-ADMIN "admin")
(define-constant ACCESS-LEVEL-EMERGENCY "emergency")

;; Consent statuses
(define-constant CONSENT-ACTIVE "active")
(define-constant CONSENT-REVOKED "revoked")
(define-constant CONSENT-EXPIRED "expired")
(define-constant CONSENT-PENDING "pending")

;; ===========================================
;; DATA VARIABLES
;; ===========================================
(define-data-var total-patients uint u0)
(define-data-var total-providers uint u0)
(define-data-var total-consent-records uint u0)
(define-data-var contract-paused bool false)
(define-data-var emergency-mode bool false)

;; ===========================================
;; DATA MAPS
;; ===========================================

;; Patient registry
(define-map patients
    { patient-id: (string-ascii 64) }
    {
        wallet: principal,
        registration-date: uint,
        status: (string-ascii 16),
        emergency-contacts: (list 5 principal),
        preferences: {
            data-sharing-default: bool,
            emergency-access-allowed: bool,
            research-participation: bool,
            marketing-consent: bool
        },
        metadata: (string-utf8 512)
    }
)

;; Healthcare provider registry
(define-map healthcare-providers
    { provider-id: (string-ascii 64) }
    {
        name: (string-utf8 256),
        wallet: principal,
        provider-type: (string-ascii 32),
        license-number: (string-ascii 64),
        specialization: (string-ascii 64),
        registration-date: uint,
        status: (string-ascii 16),
        certifications: (list 10 (string-ascii 64)),
        contact-info: (string-utf8 256)
    }
)

;; Patient consent records
(define-map patient-consents
    { consent-id: uint }
    {
        patient-id: (string-ascii 64),
        provider-id: (string-ascii 64),
        data-types: (list 20 (string-ascii 32)),
        access-level: (string-ascii 16),
        purpose: (string-utf8 256),
        granted-at: uint,
        expires-at: uint,
        status: (string-ascii 16),
        conditions: (string-utf8 512),
        granted-by: principal,
        last-accessed: (optional uint)
    }
)

;; Access requests from providers
(define-map access-requests
    { request-id: uint }
    {
        patient-id: (string-ascii 64),
        provider-id: (string-ascii 64),
        requested-data-types: (list 20 (string-ascii 32)),
        requested-access-level: (string-ascii 16),
        purpose: (string-utf8 256),
        urgency: (string-ascii 16),
        requested-at: uint,
        expires-at: uint,
        status: (string-ascii 16),
        justification: (string-utf8 512),
        requester: principal
    }
)

;; Emergency access logs
(define-map emergency-access
    { access-id: uint }
    {
        patient-id: (string-ascii 64),
        provider-id: (string-ascii 64),
        emergency-type: (string-ascii 32),
        accessed-data: (list 10 (string-ascii 32)),
        access-timestamp: uint,
        justification: (string-utf8 512),
        approved-by: (optional principal),
        reviewed: bool,
        review-notes: (optional (string-utf8 512))
    }
)

;; Consent audit trail
(define-map consent-audit
    { audit-id: uint }
    {
        patient-id: (string-ascii 64),
        action: (string-ascii 32),
        details: (string-utf8 512),
        timestamp: uint,
        actor: principal,
        related-consent-id: (optional uint)
    }
)

;; Patient delegates (for guardians, power of attorney, etc.)
(define-map patient-delegates
    { patient-id: (string-ascii 64), delegate: principal }
    {
        role: (string-ascii 32),
        permissions: (list 10 (string-ascii 32)),
        granted-at: uint,
        expires-at: uint,
        status: (string-ascii 16)
    }
)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-patient-registered (patient-id (string-ascii 64)))
    (is-some (map-get? patients { patient-id: patient-id }))
)

(define-private (is-provider-registered (provider-id (string-ascii 64)))
    (is-some (map-get? healthcare-providers { provider-id: provider-id }))
)

(define-private (is-patient-owner (patient-id (string-ascii 64)))
    (match (map-get? patients { patient-id: patient-id })
        patient (is-eq tx-sender (get wallet patient))
        false
    )
)

(define-private (is-patient-delegate (patient-id (string-ascii 64)))
    (match (map-get? patient-delegates { patient-id: patient-id, delegate: tx-sender })
        delegate-info (and 
            (is-eq (get status delegate-info) "active")
            (> (get expires-at delegate-info) block-height)
        )
        false
    )
)

(define-private (can-access-patient-data (patient-id (string-ascii 64)))
    (or 
        (is-patient-owner patient-id)
        (is-patient-delegate patient-id)
        (is-contract-owner)
    )
)

(define-private (get-next-consent-id)
    (let ((current-id (var-get total-consent-records)))
        (var-set total-consent-records (+ current-id u1))
        (+ current-id u1)
    )
)

(define-private (is-consent-active (consent-id uint))
    (match (map-get? patient-consents { consent-id: consent-id })
        consent (and 
            (is-eq (get status consent) CONSENT-ACTIVE)
            (> (get expires-at consent) block-height)
        )
        false
    )
)

(define-private (check-emergency-access-allowed (patient-id (string-ascii 64)))
    (match (map-get? patients { patient-id: patient-id })
        patient (get emergency-access-allowed (get preferences patient))
        false
    )
)

(define-private (add-consent-audit (patient-id (string-ascii 64)) (action (string-ascii 32)) (details (string-utf8 512)) (consent-id (optional uint)))
    (let ((audit-id (+ (var-get total-consent-records) u1)))
        (map-insert consent-audit
            { audit-id: audit-id }
            {
                patient-id: patient-id,
                action: action,
                details: details,
                timestamp: block-height,
                actor: tx-sender,
                related-consent-id: consent-id
            }
        )
    )
)

;; ===========================================
;; PUBLIC FUNCTIONS
;; ===========================================

;; Register a new patient
(define-public (register-patient
    (patient-id (string-ascii 64))
    (emergency-contacts (list 5 principal))
    (data-sharing-default bool)
    (emergency-access-allowed bool)
    (research-participation bool)
    (marketing-consent bool)
    (metadata (string-utf8 512))
)
    (begin
        (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
        (asserts! (< (var-get total-patients) MAX-PATIENTS) ERR-INVALID-DATA)
        (asserts! (not (is-patient-registered patient-id)) ERR-DUPLICATE)
        
        (map-set patients
            { patient-id: patient-id }
            {
                wallet: tx-sender,
                registration-date: block-height,
                status: "active",
                emergency-contacts: emergency-contacts,
                preferences: {
                    data-sharing-default: data-sharing-default,
                    emergency-access-allowed: emergency-access-allowed,
                    research-participation: research-participation,
                    marketing-consent: marketing-consent
                },
                metadata: metadata
            }
        )
        
        (var-set total-patients (+ (var-get total-patients) u1))
        (add-consent-audit patient-id "registered" metadata none)
        (ok patient-id)
    )
)

;; Register a healthcare provider
(define-public (register-healthcare-provider
    (provider-id (string-ascii 64))
    (name (string-utf8 256))
    (provider-type (string-ascii 32))
    (license-number (string-ascii 64))
    (specialization (string-ascii 64))
    (certifications (list 10 (string-ascii 64)))
    (contact-info (string-utf8 256))
)
    (begin
        (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
        (asserts! (< (var-get total-providers) MAX-PROVIDERS) ERR-INVALID-DATA)
        (asserts! (not (is-provider-registered provider-id)) ERR-DUPLICATE)
        
        (map-set healthcare-providers
            { provider-id: provider-id }
            {
                name: name,
                wallet: tx-sender,
                provider-type: provider-type,
                license-number: license-number,
                specialization: specialization,
                registration-date: block-height,
                status: "active",
                certifications: certifications,
                contact-info: contact-info
            }
        )
        
        (var-set total-providers (+ (var-get total-providers) u1))
        (ok provider-id)
    )
)

;; Grant consent for data access
(define-public (grant-consent
    (patient-id (string-ascii 64))
    (provider-id (string-ascii 64))
    (data-types (list 20 (string-ascii 32)))
    (access-level (string-ascii 16))
    (purpose (string-utf8 256))
    (validity-period uint)
    (conditions (string-utf8 512))
)
    (let (
        (consent-id (get-next-consent-id))
        (expires-at (+ block-height validity-period))
    )
        (asserts! (can-access-patient-data patient-id) ERR-UNAUTHORIZED)
        (asserts! (is-patient-registered patient-id) ERR-PATIENT-NOT-REGISTERED)
        (asserts! (is-provider-registered provider-id) ERR-PROVIDER-NOT-REGISTERED)
        (asserts! (> validity-period u0) ERR-INVALID-DATA)
        
        (map-set patient-consents
            { consent-id: consent-id }
            {
                patient-id: patient-id,
                provider-id: provider-id,
                data-types: data-types,
                access-level: access-level,
                purpose: purpose,
                granted-at: block-height,
                expires-at: expires-at,
                status: CONSENT-ACTIVE,
                conditions: conditions,
                granted-by: tx-sender,
                last-accessed: none
            }
        )
        
        (add-consent-audit patient-id "consent-granted" purpose (some consent-id))
        (ok consent-id)
    )
)

;; Revoke existing consent
(define-public (revoke-consent
    (consent-id uint)
    (revocation-reason (string-utf8 256))
)
    (let (
        (consent (unwrap! (map-get? patient-consents { consent-id: consent-id }) ERR-NOT-FOUND))
    )
        (asserts! (can-access-patient-data (get patient-id consent)) ERR-UNAUTHORIZED)
        (asserts! (is-consent-active consent-id) ERR-INVALID-DATA)
        
        (map-set patient-consents
            { consent-id: consent-id }
            (merge consent { status: CONSENT-REVOKED })
        )
        
        (add-consent-audit 
            (get patient-id consent) 
            "consent-revoked" 
            revocation-reason 
            (some consent-id)
        )
        
        (ok true)
    )
)

;; Request access to patient data
(define-public (request-data-access
    (patient-id (string-ascii 64))
    (provider-id (string-ascii 64))
    (requested-data-types (list 20 (string-ascii 32)))
    (requested-access-level (string-ascii 16))
    (purpose (string-utf8 256))
    (urgency (string-ascii 16))
    (validity-period uint)
    (justification (string-utf8 512))
)
    (let (
        (request-id (+ (var-get total-consent-records) u1))
        (expires-at (+ block-height validity-period))
    )
        (asserts! (is-patient-registered patient-id) ERR-PATIENT-NOT-REGISTERED)
        (asserts! (is-provider-registered provider-id) ERR-PROVIDER-NOT-REGISTERED)
        (asserts! (> validity-period u0) ERR-INVALID-DATA)
        
        (map-set access-requests
            { request-id: request-id }
            {
                patient-id: patient-id,
                provider-id: provider-id,
                requested-data-types: requested-data-types,
                requested-access-level: requested-access-level,
                purpose: purpose,
                urgency: urgency,
                requested-at: block-height,
                expires-at: expires-at,
                status: "pending",
                justification: justification,
                requester: tx-sender
            }
        )
        
        (add-consent-audit patient-id "access-requested" purpose none)
        (ok request-id)
    )
)

;; Emergency data access (bypass normal consent)
(define-public (emergency-data-access
    (patient-id (string-ascii 64))
    (provider-id (string-ascii 64))
    (emergency-type (string-ascii 32))
    (accessed-data (list 10 (string-ascii 32)))
    (justification (string-utf8 512))
)
    (let (
        (access-id (+ (var-get total-consent-records) u1))
    )
        (asserts! (or (var-get emergency-mode) (check-emergency-access-allowed patient-id)) ERR-ACCESS-DENIED)
        (asserts! (is-patient-registered patient-id) ERR-PATIENT-NOT-REGISTERED)
        (asserts! (is-provider-registered provider-id) ERR-PROVIDER-NOT-REGISTERED)
        
        (map-set emergency-access
            { access-id: access-id }
            {
                patient-id: patient-id,
                provider-id: provider-id,
                emergency-type: emergency-type,
                accessed-data: accessed-data,
                access-timestamp: block-height,
                justification: justification,
                approved-by: none,
                reviewed: false,
                review-notes: none
            }
        )
        
        (add-consent-audit patient-id "emergency-access" justification none)
        (ok access-id)
    )
)

;; Update patient consent preferences
(define-public (update-consent-preferences
    (patient-id (string-ascii 64))
    (data-sharing-default bool)
    (emergency-access-allowed bool)
    (research-participation bool)
    (marketing-consent bool)
)
    (let (
        (patient (unwrap! (map-get? patients { patient-id: patient-id }) ERR-PATIENT-NOT-REGISTERED))
    )
        (asserts! (can-access-patient-data patient-id) ERR-UNAUTHORIZED)
        
        (map-set patients
            { patient-id: patient-id }
            (merge patient {
                preferences: {
                    data-sharing-default: data-sharing-default,
                    emergency-access-allowed: emergency-access-allowed,
                    research-participation: research-participation,
                    marketing-consent: marketing-consent
                }
            })
        )
        
        (add-consent-audit patient-id "preferences-updated" u"Patient updated consent preferences" none)
        (ok true)
    )
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

;; Get patient information
(define-read-only (get-patient (patient-id (string-ascii 64)))
    (map-get? patients { patient-id: patient-id })
)

;; Get healthcare provider information
(define-read-only (get-healthcare-provider (provider-id (string-ascii 64)))
    (map-get? healthcare-providers { provider-id: provider-id })
)

;; Get consent record
(define-read-only (get-consent (consent-id uint))
    (map-get? patient-consents { consent-id: consent-id })
)

;; Get access request
(define-read-only (get-access-request (request-id uint))
    (map-get? access-requests { request-id: request-id })
)

;; Check if consent is valid for specific access
(define-read-only (check-consent-validity (consent-id uint))
    (match (map-get? patient-consents { consent-id: consent-id })
        consent {
            exists: true,
            active: (is-eq (get status consent) CONSENT-ACTIVE),
            expired: (<= (get expires-at consent) block-height)
        }
        {
            exists: false,
            active: false,
            expired: true
        }
    )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-patients: (var-get total-patients),
        total-providers: (var-get total-providers),
        total-consent-records: (var-get total-consent-records),
        contract-paused: (var-get contract-paused),
        emergency-mode: (var-get emergency-mode)
    }
)
