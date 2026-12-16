%% Curator's settings for engraving a score it imports (lilypond -dinclude-settings=…).
%% The whole piece is set on one endless line, and every graphical object is tagged in the
%% SVG with what made it (data-c: its number, data-g: its kind, data-l: the line, a staff or
%% lyrics, it belongs to). What the score is (its contexts, bars, notes, clefs, keys and
%% times, tempo and rehearsal marks, dynamics and hairpins, its form: where a repeat starts and
%% how many times it is played, its segni and codas, D.S., D.C. and Fine, and the order it is
%% played in, as LilyPond unfolds it; and its titles) is written beside it, one JSON object a
%% line, to the file CURATOR_LILYPOND_DATA names. Nothing here may stop a score from engraving: a
%% failure is written as an error line and the score goes on.

%% Text is set in the font Curator draws it in, so that it is spaced as it is drawn (LilyPond's
%% own, with the SVG backend, is the system's serif: Times on a Mac, narrower): the family
%% CURATOR_LILYPOND_SERIF names (Academico, or the project's text font), from the very files
%% Curator draws it with, one a line in CURATOR_LILYPOND_FONTS, each added as it is (a folder
%% added would leave a font cache behind for each engraving). A score setting its own fonts
%% keeps them.
#(define curator:serif
   (let ((files (getenv "CURATOR_LILYPOND_FONTS"))
         (family (getenv "CURATOR_LILYPOND_SERIF")))
     (for-each (lambda (file) (if (file-exists? file) (ly:font-config-add-font file)))
               (if files (string-split files #\newline) '()))
     (or family "serif")))

%% Every score on a line of its own, a page apiece, sized to the score's own height (so large
%% orchestral scores are never vertically squashed into A4): also where the score's own \paper
%% (its file's, a \book's or a \bookpart's) breaks its pages otherwise, each way LilyPond has of
%% breaking them, named, being this one here.
#(define curator:breaking ly:one-line-auto-height-breaking)
#(define ly:optimal-breaking curator:breaking)
#(define ly:minimal-breaking curator:breaking)
#(define ly:page-turn-breaking curator:breaking)
#(define ly:one-page-breaking curator:breaking)
#(define ly:one-line-breaking curator:breaking)
#(define ly:one-line-auto-height-breaking curator:breaking)

\paper {
  property-defaults.fonts.serif = #curator:serif
  page-breaking = #curator:breaking
  bookTitleMarkup = ##f
  scoreTitleMarkup = ##f
  oddHeaderMarkup = ##f
  evenHeaderMarkup = ##f
  oddFooterMarkup = ##f
  evenFooterMarkup = ##f
}

#(define curator:port #f)
#(define curator:keys (make-hash-table))
#(define curator:lines (make-hash-table))
#(define curator:next-key 0)
#(define curator:next-grob 0)
#(define curator:score -1)

#(define (curator:emit line)
   (if (not curator:port)
       (let ((path (getenv "CURATOR_LILYPOND_DATA")))
         (if path (set! curator:port (open-output-file path)))))
   (if curator:port
       (begin (display line curator:port) (newline curator:port) (force-output curator:port))))

#(define (curator:str s)
   (let ((s (if (string? s) s (format #f "~a" s))))
     (string-append "\""
       (apply string-append
         (map (lambda (ch)
                (cond ((char=? ch #\") "\\\"")
                      ((char=? ch #\\) "\\\\")
                      ((char<? ch #\space) " ")
                      (else (string ch))))
              (string->list s)))
       "\"")))

#(define-syntax-rule (curator:safely body ...)
   (catch #t
     (lambda () body ...)
     (lambda (key . args)
       (catch #t
         (lambda () (curator:emit (format #f "{\"t\":\"error\",\"what\":~a}" (curator:str (cons key args)))))
         (lambda _ #f)))))

#(define (curator:moment m) (curator:str (ly:moment-main m)))

%% A markup with its accidentals as characters ("Clarinet in B" \flat: "Clarinet in B♭"), which
%% markup->string would leave out.
#(define (curator:glyphs m)
   (cond ((and (pair? m) (procedure? (car m)))
          (let ((f (car m)))
            (cond ((eq? f flat-markup) "♭")
                  ((eq? f sharp-markup) "♯")
                  ((eq? f natural-markup) "♮")
                  ((eq? f doubleflat-markup) "𝄫")
                  ((eq? f doublesharp-markup) "𝄪")
                  ((list? (cdr m)) (cons f (map curator:glyphs (cdr m))))
                  (else m))))
         ((list? m) (map curator:glyphs m))
         (else m)))

#(define (curator:markup m) (curator:str (if (markup? m) (markup->string (curator:glyphs m)) "")))

#(define (curator:key ctx)
   (or (hashq-ref curator:keys ctx)
       (let ((k curator:next-key))
         (set! curator:next-key (1+ k))
         (hashq-set! curator:keys ctx k)
         (let* ((parent (ly:context-parent ctx))
                (p (if (ly:context? parent) (curator:key parent) -1)))
           (curator:emit (format #f "{\"t\":\"ctx\",\"s\":~a,\"k\":~a,\"n\":~a,\"id\":~a,\"p\":~a}"
                                 curator:score k (curator:str (ly:context-name ctx)) (curator:str (ly:context-id ctx)) p)))
         k)))

#(define (curator:line-of ctx)
   (cond ((not (ly:context? ctx)) -1)
         ((hashq-ref curator:lines ctx) (curator:key ctx))
         (else (curator:line-of (ly:context-parent ctx)))))

#(define (curator:pitch p)
   (if (ly:pitch? p)
       (format #f "[~a,~a,~a]" (ly:pitch-octave p) (ly:pitch-notename p) (curator:str (ly:pitch-alteration p)))
       "null"))

#(define (curator:length d)
   (if (ly:duration? d) (curator:str (ly:duration->number d)) "null"))

%% How a duration is written: its log (2 a crotchet), dots and tuplet scale.
#(define (curator:shape d)
   (if (ly:duration? d)
       (format #f ",\"dl\":~a,\"dd\":~a,\"ds\":~a"
               (ly:duration-log d) (ly:duration-dot-count d) (curator:str (ly:duration-scale d)))
       ""))

#(define (curator:count n) (if (integer? n) n "null"))

%% One of the events that give the score its form, where it is: a repeat's end (where the
%% repeat starts, how many times it is played, how many times it goes back, which alternative
%% it ends: each of a repeat's that goes back has one, the last too where it does; and where it
%% is written, curator:span), a segno or
%% coda mark (its number), a D.S. or D.C. (where it goes back to, how many times, which
%% alternative it ends: a \repeat segno of none has no coda of its own), a Fine
%% (whether a repeat's last alternative is it) and a jump written as words.
#(define (curator:form context kind fields)
   (curator:safely
    (curator:emit (format #f "{\"t\":\"~a\",\"s\":~a,\"m\":~a~a}" kind curator:score
                          (curator:moment (ly:context-current-moment context)) fields))))

%% Where an event's music is written: its file, and the line and column it starts and ends at,
%% or null. A repeat's end is heard once for each context that has it (a staff's, a voice's, a
%% stanza's that follows the voice), and two parallel copies of a repeat (a \global of its own
%% in a voice, \partCombine's parts) are each heard: one repeat in another as long as it is
%% told from them by being written inside it.
#(define (curator:span ev)
   (let ((origin (ly:event-property ev 'origin #f)))
     (if (ly:input-location? origin)
         (let ((loc (ly:input-both-locations origin)))
           (if (and (>= (length loc) 5) (string? (car loc)) (and-map integer? (list-head (cdr loc) 4)))
               (format #f "[~a,~a,~a,~a,~a]" (curator:str (car loc))
                       (list-ref loc 1) (list-ref loc 2) (list-ref loc 3) (list-ref loc 4))
               "null"))
         "null")))

%% Where each percent repeat's copy starts (\repeat percent: a sign in place of its notes), by its
%% event: its sign is drawn elsewhere (two bars', between them).
#(define curator:percents (make-hash-table))

%% What each copy plays: its repeat's music numbered, where it starts said once the score is engraved
%% (its voice, "percent" with the number "id" and how long it is "len"; its contexts' numbers
%% given in the order they would be without it), and the notes and rests written in it with the numbers
%% of those it is in ("pc"), each tied on in it ("tie": a tie a copy, or what follows the last,
%% may end; the music drawn has nothing there to end it; none in music part-combined, which
%% LilyPond, unfolding it, ties as its parts' voices then fall, some and not others).
#(define curator:percent-count 0)
#(define curator:engraving #f)
#(define curator:percent-starts '())

#(define (curator:percent-start id len)
   (make-music
    'ContextSpeccedMusic 'context-type 'Bottom
    'element (make-music
              'ApplyContext
              'procedure (lambda (ctx)
                           (if (eq? (ly:context-find ctx 'Score) curator:engraving)
                               (set! curator:percent-starts
                                     (cons (list ctx (curator:moment (ly:context-current-moment ctx)) len id) curator:percent-starts)))))))

#(define (curator:mark-percents music)
   (let walk ((m music) (in '()) (tied #f) (combined #f))
     (if (ly:music? m)
         (let ((name (ly:music-property m 'name)))
           (cond
            ((eq? name 'PercentRepeatedMusic)
             ;; (music shared, #m twice, numbered once)
             (if (not (integer? (ly:music-property m 'curator-percent #f)))
                 (let ((id curator:percent-count) (body (ly:music-property m 'element)))
                   (set! curator:percent-count (1+ id))
                   (ly:music-set-property! m 'curator-percent id)
                   (walk body (cons id in) #f combined)
                   (ly:music-set-property! m 'element
                                           (make-sequential-music (list (curator:percent-start id (curator:moment (ly:music-length body))) body))))))
            (else
             (if (and (pair? in) (memq name '(NoteEvent RestEvent MultiMeasureRestMusic)))
                 (begin
                   (ly:music-set-property! m 'curator-in-percent in)
                   (if (and (eq? name 'NoteEvent) (not combined)
                            (or tied (any (lambda (a) (eq? (ly:music-property a 'name) 'TieEvent)) (ly:music-property m 'articulations))))
                       (ly:music-set-property! m 'curator-tied #t))))
             (let ((chord-tied (and (eq? name 'EventChord)
                                    (any (lambda (e) (eq? (ly:music-property e 'name) 'TieEvent)) (ly:music-property m 'elements)))))
               (walk (ly:music-property m 'element) in #f (or combined (eq? name 'PartCombineMusic)))
               (for-each (lambda (e) (walk e in chord-tied (or combined (eq? name 'PartCombineMusic)))) (ly:music-property m 'elements)))))))))

#(define (curator:in-percent ev)
   (let ((in (and ev (ly:event-property ev 'curator-in-percent #f))))
     (if (pair? in)
         (format #f ",\"pc\":[~a]~a" (string-join (map number->string in) ",") (if (ly:event-property ev 'curator-tied #f) ",\"tie\":1" ""))
         "")))

%% The order a score with repeats (\repeat volta, \repeat segno) is played in, as LilyPond unfolds
%% it (\unfoldRepeats): each of its notes and rests is numbered (curator-id, said with its note or
%% rest: "i"), and it is played unfolded before it is engraved, unseen and unheard (what it and
%% the music say, the engraving's again, left unwritten): each moment of that with the numbers of
%% those heard at it, in turn, then where it ends ("unfolded", of its run "r").
#(define curator:numbered 0)
#(define curator:runs 0)
#(define curator:heard '())

#(define (curator:number ev)
   (let ((id (and ev (ly:event-property ev 'curator-id #f))))
     (if (integer? id) (format #f ",\"i\":~a" id) "")))

#(define (Curator_unfolded context)
   (make-translator
    ((initialize translator)
     (ly:add-listener
      (lambda (ev)
        (let ((id (ly:event-property ev 'curator-id #f)))
          (if (integer? id)
              (set! curator:heard (cons (cons (ly:moment-main (ly:context-current-moment context)) id) curator:heard)))))
      (ly:context-events-below context) 'rhythmic-event))))

#(define curator:unfolding #{ \midi { \context { \Score \consists #Curator_unfolded } } #})

%% [thunk] with what LilyPond and the music say (to stdout, to stderr) thrown away (where it can be).
#(define (curator:unsaid thunk)
   (let ((null (false-if-exception (open-fdes (if (string-contains %host-type "mingw") "NUL" "/dev/null") O_WRONLY)))
         (quiet (lambda () (with-output-to-port (%make-void-port "w") (lambda () (with-error-to-port (%make-void-port "w") thunk))))))
     (if (not null)
         (quiet)
         (let ((saved (dup->fdes 1)) (saved-err (dup->fdes 2)))
           (dynamic-wind
            (lambda () (force-output (current-output-port)) (force-output (current-error-port)) (dup2 null 1) (dup2 null 2))
            quiet
            (lambda ()
              (force-output (current-output-port)) (force-output (current-error-port))
              (dup2 saved 1) (dup2 saved-err 2) (close-fdes saved) (close-fdes saved-err) (close-fdes null)))))))

%% The most times anything of [m] is played, unfolded: its repeats' counts (volta, segno), those
%% one in another multiplied. Past 32 it isn't unfolded (a repeat of 100 in one of 100, a million
%% notes, slow to unfold): its order is then Curator's own, 32 times its bars at most.
#(define (curator:most-played m)
   (let loop ((in (let ((e (ly:music-property m 'element #f)) (es (ly:music-property m 'elements '())))
                    (if (ly:music? e) (cons e es) es)))
              (most 1))
     (cond ((pair? in) (loop (cdr in) (max most (curator:most-played (car in)))))
           ((memq (ly:music-property m 'name) '(VoltaRepeatedMusic SegnoRepeatedMusic))
            (let ((n (ly:music-property m 'repeat-count 1))) (* (if (integer? n) (max 1 n) 1) most)))
           (else most))))

#(define (curator:unfold score)
   (curator:safely
    (let ((music (ly:score-music score)) (repeats #f))
      (if (ly:music? music)
          (for-some-music
           (lambda (m)
             (if (memq (ly:music-property m 'name) '(VoltaRepeatedMusic SegnoRepeatedMusic)) (set! repeats #t))
             repeats)
           music))
      (if (and repeats (<= (curator:most-played music) 32))
          (let ((run curator:runs) (copy #f))
            (set! curator:runs (1+ run))
            ;; (music shared with a score numbered before, #m in both, keeps its numbers: it is
            ;; drawn with them)
            (for-some-music
             (lambda (m)
               (if (and (memq (ly:music-property m 'name) '(NoteEvent RestEvent MultiMeasureRestMusic))
                        (not (integer? (ly:music-property m 'curator-id #f))))
                   (begin (ly:music-set-property! m 'curator-id curator:numbered)
                          (set! curator:numbered (1+ curator:numbered))))
               #f)
             music)
            ;; a copy, unfolded (the lengths it keeps are the folded music's), its \applyContext
            ;; left undone: written for the engraving's contexts, it may fail in these (where a
            ;; failure stops LilyPond, the score unengraved)
            (set! copy (ly:music-deep-copy music))
            (for-some-music
             (lambda (m)
               (ly:music-set-property! m 'length '())
               (if (eq? (ly:music-property m 'name) 'ApplyContext) (ly:music-set-property! m 'procedure (lambda (c) #f)))
               #f)
             copy)
            (set! copy (unfold-repeats '(volta segno) copy))
            (set! curator:heard '())
            (curator:unsaid (lambda () (ly:run-translator copy curator:unfolding)))
            (let loop ((heard (reverse curator:heard)) (at #f) (ids '()))
              (if (and at (or (null? heard) (not (equal? (caar heard) at))))
                  (curator:emit (format #f "{\"t\":\"unfolded\",\"r\":~a,\"m\":~a,\"i\":[~a]}" run (curator:str at)
                                        (string-join (map number->string (reverse ids)) ","))))
              (if (pair? heard)
                  (let ((same (equal? (caar heard) at)))
                    (loop (cdr heard) (caar heard) (cons (cdar heard) (if same ids '()))))))
            (set! curator:heard '())
            (curator:emit (format #f "{\"t\":\"unfolded\",\"r\":~a,\"end\":~a}" run
                                  (curator:moment (ly:music-length copy)))))))))

#(define (curator:text t)
   (curator:str (cond ((string? t) t) ((markup? t) (markup->string t)) (else ""))))

%% The number a grob was tagged with (data-c), or #f.
#(define (curator:id-of grob)
   (and (ly:grob? grob) (assq-ref (ly:grob-property grob 'output-attributes '()) 'data-c)))

#(define (curator:describe name grob ctx ev)
   (case name
     ((NoteHead TabNoteHead)
      (format #f ",\"cn\":~a,\"st\":~a,\"p\":~a,\"d\":~a,\"tr\":~a,\"drum\":~a,\"sp\":~a~a~a~a"
              (curator:str (ly:context-name ctx))
              (curator:key (ly:context-parent ctx))
              (if ev (curator:pitch (ly:event-property ev 'pitch #f)) "null")
              (if ev (curator:length (ly:event-property ev 'duration #f)) "null")
              (curator:pitch (ly:context-property ctx 'instrumentTransposition))
              (curator:str (if ev (ly:event-property ev 'drum-type "") ""))
              (let ((sp (ly:grob-property grob 'staff-position 0))) (if (number? sp) sp 0))
              (if ev (curator:shape (ly:event-property ev 'duration #f)) "")
              (curator:number ev)
              (curator:in-percent ev)))
     ((Rest MultiMeasureRest)
      (format #f ",\"st\":~a,\"d\":~a~a~a~a"
              (curator:key (ly:context-parent ctx))
              (if ev (curator:length (ly:event-property ev 'duration #f)) "null")
              (if ev (curator:shape (ly:event-property ev 'duration #f)) "")
              (curator:number ev)
              (curator:in-percent ev)))
     ((Clef)
      (format #f ",\"glyph\":~a,\"pos\":~a,\"oct\":~a"
              (curator:str (ly:context-property ctx 'clefGlyph ""))
              (ly:context-property ctx 'clefPosition 0)
              (ly:context-property ctx 'clefTransposition 0)))
     ((KeySignature)
      (format #f ",\"alts\":~a" (curator:str (ly:context-property ctx 'keyAlterations '()))))
     ((KeyCancellation) "")
     ((TimeSignature)
      (format #f ",\"sig\":~a,\"style\":~a"
              (curator:str (ly:grob-property grob 'time-signature))
              (curator:str (ly:grob-property grob 'style))))
     ((BarLine)
      (format #f ",\"glyph\":~a" (curator:str (ly:grob-property grob 'glyph ""))))
     ((MetronomeMark)
      (format #f ",\"text\":~a,\"unit\":~a,\"count\":~a"
              (if ev (curator:markup (ly:event-property ev 'text #f)) "\"\"")
              (if ev (curator:length (ly:event-property ev 'tempo-unit #f)) "null")
              (if ev (curator:str (ly:event-property ev 'metronome-count #f)) "null")))
     ((PercentRepeat DoublePercentRepeat RepeatSlash DoubleRepeatSlash)
      (let ((at (and ev (hashq-ref curator:percents ev))) (len (and ev (ly:event-property ev 'length #f))))
        (format #f ",\"from\":~a,\"len\":~a" (if (ly:moment? at) (curator:moment at) "null") (if (ly:moment? len) (curator:moment len) "null"))))
     ((DynamicText)
      (format #f ",\"text\":~a" (curator:text (if ev (ly:event-property ev 'text "") ""))))
     ;; A hairpin, or cresc. and dim. in words: louder (1) or softer (-1), to where it ends (a
     ;; span line).
     ((Hairpin DynamicTextSpanner)
      (format #f ",\"grow\":~a"
              (if (and ev (memq 'decrescendo-event (ly:event-property ev 'class '()))) -1 1)))
     ((RehearsalMark TextMark SectionLabel VoltaBracket TextScript LyricText)
      (format #f ",\"text\":~a" (curator:markup (ly:grob-property grob 'text #f))))
     ((TextSpanner)
      (let* ((bd (ly:grob-property grob 'bound-details '()))
             (left (if (pair? bd) (assq-ref bd 'left) #f))
             (txt (if (pair? left) (assq-ref left 'text) #f)))
        (if (markup? txt) (format #f ",\"text\":~a" (curator:markup txt)) #f)))
     ((InstrumentName)
      (format #f ",\"long\":~a,\"short\":~a"
              (curator:markup (ly:grob-property grob 'long-text #f))
              (curator:markup (ly:grob-property grob 'short-text #f))))
     ((StaffSymbol)
      (format #f ",\"lines\":~a,\"sp\":~a"
              (curator:str (ly:grob-property grob 'line-positions '()))
              (let ((sp (ly:grob-property grob 'staff-space 1.0))) (if (number? sp) sp 1.0))))
     ((VerticalAxisGroup)
      (format #f ",\"aff\":~a" (curator:str (ly:grob-property grob 'staff-affinity '()))))
     (else #f)))

#(define (Curator_engraver context)
   (let ((pending '()) (spanners '()) (ties '()) (first #t) (measured #f) (last-tempo #f))
     ;; A bar starting now: where in the bar it is, the bar's length, number and time.
     (define (measure now pos)
       (set! first #f)
       (set! measured (ly:moment-main now))
       (curator:emit
        (format #f "{\"t\":\"measure\",\"s\":~a,\"m\":~a,\"pos\":~a,\"len\":~a,\"bar\":~a,\"sig\":~a,\"timing\":~a}"
                curator:score (curator:moment now) (curator:moment pos)
                (curator:str (ly:context-property context 'measureLength))
                (ly:context-property context 'currentBarNumber 0)
                (curator:str (ly:context-property context 'timeSignature))
                (if (ly:context-property context 'timing #t) "true" "false"))))
     (make-engraver
      ((initialize engraver)
       (set! curator:score (1+ curator:score))
       (set! curator:engraving context)
       (set! curator:percent-starts '())
       (curator:safely (curator:key context)))
      ((start-translation-timestep engraver)
       ;; Never compress multi-measure rests (e.g. \compressMMRests / \compressEmptyMeasures):
       ;; Curator's timeline needs every bar distinct.
       (curator:safely
        (if (ly:context-property context 'skipBars #f)
            (ly:context-set-property! context 'skipBars #f))))
      ((process-music engraver)
       (curator:safely
        (if (ly:context-property context 'skipBars #f)
            (ly:context-set-property! context 'skipBars #f))
        (let ((pos (ly:context-property context 'measurePosition))
              (now (ly:context-current-moment context))
              (twpm (ly:context-property context 'tempoWholesPerMinute #f)))
          (if (and twpm (not (equal? twpm last-tempo)))
              (let ((val (cond ((ly:moment? twpm) (ly:moment-main twpm))
                               ((number? twpm) twpm)
                               (else #f))))
                (set! last-tempo twpm)
                (if (and val (> val 0) (finite? val))
                    (curator:emit (format #f "{\"t\":\"tempo\",\"s\":~a,\"m\":~a,\"wpm\":~a}"
                                          curator:score (curator:moment now) (curator:str val))))))
          ;; A bar starts where the position in the bar is 0 again (in a cadenza, timing off, it
          ;; stays where it was: there where a barline is drawn, stop-translation-timestep).
          (if (and (ly:moment? pos) (= 0 (ly:moment-grace now))
                   (or first (and (ly:context-property context 'timing #t) (equal? 0 (ly:moment-main pos)))))
              (measure now pos)))))
      (listeners
       ;; where the repeat starts (LilyPond draws no sign at the start of the piece, nor of a
       ;; repeat another starts with), so one in another is known by it
       ((volta-repeat-end-event engraver ev)
        (curator:form context "repeat"
                      (let ((from (ly:event-property ev 'repeat-body-start-moment #f)))
                        (format #f ",\"from\":~a,\"rc\":~a,\"ret\":~a,\"alt\":~a,\"span\":~a"
                                (if (ly:moment? from) (curator:moment from) "null")
                                (curator:count (ly:event-property ev 'repeat-count #f))
                                (curator:count (ly:event-property ev 'return-count #f))
                                (curator:count (ly:event-property ev 'alternative-number #f))
                                (curator:span ev)))))
       ((percent-event engraver ev) (hashq-set! curator:percents ev (ly:context-current-moment context)))
       ((double-percent-event engraver ev) (hashq-set! curator:percents ev (ly:context-current-moment context)))
       ((repeat-slash-event engraver ev) (hashq-set! curator:percents ev (ly:context-current-moment context)))
       ((segno-mark-event engraver ev)
        (curator:form context "segno" (format #f ",\"label\":~a" (curator:count (ly:event-property ev 'label #f)))))
       ((coda-mark-event engraver ev)
        (curator:form context "coda" (format #f ",\"label\":~a" (curator:count (ly:event-property ev 'label #f)))))
       ((dal-segno-event engraver ev)
        (curator:form context "ds"
                      (let ((from (ly:event-property ev 'repeat-body-start-moment #f)))
                        (format #f ",\"from\":~a,\"ret\":~a,\"alt\":~a"
                                (if (ly:moment? from) (curator:moment from) "null")
                                (curator:count (ly:event-property ev 'return-count #f))
                                (curator:count (ly:event-property ev 'alternative-number #f))))))
       ((fine-event engraver ev)
        (curator:form context "fine" (format #f ",\"folded\":~a" (if (ly:event-property ev 'fine-folded #f) "true" "false"))))
       ((ad-hoc-jump-event engraver ev)
        (curator:form context "jump" (format #f ",\"text\":~a" (curator:markup (ly:event-property ev 'text #f))))))
      (acknowledgers
       ((grob-interface engraver grob source-engraver)
        (curator:safely
         (let ((ctx (ly:translator-context source-engraver)))
           (if (eq? (grob::name grob) 'VerticalAxisGroup) (hashq-set! curator:lines ctx #t))
           (set! pending (cons (cons grob ctx) pending))))))
      ((stop-translation-timestep engraver)
       (let ((now (ly:context-current-moment context))
             (grobs (reverse pending)))
         (set! pending '())
         (for-each
          (lambda (entry)
            (curator:safely
             (let* ((grob (car entry)) (ctx (cdr entry))
                    (name (grob::name grob))
                    (id curator:next-grob)
                    (line (curator:line-of ctx))
                    (cause (ly:grob-property grob 'cause))
                    (ev (if (ly:stream-event? cause) cause #f)))
               (set! curator:next-grob (1+ id))
               (ly:grob-set-property! grob 'output-attributes
                 (append (list (cons 'data-c id) (cons 'data-g name) (cons 'data-l line))
                         (ly:grob-property grob 'output-attributes '())))
               (if (memq name '(VoltaBracket Hairpin DynamicTextSpanner TextSpanner)) (set! spanners (cons (cons id grob) spanners)))
               (if (eq? name 'Tie) (set! ties (cons grob ties)))
               (let ((extra (curator:describe name grob ctx ev)))
                 (if extra
                     (curator:emit (format #f "{\"t\":~a,\"s\":~a,\"c\":~a,\"l\":~a,\"k\":~a,\"m\":~a,\"g\":~a~a}"
                                           (curator:str name) curator:score id line (curator:key ctx)
                                           (curator:moment now) (curator:str (ly:moment-grace now)) extra)))))))
          grobs)
         ;; in a cadenza, a bar starts where a barline is drawn (not one drawn as nothing, \bar "")
         (curator:safely
          (if (and (not (ly:context-property context 'timing #t))
                   (not (equal? measured (ly:moment-main now)))
                   (any (lambda (entry)
                          (and (eq? (grob::name (car entry)) 'BarLine)
                               (not (equal? "" (ly:grob-property (car entry) 'glyph "")))))
                        grobs))
              (measure now (ly:context-property context 'measurePosition))))))
      ((finalize engraver)
       (curator:safely
        (for-each
         (lambda (start)
           (curator:emit (format #f "{\"t\":\"percent\",\"s\":~a,\"k\":~a,\"m\":~a,\"len\":~a,\"id\":~a}" curator:score
                                 (curator:key (car start)) (list-ref start 1) (list-ref start 2) (list-ref start 3))))
         (reverse curator:percent-starts))
        (set! curator:percent-starts '())
        (for-each
         (lambda (entry)
           ;; Where a bracket or hairpin ends: the moment of the column its right end is in.
           (let* ((grob (cdr entry))
                  (right (ly:spanner-bound grob RIGHT))
                  (column (and (ly:item? right) (ly:item-get-column right)))
                  (when (and (ly:grob? column) (ly:grob-property column 'when #f))))
             (curator:emit (format #f "{\"t\":\"span\",\"s\":~a,\"c\":~a,\"end\":~a}" curator:score (car entry)
                                   (if (ly:moment? when) (curator:moment when) "null")))))
         spanners)
        ;; Each tie: the note it starts at and the one it ends at.
        (for-each
         (lambda (tie)
           (let ((from (curator:id-of (ly:spanner-bound tie LEFT)))
                 (to (curator:id-of (ly:spanner-bound tie RIGHT))))
             (if (and from to)
                 (curator:emit (format #f "{\"t\":\"tie\",\"s\":~a,\"from\":~a,\"to\":~a}" curator:score from to)))))
         (reverse ties))
        (curator:emit (format #f "{\"t\":\"end\",\"s\":~a,\"m\":~a}" curator:score
                              (curator:moment (ly:context-current-moment context)))))))))

\layout {
  \context {
    \Score
    \consists #Curator_engraver
    skipBars = ##f
  }
}

%% Each score's titles (its \header's, and the file's), written as LilyPond sets a score's titles
%% (its paper's score-title, which it calls for every score it engraves, whatever a \bookpart
%% makes scoreTitleMarkup), one line a score in turn, and none drawn. Numbered in turn, not by the
%% score's own number: a score set in a markup (\markup \score) has one, but no titles.
#(define curator:titled -1)
\paper {
  #(define (score-title layout scopes)
     (set! curator:titled (1+ curator:titled))
     (curator:safely
      (let ((props (headers-property-alist-chain scopes)))
        (curator:emit
         (format #f "{\"t\":\"titles\",\"s\":~a~a}" curator:titled
                 (apply string-append
                        (map (lambda (field)
                               (let ((v (chain-assoc-get (string->symbol (string-append "header:" field)) props #f)))
                                 (if (markup? v) (format #f ",~a:~a" (curator:str field) (curator:markup v)) "")))
                             '("title" "subtitle" "composer" "arranger" "poet" "lyricist" "piece" "opus")))))))
     empty-stencil)
}

%% Each \book drawn to pages of a name of its own, whatever name or suffix the file gives it: the
%% first as LilyPond names them (<out>.svg, or <out>-1.svg… of several pages), each after it
%% <out>-curator-book<k> (LilyPond's own, <out>-1 for the second, drew its only page over the
%% first's first, <out>-1.svg). Its scores' percent repeats are numbered first, and those with
%% repeats played unfolded (curator:unfold).
%% Whether a score has a layout output-def (or none, which uses $defaultlayout), as opposed to a
%% \midi-only score block which produces no SVG page and needs neither percent-marking nor unfolding.
#(define (curator:layout-score? score)
   (and (ly:score? score)
        (let ((defs (ly:score-output-defs score)))
          (or (null? defs)
              (any (lambda (od) (eq? (ly:output-def-lookup od 'output-def-kind #f) 'layout)) defs)))))

#(define (curator:merge-headers outer inner)
   (cond ((not inner) outer)
         ((not outer) inner)
         (else
          (let ((out inner))
            (curator:safely
             (let ((merged (make-module)))
               (for-each (lambda (p) (module-define! merged (car p) (cdr p))) (ly:module->alist outer))
               (for-each (lambda (p) (module-define! merged (car p) (cdr p))) (ly:module->alist inner))
               (set! out merged)))
            out))))

#(define (curator:prepare score)
   (if (curator:layout-score? score)
       (begin
         (curator:safely (curator:mark-percents (ly:score-music score)))
         (curator:unfold score))))

%% When CURATOR_LILYPOND_SCORE names a 0-based layout-score index, only that one score is prepared
%% and engraved (skipping every other movement in a multi-score file).
#(define curator:only-score
   (let ((v (getenv "CURATOR_LILYPOND_SCORE")))
     (if v (string->number v) #f)))

#(define toplevel-book-handler
   (let ((books 0) (seen 0))
     (lambda (book)
       (if (integer? curator:only-score)
           (let ((found #f) (found-paper #f) (found-header #f))
             (define (check-scores scores paper header)
               (for-each
                (lambda (score)
                  (if (curator:layout-score? score)
                      (begin
                        (if (= seen curator:only-score)
                            (begin (set! found score) (set! found-paper paper) (set! found-header header)))
                        (set! seen (1+ seen)))))
                (reverse scores)))
             (check-scores (ly:book-scores book) (ly:book-paper book) (ly:book-header book))
             (for-each
              (lambda (part)
                (check-scores (ly:book-scores part)
                              (or (ly:book-paper part) (ly:book-paper book))
                              (curator:merge-headers (ly:book-header book) (ly:book-header part))))
              (reverse (ly:book-book-parts book)))
             (if found
                 (let ((single (ly:make-book (or found-paper (ly:parser-lookup '$defaultpaper))
                                             (or found-header (ly:book-header book))
                                             found)))
                   (curator:prepare found)
                   (ly:book-process single (ly:parser-lookup '$defaultpaper) (ly:parser-lookup '$defaultlayout)
                                    (ly:parser-output-name)))))
           (let ((name (if (= books 0)
                           (ly:parser-output-name)
                           (format #f "~a-curator-book~a" (ly:parser-output-name) books))))
             (set! books (1+ books))
             (for-each curator:prepare (reverse (ly:book-scores book)))
             (for-each (lambda (part) (for-each curator:prepare (reverse (ly:book-scores part)))) (reverse (ly:book-book-parts book)))
             (ly:book-process book (ly:parser-lookup '$defaultpaper) (ly:parser-lookup '$defaultlayout) name))))))
