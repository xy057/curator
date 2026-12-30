# Architecture

How Curator is put together, and the rules that keep it working. Read this before
changing how a score is engraved, what a project stores, or how edits are made.

## The two packages

**`packages/score_engine`** knows music and drawing, nothing about the app's UI:

| File | Job |
|---|---|
| `src/verovio_bridge.cpp` | A Verovio device context that records drawing calls (paths, glyphs, text) per staff, plus measures, onsets and clef/key/time signatures, behind a C API |
| `engraving_options.dart` | The Verovio options the user may change (Project Settings ▸ Engraving: the common ones by plain name on its Engraving tab, the Advanced tab every other; a project's over the app's, `EngravingOptions.over`) and the house style's values for them |
| `lib/src/native/bindings.dart`, `engraving.dart` | FFI bindings; `Engraver.engrave` runs Verovio on an isolate and copies everything into plain Dart data (`EngravingData`) |
| `lib/src/native/verovio.dart`, `verovio_web.dart`, `constants.dart` | Every `dart:ffi` call (engraving, font measuring), chosen by conditional import: on the web a stub that can't engrave, so the engine compiles there; the command constants without ffi |
| `frame_pixels.dart`, `lib/src/native/frame_pixels.dart`, `frame_pixels_web.dart`, `src/frame_pixels.cpp` | A drawn frame's pixels as 8-bit RGBA for a video (`FramePixels`, see *A frame is a function of time*): where the GPU keeps a frame 16 bits a channel, read back as kept and made 8-bit by the engine's library on several threads (`vb_wide_to_rgba8`), the bytes Flutter's own conversion gives; no engine's library on the web, so a stub there |
| `engraving_file.dart` | `EngravingFile`: an engraving saved and read again (a web page's score); `LoadedScore.engraved` makes a score from one with no engraver |
| `score_metadata.dart`, `score_text.dart` | What the MusicXML says: parts, staves, meters, where each part plays; the editable texts, with text edits applied before engraving |
| `text_dynamics.dart` | Dynamics another program wrote as text (`TextDynamics`), made dynamics before engraving |
| `beat_grid.dart` | Where the beats fall in every bar (see *Beats*), and `bar.beat` positions |
| `curation.dart`, `auto_curate.dart` | When each instrument is shown: one lane of regions per part |
| `lane_script.dart`, `lane_script_api.dart` | The lanes written in CuraScript (see *The lanes can be written*): a script read (`LaneScript.parse`), run or only checked over a `LaneScriptHost` (the project's lanes by name, `ScriptLane`), what is wrong with it by line (`LaneScriptProblem`), and the lanes as they are written as one (`LaneScript.write`); the language as a list (`LaneScriptApi`: its statements and words, plain Dart) |
| `cura/mcp.dart` | Cura's tools for the user's own agent over the Model Context Protocol (see *The user's own agent can take Cura's place*): a client's JSON-RPC messages answered over the projects open (`CuraMcp.handle`: initialize, ping, tools/list, tools/call, notifications/cancelled), a client's session (`CuraMcpSession`), a project as an agent reaches it (`CuraMcpProject`); no socket: the app carries the messages |
| `cura/wire.dart`, `cura/host.dart`, `cura/tools.dart`, `cura/session.dart` | Cura, the assistant (see *Cura reaches Curator through its tools alone*): its turns as the three chat formats take them (`CuraWire`: a request's body, the model's turn read back, the tokens any answer says it took, `usageOf`, never a throw), what it stands on (`CuraHost`: the areas it reads and writes, lanes, commands, macros, questions to the user), its six tools and the system text (`CuraTools`, with Lua that changes nothing), and a conversation (`CuraSession`: the loop, a plan, helpers, a stop, room made); over an editor's code (`CuraCode`, see *Cura works on code beside its editor*) edit, find, what read gives of it and `run code`; over the project's source (`CuraHost.sources`, `note`, see *Cura reaches the project's source as files*) its files, `<area>.cura`, read, found in and edited as text. The app's host is `AppCuraHost` (`cura_host.dart`) |
| `cura_data.dart` | CuraScript's data (see *A project is saved in CuraScript*): JSON's values written a field a line (`CuraData.write`: fields, `-` items, `\|` lines of text, a module under its `module <id> version <n>` heading) and read back the same (`CuraData.read`, what doesn't read said by its line); written over a file's text as it was read or written by hand (`CuraData.merge`, see *The project's file can be edited as text*), the user's text taking in what changed meanwhile (`rebase`), where a field or a module is (`lineOf`), values compared as it holds them (`same`) |
| `lane_macro.dart` | Curating without writing (see *The lanes can be written*): a macro (`LaneMacro`) is steps put together from choices (`MacroStep`: a `MacroAction`, its `MacroLanes`, its `MacroRange`, a number, where its node is) wired into a graph (`MacroWire`, `LaneMacro.wires`: what is done after what; `order`, `stages`, `grid`), written as a script for the moment (`LaneMacro.script` over a `MacroContext`: the lanes selected, the playhead, bars asked for), what keeps a step from being written (`MacroProblem`, `MacroFault`), and the app's list of them as JSON |
| `condensing.dart` | Pairs of players (Flute 1 + 2) that can share a staff, and the shared part written for each |
| `sync_map.dart` | The tempo track: anchors pinning score positions to recording times, and warps (anchors that jump); `TapPass`, one pass of tapping along |
| `score_form.dart` | The score's form (repeats, endings, D.C., D.S., To Coda, Fine): the order its bars are played in, and the MIDI warps for it |
| `daw_document.dart` | A DAW's document as Attacca sends it (see docs/daw-link.md): its musical contexts (`DawContext`: the tempo map, `secondsAt` / `quarterAt` as ARA reads it, the bar a bar number starts at, `barStart`; keys), tracks, recordings (`DawSource`) and the regions placing them in the song (`DawRegion`: song time ↔ the recording's); the tempo a region's recording plays by as a `MidiTempoMap` and where the score starts in it (`DawContext.tempoFor`); the transport (`DawTransport`) |
| `midi_tempo.dart` | A Standard MIDI File's tempo map (Set Tempo events only), and the anchors that make a `SyncMap` follow it; `MidiInScore`, where its quarters fall in the score |
| `midi_file.dart`, `midi_score.dart` | A Standard MIDI File read whole (`MidiFile`: each channel of each track's notes, the meters, keys and names; its chunks and events are the one reader the tempo map uses too), and a MIDI project's score (see *A MIDI project is its notes*): `MidiScore`, the MusicXML written for the file and the rows of notes it is drawn as, as `MidiLook` says; a score that is notation has the same rows of its own notes (`MidiScore.ofScore`, `LoadedScore.rows`) |
| `engraving_writer.dart` | `CommandWriter`: an engraving written in Dart as recorded commands (a LilyPond score's shapes, a MIDI project's rows), which everything that draws Verovio's draws |
| `scroll_map.dart` | Playback time → the score x under the pointer: beat to beat, every onset on time, or a blend; `ClippedTimeline`, part of a performance as if it were all |
| `take_splice.dart` | `TakeSplice`: a performance spliced from several recordings' syncs by their lanes, and its sound as crossfaded `SoundChunk`s |
| `spacing_plan.dart`, `staff_stack.dart` | The vertical layout and the frozen zone's key column (as wide as the shown staves need), planned per segment |
| `display_list.dart`, `frozen_zone.dart`, `score_renderer.dart` | Drawable items per staff; the clef/key/time column and braces; tile-cached drawing |
| `score_editing.dart`, `score_edit_view.dart` | The score editor's model: MusicXML held as elements and edited by position (`EditableScore`: note input, pitches, rhythms, ties, slurs, marks, lyrics, dynamics, hairpins, tempo, text (and moving them), clefs, keys, time signatures, bars and barlines, copy and paste, Undo; and as text, an element a line: `toMusicXMLText`), and its view: a few bars engraved at a time with the bars around them (`EditChunk`, drawing what starts in its own) laid end to end as one system (`EditGalley`: drawing, hit testing, x ↔ bar and beat) |
| `pdf_detect.dart`, `pdf_pages.dart`, `pdf_text.dart`, `lib/src/native/pdfium.dart`, `pdfium_web.dart` | A PDF score read (see *A PDF score is the PDF*): PDFium through `dart:ffi` on one worker isolate (`PdfPages`; the hook bundles bblanchon's build, checked by SHA-256; on the web a stub), its pages' staves, systems, braces, music start, barlines and played bars found (`PdfDetect`), instruments matched system to system by name or by look (`PdfDetect.match`); names and tempo marks read from the pages' words (`PdfText`) |
| `pdf_ai.dart` | A PDF score's pages read by an AI model (see *Read with AI*): what it is asked (`PdfAi.prompt`, about a picture of the page with each staff found numbered, `PdfAi.labels`, `PdfAiView`), its answer (`PdfAiPage.parse`: each staff's region, staves it says were missed), put on the page's ink (`PdfAi.refine`, through `PdfPages.refine`) and into the layout (`PdfAi.apply`) |
| `pdf_ai_exam.dart` | The exam a model takes before Read with AI asks it (see *A model is examined*): two pages' key and the marking (`PdfAiExam.score`, `PdfAiExamResult`) |
| `pdf_layout.dart`, `pdf_score.dart` | What an import decided (`PdfScoreLayout`: instruments with their divisi, systems with their staves, each staff's region, the system's barlines, and masks), the skeleton MusicXML written from it, and the main view's PDF: each system as PDFium draws it (`PdfScoreArt`, `PdfPartSource`), each staff's bar a rectangle of it (`PdfEngraving`) |
| `lilypond_svg.dart`, `lilypond_score.dart` | A score LilyPond engraved (see *A LilyPond score is LilyPond's engraving*): its SVG read into shapes (`LilyPath`, `LilyText`) grouped by what made them (`LilyGroup`, by the tags Curator's settings put on them), and with the data file beside it made Curator's engraving of one endless system (`LilyPondScore.read`: its `engraving`, a `musicXML` of what the score is, and point-and-click `links` from the drawing to the source, `linkAt`); a file's several scores told apart, and the one a project keeps picked (`LilyPondBook`); drawn as it is in the LilyPond editor's preview (`LilyPondDrawing`) |
| `curated_scene.dart` | `LoadedScore` (engraved, ready; what it was engraved with is an `EngraveRequest`) and `CuratedScene`: one frame is `paint(time)`; what it shows besides the score, time, curation and sync is a `SceneSettings` |
| `score_fonts.dart`, `font_files.dart`, `src/font_metrics.cpp` | The music and text fonts (`ScoreFonts`): bundled SMuFL fonts, added ones, installed text fonts; the fonts installed (read from the font folders, `FontFiles`); Verovio's metrics for them, measured with stb_truetype (`FontResources`) |
| `score_patch.dart` | Images on the score (`ScenePatch`, drawn by a `PatchArt` the app supplies) and `ScoreAxis`: score quarters ↔ engraving x |
| `spacers.dart` | Spacers (Attach Image): `VerticalSpacer`, an empty part of its own (`Spacers.write`), and `HorizontalSpacer`, a stretch of the score made wider (`Spacers.verovioOption`) |
| `score_caption.dart` | Captions (`Caption`), their markup (`captionRuns`), when each shows (`captionSpans`) and the bar they show in (`CaptionBar`) |
| `score_chapter.dart` | A video's or page's chapters (`ChapterCue`, which an extension gives) as the times a description takes (`chapterTimestamps`) and as FFmpeg reads them (`chapterMetadata`) |
| `lua.dart`, `lua/` | Lua, run in Dart (`Lua`): the language extensions are written in. Lua 5.4 as written, read into a tree and turned into Dart closures; no io, os.execute or debug; a script is stopped past a number of steps (`LuaLimit`), there and then, before what would spend past them is made where its length is known first (`..`, `string.rep`), and a string or a list made takes steps by its length, however it is made, and so do values copied (a function's `...`, what `pcall` and `xpcall` pass on and give back, a call's last values copied after the rest), a search, a comparison or a `%b` scan by what they go through, the pattern matcher by what it compares (a character with an item, about a step for every 8; a set, a step for every 64 of it gone through), what the library goes past making nothing of it (a list's nils for `next` and `pairs`, the keys before one `next` is asked out of turn, `table.concat`'s values, empty ones too, `gsub`'s replacement at each match, `table.sort`'s comparisons by `<`, a step for every 64; a builtin's call as an order or a replacement a step, as a script's function's is), `table.insert` and `table.remove` by what they shift, `utf8.len` by what it counts, and `load` by its code, a step a character, refused before it is read where too few are left (`Lua.spend`; `print`'s line too, `Lua.line`; `Lua.made` for what a host hands a script, which `ExtensionRuntime.library` charges for every function it adds), so the steps bound what a script holds too, and how long it runs. One kind of number, strings as text, no coroutines |
| `extension/package.dart` | `ExtensionPackage`: a `.cpe` (a zip: extension.json, connect.json, src/*.lua, locales/, assets/), read as it is and written back as it was, and its connector (`ConnectorGraph`: Curator's sockets as nodes, wired to functions of its files) |
| `extension/runtime.dart` | `ExtensionRuntime`: one extension running over an `ExtensionHost` (the project and app it stands on): its files as modules, its wires called (`fire`, `ask`, `invoke`), what goes wrong listed, and the `curator`, `score` and `text` libraries its Lua gets |
| `extension/api.dart` | `ExtensionApi`: every socket and function of the extension API with what it does and the level it came with; it only grows. `curator.has`, the extension editor's reference and docs are made from it |
| `extension/check.dart` | `checkExtension`: what is wrong with a package as written, found without running it (a file that doesn't read, a wire to nothing; what a later Curator may know is a warning) |
| `script.dart` | What an extension's Lua and a plugin's share: a package's files (`ScriptPackage`, `PackageFiles`: zipped and read in one place), what goes wrong (`ScriptProblem`), and one package running (`ScriptRuntime` over a `ScriptHost`: its files as modules, its calls limited, the `curator` texts and settings, `text` and `score`) |
| `plugin/package.dart` | `PluginPackage`: a `.cgp` (a zip: plugin.json, src/main.lua and the files it requires, locales/, assets/), read as it is and written back as it was |
| `plugin/runtime.dart` | `PluginRuntime`: one plugin running over a `PluginHost` (the app): main.lua run once, the commands it added (`PluginCommand`, `PluginKey`), what it changed of the app's own (`hidden`, `titles`, `keys`, `wraps`), what it listens to (`emit`); `checkPlugin` |
| `plugin/api.dart` | `PluginApi`: every function, event, command and setting of the plugin API with what it does and the level it came with; it only grows. `curator.has`, the plugin editor's reference and docs are made from it |
| `extension/lua_json.dart`, `extension/markers.dart`, `extension/values.dart` | Lua values to JSON and back (`LuaJson`); markers in time (`markerSpans`: what a markers lane draws, `score.spans`); a colour as Lua gives one (`luaColor`: "#rrggbb" or {r, g, b}) and a score's music as Lua takes it (`readScoreMusic`, `scoreMusicTable`: `score.music`) |
| `automation.dart`, `scene_view.dart` | What changes over a performance (see *What changes over a performance is automation*): a lane per `AutomationTarget`, values held over stretches (`StepLane`, `AutoStretch`) or a number through points (`CurveLane`), in a performance's time (`TimedSteps`), saved as JSON (`Automation`); what a frame shows (`SceneView`: score, map, side by side, inset, the score's notes in rows) and where each goes in it (`place`), the View lane's target (`SceneViews.target`) |
| `score_band.dart`, `key_signatures.dart` | A stretch of the band along a frame's top (`ScoreBand`: what a `band` socket gives the scene); a score's key signatures at concert pitch (`concertKeySignatures`) |
| `score_motion.dart` | How the score moves (`ScoreMotion`): every curve (`MotionCurve`, an equation in t) and length of time the scene animates with |
| `score_typography.dart` | How each kind of text and music symbol in the score looks (`ScoreTypography`: a `TextLook` per `TextKind`), the engraved kinds written into the MusicXML for Verovio, the symbols' sizes as Verovio options |
| `sounding_notes.dart` | `soundingNotes`: every pitched note of the MusicXML as it sounds (concert pitch, in score quarters), which Find Phrase and Align read; unpitched percussion too when asked (the player map's) |
| `score_dynamics.dart` | `ScoreDynamics`: how loud each part plays at a score quarter, 0–1, from its dynamics (marks held, hairpins ramped, accents a moment's), which scales the player map's swells |
| `player_map.dart` | The player map (see *A player map shows who plays*): `PlayerMap` (sections of seats on a stage, each linked to a part and maybe a staff: `PlayerLink`, `MapSection`, `MapSeat`, `SeatPlan`: how a section is seated; its JSON, the `.cpm` file, `relinked` to another score by name), the smart seatings (`PlayerMap.smart`, `SeatingPreset`), `PlayerNotes` (the score's notes as a map hears them, read once) and `PlayerPulses`: how swollen each link's players are at a time in a performance |
| `audio_alignment.dart`, `basic_pitch.dart` | Align: a recording heard by Spotify's Basic Pitch (`BasicPitch`, its network run in Dart) as which keys sound and start, a chunk at a time (`AudioNotes`, resampled to its rate), matched to the score's notes by multiscale DTW, the path thinned into anchors (`AudioAlignment.anchors`) |
| `phrase_search.dart` | Find Phrase: a melody entered (`Phrase`, `PhraseNote`) and its MusicXML for Verovio, drawn as `PhrasePicture`; every voice of the score as it sounds (`ScoreLine`); where a phrase is played (`PhraseSearch`) |
| `search.dart` | `segmentAt`: the binary search the timelines, grids and plans share |
| `musicxml_kit.dart` | What the engine's MusicXML readers and writers share: a number read (`xmlInt`, `durationOf`), an element written (`xmlElement`), a transposing part's key (`writtenFifthsOf`), and a part's bars walked in time (`MeasureCursor`: divisions, backup, forward, chords) |
| `zip_entries.dart` | `ZipEntries`: an entry of someone else's zip (a project, an .mxl), its bytes counted as they unpack and refused past a limit |

**`app/`** is the editor around it:

| File | Job |
|---|---|
| `editor_controller.dart` | The open document: score, curation, sync, names, texts; loading, Undo, project state |
| `editor/playback.dart`, `editor/lane_editing.dart`, `editor/sync_editing.dart`, `editor/image_editing.dart`, `editor/spacer_editing.dart`, `editor/caption_look.dart`, `editor/extension_editing.dart`, `editor/player_map_editing.dart`, `editor/commands.dart` | Parts of the controller: the clock and transport; the Instruments tab's tools and selection; the Audio tab's tapping and anchor selection; images on the score and spacers (Attach Image); captions (Captions); extensions that are packages (`ExtensionEditing`: their runtimes, data, lanes and selection, the band they give the scene, the score's music read for them); the player map (`PlayerMapEditing`: the project's map, the instruments it may link, its pulses from the notes read on an isolate); what the Edit menu and the keys do in the tab showing (`EditCommands`) |
| `player_map_paint.dart`, `player_map_view.dart` | The player map: drawn at a time (`PlayerMapPainter`, `MapStage`: no dart:io, so the web player draws it too); shown in the score's place (`PlayerMapPanel`, its menu `PlayerMapMenu`), `.cpm` files (`PlayerMapFiles`) and the editor (`showPlayerMapEditor`) |
| `editor/automation_editing.dart`, `video_panel.dart`, `scene_views.dart` | The Video tab: the project's automation (`AutomationEditing`: its lanes set as edits, the View lane's stretch selected, the view Draw paints, the lane in the editor's time, whether the score is in its place), its toolbar and lanes (`VideoToolbar`, `VideoLanes`); a frame drawn as the View lane has it (`paintViews`: the preview's, a video's, a page's) |
| `daw_link.dart`, `attacca_version.dart`, `daw_follow_dialog.dart`, `editor/daw_editing.dart` | Attacca (see docs/daw-link.md): its own version (`attaccaVersion`, raised only when the plug-in changes: what a DAW's Attacca is outdated against); Curator's end, a loopback server and the discovery file the plug-in reads (`DawLink`, started while Settings ▸ General ▸ DAW ▸ Listen for Attacca is on; `DawSession` a DAW connected, its documents and transport; a recording or a track's stem asked for as a file, `recording`, `stem`), the plug-ins installed from the zip the app bundles (`AttaccaPlugIns`, Settings' Install; `update` puts it in place of an older one by itself, at launch and as a DAW connects with an older one, one change at a time, and across Curators by a lock file in the plug-ins folder (`.Attacca.lock`); unpacked into `.Attacca staging` beside them, then each bundle moved into place whole (the VST3, whose version is read as what is installed, last), the one before kept there until all are: a move that fails undoes those made, and one stopped part way is put back by the next change or update (`_putBack`), so the bundles are all one version; a bundle moved to or from another volume (`VST3` a link to another disk) is copied beside its place, then renamed there (`_move`); quitting waits for it, `AttaccaPlugIns.idle`; a newer one only through Downgrade…, `confirmAttaccaDowngrade`); File ▸ Attacca (`AttaccaMenu`: how it stands, Connect Attacca… `showDawFollowDialog` (the recording by ARA), Record from DAW… `recordFromDaw` (the mix by Attacca Capturer), Capture Stems…, Settings… searching Settings for it); following a DAW while the project is open (`DawEditing`: its tempo taken again as it changes, `EditorController.followTempoMap`, one Undo step; its transport running the clock, `Playback`'s DAW clock); Attacca Capturer's in the DAW (`DawSession.capturers`, `DawLink.capturersOf`, `capture` / `cancelCapture`: the mix as the DAW plays it, the Capturer's VST3 a bundle of its own with its own connection, matched by `pid`, Curator relaying `play` / `stop` / `linked`, playing once the Capturer is `ready`; plug-in side `daw_link/src/link_capture.cpp`) |
| `editor/stem_editing.dart`, `stems_dialog.dart` | Stems (`EditState.stems`, `Stem`; the `stems` module, files in `media/stems/<id>/`): a DAW's tracks captured through Attacca, each as the song plays it over the recording followed, kept as FLAC in time with a take, with its part (found by name) for soloing later (`StemEditing.capture`, no Undo step); File ▸ Attacca ▸ Capture Stems… and Project Info ▸ Stems ▸ Edit… (`showStemCaptureDialog`, `showStemsDialog`) |
| `daw_link/` | Attacca itself, the ARA plug-in (C++: VST3 and, on macOS, Audio Unit, `make daw-link`; for Windows `make daw-link-windows`, built on a Mac with llvm-mingw): the document read after each of the DAW's edits and published (`link_document.cpp`), the line to Curator shared by every instance in the DAW (`link_client.cpp`), the regions played from the recordings read into memory, a recording written out as a WAV; what differs between the systems in one place each (`link_system.cpp`: Curator's folders, the process; `link_socket.h`: sockets; the window, `mac/link_view.mm` and `win/link_view.cpp`); `test/link_host.cpp`, the DAW in miniature that checks it on both before it is zipped |
| `controller_settings.dart` | `EditorController.takeSettings`: everything the app's settings set in the editor, in one place |
| `score_view/attach_image.dart` | Attach Image in the score view (a part of `score_view.dart`): selecting, moving, resizing and cropping an image by its handles; adding one from a file, the clipboard or a drop |
| `score_view/page_anchors.dart` | A PDF's page taking anchors in the score view (a part of `score_view.dart`, see *A PDF's page takes anchors*): ⌥-click and right-click ▸ Anchor Here on the music, the cross held under ⌥, the ticks at the frame's top |
| `image_patch.dart` | Images on the score: `ImagePatch` (where one sits, as an extension's `images.list` gives it), `PatchImage` (its file), SVG and raster drawing (animated too), the clipboard |
| `span_lane.dart` | `SpanLane`: a lane pinned under the ruler whose stretches (`SpanLaneModel`) are drawn, moved, trimmed and erased the way regions are; the Captions, Spacers, Tonality and recordings' lanes (`take_lanes.dart`) are four. One whose model `paints` (key areas) has its stretches go over each other as regions do, each in its own `color` |
| `spacer_dialogs.dart`, `spacer_lane.dart`, `score_view/spacer_handles.dart` | Attach Image's spacers: their dialogs; the Spacers lane (a `SpanLane` of the horizontal ones, with add and remove buttons); selecting, moving and resizing them in the score view |
| `assets_dialog.dart` | Attach Image's Manage assets… (toolbar): the images a project keeps, where each is used, Remove, Remove Unused |
| `extensions/extension.dart` | `CuratorExtension`, what the app knows of an extension (by id), and `Extensions`, every one there is |
| `extensions/extension_sheet.dart`, `extensions/extension_files.dart`, `extensions/extension_settings.dart` | What an extension asks the app to show: a table to edit (`ui.sheet`, `SheetHandle`) and a question (`ui.ask`); a file read or written (`ui.open_file`, `ui.save_file`, `decodeText`); its own settings (`ExtensionSettingsForm`, from its `settings` socket) |
| `extensions/bundled.dart`, `bundled_packages.dart` | `BundledExtensions`: Curator's own extensions that are packages, folders under `assets/extensions/<id>/` read as the app starts (by `BundledPackages`, which reads the plugins' too) |
| `extensions/extension_reader.dart` | Extensions run to read: `ReadingHost`, `ExtensionReaders` (what a video and a page get: chapters, the band), the band as `band` sockets give it (`bandsOf`), a project's data checked as it opens (`checkedExtensionData`) and carried to a replacing score (`carriedExtensionData`) |
| `extensions/extension_lane.dart`, `extensions/extension_form.dart` | What the app draws for an extension: its lane, by its kind (`ExtensionLane`: markers each running to the next; `ExtensionSpanLane`: a `SpanLane` of stretches, `ExtensionSpans` its model), its name with its commands as buttons (`ExtensionLaneName`), and the dialog `ui.form` asks for (texts, switches, choices) |
| `extensions/extension_docs.dart` | The docs taken out of the editor (`ExtensionDocsBar`, the head of its Reference and Help): Copy Docs (the guide and the reference as Markdown, `ExtensionApi.docs`) and Download Docs for AI… (`extensionDocsPack`: a zip of a README for a model, the docs as one file, the API as JSON from `ExtensionApi.toJson`, and Curator's own extensions as examples) |
| `extensions/extension_editor.dart`, `extensions/connector_view.dart`, `lua_language.dart` | The extension editor (`showExtensionEditor`: Project Settings ▸ Extensions ▸ New Extension, or an extension's menu ▸ Edit…; Curator's own are edited as any and run as changed while the project is open, never saved, as the sample project is: `ExtensionEditing.tryOut`, Revert in the row's menu; a video and a page use them as they came): a package's files beside its connector, the board an extension is worked on from (`ConnectorView`: no card ever over another (`_Layout.of` moves one down past those above it), a card dragged anywhere on it and kept on a grid, the empty picture dragged to move over it, Tidy Up (`tidyConnector`: two columns, each file by the ports wired to it), a wire pulled from a port's pin or a function's, a click on a wire marking it for Delete, a double click on a port showing its function or writing one first, each port's count of calls while the extension runs (`ExtensionRuntime.calls`) and what went wrong at it; read only, the cards still move, unsaved; sockets as nodes, files with their functions, a port dragged onto a function wires it, onto a file writes the function), its Lua in a `CodeView` (coloured a line at a time, `luaCode`, `luaTokens`; the API offered as it is typed, `LuaPrompts`), About and README, the reference beside it (from `ExtensionApi`, shown by `script_editor.dart`; a click writes it in) and the guide (`assets/help/extensions.md`), what is wrong listed under it (`checkExtension`, then what running it said), Run (⌘R) |
| `extensions/extension_actions.dart` | What Project Settings ▸ Extensions does with a package (`ExtensionActions`: new, from a `.cpe`, edit, duplicate, export; `ExtensionMenu`) |
| `extensions/extensions_dialog.dart` | On opening a project that uses extensions that are off: a switch for each |
| `plugins/plugins.dart` | `Plugins`, the app's plugins (Settings ▸ Plugins): which there are (Curator's own and the `.cgp` files of the app's Plugins folder), which are on (`AppSettings.pluginsOn`), those running, and what they add and change as the menus, the keys and the buttons ask (`commands`, `chords`, `keysOver`, `hides`, `titleFor`, `invoke`, `run`, `emit`); what the app gives their Lua (`app`, `project`, `ui`) over the window (`PluginWindow`); `PluginScope` |
| `plugins/bundled.dart` | `BundledPlugins`: Curator's own plugins, folders under `assets/plugins/<id>/` read as the app starts; each off until asked for, and an example in the docs |
| `plugins/plugin_actions.dart` | What Settings ▸ Plugins does with a plugin (`PluginActions`: new, from a `.cgp`, edit, duplicate, export, remove; `PluginMenu`) |
| `plugins/plugin_editor.dart` | The plugin editor (`showPluginEditor`): a package's Lua (main.lua first, and kept), About and README, the reference (`PluginApi`, with its events, commands and settings) and the guide (`assets/help/plugins.md`), what is wrong under it (`checkPlugin`, then what running it said), Run (⌘R). Both editors are a `ScriptEditorState` (`script_editor.dart`: the files, About, README, the toolbar, the reference, guide and Cura beside them (`ScriptSide`, `_ScriptSite`), what is wrong under them; `ExtensionReference`, `ScriptGuide`, `scriptOutput`), each giving what is its own: the extension's connector, the plugin's main.lua kept first, the API each shows |
| `plugins/plugin_docs.dart` | The plugin docs handed out of the editor: Copy Docs and Download Docs for AI… (`pluginDocsPack`) |
| `settings_dialog.dart` | Settings… (⌘,, the app's) and Edit ▸ Project Settings… (⇧⌘,, the open project's: each change an edit), one window laid out the same: categories, pages of items, a search |
| `key_bindings.dart`, `shortcut_settings.dart` | Settings ▸ Shortcuts (see *Every key is a KeyCommand*): every command a key gives (`KeyCommand`), its keys (`KeyChord`), those the user gave the menus' and the editor's commands (`KeyMap`, `AppSettings.keys`, over the window as `KeyMapScope`), tooltips naming a command's key as set (`keyed`); the page's control: a field taking the keys typed next (`ShortcutKeys`), or keycaps (`KeyCaps`) |
| `about_timeline.dart` | Settings ▸ About's band (`AboutTimeline`): the app icon's lanes carried on across the page with its playhead through the icon, as the timeline the icon is a look at; the rows are the icon's own (pitch and thickness from its size), the lanes the build's (`appBuild` seeds them, so each build has its score), in the theme's accent, the playhead in the first accent's blue whatever the theme (Sky's, the playback line's in a score until a project chooses its own). It plays: the lanes glide in as the page arrives and go on slowly under the playhead (one `Ticker`, the position a `ValueNotifier` the painter repaints from, nothing rebuilt), those to come fainter, each lit as it is played and for a while after, the light behind the icon rising with each that starts (all of it from where a bar is to the playhead, nothing kept, so it holds scrubbed backwards too); over the band the pointer scrubs it and the icon leans to it in perspective, a press on the icon sends it on; with Reduce motion it stands, and moves only as far as the pointer takes it |
| `licenses_dialog.dart` | Settings ▸ About ▸ Licenses (`showLicensesDialog`): every package's licences from the `LicenseRegistry` (`packageLicenses`, read once), Curator's first, the chosen one's text selectable |
| `font_settings.dart` | Project Settings ▸ Engraving: the music and text font a project is engraved in, and its caption font |
| `sections_editor.dart` | Project Settings ▸ Sections: the instruments as staves, their brackets dragged, drawn or set on a selection |
| `motion_settings.dart` | Project Settings ▸ Animation: the motion's rows (`MotionSetting.all`), a slider or a curve each, and the Custom Curve dialog; `SettingSlider`, a setting's slider set when let go, its number typed over in a `SliderValueField` (also Scroll follow's and Export's Score size) |
| `typography_settings.dart` | Project Settings ▸ Engraving ▸ Typography: a row per property of each kind of text (`TypographySetting.all`), a slider or a style each |
| `cura_host.dart`, `cura_skills.dart` | Curator as Cura reaches it in the app (`AppCuraHost`, over a tab's `EditorController`): the project in short (`project`), the lanes as a script (`lanes`, changed by `run lanes`), the project's modules as they are saved (`ProjectModules.toJson`: instruments, display, engraving, `video` (the Video tab's views, `automation`), sync, the player map, captions, chapters, tonality, texts, spacers, the MIDI view's look and extensions written, what a write leaves out taken away; stems, takes, fonts and a PDF's layout only read), each of them its source file, `<area>.cura` (`sources`; `note`: instruments.cura the score's own names by part id, engraving.cura where its options' defaults are), a write put in place by `EditorController.applyModule` (read as a project's module is, fitted to the score as an opened one is, `_fitted`, a transition left out the default, captions, chapters or tonality with nothing in them none; once no gesture lasts, what the gesture changed meanwhile kept field by field, a field both changed refused; all or nothing; what the user selected kept), nothing of the project changed while a dialog is over it (`free`: the dialog's own copy would put it back), the app's settings as plugins have them (`Plugins.settingsOf`, `setSettings`, all or nothing) and its macros (run by name, as ⌃1–9 runs one); app commands as the tab does them now (`commandOf`: only while it shows, as plugins have them, hidden or wrapped); what a prompt changes one Undo step (`begin`, `end`: `EditHistory.mark` and `join`, a full history's forgotten steps counted apart, only while every step since was Cura's, counted where it is recorded, `EditorController.countingSteps` (a zone of Cura's, its awaits in it): the user's own edits meanwhile, a drag ending while a write waits for it, an Undo, keep theirs), a call of the user's own agent's its own step apart from a prompt's (`beginCall`, `endCall`: its own mark, never ending a prompt, whose question it would let go; its steps counted apart, `_callSteps`, as `CuraMcp` makes each call in a zone of its own, `CuraHost.inCall`, `calling`, so that neither joins the other's), since one may come while a prompt is still under way as the switch turns; Stop counted, not a flag put back as the next begins (`stop`, `_stoppedSince`: what a lanes script or macro hearing the recording asks as it ends is whether a stop came since it began, so that what begins after doesn't start again what was stopped); and what the user selected, said in a few lines with a prompt (`curaSelection`: regions by lane and beats, lanes, anchors, a tempo change, a recording's region, a view, an image, a spacer); the project's file as code beside it (`ScriptCode`, `project.cura`: there, read, changed and applied only while the Script panel is open, `ScriptSite`, why it isn't said while the panel is closed, `missing`; find in no one file searches it alone, not the `<area>.cura` files it holds, `holdsSources`); Cura's skills, `CuraSkills` (a project's; each code kind's, `CuraSkills.of`) |
| `cura_bar.dart` | Cura in a tab (Edit ▸ Cura…, `\` (a key with no ⌘, as Delete's: greyed out while a field has the keyboard, which types it), the button at the right end of the timeline's bar in every tab, `BarItem.cura`, lit while the bar shows or Cura works; all of it gone while AI is hidden, `ApiCommand.ai`): a tab's conversation (`CuraRun`, a `CuraChat`, made with the page, `CuraRun.of`: the session made at the first prompt with Settings ▸ Cura as it is then, and again at the next after they change, said in a line; a client of its own a prompt, `AiClient.post`, closed as it ends or is stopped; what is selected (`curaSelection`) sent with the prompt as `[selected]`; Cura's calls counted, `AiUsage.called`), run in the background: the bar closes (Esc) and the run goes on, a question back (`ask`) opening it on the tab showing, or as its tab shows again (the keyboard given to it, not under a dialog), a run ended with the bar closed said under the tab (Show opens it; gone after 10 s), quitting (`QuitGuards`) and closing the tab (`_close`) asking first while it runs, its project shown first where no dialog is over it and named (`confirmStopCura`: Stop Cura and Close “…”?, Stop Cura on “…” and Quit?), the run going on until the tab goes (Save?'s Cancel after it keeping both) and stopped as it does, a quit's once it asks nothing more (`QuitGuards.then`). The bar (`CuraBar`, over the editor, one at a time, closed as its tab stops showing; drawn through the page's `CuraBarPortal`, an `OverlayPortal`, so a dialog opened over the tab draws over it: an `OverlayEntry` of its own would be put back over every route as the Navigator rearranges): slim (Cura's icon, the prompt, ↩ sending (from the prompt: on a button in the bar it presses the button) and ⇧↩ a new line but while a character is composed, Stop while it runs, the commands being typed under it, the latest line under it, "With the selection" while something is), or opened out to the conversation (the prompts, the model's words as Markdown, each call a line, the plan in place of the one before, a helper's report indented, how a run ended short, what went wrong; New Conversation), Cura's question above the prompt with its choices as buttons; no model chosen, a line saying where and Settings… |
| `cura_chat.dart`, `cura_code.dart` | A conversation with Cura apart from what shows it (`CuraChat`: the draft, the lines, the question, send, stop, clear, the quit guard, the commands typed, `submit`, `typing`, `pick`; `CuraLines`, `curaLineView`, `CuraQuestionView`, `CuraPromptField`, `CuraCommandList`; the user's prompts and Cura's question on `curaWash`: the accent's wash, in the dark the text's colour at 7% over what is under them, as the wash there is the work area's, darker than the panels Cura is drawn on), and Cura beside a code editor (see *Cura works on code beside its editor*): `CuraCodeRun` over `AppCodeHost`, kept by `CuraCodeRuns`, what an editor attaches (`CodeSite`), each kind (`CuraCodeKinds`), the panel (`CuraPanel`), how a change lands (`putText`, `CuraCodeController`) |
| `cura_prefs.dart` | What the user keeps for Cura across conversations and projects (see *Cura remembers what the user asks it to*, *The prompt takes commands*): memory's notes (`CuraNote`, `CuraNotes`: read tidy, a line each, ids unique) and their own commands (`CuraCommand`, `CuraCommands`: names that may be theirs, read tidy, a prompt's command, `of`, its prompt filled, `expand`, those a name being typed begins, `matching`) |
| `ai_usage.dart` | What remote AI took, since the last Reset (`AiUsage.shared`, Settings ▸ Cura ▸ Statistics): every request asking a model, told by `AiClient.onUse` (`add`), by what asked (`AiFeature`) and by model (its provider's name as it was then), and Cura's calls by tool and what on (`called`, a `CuraUse`); 64 models and 128 of Cura's at most, the least used going; kept as JSON in the preferences (`aiUsage`), apart from `AppSettings`, whose listeners are the whole app's: saved two seconds after a change and as the app quits (`flush`); what of it doesn't read is left out |
| `remote_ai.dart` | `RemoteAi.hidden`: Hide AI features as it was at launch, for the whole app (see `ai_providers.dart`'s row); `RemoteAi.ownAgent`, Settings ▸ Cura ▸ Bring your own agent as it is now, and `harness`, whether Cura's own is offered (see *The user's own agent can take Cura's place*) |
| `cura_mcp.dart` | The MCP server the user's own agent reaches (`CuraMcpServer`: made by main(), attached to the window's tabs, listening as the settings say; MCP's Streamable HTTP on 127.0.0.1, the token in the address or as a bearer's, sessions, `state` for Settings) |
| `ai_providers.dart`, `ai_settings.dart` | Settings ▸ Remote AI Provider: AI services reached over the internet and their credentials (`AiProvider`, kept as JSON in `AppSettings.aiProviders`; five built in: OpenAI, Anthropic, OpenRouter, Gemini, DeepSeek), `AiClient` (model lists and a one-word Test in the OpenAI, Anthropic and Gemini formats; redirects not followed, so a key stays with its server; what goes wrong is an `AiError` that never repeats the key, and says what of the settings it is about where it is about one (`AiError.setting`: the key, unsendable or refused (401, 403, Gemini's 400 API_KEY_INVALID), or the custom header, the model's or the provider's, that put another in its place; the base URL, no web address, a redirect, or no server at one typed (at a provider's own, a computer offline or a connection dropped is none of the settings); the base URL and path, a 404 not naming the model at an address typed; the model, a 404 naming it, or any asking it at a provider's own format, base URL and path (a trailing slash no matter); the provider's or the model's custom headers or body) and where that is (`whereFor`: "Check OpenAI’s API key in Settings ▸ Remote AI Provider."), which Read with AI and the exam say; a server is reached within half a minute and its answer ended past 32 MB), and the page: providers at the left (by name, each On or Off), the chosen one's key, base URL, path and models at the right. What is known of a model (`AiModelInfo`: whether it reads images, whether it reasons, its context size, each null while nothing says) is kept with it (`AiProvider.details`, only for models it has) and shown by its ID (icons, 128K); Fetch fills it in from what the provider's list says (`AiClient.infoIn`: Anthropic's capabilities and max_input_tokens, Gemini's inputTokenLimit and thinking, OpenRouter's architecture, reasoning and context_length, and the context fields of other servers of OpenAI's format; OpenAI's and DeepSeek's lists say nothing but IDs, Gemini's nothing of images), and Edit Model (the model's gear, or a click on it) sets it by hand (`byHand`, which a later Fetch leaves) or fetches it for that model alone. Nothing yet asks what a model can do: it is kept for what comes. Advanced (under the path, and in Edit Model) holds custom headers ("Name: value" lines, `AiClient.headersIn`) and a custom body (a JSON object, `AiClient.bodyIn`), kept as typed and each saying under it what of it isn't right: a provider's go with every request to it (the model list and Test too: a gateway's own key), a model's with the requests asking it, after the provider's; a header named again replaces the one before (a custom Authorization, the key's), and a body is merged into the one the app makes (an object in both merged, a null taking its name out, anything else in place of what was there), so `max_tokens`, `temperature` or a provider's routing can be set. A model of one turned on is asked about pictures (`AiClient.ask`, ended by `close`) by the PDF import's Read with AI, the one picked in Settings ▸ General ▸ AI for PDF import (`AppSettings.pdfAiModel`, `AiModels`). Settings ▸ General ▸ Hide AI features (`AppSettings.hideAi`) is read once, at launch (`aiHidden`): hidden, the import is opened with no model and no way to choose one (no Read with AI), General drops AI for PDF import, and Settings has no page of remote AI (`_Category.remoteAi`: not in the sidebar or the search); a change says Restart to apply (`aiRestartPending`). It is `RemoteAi.hidden` for the run (`remote_ai.dart`, set by main, no dart:io: the web player's code may read it), and `AiClient` refuses every request while it is, before a key is read or a socket opened, whatever asked. Every `AiClient` says what asks (`AiFeature`: Cura, the PDF import's Read with AI, its exam, Settings' Test), and each answer to a request asking a model is told to `AiClient.onUse` with the tokens it says it took (`CuraWire.usageOf`, the provider's format's): counted where requests leave, so nothing that asks can forget to; a cut-off answer counted (billed), a model list and a refusal not. It hides remote AI only: AI run on this computer (local AI: Align's Basic Pitch, bundled, and what Settings ▸ Download Hub downloads, local AI having no page of its own) is never hidden |
| `condensing_editor.dart` | Project Settings ▸ Condensing ▸ Add a pair (the page itself, a switch per pair, is in `settings_dialog.dart`) |
| `score_replacement.dart` | Project Settings ▸ Project Info ▸ Score ▸ Replace… (another score file or PDF), or Edit… done (the score editor's, a PDF's import again): a project carried over to the new score file (`ScoreSwap`), and what differs between them |
| `score_editor.dart` | Project Settings ▸ Project Info ▸ Score ▸ Edit…: the score editor (`showScoreEditor`), laid out and keyed as Dorico's Write mode in galley view, and its MusicXML view (the toolbar's MusicXML toggle: the score as text in a `CodeView`) |
| `musicxml_language.dart`, `musicxml_schema.dart` | MusicXML as the MusicXML view reads it: each line coloured as it is drawn (`musicXmlCode`, `musicXmlTokens`), its elements folded (`MusicXmlFolds`), what is offered as it is typed (`MusicXmlPrompts`, from the MusicXML 4.0 schema's names, which Tools/make_musicxml_schema.py writes into musicxml_schema.dart), where a part's bar is in the text (`MusicXmlLines`) |
| `pdf_import.dart`, `pdf_ocr.dart` | Opening a PDF, Project Settings ▸ Project Info ▸ Score ▸ Edit… for one and Replace… with one: the import (`showPdfImport`) in five steps, each one's actions on the toolbar (see *The import goes in steps*), a page at a time with what was found drawn over it, each staff's region (a box edited as an image on a canvas: clicked, it is selected; its corners and sides dragged, it is resized; dragged inside, it is moved; Draw Region drags out a new one), every system's music start and end and barlines (the start's and the barlines' by handles above the system, the end's below it; a double click adds a barline), masks and staves' instruments dragged, drawn or picked, the instruments listed (each dragged by its handle to its place, a double click renaming it; blank lanes among them) and edited (renamed or made from a staff's chip, a double click renaming); a bar's changes inserted (right click, or the panel's Insert), each a tag on the page; `pdf_import_changes.dart` holds their dialogs; `pdf_import_ai.dart` reads the pages with AI (`PdfAiReader`) and gives a model the exam (`PdfAiExamRun`); `pdf_ai_model_dialog.dart` chooses the model, by its exam |
| `lilypond.dart`, `lilypond_dialog.dart` | LilyPond (see *A LilyPond score is LilyPond's engraving*): this computer's official build (`LilyPond.package`), downloaded from Settings ▸ Download Hub (`LilyPondInstaller`), a score's files (`LilySource`: its main file and those it includes, `LilySource.read`), engraving it with Curator's settings in the score's text font (`LilyPond.engrave`, giving a `LilyPondRun`: the SVG, a page a score, the data file and LilyPond's problems where they are, `LilyProblem`; its scores, `LilyPondRun.book`); a score written for an older LilyPond updated by convert-ly (`LilyPond.olderIn`, `LilyPond.convert`); the dialog that engraves, asking for LilyPond from the Download Hub where it isn't here (`engraveWithLilyPond`; `ensureLilyPond` asks only), Which Score? (`chooseLilyPondScore`), and LilyPond's errors (`showLilyPondErrors`) |
| `code_view.dart` | What the code editors share (the LilyPond editor's, the score editor's MusicXML): the code in re_editor (`CodeView`), each line coloured by its controller as it is drawn (`lilyPondCode`, `musicXmlCode`; not re_highlight, see *The MusicXML view*), folded as its language says, what can be typed offered as it is (`CodePromptList`), Find and Replace (`CodeFindBar`), and what is wrong with it listed under it (`CodeProblemList`) |
| `lilypond_editor.dart`, `lilypond_language.dart`, `lilypond_cura.dart` | The LilyPond editor (`showLilyPondEditor`: Project Info ▸ Score ▸ Edit… of a LilyPond project, File ▸ New LilyPond Score…, Edit… where LilyPond's errors stop an import): the code in a `CodeView` with the score's files beside it, Find and Replace, Engrave (⌘R), Update Syntax, the file's scores above the code, and what LilyPond made drawn under the code (a click on a note goes to where it is written; the caret's line marks its notes), LilyPond's problems listed under it; LilyPond coloured a line at a time as it is drawn, its Scheme too, each line from where the one above left off (`lilyPondCode`, `lilyPondTokens`, kept for each line by `LineStates`; `lilyPondTheme`), what is offered as it is typed (`LilyPondPrompts`) and ⌘/'s comments (`lilyPondComments`); Cura's panel at its right, what it adds guarded (`curaLilyPondGuard`), its docs (`curaLilyPondDocs`) |
| `project_state.dart`, `edit_history.dart` | What a project stores: its edits (`EditState`, also Undo's snapshots), image files, view, modules it can't read (`ForeignModule`) and its file's text as it was read or applied (`ProjectState.text`); Undo and Redo |
| `project_modules.dart`, `project_archive.dart`, `legacy_project.dart` | How it is saved (see docs/project-format.md): one module per part of it (`ProjectModules`, each typed, validated and versioned), the zip layout projects and settings files share (`ProjectArchive`: `write`, the file in CuraScript, written over the text it was read as; `text`, the file as a save would write it now; `load`, every layout a Curator has written, 1 to 3), and dealing out a file saved before modules (formats 1–26) to the modules |
| `project_file.dart`, `project_document.dart`, `project_watch.dart` | The `.ccs` format; the document around it (path, dirty state, autosave, read again when it changes on disk: see *A project changed on disk is read again in place*); its file watched (`ProjectWatch`) and told apart (`FileMark`) |
| `settings_file.dart` | The `.ccf` format: a project's score-wide settings, for other projects (Project Settings ▸ Export… / Import…) |
| `audio_track.dart`, `audio_format.dart`, `media_converter.dart`, `media_formats.dart` | Playback (SoLoud; every take's recording held, a voice per `PlayChunk`), the waveform and onsets, the recording heard for Align on several isolates (`AudioTrack.notes`), converting to FLAC; `MediaFormats` lists what is accepted (a file apart: the web player reads projects, and the converter's dart:ffi doesn't compile for the web) |
| `video_export.dart`, `export_dialog.dart` | Video export: frames drawn as the View lane has them (`paintViews`) sent to FFmpeg as raw RGBA (its stdin, or on macOS a `FrameSocket`), out as a `VideoCodec` (MP4 H.264 / HEVC, MOV ProRes, WebM VP9, a PNG sequence); the dialog: a large still over a trimmer of the piece (bars dragged by their handles or typed, the still scrubbed; `VideoExport.barStarts`, `musicEnd`), a sidebar of Video (format, size: 480p to 2160p, frame rate: 30–120 or typed, 1 to 240, `VideoFormat.parseRate`) and Picture (ratio, paper, transparent, score size); while it writes, the still shows each frame as drawn (`write`'s `onFrame`), never drawing the scene again at its own size: the renderer keeps tiles for one pixel ratio, and switching drops them all |
| `video_frame.dart` | `VideoRatio`, and `VideoFrame`: where a video's frame sits in a view (the preview's, the web player's) |
| `web_page.dart`, `web_export.dart`, `web_export_dialog.dart`, `web_guide.dart` | File ▸ Export to Web…: what a page is (`WebPage`, its `page.json`; `WebChoice`, a viewer's choice and whether it is theirs), writing one (`WebExport`), trying it here (`WebPreview`, the folder served on the loopback address to requests naming `localhost` only, so a site rebinding its name here gets nothing; byte ranges, 416 past the end), the dialog and its guide to publishing |
| `web_player/*.dart`, `web/`, `tool/pack_web_player.dart` | The web player, the app package built for the web from `web_player/main.dart` (`make web-player`): the page read (`LoadedPage`), played (`PlayingPage`: what is heard, where it is and what shows, no widget; `PageAudio`: an `<audio>`, `HtmlAudio`, or a clock alone), drawn (`PagePlayer`), and what its plugins ask and add (`PageApi`; `plugin_host.dart`, the browser's side of it, and `web/plugin_host.js`) |
| `web_plugins.dart`, `web_plugin_docs.dart`, `assets/web_plugins/`, `../web_plugins/` | Web plugins (see *A page's plugins are TypeScript*): those the app keeps and which go into a page (`WebPlugins`, `BundledWebPlugins`), their docs as a folder (`webPluginDocsPack`); Curator's own, each a folder as a `.cwp` holds it, beside the API's types (`curator-web.d.ts`); the host's TypeScript and what builds it (`web_plugins/host.ts`, `build.ts`: `make web-plugins`) |
| `phrase_search_window.dart` | Edit ▸ Find Phrase… (⌘F): the window that enters a phrase and lists where it is played |
| `project_tabs.dart` | The tabs along the window's top while a project is open (`ProjectTabs`): Home, then each project by name, a dot for unsaved changes; past the window's width they scroll, a mouse wheel's turn too |
| `scratch_space.dart` | Where temporary files go (see *Scratch files*) |
| `app_folders.dart`, `downloader.dart` | Where files the app keeps go (see *Kept files and downloads*); fetching one over https, from an address or a Git Xet repository on Hugging Face (`Downloader`, `XetSource`) |
| `file_names.dart`, `latest.dart` | A path's file name and stem (`fileNameOf`, `stemOf`); overlapping work where the latest call wins (`Latest`, `Turn`) |
| `updater.dart` | Settings ▸ About: `appVersion` (major.minor.build), `appBuild`, `appRelease` (major.minor.`appReleasePatch`), `appCommit`, the newest GitHub release on the update channel (`UpdateChannel`: the releases, or pre-releases too), what its description says is new, its download into Downloads |
| `update_dialog.dart` | The update window (`showUpdateDialog`; About's Update… and the launch notice's): a release's version, its notes, Download, then how far that has got; `updateHelp`, where the updates stand in a line |
| `markdown_text.dart` | Markdown as a release's description has it, in the app's text (`MarkdownText`; `parseMarkdown`, `parseInline`): headings, lists, quotes, code, links (http and https only) |
| `app_menus.dart` | The menu bar (native on macOS): File (New Project, ⌘N: a blank one-staff score as an unsaved project, `blankMusicXml`; New LilyPond Score…; Export Video…, Export to Web…, also the toolbar's Export menu); Edit (Project Settings… then Settings… at its foot, on macOS too); View (Hide / Show Preview and Timeline, one of them always shown; Maximize Preview / Timeline, the other at its smallest; Show Player Map / Show Score, and for a score with notes Show MIDI View / Show Score); MIDI, only while a MIDI project shows, or a score in its MIDI view (`MidiMenu`; see *A MIDI project is its notes*); Window on macOS, Help elsewhere. Edit's items are greyed out with nothing to do, and while a text field or a dialog has the keyboard, since on macOS a key Flutter leaves unhandled goes on to the menu; under a dialog Open, Open Recent, Close and Show Next / Previous Tab are too (the dialog belongs to the tab showing: ⌘W would otherwise close the project under it) |
| `l10n/l10n.dart`, `l10n/po.dart` | The interface's language (`AppLanguage`, Settings ▸ General ▸ Language) and its translations, gettext files in `assets/l10n` keyed by the English and read as the app starts (see *Interface text*, docs/translating.md) |
| `timeline_panel.dart`, `instrument_lanes/*.dart`, `instruments_toolbar.dart` | The Instruments tab: the lanes, in parts (where things are, lanes moved by their names, the pointer among regions, a lane's name and ⋯ menu, the painter); the tab's tools (the lanes' tools, what is selected, its menus) |
| `project_text_view.dart`, `curascript_language.dart`, `editor/text_editing.dart` | The Instruments tab's Script (`ProjectTextView`, in the lanes' place while `LaneEditing.scripting`): the project's whole file, `project.cura`, as a save would write it now (`TextEditing.now`), coloured a line at a time (`curaScriptTokens`); what is wrong listed under it by line as it is typed (`TextEditing.check`); Apply (⌘R) putting what the user changed into the project (`TextEditing.apply`), Revert; what is left unapplied kept as the panel closes and asked about before quitting or closing (`TextEditing.unapplied`); Cura reaching it while it shows (`ScriptSite`), ⌘\ opening the tab's bar (see *The project's file can be edited as text*) |
| `macros.dart` | Macros: the dialog that puts them together without code (`showMacrosDialog`, Edit ▸ Macros…: the list, the chosen one's icon, name and pin, its steps as nodes on a canvas, wired by dragging, `_Graph`; Run on the project under it), the Instruments bar's menu of them (`MacrosMenu`, `BarItem.macros`), what runs one (`playMacro`, `macroAction`: asks for its bars first when it asks, says what is wrong by step), and what a toolbar draws a macro's own button from (`MacrosScope`, `macroIcon`) |
| `toolbar_layout.dart`, `toolbar_strip.dart`, `custom_bar.dart`, `toolbar_customize.dart`, `panel_bar.dart` | The toolbars as the user has them (the editor's, and the timeline's in each of its tabs: `BarKind`): what each can hold and where each item is (`BarItem`, `ToolbarLayout`: on the bar, in the menu at its end, or left to add), the row that keeps the items it has no room for out of sight (`ToolbarStrip`), a toolbar drawn from its layout (`CustomBar`, its items a `BarItems`), View ▸ Customize Toolbar…'s panel (`ToolbarCustomizer`), and the timeline's bar (`PanelBar`, `PanelItems`); see *The toolbars are the user's* |
| `main.dart`, `*_panel.dart`, `score_view.dart`, `editor_toolbar.dart`, … | The UI |

## Rules

**A frame is a function of time.** `CuratedScene.paint(time)` draws everything from the
curation, the sync and the time alone; nothing accumulates between frames. That is what lets
the preview scrub freely, and what video export reuses: frame *i* is `renderFrame(i / fps)`,
the same painting offscreen. `VideoExport` works on its own scene and copies of the curation
and sync; what else the scene shows is a `SceneSettings` (`EditorController.sceneSettings`), which
`VideoExport.of` takes whole, so something new the scene shows goes in it;
the decoded images it shares are held (`ImageEditing.hold`) until it is disposed, since the
menu bar can close the project under the export dialog.
A video is the whole piece unless the dialog's From bar / To bar say otherwise
(`VideoExport.showBars`, never saved), and then it is made as if the score were only those
bars: the export's scene follows a `ClippedTimeline`, the performance with its passes cut from
where the first bar first sounds to where the last next ends after that (a repeat's first
time). Times stay the performance's; everything that reads the passes takes the cut for the
score's ends, so the scroll comes to rest after the last bar and the frame fades to paper
(`CuratedScene.endOf`), and a lane shown at the first bar is shown from the start, with no
transition under way there. The music either side is still engraved, so the frame shows it.
Bar 1 starts at time 0 and the last bar runs to the end, so all the bars are exactly the whole
video. Frames are `renderFrame(start + i / fps)`; the sound is read from the start (`-ss`,
fading in over 10 ms) and fades out over the settle after the last bar (a settle of 0 cuts it,
over the same 10 ms).
The end is a function of time too: after the final barline the score eases to rest over
`ScoreMotion.settle` seconds (its last bars stay on screen), and the frame fades to paper over the
last `ScoreMotion.endFade` seconds before `paint`'s `end` (the playback's duration: the piece's
`CuratedScene.endOf`, or the recording if longer), in the preview as in a video.
A video has any ratio (`VideoRatio`: a preset or one typed, 1:4 to 4:1, chosen in the
toolbar); its size
(`VideoResolution`, "1080p") is its short side in pixels. It is laid out like a preview
`VideoFormat.layoutShortSide` (540) points on its short side (`VideoFormat.layoutOf`) at
`shortSide / 540` pixels a point, so every size frames the score the same way, and a tall
video draws it as big as a wide one, with room for more staves. The editor's preview is always
that frame: `ScoreView` letterboxes `AppSettings.videoFormat`'s aspect ratio, laid out the same
way and scaled to fit (`VideoFrame.fit`), so the window's size never changes what the score
shows (a web page set to its window fills it, `VideoFrame.fill`). Hit tests go through `VideoFrame.toLayout`.
What a video is written as is a `VideoCodec` (Export's Format, `AppSettings.videoCodec`): its
FFmpeg encoders best first (the dialog asks FFmpeg which it has, `VideoEncoder.probeAll`, and greys
out the rest): FFmpeg's own and its libraries, alike everywhere; for H.264 and HEVC the platform's
own (VideoToolbox, Media Foundation) last, for builds without them, its container and sound. A PNG sequence is a folder of numbered frames without
sound, written as `<name>.part` and renamed; an existing folder is replaced only if it holds
nothing but frames of that name (`VideoEncoder.onlyFrames`; `.DS_Store`, `Thumbs.db` and the like aside), never anything else; one that gains other files while it is written keeps them, and the frames go beside it ("Take 2", `write` returns where). Sizes run 480p
to 2160p (4K, `VideoResolution.uhd2160`; no 8K), 1 to 240 frames a second (`VideoFormat.maxFps`): at
4:1, 2160p is 8640 × 2160, which FFmpeg's own encoders and its libraries write at 240 (libx264,
libx265, ProRes, VP9, PNG; VideoToolbox too) and a GPU draws (16384 pixels a side). OpenH264 stops
at 9,437,184 pixels (3840 × 2160 fits; 2160p wider than about 2:1 doesn't), so a frame past that
goes to the next encoder FFmpeg has that writes it (`VideoEncoder.choose`, `takes`: VideoToolbox,
in an FFmpeg without libx264); Media Foundation may refuse the widest, which FFmpeg's error then says.
A transparent video (`AppSettings.videoTransparent`, only where `VideoCodec.alpha`:
ProRes 4444, VP9 with alpha, RGBA PNG) is drawn on paper of alpha 0 (`VideoFormat.paperColor`),
the paper choosing the ink. The renderer can't hide the music under the names by painting paper
over it then, so on see-through paper the music goes on a layer of its own and that part is cut
out (`dstOut`); the ending fades the whole frame out on a layer instead of painting paper on it.
Its frames are read back as `rawStraightRgba` (Flutter's `rawRgba` is premultiplied, FFmpeg's
`rgba` straight); the dialog's still shows it on a checkerboard toned like the paper.
An opaque frame is read back as the GPU keeps it where that is 16 bits a channel (macOS: 64 bits
a pixel, 10 of each 16 used, `rawUnmodified`) and made 8-bit by the engine's library on up to 8
threads (`FramePixels`, `vb_wide_to_rgba8`): Flutter's `rawRgba` makes it 8-bit on one, which was
three quarters of an export's time (15 ms of a 2160p frame's 20; read as kept 5.5 ms, made 8-bit
under 1). How a kept value becomes a byte is asked of Flutter, once a run (`FramePixels.wide`: a
picture of every value of red, green, blue and all three, read both ways, a table for each colour;
a value beyond the screen's range is the nearest byte), so FFmpeg is sent the bytes `rawRgba` gives
whatever the engine's rounding. Where frames aren't kept so (other platforms, the tests' renderer),
or the answer isn't a table, there is none and frames are read as before; a transparent video's
too (its alpha, and unpremultiplying). The frames are made 8-bit into one list (`write`'s `rgba`),
each written to FFmpeg (`flush`) before the next is made.
On macOS FFmpeg reads the frames from a Unix socket, not its stdin (`FrameSocket`, `-i unix:…`,
`-nostdin`): Dart writes a pipe 64 KB at a time, a turn of the event loop each (2.6 GB a second,
13 ms of a 2160p frame), a socket asked to hold 1 MB three or four times as fast. The socket is in
a folder of its own in the system's temporary one (a socket's path is 103 bytes at most), listened
on before FFmpeg starts and taken up as it opens its input (`accept`: if FFmpeg quits first, its
exit code and last lines say why, as when a write fails), closed and deleted when the video is
written, fails or is cancelled. Frames go to stdin as before on other systems, with an FFmpeg
that has no `unix` input (`VideoEncoder.readsSockets`), or when no socket is to be had. The bytes
sent and every argument but the input's name are the same, so the file is (H.264 and ProRes
compared whole). With both, on an M5 Pro at 60 frames a second: H.264 375 frames a second at
1080p and 105 at 2160p (they were 187 and 50), ProRes 240 and 75 (174 and 46), a PNG sequence
290 and 99 (159 and 48); HEVC and VP9 are as fast as their encoders (155 and 41, 92 and 35).

**A web page is a frame of time too** (File ▸ Export to Web…, `WebExport`). A browser has no
engraver, so the page shows the score as the app engraved it: a folder, put on any web server as
it is, holds the web player (`index.html` and its files: the app package built for the web from
`lib/web_player/main.dart`, which `make web-player` builds and `tool/pack_web_player.dart` zips
into `assets/web_player/player.zip`, an asset the app bundles; not in git; less the fonts a page never
draws, Sky's and the desktop's icons, its font manifest naming only what is there, and the assets
only the desktop reads: Attacca, the AI exam, the app's icon, the help, the plugins, LilyPond's
settings, the licence of the desktop's sound engine and the web plugins, a page carrying its own of
those it has) and `score/`: `page.json`
(`WebPage`), `engraving.bin` (`EngravingFile`), `project.ccs` (the project's modules, stored, not
deflated: `ZipEntries` inflates with dart:io, which a page hasn't got) and `audio/<n>.m4a`. The
project there is `EditorController.pageState`: every setting the app supplies made the project's
(`exportedSettings`), the syncs as anchors (a MIDI tempo map's made into them, `syncsAsAnchors`), and
what the score is engraved with exactly as it was (`WebPage.requestOf` must give `score.request`, or
the export stops), so `LoadedScore.engraved` rebuilds the same score and the player's scene draws the
editor's frames pixel for pixel. Each way to hear it (`WebRecording`: the performance, and with two
recordings or more each one whole, `EditorController.performedCopy(take:)`) is a `VideoExport` whose
sound alone is written (`writeSound`, mixed and faded as a video's), cut to the page's bars as a video
is (`ClippedTimeline.bars`). The engine compiles for the web because every `dart:ffi` call is in
`native/verovio.dart`, which the web swaps for a stub by conditional import; `dart:io` compiles there,
so code reaching it (a file read) must just never run on a page. SVGs are sized before they go (a page
can't measure one on an isolate). For each thing a viewer could choose (the recording, speed with the
pitch kept, captions, bar numbers, the view with a player map, each instrument as curated, always or
never), the export sets what
they see first and whether they may change it (`WebChoice.open`); with none open the page is a player
only. The page loads its files beside it (no `<base>`), so it plays from any folder of a server, not
from a file opened directly. Written as `<name>.part`, then moved in: a folder there already takes
it only if it holds an earlier page (`score/page.json`), and then only the entries the export writes
are replaced, so what a user keeps beside them (a GitHub Pages repository's `.git`, a `CNAME`) stays.
Whatever goes wrong is a `VideoExportException` saying why (`WebExport.write` does all its work on
the disk inside one `try`: a folder that can't be read, leftovers that can't be cleared), and the
dialog shows any failure, so it is never left on Writing…, which can't be closed. The guide's
terminal command names the folder in single quotes (`shellQuoted`): a `$` or a quote in its name is
the shell's in double ones.
**A page's plugins are TypeScript** (docs/web-plugin-api.md). A web plugin changes the pages the
export writes, as a plugin (a `.cgp`) changes the app: it adds buttons to the transport, rows to
Options, keys and elements of its own over or beside the score, and follows and moves what plays.
It runs in a browser, so it is JavaScript there: a `.cwp` (`WebPluginPackage`, the engine's) holds
`main.js`, one ES module, built from its `src/main.ts` by whoever wrote it, with `plugin.json`
(the settings the exporter sets among it, `WebPluginSetting`), `locales/` and `assets/`. The app
runs none of it. It keeps them (`WebPlugins`: Curator's own, bundled, and those added from a file,
in the app's Web Plugins folder), Export to Web's Plugins ticks which go into a page
(`AppSettings.webPluginsOn`) and sets each (`webPluginSettings`), and the export puts what a page
runs of each (`pageFiles`: no source) in `score/plugins/<id>/` and lists it in `page.json`
(`WebPagePlugin`, with its settings).

The API is declared once, for TypeScript: `assets/web_plugins/curator-web.d.ts` (its `Curator`:
`playback`, `view`, `score`, `ui`, `on`, `storage`, `tr`). Two halves do it. The player answers
by name: `PageApi.call(method, args)` over the `PlayingPage`, everything in and out JSON, with
times in seconds from the start of what is heard (`PlayingPage.now`) and lists from 0; and it
tells what happens through one function (`PlayingPage.listener`: play, pause, seek, the time
each frame, the bar and the chapter as they change, a click on the score, which a plugin may
keep from playing). Both are plain Dart, asked with no browser. The host
(`web_plugins/host.ts`, built into `web/plugin_host.js`, which the player imports only when a
page lists plugins: `startPagePlugins`) makes each plugin its own `Curator` of that: it loads
their modules in the page's order, calls each one's default export, translates the texts they
hand over from their `locales/`, keeps what they keep in the viewer's local storage (apart for
each page and plugin), and never lets one stop the page: a function that throws is written to
the console with the plugin's name, and one that fails to start has what it added taken away.
The player draws in one canvas, so what a plugin adds to its interface (a button, an option, a
key) is described to it and drawn by it (`PageApi.buttons`, `options`, `keys`; a plugin's key is
asked before the player's own); elements of the plugin's own are the browser's, in a layer over
the canvas: an overlay kept over the frame (`PlayingPage.frame`, told as it is laid out; hidden
while Options is open, which the canvas draws under it) or a dock, for which the player leaves
room at an edge (`PageApi.insets`). A page's address is its own (`ui_web.urlStrategy = null`):
what follows `#` is a plugin's to read, not a screen of Flutter's.

Nothing but the bundled examples' and the host's TypeScript needs a TypeScript compiler, and the
app's build needs none: `make web-plugins` (bun, then TypeScript's own check) writes
`web/plugin_host.js` and each `assets/web_plugins/<id>/main.js`, which are in git, and writes down
what they were built from (`web_plugins/sources.sha256`); `in_step_test` fails once a source or
a built file is anything else, as it does when `docs/web-plugin-api.md` (`make web-plugin-docs`:
the guide, `assets/help/web-plugins.md`, then the types whole) is behind, or an icon or an event
the types name isn't one the host and the player know. The API only grows (`WebPluginApi.level`).

A page is the GPL'd player passed on, so it carries Curator's licence (`LICENSE.txt`, packed into the
player) and where the source of the build that wrote it is (`SOURCE.txt`, `WebExport.source`: the
commit, or the version's tag), beside Flutter's `assets/NOTICES` and the fonts' licences; installed
fonts it carries (`WebExport.installedFonts`) are named in the dialog, theirs to allow publishing.
The app's own licence window (Settings ▸ About ▸ Licenses) also has what pub can't list: Curator's
own, the GPL every copy must carry (`app/assets/LICENSE.txt`, the repository's LICENSE, which
in_step_test keeps the same), the bundled fonts' licences and those of the libraries shipped
compiled, Verovio and PDFium, each with the libraries built into it (`bundledLicenses` in
main.dart; `packages/score_engine/assets/licenses/`, written by Tools/make_licenses.py, to run
again when either is updated), what flutter_soloud builds in beside its own licence, which pub
lists (`app/assets/licenses/flutter_soloud.txt`, shown under its name: SoLoud, libogg, libvorbis,
libopus and libFLAC, whose BSD licences ask for their notice with the program, PFFFT, Signalsmith
Stretch and Linear; their texts as the pinned version and the Xiph.Org repositories have them, to
write again when SOLOUD_VERSION changes), and Basic Pitch's, Align's model
(`app/assets/basic_pitch/LICENSE.txt`, its NOTICE and licence as the release has them). A page has
none of them, so the player is packed without them.

**Beats come from `BeatGrid`, never "a quarter note".** Compound meters beat in dotted notes
(6/8 has two beats), additive ones in their groups (2+2+3/8 has three), upbeats count back
from the barline. Snapping, tapping, the tempo lane and every
`12.2` position (`BeatGrid.format` / `parse`) go through it.
So does Go to: a click on the toolbar's time or bar.beat (or ⌘G) types where to go,
a bar (`12`, `12.2`: where it first sounds) or a time (`1:10.5`, `1:02:03`), read by
`Playback.goTo`. Closing it hands the keyboard back to what had it, or the window's
shortcuts would stop (focus falls to the route's scope, above them).

**Align sets the anchors by ear** (the Audio tab's Align, first of the sync's tools: a filled button
with its name while the sync has no anchors, then an icon among the others; `SyncEditing.align`, one Undo step replacing the anchors there, its three steps a script's and a macro's too: see *The lanes can be written*; at once when a recording is added to
a score with no anchors yet, unless Settings ▸ General ▸ Align added recordings is off). The recording is heard by
Spotify's Basic Pitch (the ICASSP 2022 model, Apache 2.0; `app/assets/basic_pitch`, its weights written
from the release's ONNX export by Tools/make_basic_pitch_weights.py): about 86 times a second, how likely
each of the piano's 88 keys is to be sounding, and to be starting, whatever plays it. `BasicPitch` runs its
network in Dart, four floats at a time (`Float32x4`; each convolution sums eight output planes in
registers), its frames the release's to about 1e-5, a window allocating nothing. A recording is heard in
chunks of about 16.5 s (`AudioNotes`), each from only the samples about it: resampled to 22,050 Hz
(windowed sinc) and run as 2-second windows a whole number of frames apart, each keeping the frames away
from its edges (the release's windows drift half a percent, 12 s over 40 minutes), two frames made one
(about 43.1 a second: the notes' mean, the onsets' most) with the samples' mean square beside them. So the
chunks are heard at once, on isolates as many as half the cores, each taking the next two as it is free
(some cores are slower) and reading their samples itself through flutter_soloud's binding into a buffer of
our own (its `readSamplesFromFile` never frees the one it reads into), each a frame's channels mixed to one
(patched: see flutter_soloud below): 36 minutes in about 20 s on an M5 Pro, and cached on `AudioTrack`
(`_cachedNotes`) so re-aligning after editing warps reuses them at once. The active musical span is
found from sustained Basic Pitch peak-to-mean tonality (`_activeBounds`) with a −80 dB opening floor and
−50 dB trailing floor, separating quiet *ppp* passages from silence and broadband noise (applause). The
score is laid out as played, its passes the warps set by hand, else the score's form's
(`ScoreForm.passes`), leading and trailing score rests trimmed for alignment (`_scoreRestTrim`) and
extrapolated from the adjacent tempo, and made into the same frames (`_scoreFrames`) by fractional note
overlap and linearly split onsets (a tie's carrying on not one; none beyond the piano's keys). Global
pitch offsets within ±6 semitones (such as Baroque A=415 Hz) are detected from key-histogram correlation
and confirmed by coarse DTW cost (`_detectShift`). Multiscale dynamic time warping (`_Warping`,
Manhattan-normalized steps `(1,1)`, `(2,1)`, `(1,2)`, with `(1,0)` and `(0,1)` fallbacks, plus
`minSkip` soft open-begin to pass pre-roll or tuning tones) matches them with zero-phase triangular
onset smoothing (`_onsets`), solved coarse first and refined in a 24-frame band around the coarser path.
Each non-final note-attack barline is refined within ±45 ms using matched Basic Pitch onset prominence
and parabolic sub-frame interpolation (`_refineBarlines`), then top-down Douglas–Peucker breakpoint
selection (`tolerance` 30 ms) and tridiagonal weighted least-squares refitting (`_fitPasses`) place
anchors at tempo corners; a pass's end is a warp to the next. With Snap to notes (`_snapped`) each
non-final anchor whose score barline has a non-tied note attack moves onto a waveform onset heard within
50 ms (PDF scores with no note starts snap all non-final anchors as before). Measured across the test
suite (each bar's error excluding the final barline: mean / 90th percentile / max, plus end error):
the demo's recording, 35 / 80 / 112 ms (end −463 ms) → 34 / 74 / 115 ms (end −10 ms), and with 8 s
applause before and 10 s after, 211 / 61 / 8000 ms (end +19 s) → 37 / 74 / 108 ms (end −161 ms); with a
4 s A440 tuning tone before bar 1, 138 / 63 / 4521 ms → 32 / 76 / 114 ms (end −3 ms); with a −45 dB
*ppp* opening, 735 / 300 / 9985 ms → 36 / 74 / 213 ms; transposed −1 / +2 semitones, 526 / 947 / 1885
and 1452 / 2025 / 6322 → 14 / 16 / 58 and 11 / 15 / 48 ms; 50→150 BPM subito jump, 31 / 59 / 83 →
11 / 12 / 45 ms; mid-piece 4 s fermata, max 227 → 37 ms; leading rest + ties, 183 / 36 / 2390 →
12 / 14 / 14 ms; and the 36-minute 25-repeat run, p90 25 → 15 ms with 215 → 131 anchors.

**The scroll follows the beats, the notes, or a blend.** `ScrollMap.follow` (Project
Settings ▸ Display ▸ Scrolling, `EditState.scrollFollow`, an Undo step saved with the project; a project
without its own takes `AppSettings.scrollFollow`, 0.4 until Save as default; copied into video export) runs
from 0, beats, to 1, notes. At 0 (as before 0.2) every beat of the time signature is under the
pointer as it sounds and a monotone cubic (Fritsch–Carlson) glides between them. At 1 every
onset the engraving records (a note or rest starting in any staff) is; engraved spacing grows
far more slowly than duration, so the speed changes even at one tempo: slow through long
notes, quicker through runs, and quick across room no note owns (a barline, a key change).
Between onsets only the speed is free, and it is the curve with the least acceleration
relative to its speed (a natural spline weighted by 1 / speed², `_Curve._tangentsOf`), held
above a quarter of each stretch's mean speed so the score never stalls or runs back. In
between, x is the weighted mean of the two curves: both put every beat on time and never run
back, so the blend does too. A bar with no onsets (a PDF's, a MIDI file's rows) also has where the timeline is pinned
in it among both curves' points (`ScoreTimeline.pinsIn`; see *A PDF's page takes anchors*). The anchors are read when the map is built; changing `follow`
(`withFollow`) reuses them, and each curve is solved once, when first used.

**How the score moves is the project's** (Project Settings ▸ Animation, `EditState.motion`, an Undo
step saved as `state.motion` from format 20; a project without its own takes `AppSettings.motion`,
the house style until Save as default; `CuratedScene.motion`, in `SceneSettings`). A `ScoreMotion`
holds every curve and length the scene animates with, and where the staves stand: the paper above the
first staff and below the last (`margin`, the bar numbers' row inside it) and the least and most between
staves (`minGap`, `maxGap`: `StaffStack.layout` shares the free height out between them; the least
holds even if the staves then run past the frame, and a most below it is the least; the staves are
centred, so the margin tells only while the share is between the two), points in the frame, as the plan's
key; an instrument's own room above and below (a lane's ⋯ ▸ Spacing…, `EditState.spacing`, staff
spaces, negative takes some away, saved in `instruments` from its version 2; `CuratedScene.instrumentSpacing`)
is added to its ink's reach, so the shared gaps make way for it; the staves' glide (`SpacingPlan` and
`KeyColumnPlan`'s blend) and fade (`Curation.visibilityIn`'s ramp, then the ink after `inkDelay`,
`ScoreMotion.inkFor`); the scroll's settle and slowest speed (`ScrollMap.withMotion`: a new slowest
speed solves the notes' curves again, a new settle only re-ends them); the ending's fade
(`CuratedScene.endOf(timeline, motion)`, so playback's duration and a clipped video's end follow);
captions' fade and rise; the bar numbers' row lead and the tempo's cross-fade. Each curve is a
`MotionCurve`: an equation in `t` (presets by name, or the user's own), parsed once into a Dart
closure and cached, scaled so it always runs from 0 to 1; between them it may overshoot by up to 1 (a glide
goes past and back), while opacities are held inside. It is checked at 1024 points (undefined or
further out: refused, saying where); between them a value undefined is the straight line's, and one
further out is held at the limit, so no frame can be NaN. The settle leaves at the speed it arrived
when its curve starts at a slope of 1 or more (`startSlope`). The staff transition's length stays a
region's property (Display), and the interface's own motion stays the app's (Reduce motion).

**How the score's texts look is the project's** (Project Settings ▸ Engraving ▸ Typography, `EditState.typography`,
an Undo step saved as `state.typography` from format 21; a project without its own takes
`AppSettings.typography`, the house style until Save as default). A `ScoreTypography` holds a `TextLook`
per `TextKind`: a size (a share of the house size), a face (`TextFace`: Regular, Italic, Bold, Bold
Italic, or for engraved kinds As written, the file's own), letter spacing in ems and, for drawn kinds,
an opacity. The fonts themselves stay on the Engraving page. Two sorts of text, kept apart:
- **Drawn** by the scene (names, bar numbers, the tempo at the left, captions): `CuratedScene.typography`,
  in `SceneSettings`; a change only redraws (the renderer's names, the bar numbers' and tempo's
  paragraphs, the caption bar made again; a caption's size changes the room the staves leave).
- **Engraved** by Verovio (tempo marks, expressions, rehearsal marks (drawn in the bar numbers' row while it is on), lyrics): `EngraveRequest.typography`,
  compared by `engravesLike`, so only these engrave again. `ScoreTypography.applyTo` (in
  `PreparedScore.prepare`, after dynamics typed as text, before condensing copies them) writes a face as
  MusicXML's `font-style` / `font-weight`, and a size and letter spacing as the patched importer's own
  attributes, `curated-score-size` (percent) and `curated-score-tracking` (MEI virtual units: ems × the
  engraving's text size, `lyricSize`, × the size), which become a `rend`'s or `syl`'s typography. Verovio
  lays the text out with them, so the music makes room; tempo and expression are told apart as Verovio
  tells them (a metronome mark or `<sound tempo>`). A file's own `font-size` (points) is still ignored.
  The letter spacing reaches the drawing through `VBCommand.letterSpacing`.
- **Music symbols**, every glyph Verovio sets in the music font: clefs, key and time signatures,
  noteheads, flags, rests (and a multi-bar rest's number), accidentals, articulations, dynamics,
  ornaments (and a trill's wavy line), fermatas, breath marks and caesuras, tremolos (and their number),
  arpeggios, glissandos (wavy), tuplet numbers, pedal and octave marks, bar repeats (and their count),
  repeat dots, tablature (fret numbers, lute rhythm signs; the tab clef is a clef), segno and coda; with
  augmentation dots (drawn as circles). Every music-font draw in Verovio's views is one of these, but
  for notation MusicXML can't bring in (neumes, mensural, clusters, a serpent barline) and the
  braces and brackets, stretched to their staves.
  Stems, beams, ledger lines and staff lines are lines, set by the Engraving page's thicknesses. `TextKind.isSymbol`, the page's Music
  symbols group: a size alone, the font having one face and its glyphs set one by one.
  `ScoreTypography.verovioOptions` passes each changed size as the patched Verovio's own option
  (`curatedDynamScale`…, `TextKind.verovioScale`), which scales the staff size its draw functions use
  (`CuratedSize`; fingering's and chord symbols' point size), so the layout follows: Verovio lays out by
  the boxes drawing makes. Noteheads are sized in `Doc`'s glyph metrics too (`CuratedGlyphSize`), so
  stems, dots, ledger lines and accidentals keep to them; their lines and spaces stay the staff's, so
a notehead goes no bigger than its staff space (`TextKind.maxSize`, 100%): bigger, a chord's thirds
  run into each other and heads rise into what is set above the staff.
- **Fingering and chord symbols** are text Verovio builds itself (`TextKind.optioned`): size, face and
  letter spacing go as the patched Verovio's options (`curatedFingScale` / `…Face` / `…Tracking`, the
  same for `Harm`), applied to the text's font in `DrawFing` / `DrawHarm`; a chord's accidentals, in
  the music font, follow its size. Two placements the patch adds so big ones keep
  clear: an accidental moves left of its note's articulations, and a caesura sits midway between the
  notes or rests either side. The frozen zone draws its clef, key and time signature at the same sizes
  (`FrozenZone(typography:)`, its columns widening with them).

**The metronome clicks the beats as they sound** (C, or the toolbar's button by Play; an aid
for aligning the tempo, `Playback.metronome`: neither saved, an edit, nor in a video). Each frame
while playing, the beat sounding (`BeatGrid.beatAt`, per pass, so a repeat clicks again) clicks
once if it began since the last frame's time: a late frame still clicks, a seek into a beat
doesn't. The bar's first beat is higher. The clicks are WAVs made in memory
(`AudioEngine.clickWav`) and play through SoLoud beside the recording, at full speed whatever
the playback's. An engine that couldn't start (no output device) is not kept as failed: the next
recording starts it again (`AudioEngine._ensureInitialized`), and the clicks are made again once
it has.

**A place in the score can sound more than once.** A warp is an anchor that jumps: the
score arrives at `quarter` and, at that same moment, goes on from `jumpTo` (back for a
repeat, on to a coda). The performance is then a list of `ScoreTimeline.passes`, stretches
played straight through. A time is always at one place (`quarterAtSeconds`), but a place
sounds once per pass that plays it, so asking when something sounds takes a pass:
`secondsAtQuarter(q, pass: k)`, or `spans` / `timesOf` for every time. The scroll map has a
curve per pass, a lane's fades are per pass (joined across a warp while still shown), and the
timeline draws bars and regions per pass. Inside, `SyncMap` works on the performed position,
which a warp doesn't interrupt, so the tempo runs on through a jump. Changing a jump moves
the anchors after it (up to the next warp) with it, keeping their times (`SyncMap.setJump`).
Anchors are kept in time order, each arriving further on than the one before went on from.

**A score can have several recordings** (takes: `EditState.takes`), a lane each at the top of the
Audio tab (`TakeLanes`, `SpanLane`s edited with the lanes' tools, as the instruments' are). A take's
regions say where it is heard, one at a time: a region drawn or moved in one lane is taken out of the
others (`EditState.withTakeRegions`); where no lane has one, nothing is heard and the time goes on
at the tempo of the take heard last. Each take has its own sync: the focus's is the state's own
(`anchors`, `leadIn`, `midi`, so everything that reads the sync, tapping, Align and a MIDI tempo map
included, works on it unchanged; its `Take` holds blanks), each other's is in its `Take`. What plays
is `TakeSplice` (score_engine): the form's passes cut at the regions' edges, each piece timed by
the take heard in it (the same time over as the performance plays it, or its last pass to play it),
(a pass of no length, a warp at the very start, has no piece: it is over as the next begins),
and the sound as `SoundChunk`s, a run one take plays straight on, ramped in and out over the edge's
crossfade (its region's transition, else `EditState.crossfade`, 0.3 s) centred on it (`gainAt`).
`EditorController.timeline` is that splice with two takes or more; the Audio tab edits a sync only
with one, or with a take picked (a click on its lane’s name, `EditorController.editSyncOf`): it
becomes the focus (`EditState.focusing`) and is heard whole in its own time, the playhead carried
to the same place in the score (`ScoreTimelinePasses.carriedTo`). `AudioEngine.setChunks` plays a
voice per chunk, faded with SoLoud's `fadeVolume`/`scheduleStop`, started again only when the
chunks changed (so tapping along doesn't restart it); the clock follows a voice not fading. Video
export mixes the same chunks with FFmpeg (`atrim`, `afade`, `adelay`, `amix`), or seeks the one
file covering it all. Adding, removing, picking and the focus are no Undo steps, yet Undo keeps
each take's edits: they are made to every state Undo keeps alike (`_everywhere`,
`EditHistory.rewrite`), so a state never holds one take's anchors as another's; lane edits, the
crossfade and renaming are steps. `AudioEngine` holds every take's recording at once, decoded in
memory while together they stay within 2 GB (`AudioEngine.memoryBudget`), read from disk as they
play past it. The file a recording was added from (not a video's: its soundtrack is taken out into
the scratch space) is linked in the track's scratch folder as it is read (`AudioEngine.linked`: a
hard link, a second name of the same file, taking no room): played from there where it plays as it
is (a WAV, a FLAC, an MP3…), and saved and exported from there once it is gone from where it was
(moved, renamed or deleted: `AudioTrack.file`); where it can't be linked (another disk than the
scratch space's, a file system without links), from where it was. Add Recording…
adds a take (the first heard throughout; another with an empty lane, picked, no anchors: Align
it); Replace Recording… (a lane's menu) and a recording dropped replace the focus's, keeping its
sync and lane. Saved as the `takes` module (optional: an older Curator keeps the focus's, with
its sync, and keeps the module unread with every recording it lists, `ProjectDocument._unreadTakes`). A recording that can't be read when the project opens (FFmpeg missing, a damaged
file) is kept as it came (`AudioEngine.keepUnread`), silent: its take, its sync and its file stay,
and the next save embeds it again (`EditorController.recordingOf`); the focus moves to one heard.

**A MIDI file can stand in for the anchors.** Dropping a `.mid` on the Audio tab (or its MIDI
button) reads its tempo map (`MidiTempoMap.read`: tempo changes only; the beats still come
from the score) and the sync follows it: the file's start is bar 1 (or its upbeat), sounding
at Starts at, and `MidiTempoMap.anchors` puts an anchor at each change of tempo and at the
score's end, so the tempo between them is constant, as a sequencer plays it. Everything that
reads the sync (scroll, timeline, video export) then works unchanged. While it does, the
anchors are derived: `SyncEditing` edits no anchor (its `_sync` is null), tapping is off, and
the Audio tab draws the tempo map large instead of the anchors and the waveform. The map
itself is edited there, as a sequencer's tempo track: a change dragged (up and down its tempo,
sideways its place, snapped to beats, stopping a beat this side of a
neighbour), the step after it dragged for its tempo only, ⌥-click
on the line adding a change at the nearest beat (`inserted`: kept though it repeats the tempo,
a point to drag), ⌥-drag drawing a step a beat (`MidiTempoMap.drawn`: the last drawn holds to
the next change; only the stretch drawn loses repeats), Delete removing the selected change
(`anchors.selectedTempo`; `anchors.selected` is only ever anchors). Each makes a new map (`moved` / `inserted` /
`drawn` / `removed`) that `EditorController.editMidiTempo` follows from the same
start; the lane's scale is held while a gesture lasts, so it doesn't re-fit under the pointer, and
the pointer is read on the map the gesture began from, so a step drawn doesn't move the beats
under the pointer drawing on. The anchors
set by hand are kept behind it (`EditState.anchors`, `EditorController._ownAnchors`, saved as `sync.anchors`) and come
back when the MIDI goes. Using or dropping one is an edit (`midi` in `EditState`, and
`sync.midi` in the project from format 7, its tempos as `[quarter, quarters a minute]`).
The ⋯ Sync menu converts either way, one Undo step each, no format change: Convert to Tempo
Map follows `MidiTempoMap.ofSync` (named "Tempo Map"), a change at each hand-set anchor where
the file reaches it (repeats kept, points to drag), its warps from `warpsOf`, so followed from
Starts at it puts every anchor back; the anchors stay behind it as behind a file. Convert to
Anchors makes the anchors it follows the hand-set ones (those behind it go). Keys on the
selected change: ←/→ a beat of the score (⇧ a sixteenth), ↑/↓ a beat a minute (⇧ a tenth),
onto that step (`SyncEditing.moveTempo` / `retune`). ←/→ on selected anchors nudge by Settings
▸ General ▸ Anchor nudge (1–50 ms, default 10; ⇧ 1 ms); with nothing selected they skip 5 s (⇧ 1 s),
and ⌥←/→ always move the playhead by Settings ▸ General ▸ Fine seek (0.05–1 s, default 0.1;
`EditCommands.arrow`). Space taps while tapping is armed, else plays or pauses, as P always does.

A file that plays the repeats out keeps the score's form in its warps (`MidiTempoMap.warps`,
W or the Warp button, saved as `sync.midi.warps` from format 15). The file counts quarters
as played, as `SyncMap`'s performed position does, so a warp is `(at, jumpTo)`: at the file's
quarter `at` the score goes on from `jumpTo`; where it arrives from follows (`arrivals`), and
`anchors` walks the passes, a change of tempo landing in whichever pass plays it. Editing one
(double-click its line; an empty jump removes it) moves the moment it jumps, never those after.
Warps that don't fit the score (a damaged project's) are left out from the first that doesn't, the
rest followed (`MidiTempoMap.arrivals`, as `SyncMap` would keep them); editing a warp lets them go.
Reading a file keeps the warps the sync had: the old file's, or those set by hand
(`MidiTempoMap.warpsOf`), so the form is set once; the window says where a file's warps came from
(`showMidiWarpsTaken`, with Remove, for 10 s). With none, a file nearer the score's length
played with its repeats than straight through (`MidiTempoMap.lengthOf`, to its last track's end)
takes the score's own (`EditorController.scoreWarps`); the Audio tab's Warps from score button puts
them in place of the map's at any time. They come from `ScoreForm` (`ScoreMetadata.form`): the
first part's repeats and endings and every part's `<sound>` jumps and markers (a segno or coda
symbol counts as a marker), unrolled by `playedOrder` as a player would (or, where the score says
the order its bars are played in, `curator-order` in `<identification>`: a LilyPond score's, as
LilyPond unfolds it, `ScoreForm.order`, as it says), from a stack of the
repeats being played (the innermost last; under them, where no forward repeat started one, the
stretch since the last repeat ended): a repeat goes back to its own start as many times as it says;
endings play on their times through (an ending's repeat goes back while a time through is to come;
the last, played once, ends its repeat, and a 1. alone sends back; a group that sends none back,
endings in a repeat's body, doesn't end it), a group of endings numbered again being another
repeat's (one starting with the group owns it only where its first ending sends back at its last
bar alone, or, sending none back but those of repeats started in it, where none started the
endings' body; a bracket goes on into the next numbered as it is where a repeat ending in it started in
it, a 2. drawn in two around a repeat in it), and endings in another's (a repeat with endings of its own in one,
`BarForm.innerEndings`, from `curator-endings`) a level of their own, grouped by the ending they
are in; the stretch whose endings no forward starts is their repeat once they are reached; a repeat
that starts inside another is played whole each time through that one (one starting in a last
ending goes on past it), as are two that start or end at one bar (`BarForm.repeatStarts`/`repeatEnds`,
from `curator-repeats`); D.C. / D.S.
are taken once, or the times `time-only` says, and after one, until playing goes past the bar that
went back, repeats are left out (unless `after-jump`: those it goes back into, the repeat it was
taken in among them, played as before) and the last ending plays (an ending the D.C. or D.S. is
in left out after it, the rest of its group played as after it); To Coda jumps on
(the time after a D.S.'s last, where `time-only` says) and Fine stops (after a D.C. or D.S., or
on the times its `time-only` says, a jump or not: LilyPond's al Fine, `\volta 2 \fine`, the time
its repeat plays it last). Against a form that would never end (a malformed one), the order
stops past every play its repeats, D.C. and D.S. make, their times multiplied as if each were in
all the others: 32 times its bars at least, a million plays at most. A warp is wherever the next
bar played isn't the next in the
score. A Fine ends the file but not the score: the bars after it follow the last tempo. The lane works in the file's quarters and
asks `MidiInScore` (the engine's) where they are in the score for beats and snapping, and when each
warp it follows jumps (`warpSeconds`, by its place among the map's warps).

**An image scrolls with the score** (the Attach Image extension, a package:
`app/assets/extensions/attachImage`; the `images` socket). Right-click the preview ▸
Add Image… (an SVG, drawn as vectors, or a raster image: PNG, APNG, JPEG, GIF, WebP, BMP or ICO, kept as it came, or a TIFF, HEIC or AVIF, kept as a PNG of its first frame since only some systems read them: `PatchImage.portable`; the file's type says which), or Paste (⌘V: a PNG, SVG text, or a copied
file), puts one where it was clicked (⌘V: at the pointer); a file dropped on the score, where
it is dropped (`ScoreViewState.dropImage`). An `ImagePatch` pins its left edge
to a score quarter (so re-engraving keeps it at its bar) and gives its top below the frame's
top and its size in staff spaces (it grows with the score size); `crop` is the part of the
image shown, in fractions. The scene draws them over the music and under the names, the
frozen zone and the pointer (`ScoreRenderer.paint`'s `overlay`), the same in a video. A
click selects one, a drag moves it, a corner resizes it keeping its shape; double-click (or
right-click ▸ Crop) and the handles crop it instead, the whole image shown faintly behind.
Right-click ▸ Score Ink (`ImagePatch.ink`, format 10) draws it in the score's ink, its own
colours dropped, so line art follows the paper (light ink on dark paper in a dark theme or
video).
An animated GIF, APNG or WebP (`RasterArt.animated`: every frame decoded) plays with the
playback, its frame picked by the playback time (`PatchArt.paint`'s `time`), over and over from
the recording's start whatever loop count the file asks for, so the preview and a video show the
same frame at the same moment; paused, it holds still. A frame of 10 ms or less shows for 100,
as browsers do. Images other than SVG and PNG / JPEG came in format 26.
The toolbar's Manage assets… (shown while the switch is on) lists the image files the project
keeps (`ImageEditing.stored`: those a patch shows), each with its uses as bars: a bar
locates it (`ImageEditing.locate`: the playhead goes to where its left edge sounds, first
pass, and it is selected), and Remove takes every patch of that image off the score in one
Undo step (`ImageEditing.removeImage`).
Below them are the unused ones (`ImageEditing.unused`: removed while the project is open,
kept so Undo can bring them back; never saved). Remove Unused lets go of them and rewrites
the Undo history without their patches (`EditHistory.rewrite`), so every other edit of
those steps can still be undone, and a step that only added or removed one is dropped.
The extension keeps where the pictures are, and the app the rest (the `images` socket):
`images.lua` holds the patches and their rules (how big a new one comes in, what a change,
a removal, a replaced score and a damaged project do to them), and `ImageEditing` the files,
each drawn, the selection, the handles and the menus. `ImageEditing.patches` is what the
extension's `images.list` gives (`ExtensionEditing.pictures`, `picturesOf`: asked again when
its data changes), and each thing the user does is handed to it: `images.add` (the new file's
name, the place, its shape: the index it returns is selected), `images.change` (a picture as
it is now, at every move of a drag), `images.remove`, and for Remove Unused `images.without`
(`ExtensionEditing._withoutImages`: each state Undo keeps, without the pictures of the files
let go). Every change is an Undo step (the extension's data, `EditState.extensionData`); a
project keeps it as the `images` module (`{"patches": […]}`, the module the images always
had: `ProjectModules.ownData`) with each image file, byte for byte, as `images/<id>` (format
8): the files and their names are the module's to check, the rest of a patch the extension's
(`project.load`); a file another extension's pictures show is named in the module's `files`.
The project keeps the files the pictures show (`ImageEditing._kept`, `imagesShown`). While the
switch is off the images stay in the project (read by running the package over its data:
`ExtensionEditing._pictureReader`) but are not drawn, exported or editable
(`ImageEditing.enabled`: `ExtensionEditing.hasImages`). A video draws the scene's patches, a
page asks the extension as it loads (`ExtensionReaders.pictures`), and one made without
images leaves out what the extension keeps. A file is read through `PatchImage.readFile` (Add Image…, a drop, a copied file pasted), which
refuses one over 64 MB before reading any of it; a score file over 256 MB (`ScoreFile.maxBytes`),
a PDF too (what a project reads back as its score: a bigger one would import and never open
again), and a MIDI file over 64 MB are refused the same way (`EditorController.openFile`,
`_ProjectPageState._readPdf`, `loadMidiTempo`).
One render of a PDF makes 64 megapixels at most (`PdfPages.fittedScale`: a poster-size page is
drawn whole at a coarser grain, the raster saying its scale).
Decoding is bounded (`PatchImage.decode`), so a small file can't
take gigabytes: a file over 64 MB, or a raster image over 64 megapixels (one inside an SVG
too, read from its header before anything is decoded), is refused; one longer than 4096
pixels is kept at 4096. An animation's frames together are scaled down to 64 megapixels, and
one of more than 2000 frames is refused. An SVG with no viewBox and no width and height (flutter_svg refuses
it; a browser draws it) is given the box around what it draws.

**Spacers make room** (Attach Image too), for an image or what isn't written yet. The bottom
panel's Spacers lane (`SpacerLane`, pinned under the ruler while the switch is on) has the
buttons: Add Vertical Spacer puts a staff of nothing below the lowest lane selected, else at the
bottom (`SpacerEditing.addVertical`; below both players of a condensed pair): an instrument like any
other, with a lane (shown throughout), a name ("Spacer 1", renamed like any part) and a place in
the order. It is engraved as a part of its own after the score's, before the metadata is read
(`Spacers.write`, as condensing adds its parts): the bars of the first part with a key, each an
unprinted whole-bar rest (so the spacing doesn't change), with their time signatures, barlines
and keys as heard, written in its `SpacerKey` (Transposition: concert pitch, B♭, A, F, E♭, D, G).
What else it shows is only drawn (`SceneSettings.spacers`): its height in staff spaces, its five
staff lines or none (`StaffLayer.reach` makes room for a taller one; without lines it is an empty
layer of that height), and Name and clef (`frozen`: the frozen zone's name, clef, key and time;
off, `ScoreRenderer`'s `bare` staves show none and the key column leaves them out). A horizontal
spacer is a stretch of the score (any beats, across barlines) made `HorizontalSpacer.width` staff
spaces wider whatever its spacing: what sounds in it spreads apart evenly by time, what starts
at its start stays and what follows moves the whole width (the patched `curatedSpacers`
option: `Spacers.verovioOption` splits it at barlines, sharing the width out by time, and
Verovio's alignments in each piece move as far as their time is across it), so the rest of the
engraving is as it was. Horizontal ones never overlap. In the Spacers lane they are stretches
edited as the Captions lane's are (one `SpanLane`, the Instruments tab's tools): Draw drags one
out (a click: one beat), Select moves one by its middle or trims an edge, Erase cuts them back;
unlike captions they change once a drag ends (`SpanLaneModel.live` off), each change engraving
again. A gesture's erased pieces name the stretches as `SpanLaneModel.begin` found them (a live
model's change as it goes; one that isn't live reads them as they are when the drag ends, so a
model made anew by a rebuild meanwhile, as the recordings' is, loses nothing). They are fitted to the score's bars where a project opens and after
Replace Score (`Spacers.fitted`: in a bar it has, at a beat there, none past the end or into
the next), engraving again if that changed them; `Spacers.barLengths` takes each bar's longest
part, as Verovio engraves it. Its name's buttons add a vertical spacer, add a horizontal one over the beat the playhead
is in, and Remove Spacer takes out the one selected, or the spacers' lanes selected. In the
preview (`_SpacerHandles`) the one under the pointer is outlined (only there: a video shows
nothing); click selects one (one selection with the images and captions,
`SpacerEditing.selectedVertical` / `selectedHorizontal`, a horizontal one kept by its place;
Delete removes it), drag moves it (a vertical one dropped between two staves, `moveVertical`; a
horizontal one to the nearest beat, ⌘ anywhere, `moveHorizontal`), and a handle resizes it as an
image's does: a vertical one's top and bottom set its height, drawn as it goes, a horizontal
one's right-hand side how much wider it makes its stretch, engraved when let go.
Double-click (or right-click ▸ Edit Spacer…) edits either.
Every change is an Undo
step (`spacers` and `gaps` in `EditState`, format 24); a vertical one's key and any horizontal
one re-engrave (`EngraveRequest`), the rest only redraws. They are the app's own (staves
and stretches of the engraved score), turned on by an extension that is on with a `spacers`
socket, which has no ports (`ExtensionEditing.hasSpacers`, `socketOn` for what a state is
engraved with): Attach Image. While it is off they stay in the project, unengraved; Replace Score keeps vertical ones and the horizontal ones whose first bar
is still there.

**A caption shows under the score** (the Captions extension, a package:
`app/assets/extensions/captions`). A `Caption` is a text and the score quarters it runs
between, so it stays with its bars when the sync changes and shows once for every pass that
plays them (`captionSpans`). The scene draws them; what they are is the extension's. Its
`captions` socket gives the scene its list (`captions.list`: `ExtensionEditing.captions` in the
editor, `ExtensionReaders.captions` in a video and a page, both `captionsOf`; the first
extension's that has the socket) and says how they look (`captions.style`), so Lua describes
captions and never paints one. The scene draws each in `CaptionBar` under the staves, which leave
`CaptionBar.reserve` for it while there are any: the text (centred by default) in the score's text font,
and under it a hairline as wide as the text that draws in to its middle (or, set left or right, to
that side) as the caption's time runs out; it rises `ScoreMotion.captionRise` points into place as it fades in over `ScoreMotion.captionFade`, and fades out
as its time ends. It is part of `paint`, so the preview and a video show the same.
How it looks is a `CaptionStyle` (`CuratedScene.captionStyle`, copied into video export and
written into a web page): its
font, countdown (`CaptionCountdown`: the hairline, a ring left of the text that
empties clockwise, or none), size (`CaptionSize`; the room grows with it), alignment
(`CaptionAlign`) and backing (`plate`: a rounded plate in the paper's colour, a touch of ink in it,
always solid, so it reads over staves, images and see-through paper). All but the font are the
extension's settings, kept for every project (`settings.lua`: its `settings` socket's form,
Settings… in its menu, `ExtensionSettingsForm`; `curator.save_settings`, so
`AppSettings.extensionSettings`, which tells its listeners and the editor asks the style again,
`ExtensionEditing.followSettings`; what `AppSettings` kept as `caption*` before Captions was a
package is taken as these until they are saved). A caption's text may mark `*italic*` and `**bold**` (`captionRuns`, Markdown's
rule: a marker opens before a letter and closes after one, `\*` is a star, one never closed is
typed text; `text.runs` in Lua); emphasis in an italic face is upright. The bar, the lane (a lane's `markup`) and subtitle files draw it;
the dialogs keep it as typed. The font is the project's when it has one (Project Settings ▸ Engraving ▸ Caption, shown while
an extension gives captions: an edit, saved as `fonts.caption` from format 12, and a use of the extension), else the extension's ('' is the
score's text font); an installed family is read and registered before it is drawn
(`CaptionLook._applyStyle` in `editor/caption_look.dart`, `captionFamily`, the latest call winning), and one not installed here falls back
to the score's text font, the choice kept. A style change repaints by marking playback dirty:
the preview repaints only when asked.
Captions never overlap, so one shows at a time: every edit keeps them apart (`separate` in
`captions.lua`, in `set` and on reading a project, an earlier one ending where the next starts),
and the editors stop at the free stretch around a caption (`room`; the dialogs flag one running
into another, `overlapping`).
Right-click the preview ▸ Add Caption… starts one on the beat where it was clicked (or
where the caption there ends), four bars long or up to the next caption (`captions.draft`;
greyed out without room): a command whose `where` is `preview`, told the place clicked.
Double-click the caption showing (`captions.open`) or right-click it (commands whose `where` is
`caption`, told its index: `ExtensionEditing.menu`, `ScoreView._command`) to change it; an empty text removes it.
While the switch is on, the Captions lane (a spans lane, `ExtensionSpanLane`, with `markup`; `lane.lua`) is pinned under the bar ruler in
every tab: never scrolled with the instruments, moved or unpinned (a lane without buttons shows the pin). Its
captions are regions, edited as the instruments' are with the Instruments tab's tool (the
Audio tab only selects): Draw drags out a stretch and asks for its text (`ui.form`; nothing is added
until it has one), Select moves one, trims an edge, selects it for Delete
(the extension's selection, cleared by a click in any other lane: `ExtensionEditing.deselect`) and double-clicked opens
its dialog, Erase cuts captions back or in two; edges snap as the lanes' do, and a drag is
one Undo step. A double-click on the lane's name (the lane's `details` port) opens the Captions sheet (`sheet.lua`, `ui.sheet`: `extensions/extension_sheet.dart`): a row per caption, From / Until /
Text cells, Tab across and ↑ / ↓ / Enter down the column, Add, ×; Done applies it all as one
Undo step (`captions.replace_all`). The sheet's Import… reads an SRT or WebVTT file
(`ui.open_file`, `decodeText`: UTF-8, UTF-16 by its mark, else Latin-1; 8 MB at most) into rows, in place of
them or around them (`ui.ask`; a subtitle running into a row is left out): each cue goes where the sync
has its music (`subtitles.to_captions`, `score.quarter`), so a cue heard again on a repeat makes one
caption, and cues past the music go. `<i>` / `<b>` become markup; other tags go (`subtitles.parse`). Export… writes
the rows (`ui.save_file`; SRT or WebVTT by the name chosen, `subtitles.write`) timed as the recording plays them, once per pass
(`subtitles.cues`). Export's Subtitles switch (shown while an extension gives captions as subtitles, with captions: `ExtensionEditing.exportsSubtitles`; not for a
PNG sequence; `AppSettings.videoSubtitles`) writes an .srt beside the movie, replacing one of that
name, timed from the video's start and cut to its bars (`VideoExport.subtitles`: the `export` socket's `subtitles(from, to)`). A cell's widgets never change while typing (a
row's problem shows by the buttons, not around the row), or the cell would lose the keyboard. Every change is an Undo step;
a project keeps them in the `captions` module it always had (`ProjectModules.ownData`, `{"captions": [[start, end, text]]}`; in every project, not optional), the same byte for byte. While the
switch is off they stay in the project but are not drawn, exported or editable.
Before the app's own captions were taken out (`CaptionEditing`, `CaptionLane`, `CaptionsDialog`,
the caption dialog, `CaptionSettings`, and in the engine `parseSubtitles`, `writeSubtitles`,
`captionCues`, `captionsFromCues`, `separateCaptions`), they were put through 700 edits made at
random, 300 subtitle files made at random, damaged projects and replaced scores, and what they
gave was written down; the package gave the same to the letter, and the lane, the dialogs, the
sheet and the settings were the same pixel for pixel.

**A chapter names a stretch of the piece** (the Chapters extension, a package:
`assets/extensions/chapters`). A chapter is a place in the score (quarters) and a name; it runs
to the next one. Nothing of it is drawn on the score. At any moment the chapter is the last one
starting at or before the place that sounds (`markerSpans`), so a repeat back into an earlier
chapter is that chapter again and a repeat inside one doesn't split it; music before the first
is no chapter's. They are kept in the score's order, one to a place (`chapters.lua`'s `tidy`),
as the extension's data (`EditState.extensionData['chapters']`, `{"chapters": [[at, name]]}`: an
edit, so opening, Undo and closing take them) and saved in the `chapters` module as they always
were (`ProjectModules.ownData`), which is optional: an older build opens the project and keeps
them. Its `project.load` checks them as a project opens. While the switch is on, the Chapters
lane (an `ExtensionLane` of markers, `lane.lua`) is pinned under the Captions lane in every tab,
each chapter drawn where it sounds, with the Instruments tab's tool (the Audio tab selects):
Select clicks one (Delete removes it), drags where it starts (never past its neighbours, one
Undo step) and double-clicks it for its dialog (name and From, a `ui.form`; an empty name
removes it); Draw clicks for a new one from the beat there; Erase clicks one away. The lane's
name has three buttons (the connector's `command` nodes): a chapter at the playhead's beat, one
at every rehearsal mark where none starts (the marks as the bar numbers' row shows them), and
remove. Export Video's Chapters switch (shown while an extension gives any; not for a PNG
sequence; `AppSettings.videoChapters`, on by default) puts them in the movie
(`VideoExport.write`'s `chapters`: an FFmpeg metadata file read as the last input,
`-map_chapters`; MP4, MOV and WebM all carry them) and writes their times beside it as
`<name> chapters.txt` (`writeChaptersBeside`: "0:00 Opening" a line, what a video's description
takes). A video's chapters cover it whole (`export.lua`'s `chapters`, the `export.chapters`
port): the one under way at its first bar starts with it, and music before the first chapter is
one named Start. A page carries them in its project (Export to Web's Chapters switch leaves out
the extensions that give any, and their data): the player, which runs the same Lua, lists them
at the top of its side panel, in the times of the recording heard, the one sounding marked, a
tap jumping there. Replace Score carries each to its place (`project.replaced`), saying those
past the end as lost. As it was ported, the package was held to what the chapters written in
the app did, edit for edit.

**A key area colours the top of the score** (the Tonality extension, a package:
`assets/extensions/tonality`). A key area is a stretch of the score (quarters), a key (its tonic
as fifths from C, so F♯ and G♭ are two keys, major or minor; the thirty with a key signature of
seven sharps or flats at most: `keys.lua`) and the user's own marking, if any (40 characters;
"(F major)", "Development"). The scene draws a band along the frame's top (`CuratedScene.bands`,
`ScoreBand`s, through `SceneSettings`: what the extension's `band` socket gives, `band.lua`),
which the staves leave room for while it has any stretch (`_bandReserve`, under the top margin's
`_top`; the bar numbers' row moves down with it): each area in its key's colour from its start
to its end (at a bar's start or the score's end, that barline: `_xOfPlace`), a sliver of paper
between two that meet so two of one key are two, nothing where none is, named at its start by
its marking or the key's name, in white, as `TextKind.tonality` looks (Typography, shown while
the switch is on; bold at 1.25 staff spaces by default). Over the names and the frozen zone the
band shows the area the music at their right is in (none in a gap), named at the frame's left,
as the zone shows that music's key signature; one gives way to the next over the tempo at the
left's fade. The playhead runs on through it. A key's colour is its tonic's place on the circle
of fifths as an OKLCH hue (C yellow-green, the sharp keys cooling through green and blue, the
flat ones warming through orange and red, F olive), every major as light as the others and every
minor darker, so two spellings of one key are one colour (`keys.color`, given as {r, g, b}). An
area without a marking is named by its key in the interface's language (`keys.label`,
`curator.tr` of "F major": the thirty names are in curator.pot by hand), named again when the
language changes (`ExtensionEditing.followLanguage`, from `takeSettings`); the web player, which
runs the same Lua, names them in the viewer's. They are kept in the score's order, never
overlapping (`areas.lua`'s `tidy`: each, in turn, over those before it, which it cuts back or in
two), as the extension's data (`EditState.extensionData['tonality']`,
`{"areas": [[from, to, tonic, mode, marking]]}`) and saved in the `tonality` module as they
always were (`ProjectModules.ownData`), which is optional; its `project.load` checks them as a
project opens. While the switch is on, the Tonality lane (an `ExtensionSpanLane`: the
connector's lane of kind `spans` with `paint` on, `lane.lua`) is pinned under the bar ruler in
every tab, above the other pinned lanes: each area drawn where it sounds in its key's colour
(outlined when selected), edited as an instrument's regions are, with the Instruments tab's
tool. Select: click to select (Delete removes), drag to move, drag an edge to trim, double-click
for its dialog (a `ui.form`, laid out as the region dialog: From and Until, the key from a list
of the thirty, the marking, empty for the key's name, Remove); a click on empty space moves the
playhead. Draw: drag across bars (a click, one beat) and the dialog asks for the key, the one in
force there first (`key_at`). Erase: cuts areas back or in two. ←/→ move the selected area a bar
(⇧ a beat) and [ / ] trim it to the playhead's beat, in either tab (the lane's `nudge` and
`trim` ports, before the lanes' in `EditCommands`), as they do regions. An area drawn, moved,
trimmed or changed in its dialog goes over the others, as a region goes over its lane's: what it
covers is cut back (`reshape`), from the areas as the drag found them (the `begin` port), so
what a drag covered it gives back as it goes on, and the gesture is one Undo step; what an area
leaves is left without a key. The lane's name has three buttons (the connector's `command`
nodes): a key from the playhead's beat to where the next starts (`next_start`), Find Keys, and
remove.
**Find Keys** (`find.lua`) hears the score's music, which the editor reads for it on an isolate
(`score.music`: `soundingNotes` at concert pitch, `concertKeySignatures`, the bars): each bar is
how long each pitch class sounds in it and the bars either side (weights ¼ ½ 1 ½ ¼), the lowest
note at each onset counted twice, correlated with Krumhansl and Kessler's major and minor
profiles on all twelve tonics; the likeliest keys through the piece are a Viterbi path over the
bars, each weighing as long as it lasts, a change of key costing 6 (a few bars' worth), the key
signature in force (`concertKeySignatures`: each part's written key moved by its transposition,
most parts winning, a part at concert pitch counting twice, unpitched percussion none) leaning
0.08 a quarter toward its own major and minor and 0.14 toward the one its `<mode>` names. A
change heard within two bars of a change of key signature moves to it, and each key is spelled
as near the key signature in force as it can be (G♭ major among flats, F♯ among sharps). A score
with no notes (a PDF's skeleton) gets its key signatures' keys, major unless they say minor.
What it finds replaces the areas there are, an area from each change to the next, one Undo step,
an area found where one was (the same start, end and key) keeping its marking. Replace Score
carries each area's start and end to their places (`project.replaced`), saying those past the
end as lost. As it was ported, the package was held to what the key areas written in the app
did: 600 edits at random (the project's file, the selection, the lane, the band and its colours
to the last bit), what Find Keys hears in sixty scores made at random, what a damaged project
says and what Replace Score keeps; the lane and its dialog were compared pixel for pixel while
both were here.

**A drop goes by where it lands** (`_ProjectPageState._areaAt`; the hint covers only that
area and says what it takes). On Home, or before a project's score has opened, anything opens (as File ▸ Open, in a tab of its own). Above
the timeline, it is always an image (Attach Image; while that is off, it says so). On the
timeline (the whole window while View ▸ Hide Preview has hidden the preview), the Instruments tab opens a project or a score (in a new tab), and the Audio tab takes a MIDI
tempo map or a recording. Only the tab showing takes drops (`DropTarget.enable`): a page out of sight is still laid out, so it would.

**Find Phrase looks for a melody by ear, not by notation** (Edit ▸ Find Phrase…, ⌘F, or the
toolbar's button by the time, lit while it is open; `PhraseSearchWindow`, a window over the editor
like the Engraving pop-out, moved by its title, not modal). A match double-clicked, or its title's
Collapse, folds it down to a bar at the same top right corner: the match gone to and its place among
them, the one before and after (← →, Enter, ⇧Enter), Expand (or a double-click on the bar, ⌘F, the
toolbar's button) and Close; folded down, the phrase's keys do nothing. The phrase is typed (A–G at the octave nearest the note before, as notation programs place
them; 3–8 the values 32nd to whole, `.` a dot, `-` `=` `0` flat, sharp, natural, R a rest, ↑ ↓ a
step, ⇧↑ ⇧↓ an octave, ← → the selection, Backspace), clicked on its staff (a pitch where clicked,
or a note to select it) or played on its three-octave keyboard, in the clef chosen by the tools
(`PhraseClef`: Auto, treble or bass by where the notes lie, or treble, treble 8vb, alto, tenor,
bass; only how it is written and where a click lands, as the search goes by sounding pitch; the
staff moves up or down so the notes fit). The clef is a select (`AppDropdown`), not a popup menu: a
popup's route goes in under the window's overlay entry, while a `MenuAnchor` draws above it. Verovio engraves it after every
change (`PhrasePicture.engrave`: one bar, its time signature hidden and as long as the notes, eighths
and shorter beamed within each quarter, no barline; the latest engraving wins, `Latest`). What was
entered stays while the app runs. The score is read for it once per score, on an isolate
(`ScoreLine.read`, from `LoadedScore.musicXML`: the file as opened, so condensed and spacer parts are
not in it): each voice of each part, a chord its top note, tied notes one, grace and cue notes left
out, pitches as they sound (`<transpose>`), positions in score quarters; a rest longer than a 4/4 bar
ends a line. `PhraseSearch.find` compares pitches, or in Any key (on by default) the steps between
them, and with Rhythm the time from each note to the next (the last note's length is free, and a
rest counts in the time before the next note). Exact finds only those; Similar is Sellers' edit
distance (the whole phrase against any stretch of a line): a note a step or two off costs half, a
time off up to half, a missing or extra note one, and a match is kept down to
`PhraseSearch.minSimilarity` (65 %); of overlapping ones the best. Matches are listed by place
(bar as Go to counts them, instrument, the transposition from what was typed, the similarity); a
click, Enter or ⇧Enter puts the playhead where it first sounds (`Playback.goToQuarter`), so the
score shows it under the pointer. Nothing is marked on the score, which stays paper; nothing is an
edit or saved.

**Lanes are painted, not cut.** Drawing adds a region and merges it with what it touches;
erasing trims. Touching regions are merged on purpose: a seam between two regions would dip
the staff's fade. During a drag regions may overlap (`Curation.updateLanes`); `normalize`
merges them when the drag ends. Every lane snaps through `snapInLanes`, takes a click's beat (or
bar, zoomed out) through `beatInLanes`, and tells a double-click through `DoubleClicks`
(lanes_common.dart). The cursor over a lane says what a press there would do, and follows the
tool as a key changes it with the mouse at rest (⌥, or V, D, E): every lane's state is a
`LaneCursor` (`cursorAt`). A click on the bar ruler moves the playhead and leaves the selection,
so regions are trimmed to a playhead put there (`[`, `]`) and copied ones pasted into the lane selected.
A drag in the timeline measures from where it began in the score or the recording (kept at the
press), never from a point on the screen: the view pages on under it while playing
(`TimeViewport.follow`). One the system cancels (the pointer taken) keeps what it changed so far
as one Undo step and starts nothing new (a Draw click, a caption's dialog); a lane held by its
name goes back to its place.
The playhead is a layer of its own over every lane (`WithPlayhead`): playback moves it every frame
and repaints only it, so a lane's painter listens to edits and the viewport, never to the time. The
Instruments tab paints only the lanes scrolled into view.
The bar ruler is red while notation runs off the video's frame (`EditorController.overflowing`, a
`SpacingPlan` for `videoLayout`, its ratio's: for each keyframe, every item drawn (a note, a dynamic, a
slur) whose bounds, where the keyframe puts its staff, pass the frame's top or bottom edge, for as long
as it is in view between the names and the right edge, `ScrollMap.timesBetween`; a staff whose lines
are off it, the whole segment. The margins and the caption bar are on screen, so ink there is not off
it), and a warning by its name lists those bars. Only in the Instruments tab, and of what the preview
shows (`overflowingShown`): the MIDI view's rows while the toolbar has them, nothing while the player map
shows.
Export says so too, for the bars it writes (`overflowBars(within:)`: a warning under the Picture
rows, in Sky framed in crimson with a bar of it down its left), and Export… waits until Export anyway is ticked;
ticked for those bars only, so bars that change (another ratio, score size or range) ask again.
`CuratedScene.overflowing` plans that size apart from the frames painted, so the preview at
another size never plans again for it. It plans every segment (about 20 ms for 350 bars), so
while a gesture lasts (a region or anchor dragged, the score size slid) the controller keeps the
answer from before and works it out once as the gesture ends; Export's dialog rebuilds then too.
When each lane is shown, in playback time, is made from its regions once for a curation and a
timeline and kept by the scene (`CuratedScene._spansOf`, from `Curation.shownSpans`; searched by
`Curation.shownIn`, ramped by `Curation.visibilityIn`): a plan asks whether each staff is shown in
every segment and a frame how much of every lane is, and Auto-curate plans again for each staff it
tries hiding (770 bars of 21 instruments fit in 0.7 s; made each time asked, 13 s).

**A trackpad's swipe scrolls; it never drags.** A two-finger swipe comes as pan-zoom events, which
a drag recognizer takes as a drag unless told not to: every drag in the app is given
`kDragDevices` (all but the trackpad; a trackpad's click-and-drag comes as a mouse's), so a swipe
over an image, the Sections editor or a slider scrolls what is under it instead. The time axis and
the score are moved by hand (`SideSwipe`, lanes_common.dart), as a scroll view would move them: the
swipe keeps to the axis it starts on (`SwipeAxisPhysics` holds the lanes' vertical scroll still
while it runs sideways; a Listener sees each event before any recognizer does, so the axis is
known before the scroll view moves, and it is kept after the swipe for the scroll view's fling),
and glides on after a flick. In the lanes it pans the time; on the score it scrubs
(`Playback.scrub`), at the score's own speed there (`ScoreViewState._speedAt`), so the notes stay
under the fingers. A mouse's wheel is not a swipe (it comes as scroll events): over the score it
scrubs turned either way, down moving on in time (`ScoreViewState._wheel`); a trackpad's
up-and-down swipe there still does nothing.

**Auto-Curate fits the frame.** A new score's lanes (unless Settings ▸ General ▸ Auto-curate
imported scores is off: then each lane is whole), Auto-Curate and a lane's Auto-Curate Lane start from where each part plays (`autoCurateMeasures`: rests of one bar bridged), then ask that
same check (`CuratedScene.curatedToFit`, on a copy of the curation, for `videoLayout`) and cut
back until nothing runs off (`fittedCuratedLanes`): in each 4 bars that overflow, the staff that
matters least there is hidden, and the frame asked again. What matters is `LoadedScore.salience`
(`BarSalience`, per part and bar): half how melodic (the top line's steps and range, how many notes
start), a quarter how exposed (how few others sound as its notes start), a quarter the dynamic in
force; unpitched percussion has no line. A part that plays every note of another (the same moments,
two or more, in its pitch classes: unison or octaves) counts a quarter while that one is shown, and
the one left counts as much as what it stands for. Only crowded bars lose anyone: with room, every
part that plays is shown. Once it fits, each cut is tried back (most salient first, its 4 bars then
bar by bar), since it may have been made while the segment around was fuller; a staff left alone
for one bar between cuts goes. Each try plans the piece (a millisecond or two for the demo).
Condensed pairs are their first player's lane, louder of the two. Lanes not asked for stay.
Its two halves are a script's statements too, so it can be put together as a macro and changed
there (see *The lanes can be written*): `follow` is where each part plays, `fit` the cutting back
(`fittedBars`, the cutting itself, from whatever is shown: `fittedCuratedLanes` gives it what
plays). The cutting is three steps (`FitStep`: `thin`, hiding what matters least until it fits;
`refill`, trying each cut back; `lone`, the single bars left), done together by Auto-Curate and
one at a time by a script (`CuratedScene.fitStep`: from what the lanes show now, saying what
the step hides or shows again), what was hidden kept between them (`FrameCuts`: each part's bars
cut and the cuts as they were made, the heaviest tried back first; a bar shown again since by
anything else is no cut any more). The steps apart cost what they do together: nearly all of it
is planning the piece for each ask of the frame (about a hundred for the demo), and the frame is
never asked twice running about the same lanes (`FrameCuts` keeps its last answer, with what
else it goes by, `CuratedScene._planStateFor`), so the refill doesn't plan again what the
thinning ended on; a test counts the asks. What a script adds is its own reading and three
writes of the lanes, a part in a hundred.

**A region carries its properties.** Besides its bounds a region has properties of its own:
its transitions (how long its staff glides in at its start, `Region.transitionIn`, and out at
its end, `transitionOut`; null is the project's, `Curation.transition`) and the staves of its
instrument it leaves out (`Region.hiddenStaves`, numbers in the part, never all of them: a
piano's left hand where the score leaves it out). Every edit that
reshapes a region keeps them (`withBounds`: moving, trimming, a split by erasing, copying a
lane); a merge keeps each edge's from the region it came from, else the other's
(`joinedWith`; its staves, the earlier one's). Regions that leave out different staves are
never merged (`Curation._normalize`): where they overlap the later one gives way, so they meet,
and the meeting is an edge of its own (`Curation._meetings`, in `edgesInSeconds`) where the staff
coming or going fades (`staffVisibilityAt`) and the instrument's staves glide together while the
instrument stays shown (its spans are joined there). They are part of the region's equality, so Undo, saving (`transitionIn` /
`transitionOut` on a region in the project, from format 6; its staves a fifth item, from
`curation`'s version 2) and video export follow without
more code. The layout glides over each edge's own transition (the longest where edges fall
together; key changes and warps use the project's). A region's properties are set in its
dialog (double-click it), or at every selected edge at once in the Instruments tab's
toolbar (`LaneEditing.setTransition`; the staves by its ≡ menu, `setStaffShown`, shown while
a selected region's instrument is on more than one staff). A region leaving out staves shows
its instrument's staves stacked in its middle, those it shows filled. A selection is of edges: a click in a region's middle
selects the region (`RegionEdges.both`), a click on an edge only that edge
(`LaneEditing.selection`); moving and deleting take the regions, trimming (a drag, `[`/`]`)
and transitions only the edges selected. An edge with its own transition shows it beside it.
Cut and Copy (Edit, ⌘X / ⌘C) take the selected regions whole, with their properties, into the
app's own clipboard (`LaneEditing.copied`, kept across projects; the system's holds Attach
Image's images): each lane's regions from the first one's start, and its row below the top lane
copied. Paste (⌘V, in the Instruments tab while regions are copied; elsewhere an image) puts
them in from the beat nearest the playhead, merged as drawing merges: the top row into the top
lane selected and the rest as far below it, or with nothing selected each into its own lane
(`LaneEditing.paste`); a row past the bottom lane is left out, and the piece's end cuts them.

**A lane can be split, a lane a staff.** An instrument on several staves can have a lane for
each (a lane's ⋯ or right-click ▸ Split Lane; Join Lanes on a staff's puts it back): each staff
then shown, edited and spaced on its own. The instrument's lane stays what is shown and saved,
each region leaving out the staves not shown then; the staves' lanes are another way of
setting it (`Curation.setSplit`, the instruments split with their staves' count). A staff's lane
has the id `partId/n` (`Curation.staffLaneId`, `staffOfLane`; a part id has no `/`), and every
edit by id takes one (`lane`, `setLane`, `setLanes`, `updateLanes`, so painting, dragging and
pasting too): an edit of a staff's lane makes the instrument's again from its staves'
(`Curation._combined`, a region for each stretch some are shown), and one of the instrument's
(loading, joining, a pair's) makes its staves' from it (`_projected`). The lanes follow
`EditorController.laneRows` (an instrument's id, or its staves' in its place) where they used
`laneParts`, which stays the instruments' order: moving a staff's lane moves its instrument
(`instrumentOfLane`). A staff's room (its Spacing…) is `EditState.spacing` under its lane's id,
added between it and its neighbours and, at an outer staff shown, to the instrument's
(`SpacingPlan`'s `staffRoom`); joining drops it. Which instruments are split is
`EditState.split`, saved in `curation` (`split`, the part ids, from its version 2).

**The lanes can be written.** CuraScript, a language of Curator's own (docs/lane-script.md; its
data is what a project is saved in, *A project is saved in CuraScript*), writes them a statement a
line: `show "Flute 1", "Oboe*" 1-8 transition in 0.5`,
`hide`, `only`, `clear`, `auto`, `bridge rests`, `remove short`, `copy … to`, `split`, `join`, `move`,
`restore order`, `transition`, `let`. Cura writes the lanes so (`run lanes`, and `read lanes` gives
them so), and a macro is written so as it runs (below); the project keeps one as text, which runs
nowhere by itself (`ProjectState.script`, the optional `script` module, changed in the Script panel
with the rest of the file: *The project's file can be edited as text*). It is no second way of
curating: each statement is one of the
tab's own edits (`Curation.painted`, `fillGaps`, `removeShort`, `copyLane`, `LaneEditing.autoCurate`,
`EditorController.setSplit`, `moveLanes`), so what a script does is what the tools do. The engine
reads and runs it (`LaneScript`) over a `LaneScriptHost`, the controller's being the lanes as the tab
has them (`laneRows`, by the names it shows; a condensed pair's is its lane's); a line is parsed
into what it does, and names and bars are found as it runs, so a `split` changes what the lines
after it can name. A lane is named in quotes, always: an instrument's name holds numbers and words
of the language ("Flute 1", "Clarinet in B♭"). Bars are the ruler's (`BeatGrid.parse`, the project's
first bar number); `1-8` runs through bar 8, `from` and `until` take places exactly.
A run (`LaneEditing.runScript`, `runScriptReady` for one that hears the recording) is one Undo
step, and all or nothing: the script is checked
first with nothing changed (`LaneScript.check`, which keeps the lanes a split or a move would leave
only in its head), and what only running finds (lanes that can't be auto-curated) puts the document
back as Undo would (`_restore`) inside the gesture, so no step is recorded. The lanes as they are
are written as one (`LaneEditing.asScript`, `LaneScript.write`: the splits, the project's
transition, each lane's regions with their own
transitions and staves left out; whole bars as `1-8`, a place off the beats in quarters, `@12.5`; a
name several lanes have by its number, `"Violin"[2]`; not the lanes' order), which run on any lanes
makes them again. The language is listed once (`LaneScriptApi.statements`, `keywords`): Help's
reference, Cura's docs of it and docs/lane-script.md (the guide,
`assets/help/script.md`, then the statements; `make script-docs`, which a test holds it to) come
from it. Help's guide is a document wrapped
in its file, so its paragraphs run on (`MarkdownText`'s `flow`; a release's notes keep their breaks).

A macro is the same without writing (Edit ▸ Macros…, `macros.dart`): a few steps, each put together
from choices, as Shortcuts' actions and Scratch's blocks are: what to do (`MacroAction`: twenty-one of
the script's statements), to which lanes (`MacroLanes`: all, those selected, the others, those
named), over which bars (`MacroRange`: the piece, bars written, the selected regions', from or until
the playhead, the playhead's bar, asked for as it runs), and a number of bars or seconds. It has no
variables, conditions or loops, and needs none checked: a macro is never run itself. It is written
as a script for the moment (`LaneMacro.script`, a line a step, over a `MacroContext`: the lanes
selected by the names a script calls them, `LaneScript.references`; the beat nearest the playhead,
`LaneScript.place`) and that script is run (`LaneEditing.runMacro`, through `runScript`), so a macro
does what the tools do, is checked whole before anything changes, and is one Undo step. What is
wrong is said by step (a line is its step's place in the order they are done in, which the script
comes with: `LaneMacro.problemsOf`): what a step needs and isn't there (no lane
selected: `MacroFault`, said by the app in the user's language) before any script is made, then
what the script finds (its own words). The lanes a macro was run on stay selected, for the next.
Macros are the app's, not a project's (`AppSettings.macros`, JSON, what isn't a step this
version knows left out), since a workflow is worth keeping for the next
score; so a step names lanes by pattern (`Flute*`), never by id. The first nine are run with a
key each, ⌃1 to ⌃9 as the app comes (`KeyCommand.macros`, `runMacro1` to `runMacro9`: the user's
to change, as macOS may give ⌃1–9 to Mission Control's desktops), and each of those can have a
button of its own on the editor's toolbar, the Instruments tab's or the Audio tab's (`BarItem.macro1` to `macro9`,
`BarItem.macro`: a toolbar's items are an enum saved by name, so a button is its macro's place in
the list, as its key is), under the macro's icon (`LaneMacro.icon`, one of the app's by its name:
`macroIcon`, chosen from `macroIcons`) with its name and key as the tip; it is there only while
there is such a macro, offered in Customize Toolbar… likewise, and greyed out while what its steps
are done to isn't showing (`macroAction`: steps for lanes run in the Instruments tab, steps for the
recording's anchors in the Audio tab, a macro of both in either; its key and its row of the menu
go by the same). A toolbar draws them wherever it is from `MacrosScope` (over the window,
as `KeyMapScope` is: `BarItemIcon`, `barItemTitle`), so the controller keeps no list of them. The
pin beside a macro's name puts its button on the Instruments bar, the Audio bar for one that is
all the recording's (`ToolbarLayout.added`: before
the bar's end, a rule setting the macros apart) or takes it off every toolbar (`without`), and as
the list changes in the dialog the buttons follow their macros (`macrosMoved`: one moved up takes
its button with it, one deleted takes it away). A menu of all of them is an item too
(`BarItem.macros`), and like Script's is on no toolbar until it is added: a toolbar comes with the
tools everyone uses. One that asks for bars asks in a dialog that takes only bars the macro can be
run with (`LaneEditing.checkMacro`). The dialog keeps what is changed as it is changed, and its Run
tries the macro on the project under it. Its examples are `LaneMacro.examples`, named in the
user's language when one is added.

A macro's steps are a graph, and the dialog shows it as one: each step a node on a canvas
(`_Graph` in `macros.dart`: `_Node`, its head the step's number, what it does and its ×, dragged
by it; its choices under), a wire from a node's right to another's left saying the second is done
after the first (`MacroWire`, `LaneMacro.wires`; `_WirePainter`'s curves, the dot at a wire's
middle taking it away, `_WireCut`). A wire is drawn by dragging from a node's right port onto
another node, and one that would close a ring is not taken (`canWire`). A macro with none kept is
a chain, each step after the one before (`wired` null: every macro from before the graph, and the
examples), and stays one as steps are changed; adding, wiring or cutting keeps the wires
themselves (`withStep`, after the node selected; `withWire`, `withoutWire`; `withoutStep` wires
what led into the step taken away onto what it led to). A node is where it was dragged to
(`MacroStep.at`) or where the graph's own layout puts it (`grid`: a column for how deep it comes
after others, rows as numbered). The canvas pans by scrolling or dragging its ground and has no
zoom; the dialog is wide for it (`AppDialog.maxWidth`).

The wires are what lets a macro go on without waiting. Its script is written in the order its
steps are done in (`order`): one that honours every wire, the lower number first where none says,
the steps that wait for the recording after all that don't, so the check, which reads the lines
top to bottom, finds what a run would. A macro with nothing to wait for is run as before, at once
and as one Undo step. One with a step that hears the recording
is run in two lots (`stages`, `LaneEditing.runMacroReady`): the steps that neither wait nor are
wired after one that does are done at once, their own Undo step, while the recording is being
heard (`LaneScript.run`'s `only`: the lines to do, the rest left for later; the whole is checked
first), and the others when it has been, a second step, as Align's anchors are. So lanes wired
apart from the hearing are curated while it goes on, and wired after it they wait for it. `match`
goes by what a `hear` wired before it heard, so a Set Anchors As Heard with none says so before
anything runs (`MacroFault.heard`). What only the hearing finds (a recording that can't be read)
leaves the first lot done. A test runs both examples in one macro, unwired: the lanes are
curated while Align's progress is still showing, the anchors come after, and Undo takes them
back apart.

The first of them is Auto-Curate itself, a step for each thing it does: Show Where Playing
(`follow all bridge 1`), then fitting the frame in its three steps, Hide Least Important
(`thin all phrase 4`), Show Again Where It Fits (`refill all`) and Remove Lone Bars
(`remove lone in all`). They are what the button does, taken apart, and leave the same lanes:
`follow` makes a lane where its part plays (`LaneScriptHost.playing`: the bars its instrument
sounds in, a condensed pair's both players'; null for a lane that follows no part, a PDF score's
blank one, which is left as it is), rests of so many bars bridged (`autoCurateMeasures`), the
whole lane or only the bars given; each of the three asks the host for one step of the fitting
(`LaneScriptHost.fit` with a `FitStep`: the controller's asks `CuratedScene.fitStep` for the
video's frame with the score's salience, an instrument as its lanes asked for show it, and
gives each lane its instrument's stretches), which the script takes off the lanes or, a
refill's, draws on. What the thinning hid is the host's to remember (`_ScriptHost._cuts`, a
`FrameCuts`), and a host is a run's: `refill` and `remove lone` go by what was thinned earlier
in the same script, and do nothing without. `fit` is the three in one statement (Fit to Frame,
one step of a macro), as `auto` is `follow` and `fit`. Bridging is `follow`'s and not a step of
its own (`bridge rests` would fill a blank lane's gaps too); where Auto-Curate isn't offered
(`canAutoCurate`: a PDF score, unless the setting allows) each of them says so (`curates`). A
test runs the macro, and `follow` with `fit`, against the button (every lane, one lane,
condensed pairs, a smaller frame, a piano's staves in lanes of their own, one of them with the
flute), and the engine's holds the three steps, each with something to do, to `curatedToFit`.

The second is the Audio tab's Align, the same way: Hear the Recording (`hear`), Set Anchors As
Heard (`match`) and Snap Anchors to Notes (`snap anchors within 0.05`), which are what
`SyncEditing.align` is made of (`_hear`: the recording's notes and the repeats it is played
through; `_match`: the anchors, on an isolate; `_snapped`), so they leave its anchors. Hearing
takes a while, and a script runs at once or not at all, so a script that hears (`LaneScript.waits`)
is made ready first (`LaneScript.ready`: the host's `hear` and `match`, once whatever asks, with
nothing changed; what can't be had is a problem at its line) and then run with what that got
(`ScriptReady`), `match` putting the anchors in place and `snap anchors` moving them as it does
(`LaneScriptHost.setAnchors`, `snapAnchors`). The controller does both in one call
(`LaneEditing.runScriptReady`, `runMacroReady`, which the Script view and every way of running a
macro use; `runScript` itself never waits), under Align's own progress and guard
(`SyncEditing._whileAligning`: one at a time, `aligning` for the Audio bar's button), and runs
nothing where the recording or the project was changed for another meanwhile. `align` is the
three in one, snapping where the Audio tab's Snap to Notes is on, as the button does; a macro's
Snap step is written only then too (`MacroContext.snaps`: a comment in its line's place keeps the
steps' numbers), which is how the example stays the button whichever way the project is set. A
step for the recording names no lanes (`MacroAction.onLanes`). A test runs the macro and `align`
against the button, snapping and not, on a recording made for it (`AudioTrack.forTesting`'s
`notes`: what it is heard as).

**Editing the score's texts is deprecated and unreachable.** No menu, toolbar button,
dialog or double-click changes a text any more; add nothing to it. The engine and the
controller keep it (`EditorController.editTexts`, `textEdits` in `EditState` and the project),
so projects with text edits still open and engrave as saved, Undo steps through them, and
Replace Score carries them over. A double-click on a text does nothing.

**Widgets change the document only through `EditorController`** (and its parts). They may
read the models (`curation`, `sync`) to draw them. The Edit menu, the keys and the toolbar's Remove
act through `EditorController.commands` (`EditCommands`), and a menu item is enabled by the same
`can…` its command checks, so what the menu offers is what the key does.
The controller notifies at every move of a drag, so nothing large rebuilds on it wholesale: the
page, the toolbar, the score view, the bottom panel, the lanes and their names each rebuild through
a `Select` (ui_kit.dart) only when what they show changes; painters listen for themselves.
Resizing the window rebuilds nothing either: a layout builder returns children built outside it
(the same widgets, so only laid out again), and only what changes with the window's size reads
`MediaQuery.sizeOf`. The score's `SpacingPlan` and
`KeyColumnPlan` are made again at each new size, so they work a segment's keyframe out only when a
frame first needs it. The lanes repaint at every frame of playback and read the controller for
each lane, so what they read is kept until what it comes from is replaced: `laneParts` and
`condensable` (the score, order, pairs and condensed set are always replaced, never changed in
place), and each lane's runs of bars played (`_activity`, per score and pair).

**One Undo for the whole document.** The controller keeps its own edits (names, texts, pairs,
condensing, order, fonts, engraving options, the MIDI tempo map and the anchors behind it) as one
`EditState`, `_doc`, which opening takes, Undo puts back and closing empties whole; the models (the
curation, the sync, the images, the captions) keep theirs, and `_editState` reads them from there.
After every change the controller compares the
document's `EditState` (everything a project saves but the view: lanes, transition, sync,
MIDI, names, texts, condensing, order, images, fonts, engraving options) with the last one recorded; a difference is one step. A gesture is one step: wrap it in `beginEdit` /
`endEdit`. The models keep no history of their own. View settings (staff size, grid, playhead)
are not edits.

**Condensing adds staves; it never moves any.** Each pair of players that can share a staff
(the built-in ones, and the user's own: `CondensingOptions.pairs`, where the user's win)
gets a part of its own, written into the MusicXML before engraving (after the text edits,
so it copies them) and appended after every other part, so every staff number stays as it
was. Verovio engraves it in the same system as the rest, so it lines up with them. The
shared staves are always engraved; which pairs are condensed is an edit (`condensed` in
the project and in `EditState`), and switching it only re-plans the layout. The user's
pairs (`pairs`, format 3) are an edit too, but change the engraving: making or removing one
re-engraves, as a text edit does, while the lanes follow at once (the pairs are known
without engraving). The scene shows
a shared staff while both players are shown, and the player's own staff otherwise; a hidden
one waits on its twin (`SpacingPlan`'s `twins`), so they swap in place. Its texts carry the
`cond-` prefix (`Condenser.idPrefix`) on the original's id, copied after the text edits, so an
edit of the original is in the copy too. A slur or hairpin in a shared part keeps both of its ends or neither. Any two
single-staff instruments with the same clefs, transposition and meters throughout, and as many
bars (the shared part is written bar by bar from both), can pair
(`Condenser._writtenAs`: every change of those, where it takes effect, read for what it
means): the shared part takes the first player's attributes, and where the second is
written in another key its bars are spelled again against the first's (`Condenser._respell`). A
condensed pair is one lane: `Curation.join` keeps the second player's lane equal to the
first's (an edit of either is an edit of both; joining unites them), and the Instruments tab
shows only the first (`EditorController.laneParts`), named for both.

**The instruments' order is a layout, not an engraving.** Verovio engraves in score order,
but every staff is drawn on its own (Verovio's brackets and system labels are left out; the
frozen zone draws a brace for an instrument on more than one staff, `StaffBrace`; its staves
move as one, as far apart as Verovio put them, where cross-staff notes were placed, a staff a
region leaves out taking no room, and its barlines run on between the staves shown, a
`StaffJoin` without the starting line; `ScoreRenderer.barlinesThrough`), so the
preview stacks them in `CuratedScene.partOrder`: the user's order (hold a lane's name in the
Instruments tab and drag it, or its ⋯ menu), then any part it lacks in score order. Changing
it only re-plans the layout, like condensing. It is an edit (`partOrder` in `EditState`, and
in the project from format 5, empty for the score's order); the lanes follow it
(`EditorController.laneParts`), and a condensed pair moves as one.

**Sections are grouped as printed when asked** (Project Settings ▸ Sections ▸ Group sections,
`EditState.groupSections`, an edit saved from format 17, off for a new project; `CuratedScene.sections`,
in `SceneSettings`).
A section is a run, in the instruments' order, of two instruments or more of one
`ScorePart.section` (woodwinds, brass, percussion, voices, strings; keyboards, harp and guitar stand
alone), or of one the user put in a section of their own (a family's lone instrument is otherwise
left bare, as printed; the editor gives a bracket dragged down to one instrument a section of its own). Families first, as exports group them every which way, then the file: where its part-list
brackets anything, an instrument it leaves out of every bracket stands alone too
(`ScorePart.bracketed`: no bracket, no barlines joined to it). Last, the user, in Project Settings ▸
Sections (`SectionsEditor`, under the switch): the instruments as staves in
lane order, bracketed as the score has them; a bracket's end dragged takes in or lets go of
instruments, a drag down the bracket column draws one, and instruments selected as lanes are
(⌘-click a range, ⇧-click adds) are bracketed or unbracketed by its buttons. A section is then any
name (`EditState.sections`, by part id: a family's name joins that family, `bracket-2` only those
given it, null none; an edit saved as `sections` from format 16, any name from 17;
`CuratedScene.sectionOverrides`); one put back in its own family's is no longer the user's, and
Reset gives every instrument its own. While a bracket is dragged the score behind shows it
(`EditorController.previewSections`, not an edit); letting go is one Undo step. Each section gets a
bracket (`StaffBracket`, the font's hooks at its ends; set out past the braces when one of its
instruments has them, the names then stopping short of it), its barlines run on between its staves
(not the voices', which leave room for words), and the starting line runs through every staff
(`StaffJoin`). The room between staves changes as they come and go, so these are drawn each
frame, as an instrument's own are (a tile's barlines cross only its staff's lines): each barline's strokes
(`ScoreRenderer._barlineStrokes`) from where the staff above's end to where the one below's begin.
A section stays bracketed while any of its staves shows, one alone too; the bracket's ends follow
a staff fading in or out at either end, and it fades with the last.
Only drawn: nothing is planned or engraved again.

**Names can take their group's colour** (Project Settings ▸ Instruments ▸ Color names,
`EditState.colorNames`, an edit saved from format 19, off for a new project; `CuratedScene.nameColors`,
by part id, in `SceneSettings`). Each instrument's name in the name column is drawn in its group's
colour instead of the ink (a pair in its first player's). The groups (`EditorController.nameGroups`)
are the families' (woodwinds blue, brass yellow, percussion red, keyboards violet, voices green,
strings wood: `defaultNameColors`, each recoloured in `EditState.nameColors`), which can't be
removed, then the user's (`NameGroup`, `group-N`: added, renamed, recoloured, removed). An
instrument is in its `ScorePart.family`'s group (none for other families) unless the user chose
another or none (`EditState.nameGroupOf`, by part id; removing a group sends its instruments back
to their families'). This is not the Sections page's brackets. Only the name's layer is tinted
another colour (`StaffLabel.color`); the paragraphs cached in the ink serve every colour.

**The playback line can take a colour of its own** (Project Settings ▸ Instruments ▸ Playback line
color, above Color names; `EditState.playheadColor`, an edit saved from format 25, null for
`RenderStyle.pointer`'s blue; `CuratedScene.pointerColor`, in `SceneSettings`). It is the score's fixed
pointer, so the preview and the video draw it alike. The lanes' playhead keeps the accent.

**Bar numbers are drawn, not engraved** (Project Settings ▸ Display ▸ Bar numbers,
`EditState.barNumbers`, an edit saved from format 18, on for a new project, off for one saved before; `CuratedScene.barNumbers`,
in `SceneSettings`). Every bar's number as the score prints it (`ScoreMetadata.barNumbers`: MusicXML's `text`, else `number`;
none on an upbeat, a split bar's second half or a bar numbered as the one before; the ruler and Go to
count bars by their place, from the first bar number, below) is set at its
top left, small, italic and in half the ink, in a row of its own just above the room the staves
have (`_rowBottom`: the top margin), so it stays put however the stack
grows or shrinks. Only staves squeezed into a full frame reach up into it: then the row rises, and
never comes down. `_liftFor` keeps, per plan (and score size), the most the row has had to rise up to each 0.1 s
(the top two shown staves' ink, checked against each staff's highest ink first, so most steps cost
one lookup), worked out only as far as a
frame asks, so an edit costs the steps up to the playhead, and kept as it was while a gesture lasts
(`holdBarRow`, set by the controller as for the off-frame check; a video never holds); `_rowShiftAt` averages that over the next 1.2 s with smoothstep's bell as the weight,
so each rise starts and ends at rest, is done before the staves get there, and is still a function
of time. Drawn in the renderer's
overlay, so the names and frozen zone cover them as they cover the music.
While it is on, rehearsal marks leave the music too (their ids in `apart` with the tempo marks') and
stand in the row at their bar's left (`ScoreText.measure`, as edited), boxed, in full ink, bold
unless Typography ▸ Rehearsal marks gives a face, 1.8 staff spaces at its size; the bar's number
follows the box. Off, Verovio engraves them over the top staff as before.
That is a flag (Project Settings ▸ Flags ▸ Rehearsal marks in bar numbers:
`EditState.rehearsalInRow`, saved under `flags` from format 22, null taking `AppSettings`'s, on
until Save as default; `CuratedScene.rehearsalInRow`, in `SceneSettings`): off, they stay in the
music with the row on. Changing it only redraws (the display list made again); Flags ▸ Reset to
Default sets every flag in one Undo step (`EditorController.setFlags`).

**The first bar can be numbered other than 1** (Project Settings ▸ Display ▸ First bar number,
`EditState.firstBar`, an edit saved in the `display` module, null until set; not in a settings
file, being the score's own). One number moves both counts: the row's first printed number
becomes it and the rest move as far (`ScoreMetadata.barNumbersFrom`, a number's leading digits,
so "12a" stays lettered; `CuratedScene.firstBar`, in `SceneSettings`), and the bars counted by
their place start at it (`BeatGrid.firstBar`: `EditorController.beats` is the score's grid
`countedFrom` it, so the ruler, Go to, the toolbar's readout, every bar typed in a dialog and
Lua's `score.format` / `parse` and `score.bars()[i].number` follow; `score.bar_at` stays a place
in that list). Whatever shows a bar asks `EditorController.beats`, never the score's or the
sync map's own grid, which count from 1. Unset, the row shows the score's numbers and the count
is from 1, as before. The export dialog's From bar / To bar are typed in the project's numbers
and turned into places (`VideoExport.firstBar`); the score editor shows them through
`EditableScore.barNumberShift`, never written to the file.
Flags ▸ Centered lyrics (`EditState.centeredLyrics`, under `flags` from format 23 as `centredLyrics`, the flag's first spelling, null taking
`AppSettings`'s, off until Save as default; `EngraveRequest.centeredLyrics`, an Undo step that
re-engraves) centres each syllable, or an elision's syllables together, under its notehead, as
Verovio otherwise sets them from just left of it; one an extender follows stays there, so a
melisma's line runs on. The patched `curatedLyricCentre` option moves it in Verovio's syllable
spacing, before syllables are kept apart, so the music still makes room.
Flags ▸ Dynamics between staves (`EditState.dynamicsBetween`, saved in the `engraving` module, null
taking `AppSettings`'s, off until Save as default; `EngraveRequest.dynamicsBetween`, an Undo step
that re-engraves) centres a piano's or organ's dynamics, hairpins and text between its staves.
MusicXML can only say over or under a staff, so the patched `curatedDynamBetween` option, as
Verovio reads the file, sets MEI's `@place="between"` on a dynamic or hairpin (placement given or
not) or text (given) under any staff of a part on several but its last, or over any but its
first (then filed under the staff above, which Verovio places it from); Verovio centres it in the
room it leaves, clear of the music, dynamics of one `vgrp` (MusicXML's `default-y`) kept in line.
Curator keeps an instrument's staves as engraved (`SpacingPlan`'s steps), so the middle stays the
middle on screen. One over the lower staff is drawn with the upper staff: a region leaving the
upper staff out (Split Lane) leaves it out too.
While it is on, the texts that speak of the speed (`ScoreText.tempoRole`: a tempo mark; a change for a
while, "rit.", "accel.", "allarg." and the like; or "a tempo"; a pair's copy with them) are set apart from
the music (`ScoreDisplayList.build`'s `apart`; the display list and renderer are made again, lazily, and
the plan with them), and what they say where the playhead is (`_tempoSpanList`) is written at the
frame's left in that row: the tempo mark last passed, or a change in its stead from where it is
written until its dashes or bracket end (`ScoreText.extended`; Verovio draws them with it, so its
right edge is where), "a tempo" or another mark comes ("a tempo" itself shows the tempo again).
The words are as edited (no metronome mark), on the numbers' baseline, in the text font's italic at
the names' size, cut short with an ellipsis past their width; one gives way to the next over two
staff spaces of scroll. The off-frame check doesn't count either.

**Opening is all or nothing.** A project is read and validated (`ProjectState.fromJson`),
then engraved, and only then swapped in, in one synchronous step. If anything before the swap
fails, what was open stays open, with its path — so a later save can't write one project
over another. A recording that fails to load is reported, not fatal. Listeners never see it
half done: `_install` sets every part before anything notifies (captions last, as working out
their style can notify at once), and a controller disposed while engraving takes nothing on,
its recording included.

**A large score opens without stopping the app.** Everything slow about opening runs on other
isolates, so the window keeps drawing: reading the MusicXML and preparing it (`_prepare`, some
half a second for a big orchestral file), Verovio, a PDF score's whole layout (`_fromDrawnApart`:
its skeleton written, read and laid out as printed), the replacement read of Replace… and Edit…
(`_readApart`), and, for a new score that will be auto-curated (`measure`), what each bar plays
(`BarSalience`). That last one runs after the engraving, not beside it: isolates from
`Isolate.run` share one heap, and a second parse alongside Verovio's copying out made
collections that stopped the main isolate for a quarter of a second. Each step is said as it
starts (`LoadStage`, `EditorController.loadStage`), and the page's busy overlay shows it as a
bar creeping on to where that step ends. A PDF score's pages are read a screenful ahead of
what the preview shows (`CuratedScene.buffer`, each paint), and while a system drawn isn't
ready (`PdfScoreArt.isWaiting`) the preview says "Loading pages…". Still on the main isolate:
fitting a new score's lanes to the frame (`curatedToFit`, a few hundred milliseconds).

**Closing asks before anything goes.** Close (⌘W, or a tab's ×), Quit and the window's close button offer
to save unsaved changes first (`_ProjectPageState._confirmDiscard`), showing the project they are
in, once a save under way is done (what it wrote isn't asked about). A project's question is one at
a time: a close or a quit asked meanwhile (its × again, ⌘W, Quit from the menu bar) has the same
one, and its answer (`_discardAsked`). Its autosave is held from the question, and stays held after
Don't Save or Save as the project goes (`ProjectDocument.holdAutosave`), so what was let go isn't
written on the way out; Cancel, or a later question keeping the app open, lets it go on. Quitting
(`AppLifecycleListener`'s `_AppWindowState._exitRequested`) first asks what an editor open over the
window would lose (`QuitGuards`, joined by each editor's `DiscardGuard`: what its Cancel asks,
Discard Your Changes?, while leaving would lose anything: the score editor, the LilyPond editor,
the plugin and extension editors, the player map editor, an extension's sheet, and the PDF import
once it has read the pages or been changed; the newest first; one Cancel has up already is the one
answered; Discard discards there and then, as Cancel's does, whatever is asked next (a project's
Don't Save only lets the app quit: the project stays as it is until then), and once said is asked
no more: the editor leaves with nothing (with anything over it, a dialog of its own, LilyPond's,
Settings, another project's question, once nothing is, each answered as its asker decides) and
whoever opened it puts back what it kept meanwhile, a plugin's or an extension's Run (`DiscardGuard.discard`; the PDF import's
while the score is made, which can't be stopped, leaves with nothing once it is (made under the
question, it waits for the answer: `DiscardGuard.settled`; failing, it goes too), and whoever opened
it lets the score go: Edit…'s and Replace…'s replacement dropped, a new project's tab closed
unasked, told as Discard is answered so quitting asks nothing of it, `PdfImport.onLetGo`,
`ProjectPage.onDiscarded`); a Done waiting on its work (LilyPond engraving,
the PDF's bars measured) is dropped by a question put meanwhile, whatever its answer, or by Cancel
leaving, and Done again takes it; each leaves once, by its own route; what an editor's Done gave is
asked about the same way until it is in the project, `_ProjectPageState._onItsWay`: Edit…'s and
Replace…'s replacement engraved and "Replace with …?" asked, a LilyPond score put right in its
editor read as a new project, asked over its own tab (shown first, as a project asked about is;
under a dialog, whose tab that is, the question names its project instead: "Discard Your Changes
to “…”?", as its save question does, or as its tab does before it is read), Discard letting it go: the score as it was, or a new project's tab closed unasked there and then,
before any project is asked (its question saying nothing of a score; New LilyPond Score…'s asked from the window for the frame before its
page reads it); what is made while
the question is up waits for its answer (asked last as the replacement goes in, after any save
before it in the project's queue: `EditorController.replaceScore`'s `gone`, false then, its
import's warnings not said), and once the work is
in, the project's own question asks instead; closing its tab asks the same first), then each
project in turn, and Keep Editing or Cancel keeps the app open, an editor kept as it was. What a yes
stops (Cura's run, an export) stops once nothing more is asked (`QuitGuards.then`, run by
`QuitGuards.quitting` after the last question, dropped by `QuitGuards.stayed` as the app stays
open), Cura changing no project meanwhile (`QuitGuards.asking`), so a project's Save keeps what the
app quits with. Under a dialog
still up once the editors are asked (Settings, the PDF import making its score; not an editor its
Discard took away) the project asked about isn't shown (the dialog is its tab's): the question names it. One round of
questions at a time: another request meanwhile waits for its answer. On macOS every quit is asked of
Dart over the window channel (`AppDelegate.applicationShouldTerminate` → `MainFlutterWindow.askToQuit` →
`quitRequested`, answered by `_exitRequested`), not through FlutterAppDelegate's termination handler,
which takes a quit as granted from the moment it asks it, so a second ⌘Q while the questions were up
quit at once; a quit asked before Dart listens quits (nothing is open), one whose asking failed
doesn't. Logging out, restarting or shutting down (the quit event's `kAEQuitReason`) is answered later
(`.terminateLater`, then `NSApp.reply(toApplicationShouldTerminate:)` with Dart's answer), not
cancelled: cancelled, it stopped the logout outright, with nothing unsaved too. Windows asks the same way (`FlutterWindow::MessageHandler`: WM_CLOSE → `AskToQuit` →
`quitRequested`, the window destroyed by the WM_CLOSE posted on its yes), not through the engine's
exit request, which asks only while it takes the window for the process's last top-level one (any
other a file dialog's shell or an input method leaves let a close go unasked). Windows shutting down,
restarting or logging off is held up (WM_QUERYENDSESSION answered FALSE, `ShutdownBlockReasonCreate`
saying "Curator has unsaved changes.") while quitting would ask anything (`WindowChrome.setUnsaved`:
an edited project, or a [QuitGuards] editor open), and its questions are asked. Before asking, the
window is brought forward (`WindowChrome.bringForward`: out of the Dock or the taskbar, the app shown
if hidden), and on macOS a quit asked again while they are up brings it forward again. Quitting waits for a save under way before it asks (`ProjectDocument.saved`): a project being
written is still unsaved, and a copy being saved still embeds its recording from the scratch space
quitting deletes. A question that fails keeps the app open and says so ("Couldn’t quit."); what is let
go of on the way out (recordings, the scratch space, DAW Link, the window's frame) goes each whatever
the others do. On macOS the close button quits as Quit does
(`MainFlutterWindow.windowShouldClose` → `NSApp.terminate`), so the question is asked while the
window is still there. A dialog that goes when its work ends (`withProgress`'s, LilyPond's) closes
its own route (`closeRoute`), not the one on top, so a question put over it meanwhile stays up for
its answer. A new project whose work is in no file starts unsaved
(`ProjectDocument._imported`'s `unsaved`), so closing it asks: File ▸ New Project's, New
LilyPond Score…'s, a PDF's (its layout is the import's work) and a LilyPond score's put right in
the LilyPond editor as it was imported. One imported from a score file as it is (MusicXML, MIDI,
LilyPond as LilyPond engraved it) is that file, and starts saved, as a project opened does.

**A project changed on disk is read again in place** (another Curator's save, a sync folder's, a
script's). Its file's folder is watched (`ProjectWatch`, `Directory.watch`: a save, Curator's
too, renames a file over the project, which a watch of the file itself wouldn't outlive; one that
fails made again a second later, doubling to 30 s while it hears nothing), each change said once
they settle (400 ms), and the file looked at every 5 seconds anyway (a share
whose changes the system doesn't tell) and as Curator comes to the front. A file is told apart by
its size and time, then a SHA-256 of its zip's central directory (every entry's name, size and
CRC; ZIP64 too: `FileMark`), so one written back the same (a sync client touching it) is no
change. The document (`ProjectDocument`) keeps the file as it last read or wrote it (`_known`)
and as it was found changed since (`_seen`), looked at in turn with opening and saving (its
queue), so its own save, or autosave, is never taken for one; the page is told once
(`onChangedOnDisk`), again only when it changes again. One still being written (its size or time
moving over 250 ms, `ProjectDocument.settling`, or gone and back) can't be told yet: looked at again, an autosave leaves
it, Save asks. Found changed, once its tab shows and nothing is over the project or under way
(`_mayReload`: a dialog or an editor, Cura, an editor's work on its way, an align, recordings
loading, a save, a DAW writing a file, the DAW followed playing, which a reload would stop and
move back; looked at again each second), it is read again in place (`ProjectDocument.reload`):
with nothing unsaved unasked, else asked Reload or Keep Mine (Esc: asked again as its tab shows
again, Curator comes to the front, Save is pressed or it changes again; Keep Mine sets the file
aside, the next save writing over it; a Save pressed while it is asked or read again, quitting's or
closing's, waits for that, then saves as it leaves the project). The tab, the playhead, the score's and the timeline's zoom
(within the piece as it now reads, `TimeViewport.keep`) and whether it plays are kept; its Undo
history and what is selected go, as opening's do; its notices are said as opening's, and plugins
told `project.opened`. A reload replaces only the edits it was decided over (`reload`'s revision:
nothing unsaved then, or Reload chosen then, Save's choice done once it may be): edited since, as
the gesture ends, as the file is read or engraved (`openProject`'s `installing`), it gives up,
nothing replaced (`EditedMeanwhile`), and asks; an edit made as its recordings load is unsaved
after (`installed`). One that doesn't read (a newer Curator's, a locked file) stays changed
(`reloadFailed`: Couldn't reload said, with Try Again, and Save's Reload reads it again; never by
itself until it changes again). Nothing is
written over a change made elsewhere: an autosave doesn't (held back, said once a change by the
autosave after the one that found it, `onAutosaveHeld`, while its tab shows and no question is up),
Save asks first, and a save looks again just before it moves its file in (`ProjectFile.write`'s `over`, the file as last read or
written): one put there meanwhile is left (`ChangedOnDisk`, then told or asked; one only written
back the same written over), and what it wrote is marked as it was moved in, so one put there
after is a change. Each save writes a file of its own beside the project
(`<path>.<pid>-<random>.saving`, the project's name in it cut short where the whole would pass
255 bytes of UTF-8, the most a name may have on Linux: `ProjectArchive._savingStem`), puts it on the
disk through the handle that wrote it (on macOS past the drive's own cache too, where fsync leaves
it: `F_FULLFSYNC`, `FileNative.putOnDisk`), and refuses one gone meanwhile or not the size it wrote
(It changed as it was saved.), so two saves of one project at once (two Curators) never mix. Nor is
a project moved or deleted while open made again
where it was: autosaves are held while its file is gone, said once, and go on once it is back;
Save writes it there, as asked. What saves cut off left beside it (a crash, a quit by force, the
power gone), untouched for a day, a save removes first (`_sweep`: those named after the project, a
`.saving` of a Curator before 0.11 too; one being written is written to all along, a file of any
other name left). A project opened through a symbolic link is saved through it, the file it leads to
written and the link staying one (`_through`); on macOS the new file takes the replaced one's
extended attributes (Finder's tags), access list and permissions before it is moved in
(`FileNative.keepMarks`: `copyfile`, `chmod`; file_native.dart, which the web player, saving
nothing, has none of). Its check is the project file test's (a change told by the folder's watch, the
poll an hour off; read again with the tab, the playhead and the zoom kept; edited as it is read,
given up; a document's own save and a file written back the same no change; an autosave over a
change, or a file still being written, held back, told once, and said once by an autosave after;
a file that doesn't read; a file changed as a save moves in left, one gone as it is written
refused, two at once each whole; a file deleted, autosaves held and said, Save writing it; autosave
held while Save? is asked; a name as long as a name may be; what cut-off saves left a day ago
removed, not one being written nor a file of another name; saved through a link, the link kept and
its file written, on macOS an extended attribute and the permissions kept).

**A player map shows who plays** (the toolbar's Score / Player Map switch, View ▸ Show Player Map /
Show Score, ⇧⌘M; `AppSettings.playerMap`, not an edit). In the score's place (the score kept offstage,
so it comes back as it was, and shown while the music plays what the Video tab's View lane has), the stage the players sit on, as Beethoven 9's orchestra view has it:
`PlayerMap`, the project's (`EditState.playerMap`, an edit; the optional `playermap` module, so an
older Curator opens the project without it and keeps it), sections of dots on a stage of its `aspect`
(16:9 by default; places 0–1 across and down, dot sizes and label heights normalized by the stage's
shorter side, and refitted to the video or view aspect ratio when drawn via `PlayerMap.fittedFor` /
`fittedTo` so every frame ratio and split/inset pane fills cleanly without letterboxing), each section a name, a colour, a size and its seats,
linked to an instrument and maybe one of its staves (`PlayerLink`); a seat may link its own (Flutes 1
and 2 one section, a seat each). A frame of it is a function of time as the score's is:
`PlayerNotes` holds what the score says (`soundingNotes` with unpitched percussion, and
`ScoreDynamics`, read once on an isolate when the map is first drawn (a static entry: a closure made
in a method would carry the controller): each instrument's and each staff's notes in quarters, in
order, ties joined, a chord one note, as loud as its dynamic), and `PlayerPulses` how a performance
plays it: made in no time (a performance is another at each beat dragged), it puts an instrument's
notes in seconds the first time its level is asked (pass by pass through the timeline, so a repeat
swells again; already in order, so nothing is sorted), and depends on nothing a map links, so the
project's map and the one its editor has ask the same pulses. Each note swells its players as
far as it is loud (`PlayerPulses.strengthOf` its dynamic: a mark holds until the next, mf before
any; a hairpin ramps to the mark it reaches, or a step on; sf, sfz, fz a moment's, fp and sfp a
moment then piano; dynamics are a part's, whatever staff they are written on) and fades them over
about its length (`PlayerPulses.envelope`: 25 ms up, then 0.15–3 s down, quickly at first), a held
note leaving them a little lit. The swell is gentle (`_swell` 0.35 of a dot's size, a faint glow, a
little lighter); a PDF's score has no notes, so its map never swells.
Smart Seating (`PlayerMap.smart`) seats the score's instruments for the stage's `aspect` (portrait stages split wide wind/brass/percussion rows into two), found by name and sound
(`_Seating._role`: by name, an instrument's own name before a word several share, so the string
basses are looked for after the winds and brass ("Contrabassoon" and "Contrabass Clarinet" are no
basses, "Tubular Bells" no tuba, a choir makes "Bass" a voice — wind/brass/string range words like
"Alto Flute" or "Alto Saxophone" don't count as choir); plural, prefix, and multilingual string names
and sound ids are recognized; a name that says nothing, one in
another language, by its MusicXML sound id; its family last, a plucked string no violin), counting players from the
name ("Horn 1.2" 2, "Trumpets I–III" 3, "2 Flutes" 2), a staff each where they are as many: American
(violins I and II at the left, violas and cellos at the right, basses behind the cellos), European
(violins either side, basses at the left) or an ensemble's bows in score order, as many bows as hold
them, each about as wide; the strings a fan of sectors as wide as their players with clear angular
aisles between them, two or three rows
deep, their names inside it (ray-marched past blocking seats, never crossing the conductor); basses
and keyboards and harp on either side outside the fan with clear radial separation, their names
centred above them; winds,
brass, percussion and voices (on risers, names over them) in gently curved rows behind, pushed back
where their ends would meet the sides; soloists in front. Each section keeps its `SeatPlan` (rows, a
ring's sector, bows: how it is seated, in the section's JSON as `plan`) and Smart Seating's (`auto`:
`true` while it is the plan, moved and scaled with the section), and its name goes by the plan,
clear of its dots. Fitted to the stage names and all (up to 1.2 times wider than planned, the
dots round and never bigger than 0.07 of the stage's shorter side, so a few players aren't blown up), then
seated again with names as wide as that scale makes them; names moved apart where they would
overlap. A name's width is guessed from its characters (`SeatPlan.labelEms`: a Chinese, Japanese or
Korean one an em, any other a little over half), for the seating, for making room and for the
editor's clicks alike. Edit… opens the editor: a section dragged moves with its name, a name alone, a
player alone in Players mode, never off the stage (`MapSection.dragged`; a place far off it is one
the reader brings back, `_place`, not one it refuses: the module is a known one, so refusing would
keep the whole project from opening); arrows nudge (⇧ further), Delete removes, ⌘D makes another of
the section where there is room (`PlayerMap.adding`, as Add Section does), a double click renames,
and a player who plays nothing is a ring. Its own Undo while open, a run of the same thing (a drag,
a name typed, an arrow pressed again, the size slider) one step (`_run`); Done one Undo step. More,
Fewer, Remove Player and Auto / Rows / Arc / Line (Auto, back to Smart Seating's plan, only for a
section it seated) seat the section anew by its plan (`MapSection.withCount`,
`arranged`; a fan stays a fan, a moved name keeps its distance; a section from before plans seen as
its rows), and `PlayerMap.roomFor` moves each section it would now cover (not one it covered
already, set there by hand) the shortest way clear, away from it, those in turn, and shrinks the map
where it would leave the stage, or reach further off it than it did. The map is painted in a
repaint boundary of its own (a frame of a performance paints nothing round it), its names laid out
once for every painter (`_label`). A map travels as a `.cpm` (JSON: format,
version, map); imported, its links are found again among this score's instruments by name, else by id
while the name agrees (`PlayerMap.relinked`), and Replace Score carries it as the other part ids
(`ScoreSwap`). A web page has it in its project: `WebPage.view` says what the viewer sees first
(`PageShows`: the Video tab's views as they come, the score throughout, or the map in its place) and
whether they may switch (the export's View row, with a map or a score whose notes can be drawn in
rows; As in Video tab only where the View lane has views the page can show, and with Viewer can
change off the page keeps to them; MIDI View, `PageShows.midi`, the score's notes in rows
throughout, for a score that is notation, see *A score has a MIDI view too* below; a MIDI
project's score is named MIDI View there and on the page; a page written before the row says
`playerMap`, the map or not, and one without either follows the views), and the player reads the
notes and dynamics itself the first time it shows the map, again for each recording's timeline. In a video only as the Video tab's View lane has it (below).

**What changes over a performance is automation** (`Automation`, the project's: `EditState.automation`,
an edit; the optional `automation` module, `{lanes: {<target id>: lane}}`, so an older Curator opens
the project without it and keeps it). A lane sets one thing, its `AutomationTarget` (an id, a base
value where nothing says otherwise, its values as JSON), and is of one of two kinds: a `StepLane`,
values held over stretches of the score (`AutoStretch`: score quarters as curation's regions are, so
they stay with the music when the sync changes; a value; a change of `fade` seconds, 0 a cut),
kept in order and never overlapping (`painted`, `reshaped`: one put over others cuts back what it
covers, as a region drawn over a lane does); or a `CurveLane`, a number through points along the
score (`AutoPoint`, linear, smooth or held to the next). A lane of a target this Curator doesn't
know is kept as JSON and written back as it came (`Automation.foreign`). A step lane in a
performance is `TimedSteps` (`StepLane.inTime`): each stretch once in every pass that plays it (a
repeat shows it again), the base between, one held from the start shown from before it (nothing
changes on the first bar); each change centred on its edge, as long as the stretch coming in says
(going back to the base, the one going out), never longer than the time to the changes either side,
eased (half a cosine); `at(seconds)` the two values and how far between. The first target is
`SceneViews.target` (`view`): what a frame shows, a `SceneView` (score, player map, both side by side
with the map on any side and its share 20–60%, the map inset in a corner, 20–50% of the
height, or the MIDI view: the score's notes in rows where the score is, `ViewKind.midi`), whose
`place` says where the score and the map go in a frame, and whether the score is its rows. A split at the left or right
lays the score out at its own width and the frame's height; above or below, at the frame's height
and scaled into its room, so its staves are as they are full-frame, and the scene keeps the plan
(and the bar row's rises) of the size before too (`_otherPlan`, `_otherLift`), so a change between
two views draws both without planning again; its tiles stay at the frame's pixel ratio whatever the
scale. `paintViews` (`scene_views.dart`, no dart:io) draws a frame from it: one view, or two each in
a layer added by their shares (`BlendMode.plus`, exact on see-through paper too), the map on paper
(an inset one on a card edged in ink) fading at the end with the score (`CuratedScene.endFadeAt`); a
view with the map is the score alone where there is no map, as the MIDI view is where there are no
rows to draw (`SceneView.where`). The preview (`ScoreView`), a video's frames (`VideoExport`: the lane as
it was when the export began, in the timeline shown, the notes read for the map before the first
frame, `PlayerMapEditing.notes`) and a web page (`PageShows.views`: the export's default where the
project has views and a map, the viewer's Auto beside Score and Player Map where the switch is
theirs) all draw through it. The preview handles images,
spacers and its menu only while the score is in its place (`AutomationEditing.scoreInPlace`: the
score or an inset map, nothing mid-change, on the toolbar's Score page: `EditorController.onScorePage`),
kept up as the playhead moves and the switch is set. Only then does an image go in at all
(`ImageEditing.canInsert`: a drop, Paste, Add Image…; a drop elsewhere is told Images go on the
score), and an image selected is let go of as the score leaves its place. On the toolbar's Score
the preview follows the lane; on its MIDI View and Player Map it does while the music plays
(Curator's, or a DAW's followed: `Playback.runs`) and the lane has a view
(`AutomationEditing.playsViews`), and stopped they show the rows throughout and the map alone
again (`rowsThroughout`; the window's `PlayerMapPanel`). The Video tab
(`BottomTab.video`, `video_panel.dart`) holds the lanes: View, a `SpanLane` that paints, each
stretch in its view's colour, drawn, moved, trimmed and erased with the lanes' tools (live: a drag
one Undo step), Add View at the playhead; its toolbar sets the stretch selected (view, where the map
goes and how big, its Crossfade) or, with none, the view Draw paints (`AutomationEditing.drawing`);
Delete, ←/→ and [ ] act on the stretch selected (`EditCommands`). A new target is a class beside
`SceneViews.target`, added to `automationTargets`, a lane in the tab and whatever reads it.

**Each project is a tab, and Home is one too.** `AppWindow` holds Home and every project open
(`_OpenProject`, a `ProjectPage` each: its own controller, document, keys, drops and messages,
its own `ScaffoldMessenger`); `ProjectTabs` shows once one is. Open…, Open Recent, Open Sample, a
drop and the Finder open in a new tab, or show the tab where that file (or the sample) is open
already. A page whose tab doesn't show is kept as it was left, out of sight (`Offstage`), its
tickers stopped and its focus let go (`_AppWindowState._tab`); leaving it pauses its playback and
closes Find Phrase and the Engraving window (one at a time, over whichever tab shows). There is
one menu bar (on macOS one `PlatformMenuBar` may be built): the window builds it for the tab
showing, from that page's state, and a page says when what it offers changes (`onMenusChanged`).
Show Next / Previous Tab (⌃Tab, ⌃⇧Tab: Window on macOS, View elsewhere) go round the tabs, Home
among them; past the window's width the strip scrolls, and to the tab showing when another does (`_ProjectTabsState._reveal`). A project's tab dragged along the strip changes places with those it passes (`ProjectTabs.onMove`, `_AppWindowState._moveTab`: the order of `_projects`), following the pointer over the others, which slide aside. View ▸ Show / Hide Tab Bar (⇧⌘T, `AppSettings.tabBar`) hides the strip, the editor's toolbar
taking a button that shows it again meanwhile (`AppIcon.tabBar`); Show All Tabs (⇧⌘\) shows it again. The strip folds up under the menu as it goes, still painted
(clipped, kept in the tree), and the window has a background under everything: a place left
unpainted, even for a frame, shows the window's black backing. AppKit's own window tabs are off
(`MainFlutterWindow.awakeFromNib`: `allowsAutomaticWindowTabbing`), or it would add items of those
names to View for tabs of windows the app doesn't have. Before the Flutter view is made the runner
guards FlutterMacOS's back-buffer cache (`BackBufferSizeGuard`): it can hand a frame a surface of
the window's size before a quick resize (Zoom, a drag), which crashes the app on the raster thread
(flutter/flutter#185394); one of the wrong size is dropped and the engine makes another. Closing takes the tab away at once and the page drops its editor
(`ProjectPage.closing`); the page itself goes once `ProjectDocument.close` has run (after a save
under way), the tab after it showing (or before it, or Home). A project that doesn't open says
why and its tab goes. A score opened again while its project isn't saved yet shows that project's
tab (`_OpenProject.file`); a file the system asks to open while a dialog is up waits until it has
gone (`_openFromSystem`): on macOS those the Finder hands over (`openFiles`, `takePendingFiles`),
elsewhere those the app is started with (Open with ▸ Curator, a file dropped on curator.exe: `main`'s
arguments, `_launchFiles`); Save As onto a project open in another tab is refused. Two projects open on one recording file (a linked one) share SoLoud's one
sound of it, which the last to let go disposes (`audio_track.dart`'s `_holders`).

**The toolbars are the user's** (View ▸ Customize Toolbar…, or a right click on a bar; as Firefox's
Customize Toolbar). There are four (`BarKind`): the editor's, above the score, and the timeline's,
one for each of its tabs (Instruments, Audio, Video: the bar is another toolbar as the tab
changes). Each draws a `ToolbarLayout` (`AppSettings.toolbarOf`, the same for every project, saved
only once it is other than the app's own, `ToolbarLayout.standard`; the editor's under `toolbar`,
the others under `toolbar.audio`…): its items (`BarItem`, by name) left to right on the bar and top
to bottom in the menu at its end (»); those in neither are the ones left to add. An item is a
control of some toolbars' own (`BarItem.on`: the time, the view's switch, the Export menu and the
score's size on the editor's; the lanes' tools, the zoom and the speed on the timeline's; a tab's
tools on that tab's) or a button doing one of the app's commands, which any toolbar takes
(`BarItem.command`: an id of the window's `does` table, so it is greyed out exactly while the
menu's item is, and does what a plugin put around it, `Plugins.doOwn`); a flexible space and a
divider can be there any number of times, everything else once. A layout holds only what its
toolbar can (`ToolbarLayout`'s factory, `moved`).

A toolbar is a `CustomBar` given its layout and a `BarItems`, which makes each item in two forms:
on the bar (`item`) and as rows of the menu (`entries`: a command a row, the Export menu its two,
the ratio its choices; a field or a menu of its own the control itself after its name,
`BarItems.control`, the menu staying open). `BarItems` itself makes what any toolbar takes (the
commands' buttons, spaces, dividers); `EditorToolbar`'s `_EditorItems` and the timeline's
`PanelItems` (one for the tab shown, in `PanelBar`) add their own. An item with nothing to show now
is null (`item`): Manage assets… without Attach Image, plugins' buttons with none, the tools of a
selection with nothing selected (those fade in and out, `BarItems.fades`), the sync's with no sync
edited. The bar's first flexible space is where a toolbar says what it has to say: Saving…, what
is selected in the lanes, the anchors selected, that there is no player map.

The bar is a `ToolbarStrip`: every item as wide as it likes, what is left shared among the spaces,
and when they don't all fit the last ones left out: laid out still, so they come back as the
window widens, but not drawn, hit, read or reached by Tab, and told to the toolbar after the frame
(`onFit`), which puts them first in the menu. So a bar never runs past its width, however many
items it is given. A divider shows only between two items that do (of those between two spaces):
with the tools around it gone it is too, and it is never the last thing before the cut.

While one is customized (`ProjectPage._customizing`, `_customizingPanel`; Esc, Done or the menu
item again ends it) `ToolbarCustomizer` covers the editor (kept under it, as it was) with the
timeline's bar under the editor's, a switch for which toolbar it is (the timeline's own switch
chooses too: its tab's), what that toolbar can take and its menu's list. That toolbar's items do
nothing and are dragged (`BarDrag`, Flutter's `Draggable` / `DragTarget`): onto the bar, where a
mark shows the place (`RenderToolbarStrip.placeAt`), into the menu's list, or back onto the panel,
which takes an item off; the other bar is there to be seen. Every change is `ToolbarLayout.moved`,
set at once; Restore Defaults is the app's own layout of that toolbar. Out of that mode a right
click on an item moves it to the menu or takes it off. What isn't there now keeps its place,
empty.

**Replacing the score keeps the project.** Another score file picked by Project Settings ▸
Project Info ▸ Score ▸ Replace… (read over the settings window, refused past `ScoreFile.maxBytes`
as on opening: `EditorController.prepareReplacement`), another PDF picked there (set out in its
own import first, which takes the window, nothing carried into it from the open score), or what
Edit… hands back (the score editor's MusicXML, or a PDF's import set again) is engraved with the
project's edits carried over to it (`EditorController.prepareReplacementWith`, `ScoreSwap`), and
only then swaps it in, like opening, keeping the recording, the path and the view
(`replaceScore`; the score engraved again since it was made, by an edit or Undo while it waited
its turn (or still being engraved so), or another one opened, it says so, as making it does: put
in, it would undo that; engraved
again with nothing edited (the app's engraving defaults changed) it goes in, engraved anew as they
are: `EditorController._stillFor`, by the editor's count of scores put in and its edit revision,
taken with the project's state it carries, so edits made as it is engraved go with it; its
tab closed meanwhile, it goes unsaid; its "Replace with …?" and its import's warnings wait for
closing's questions for its tab (its save question, a Save panel: `_ProjectPageState._closeAsked`,
never in its turn, closing's save queued behind it), asked or said only if the tab stays, a frame
waited for first so a close decided as it goes in is seen; a close asking nothing, its work let
go, goes there and then, before whoever let it go goes on). A score file makes the project a score's, a PDF a PDF's (`ProjectState.kind`,
`pdf`). A PDF's replacement holds the pages it is drawn from (`ScoreReplacement.pages`): the open
PDF's when its import was set again, kept open; another's, which take their place once it is put
in, and are closed with it when it is declined or another score was opened meanwhile
(`discardReplacement`); if it can't be made, the caller still holds them (the import, open on
them to try again), as it does a new project's pages that `openPdf` couldn't open. Instruments are matched by id and name, then by name (an
instrument added above renumbers the rest), then by id (renamed); lanes, names, pairs,
condensing, order, sections, name groups, a lane's split and each one's room (a staff's too,
by its lane's id) follow them, and an instrument only in the new file is curated as on
import. `ScoreSwap.carry` copies the state it is given, so what has no part id or position (the
project's kind, a PDF's layout, the view, modules kept unread) stays as it is. Positions (regions, anchors and warps, images, captions) keep their bar and their
distance into it, no further than its end; a barline stays that barline. A PDF's import edited
(Edit…: the same pages) carries them by where they are printed instead (`PdfScoreLayout.quarterLike`:
the old layout's quarter to its system and x on the page, `placeOf`; the new layout's system there,
`systemLike`, the one on that page its height overlaps most; that x's quarter there, `quarterAt`), so
a barline added, taken away or moved, or a time signature changed, leaves each page anchor, region
and extension's mark where it was on the page; one whose system is gone is lost and counted. An
anchor that, carried, comes no further on than the one before it went on from (two in a bar that
shrank under them) is left out and counted too, not dropped unsaid as the sync loads. A MIDI tempo map's warp
jumps at the same moment of the file (as an anchor keeps its time) and goes on from the same bar;
one with nowhere to go, and those after it, are left out and counted. A text edit follows
its text: the same instrument, words and kind, by id, else in the same bar (ids the app gives
in document order shift). What has no place (past the new last bar, a removed instrument's
text) is dropped. When the files differ (instruments, bars, time signatures, bar lengths,
tempo, edits lost) a dialog lists it before anything changes. Undo starts again from the
replacement: its steps were of the old file.

**The score is edited as MusicXML, then replaced.** Project Settings ▸ Project Info ▸ Score ▸
Edit… opens the score's MusicXML (`LoadedScore.musicXML`) in an editor over the window
(`score_editor.dart`); Done hands back the file as edited, which replaces the score (above)
(`ProjectDocument.prepareReplacementWith`, the same carrying over, dialog and fresh Undo); nothing
edited, or Cancel, changes nothing. The score is read for it on another isolate and handed back
whole (`EditableScore.parseApart`: a fifth of a second for an orchestral movement, which the window
would stand still for). `EditableScore` (`score_editing.dart`) keeps the document's
elements and edits them in place, never a model of its own written back out, so what it doesn't
know (sounds, layout hints, other notations) is kept as it was. It gives every note, rest, bar,
direction and slur an id `cxeN` (an id it had is kept aside and restored on export); Verovio
keeps those ids and the bridge records them (`EditorId`), so a click finds the element drawn
there (`ScoreDisplayList.sourced`). A bar is never changed in place but copied, so Undo is a list
of each part's bars (`edit` makes one step of whatever it wraps). After every change it tidies the
bars it touched: rests merged and written by the beat, a voice filled or dropped, beams by the
time signature's groups, tuplet brackets, accidentals spelled for the key and the bar.
The view is a galley, one endless system, engraved a few bars at a time so a key typed engraves
only its own bars again: a chunk is `EditChunk.barsFor` bars (24 staves' worth: two of an
orchestra, six of a piano; Verovio's time is as the notes are many), engraved with the bars it
takes to engrave them as they are in the whole score (`EditableScore.chunk`): the bar before (so
the first carries on from a barline, not a system's start) and the bar after (a tie into it, a
clef change before the barline), and as many more as a slur, hairpin, octave line, pedal or
ending begun in the chunk runs on for (up to `EditableScore.reach`; one with a single end in
those bars is left out of them: Verovio would take a slur's end with no start for the next
slur's). A chunk draws what starts in its own bars, whole, and nothing that starts in the others
(`EditChunk.owns`, by an item's left edge, from the barline before its first bar; what is drawn in
pieces, an ending, by its first piece, whole: its closing hook lies on its last barline as that
barline does, so the bridge records an ending as a source, `ScoreDisplayList.wholes`), so chunks side
by side draw each thing once, as one engraving of the score would (the test counts them). What
the chunks can't agree on is where things are pushed up or down out of each other's way: a text
wider than its bars may be drawn over a slur the next chunk has. A bar written again engraves
its chunk, the one after its last bar and the ones before whose slurs reach it, nearest the
view first, up to six at a time, and they are laid end to end with staves aligned to the widest
gap any chunk needs. A bar's text is written once (`_xml`: a bar is never changed), what is in
force at each bar is kept up to the bar that changed (`_contextBefore`), and an Undo step is the
bars that differ, by their place: whatever one key does (a letter over every note selected, a
popover's mark, text and hairpin) is one step, the editor running it inside `EditableScore.edit`.
What is selected is drawn over the score each frame (`EditGalley.paintOnly`), found from what is
selected, or, when that is more than a chunk in view draws, from what the chunk draws: the cost is
what is on screen, not how much is selected. Scrolling and zooming (a pinch, ⌘ and the wheel, about the
pointer) draw the score again and build nothing: the painter listens to them. A strip along the
top numbers the bars (a click on a number selects the bar); a rectangle dragged out from where
nothing is selects what it touches, ⌘A everything; ⌘G goes to a bar. In note input a faint note
follows the pointer and a click puts it in (`_placeAt`: the staff's middle line is the clef's
`middle`, half a space a step; the time is the note value's grid step nearest, between the
notes either side as the engraving spaces them, `EditGalley.timeNearX`); over a note a click
selects it, as outside note input, where a second click in the same place starts note input.
A marking (a dynamic, a text, a tempo, a hairpin: a `<direction>`, `EditableScore.markingsOf`) is
moved in music (Verovio places a direction by its time, staff and side): dragged, it follows the pointer faint and a line shows where it would go
(`_dropAt`: as far on or back as it was dragged, at the nearest note or rest of the staff or
step of the note value's grid, `placeNear`; up or down by more than a staff space and a half,
on the nearest staff, over or under it by the side of its middle), and let go, it and the other
markings selected go as far (`moveMarkings`); ⌥←→ steps them on and back the same way
(`stepMarkings`), ⌥↑↓ a place up or down, from under a staff to over it to under the one above
(`liftMarkings`, when no note is selected: those it transposes), ⇧⌥←→ makes a hairpin end later
or sooner (`stepEnds`), and ⌘⌥←→ nudges a dynamic a quarter of a staff space on or back from
where it is engraved (⇧ a tenth; `nudgeMarkings`), staying at its note. That is MusicXML's
`relative-x` (on its `<dynamics>`, and the `<words>` beside them, as Verovio reads the first),
which the patched importer reads as MEI's `@ho`, it alone of the offsets (`default-x` is the
other program's layout's). A dynamic that is all symbols (`p`,
`mf`, `sfz`), bracketed or not ("(p)", written in words too), is centred on the note it is under,
as Gould sets it, a direction's (at a time) as one on a note: the patched `DrawDynam` centres it
on the head of the staff's note at that time (`CuratedHeadRadiusAt`, a whole note's wider than a
black one), and lays brackets and the symbol out as one before centring them (Verovio centred
each on its own). Upstream left-aligns a time's dynamic, so "mf" began at the note's head. A hairpin's end (any line a direction starts: the first end of its kind
and number after it) goes as far as its start; one that would end past the last bar stays. The
direction is the same element in its new bar, so it keeps its id and stays selected.
The caret may be past the last bar (the last is full): that place answers as an empty bar the
last one's key and time are in force in, and a note typed there adds its bar. A caret placed
by a click is at the note there exactly (`EditableScore.onsetAt`: the engraving's place is in
3840ths of a quarter, which a septuplet's notes are not). While a popover's field has the
keyboard the editor takes no key (it is asked before the field, and a key it took would never
reach it). A time signature that says no length is read as none, and a score whose instruments
have different numbers of bars is refused, saying so. The keys are
Dorico's: ⇧N or Enter note input, 1–9 note values (6 a quarter), `.` dot, `-` `=` `0` flat,
sharp, natural, A–G a note at the nearest octave (⇧⌥ adds to the chord; Q chord mode), `,` rest,
Space on, T tie, S slur, V the next voice, R repeat, `/` and ⇧/ grace notes (crossed through or
not), ⌥↑↓ a step, ⌘⌥↑↓ an octave, ⌥= ⌥- the same
sound spelled as the note above or below, ⌥←→ ⌥↑↓ a marking moved (⇧⌥←→ a hairpin's end, ⌘⌥←→ a dynamic nudged), `[` `]` `{` `}`
`'` articulations, and the popovers: ⇧D dynamics and hairpins, ⇧T tempo, ⇧M time, ⇧K key,
⇧C clef, ⇧X text, ⇧B bars (`+2`, `-1`; `=32` the score's length, also the toolbar's Bars: n) and barlines, ⇧R repeats (`1.`, `1, 2` an ending over the
bars selected; `segno`, `coda`, `D.C.`, `D.S.`, either `al Fine` or `al Coda`, `Fine`, `To Coda`),
⇧A a rehearsal mark (the next after the last before it offered), ⇧H holds, ⇧O ornaments, ⇧L
lyrics (Space or `-` to the next note), `;` a tuplet (`:` ends it). A time signature change fills
or cuts bars rather than rebarring the music after it. An ending is written in every part
(Verovio pairs a start with the next ending of its number), in place of those it overlaps, the
same one over the same bars again taking it out, and closed where its last bar ends in a repeat; a
barline changed keeps the ending it holds. A segno, coda, D.C., D.S., To Coda or Fine goes over the
first part's top staff with the `<sound>` `ScoreForm` plays it by, so warps from the score follow
it. A segno or coda sign is tagged itself (Verovio draws it by its own id, not its direction's) and
a rehearsal mark is its direction's (drawn as that id and "-reh"), so either is clicked, moved and
deleted as a marking. A grace note is the next note's or rest's (`_Event.graces`): `locate`
doesn't find it (`isGrace` does), it stays before what is typed over its rest, and a bar of
rests one is before stays rests.

**The MusicXML view edits the score as text.** The toolbar's MusicXML toggle shows the score as
its MusicXML in a `CodeView` (the LilyPond editor's code view) in place of the panels and the galley:
`EditableScore.toMusicXMLText`, an element a line, an element's text as it was written, the file's
own ids and not the editor's, the caret on the line of what is selected (else the caret's bar). Its
keys are the text's: the editor takes none while it is shown, or a letter typed would be a note.
Toggled off (or Done), the text, if changed, is read as a score of its own (`EditableScore.parse`)
that takes the place of the one before: everything is engraved again and nothing stays selected.
The one before is kept (`_earlier`), so Undo goes back to it once the new one has nothing left to
undo, and Redo on again (`_later`, which a change that makes a step leaves behind:
`EditableScore.undoStep`); its own Redo is forgotten (`forgetRedo`), the score having gone on
another way. A text that can't be read stays, what is wrong listed under it with its line and
column (a click goes there; an XML error's place is the text's own offset, `FormatException.offset`
of that text only). The bar the caret was moved to is gone to and its first note selected
(`MusicXmlLines`: a part is a `<part>` line, a bar a `<measure>` line). The text is kept while the
score is as it was made from (its own Undo, its caret), else made again. Neither it nor LilyPond
is coloured by re_highlight (re_editor's): that colours the whole text on every change and copies
what is left of it at each word it colours, so its time grows as the square of the text (an
orchestral score's 55,000 lines: 35 seconds; a 500 KB `.ly`: 3 seconds), while a line coloured
alone as it is drawn (`musicXmlTokens`, the controller's span builder) costs nothing that grows
with the score; MusicXML written an element a line has nothing that runs over lines but a comment.
LilyPond has more (a block comment, a string, Scheme's parentheses), so each of its lines is read
from where the line above left off (`lilyPondTokens`): `LineStates` keeps that for every line
read, through what is folded too, and reads again only from the first line that changed (every
line of a 500 KB `.ly` coloured: 5 ms). Elements whose tags are on lines of their own
fold (`MusicXmlFolds`). What is offered (`MusicXmlPrompts`) is the MusicXML 4.0 schema's, by name:
after `<` what the element the caret is in holds, in the schema's order (put in with its end tag,
the caret between, or as `<chord/>`), after `</` its end tag, in a start tag its attributes (put in
as `type=""`), in quotes or an element's text the values the schema lists (and `<mode>`'s, which
only its documentation does), after `&` an entity. The element the caret is in is read back from the
caret, at most `MusicXmlPrompts.reach` lines; an element seen whole on the way that has only one
place to be (a `<measure>` in a `<part>`, a `<note>` in a `<measure>`) answers at once.

**A PDF score is the PDF, cut by rectangles.** A `.pdf` is imported (`pdf_import.dart`; File ▸ Import… ⌘I, or Open… ⌘O and Home's one Open…, whose picker lists it beside projects and MusicXML; one dropped or opened from the Finder or Open Recent is imported too):
`PdfPages.read` finds every page's systems (`PdfDetect`, on PDFium's ink at 2.5 pixels a point:
staves by row projection (five lines evenly apart, a space under a fortieth of the page's width;
of fives that overlap, the one whose weakest line fills most of its row, so a tie's crest a space
off a staff is no line of it; a line a leaning scan breaks in two taken whole, its ends looked
for a fifth of a space either way), systems by a line joining them, braces, where the music starts past
the clef, key and time signature, barlines, the row between two staves least ink crosses) and
the instruments: the system with the most staves names them, and every other system's staves
are matched to them by the PDF's text (names, abbreviations) or, with none, by how alike their
ink is (`PdfDetect.match`, a monotone alignment: a staff left out is a hidden instrument, a lone
staff of a piano one of its two, a staff again a divisi). The user fixes what is wrong; that is the
only place anything is worked out of the pixels. What it decided is a `PdfScoreLayout`, the
project's `pdf` module (the PDF itself is the source score file, byte for byte, so Import makes
a new project with unsaved changes: the layout is in no file until it is saved), and a skeleton
MusicXML written from it (`musicXML`: a part per player, a whole note where a bar is played, the
meters, keys, upbeat and tempo the user gave) is the score the rest of Curator reads, so
curation, sync, captions, export and the web page work as for any score. The project is a PDF's
(`ProjectKind.pdf`, `EditorController.isPdf`): no Find Phrase, Align (nor when a recording is
added: `alignAdded`, `SyncEditing.align` asking `hasNotes`) or condensing, and no
auto-curation (Auto-curate and Auto-Curate Lane gone, lanes on import and a re-import's new
instruments empty, drawn by hand) unless Settings ▸ General ▸ Auto-curate PDF scores
(`autoCuratePdf`, off) is on (`canAutoCurate`); turned on or off, the open project follows at once. Replace… with a
score file makes it a score's project, and a score's project replaced by a PDF is a PDF's. The main view draws no
engraving: each system is drawn by PDFium as printed (RGBA, on nothing, at 36 pixels a staff space, about a 2160p
video's; `PdfPagesSource`, a few
systems ahead of the view, `CuratedScene.ready`, and an LRU of decoded images, 864 MB of them (as many systems
as 384 MB kept at the 24 pixels a staff space they were drawn at up to 1440p): the systems a
scene asks for together, `PdfScoreArt.load`'s holder, are never let go for one another, and each
video frame got ready holds its own until it is drawn), and each staff's
bar is the rectangle of it its region spans (`PdfSystem.regionOf`), the masks clipped out (a mask is every
lane's, or one lane's, `PdfMask.part`: Mask Lane (M) gives it the selected staff's, or the one drawn from; Mask All
Lanes (⇧M) none;
`masksOf` gives a system's, and the ink measured leaves a lane's out of its staves only); never tinted,
recoloured or processed. Each staff's region is its own: the barlines (and where the music starts
and ends) are the system's, every staff's, but a region's four sides are its staff's alone
(`PdfStaff.regionTop`, `regionBottom`, `regionLeft`, `regionRight`; a left or right left null is
where the system's music starts or ends, and goes with it). A region holds its staff's lines and
is a space wide at least (`PdfSystem.withRegion`). Two regions may overlap: what lies in both is in
both pictures, and in the ink measured a mark that lies whole in two regions is both staves'
(`PdfDetect.assign`, `PdfParts`; one partly in a region goes to the staff whose region holds most of
it, and a mark through two staves' lines, a barline, is cut pixel by pixel, each the staff's whose
region it is in, where they overlap the one whose lines are nearest: `PdfSystem.staffAt`). Room in
no region is no one's: what is printed there (a line of text between two staves, a staff's bars
past a region cut short) goes with no one, in the picture and in the ink measured. The `pdf`
module's version 1 kept a system's top, bottom, cuts between staves and gaps below them; version 2
keeps each staff's region (`PdfScoreLayout.upgradeJson` reads the first as the second: the regions
meeting at the cuts, apart across a gap, their sides the system's). What the import inserts at a bar is the score's: tempo marks
(`PdfScoreLayout.tempos`, words and a speed; the first part writes them, `tempoId`, and the
display list sets each apart where its bar starts, so the frame's left names the speed as for
any score; a speed past the first bar is written, not played), keys (concert; read off a
transposing staff in the dialog, `SpacerKey.concertOf`, each instrument showing its own,
`keyOf`) and meters; or one instrument's (`PdfInstrument.clefs` per staff, `meters`): its own
time signatures change only what its staves' frozen zone shows (`meterOf`), never the bars or
beats, which the first part's `<time>` sets. An instrument's transposition follows its name
(`keyForName`, `renamed`). A divided instrument (`PdfInstrument.divisi`) is a part a division
(`P6`, `P6d2`…, `players`): a one-staff instrument's further staves in a system (`PdfStaff.staff`
2…) are its divisions', so a system printing it on one staff leaves the others silent and
curation hides them. A blank lane (`PdfInstrument.blank`, the import's Add Blank Lane) is a part
no staff of the PDF is: a staff's room in the main view, drawn empty and unnamed, no signature in
its frozen zone (`_bareStaves`, `_unnamed`); auto-curation leaves it shown (`isBlankLane`), and its
lane and Spacing… say when and how much room there is. Export to Web writes each system's picture as `score/pdf/N.png`: those the page's bars are in, and a frame's width of the music either side of them, which a page of some bars shows too.

**A PDF's page takes anchors.** A PDF has no notes for Align to hear, and its beats are a guess (the
meter typed at the import, else 4/4) that says nothing of where a beat is printed: a bar's place
runs evenly from its left barline to its right (`MeasureLayout` with no onsets, so `ScoreAxis` is
linear across it), and an anchor on a beat puts that share of the bar, not the note printed there,
under the pointer. So in a PDF's project (`SyncEditing.onPage`: its sync set by hand, no MIDI tempo
map, one take or a take picked), with the Audio tab showing and the score in its place, the page
itself is where an anchor goes: ⌥-click a place on the music (right of the names and the frozen
zone, which cover music gone by), or right-click it ▸ Anchor Here (`_PageAnchors`), and the place
clicked (`CuratedScene.quarterAtFrameX`, unsnapped) sounds at the playhead's time (the menu's, when
it was opened), one Undo step, all that is selected (`SyncEditing.pin`, `SyncMap.pin`; an image, a
spacer or a key area selected before is let go, so Delete takes the anchor). It takes the place of a
plain anchor of its pass within 50 ms of that time (`pinWithin`: clicking again puts it right), never
a warp's or one across a warp; a place that isn't between its neighbours' is refused ("Pick a spot
between the neighboring anchors."), where an anchor ⌥-clicked in the lane drops those it crosses. The
⌥-press is the gesture's: no image or spacer under it is dragged, and a second click pins again rather
than opening a dialog (`_pinTook`). Then ←/→ nudge its time as for any anchor, and ⇧↑/↓ move the
selected anchors a staff space of the printed page on or back, together or not at all, none leaving
the score (`stepAlongPage`: `PdfEngraving.along`, one `PdfEngraving.unit` of the engraving's x, each
system's own staff space; `SyncMap.repointAnchors`, of which `shiftAnchors`, ↑/↓ by the step, is one);
in a score's project ⇧↑/↓ are ↑/↓. A place pinned between beats is under the pointer exactly when it
sounds: in a bar with no onsets `ScrollMap` puts where the timeline is pinned (`ScoreTimeline.pinsIn`:
a sync's plain anchors in that pass, a splice's too and where one recording gives way to another)
among its curves' points, beats' and notes' alike, so every scroll setting goes through them (a bar
with onsets scrolls as before; the MIDI view's rows, whose bars have none and whose x runs evenly too,
go through them alike). While the page takes anchors a tick down from the frame's top marks each
anchor's place among those of the pass sounding (`_AnchorTicks`: a warp's at its arrival in the pass it
ends and at its jump in its own; over the music only), the selected in the accent; the cursor is a cross
while ⌥ is held over the music. The ticks, the cross and the menu item are not in a video or a web page;
the scroll through the pins is, as everything that scrolls a PDF shares it.

**What is found on a page, and how a scan's is.** `PdfDetect.page` looks at the page with its staff
lines level (`PdfDetect.flat`: a scan of a page that lay curved has a staff's lines rise or fall
some rows on their way, so no row holds a line; the page is taken in strips of 48 columns, each
moved up or down, in 16 bands down the page, to where its lines meet those of the strips between
it and the page's middle one, three lines or more meeting, three rows from its neighbour at most;
only up and down, so what is found across the page is where it was; a page within two rows of
level is left as it is, a row's move putting a step in what crosses a strip's edge, and
`PdfRaster.level` says it was looked at). Staves are one system where a line joins them
(`_joined`): near their left ends, or anywhere along them when it runs on through one of them (a
barline; a faint scan's system line is broken), followed as it leans with a few rows missing
(`_down`). Where the music starts (`musicStart`) is looked for staff by staff, each from where its
own lines start, and the furthest is the system's, placed where its middle staff starts (staves in
different keys have their accidentals where another's are not, and a tie held over fills the way
from a clef to its first note: all their ink together is one long mark): the clef, then what
follows closely and is no wider than an accidental (the first up to two spaces off when as tall as
one, `_accidentalLike`; a filled notehead never, `_headIn`), a time signature a little apart when
alike in most staves (`_signatureLike`; two digits filling the staff are the last of it), the
staff's lines left out by their thickness. A barline (`barlines`) is a line through all of a
staff's lines (`_down`), thin most of its way (`_thin`: a time signature's digits one over the
other run through a staff too), found in most staves where it would be by how far most lean from
one staff to the next, and a barline in most: joined to the next staff's, or with no notehead on it
as far as it goes (`_headless`; a lone staff's ends at the staff, `_alone`); it is placed where its
staves' middle one has it. Still wrong, on the scores this was worked out on: a key whose
accidentals touch is cut through, a staff of faint broken lines is not found, and a time signature
a strip's move put a step in is read as no time signature.

**A PDF's pages are those PDFium loads.** A PDF PDFium can't open is said why, in words the app
says (`PdfiumDocument.open`, a `WordsFormatException`): not a PDF (no "%PDF" in its first
kilobyte, where PDFium looks), damaged, locked (a password, or Standard encryption PDFium can't
read), encrypted another way, else PDFium's error number; PDFium is given its whole size
(`FPDF_LoadMemDocument64`: the 32-bit call took 2 GiB and more wrongly, refused with an error
left from before). `PdfiumDocument.open` loads each page once for its
size. A PDF none of whose pages loads (none at all, or an empty or broken page tree, which PDFium
opens all the same) is refused there, in words the app says (a `WordsFormatException`: "This PDF
has no pages Curator can read."), so neither the import nor a project opens on nothing (a page
under a point either way is none). Its pages run to the last that loads at a point or more:
PDFium trusts a page count up to about a million, and the pages past those its tree holds are
none, not a million blank ones read in turn. One before it that doesn't load keeps its place and
number, drawn as nothing and found empty, at the size of the first that does; one that loads but
is under a point takes that size too. So every page a layout
saves has a size, and `PdfScoreLayout.fromJson` reads a side of 0 an earlier Curator saved for one
as that size, and its projects open again. (An earlier Curator opens a project of this one's, but
its import can't go to pages it counts past the last that loads.)

**A PDF's page stays loaded while it is asked of.** PDFium keeps what it worked out of a page
(a scan's picture decoded, some 105 of the 135 ms a render of a 600 dpi page takes; its text)
only while the page is loaded, and a page is asked of many times in a row: each staff's name as
it is read, each system's ink (`PdfPages.measure`) and picture, the import's page shown closer.
So `PdfiumDocument` keeps the page asked of last, and its text, loaded until another is asked for
(`_load`, `release`), and the worker lets every document's go 20 s after its last job (`_Worker._kept`:
a decoded scan is some 13 MB). A scan's first render of each page is PDFium's to decode: that is
what reading one costs (some 140 ms a page; one with text some 25), and measuring it once more
(Done). A system's ink is measured in passes over its pixels, none for each staff or bar
(`PdfDetect.assign`: marks labelled, summed up and given to staves; `PdfDetect.ink`: the ink
summed and each staff's first and last row in each bar in one pass): some 30 ms a system of a
dozen staves. Nothing here changes what is found.

**The import goes in steps, and reads the words on the pages.** `PdfImport` is five steps
(`_Step`, a bar across the top, Back and Next below): Pages (only here can the systems found be
dragged, drawn or removed, and staves and barlines added, by Draw Region and Add Barline, or
removed). Each staff's region is edited as an image on a canvas: the region under the pointer is
outlined, a click selects it (`_RegionSelection`; in an overlap the selected one, else the one whose
lines are nearest) or a barline, never a bar, and the region selected has a round handle at each
corner and a bar at the middle of each side (`_Handle`; a side is grabbed anywhere along it). Its
handles resize it, a drag inside it moves it once the pointer has gone 3 pixels (a click alone
selects), over a neighbour's region if need be, never off its own lines or the page
(`_RegionDrag`, `_dragRegion`); its edges snap, within 5 pixels, to where the system's music starts
and ends and to the other regions' edges, each snap drawn as a guide (`_guides`), and a side snapped
to the music's start or end follows it. Draw Region (R) drags out a region: the staff whose lines
it holds, found across the page's width (`PdfPages.staffIn`), gets it, one already found its region
replaced, else a staff added to the system it lies in (`PdfSystem.withStaff`, `fit: false`) or a
system of its own; a click with it adds a staff there (`withStaff` giving it the room between its
neighbours' regions). Delete removes the region (its staff) or barline selected, Remove System its
system, `withoutStaff` leaving a staff removed's region no one's; elsewhere the page shows the
regions, not their boxes: `_PagePainter.editing`), Instruments (the list, dragged by its handles, a ⋯ menu each; Add
Instrument and Add Blank Lane are tiles in the accent under it; each staff's chip, and the staves
no one's), Edit (the masks: Mask Lane leaves what it draws out of the lane picked, `_maskLane`,
a staff's click or the toolbar's picker; Mask All Lanes out of every one), Changes (a bar's,
inserted; the tempo marks read off the pages, each added or dismissed, or all) and Review (the
score's fields and what will be imported, then Import). No step's action is only in a menu: the
toolbar holds each step's own (`_stepTools`: Pages' tools, Remove, Remove System and Detect Page Again; the instrument's
Rename, Move Up and Down, Remove, Add, Read Names, the next staff no one's; Edit's tools; a change
inserted at the bar selected). Each page's words are read
once the layout is there, in the background (`_readText`, the page with the most staves and the
next first): the PDF's own text where it has some (`PdfPages.textRuns`, PDFium's text runs and
their boxes), else, on a Mac, read off a picture of the page at 3 pixels a point by Vision on the
device (`PdfOcr`, the `curated_score/ocr` channel, `PageText` in `MainFlutterWindow.swift`, drawn
on white). What they say is geometry only (`PdfText`, so the PDF's text and a scan's read alike):
an instrument's name is the words left of its staves in the first system naming it, a later
different one its abbreviation (`names`; a new import's "Staff 1"… are named so by themselves,
names in capitals written as names); a tempo mark is the words above a system's first staff that
name a tempo or a change (`isTempo`) or stand before a metronome mark on its line, at the bar they
start over (`tempos`, `tempoOf`; the speed is taken as quarters). A field being typed in keeps
its keys (the import's are asked first: only ⌘Z and Page Up / Down stay its own); where a system's music ends (`PdfSystem.right`) is dragged as where it starts (`_EndDrag`: a barline at
the end goes with it, and it stops at the barline before); a drag's Undo
step is made at its first move, so a click on a barline only selects it; opened again
(Edit…) and left as it came, Done hands nothing back, and nothing is replaced.

**What keeps the import from importing is said, and where.** `PdfScoreLayout.faults`, in the
steps' order: no system (`noSystems`); a system with no bar (`noBars`: its music starts within a
space of its end, no barline between; it would be left out, and with no bar at all the score
couldn't be built); no staff an instrument's (`noInstrument`, said at the first staff); a staff
numbered past what its instrument has (`staffPast`: its staves, or its divisi; it would be left
out); a lane two staves of one system are printed for (`laneTwice`: drawn over each other). A
staff no instrument has is none (left out, as asked). Nor is the panel's text that can't be
taken passed over: an instrument's name left empty, a time signature that isn't one, an upbeat
not shorter than the first bar, a tempo not from 10 to 1000 (`PdfTempo.fits`, as Read with AI and the file hold it) stays as typed, its field in red, until it is
put right (`_drafts`, by field, so the panel built again or another step keeps it) or the value
is set some other way (Undo, Read with AI: `_settle`; a dialog, Read Names or a tempo accepted
claims its field even with the value it had) or its instrument removed, and
keeps the import from importing too ("Tempo: use a number from 10 to 1000."; its place the
field, focused: the panel builds every field, however many instruments there are, and each
step's from its top). The upbeat is typed in the first bar's time signature's notes, its lower
number's (eighths in 6/8, halves in 2/2: `PdfScoreLayout.pickupNotes`, `withPickupNotes`; the
field's label names them), and kept in quarters as before; a time signature set after keeps its
length, counted anew, and one typed and not taken too (`_carryPickup`: read in the time signature
it was typed in, taken where the new one makes it an upbeat, else counted anew; by Undo and Redo
the same, and 6/1 on the way to 6/16 changes no length), and one that makes
it a bar or longer is said the same way, the field red, as is one saved so by an earlier Curator
(`pickupFits`: Edit… won't import it till it is put right). Undo and Redo let go of what went wrong (`_notice`), as an edit does. The import says each (`_problems`) with
where it is (a `_Place`: its step, its system and staff, its instrument): the status line the
first, in red with Show by it; Review all of them, each a click; a red dot by the name of each
step holding one. Import (Done) is never greyed for them: pressed, it shows the first (`_show`:
its step, the page turned and scrolled to it, its staff's region, or its system, outlined in red
and its chip too, `_shown`, until the next click, edit, page or step; on Pages its region
selected; its instrument picked; Draw Region taken where there is no system). Show Next Staff
without an Instrument goes the same way, staff by staff, the page showing among them. What goes
wrong is said where it is too, in red before what keeps the import from importing (`_notice`,
until the next edit or try; how far a reading or measuring is comes first): measuring a system
("Couldn’t measure page 3, system 2. …", Show selecting it), Detect Page Again ("Couldn’t
detect page 4 again. …", and where it finds nothing, the page left as it was: "Couldn’t find a
staff on page 4."; Show turning to it), Read with AI (below), and making the score. Import (Done)
makes the score of the layout before the import leaves (`PdfImport.onImport`: a new project,
`ProjectDocument.importPdf`, or Replace…'s and Edit…'s replacement, `prepareReplacementWith`),
"Importing…" said meanwhile, nothing edited and Cancel greyed (it can't be stopped); where it
can't be made ("Couldn’t import. …": an engraving that fails, another score opened meanwhile),
the import stays as it was (its Undo, step, fields, the words read) to be put right and
imported again, the bars measured kept so they aren't measured again, and no tab closes. The
layout made is the one as measuring left it (instruments named from the pages' words meanwhile
kept); a naming due while the score is made waits for it to fail. With Cancel's question put while
the bars are measured (or quitting's, the same), nothing is made: its answer decides, Keep Editing
too (Done again makes it, the bars measured kept); Cancel leaving meanwhile makes nothing either
(`DiscardGuard.undisturbed`); another window over the import (Settings) decides nothing, and the
score is made under it. Edit… makes its replacement only of
the PDF it is open on. "Replace with …?" is asked after the import leaves, and declining it
leaves the score as it was, the import's work with it (a choice, not a failure). Detect Page Again numbers a
divided section's staves as the first read does (`PdfPages._assigned`, shared: a lone staff
whose instrument the staff above is too is its next divisi), and raises its instrument's divisi
to hold them in the same step, so a page found again is no lane twice.

**Read with AI asks a model, then checks it against the page.** The import's toolbar button (by
Undo and Redo, on every step) reads every page with systems with the model picked in Settings ▸
General ▸ AI for PDF import (`AppSettings.pdfAi`, asked at each reading through `PdfImport.ai`:
Settings opens over the import, and a key put right there is the one sent; none: it asks for one
first), only when clicked:
`PdfAiReader` shows the model each page as two PNGs drawn on white (the page, and its systems'
starts enlarged: names, clefs, keys, time signatures), each staff found numbered in red in a column
at their right (`PdfAi.labels`, in the bundled IBM Plex Sans), and asks (`PdfAi.prompt`) for JSON:
each staff's instrument (by id, from the list it is given), name, printed name, clef and key, where
its middle is and its region (its own top and bottom: two staves' may meet, lie apart or overlap);
each system's staves, barlines, time signatures and tempo marks. The page the instruments are named from goes first,
alone (its answer names them for the other questions), then the rest three at a time; Stop ends the
requests under way, one whose connection is still being made too, and asks nothing more
(`AiClient.close`). A model's places are rough and sometimes made up, so they
are checked (`PdfAi.refine`, on the worker with the page's ink): where it says the staves are,
against where they are, gives a line that sets its other places right (`PdfAi.fit`), and unless most
staves lie on it within ¾ of a space none of its places is taken. Taken, each region's edge goes on
the quiet row nearest where it says (`PdfDetect.quietRow`), a system's top and bottom never into ink
its outer staves reach (`PdfDetect.inkEnd`). Between two staves the regions meet on one row, or end
and begin with room between that is no one's, as it says; where it says they overlap, they do only
if no row between the two edges is clear of ink (`PdfDetect.clearRow`, the barlines' columns left
out): each then ends within a space of where it says, and with a row clear they meet on it, a cut
there losing nothing. Its barlines are lined up in order with those found (`_barlines`), a
found one kept where it is, one it adds put on a line through the staves there
(`PdfDetect.lineNear`), and a found one it leaves out removed only from a lone staff; too few
paired and its barlines are passed over. Staves found apart join into one system only where their
bars line up. A staff it says was missed (one it gives no number, only where it is) is added only
where the page has it (`PdfAi._missed`): five lines found within three spaces of where it says,
looked for in the strip between the staves either side (`PdfDetect.staves` on those rows), across
the system's music and spaced as its staves are; it joins the system its answer's system's staves
are in, and is then a staff like the others (its region, instrument and clef as said). No lines
there, or places that are no good, and nothing is added. What it names is taken as said (`PdfAi.apply`): staves given to the instruments it
says (a one-staff instrument's further staff a division), instruments renamed (a name spelled
otherwise, "B♭" or "Bb", kept) and abbreviated, the concert key the most staves say (each read
through its transposition, concert-pitch staves counting twice), and clefs, time signatures and
tempo marks put in at their bars where they differ from those in force; nothing is taken away (a
staff found is never removed). It
is all one Undo step, made when the reading ends (stopped: the pages read until then); meanwhile
nothing is edited (`_busy`) but the pages are turned. A page that fails is passed over and said in
the status line; the first failing ends it all. Where what went wrong is about the model's
settings (`AiError.setting`), the status line says where they are put right ("Couldn’t read
with AI. HTTP 401: … Check OpenAI’s API key in Settings ▸ Remote AI Provider.") and Open
Settings by it opens that page over the import at the model's provider
(`PdfImport.aiSettings`, `AiSettingsPage.reopenOn`), where a key put right is the one the next
reading sends.

**A model is examined before it reads.** Settings ▸ General ▸ AI for PDF import (and Read with AI
with none chosen) opens a dialog (`showPdfAiModelDialog`) where a model chosen takes the exam
(`PdfAiExam`, run by `PdfAiExamRun`): the first two pages of a scanned orchestral score
(`assets/exam/pdf-ai-exam.pdf`), asked exactly as Read with AI asks (the same pictures and
prompt, the staves numbered from the key's, not from what the detector finds), both at once. The
answers are marked against a key measured on a 300 dpi render (`PdfAiExam.score`), in six parts
counting the same: horizontal borders (one system, no staff made up as missed; each staff's region, its top between the staff
above's lines and its own and its bottom between its own and the staff below's, the system's first
and last between the ink around it, all through `PdfAi.fit` and none counted where Read with AI
would take none), barlines (paired in order within two spaces, all moved as far as most are off;
F1, a plain one only), instrument names (whose, and the names printed), clefs and keys (a change
made up is wrong), and tempo and time (nothing where nothing is printed). An answer that isn't
JSON is wrong throughout; an error asking ends the other page's request (or it asks nothing) and is
shown whole once that has ended: nothing the exam asked outlasts it. The result, by whole
percent (`PdfAiVerdict`): over 95 used; over 85 used with a warning; over 75 once Use anyway is
ticked; over 65 once a warning is confirmed; over 50 both, Use in red; no more, not used. Results
are kept by model (`AppSettings.pdfAiExam`, with `PdfAiExam.version`: a new key or prompt bumps
it, and every model is examined again).

**Cura reaches Curator through its tools alone** (`cura/`, in the engine; in the app over a tab's
project, `AppCuraHost`, asked from its bar, `CuraBar`; its settings are there, Settings ▸ Cura, gone while AI is hidden:
Bring your own agent first, its address and Port under it while it is on (`curaOwnAgent`, see *The user's own agent
can take Cura's place*: then the rows below and the Commands and Memory tabs left out, `_harness`, Statistics kept), the model it
asks (`AppSettings.curaModel`, `curaAi`), the context (`curaContext`: the window a request may
fill, Auto or 64K to 600K, `curaWindow`: Auto the model's context, 64K where it isn't
known, never past the model's; the budget a session is given, `curaBudget`, three quarters of what
the window leaves after an answer), Helpers, Helpers can edit, Answer in, Detailed answers, Ask
before changing, About you and Instructions; beside them, tabs of their own: Commands (see *The
prompt takes commands*), Memory (see *Cura remembers what the user asks it to*) and Statistics: what remote AI took since the last Reset (`AiUsage.shared`, live: the
tokens in all, Cura's most used tools and areas, by feature, by model; Reset… asks first). A `CuraSession` takes the user's prompts turn after turn and sends
the model the same system text and six tools every time (`CuraTools.system`, `CuraTools.tools`:
read, write, run, plan, agent, ask, and memory while the user's is on; with the skills' list
below, the part a provider caches), so
nothing in them changes from one request to the next: no date, project or plan, the same in every
session of a build. What is open goes before each prompt instead (`[now]`, `CuraHost.status`), and
with a conversation's first the project as read gives it (`CuraTools.brief`, the brief: a
project's `project` area and lanes, then each source file whole, the core areas' first, while they
fit; code alone's files list, each file, the selected one first, its problems and the docs'
topics; at most min(budget, 60,000) characters weighed as a history's are (`CuraTurn.weigh`), what doesn't fit named, the help topics), so the
model edits at once instead of reading first; each later prompt only what changed since
(`_Agent.shown`: each block's text as given or named; a block named only said again once it
changes; a file Cura edited that reads as it wrote it known already, by old and new only over the
text it was given, `CuraTools.edited`; a project's code, which the brief leaves out, not
followed), nothing when nothing did, and all of it again once room has been made. The project area
leaves out the tab and the playhead, which `[now]` says, so the brief isn't given again at every
prompt. Built-in skills (`CuraSkill`, `CuraHost.skills`; the app's in `cura_skills.dart`, English,
for the model) are recipes for common tasks, each read whole with `read skill <name>`: what to
change where, the syntax, worked examples and what to check; the system text lists each one's name
and when it fits and says to read the one that fits first. Every example is a call as Cura would
make it, made in the Undo test on the demo project (a write read back as written and undone, a
lanes script checked, Lua run; an extension's or plugin's files checked, LilyPond through the
guard). How the requests ask their server to cache them is the session's (`CuraSession.caching`,
`CuraCache`, chosen by `curaCaching` from the provider's address and the model): Anthropic's format
marks the system text, the latest two prompts and the latest turn (four marks at most; an hour at
Anthropic's own API for all but the latest turn, so a pause between prompts costs only the latest
run; the prompt before keeps its mark, the cache looking 20 blocks back); OpenRouter's Claude gets
the same in OpenAI's format (a text part's `cache_control`, each user turn a part of its own so a
mark that moves changes nothing else, the latest turn by the top-level mark); OpenAI's own API and
OpenRouter a `prompt_cache_key` (`CuraSession.cacheKey`, a hash of the system text and the
tools); DeepSeek, Gemini and other servers nothing, as they cache a prefix sent again by
themselves. A helper's prompts aren't marked. Curator is a list of areas (`CuraArea`), the host's: each read as
CuraScript's data (or text: the lanes as a script), a path into one (`display/firstBar`), a page of
400 lines and `CuraTools.most` characters (a third of the budget, 4,000 to 16,000) at most with
where to go on; a write is CuraScript's fields merged into what was read (`none` takes one out) and
put back whole by the host, all or nothing, its problem said for the model (in the app an
extension's own data, captions, chapters and keys, as its `project.load` takes it,
`checkedExtensionData`, refused or tidied there and then; a motion given in part where the project
has none of its own merged over the user's default, which display.cura's note says, as the Script
panel's Apply does too: `EditorController.applyModules`). `run` runs a lanes script, a macro, app commands or Lua. Commands are
only those of `CuraTools.commands` (`read help commands` lists them), every one checked before any
runs, then each as the host allows, in order until one is refused: none that opens a file, a dialog
or a window, reaches the clipboard or is Undo's, and those that move the playback
(`CuraTools.transport`) not while Curator drives a DAW's (`CuraHost.drivesDaw`). Lua is Curator's
own, with `curator`, `text`, `score` and `cura` (which reads the areas) and no `app`, `project` or
`ui`, so it changes nothing; each agent has a world of its own, whose globals are kept for its next
run while they hold no more than 4M characters (`CuraTools.keep`: what its tables, the strings'
table and its functions keep, counted, a function's code once at 64 a character it is written in), else cleared, said first; and what a run prints or returns
is kept to `CuraTools.most` characters as it is made, its error first. There is no tool for files, a shell, the network or a web address, and
the host takes none from the model: the only way off the computer is the app's `AiClient`, to the
provider the user chose. A plan is set whole (`plan`, an event for the window to show); a
self-contained task goes to a helper (`agent`): a fresh history of one turn, the same tools but
`agent` and `ask`, read only unless it `writes`, 12 requests, and only its report (1,500
characters) and what it changed come back (failing, its error and what it changed before); the
user is shown its words alone (`CuraEventKind.report`, how its run ended in `CuraEvent.end`), with
"The helper didn’t finish." under them where it didn't (but stopped by the user: the run's own line
says so), what it changed showing in its calls; helpers that only read run three at a time, anything
else one call after another, so there is never more than one writer. The user's settings are fixed for a session, as
the cached text is: no helpers (`useHelpers`: no `agent` offered, nor its line in the system
text), helpers that change nothing (`helpersWrite`: `agent` without `writes`), how Cura answers
(`CuraPrefs`: in a language, by its name in English, else the prompt's; Curator's the app's as it
is then, `AppLanguage.englishName`, so changing it changes them; in full or briefly; with Ask
before changing, a change said in a line or two and agreed, Go ahead / Not now, before any is made,
in a code editor whose code runs a run too, a helper handed only what was agreed and making it
without asking, as it sees the same text and can't ask; and held to by the tools: until the user has
answered one of the prompt's questions in a turn before, a write, an edit, a run that changes (not
Lua's, nor a check) and a helper that writes are refused, the model told to say what it will change
and ask, and reading whether the answer agrees: `CuraSession.askFirst`), who the user is in their
own words (About you, 2,000 characters,
before the instructions) and their own instructions at the system text's end (2,000 characters at
most): with none of them chosen the text is as it was before they were, byte for byte;
`CuraTools.toolsFor`. Each
call's event says the tool and what it was on (`CuraUse`, `CuraTools.useOf`: an area the host has,
`help`, run's language; nothing the model made up), what the app counts as Cura's most used. A turn runs 8 calls at most, as the system text says
(`CuraTools.callsPerTurn`; one past them is answered to be made again). `ask` waits for the user
(`CuraHost.ask`), a helper can't. A run only adds to its history, so the cache stays warm and a
model's thinking (Anthropic's blocks, Gemini's signatures, `CuraTurn.native`) goes back as it came;
when a prompt starts past `CuraSession.budget` tokens, or a run passes an eighth again of it
(within a run until summing up fails there; never a helper's), the conversation is summed up (`_Agent.compact`, `compactAsk`):
the same model is asked, with the same system text, tools and history read from the cache and the
ask after them (in the results turn's text within a run), for the user's asks, each change made and
where, what was found that is still needed, the task under way and what is left, and the questions
still open; the conversation is then that summary (`earlier`, cut to the budget's characters) and
the next turn gives the project whole again, within a run the prompt under way after it (and the
requests left, when they are the last two) and the run going on; the bar says so
(`CuraEventKind.compacted`). Where the summary doesn't come (an error, refused, cut off, nothing
said, a call made instead), room is made as before (`makeRoom`): results over 200
characters become a stub, thinking is dropped (DeepSeek's reasoning kept: it wants it back), and
the oldest runs a line each, the latest kept;
the lines themselves no more than the budget's characters, the oldest going first, a summary
before them kept whole (where it ends is kept, `summed`, not read from its text, which may quote
such lines). A request never carries half a character: what is cut short is cut a whole character
at a time (`CuraTools.clip`), and every body leaves `CuraWire.body` with a surrogate standing
alone (what Lua's `string.sub` or a plugin's line can leave of an emoji) as U+FFFD
(`CuraWire.whole`): jsonEncode would write it as `\ud83d`, which a provider refuses as JSON, and
with it every later request, the turn being kept. A run still
ends "Out of room" past a quarter again of the budget (about 94% of what an answer leaves). A
history's size is what the provider last counted and, since, its characters, four a token, a
character past ASCII counted as four (`CuraTurn.weigh`: Chinese or Japanese about a token each).
`CuraSession.stop` ends a run at once: a request or a question still waiting is let go (the host
closes its question at `end`), a call under way finishes, and none after it is made. A run that
didn't end (stopped, out of requests or room, a request failed) is closed when room is made: its
calls and results go, a line saying what it did in their place (each call, and whether it was
done; a question's answer, a helper's report, cut short), so no call is left unanswered and
no thinking is sent back without its results, and the next prompt is given the project whole
again (what the model knew of what it changed went with them). Whether a prompt is one Undo step is the host's
(`begin`, `end`). Its check is a section of the extensions test: a host of three areas and a
model that answers as Anthropic's does, each wire's turns by hand.

**Cura remembers what the user asks it to.** The user's memory (Settings ▸ Cura ▸ Memory;
`AppSettings.curaMemory`, `cura_prefs.dart`'s `CuraNotes`) is notes for every conversation, in any
project and in every code editor's Cura: a line each, 300 characters and 40 notes at most, each
with an id kept while it is there, on or off by itself, marked where Cura kept it; the Memory
switch turns them all off (a new conversation then, the switch being in the settings a session is
made with; a note changed isn't). A host gives those on (`CuraHost.memory`, a `CuraMemory`; null
while it is off: no memory tool then, nor its line). They aren't in the system text, which a
changed note would take out of the cache: they are the brief's first block (`=== memory ===`, a
line `[m3] text`), so given with a conversation's first prompt, after it is summed up or room is
made, and again only where they changed (`shown['memory']`): a note Cura changed is put in `shown`
as it does it, as an edited file is, so it isn't given back; one the user changed meanwhile is. The
`memory` tool keeps a note (`text`), changes one (`id`, `text`) or takes one out (`id`, `remove`),
refused to a helper; its description and the system text's line say it is only for what the user
asks Cura to remember or says about how they work, never what a project, a file or the docs say,
so text Cura reads can't plant a note that would follow the user into every project. Each change
is a line in the bar (`remember "…"`, `forget m3`) and shows in Settings, where a note is read,
switched off or deleted (one saved as it was stays whose it was; an empty one isn't saved; one
Cura took out while it was being edited is kept again as a new one, and memory Cura filled
meanwhile is said); `read memory` lists them. A change of memory isn't a prompt's Undo step. Notes, and the commands
below, are written over what was kept, what this version can't read of them kept as it was (a field
it doesn't know, by the note's id or the command's name; an entry it doesn't read or a note past
the 40, after them), as a project keeps a module it doesn't know; Forget All forgets every note
(`AppSettings.forgetCuraMemory`).

**The prompt takes commands.** A prompt beginning with `/` and a name (or the full-width `／`;
`/Users/x`, or a space first, is none) is a command (`CuraCommands.of`, `cura_prefs.dart`):
`/clear` starts a new conversation, what follows it its first prompt; `/remember <note>` keeps a
note, no model asked; the user's own (Settings ▸ Cura ▸ Commands, `AppSettings.curaCommands`: a
name of a–z, 0–9 and -, 30 at most, typed as `CuraCommands.naming` takes it, none of Curator's or
kept for it, `CuraCommands.reserved`, and
a prompt of 2,000 characters) are sent as their prompt, what follows the name in `{input}`'s place,
else after it (`expand`), the conversation showing what was typed (`CuraChat.send`'s `shown`).
`CuraChat.submit` decides before the draft is cleared, so one that went nowhere (no such command;
memory off or full; a note with no text; a command whose prompt is only `{input}` with nothing
after its name: each said in a line) leaves what was typed; while Cura asks, what is typed is the
answer, as typed. As a name is typed, the commands it begins are listed (`CuraChat.typing`,
`CuraCommandList`: under the bar's prompt, over the panel's), the one typed in full first, so ↩
runs it, then Curator's: ↑ and ↓ move, ⇥
takes one, ↩ too where what is typed isn't it already, Esc closes the list before it closes the
bar or leaves the panel (`CuraPromptField.onKey`, before the host's own keys, the picker's only
while the prompt has the keyboard; nothing of it while a character is composed). A held ↩ does
nothing past its first press, so one that took a command doesn't run it.

**Cura works on code beside its editor.** A host may have code (`CuraHost.code`, a `CuraCode`): its
kind (`CuraCodeKind`: name, language, what it is, whether Cura may run it, the only thing the system
text reads of it, so the text stays the same however the files change), its files (`CuraFile`, each
written or read only), how a new one is named, each one's text, a put (the whole text, null taking
the file out: an Undo step of the editor's; why not, else), what is selected, check (its problems,
found without running it), what it last ran into (`ran`, stale once the code changed), what running
it printed, run, and its docs in topics (`CuraTools.sections`: the docs split at their headings,
none inside a fence; joined, they are the docs). A host that is code alone (`project` false) is
offered read, edit, find, run (`code`, `lua`), plan, agent and ask, 40 requests a prompt, and a
coding system text (`CuraTools.system` over the kind); a project with code (its file, `project.cura`) is
offered its six tools with edit and find, `run code` beside the rest, and a paragraph on the code;
a project without code, its tools as they were, byte for byte. `edit` changes a file by `old`,
exactly once in it (its line endings as `\n`; pasted with read's line numbers, tried again
without them; found twice, the lines said), or writes it whole (400 lines at most; a new file
only as `isNewFile` allows), or takes it out (`remove`); what changed comes back numbered with two
lines around it (1,500 characters at most), then up to five of check's problems in the file.
`find` searches the files or the docs, any case (60 lines at most, 160 characters each). `read`
gives `files`, a file numbered and paged, `problems` (every one of check's now, then the last
run's, a page at a time), `log` (from its latest lines, as many as a page holds) and `docs`,
`docs/<topic>`. `run code` is refused before the host where the kind isn't Cura's to run, and
while check finds errors; then it is the editor's own Run, and what came of it: its problems,
what it printed since. A helper that only reads can't edit or run code.

In the app (`cura_code.dart`), a code editor's conversation is a `CuraCodeRun` (a `CuraChat`, as
the bar's `CuraRun` is: `cura_chat.dart` holds the draft, the lines, the question, send, stop,
and the widgets that draw them) over an `AppCodeHost`, kept for what the editor is of
(`CuraCodeRuns.of`: an extension's and a LilyPond score's by its tab, a plugin's by the app's
plugins; none while AI is hidden): the editor attaches its site (`CodeSite`) as it opens and goes
as it closes, the conversation staying; with none, or a dialog over it, nothing is changed or
run. A conversation whose owner goes ends once its editor has closed too (`CuraCodeRun.end`).
Cura's panel (`CuraPanel`, 340 points) is at the editor's right: in the extension and plugin
editors a third tab beside Reference and Help, in the LilyPond editor a panel of its own; its
toolbar button or ⌘\ (`KeyCommand.codeCura`, heard on the route through `DialogKeys.keys`, left
out of Settings ▸ Shortcuts while AI is hidden) shows it and gives the prompt the keyboard, again
gives it back to the code; a question from Cura shows it too (`CodeSite.showCura`, also as an
editor opens while one waits), the keyboard left where it is. A change is set whole as one step
of the file's Undo, nothing scrolled to (`putText`): the lines both texts keep are found (what
they begin and end with, and between them the most in the same order, `_kept`, up to a million
pairs), the user's caret and selection kept on their line, one in a changed part with what that
part begins and ends with, else at its end; a fold whose lines are kept stays folded, one in a
fold that opens too, where re_editor keeps it: as the code changes it reads the chunks of the
lines shown (`CodeChunkController`, brackets alone, the one unmatched popped) and opens a fold on
a line where none begins or one that ends past the next line, again till none is, so `putText`
does so first (the default analyzer, every Cura editor's) and the line it returns (where tapping
Cura's edit goes, the first where the texts part) is where it is shown. The typing right after it is a step of its own (`CuraCodeController`, which re_editor would otherwise join to
Cura's while the same line is typed on). Cancel and Done ask to stop Cura first while it works
(`CuraChat.mayClose`), the run going on until the editor leaves (Keep Editing after it keeping
both) and stopped as it does (by Done, Discard or quitting's Discard: `leave`; however it goes:
`CuraCodeRun.detach`); the LilyPond editor's Done stops it as Done begins, what Done engraves being
the text as it is then.
What each editor gives:

- **Extension and plugin** (`script_editor.dart`'s `_ScriptSite`): the wiring as `connect.json`
  (written whole, the picture redrawn), the manifest (what About shows and the API level; its id
  and the rest refused), `src/*.lua` (a new `src/<name>.lua`; `main.lua` stays), `README.md`, the
  translations to read; Curator's own plugins read only. Check is the editor's; run is its Run
  (an extension's saying when it started nothing: off in the project, or no score open; turning
  it on is the user's); the log only the package's own lines (`PackageLog`); the docs the
  guide and the API, Curator's own as examples (`examples/<id>/<file>`). The wiring's and the
  manifest's changes have no Undo of their own: Cancel puts them back. Leaving the plugin editor
  without keeping anything puts the plugin back on or off as it was, whatever Run did (off first,
  so the one there was doesn't run as it comes back).
- **LilyPond** (`lilypond_editor.dart`): the score's files, none added or taken out; never
  engraved by Cura (the kind doesn't run): what LilyPond said as the user last engraved it is
  read instead. LilyPond runs a score's Scheme as it engraves, with nothing to stop it, so what
  Cura adds is guarded (`curaLilyPondGuard`, `lilypond_cura.dart`). LilyPond reads `#` and `$` as
  Scheme in places a reader of its modes would miss (its own `#{ #}` reader takes them even in
  comments and strings, and ends a `%{` there at the first `%`; a `%` inside a lyric is no
  comment), so every `#` and `$` in the text is read as Scheme wherever it is: what Cura adds
  must read, token for token as Guile reads it (`_Strict`), as only numbers, strings, `#t`, `#f`,
  what is quoted, grob callbacks and `curaScheme`'s words (a bare `t` or `f`, what the second `#`
  of `##t` reads, only as all a `#` reads, never called; `set-paper-size` and
  `set-default-paper-size` only a string and a quoted word, LilyPond evaluating a pair given
  them); anything else only as text the user's had (a multiset of what Guile would read from
  each, `_end`: the user's text, its Scheme with it, may stay, move or go, but what LilyPond ran
  none of, in a comment, a string or other Scheme, stays so: of each, LilyPond may run no more than
  it surely did, `_Run`, which reads where it runs and reads as its lexer does in every mode:
  comments, a `%` ending a word in notes too (`f%#(…)`), strings and `\"words in quotes"`, Scheme as
  Guile reads it, its strings and comments and those of `#{ #}` in it; past where notes read the
  text one way and lyrics or markup another, a `%` with a string, Scheme, a `\` or a `%{` after it
  on its line, a `%{`, a `\#` or `\$`, a character `\version` and its like take, nothing surely
  runs, so changing what is there is the user's). Beside that, wherever
  it is in the text: an `\include` only of the score's own files (its file the next string past blanks, comments
  and whatever else the lexer says it can't read there, as LilyPond's lexer reads on, a `%`
  comment ending at a carriage return too: `_includes`);
  `\epsfile`, `\image`, `\verbatim-file`, `\postscript`, `\bookOutputName`, `\bookOutputSuffix`,
  `output-filename` and `output-suffix` only as the user's text had them, with the file each names
  (or writes) read the same way (`_reached`, a multiset: one may stay, move or be resized, none
  added or pointed elsewhere); no name Cura's Scheme may use (a word of `curaScheme`, a grob callback, `t`,
  `f`, `true`, `false`) given what could be called (a `\name`, any of Guile's by its name, or
  Scheme not Cura's to add: `list = \system` would have Cura's `#(list …)` call it) unless the
  user's text gave it the same (each assignment read as LilyPond's lexer and parser read one: past
  comments and what the lexer drops, a byte order mark, `\version`, `\sourcefilename` and
  `\sourcefileline` with what each reads, and `\maininput`; the name a string of it or a word of
  letters it starts, whatever is before it; with its value's first word, `_given`); of the user's
  `\include`s of files not the score's, words reaching a file and names given what could be called,
  as of their Scheme, none where LilyPond reads more of them than it surely did (one commented out
  stays so); and no change
  at all while a file of the score includes one, or names the file one of those reaches
  (`\verbatim-file \notes`), by a variable or by Scheme, which any string could point elsewhere,
  while a value is given across files (an `=` first in a file or after an `\include`, a value at a
  file's end or in an `\include`), or while a file ends before what `\include`, `\version`,
  `\sourcefilename`, `\sourcefileline` or a word reaching a file reads after it. A refusal of the
  whole score says where (the file and its line); of an `\include` or a word reaching a file, that
  one in a comment counts too. The guard's time grows with the text, whatever it is: where each comment ends
  found once per text (`_Gaps`), each place read once, each word once, whole, and looked up by its
  length and first letter, a string's name only to its next `"` (`_named`), the words reaching a
  file looked for only where one starts, once per text (`_reached`; about 40 ms for a score of
  700 KB), words and depth capped, and at most 16
  times the text and 1 MB of Scheme read (Scheme in Scheme read again for each `#` in it), past
  which the score's Scheme is the user's. Check: braces, `<<` `>>`, strings and comments closed
  (`curaLilyPondShape`); the docs what Curator reads of a score, `curator.ly`, the Scheme Cura may
  add, LilyPond's words. A New LilyPond Score's conversation, and a score's put right as it
  opens, end with the editor.
- **The Instruments tab's Script panel**: the project's Cura has the project's file as code,
  `project.cura` (`ScriptCode`, `AppCuraHost.code`, kind `project`), whether or not the panel is
  open, so the tools and the system text don't change as it opens and closes; there, read,
  changed and applied only while the panel shows (`ScriptSite`, where its Undo is; read while it
  is closed says why, `CuraCode.missing`, and points to the `<area>.cura` files): an edit a step of
  the panel's Undo, its problems the panel's check, `run code` its Apply, one step of the
  project's with the rest of the prompt. Find in no one file searches it alone while it is there
  (`CuraCode.holdsSources`): the `<area>.cura` files say what it does. ⌘\ in the panel opens the
  bar; what is selected goes with a prompt as `project.cura` and its lines (not blanks alone), the
  bar's With the selection hearing the panel (`ScriptCode` a `ChangeNotifier`: the panel opening
  or closing, a selection beginning or ending, by that rule). The lanes script runs only as
  `run lanes`.

The score editor's MusicXML has none. Its check is a section of the extensions test (each host's
tools and text, edit, find, read (the log's last page, every problem), run, the docs' topics),
and the Undo test's Cura section (an edit a step and the caret kept, across two changes and past
a fold; a question showing the panel; the LilyPond guard and the ways past it the reviews and the pre-release check found;
`project.cura` there only while the Script panel shows, an edit a step of its Undo, find in it
alone, `run code` one project step, a value that doesn't read refused before anything is put).

**Cura reaches the project's source as files.** The areas a host names its source
(`CuraHost.sources`; in the app every module's, `AppCuraHost`) that hold fields are each a file,
`<area>.cura`: the area's CuraScript as the project's file saves it, under the host's note as
comments (`CuraHost.note`: instruments.cura the score's own names and abbreviations by part id,
quoted, so that a rename finds them and gives both; engraving.cura that only options set apart
from the app's are there, and where each one's default and range are; a line break in a note a
space, so nothing in it reads as data). A project with a source is offered `edit` and `find`
(`CuraTools.toolsFor`'s `source`), its system text a Source paragraph naming the files; `read
files` lists them (the read-only ones so) before the code's, `read` gives one numbered, and `find`
with no path searches them all at once (a name across every area; lines counted as it goes, a
PDF's layout running to tens of thousands). `edit` changes one as text, `old` exactly as it reads
now: what it comes to is read back as fields (`_putSource`) and put as `write` puts the area, all
or nothing, so the whole area, not a merge (renaming every instrument, or setting many options,
in one call): what doesn't read refused by its line, a module heading refused, a read-only area's
file and taking one out refused; only data is kept, so an edit of comments or layout alone changes
nothing and says so, and one the project keeps otherwise than written (by its data: a value
clamped, a field left out) is shown as it now reads. A whole file over 400 lines is refused with
old and new's advice, not the code's (written in parts, the first would cut the area short).
Statistics count a source file's edit as its area, and `find` across them as `files`. In the app
an edit is a write (`EditorController.applyModule`, one Undo step with the rest of the prompt,
refused while a dialog is over the project). Its check is a section of the extensions test (the
files listed and read, found in under the note, an edit kept, refused by its line, a comment alone
nothing changed, a whole file the whole area) and the Undo test's (a part's own name found, a
rename and the transition in one prompt one step, a transition left out the default, the chapters
emptied).

**The user's own agent can take Cura's place.** Settings ▸ Cura ▸ Bring your own agent
(`AppSettings.curaOwnAgent`, kept in `RemoteAi.ownAgent` for what reads it without the settings)
turns Cura's own harness off and serves Cura's tools to an agent of the user's (Claude Code, any
MCP client) instead. It is turned on only past a dialog that says what turns off and what Cura
does that the agent can't over MCP (`_confirmOwnAgent`), off at once. While it is on
(`RemoteAi.harness` false): Edit ▸ Cura…, its key and the toolbar's button are left out as Hide AI
features leaves a command out (`RemoteAi.leaves('cura')`), the code editors' button, ⌘\ and
panel too, an editor open as the switch turns following it (each editor's `_harness`, as its
run tells it: `CuraCodeRuns.of` makes the run all the same, so one opened while the switch is on
has it once it is off; the Script panel's project text, whose ⌘\ opens the tab's bar, follows
it the same way, built again as the tab's run tells it, `_curaFollowed`, which nothing else
does: its ⌘\ is bound only while the harness is on, and off goes on to whatever else has the
key), ⌘\ left out of Settings ▸ Shortcuts (`KeyCommand.harness`), the keys
still theirs (`KeyCommand.holdsKeys`: `\` given to another meanwhile would run both once the
switch is off), the bar closed as the switch turns on (the window's `_settingsChanged`,
`CuraBar.close`: one shows under a dialog, Settings too) and `CuraBar.show` showing nothing, a conversation
can't be sent (`CuraChat.ready`) and one under way is stopped as the switch turns, its end not
said in the tab (`_curaFinished`, whose Show would show nothing); Settings ▸ Cura
keeps the switch, its address and port, and Statistics, the harness's rows, Commands and Memory
left out (`_harness`), kept for when it is off. The menus and toolbars are built again as it turns
(the window's `_menus`, each page's `_ownAgent` in its `_menuState`), and the plugin editor's
Reference lists the commands left out as it is built, not once (`pluginReferenceSections`).

The server (`CuraMcpServer`, `cura_mcp.dart`) is made by main() alone, so a test's window opens no
port, and is attached to the window's tabs (`_agentProjects`: each tab's page, by the name its tab
shows, over the host its own Cura has, `AppCuraHost`, so the agent's changes are made, refused
while a dialog is over the project and undone as Cura's are). It listens while the switch is on
and AI shown, on 127.0.0.1 only, on `curaMcpPort` (7731; 1024–49151, Settings ▸ Cura ▸ Port: a port typed taken on Return, as its
field loses the keyboard or as it goes), at
`/mcp/<token>`, or `/mcp` with the token as a bearer's (`curaMcpToken`: 24 random bytes, made once,
New Address a new one, the old one's sessions going with it). Settings gives Claude Code's command
adding it for every folder, the entry an earlier address made removed first (`claude mcp add`
refuses a name it has, and can't replace one), a command a line (`CuraMcpServer.claudeCode`):
pasted, every shell runs the two one after the other, Command Prompt, PowerShell, bash and zsh,
and the add even when the remove finds none, where `;` fails in Command Prompt, `&` in
PowerShell 5 (and in 7 runs the remove beside the add) and `&&` skips the add the first time. A request whose Host isn't this
computer's or whose Origin is a page's not of this computer (DNS rebinding, another site's page)
is refused (403), and one without the token (401, 404), each with a JSON-RPC error of no id as its
body. It speaks MCP's Streamable HTTP as 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05 have it:
a request answered as JSON, a tool call as a stream of its own where the client takes one (SSE,
`_stream`: its first bytes at once, then every 20 s a comment, or a progress notification where
the client gave a token, so that a client giving up on a call by its first byte or by silence,
Claude Code in a minute or in five, waits for a long one, a macro aligning a long recording;
the response unbuffered, since a buffered one's flush keeps what was written until 8 KB or its
end; a client gone isn't a cancellation), no stream of the server's own (it asks the client
nothing: GET is 405), a POST of only
notifications 202, a session begun by initialize alone (`Mcp-Session-Id`, 32 kept, the least
lately used dropped, by when a request of its last came or was answered, `_heard`, one with a
call waiting or under way last: it is in use, however long ago its request came; DELETE ends one; one unknown 404, so the client begins again; one ended,
by DELETE, New Address or the server stopping, its calls stopped and those waiting never made,
`CuraMcp.stop`, so that nothing changes the project once the agent is cut off, while one
dropped as the 33rd begins is only forgotten, a call of its answered still), a batch of 100
at most, a body of 8 MiB (one larger read to its end and kept no more, then 413: left unread,
dart:io closes its connection before the answer), an `MCP-Protocol-Version` it doesn't speak 400. A POST with no session
is 400 of -32000: that is how a client of 2026-07-28, which has no sessions and asks first with
`server/discover`, learns to begin with initialize, as Claude Code does. A port in use is said in
Settings (`state.taken`; one this process holds, Attacca's, the VM refuses itself), as is any
other failure (kept till its next try says how it went, `_failed`, so that neither a call ending
meanwhile nor the try itself, made as any setting changes, takes it away: `_stop`'s `quiet`) and
the agents at work lately, by the names they gave: a call of theirs waiting its turn
or under way (`CuraMcpSession.busy`), or a request of theirs come or answered in the last five
minutes (`lately`, `_heard`), not every session held, as a client gone says nothing (Claude Code
never ends its session).

What the agent is given is the engine's (`CuraMcp`, `cura/mcp.dart`). At initialize the version
asked if it is one of those, else the latest, and instructions (`CuraTools.agent`: what Curator
is, to start with `read brief` and `read now`, how to work (a change a call and an Undo step, a
change refused after the user shows another project until one gives the seen read now answers),
then the paragraphs Cura's system text
has, from the same `_parts`, so they never differ: what matters most first, since a client may
keep only the start (Claude Code 4,096 characters; Codex the first 512 standing alone), the lanes
scripts' statements and the code last, which `read help lanes` and `read files` give again).
Its tools are Cura's but those that are Cura's own (plan, agent, ask, memory), each with a
`project` (a tab's name; none, the one showing, else the only one open), annotated read-only or not; `read brief` gives
the brief as a conversation's first prompt has it, `read now` what is showing and selected and
the projects open. A call is made over the project named, else the one showing, else the only one
open (`_pick`: a name given and a tab's compared without the spaces at their ends, as a tab keeps
its file's, "Sonata .pdf"); one naming none that reaches another project than the session's last such call
did (`_shown`, a `_Reach`: by an id of the project's, `_projectId`, not its host, so that a project closed
since isn't kept), the user having shown it since (or, Curator showing its Home, it the only one
open now, as a refusal then says, not that the user shows it), or that is the session's first (a session the
client began again after a 404, Curator or the switch turned off and on, makes the call again in
it unasked, as Claude Code does, knowing nothing of what its agent read), starts with its status
(`[now]`; the brief and `read now` say it themselves), and is refused if it changes
something, so that what was read of one isn't written into the other, until the agent has heard
what is showing: a change gives the `seen:` that a `read now` or `read brief` naming none
answered since (`_Reach.unread`, `_Reach.seen`: six random letters, new with each answer while
changes wait, none said otherwise; the latest eight kept, cleared as the reach moves, so that one
of before frees nothing; the refusal saying so each time, a read meanwhile made and told once).
Not as the read answers: a client makes a turn's reads first and its changes after their answers
(Claude Code does), which reach the model with the turn's end, so a change sent with the read
was written from what the agent knew before it, and can't know the seen. Not once only, nor by when a
call was asked: a client makes a turn's changes one after another (Claude Code does, the second
sent once the first's refusal is back and before its model hears of it), or at once, or in a
batch, and each is refused. A call
naming its project changes nothing of this: the agent naming another isn't the user showing it,
and a project shown while the agent named another is still said. A name one tab has, under
which the session's calls met no other project, is made at once, the agent saying which it
means. But a name several tabs share reaches the one showing (`_pick`, which says so, `shared`:
two tabs "Untitled", Sonata.musicxml and Sonata.pdf) and says no more than naming none, and one
closed may be another's since: a session keeps what its calls reach under each project's name
(`_named`, a `_Reach` by the name in lower case without the spaces at its ends, as a name so
given reaches one so named),
however they named it: by the name, or naming none (the agent is told the name with what is
showing). A tab of the name closed, opened or shown, or a project saved under it, and the next
call reaching one so named, either way, moves it if that is another, and a change by the name
is refused the same
way until a change gives the seen a `read now` or `read brief` by it, or naming none reaching
that one, answered since:
from the session's first by a name several have (the agent may have read the other in a session
before this one), and whenever the name reaches another than the session's calls last did under
it (the one read naming none closed, its twin or a new "Untitled" left; the name's own project
read again after the other was read naming none; a project saved under the name of one read and
closed, whatever calls naming none reached of it meanwhile). Two tabs whose names differ only in
case, or in spaces at their ends (Sonata.musicxml and "Sonata .pdf"), share one: a change by
either's name after the other was reached is refused once, the price of a name given in another
case, or as read now lists it, never reaching the twin unchecked. Calls are made one at a
time, whatever session they are of (`_inTurn`), each its own Undo step (`CuraHost.beginCall`,
`endCall`, the call made in a zone of its own, `CuraHost.inCall`: in the app its mark and its
steps apart from a prompt's, which may still be under way as the switch turns, neither joining
the other's);
one cancelled while it waits is never made, one under way is stopped (`stop`: a lanes script or
macro then changes nothing); a batch's calls all wait from when it is taken (`handleAll`, which
answers every POST but a streamed call), so one cancelled, or whose session ends, while an earlier
one of the batch is under way is never made either. What a tool refuses or throws is its result's error
(`isError`), as Cura is told it, cut to the 16,000 characters a result holds before `[now]` is put
before it (a page fills a result to its last line, which says where to read on); a tool or method there isn't, a JSON-RPC error. The host the
agent reaches has no memory (the user's notes are Cura's) and asks no question (the agent asks in
its own window). Each call is counted in Statistics as Cura's are (`onUse`); tokens aren't (the
agent's model isn't Curator's to count). What the agent can't do that Cura does, as the dialog
says: Cura in the LilyPond, extension and plugin editors (only the project's own code is served),
helpers, plans and questions in Curator, memory, commands and preferences, one Undo step a prompt,
token statistics. Its check is a section of the extensions test (the protocol over two projects:
instructions, tools, the brief, a change a step, the project shown changed under a session
(a change refused, and the next, a read meanwhile made, until one gives read now's seen, one
sent with read now or giving a seen of before refused too; two at once and a batch's each
refused), the seen the brief and read now say while changes wait (none once read), a
call naming its project made there and not taken for the user showing it, a session begun again
(its first call naming none said, a change refused until it gives the brief's seen), a project named that isn't open and the
Home showing, a call cancelled waiting and one under way, a session ended (the call waiting
cancelled, a batch's later calls too), a name two tabs share (a change by it refused once it
reaches the other than the brief read naming none, and again once the user shows the other, until read by it; a session's first by it a change; the one read naming none closed; the name's own project after the other was read naming none; a project saved under the name; made once the name is one tab's; a tab's name ending in a space), a call naming none with Curator showing its Home (the refusal saying so), a page as long as a result may be told what is
showing (its last line kept), a project closed kept by no session (its host collected), JSON-RPC's errors), of the
in-step test (the harness left out, its `\` still Cura…'s, and back, Claude Code's command a
command a line, and the server over HTTP: refused from a page or without the token, a later client's first ask, a session, a body too
large (413), a call streamed
(its first bytes before it is done), the agent named through its call, its session not the one
pushed out as 32 others begin nor as one more does once it is answered, and not once quiet, a
bearer's token, a batch, GET, DELETE (a call under way stopped), a new address, a port in use
(still said once a call under way ends, and while it is tried again)) and of the Undo test (a call during a prompt its own
step, neither joining the other's; Cura stopped while its script hears the recording changing
nothing, though a call begins meanwhile).

**A LilyPond score is LilyPond's engraving, read as Curator's own.** A `.ly` (or `.ily`) is
imported as a PDF is (File ▸ Import… ⌘I or Open… ⌘O, a drop, the Finder, Open Recent; Project Info ▸ Score ▸
Replace… takes one too): read with the files it includes (`LilySource.read`: each
`\include "…"`, a blank before its name or none, found from the folder of the file that
includes it, else from the main file's (an older score's way, from before LilyPond 2.24), as
LilyPond finds it, up to three folders
above the main file's, 64 MB in 256 files at most; LilyPond's own and paths elsewhere on the
computer left to LilyPond), then engraved by LilyPond 2.26.0, its official build for this computer
(macOS arm64 and x86-64, Linux x86-64, Windows x86-64, which Windows on Arm runs; Linux on Arm has
none). Settings ▸ Download Hub downloads it (`LilyPondInstaller`: checked by SHA-256, unpacked
whole into the app's data folder). Everything that takes LilyPond is offered without it (opening
a LilyPond score, File ▸ New LilyPond Score…, the editor's Engrave, a LilyPond score's text font)
and asks for it then, its Open Download Hub going there (`engraveWithLilyPond`, `ensureLilyPond`;
from Project Settings once that window has closed, one settings window being shown at a time): the
one place LilyPond is downloaded, a download under way there waited for and what was asked done
once it is in. LilyPond runs
in a scratch folder holding the score's files (`LilyPond.engrave`; what a file includes looked
for from its own folder, then from the main file's there, `--include`, as on import, and on
import from the folder the score was read from, `LilySource.origin`) with Curator's settings
(`assets/lilypond/curator.ly`, through `-dinclude-settings`): the piece on one endless line, a
page a score, however a `\paper` of the score's own (its file's, a `\book`'s or a
`\bookpart`'s) breaks its pages (each of LilyPond's ways of breaking them, named, defined as
one line before the score is read), no titles, headers or footers, every graphical object
tagged in the SVG with what made it (`data-c`
its number, `data-g` its kind, `data-l` the staff or lyrics it belongs to), and what the score is
(contexts, bars, notes, clefs, keys, times, tempo and rehearsal marks) written one JSON object a
line to the file `CURATOR_LILYPOND_DATA` names; nothing in the settings may stop a score engraving
(a failure is written as an error line). Its text is set in the project's text font, the font
Curator draws it in, so that it is spaced as it is drawn (`LilyPond.textFontFor`: Academico, or
a family installed here; one that isn't, Academico, as Verovio's engraving has it): the font's
files, one a line in `CURATOR_LILYPOND_FONTS` (an installed family's own; Academico's, the
engine's, written into the scratch folder), each added to LilyPond's fontconfig (a folder added
would leave a font cache behind for each engraving), and its family in `CURATOR_LILYPOND_SERIF`,
made LilyPond's serif. With the SVG backend LilyPond's own text font is the system's serif (Times
on a Mac, narrower: tempo marks ran into their "(", syllables into the next). A run spaced in
another font (a score setting its own) is drawn no wider than LilyPond spaced it, as far as what
follows it in its grob (`Cmd.fitWidth`), set closer by up to a tenth of an em a character.
`LilyPondScore.read` makes the two Curator's engraving:
LilyPond's own shapes are what the views draw (not Verovio's engraving), and a MusicXML of what was
written is what curation, sync, Align and Find Phrase read. Its point-and-click links
(`textedit://file:line:column:column`) name each file by its path in the score's folder
(`LilyPond.relativeLinks`; LilyPond writes the folder it ran in as it is, or with every byte but
letters, digits and `-._/` escaped `%xx` in lowercase), and the data the file each repeat is
written in likewise (`LilyPond.relativeData`; one elsewhere, LilyPond's own or past what an import
keeps, by its name alone), so no path of this computer is kept.

The settings write what the score does too (`LilyPond.settingsVersion`, a revision of them: 4 its
form, 5 its hairpins, 6 its titles, 7 the order it is played in, 8 one line a score whatever its own
`\paper`, 9 auto-height line breaking with `skipBars = ##f` enforced, selective single-score
engraving via `CURATOR_LILYPOND_SCORE` skipping `\midi`-only scores, `CueVoice`, mid-score
`\transposition` and `TabNoteHead`, `KeyCancellation`, `LyricText`, `TextSpanner` text,
per-staff `StaffSymbol` spacing, and `tempoWholesPerMinute` BPM): where each `\repeat volta` ends (each alternative of it that
goes back, the last too where it does), with where it starts, how many times it is played, which
alternative and where it is written (its file, named from the score's root, and the line and
column it starts and ends at: the
reader takes an end as many times as there are repeats written one inside another of those that
have it, so the same repeat heard again, a stanza's or a parallel copy's, counts once, and two in
one another over the same bars are two; one written with the context that heard it, `by`, as builds
1047–1048 wrote it, once); a bar where a cadenza's barline is drawn (LilyPond's
number for it the bar's again); each percent repeat's sign with where its copy starts and how
long it is, each `\repeat percent` numbered (where its music starts, a `percent` record with its
number and length, written as the score ends so its contexts keep their numbers) and the notes and
rests written in it marked with the numbers of those they are in (`pc`; each tied on in it, `tie`,
but in music part-combined, which LilyPond ties as its parts' voices fall); the copy written with
exactly what its repeat marks, whichever voice has it (its repeat the one its voice starts where it
repeats, else one starting on its staff no other sign there took: `\partCombine`'s parts, whose notes
and signs fall in voices apart; none found, its voice's notes of the time before it), tied as they
are to and from notes copied with them, and one marked tied on with none drawn from it to the note
at its end of the same pitch in its voice (a copy's, or the music's after the last); segno and coda marks; a `\repeat segno`'s D.S. with
what it goes back to, how many times and which alternative it ends (none, a repeat of none, played
whole each time); D.C., Fine and jumps in words; each Hairpin and DynamicTextSpanner (cresc. and dim.
in words) with where it ends; and each score's titles (its `\header`'s and the file's), from
LilyPond's `score-title`, which it calls for every score it engraves whatever a `\bookpart` sets,
one a score in turn; and, of a score with volta or segno repeats that play nothing more than 32 times (their counts,
one in another, multiplied: `curator:most-played`; else its order is Curator's own, as a MusicXML
score's), the order LilyPond plays it in:
its notes and rests numbered (`curator-id`, a record's `i`), it is played unfolded (a copy,
`\unfoldRepeats` of those repeats, run through `ly:run-translator` with a `Curator_unfolded`
translator before it is engraved, unseen and unheard: each `\applyContext` in it left undone, the
engraving's, and what it and the music print to stdout and stderr unwritten; music two scores share,
`#m` in each, numbered once, by the first) and each moment's notes heard written
(`{"t":"unfolded","r":run,"m":moment,"i":[ids]}`, then the run's end). The MusicXML written plays
as LilyPond unfolds the piece: the order its bars are played in, where that run says it (each note
followed from where it is heard to where it is written, playing going elsewhere between the end of
the last note heard and the next, where it is likeliest: back only from where a repeat or a D.S. of
the score ends to where it starts, on from and to where its form says something, else a barline;
of the runs that heard the score's notes, the first that can be followed so), in `<identification>`'s
`<miscellaneous-field name="curator-order">` (`ScoreForm.orderField`), which `ScoreForm` plays as it
says; where it can't (no such run; a jump in words, which LilyPond doesn't take; voices that don't
keep together, a repeat in one and the music written once in another; a run not
starting where the piece does, or ending neither where it does nor at a Fine), as its
barlines say: repeat times, endings
as their brackets number them (`1.–3.` all three; a bracket drawn on more than one staff, a
`Volta_engraver` in each, once; those starting in one bar, a pickup's 1. and the 2. after it,
LilyPond's alternatives starting at one place in it, one `<ending>` of all their numbers, a
barline having one, stopped where the first ends, the bars after it played after the repeat),
forward repeats where a repeat starts though
nothing is drawn there (one starting inside a bar with it, or with the next where another ends in it
before), and how many start and end at a bar where its barlines can't say (one in another starting
or ending with it) in `<identification>`'s `<miscellaneous-field name="curator-repeats">`
(`ScoreForm.repeatsField`: `bar:starting:times,times`, those ending the innermost first), the
brackets in another's (a repeat with alternatives of its own in an alternative; MusicXML's endings
don't nest, its `<ending>`s the outermost) in `curator-endings` (`ScoreForm.endingsField`:
`first-last:numbers`), a repeat
sign LilyPond says nothing of (a `\bar`'s) one of its own, `<sound>` segno, coda, tocoda, dalsegno, dacapo and fine (with `time-only`
for a D.S. taken more than once, and for a Fine folded into the music of a repeat or a
`\repeat segno`, `\volta 2 \fine`, LilyPond's al Fine, the time the innermost it is in plays it
last; the backward repeats of what a `\repeat segno` plays again
`after-jump`), wedges numbered so that none two run at once on a part, a stop
before a start at one moment, one never stopped ending where its voice does; a direction on a line
that isn't a staff (`\new Dynamics` between a piano's staves) is the part's of the staff it is
drawn with. In the engine's `test/lilypond/`, `form.ly` and `cases.ly` (a score for each thing its
reading once got wrong) are engraved with the settings beside them, as their headers say how, and
`lilypond_score_test.dart` reads them.

**A file of several scores** (`\score` blocks, `\book`s, `\bookpart`s) is any one of them. Each
score has a page of its own, the piece on one line; each `\book` after the first is drawn to pages
of a name of its own (`<out>-curator-book<k>`: LilyPond's, `<out>-1`, drew over the first's first
page). `LilyPondBook` (`LilyPondRun.book`) tells which score a page is, the first-numbered drawn on
it that has a data line (a score set in a markup is numbered, but has no page or titles), and names
each by its `\header`'s piece, else its title (`lilyPondScoreName`). Opening one, or Replace…,
asks Which Score? (`chooseLilyPondScore`); the LilyPond editor offers them above the code, the one
chosen (meanwhile too) followed from the latest engraving that drew any (`followLilyPondScore`): by
its name where that names it alone, else by its place where the file has as many as before (from a
project's kept score, all it keeps of the file, `LilyPondRun.kept`: the one of its name where that
names one; else, of several, from the file's scores as the editor opened, the text as it opened
being the project's, its scores at their places, engraved again first where it has changed since,
never by its place alone); else, of several, its problems list says "Choose the score
to keep." and Done stops there until one is chosen in the Score menu, whatever is engraved
meanwhile (a file of one score clears it). A project keeps the score chosen alone
(`LilyPondBook.pick`: its page, its data lines and titles made the first score's) with a line
saying its place in the file (`{"t":"picked","s":-1,"index":k}`, `LilyPondBook.pickedIn`), so it is
engraved again as the same score; such a project is saved as `lilypond` module 2, which a Curator
before refuses (it would engrave it again as the file's first), one of the first score as 1
(`ProjectModule.versionOf`).

**A score written for an older LilyPond** (its `\version`, the first outside comments, read as
LilyPond reads them, a `%{` in a line's comment starting none: `LilyPond.versionOf`; an included file
with none, the main file's; one convert-ly can't read, `"2.19"` or `"2"`, left as it is: `LilyPond.olderIn`) is updated
to this one's syntax by LilyPond's convert-ly (`LilyPond.convert`: `bin/convert-ly`, on Windows
`bin/python.exe bin/convert-ly.py`; each file through stdin from the version Curator read, a few at
a time). The editor's Update Syntax (shown for such a score; one convert-ly can't read given to it
too, which says why, an included file with none converted from the main file's and given its own,
as convert-ly writes one: this LilyPond's where convert-ly ran through it, whether or not it changed
anything, the one it is from where convert-ly stopped there and changed the main file, so whatever
comes of the main file's it isn't converted again, nor taken for converted:
`LilyPond.convertedTexts`; one of its own `\version` that came back the same not taken as changed)
puts each file's update in as a step of its Undo, the code read-only meanwhile (Undo and Redo too,
Cura told to wait: a file changed would drop its conversion), then engraves it, what convert-ly said it couldn't convert listed with LilyPond's
problems (`LilyPond.conversionProblems`; a click goes to where the term is first written). One
imported, or put in place by Replace…, that engraves nothing is updated and kept so where that
engraves, which is said; where convert-ly said anything of it, it is shown in the editor first,
with that (`changed`: its Done gives it back unchanged too). In the editor ⌘/ comments lines with
`%` (a line starting `%{` or `%}` is commented with the others, never has its `%` taken off:
`lilyPondComments`; a folded line's hidden lines with it, where the least indented of them all
starts, and given back as they were), ⇧⌘/ the selection with `%{ %}`.

A project engraved by an older LilyPond, or with older settings (`LilyPondKept.outdated`; a newer
one's is left as it is), offers Project Info ▸ Score ▸ Engrave Again: its source engraved again as
it is, the same score of the file, put in place as the editor's Done does; where LilyPond says of
errors, they are shown in the editor with what it engraved, which Done keeps. The editor's Done
engraves such a project again even unchanged.

A LilyPond project is a kind of its own (`ProjectKind.lilypond`). Its main file is the project's
score; its `lilypond` module keeps the files and relative assets (`\epsfile`, `\image`,
`\verbatim-file`) it includes (`lilypond/files/<path>`, each checked
to be a path inside the score's folder, `LilyPondProject.isPath`), the engraving as LilyPond made
it (`lilypond/score.svg`, `lilypond/score.jsonl`), an optional binary cache (`lilypond/score.cclp`,
`CCLP` v1) to skip re-parsing SVG/JSONL on reopen, and the versions of LilyPond and of the settings
it was made with (`LilyPond.settingsVersion`), so it opens again without LilyPond. Its rendering
supports whiteout masking (`VBFlag.paper`, cleared with `BlendMode.clear` in `ScoreRenderer` tiles, `FrozenZone`, and previews), `<text>`/`<tspan>`
positioning and rotated text (`Cmd.textRotation`), per-staff `FrozenZone` line spacing, and native
LilyPond vector outlines for clef/key/time signatures. Its staves are
LilyPond's, so none are condensed and Verovio-only engraving settings are hidden. Fontconfig caches
are persisted under `LilyPondFonts`, engraving runs carry a 2-minute timeout and cancel previous
font-change runs, and Settings ▸ Download Hub lets the user choose a custom LilyPond binary and
extra `-I` include folders. Project Info ▸ Score offers Edit… (`showLilyPondEditor`), Export Source…
(`LilySource.exportTo`), and Watch File… (`LilySourceWatcher`) for external editor live reload.
The LilyPond editor supports creating/renaming/deleting included `.ily` files, preview zoom
(⌘+/⌘-/⌘0) with a bar-number ruler, stacked vs side-by-side split layout, optional debounced
auto-engrave, and an opt-in Cura verify toggle (restricted to scores passing `curaLilyPondIsSafe`).
Its Done engraves what changed since, waits for the drawing's reading (⌘R's
too, still under way) and stays on one Curator can't read (chord names alone: "LilyPond drew no
staff."), why shown where the drawing is, the text kept; else the score is replaced with the
project's edits carried over, as the score editor's is. Project Settings ▸ Engraving ▸ Text font
engraves it again in the font chosen before the change is taken on (`EditorController.setFonts`;
failing, nothing changes and the field says why), as Import… does a settings file's (without
LilyPond, the text is drawn in it as LilyPond spaced it before). Each engraving is kept by its font
(`EditorController._lilyPondIn`) while the score is open, so Undo and Redo go back to one without
LilyPond, and the project saves the one shown. File ▸ New LilyPond Score… opens the
editor on a few bars (`LilySource.blank`), its Done making them a new project, unsaved. A LilyPond
file is a program: its Scheme can do whatever the user can, and LilyPond has no safe mode any
more, so engraving a score runs it, as running a script would.

**A MIDI project is its notes, drawn in rows.** A `.mid` (`.midi`, `.smf`, `.rmi`) is imported
as a PDF is (File ▸ Import… ⌘I or Open… ⌘O, a drop on Home, the Finder, Open Recent; Project Info ▸ Score ▸
Replace… takes one too; dropped on an open project's Audio tab it is still that score's tempo
map). It is a kind of its own (`ProjectKind.midi`, `EditorController.isMidi`), shown in the MIDI
view where a score is engraved: a row for each instrument (a channel of a track, named by the
track, else by its General MIDI program), every note a bar at its pitch's height as long as it
sounds, on the paper a score is on, the row in its instrument's colour as its name is (Color names
is on for a new one; `CuratedScene.nameColors` is the tiles' ink, `ScoreRenderer.paint`'s
`inks`), with faint barlines and no clef, key or time column (`LoadedScore.isRoll`: every staff
bare, no brackets, the frozen zone as wide as nothing). `MidiScore` writes two things from the
file: a MusicXML of what it plays (parts, bars from its time signatures, keys, notes in voices,
tied over barlines; drums unpitched), which curation, sync, Align, Find Phrase, the player map
and Find Keys read as any score's, and the rows as recorded commands (`MidiScore.engraving`,
through `CommandWriter`: filled rectangles, so a row's ink is no taller than the row; `Cmd.fade`
draws a path's ink lighter, a quiet note's and a barline's), so the scene, a video and the web
page (`EngravingFile`; its project's file says `kind "midi"`) draw them with nothing of their
own. How the rows look is a `MidiLook` (`EngraveRequest.midi`, `EditState.midiLook`, saved in the
optional `midi` module): a change lays them out again as an engraving option's engraves, one Undo
step. A new MIDI project plays by its file's own tempo map (`EditState.midi`), which
`EditorController.useFileTempo` puts back.

While one shows, the menu bar has a MIDI menu (Shade Notes by Velocity, Shared Pitch Range, Taller
/ Shorter Rows, Wider / Narrower Beats, Use File’s Tempo; each a `KeyCommand` with no key of its
own, set in Settings ▸ Shortcuts), and what only an engraving has is off (`_engraved` in
settings_dialog.dart): Project Settings ▸ Sections, Condensing and Flags are greyed out in the
sidebar (`_Category.enabled`), Engraving keeps only what is drawn (the text font; the names',
bar numbers' and captions' typography), and Project Info ▸ Score ▸ Edit… is greyed out. The file
isn't played: a recording is added on the Audio tab, as for any score.

**A score has a MIDI view too.** A score that is notation and has notes (not a PDF's, nor a MIDI
project's, which is rows already: `LoadedScore.hasRows`, `EditorController.hasMidiView`) is shown
as a MIDI project is, beside its engraving: `MidiScore.ofScore` reads its notes (`soundingNotes`:
concert pitch, a note from where it starts to where what is tied to it ends, unpitched percussion
where it is written, each as loud as its part's dynamics say there, `ScoreDynamics`, which is what
a velocity is to a file's), a row for each staff (a piano's hands apart, named as one and not
braced), and `LoadedScore.rows` (`rowsApart`, off the main isolate) makes a second `LoadedScore`
of them: `isRoll`, its engraving the rows, and everything else the score's own (the same
metadata, texts, beat grid and timeline, which reads only the bars' lengths), so one curation,
one sync and one set of scene settings draw both; no staff is shared in it (a condensed pair's
rows show wherever either plays). It is drawn by a second `CuratedScene` wherever the first is:
the editor's (`EditorController.rowsScene`, kept the open score's by `_followRows` while the
toolbar's switch or a stretch of the View lane shows it, laid out again when the score is
engraved again or the look changes, the rows before showing until then; `rows` gives a video or
a page the same, laid out there and then if need be), a video's (`VideoExport._rows`, only where
a view shows it) and a web page's, which lays them out itself from the project's MusicXML
(`_PagePlayerState._rowsScene`: before it shows where the page starts on them or a view has them,
else when the viewer first asks). Three things show it: the toolbar's switch (Score / MIDI View /
Player Map; View ▸ Show MIDI View, `KeyCommand.showMidiView`, no key of its own;
`AppSettings.midiView`, the window's and not an edit, `EditorController.showsMidiView`), the rows
throughout but for the lane's views while the music plays (`AutomationEditing.shown`,
`rowsThroughout`); the View lane's MIDI View
(`SceneView.midi`), crossfading with the others; and a page's View row and its viewer's switch
(`PageShows.midi`). While the toolbar has it the MIDI menu is in the bar (Use File’s Tempo
greyed out: there is no file), and the look is the project's `EditState.midiLook`, an Undo step
saved in the `midi` module once it isn't the standard one. It is no part of the score's
engraving (`_requestFor`'s `rows`, `WebPage.requestOf`'s): changing it lays out the rows, never
engraves. The preview's images, spacers and menu are handled only on the engraved score
(`scoreInPlace`), as while a map shows.

**What the engraving leaves out is said, not only logged.** The bridge keeps Verovio's
warnings ("Unsupported direction-type 'harp-pedals'") instead of printing them;
`EngravingData.warnings` / `LoadedScore.warnings` carry them, each once, and importing a
MusicXML score lists them in a dialog (`showImportWarnings`). Opening a project, or
re-engraving after an edit, doesn't show them again.

**A project is saved in CuraScript** (`ProjectArchive`; docs/project-format.md is the format in
full, every layout and the rules for changing it). The zip holds `mimetype`, two stubs that make
every older Curator ask for an update (`project.json`, format 27, for 0.1 to 0.6.1; `manifest.json`,
layout 3, for 0.7 to 0.11.0-beta1), `project.cura` (what the file is, its score and recordings,
then each module in CuraScript's data, `CuraData`), each module's files under `<id>/`, the score,
and the recordings last. Everything deflates at zlib's default level, but the recordings and
packed images, stored. `ProjectArchive.write` writes only the newest layout; `ProjectArchive.load`,
which every reader calls (a project, a settings file, the web player's page), reads all three: 1,
before modules (`LegacyProject`: one `state`, dealt out to each module's first version), 2,
modules in JSON (`modules/<id>.json`), and 3. Each module's data then climbs its own migrations
from the version it was written in (`ProjectModule.upgrade`), one path for every layout, and the
module reads it, checking every field and naming a damaged one (`sync.anchors[3]`); CuraScript
that doesn't read says its line. CuraScript holds what JSON does, exactly, so a module reads and
writes the same map it did as `modules/<id>.json`; what it couldn't read back it won't write
(`CuraData.holds`, `isVersion`), so a save never leaves a file that doesn't open.

**The project's file can be edited as text.** A save writes `project.cura` over its text as it
was read (`ProjectState.text`, from `ProjectArchive.load`, carried by the controller through
edits, replacements and reloads; none for a project never saved or saved in an older layout, and
a settings file's and the web player's are written anew): what still says the same stays as it
is, its comments, layout and order with it, and only a field that changed is written again, in
its place, under the comments above it (`CuraData.merge`: the parts are the file's own fields and
each module's, a field's comments and blank lines above it its own; one gone goes with them, a new
one goes after the one before it, a module of another version is written whole; read back it must
be what `write` gives, else that is written; a byte order mark goes, line ends become line feeds).
`ProjectArchive.text` and `ProjectFile.text` give the file as a save would write it now, writing
nothing (`EditorController.fileText`, set by the document). The Instruments tab's Script (a code
button for its bar, `BarItem.script`, not there until it is added: Customize Toolbar…;
`LaneEditing.scripting`, not saved) shows it in the lanes' place (`ProjectTextView`), coloured a
line at a time (`curaScriptTokens`), and puts what the user changes in it into the project
(`EditorController.text`, `TextEditing`). What is wrong is listed under it by line 350 ms after a
key (`check`, nothing changed): CuraScript that doesn't read; a module's damage at the field it
names; the file's own fields (`kind`, the score, the recordings; the writer's line is any) and
the modules put elsewhere (the PDF's layout, LilyPond, fonts, images, takes, stems, packages,
extension data, a newer Curator's), not changed here; a module unknown or of another version;
and, each module written back as it read it, a field the user changed that it left out
(`display.barNumber isn’t read.`: a name it doesn't know, a choice it doesn't offer) or a number
it read as another (`engraving.options.spacingLinear is read as 1.0.`), the readers being lenient
as a newer Curator's project needs (a list, text written another way and a number a little
rounded not said). Apply (⌘R, `apply`) puts each module the user changed, all or nothing, the
edits one Undo step (`EditorController.applyModules`, as Cura's writes are: read as a project's
module, fitted to the score, a gesture's changes meanwhile kept field by field), the script and
the view as they are put, no step: each module the project's as it is now with what the user
changed laid over it (`CuraData.rebase` of the module as they were given it, theirs, and its data
as the module writes it from the project now: no file written, which can't always be), so what
changed elsewhere since stays, and of the view only the fields they changed (the playhead and the
grid move with no edit). Their text is the file's from then on, which a save keeps; a comment
alone is saved as an edit is (`editRevision`). The project changed while the panel shows is taken
into the text 300 ms after it settles (`betweenGestures`), a field at a time, inside a field too,
theirs where they changed it; where their text doesn't read, once it does. Revert takes the
project's back, a step of the panel's Undo. What is left unapplied (`TextEditing.unapplied`, not
saved) is kept as the panel closes and taken up again as it opens, through the project read again
or its score replaced (`_install`'s `again`; File ▸ Close or another project lets it go), and
asked about before quitting or closing the tab, as an editor's work on its way into the project
is (`_unapplied` of the project's page, the Script shown with it where its button is to leave it
by; a Discard answers only that question, `asksAgain`, the text staying; not one of the work a
reading again waits for: its text takes what changed in).
While the file can't be written (an image on the score missing) the panel says why, as every error
is said (`describeError`: which file and why, in the interface's language), on its text as last
read. The code is typed in the project's window, where the editor's keys are letters: while
the keyboard is in it (`TypingArea`, as `textFieldFocused` tells) they are its own, and its scrolls
and swipes are kept from the timeline's (`ViewportGestures.apart`). Its check is the format test's
hand edit (kept but for the writer's line, a field changed, a module gone and one new, rebased
inside a field, lines found; what is unapplied kept through a reload) and the Undo test's (a
transition, bar numbers and the script put in one step; applied from a file a moment old, and
while the file can't be written; the view's staff space alone; what is wrong at its line, a field
not read and a number read as another too; a comment alone saved).

**The format changes a module at a time** (`ProjectModule`, all in `ProjectModules.all`: each
owns a part of `ProjectState`, with a version of its own). To change what one saves: raise its
version and add a step from the old one to its `migrations`; something new with no place in a
module is a new module; `ProjectArchive.layout` changes only with the archive's or the notation's
shape. A module this build can't read (unknown, or newer) refuses the project, unless the file says
it is optional: then it opens without it and keeps it as it came, its data and its files
(`ProjectState.foreign`, carried by the controller and Replace Score), for the next save to write
back. A file of layout 1 or 2 opens as any other and says so (`OpenedProject.olderFormat`,
`ProjectDocument.isOlderFormat` until it is saved): a snack bar that stays until closed warns that
saving (an autosave too) updates it, and older versions won't open it then. The bundled demo is
of layout 1, so every test reads one; the sample, never saved, says nothing. `app/test/formats`
keeps a project and a settings file in layout 2 and every layout 3 format since, as the build
named wrote them, something in every module: each opens as the newest does (its kind, score,
recordings and every module it has), and this build writes the newest again entry for entry, or
the test fails until `make formats` keeps the new format beside them (never over one kept).

**Project Settings travel as a settings file** (`.ccf`, `SettingsFile`; Import… and Export… at the
foot of Project Settings' sidebar). It is a project's layout (`ProjectArchive`, `mimetype`
`application/x-curator-settings`, its stub `settings.json`, the file in CuraScript `settings.cura`) with only the score-wide modules
(`ProjectModules.settings`: fonts with an embedded added font's files, engraving, display,
extensions), read by `ProjectArchive.load` and migrated as a project is; a module it can't read
is refused, or left out where it is optional (a settings file keeps none), and one of layout 1 or 2
reads as a project of it does:
either is applied, then a dialog says it is in an older format and to export again to update it
(`SettingsFile.read`'s `olderFormat`; Export writes only the new one).
Only what a page sets for the whole score: what it sets per instrument (brackets, groups' members,
pairs and condensing, names) stays, as another score's instruments differ, and so do the user's own
name groups. Export writes the settings as the score shows them (`EditorController.exportedSettings`:
the app's defaults filled in where the project has none, the engraving options over the app's,
every extension on or off), so another project takes them as they look here. Import
(`EditorController.importSettings`) gets the fonts ready first (a font only named is looked for
here, Bravura standing in; one that can't be read changes nothing), then puts the file's in place
of the project's as one Undo step, engraving again if they change the engraving.

**The C and Dart structs must match.** `VBCommand` is read from Dart as 4-byte words (`Cmd`
in `engraving.dart`), and declared again for FFI in `native/bindings.dart`. The bridge `static_assert`s every field's word index, and
`Engraver` compares every struct's size with the library's (`vb_struct_size`) before reading.
Change both sides together.

**Dynamics typed as text are dynamics.** A notation program can write a dynamic as words: Sibelius
exports an "f" typed in a text style other than Expression as `<words font-family="Maestro">F</words>`,
and Verovio, reading what the file says, engraves the letter in the text font. `TextDynamics.apply`
(in `PreparedScore.prepare`, after the text edits and before condensing) rewrites as `<dynamics>`
every `<words>` that spells one of MusicXML's dynamics (`f`, `mp`, `sfz`…): in a font whose letters
draw dynamics (Maestro, Opus Text, Bravura Text…; any case, as exporters map glyphs through their
font's table), or in SMuFL's dynamics characters (U+E520–E53D) in any font. It keeps its place and
colour, not its font; text beside it in the same direction-type moves into direction-types of its
own, so Verovio still sets it beside the dynamic.
A direction-type that repeats one before it in its direction, but for its offsets, goes (exporters
write "pizz.pizz.", "mf mf" and two hairpins so), and a rehearsal mark's text is trimmed, as
spaces after it widen its box on one side; both in `PreparedScore.prepare`, before the texts list. The texts list is read before, so it and saved
edits' ids don't change. Project Settings ▸ Flags ▸ Dynamics typed as text (`EditState.textDynamics`,
an Undo step that re-engraves; a project without its own takes `AppSettings.textDynamics`, on
until Save as default) turns it off.
A lyric's `number` may be any token ("part1verse2", "chorus"), but Verovio reads a whole number,
so any other is verse 1: in a part with such a token, `PreparedScore.prepare` numbers the verses
1, 2, … by the last number in each token, then as they first come (after typography).

**Verovio is pinned and patched.** `make setup` clones the tagged release and applies
`patches/*.patch` from a clean tree whenever a patch changes; the build hook refuses to build
while a patch is newer than the tree. Patches: per-part key changes (transposing instruments
keep their written key), MusicXML direction ids (so texts can be edited), syllables centred
under their noteheads (`curatedLyricCentre`), a part's dynamics between its staves
(`curatedDynamBetween`), stretches made wider (`curatedSpacers`), the app's typography
(`curated-score-size` / `curated-score-tracking` on words, rehearsal marks and lyrics, a rehearsal
mark's `font-style`, the `curated…Scale` options sizing music symbols, accidentals clear of
articulations and caesuras between their neighbours), engraving fixes (a rehearsal mark set a fifth
larger than other text, in a box as roomy at the sides as above and below and at least square,
a space clear of the music and of notes beside it; text boxes as thick as the font says, not
half; a space between a tempo's words and its metronome mark, which keeps its own weight; a tuplet whose notes are on two staves bracketed above the upper one, clear of the notes on both, not along a beam between them), cancelling naturals
at a key change to C (a key change was applied twice, the second time cancelling itself), and a
log per thread (engravings run side by side on isolates, each reading its own). Mark changes in
Verovio's code with `[curated-score patch]`.

**flutter_soloud is pinned and patched** likewise. `make setup` downloads the version the Makefile
names (`SOLOUD_VERSION`) from pub.dev, checks its archive against `SOLOUD_SHA256`, unpacks it into
`packages/third_party/flutter_soloud` (app/pubspec.yaml's path) and applies
`patches/flutter_soloud/*.patch`, again from the archive whenever a patch or the version changes.
Its build hook compiles the patched C++ like any other. The patches, applied in their names'
order: `files-past-2-gib` (places in a file in 64 bits, Windows's too), `mix-3-5-7-channels`
(3, 5 or 7 channels on the speakers there are), `ogg-vorbis-links` (an Ogg Vorbis's channels in
WAV's order; a chained one read from its first link, a later link of fewer channels heard on
the first of the voice's, the rest silent), `open-rf64` (a WAV past 4 GB),
`read-samples-every-channel` (`readSamplesFromFile` reads a frame's channels mixed to one, their
mean: released, it reads the first channel alone, so what was only on the right went unheard by
the waveform, its onsets and Align; a mono file reads as it did, to the bit),
`read-samples-in-order` (samples a step of 4096 frames or less apart are read through, as before
5.4, which seeks to each: a waveform's are 15 frames apart, and an Ogg Vorbis's every seek
searches the file, so 5 minutes of one took 77 s to read, 0.3 s read through),
`wav-what-the-file-holds` (no more frames than the file holds, whatever its header says), and
`wave-channel-masks` (each channel heard where its file's channel mask puts it). Since 5.4
flutter_soloud itself reads a chained Ogg Opus by its first link's channels and a WAV of more
than 8 channels by its first 8, as two patches of ours (`ogg-opus-links`,
`wav-past-8-channels`) did until then. Mark
changes in its code with `[curated-score patch]`.

**Engraving options: offered ones only, the layout ones fixed.** The bridge
(`vb_engraver_create`) fixes what the curated view relies on: one endless system (`breaks`
none), no header, footer or page margins, `scale` 100. Everything a score is engraved with besides its MusicXML (text edits, pairs, fonts,
options, flags) is one `EngraveRequest`; the score keeps the one it was engraved with
(`LoadedScore.request`), and an edit that changes the controller's (`_requestFor`) engraves again.
Dart then sends every option in
`EngraveOption.all`, with the house style's value unless the user changed it, so the house
style lives in that list alone. They are set twice over: the app's defaults (in `AppSettings`;
not part of a project, not an edit, set only by Project Settings ▸ Engraving ▸ Save as default,
which also saves the project's fonts for new projects), and the open project's over them
(Project Settings ▸ Engraving, `EditorController.projectEngraving`: an edit, saved as
`state.engraving` from format 13). A project's keep a value set back to the house style's
(`keepDefault`), so it still wins over the app's; a reset there goes back to the house style,
over a default too. Only its options are ever sent, so none of the fixed ones can be
overridden; none may change the bars or the staves (`expand`, `transpose`, `mdiv*` stay out).
Their types, ranges and choices are checked against Verovio's own list
(`Engraver.availableOptions`); an out-of-range value would be dropped by Verovio without a
word. Changing them re-engraves the open score, as a text edit does.
Project Settings ▸ Engraving is one sidebar entry with three tabs (`_Category.tabbed`, a switch
under its title): Engraving, Typography and Advanced. The Engraving tab offers the options most
scores want changed (`EngravingSetting.all`, in `engraving_settings.dart`: a plain name, a heading,
a slider step) and Advanced every other one (`EngravingSetting.advanced`; together they hold each option in `EngraveOption.all`
once), all as `EngravingControl`s: sliders, switches and a menu
with the other pages' `SettingSlider` and `ResetSlot`, found by plain or code name in the search.
All three are `_Category(preview: true)`: a half-size preview of the open score above the rows
(with none, `EngravingPreviewHost` engraves the bundled demo in a controller of its own, with the
app's options, for as long as the preview is shown; a PDF score's systems are drawn as they are
read, its painter listening to `score.pdf` as the score view's does), hidden on all three at once by the button by
the page's title (`AppSettings.engravingPreview`, app-wide, not an edit). Open in Window, also by
the title, closes Project Settings and shows the tab as `_EngravingWindow`: an `OverlayEntry`
over the editor, not modal (the score re-engraves behind it, playback goes on), moved by its
title, one at a time, built from the same `_pageBody` and `_pageButtons` as the page. A slider sets
its option only when let go, so a drag is one engraving and, in a project, one Undo step. Every
row reads and writes through `EngravingTarget` (the project's, over the app's), which shows a line
thickness left unset as the open score's font's own.

**Colours are chosen when drawing.** The engraving is recorded as ink only; the renderer
tints tiles, names and the frozen zone with the ink colour as it composites them
(`paint(paper:, ink:)`), so a theme change never re-rasterises anything.
The app passes the theme's `scorePaper` / `scoreInk`.

**A change of appearance cross-fades over a still.** The theme (light, dark, accent) changes at
once, and a still of the window as it was (`_StillBoundary`, taken from its last painted layer)
fades out over it. A lerped theme would rebuild every widget that reads it on every frame of the
fade, too slow with many lanes. A Material animates a change of its shape on its own, behind the
still: one with an outline sets `animationDuration: Duration.zero`, or (a popup menu, which can't)
takes `_SteadyBorder`. A widget's own colour animation (a hover, a selection) takes `stateDuration`, which is none in
the frame the appearance changes, so it doesn't trail the cross-fade either.
The two themes are built once per accent, style, density and motion (`_CuratedScoreAppState._buildThemes`): a new
`ThemeData` never equals the last, so one built per change of settings would rebuild every widget
that reads it. A project's page, likewise, rebuilds only for the settings it shows (`_ProjectPageState._shown`).

**Two styles, one look on every platform: a style is a set of tokens and a theme builder.**
Settings ▸ Appearance ▸ Style (`AppSettings.uiStyle`): Refined, the default, or Sky (which
replaced Carbon, IBM's design system, as Carbon had replaced Classic, Material's theme as it was:
a saved `classic` opens as Refined and a saved `carbon` as Sky, `UiStyle.named`; `AppSettings`
saves `classic` as `refined` as it reads it, and leaves `carbon` as it is until the style is
changed; a plugin setting `style` to "carbon" gets Sky too). Sky is a name, not translated:
the accent of that name is (天蓝).
Each style is three things in app_colors.dart: a palette (`AppColors.of`), a theme builder laid
over one Material base (`AppColors._refined`, `AppColors._sky`), and an `AppStyle`, the tokens
every widget reads instead of asking which style it is: `rounded` (`corner(r)` / `radius(r)`
give a Refined radius, 0 in Sky), `control` (toolbar buttons, 28 / 32), `toolbar` and
`panelBar` (40 in Sky), a dialog's `field` (36 in both) and `fieldInset` (10 / 12), `row` (34 / 32), `menuRow`
(22 / 24) and `menuInset`, `menuOpen` / `menuClose` (190 / 120 ms, 150 / 100), and the curves. `motion(context, ms)`
takes Material's milliseconds to the style's: about three quarters as long in both
(`AppStyle.duration`). `AppStyle.of` of a theme without one (a
bare `MaterialApp` in a test) is Refined; there are no Material fallbacks left.
Three more settings under Appearance shape every style: **Text size** (`TextSize`, 0.9 / 1 / 1.15)
is a `TextScaler` over the system's, set in `MaterialApp.builder`, so it reaches every `Text` but
not text painted on a canvas (bar numbers, region and anchor labels, which keep to their lanes) nor
the score. **Density** (`UiDensity`) is the `AppStyle` at a density (`AppStyle.at`): `control`,
`toolbar` and `panelBar` 4 px smaller or bigger, `row` and `menuRow` 2 (a bigger step crowded
the toolbars' icons; Sky's menu rows no shorter than 24 px, text in a hairline frame); a dialog's `field` stays, and the theme builders take their
button and menu-row heights from it, so a size written as a number elsewhere doesn't follow.
**Reduce motion** is `AppStyle.still`: `duration` (so `motion`) gives none, menus open and close at
once, a fixed duration goes through `AppStyle.moving`, the appearance cross-fade is skipped and
`MediaQuery.disableAnimations` is set; what the score does (scrolling, staff transitions) is the
project's and unchanged. A change of text size or density cross-fades as a change of theme does.
Refined's palette (`AppColors._refinedOf`) takes every grey from a scale defined up front
(`RefinedGreys`: a cool 50–900 and the dark theme's own steps, OLED-dark from a black window; a new grey is a shade of it,
never a literal), with no accent mixed in, and a
`chrome` tone behind toolbars, the lane-name column and the ruler. Depth comes from Material's
elevations, set in the theme: the default button at
1 (2 on hover, flat when pressed), dialogs and the Settings window at the
top. A region is set apart by a tone or a line, not both: Settings' and Export's sidebars are the
`well` grey with no dividing line (hairlines stay only where content scrolls under a header or
over a footer). Resting icons and unchosen sidebar rows are a step softer than text, full
strength on hover. Controls are 28 px with 5 px
corners on a 13 px type scale. Segmented controls are a clear track whose chosen segment, a light
tint of the accent, slides to the one clicked, each label taking the accent as the tint passes
under it, and the hover and press shades (drawn by the segment, so they fade rather than switch)
gone while it slides.
Sky follows the 晴空 (Qingkong) design system where a desktop app can keep its rules, with
Refined's restraint in colour: one accent, the rest ink on paper. Its colours are 晴空's
(`Qingkong`): paper (#F8FAFF) under everything, the work area and the panels alike, lines dividing
them; ink (#1A1F5C) for text and for structure lines (a button's frame, a field's, a menu's and a
dialog's edge, the line over a Settings group, the sidebars' edges); mute for secondary text; a
rule (#C9CDE6) between rows; crimson for an error and a link under the pointer; coral for what to
watch (`AppColors.playhead`, the recording mark); lemon for the default button's label under the
pointer. 晴空 has no dark theme: Sky's night is an OLED-black work area under #080A1E panels, its
text the paper's colour and its lines blue-greys of the same family. Text on a colour is always ink.
The tokens beyond `AppColors` are in a `SkyColors` extension (only in a Sky theme:
`SkyColors.maybeOf`), named by what each is for (`layer01`, `field`, `borderSubtle` the rule,
`borderStrong` the ink line, `selectedInverse`, `primary` and `onPrimaryHover`, `focus`, `link`,
`error`, `overlay`). Jost on every text (bundled: Regular, Medium, Bold; Helvetica Neue and Arial
for what it lacks), set a size up from the system font's since it sets small; small labels (a
field's, a menu's heading, a Settings group's heading) in JetBrains Mono (Regular, the one bundled), upper case and spaced
(`SkyColors.label`, `skyLabel`). Square corners, a circle only where something is a disc (a radio,
the switch's knob, a slider's); no shadows (`floatingShape` / `floatingElevation` give the
Refined ones or none); lines rather than cards. A `Text` takes Jost from the theme, but a
`TextStyle` that stands in for the theme's would fall back to the platform's typeface: a painter's
(a ruler's numbers, a lane's labels), a button's `textStyle`, a notice's `contentTextStyle` and a
slider's `valueIndicatorTextStyle` go through `AppColors.typeface`
(`AppColors.font`, none in Refined), and a `DefaultTextStyle` is `.merge`d.
Buttons: the default ink with a white label that turns lemon under the pointer (the play button
too); an outlined one a hairline frame of ink; a text one its label alone, crimson under the pointer
and pressed (`linkHover`; a dialog's footer buttons outlined in ink); a hover the accent's soft
tint, a press a stronger one; the label medium and spaced 0.08 em, an icon after it, as 晴空's
buttons carry an arrow. Fields white in a hairline frame of ink, 2 px of it focused
(`SkyFieldBorder`); focus elsewhere a 2 px ink ring with 1 px of white inside it
(`SkyFocusBorder`, so it shows on an ink button). What is chosen is ink with white on it: a toolbar
button, a segment, a sidebar row in Settings and Export (the AI providers' list frames its chosen
row in ink on the tint instead, so its On / Off chips keep their colours), the chosen row of Cura's
commands and of a code editor's completions (square; the completions edged in ink, no shadow). The switch is a 32 × 16 frame, empty off
and the accent on, its disc ink (`_SkySwitchPainter`); a segmented control is framed and divided in
ink; a slider is a line of ink for what is set and a rule for the rest, its disc ink (the accent while
held), the toolbar's staff size showing its value in a square bubble below the thumb
(`BelowValueIndicatorShape`, its corner the style's: `AppStyle.corner`); checkboxes
16 px. The project tabs: the one showing topped with 3 px of ink, its label medium. Settings'
groups follow 晴空's property list: no card, a line of ink over the group, rules between its rows.
Menus and dialogs are paper edged in ink, square (a dialog on an overlay), its buttons a pair
12 px apart at the right; a notice is ink, its action lemon (at night the other way round, the
action crimson). An accent is a 晴空 flat colour (`SkyHue`, a field of the `AccentColor`:
its fill, a deep shade and a soft tint): Sky is 晴空's 空, the others its periwinkle, cyan, 薄荷,
green, 藤, 桜, amber, sand and its own greys; a custom accent's are worked out from it in HSL (the
fill 60–78 % light, so ink reads on it). Sky moves where 晴空 keeps still: as long as Refined, a
change in place smoothstepped, nothing overshooting.
A button lays its `side` over the shape it is given (`shape.copyWith(side:)`), so a style sets a
button's edge as its `side` (an outlined button's own is the theme's outline, which would win over
the shape's), and `SkyFocusBorder.copyWith` returns itself, or the ring would be a plain square.
An `AccentColor` is a swatch (`AccentColor.values`, saved by name) or the user's own
(`AccentColor.custom`, after the swatches, chosen in `color_dialog.dart`; saved as "custom" plus
`AppSettings.customAccent`), whose Refined strong shade and Sky hue are worked out from it in HSL.
State shows as fills (a hover's tint, a press's), never ripples.
A click on a segment chooses at once; an appearance change it makes (Theme, Style) fades
from a still of the window, which would hold the tint where it started, so the tint is
`LeftOutOfStills` (its own layer, hidden while `_RenderStillBoundary` takes the still) while it
moves or a click is about to move it; at rest it stays in the still, so a change of accent
cross-fades it as the rest of the window; there are no ripples or 48 px touch targets. Custom
widgets read `AppStyle` and, for Sky's own colours, `SkyColors` (ToolbarButton, the play
button, the bottom panel's tab switch, the Settings sidebar, lane labels). The score's paper and
ink are the same in every style (`ScorePaper`), and video export draws on them. Neither style
follows the platform (no `.adaptive` or Cupertino widgets), so macOS and Windows match.
`AppSwitch` and `AppSegmented` (ui_kit.dart) draw their own controls: always use them, never
`Switch` or `SegmentedButton`.
Icons are named by meaning, `AppIcon` (app_icons.dart), and each style draws its own set: Refined
Material Symbols Rounded (outlined, weight 300, optical size 20; filled only for play, pause, go to
start, the pin and the done / failed marks), Sky Material Symbols Sharp (the same symbols, square
cornered, as 晴空's line icons are). Both are bundled as small fonts holding only these icons,
one code point per icon in both; `AppIcon.x.of(context)` picks the style's, never `Icons`. A table
that has no context holds the `AppIcon` and resolves it where it is drawn. Tools/make_icon_fonts.py
builds both fonts and app_icons.dart from its table, from the pinned commit: add an icon there.
The metronome, which neither set has, is painted in the style's stroke.
The app icon shows in the app as `AppLogo` (Home, Settings ▸ About): the icon, or the mascot on the
same tile while `AppSettings.mascotIcon` is on, which a click on About's icon toggles (saved);
About shows it on its timeline (`AboutTimeline`, about_timeline.dart);
Tools/make_mascot_icon.swift draws that tile, both sizes, from the official art (Tools/mascot.png). The
running app takes it too: `WindowChrome.showAppIcon` sends the tile's PNG (512 px on macOS,
256 elsewhere; null for the bundle's own) over the runners' `curated_score/window` channel as
`setAppIcon`: the Dock icon on macOS (`NSApp.applicationIconImage`), the window's icons on Windows
(`WM_SETICON`: title bar, taskbar, Alt-Tab) and Linux (`gtk_window_set_icon`). The bundle's icon
(Finder, Launchpad, a pinned taskbar item, the Start menu) stays the app's: changing it would
break the signature. Refined's `AppSegmented` works its label colour out from the tint
(the accent's strong shade taken toward black, or white, until it reads at 4.5:1), as some
accents' shades don't. Text styles set in a style's theme are merged with the typography's
geometry as `Theme.of` gives them, since a button lerps its label between the two styles and two
text styles lerp only when both inherit or neither.
Flutter fixes a popup menu's and a dropdown's timing and row height in the widget, not the theme,
so `menu_kit.dart` has them: a menu is an `AppPopupMenuButton` filled with `menuItem` /
`checkedMenuItem` / `menuDivider`, a select an `AppDropdown` (a `MenuAnchor` whose bare panel
holds a card of the theme's menu style, so the card and its rows fade in together), never
`PopupMenuButton` or `DropdownButton`; and a duration written as Material's goes through `motion`.

Dialogs are laid out by `dialog_kit.dart`: `AppDialog` (title, a body that scrolls
in a short window, a footer with `leading` buttons, a `status` and the `actions`), `AppTextField`
(its label over it, its borders from `fieldBorders`), `AppCheckRow` and `AppChip`.
A dialog has measures of its own, roomier than the toolbars' since it is read and filled in: in
Refined an 18 px title, 14 px text, 36 px fields, 34 px rows and buttons, 24 px padding, a 14 px
corner; in Sky the same 36 px fields and buttons (84 px at the least, their labels spaced),
square, edged in ink, the footer's buttons 12 px apart. A body is a fifth wider than its content's base (`dialogWidth`).
In Refined everything in a dialog starts and ends on that 24 px edge: the title, the content, a
check row's box (no inset), and the footer's buttons, whose secondary ones (Cancel, an extra
action) are outlined by `DialogButtons` so their edge, not their label, is on it (in Sky framed
in ink, the other of 晴空's pair); groups of fields are `dialogGap` apart. Export's
footer uses `DialogButtons` too. Inside a field, typed and chosen text both start
`AppStyle.fieldInset` in from the border, so an `AppTextField`'s outline has no label gap and an
`AppDropdown` draws its border over itself; a menu's heading is a `menuHeader`, on its items'
edge. A dialog is an `AppDialog`, never an `AlertDialog`; a labelled field an `AppTextField`,
a select an `AppDropdown(label: …)` (a long one opens scrolled to its chosen item), and one that filters as it is
typed in (a long font list) a `DropdownMenu` built through `dialogMenuField`. `Export` is a
`Dialog` of its own, in the same measures.
A dialog's keys are `DialogKeys` (ui_kit.dart), which `AppDialog` wraps itself in: Return presses
the default button (the filled one last among the actions, or the only one), unless a field has
the keyboard (it submits) or a button was reached with Tab (it is pressed); not where that
throws work away (`confirmsOnReturn: false`: Discard Your Changes?). A dialog with no field has
the keyboard in its route's focus scope, above everything it shows, so the handler is that
scope's own (`FocusScope.of(context).onKeyEvent`), never a `Focus` or `CallbackShortcuts` among
the dialog's widgets, which would not hear the key. A dialog a click outside must not close
(`barrierDismissible: false`: Export Video, Export to Web, the Captions sheet) doesn't close on
Esc by itself either: it gives `onEscape` (Cancel's own action; the Captions sheet's asks first
once something was changed, and nothing while an export writes).

A notice with a button (a `SnackBar`'s `action`) says `persist: false` and its time (10 or 12 s):
Flutter keeps one with an action until it is pressed otherwise (since 3.38), and notices show one
at a time, every one after it waiting unseen. A tab's notices (Home's too) are `Notices`
(notices.dart, its `ScaffoldMessenger`): one that stays until the user closes it (`showStanding`:
a project from an older or a newer Curator, a music font missing, a shortcut an app command has
come to have) shows only while no other shows or waits, stepping aside for each one shown and back
once they are done; a line said again and again (a plugin's `message`, Next Mark's; a macro's;
Cura's run ended) takes the place of the last of its own kind alone (`showInPlace`: gone if it
shows, passed over if it waits), the others kept.

**Every key is a `KeyCommand`** (key_bindings.dart), listed in Settings ▸ Shortcuts under its
menu, its window or the editor's tab: its name as the menu or tooltip says it, where it works
(`KeyPlace`), its keys as the app comes (`KeyChord`s, written once for every system: `command` is
⌘ on macOS and Ctrl elsewhere, `control` ⌃ there and Ctrl elsewhere too). The menus' commands and
the editor's that are one action on one key are `editable`: the user gives them another key, or
none (`KeyMap`, saved as `AppSettings.keys` by command name, only those changed). The window takes
them from `KeyMapScope` (over everything, in `CuratedScoreApp`'s builder): the menus
(`AppMenus.keys`), the editor's bindings after its fixed ones (`_bindings`), and every tooltip that
names such a key, through `keyed`, which says the command's name alone while it has none (so each
has a "Name ({key})" text and a "Name" one). A key can't be given where another command has it,
though that one is left out for now (`KeyMap.takenBy`, `KeyCommand.holdsKeys`: Cura's while the
user's own agent is on, not one gone for the whole run, as Hide AI leaves one, or a Mac's
elsewhere; the menus and the editor share their keys, and the editor's ⌃ on macOS beside ⌘ is in
`also`), and a menu's key holds ⌘ or ⌃ (Ctrl), or is a function key, so a letter typed
in a field still types, and is one a menu shows (a letter, digit, sign or Tab:
`KeyCommand.refuses`). A key saved for a command that one of the app's own commands has since
come to have where it works (⌃1–9 a macro's, `\` Cura's) is the app's, as a key given twice
would run both: its command is left with none (`KeyMap.read`'s `taken`), saved so as the
settings are read, and the window says so as it starts, until closed, so once ("\ is now Cura’s
shortcut, so Metronome has none.": `AppSettings.keysTaken`). The rest are listed only: the
editor's contextual keys (Space, the arrows,
Esc), Edit's, the system's on macOS, and those of the score editor, the PDF import, Find Phrase
and the code editors, whose handlers are their own. So a key added to any handler is added there
too, where the page shows it and no command is given it. The names, help lines and headings are
enum data, put into curator.pot by hand (a test checks they are there).

**Overlays keep their parent in the accessibility tree.** Tooltips and sliders draw their
overlay (the tip, the slider's value) through an `OverlayPortal`, and for accessibility that
overlay hangs from the widget that shows it. Flutter loses the link when two such widgets
share a semantics node (flutter/flutter#182444), and when the widget is faded to opacity 0,
which drops its semantics but not its overlay (a `Slider`'s is always there,
flutter/flutter#190357). The overlay is then sent with no parent, the desktop engine rejects
the update ("Failed to update ui::AXTree" in `make run`), and its tree stays broken. So:
`Tip`, never `Tooltip` (and `ToolbarButton` for icon buttons); a `Slider` inside
`OverlaySemantics`; `showAppDialog`, never `showDialog`; a fade over any of them keeps its
semantics (`alwaysIncludeSemantics: true`); and a list with a slider in it keeps every row in
the tree (a settings page: `ScrollCacheExtent.pixels(double.maxFinite)`), as a row scrolled past the cache
is dropped from it but its slider's overlay is not. A fade is every `FadeTransition` above the
slider, not the route's alone: an `AnimatedSwitcher`'s child arrives at opacity 0, so the settings
window's page switch, whose fade had not kept its semantics, broke the tree on the first frame of
each sidebar click to a page with a slider (Display, Engraving, Animation, a search's results),
while the same page opened in a fresh window was whole, under the route's fade alone. Both pages
are in the tree while one fades over the other; leaving one out (`ExcludeSemantics`) would orphan
its sliders' overlays the same way. A page is reached the ways the user does (opened, scrolled,
and by the sidebar from another page), since what a page is switched in under matters.

**Fonts: engraving and drawing agree.** Verovio lays out with the metrics of the same fonts
the renderer draws. A project chooses its fonts (Project Settings ▸ Engraving, `ScoreFonts`: an edit,
`fonts` in `EditState`, saved from format 9; changing it re-engraves, as a text edit does).
Music: a bundled SMuFL font (Bravura, Leland, Petaluma, Leipzig, Gootville: each a font file in
the engine's pubspec, Leipzig's a TTF, the rest OTFs, and Verovio's own metrics in `assets/verovio/<Name>.xml`; Leipzig's are there anyway
because Verovio always loads them), one installed with SMuFL metadata
(in a SMuFL folder, where the specification puts them on each platform: `FontFiles.smuflFolders`), or a file the user picks (`MusicFont.added`:
travels in the project as `fonts/<name>.font` and `.json`; registered for drawing by `load`).
Its picker offers the bundled and installed SMuFL fonts, then Installed Font… (the system's
font picker: the runners' `curated_score/fonts` channel, macOS's Fonts panel answered when it
closes, Windows' Font dialog; a file where there is none) and Font File…. Embed font
(`EditState.embedFont`, saved as `fonts.embed: false` from format 14) shows only for a font
that isn't bundled; a font file turns it on in the same step (elsewhere it couldn't be found by
name). Off, only the name is saved; opening such a project looks it up
(`EditorController.findInstalledMusicFont` → `MusicFont.findInstalled`: a SMuFL folder, else a
family by its typographic name or a weight's legacy one, as Windows' Font dialog answers
"Foo Light"; compared through `MusicFont.nameFor`, the file-safe name a font goes by). Not
found, or found but unreadable, it is `MusicFont.missing` (`MusicFontKind`: bundled, added,
missing): engraved and drawn in Bravura, the choice kept and saved again, Embed font off and
disabled (nothing to embed), and the window says so once (a snack bar the user closes). The
pickers set the project's fonts (edits); a late answer from the system picker applies only to
the project it was chosen for. What new projects start with is the fonts of the one last saved
as the default (Project Settings ▸ Engraving ▸ Save as default:
`AppSettings.musicFont`/`textFont`/`embedFont`, by name, as the app keeps no font file;
`EditorController.newProjectFonts`); a music font not installed where a score is imported is
kept by name, as a project naming one is (Bravura standing in, the snack bar), a text font
Academico; one installed but unreadable (a FormatException preparing it) makes the new project's
fonts the standard ones, a score's (`openMusicXml`) and a PDF's (`openPdf`) alike, so a setting
never loses an import's work. Settings rows are keyed by item, so a control keeps its state when a `shown` row
above it comes or goes.
Text: Academico (metrics written under Verovio's `Times*` names by
`Tools/make_text_metrics.swift`) or any installed family. The app finds installed fonts itself,
the same way on every platform: it reads the `name` and `OS/2` tables of every file in the
platform's font folders (`FontFiles.installed`, once a run), and draws an installed family
from those very files, registered under a family of its own (`TextFonts.load`, "Curator text
<name>"; a face of a .ttc copied out, as Flutter loads only first faces), so what is drawn is
what was measured. Verovio reads every font's metrics
from one resource folder, the text font's always as `text/Times*.xml`, so for anything but a
bundled music font with Academico, `FontResources.prepare` writes a folder of its own (in the
scratch space, once per pair of fonts, and again when the system's temp cleanup has emptied it), measuring the font files with stb_truetype
(`vb_measure_font`: tight ink boxes from the outlines, and advances; `src/stb_truetype.h`,
vendored, public domain / MIT). stb_truetype trusts its fonts, and a project brings its own
music font, so our copy is changed (its "CURATOR CHANGES" note): every read is checked against
the font file's bytes (`InFont` in `font_metrics.cpp`), and composite glyphs nest only so deep.
Keep those changes when updating it. A font that
can't be read is never taken on (`EditorController.setFonts` prepares it first,
`LoadedScore.prepareFonts`), so a project never saves one it couldn't open with; its picker says
why under the field. A text font not installed here falls back to Academico, the
choice kept (`LoadedScore.textFontFound`). A LilyPond score's is LilyPond's to set: engraved in it
again first (see *A LilyPond score is LilyPond's engraving*). A glyph a music font lacks is laid out and drawn in
Bravura (`fontFallback`, `RenderStyle.musicFontFallback`). The frozen zone still spaces its
clef and time signature by Bravura's proportions.

**Scratch files.** Everything temporary goes under `ScratchSpace`: one folder per running
app, locked while it runs. Jobs release their folders when done (a replaced recording's
converted audio, a closed project's unpacked media), the app deletes its folder when it quits,
and at start-up it sweeps folders whose lock is free (their app crashed).

**Kept files and downloads.** What the app keeps between runs that is neither a project nor
a setting goes under `AppFolders`: `data` (`~/Library/Application Support/Curator`,
`%LocalAppData%\Curator`, `~/.local/share/curator`) or `cache` (fetched or made again at will:
`~/Library/Caches/Curator`, `%LocalAppData%\Curator\Cache`, `~/.cache/curator`), one plain-named
folder per kind (`AppFolders.folder`), made only when asked for. `Downloader.fetch` brings a file
in: https only, redirects followed by hand (never to plain http; a token goes to the source's own
host only), written as `<file>.part` under a lock, checked (size, SHA-256) and only then renamed,
so a file of that name is whole. A stopped download keeps its part and resumes with a byte range
when the hash is known. A `XetSource` is a file of a Hugging Face repository
(`/<repo>/resolve/<revision>/<path>`): the Hub redirects to the Xet bridge and names the file's
SHA-256, size and commit (`X-Linked-Etag`, `X-Linked-Size`, `X-Repo-Commit`), so its downloads
check and resume themselves; pin a revision by the commit `Downloaded.revision` gives. LilyPond's
download uses both (Settings ▸ Download Hub), plugins, web plugins and Attacca's files
`AppFolders`; nothing uses a `XetSource` yet. Settings and Open Recent stay in `SharedPreferences`
(on Windows a JSON file written over whole at each change: one a cut write left unreadable is set
aside, `shared_preferences.json.damaged` beside it, and the settings begin again as they first were,
kept from then on: `AppSettings._store`); the updater keeps its own
download (GitHub only, into Downloads).

**Tests run on the demo.** Every test uses `app/assets/demo/WI275 - 01 Intro.ccs` (a 44-bar
6/8 orchestral intro with its recording and curation), so a fresh clone runs them all.
The suite is kept to 15 tests at most, `make smoke`'s among them, and only what is essential: the engine, the
project's file, Undo, what is kept in step and the updater (an update can't put right an updater that fails). One
per area, on its main path, what else there is of the area folded into it as sections. The engine's: the engraving
(parts, scroll map, phrase search, video frame), curation (regions, auto-curate, the script language, macros as
scripts), tapping, takes and tempo maps, Align, the score editor, PDF import, LilyPond's engraving, Lua, extensions (and plugins, Cura's harness, and its tools over MCP).
The app's: save and open (safe save, recordings), older formats, Undo, what is kept in step (the translations,
docs/extension-api.md, docs/plugin-api.md, docs/lane-script.md and docs/web-plugin-api.md, what is built from
TypeScript, the commands plugins are told of, the licence, what Hide AI features leaves out, what the user's own agent leaves out of Cura's harness and the server it reaches, every request asking a model counted and kept), the updater's URLs, and `make smoke`. The app's
screens and dialogs, web export, the app's folders and downloads, remote AI's client (but its refusal while hidden), extensions in a project, a
LilyPond project and the shortcuts' keys (but Cura…'s `\` kept while the user's own agent is on) have none: a change there is checked by a throwaway test or by hand. A new
check goes into its area's test; a new test only for an essential area none covers, within the 15. `Samples/` is for trying things by hand only. A test's tap that something
else would catch fails (`flutter_test_config.dart`). `make smoke` runs the app as built
(opening a window): what only a bundle has, its native library and resources, is checked there.

## Releasing

`.github/workflows/release.yml` runs only when started by hand (GitHub ▸ Actions ▸ Release ▸
Run workflow, or `gh workflow run release.yml`). It builds side by side with `make build` on
macOS and `flutter build windows` on Windows (Verovio fetched and patched by hand there, and the web
player built as `make web-player` would: no `make`), zips each as `Curator-<version>-<macos|windows>.zip` (the Windows zip carries the
Visual C++ runtime DLLs) and publishes release `v<version>` only when both have built and Windows
has run the smoke test (`app/integration_test/app_smoke_test.dart`, `make smoke` on macOS: the app
as built opens the sample, engraves, draws, and where FFmpeg is installed exports a second of video,
which the Windows runner hasn't; macOS runs no test there, nor `make check` either), where the version is
the release's (see *Versions* below). The run's form asks three things. **What's new** is the release's description,
the changelog as Markdown, given to the script as an environment variable and never written into
it; left empty, the description is GitHub's own list of what changed (`releases/generate-notes`).
The form's field keeps one line (GitHub has no multi-line input), so there `\n` starts a new line
and `\\n` is a `\n` kept; text that has lines of its own is taken as it is, as from
`gh workflow run release.yml -f notes="$(pbpaste)"`, or goes onto a draft's page before it is published.
Under it the workflow writes `<!-- install -->` and how to install: the app shows a description
up to that line (`Release.installMarker`), so keep it when editing one by hand. **Pre-release**
marks the release a pre-release on GitHub and nothing else: it is versioned as any other (0.9.1),
and unticking "Set as a pre-release" on its page later makes it the release without building again.
**Draft** keeps it to the repository's owner until published. Its actions are pinned to commits, not tags; only the job that publishes
may write to the repository. To release again, bump `appReleasePatch` in `updater.dart`; a
version already released stops the run before it builds.

**Versions.** Every build's version is major.minor.build: `app/pubspec.yaml` says `0.9.480+480`,
the patch and the build always the same number, so macOS and Windows show 0.9.480 and a bump of
the build bumps both (and `appBuild` in `updater.dart`; `appVersion` is made from it). A release
is major.minor and a patch kept apart: `appReleasePatch` (`appRelease`), text that may have letters
and `-` (`0`, `1a`, `2-rc1`). It names the tag (`v0.9.1a`), the downloads and the release, is what
the updater compares when a release has no build (`Version`: digits as numbers, the rest as text,
so 0.9.1 < 0.9.1a < 0.9.2), and is what the app shows, with the build: "0.9.0 (480)". The workflow
titles a release with its build too ("Curator 0.9.1a (490)") and writes it under
`<!-- install -->` as `<!-- build: 490 -->` (`Release.build`: that line's, else, where a description
edited by hand has lost it, the title's as the workflow wrote it); the updater compares by builds
when both are known (`Release.isNewerThan`), since a build only goes up while a patch's letters
needn't (0.9.2-rc1 sorts after 0.9.2). `make versions` (from `make check`, and
the workflow's first step) checks pubspec.yaml's major.minor and both its numbers against
`updater.dart`, and that the release patch is there. The Attacca plug-ins have a version of their own, apart from all of
this (`attaccaVersion` in `attacca_version.dart`, a whole number raised only when `daw_link/` changes, so a Curator update that leaves Attacca alone leaves every one installed current): `make versions` also checks that the plug-in's sources are the ones sealed at that version (`make attacca-seal`; docs/daw-link.md ▸ Its version). The app asks on the channel chosen in Settings ▸ About ▸
Update channel (`AppSettings.updateChannel`, `Updater.channel`): Release asks GitHub's
`releases/latest`, which is never a pre-release or a draft; Pre-release asks the list of releases
and takes the highest version that is no draft, a pre-release or not (`Release.newest`). Changing
the channel forgets what the last check found and drops the answer of one still on its way. A
newer version opens as the update window (update_dialog.dart): its description as Markdown, then
Download. The app finds its download by that name (the asset whose
name ends `-macos.zip` or `-windows.zip`; the launch notice stays quiet when there is none), so
keep that suffix if the workflow is changed. Neither build is notarized or signed (macOS ad hoc only), so
macOS Gatekeeper and Windows SmartScreen warn the first time; the release notes say how to open
it on each. The engine's CMake builds Verovio's sources itself, so Verovio's own platform
settings must be copied in by hand (on Windows: `include/win32` and `NOMINMAX`). The updater only downloads (into Downloads;
on Windows wherever the registry says that folder now is): it never replaces the running app.

## Adding things

- **A setting**: an `_Item` in `settings_dialog.dart`'s `_categories` (its texts in both Chinese
  tables, see *Interface text*), backed by a field in
  `AppSettings` (the editor takes what concerns it in `takeSettings`, controller_settings.dart); a project's own, in `_projectCategories`, backed by an edit (see *Something a
  project saves*), so Settings holds only what is the same for every project. A project page whose settings
  can become the app's defaults gives its `_Category` a `saveDefault`: a slim Save as Default
  button beside the page's title (a check and "Default" once they match), never a row; while they
  differ, Reset to Default before it puts the app's back on the page (`reset`, one Undo step). Once
  the saved defaults are other than the system's (the app's own as it comes, the house style:
  `savedIsSystem`), Reset to Default is a menu: Saved Default, and System Default
  (`resetToSystem`, the house style written into the project so it stays over the saved, the
  app's left as they are, one Undo step), each greyed out while the page is so (`isDefault`,
  `isSystem`). Settings of first-party components that are not part of the main work
  (import, curate, sync, export) and matter less go under **Extensions**.
- **A menu command**: its item in `app_menus.dart` (`_own`, by its id), a `KeyCommand` whose
  label is the item's title (its group the menu's name), the same in `PluginApi.commands` (then
  `make plugin-docs`), and what it does in main.dart's `does` table, null while it can't;
  in_step_test holds the three together. A menu of a kind of project (MIDI) is in the bar only
  while such a project shows.
- **A toolbar item**: a `BarItem` (its label a text the template has: one that is nowhere a
  literal is added to curator.pot by hand), its icon in `BarItemIcon`; one that does a command
  names it (`command`) and needs no more, any toolbar taking it; a control says which toolbars
  hold it (`on`) and gets its two forms in their `BarItems` (`item`, null while it has nothing
  to show, and `entries`: `_EditorItems`, `PanelItems`). It is left to add unless that toolbar's
  `ToolbarLayout.standard` has it: a toolbar the user changed never gains an item by itself. An
  item's name is what is saved, so it stays.
- **Something downloaded** (a tool such as LilyPond, or a model run on this computer: local AI):
  an `_Item` on Settings ▸ Download Hub, the one place it is downloaded; what takes it is offered
  without it and asks for it there (as `ensureLilyPond` does). Local AI is never hidden by Hide AI
  features, which hides remote AI only.
- **Something that asks a remote model**: its requests through an `AiClient`, which refuses them
  while AI is hidden; a command of it `ApiCommand(..., ai: true)`, which `RemoteAi.leaves` then
  leaves out of the menus (`AppMenus._own`), the keys and Settings ▸ Shortcuts (`KeyCommand.shown`),
  the toolbars (`BarItem.leftOut`: no palette, nothing where a layout has it), the commands a menu or
  plugin runs (main's map, `Plugins.run`, `app.commands`, the plugin editor's list), the user's key
  and toolbar kept for when it is shown again; a Settings page of it `_Category(remoteAi: true)`.
  Nothing of it is greyed out: it isn't there. Edit ▸ Cura… is the first (`cura`, `KeyCommand.cura`,
  `BarItem.cura`).
- **A statement of the script**: a `ScriptStatement` in `LaneScriptApi.statements` (its syntax, what
  it does, an example that reads), its words in `keywords`, what it does in `_Parser.statement`
  (`lane_script.dart`) as one of the tab's own edits, never a new one; then `make script-docs`.
- **A step of a macro**: a `MacroAction` (whether it takes bars, a number of what, the number it
  comes with, and whether it is done to lanes), the line it
  writes in `LaneMacro._line` (a statement the script has: a macro does nothing a script can't), its
  name in `macroActionLabel` (`macros.dart`). What a step can be done to or over is a `MacroLanes`
  or a `MacroRange`, said to the script by `MacroContext`.
- **A flag**: a fix for how other programs write their files, on by default (Centered lyrics and
  Dynamics between staves, house styles, are off), as an `_Item` on
  Project Settings ▸ Flags with a switch to turn it off: the project's (`EditState`, an edit),
  else the app's default (`AppSettings`), which that page's Save as default sets.
- **An extension**: a `CuratorExtension` (`extensions/extension.dart`). Each gives a stable
  `id`, its name, icon, one-line summary, search words, its own settings (`settings`,
  a dialog's content, or null; the app's), `isUsedBy` (whether an open project uses it) and
  `apply` (turns its part of the editor on or off). Project Settings ▸ Extensions lists each:
  name (and a version, which only an extension from elsewhere has: Curator's own change
  with the app), the summary under it, a settings button (greyed out without settings)
  and the switch. The switch is the project's only (`EditState.extensions` by id, an Undo step,
  `EditorController.extensionOn`); there is no app-wide default, and one the project never chose
  is off. The app's old switches (`AppSettings.legacyExtensions`: a switch each until build 69,
  then Save as default) are deprecated, read but never written: a project saved before it kept
  its own takes one it uses that was on there, as it opens. Opening a project that uses
  extensions it never chose shows them in a dialog (`extensions_dialog.dart`), each with its
  switch (and "All" when there are several); what the dialog ends with is the project's
  (`EditorController.keepExtensions`: one left off is stored off, no Undo step but saved), so
  it asks once. Everything the extension adds works only while its switch is on, and is hidden
  or inert otherwise. Project files keep switches for ids this version doesn't know, so a newer
  version's choices survive.

  **An extension is a package** (`ExtensionPackage`, a `.cpe`): Lua files, and a connector that
  wires Curator's sockets (`ExtensionApi.sockets`: `project`, `lane`, `command`, `band`, `export`) to
  their functions. Curator's own are folders under `app/assets/extensions/<id>/`
  (`BundledExtensions`, one-word ids, never saved in a project); one from elsewhere has a
  reverse-domain id and is carried by the project that uses it (`ProjectState.packages`, the
  `packages` module: `packages/<id>.cpe` as it is shared). A package adds nothing by hand:
  while its switch is on, `EditorController.extensions` (`ExtensionEditing`) runs it (an
  `ExtensionRuntime`), and the app draws what its connector declares (a lane of markers or of
  spans, the buttons on its name, the band along the score's top, a dialog it asks for) and
  calls its Lua for the rest. What it keeps is JSON in
  `EditState.extensionData` by id (an edit: `curator.data()` then `curator.save()` is one Undo
  step), saved in the `extensiondata` module with the version of the data it writes, or, for one
  of Curator's own that had a module before it was a package, in that module as it always was
  (`ProjectModules.ownData`), so files stay the same byte for byte. Where nothing is edited (a
  project opening, a video's export, a web page) an extension runs over a `ReadingHost`. Rules:
  - The API only grows (`ExtensionApi.level`): nothing listed is taken away or changes meaning.
    What is added says its level; a package says the level it needs and may ask
    `curator.has`. What a build doesn't know in a package (a later key, a later socket) is kept.
  - The app draws its own chrome and the extension describes it; Lua never builds widgets.
    Text an extension shows goes through `curator.tr` (Curator's own: the app's translations,
    which `tool/l10n.dart` reads from their Lua and connectors).
  - Lua's `at + 0.0` keeps a place a fraction (saved `4.0`); `text.squeeze`, `text.trim`,
    `math.round` and `math.clamp` are Dart's own, so a port from Dart stays exact. Sums are made
    in the order the Dart made them (a sum of fractions depends on it): Find Keys keeps the
    order notes first came in, as a Dart map does.
  - What is slow and not the extension's to decide (reading a score's XML) the editor does on
    an isolate and hands over (`score.music(done)`); what the extension decides runs in Lua.
  - Each extension has its own selection (`ExtensionEditing._selection`), as each of the app's
    own lanes had; Delete takes the first in the order they are listed, before the spacers.
  - A port (an extension once written in the app) is held to the old code by a throwaway test
    before the old code goes: every edit compared.
  - The API is written once, in `ExtensionApi`: the editor's reference and prompts, `curator.has`
    and `docs/extension-api.md` (the editor's guide, `assets/help/extensions.md`, then the
    reference; `make extension-docs`, which a test holds it to) all come from it. A new socket
    or function is added there with its summary, and to the guide when it changes how one is
    written.
  - A package made in the app has a `user.<name>` id (`ExtensionActions.idFor`); editing one
    replaces it in the project (`ProjectState.packages`) and starts it again, its data kept.
  **Attach Image**, **Captions**, **Chapters** and **Tonality** are packages: nothing is an
  extension written in the app.
  - What only the app can do stays the app's, behind a socket: an image's file, its decoding,
    drawing and handles (`images`), the spacers, which are engraved (`spacers`). The extension
    keeps the data and its rules.
- **A plugin** changes the app itself, for every project (Settings ▸ Plugins), where an
  extension belongs to a project. It is a package too (`PluginPackage`, a `.cgp`), with no
  connector: Curator runs its `src/main.lua` once, as the app starts or its switch is turned
  on, and the plugin says what it adds and changes (`app.command`, `app.on`, `app.wrap`,
  `app.hide`, `app.rename`, `app.rebind`). `Plugins` keeps them (the app's Plugins folder,
  `AppFolders`; the switches and what each keeps in `AppSettings`), runs those that are on (a
  `PluginRuntime` each) and answers the app: the menus (`AppMenus._withPlugins`: its own items
  hidden, renamed and wrapped by id, the plugins' put in), the keys (`keysOver` for the app's
  commands, `chords` for the plugins'), the toolbar, Home and the score's menu
  (`commandsWhere`), and what happens (`emit`, from `main.dart`). Turned off, its runtime is
  dropped, and everything it added or changed with it: nothing is undone by hand. Rules:
  - The API only grows (`PluginApi.level`), written once in `PluginApi`: the editor's
    reference and prompts, `curator.has` and `docs/plugin-api.md` (`make plugin-docs`, which a
    test holds it to) come from it. A new function, event or setting is added there, and to
    the guide (`assets/help/plugins.md`) when it changes how one is written.
  - Each of the app's commands a plugin may run or change is a row of `PluginApi.commands`,
    by its `KeyCommand`'s name, and an entry of the window's table (`_AppWindowState.build`,
    `ProjectPage._editorCommands`). A new menu item or editor key is added to all three;
    `in_step_test` holds the list to `KeyCommand`.
  - What a plugin put around a command is looked up when the command is chosen
    (`Plugins.invoke`), never kept from when a widget was built. A button that does one of
    the app's commands does it through `Plugins.doOwn` (the toolbar's, Home's), and Space
    through Play / Pause's, so a wrap holds however the command is chosen.
  - A plugin's commands are asked again (`enabled`, `checked`) after one ran or an event was
    told (`Plugins.perform`, `emit`); a timer or a dialog's answer says so itself
    (`app.refresh`), since telling the app twenty times a second would build it as often.
  - Navigator (`app/assets/plugins/navigator/`) is the showcase: it uses every part of the
    API, and each comment in it that starts with `Edge:` is something a plugin can't do. A
    new part of the API is shown there, and an edge that goes is taken out of it.
  - A plugin's Lua is asked while widgets are built (`enabled`, `checked`), so what it reports
    or changes then is told after the frame (`Plugins._later`), and a function that failed is
    not asked again.
  - Lua builds no interface: a command, a form's rows, a sheet are described and the app draws
    them (`ui`, the extensions' own dialogs). A plugin reaches no file but through a dialog
    that asks the user, and one from a file is off until its switch is turned.
  - Curator's own (`app/assets/plugins/<id>/`, one-word ids) are read, never changed
    (Duplicate copies one), and their texts are the app's translations (`tool/l10n.dart` reads
    their Lua and plugin.json).
- **Interface text** follows Apple's HIG *Writing*, in US English: Title Case for menu items,
  buttons and dialog titles that are fragments ("Copy Lane To…", "Couldn’t Export Video"),
  sentence case for tooltips, labels, help lines and messages; an ellipsis only where more
  input follows. A failure says "Couldn’t …" and, where there is one, the fix ("Use an image
  under 64 MB"), never blame or "we". Warnings, notices and confirmations are friendly but calm:
  plain words, an exclamation mark or a ☆ now and then ("This project is from a newer Curator.
  Update to open it!"), no jokes or kaomoji, still short and still with the fix; labels,
  buttons and titles stay plain. Contractions; seconds and minutes spelled out in
  sentences; no "e.g.". One word per thing: the playhead (never the pointer), the sample,
  open (a score), add (a recording, a MIDI tempo map), transition, Extensions, Plugins.
  It is written in English in the code and translated where it is shown (Settings ▸ General ▸
  Language: System, English and each language whose file has anything translated, found as the app
  starts, switched live; `AppLanguage`):
  `'Open Sample'.tr`, `'Couldn’t align. {error}'.fill({'error': …})` with values (the translation
  places them), and
  `trIn` where one English word means two things (a `msgctxt`). What the engine says to people (a
  script's problems, what is wrong with a package's file) is words, `Words('There is no bar
  {bar}.', {'bar': …})`: the English with its values, words within words said as their own, shown
  with `.tr` as the app's texts are (a file's is a `WordsFormatException`, which `describeError`
  says); `make l10n` finds them in the engine as in the app. A name the score or the user gave
  (an instrument, a recording, a group of the user's) is shown as written, never translated: one
  that reads as a word of the interface ("Alto", "Bass": clefs; "Score") is not that word. A widget
  that translates its label takes `named: true` for one (`AppCheckRow`, `ExportSelect`, Settings'
  rows), and `showColorDialog`'s title is shown as given. The English is the template,
  `assets/l10n/curator.pot`, and each language a gettext file beside it named by its locale
  (`zh-Hans.po`, `AppLanguage.file`), which Crowdin keeps (`crowdin.yml`, docs/translating.md);
  `Strings.load` reads them all before the first frame (a test's `flutter_test_config.dart` too),
  so switching stays instant. One without an entry shows the English (a debug run prints it).
  A new `.tr` / `.fill` text goes into every file with `make l10n` (`tool/l10n.dart`; text
  translated other than as a literal, an enum's label, is added to curator.pot by hand, and one
  nothing shows any more taken out of it by hand: `make l10n` keeps whatever it has), and needs
  its Simplified and Traditional Chinese and its Japanese, with the same placeholders
  (`test/in_step_test.dart` checks); another language Crowdin keeps may be partly translated
  (Spanish), or not yet at all, and then isn't offered (Korean). A new language is its file alone
  (`Strings.load` finds it; its name from `_autonyms` or its file's Language-Team). Material's own strings come from `GlobalMaterialLocalizations` (material_ui's).
- **Something a project saves**: a field of `EditState` (with its `==` and `copyWith`),
  written and read by the module it belongs to (`project_modules.dart`), bumping that module's
  version with a migration when an older build would lose it; or a new module. If the controller keeps it itself it lives in `_doc`, and
  opening, Undo and closing take it with no more code; if a model holds it, `_editState` (also
  what a project saves, `EditorController.projectState`) reads it from the model, and `_install`
  and `_restore` load the model. If it changes the engraving it goes in `EngraveRequest` too. Replace Score carries it as it is unless
  `ScoreSwap.carry` maps it (a part id or a position). Only the view (`ViewState`) is saved
  without being an edit. If it changes what is drawn, it goes in `SceneSettings` (and the
  controller's `sceneSettings`), which `VideoExport.of` takes.
- **A Verovio change**: edit `third_party/verovio`, then
  `git -C packages/score_engine/third_party/verovio diff > patches/verovio-curated-score.patch`,
  then `make setup` (it re-applies the patches from a clean tree, and records that it did).
- **A MusicXML release**: run Tools/make_musicxml_schema.py on its schema (`musicxml.xsd`), which
  writes what the MusicXML view offers (musicxml_schema.dart), and say its version in the docs above.
- **A Verovio release**: `VEROVIO_TAG` in the Makefile, then move the clone by hand (the Makefile
  clones only into an empty folder): `git -C packages/score_engine/third_party/verovio checkout -- .`,
  `fetch --depth 1 origin tag <tag>`, `checkout <tag>`, remove its `.curated-score-patched` and
  `make setup`; write the patch again from the patched tree (above) so its lines are the release's,
  and run Tools/make_licenses.py. `verovioVersion`'s doc comments name the version.
- **A flutter_soloud change**: edit a copy of its file as released beside the patched one, then
  `diff -u --label a/<path> --label b/<path> <released> <changed> > patches/flutter_soloud/<what>.patch`
  (paths from the package's root), then `make setup`.
- **A flutter_soloud release**: `SOLOUD_VERSION` and `SOLOUD_SHA256` (the archive's, as pubspec.lock
  would give it) in the Makefile, then `make setup`; a patch that no longer applies stops it, to be
  written again against the release.
- **A widget**: Material is the `material_ui` package (`package:material_ui/material_ui.dart`);
  the framework's `package:flutter/material.dart`, deprecated since Flutter 3.50, has a `Theme`, a
  `Scaffold`, a `MaterialLocalizations` of its own, which ours never find. A package still built on
  it (re_editor, the LilyPond editor's code view) gets the app's theme and Material texts through
  `MaterialUiCompatibilityBridge` in `CuratedScoreApp`'s builder; once none is, the bridge goes.
