# Deterministic headless styled DMG layout for `dmgbuild`.
# Invoked by scripts/build-dmg.sh without Finder or AppleScript.

app_path = defines["app"]
background_path = defines["background"]

files = [app_path]
symlinks = {"Applications": "/Applications"}

format = "UDZO"
compression_level = 9

window_rect = ((200, 200), (660, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
arrange_by = None

background = background_path
icon_size = 112
text_size = 13

icon_locations = {
    "Vindu.app": (180, 195),
    "Applications": (480, 195),
}
