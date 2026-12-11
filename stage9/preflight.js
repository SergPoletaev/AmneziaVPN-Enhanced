// Shared preflight for the controller and component script.
// This code deliberately throws before any operations are queued.
function enhancedPreflight(checkTarget) {
    var root = installer.value("RootDir");
    var paths = [root + "Program Files/AmneziaVPN", root + "Program Files (x86)/AmneziaVPN"];
    var target = installer.value("TargetDir");
    if (target) paths.push(target);
    if (!root) throw new Error("ENHANCED_PREFLIGHT_BLOCKED: root unknown");
    for (var i = 0; i < paths.length; ++i) {
        var p = paths[i];
        if ((checkTarget && installer.fileExists(p)) ||
            installer.fileExists(p + "/AmneziaVPN.exe") ||
            installer.fileExists(p + "/AmneziaVPN-service.exe") ||
            installer.fileExists(p + "/maintenancetool.exe"))
            throw new Error("ENHANCED_PREFLIGHT_BLOCKED: existing installation");
    }
    var services = ["AmneziaVPN-service", "AmneziaWGTunnel$AmneziaVPN"];
    for (var j = 0; j < services.length; ++j) {
        var q = installer.execute("sc.exe", ["query", services[j]]);
        if (!q || q.length < 2 || Number(q[1]) !== 1060)
            throw new Error("ENHANCED_PREFLIGHT_BLOCKED: service exists or query failed");
    }
    var processes = ["AmneziaVPN.exe", "AmneziaVPN-service.exe"];
    for (var k = 0; k < processes.length; ++k) {
        var t = installer.execute("tasklist.exe", ["/FI", "IMAGENAME eq " + processes[k], "/FO", "CSV", "/NH"]);
        if (!t || t.length < 2 || Number(t[1]) !== 0 ||
            !String(t[0]).trim() || String(t[0]).toLowerCase().indexOf(processes[k].toLowerCase()) !== -1)
            throw new Error("ENHANCED_PREFLIGHT_BLOCKED: process exists or query failed");
    }
}
