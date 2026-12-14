import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:score_engine/score_engine.dart' show PluginKey;

import 'l10n/l10n.dart';
import 'remote_ai.dart';
import 'ui_kit.dart' show windowsKeys;

bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

/// A key and what is held with it, written the same for every system: [command] is ⌘ on macOS
/// and Ctrl elsewhere; [control] is ⌃ on macOS, and Ctrl elsewhere too (there, one with
/// [command]: two chords that differ only so are equal).
@immutable
class KeyChord {
  const KeyChord(this.key, {this.command = false, this.control = false, this.alt = false, this.shift = false});
  final LogicalKeyboardKey key;
  final bool command, control, alt, shift;

  // What is held on this system.
  bool get _meta => _mac && command;
  bool get _ctrl => _mac ? control : command || control;

  /// The key [event] is, with what is held now; null for a modifier alone, or with the Windows
  /// key held (which no chord here has).
  static KeyChord? of(KeyEvent event, [HardwareKeyboard? keyboard]) {
    final keys = keyboard ?? HardwareKeyboard.instance;
    if (_modifiers.contains(event.logicalKey) || (!_mac && keys.isMetaPressed)) return null;
    return KeyChord(
      event.logicalKey,
      command: _mac ? keys.isMetaPressed : keys.isControlPressed,
      control: _mac && keys.isControlPressed,
      alt: keys.isAltPressed,
      shift: keys.isShiftPressed,
    );
  }

  static final _named = <String, LogicalKeyboardKey>{
    'space': LogicalKeyboardKey.space,
    'enter': LogicalKeyboardKey.enter,
    'tab': LogicalKeyboardKey.tab,
    'escape': LogicalKeyboardKey.escape,
    'backspace': LogicalKeyboardKey.backspace,
    'delete': LogicalKeyboardKey.delete,
    'left': LogicalKeyboardKey.arrowLeft,
    'right': LogicalKeyboardKey.arrowRight,
    'up': LogicalKeyboardKey.arrowUp,
    'down': LogicalKeyboardKey.arrowDown,
    'home': LogicalKeyboardKey.home,
    'end': LogicalKeyboardKey.end,
    'pageup': LogicalKeyboardKey.pageUp,
    'pagedown': LogicalKeyboardKey.pageDown,
    'f1': LogicalKeyboardKey.f1,
    'f2': LogicalKeyboardKey.f2,
    'f3': LogicalKeyboardKey.f3,
    'f4': LogicalKeyboardKey.f4,
    'f5': LogicalKeyboardKey.f5,
    'f6': LogicalKeyboardKey.f6,
    'f7': LogicalKeyboardKey.f7,
    'f8': LogicalKeyboardKey.f8,
    'f9': LogicalKeyboardKey.f9,
    'f10': LogicalKeyboardKey.f10,
    'f11': LogicalKeyboardKey.f11,
    'f12': LogicalKeyboardKey.f12,
  };

  /// [key], as a plugin wrote it ("cmd+shift+k": the app's plugins' and a web page's), as the
  /// app takes keys.
  static KeyChord written(PluginKey key) {
    final code = key.key.codeUnitAt(0);
    final logical = _named[key.key] ?? LogicalKeyboardKey.findKeyByKeyId(code) ?? LogicalKeyboardKey(code);
    return KeyChord(logical, command: key.command, control: key.control, alt: key.alt, shift: key.shift);
  }

  static final _modifiers = {
    LogicalKeyboardKey.shift, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.control, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.alt, LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.meta, LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.capsLock, LogicalKeyboardKey.fn, LogicalKeyboardKey.fnLock, LogicalKeyboardKey.numLock,
    LogicalKeyboardKey.scrollLock, LogicalKeyboardKey.superKey, LogicalKeyboardKey.hyper,
  };

  /// What [CallbackShortcuts] and the menus take.
  SingleActivator get activator => SingleActivator(key, meta: _meta, control: _ctrl, alt: alt, shift: shift);

  /// Whether ⌘ or ⌃ (Ctrl) is held: a menu's key needs one, or a typed letter would be taken.
  bool get commanded => _meta || _ctrl;

  /// As the menus write it: "⇧⌘S" on macOS, "Ctrl+Shift+S" elsewhere.
  String get label => _mac
      ? '${control ? '⌃' : ''}${alt ? '⌥' : ''}${shift ? '⇧' : ''}${command ? '⌘' : ''}${keyName(key)}'
      : [if (_ctrl) 'Ctrl', if (alt) 'Alt', if (shift) 'Shift', keyName(key)].join('+');

  /// Saved as the key's ID in hexadecimal and what is held: "6f+c" is ⌘O (c ⌘, t ⌃, a ⌥, s ⇧).
  String write() => '${key.keyId.toRadixString(16)}+${command ? 'c' : ''}${control ? 't' : ''}${alt ? 'a' : ''}${shift ? 's' : ''}';

  static KeyChord? read(String text) {
    final parts = text.split('+');
    final id = parts.length == 2 ? int.tryParse(parts[0], radix: 16) : null;
    if (id == null) return null;
    final held = parts[1];
    return KeyChord(LogicalKeyboardKey.findKeyByKeyId(id) ?? LogicalKeyboardKey(id),
        command: held.contains('c'), control: held.contains('t'), alt: held.contains('a'), shift: held.contains('s'));
  }

  @override
  bool operator ==(Object other) =>
      other is KeyChord && other.key == key && other._meta == _meta && other._ctrl == _ctrl && other.alt == alt && other.shift == shift;

  @override
  int get hashCode => Object.hash(key, _meta, _ctrl, alt, shift);

  @override
  String toString() => 'KeyChord($label)';
}

/// A key's name as it is written on it, or as macOS draws it in its menus.
String keyName(LogicalKeyboardKey key) => switch (key) {
      LogicalKeyboardKey.arrowLeft => '←',
      LogicalKeyboardKey.arrowRight => '→',
      LogicalKeyboardKey.arrowUp => '↑',
      LogicalKeyboardKey.arrowDown => '↓',
      LogicalKeyboardKey.space => 'Space'.trIn('key'),
      LogicalKeyboardKey.enter => _mac ? '↩' : 'Enter',
      LogicalKeyboardKey.numpadEnter => _mac ? '⌤' : 'Enter',
      LogicalKeyboardKey.backspace => _mac ? '⌫' : 'Backspace',
      LogicalKeyboardKey.delete => _mac ? '⌦' : 'Delete',
      LogicalKeyboardKey.tab => _mac ? '⇥' : 'Tab',
      LogicalKeyboardKey.escape => 'Esc',
      LogicalKeyboardKey.pageUp => 'Page Up',
      LogicalKeyboardKey.pageDown => 'Page Down',
      _ => key.keyLabel.length == 1 ? key.keyLabel.toUpperCase() : key.keyLabel,
    };

/// Where a command's keys work. Two commands of one place can't share a key; the menus' keys
/// work over the editor's, so for that the two are one ([sharesKeysWith]).
enum KeyPlace {
  menus,
  editor,
  scoreEditor,
  pdfImport,
  findPhrase,
  code;

  bool sharesKeysWith(KeyPlace other) => this == other || (index <= editor.index && other.index <= editor.index);
}

typedef _K = KeyChord;
typedef _L = LogicalKeyboardKey;

/// Every command a key gives (Settings ▸ Shortcuts lists them, under their [group]s): its name
/// ([label], as the menus or tooltips say it), where it works, its keys as the app comes. Those
/// [editable] are the user's to change ([KeyMap]): the menus' and the editor's; the rest are
/// listed as their windows take them.
///
/// The menus' and the editor's keys are taken from here (main.dart, app_menus.dart), but for the
/// fixed ones of the editor, whose handler lists them itself; the score editor's, the PDF
/// import's, Find Phrase's and the code editors' handlers are their own too. A key added to any
/// of them is added here, where it keeps the user from giving it to another command.
enum KeyCommand {
  // The menus. On macOS, the app's menu (the system's own keys).
  hideApp('Hide Curator', 'Curator', KeyPlace.menus, [_K(_L.keyH, command: true)], macOnly: true),
  hideOthers('Hide Others', 'Curator', KeyPlace.menus, [_K(_L.keyH, command: true, alt: true)], macOnly: true),
  quit('Quit Curator', 'Curator', KeyPlace.menus, [_K(_L.keyQ, command: true)], macOnly: true),
  newProject('New Project', 'File', KeyPlace.menus, [_K(_L.keyN, command: true)], editable: true),
  newLilyPond('New LilyPond Score…', 'File', KeyPlace.menus, [], editable: true),
  open('Open…', 'File', KeyPlace.menus, [_K(_L.keyO, command: true)], editable: true),
  importScore('Import…', 'File', KeyPlace.menus, [_K(_L.keyI, command: true)], editable: true),
  close('Close', 'File', KeyPlace.menus, [_K(_L.keyW, command: true)], editable: true),
  save('Save', 'File', KeyPlace.menus, [_K(_L.keyS, command: true)], editable: true),
  saveAs('Save As…', 'File', KeyPlace.menus, [_K(_L.keyS, command: true, shift: true)], editable: true),
  exportVideo('Export Video…', 'File', KeyPlace.menus, [_K(_L.keyE, command: true)], editable: true),
  exportWeb('Export to Web…', 'File', KeyPlace.menus, [], editable: true),
  // File ▸ Attacca.
  followDaw('Connect Attacca…', 'File', KeyPlace.menus, [], editable: true),
  recordFromDaw('Record from DAW…', 'File', KeyPlace.menus, [], editable: true),
  captureStems('Capture Stems…', 'File', KeyPlace.menus, [], editable: true),
  attaccaSettings('Attacca Settings…', 'File', KeyPlace.menus, [], editable: true),
  // The editor takes Edit's keys with ⌃ too on macOS ([also]).
  undo('Undo', 'Edit', KeyPlace.menus, [_K(_L.keyZ, command: true)], also: [_K(_L.keyZ, control: true)]),
  redo('Redo', 'Edit', KeyPlace.menus, [_K(_L.keyZ, command: true, shift: true)],
      other: [_K(_L.keyY, command: true), _K(_L.keyZ, command: true, shift: true)],
      also: [_K(_L.keyY, control: true), _K(_L.keyZ, control: true, shift: true)]),
  cut('Cut', 'Edit', KeyPlace.menus, [_K(_L.keyX, command: true)], also: [_K(_L.keyX, control: true)]),
  copy('Copy', 'Edit', KeyPlace.menus, [_K(_L.keyC, command: true)], also: [_K(_L.keyC, control: true)]),
  paste('Paste', 'Edit', KeyPlace.menus, [_K(_L.keyV, command: true)], also: [_K(_L.keyV, control: true)]),
  delete('Delete', 'Edit', KeyPlace.menus, [_K(_L.backspace), _K(_L.delete)], other: [_K(_L.delete), _K(_L.backspace)]),
  selectAll('Select All', 'Edit', KeyPlace.menus, [_K(_L.keyA, command: true)], also: [_K(_L.keyA, control: true)]),
  deselect('Deselect', 'Edit', KeyPlace.editor, [_K(_L.escape)], help: 'Stops tapping, or goes back to Select, first.'),
  findPhrase('Find Phrase…', 'Edit', KeyPlace.menus, [_K(_L.keyF, command: true)], editable: true),
  // A key of its own, as Delete's: greyed out while a field has the keyboard, so `\` types there.
  cura('Cura…', 'Edit', KeyPlace.menus, [_K(_L.backslash)], editable: true),
  editMacros('Macros…', 'Edit', KeyPlace.menus, [], editable: true),
  editScore('Edit Score…', 'Edit', KeyPlace.menus, [], editable: true),
  projectSettings('Project Settings…', 'Edit', KeyPlace.menus, [_K(_L.comma, command: true, shift: true)], editable: true),
  settings('Settings…', 'Edit', KeyPlace.menus, [_K(_L.comma, command: true)]),
  showPreview('Hide / Show Preview', 'View', KeyPlace.menus, [], editable: true),
  showTimeline('Hide / Show Timeline', 'View', KeyPlace.menus, [], editable: true),
  maximizePreview('Maximize Preview', 'View', KeyPlace.menus, [], editable: true),
  maximizeTimeline('Maximize Timeline', 'View', KeyPlace.menus, [], editable: true),
  showPlayerMap('Score / Player Map', 'View', KeyPlace.menus, [_K(_L.keyM, command: true, shift: true)], editable: true),
  showMidiView('Score / MIDI View', 'View', KeyPlace.menus, [], editable: true),
  showTabBar('Hide / Show Tab Bar', 'View', KeyPlace.menus, [_K(_L.keyT, command: true, shift: true)], editable: true),
  showAllTabs('Show All Tabs', 'View', KeyPlace.menus, [_K(_L.backslash, command: true, shift: true)], editable: true),
  customizeToolbar('Customize Toolbar…', 'View', KeyPlace.menus, [], editable: true),
  // A MIDI project's, and a score's in its MIDI view: the MIDI menu, in the menu bar while one shows.
  midiVelocity('Shade Notes by Velocity', 'MIDI', KeyPlace.menus, [], editable: true),
  midiSharedRange('Shared Pitch Range', 'MIDI', KeyPlace.menus, [], editable: true),
  midiTallerRows('Taller Rows', 'MIDI', KeyPlace.menus, [], editable: true),
  midiShorterRows('Shorter Rows', 'MIDI', KeyPlace.menus, [], editable: true),
  midiWiderBeats('Wider Beats', 'MIDI', KeyPlace.menus, [], editable: true),
  midiNarrowerBeats('Narrower Beats', 'MIDI', KeyPlace.menus, [], editable: true),
  midiFileTempo('Use File’s Tempo', 'MIDI', KeyPlace.menus, [], editable: true),
  // In Window on macOS, View elsewhere ([group]).
  previousTab('Show Previous Tab', 'Window', KeyPlace.menus, [_K(_L.tab, control: true, shift: true)], editable: true),
  nextTab('Show Next Tab', 'Window', KeyPlace.menus, [_K(_L.tab, control: true)], editable: true),
  minimize('Minimize', 'Window', KeyPlace.menus, [_K(_L.keyM, command: true)], macOnly: true),
  fullScreen('Enter Full Screen', 'Window', KeyPlace.menus, [_K(_L.keyF, command: true, control: true)], macOnly: true),

  // The editor (a project's window), while no field has the keyboard.
  playPause('Play / Pause', 'Playback', KeyPlace.editor, [_K(_L.space), _K(_L.enter), _K(_L.numpadEnter), _K(_L.keyP)]),
  goToStart('Go to start', 'Playback', KeyPlace.editor, [_K(_L.home)], editable: true),
  goToEnd('Go to end', 'Playback', KeyPlace.editor, [_K(_L.end)], editable: true),
  goTo('Go to bar or time', 'Playback', KeyPlace.editor, [_K(_L.keyG, command: true)], editable: true),
  skip('Skip 5 s', 'Playback', KeyPlace.editor, [_K(_L.arrowLeft), _K(_L.arrowRight)], help: 'With nothing selected.'),
  skipSecond('Skip 1 s', 'Playback', KeyPlace.editor, [_K(_L.arrowLeft, shift: true), _K(_L.arrowRight, shift: true)],
      help: 'With nothing selected.'),
  fineSeek('Fine seek', 'Playback', KeyPlace.editor, [_K(_L.arrowLeft, alt: true), _K(_L.arrowRight, alt: true)]),
  metronome('Metronome', 'Playback', KeyPlace.editor, [_K(_L.keyC)], editable: true),
  tapAnchors('Tap anchors', 'Audio', KeyPlace.editor, [_K(_L.keyT)], editable: true),
  tap('Tap an anchor', 'Audio', KeyPlace.editor, [_K(_L.space)], help: 'While tapping.'),
  warp('Warp', 'Audio', KeyPlace.editor, [_K(_L.keyW)], editable: true),
  nudgeAnchors('Nudge anchors', 'Audio', KeyPlace.editor, [_K(_L.arrowLeft), _K(_L.arrowRight)], help: '⇧ 1 ms'),
  repointAnchors('Re-point anchors', 'Audio', KeyPlace.editor, [_K(_L.arrowUp), _K(_L.arrowDown)],
      also: [_K(_L.arrowUp, shift: true), _K(_L.arrowDown, shift: true)], help: 'A step · ⇧ a staff space, in a PDF'),
  moveTempo('Move a tempo change', 'Audio', KeyPlace.editor, [_K(_L.arrowLeft), _K(_L.arrowRight)], help: 'A beat · ⇧ a sixteenth'),
  tempo('Tempo up / down', 'Audio', KeyPlace.editor, [_K(_L.arrowUp), _K(_L.arrowDown)],
      also: [_K(_L.arrowUp, shift: true), _K(_L.arrowDown, shift: true)], help: '1 BPM · ⇧ 0.1'),
  selectTool('Select', 'Instruments', KeyPlace.editor, [_K(_L.keyV)], editable: true),
  drawTool('Draw', 'Instruments', KeyPlace.editor, [_K(_L.keyD)], editable: true),
  eraseTool('Erase', 'Instruments', KeyPlace.editor, [_K(_L.keyE)], editable: true),
  trimStart('Start at the playhead', 'Instruments', KeyPlace.editor, [_K(_L.bracketLeft)], editable: true),
  trimEnd('End at the playhead', 'Instruments', KeyPlace.editor, [_K(_L.bracketRight)], editable: true),
  moveRegions('Move regions or a key area', 'Instruments', KeyPlace.editor, [_K(_L.arrowLeft), _K(_L.arrowRight)],
      help: 'A bar · ⇧ a beat'),
  nextLane('Select in the lane above / below', 'Instruments', KeyPlace.editor, [_K(_L.arrowUp), _K(_L.arrowDown)]),
  runScript('Apply Script', 'Instruments', KeyPlace.editor, [_K(_L.keyR, command: true)], help: 'In the Script panel.'),
  // The first nine macros, as Edit ▸ Macros… lists them ([macros]): ⌃1–9 as the app comes, a
  // key each the user's to change (macOS gives ⌃1–9 to Mission Control's desktops, where set).
  runMacro1('Run Macro 1', 'Macros', KeyPlace.editor, [_K(_L.digit1, control: true)], editable: true),
  runMacro2('Run Macro 2', 'Macros', KeyPlace.editor, [_K(_L.digit2, control: true)], editable: true),
  runMacro3('Run Macro 3', 'Macros', KeyPlace.editor, [_K(_L.digit3, control: true)], editable: true),
  runMacro4('Run Macro 4', 'Macros', KeyPlace.editor, [_K(_L.digit4, control: true)], editable: true),
  runMacro5('Run Macro 5', 'Macros', KeyPlace.editor, [_K(_L.digit5, control: true)], editable: true),
  runMacro6('Run Macro 6', 'Macros', KeyPlace.editor, [_K(_L.digit6, control: true)], editable: true),
  runMacro7('Run Macro 7', 'Macros', KeyPlace.editor, [_K(_L.digit7, control: true)], editable: true),
  runMacro8('Run Macro 8', 'Macros', KeyPlace.editor, [_K(_L.digit8, control: true)], editable: true),
  runMacro9('Run Macro 9', 'Macros', KeyPlace.editor, [_K(_L.digit9, control: true)], editable: true),

  // The score editor (Project Info ▸ Score ▸ Edit…).
  noteInput('Note Input', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.enter), _K(_L.keyN, shift: true)]),
  done('Done', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.enter, command: true)]),
  goToBar('Go to Bar', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.keyG, command: true)]),
  showEnds('Show the first / last bar', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.home), _K(_L.end)]),
  goToEnds('Go to the first / last bar', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.home, command: true), _K(_L.end, command: true)]),
  zoomIn('Zoom In', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.equal, command: true)]),
  zoomOut('Zoom Out', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.minus, command: true)]),
  actualSize('Actual Size', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.digit0, command: true)]),
  nextNote('Previous / next note', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.arrowLeft), _K(_L.arrowRight)],
      help: '⇧ adds to the selection.'),
  nextBar('Previous / next bar', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.arrowLeft, command: true), _K(_L.arrowRight, command: true)],
      help: '⇧ adds to the selection.'),
  nextStaff('Staff above / below', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.arrowUp), _K(_L.arrowDown)]),
  stepUp('Up / down a step', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.arrowUp, alt: true), _K(_L.arrowDown, alt: true)],
      help: 'With no note selected, the markings.'),
  octaveUp('Up / down an octave', 'Score Editor', KeyPlace.scoreEditor,
      [_K(_L.arrowUp, command: true, alt: true), _K(_L.arrowDown, command: true, alt: true)]),
  respell('Respell', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.equal, alt: true), _K(_L.minus, alt: true)],
      help: 'As the note above / below.'),
  moveMarkings('Move markings', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.arrowLeft, alt: true), _K(_L.arrowRight, alt: true)],
      help: '⇧ hairpins’ ends'),
  nudgeMarkings('Nudge dynamics', 'Score Editor', KeyPlace.scoreEditor,
      [_K(_L.arrowLeft, command: true, alt: true), _K(_L.arrowRight, command: true, alt: true)], help: 'A quarter space · ⇧ a tenth'),
  repeatSelection('Repeat the selection', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.keyR)]),
  scoreDelete('Delete', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.backspace), _K(_L.delete)]),
  scoreDeselect('Deselect', 'Score Editor', KeyPlace.scoreEditor, [_K(_L.escape)], help: 'Stops note input first.'),
  notes('Notes', 'Note Input', KeyPlace.scoreEditor, [], ranges: ['A–G'], help: 'With no caret, the selected notes’ pitch.'),
  chordNote('Add to the chord', 'Note Input', KeyPlace.scoreEditor, [], ranges: ['⌥⇧A–G']),
  chord('Chord', 'Note Input', KeyPlace.scoreEditor, [_K(_L.keyQ)]),
  noteValues('Note values', 'Note Input', KeyPlace.scoreEditor, [], ranges: ['1–9']),
  dot('Dot', 'Note Input', KeyPlace.scoreEditor, [_K(_L.period)]),
  flat('Flat', 'Note Input', KeyPlace.scoreEditor, [_K(_L.minus)]),
  natural('Natural', 'Note Input', KeyPlace.scoreEditor, [_K(_L.digit0)]),
  sharp('Sharp', 'Note Input', KeyPlace.scoreEditor, [_K(_L.equal)]),
  rest('Rest', 'Note Input', KeyPlace.scoreEditor, [_K(_L.comma)]),
  graceNote('Grace Note', 'Note Input', KeyPlace.scoreEditor, [_K(_L.slash)]),
  appoggiatura('Appoggiatura', 'Note Input', KeyPlace.scoreEditor, [_K(_L.slash, shift: true)]),
  tie('Tie', 'Note Input', KeyPlace.scoreEditor, [_K(_L.keyT)]),
  slur('Slur', 'Note Input', KeyPlace.scoreEditor, [_K(_L.keyS)]),
  tuplet('Tuplet', 'Note Input', KeyPlace.scoreEditor, [_K(_L.semicolon)]),
  endTuplet('End the tuplet', 'Note Input', KeyPlace.scoreEditor, [_K(_L.semicolon, shift: true)]),
  nextVoice('Next voice', 'Note Input', KeyPlace.scoreEditor, [_K(_L.keyV)]),
  caretOn('Move the caret on', 'Note Input', KeyPlace.scoreEditor, [_K(_L.space)]),
  accent('Accent', 'Note Input', KeyPlace.scoreEditor, [_K(_L.bracketLeft)]),
  staccato('Staccato', 'Note Input', KeyPlace.scoreEditor, [_K(_L.bracketRight)]),
  marcato('Marcato', 'Note Input', KeyPlace.scoreEditor, [_K(_L.bracketLeft, shift: true)]),
  tenuto('Tenuto', 'Note Input', KeyPlace.scoreEditor, [_K(_L.bracketRight, shift: true)]),
  staccatissimo('Staccatissimo', 'Note Input', KeyPlace.scoreEditor, [_K(_L.quote)]),
  dynamics('Dynamics', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyD, shift: true)]),
  tempoMark('Tempo', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyT, shift: true)]),
  timeSignature('Time Signature', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyM, shift: true)]),
  keySignature('Key Signature', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyK, shift: true)]),
  clef('Clef', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyC, shift: true)]),
  textNotation('Text', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyX, shift: true)]),
  bars('Bars and Barlines', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyB, shift: true)]),
  repeats('Repeats', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyR, shift: true)]),
  rehearsalMark('Rehearsal Mark', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyA, shift: true)]),
  holds('Holds', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyH, shift: true)]),
  ornaments('Ornaments', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyO, shift: true)]),
  lyrics('Lyrics', 'Notations', KeyPlace.scoreEditor, [_K(_L.keyL, shift: true)]),

  // A PDF's import.
  nextPage('Previous / next page', 'PDF Import', KeyPlace.pdfImport,
      [_K(_L.arrowLeft), _K(_L.arrowRight), _K(_L.pageUp), _K(_L.pageDown)]),
  pdfSelect('Select', 'PDF Import', KeyPlace.pdfImport, [_K(_L.keyV)]),
  addBarline('Add Barline', 'PDF Import', KeyPlace.pdfImport, [_K(_L.keyB)]),
  drawRegion('Draw Region', 'PDF Import', KeyPlace.pdfImport, [_K(_L.keyR)]),
  maskLane('Mask Lane', 'PDF Import', KeyPlace.pdfImport, [_K(_L.keyM)]),
  maskAll('Mask All Lanes', 'PDF Import', KeyPlace.pdfImport, [_K(_L.keyM, shift: true)]),
  pdfDelete('Delete', 'PDF Import', KeyPlace.pdfImport, [_K(_L.backspace), _K(_L.delete)]),
  pdfDeselect('Deselect', 'PDF Import', KeyPlace.pdfImport, [_K(_L.escape)]),

  // Find Phrase's window.
  phraseNotes('Notes', 'Find Phrase', KeyPlace.findPhrase, [], ranges: ['A–G']),
  phraseRest('Rest', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.keyR)]),
  phraseValues('Note values', 'Find Phrase', KeyPlace.findPhrase, [], ranges: ['3–8']),
  phraseDot('Dot', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.period)]),
  phraseFlat('Flat', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.minus)]),
  phraseNatural('Natural', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.digit0)]),
  phraseSharp('Sharp', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.equal)]),
  phraseStep('Up / down a step', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.arrowUp), _K(_L.arrowDown)], help: '⇧ an octave'),
  phraseNote('Previous / next note', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.arrowLeft), _K(_L.arrowRight)]),
  phraseDelete('Delete', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.backspace), _K(_L.delete)]),
  nextMatch('Next / previous match', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.enter), _K(_L.enter, shift: true)]),
  phrasePlay('Play / Pause', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.space)]),
  phraseClose('Close', 'Find Phrase', KeyPlace.findPhrase, [_K(_L.escape)]),

  // The LilyPond editor and the score editor's MusicXML.
  engrave('Engrave', 'LilyPond and MusicXML', KeyPlace.code, [_K(_L.keyR, command: true)]),
  find('Find', 'LilyPond and MusicXML', KeyPlace.code, [_K(_L.keyF, command: true)]),
  replace('Replace', 'LilyPond and MusicXML', KeyPlace.code, [_K(_L.keyF, command: true, alt: true)]),
  codeMatch('Next / previous match', 'LilyPond and MusicXML', KeyPlace.code, [_K(_L.enter), _K(_L.enter, shift: true)]),
  closeFind('Close Find', 'LilyPond and MusicXML', KeyPlace.code, [_K(_L.escape)]),

  // The code editors' (extensions, plugins, LilyPond): Cura's panel shown, its prompt given the
  // keyboard, and back to the code.
  codeCura('Cura', 'Code Editors', KeyPlace.code, [_K(_L.backslash, command: true)], ai: true, harness: true);

  const KeyCommand(this.label, this._group, this.place, this._keys,
      {this._other, this.also = const [], this.ranges = const [], this.help, this.editable = false, this.macOnly = false, this.ai = false, this.harness = false});

  /// Its name, in English (translated where shown).
  final String label;
  final String _group;
  final KeyPlace place;
  final List<KeyChord> _keys;
  final List<KeyChord>? _other;

  /// Keys it also takes, not listed (⌃Z beside ⌘Z on macOS; ⇧ with arrows its [help] tells of).
  final List<KeyChord> also;

  /// Keys listed after its chords that no one chord is: "A–G" (written as on macOS, see [keysText]).
  final List<String> ranges;

  /// A line under its name, in English, its keys written as on macOS.
  final String? help;

  /// Whether the user can give it another key ([KeyMap]). Each such has one key at most.
  final bool editable;

  /// Whether only macOS has it (the system's menu items).
  final bool macOnly;

  /// Whether it asks a remote model, apart from the app's commands that do ([RemoteAi.leaves]).
  final bool ai;

  /// Whether it is Cura's own harness's: not there while the user's own agent takes its place
  /// ([RemoteAi.ownAgent]).
  final bool harness;

  /// The macros' keys: the first's, the second's… as Edit ▸ Macros… lists them.
  static const macros = [runMacro1, runMacro2, runMacro3, runMacro4, runMacro5, runMacro6, runMacro7, runMacro8, runMacro9];

  /// Whether this system has it, and this run (one that asks a remote model isn't there while AI
  /// is hidden), and now (Cura's own not while the user's own agent is on).
  bool get shown => (!macOnly || _mac) && !RemoteAi.leaves(name) && !(ai && RemoteAi.hidden) && !(harness && RemoteAi.ownAgent);

  /// Whether its keys are its own, shown now or not: this system's and this run's ([shown] but
  /// for the user's own agent). Cura's harness keeps its keys while the agent is on, as it may
  /// be turned off any time: a key given to another meanwhile would then run both.
  bool get holdsKeys => (!macOnly || _mac) && !RemoteAi.hides(name) && !(ai && RemoteAi.hidden);

  /// The heading it is listed under: the menu it is in, or its window or the editor's tab.
  String get group => this == previousTab || this == nextTab ? (_mac ? 'Window' : 'View') : _group;

  /// Its keys as the app comes, the first the one menus show.
  List<KeyChord> get defaults => _mac ? _keys : _other ?? _keys;

  /// Whether [key] can be its key: a menu's key holds ⌘ or ⌃ (or is a function key), so typing
  /// it in a field still types; and is one a menu can show: a letter, digit or sign, Tab or a
  /// function key. Its own keys always can (Delete's ⌫, Cura's \: greyed out while a field has
  /// the keyboard, which types them). Null when it can, else why not.
  String? refuses(KeyChord key) {
    if (place != KeyPlace.menus || defaults.contains(key)) return null;
    final function = _functionKeys.contains(key.key);
    if (!key.commanded && !function) return _mac ? 'Add ⌘ or ⌃'.tr : 'Add Ctrl'.tr;
    if (!function && key.key != LogicalKeyboardKey.tab && key.key.keyLabel.runes.length != 1) return 'Menus can’t show this key'.tr;
    return null;
  }

  static final _functionKeys = {
    LogicalKeyboardKey.f1, LogicalKeyboardKey.f2, LogicalKeyboardKey.f3, LogicalKeyboardKey.f4, LogicalKeyboardKey.f5,
    LogicalKeyboardKey.f6, LogicalKeyboardKey.f7, LogicalKeyboardKey.f8, LogicalKeyboardKey.f9, LogicalKeyboardKey.f10,
    LogicalKeyboardKey.f11, LogicalKeyboardKey.f12,
  };
}

/// [text] as this system writes keys: as it is on macOS; elsewhere ↩ and ⌦ by name, then
/// [windowsKeys] ("⌥⇧A–G" is "Alt+Shift+A–G").
String keysText(String text) => _mac ? text : windowsKeys(text.replaceAll('↩', 'Enter').replaceAll('⌦', 'Delete'));

/// The keys the user gave commands ([KeyCommand.editable]) in place of their own, and what each
/// command's keys are with those.
@immutable
class KeyMap {
  const KeyMap([this._chosen = const {}, this.taken = const []]);

  /// Every command with its own keys.
  static const standard = KeyMap();

  /// A command's key (null: none), where the user chose one.
  final Map<KeyCommand, KeyChord?> _chosen;

  /// The commands [read] left with no key, theirs as saved being one of the app's own commands'
  /// now ([by]'s): to be told of.
  final List<({KeyCommand command, KeyChord key, KeyCommand by})> taken;

  /// The keys as set where [context] is ([KeyMapScope]); as the app comes outside one.
  static KeyMap of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<KeyMapScope>()?.keys ?? standard;

  /// [command]'s keys: the one chosen (or none), else its own.
  List<KeyChord> keysOf(KeyCommand command) => _chosen.containsKey(command) ? [?_chosen[command]] : command.defaults;

  /// [command]'s keys as listed: each chord's (two written the same, once), then its ranges.
  List<String> labelsOf(KeyCommand command) =>
      {for (final key in keysOf(command)) key.label, for (final range in command.ranges) keysText(range)}.toList();

  /// The key it shows (in its menu, a tooltip): its first; null while it has none.
  KeyChord? operator [](KeyCommand command) => keysOf(command).firstOrNull;

  /// Whether [command]'s keys are other than its own.
  bool isChanged(KeyCommand command) => _chosen.containsKey(command);

  /// Whether every command has its own keys.
  bool get isStandard => _chosen.isEmpty;

  /// [command] given [key] (null: none); as it comes when that is its own key.
  KeyMap withKey(KeyCommand command, KeyChord? key) {
    assert(command.editable);
    final chosen = {..._chosen}..remove(command);
    if (!listEquals([?key], command.defaults)) chosen[command] = key;
    return KeyMap(Map.unmodifiable(chosen));
  }

  /// [command] with its own keys again.
  KeyMap reset(KeyCommand command) => KeyMap(Map.unmodifiable({..._chosen}..remove(command)));

  /// The command given one of [command]'s own keys since it gave them up, if one was: what
  /// keeps it from having them again ([reset]).
  KeyCommand? ownTakenBy(KeyCommand command) {
    for (final key in [...command.defaults, ...command.also]) {
      if (takenBy(command, key) case final other?) return other;
    }
    return null;
  }

  /// The command other than [command] that [key] gives where [command]'s keys work, if one does.
  KeyCommand? takenBy(KeyCommand command, KeyChord key) {
    for (final other in KeyCommand.values) {
      if (other == command || !other.holdsKeys || !other.place.sharesKeysWith(command.place)) continue;
      if (keysOf(other).contains(key) || (!_chosen.containsKey(other) && other.also.contains(key))) return other;
    }
    return null;
  }

  /// The command of the menus or the editor that [key] gives, if one does: a key a plugin's
  /// command can't have.
  KeyCommand? holderOf(KeyChord key) {
    for (final other in KeyCommand.values) {
      if (!other.holdsKeys || !other.place.sharesKeysWith(KeyPlace.editor)) continue;
      if (keysOf(other).contains(key) || (!_chosen.containsKey(other) && other.also.contains(key))) return other;
    }
    return null;
  }

  /// As saved: `{"open": "6f+c", "warp": ""}`, by name, "" for none.
  String write() => jsonEncode({for (final MapEntry(:key, :value) in _chosen.entries) key.name: value?.write() ?? ''});

  /// What [write] wrote; what can't be read (a command no longer there, or no longer the user's
  /// to change) left out; the standard map from nothing. A key saved for a command that one of
  /// the app's own commands has since come to have where it works (⌃1–9 a macro's, \ Cura's) is
  /// the app's now: that command is left with none, as a key given twice would run both ([taken]).
  static KeyMap read(String? json) {
    if (json == null) return standard;
    try {
      final saved = (jsonDecode(json) as Map).cast<String, Object?>();
      final names = KeyCommand.values.asNameMap();
      final chosen = <KeyCommand, KeyChord?>{};
      for (final MapEntry(:key, :value) in saved.entries) {
        final command = names[key];
        if (command == null || !command.editable || value is! String) continue;
        if (value.isEmpty) {
          chosen[command] = null;
        } else if (KeyChord.read(value) case final chord?) {
          chosen[command] = chord;
        }
      }
      final read = KeyMap(Map.unmodifiable(chosen));
      final taken = [
        for (final MapEntry(:key, :value) in chosen.entries)
          if (value == null ? null : read.takenBy(key, value) case final other? when !chosen.containsKey(other)) (command: key, key: value!, by: other),
      ];
      if (taken.isEmpty) return read;
      return KeyMap(Map.unmodifiable({...chosen, for (final t in taken) t.command: null}), List.unmodifiable(taken));
    } catch (_) {
      return standard; // not a map: damaged, or a newer version's
    }
  }

  @override
  bool operator ==(Object other) => other is KeyMap && mapEquals(other._chosen, _chosen);

  @override
  int get hashCode => Object.hashAllUnordered(_chosen.entries.map((e) => Object.hash(e.key, e.value)));
}

/// Gives the widgets under it the keys as set ([KeyMap.of]): the app puts one over the window,
/// with [AppSettings.keys].
class KeyMapScope extends InheritedWidget {
  const KeyMapScope({super.key, required this.keys, required super.child});
  final KeyMap keys;

  @override
  bool updateShouldNotify(KeyMapScope oldWidget) => keys != oldWidget.keys;
}

/// A tooltip naming [command]'s key where [context] is: [withKey] given it (a text with
/// "{key}"), or [without] while it has none.
String keyed(BuildContext context, KeyCommand command, String Function(String key) withKey, String without) =>
    switch (KeyMap.of(context)[command]) { final key? => withKey(key.label), null => without };
