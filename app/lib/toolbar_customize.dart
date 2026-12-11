import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'custom_bar.dart';
import 'l10n/l10n.dart';
import 'macros.dart';
import 'toolbar_layout.dart';
import 'ui_kit.dart';

/// View ▸ Customize Toolbar…: under the toolbar, in the editor's place, while a toolbar is
/// customized: the editor's, or the timeline's in one of its tabs, chosen at its top
/// ([onKind]; the timeline's bar is here for that, [bar], and its switch chooses too). It
/// lists what that toolbar can take (the [ToolbarLayout.palette]) and what the menu at its
/// end holds; an item is dragged from either onto the bar (a [CustomBar] takes it there),
/// into the menu's list, or back here, which takes it off. Restore Defaults puts that toolbar
/// back as the app comes; Done (or Esc) ends it.
class ToolbarCustomizer extends StatelessWidget {
  const ToolbarCustomizer({super.key, required this.layout, required this.onLayout, required this.onKind, required this.onDone, this.bar});

  /// The toolbar customized, as it is; [onLayout] changes it.
  final ToolbarLayout layout;
  final ValueChanged<ToolbarLayout> onLayout;

  /// Chooses another toolbar to customize.
  final ValueChanged<BarKind> onKind;
  final VoidCallback onDone;

  /// The timeline's bar, shown under the editor's: the one customized, or (the editor's is)
  /// there to be seen.
  final Widget? bar;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(children: [
        if (bar case final bar?)
          IgnorePointer(
            ignoring: layout.kind == BarKind.editor,
            child: ExcludeFocus(child: Opacity(opacity: layout.kind == BarKind.editor ? 0.45 : 1, child: bar)),
          ),
        Expanded(child: _panel(context, colors)),
      ]),
    );
  }

  Widget _panel(BuildContext context, AppColors colors) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  AppSegmented<BarKind>(
                    segments: [for (final kind in BarKind.values) ButtonSegment(value: kind, label: Text(kind.label.tr))],
                    selected: layout.kind,
                    onChanged: onKind,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text('Drag items onto the toolbar or into the overflow menu.'.tr,
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: colors.textMuted)),
                  ),
                ]),
                const SizedBox(height: 16),
                Expanded(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: DragTarget<BarDrag>(
                        // Dropped in the palette, an item of the bar or the menu is off the toolbar.
                        onWillAcceptWithDetails: (details) => details.data.from != null,
                        onAcceptWithDetails: (details) => onLayout(layout.moved(details.data.item, from: details.data.from)),
                        builder: (context, candidates, _) => AnimatedContainer(
                          duration: stateDuration(motion(context, 150)),
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: candidates.isNotEmpty ? colors.accentWash : null,
                            border: Border.all(color: candidates.isNotEmpty ? colors.accent : Colors.transparent),
                            borderRadius: AppStyle.of(context).radius(8),
                          ),
                          child: SingleChildScrollView(
                            child: Wrap(spacing: 8, runSpacing: 8, children: [
                              // (A macro's button is offered while there is such a macro.)
                              for (final item in layout.palette)
                                if (item.macro == null || item.macro! < MacrosScope.of(context).length) _Tile(item),
                            ]),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 28),
                    SizedBox(width: 260, child: _MenuList(layout: layout, onLayout: onLayout)),
                  ]),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  OutlinedButton(
                    onPressed: layout.isStandard ? null : () => onLayout(ToolbarLayout.standard(layout.kind)),
                    child: Text('Restore Defaults'.tr),
                  ),
                  const Spacer(),
                  FilledButton(onPressed: onDone, child: Text('Done'.tr)),
                ]),
              ]),
            ),
          ),
        );
}

/// An item to add: its icon over its name, dragged from here.
class _Tile extends StatefulWidget {
  const _Tile(this.item);
  final BarItem item;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors, item = widget.item;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Draggable<BarDrag>(
      data: (item: item, from: null),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: BarItemChip(item),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Container(
          key: ValueKey('add ${item.name}'),
          width: 112,
          height: 72,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: _hovered ? (dark ? Colors.white : Colors.black).withValues(alpha: dark ? 0.08 : 0.04) : null,
            border: Border.all(color: colors.line),
            borderRadius: AppStyle.of(context).radius(8),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconTheme.merge(data: IconThemeData(color: colors.text), child: BarItemIcon(item, size: 20)),
            const SizedBox(height: 7),
            Text(barItemTitle(context, item),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, height: 1.15, color: colors.text)),
          ]),
        ),
      ),
    );
  }
}

/// What the menu at the bar's end holds, top to bottom: each dragged to another place in it,
/// onto the bar or off; one dropped here goes where the mark is.
class _MenuList extends StatefulWidget {
  const _MenuList({required this.layout, required this.onLayout});
  final ToolbarLayout layout;
  final ValueChanged<ToolbarLayout> onLayout;

  @override
  State<_MenuList> createState() => _MenuListState();
}

class _MenuListState extends State<_MenuList> {
  static const _row = 30.0;
  final _rows = GlobalKey();

  /// While an item is dragged over the list: the place it would go.
  int? _insertAt;

  /// The menu's items shown, by their place in it: not one left out this run ([BarItem.leftOut]),
  /// which stays where it is for when it is back.
  List<int> get _shown => [for (final (i, item) in widget.layout.menu.indexed) if (!item.leftOut) i];

  /// The row [global] is at, among those shown.
  int _placeAt(Offset global) {
    final box = _rows.currentContext!.findRenderObject()! as RenderBox;
    return (box.globalToLocal(global).dy / _row).round().clamp(0, _shown.length);
  }

  /// Row [place] among those shown, as a place in the menu.
  int _indexOf(int place) {
    final shown = _shown;
    return place < shown.length ? shown[place] : widget.layout.menu.length;
  }

  void _over(int? place) {
    if (place != _insertAt) setState(() => _insertAt = place);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors, menu = widget.layout.menu, shown = _shown;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Overflow Menu'.tr, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colors.textMuted)),
      const SizedBox(height: 8),
      Flexible(
        child: DragTarget<BarDrag>(
          // A menu has no room to share out.
          onWillAcceptWithDetails: (details) => details.data.item != BarItem.space,
          onMove: (details) => _over(details.data.item == BarItem.space ? null : _placeAt(details.offset)),
          onLeave: (_) => _over(null),
          onAcceptWithDetails: (details) {
            final at = _indexOf(_placeAt(details.offset));
            _over(null);
            widget.onLayout(widget.layout.moved(details.data.item, from: details.data.from, to: (area: BarArea.menu, index: at)));
          },
          builder: (context, _, _) => Container(
            key: const ValueKey('overflow menu'),
            constraints: const BoxConstraints(minHeight: _row * 6 + 10),
            padding: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(
              color: colors.chrome,
              border: Border.all(color: _insertAt == null ? colors.line : colors.accent),
              borderRadius: AppStyle.of(context).radius(8),
            ),
            child: SingleChildScrollView(
              child: Stack(children: [
                Column(key: _rows, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final i in shown) _MenuRow(item: menu[i], index: i, height: _row),
                  if (shown.isEmpty)
                    SizedBox(
                      height: _row * 6,
                      child: Center(child: Text('Drag items here'.tr, style: TextStyle(fontSize: 12, color: colors.textMuted))),
                    ),
                ]),
                if (_insertAt case final at? when shown.isNotEmpty)
                  Positioned(left: 8, right: 8, top: (at * _row - 1).clamp(0, shown.length * _row - 2), height: 2, child: ColoredBox(color: colors.accent)),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.item, required this.index, required this.height});
  final BarItem item;
  final int index;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final row = SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: item == BarItem.divider
            ? Center(child: Container(height: 1, color: colors.line))
            : Row(children: [
                IconTheme.merge(data: IconThemeData(color: colors.text), child: BarItemIcon(item, size: 16)),
                const SizedBox(width: 8),
                Expanded(child: Text(barItemTitle(context, item), overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: colors.text))),
              ]),
      ),
    );
    return Draggable<BarDrag>(
      data: (item: item, from: (area: BarArea.menu, index: index)),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: BarItemChip(item),
      childWhenDragging: Opacity(opacity: 0.25, child: row),
      // The whole row is its handle, the room beside its name too.
      child: MouseRegion(cursor: SystemMouseCursors.grab, child: ColoredBox(color: Colors.transparent, child: row)),
    );
  }
}
