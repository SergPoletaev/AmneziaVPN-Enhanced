"""Stage19: neutral interaction palette; green established connection and independently selected navigation.
Run on clean candidate after integration. Does not rename identities or change logic.
"""
from pathlib import Path
import subprocess
import sys

STYLE = "client/ui/qml/Modules/Style/AmneziaStyle.qml"
BUTTON = "client/ui/qml/Components/ConnectButton.qml"
TAB = "client/ui/qml/Controls2/TabBarButtonType.qml"
COLORS = {
    "textAccent": ("#FDBA74", "#E4E4E7"),
    "bgStateLayerAccent": ("#14FDBA74", "#14E4E4E7"),
    "bgAccentSubtle": ("#4DD97706", "#4DA1A1AA"),
    "borderAccent": ("#FDBA74", "#E4E4E7"),
    "accentLight": ("#FDBA74", "#E4E4E7"),
    "accentDefault": ("#F59E0B", "#D4D4D8"),
    "accentDark": ("#D97706", "#A1A1AA"),
    "accentDeep": ("#78350F", "#3F3F46"),
    "shadowGlow": ("#FBB751", "#E4E4E7"),
}

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root, text=True).strip()

def one(data, old, new):
    if data.count(old) != 1:
        raise RuntimeError("Unexpected source anchor: " + old)
    return data.replace(old, new)

def transform(style, button):
    for key, (old, new) in COLORS.items():
        style = one(style, f"readonly property color {key}: '{old}'",
                    f"readonly property color {key}: '{new}'")
    style = one(style, "readonly property color statusSuccess: '#4ADE80'",
                "readonly property color statusSuccess: '#4ADE80'\n"
                "        readonly property color connectionActive: '#4ADE80'\n"
                "        readonly property color connectionInactive: '#FAFAFA'\n"
                "        readonly property color navigationActive: '#4ADE80'\n"
                "        readonly property color navigationInactive: '#FAFAFA'")
    button = one(button, "root.connected && !root.inProgress ? AmneziaStyle.color.accentLight",
                 "root.connected && !root.inProgress ? AmneziaStyle.color.connectionActive")
    button = one(button, ": AmneziaStyle.color.borderEmphasis",
                 ": AmneziaStyle.color.connectionInactive")
    button = one(button, "color: AmneziaStyle.color.shadowGlow", "color: d.ringColor")
    button = one(button, "root.connected && !root.inProgress ? AmneziaStyle.color.textAccent : AmneziaStyle.color.textPrimary",
                 "root.connected && !root.inProgress ? AmneziaStyle.color.connectionActive : AmneziaStyle.color.connectionInactive")
    return style, button

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    style, button = transform((root / STYLE).read_text(encoding="utf-8"),
                              (root / BUTTON).read_text(encoding="utf-8"))
    tab = (root / TAB).read_text(encoding="utf-8")
    tab = one(tab, 'icon.color: root.checked ? AmneziaStyle.color.accentLight : AmneziaStyle.color.iconDefault',
              'icon.color: root.checked ? AmneziaStyle.color.navigationActive : AmneziaStyle.color.navigationInactive')
    # Unread news badge keeps its own neutral accent; it is not connection state.
    for path, data in [(STYLE, style), (BUTTON, button), (TAB, tab)]:
        (root / path).write_bytes(data.encode("utf-8"))
    git(root, "add", "--", STYLE, BUTTON, TAB)
    git(root, "diff", "--cached", "--check")
    git(root, "-c", "user.name=Enhanced integration", "-c", "user.email=integration@example.invalid", "commit", "-m", "Use neutral UI accents, green established connection and checked navigation")
    print(git(root, "show", "--stat", "--oneline", "HEAD"))

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
