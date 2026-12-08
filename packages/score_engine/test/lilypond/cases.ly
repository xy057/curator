\version "2.26.0"
% A score apiece for what LilyPondScore's reading once got wrong: cases-N.svg and cases.jsonl are
% LilyPond 2.26.0's engraving of this with Curator's settings (app/assets/lilypond/curator.ly),
% made in this folder by
%   CURATOR_LILYPOND_DATA=$PWD/cases.jsonl lilypond --loglevel=WARN -dbackend=svg -fsvg \
%     -dinclude-settings=$PWD/../../../../app/assets/lilypond/curator.ly -o cases cases.ly
%   sed -i '' "s|textedit://$PWD/|textedit:///score/|g" cases-*.svg
% (the links' folder made /score, so no path of the computer it was made on is kept).

% 1. Its page told by what is drawn on it: a ledger line's spanner, drawn first, says nothing.
\score {
  \header { piece = "Ledger" }
  \new Staff \relative c' { c4 d e f | g1 }
}

% 2. Hairpins one after another, the next starting in the bar the last stops in.
\score {
  \header { piece = "Swells" }
  \new Staff \relative c'' {
    c4\p\< d e f | g\f\> a b c | d1\p | c4\< d\! e\> f\! | c1\p\cresc | d1 | e1\f\dim | f1 | g1\p
  }
}

% 3. A hairpin never ended (its voice stops first): LilyPond throws it away.
\score {
  \header { piece = "Unterminated" }
  \new Staff \relative c'' { << { c4\p\< d e f } \\ { c,1 } >> g'1 | a1 | b1\f | c1 }
}

% 4. Marks every staff plays, from a \global each includes: written once a staff.
global = { s1 | \segnoMark \default s1 | s1 | \codaMark \default s1 | s1 \jump "D.S. al Coda" \section | \codaMark \default s1 | s1 \bar "|." }
\score {
  \header { piece = "Global" }
  << \new Staff << \global \relative c'' { c1 | d | e | f | g | a | b } >>
     \new Staff << \global \relative c' { c1 | d | e | f | g | a | b } >> >>
}

% 5. A D.S. al Coda, then another: the second's first time played as written.
\score {
  \header { piece = "Codas" }
  \new Staff \relative c' {
    c1 | \repeat segno 2 { d1 | e1 \alternative { \volta 1 { f1 } \volta 2 \volta #'() { \section } } }
    g1 | \repeat segno 2 { a1 | b1 \alternative { \volta 1 { c1 } \volta 2 \volta #'() { \section } } } d1
  }
}

% 6. A repeat in a D.S. al Coda's coda: taken.
\score {
  \header { piece = "Coda Repeat" }
  \new Staff \relative c' {
    c1 | \repeat segno 2 { d1 \alternative { \volta 1 { e1 } \volta 2 \volta #'() { \section } } } \repeat volta 2 { f1 | g1 } a1
  }
}

% 7. Segno repeats taken more than once ("D.S. 2 V."), played as \unfoldRepeats plays them: with
% alternatives the last time leaves for what follows them; with none, a coda mark in one is a mark.
\score {
  \header { piece = "Three Times" }
  \new Staff \relative c' { c1 | \repeat segno 3 { d1 | e1 } f1 }
}
\score {
  \header { piece = "Three Times, Alternatives" }
  \new Staff \relative c' { c1 | \repeat segno 3 { d1 } \alternative { \volta 1,2 { e1 } \volta 3 { f1 } } g1 }
}
\score {
  \header { piece = "Three Times, Coda Mark" }
  \new Staff \relative c' { c1 | \repeat segno 3 { d1 \codaMark \default e1 } f1 }
}

% 8. An ending for three times through, its bracket "1.–3.".
\score {
  \header { piece = "Ranges" }
  \new Staff \relative c' { c1 | \repeat volta 4 { d1 \alternative { \volta 1,2,3 { e1 } \volta 4 { f1 } } } g1 }
}

% 9. A piano's dynamics on a line of their own between its staves.
\score {
  \header { piece = "Piano Dynamics" }
  \new PianoStaff <<
    \new Staff \relative c'' { c1 | d | e | f }
    \new Dynamics { s1\p\< | s1 | s1\f\> | s1\p }
    \new Staff \relative c { \clef bass c1 | d | e | f }
  >>
}

% 10. A score set in a markup, numbered as a score but given no page or titles; the score after
% it named as its own header says.
\score {
  \header { piece = "Inner Score" }
  \new Staff { e'1^\markup \score { { g'4 a' } \layout { } } }
}
\score {
  \header { piece = "After" }
  \new Staff \relative c'' { a1 | b1 | c1 }
}

% 11. The last ending for two times through: its repeat sends back once, not again.
\score {
  \header { piece = "Last Ending Twice" }
  \new Staff \relative c' { c1 | \repeat volta 3 { d1 \alternative { \volta 1 { e1 } \volta 2,3 { f1 } } } g1 }
}

% 12. A repeat in another, both from the piece's start, where LilyPond draws no sign: the outer
% one goes back to its own start, the inner one played whole each time through.
\score {
  \header { piece = "Nested" }
  \new Staff \relative c' { \repeat volta 2 { c1 | \repeat volta 2 { d1 | e1 } f1 } g1 }
}

% 13. Repeats in one another that start or end together (or both: each staff's two), one in each
% alternative, alternatives in one another's, and one played once before a repeat starting inside a
% bar: as LilyPond unfolds them.
\score {
  \header { piece = "Same Start" }
  \new Staff \relative c' { \repeat volta 2 { \repeat volta 2 { c1 | d1 } e1 } f1 }
}

\score {
  \header { piece = "Same End" }
  \new Staff \relative c' { \repeat volta 2 { c1 | \repeat volta 2 { d1 | e1 } } f1 }
}

\score {
  \header { piece = "Same Start, Alternatives" }
  \new Staff \relative c' { \repeat volta 2 { \repeat volta 2 { c1 } d1 } \alternative { { e1 } { f1 } } g1 }
}

\score {
  \header { piece = "Alternative Repeats" }
  \new Staff \relative c' { \repeat volta 2 { c1 } \alternative { { \repeat volta 2 { d1 } } { \repeat volta 2 { e1 } } } f1 }
}

\score {
  \header { piece = "Nested Alternatives" }
  \new Staff \relative c' {
    \repeat volta 2 { c1 | \repeat volta 3 { d1 } \alternative { { e1 } { f1 } { g1 } } } \alternative { { a1 } { b1 } } c1
  }
}

\score {
  \header { piece = "Once" }
  \new Staff \relative c' { \repeat volta 1 { c1 | d1 } e1 | \repeat volta 2 { f1 } g2. \repeat volta 2 { a4 | b1 | c2. } d4 | e1 }
}

\score {
  \header { piece = "Same Bars" }
  <<
    \new Staff \relative c' { \repeat volta 2 { \repeat volta 2 { c1 | d1 } } e1 }
    \new Staff \relative c { \clef bass \repeat volta 2 { \repeat volta 2 { c1 | d1 } } e1 }
  >>
}

% 14. A repeat heard more than once that is still one: each stanza following its voice (\lyricsto,
% \addlyrics), a voice of a \global and the music in parallel, \partCombine's two parts.
\score {
  \header { piece = "Copies" }
  <<
    \new Voice = "tune" \relative c' { \repeat volta 2 { c1 | d1 } e1 }
    \new Lyrics \lyricsto "tune" { la la la }
    \new Lyrics \lyricsto "tune" { lo lo lo }
    \new Staff \new Voice << { \repeat volta 2 { s1*2 } s1 } \relative c' { \repeat volta 2 { c1 | d1 } e1 } >>
    \new Staff \partCombine \relative c'' { \repeat volta 2 { c1 | d1 } e1 } \relative c' { \repeat volta 2 { c1 | d1 } e1 }
    \new Staff { \new Voice \relative c' { \repeat volta 2 { c1 | d1 } e1 } \addlyrics { li li li } }
  >>
}

% 15. Repeats in a \repeat segno, played each time through it, and one around it, going back to
% its own start.
\score {
  \header { piece = "Volta In Segno" }
  \new Staff \relative c' { c1 | \repeat segno 2 { \repeat volta 2 { d1 } e1 } f1 }
}

\score {
  \header { piece = "Segno In Volta" }
  \new Staff \relative c' { \repeat volta 2 { c1 | \repeat segno 2 { d1 } e1 } f1 }
}

\score {
  \header { piece = "Volta Ends Segno" }
  \new Staff \relative c' { c1 \repeat segno 2 { \repeat volta 2 { d1 e1 } } f1 }
}

% 16. A repeat starting with a cadenza, at a barline, and one in a piece with no time: a bar starts
% at each barline drawn in a cadenza.
\score {
  \header { piece = "Cadenza Repeat" }
  \new Staff \relative c' { c1 \repeat volta 2 { \cadenzaOn d4 e4 f4 \cadenzaOff \bar "|" } g1 }
}

\score {
  \header { piece = "Unmetered Repeat" }
  \new Staff \relative c' { \cadenzaOn c4 d4 e4 \bar "|" \repeat volta 2 { f4 g4 a4 } b4 \bar "|." \cadenzaOff }
}

% 17. Percent repeats (a sign in place of the notes): a bar's, in a repeat, two bars', tied into.
\score {
  \header { piece = "Percent" }
  \new Staff \relative c' { \repeat volta 2 { c1 \repeat percent 2 { d1 } } \repeat percent 2 { e1 ~ e2 f2 } g1 ~ \repeat percent 2 { g1 } }
}

% 18. A repeat with alternatives of its own in an alternative: the last, and the first (MusicXML's
% endings don't nest: the inner ones are said in <identification>).
\score {
  \header { piece = "In The Last Alternative" }
  \new Staff \relative c' { \repeat volta 2 { c1 } \alternative { { d1 } { \repeat volta 2 { e1 } \alternative { { f1 } { g1 } } } } a1 }
}

\score {
  \header { piece = "In The First Alternative" }
  \new Staff \relative c' { \repeat volta 2 { c1 } \alternative { { \repeat volta 2 { d1 } \alternative { { e1 } { f1 } } } { g1 } } a1 }
}

% 19. The order a piece is played in, as LilyPond unfolds it: a repeat in a \repeat segno with a
% long first alternative, a \repeat segno three times in a repeat, one with alternatives in a
% repeat, one in a first alternative, one in another, one ending a repeat, alternatives in a
% repeat's body and at its end, repeats one in another written apart (a variable's), and pickup
% endings (two alternatives in one bar).
\score {
  \header { piece = "Segno Alternatives" }
  \new Staff \relative c' { \repeat segno 2 { \repeat volta 2 { c1 } \alternative { { d1 e1 } { f1 } } } g1 }
}

\score {
  \header { piece = "Segno Three Times In Volta" }
  \new Staff \relative c' { \repeat volta 2 { c1 \repeat segno 3 { d1 } e1 } f1 }
}

\score {
  \header { piece = "Segno Alternatives In Volta" }
  \new Staff \relative c' { \repeat volta 2 { c1 \repeat segno 2 { d1 } \alternative { { e1 } { f1 } } } g1 }
}

\score {
  \header { piece = "Segno In First Alternative" }
  \new Staff \relative c' { c1 \repeat volta 2 { d1 } \alternative { { \repeat segno 2 { e1 } f1 } { g1 } } a1 }
}

\score {
  \header { piece = "Segno In Segno" }
  \new Staff \relative c' { c1 \repeat segno 2 { d1 \repeat segno 2 { e1 } f1 } g1 }
}

\score {
  \header { piece = "Segno Ends Volta" }
  \new Staff \relative c' { \repeat volta 2 { c1 \repeat segno 2 { d1 } } e1 }
}

\score {
  \header { piece = "Alternatives In Body" }
  \new Staff \relative c' { \repeat volta 2 { c1 \alternative { \volta 1 { d1 } \volta 2 { e1 } } f1 } \alternative { { g1 } { a1 } } b1 }
}

writtenApart = \relative c' { \repeat volta 2 { c1 d1 } }
\score {
  \header { piece = "Written Apart" }
  \new Staff { \repeat volta 2 { \writtenApart } e'1 }
}

\score {
  \header { piece = "Pickup Endings" }
  \new Staff \relative c' { \partial 4 g4 | \repeat volta 2 { c4 d e f | g2. } \alternative { { g,4 } { g'4 | c,1 } } }
}

% 20. A percent repeat of voices of their own, << \\ >>'s and \partCombine's.
\score {
  \header { piece = "Percent Voices" }
  \new PianoStaff <<
    \new Staff { \repeat percent 2 { << { c''2 d''2 } \\ { e'1 } >> } f'1 }
    \new Staff { \clef bass \partCombine { \repeat percent 2 { c4 c c c } d1 } { \repeat percent 2 { e,4 e, e, e, } f,1 } }
  >>
}

% 21. Volta brackets on every staff (a Volta_engraver in each), endings in an ending too.
\score {
  \header { piece = "Brackets On Every Staff" }
  <<
    \new Staff { \repeat volta 2 { c'1 } \alternative { { d'1 } { \repeat volta 2 { e'1 } \alternative { { f'1 } { g'1 } } } } a'1 }
    \new Staff { \clef bass \repeat volta 2 { c1 } \alternative { { d1 } { \repeat volta 2 { e1 } \alternative { { f1 } { g1 } } } } a1 }
  >>
  \layout { \context { \Score \remove "Volta_engraver" } \context { \Staff \consists "Volta_engraver" } }
}

% 22. The order where playing goes back to a bar that starts with no note drawn (a spacer's, a
% chord name's) or to a note split over a barline (Completion_heads_engraver's).
\score {
  \header { piece = "Spacer At Repeat" }
  \new Staff \relative c' { c1 \repeat volta 2 { s2 d2 | e1 } \alternative { { f1 } { g1 } } a1 }
}

\score {
  \header { piece = "Spacer At Segno" }
  \new Staff \relative c' { c1 \repeat segno 2 { s2 d2 | e1 } f1 }
}

\score {
  \header { piece = "Chord Names At Repeat" }
  << \new ChordNames \chordmode { \repeat volta 2 { c1 f1 } g1 } \new Staff \relative c'' { \repeat volta 2 { s1 a1 } b1 } >>
}

\score {
  \header { piece = "Split Over Barline" }
  \new Voice \with { \remove "Note_heads_engraver" \consists "Completion_heads_engraver" \remove "Rest_engraver" \consists "Completion_rest_engraver" }
  \relative c' { \repeat volta 2 { c1. d2 } e1 }
}

% 23. A repeat with an \applyContext written for the engraving's contexts (a forced line break).
forceBreak = \applyContext #(lambda (ctx) (ly:grob-set-property! (ly:context-property ctx 'currentCommandColumn) 'line-break-permission 'force))
\score {
  \header { piece = "Context Applied" }
  \new Staff \relative c' { c1 \repeat volta 2 { d1 \forceBreak e1 } f1 }
}

% 24. Music two scores share, not copied (#sharedMusic): each played in its own order.
sharedMusic = \relative c' { c1 \repeat volta 2 { d1 } \alternative { { e1 } { f1 } } g1 }
\score {
  \header { piece = "Shared Once" }
  \new Staff { #sharedMusic }
}

\score {
  \header { piece = "Shared Twice" }
  \new Staff { \repeat volta 2 { #sharedMusic } }
}

% 25. Percent repeats' copies of what is written in them alone: of voices of their own beside a
% voice with a percent repeat of its own, beside a voice ending at the sign and one silent in
% the copy, a voice's rest and voices of their own after it, and a note tied on at its end.
\score {
  \header { piece = "Percent Beside Percent" }
  \new Staff <<
    \new Voice \relative c' { \voiceTwo \repeat percent 3 { << e1 \\ g,1 >> } f'1 }
    \new Voice \relative c'' { \voiceOne \repeat percent 3 { c2 ~ c2 } d1 }
  >>
}

\score {
  \header { piece = "Percent Beside Voices" }
  \new Staff << { \repeat percent 2 { << c''1 \\ e'1 >> } d''1 } \new Voice { \voiceThree g'1 } \new Voice { \voiceFour c'1 s1 c'1 } >>
}

\score {
  \header { piece = "Percent Of A Rest" }
  \new Staff \relative c'' { \repeat percent 2 { r4 << { c4 d e } \\ { e,2. } >> } f1 }
}

\score {
  \header { piece = "Percent Tied On" }
  \new Staff \relative c' { \repeat percent 2 { c2 d ~ } d1 }
}

% 26. LilyPond's al Fine (2.24 on), a Fine folded into the music of a repeat or a \repeat segno
% (\volta 2 \fine), where its last time through stops: a repeat's, one's of three times, a
% D.C. al Fine, a D.S. al Fine.
\score {
  \header { piece = "Volta Fine" }
  \new Staff \relative c'' { \repeat volta 2 { c1 \volta 2 \fine \volta 1 d1 } }
}

\score {
  \header { piece = "Volta Fine Three Times" }
  \new Staff \relative c'' { \repeat volta 3 { c1 \volta 3 \fine \volta 1,2 d1 } }
}

\score {
  \header { piece = "D.C. al Fine" }
  \new Staff \relative c'' { \repeat segno 2 { c1 d1 \volta 2 \fine \volta 1 { e1 f1 } } }
}

\score {
  \header { piece = "D.S. al Fine" }
  \new Staff \relative c'' { c1 \repeat segno 2 { d1 \volta 2 \fine \volta 1 e1 } \section }
}
