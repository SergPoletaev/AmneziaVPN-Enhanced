const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");
const source = fs.readFileSync(path.join(__dirname, "preflight.js"), "utf8");
function run(opts = {}) {
    const calls = [];
    const settings = {};
    let canceled = false;
    const context = {installer: {
        value(k) { return k === "RootDir" ? (opts.root === "" ? "" : "C:/") : "C:/Program Files/AmneziaVPN"; },
        fileExists(p) { return p === "C:/Users/test/AppData/Local/Temp" || (opts.files || []).includes(p); },
        environmentVariable(k) { return k === "TEMP" ? "C:/Users/test/AppData/Local/Temp" : ""; },
        setValue(k,v) { settings[k]=v; },
        setCanceled() { canceled=true; },
        execute(exe, args) {
            calls.push([exe, args]);
            if (exe === "sc.exe") return ["", opts.service === args[1] ? 0 : opts.scCode ?? 1060];
            return [opts.process || "INFO: No tasks are running which match the specified criteria.", opts.taskCode ?? 0];
        }
    }};
    vm.createContext(context);
    vm.runInContext(source, context);
    try {
        context.enhancedPreflight(opts.checkTarget !== false);
    } catch(e) {
        assert.equal(canceled, true);
        assert.match(settings.LogFileName, /^C:\/Users\/test\/AppData\/Local\/Temp\/AmneziaVPN-Enhanced-refused-[0-9]+-[0-9]+\.log$/);
        throw e;
    }
    assert.equal(calls.length, 4);
    assert.equal(settings.LogFileName, undefined);
    assert.equal(canceled, false);
}
run();
for (const opts of [
    {root:""}, {files:["C:/Program Files/AmneziaVPN"]},
    {files:["C:/Program Files/VoPreN"]}, {files:["C:/Program Files (x86)/VoPreN/maintenancetool.exe"]}, {files:["C:/Program Files/AmneziaWG/AmneziaVPN.exe"]},
    {files:["C:/Program Files (x86)/AmneziaVPN/maintenancetool.exe"]},
    {service:"AmneziaVPN-service"}, {service:"AmneziaWGTunnel$AmneziaVPN"},
    {scCode:5}, {scCode:1}, {taskCode:1},
    {process:'"AmneziaVPN.exe","123"'},
    {process:'"AMNEZIAVPN-SERVICE.EXE","123"'}
]) assert.throws(() => run(opts), /ENHANCED_PREFLIGHT_BLOCKED/);
run({checkTarget:false, files:["C:/Program Files/AmneziaVPN"]});
assert.throws(() => run({checkTarget:false,files:["C:/Program Files/AmneziaVPN/AmneziaVPN.exe"]}), /ENHANCED_PREFLIGHT_BLOCKED/);
console.log("14 negative and 2 positive preflight scenarios passed");

if (process.argv[2]) {
    const root = process.argv[2];
    const control = fs.readFileSync(path.join(root, "deploy/installer/qif/controlscript.js"), "utf8");
    const comp = fs.readFileSync(path.join(root, "deploy/installer/qif/componentscript.js"), "utf8");
    const start = fs.readFileSync(path.join(root, "deploy/data/windows/post_install.cmd"), "utf8");
    const undo = fs.readFileSync(path.join(root, "deploy/data/windows/post_uninstall.cmd"), "utf8");
    assert.ok(control.includes("if (!runningOnWindows() && appInstalled())"));
    assert.ok(!comp.includes('["sc", "create"'));
    assert.ok(!start.includes("taskkill"));
    assert.ok(!undo.includes("taskkill"));
    assert.ok(undo.includes("$owner -cne $token"));
    assert.ok(undo.includes("$svc.PathName.Trim"));
    for (const src of [control, comp]) new vm.Script(src);
    for (const blocked of ["AmneziaVPN-service", "AmneziaWGTunnel$AmneziaVPN"]) {
        let operations = 0;
        const ctx = {installer: {
            value(k) { return k === "RootDir" ? "C:/" : "C:/Program Files/AmneziaVPN"; },
            fileExists(p) { return p === "C:/Temp"; },
            environmentVariable(k) { return k === "TEMP" ? "C:/Temp" : ""; },
            setValue(k,v) { if(k==="LogFileName") assert.match(v,/^C:\/Temp\//); },
            setCanceled() {},
            execute(exe, args) { return exe === "sc.exe" ? ["", args[1] === blocked ? 0 : 1060] : ["INFO: no tasks", 0]; }
        }, component: {createOperations() { operations++; }}, systemInfo:{kernelType:"winnt"}};
        vm.createContext(ctx);
        vm.runInContext(comp,ctx);
        assert.throws(() => ctx.Component.prototype.createOperations(), /ENHANCED_PREFLIGHT_BLOCKED/);
        assert.equal(operations, 0);
    }
    console.log("Integrated installer scripts parsed; both foreign service sentinels blocked before component.createOperations(); refusal log redirected");
}
