/// Cura's skills: a recipe for each common kind of task, read with `read skill <name>` (the
/// system text lists them, so they are the same in every session of a build). English, for the
/// model: never translated. Each example is a call as it would be made, and the Undo test makes
/// it on the demo project: ```write <area>``` a write's data, ```run lanes``` and ```run lua```
/// code run; for code, ```file <path>``` a file whole (a package's together checked clean),
/// ```lua``` and ```lilypond``` a part of one.
library;

import 'package:score_engine/score_engine.dart';

abstract final class CuraSkills {
  /// A project's ([AppCuraHost]'s).
  static const List<CuraSkill> project = [_instruments, _lanes, _look, _video, _playerMap, _sync, _captions, _chapters, _keys, _score];

  /// Code's of [kind] (a CuraCodeKinds' name); none for another.
  static List<CuraSkill> of(CuraCodeKind kind) => switch (kind.name) {
        'extension' => const [_newExtension, _extensionError],
        'plugin' => const [_newPlugin, _pluginError],
        'lilypond' => const [_layout, _lilyPondError],
        _ => const [],
      };

  // MARK: A project's

  static const CuraSkill _instruments = (
    name: 'instruments',
    when: 'renaming, reordering, sections, name colours, two players on a staff, room between staves',
    text: r'''
The instruments area holds what the user set for each instrument, by part id (the project area lists each part's id and name). Write only what you change: a map is merged (names, sections, groupOf, spacing: give only the parts you change), a list is put whole (order, groups, condensed, pairs: give every item, those there already too).

Names: names, part id → [name, abbreviation], only the parts renamed (instruments.cura's first lines give the score's own). none gives a part its own name back.
```write instruments
names
  P2 ["Flauto 1", "Fl. 1"]
  P3 none
```

Order: order, part ids from the top. Those listed come first, in that order, then the rest in the score's order (it reads back with every part); [] is the score's order. One lane moved among the others is shorter as a lanes script: move "Oboe 1" before "Flute 1" (to top, to bottom, after "…"), and restore order.
```write instruments
order ["P17", "P18", "P19", "P20", "P21"]
```

Sections (a bracket, and barlines through each, drawn while display groupSections is true): sections, part id → a family's section ("woodwinds", "brass", "percussion", "voices", "strings") or one of the user's (any other name; its instruments next to each other in the order). A part not listed is in its family's. none, written, takes a part's entry out; for a part in no section at all, edit instruments.cura to say none for it there.
```write instruments
sections
  P1 "Flutes"
  P2 "Flutes"
  P3 "Flutes"
```
```write display
groupSections true
```

Name colours (drawn while display colorNames is true): groupOf, part id → a family's group ("woodwinds", "brass", "percussion", "keyboards", "voices", "strings", coloured by display familyColors) or the id of a group of the user's; groups, the user's groups, each an id "group-<n>", a name and a colour "#RRGGBB". A part not listed is in its family's group; none for it in instruments.cura, its name in ink.
```write instruments
groups
  -
    id "group-1"
    name "Soloists"
    color "#C8553D"
groupOf
  P2 "group-1"
  P17 "group-1"
```

Two players on one staff (one lane, while both show): condensed lists the staves shared, each "cond-<first id>-<second id>", first the one higher in the score. Two players of one instrument next to each other (Flute 1 and Flute 2) are a pair already: put their staff in condensed. Any other two single-staff parts with the same clefs, transposition and time signatures (a flute and a violin, not a flute and a clarinet in B♭) are made a pair in pairs, [first id, second id], and their staff put in condensed too. A pair the score can't make is dropped.
```write instruments
condensed ["cond-P2-P3"]
```
```write instruments
pairs [["P2", "P17"]]
condensed ["cond-P2-P17"]
```

Room between staves: spacing, lane id → [above, below], staff spaces added (−40 to 40; below 0 takes room away). A lane id is a part id, or "P1/2" for the second staff of a part split in lanes.
```write instruments
spacing
  P17 [3, 0]
```''',
  );

  static const CuraSkill _lanes = (
    name: 'lanes',
    when: 'which staves show when',
    text: r'''
A lane is an instrument (or a staff of one split, or two players condensed); it shows over regions of the piece and is hidden elsewhere. The lanes area gives them all as a script that makes them from nothing (clear, then a show a lane). Change them with run lanes: a script, a statement a line, all or nothing (check true: only its problems). read help lanes says what each statement does.

Lanes: names in quotes as the project area lists them ("Flute 1"), * for any letters ("Violin*"), "Violin"[2] the second lane of that name, several with commas, all, all except "Harp"; let winds = "Flute*", "Oboe*" names them for the statements after it.
Places: bars as the ruler numbers them (display firstBar moves them): 9-16, 5.3 (a beat), from 33, until 8, from 9.3 until 17; after from or until also @40.5 (quarter notes), start, end, mark B (a rehearsal mark). No range: the whole piece.

Show or hide over bars (show joins what it touches); only these lanes there, every other hidden (a tutti, a solo):
```run lanes
show "Flute 1", "Flute 2" 9-16
hide "Violin*" from 33
only "Oboe 1", "Viola" 17-24
```

Where each instrument plays (shown where it plays, hidden where it rests, rests of up to 2 bars bridged), then what the frame has no room for hidden: as Auto-Curate does (auto: both).
```run lanes
follow all bridge 2
fit
```

Start over; a lane's own transitions in and out (seconds), the project's back with default:
```run lanes
clear
show "Viola", "Violoncello"
transition "Horn*" 1-8 in 2 out 0.5
```

Order: move "Oboe 1" to top (to bottom, before "Flute 1", after "Flute 2"); restore order. A piano's staves as lanes of their own: split "Piano" ("Piano"/1, "Piano"/2); join "Piano".''',
  );

  static const CuraSkill _look = (
    name: 'look',
    when: 'how the score looks and moves: transitions, scrolling, bar numbers, colours, spacing',
    text: r'''
The display area: how the score looks and moves.
- transition: seconds a staff takes to come in or go (0–60), where its region sets none of its own (run lanes: transition <lanes> <ranges> in … out …).
- scrollFollow: 0 glides from beat to beat at the tempo; 1 puts each note under the playhead as it sounds; between, a blend. Not set, the user's default (display.cura's note says it).
- barNumbers: true or false. firstBar: the number the first bar counts as (0–99999): the bar numbers, the ruler and every bar a lanes script names count from it; none: the bar numbers are the score's own, and the ruler and a lanes script count from 1.
- groupSections: each section of instruments (instruments sections) bracketed as a printed score does. colorNames: each instrument's name in its group's colour (instruments groupOf and groups). familyColors: a family's colour by family: woodwinds, brass, percussion, keyboards, voices, strings.
- playheadColor. Colours are "#RRGGBB".
- motion: how the staves move, each field apart; one not given stays as it is (not set, the user's default: display.cura's note says it). Each with its range and the house style's value:
  margin, points of paper above the first staff and below the last (20–160; 36); minGap and maxGap, points between staves, least and most (4–120, 4; 4–400, 140);
  inkDelay, the share of a fade before a staff's ink shows (0–0.9; 0.1); settle, seconds to come to rest after the last barline (0–8; 2.5); endFade, seconds to fade to paper at the end (0–6; 1.5);
  slowest, the least scrolling speed between notes, a share of the mean (0.05–1; 0.25); captionFade, seconds (0–2; 0.4); captionRise, points (0–24; 4); rowLead, seconds the bar numbers' row rises ahead of the staves (0.2–4; 1.2); tempoFade, staff spaces (0–10; 2);
  curves, an equation in t from 0 to 1: glide (scrolling), fade (a staff coming and going), ink, settleCurve, endCurve, captionCurve, rowCurve, tempoCurve. "t" even, "t*t*(3-2*t)" smooth (the default), "1-(1-t)^3" easing out (settleCurve's), "t^3" easing in, "0.5-0.5*cos(pi*t)" sine.
```write display
transition 0.8
scrollFollow 0.6
```
```write display
firstBar 0
barNumbers true
```
```write display
motion
  minGap 12
  glide "1-(1-t)^3"
```
```write display
colorNames true
familyColors
  strings "#7A4E2D"
```
Room between two staves of one instrument: skill instruments (spacing). How the notes are engraved: the engraving area (help engraving: each option, its default and range).''',
  );

  static const CuraSkill _video = (
    name: 'video',
    when: "what the video shows over time: the score, the player map, both, the MIDI view",
    text: r'''
The video area is the Video tab's lane, view: what the frame shows over the performance, as stretches, each from and to in quarter notes (run lua: score.parse("33") is where bar 33 starts), its value a view, fade the seconds the change takes (0–10; 0.5 when not given; 0 a cut). Outside every stretch the frame shows the score. Stretches don't overlap: a later one cuts back those it covers. A stretch plays each time its bars do (repeats). Give the stretches whole (a list): those there already too.
Views (kind): score; map (the player map alone); split (score and map side by side: side right, left, bottom or top; size, the map's share, 0.2–0.6, 0.4); inset (the map in a corner of the score: corner bottomRight, bottomLeft, topRight or topLeft; size, its height, up to 0.5, 0.32); midi (the MIDI view). map, split and inset need a player map (skill playermap): without one the score shows.
```run lua
return {score.parse("23"), score.parse("44")}
```
```write video
lanes
  view
    kind "steps"
    stretches
      -
        from 66
        to 129
        value
          kind "split"
          side "left"
          size 0.45
        fade 1
```''',
  );

  static const CuraSkill _playerMap = (
    name: 'playermap',
    when: 'where the players sit: the player map',
    text: r'''
The player map is the stage seen from above, each section of players a group of coloured dots (seats), shown with View ▸ Show Player Map and in the video's map, split and inset views. The playermap area is map, or nothing while there is none:
- aspect: the stage's width over its height (0.25–4; 16/9 when not given).
- sections, each: name; color "#rrggbb"; label [x, y], where its name sits; size, a dot's width as a share of the stage's shorter side (0.015–0.2; 0.055); link, what its seats play: part (an id), staff (a number; not given: every staff), name (the part's name); seats, 1 to 400, each [x, y], or [x, y, link] for one that plays something else.
- plan and auto: how Smart Seating (the app's, the user's to run) seated a section. Leave them as they are; leave them out for seats placed by hand.
x and y run from 0 to 1, left to right and from the back of the stage to its front. Give sections whole (a list): those there already too.
```write playermap
map
  sections
    -
      name "Violins I"
      color "#c2461c"
      label [0.3, 0.85]
      link
        part "P17"
        name "Violin I"
      seats
        - [0.25, 0.7]
        - [0.35, 0.7]
```''',
  );

  static const CuraSkill _sync = (
    name: 'sync',
    when: 'lining the score up with the recording: anchors, lead-in, jumps',
    text: r'''
The sync area: how the score lines up with the recording.
- anchors, each [quarter, seconds]: the place in the score (quarter notes from the start) that sounds at that time of the recording. The tempo is even between two anchors and runs on before the first and after the last. [quarter, seconds, jumpTo] is a jump: the score reaches quarter at that time and goes on from jumpTo (back for a repeat, on for a cut to the coda). In the order of time, each further on in the score than where the one before went on from: one that isn't is dropped. Give them whole (a list).
- leadIn: while there are no anchors, the seconds before the first beat sounds.
- midi: a MIDI file's tempo map; while it is there the sync follows it. Leave it to the app.
The recording lines anchors up best: run lanes align (it hears the recording, matches it to the score and snaps anchors to the notes heard; slow). Write anchors yourself only for what the user says ("bar 33 is at 1:02").
```run lua
return {score.parse("33"), score.seconds(score.parse("33"))}
```
```write sync
leadIn 1.5
```
```write sync
anchors
  - [0, 1.5]
  - [96, 48.2]
```''',
  );

  static const CuraSkill _captions = (
    name: 'captions',
    when: 'text shown over the video',
    text: r'''
Captions are lines of text over the video, one at a time: the captions area, captions, each [from, to, "text"], from and to in quarter notes (run lua: score.parse("9") is where bar 9 starts), from 0 on, to after from; *italic* and **bold** in the text. Give them whole (a list), in order: one that overlaps the next ends where it begins. They show only while the project has the Captions extension on (the extensions area, enabled): asked for captions, turn it on too.
```run lua
return {score.parse("9"), score.parse("17")}
```
```write captions
captions
  - [0, 24, "Allegro con brio"]
  - [24, 48, "*dolce*"]
```
```write extensions
enabled
  captions true
```''',
  );

  static const CuraSkill _chapters = (
    name: 'chapters',
    when: "the video's chapters",
    text: r'''
Chapters name the video's sections (an export's chapters): the chapters area, chapters, each [at, "name"], at in quarter notes from the start (run lua: score.parse("17") is where bar 17 starts; score.rehearsal_marks() where the marks are), one a place, in order, names of 80 characters at most. Give them whole (a list). An export has them only while the project has the Chapters extension on (the extensions area, enabled): asked for chapters, turn it on too.
```write chapters
chapters
  - [0, "Introduction"]
  - [48, "Theme"]
  - [96, "Coda"]
```
```write extensions
enabled
  chapters true
```''',
  );

  static const CuraSkill _keys = (
    name: 'keys',
    when: 'the keys over time',
    text: r'''
The keys over time (the Tonality band over the score): the tonality area, areas, each [from, to, tonic, mode], from and to in quarter notes, the tonic as fifths from C (G 1, D 2, F -1, B♭ -2, F♯ 6, A 3), mode "major" or "minor", and after them the user's own marking in place of the key's name, if any. No key past seven sharps or flats. A later area paints over what it covers. Give them whole (a list). The band shows only while the project has the Tonality extension on (the extensions area, enabled): asked for keys shown, turn it on too.
```write tonality
areas
  - [0, 48, 0, "major"]
  - [48, 96, 1, "major"]
  - [96, 132, 3, "minor"]
```
```write extensions
enabled
  tonality true
```''',
  );

  static const CuraSkill _score = (
    name: 'score',
    when: "questions about the score: bars, places, times, repeats, rehearsal marks, parts",
    text: r'''
run lua answers questions about the score and works out what to write. It reads the score's bars, beats, times, repeats, rehearsal marks and parts (help lua lists every function), not its notes: where an instrument plays is what the lanes' follow finds. Places are quarter notes from the start; score.parse, score.format and score.bars()'s number count bars as the ruler does (from display's firstBar, 1 when it is none, whatever the score prints); score.bar_at and a mark's bar are a bar's place in score.bars() (1 the first), not its number. What a chunk returns comes back; its globals stay for the next run; cura.read(area) gives an area as Lua values.
```run lua
return {start = score.parse("33"), seconds = score.seconds(score.parse("33")), last = score.end_seconds()}
```
```run lua
local marks = {}
for _, m in ipairs(score.rehearsal_marks()) do marks[#marks + 1] = m.text .. " at bar " .. score.format(m.at, true) end
return marks
```
```run lua
local passes = {}
for _, p in ipairs(score.passes()) do passes[#passes + 1] = string.format("%g-%g: %.1f-%.1f s", p.from, p.to, p.starts, p.ends) end
return passes
```''',
  );

  // MARK: Code's

  static const CuraSkill _newExtension = (
    name: 'new-extension',
    when: 'making an extension, or wiring a socket of one',
    text: r'''
An extension is extension.json, what it is (you may change name, version, summary, author, url, keywords and api; the id is the user's); src/*.lua, its code (a new file is src/<name>.lua); and connect.json, the connector, wiring each port of a socket that Curator calls to a function of a file: a function runs only when it is wired. Read the docs before wiring a socket (find in docs, then docs/reference/sockets/<socket>: its ports, what each is given and gives back) and use only what they list.

connect.json:
- nodes, each {"id", "type" (the socket), "at": [x, y] (where the user sees it), and the socket's own settings (a lane's title…)}: ids letters, digits and _, each once; an extension has one each of project, export, band, captions, settings, images and spacers.
- wires, each ["<node>.<port>", "<file>#<function>"]: a port wired once.
- files, where each file sits: {"main.lua": [x, y]}.
A file gives the functions in the table it returns (return M), or else its global ones. What it keeps with the project is curator.data(), a table, saved after a change with curator.save("<what changed>"), one step of Undo: plain data only, a list without gaps. Places are quarter notes from the start (score.format, score.parse).

A lane of notes: the Draw tool adds one, Delete takes it out.
```file extension.json
{"format": "application/x-curator-extension", "id": "user.notes", "name": "Notes", "version": "1.0.0", "summary": "Notes on the score.", "api": 1}
```
```file connect.json
{
  "nodes": [
    {"id": "project", "type": "project", "at": [40, 40]},
    {"id": "notes", "type": "lane", "at": [40, 200], "title": "Notes"}
  ],
  "wires": [
    ["notes.items", "main.lua#items"],
    ["notes.add", "main.lua#add"],
    ["notes.remove", "main.lua#remove"]
  ],
  "files": {"main.lua": [420, 40]}
}
```
```file src/main.lua
local M = {}

local function notes()
  local data = curator.data()
  data.notes = data.notes or {}
  return data.notes
end

-- notes.items: what the lane shows.
function M.items()
  local items = {}
  for i, note in ipairs(notes()) do items[i] = {at = note.at, label = note.text} end
  return items
end

-- notes.add: the Draw tool was clicked at a place.
function M.add(at)
  table.insert(notes(), {at = at, text = score.format(at, true)})
  table.sort(notes(), function(a, b) return a.at < b.at end)
  curator.save("Add Note")
end

-- notes.remove: Delete was pressed with a note selected.
function M.remove(index)
  table.remove(notes(), index)
  curator.save("Remove Note")
end

return M
```
Then run code: it runs in the project as it stands, unsaved. "Run started nothing": the extension is off in this project, or no score is open (turning it on is the user's).''',
  );

  static const CuraSkill _extensionError = (
    name: 'fix-error',
    when: 'an error, or an extension that does nothing',
    text: r'''
Read problems first: check, what is wrong now (a file that doesn't read as Lua, a wire to a node, file or function that isn't there, a socket or port this Curator hasn't), and, after a run, what went wrong as it last ran; then log, what it printed (print, curator.log). Each says its file and line: read the lines there, and the docs of the socket or library it names.
- "attempt to index a nil value (field 'x')": a table that isn't there yet, as curator.data()'s fields are until set.
- "attempt to call a nil value": a function misspelt, or one the docs don't list.
- "'end' expected (to close 'function' at line N)": a block left open.
- "X has no function Y (wired to node.port)": the file doesn't give Y: put it in the table the file returns, or make it global.
- "The connector names X, which isn't in the extension.": a wire to a file there isn't.
- "data[3] is nil: a list saved has no gaps", "… is a function, which can't be saved": curator.save keeps plain data only.
- "'score.bars' needs a score, and none is open": check score.open() first.
- "the script ran too long and was stopped": a loop that doesn't end.
- Nothing happens: the function isn't wired (connect.json), or the extension is off in this project.
```lua
local function notes()
  local data = curator.data()
  data.notes = data.notes or {}
  return data.notes
end
```
Fix, see the problems edit gives back, run it again (run code), and read problems and log until none are left.''',
  );

  static const CuraSkill _newPlugin = (
    name: 'new-plugin',
    when: 'making a plugin, a command or an event handler',
    text: r'''
A plugin is plugin.json, what it is (you may change name, version, summary, author, url, keywords and api; the id is the user's), and src/main.lua, run once as Curator starts or as the plugin is turned on: it adds commands, listens to the app's events, and reads and changes the app's settings and the project showing. More code goes in src/<name>.lua, required from main.lua. Read the docs before using a function, event or setting (find in docs, then docs/reference/…: libraries/app, events, commands, settings, keys) and use only what they list.

A command: app.command{title, run, …}: menu, the menu it is in (File, Edit, View, MIDI, Window, Help, or one of its own; "View/Zoom" a menu inside View); key, "cmd+shift+k"; enabled and checked, functions; icon; toolbar.
An event: app.on(event, function), the events app.started, project.opened, project.saved, project.closed, project.shown, playback.started, playback.stopped and settings.
```file plugin.json
{"format": "application/x-curator-plugin", "id": "user.hello", "name": "Hello", "version": "1.0.0", "summary": "", "api": 1}
```
```file src/main.lua
-- Runs when Curator starts, and when this plugin is turned on.
app.command{
  title = "Hello",
  menu = "Plugins",
  run = function()
    ui.message("Hello from " .. curator.name)
  end,
}

-- As Curator starts, the latest project opened again, unless one is open already.
app.on("app.started", function()
  local last = app.recent()[1]
  if last and #app.tabs() == 0 then
    app.open(last)
  end
end)
```
Then run code: it keeps the plugin as it stands and starts it again, turned on. Curator's own plugins are read only: Duplicate makes a copy to change (the user's).''',
  );

  static const CuraSkill _pluginError = (
    name: 'fix-error',
    when: 'an error, or a plugin that does nothing',
    text: r'''
Read problems first: check, what is wrong now (a file that doesn't read as Lua, no src/main.lua), and, after a run, what went wrong as it last ran; then log, what it printed (print, curator.log). Each says its file and line: read the lines there, and the docs of what it names.
- "attempt to index a nil value", "attempt to call a nil value": a table or function that isn't there: misspelt, or one the docs don't list.
- "'end' expected (to close 'function' at line N)": a block left open.
- "a command needs a title", "a command needs run…", "'x' is not a key: write one as "cmd+shift+k"", "there is no icon 'x'": app.command's fields.
- "there is no event 'x'": app.on takes only the events the docs list.
- "'fn' needs a project, and none shows": check for one first (score.open(), false on Home and while a score opens; a command's enabled = function() return score.open() end), or run it from project.opened.
- "there is no setting 'x'": the settings the docs list (reference/settings).
- "the script ran too long and was stopped": a loop that doesn't end.
- Nothing happens: the plugin is off, or main.lua never reaches the app.command or app.on.
Fix, see the problems edit gives back, run it again (run code), and read problems and log until none are left.''',
  );

  static const CuraSkill _layout = (
    name: 'layout',
    when: 'the spacing, and how things are engraved',
    text: r'''
Curator engraves the score on one endless line (its curator.ly \paper), without titles, headers or page breaks, and draws it in its own ink at its own size: paper size, margins, page layout, colours and the staff size change nothing it shows. The spacing and how each thing is engraved (overrides of shape, size against the staff, direction; which staves there are) do.
Scheme you add (after # or $, anywhere, even in a string or a comment) may hold only plain values (numbers, "strings", #t, #f, 'symbols, '(1 . 2)), callbacks ly:<name>::<name>, and the words docs/scheme lists (UP, DOWN, colours and rgb-color, the *-visible words, set-global-staff-size, ly:make-moment, + - * / min max…): never #(define …). A ♯ in text is ♯ or \sharp, not #. \include names only the score's own files.
```lilypond
\layout {
  \context {
    \Score
    \override SpacingSpanner.base-shortest-duration = #(ly:make-moment 1/16)
  }
}
```
```lilypond
\override NoteHead.font-size = #-1
\override Stem.thickness = #1.5
\override DynamicText.direction = #UP
```
Each edit gives back the file's problems as written (braces, strings, comments, Scheme never closed). When the status line says Cura Verify is on, call run code to engrave and verify your edits, then read problems; otherwise ask the user to Engrave and say what to look at.''',
  );

  static const CuraSkill _lilyPondError = (
    name: 'fix-error',
    when: "LilyPond's errors and warnings",
    text: r'''
Read problems: check, the shape of each file now (a { or << never closed, a } that closes nothing, a string, comment or Scheme never ended), and LilyPond's own as the user last engraved, file:line:column (before the latest changes, when it says so). Read the lines there, and the one before.
- "unknown escaped string: \x": a command misspelt, or one docs/words/commands doesn't list.
- "syntax error, unexpected …": a note, duration or brace out of place.
- "barcheck failed": the bar's durations don't add up to its time signature.
- "not a note name": a pitch named in another language than the file's \language.
Scheme you add that isn't allowed comes back from edit with why: write it with what docs/scheme lists. When the status line says Cura Verify is on, call run code to engrave and check problems again; otherwise say what you changed and ask the user to Engrave.''',
  );
}
