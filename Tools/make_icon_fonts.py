#!/usr/bin/env python3
"""Builds the app's icons: one font per style and app/lib/app_icons.dart, which names them.

Both styles draw Google's Material Symbols (Apache 2.0, from its official repository): Refined its
Rounded set, Sky its Sharp one, square-cornered as Sky's controls are. Each icon has one code point
and one symbol in both fonts, so AppIcon.of picks the style's font and nothing else. Only the icons
in ICONS go in. Run from the repository root:
  python3 -m venv /tmp/fonttools && /tmp/fonttools/bin/pip install fonttools
  /tmp/fonttools/bin/python Tools/make_icon_fonts.py
"""
import io
import subprocess

from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.recordingPen import DecomposingRecordingPen, RecordingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

SYMBOLS = '49d4db35df873165d6bd6ba09b063c7dafbac2f4'  # google/material-design-icons
SYMBOLS_URL = ('https://raw.githubusercontent.com/google/material-design-icons/{}/variablefont/'
               'MaterialSymbols{}%5BFILL,GRAD,opsz,wght%5D.{}')
# Both styles' axes: outlined, at the optical size for 16-20 px and a light weight, a line as thin
# as the text's strokes (Sky's hairlines).
SYMBOLS_AXES = {'GRAD': 0, 'opsz': 20, 'wght': 300}
# Each style's set: its family, its font file.
SETS = [('Rounded', 'Material Symbols Rounded', 'MaterialSymbolsRounded.ttf'),
        ('Sharp', 'Material Symbols Sharp', 'MaterialSymbolsSharp.ttf')]

FONTS = Path('app/assets/fonts')
DART = Path('app/lib/app_icons.dart')
FIRST = 0xE000

# name, what it is (the doc comment), its Material Symbol (":fill" for its filled form).
ICONS = [
    # Actions
    ('add', 'Adds an item.', 'add'),
    ('close', 'Closes a dialog or a panel, or removes an item.', 'close'),
    ('delete', 'Removes the selection.', 'delete'),
    ('reset', 'Puts values back to their defaults.', 'restart_alt'),
    ('copy', 'Copies to the clipboard.', 'content_copy'),
    ('undo', 'Undoes the last change.', 'undo'),
    ('redo', 'Redoes it.', 'redo'),
    ('check', 'Done, or the chosen item in a menu.', 'check'),
    ('search', 'Searches.', 'search'),
    ('more', "Opens an item's menu.", 'more_horiz'),
    ('select', "A select field's arrow.", 'unfold_more'),
    ('dropDown', "A toolbar menu's arrow.", 'arrow_drop_down'),
    ('forward', 'From one value to the next.', 'arrow_forward'),
    ('popOut', 'Opens a page in a window of its own.', 'open_in_new'),
    # Files
    ('open', 'Opens a file.', 'folder_open'),
    ('drop', 'A file dragged over a drop area.', 'download'),
    ('home', 'Back to the home screen.', 'home'),
    ('project', 'A project.', 'movie_filter'),
    ('score', 'A MusicXML score.', 'queue_music'),
    ('demo', 'Opens the demo.', 'play_circle'),
    ('export', 'Exports the video.', 'movie'),
    ('assets', "The project's assets.", 'photo_library'),
    # Playback
    ('play', 'Plays.', 'play_arrow:fill'),
    ('pause', 'Pauses.', 'pause:fill'),
    ('toStart', 'Goes to the start.', 'skip_previous:fill'),
    ('speed', 'The playback speed.', 'speed'),
    ('mute', 'No sound.', 'volume_off'),
    ('music', 'Music: a sound, the engraving.', 'music_note'),
    # Lanes
    ('pointer', 'The select tool.', 'arrow_selector_tool'),
    ('draw', 'The draw tool.', 'edit'),
    ('erase', 'The erase tool.', 'ink_eraser'),
    ('trimStart', 'Starts the selection at the playhead.', 'first_page'),
    ('trimEnd', 'Ends the selection at the playhead.', 'last_page'),
    ('condense', 'Condensing.', 'merge_type'),
    ('tidy', 'Tidies the lanes.', 'cleaning_services'),
    ('autoCurate', 'Curates the lanes.', 'auto_awesome'),
    ('clearLanes', 'Clears every lane.', 'layers_clear'),
    ('transition', 'Animation: how long a lane takes to come and go.', 'animation'),
    # Audio
    ('audio', 'Audio: a recording, its panel.', 'graphic_eq'),
    ('addAudio', 'Adds a recording.', 'audio_file'),
    ('replaceAudio', 'Replaces the recording.', 'change_circle'),
    ('tempoMap', 'A MIDI tempo map.', 'piano'),
    ('tap', 'Taps anchors in time.', 'touch_app'),
    ('warp', 'A jump to another bar.', 'u_turn_left'),
    ('repeat', 'Warps that come from the score.', 'repeat'),
    ('snap', 'Snaps anchors to onsets.', 'align_horizontal_center'),
    ('clearAnchors', 'Removes every anchor.', 'clear_all'),
    ('leadIn', 'The silence before bar 1.', 'start'),
    # View
    ('zoomIn', 'Zooms in.', 'zoom_in'),
    ('zoomOut', 'Zooms out.', 'zoom_out'),
    ('fit', 'Fits the view.', 'fit_screen'),
    ('frame', "The video's frame.", 'crop_16_9'),
    ('lanes', 'The instrument lanes.', 'view_list'),
    ('scoreSize', 'The size of the score.', 'format_size'),
    # Images and captions
    ('image', 'An image.', 'image'),
    ('noImage', 'No image.', 'hide_image'),
    ('verticalSpacer', 'A vertical spacer: a staff of nothing.', 'height'),
    ('horizontalSpacer', 'A horizontal spacer: a blank between beats.', 'width'),
    ('pin', 'Pinned in place.', 'push_pin:fill'),
    ('link', 'Linked, not copied in.', 'link'),
    ('embed', 'Copied into the project.', 'inventory_2'),
    ('captions', 'Captions.', 'subtitles'),
    # Settings
    ('settings', 'Settings.', 'settings'),
    ('general', 'General settings.', 'tune'),
    ('appearance', 'Appearance.', 'palette'),
    ('fonts', 'Fonts.', 'text_fields'),
    ('extensions', 'Extensions.', 'extension'),
    ('flags', 'Feature flags.', 'flag'),
    ('about', 'About.', 'info'),
    ('auto', "The system's appearance.", 'brightness_auto'),
    ('light', 'Light.', 'light_mode'),
    ('dark', 'Dark.', 'dark_mode'),
    # Status
    ('done', 'Finished.', 'check_circle:fill'),
    ('failed', 'Failed.', 'error:fill'),
    ('invalid', 'A value that is not allowed.', 'error:fill'),
    ('warning', 'Something to look at.', 'warning:fill'),
    # Find Phrase
    ('removeNote', 'Removes the note selected in a phrase.', 'backspace'),
    ('collapse', 'Folds a window down to a bar.', 'close_fullscreen'),
    ('expand', 'Opens a window folded down to a bar.', 'open_in_full'),
    ('previous', 'The one before.', 'chevron_left'),
    ('next', 'The one after.', 'chevron_right'),
    ('align', 'Lines the anchors up with the recording by ear.', 'auto_fix_high'),
    ('tabBar', 'Shows the tab bar, hidden (View ▸ Show Tab Bar).', 'top_panel_open'),
    # Lists
    ('moveUp', 'Moves an item up a place.', 'arrow_upward'),
    ('moveDown', 'Moves an item down a place.', 'arrow_downward'),
    ('grab', "An item's handle, dragged to move it.", 'drag_indicator'),
    # PDF import
    ('maskLane', "Leaves part of a page out of one lane's staves.", 'visibility_off'),
    ('maskAll', "Leaves part of a page out of every lane's staves.", 'visibility_off:fill'),
    ('addBarline', 'Adds a barline.', 'splitscreen_vertical_add'),
    ('addStaff', "Draws a staff's region (Draw Region).", 'add_row_below'),
    ('chapters', 'Chapters.', 'bookmark'),
    # AI (Settings ▸ Remote AI Provider, Local AI)
    ('ai', 'Remote AI providers.', 'auto_awesome'),
    ('show', 'Shows what a field hides (a key).', 'visibility'),
    ('hide', 'Hides it again.', 'visibility_off'),
    ('test', 'Tries a connection.', 'ecg_heart'),
    ('fetch', 'Asks a server for its list.', 'sync'),
    ('selectMany', 'Chooses several items of a list.', 'check_box'),
    ('localAi', 'AI run on this computer.', 'computer'),
    # Download Hub, LilyPond
    ('downloads', 'What the app can download (Settings ▸ Download Hub).', 'cloud_download'),
    ('code', "A LilyPond score's source.", 'code'),
    # A model's abilities (Settings ▸ Remote AI Provider)
    ('vision', 'A model that reads images.', 'visibility'),
    ('reasoning', 'A model that reasons before it answers.', 'lightbulb'),
    # Tonality
    ('tonality', 'Tonality: the key, in color.', 'palette'),
    # Settings ▸ About
    ('website', "The app's website.", 'language'),
    ('changelog', 'What changed in each version.', 'history'),
    ('license', 'Licenses.', 'contract'),
    ('update', 'Updates to the app.', 'update'),
    # Settings ▸ Shortcuts
    ('keyboard', 'Keyboard shortcuts.', 'keyboard'),
    # Settings ▸ Plugins
    ('plugins', 'Plugins.', 'power'),
    # The toolbar's own (View ▸ Customize Toolbar…)
    ('toEnd', 'Goes to the end.', 'skip_next:fill'),
    ('save', 'Saves the project.', 'save'),
    ('cut', 'Cuts the selection.', 'content_cut'),
    ('paste', 'Pastes.', 'content_paste'),
    ('timeline', 'The timeline, under the preview.', 'bottom_panel_open'),
    ('overflow', "A toolbar's menu of what it has no room for.", 'keyboard_double_arrow_right'),
    ('cura', 'Cura, the assistant.', 'chat_bubble'),
]


def fetch(url):
    return subprocess.run(['curl', '-sSfL', url], check=True, capture_output=True).stdout


def glyph(pen_draw, upm, transform):
    """Records [pen_draw] as a TrueType glyph in a [upm] square, through [transform]."""
    rec = RecordingPen()
    pen_draw(TransformPen(rec, transform))
    tt = TTGlyphPen(None)
    rec.replay(Cu2QuPen(tt, max_err=0.5, reverse_direction=False))
    bounds = BoundsPen(None)
    rec.replay(bounds)
    return tt.glyph(), bounds.bounds



def build_symbols(variable, codepoints, family, path):
    upm = 960
    instances = {}
    for fill in (0, 1):
        font = instancer.instantiateVariableFont(TTFont(io.BytesIO(variable)), {'FILL': fill, **SYMBOLS_AXES})
        # The filled forms come in through the 'rclt' substitutions the FILL axis turns on.
        subst = {}
        if fill:
            gsub = font['GSUB'].table
            for record in gsub.FeatureList.FeatureRecord:
                if record.FeatureTag == 'rclt':
                    for index in record.Feature.LookupListIndex:
                        for table in gsub.LookupList.Lookup[index].SubTable:
                            subst.update(getattr(table, 'mapping', None) or {})
        instances[fill] = (font, subst)
    codepoints = dict(line.split() for line in codepoints.splitlines())
    glyphs, metrics = {}, {}
    for i, (name, _, symbol) in enumerate(ICONS):
        base, _, form = symbol.partition(':')
        font, subst = instances[1 if form == 'fill' else 0]
        source = font.getBestCmap()[int(codepoints[base], 16)]
        source = subst.get(source, source)
        gs = font.getGlyphSet()

        def draw(pen, gs=gs, source=source):
            rec = DecomposingRecordingPen(gs)
            gs[source].draw(rec)
            rec.replay(pen)

        g, bounds = glyph(draw, upm, (1, 0, 0, 1, 0, 0))
        glyphs[f'u{FIRST + i:04X}'] = g
        metrics[f'u{FIRST + i:04X}'] = (upm, round(bounds[0]) if bounds else 0)
    write_font(family, upm, glyphs, metrics, path, f'{family} (Apache 2.0) at {SYMBOLS_AXES}, as Curator uses it')


def write_font(family, upm, glyphs, metrics, path, description):
    order = ['.notdef'] + sorted(glyphs)
    glyphs = {'.notdef': TTGlyphPen(None).glyph(), **glyphs}
    metrics = {'.notdef': (upm, 0), **metrics}
    fb = FontBuilder(upm, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap({int(n[1:], 16): n for n in order[1:]})
    fb.setupGlyf(glyphs)
    fb.setupHorizontalMetrics(metrics)
    # The em is the icon: no space above or below it.
    fb.setupHorizontalHeader(ascent=upm, descent=0)
    fb.setupNameTable({'familyName': family, 'styleName': 'Regular', 'description': description})
    fb.setupOS2(sTypoAscender=upm, sTypoDescender=0, sTypoLineGap=0, usWinAscent=upm, usWinDescent=0,
                fsType=0)
    fb.setupPost()
    fb.save(path)




def write_dart():
    out = ['// Generated by Tools/make_icon_fonts.py from its ICONS table: edit there, then run it.',
           "import 'package:flutter/widgets.dart';",
           '',
           "import 'app_colors.dart';",
           '',
           '/// The app\'s icons, by what they mean. Each style draws them from its own set of Material Symbols:',
           '/// Refined from the Rounded one, Sky from the Sharp one ([of]).',
           'enum AppIcon {']
    for i, (name, doc, symbol) in enumerate(ICONS):
        out.append(f'  /// {doc} Material Symbols: {symbol.replace(":fill", " (filled)")}.')
        out.append(f'  {name}(IconData(0x{FIRST + i:04X}, fontFamily: _refined), '
                   f'IconData(0x{FIRST + i:04X}, fontFamily: _sky)){"," if i < len(ICONS) - 1 else ";"}')
    out += ['',
            '  const AppIcon(this.refined, this.sky);',
            '  final IconData refined;',
            '  final IconData sky;',
            '',
            "  static const _refined = 'Material Symbols Rounded';",
            "  static const _sky = 'Material Symbols Sharp';",
            '',
            '  /// This icon in [style]\'s set.',
            '  IconData forStyle(UiStyle style) => style == UiStyle.sky ? sky : refined;',
            '',
            '  /// This icon in the set of the style around [context].',
            '  IconData of(BuildContext context) => forStyle(AppStyle.of(context).style);',
            '}',
            '']
    DART.write_text('\n'.join(out))


if __name__ == '__main__':
    for name, family, file in SETS:
        build_symbols(fetch(SYMBOLS_URL.format(SYMBOLS, name, 'ttf')),
                      fetch(SYMBOLS_URL.format(SYMBOLS, name, 'codepoints')).decode(), family, FONTS / file)
    (FONTS / 'MaterialSymbols-LICENSE.txt').write_bytes(
        fetch(f'https://raw.githubusercontent.com/google/material-design-icons/{SYMBOLS}/LICENSE'))
    write_dart()
    subprocess.run(['dart', 'format', '--line-length', '120', str(DART)], check=True)
