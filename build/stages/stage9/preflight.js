// IFW 4.7 writes LogFileName in PackageManagerCore's destructor even
// after an initialization exception. Keep refusal diagnostics outside
// the installation target, including when an older InstallationLog exists.
function enhancedRefuse(reason) {
    try {
        var temp = String(installer.environmentVariable("TEMP") || "").replace(/\\/g, "/").replace(/\/+$/, "");
        var target = String(installer.value("TargetDir") || "").replace(/\\/g, "/").replace(/\/+$/, "");
        var lowTemp = temp.toLowerCase();
        var lowTarget = target.toLowerCase();
        var root = String(installer.value("RootDir") || "").replace(/\\/g, "/").toLowerCase();
        var protectedPaths = [lowTarget, root + "program files/amneziavpn", root + "program files (x86)/amneziavpn", root + "program files/vopren", root + "program files (x86)/vopren", root + "program files/amneziawg", root + "program files (x86)/amneziawg"];
        var safe = /^[a-z]:\/.+/i.test(temp) && !/(^|\/)\.\.?(\/|$)/.test(temp) && installer.fileExists(temp);
        for (var i = 0; i < protectedPaths.length; ++i) {
            var dir = protectedPaths[i];
            if (dir && (lowTemp === dir || lowTemp.indexOf(dir + "/") === 0)) safe = false;
        }
        if (safe) {
            var name = temp + "/AmneziaVPN-Enhanced-refused-" + Date.now() + "-" +
                       Math.floor(Math.random() * 1000000000) + ".log";
            if (!installer.fileExists(name)) installer.setValue("LogFileName", name);
        }
    } finally {
        // Cancellation alone was insufficient in RC4. Always abort script evaluation.
        try { installer.setCanceled(); } catch (ignored) {}
        throw new Error("ENHANCED_PREFLIGHT_BLOCKED: " + reason);
    }
}

// Shared preflight for the controller and component script.
// This code deliberately throws before any operations are queued.
function enhancedPreflight(checkTarget) {
    var root = installer.value("RootDir");
    var paths = [root + "Program Files/AmneziaVPN", root + "Program Files (x86)/AmneziaVPN", root + "Program Files/VoPreN", root + "Program Files (x86)/VoPreN", root + "Program Files/AmneziaWG", root + "Program Files (x86)/AmneziaWG"];
    var target = installer.value("TargetDir");
    if (target) paths.push(target);
    if (!root) enhancedRefuse("root unknown");
    for (var i = 0; i < paths.length; ++i) {
        var p = paths[i];
        if ((checkTarget && installer.fileExists(p)) ||
            installer.fileExists(p + "/AmneziaVPN.exe") ||
            installer.fileExists(p + "/AmneziaVPN-service.exe") ||
            installer.fileExists(p + "/maintenancetool.exe"))
            enhancedRefuse("existing installation");
    }
    var services = ["AmneziaVPN-service", "AmneziaWGTunnel$AmneziaVPN"];
    for (var j = 0; j < services.length; ++j) {
        var q = installer.execute("sc.exe", ["query", services[j]]);
        if (!q || q.length < 2 || Number(q[1]) !== 1060)
            enhancedRefuse("service exists or query failed");
    }
    var processes = ["AmneziaVPN.exe", "AmneziaVPN-service.exe"];
    for (var k = 0; k < processes.length; ++k) {
        var t = installer.execute("tasklist.exe", ["/FI", "IMAGENAME eq " + processes[k], "/FO", "CSV", "/NH"]);
        if (!t || t.length < 2 || Number(t[1]) !== 0 ||
            !String(t[0]).trim() || String(t[0]).toLowerCase().indexOf(processes[k].toLowerCase()) !== -1)
            enhancedRefuse("process exists or query failed");
    }
}
