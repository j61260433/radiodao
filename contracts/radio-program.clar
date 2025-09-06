;; RadioDAO Program Management Contract
;; Manages radio programming, scheduling, and content metadata

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-INVALID-TIME-SLOT (err u201))
(define-constant ERR-SLOT-OCCUPIED (err u202))
(define-constant ERR-PROGRAM-NOT-FOUND (err u203))
(define-constant ERR-INVALID-PROGRAM (err u204))
(define-constant ERR-SCHEDULE-CONFLICT (err u205))
(define-constant ERR-PAST-TIME (err u206))
(define-constant ERR-INVALID-DURATION (err u207))
(define-constant ERR-NOT-PROGRAM-OWNER (err u208))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant HOURS-PER-DAY u24)
(define-constant MINUTES-PER-HOUR u60)
(define-constant MAX-PROGRAM-TITLE u100)
(define-constant MAX-PROGRAM-DESCRIPTION u300)
(define-constant MAX-CATEGORY-LENGTH u50)
(define-constant MIN-PROGRAM-DURATION u30) ;; 30 minutes minimum
(define-constant MAX-PROGRAM_DURATION u240) ;; 4 hours maximum

;; Data storage
(define-data-var next-program-id uint u1)
(define-data-var station-timezone (string-ascii 10) "UTC")
(define-data-var schedule-frozen bool false)
(define-data-var total-programs uint u0)

;; Program categories
(define-constant CATEGORY-MUSIC "music")
(define-constant CATEGORY-TALK "talk")
(define-constant CATEGORY-NEWS "news")
(define-constant CATEGORY-COMMUNITY "community")
(define-constant CATEGORY-SPECIAL "special")
(define-constant CATEGORY-EDUCATIONAL "educational")

;; Program data structure
(define-map programs
  { id: uint }
  {
    title: (string-ascii 100),
    description: (string-ascii 300),
    category: (string-ascii 50),
    host: principal,
    duration: uint, ;; in minutes
    created-at: uint,
    approved: bool,
    active: bool
  }
)

;; Schedule slots (day of week, hour, program-id)
;; day: 0=Sunday, 1=Monday, ..., 6=Saturday
;; hour: 0-23
(define-map schedule-slots
  { day: uint, hour: uint }
  {
    program-id: uint,
    scheduled-by: principal,
    scheduled-at: uint,
    start-time: uint, ;; minutes from hour start
    duration: uint ;; minutes
  }
)

;; Program metadata and recurring schedule
(define-map program-schedule
  { program-id: uint }
  {
    recurring: bool,
    days-of-week: (list 7 uint), ;; Which days it airs
    time-slots: (list 10 {day: uint, hour: uint, minutes: uint})
  }
)

;; Content ratings and listener feedback
(define-map program-ratings
  { program-id: uint, listener: principal }
  {
    rating: uint, ;; 1-5 stars
    feedback: (string-ascii 200),
    timestamp: uint
  }
)

;; Program statistics
(define-map program-stats
  { program-id: uint }
  {
    total-airtime: uint,
    listener-count: uint,
    average-rating: uint,
    total-ratings: uint
  }
)

;; Create a new program
(define-public (create-program 
  (title (string-ascii 100))
  (description (string-ascii 300))
  (category (string-ascii 50))
  (duration uint)
)
  (let (
    (program-id (var-get next-program-id))
    (caller tx-sender)
    (current-height stacks-block-height)
  )
    (asserts! (> (len title) u0) ERR-INVALID-PROGRAM)
    (asserts! (> (len description) u0) ERR-INVALID-PROGRAM)
    (asserts! (>= duration MIN-PROGRAM-DURATION) ERR-INVALID-DURATION)
    (asserts! (<= duration MAX-PROGRAM_DURATION) ERR-INVALID-DURATION)
    (asserts! (is-valid-category category) ERR-INVALID-PROGRAM)
    
    (map-set programs
      { id: program-id }
      {
        title: title,
        description: description,
        category: category,
        host: caller,
        duration: duration,
        created-at: current-height,
        approved: false, ;; Requires community approval
        active: true
      }
    )
    
    ;; Initialize program statistics
    (map-set program-stats
      { program-id: program-id }
      {
        total-airtime: u0,
        listener-count: u0,
        average-rating: u0,
        total-ratings: u0
      }
    )
    
    (var-set next-program-id (+ program-id u1))
    (var-set total-programs (+ (var-get total-programs) u1))
    (ok program-id)
  )
)

;; Schedule a program to a time slot
(define-public (schedule-program 
  (program-id uint)
  (day uint) ;; 0-6 (Sunday-Saturday)
  (hour uint) ;; 0-23
  (start-minutes uint) ;; 0-59
)
  (let (
    (caller tx-sender)
    (current-height stacks-block-height)
    (program (unwrap! (map-get? programs { id: program-id }) ERR-PROGRAM-NOT-FOUND))
  )
    (asserts! (not (var-get schedule-frozen)) ERR-UNAUTHORIZED)
    (asserts! (<= day u6) ERR-INVALID-TIME-SLOT)
    (asserts! (< hour HOURS-PER-DAY) ERR-INVALID-TIME-SLOT)
    (asserts! (< start-minutes MINUTES-PER-HOUR) ERR-INVALID-TIME-SLOT)
    (asserts! (get approved program) ERR-UNAUTHORIZED)
    (asserts! (get active program) ERR-INVALID-PROGRAM)
    
    ;; Check if slot is available
    (asserts! (is-none (map-get? schedule-slots { day: day, hour: hour })) ERR-SLOT-OCCUPIED)
    
    ;; Check if caller is program host or admin
    (asserts! (or 
      (is-eq caller (get host program))
      (is-eq caller CONTRACT-OWNER)
    ) ERR-NOT-PROGRAM-OWNER)
    
    (map-set schedule-slots
      { day: day, hour: hour }
      {
        program-id: program-id,
        scheduled-by: caller,
        scheduled-at: current-height,
        start-time: start-minutes,
        duration: (get duration program)
      }
    )
    
    (ok true)
  )
)

;; Approve a program (admin or governance only)
(define-public (approve-program (program-id uint))
  (let (
    (caller tx-sender)
    (program (unwrap! (map-get? programs { id: program-id }) ERR-PROGRAM-NOT-FOUND))
  )
    (asserts! (is-eq caller CONTRACT-OWNER) ERR-UNAUTHORIZED)
    
    (map-set programs
      { id: program-id }
      (merge program { approved: true })
    )
    
    (ok true)
  )
)

;; Rate a program (1-5 stars)
(define-public (rate-program 
  (program-id uint)
  (rating uint)
  (feedback (string-ascii 200))
)
  (let (
    (caller tx-sender)
    (current-height stacks-block-height)
    (program (unwrap! (map-get? programs { id: program-id }) ERR-PROGRAM-NOT-FOUND))
    (stats (unwrap! (map-get? program-stats { program-id: program-id }) ERR-PROGRAM-NOT-FOUND))
  )
    (asserts! (and (>= rating u1) (<= rating u5)) ERR-INVALID-PROGRAM)
    (asserts! (get approved program) ERR-UNAUTHORIZED)
    
    ;; Store the rating
    (map-set program-ratings
      { program-id: program-id, listener: caller }
      {
        rating: rating,
        feedback: feedback,
        timestamp: current-height
      }
    )
    
    ;; Update program statistics
    (let (
      (total-ratings (+ (get total-ratings stats) u1))
      (new-average (/ (+ (* (get average-rating stats) (get total-ratings stats)) rating) total-ratings))
    )
      (map-set program-stats
        { program-id: program-id }
        (merge stats {
          average-rating: new-average,
          total-ratings: total-ratings
        })
      )
    )
    
    (ok true)
  )
)

;; Cancel a scheduled program
(define-public (cancel-schedule (day uint) (hour uint))
  (let (
    (caller tx-sender)
    (slot (unwrap! (map-get? schedule-slots { day: day, hour: hour }) ERR-INVALID-TIME-SLOT))
    (program (unwrap! (map-get? programs { id: (get program-id slot) }) ERR-PROGRAM-NOT-FOUND))
  )
    (asserts! (not (var-get schedule-frozen)) ERR-UNAUTHORIZED)
    (asserts! (or
      (is-eq caller (get host program))
      (is-eq caller CONTRACT-OWNER)
      (is-eq caller (get scheduled-by slot))
    ) ERR-NOT-PROGRAM-OWNER)
    
    (map-delete schedule-slots { day: day, hour: hour })
    (ok true)
  )
)

;; Update program information
(define-public (update-program 
  (program-id uint)
  (title (string-ascii 100))
  (description (string-ascii 300))
  (category (string-ascii 50))
)
  (let (
    (caller tx-sender)
    (program (unwrap! (map-get? programs { id: program-id }) ERR-PROGRAM-NOT-FOUND))
  )
    (asserts! (is-eq caller (get host program)) ERR-NOT-PROGRAM-OWNER)
    (asserts! (> (len title) u0) ERR-INVALID-PROGRAM)
    (asserts! (> (len description) u0) ERR-INVALID-PROGRAM)
    (asserts! (is-valid-category category) ERR-INVALID-PROGRAM)
    
    (map-set programs
      { id: program-id }
      (merge program {
        title: title,
        description: description,
        category: category
      })
    )
    
    (ok true)
  )
)

;; Deactivate a program
(define-public (deactivate-program (program-id uint))
  (let (
    (caller tx-sender)
    (program (unwrap! (map-get? programs { id: program-id }) ERR-PROGRAM-NOT-FOUND))
  )
    (asserts! (or
      (is-eq caller (get host program))
      (is-eq caller CONTRACT-OWNER)
    ) ERR-NOT-PROGRAM-OWNER)
    
    (map-set programs
      { id: program-id }
      (merge program { active: false })
    )
    
    (ok true)
  )
)

;; Validate program category
(define-private (is-valid-category (category (string-ascii 50)))
  (or
    (is-eq category CATEGORY-MUSIC)
    (or (is-eq category CATEGORY-TALK)
    (or (is-eq category CATEGORY-NEWS)
    (or (is-eq category CATEGORY-COMMUNITY)
    (or (is-eq category CATEGORY-SPECIAL)
        (is-eq category CATEGORY-EDUCATIONAL)
    ))))
  )
)

;; Get program information
(define-read-only (get-program (program-id uint))
  (map-get? programs { id: program-id })
)

;; Get schedule for a specific time slot
(define-read-only (get-schedule (day uint) (hour uint))
  (map-get? schedule-slots { day: day, hour: hour })
)

;; Get program statistics
(define-read-only (get-program-stats (program-id uint))
  (map-get? program-stats { program-id: program-id })
)

;; Get program rating from specific listener
(define-read-only (get-program-rating (program-id uint) (listener principal))
  (map-get? program-ratings { program-id: program-id, listener: listener })
)

;; Get schedule for entire day
(define-read-only (get-daily-schedule (day uint))
  (let (
    (schedule-list (list
      (get-schedule day u0)  (get-schedule day u1)  (get-schedule day u2)
      (get-schedule day u3)  (get-schedule day u4)  (get-schedule day u5)
      (get-schedule day u6)  (get-schedule day u7)  (get-schedule day u8)
      (get-schedule day u9)  (get-schedule day u10) (get-schedule day u11)
      (get-schedule day u12) (get-schedule day u13) (get-schedule day u14)
      (get-schedule day u15) (get-schedule day u16) (get-schedule day u17)
      (get-schedule day u18) (get-schedule day u19) (get-schedule day u20)
      (get-schedule day u21) (get-schedule day u22) (get-schedule day u23)
    ))
  )
    schedule-list
  )
)

;; Get programming statistics
(define-read-only (get-programming-stats)
  {
    total-programs: (var-get total-programs),
    next-program-id: (var-get next-program-id),
    schedule-frozen: (var-get schedule-frozen),
    station-timezone: (var-get station-timezone)
  }
)

;; Admin function to freeze/unfreeze schedule changes
(define-public (toggle-schedule-freeze)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set schedule-frozen (not (var-get schedule-frozen)))
    (ok (var-get schedule-frozen))
  )
)

;; Admin function to set station timezone
(define-public (set-timezone (timezone (string-ascii 10)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set station-timezone timezone)
    (ok true)
  )
)

