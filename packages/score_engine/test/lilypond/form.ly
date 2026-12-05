\version "2.26.0"
% What LilyPondScore's reading of a score's form, its hairpins, its titles and a file of several
% scores is tested on: form-1.svg, form-2.svg and form.jsonl are LilyPond 2.26.0's engraving of this
% with Curator's settings (app/assets/lilypond/curator.ly), made in this folder by
%   CURATOR_LILYPOND_DATA=$PWD/form.jsonl lilypond --loglevel=WARN -dbackend=svg -fsvg \
%     -dinclude-settings=$PWD/../../../../app/assets/lilypond/curator.ly -o form form.ly
%   sed -i '' "s|textedit://$PWD/|textedit:///score/|g" form-*.svg
% (the links' folder made /score, so no path of the computer it was made on is kept).
\header { title = "Suite" composer = \markup { J. S. Bach } }
\score {
  \header { piece = "Menuet" }
  \new Staff \with { instrumentName = "Violin" } \relative c'' {
    \time 3/4
    \repeat volta 3 { c2.\< | d2.\! }
    \repeat volta 2 { e2. \alternative { \volta 1 { f2. } \volta 2 { g2. } } }
    \repeat segno 2 {
      a2.\> | b2.\!
      \alternative { \volta 1 { c2.\cresc | d2.\! } \volta 2 \volta #'() { \section \sectionLabel "Coda" } }
    }
    e2. | f2. \bar "|."
  }
}
\score {
  \header { piece = "Trio" }
  \new Staff \with { instrumentName = "Viola" } \relative c' {
    \clef alto \time 3/4
    \repeat segno 2 { c2. | d2. \alternative { \volta 1 { e2. | f2. } \volta 2 { \fine } } }
  }
}
