part of '../editor_controller.dart';

/// What the window's commands do now (the Edit menu, the keys, the toolbars' Remove): each acts
/// on the tab showing, the Instruments tab's regions, the Audio tab's anchors or the Video tab's
/// view selected. A menu item is
/// enabled by the same `can…` its command checks.
class EditCommands {
  EditCommands._(this._editor);
  final EditorController _editor;

  bool get _open => _editor._score != null;

  /// Whether the instruments' lanes are showing: in their tab, and the script not in their
  /// place ([LaneEditing.scripting]), where what a key did to them wouldn't be seen.
  bool get _curating => _open && _editor._tab == BottomTab.instruments && !_lanes.scripting;
  bool get _syncing => _open && _editor._tab == BottomTab.audio;
  LaneEditing get _lanes => _editor.lanes;
  SyncEditing get _anchors => _editor.anchors;

  /// Cut and Copy: the regions selected in the Instruments tab.
  bool get canCopy => _curating && _lanes.selected.isNotEmpty;

  void copy() {
    if (canCopy) _lanes.copy();
  }

  void cut() {
    if (canCopy) _lanes.cut();
  }

  /// Whether Paste puts copied regions in (in the Instruments tab while there are some).
  bool get pastesRegions => _curating && _lanes.canPaste;

  /// Whether Paste is Attach Image's: an image from the clipboard (see [ImageEditing.paste]),
  /// where one can be put in ([ImageEditing.canInsert]: the toolbar's Score page).
  bool get pastesImage => _open && !pastesRegions && _editor.images.canInsert;

  bool get canPaste => pastesRegions || pastesImage;

  /// Paste, when it puts regions in ([pastesRegions]); an image is the window's to paste, as
  /// it says when there is none.
  void pasteRegions() {
    if (pastesRegions) _lanes.paste();
  }

  /// Whether Delete has anything to remove.
  bool get canDelete =>
      _open &&
      (_editor.images._selected != null ||
          _editor.extensions.hasSelection ||
          _editor.spacers.hasSelection ||
          _editor.automation.hasSelection ||
          (_syncing ? !_anchors._isEmpty || _editor.takeSelection != null : _curating && _lanes.selected.isNotEmpty));

  /// Delete: a selected image goes first, then what is selected in an extension's lane (a caption, a key area), a selected
  /// spacer, then what is selected in the tab showing.
  void delete() {
    if (!_open) return;
    if (_editor.images._selected != null) return _editor.images.remove();
    if (_editor.extensions.hasSelection) return _editor.extensions.removeSelected();
    if (_editor.spacers.hasSelection) {
      _editor.spacers.removeSelected();
      return;
    }
    if (_editor.automation.hasSelection) return _editor.automation.removeSelected();
    if (_editor._tab == BottomTab.video) return;
    if (_syncing && _editor.takeSelection != null) return _editor.removeTakeRegion();
    if (_syncing) {
      _anchors.delete();
    } else if (_curating) {
      _lanes.delete();
    }
  }

  bool get canSelectAll => _open;

  void selectAll() {
    if (_syncing) _anchors.selectAll();
    if (_curating) _lanes.selectAll();
  }

  /// Space: taps an anchor while tapping is armed (the Audio tab), else plays or pauses.
  void space() => taps ? _anchors.tap() : _editor.playback.togglePlay();

  /// Whether Space taps an anchor now (tap mode, on the Audio tab) rather than plays.
  bool get taps => _syncing && _anchors.tapArmed;

  /// ←/→ nudge the selected anchors ([EditorController.anchorNudge], [fine] 1 ms), the
  /// selected change of a tempo map (a beat, [fine] a sixteenth), regions or key area (a bar,
  /// [fine] a beat); with nothing selected, skip 5 s ([fine] 1 s). [nudge] (⌥) always moves the
  /// playhead [EditorController.fineSeek].
  void arrow(int direction, {required bool fine, bool nudge = false}) {
    if (nudge) {
      _editor.playback.skip(direction * _editor.fineSeek);
    } else if (_syncing && _anchors.selected.isNotEmpty) {
      _anchors.nudge(direction * (fine ? 0.001 : _editor.anchorNudge));
    } else if (_syncing && _anchors.selectedTempo != null) {
      _anchors.moveTempo(direction, fine: fine);
    } else if (_open && _editor.extensions.nudgeSelected(direction, fine: fine)) {
      // An extension's lane took it (Tonality's key area; its lane is in both tabs).
    } else if (_open && _editor.automation.nudgeSelected(direction, fine: fine)) {
      // The Video tab's view selected moved.
    } else if (_curating && _lanes.selected.isNotEmpty) {
      _lanes.nudge(direction, beat: fine);
    } else {
      _editor.playback.skip(direction * (fine ? 1.0 : 5.0));
    }
  }

  /// ↑/↓ move the selection to the lane above / below, re-bar the selected anchors (↑ the
  /// next bar or beat, ↓ the previous; [fine] on a PDF's page a staff space along it), or
  /// change the selected tempo change's tempo (1 BPM, [fine] 0.1).
  void vertical(int direction, {bool fine = false}) {
    if (_curating) {
      if (!fine) _lanes.selectNextLane(direction);
    } else if (_syncing && _anchors.selectedTempo != null) {
      _anchors.retune(-direction, fine: fine);
    } else if (_syncing && fine && _anchors.onPage) {
      _anchors.stepAlongPage(-direction);
    } else if (_syncing) {
      _anchors.shift(-direction);
    }
  }

  /// Esc: stops tapping, else goes back to the Select tool, else selects nothing.
  void escape() {
    if (_anchors.tapArmed) {
      _anchors.tapArmed = false;
      _editor.playback.pause();
    } else if (_open && _lanes.selected.isEmpty && _lanes.tool != LaneTool.select) {
      _lanes.tool = LaneTool.select;
    } else {
      _editor.clearSelection();
    }
  }

  /// V, D, E: the lanes' tool (the instruments', and the recordings' in the Audio tab).
  void tool(LaneTool tool) {
    if (_open) _lanes.tool = tool;
  }

  /// [ / ]: the selected regions, or the selected key area (in either tab, as its lane is),
  /// start (end) at the playhead's beat.
  void trim({required bool start}) {
    if (_open && _editor.extensions.trimSelected(start: start)) return;
    if (_open && _editor.automation.trimSelected(start: start)) return;
    if (_curating) _lanes.trimToPlayhead(start: start);
  }
}
