;; Airport Glycol Deicing Fluid Recovery System
;; Collect used deicing fluid, prevent environmental contamination, coordinate recycling,
;; track volumes, and ensure regulatory compliance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-volume (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-site-exists (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-site-inactive (err u106))

;; Status codes
(define-constant status-collected u1)
(define-constant status-in-transit u2)
(define-constant status-at-facility u3)
(define-constant status-recycled u4)

;; Data Variables
(define-data-var collection-event-nonce uint u0)
(define-data-var recovery-site-nonce uint u0)
(define-data-var total-volume-collected uint u0)
(define-data-var total-volume-recycled uint u0)

;; Data Maps

;; Collection Events - Track each glycol collection event
(define-map collection-events
  uint
  {
    site-id: uint,
    collector: principal,
    volume-gallons: uint,
    collection-timestamp: uint,
    status: uint,
    location-code: (string-ascii 20),
    equipment-id: (string-ascii 20),
    notes: (string-utf8 256)
  }
)

;; Recovery Sites - Register collection sites
(define-map recovery-sites
  uint
  {
    site-name: (string-utf8 100),
    location-code: (string-ascii 20),
    manager: principal,
    capacity-gallons: uint,
    current-volume: uint,
    active: bool,
    registration-date: uint
  }
)

;; Authorized Collectors - Personnel authorized to log collections
(define-map authorized-collectors
  principal
  {
    name: (string-utf8 50),
    certification-id: (string-ascii 30),
    active: bool,
    authorized-date: uint
  }
)

;; Recycling Facilities - Track facilities processing glycol
(define-map recycling-facilities
  principal
  {
    facility-name: (string-utf8 100),
    location: (string-utf8 200),
    processing-capacity: uint,
    active: bool
  }
)

;; Site Volume Tracking - Aggregate volumes by site
(define-map site-volume-totals
  uint
  {
    total-collected: uint,
    total-transferred: uint,
    collection-count: uint
  }
)

;; Public Functions

;; Register a new recovery site
(define-public (register-recovery-site 
  (site-name (string-utf8 100))
  (location-code (string-ascii 20))
  (capacity-gallons uint)
  (manager principal))
  (let
    (
      (new-site-id (+ (var-get recovery-site-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> capacity-gallons u0) err-invalid-volume)
    
    (map-set recovery-sites new-site-id
      {
        site-name: site-name,
        location-code: location-code,
        manager: manager,
        capacity-gallons: capacity-gallons,
        current-volume: u0,
        active: true,
        registration-date: block-height
      }
    )
    
    (map-set site-volume-totals new-site-id
      {
        total-collected: u0,
        total-transferred: u0,
        collection-count: u0
      }
    )
    
    (var-set recovery-site-nonce new-site-id)
    (ok new-site-id)
  )
)

;; Authorize a collector
(define-public (authorize-collector
  (collector principal)
  (name (string-utf8 50))
  (certification-id (string-ascii 30)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set authorized-collectors collector
      {
        name: name,
        certification-id: certification-id,
        active: true,
        authorized-date: block-height
      }
    )
    (ok true)
  )
)

;; Register a recycling facility
(define-public (register-recycling-facility
  (facility principal)
  (facility-name (string-utf8 100))
  (location (string-utf8 200))
  (processing-capacity uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set recycling-facilities facility
      {
        facility-name: facility-name,
        location: location,
        processing-capacity: processing-capacity,
        active: true
      }
    )
    (ok true)
  )
)

;; Log a collection event
(define-public (log-collection-event
  (site-id uint)
  (volume-gallons uint)
  (location-code (string-ascii 20))
  (equipment-id (string-ascii 20))
  (notes (string-utf8 256)))
  (let
    (
      (new-event-id (+ (var-get collection-event-nonce) u1))
      (site (unwrap! (map-get? recovery-sites site-id) err-not-found))
      (collector-auth (unwrap! (map-get? authorized-collectors tx-sender) err-unauthorized))
      (site-totals (default-to 
        { total-collected: u0, total-transferred: u0, collection-count: u0 }
        (map-get? site-volume-totals site-id)))
    )
    (asserts! (> volume-gallons u0) err-invalid-volume)
    (asserts! (get active site) err-site-inactive)
    (asserts! (get active collector-auth) err-unauthorized)
    
    ;; Record collection event
    (map-set collection-events new-event-id
      {
        site-id: site-id,
        collector: tx-sender,
        volume-gallons: volume-gallons,
        collection-timestamp: block-height,
        status: status-collected,
        location-code: location-code,
        equipment-id: equipment-id,
        notes: notes
      }
    )
    
    ;; Update site volume
    (map-set recovery-sites site-id
      (merge site { current-volume: (+ (get current-volume site) volume-gallons) })
    )
    
    ;; Update site totals
    (map-set site-volume-totals site-id
      {
        total-collected: (+ (get total-collected site-totals) volume-gallons),
        total-transferred: (get total-transferred site-totals),
        collection-count: (+ (get collection-count site-totals) u1)
      }
    )
    
    ;; Update global total
    (var-set total-volume-collected (+ (var-get total-volume-collected) volume-gallons))
    (var-set collection-event-nonce new-event-id)
    
    (ok new-event-id)
  )
)

;; Update collection event status
(define-public (update-event-status
  (event-id uint)
  (new-status uint))
  (let
    (
      (event (unwrap! (map-get? collection-events event-id) err-not-found))
      (collector-auth (unwrap! (map-get? authorized-collectors tx-sender) err-unauthorized))
    )
    (asserts! (get active collector-auth) err-unauthorized)
    (asserts! (<= new-status status-recycled) err-invalid-status)
    (asserts! (>= new-status status-collected) err-invalid-status)
    
    (map-set collection-events event-id
      (merge event { status: new-status })
    )
    
    ;; If status is recycled, update global recycled volume
    (if (is-eq new-status status-recycled)
      (var-set total-volume-recycled 
        (+ (var-get total-volume-recycled) (get volume-gallons event)))
      true
    )
    
    (ok true)
  )
)

;; Transfer fluid to recycling facility
(define-public (transfer-to-recycling
  (site-id uint)
  (volume-gallons uint)
  (facility principal))
  (let
    (
      (site (unwrap! (map-get? recovery-sites site-id) err-not-found))
      (facility-info (unwrap! (map-get? recycling-facilities facility) err-not-found))
      (site-totals (unwrap! (map-get? site-volume-totals site-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get manager site)) err-unauthorized)
    (asserts! (get active facility-info) err-unauthorized)
    (asserts! (<= volume-gallons (get current-volume site)) err-invalid-volume)
    
    ;; Update site current volume
    (map-set recovery-sites site-id
      (merge site { current-volume: (- (get current-volume site) volume-gallons) })
    )
    
    ;; Update site transfer totals
    (map-set site-volume-totals site-id
      (merge site-totals 
        { total-transferred: (+ (get total-transferred site-totals) volume-gallons) })
    )
    
    (ok true)
  )
)

;; Deactivate a recovery site
(define-public (deactivate-site (site-id uint))
  (let
    (
      (site (unwrap! (map-get? recovery-sites site-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set recovery-sites site-id
      (merge site { active: false })
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get collection event details
(define-read-only (get-collection-event (event-id uint))
  (map-get? collection-events event-id)
)

;; Get recovery site details
(define-read-only (get-recovery-site (site-id uint))
  (map-get? recovery-sites site-id)
)

;; Get site volume totals
(define-read-only (get-site-totals (site-id uint))
  (map-get? site-volume-totals site-id)
)

;; Get collector authorization status
(define-read-only (get-collector-info (collector principal))
  (map-get? authorized-collectors collector)
)

;; Get recycling facility info
(define-read-only (get-facility-info (facility principal))
  (map-get? recycling-facilities facility)
)

;; Get global statistics
(define-read-only (get-global-stats)
  {
    total-collected: (var-get total-volume-collected),
    total-recycled: (var-get total-volume-recycled),
    total-events: (var-get collection-event-nonce),
    total-sites: (var-get recovery-site-nonce),
    recovery-rate: (if (> (var-get total-volume-collected) u0)
      (/ (* (var-get total-volume-recycled) u100) (var-get total-volume-collected))
      u0)
  }
)

;; Get contract owner
(define-read-only (get-contract-owner)
  contract-owner
)

