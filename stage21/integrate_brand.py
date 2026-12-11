"""Vopren initial visual identity, attribution and fail-closed updater transition.
Does not change settings, keychain, subscription protocol, IPC or installer identity.
Run after Stage19 on a clean pinned candidate.
"""
from pathlib import Path
import math
import struct
import subprocess
import sys
import zlib
import xml.etree.ElementTree as ET

REPOSITORY = "https://github.com/SergPoletaev/AmneziaVPN-Enhanced"
UPSTREAM = "https://github.com/amnezia-vpn/amnezia-client"
QML = "client/ui/qml/"
ABOUT = QML + "Pages2/PageSettingsAbout.qml"
SETTINGS = QML + "Pages2/PageSettings.qml"
WINDOW = QML + "main2.qml"
QRC = "client/images/images.qrc"
RC = "client/platforms/windows/amneziavpn.rc.in"
UPDATE = "client/core/controllers/updateController.cpp"
TRANSLATION = "client/translations/amneziavpn_ru_RU.ts"
# Original geometric mark: two paths converge and continue to the exit node.
SEGMENTS = ((14, 14, 32, 44), (50, 14, 32, 44), (32, 44, 32, 53))
NODES = ((14, 14), (50, 14), (32, 53))

def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root, text=True).strip()

def one(text, old, new):
    if text.count(old) != 1:
        raise RuntimeError("Unexpected source anchor: " + old[:200])
    return text.replace(old, new)

def between(text, start, end, replacement):
    if text.count(start) != 1 or text.count(end) != 1:
        raise RuntimeError("Unexpected range anchor: " + start)
    i = text.index(start)
    j = text.index(end, i)
    return text[:i] + replacement + text[j:]

def mark_svg(color="#4ADE80"):
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64" width="64" height="64">'
            '<path d="M14 14 L32 44 L50 14 M32 44 V53" fill="none" '
            f'stroke="{color}" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>'
            f'<g fill="{color}"><circle cx="14" cy="14" r="5"/>'
            '<circle cx="50" cy="14" r="5"/><circle cx="32" cy="53" r="5"/></g></svg>\n')

def distance(x, y, a, b, c, d):
    t = max(0.0, min(1.0, ((x-a)*(c-a)+(y-b)*(d-b))/((c-a)**2+(d-b)**2)))
    return math.hypot(x-a-t*(c-a), y-b-t*(d-b))

def inside(x, y):
    return (any(distance(x, y, *s) <= 2.5 for s in SEGMENTS)
            or any(math.hypot(x-a, y-b) <= 5 for a,b in NODES))

def png(size, rgb):
    # 4x4 supersampling, transparent background, no external rendering dependency.
    raw = bytearray()
    for y in range(size):
        raw.append(0)
        for x in range(size):
            n = sum(inside((x+(i+.5)/4)*64/size, (y+(j+.5)/4)*64/size)
                    for i in range(4) for j in range(4))
            raw.extend((*rgb, round(n*255/16)))
    def chunk(kind, payload):
        return (struct.pack(">I", len(payload)) + kind + payload
                + struct.pack(">I", zlib.crc32(kind+payload) & 0xffffffff))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))

def ico():
    sizes = (16, 24, 32, 48, 64, 128, 256)
    images = [png(s, (74,222,128)) for s in sizes]
    offset = 6 + 16*len(sizes)
    entries = []
    for size, data in zip(sizes, images):
        entries.append(struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), offset))
        offset += len(data)
    return struct.pack("<HHH", 0, 1, len(sizes)) + b"".join(entries) + b"".join(images)

def translation_add(data, context, messages):
    # Preserve all upstream bytes and formatting except for append-only messages.
    start = "<name>"+context+"</name>"
    if data.count(start) != 1:
        raise RuntimeError("Unexpected translation context: "+context)
    i = data.index(start)
    j = data.index("</context>", i)
    entries = []
    for source, target in messages.items():
        if any(m.findtext("source") == source for ctx in ET.fromstring(data).findall("context")
               if ctx.findtext("name") == context for m in ctx.findall("message")):
            continue
        m = ET.Element("message")
        ET.SubElement(m, "source").text = source
        ET.SubElement(m, "translation").text = target
        entries.append("    "+ET.tostring(m, encoding="unicode")+"\n")
    return data[:j] + "".join(entries) + data[j:]

def main(root):
    if git(root, "status", "--porcelain"):
        raise RuntimeError("Candidate must be clean")
    changes = {}
    def read(path):
        return changes.get(path, (root/path).read_text(encoding="utf-8"))
    def replace(path, old, new):
        changes[path] = one(read(path), old, new)
    replace(WINDOW, 'title: "AmneziaVPN"', 'title: "Vopren"')
    replace(SETTINGS, 'text: qsTr("About AmneziaVPN")', 'text: qsTr("About Vopren")')
    replace(SETTINGS, 'icon.source: "qrc:/images/controls/amnezia.svg"', 'icon.source: "qrc:/images/vopren-mark.svg"')
    replace(ABOUT, 'source: "qrc:/images/amneziaLogo.svg"', 'source: "qrc:/images/vopren-mark.svg"')
    replace(ABOUT, 'text: qsTr("Support Amnezia")', 'text: "Vopren"')
    old = 'Amnezia is a free and open-source application. You can support the developers if you like it.'
    attribution = 'Independent GPLv3 VPN client based on AmneziaVPN. Not an official Amnezia product. Subscription services are provided by their respective operators.'
    replace(ABOUT, 'qsTr("'+old+'")', 'qsTr("'+attribution+'")')
    replace(ABOUT, 'qsTr("You have the latest version of AmneziaVPN")', 'qsTr("See Vopren releases for available versions")')
    # No links that imply the original developers provide support for this fork.
    contacts_start = '                        ListItemType {\n                            Layout.fillWidth: true\n\n                            text: qsTr("Telegram group")'
    contacts_end = '\n                    }\n                }\n\n                ColumnLayout {'
    contacts = '''                        ListItemType {
                            Layout.fillWidth: true
                            text: qsTr("Vopren source code")
                            icon.source: "qrc:/images/controls/github.svg"
                            onClicked: Qt.openUrlExternally("''' + REPOSITORY + '''")
                        }

                        ListItemType {
                            Layout.fillWidth: true
                            text: qsTr("Vopren issue tracker")
                            icon.source: "qrc:/images/controls/github.svg"
                            onClicked: Qt.openUrlExternally("''' + REPOSITORY + '''/issues")
                        }

                        ListItemType {
                            Layout.fillWidth: true
                            text: qsTr("Upstream project and attribution")
                            icon.source: "qrc:/images/controls/github.svg"
                            onClicked: Qt.openUrlExternally("''' + UPSTREAM + '''")
                        }'''
    changes[ABOUT] = between(read(ABOUT), contacts_start, contacts_end, contacts)
    replace(ABOUT, 'text: SettingsController.getAppVersion()', 'text: "Vopren 1.0.0-rc9 (" + SettingsController.getAppVersion() + ")"')
    replace(ABOUT, 'GC.copyToClipBoard(SettingsController.getAppVersion())',
            'GC.copyToClipBoard("Vopren 1.0.0-rc9 (" + SettingsController.getAppVersion() + ")")')
    replace(ABOUT, 'loading: UpdateController.isCheckRunning\n                        enabled: !UpdateController.isCheckRunning\n\n                        text: UpdateController.isCheckRunning ? qsTr("Checking...") : qsTr("Check for updates")',
            'text: qsTr("Vopren releases")')
    replace(ABOUT, 'UpdateController.checkForUpdates()', 'Qt.openUrlExternally("'+REPOSITORY+'/releases")')
    replace(ABOUT, 'text: qsTr("Privacy Policy")', 'text: qsTr("GPLv3 license")')
    replace(ABOUT, 'Qt.openUrlExternally(LanguageUiController.getCurrentSiteUrl("policy"))',
            'Qt.openUrlExternally("https://www.gnu.org/licenses/gpl-3.0.html")')
    replace(QRC, '<file>amneziaLogo.svg</file>', '<file>amneziaLogo.svg</file>\n        <file>vopren-mark.svg</file>')
    replace(RC, '"../../images/app.ico"', '"../../images/vopren.ico"')
    replace(RC, '#define VER_COMPANYNAME_STR         "AmneziaVPN"', '#define VER_COMPANYNAME_STR         "Vopren contributors"')
    replace(RC, '#define VER_PRODUCTNAME_STR         VER_COMPANYNAME_STR', '#define VER_PRODUCTNAME_STR         "Vopren"')
    replace(RC, '#define VER_LEGALCOPYRIGHT_STR      "AmneziaVPN."', '#define VER_LEGALCOPYRIGHT_STR      "Vopren and upstream AmneziaVPN contributors; GPLv3."')
    replace(RC, '#define VER_LEGALTRADEMARKS1_STR    "All Rights Reserved"', '#define VER_LEGALTRADEMARKS1_STR    ""')
    replace(RC, 'VALUE "FileDescription",    "@CMAKE_PROJECT_DESCRIPTION@"', 'VALUE "FileDescription",    "Vopren VPN client"')
    # Keep the real OriginalFilename and the internal application/IPC identifiers.
    # This is a transitional source change, not the final identity migration.
    for start,end,body in [
        ("void UpdateController::checkForUpdates()\n{", "void UpdateController::openStorePage() const",
         'void UpdateController::checkForUpdates()\n{\n    // Vopren uses its own release page; never query upstream app_update.\n    // Automatic checks remain disabled until a verified independent updater is implemented.\n}\n\n'),
        ("void UpdateController::startUpdate()\n{", "QString UpdateController::composeDownloadUrl() const",
         'void UpdateController::startUpdate()\n{\n    // Independent updater not enabled. Do not download an upstream installer.\n    setUpdateState(UpdateState::State::DownloadError);\n}\n\n'),
        ("void UpdateController::installUpdate()\n{", "#if defined(Q_OS_WINDOWS)\nint UpdateController::runWindowsInstaller",
         'void UpdateController::installUpdate()\n{\n    // Never execute the inherited installer path in Vopren.\n    setUpdateState(UpdateState::State::DownloadError);\n}\n\n'),
    ]:
        changes[UPDATE] = between(read(UPDATE),start,end,body)
    assert '"%1v1/app_update"' not in changes[UPDATE]
    ts = translation_add(read(TRANSLATION), "PageSettings", {"About Vopren": "О Vopren"})
    ts = translation_add(ts, "PageSettingsAbout", {
        attribution: "Независимый VPN-клиент на основе AmneziaVPN (GPLv3). Не является официальным продуктом Amnezia. Подписки предоставляют соответствующие операторы.",
        "See Vopren releases for available versions": "Доступные версии — в релизах Vopren",
        "Vopren source code": "Исходный код Vopren",
        "Vopren issue tracker": "Сообщить об ошибке Vopren",
        "Upstream project and attribution": "Исходный проект и авторство",
        "Vopren releases": "Релизы Vopren",
        "GPLv3 license": "Лицензия GPLv3",
    })
    ET.fromstring(ts)
    changes[TRANSLATION] = ts
    # Keep source assets and their licenses in the tree; add new independent SVG/ICO.
    changes["client/images/vopren-mark.svg"] = mark_svg()
    ET.fromstring(changes["client/images/vopren-mark.svg"])
    ET.fromstring(changes[QRC])
    binaries = {"client/images/vopren.ico":ico()}
    for path, data in changes.items():
        (root/path).write_bytes(data.encode("utf-8"))
    for path,data in binaries.items():
        (root/path).write_bytes(data)
    paths = list(changes)+list(binaries)
    git(root, "add", "--", *paths)
    git(root, "diff", "--cached", "--check")
    git(root, "-c", "user.name=Vopren integration", "-c", "user.email=integration@example.invalid",
        "commit", "-m", "Introduce Vopren visual identity and disable inherited application updater")
    print(git(root, "show", "--stat", "--oneline", "HEAD"))

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
