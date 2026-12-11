import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// An accent colour (Settings ▸ Appearance): one of the swatches, [values], or one of the user's
/// own ([AccentColor.custom]), from which each style works out the shades it needs.
@immutable
class AccentColor {
  const AccentColor._(this.name, this.label, this.color, this.strong, this.skyHue);

  /// [color] as the user chose it: its strong shade and its flat 晴空 colour worked out from it.
  factory AccentColor.custom(Color color) {
    color = color.withValues(alpha: 1);
    final hsl = HSLColor.fromColor(color);
    Color at(double lightness) => hsl.withLightness(lightness.clamp(0, 1)).toColor();
    return AccentColor._('custom', 'Custom', color, at(math.min(hsl.lightness - 0.1, 0.5)), SkyHue.of(color));
  }

  // Sky's shades are 晴空's colours: the one it names, its deep shade and its soft one; Cyan, which
  // 晴空 hasn't, is its neighbours mixed (薄荷 and 空), as it paints an overlap.
  static const sky = AccentColor._('sky', 'Sky', Color(0xFF4DA8F0), Color(0xFF1F8AE0),
      SkyHue(Color(0xFF4FC3F7), Color(0xFF1E9AD6), Color(0xFFDDF3FF))); // 空
  static const indigo = AccentColor._('indigo', 'Indigo', Color(0xFF6D7BEA), Color(0xFF4454D6),
      SkyHue(Color(0xFF7FA6FF), Color(0xFF4A6FD8), Color(0xFFE5EDFF))); // periwinkle
  static const cyan = AccentColor._('cyan', 'Cyan', Color(0xFF3BB8D6), Color(0xFF168FAD),
      SkyHue(Color(0xFF57D4DE), Color(0xFF1A9CA8), Color(0xFFDCF6F8)));
  static const teal = AccentColor._('teal', 'Teal', Color(0xFF2BB3A3), Color(0xFF12897C),
      SkyHue(Color(0xFF5EE6C4), Color(0xFF25B58E), Color(0xFFDCFAF1))); // 薄荷
  static const green = AccentColor._('green', 'Green', Color(0xFF5CBF6A), Color(0xFF2F9441),
      SkyHue(Color(0xFF6FE39A), Color(0xFF28A860), Color(0xFFDFF8E8)));
  static const violet = AccentColor._('violet', 'Violet', Color(0xFFA078E3), Color(0xFF7C4DCF),
      SkyHue(Color(0xFFA99BFF), Color(0xFF7C6BE6), Color(0xFFECE8FF))); // 藤
  static const rose = AccentColor._('rose', 'Rose', Color(0xFFEC7393), Color(0xFFD1456A),
      SkyHue(Color(0xFFFF6FA8), Color(0xFFD4447F), Color(0xFFFFE1EE))); // 桜
  static const amber = AccentColor._('amber', 'Amber', Color(0xFFF2A83E), Color(0xFFC77D12),
      SkyHue(Color(0xFFFFB43D), Color(0xFFD98A0B), Color(0xFFFFF0D6)));
  static const sand = AccentColor._('sand', 'Sand', Color(0xFFB09A86), Color(0xFF85705D),
      SkyHue(Color(0xFFE2C49B), Color(0xFFA9824E), Color(0xFFF7EEE1)));
  static const graphite = AccentColor._('graphite', 'Graphite', Color(0xFF8A94A1), Color(0xFF59636F),
      SkyHue(Color(0xFFB9BFFA), Color(0xFF5F66C4), Color(0xFFEEF0FF))); // 晴空's own greys, its values 3, 6 and 1

  /// The swatches, in the order shown.
  static const values = [sky, indigo, cyan, teal, green, violet, rose, amber, sand, graphite];

  /// The swatch saved as [name]; null for another name (a custom one is saved as its colour).
  static AccentColor? named(String? name) => values.where((a) => a.name == name).firstOrNull;

  /// What it is saved as: a swatch's name, or "custom".
  final String name;
  final String label;
  final Color color;

  /// The darker shade for lines and selected things on a light background.
  final Color strong;

  /// The 晴空 colour that stands in for it in [UiStyle.sky].
  final SkyHue skyHue;

  bool get isCustom => name == 'custom';

  @override
  bool operator ==(Object other) => other is AccentColor && other.name == name && other.color == color;

  @override
  int get hashCode => Object.hash(name, color);
}

/// How the controls look (Settings ▸ Appearance ▸ Style), the same on every platform.
enum UiStyle {
  /// Quiet desktop controls: soft corners, a small switch, no ripples.
  refined('Refined'),

  /// After the 晴空 design system: paper and ink, hairlines for structure, square corners, no
  /// shadows, the accent a flat colour; Jost, and small capital labels in JetBrains Mono.
  sky('Sky');

  const UiStyle(this.label);
  final String label;

  /// The style saved as [name]; Classic, which is gone, is Refined, and Carbon, which Sky took
  /// the place of, is Sky.
  static UiStyle? named(String? name) => switch (name) {
        'classic' => refined,
        'carbon' => sky,
        _ => values.asNameMap()[name],
      };
}

/// How big the interface's text is (Settings ▸ Appearance ▸ Text size): the score's is its own.
enum TextSize {
  small('Small', 0.9),
  medium('Medium', 1),
  large('Large', 1.15);

  const TextSize(this.label, this.scale);
  final String label;
  final double scale;
}

/// How tightly the interface is set (Settings ▸ Appearance ▸ Density): toolbars, their controls,
/// rows and menus; a dialog's fields stay as they are.
enum UiDensity {
  compact('Compact'),
  standard('Standard'),
  roomy('Roomy');

  const UiDensity(this.label);
  final String label;
}

/// A [UiStyle]'s measures and motion, which the app's widgets read rather than asking which
/// style it is: corners, control sizes, menu rows, how long things take. Read it with
/// [AppStyle.of]; a theme without one (a bare [MaterialApp]'s) is [refined].
@immutable
class AppStyle extends ThemeExtension<AppStyle> {
  const AppStyle._({
    required this.style,
    this.density = UiDensity.standard,
    this.still = false,
    required this.rounded,
    required this.control,
    required this.toolbar,
    required this.panelBar,
    required this.field,
    required this.fieldInset,
    required this.row,
    required this.menuRow,
    required this.menuInset,
    required this.menuOpen,
    required this.menuClose,
    required this.curve,
    required this.enterCurve,
    required this.exitCurve,
  });

  static const refined = AppStyle._(
    style: UiStyle.refined,
    rounded: true,
    control: 28,
    toolbar: 38,
    panelBar: 36,
    field: 36,
    fieldInset: 10,
    row: 34,
    menuRow: 22,
    menuInset: 8,
    menuOpen: Duration(milliseconds: 190),
    menuClose: Duration(milliseconds: 120),
    curve: Curves.easeOutCubic,
    enterCurve: Curves.easeOutCubic,
    exitCurve: Curves.easeIn,
  );

  /// Square, a little roomier than [refined] (32 px controls in 40 px bars, 24 px menu rows), as
  /// 晴空's hairline frames want room inside them. It moves as Curator does, where 晴空 keeps still:
  /// as long as [refined], a change in place smoothstepped, nothing overshooting.
  static const sky = AppStyle._(
    style: UiStyle.sky,
    rounded: false,
    control: 32,
    toolbar: 40,
    panelBar: 40,
    field: 36,
    fieldInset: 12,
    row: 32,
    menuRow: 24,
    menuInset: 12,
    menuOpen: Duration(milliseconds: 150),
    menuClose: Duration(milliseconds: 100),
    curve: Cubic(0.45, 0, 0.55, 1),
    enterCurve: Curves.easeOutCubic,
    exitCurve: Curves.easeIn,
  );

  factory AppStyle.of(BuildContext context) => Theme.of(context).extension<AppStyle>() ?? refined;

  static AppStyle forStyle(UiStyle style, {UiDensity density = UiDensity.standard, bool still = false}) =>
      switch (style) { UiStyle.refined => refined, UiStyle.sky => sky }.at(density, still: still);

  /// This style at [density]: controls and toolbars 4 px smaller or bigger, rows and menus 2 (more
  /// crowds the toolbars' icons). Sky's menu rows no shorter than 24 px: text in a hairline frame.
  /// [still]: with no motion (Settings ▸ Appearance ▸ Reduce motion).
  AppStyle at(UiDensity density, {bool still = false}) {
    if (density == this.density && still == this.still) return this;
    final step = 4.0 * (density.index - this.density.index);
    return AppStyle._(
      style: style,
      density: density,
      still: still,
      rounded: rounded,
      control: control + step,
      toolbar: toolbar + step,
      panelBar: panelBar + step,
      field: field,
      fieldInset: fieldInset,
      row: row + step / 2,
      menuRow: math.max(rounded ? 20 : 24, menuRow + step / 2),
      menuInset: menuInset,
      menuOpen: still ? Duration.zero : menuOpen,
      menuClose: still ? Duration.zero : menuClose,
      curve: curve,
      enterCurve: enterCurve,
      exitCurve: exitCurve,
    );
  }

  final UiStyle style;
  final UiDensity density;

  /// Whether the interface keeps still: every [duration] none (the score still moves).
  final bool still;

  /// [duration], or none while the interface keeps [still]: for motion not given as Material's.
  Duration moving(Duration duration) => still ? Duration.zero : duration;
  bool get isSky => style == UiStyle.sky;

  /// Whether corners are rounded: Sky's are square (but a circle's: a radio, a switch's knob).
  final bool rounded;

  /// A toolbar's buttons and fields, square.
  final double control;

  /// The editor's toolbar, and the bottom panel's bar.
  final double toolbar, panelBar;

  /// A dialog's field, and how far its text is in from the field's edge (the same in a text
  /// field and a select, so what is typed and what is chosen start at one place).
  final double field, fieldInset;

  /// A dialog's row (a check row; a list in a dialog is this many rows tall).
  final double row;

  /// A menu's row, and how far its text is in.
  final double menuRow, menuInset;
  final Duration menuOpen, menuClose;

  /// Motion: a change in place, something coming in, something going.
  final Curve curve, enterCurve, exitCurve;

  /// [radius] px of rounding as [refined] has it, here.
  double corner(double radius) => rounded ? radius : 0;
  BorderRadius radius(double radius) => BorderRadius.circular(corner(radius));

  /// [ms] of Material's motion, as the app has it: about three quarters as long.
  Duration duration(int ms) => still ? Duration.zero : Duration(milliseconds: (ms * 0.775).round());

  @override
  AppStyle copyWith() => this;

  @override
  AppStyle lerp(AppStyle? other, double t) => t < 0.5 || other == null ? this : other;
}

/// The flat colour that stands in for an [AccentColor] in [UiStyle.sky], as 晴空 paints with one:
/// [fill] a flat block (ink, never white, reads on it), [deep] its shade for a line or a mark on
/// paper, [soft] the tint a hover or a choice lays on paper.
@immutable
class SkyHue {
  const SkyHue(this.fill, this.deep, this.soft);

  /// [color] made one of 晴空's: as light and as bright as its colours are (a grey stays grey).
  factory SkyHue.of(Color color) {
    final hsl = HSLColor.fromColor(color);
    final saturation = hsl.saturation < 0.12 ? hsl.saturation : math.max(hsl.saturation, 0.75);
    Color at(double lightness, [double s = 1]) =>
        hsl.withSaturation((saturation * s).clamp(0, 1)).withLightness(lightness).toColor();
    return SkyHue(at(hsl.lightness.clamp(0.6, 0.78)), at(0.42, 0.9), at(0.93, 0.9));
  }

  final Color fill, deep, soft;

  /// The tint a hover lays on [ground] in the dark: the colour, faint.
  Color nightSoft(Color ground) => Color.lerp(ground, fill, 0.2)!;
}

/// 晴空's colours, as [UiStyle.sky] and its tokens draw on them.
abstract final class Qingkong {
  static const paper = Color(0xFFF8FAFF); // the ground: every page, panel and dialog
  static const white = Color(0xFFFFFFFF); // a field, and text on ink
  static const ink = Color(0xFF1A1F5C); // text, structure lines, the default button, a choice
  static const mute = Color(0xFF565B8C); // secondary text
  static const rule = Color(0xFFC9CDE6); // the line between rows
  static const grid = Color(0xFFDDE1F4); // a grid's lines
  static const hover = Color(0xFFB3123E); // a link under the pointer, an error
  static const coral = Color(0xFFFF5566); // attention: the playhead's wedge, recording
  static const lemon = Color(0xFFFFD93D); // the default button's label under the pointer
  static const value1 = Color(0xFFEEF0FF);
  static const value2 = Color(0xFFD6DAFF);
  static const value8 = Color(0xFF30367F);

  // The dark, which 晴空 hasn't: the work area black (as every style's dark is), the panels a
  // deep night of the ink, text in its lightest value; lines the ink's middle values.
  static const black = Color(0xFF000000);
  static const night = Color(0xFF080A1E); // toolbars, panels, dialogs, menus
  static const nightRaised = Color(0xFF0E1130); // a field, a well
  static const nightRule = Color(0xFF242960);
  static const nightGrid = Color(0xFF12153A);
  static const nightLine = Color(0xFF5A60A8); // structure lines
  static const nightText = Color(0xFFEEF0FF);
  static const nightMute = Color(0xFFA3A8D6);
  static const nightError = Color(0xFFFF7A8A);
}

/// [UiStyle.sky]'s tokens beyond the shared [AppColors], by what each is for. Read them with
/// [SkyColors.maybeOf] in a Sky theme.
///
/// One ground for every panel ([layer01]: a toolbar, a dialog, a menu, all paper), lines dividing
/// them, as 晴空 parts a page with lines, never with cards; a field on it white.
@immutable
class SkyColors extends ThemeExtension<SkyColors> {
  const SkyColors._({
    required this.layer01,
    required this.layerHover,
    required this.field,
    required this.fieldHover,
    required this.borderSubtle,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textPlaceholder,
    required this.textDisabled,
    required this.textInverse,
    required this.selectedInverse,
    required this.backgroundActive,
    required this.focus,
    required this.focusInset,
    required this.primary,
    required this.primaryActive,
    required this.onPrimary,
    required this.onPrimaryHover,
    required this.buttonDisabled,
    required this.onColorDisabled,
    required this.link,
    required this.linkHover,
    required this.error,
    required this.toggleOn,
    required this.overlay,
  });

  factory SkyColors.of(AccentColor accent, Brightness brightness) {
    final h = accent.skyHue;
    if (brightness == Brightness.light) {
      return SkyColors._(
        layer01: Qingkong.paper,
        layerHover: h.soft,
        field: Qingkong.white,
        fieldHover: h.soft,
        borderSubtle: Qingkong.rule,
        borderStrong: Qingkong.ink,
        textPrimary: Qingkong.ink,
        textSecondary: Qingkong.mute,
        textPlaceholder: const Color(0xFF8F93BA),
        textDisabled: Qingkong.ink.withValues(alpha: 0.32),
        textInverse: Qingkong.white,
        selectedInverse: Qingkong.ink,
        backgroundActive: Color.lerp(h.soft, h.fill, 0.45)!,
        focus: Qingkong.ink,
        focusInset: Qingkong.white,
        primary: Qingkong.ink,
        primaryActive: Qingkong.value8,
        onPrimary: Qingkong.white,
        onPrimaryHover: Qingkong.lemon,
        buttonDisabled: Qingkong.grid,
        onColorDisabled: const Color(0xFF8F93BA),
        link: Qingkong.ink,
        linkHover: Qingkong.hover,
        error: Qingkong.hover,
        toggleOn: h.fill,
        overlay: Qingkong.ink.withValues(alpha: 0.4),
      );
    }
    return SkyColors._(
      layer01: Qingkong.night,
      layerHover: h.nightSoft(Qingkong.night),
      field: Qingkong.nightRaised,
      fieldHover: h.nightSoft(Qingkong.nightRaised),
      borderSubtle: Qingkong.nightRule,
      borderStrong: Qingkong.nightLine,
      textPrimary: Qingkong.nightText,
      textSecondary: Qingkong.nightMute,
      textPlaceholder: const Color(0xFF6A6F9E),
      textDisabled: Qingkong.nightText.withValues(alpha: 0.32),
      textInverse: Qingkong.ink,
      selectedInverse: Qingkong.nightText,
      backgroundActive: Color.lerp(Qingkong.night, h.fill, 0.38)!,
      focus: Qingkong.nightText,
      focusInset: Qingkong.black,
      // The default button the other way round: light paper, its label ink; under the pointer
      // lemon, as the light's label turns.
      primary: Qingkong.nightText,
      primaryActive: Qingkong.value2,
      onPrimary: Qingkong.ink,
      onPrimaryHover: Qingkong.ink,
      buttonDisabled: Qingkong.nightRule,
      onColorDisabled: const Color(0xFF6A6F9E),
      link: Qingkong.nightText,
      linkHover: Qingkong.nightError,
      error: Qingkong.nightError,
      toggleOn: h.fill,
      overlay: Qingkong.black.withValues(alpha: 0.65),
    );
  }

  /// The theme's; null outside a Sky theme.
  static SkyColors? maybeOf(BuildContext context) => Theme.of(context).extension<SkyColors>();

  /// The panels' ground, a row's under the pointer (the accent's tint), a field's.
  final Color layer01, layerHover, field, fieldHover;

  /// The line between rows ([Qingkong.rule]), and a structure line: an edge, a frame ([Qingkong.ink]).
  final Color borderSubtle, borderStrong;
  final Color textPrimary, textSecondary, textPlaceholder, textDisabled;

  /// What is chosen, and its label: ink, white on it (in the dark the other way round).
  final Color selectedInverse, textInverse;

  /// Held down: the accent's tint, stronger.
  final Color backgroundActive;
  final Color focus, focusInset;

  /// The default button: ink, its label white, lemon under the pointer.
  final Color primary, primaryActive, onPrimary, onPrimaryHover;
  final Color buttonDisabled, onColorDisabled;
  final Color link, linkHover, error;

  /// A switch's track while on: the accent, flat.
  final Color toggleOn;
  final Color overlay;

  /// Text on a flat colour (the accent's, coral): ink, in the dark too.
  Color get onColor => Qingkong.ink;

  /// 晴空's label (a field's name, a menu's heading, a group's): JetBrains Mono (Regular, the one
  /// bundled, whatever is around it), set as capitals and spaced (give the text upper case:
  /// [skyLabel]), in [textSecondary].
  TextStyle get label => TextStyle(
      fontFamily: AppColors.skyMono, fontSize: 11, fontWeight: FontWeight.w400, height: 16 / 11, letterSpacing: 0.88, color: textSecondary);

  @override
  SkyColors copyWith() => this;

  @override
  SkyColors lerp(SkyColors? other, double t) => t < 0.5 || other == null ? this : other;
}

/// [text] as a [SkyColors.label] sets it: in capitals.
String skyLabel(String text) => text.toUpperCase();

/// Sky's focus: a 2 px ring of ink and inside it 1 px of white, so it shows on an ink button too.
/// A square [OutlinedBorder] a button's shape takes while focused.
class SkyFocusBorder extends RoundedRectangleBorder {
  const SkyFocusBorder({required this.focus, required this.inset});
  final Color focus, inset;

  /// Itself: a button lays its side over the shape it is given (`copyWith(side:)`), which as a
  /// [RoundedRectangleBorder] would be a plain square, the ring gone. Focused, an outlined button's
  /// edge is the ring.
  @override
  SkyFocusBorder copyWith({BorderSide? side, BorderRadiusGeometry? borderRadius}) => this;

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => this;

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas.drawRect(rect.deflate(1), Paint()..color = focus..style = PaintingStyle.stroke..strokeWidth = 2);
    canvas.drawRect(rect.deflate(2.5), Paint()..color = inset..style = PaintingStyle.stroke..strokeWidth = 1);
  }
}

/// Sky's field border: a square frame all round the field, [borderSide] wide, drawn inside it. An
/// outline to the [InputDecorator], so the text sits at one place whichever width it is.
class SkyFieldBorder extends OutlineInputBorder {
  const SkyFieldBorder({required super.borderSide}) : super(borderRadius: BorderRadius.zero, gapPadding: 0);

  @override
  SkyFieldBorder copyWith({BorderSide? borderSide, BorderRadius? borderRadius, double? gapPadding}) =>
      SkyFieldBorder(borderSide: borderSide ?? this.borderSide);

  @override
  SkyFieldBorder scale(double t) => SkyFieldBorder(borderSide: borderSide.scale(t));

  // A frame changes at once, as a hairline does.
  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => this;

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b;

  @override
  void paint(Canvas canvas, Rect rect,
      {double? gapStart, double gapExtent = 0.0, double gapPercentage = 0.0, TextDirection? textDirection}) {
    final w = borderSide.width;
    canvas.drawRect(rect.deflate(w / 2), Paint()..color = borderSide.color..strokeWidth = w..style = PaintingStyle.stroke);
  }

  @override
  bool operator ==(Object other) => other is SkyFieldBorder && other.borderSide == borderSide;

  @override
  int get hashCode => borderSide.hashCode;
}

/// The score's "digital paper" and its ink, alike in every style: black on white, or in the dark
/// light ink on dark paper (the engraving is recoloured as it is drawn, see ScoreRenderer).
/// Video export draws on these.
abstract final class ScorePaper {
  static Color paper(Brightness brightness) =>
      brightness == Brightness.light ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  static Color ink(Brightness brightness) =>
      brightness == Brightness.light ? const Color(0xFF14171A) : const Color(0xFFE3E4E0);
}

/// [UiStyle.refined]'s greys, defined up front so every grey it draws is one of these: a cool
/// scale (a little blue, more saturated toward its ends so the light and dark shades don't wash
/// out), 50 the faintest tint off white and 900 the darkest text; and the dark theme's own,
/// [dark50] its raised surfaces down to [dark900] its text.
abstract final class RefinedGreys {
  static const g50 = Color(0xFFF9FAFB);
  static const g100 = Color(0xFFF3F4F6);
  static const g200 = Color(0xFFE5E7EB);
  static const g300 = Color(0xFFD1D5DB);
  static const g400 = Color(0xFF9CA3AF);
  static const g500 = Color(0xFF6B7280);
  static const g600 = Color(0xFF4B5563);
  static const g700 = Color(0xFF374151);
  static const g800 = Color(0xFF1F2937);
  static const g900 = Color(0xFF111827);

  // Dark, OLED-dark: the window black, raised things a step lighter, hairlines doing the
  // separating, text near white.
  static const dark950 = Color(0xFF000000); // the window
  static const dark900 = Color(0xFF0B0B0D); // washes, stripes
  static const dark850 = Color(0xFF0E0F11); // toolbars, sidebars
  static const dark800 = Color(0xFF16171A); // dialogs, menus
  static const dark700 = Color(0xFF24262A); // hairlines
  static const dark600 = Color(0xFF3B3E44); // outlines
  static const dark500 = Color(0xFF63666E);
  static const dark400 = Color(0xFF9A9EA7); // secondary text
  static const dark100 = Color(0xFFE7E8EB); // text
}

/// The app's palette: a clean surface with one accent colour, in a light and a dark variant.
/// Read it with `context.colors`; painters receive it from the widget that builds them.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.accent,
    required this.accentStrong,
    required this.accentSoft,
    required this.accentWash,
    required this.surface,
    required this.line,
    required this.grid,
    required this.activity,
    required this.text,
    required this.textMuted,
    required this.erase,
    required this.recording,
    required this.recordingWash,
    required this.waveform,
    required this.onset,
    required this.scorePaper,
    required this.scoreInk,
    required this.chrome,
    required this.well,
    required this.playhead,
    this._fill,
    this.font,
  });

  /// The palette for [style].
  factory AppColors.of(AccentColor accent, Brightness brightness, [UiStyle style = UiStyle.refined]) =>
      switch (style) {
        UiStyle.refined => AppColors._refinedOf(accent, brightness),
        UiStyle.sky => AppColors._skyOf(accent, brightness),
      };

  /// [UiStyle.sky]'s palette, 晴空's: paper under everything (the work area and the panels alike,
  /// lines dividing them), ink for text, the accent its flat colour ([SkyHue]); the playhead coral,
  /// the one thing to watch. In the dark, which 晴空 hasn't, a black work area under night panels.
  factory AppColors._skyOf(AccentColor accent, Brightness brightness) {
    final h = accent.skyHue;
    if (brightness == Brightness.light) {
      const surface = Qingkong.paper;
      return AppColors(
        accent: h.fill,
        accentStrong: h.deep,
        accentSoft: h.soft,
        accentWash: Qingkong.value1,
        fill: Qingkong.ink,
        surface: surface,
        chrome: surface,
        well: Qingkong.value1,
        line: Qingkong.rule,
        grid: Qingkong.grid,
        activity: Qingkong.value2,
        text: Qingkong.ink,
        textMuted: Qingkong.mute,
        erase: Qingkong.hover,
        recording: Qingkong.coral,
        recordingWash: const Color(0xFFFFE6E9),
        waveform: Color.lerp(h.fill, h.deep, 0.3)!,
        onset: const Color(0xFF8F93BA),
        playhead: Qingkong.coral,
        font: AppColors.skyFont,
        scorePaper: ScorePaper.paper(brightness),
        scoreInk: ScorePaper.ink(brightness),
      );
    }
    return AppColors(
      accent: h.fill,
      accentStrong: Color.lerp(h.fill, Colors.white, 0.25)!,
      accentSoft: h.nightSoft(Qingkong.black),
      accentWash: const Color(0xFF05061A),
      fill: Qingkong.nightText,
      surface: Qingkong.black,
      chrome: Qingkong.night,
      well: Qingkong.nightRaised,
      line: Qingkong.nightRule,
      grid: Qingkong.nightGrid,
      activity: const Color(0xFF2E3470),
      text: Qingkong.nightText,
      textMuted: Qingkong.nightMute,
      erase: Qingkong.nightError,
      recording: Qingkong.coral,
      recordingWash: const Color(0xFF2A0A12),
      waveform: Color.lerp(Qingkong.black, h.fill, 0.75)!,
      onset: const Color(0xFF4A4F80),
      playhead: Qingkong.coral,
      font: AppColors.skyFont,
      scorePaper: ScorePaper.paper(brightness),
      scoreInk: ScorePaper.ink(brightness),
    );
  }

  /// [UiStyle.refined]'s palette, every grey one of [RefinedGreys] (the accent mixed into none
  /// of them, as Material's would): text in the darkest, secondary text two steps lighter, a
  /// [chrome] tone for toolbars and sidebars around the white (or dark) work area. The accent is
  /// left for what is selected or on.
  factory AppColors._refinedOf(AccentColor accent, Brightness brightness) {
    final a = accent.color;
    Color mix(Color base, double t) => Color.lerp(base, a, t)!;
    if (brightness == Brightness.light) {
      const surface = Color(0xFFFFFFFF);
      return AppColors(
        accent: a,
        accentStrong: accent.strong,
        accentSoft: mix(surface, 0.2),
        // The faintest tints: the chrome and the lane stripes a step off white, hairlines doing
        // the separating.
        accentWash: RefinedGreys.g50,
        surface: surface,
        chrome: RefinedGreys.g50,
        well: RefinedGreys.g100,
        line: RefinedGreys.g200,
        grid: RefinedGreys.g100,
        activity: RefinedGreys.g300,
        text: RefinedGreys.g900,
        textMuted: RefinedGreys.g500,
        erase: const Color(0xFFD9534F),
        recording: const Color(0xFFC62828),
        recordingWash: const Color(0xFFFFF4F3),
        waveform: mix(surface, 0.62),
        onset: RefinedGreys.g400,
        playhead: accent.strong,
        scorePaper: ScorePaper.paper(brightness),
        scoreInk: ScorePaper.ink(brightness),
      );
    }
    const surface = RefinedGreys.dark950;
    return AppColors(
      accent: a,
      accentStrong: Color.lerp(a, Colors.white, 0.28)!,
      accentSoft: mix(surface, 0.3),
      accentWash: RefinedGreys.dark900,
      well: RefinedGreys.dark900,
      surface: surface,
      chrome: RefinedGreys.dark850,
      line: RefinedGreys.dark700,
      grid: RefinedGreys.dark900,
      activity: RefinedGreys.dark600,
      text: RefinedGreys.dark100,
      textMuted: RefinedGreys.dark400,
      erase: const Color(0xFFEF6B66),
      recording: const Color(0xFFFF6B63),
      recordingWash: const Color(0xFF241414),
      waveform: mix(surface, 0.7),
      onset: RefinedGreys.dark500,
      playhead: Color.lerp(a, Colors.white, 0.28)!,
      scorePaper: ScorePaper.paper(brightness),
      scoreInk: ScorePaper.ink(brightness),
    );
  }

  final Color accent;
  final Color accentStrong;
  final Color accentSoft;
  final Color accentWash;
  final Color surface;
  final Color line;
  final Color grid;
  final Color activity;
  final Color text;
  final Color textMuted;
  final Color erase;

  /// Tap mode: the record button and the anchor lane while armed.
  final Color recording;
  final Color recordingWash;
  final Color waveform;
  final Color onset;

  /// The score preview's "digital paper" and its ink: black on white, or in the dark theme
  /// light ink on dark paper (the engraving is recoloured as it is drawn, see ScoreRenderer).
  final Color scorePaper;
  final Color scoreInk;

  /// Behind toolbars and sidebars: a step off [surface].
  final Color chrome;

  /// The recess of a segmented control, the chosen segment raised out of it.
  final Color well;

  /// The playhead: the accent's strong shade, or Sky's coral, 晴空's colour for what to watch.
  final Color playhead;

  /// The style's typeface where it isn't the platform's (Sky's Jost). A [Text] has it from the
  /// theme; a [TextStyle] that stands in for the theme's instead takes it through [typeface].
  final String? font;

  /// [style] in [font]: for text a painter lays out (a ruler's numbers, a lane's labels), which
  /// inherits nothing, and a style that replaces the theme's (a button's `textStyle`).
  TextStyle typeface(TextStyle style) => inFont(style, font);

  /// [style] in [font] (Sky's, with what stands in for a glyph it lacks); as it is for none.
  static TextStyle inFont(TextStyle style, String? font) =>
      font == null ? style : style.copyWith(fontFamily: font, fontFamilyFallback: skyFontFallback);

  /// A solid accent for white to read on (the default button, a selected sidebar row): the
  /// style's own (Sky's ink), or the strong shade darkened where it is light
  /// (amber, and every accent's dark-theme shade).
  Color get accentFill {
    if (_fill case final fill?) return fill;
    final hsl = HSLColor.fromColor(accentStrong);
    return hsl.withLightness(hsl.lightness.clamp(0, 0.42)).toColor();
  }

  final Color? _fill;

  /// The accent's strong shade taken toward black (or in the dark, white) until it reads on
  /// [tint] at 4.5:1: a chosen thing's label on [accentSoft], as some accents' shades don't.
  Color accentOn(Color tint, {required bool dark}) {
    double contrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    var on = accentStrong;
    for (var t = 0.05; contrast(on, tint) < 4.5 && t <= 1; t += 0.05) {
      on = Color.lerp(accentStrong, dark ? Colors.white : Colors.black, t)!;
    }
    return on;
  }

  static ThemeData theme({
    AccentColor accent = AccentColor.sky,
    Brightness brightness = Brightness.light,
    UiStyle style = UiStyle.refined,
    UiDensity density = UiDensity.standard,
    bool still = false,
    String? fontFamily,
    List<String>? fontFamilyFallback,
  }) {
    final c = AppColors.of(accent, brightness, style);
    final measures = AppStyle.forStyle(style, density: density, still: still);
    final dark = brightness == Brightness.dark;
    final sky = style == UiStyle.sky ? SkyColors.of(accent, brightness) : null;
    // Material's theme, in the style's palette, under the style's own: what it doesn't set.
    final scheme = ColorScheme.fromSeed(seedColor: accent.color, brightness: brightness).copyWith(
      primary: dark ? c.accent : c.accentStrong,
      surface: c.surface,
      onSurface: c.text,
      onSurfaceVariant: c.textMuted,
      surfaceContainerLowest: c.surface,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.accentWash,
      surfaceContainerHigh: dark ? RefinedGreys.dark800 : c.surface,
      surfaceContainerHighest: dark ? RefinedGreys.dark700 : c.accentWash,
      secondaryContainer: c.accentSoft,
      onSecondaryContainer: c.text,
      outline: dark ? RefinedGreys.dark600 : const Color(0xFFBFC8D2),
      outlineVariant: c.line,
    );
    final theme = ThemeData(
      colorScheme: scheme,
      brightness: brightness,
      fontFamily: fontFamily ?? (sky == null ? null : skyFont),
      fontFamilyFallback: fontFamilyFallback ?? (sky == null ? null : skyFontFallback),
      scaffoldBackgroundColor: c.surface,
      canvasColor: c.surface,
      dividerColor: c.line,
      visualDensity: VisualDensity.compact,
      extensions: [c, measures, ?sky],
      splashFactory: InkSparkle.splashFactory,
      dividerTheme: DividerThemeData(color: c.line, space: 1, thickness: 1),
      sliderTheme: SliderThemeData(
        activeTrackColor: c.accent,
        inactiveTrackColor: c.line,
        thumbColor: dark ? c.accent : c.accentStrong,
        trackHeight: 3,
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7, elevation: 1, pressedElevation: 2),
        showValueIndicator: ShowValueIndicator.onDrag,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        textStyle: TextStyle(fontSize: 12, color: dark ? c.surface : Colors.white),
        decoration: BoxDecoration(
          color: dark ? const Color(0xFFE4E7EB) : const Color(0xE61B2733),
          borderRadius: BorderRadius.circular(6),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: c.text,
          disabledForegroundColor: c.textMuted.withValues(alpha: 0.4),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          side: WidgetStatePropertyAll(BorderSide(color: c.line)),
          backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accentSoft : null),
          foregroundColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.selected) ? c.accentStrong : c.textMuted),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark ? RefinedGreys.dark800 : c.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: dark ? RefinedGreys.dark800 : c.surface,
        surfaceTintColor: Colors.transparent,
        shape: _SteadyBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: c.line)),
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, width: 520),
    );
    return sky == null ? _refined(theme, c, measures, dark) : _sky(theme, c, measures, sky, dark);
  }

  /// Sky's typeface, Jost (bundled: Regular, Medium, Bold), and what stands in for a glyph it
  /// hasn't (the system's, after these, for a script it hasn't at all); its labels' JetBrains Mono.
  static const skyFont = 'Jost';
  static const skyFontFallback = ['Helvetica Neue', 'Arial'];
  static const skyMono = 'JetBrains Mono';

  /// [UiStyle.refined] over Material's: what a desktop app does, not a phone. A press
  /// shows as a tint, not a ripple, and a hover as a fainter one.
  static ThemeData _refined(ThemeData theme, AppColors c, AppStyle m, bool dark) {
    // Text styles as Theme.of gives them (merged with the typography's geometry, not
    // inherited): a button lerps its label from one style to the other when the style changes,
    // and two text styles lerp only when both inherit or neither does.
    final type = theme.typography.englishLike.merge(theme.textTheme);
    // Buttons: 28 px (the density's control), a 5 px corner, the label in a medium weight, as a desktop app's.
    const shape = WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(5))));
    final label = WidgetStatePropertyAll(
        type.labelLarge!.copyWith(fontSize: 13, fontWeight: FontWeight.w500, letterSpacing: 0));
    final size = WidgetStatePropertyAll(Size(64, m.control));
    const padding = WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12));
    const quick = Duration(milliseconds: 95);
    final button = ButtonStyle(
      shape: shape,
      textStyle: label,
      minimumSize: size,
      padding: padding,
      animationDuration: quick,
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    // The default action: white on the accent, darkened while pressed, as a desktop button is.
    final fill = c.accentFill;
    final filled = button.copyWith(
      backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
          ? c.textMuted.withValues(alpha: 0.18)
          : fill),
      foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textMuted.withValues(alpha: 0.6) : Colors.white),
      overlayColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.pressed)
          ? Colors.black.withValues(alpha: 0.14)
          : s.contains(WidgetState.hovered)
              ? Colors.white.withValues(alpha: 0.08)
              : null),
      // Raised a step off the page (its first elevation), a little more while hovered, pressed
      // flat into it; a disabled one lies flat.
      elevation: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) || s.contains(WidgetState.pressed)
          ? 0
          : s.contains(WidgetState.hovered)
              ? 2
              : 1),
      shadowColor: WidgetStatePropertyAll(Colors.black.withValues(alpha: dark ? 0.6 : 0.35)),
    );
    final outlined = button.copyWith(
      foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textMuted.withValues(alpha: 0.5) : c.text),
      side: WidgetStatePropertyAll(BorderSide(color: dark ? RefinedGreys.dark600 : RefinedGreys.g300)),
    );
    // A secondary action (Cancel, an inline action): plain text that a hover puts on a tint.
    final text = button.copyWith(
      foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? c.textMuted.withValues(alpha: 0.5) : c.text),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
    );
    final strong = dark ? c.accent : c.accentStrong;
    // Dialogs and menus: in the dark, a step lighter than the window, as raised things are.
    final raised = dark ? RefinedGreys.dark800 : c.surface;
    const fields = InputDecorationThemeData(
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(5))),
    );
    final menu = MenuStyle(
      backgroundColor: WidgetStatePropertyAll(raised),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(8),
      shadowColor: WidgetStatePropertyAll(Colors.black.withValues(alpha: dark ? 0.5 : 0.25)),
      padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
      shape: WidgetStatePropertyAll(_SteadyBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: c.line))),
    );
    final outline = dark ? RefinedGreys.dark500 : RefinedGreys.g400;
    // A desktop's type scale: 13 px body text, titles a little larger and semibold.
    TextStyle? sized(TextStyle? style, double size, [FontWeight? weight]) =>
        style?.copyWith(fontSize: size, fontWeight: weight, letterSpacing: 0, height: style.height == null ? null : 1.3);
    TextStyle? tight(TextStyle? style) => style?.copyWith(letterSpacing: 0);
    final t = theme.textTheme;
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        surfaceContainerHigh: raised,
        surfaceContainerHighest: dark ? RefinedGreys.dark700 : c.accentWash,
        outline: dark ? RefinedGreys.dark600 : RefinedGreys.g300,
      ),
      tooltipTheme: theme.tooltipTheme.copyWith(
        // Inherited, as Material's is: the two lerp into each other.
        textStyle: TextStyle(fontSize: 11.5, color: dark ? c.surface : Colors.white),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: dark ? RefinedGreys.dark100 : RefinedGreys.g900.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(5),
        ),
      ),
      popupMenuTheme: theme.popupMenuTheme.copyWith(
        color: raised,
        menuPadding: const EdgeInsets.all(4),
        shape: _SteadyBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: c.line)),
      ),
      // Text set as the platform sets it: Material's tracking (up to 0.5 px between letters,
      // for small phone text) reads loose on a desktop.
      textTheme: t.copyWith(
        displayLarge: tight(t.displayLarge),
        displayMedium: tight(t.displayMedium),
        displaySmall: tight(t.displaySmall),
        headlineLarge: tight(t.headlineLarge),
        headlineMedium: tight(t.headlineMedium),
        headlineSmall: sized(t.headlineSmall, 20, FontWeight.w600),
        titleLarge: sized(t.titleLarge, 16, FontWeight.w600),
        titleMedium: sized(t.titleMedium, 14, FontWeight.w600),
        titleSmall: sized(t.titleSmall, 13, FontWeight.w600),
        bodyLarge: sized(t.bodyLarge, 14),
        bodyMedium: sized(t.bodyMedium, 13),
        bodySmall: sized(t.bodySmall, 11.5),
        labelLarge: sized(t.labelLarge, 13, FontWeight.w500),
        labelMedium: sized(t.labelMedium, 12, FontWeight.w500),
        labelSmall: sized(t.labelSmall, 11, FontWeight.w500),
      ),
      // A pointer, not a finger: no control padded out to 48 px.
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      // A slider's knob: white with a hairline and a soft shadow, no halo while dragged, no dots
      // along the track for its steps.
      sliderTheme: theme.sliderTheme.copyWith(
        thumbShape: _KnobThumbShape(outline: outline, focus: strong),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        overlayColor: Colors.transparent,
        trackHeight: 4,
      ),
      checkboxTheme: CheckboxThemeData(
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(3))),
        side: WidgetStateBorderSide.resolveWith((s) =>
            s.contains(WidgetState.selected) ? BorderSide.none : BorderSide(color: outline, width: 1.5)),
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? strong : null),
        checkColor: WidgetStatePropertyAll(dark ? c.surface : Colors.white),
        overlayColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused) ? strong.withValues(alpha: 0.16) : Colors.transparent),
        splashRadius: 14,
        visualDensity: VisualDensity.compact,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: strong,
        linearTrackColor: c.line,
        linearMinHeight: 4,
        borderRadius: const BorderRadius.all(Radius.circular(2)),
        circularTrackColor: Colors.transparent,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(3),
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => c.textMuted.withValues(alpha: s.contains(WidgetState.dragged) ? 0.6 : s.contains(WidgetState.hovered) ? 0.45 : 0.3)),
      ),
      // Fields: a compact box, as the app's own fields (the time field, Export's) already are.
      // Only the outline's shape: a state's border here would win over a field's own `border`.
      inputDecorationTheme: fields,
      // Menus: a small radius, rows as tall as a desktop menu's.
      menuTheme: MenuThemeData(style: menu),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: menu,
        textStyle: type.bodyMedium!.copyWith(fontSize: 13, letterSpacing: 0),
        inputDecorationTheme: fields,
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(
          // 22 px rows (the density's), as a popup menu's and a desktop menu's.
          minimumSize: WidgetStatePropertyAll(Size(0, m.menuRow)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
          shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4)))),
          textStyle: WidgetStatePropertyAll(type.bodyMedium!.copyWith(fontSize: 13, letterSpacing: 0)),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(style: filled),
      elevatedButtonTheme: ElevatedButtonThemeData(style: filled),
      outlinedButtonTheme: OutlinedButtonThemeData(style: outlined),
      textButtonTheme: TextButtonThemeData(style: text),
      dialogTheme: theme.dialogTheme.copyWith(
        backgroundColor: raised,
        // The top elevation: a modal is the nearest thing in the window.
        elevation: 24,
        shadowColor: Colors.black.withValues(alpha: dark ? 0.7 : 0.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: dark ? c.line : Colors.transparent)),
        titleTextStyle: type.titleLarge!.copyWith(fontSize: 18, fontWeight: FontWeight.w600, color: c.text, letterSpacing: 0),
        contentTextStyle: type.bodyMedium!.copyWith(fontSize: 14, height: 1.45, color: c.text, letterSpacing: 0),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      ),
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      hoverColor: c.text.withValues(alpha: dark ? 0.06 : 0.045),
      highlightColor: c.text.withValues(alpha: dark ? 0.1 : 0.08),
      focusColor: c.accent.withValues(alpha: 0.14),
    );
  }

  /// [UiStyle.sky] over Material's: the 晴空 design system's rules where a desktop app can keep
  /// them. No corners and no shadows; structure in ink hairlines (a button's frame, a field's, a
  /// menu's and a dialog's edge); the default button ink, its label turning lemon under the
  /// pointer; a hover the accent's soft tint, a press a stronger one; focus a 2 px ink ring.
  /// Jost, a little spaced on buttons. Never ripples.
  static ThemeData _sky(ThemeData theme, AppColors c, AppStyle m, SkyColors k, bool dark) {
    final type = theme.typography.englishLike.merge(theme.textTheme);
    final t = theme.textTheme;
    // Jost's sizes and weights (it sets small: a size up from the system font's), 400, 500 and 700 only.
    TextStyle? set(TextStyle? style, double size, double line, [FontWeight weight = FontWeight.w400, double tracking = 0]) =>
        style?.copyWith(
            fontSize: size, height: style.height == null ? null : line / size, letterSpacing: tracking, fontWeight: weight);
    final square = RoundedRectangleBorder(side: BorderSide(color: k.borderStrong));
    final focusRing = SkyFocusBorder(focus: k.focus, inset: k.focusInset);
    WidgetStateProperty<OutlinedBorder> shape([BorderSide side = BorderSide.none]) =>
        WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) && !s.contains(WidgetState.pressed)
            ? focusRing
            : RoundedRectangleBorder(side: side));
    // A button's label: 晴空's, medium and spaced 0.08 em.
    final label = type.labelLarge!.copyWith(fontSize: 14, fontWeight: FontWeight.w500, letterSpacing: 1.1, height: 18 / 14);
    WidgetStateProperty<Color?> states(Color rest, {Color? hover, Color? press, Color? disabled}) =>
        WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled)
            ? disabled
            : s.contains(WidgetState.pressed)
                ? press ?? rest
                : s.contains(WidgetState.hovered)
                    ? hover ?? rest
                    : rest);
    final button = ButtonStyle(
      shape: shape(),
      textStyle: WidgetStatePropertyAll(label),
      minimumSize: WidgetStatePropertyAll(Size(0, m.control)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
      // An icon after the label, as 晴空's buttons carry an arrow.
      iconAlignment: IconAlignment.end,
      animationDuration: const Duration(milliseconds: 90),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      elevation: const WidgetStatePropertyAll(0),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashFactory: NoSplash.splashFactory,
    );
    // The default: ink, its label white, lemon under the pointer.
    final primary = button.copyWith(
      backgroundColor: states(k.primary, press: k.primaryActive, disabled: k.buttonDisabled),
      foregroundColor: states(k.onPrimary, hover: k.onPrimaryHover, press: k.onPrimaryHover, disabled: k.onColorDisabled),
      iconColor: states(k.onPrimary, hover: k.onPrimaryHover, press: k.onPrimaryHover, disabled: k.onColorDisabled),
    );
    // Outlined: a hairline frame of ink, the label ink, the accent's tint under the pointer.
    final outlined = button.copyWith(
      backgroundColor: states(Colors.transparent, hover: k.layerHover, press: k.backgroundActive),
      foregroundColor: states(k.textPrimary, disabled: k.textDisabled),
      iconColor: states(k.textPrimary, disabled: k.textDisabled),
      side: WidgetStateProperty.resolveWith((s) => BorderSide(color: s.contains(WidgetState.disabled) ? k.textDisabled : k.borderStrong)),
    );
    // Text: a link, the label alone, crimson on the tint under the pointer (in a dialog's footer
    // outlined, DialogButtons).
    final text = button.copyWith(
      backgroundColor: states(Colors.transparent, hover: k.layerHover, press: k.backgroundActive),
      foregroundColor: states(k.link, hover: k.linkHover, press: k.linkHover, disabled: k.textDisabled),
      iconColor: states(k.link, hover: k.linkHover, press: k.linkHover, disabled: k.textDisabled),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
    );
    // A menu: paper, edged in ink, no shadow.
    final menu = MenuStyle(
      backgroundColor: WidgetStatePropertyAll(k.layer01),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4)),
      shape: WidgetStatePropertyAll(_SteadyBorder(side: BorderSide(color: k.borderStrong))),
    );
    final menuText = type.bodyMedium!.copyWith(fontSize: 14, letterSpacing: 0);
    // A field: white, framed in an ink hairline (2 px of it when focused).
    final fields = InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: k.field,
      hoverColor: k.fieldHover,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      hintStyle: TextStyle(color: k.textPlaceholder),
      // Only the shape: a state's border here would win over a field's own `border`.
      border: SkyFieldBorder(borderSide: BorderSide(color: k.borderStrong)),
    );
    return theme.copyWith(
      colorScheme: theme.colorScheme.copyWith(
        primary: k.textPrimary,
        onPrimary: k.textInverse,
        surfaceContainerHigh: k.layer01,
        surfaceContainerHighest: c.accentWash,
        outline: k.borderStrong,
        outlineVariant: k.borderSubtle,
        error: k.error,
      ),
      textTheme: t.copyWith(
        displayLarge: set(t.displayLarge, 44, 50, FontWeight.w700),
        displayMedium: set(t.displayMedium, 34, 40, FontWeight.w700),
        displaySmall: set(t.displaySmall, 28, 36, FontWeight.w500),
        headlineLarge: set(t.headlineLarge, 28, 36, FontWeight.w500),
        headlineMedium: set(t.headlineMedium, 22, 30, FontWeight.w500),
        headlineSmall: set(t.headlineSmall, 21, 28, FontWeight.w500),
        titleLarge: set(t.titleLarge, 20, 28, FontWeight.w500),
        titleMedium: set(t.titleMedium, 16, 22, FontWeight.w500),
        titleSmall: set(t.titleSmall, 14.5, 20, FontWeight.w500),
        bodyLarge: set(t.bodyLarge, 15.5, 22),
        bodyMedium: set(t.bodyMedium, 14, 19),
        bodySmall: set(t.bodySmall, 12.5, 17),
        labelLarge: set(t.labelLarge, 14, 18, FontWeight.w500),
        labelMedium: set(t.labelMedium, 12.5, 16, FontWeight.w500),
        labelSmall: set(t.labelSmall, 12, 16, FontWeight.w500),
      ),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: k.textPrimary,
        selectionColor: c.accent.withValues(alpha: dark ? 0.4 : 0.45),
        selectionHandleColor: k.textPrimary,
      ),
      tooltipTheme: theme.tooltipTheme.copyWith(
        textStyle: TextStyle(fontFamily: skyFont, fontFamilyFallback: skyFontFallback, fontSize: 13, color: k.textInverse),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: k.selectedInverse),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: states(k.textPrimary, disabled: k.textDisabled),
          backgroundColor: states(Colors.transparent, hover: k.layerHover, press: k.backgroundActive),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: shape(),
          splashFactory: NoSplash.splashFactory,
          animationDuration: const Duration(milliseconds: 90),
        ),
      ),
      popupMenuTheme: theme.popupMenuTheme.copyWith(
        color: k.layer01,
        elevation: 0,
        shadowColor: Colors.transparent,
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        textStyle: menuText.copyWith(color: k.textPrimary),
        labelTextStyle: WidgetStatePropertyAll(menuText.copyWith(color: k.textPrimary)),
        shape: _SteadyBorder(side: BorderSide(color: k.borderStrong)),
      ),
      // A line of ink for what is set, a rule for the rest; an ink disc, held the accent's.
      sliderTheme: theme.sliderTheme.copyWith(
        activeTrackColor: k.borderStrong,
        inactiveTrackColor: k.borderSubtle,
        thumbColor: k.textPrimary,
        trackHeight: 2,
        thumbShape: _SkyThumbShape(held: c.accent, edge: k.textPrimary, disabled: k.textDisabled),
        trackShape: const RectangularSliderTrackShape(),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        overlayColor: Colors.transparent,
        valueIndicatorColor: k.selectedInverse,
        valueIndicatorTextStyle: c.typeface(TextStyle(fontSize: 12.5, color: k.textInverse)),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: const RoundedRectangleBorder(),
        side: WidgetStateBorderSide.resolveWith((s) => s.contains(WidgetState.selected)
            ? BorderSide.none
            : BorderSide(color: s.contains(WidgetState.disabled) ? k.textDisabled : k.borderStrong)),
        fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected)
            ? (s.contains(WidgetState.disabled) ? k.textDisabled : k.selectedInverse)
            : Colors.transparent),
        checkColor: WidgetStatePropertyAll(k.textInverse),
        overlayColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused) ? k.focus.withValues(alpha: 0.16) : Colors.transparent),
        splashRadius: 14,
        visualDensity: VisualDensity.compact,
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStatePropertyAll(k.textPrimary),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashRadius: 0,
      ),
      // Progress: the accent, flat, on the grid's colour.
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.accent,
        linearTrackColor: c.grid,
        linearMinHeight: 4,
        borderRadius: BorderRadius.zero,
        circularTrackColor: Colors.transparent,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: Radius.zero,
        thumbColor: WidgetStateProperty.resolveWith((s) =>
            k.textSecondary.withValues(alpha: s.contains(WidgetState.dragged) ? 0.8 : s.contains(WidgetState.hovered) ? 0.6 : 0.38)),
      ),
      inputDecorationTheme: fields,
      menuTheme: MenuThemeData(style: menu),
      dropdownMenuTheme: DropdownMenuThemeData(menuStyle: menu, textStyle: menuText, inputDecorationTheme: fields),
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size(0, m.menuRow)),
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: m.menuInset)),
          shape: shape(),
          textStyle: WidgetStatePropertyAll(menuText),
          foregroundColor: states(k.textPrimary, disabled: k.textDisabled),
          iconColor: states(k.textPrimary, disabled: k.textDisabled),
          backgroundColor: states(Colors.transparent, hover: k.layerHover, press: k.backgroundActive),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(style: primary),
      elevatedButtonTheme: ElevatedButtonThemeData(style: primary),
      outlinedButtonTheme: OutlinedButtonThemeData(style: outlined),
      textButtonTheme: TextButtonThemeData(style: text),
      // A dialog: paper on the overlay, edged in ink, square, no shadow.
      dialogTheme: theme.dialogTheme.copyWith(
        backgroundColor: k.layer01,
        barrierColor: k.overlay,
        elevation: 0,
        shape: square,
        titleTextStyle: type.titleLarge!.copyWith(fontSize: 20, height: 28 / 20, fontWeight: FontWeight.w500, color: k.textPrimary, letterSpacing: 0),
        contentTextStyle: type.bodyMedium!.copyWith(fontSize: 14, height: 20 / 14, color: k.textPrimary, letterSpacing: 0),
        actionsPadding: EdgeInsets.zero,
      ),
      // A notice: ink, its action lemon (in the dark the other way round, the action crimson).
      snackBarTheme: theme.snackBarTheme.copyWith(
        backgroundColor: k.selectedInverse,
        // In place of the theme's (a notice's text is drawn in it alone): Jost given it.
        contentTextStyle: c.typeface(TextStyle(fontSize: 14, color: k.textInverse)),
        actionTextColor: dark ? Qingkong.hover : Qingkong.lemon,
        shape: const RoundedRectangleBorder(),
        elevation: 0,
      ),
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      hoverColor: k.layerHover,
      highlightColor: k.backgroundActive,
      focusColor: k.focus.withValues(alpha: 0.12),
    );
  }

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      accent: l(accent, other.accent),
      accentStrong: l(accentStrong, other.accentStrong),
      accentSoft: l(accentSoft, other.accentSoft),
      accentWash: l(accentWash, other.accentWash),
      surface: l(surface, other.surface),
      line: l(line, other.line),
      grid: l(grid, other.grid),
      activity: l(activity, other.activity),
      text: l(text, other.text),
      textMuted: l(textMuted, other.textMuted),
      erase: l(erase, other.erase),
      recording: l(recording, other.recording),
      recordingWash: l(recordingWash, other.recordingWash),
      waveform: l(waveform, other.waveform),
      onset: l(onset, other.onset),
      scorePaper: l(scorePaper, other.scorePaper),
      scoreInk: l(scoreInk, other.scoreInk),
      chrome: l(chrome, other.chrome),
      well: l(well, other.well),
      playhead: l(playhead, other.playhead),
      fill: _fill == null || other._fill == null ? null : l(_fill, other._fill),
      font: t < 0.5 ? font : other.font,
    );
  }
}

/// [UiStyle.refined]'s slider knob: a white disc with a hairline outline and a soft shadow, the
/// same size pressed or not (its value shows in the bubble instead).
class _KnobThumbShape extends SliderComponentShape {
  const _KnobThumbShape({required this.outline, required this.focus});
  final Color outline, focus;
  static const _radius = 8.0;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size.fromRadius(_radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final enabled = enableAnimation.value, active = activationAnimation.value;
    if (active > 0) {
      canvas.drawCircle(
        center,
        _radius + 2.5,
        Paint()..color = focus.withValues(alpha: 0.35 * active)..style = PaintingStyle.stroke..strokeWidth = 2,
      );
    }
    canvas.drawCircle(center.translate(0, 0.8), _radius,
        Paint()..color = Color.fromRGBO(0, 0, 0, 0.22 * enabled)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5));
    canvas.drawCircle(center, _radius, Paint()..color = Color.lerp(outline, Colors.white, 0.4 + 0.6 * enabled)!);
    canvas.drawCircle(center, _radius - 0.5, Paint()..color = outline..style = PaintingStyle.stroke..strokeWidth = 1);
  }
}

/// [UiStyle.sky]'s slider thumb: a 14 px ink disc; under the pointer, dragged or focused, grown to
/// 18 px and filled with the accent inside its ink edge, as 晴空 draws a shape: a flat colour, a
/// line round it. The disabled colour while the slider is.
class _SkyThumbShape extends SliderComponentShape {
  const _SkyThumbShape({required this.held, required this.edge, required this.disabled});
  final Color held, edge, disabled;
  static const _radius = 7.0, _grown = 9.0;

  // Laid out at rest: the track keeps its length, the held thumb grows over it.
  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size.fromRadius(_radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final t = activationAnimation.value, enabled = enableAnimation.value;
    final radius = _radius + (_grown - _radius) * t;
    final ink = enabled == 1 ? edge : Color.lerp(disabled, edge, enabled)!;
    canvas.drawCircle(center, radius, Paint()..color = ink);
    if (t > 0) canvas.drawCircle(center, radius - 1.5, Paint()..color = Color.lerp(ink, held, t)!);
  }
}

/// An outline a Material shows as given. A Material animates a change of its shape on its own, so
/// at a change of theme its outline would trail the window's cross-fade; where it cannot be told
/// not to (a popup menu), this shape takes the new outline at once.
class _SteadyBorder extends RoundedRectangleBorder {
  const _SteadyBorder({super.side, super.borderRadius = BorderRadius.zero});

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => this;
}

extension AppColorsContext on BuildContext {
  /// The app palette of the current theme; in a theme without one (a bare [MaterialApp]'s, as
  /// [AppStyle.of] has Refined there), Refined's.
  AppColors get colors {
    final theme = Theme.of(this);
    return theme.extension<AppColors>() ?? AppColors.of(AccentColor.sky, theme.brightness);
  }
}

/// [c] as "#A86B3C" (its alpha left out).
String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
