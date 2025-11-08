;; Medical Equipment Recall Tracking System - Equipment Recall Manager Contract
;; Manages medical device recalls, notifications, returns, replacements, and compliance verification

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-already-notified (err u106))
(define-constant err-not-acknowledged (err u107))
(define-constant err-already-verified (err u108))

;; Data Variables
(define-data-var recall-id-nonce uint u0)
(define-data-var device-id-nonce uint u0)
(define-data-var facility-id-nonce uint u0)
(define-data-var notification-id-nonce uint u0)
(define-data-var return-id-nonce uint u0)
(define-data-var replacement-id-nonce uint u0)
(define-data-var verification-id-nonce uint u0)

;; Data Maps

;; Recall Management
(define-map recalls
  uint
  {
    recall-number: (string-ascii 100),
    manufacturer: principal,
    device-model: (string-ascii 100),
    recall-class: (string-ascii 20),
    severity-level: uint,
    reason: (string-ascii 500),
    status: (string-ascii 20),
    initiated-date: uint,
    affected-count: uint,
    verified-count: uint,
    active: bool
  }
)

;; Device Tracking
(define-map devices
  uint
  {
    serial-number: (string-ascii 100),
    model: (string-ascii 100),
    lot-number: (string-ascii 100),
    facility-id: uint,
    location: (string-ascii 200),
    status: (string-ascii 20),
    recall-id: (optional uint),
    affected: bool,
    removed: bool,
    registered-date: uint
  }
)

;; Healthcare Facilities
(define-map facilities
  uint
  {
    name: (string-ascii 100),
    facility-type: (string-ascii 50),
    address: (string-ascii 200),
    contact: principal,
    active: bool,
    device-count: uint,
    recall-compliance-rate: uint,
    registered-date: uint
  }
)

;; Notification Tracking
(define-map notifications
  uint
  {
    recall-id: uint,
    facility-id: uint,
    notification-type: (string-ascii 50),
    priority: uint,
    sent-date: uint,
    acknowledged: bool,
    acknowledged-date: (optional uint),
    resent-count: uint
  }
)

;; Return Management
(define-map returns
  uint
  {
    device-id: uint,
    recall-id: uint,
    facility-id: uint,
    return-status: (string-ascii 20),
    initiated-date: uint,
    shipped-date: (optional uint),
    received-date: (optional uint),
    tracking-number: (optional (string-ascii 100)),
    manufacturer-confirmed: bool
  }
)

;; Replacement Tracking
(define-map replacements
  uint
  {
    return-id: uint,
    facility-id: uint,
    replacement-model: (string-ascii 100),
    replacement-serial: (string-ascii 100),
    order-date: uint,
    shipped-date: (optional uint),
    delivered-date: (optional uint),
    installed-date: (optional uint),
    status: (string-ascii 20),
    verified: bool
  }
)

;; Compliance Verification
(define-map verifications
  uint
  {
    recall-id: uint,
    facility-id: uint,
    device-id: uint,
    verified-by: principal,
    verification-date: uint,
    removal-confirmed: bool,
    documentation: (string-ascii 500),
    compliant: bool
  }
)

;; Authorization tracking
(define-map authorized-manufacturers
  principal
  { authorized: bool, company-name: (string-ascii 100) }
)

(define-map facility-administrators
  { facility-id: uint, admin: principal }
  { authorized: bool, role: (string-ascii 50) }
)

;; Helper Functions

(define-private (is-manufacturer (caller principal))
  (default-to false
    (get authorized (map-get? authorized-manufacturers caller))
  )
)

(define-private (is-facility-admin (facility-id uint) (caller principal))
  (match (map-get? facilities facility-id)
    facility (is-eq (get contact facility) caller)
    false
  )
)

(define-private (has-facility-access (facility-id uint) (caller principal))
  (or
    (is-eq caller contract-owner)
    (is-facility-admin facility-id caller)
    (default-to false
      (get authorized (map-get? facility-administrators { facility-id: facility-id, admin: caller }))
    )
  )
)

;; Public Functions

;; Register manufacturer
(define-public (register-manufacturer (manufacturer principal) (company-name (string-ascii 100)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-manufacturers manufacturer {
      authorized: true,
      company-name: company-name
    })
    (ok true)
  )
)

;; Register healthcare facility
(define-public (register-facility (name (string-ascii 100)) (facility-type (string-ascii 50)) (address (string-ascii 200)))
  (let
    (
      (new-id (+ (var-get facility-id-nonce) u1))
    )
    (asserts! (> (len name) u0) err-invalid-input)
    (var-set facility-id-nonce new-id)
    (map-set facilities new-id {
      name: name,
      facility-type: facility-type,
      address: address,
      contact: tx-sender,
      active: true,
      device-count: u0,
      recall-compliance-rate: u100,
      registered-date: block-height
    })
    (ok new-id)
  )
)

;; Register medical device
(define-public (register-device (serial-number (string-ascii 100)) (model (string-ascii 100)) (lot-number (string-ascii 100)) (facility-id uint) (location (string-ascii 200)))
  (let
    (
      (new-device-id (+ (var-get device-id-nonce) u1))
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
    )
    (asserts! (has-facility-access facility-id tx-sender) err-unauthorized)
    (asserts! (get active facility) err-invalid-status)
    (var-set device-id-nonce new-device-id)
    (map-set devices new-device-id {
      serial-number: serial-number,
      model: model,
      lot-number: lot-number,
      facility-id: facility-id,
      location: location,
      status: "active",
      recall-id: none,
      affected: false,
      removed: false,
      registered-date: block-height
    })
    ;; Update facility device count
    (map-set facilities facility-id
      (merge facility { device-count: (+ (get device-count facility) u1) })
    )
    (ok new-device-id)
  )
)

;; Register recall
(define-public (register-recall (recall-number (string-ascii 100)) (device-model (string-ascii 100)) (recall-class (string-ascii 20)) (severity uint) (reason (string-ascii 500)))
  (let
    (
      (new-recall-id (+ (var-get recall-id-nonce) u1))
    )
    (asserts! (is-manufacturer tx-sender) err-unauthorized)
    (asserts! (> (len recall-number) u0) err-invalid-input)
    (asserts! (<= severity u3) err-invalid-input)
    (var-set recall-id-nonce new-recall-id)
    (map-set recalls new-recall-id {
      recall-number: recall-number,
      manufacturer: tx-sender,
      device-model: device-model,
      recall-class: recall-class,
      severity-level: severity,
      reason: reason,
      status: "active",
      initiated-date: block-height,
      affected-count: u0,
      verified-count: u0,
      active: true
    })
    (ok new-recall-id)
  )
)

;; Flag device as affected by recall
(define-public (flag-device-affected (device-id uint) (recall-id uint))
  (let
    (
      (device (unwrap! (map-get? devices device-id) err-not-found))
      (recall (unwrap! (map-get? recalls recall-id) err-not-found))
    )
    (asserts! (is-manufacturer tx-sender) err-unauthorized)
    (asserts! (is-eq tx-sender (get manufacturer recall)) err-unauthorized)
    (asserts! (get active recall) err-invalid-status)
    (map-set devices device-id
      (merge device {
        recall-id: (some recall-id),
        affected: true,
        status: "recalled"
      })
    )
    ;; Update recall affected count
    (map-set recalls recall-id
      (merge recall { affected-count: (+ (get affected-count recall) u1) })
    )
    (ok true)
  )
)

;; Send facility notification
(define-public (send-facility-notification (recall-id uint) (facility-id uint) (notification-type (string-ascii 50)) (priority uint))
  (let
    (
      (recall (unwrap! (map-get? recalls recall-id) err-not-found))
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
      (new-notification-id (+ (var-get notification-id-nonce) u1))
    )
    (asserts! (is-manufacturer tx-sender) err-unauthorized)
    (asserts! (is-eq tx-sender (get manufacturer recall)) err-unauthorized)
    (asserts! (get active facility) err-invalid-status)
    (var-set notification-id-nonce new-notification-id)
    (map-set notifications new-notification-id {
      recall-id: recall-id,
      facility-id: facility-id,
      notification-type: notification-type,
      priority: priority,
      sent-date: block-height,
      acknowledged: false,
      acknowledged-date: none,
      resent-count: u0
    })
    (ok new-notification-id)
  )
)

;; Acknowledge notification
(define-public (acknowledge-notification (notification-id uint))
  (let
    (
      (notification (unwrap! (map-get? notifications notification-id) err-not-found))
      (facility-id (get facility-id notification))
    )
    (asserts! (has-facility-access facility-id tx-sender) err-unauthorized)
    (asserts! (not (get acknowledged notification)) err-already-notified)
    (map-set notifications notification-id
      (merge notification {
        acknowledged: true,
        acknowledged-date: (some block-height)
      })
    )
    (ok true)
  )
)

;; Initiate device return
(define-public (initiate-return (device-id uint) (recall-id uint))
  (let
    (
      (device (unwrap! (map-get? devices device-id) err-not-found))
      (recall (unwrap! (map-get? recalls recall-id) err-not-found))
      (facility-id (get facility-id device))
      (new-return-id (+ (var-get return-id-nonce) u1))
    )
    (asserts! (has-facility-access facility-id tx-sender) err-unauthorized)
    (asserts! (get affected device) err-invalid-status)
    (var-set return-id-nonce new-return-id)
    (map-set returns new-return-id {
      device-id: device-id,
      recall-id: recall-id,
      facility-id: facility-id,
      return-status: "initiated",
      initiated-date: block-height,
      shipped-date: none,
      received-date: none,
      tracking-number: none,
      manufacturer-confirmed: false
    })
    (ok new-return-id)
  )
)

;; Update return status
(define-public (update-return-status (return-id uint) (new-status (string-ascii 20)) (tracking (optional (string-ascii 100))))
  (let
    (
      (return-info (unwrap! (map-get? returns return-id) err-not-found))
      (facility-id (get facility-id return-info))
    )
    (asserts! (has-facility-access facility-id tx-sender) err-unauthorized)
    (map-set returns return-id
      (merge return-info {
        return-status: new-status,
        tracking-number: tracking,
        shipped-date: (if (is-eq new-status "shipped")
          (some block-height)
          (get shipped-date return-info)
        )
      })
    )
    (ok true)
  )
)

;; Confirm device receipt by manufacturer
(define-public (confirm-device-receipt (return-id uint))
  (let
    (
      (return-info (unwrap! (map-get? returns return-id) err-not-found))
      (recall (unwrap! (map-get? recalls (get recall-id return-info)) err-not-found))
    )
    (asserts! (is-manufacturer tx-sender) err-unauthorized)
    (asserts! (is-eq tx-sender (get manufacturer recall)) err-unauthorized)
    (map-set returns return-id
      (merge return-info {
        return-status: "received",
        received-date: (some block-height),
        manufacturer-confirmed: true
      })
    )
    (ok true)
  )
)

;; Order replacement device
(define-public (order-replacement (return-id uint) (replacement-model (string-ascii 100)) (replacement-serial (string-ascii 100)))
  (let
    (
      (return-info (unwrap! (map-get? returns return-id) err-not-found))
      (facility-id (get facility-id return-info))
      (new-replacement-id (+ (var-get replacement-id-nonce) u1))
    )
    (asserts! (has-facility-access facility-id tx-sender) err-unauthorized)
    (var-set replacement-id-nonce new-replacement-id)
    (map-set replacements new-replacement-id {
      return-id: return-id,
      facility-id: facility-id,
      replacement-model: replacement-model,
      replacement-serial: replacement-serial,
      order-date: block-height,
      shipped-date: none,
      delivered-date: none,
      installed-date: none,
      status: "ordered",
      verified: false
    })
    (ok new-replacement-id)
  )
)

;; Update replacement status
(define-public (update-replacement-status (replacement-id uint) (new-status (string-ascii 20)))
  (let
    (
      (replacement (unwrap! (map-get? replacements replacement-id) err-not-found))
      (facility-id (get facility-id replacement))
    )
    (asserts! (has-facility-access facility-id tx-sender) err-unauthorized)
    (map-set replacements replacement-id
      (merge replacement {
        status: new-status,
        shipped-date: (if (is-eq new-status "shipped")
          (some block-height)
          (get shipped-date replacement)
        ),
        delivered-date: (if (is-eq new-status "delivered")
          (some block-height)
          (get delivered-date replacement)
        ),
        installed-date: (if (is-eq new-status "installed")
          (some block-height)
          (get installed-date replacement)
        )
      })
    )
    (ok true)
  )
)

;; Verify device removal
(define-public (verify-device-removal (recall-id uint) (facility-id uint) (device-id uint) (documentation (string-ascii 500)))
  (let
    (
      (device (unwrap! (map-get? devices device-id) err-not-found))
      (recall (unwrap! (map-get? recalls recall-id) err-not-found))
      (new-verification-id (+ (var-get verification-id-nonce) u1))
    )
    (asserts! (has-facility-access facility-id tx-sender) err-unauthorized)
    (asserts! (get affected device) err-invalid-status)
    (var-set verification-id-nonce new-verification-id)
    (map-set verifications new-verification-id {
      recall-id: recall-id,
      facility-id: facility-id,
      device-id: device-id,
      verified-by: tx-sender,
      verification-date: block-height,
      removal-confirmed: true,
      documentation: documentation,
      compliant: true
    })
    ;; Update device status
    (map-set devices device-id
      (merge device {
        removed: true,
        status: "decommissioned"
      })
    )
    ;; Update recall verified count
    (map-set recalls recall-id
      (merge recall { verified-count: (+ (get verified-count recall) u1) })
    )
    (ok new-verification-id)
  )
)

;; Update recall status
(define-public (update-recall-status (recall-id uint) (new-status (string-ascii 20)))
  (let
    (
      (recall (unwrap! (map-get? recalls recall-id) err-not-found))
    )
    (asserts! (is-manufacturer tx-sender) err-unauthorized)
    (asserts! (is-eq tx-sender (get manufacturer recall)) err-unauthorized)
    (map-set recalls recall-id
      (merge recall {
        status: new-status,
        active: (not (is-eq new-status "completed"))
      })
    )
    (ok true)
  )
)

;; Authorize facility administrator
(define-public (authorize-facility-admin (facility-id uint) (admin principal) (role (string-ascii 50)))
  (let
    (
      (facility (unwrap! (map-get? facilities facility-id) err-not-found))
    )
    (asserts! (is-facility-admin facility-id tx-sender) err-unauthorized)
    (map-set facility-administrators
      { facility-id: facility-id, admin: admin }
      { authorized: true, role: role }
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-recall (recall-id uint))
  (ok (unwrap! (map-get? recalls recall-id) err-not-found))
)

(define-read-only (get-device (device-id uint))
  (ok (unwrap! (map-get? devices device-id) err-not-found))
)

(define-read-only (get-facility (facility-id uint))
  (ok (unwrap! (map-get? facilities facility-id) err-not-found))
)

(define-read-only (get-notification (notification-id uint))
  (ok (unwrap! (map-get? notifications notification-id) err-not-found))
)

(define-read-only (get-return (return-id uint))
  (ok (unwrap! (map-get? returns return-id) err-not-found))
)

(define-read-only (get-replacement (replacement-id uint))
  (ok (unwrap! (map-get? replacements replacement-id) err-not-found))
)

(define-read-only (get-verification (verification-id uint))
  (ok (unwrap! (map-get? verifications verification-id) err-not-found))
)

(define-read-only (get-recall-progress (recall-id uint))
  (match (map-get? recalls recall-id)
    recall (ok {
      affected: (get affected-count recall),
      verified: (get verified-count recall),
      pending: (- (get affected-count recall) (get verified-count recall)),
      completion-rate: (if (> (get affected-count recall) u0)
        (/ (* (get verified-count recall) u100) (get affected-count recall))
        u0
      )
    })
    err-not-found
  )
)

(define-read-only (get-total-recalls)
  (ok (var-get recall-id-nonce))
)

(define-read-only (get-total-devices)
  (ok (var-get device-id-nonce))
)

(define-read-only (get-total-facilities)
  (ok (var-get facility-id-nonce))
)

(define-read-only (is-manufacturer-authorized (manufacturer principal))
  (ok (is-manufacturer manufacturer))
)


;; title: equipment-recall-manager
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

